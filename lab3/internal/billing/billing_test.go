package billing

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"reflect"
	"testing"
	"time"

	"billing/internal/storage"
)

type fakeRepository struct {
	result  storage.ChargeResult
	replay  bool
	err     error
	balance int64
	calls   int
	key     string
	account string
	amount  int64
}

func (f *fakeRepository) Charge(_ context.Context, key, accountID string, amount int64) (storage.ChargeResult, bool, error) {
	f.calls++
	f.key, f.account, f.amount = key, accountID, amount
	return f.result, f.replay, f.err
}

func (f *fakeRepository) Balance(_ context.Context, _ string) (int64, error) {
	return f.balance, f.err
}

func TestChargeReturnsStoredResponseAndReplayHeader(t *testing.T) {
	repository := &fakeRepository{result: storage.ChargeResult{ChargeID: "chg_abc", AccountID: "acc-1", Amount: 1500, Balance: 98500}}
	handler := NewHandler(repository, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))

	first := httptest.NewRequest(http.MethodPost, "/charges", bytes.NewBufferString(`{"account_id":"acc-1","amount":1500}`))
	first.Header.Set(idempotencyHeader, "request-1")
	firstResponse := httptest.NewRecorder()
	handler.ServeHTTP(firstResponse, first)
	if firstResponse.Code != http.StatusOK {
		t.Fatalf("first status = %d, body=%s", firstResponse.Code, firstResponse.Body)
	}
	if firstResponse.Header().Get(replayedHeader) != "" {
		t.Fatal("first response unexpectedly has replay header")
	}

	repository.replay = true
	second := httptest.NewRequest(http.MethodPost, "/charges", bytes.NewBufferString(`{"account_id":"acc-1","amount":1500}`))
	second.Header.Set(idempotencyHeader, "request-1")
	secondResponse := httptest.NewRecorder()
	handler.ServeHTTP(secondResponse, second)
	if secondResponse.Code != http.StatusOK {
		t.Fatalf("replay status = %d, body=%s", secondResponse.Code, secondResponse.Body)
	}
	if secondResponse.Header().Get(replayedHeader) != "true" {
		t.Fatalf("replay header = %q", secondResponse.Header().Get(replayedHeader))
	}
	if firstResponse.Body.String() != secondResponse.Body.String() {
		t.Fatalf("replay body differs: %s != %s", firstResponse.Body, secondResponse.Body)
	}
	if repository.calls != 2 || repository.key != "request-1" || repository.account != "acc-1" || repository.amount != 1500 {
		t.Fatalf("repository call was not passed expected values: %+v", repository)
	}
}

func TestChargeValidationAndErrorStatuses(t *testing.T) {
	tests := []struct {
		name       string
		key        string
		body       string
		repoError  error
		wantStatus int
	}{
		{name: "missing key", body: `{"account_id":"acc-1","amount":1}`, wantStatus: http.StatusBadRequest},
		{name: "bad JSON", key: "k", body: "{", wantStatus: http.StatusBadRequest},
		{name: "empty account", key: "k", body: `{"account_id":" ","amount":1}`, wantStatus: http.StatusBadRequest},
		{name: "non-positive amount", key: "k", body: `{"account_id":"acc-1","amount":0}`, wantStatus: http.StatusBadRequest},
		{name: "not found", key: "k", body: `{"account_id":"missing","amount":1}`, repoError: storage.ErrAccountNotFound, wantStatus: http.StatusNotFound},
		{name: "insufficient", key: "k", body: `{"account_id":"acc-1","amount":1}`, repoError: storage.ErrInsufficientFunds, wantStatus: http.StatusUnprocessableEntity},
		{name: "conflict", key: "k", body: `{"account_id":"acc-1","amount":1}`, repoError: storage.ErrIdempotencyConflict, wantStatus: http.StatusConflict},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			repository := &fakeRepository{err: tt.repoError}
			handler := NewHandler(repository, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
			request := httptest.NewRequest(http.MethodPost, "/charges", bytes.NewBufferString(tt.body))
			if tt.key != "" {
				request.Header.Set(idempotencyHeader, tt.key)
			}
			response := httptest.NewRecorder()
			handler.ServeHTTP(response, request)
			if response.Code != tt.wantStatus {
				t.Fatalf("status = %d, want %d; body=%s", response.Code, tt.wantStatus, response.Body)
			}
			var body errorResponse
			if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil || body.Error == "" {
				t.Fatalf("expected JSON error body; body=%s err=%v", response.Body, err)
			}
		})
	}
}

func TestBalanceResponse(t *testing.T) {
	repository := &fakeRepository{balance: 98500}
	handler := NewHandler(repository, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/accounts/acc-1", nil))
	if response.Code != http.StatusOK {
		t.Fatalf("status = %d", response.Code)
	}
	var body balanceResponse
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if body.AccountID != "acc-1" || body.Balance != 98500 {
		t.Fatalf("balance response = %+v", body)
	}
}

type fakeRelayRepository struct {
	events []storage.OutboxEvent
	marked []int64
}

func (f *fakeRelayRepository) Pending(_ context.Context, limit int) ([]storage.OutboxEvent, error) {
	if len(f.events) > limit {
		return f.events[:limit], nil
	}
	return f.events, nil
}

func (f *fakeRelayRepository) MarkSent(_ context.Context, id int64) error {
	f.marked = append(f.marked, id)
	return nil
}

type fakePublisher struct {
	keys    []string
	payload [][]byte
	failAt  int
}

func (f *fakePublisher) Publish(_ context.Context, key string, payload []byte) error {
	f.keys = append(f.keys, key)
	f.payload = append(f.payload, append([]byte(nil), payload...))
	if f.failAt > 0 && len(f.keys) == f.failAt {
		return errors.New("broker unavailable")
	}
	return nil
}

func TestRelayStopsBatchAtFirstPublishFailure(t *testing.T) {
	repository := &fakeRelayRepository{events: []storage.OutboxEvent{
		{ID: 1, ChargeID: "chg-1", AccountID: "acc-1", Payload: []byte(`{"charge_id":"chg-1"}`)},
		{ID: 2, ChargeID: "chg-2", AccountID: "acc-2", Payload: []byte(`{"charge_id":"chg-2"}`)},
		{ID: 3, ChargeID: "chg-3", AccountID: "acc-3", Payload: []byte(`{"charge_id":"chg-3"}`)},
	}}
	publisher := &fakePublisher{failAt: 2}
	relay := NewRelay(repository, publisher, time.Second, 3, time.Second, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))

	if err := relay.processCycle(context.Background()); err == nil {
		t.Fatal("expected publish error")
	}
	if !reflect.DeepEqual(repository.marked, []int64{1}) {
		t.Fatalf("marked sent IDs = %v, want [1]", repository.marked)
	}
	if !reflect.DeepEqual(publisher.keys, []string{"acc-1", "acc-2"}) {
		t.Fatalf("published account keys = %v", publisher.keys)
	}
}
