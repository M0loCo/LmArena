// Package httpapi содержит HTTP-маршруты и обработчики сокращателя ссылок.
package httpapi

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"math/big"
	"net/http"
	"net/url"
	"strings"
	"time"

	"urlshortener/internal/storage"
)

const (
	maxRequestBody = 1 << 20
	maxSaveAttempts = 5
	codeAlphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
)

type createLinkRequest struct {
	URL string `json:"url"`
}

type createLinkResponse struct {
	Code     string `json:"code"`
	ShortURL string `json:"short_url"`
}

type errorResponse struct {
	Error string `json:"error"`
}

// NewHandler создаёт HTTP-обработчик с маршрутами POST /links и GET /r/{code}.
func NewHandler(store storage.Storage, baseURL string, codeLength int, logger *slog.Logger) http.Handler {
	if logger == nil {
		logger = slog.Default()
	}
	api := &api{store: store, baseURL: strings.TrimRight(baseURL, "/"), codeLength: codeLength}
	mux := http.NewServeMux()
	mux.HandleFunc("POST /links", api.createLink)
	mux.HandleFunc("GET /r/{code}", api.redirect)
	return requestLogger(logger, mux)
}

type api struct {
	store      storage.Storage
	baseURL    string
	codeLength int
}

func (a *api) createLink(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, maxRequestBody)
	decoder := json.NewDecoder(r.Body)
	var request createLinkRequest
	if err := decoder.Decode(&request); err != nil {
		writeError(w, http.StatusBadRequest, "тело запроса должно быть корректным JSON с полем url")
		return
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		writeError(w, http.StatusBadRequest, "тело запроса должно содержать только один JSON-объект")
		return
	}
	if !validURL(request.URL) {
		writeError(w, http.StatusBadRequest, "url должен быть абсолютной ссылкой с http или https")
		return
	}

	for attempt := 0; attempt < maxSaveAttempts; attempt++ {
		code, err := generateCode(a.codeLength)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "не удалось сгенерировать короткий код")
			return
		}
		err = a.store.Save(code, request.URL)
		if errors.Is(err, storage.ErrCodeTaken) {
			continue
		}
		if err != nil {
			writeError(w, http.StatusInternalServerError, "не удалось сохранить ссылку")
			return
		}

		writeJSON(w, http.StatusCreated, createLinkResponse{
			Code:     code,
			ShortURL: a.baseURL + "/r/" + code,
		})
		return
	}
	writeError(w, http.StatusInternalServerError, "не удалось подобрать свободный короткий код")
}

func (a *api) redirect(w http.ResponseWriter, r *http.Request) {
	originalURL, ok := a.store.Lookup(r.PathValue("code"))
	if !ok {
		writeError(w, http.StatusNotFound, "короткий код не найден")
		return
	}
	http.Redirect(w, r, originalURL, http.StatusFound)
}

func validURL(raw string) bool {
	if raw == "" || strings.TrimSpace(raw) != raw {
		return false
	}
	parsed, err := url.Parse(raw)
	if err != nil {
		return false
	}
	return parsed.IsAbs() && (parsed.Scheme == "http" || parsed.Scheme == "https") && parsed.Host != "" && parsed.Hostname() != ""
}

func generateCode(length int) (string, error) {
	var code strings.Builder
	code.Grow(length)
	alphabetLength := big.NewInt(int64(len(codeAlphabet)))
	for i := 0; i < length; i++ {
		index, err := rand.Int(rand.Reader, alphabetLength)
		if err != nil {
			return "", fmt.Errorf("случайный индекс: %w", err)
		}
		code.WriteByte(codeAlphabet[index.Int64()])
	}
	return code.String(), nil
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
			logger.Info("http request",
				"method", r.Method,
				"path", r.URL.Path,
				"status", status,
				"duration_ms", time.Since(started).Milliseconds(),
			)
		}()
		next.ServeHTTP(wrapped, r)
	})
}
