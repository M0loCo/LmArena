package config

import (
	"log/slog"
	"testing"
	"time"
)

func TestLoadDefaults(t *testing.T) {
	setRequired(t)
	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.HTTPAddr != ":8080" || cfg.DatabaseURL != "postgres://user:pass@localhost/db" {
		t.Fatalf("unexpected connection settings: %+v", cfg)
	}
	if len(cfg.KafkaBrokers) != 1 || cfg.KafkaBrokers[0] != "localhost:9092" || cfg.KafkaTopic != "charges" {
		t.Fatalf("unexpected broker settings: %+v", cfg)
	}
	if cfg.RelayInterval != 200*time.Millisecond || cfg.RelayBatch != 100 || cfg.IdempotencyTTL != 24*time.Hour || cfg.ShutdownTimeout != 5*time.Second || cfg.LogLevel != slog.LevelInfo {
		t.Fatalf("unexpected defaults: %+v", cfg)
	}
}

func TestLoadCustomConfiguration(t *testing.T) {
	setRequired(t)
	t.Setenv("HTTP_ADDR", ":8181")
	t.Setenv("KAFKA_BROKERS", "kafka-1:9092, kafka-2:9092")
	t.Setenv("KAFKA_TOPIC", "billing-events")
	t.Setenv("RELAY_INTERVAL", "1s")
	t.Setenv("RELAY_BATCH", "12")
	t.Setenv("IDEMPOTENCY_TTL", "48h")
	t.Setenv("SHUTDOWN_TIMEOUT", "4s")
	t.Setenv("LOG_LEVEL", "debug")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.HTTPAddr != ":8181" || len(cfg.KafkaBrokers) != 2 || cfg.KafkaBrokers[1] != "kafka-2:9092" || cfg.KafkaTopic != "billing-events" {
		t.Fatalf("unexpected custom broker settings: %+v", cfg)
	}
	if cfg.RelayInterval != time.Second || cfg.RelayBatch != 12 || cfg.IdempotencyTTL != 48*time.Hour || cfg.ShutdownTimeout != 4*time.Second || cfg.LogLevel != slog.LevelDebug {
		t.Fatalf("unexpected custom values: %+v", cfg)
	}
}

func TestLoadRejectsInvalidValues(t *testing.T) {
	tests := []struct {
		name  string
		key   string
		value string
	}{
		{name: "invalid listen address", key: "HTTP_ADDR", value: "localhost"},
		{name: "missing database URL", key: "DATABASE_URL", value: ""},
		{name: "missing brokers", key: "KAFKA_BROKERS", value: ""},
		{name: "empty broker", key: "KAFKA_BROKERS", value: "kafka:9092,"},
		{name: "empty topic", key: "KAFKA_TOPIC", value: " "},
		{name: "invalid relay interval", key: "RELAY_INTERVAL", value: "soon"},
		{name: "zero batch", key: "RELAY_BATCH", value: "0"},
		{name: "invalid idempotency ttl", key: "IDEMPOTENCY_TTL", value: "-1h"},
		{name: "shutdown too long", key: "SHUTDOWN_TIMEOUT", value: "10s"},
		{name: "invalid log level", key: "LOG_LEVEL", value: "trace"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			setRequired(t)
			t.Setenv(tt.key, tt.value)
			if _, err := Load(); err == nil {
				t.Fatalf("Load accepted %s=%q", tt.key, tt.value)
			}
		})
	}
}

func setRequired(t *testing.T) {
	t.Helper()
	t.Setenv("HTTP_ADDR", ":8080")
	t.Setenv("DATABASE_URL", "postgres://user:pass@localhost/db")
	t.Setenv("KAFKA_BROKERS", "localhost:9092")
	t.Setenv("KAFKA_TOPIC", "charges")
	t.Setenv("RELAY_INTERVAL", "200ms")
	t.Setenv("RELAY_BATCH", "100")
	t.Setenv("IDEMPOTENCY_TTL", "24h")
	t.Setenv("SHUTDOWN_TIMEOUT", "5s")
	t.Setenv("LOG_LEVEL", "info")
}
