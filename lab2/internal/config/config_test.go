package config

import (
	"log/slog"
	"os"
	"testing"
	"time"
)

func TestLoadDefaults(t *testing.T) {
	clearConfigEnv(t)
	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.HTTPAddr != ":8080" || cfg.ProviderURL != "http://localhost:9090" {
		t.Fatalf("unexpected addresses: %+v", cfg)
	}
	if cfg.RequestBudget != 2*time.Second || cfg.ProviderTimeout != 300*time.Millisecond {
		t.Fatalf("unexpected timeouts: %+v", cfg)
	}
	if cfg.RetryMax != 2 || cfg.ProviderConcurrency != 8 || cfg.BreakerFailures != 5 {
		t.Fatalf("unexpected integer defaults: %+v", cfg)
	}
	if cfg.BreakerCooldown != 3*time.Second || cfg.CacheTTL != time.Minute || cfg.LogLevel != slog.LevelInfo {
		t.Fatalf("unexpected remaining defaults: %+v", cfg)
	}
}

func TestLoadCustomConfiguration(t *testing.T) {
	clearConfigEnv(t)
	t.Setenv("HTTP_ADDR", ":8181")
	t.Setenv("PROVIDER_URL", "https://weather.example/api/")
	t.Setenv("REQUEST_BUDGET", "3s")
	t.Setenv("PROVIDER_TIMEOUT", "1s")
	t.Setenv("RETRY_MAX", "0")
	t.Setenv("PROVIDER_CONCURRENCY", "4")
	t.Setenv("BREAKER_FAILURES", "2")
	t.Setenv("BREAKER_COOLDOWN", "5s")
	t.Setenv("CACHE_TTL", "30s")
	t.Setenv("LOG_LEVEL", "debug")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.HTTPAddr != ":8181" || cfg.ProviderURL != "https://weather.example/api" || cfg.RequestBudget != 3*time.Second || cfg.ProviderTimeout != time.Second {
		t.Fatalf("unexpected custom settings: %+v", cfg)
	}
	if cfg.RetryMax != 0 || cfg.ProviderConcurrency != 4 || cfg.BreakerFailures != 2 || cfg.BreakerCooldown != 5*time.Second || cfg.CacheTTL != 30*time.Second || cfg.LogLevel != slog.LevelDebug {
		t.Fatalf("unexpected custom settings: %+v", cfg)
	}
}

func TestLoadRejectsInvalidConfiguration(t *testing.T) {
	tests := []struct {
		name  string
		key   string
		value string
	}{
		{name: "bad address", key: "HTTP_ADDR", value: "localhost"},
		{name: "bad URL", key: "PROVIDER_URL", value: "/forecast"},
		{name: "bad budget", key: "REQUEST_BUDGET", value: "soon"},
		{name: "zero provider timeout", key: "PROVIDER_TIMEOUT", value: "0s"},
		{name: "timeout exceeds budget", key: "PROVIDER_TIMEOUT", value: "3s"},
		{name: "negative retries", key: "RETRY_MAX", value: "-1"},
		{name: "zero concurrency", key: "PROVIDER_CONCURRENCY", value: "0"},
		{name: "zero breaker threshold", key: "BREAKER_FAILURES", value: "0"},
		{name: "bad cooldown", key: "BREAKER_COOLDOWN", value: "0s"},
		{name: "bad cache ttl", key: "CACHE_TTL", value: "-1s"},
		{name: "bad log level", key: "LOG_LEVEL", value: "trace"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			clearConfigEnv(t)
			t.Setenv(tt.key, tt.value)
			if _, err := Load(); err == nil {
				t.Fatalf("Load accepted %s=%q", tt.key, tt.value)
			}
		})
	}
}

func clearConfigEnv(t *testing.T) {
	t.Helper()
	for _, key := range []string{"HTTP_ADDR", "PROVIDER_URL", "REQUEST_BUDGET", "PROVIDER_TIMEOUT", "RETRY_MAX", "PROVIDER_CONCURRENCY", "BREAKER_FAILURES", "BREAKER_COOLDOWN", "CACHE_TTL", "LOG_LEVEL"} {
		old, existed := os.LookupEnv(key)
		if err := os.Unsetenv(key); err != nil {
			t.Fatalf("Unsetenv(%q): %v", key, err)
		}
		t.Cleanup(func() {
			if existed {
				_ = os.Setenv(key, old)
			} else {
				_ = os.Unsetenv(key)
			}
		})
	}
}
