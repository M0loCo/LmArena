package billing

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"billing/internal/storage"
)

const (
	idempotencyHeader = "Idempotency-Key"
	replayedHeader    = "Idempotency-Replayed"
	maxBodyBytes      = 1 << 20
)

type Repository interface {
	Charge(context.Context, string, string, int64) (storage.ChargeResult, bool, error)
	Balance(context.Context, string) (int64, error)
}

type RelayRepository interface {
	Pending(context.Context, int) ([]storage.OutboxEvent, error)
	MarkSent(context.Context, int64) error
}

type Publisher interface {
	Publish(context.Context, string, []byte) error
}

type chargeRequest struct {
	AccountID string `json:"account_id"`
	Amount    int64  `json:"amount"`
}

type balanceResponse struct {
	AccountID string `json:"account_id"`
	Balance   int64  `json:"balance"`
}

type errorResponse struct {
	Error string `json:"error"`
}

type API struct {
	repository Repository
	logger     *slog.Logger
}

func NewHandler(repository Repository, logger *slog.Logger) http.Handler {
	if logger == nil {
		logger = slog.Default()
	}
	api := &API{repository: repository, logger: logger}
	mux := http.NewServeMux()
	mux.HandleFunc("POST /charges", api.charge)
	mux.HandleFunc("GET /accounts/{id}", api.account)
	return requestLogger(logger, mux)
}

func (a *API) charge(w http.ResponseWriter, r *http.Request) {
	key := r.Header.Get(idempotencyHeader)
	if strings.TrimSpace(key) == "" {
		writeError(w, http.StatusBadRequest, "Idempotency-Key is required")
		return
	}

	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)
	decoder := json.NewDecoder(r.Body)
	var request chargeRequest
	if err := decoder.Decode(&request); err != nil {
		writeError(w, http.StatusBadRequest, "request body must be valid JSON")
		return
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		writeError(w, http.StatusBadRequest, "request body must contain one JSON object")
		return
	}
	request.AccountID = strings.TrimSpace(request.AccountID)
	if request.AccountID == "" || request.Amount <= 0 {
		writeError(w, http.StatusBadRequest, "account_id is required and amount must be positive")
		return
	}

	result, replayed, err := a.repository.Charge(r.Context(), key, request.AccountID, request.Amount)
	switch {
	case errors.Is(err, storage.ErrAccountNotFound):
		writeError(w, http.StatusNotFound, "account not found")
		return
	case errors.Is(err, storage.ErrInsufficientFunds):
		writeError(w, http.StatusUnprocessableEntity, "insufficient funds")
		return
	case errors.Is(err, storage.ErrIdempotencyConflict):
		writeError(w, http.StatusConflict, "Idempotency-Key was already used for a different request")
		return
	case err != nil:
		writeError(w, http.StatusInternalServerError, "charge could not be completed")
		return
	}

	if replayed {
		w.Header().Set(replayedHeader, "true")
		a.logger.Info("idempotency replay", "key", key)
	}
	writeJSON(w, http.StatusOK, result)
}

func (a *API) account(w http.ResponseWriter, r *http.Request) {
	accountID := strings.TrimSpace(r.PathValue("id"))
	if accountID == "" {
		writeError(w, http.StatusBadRequest, "account id is required")
		return
	}
	balance, err := a.repository.Balance(r.Context(), accountID)
	if errors.Is(err, storage.ErrAccountNotFound) {
		writeError(w, http.StatusNotFound, "account not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "account balance could not be read")
		return
	}
	writeJSON(w, http.StatusOK, balanceResponse{AccountID: accountID, Balance: balance})
}

type Relay struct {
	repository RelayRepository
	publisher  Publisher
	interval   time.Duration
	batch      int
	cycleLimit time.Duration
	logger     *slog.Logger
	attempts   map[int64]int
}

func NewRelay(repository RelayRepository, publisher Publisher, interval time.Duration, batch int, cycleLimit time.Duration, logger *slog.Logger) *Relay {
	if interval <= 0 {
		interval = 200 * time.Millisecond
	}
	if batch < 1 {
		batch = 100
	}
	if cycleLimit <= 0 {
		cycleLimit = 5 * time.Second
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Relay{
		repository: repository,
		publisher:  publisher,
		interval:   interval,
		batch:      batch,
		cycleLimit: cycleLimit,
		logger:     logger,
		attempts:   make(map[int64]int),
	}
}

func (r *Relay) Run(ctx context.Context, stop <-chan struct{}) {
	ticker := time.NewTicker(r.interval)
	defer ticker.Stop()
	for {
		cycleCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), r.cycleLimit)
		if err := r.processCycle(cycleCtx); err != nil {
			r.logger.Warn("outbox relay cycle failed", "error", err)
		}
		cancel()
		select {
		case <-stop:
			return
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func (r *Relay) processCycle(ctx context.Context) error {
	events, err := r.repository.Pending(ctx, r.batch)
	if err != nil {
		return err
	}
	for _, event := range events {
		r.attempts[event.ID]++
		attempt := r.attempts[event.ID]
		if err := r.publisher.Publish(ctx, event.AccountID, event.Payload); err != nil {
			r.logger.Warn("outbox publish failed", "charge_id", event.ChargeID, "attempt", attempt, "error", err)
			return err
		}
		if err := r.repository.MarkSent(ctx, event.ID); err != nil {
			r.logger.Warn("outbox acknowledgement failed", "charge_id", event.ChargeID, "attempt", attempt, "error", err)
			return err
		}
		r.logger.Info("outbox event published", "charge_id", event.ChargeID, "attempt", attempt)
		delete(r.attempts, event.ID)
	}
	return nil
}

type statusWriter struct {
	http.ResponseWriter
	status int
}

func (w *statusWriter) WriteHeader(status int) {
	if w.status != 0 {
		return
	}
	w.status = status
	w.ResponseWriter.WriteHeader(status)
}

func (w *statusWriter) Write(body []byte) (int, error) {
	if w.status == 0 {
		w.WriteHeader(http.StatusOK)
	}
	return w.ResponseWriter.Write(body)
}

func requestLogger(logger *slog.Logger, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		started := time.Now()
		wrapped := &statusWriter{ResponseWriter: w}
		defer func() {
			status := wrapped.status
			if status == 0 {
				status = http.StatusOK
			}
			logger.Info("http request", "method", r.Method, "path", r.URL.Path, "status", status, "duration_ms", time.Since(started).Milliseconds())
		}()
		next.ServeHTTP(wrapped, r)
	})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, errorResponse{Error: message})
}
