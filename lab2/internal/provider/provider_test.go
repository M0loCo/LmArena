package provider

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func TestRetriesTransientErrorsAndDoesNotRetryNotFound(t *testing.T) {
	var calls atomic.Int64
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		call := calls.Add(1)
		if call == 1 {
			http.Error(w, "temporary", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(Forecast{City: r.URL.Query().Get("city"), TempC: 12.5})
	}))
	defer server.Close()

	client := New(testConfig(server.URL, 2))
	forecast, err := client.Forecast(context.Background(), "Tomsk")
	if err != nil {
		t.Fatalf("Forecast: %v", err)
	}
	if forecast.City != "Tomsk" || forecast.TempC != 12.5 || calls.Load() != 2 {
		t.Fatalf("forecast=%+v calls=%d", forecast, calls.Load())
	}

	calls.Store(0)
	notFoundServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		calls.Add(1)
		w.WriteHeader(http.StatusNotFound)
	}))
	defer notFoundServer.Close()
	client = New(testConfig(notFoundServer.URL, 3))
	_, err = client.Forecast(context.Background(), "Atlantis")
	if !errors.Is(err, ErrNotFound) {
		t.Fatalf("Forecast error = %v, want ErrNotFound", err)
	}
	if calls.Load() != 1 {
		t.Fatalf("404 was retried: calls=%d", calls.Load())
	}
}

func TestRetryMaximumBoundsProviderCalls(t *testing.T) {
	var calls atomic.Int64
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		calls.Add(1)
		http.Error(w, "temporary", http.StatusBadGateway)
	}))
	defer server.Close()

	client := New(testConfig(server.URL, 2))
	_, err := client.Forecast(context.Background(), "Tomsk")
	if !errors.Is(err, ErrUnavailable) {
		t.Fatalf("Forecast error = %v, want ErrUnavailable", err)
	}
	if got := calls.Load(); got != 3 {
		t.Fatalf("provider calls = %d, want at most 3", got)
	}
}

func TestProviderConcurrencyIsLimited(t *testing.T) {
	var inFlight atomic.Int64
	var maxInFlight atomic.Int64
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		current := inFlight.Add(1)
		for {
			old := maxInFlight.Load()
			if current <= old || maxInFlight.CompareAndSwap(old, current) {
				break
			}
		}
		defer inFlight.Add(-1)
		time.Sleep(20 * time.Millisecond)
		_ = json.NewEncoder(w).Encode(Forecast{City: r.URL.Query().Get("city"), TempC: 4})
	}))
	defer server.Close()

	cfg := testConfig(server.URL, 0)
	cfg.Concurrency = 3
	client := New(cfg)
	const workers = 24
	var wg sync.WaitGroup
	errs := make(chan error, workers)
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := client.Forecast(context.Background(), "Tomsk")
			errs <- err
		}()
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil {
			t.Errorf("Forecast: %v", err)
		}
	}
	if got := maxInFlight.Load(); got > 3 {
		t.Fatalf("provider in-flight maximum = %d, want <= 3", got)
	}
}

func TestCircuitBreakerOpensAndAllowsOneProbeAfterCooldown(t *testing.T) {
	var calls atomic.Int64
	var status atomic.Int64
	status.Store(http.StatusServiceUnavailable)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		if status.Load() >= 500 {
			http.Error(w, "unavailable", int(status.Load()))
			return
		}
		_ = json.NewEncoder(w).Encode(Forecast{City: r.URL.Query().Get("city"), TempC: 7})
	}))
	defer server.Close()

	cfg := testConfig(server.URL, 0)
	cfg.Breaker = BreakerConfig{Failures: 2, Cooldown: 40 * time.Millisecond}
	client := New(cfg)
	for i := 0; i < 2; i++ {
		if _, err := client.Forecast(context.Background(), "Tomsk"); !errors.Is(err, ErrUnavailable) {
			t.Fatalf("failed request %d: %v", i, err)
		}
	}
	if _, err := client.Forecast(context.Background(), "Tomsk"); !errors.Is(err, ErrUnavailable) {
		t.Fatalf("open breaker error = %v", err)
	}
	if got := calls.Load(); got != 2 {
		t.Fatalf("open breaker made a provider call: calls=%d", got)
	}

	time.Sleep(50 * time.Millisecond)
	status.Store(http.StatusOK)
	if _, err := client.Forecast(context.Background(), "Tomsk"); err != nil {
		t.Fatalf("half-open probe: %v", err)
	}
	if _, err := client.Forecast(context.Background(), "Tomsk"); err != nil {
		t.Fatalf("request after successful probe: %v", err)
	}
	if got := calls.Load(); got != 4 {
		t.Fatalf("provider calls after probe = %d, want 4", got)
	}
}

func TestRequestHonorsProviderTimeout(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		<-r.Context().Done()
	}))
	defer server.Close()

	cfg := testConfig(server.URL, 0)
	cfg.Timeout = 20 * time.Millisecond
	client := New(cfg)
	started := time.Now()
	_, err := client.Forecast(context.Background(), "Tomsk")
	if !errors.Is(err, ErrUnavailable) {
		t.Fatalf("Forecast error = %v, want ErrUnavailable", err)
	}
	if time.Since(started) > 200*time.Millisecond {
		t.Fatal("provider timeout was not enforced")
	}
}

func testConfig(baseURL string, retries int) Config {
	return Config{
		BaseURL:     baseURL,
		Timeout:     time.Second,
		RetryMax:    retries,
		Concurrency: 8,
		Breaker:     BreakerConfig{Failures: 10, Cooldown: time.Second},
	}
}
