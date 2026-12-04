package config

import (
	"fmt"
	"log/slog"
	"net"
	"os"
	"strconv"
	"strings"
	"time"
)

type Config struct {
	HTTPAddr        string
	DatabaseURL     string
	KafkaBrokers    []string
	KafkaTopic      string
	RelayInterval   time.Duration
	RelayBatch      int
	IdempotencyTTL  time.Duration
	ShutdownTimeout time.Duration
	LogLevel        slog.Level
}

func Load() (Config, error) {
	lookup := os.LookupEnv
	addr := value(lookup, "HTTP_ADDR", ":8080")
	if err := validateAddr(addr); err != nil {
		return Config{}, fmt.Errorf("HTTP_ADDR: %w", err)
	}

	databaseURL := value(lookup, "DATABASE_URL", "")
	if strings.TrimSpace(databaseURL) == "" {
		return Config{}, fmt.Errorf("DATABASE_URL: is required")
	}
	brokersRaw := value(lookup, "KAFKA_BROKERS", "")
	if strings.TrimSpace(brokersRaw) == "" {
		return Config{}, fmt.Errorf("KAFKA_BROKERS: is required")
	}
	brokers := strings.Split(brokersRaw, ",")
	for i := range brokers {
		brokers[i] = strings.TrimSpace(brokers[i])
		if brokers[i] == "" {
			return Config{}, fmt.Errorf("KAFKA_BROKERS: contains an empty broker address")
		}
	}

	topic := value(lookup, "KAFKA_TOPIC", "charges")
	if strings.TrimSpace(topic) == "" {
		return Config{}, fmt.Errorf("KAFKA_TOPIC: must not be empty")
	}
	relayInterval, err := duration(lookup, "RELAY_INTERVAL", "200ms")
	if err != nil {
		return Config{}, err
	}
	relayBatch, err := integer(lookup, "RELAY_BATCH", "100", 1)
	if err != nil {
		return Config{}, err
	}
	idempotencyTTL, err := duration(lookup, "IDEMPOTENCY_TTL", "24h")
	if err != nil {
		return Config{}, err
	}
	shutdownTimeout, err := duration(lookup, "SHUTDOWN_TIMEOUT", "5s")
	if err != nil {
		return Config{}, err
	}
	if shutdownTimeout >= 10*time.Second {
		return Config{}, fmt.Errorf("SHUTDOWN_TIMEOUT: must be less than Docker stop_grace_period of 10s")
	}
	level, err := parseLogLevel(value(lookup, "LOG_LEVEL", "info"))
	if err != nil {
		return Config{}, fmt.Errorf("LOG_LEVEL: %w", err)
	}

	return Config{
		HTTPAddr:        addr,
		DatabaseURL:     databaseURL,
		KafkaBrokers:    brokers,
		KafkaTopic:      topic,
		RelayInterval:   relayInterval,
		RelayBatch:      relayBatch,
		IdempotencyTTL:  idempotencyTTL,
		ShutdownTimeout: shutdownTimeout,
		LogLevel:        level,
	}, nil
}

func value(lookup func(string) (string, bool), name, fallback string) string {
	if result, ok := lookup(name); ok {
		return result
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
