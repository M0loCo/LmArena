package provider

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"math/rand/v2"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

type Forecast struct {
	City  string  `json:"city"`
	TempC float64 `json:"temp_c"`
}

var ErrUnavailable = errors.New("provider unavailable")
var ErrNotFound = errors.New("city not found")
var errCircuitOpen = errors.New("provider circuit breaker is open")

type Client interface {
	Forecast(ctx context.Context, city string) (Forecast, error)
}

type Config struct {
	BaseURL     string
	Timeout     time.Duration
	RetryMax    int
	Concurrency int
	Breaker     BreakerConfig
}

type BreakerConfig struct {
	Failures int
	Cooldown time.Duration
}

func New(cfg Config) Client {
	if cfg.Timeout <= 0 {
		cfg.Timeout = 300 * time.Millisecond
	}
	if cfg.RetryMax < 0 {
		cfg.RetryMax = 0
	}
	if cfg.Concurrency < 1 {
		cfg.Concurrency = 1
	}
	if cfg.Breaker.Failures < 1 {
		cfg.Breaker.Failures = 5
	}
	if cfg.Breaker.Cooldown <= 0 {
		cfg.Breaker.Cooldown = 3 * time.Second
	}
	return &httpClient{
		baseURL:     strings.TrimRight(cfg.BaseURL, "/"),
		timeout:     cfg.Timeout,
		retryMax:    cfg.RetryMax,
		semaphore:   make(chan struct{}, cfg.Concurrency),
		httpClient:  &http.Client{},
		breaker:     circuitBreaker{threshold: cfg.Breaker.Failures, cooldown: cfg.Breaker.Cooldown},
	}
}

type httpClient struct {
	baseURL    string
	timeout    time.Duration
	retryMax   int
	semaphore  chan struct{}
	httpClient *http.Client
	breaker    circuitBreaker
}

type breakerPermit struct {
	generation uint64
	halfOpen   bool
}

type circuitBreaker struct {
	mu         sync.Mutex
	threshold  int
	cooldown   time.Duration
	failures   int
	openUntil  time.Time
	halfOpen   bool
	generation uint64
}

func (b *circuitBreaker) allow() (breakerPermit, bool) {
	b.mu.Lock()
	defer b.mu.Unlock()

	if b.openUntil.IsZero() {
		return breakerPermit{generation: b.generation}, true
	}
	if time.Now().Before(b.openUntil) || b.halfOpen {
		return breakerPermit{}, false
	}

	b.halfOpen = true
	b.generation++
	return breakerPermit{generation: b.generation, halfOpen: true}, true
}

func (b *circuitBreaker) complete(permit breakerPermit, failed bool) {
	b.mu.Lock()
	defer b.mu.Unlock()

	if permit.generation != b.generation {
		return
	}
	if permit.halfOpen {
		b.halfOpen = false
		if failed {
			b.failures = b.threshold
			b.openUntil = time.Now().Add(b.cooldown)
			b.generation++
			slog.Default().Warn("provider circuit breaker opened", "failures", b.failures, "cooldown", b.cooldown.String())
			return
		}
		b.failures = 0
		b.openUntil = time.Time{}
		b.generation++
		return
	}
	if !failed {
		b.failures = 0
		return
	}
	b.failures++
	if b.failures >= b.threshold {
		b.openUntil = time.Now().Add(b.cooldown)
		b.generation++
		slog.Default().Warn("provider circuit breaker opened", "failures", b.failures, "cooldown", b.cooldown.String())
	}
}

func (c *httpClient) Forecast(ctx context.Context, city string) (Forecast, error) {
	var lastErr error
	for attempt := 0; attempt <= c.retryMax; attempt++ {
		forecast, err := c.fetch(ctx, city)
		if err == nil {
			return forecast, nil
		}
		if errors.Is(err, ErrNotFound) || errors.Is(err, errCircuitOpen) || !errors.Is(err, ErrUnavailable) {
			return Forecast{}, err
		}
		lastErr = err
		if attempt == c.retryMax {
			break
		}
		if err := waitContext(ctx, retryDelay(attempt)); err != nil {
			return Forecast{}, unavailable(err)
		}
	}
	return Forecast{}, lastErr
}

func (c *httpClient) fetch(ctx context.Context, city string) (Forecast, error) {
	if err := ctx.Err(); err != nil {
		return Forecast{}, unavailable(err)
	}
	select {
	case c.semaphore <- struct{}{}:
	case <-ctx.Done():
		return Forecast{}, unavailable(ctx.Err())
	}
	defer func() { <-c.semaphore }()

	permit, allowed := c.breaker.allow()
	if !allowed {
		return Forecast{}, errors.Join(ErrUnavailable, errCircuitOpen)
	}

	forecast, err := c.request(ctx, city)
	c.breaker.complete(permit, errors.Is(err, ErrUnavailable))
	return forecast, err
}

func (c *httpClient) request(ctx context.Context, city string) (Forecast, error) {
	endpoint, err := url.Parse(c.baseURL)
	if err != nil || endpoint.Scheme == "" || endpoint.Host == "" {
		return Forecast{}, fmt.Errorf("invalid provider URL %q", c.baseURL)
	}
	endpoint.Path = strings.TrimRight(endpoint.Path, "/") + "/forecast"
	endpoint.RawPath = ""
	query := endpoint.Query()
	query.Set("city", city)
	endpoint.RawQuery = query.Encode()

	attemptCtx, cancel := context.WithTimeout(ctx, c.timeout)
	defer cancel()
	request, err := http.NewRequestWithContext(attemptCtx, http.MethodGet, endpoint.String(), nil)
	if err != nil {
		return Forecast{}, fmt.Errorf("create provider request: %w", err)
	}
	request.Header.Set("Accept", "application/json")

	response, err := c.httpClient.Do(request)
	if err != nil {
		return Forecast{}, unavailable(err)
	}
	defer func() { _ = response.Body.Close() }()

	switch {
	case response.StatusCode == http.StatusNotFound:
		return Forecast{}, ErrNotFound
	case response.StatusCode >= http.StatusInternalServerError && response.StatusCode <= 599:
		return Forecast{}, unavailable(fmt.Errorf("provider returned HTTP %d", response.StatusCode))
	case response.StatusCode < 200 || response.StatusCode >= 300:
		return Forecast{}, fmt.Errorf("provider returned HTTP %d", response.StatusCode)
	}

	var forecast Forecast
	decoder := json.NewDecoder(io.LimitReader(response.Body, 1<<20))
	if err := decoder.Decode(&forecast); err != nil {
		return Forecast{}, fmt.Errorf("decode provider response: %w", err)
	}
	if forecast.City == "" {
		return Forecast{}, errors.New("provider response has no city")
	}
	return forecast, nil
}

func unavailable(err error) error {
	return fmt.Errorf("%w: %v", ErrUnavailable, err)
}

func waitContext(ctx context.Context, delay time.Duration) error {
	timer := time.NewTimer(delay)
	defer timer.Stop()
	select {
	case <-timer.C:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

func retryDelay(attempt int) time.Duration {
	base := 50 * time.Millisecond
	for i := 0; i < attempt && base < 800*time.Millisecond; i++ {
		base *= 2
	}
	return base/2 + time.Duration(rand.Int64N(int64(base)))
}
