// Package config читает и проверяет конфигурацию сервиса из переменных окружения.
package config

import (
	"fmt"
	"log/slog"
	"net"
	"net/url"
	"os"
	"strconv"
	"strings"
)

// Config содержит все настройки HTTP-сервиса.
type Config struct {
	HTTPAddr  string
	BaseURL   string
	CodeLength int
	LogLevel  slog.Level
}

// Load читает настройки из окружения процесса.
func Load() (Config, error) {
	return LoadFrom(os.LookupEnv)
}

// LoadFrom читает и валидирует конфигурацию с помощью lookup. Функция выделена
// отдельно, чтобы тестировать конфигурацию, не меняя глобальное окружение.
func LoadFrom(lookup func(string) (string, bool)) (Config, error) {
	addr := valueOrDefault(lookup, "HTTP_ADDR", ":8080")
	if err := validateHTTPAddr(addr); err != nil {
		return Config{}, fmt.Errorf("HTTP_ADDR: %w", err)
	}

	baseURL := valueOrDefault(lookup, "BASE_URL", "http://localhost:8080")
	canonicalBaseURL, err := validateBaseURL(baseURL)
	if err != nil {
		return Config{}, fmt.Errorf("BASE_URL: %w", err)
	}

	codeLengthRaw := valueOrDefault(lookup, "CODE_LENGTH", "7")
	codeLength, err := strconv.Atoi(codeLengthRaw)
	if err != nil || codeLength < 1 {
		return Config{}, fmt.Errorf("CODE_LENGTH: ожидается целое число не меньше 1, получено %q", codeLengthRaw)
	}

	levelRaw := valueOrDefault(lookup, "LOG_LEVEL", "info")
	level, ok := parseLogLevel(levelRaw)
	if !ok {
		return Config{}, fmt.Errorf("LOG_LEVEL: допустимы debug, info, warn или error, получено %q", levelRaw)
	}

	return Config{
		HTTPAddr:   addr,
		BaseURL:    canonicalBaseURL,
		CodeLength: codeLength,
		LogLevel:   level,
	}, nil
}

func valueOrDefault(lookup func(string) (string, bool), key, fallback string) string {
	if value, ok := lookup(key); ok {
		return value
	}
	return fallback
}

func validateHTTPAddr(addr string) error {
	if strings.TrimSpace(addr) != addr || addr == "" {
		return fmt.Errorf("ожидается адрес вида :8080 или host:8080, получено %q", addr)
	}
	_, port, err := net.SplitHostPort(addr)
	if err != nil {
		return fmt.Errorf("ожидается адрес вида :8080 или host:8080: %w", err)
	}
	portNumber, err := strconv.Atoi(port)
	if err != nil || portNumber < 1 || portNumber > 65535 {
		return fmt.Errorf("порт должен быть целым числом от 1 до 65535, получено %q", port)
	}
	return nil
}

func validateBaseURL(raw string) (string, error) {
	if raw == "" || strings.TrimSpace(raw) != raw {
		return "", fmt.Errorf("ожидается абсолютный URL со схемой и хостом, получено %q", raw)
	}
	parsed, err := url.Parse(raw)
	if err != nil {
		return "", fmt.Errorf("некорректный URL %q: %w", raw, err)
	}
	if !parsed.IsAbs() || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" || parsed.Hostname() == "" {
		return "", fmt.Errorf("ожидается абсолютный HTTP(S) URL с хостом, получено %q", raw)
	}
	return strings.TrimRight(raw, "/"), nil
}

func parseLogLevel(raw string) (slog.Level, bool) {
	switch raw {
	case "debug":
		return slog.LevelDebug, true
	case "info":
		return slog.LevelInfo, true
	case "warn":
		return slog.LevelWarn, true
	case "error":
		return slog.LevelError, true
	default:
		return 0, false
	}
}
