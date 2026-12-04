package weatherapi

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"weather/internal/provider"
)

type weatherResponse struct {
	City   string  `json:"city"`
	TempC  float64 `json:"temp_c"`
	Source string  `json:"source"`
}

type errorResponse struct {
	Error string `json:"error"`
}

type cacheEntry struct {
	forecast provider.Forecast
	storedAt time.Time
}

type API struct {
	client  provider.Client
	budget  time.Duration
	ttl     time.Duration
	logger  *slog.Logger
	mu      sync.Mutex
	cache   map[string]cacheEntry
}

func NewHandler(client provider.Client, budget, ttl time.Duration, logger *slog.Logger) http.Handler {
	if budget <= 0 {
		budget = 2 * time.Second
	}
	if ttl <= 0 {
		ttl = time.Minute
	}
	if logger == nil {
		logger = slog.Default()
	}
	api := &API{client: client, budget: budget, ttl: ttl, logger: logger, cache: make(map[string]cacheEntry)}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /weather", api.weather)
	return requestLogger(logger, mux)
}

func (a *API) weather(w http.ResponseWriter, r *http.Request) {
	city := strings.TrimSpace(r.URL.Query().Get("city"))
	if city == "" {
		writeError(w, http.StatusBadRequest, "city is required")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), a.budget)
	defer cancel()
	resultCh := make(chan providerResult, 1)
	go func() {
		forecast, err := a.client.Forecast(ctx, city)
		resultCh <- providerResult{forecast: forecast, err: err}
	}()

	var forecast provider.Forecast
	var err error
	select {
	case result := <-resultCh:
		forecast, err = result.forecast, result.err
	case <-ctx.Done():
		err = ctx.Err()
	}
	if ctx.Err() != nil {
		err = ctx.Err()
	}

	if err == nil {
		forecast.City = city
		a.mu.Lock()
		a.cache[city] = cacheEntry{forecast: forecast, storedAt: time.Now()}
		a.mu.Unlock()
		writeJSON(w, http.StatusOK, weatherResponse{City: city, TempC: forecast.TempC, Source: "provider"})
		return
	}
	if errors.Is(err, provider.ErrNotFound) {
		writeError(w, http.StatusNotFound, "city not found")
		return
	}
	if cached, age, ok := a.cached(city); ok {
		a.logger.Warn("serving cached forecast", "city", city, "age_ms", age.Milliseconds())
		writeJSON(w, http.StatusOK, weatherResponse{City: cached.City, TempC: cached.TempC, Source: "cache"})
		return
	}
	writeError(w, http.StatusServiceUnavailable, "weather provider unavailable")
}

type providerResult struct {
	forecast provider.Forecast
	err      error
}

func (a *API) cached(city string) (provider.Forecast, time.Duration, bool) {
	a.mu.Lock()
	defer a.mu.Unlock()

	entry, ok := a.cache[city]
	if !ok {
		return provider.Forecast{}, 0, false
	}
	age := time.Since(entry.storedAt)
	if age > a.ttl {
		delete(a.cache, city)
		return provider.Forecast{}, age, false
	}
	return entry.forecast, age, true
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, errorResponse{Error: message})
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
