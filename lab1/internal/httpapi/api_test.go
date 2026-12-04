package httpapi

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"urlshortener/internal/storage"
)

func TestCreateLinkAndRedirect(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logs, &slog.HandlerOptions{Level: slog.LevelInfo}))
	handler := NewHandler(storage.New(), "http://localhost:8080/", 7, logger)

	request := httptest.NewRequest(http.MethodPost, "/links", strings.NewReader(`{"url":"https://example.com/a"}`))
	request.Header.Set("Content-Type", "application/json")
	created := httptest.NewRecorder()
	handler.ServeHTTP(created, request)

	if created.Code != http.StatusCreated {
		t.Fatalf("POST status = %d, body %s", created.Code, created.Body)
	}
	var response createLinkResponse
	if err := json.Unmarshal(created.Body.Bytes(), &response); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if len(response.Code) != 7 {
		t.Fatalf("code length = %d, want 7", len(response.Code))
	}
	if response.ShortURL != "http://localhost:8080/r/"+response.Code {
		t.Fatalf("short_url = %q", response.ShortURL)
	}
	for _, char := range response.Code {
		if !strings.ContainsRune(codeAlphabet, char) {
			t.Fatalf("code contains character outside alphabet: %q", char)
		}
	}

	redirectRequest := httptest.NewRequest(http.MethodGet, "/r/"+response.Code, nil)
	redirect := httptest.NewRecorder()
	handler.ServeHTTP(redirect, redirectRequest)
	if redirect.Code != http.StatusFound {
		t.Fatalf("GET status = %d, want 302", redirect.Code)
	}
	if got := redirect.Header().Get("Location"); got != "https://example.com/a" {
		t.Fatalf("Location = %q", got)
	}

	lines := strings.Split(strings.TrimSpace(logs.String()), "\n")
	if len(lines) != 2 {
		t.Fatalf("request log records = %d, want 2: %q", len(lines), logs.String())
	}
	for _, line := range lines {
		var fields map[string]any
		if err := json.Unmarshal([]byte(line), &fields); err != nil {
			t.Fatalf("log is not JSON: %v", err)
		}
		for _, key := range []string{"method", "path", "status", "duration_ms"} {
			if _, ok := fields[key]; !ok {
				t.Errorf("log misses %q: %v", key, fields)
			}
		}
	}
}

func TestCreateLinkRejectsInvalidBodyAndURL(t *testing.T) {
	tests := []struct {
		name string
		body string
	}{
		{name: "invalid JSON", body: "{"},
		{name: "empty URL", body: `{"url":""}`},
		{name: "relative URL", body: `{"url":"/relative"}`},
		{name: "wrong scheme", body: `{"url":"ftp://example.com"}`},
		{name: "multiple JSON values", body: `{"url":"https://example.com"} {}`},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			handler := NewHandler(storage.New(), "http://localhost:8080", 7, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
			request := httptest.NewRequest(http.MethodPost, "/links", strings.NewReader(tt.body))
			response := httptest.NewRecorder()
			handler.ServeHTTP(response, request)
			if response.Code != http.StatusBadRequest {
				t.Fatalf("status = %d, want 400; body=%s", response.Code, response.Body)
			}
			var body errorResponse
			if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil || body.Error == "" {
				t.Fatalf("expected JSON error response, body=%s, err=%v", response.Body, err)
			}
		})
	}
}

func TestRoutesReturnMethodAndNotFoundStatuses(t *testing.T) {
	handler := NewHandler(storage.New(), "http://localhost:8080", 7, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))

	methodRequest := httptest.NewRequest(http.MethodGet, "/links", nil)
	methodResponse := httptest.NewRecorder()
	handler.ServeHTTP(methodResponse, methodRequest)
	if methodResponse.Code != http.StatusMethodNotAllowed {
		t.Fatalf("GET /links status = %d, want 405", methodResponse.Code)
	}
	if methodResponse.Header().Get("Allow") == "" {
		t.Fatal("405 response has no Allow header")
	}

	notFoundRequest := httptest.NewRequest(http.MethodGet, "/r/missing", nil)
	notFoundResponse := httptest.NewRecorder()
	handler.ServeHTTP(notFoundResponse, notFoundRequest)
	if notFoundResponse.Code != http.StatusNotFound {
		t.Fatalf("unknown code status = %d, want 404", notFoundResponse.Code)
	}
}
