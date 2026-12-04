package config

import (
	"log/slog"
	"strings"
	"testing"
)

func TestLoadFromDefaults(t *testing.T) {
	cfg, err := LoadFrom(func(string) (string, bool) { return "", false })
	if err != nil {
		t.Fatalf("LoadFrom: %v", err)
	}
	if cfg.HTTPAddr != ":8080" || cfg.BaseURL != "http://localhost:8080" || cfg.CodeLength != 7 || cfg.LogLevel != slog.LevelInfo {
		t.Fatalf("неверные значения по умолчанию: %+v", cfg)
	}
}

func TestLoadFromCustomValuesAndTrimBaseURLSlash(t *testing.T) {
	values := map[string]string{
		"HTTP_ADDR":   "127.0.0.1:9090",
		"BASE_URL":    "https://short.example/",
		"CODE_LENGTH": "12",
		"LOG_LEVEL":   "debug",
	}
	cfg, err := LoadFrom(func(key string) (string, bool) {
		value, ok := values[key]
		return value, ok
	})
	if err != nil {
		t.Fatalf("LoadFrom: %v", err)
	}
	if cfg.HTTPAddr != "127.0.0.1:9090" || cfg.BaseURL != "https://short.example" || cfg.CodeLength != 12 || cfg.LogLevel != slog.LevelDebug {
		t.Fatalf("неверная конфигурация: %+v", cfg)
	}
}

func TestLoadFromRejectsInvalidValues(t *testing.T) {
	tests := []struct {
		name  string
		key   string
		value string
	}{
		{name: "empty address", key: "HTTP_ADDR", value: ""},
		{name: "invalid address", key: "HTTP_ADDR", value: "localhost"},
		{name: "relative base URL", key: "BASE_URL", value: "/short"},
		{name: "non-http scheme", key: "BASE_URL", value: "ftp://example.com"},
		{name: "base URL without host", key: "BASE_URL", value: "http:///path"},
		{name: "non-number length", key: "CODE_LENGTH", value: "many"},
		{name: "zero length", key: "CODE_LENGTH", value: "0"},
		{name: "unknown log level", key: "LOG_LEVEL", value: "trace"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			_, err := LoadFrom(func(key string) (string, bool) {
				if key == tt.key {
					return tt.value, true
				}
				return "", false
			})
			if err == nil {
				t.Fatal("ожидалась ошибка конфигурации")
			}
			if !strings.Contains(err.Error(), tt.key) {
				t.Fatalf("ошибка %q не называет переменную %s", err, tt.key)
			}
		})
	}
}
