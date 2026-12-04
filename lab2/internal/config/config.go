package config

import (
	"fmt"
	"log/slog"
	"net"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

type Config struct {
	HTTPAddr           string
	ProviderURL        string
	RequestBudget      time.Duration
	ProviderTimeout    time.Duration
	RetryMax           int
	ProviderConcurrency int
	BreakerFailures    int
	BreakerCooldown    time.Duration
	CacheTTL           time.Duration
	LogLevel           slog.Level
}

func Load() (Config, error) {
	lookup := os.LookupEnv
	addr := value(lookup, "HTTP_ADDR", ":8080")
	if err := validateAddr(addr); err != nil {
		return Config{}, fmt.Errorf("HTTP_ADDR: %w", err)
	}

	providerURL := value(lookup, "PROVIDER_URL", "http://localhost:9090")
	if err := validateURL(providerURL); err != nil {
		return Config{}, fmt.Errorf("PROVIDER_URL: %w", err)
	}

	budget, err := duration(lookup, "REQUEST_BUDGET", "2s")
	if err != nil {
		return Config{}, err
	}
	providerTimeout, err := duration(lookup, "PROVIDER_TIMEOUT", "300ms")
	if err != nil {
		return Config{}, err
	}
	if providerTimeout > budget {
		return Config{}, fmt.Errorf("PROVIDER_TIMEOUT: must not exceed REQUEST_BUDGET")
	}

	retryMax, err := integer(lookup, "RETRY_MAX", "2", 0)
	if err != nil {
		return Config{}, err
	}
	concurrency, err := integer(lookup, "PROVIDER_CONCURRENCY", "8", 1)
	if err != nil {
		return Config{}, err
	}
	breakerFailures, err := integer(lookup, "BREAKER_FAILURES", "5", 1)
	if err != nil {
		return Config{}, err
	}
	breakerCooldown, err := duration(lookup, "BREAKER_COOLDOWN", "3s")
	if err != nil {
		return Config{}, err
	}
	cacheTTL, err := duration(lookup, "CACHE_TTL", "60s")
	if err != nil {
		return Config{}, err
	}
	logLevel, err := parseLogLevel(value(lookup, "LOG_LEVEL", "info"))
	if err != nil {
		return Config{}, fmt.Errorf("LOG_LEVEL: %w", err)
	}

	return Config{
		HTTPAddr:            addr,
		ProviderURL:         strings.TrimRight(providerURL, "/"),
		RequestBudget:       budget,
		ProviderTimeout:     providerTimeout,
		RetryMax:            retryMax,
		ProviderConcurrency: concurrency,
		BreakerFailures:     breakerFailures,
		BreakerCooldown:     breakerCooldown,
		CacheTTL:            cacheTTL,
		LogLevel:            logLevel,
	}, nil
}

func value(lookup func(string) (string, bool), name, fallback string) string {
	if v, ok := lookup(name); ok {
		return v
	}
	return fallback
}

func duration(lookup func(string) (string, bool), name, fallback string) (time.Duration, error) {
	raw := value(lookup, name, fallback)
	parsed, err := time.ParseDuration(raw)
	if err != nil || parsed <= 0 {
		return 0, fmt.Errorf("%s: expected a positive duration, got %q", name, raw)
	}
	return parsed, nil
}

func integer(lookup func(string) (string, bool), name, fallback string, minimum int) (int, error) {
	raw := value(lookup, name, fallback)
	parsed, err := strconv.Atoi(raw)
	if err != nil || parsed < minimum {
		return 0, fmt.Errorf("%s: expected an integer >= %d, got %q", name, minimum, raw)
	}
	return parsed, nil
}

func validateAddr(addr string) error {
	if addr == "" || strings.TrimSpace(addr) != addr {
		return fmt.Errorf("expected a listen address such as :8080")
	}
	_, rawPort, err := net.SplitHostPort(addr)
	if err != nil {
		return fmt.Errorf("expected a listen address such as :8080: %w", err)
	}
	port, err := strconv.Atoi(rawPort)
	if err != nil || port < 1 || port > 65535 {
		return fmt.Errorf("port must be between 1 and 65535")
	}
	return nil
}

func validateURL(raw string) error {
	parsed, err := url.Parse(raw)
	if raw == "" || strings.TrimSpace(raw) != raw || err != nil || !parsed.IsAbs() || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" || parsed.Hostname() == "" {
		return fmt.Errorf("expected an absolute http or https URL with a host")
	}
	return nil
}

func parseLogLevel(raw string) (slog.Level, error) {
	switch raw {
	case "debug":
		return slog.LevelDebug, nil
	case "info":
		return slog.LevelInfo, nil
	case "warn":
		return slog.LevelWarn, nil
	case "error":
		return slog.LevelError, nil
	default:
		return 0, fmt.Errorf("expected debug, info, warn, or error, got %q", raw)
	}
}
