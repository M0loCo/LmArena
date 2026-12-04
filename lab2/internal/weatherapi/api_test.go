package weatherapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"weather/internal/provider"
)

type fakeClient struct {
	mu       sync.Mutex
	forecast provider.Forecast
	err      error
	delay    time.Duration
	calls    int
}

func (f *fakeClient) Forecast(_ context.Context, city string) (provider.Forecast, error) {
	f.mu.Lock()
	f.calls++
	forecast, err, delay := f.forecast, f.err, f.delay
	if forecast.City == "" {
		forecast.City = city
	}
	f.mu.Unlock()
	if delay > 0 {
		time.Sleep(delay)
	}
	return forecast, err
}

func (f *fakeClient) set(err error, delay time.Duration) {
	f.mu.Lock()
	f.err = err
	f.delay = delay
	f.mu.Unlock()
}

func (f *fakeClient) callCount() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.calls
}

func TestWeatherReturnsProviderDataAndLogsRequest(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logs, &slog.HandlerOptions{Level: slog.LevelInfo}))
	client := &fakeClient{forecast: provider.Forecast{City: "Tomsk", TempC: 11.2}}
	handler := NewHandler(client, time.Second, time.Minute, logger)
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/weather?city=Tomsk", nil))

	if response.Code != http.StatusOK {
		t.Fatalf("status = %d, body=%s", response.Code, response.Body)
	}
	var body weatherResponse
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if body.City != "Tomsk" || body.TempC != 11.2 || body.Source != "provider" {
		t.Fatalf("response = %+v", body)
	}
	if client.callCount() != 1 {
		t.Fatalf("provider calls = %d, want 1", client.callCount())
	}
	if lines := bytes.Count(logs.Bytes(), []byte("\n")); lines != 1 {
		t.Fatalf("request log lines = %d, want 1", lines)
	}
}

func TestWeatherUsesCacheOnlyAfterProviderFailure(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logs, nil))
	client := &fakeClient{forecast: provider.Forecast{City: "Tomsk", TempC: 3.5}}
	handler := NewHandler(client, time.Second, time.Minute, logger)

	first := httptest.NewRecorder()
	handler.ServeHTTP(first, httptest.NewRequest(http.MethodGet, "/weather?city=Tomsk", nil))
	if first.Code != http.StatusOK {
		t.Fatalf("first response status = %d", first.Code)
	}

	client.set(provider.ErrUnavailable, 0)
	second := httptest.NewRecorder()
	handler.ServeHTTP(second, httptest.NewRequest(http.MethodGet, "/weather?city=Tomsk", nil))
	if second.Code != http.StatusOK {
		t.Fatalf("cached response status = %d, body=%s", second.Code, second.Body)
	}
	var body weatherResponse
	if err := json.Unmarshal(second.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode cached response: %v", err)
	}
	if body.Source != "cache" || body.TempC != 3.5 {
		t.Fatalf("cached response = %+v", body)
	}
	if bytes.Count(logs.Bytes(), []byte("serving cached forecast")) != 1 {
		t.Fatalf("cache fallback wasn't logged: %s", logs.String())
	}
}

func TestWeatherRejectsEmptyCityAndDoesNotCallProvider(t *testing.T) {
	client := &fakeClient{}
	handler := NewHandler(client, time.Second, time.Minute, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/weather?city=+", nil))
	if response.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400", response.Code)
	}
	if client.callCount() != 0 {
		t.Fatalf("provider called %d times for empty city", client.callCount())
	}
}

func TestWeatherReturnsNotFoundWithoutCacheFallback(t *testing.T) {
	client := &fakeClient{forecast: provider.Forecast{City: "Atlantis", TempC: 5}}
	handler := NewHandler(client, time.Second, time.Minute, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
	first := httptest.NewRecorder()
	handler.ServeHTTP(first, httptest.NewRequest(http.MethodGet, "/weather?city=Atlantis", nil))
	if first.Code != http.StatusOK {
		t.Fatalf("seed response status = %d", first.Code)
	}
	client.set(provider.ErrNotFound, 0)
	second := httptest.NewRecorder()
	handler.ServeHTTP(second, httptest.NewRequest(http.MethodGet, "/weather?city=Atlantis", nil))
	if second.Code != http.StatusNotFound {
		t.Fatalf("not-found response status = %d, want 404", second.Code)
	}
}

func TestWeatherDoesNotServeExpiredCache(t *testing.T) {
	client := &fakeClient{forecast: provider.Forecast{City: "Tomsk", TempC: 3.5}}
	handler := NewHandler(client, time.Second, time.Millisecond, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
	first := httptest.NewRecorder()
	handler.ServeHTTP(first, httptest.NewRequest(http.MethodGet, "/weather?city=Tomsk", nil))
	time.Sleep(10 * time.Millisecond)
	client.set(provider.ErrUnavailable, 0)
	second := httptest.NewRecorder()
	handler.ServeHTTP(second, httptest.NewRequest(http.MethodGet, "/weather?city=Tomsk", nil))
	if second.Code != http.StatusServiceUnavailable {
		t.Fatalf("expired-cache response status = %d, want 503", second.Code)
	}
}

func TestWeatherEnforcesRequestBudget(t *testing.T) {
	client := &fakeClient{forecast: provider.Forecast{City: "Tomsk", TempC: 3.5}, delay: 200 * time.Millisecond}
	handler := NewHandler(client, 15*time.Millisecond, time.Minute, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
	started := time.Now()
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/weather?city=Tomsk", nil))
	if response.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503", response.Code)
	}
	if time.Since(started) > 100*time.Millisecond {
		t.Fatal("handler exceeded request budget")
	}
}

func TestWeatherWithoutCacheReturns503(t *testing.T) {
	client := &fakeClient{err: errors.New("permanent provider error")}
	handler := NewHandler(client, time.Second, time.Minute, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/weather?city=Tomsk", nil))
	if response.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503", response.Code)
	}
}
