package storage

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var ErrAccountNotFound = errors.New("account not found")
var ErrInsufficientFunds = errors.New("insufficient funds")
var ErrIdempotencyConflict = errors.New("idempotency key already used for a different request")

type ChargeResult struct {
	ChargeID  string `json:"charge_id"`
	AccountID string `json:"account_id"`
	Amount    int64  `json:"amount"`
	Balance   int64  `json:"balance"`
}

type OutboxEvent struct {
	ID        int64
	ChargeID  string
	AccountID string
	Payload   []byte
}

type Store struct {
	pool           *pgxpool.Pool
	idempotencyTTL time.Duration
}

func New(pool *pgxpool.Pool, idempotencyTTL time.Duration) *Store {
	if idempotencyTTL <= 0 {
		idempotencyTTL = 24 * time.Hour
	}
	return &Store{pool: pool, idempotencyTTL: idempotencyTTL}
}

func (s *Store) Charge(ctx context.Context, key, accountID string, amount int64) (ChargeResult, bool, error) {
	tx, err := s.pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.ReadCommitted})
	if err != nil {
		return ChargeResult{}, false, fmt.Errorf("begin charge transaction: %w", err)
	}
	defer func() {
		rollbackCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 2*time.Second)
		defer cancel()
		_ = tx.Rollback(rollbackCtx)
	}()

	if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", key); err != nil {
		return ChargeResult{}, false, fmt.Errorf("lock idempotency key: %w", err)
	}
	if _, err := tx.Exec(ctx, "DELETE FROM idempotency_keys WHERE idempotency_key = $1 AND expires_at <= now()", key); err != nil {
		return ChargeResult{}, false, fmt.Errorf("remove expired idempotency record: %w", err)
	}

	var prior ChargeResult
	var priorAccount string
	var priorAmount int64
	err = tx.QueryRow(ctx, `SELECT account_id, amount, charge_id, balance_after
		FROM idempotency_keys WHERE idempotency_key = $1`, key).Scan(
		&priorAccount, &priorAmount, &prior.ChargeID, &prior.Balance,
	)
	if err == nil {
		if priorAccount != accountID || priorAmount != amount {
			return ChargeResult{}, false, ErrIdempotencyConflict
		}
		prior.AccountID = priorAccount
		prior.Amount = priorAmount
		if err := tx.Commit(ctx); err != nil {
			return ChargeResult{}, false, fmt.Errorf("commit idempotent replay: %w", err)
		}
		return prior, true, nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return ChargeResult{}, false, fmt.Errorf("read idempotency record: %w", err)
	}

	var balance int64
	err = tx.QueryRow(ctx, "SELECT balance FROM accounts WHERE id = $1 FOR UPDATE", accountID).Scan(&balance)
	if errors.Is(err, pgx.ErrNoRows) {
		return ChargeResult{}, false, ErrAccountNotFound
	}
	if err != nil {
		return ChargeResult{}, false, fmt.Errorf("lock account: %w", err)
	}
	if balance < amount {
		return ChargeResult{}, false, ErrInsufficientFunds
	}

	chargeID, err := newChargeID()
	if err != nil {
		return ChargeResult{}, false, err
	}
	createdAt := time.Now().UTC()
	newBalance := balance - amount
	result := ChargeResult{ChargeID: chargeID, AccountID: accountID, Amount: amount, Balance: newBalance}
	if _, err := tx.Exec(ctx, "UPDATE accounts SET balance = $1 WHERE id = $2", newBalance, accountID); err != nil {
		return ChargeResult{}, false, fmt.Errorf("update account balance: %w", err)
	}
	if _, err := tx.Exec(ctx, `INSERT INTO idempotency_keys
		(idempotency_key, account_id, amount, charge_id, balance_after, created_at, expires_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7)`,
		key, accountID, amount, chargeID, newBalance, createdAt, createdAt.Add(s.idempotencyTTL)); err != nil {
		return ChargeResult{}, false, fmt.Errorf("save idempotency record: %w", err)
	}

	event := struct {
		ChargeID  string    `json:"charge_id"`
		AccountID string    `json:"account_id"`
		Amount    int64     `json:"amount"`
		CreatedAt time.Time `json:"created_at"`
	}{ChargeID: chargeID, AccountID: accountID, Amount: amount, CreatedAt: createdAt}
	payload, err := json.Marshal(event)
	if err != nil {
		return ChargeResult{}, false, fmt.Errorf("encode outbox event: %w", err)
	}
	if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(3000002)"); err != nil {
		return ChargeResult{}, false, fmt.Errorf("lock outbox order: %w", err)
	}
	if _, err := tx.Exec(ctx, `INSERT INTO outbox (charge_id, account_id, payload, created_at)
		VALUES ($1, $2, $3, $4)`, chargeID, accountID, string(payload), createdAt); err != nil {
		return ChargeResult{}, false, fmt.Errorf("save outbox event: %w", err)
	}
	if err := tx.Commit(ctx); err != nil {
		return ChargeResult{}, false, fmt.Errorf("commit charge: %w", err)
	}
	return result, false, nil
}

func (s *Store) Balance(ctx context.Context, accountID string) (int64, error) {
	var balance int64
	err := s.pool.QueryRow(ctx, "SELECT balance FROM accounts WHERE id = $1", accountID).Scan(&balance)
	if errors.Is(err, pgx.ErrNoRows) {
		return 0, ErrAccountNotFound
	}
	if err != nil {
		return 0, fmt.Errorf("read account balance: %w", err)
	}
	return balance, nil
}

func (s *Store) Pending(ctx context.Context, limit int) ([]OutboxEvent, error) {
	rows, err := s.pool.Query(ctx, `SELECT id, charge_id, account_id, payload::text
		FROM outbox WHERE sent_at IS NULL ORDER BY id LIMIT $1`, limit)
	if err != nil {
		return nil, fmt.Errorf("read outbox: %w", err)
	}
	defer rows.Close()

	events := make([]OutboxEvent, 0, limit)
	for rows.Next() {
		var event OutboxEvent
		var payload string
		if err := rows.Scan(&event.ID, &event.ChargeID, &event.AccountID, &payload); err != nil {
			return nil, fmt.Errorf("scan outbox: %w", err)
		}
		event.Payload = []byte(payload)
		events = append(events, event)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("iterate outbox: %w", err)
	}
	return events, nil
}

func (s *Store) MarkSent(ctx context.Context, id int64) error {
	_, err := s.pool.Exec(ctx, "UPDATE outbox SET sent_at = now() WHERE id = $1 AND sent_at IS NULL", id)
	if err != nil {
		return fmt.Errorf("mark outbox event sent: %w", err)
	}
	return nil
}

func newChargeID() (string, error) {
	var randomID [16]byte
	if _, err := rand.Read(randomID[:]); err != nil {
		return "", fmt.Errorf("generate charge id: %w", err)
	}
	return "chg_" + hex.EncodeToString(randomID[:]), nil
}
