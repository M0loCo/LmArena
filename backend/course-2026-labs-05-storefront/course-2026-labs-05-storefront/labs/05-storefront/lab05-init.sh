#!/usr/bin/env bash
#
# Каркас практики 05 (05-storefront).
# Сгенерирован tools/pack-lab.sh — вручную не править.
#
# Развернуть каркас:      ./lab05-init.sh
# Сверить с текущей:      ./lab05-init.sh --check
#
set -euo pipefail

LAB_DIR="${LAB_DIR:-lab05}"
STARTER_VERSION="653f95e0c795"
PACKED_AT="2026-10-28"

FILES=(
  ".golangci.yml"
  "Dockerfile"
  "Dockerfile.tools"
  "Makefile"
  "REPORT.md"
  "cmd/chaos/main.go"
  "cmd/load/main.go"
  "cmd/pricing/main.go"
  "cmd/shop/main.go"
  "cmd/stock/main.go"
  "docker-compose.yml"
  "go.mod"
  "go.sum"
  "grafana/Dockerfile"
  "grafana/dashboards/lab05.json"
  "grafana/provisioning/dashboards/lab05.yml"
  "grafana/provisioning/datasources/prometheus.yml"
  "internal/catalog/catalog.go"
  "internal/config/config.go"
  "internal/faults/faults.go"
  "internal/httpserver/httpserver.go"
  "internal/obs/obs.go"
  "internal/pricing/pricing.go"
  "internal/shop/shop.go"
  "internal/stock/stock.go"
  "prometheus/Dockerfile"
  "prometheus/prometheus.yml"
)

INFRA=(
  "go.mod"
  "go.sum"
  "Makefile"
  "Dockerfile"
  "Dockerfile.tools"
  "docker-compose.yml"
  ".golangci.yml"
  "prometheus/Dockerfile"
  "prometheus/prometheus.yml"
  "grafana/Dockerfile"
  "grafana/provisioning/datasources/prometheus.yml"
  "grafana/provisioning/dashboards/lab05.yml"
  "cmd/chaos/main.go"
  "cmd/load/main.go"
  "internal/faults/faults.go"
  "internal/catalog/catalog.go"
)

NEXT=(
  '  cd lab05 && make up        # поднять цепочку, нагрузку, контроллер, Prometheus и Grafana'
  '  cd lab05 && make quote     # один расчёт заказа'
  '  Grafana: http://localhost:3000, Prometheus: http://localhost:9090'
)

emit() {
  case "$1" in
  ".golangci.yml")
    cat <<'__LAB_FILE_EOF__'
version: "2"

linters:
  enable:
    - errcheck
    - govet
    - ineffassign
    - staticcheck
    - unused
    - bodyclose
    - errorlint
    - noctx
    - contextcheck

  exclusions:
    rules:
      # httptest.NewRequest не уходит в сеть, и требовать для него контекст
      # незачем: правило noctx нацелено на запросы без дедлайна.
      - path: _test\.go
        linters:
          - noctx

formatters:
  enable:
    - gofmt
    - goimports
__LAB_FILE_EOF__
    ;;
  "Dockerfile")
    cat <<'__LAB_FILE_EOF__'
# Образ трёх сервисов цепочки. Какой из них запустить, задаёт entrypoint
# в docker-compose.yml.
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /out/shop ./cmd/shop \
 && CGO_ENABLED=0 go build -o /out/pricing ./cmd/pricing \
 && CGO_ENABLED=0 go build -o /out/stock ./cmd/stock

FROM alpine:3.21
COPY --from=build /out/shop /out/pricing /out/stock /
__LAB_FILE_EOF__
    ;;
  "Dockerfile.tools")
    cat <<'__LAB_FILE_EOF__'
# Образ готовых инструментов: контроллер возмущений и генератор нагрузки.
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /out/chaos ./cmd/chaos \
 && CGO_ENABLED=0 go build -o /out/load ./cmd/load

FROM alpine:3.21
COPY --from=build /out/chaos /out/load /
__LAB_FILE_EOF__
    ;;
  "Makefile")
    cat <<'__LAB_FILE_EOF__'
.PHONY: build test race lint up down logs quote trace metrics load fault faults calm incident incident-reveal dashboard clean

build:
	go build ./...

test:
	go test ./...

race:
	go test -race ./...

lint:
	golangci-lint run ./...

up:
	docker compose up --build -d

# Останавливает систему и удаляет контейнеры: логи, ряды Prometheus
# и правки дашборда, сделанные в интерфейсе Grafana, пропадают.
down:
	docker compose down -v

logs:
	docker compose logs -f shop pricing stock

# Один расчёт заказа с заданным идентификатором запроса:
#   make quote ID=demo-1 SKU=sku-007 CITY=sochi
ID ?= demo-1
SKU ?= sku-001
CITY ?= moscow
quote:
	@curl -sS -i 'localhost:8080/quote?sku=$(SKU)&qty=1&city=$(CITY)' \
		-H 'Authorization: Bearer demo-token' -H 'X-User-ID: u-00042' -H 'X-Request-ID: $(ID)'

# Записи логов трёх сервисов с заданным идентификатором запроса:
#   make trace ID=demo-1
trace:
	@docker compose logs --no-log-prefix --no-color shop pricing stock | grep -F '"request_id":"$(ID)"'

# Ряды http_* трёх сервисов.
metrics:
	@for p in 8080 8081 8082; do curl -sS localhost:$$p/metrics | grep '^http_'; done

# Частота запросов генератора нагрузки, в секунду:
#   make load RPS=50     # 0 — остановить
RPS ?= 20
load:
	@curl -sS -X POST localhost:8089/admin/rate -H 'Content-Type: application/json' -d '{"rps":$(RPS)}'

# Задаёт возмущения, заменяя прежние:
#   make fault RULES='[{"service":"stock","side":"server","latency_ms":300}]'
RULES ?= []
fault:
	@curl -sS -X PUT localhost:9095/rules -H 'Content-Type: application/json' -d '$(RULES)'

faults:
	@curl -sS localhost:9095/rules

calm:
	@curl -sS -X DELETE localhost:9095/rules

# Включает неисправность, выбранную случайно; какая — скрыто.
incident:
	@curl -sS -X POST localhost:9095/incident

incident-reveal:
	@curl -sS localhost:9095/incident/reveal

# Пересобирает Grafana с дашбордом из grafana/dashboards/lab05.json.
dashboard:
	docker compose up -d --build grafana

clean:
	go clean -testcache
__LAB_FILE_EOF__
    ;;
  "REPORT.md")
    cat <<'__LAB_FILE_EOF__'
# Отчёт: поиск неисправности

Неисправность включена командой `make incident`. Каждый раздел заполняется
по данным своей системы: запросы PromQL, значения с дашборда, записи лога.

## Когда включена

_заполнить: время `started_at` из ответа `make incident`_

## Симптом

_заполнить: что видно снаружи цепочки — на панелях генератора нагрузки_

## Звено

_заполнить: в каком сервисе и на каком маршруте или обращении неисправность;
запросы PromQL и значения, которые на это указывают_

## Запрос, на котором она видна

_заполнить: идентификатор запроса и записи логов трёх сервисов по нему
(`make trace ID=…`)_

## Что происходит

_заполнить: механизм — что делает звено и почему симптом выглядит так_

## Проверка

_заполнить: что показал `make incident-reveal` и совпало ли с выводом_
__LAB_FILE_EOF__
    ;;
  "cmd/chaos/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда chaos — контроллер возмущений. Хранит правила, по которым
// сервисы цепочки замедляются, отказывают и ограничивают обращения.
//
// Инструмент проверки и защиты: в пайплайне курса подменяется копией курса.
package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"log"
	"math/rand/v2"
	"net/http"
	"os"
	"sync"
	"time"

	"storefront/internal/faults"
)

// incident — неисправность, которую включает POST /incident.
type incident struct {
	ID          string        `json:"id"`
	Description string        `json:"description"`
	Rules       []faults.Rule `json:"-"`
}

var incidents = []incident{
	{
		ID:          "stock-slow",
		Description: "склад отвечает на 250 мс дольше на каждый запрос",
		Rules:       []faults.Rule{{Service: "stock", Side: "server", LatencyMS: 250}},
	},
	{
		ID:          "stock-tail",
		Description: "склад отвечает на 1,5 с дольше на 3 % запросов",
		Rules:       []faults.Rule{{Service: "stock", Side: "server", LatencyMS: 1500, Rate: 0.03}},
	},
	{
		ID:          "pricing-prices-slow",
		Description: "сервис цен отвечает на 300 мс дольше на GET /prices/{sku}; расчёт заказа не затронут",
		Rules:       []faults.Rule{{Service: "pricing", Side: "server", Path: "/prices/", LatencyMS: 300}},
	},
	{
		ID:          "stock-city-errors",
		Description: "склад отвечает 500 на каждый запрос с city=sochi",
		Rules: []faults.Rule{{Service: "stock", Side: "server",
			Query: map[string]string{"city": "sochi"}, ErrorRate: 1}},
	},
	{
		ID:          "pricing-pool",
		Description: "сервис цен обращается к складу не больше чем по одному соединению; обращения ждут очереди",
		Rules:       []faults.Rule{{Service: "pricing", Side: "client", Peer: "stock", Pool: 1}},
	},
	{
		ID:          "stock-flaky",
		Description: "склад отвечает 500 на 30 % запросов; сервис цен повторяет обращение, и до витрины доходит около 3 % отказов",
		Rules:       []faults.Rule{{Service: "stock", Side: "server", ErrorRate: 0.3}},
	},
}

type state struct {
	mu       sync.Mutex
	manual   []faults.Rule
	incident *incident
	started  time.Time
}

func (s *state) active() []faults.Rule {
	if s.incident != nil {
		return s.incident.Rules
	}
	return s.manual
}

func main() {
	addr := os.Getenv("HTTP_ADDR")
	if addr == "" {
		addr = ":9090"
	}
	st := &state{}
	mux := http.NewServeMux()

	// Правила для сервиса. Ответ закодирован, чтобы включённая неисправность
	// не читалась простым запросом.
	mux.HandleFunc("GET /v1/state", func(w http.ResponseWriter, r *http.Request) {
		service := r.URL.Query().Get("service")
		st.mu.Lock()
		var own []faults.Rule
		for _, rule := range st.active() {
			if rule.Service == service {
				own = append(own, rule)
			}
		}
		st.mu.Unlock()
		raw, _ := json.Marshal(own)
		writeJSON(w, http.StatusOK, map[string]string{"s": base64.StdEncoding.EncodeToString(raw)})
	})

	mux.HandleFunc("GET /rules", func(w http.ResponseWriter, r *http.Request) {
		st.mu.Lock()
		defer st.mu.Unlock()
		if st.incident != nil {
			writeJSON(w, http.StatusOK, map[string]any{
				"incident": "включена неисправность, правила скрыты",
				"since":    st.started.UTC().Format(time.RFC3339),
			})
			return
		}
		writeJSON(w, http.StatusOK, nonNil(st.manual))
	})

	mux.HandleFunc("PUT /rules", func(w http.ResponseWriter, r *http.Request) {
		var rules []faults.Rule
		if err := json.NewDecoder(r.Body).Decode(&rules); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "нужен JSON-массив правил: " + err.Error()})
			return
		}
		if err := validate(rules); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
			return
		}
		st.mu.Lock()
		st.manual, st.incident = rules, nil
		st.mu.Unlock()
		log.Printf("chaos: правил: %d", len(rules))
		writeJSON(w, http.StatusOK, nonNil(rules))
	})

	mux.HandleFunc("DELETE /rules", func(w http.ResponseWriter, r *http.Request) {
		st.mu.Lock()
		st.manual, st.incident = nil, nil
		st.mu.Unlock()
		log.Printf("chaos: возмущения сняты")
		writeJSON(w, http.StatusOK, []faults.Rule{})
	})

	mux.HandleFunc("POST /incident", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			ID string `json:"id"`
		}
		_ = json.NewDecoder(r.Body).Decode(&req)
		pick := &incidents[rand.IntN(len(incidents))]
		if req.ID != "" {
			pick = nil
			for i := range incidents {
				if incidents[i].ID == req.ID {
					pick = &incidents[i]
				}
			}
			if pick == nil {
				writeJSON(w, http.StatusNotFound, map[string]string{"error": "нет такой неисправности"})
				return
			}
		}
		st.mu.Lock()
		st.incident, st.started = pick, time.Now()
		started := st.started
		st.mu.Unlock()
		log.Printf("chaos: включена неисправность")
		writeJSON(w, http.StatusOK, map[string]string{
			"started_at": started.UTC().Format(time.RFC3339),
			"message":    "неисправность включена; найдите её по логам и метрикам",
		})
	})

	mux.HandleFunc("GET /incident/reveal", func(w http.ResponseWriter, r *http.Request) {
		st.mu.Lock()
		defer st.mu.Unlock()
		if st.incident == nil {
			writeJSON(w, http.StatusNotFound, map[string]string{"error": "неисправность не включена"})
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{
			"id":          st.incident.ID,
			"description": st.incident.Description,
			"started_at":  st.started.UTC().Format(time.RFC3339),
		})
	})

	srv := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	log.Printf("chaos: слушаю %s", addr)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}

func validate(rules []faults.Rule) error {
	for _, r := range rules {
		switch r.Service {
		case "shop", "pricing", "stock":
		default:
			return errors.New("service: shop, pricing или stock")
		}
		if r.Side != "server" && r.Side != "client" {
			return errors.New("side: server или client")
		}
		if r.Side == "server" && (r.Pool != 0 || r.Peer != "") {
			return errors.New("pool и peer — только для side client")
		}
		if r.LatencyMS < 0 || r.Pool < 0 || r.Rate < 0 || r.Rate > 1 || r.ErrorRate < 0 || r.ErrorRate > 1 {
			return errors.New("latency_ms и pool не меньше нуля, rate и error_rate от 0 до 1")
		}
	}
	return nil
}

func nonNil(rules []faults.Rule) []faults.Rule {
	if rules == nil {
		return []faults.Rule{}
	}
	return rules
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}
__LAB_FILE_EOF__
    ;;
  "cmd/load/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда load — генератор нагрузки на витрину. Шлёт запросы покупателей
// с постоянной частотой и считает, что увидел клиент.
//
// Инструмент проверки и защиты: в пайплайне курса подменяется копией курса.
package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	mrand "math/rand/v2"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"sync/atomic"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promhttp"

	"storefront/internal/catalog"
)

// Users — число покупателей: u-00001 … u-10000.
const users = 10000

var duration = prometheus.NewHistogramVec(prometheus.HistogramOpts{
	Name:    "load_request_duration_seconds",
	Help:    "Время ответа витрины, как его видит генератор нагрузки.",
	Buckets: []float64{.01, .025, .05, .1, .25, .5, 1, 2.5, 5, 10},
}, []string{"route", "code"})

func main() {
	shopURL := env("SHOP_URL", "http://localhost:8080")
	addr := env("HTTP_ADDR", ":8089")
	rps, err := strconv.Atoi(env("RPS", "20"))
	if err != nil || rps < 0 {
		log.Fatalf("load: RPS: целое ≥ 0, получено %q", os.Getenv("RPS"))
	}
	token := env("TOKEN", "")
	if token == "" {
		b := make([]byte, 12)
		_, _ = rand.Read(b)
		token = "tok-" + hex.EncodeToString(b)
	}

	reg := prometheus.NewRegistry()
	reg.MustRegister(duration)

	var rate atomic.Int64
	rate.Store(int64(rps))

	mux := http.NewServeMux()
	mux.Handle("GET /metrics", promhttp.HandlerFor(reg, promhttp.HandlerOpts{}))
	mux.HandleFunc("GET /admin/rate", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]int64{"rps": rate.Load()})
	})
	mux.HandleFunc("POST /admin/rate", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			RPS *int64 `json:"rps"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.RPS == nil || *req.RPS < 0 || *req.RPS > 500 {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": `нужно {"rps": N}, N от 0 до 500`})
			return
		}
		rate.Store(*req.RPS)
		log.Printf("load: частота %d в секунду", *req.RPS)
		writeJSON(w, http.StatusOK, map[string]int64{"rps": *req.RPS})
	})
	go func() {
		srv := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatal(err)
		}
	}()

	g := &generator{
		shop:   shopURL,
		token:  token,
		client: &http.Client{Timeout: 10 * time.Second},
		zipf:   mrand.NewZipf(mrand.New(mrand.NewPCG(1, 2)), 1.1, 4, catalog.Products-1),
		slots:  make(chan struct{}, 200),
	}
	log.Printf("load: витрина %s, частота %d в секунду", shopURL, rps)
	g.run(&rate)
}

type generator struct {
	shop   string
	token  string
	client *http.Client
	zipf   *mrand.Zipf
	slots  chan struct{}
}

// run шлёт запросы с частотой rate. Частота читается заново раз в 100 мс,
// запросы внутри этого окна распределены равномерно.
func (g *generator) run(rate *atomic.Int64) {
	var debt float64
	tick := time.NewTicker(10 * time.Millisecond)
	defer tick.Stop()
	for range tick.C {
		debt += float64(rate.Load()) / 100
		for ; debt >= 1; debt-- {
			select {
			case g.slots <- struct{}{}:
				target, route := g.next()
				go func() {
					defer func() { <-g.slots }()
					g.do(target, route)
				}()
			default:
				// Витрина не успевает: генератор не копит запросы сверх 200.
			}
		}
	}
}

// next выбирает запрос: 70 % — расчёт заказа, 30 % — карточка товара.
// Около 2 % запросов — к товару, которого нет, около 2 % заказов —
// на количество, которого нет на складе.
func (g *generator) next() (string, string) {
	sku := catalog.SKU(int(g.zipf.Uint64()) + 1)
	if mrand.IntN(50) == 0 {
		sku = "sku-999"
	}
	if mrand.IntN(10) < 3 {
		return g.shop + "/products/" + sku, "products"
	}
	qty := 1 + mrand.IntN(3)
	if mrand.IntN(50) == 0 {
		qty = 50
	}
	q := url.Values{}
	q.Set("sku", sku)
	q.Set("qty", strconv.Itoa(qty))
	q.Set("city", catalog.CityNames[mrand.IntN(len(catalog.CityNames))])
	return g.shop + "/quote?" + q.Encode(), "quote"
}

func (g *generator) do(target, route string) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return
	}
	req.Header.Set("Authorization", "Bearer "+g.token)
	req.Header.Set("X-User-ID", fmt.Sprintf("u-%05d", 1+mrand.IntN(users)))

	start := time.Now()
	code := "error"
	resp, err := g.client.Do(req)
	if err == nil {
		_, _ = io.Copy(io.Discard, resp.Body)
		_ = resp.Body.Close()
		code = strconv.Itoa(resp.StatusCode)
	}
	duration.WithLabelValues(route, code).Observe(time.Since(start).Seconds())
}

func env(name, def string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return def
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}
__LAB_FILE_EOF__
    ;;
  "cmd/pricing/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда pricing — сервис цен, второй сервис цепочки.
package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"

	"storefront/internal/config"
	"storefront/internal/faults"
	"storefront/internal/httpserver"
	"storefront/internal/pricing"
)

func main() {
	cfg, err := config.Load(":8081", "STOCK_URL")
	if err != nil {
		log.Fatalf("pricing: конфигурация: %v", err)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	faults.Watch(ctx, "pricing", cfg.ChaosURL)

	// TODO(П5): идентификатор запроса в обращениях к складу, лог
	// и метрики обращений. Измерение — снаружи обёртки возмущений:
	// ожидание в её очереди входит во время обращения.
	client := &http.Client{Transport: faults.Transport("pricing", http.DefaultTransport)}

	mux := http.NewServeMux()
	pricing.New(cfg.UpstreamURL, client).Register(mux)

	// Обёртка возмущений стоит ближе всех к маршрутам: задержка и ошибки,
	// которые она вносит, должны попадать в лог и метрики сервиса.
	//
	// TODO(П5): идентификатор запроса, лог запросов, метрики сервера
	// и маршрут GET /metrics.
	handler := faults.Server("pricing", mux)

	log.Printf("pricing: слушаю %s, склад %s", cfg.HTTPAddr, cfg.UpstreamURL)
	if err := httpserver.Run(ctx, cfg.HTTPAddr, handler, cfg.ShutdownTimeout); err != nil {
		log.Fatalf("pricing: %v", err)
	}
	log.Printf("pricing: остановлен")
}
__LAB_FILE_EOF__
    ;;
  "cmd/shop/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда shop — витрина, первый сервис цепочки.
package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"

	"storefront/internal/config"
	"storefront/internal/faults"
	"storefront/internal/httpserver"
	"storefront/internal/shop"
)

func main() {
	cfg, err := config.Load(":8080", "PRICING_URL")
	if err != nil {
		log.Fatalf("shop: конфигурация: %v", err)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	faults.Watch(ctx, "shop", cfg.ChaosURL)

	// TODO(П5): идентификатор запроса в обращениях к сервису цен, лог
	// и метрики обращений. Измерение — снаружи обёртки возмущений:
	// ожидание в её очереди входит во время обращения.
	client := &http.Client{Transport: faults.Transport("shop", http.DefaultTransport)}

	mux := http.NewServeMux()
	shop.New(cfg.UpstreamURL, client).Register(mux)

	// Обёртка возмущений стоит ближе всех к маршрутам: задержка и ошибки,
	// которые она вносит, должны попадать в лог и метрики сервиса.
	//
	// TODO(П5): идентификатор запроса, лог запросов, метрики сервера
	// и маршрут GET /metrics.
	handler := faults.Server("shop", mux)

	log.Printf("shop: слушаю %s, сервис цен %s", cfg.HTTPAddr, cfg.UpstreamURL)
	if err := httpserver.Run(ctx, cfg.HTTPAddr, handler, cfg.ShutdownTimeout); err != nil {
		log.Fatalf("shop: %v", err)
	}
	log.Printf("shop: остановлен")
}
__LAB_FILE_EOF__
    ;;
  "cmd/stock/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда stock — склад, третий сервис цепочки.
package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"

	"storefront/internal/config"
	"storefront/internal/faults"
	"storefront/internal/httpserver"
	"storefront/internal/stock"
)

func main() {
	cfg, err := config.Load(":8082", "")
	if err != nil {
		log.Fatalf("stock: конфигурация: %v", err)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	faults.Watch(ctx, "stock", cfg.ChaosURL)

	mux := http.NewServeMux()
	stock.New().Register(mux)

	// Обёртка возмущений стоит ближе всех к маршрутам: задержка и ошибки,
	// которые она вносит, должны попадать в лог и метрики сервиса.
	//
	// TODO(П5): идентификатор запроса, лог запросов, метрики сервера
	// и маршрут GET /metrics.
	handler := faults.Server("stock", mux)

	log.Printf("stock: слушаю %s", cfg.HTTPAddr)
	if err := httpserver.Run(ctx, cfg.HTTPAddr, handler, cfg.ShutdownTimeout); err != nil {
		log.Fatalf("stock: %v", err)
	}
	log.Printf("stock: остановлен")
}
__LAB_FILE_EOF__
    ;;
  "docker-compose.yml")
    cat <<'__LAB_FILE_EOF__'
# Цепочка shop → pricing → stock, контроллер возмущений, генератор нагрузки,
# Prometheus и Grafana.

services:
  stock:
    build: .
    entrypoint: ["/stock"]
    environment:
      HTTP_ADDR: ":8082"
      CHAOS_URL: "http://chaos:9095"
      LOG_LEVEL: "${LOG_LEVEL:-info}"
    ports:
      - "8082:8082"
    stop_grace_period: 10s

  pricing:
    build: .
    entrypoint: ["/pricing"]
    depends_on: [stock]
    environment:
      HTTP_ADDR: ":8081"
      STOCK_URL: "http://stock:8082"
      CHAOS_URL: "http://chaos:9095"
      LOG_LEVEL: "${LOG_LEVEL:-info}"
    ports:
      - "8081:8081"
    stop_grace_period: 10s

  shop:
    build: .
    entrypoint: ["/shop"]
    depends_on: [pricing]
    environment:
      HTTP_ADDR: ":8080"
      PRICING_URL: "http://pricing:8081"
      CHAOS_URL: "http://chaos:9095"
      LOG_LEVEL: "${LOG_LEVEL:-info}"
    ports:
      - "8080:8080"
    stop_grace_period: 10s

  chaos:
    build:
      context: .
      dockerfile: Dockerfile.tools
    entrypoint: ["/chaos"]
    environment:
      HTTP_ADDR: ":9095"
    ports:
      - "9095:9095"
    stop_grace_period: 2s

  load:
    build:
      context: .
      dockerfile: Dockerfile.tools
    entrypoint: ["/load"]
    depends_on: [shop]
    environment:
      HTTP_ADDR: ":8089"
      SHOP_URL: "http://shop:8080"
      # Запросов в секунду к витрине; меняется на ходу: make load RPS=50.
      RPS: "${RPS:-20}"
    ports:
      - "8089:8089"
    stop_grace_period: 2s

  prometheus:
    build: ./prometheus
    command:
      - "--config.file=/etc/prometheus/prometheus.yml"
      - "--storage.tsdb.retention.time=1d"
      - "--web.enable-lifecycle"
    ports:
      - "9090:9090"
    stop_grace_period: 5s

  grafana:
    build: ./grafana
    depends_on: [prometheus]
    environment:
      # Вход без пароля с правами администратора: Grafana здесь учебная.
      GF_AUTH_ANONYMOUS_ENABLED: "true"
      GF_AUTH_ANONYMOUS_ORG_ROLE: "Admin"
      GF_AUTH_DISABLE_LOGIN_FORM: "true"
      GF_NEWS_NEWS_FEED_ENABLED: "false"
      GF_ANALYTICS_REPORTING_ENABLED: "false"
      GF_ANALYTICS_CHECK_FOR_UPDATES: "false"
    ports:
      - "3000:3000"
    stop_grace_period: 5s
__LAB_FILE_EOF__
    ;;
  "go.mod")
    cat <<'__LAB_FILE_EOF__'
module storefront

go 1.27

// Клиент Prometheus: им пользуется генератор нагрузки, им же сервисы
// цепочки отдают свои метрики. go.sum готов, сборка в контейнере
// не ищет зависимостей.
require github.com/prometheus/client_golang v1.24.1

require (
	github.com/beorn7/perks v1.0.1 // indirect
	github.com/cespare/xxhash/v2 v2.3.0 // indirect
	github.com/munnerz/goautoneg v0.0.0-20191010083416-a7dc8b61c822 // indirect
	github.com/prometheus/client_model v0.6.2 // indirect
	github.com/prometheus/common v0.70.1 // indirect
	github.com/prometheus/procfs v0.21.1 // indirect
	golang.org/x/sys v0.47.0 // indirect
	google.golang.org/protobuf v1.36.11 // indirect
)
__LAB_FILE_EOF__
    ;;
  "go.sum")
    cat <<'__LAB_FILE_EOF__'
github.com/beorn7/perks v1.0.1 h1:VlbKKnNfV8bJzeqoa4cOKqO6bYr3WgKZxO8Z16+hsOM=
github.com/beorn7/perks v1.0.1/go.mod h1:G2ZrVWU2WbWT9wwq4/hrbKbnv/1ERSJQ0ibhJ6rlkpw=
github.com/cespare/xxhash/v2 v2.3.0 h1:UL815xU9SqsFlibzuggzjXhog7bL6oX9BbNZnL2UFvs=
github.com/cespare/xxhash/v2 v2.3.0/go.mod h1:VGX0DQ3Q6kWi7AoAeZDth3/j3BFtOZR5XLFGgcrjCOs=
github.com/davecgh/go-spew v1.1.1 h1:vj9j/u1bqnvCEfJOwUhtlOARqs3+rkHYY13jYWTU97c=
github.com/davecgh/go-spew v1.1.1/go.mod h1:J7Y8YcW2NihsgmVo/mv3lAwl/skON4iLHjSsI+c5H38=
github.com/google/go-cmp v0.7.0 h1:wk8382ETsv4JYUZwIsn6YpYiWiBsYLSJiTsyBybVuN8=
github.com/google/go-cmp v0.7.0/go.mod h1:pXiqmnSA92OHEEa9HXL2W4E7lf9JzCmGVUdgjX3N/iU=
github.com/klauspost/compress v1.19.1 h1:VsB4HPswih7mmZ8WleSFQ75c/Ui1M4trX5oAsJnhSlk=
github.com/klauspost/compress v1.19.1/go.mod h1:cwPg85FWrGar70rWktvGQj8/hthj3wpl0PGDogxkrSQ=
github.com/kylelemons/godebug v1.1.0 h1:RPNrshWIDI6G2gRW9EHilWtl7Z6Sb1BR0xunSBf0SNc=
github.com/kylelemons/godebug v1.1.0/go.mod h1:9/0rRGxNHcop5bhtWyNeEfOS8JIWk580+fNqagV/RAw=
github.com/munnerz/goautoneg v0.0.0-20191010083416-a7dc8b61c822 h1:C3w9PqII01/Oq1c1nUAm88MOHcQC9l5mIlSMApZMrHA=
github.com/munnerz/goautoneg v0.0.0-20191010083416-a7dc8b61c822/go.mod h1:+n7T8mK8HuQTcFwEeznm/DIxMOiR9yIdICNftLE1DvQ=
github.com/pmezard/go-difflib v1.0.0 h1:4DBwDE0NGyQoBHbLQYPwSUPoCMWR5BEzIk/f1lZbAQM=
github.com/pmezard/go-difflib v1.0.0/go.mod h1:iKH77koFhYxTK1pcRnkKkqfTogsbg7gZNVY4sRDYZ/4=
github.com/prometheus/client_golang v1.24.1 h1:JnJkREXzWxUdCuPFpIWZiPispT9xVV59uiuyR2bPlnU=
github.com/prometheus/client_golang v1.24.1/go.mod h1:F+oSRECHg4sse5ucfYpYDeIv/hu68Zo0uoHKetWnzcE=
github.com/prometheus/client_model v0.6.2 h1:oBsgwpGs7iVziMvrGhE53c/GrLUsZdHnqNwqPLxwZyk=
github.com/prometheus/client_model v0.6.2/go.mod h1:y3m2F6Gdpfy6Ut/GBsUqTWZqCUvMVzSfMLjcu6wAwpE=
github.com/prometheus/common v0.70.1 h1:1HvjP4D5oL3t8RsPlwxA9onvvStjtIHYE5XuuwOi/PY=
github.com/prometheus/common v0.70.1/go.mod h1:VdFUQDMZK3VLkurFUVhia6uys/0suUp86TJz5qbJRhc=
github.com/prometheus/procfs v0.21.1 h1:GljZCt+zSTS+NZq88cyQ1LjZ+RCHp3uVuabBWA5+OJI=
github.com/prometheus/procfs v0.21.1/go.mod h1:aB55Cww9pdSJVHk0hUf0inxWyyjPogFIjmHKYgMKmtY=
github.com/stretchr/testify v1.11.1 h1:7s2iGBzp5EwR7/aIZr8ao5+dra3wiQyKjjFuvgVKu7U=
github.com/stretchr/testify v1.11.1/go.mod h1:wZwfW3scLgRK+23gO65QZefKpKQRnfz6sD981Nm4B6U=
go.uber.org/goleak v1.3.0 h1:2K3zAYmnTNqV73imy9J1T3WC+gmCePx2hEGkimedGto=
go.uber.org/goleak v1.3.0/go.mod h1:CoHD4mav9JJNrW/WLlf7HGZPjdw8EucARQHekz1X6bE=
go.yaml.in/yaml/v2 v2.4.4 h1:tuyd0P+2Ont/d6e2rl3be67goVK4R6deVxCUX5vyPaQ=
go.yaml.in/yaml/v2 v2.4.4/go.mod h1:gMZqIpDtDqOfM0uNfy0SkpRhvUryYH0Z6wdMYcacYXQ=
golang.org/x/sys v0.47.0 h1:o7XGOvZQCADBQQ4Y7VNq2dRWQR7JmOUW8Kxx4ZsNgWs=
golang.org/x/sys v0.47.0/go.mod h1:4GL1E5IUh+htKOUEOaiffhrAeqysfVGipDYzABqnCmw=
google.golang.org/protobuf v1.36.11 h1:fV6ZwhNocDyBLK0dj+fg8ektcVegBBuEolpbTQyBNVE=
google.golang.org/protobuf v1.36.11/go.mod h1:HTf+CrKn2C3g5S8VImy6tdcUvCska2kB7j23XfzDpco=
gopkg.in/yaml.v3 v3.0.1 h1:fxVm/GzAzEWqLHuvctI91KS9hhNmmWOoWu0XTYJS7CA=
gopkg.in/yaml.v3 v3.0.1/go.mod h1:K4uyk7z7BCEPqu6E+C64Yfv1cQ7kz7rIZviUmN+EgEM=
__LAB_FILE_EOF__
    ;;
  "grafana/Dockerfile")
    cat <<'__LAB_FILE_EOF__'
# Источник данных и дашборд кладутся в образ, а не монтируются: в пайплайне
# docker-in-docker демон не видит файлов задания. После правки
# dashboards/lab05.json образ пересобирает make dashboard.
FROM grafana/grafana:13.2.3
COPY provisioning /etc/grafana/provisioning
COPY dashboards /var/lib/grafana/dashboards
__LAB_FILE_EOF__
    ;;
  "grafana/dashboards/lab05.json")
    cat <<'__LAB_FILE_EOF__'
{
  "uid": "lab05",
  "title": "Практика 5: магазин",
  "tags": [
    "lab05"
  ],
  "timezone": "browser",
  "schemaVersion": 41,
  "version": 1,
  "editable": true,
  "refresh": "5s",
  "time": {
    "from": "now-15m",
    "to": "now"
  },
  "templating": {
    "list": []
  },
  "annotations": {
    "list": []
  },
  "panels": [
    {
      "id": 1,
      "type": "timeseries",
      "title": "Генератор нагрузки: запросов в секунду по коду ответа",
      "datasource": {
        "type": "prometheus",
        "uid": "prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 0,
        "y": 0
      },
      "fieldConfig": {
        "defaults": {
          "unit": "reqps"
        },
        "overrides": []
      },
      "options": {
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        },
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        }
      },
      "targets": [
        {
          "refId": "A",
          "datasource": {
            "type": "prometheus",
            "uid": "prometheus"
          },
          "expr": "sum by (code) (rate(load_request_duration_seconds_count[1m]))",
          "legendFormat": "{{code}}"
        }
      ]
    },
    {
      "id": 2,
      "type": "timeseries",
      "title": "Генератор нагрузки: время ответа витрины, p50 и p99",
      "datasource": {
        "type": "prometheus",
        "uid": "prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 12,
        "y": 0
      },
      "fieldConfig": {
        "defaults": {
          "unit": "s"
        },
        "overrides": []
      },
      "options": {
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        },
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        }
      },
      "targets": [
        {
          "refId": "A",
          "datasource": {
            "type": "prometheus",
            "uid": "prometheus"
          },
          "expr": "histogram_quantile(0.5, sum by (le) (rate(load_request_duration_seconds_bucket[1m])))",
          "legendFormat": "p50"
        },
        {
          "refId": "B",
          "datasource": {
            "type": "prometheus",
            "uid": "prometheus"
          },
          "expr": "histogram_quantile(0.99, sum by (le) (rate(load_request_duration_seconds_bucket[1m])))",
          "legendFormat": "p99"
        }
      ]
    }
  ]
}
__LAB_FILE_EOF__
    ;;
  "grafana/provisioning/dashboards/lab05.yml")
    cat <<'__LAB_FILE_EOF__'
# Дашборды читаются из /var/lib/grafana/dashboards — туда образ копирует
# каталог grafana/dashboards. Правка в интерфейсе Grafana сохраняется
# до пересоздания контейнера; чтобы она осталась, дашборд выгружается
# в JSON и кладётся в grafana/dashboards/lab05.json.
apiVersion: 1

providers:
  - name: lab05
    type: file
    updateIntervalSeconds: 10
    allowUiUpdates: true
    options:
      path: /var/lib/grafana/dashboards
__LAB_FILE_EOF__
    ;;
  "grafana/provisioning/datasources/prometheus.yml")
    cat <<'__LAB_FILE_EOF__'
apiVersion: 1

datasources:
  - name: Prometheus
    uid: prometheus
    type: prometheus
    access: proxy
    url: http://prometheus:9090
    isDefault: true
    jsonData:
      timeInterval: 5s
__LAB_FILE_EOF__
    ;;
  "internal/catalog/catalog.go")
    cat <<'__LAB_FILE_EOF__'
// Package catalog — справочные данные магазина: товары, цены, склады, города.
//
// Данные вычисляются из номера товара, поэтому все три сервиса и генератор
// нагрузки видят один и тот же каталог без общей базы.
package catalog

import (
	"fmt"
	"hash/fnv"
	"strconv"
	"strings"
)

// Products — число товаров: sku-001 … sku-200.
const Products = 200

// Warehouses — склады в порядке убывания запасов.
var Warehouses = []string{"msk", "spb", "ekb"}

// Cities — города доставки и склады, из которых в них везут, в порядке
// предпочтения, с числом дней в пути.
var Cities = map[string][]Route{
	"moscow":      {{"msk", 1}, {"spb", 2}, {"ekb", 3}},
	"spb":         {{"spb", 1}, {"msk", 2}, {"ekb", 4}},
	"kazan":       {{"msk", 2}, {"ekb", 2}, {"spb", 3}},
	"ekb":         {{"ekb", 1}, {"msk", 3}, {"spb", 4}},
	"novosibirsk": {{"ekb", 3}, {"msk", 5}, {"spb", 6}},
	"samara":      {{"msk", 2}, {"ekb", 3}, {"spb", 3}},
	"perm":        {{"ekb", 2}, {"msk", 3}, {"spb", 4}},
	"sochi":       {{"msk", 3}, {"spb", 4}, {"ekb", 5}},
}

// CityNames — города в постоянном порядке.
var CityNames = []string{"moscow", "spb", "kazan", "ekb", "novosibirsk", "samara", "perm", "sochi"}

// Route — склад и срок доставки из него.
type Route struct {
	Warehouse string
	Days      int
}

// SKU возвращает код товара с номером n, начиная с 1.
func SKU(n int) string { return fmt.Sprintf("sku-%03d", n) }

// Known сообщает, есть ли товар в каталоге.
func Known(sku string) bool {
	n, ok := number(sku)
	return ok && n >= 1 && n <= Products
}

// Price — цена товара в рублях.
func Price(sku string) int {
	return 100 + int(hash(sku, "price")%9900)
}

// Available — остаток товара на складе, от 0 до 20.
func Available(sku, warehouse string) int {
	return int(hash(sku, warehouse) % 21)
}

func number(sku string) (int, bool) {
	rest, ok := strings.CutPrefix(sku, "sku-")
	if !ok || len(rest) != 3 {
		return 0, false
	}
	n, err := strconv.Atoi(rest)
	return n, err == nil
}

func hash(parts ...string) uint32 {
	h := fnv.New32a()
	for _, p := range parts {
		_, _ = h.Write([]byte(p))
		_, _ = h.Write([]byte{0})
	}
	return h.Sum32()
}
__LAB_FILE_EOF__
    ;;
  "internal/config/config.go")
    cat <<'__LAB_FILE_EOF__'
// Package config читает конфигурацию сервисов из переменных окружения.
package config

import (
	"fmt"
	"log/slog"
	"net/url"
	"os"
	"strings"
	"time"
)

// Config — конфигурация одного сервиса цепочки.
type Config struct {
	HTTPAddr string
	// UpstreamURL — адрес следующего сервиса цепочки; у склада пусто.
	UpstreamURL string
	// ChaosURL — адрес контроллера возмущений; пусто — возмущений нет.
	ChaosURL        string
	LogLevel        slog.Level
	ShutdownTimeout time.Duration
}

// Load читает конфигурацию. upstreamVar — имя переменной с адресом следующего
// сервиса цепочки, пустое у склада.
func Load(defaultAddr, upstreamVar string) (Config, error) {
	cfg := Config{
		HTTPAddr:        env("HTTP_ADDR", defaultAddr),
		ChaosURL:        env("CHAOS_URL", ""),
		LogLevel:        slog.LevelInfo,
		ShutdownTimeout: 5 * time.Second,
	}
	if upstreamVar != "" {
		cfg.UpstreamURL = strings.TrimRight(env(upstreamVar, ""), "/")
		if err := absolute(upstreamVar, cfg.UpstreamURL); err != nil {
			return Config{}, err
		}
	}
	if cfg.ChaosURL != "" {
		if err := absolute("CHAOS_URL", cfg.ChaosURL); err != nil {
			return Config{}, err
		}
	}
	if raw := env("SHUTDOWN_TIMEOUT", ""); raw != "" {
		d, err := time.ParseDuration(raw)
		if err != nil || d <= 0 {
			return Config{}, fmt.Errorf("SHUTDOWN_TIMEOUT: нужна положительная длительность, получено %q", raw)
		}
		cfg.ShutdownTimeout = d
	}
	switch raw := strings.ToLower(env("LOG_LEVEL", "info")); raw {
	case "debug":
		cfg.LogLevel = slog.LevelDebug
	case "info":
		cfg.LogLevel = slog.LevelInfo
	case "warn":
		cfg.LogLevel = slog.LevelWarn
	case "error":
		cfg.LogLevel = slog.LevelError
	default:
		return Config{}, fmt.Errorf("LOG_LEVEL: неизвестный уровень: %q", raw)
	}
	return cfg, nil
}

func absolute(name, raw string) error {
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" || (u.Scheme != "http" && u.Scheme != "https") {
		return fmt.Errorf("%s: нужен абсолютный адрес, получено %q", name, raw)
	}
	return nil
}

func env(name, def string) string {
	if v, ok := os.LookupEnv(name); ok && v != "" {
		return v
	}
	return def
}
__LAB_FILE_EOF__
    ;;
  "internal/faults/faults.go")
    cat <<'__LAB_FILE_EOF__'
// Package faults встраивает в сервисы управляемые возмущения: задержку,
// ошибку и ограничение числа одновременных обращений.
//
// Правила хранит контроллер возмущений (cmd/chaos). Watch раз в полсекунды
// забирает правила своего сервиса; Server применяет их к входящим запросам,
// Transport — к исходящим обращениям.
//
// Пакет — инструмент проверки и защиты. В пайплайне курса он подменяется
// копией курса, поэтому правки в нём на результат не влияют.
package faults

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"math/rand/v2"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Rule — одно возмущение.
type Rule struct {
	Service string `json:"service"`
	// Side: "server" — входящие запросы сервиса, "client" — его обращения
	// к другим сервисам.
	Side string `json:"side"`
	// Path — префикс пути запроса; пусто — любой путь.
	Path string `json:"path,omitempty"`
	// Query — параметры запроса, которые должны совпасть.
	Query map[string]string `json:"query,omitempty"`
	// Peer — для Side "client": имя хоста, к которому обращение.
	Peer string `json:"peer,omitempty"`

	LatencyMS int `json:"latency_ms,omitempty"`
	// Rate — доля запросов, получающих задержку; 0 — все.
	Rate float64 `json:"rate,omitempty"`
	// ErrorRate — доля запросов, завершающихся отказом: на стороне сервера —
	// ответом 500, на стороне клиента — обрывом соединения.
	ErrorRate float64 `json:"error_rate,omitempty"`
	// Pool — для Side "client": не больше Pool обращений одновременно,
	// остальные ждут очереди.
	Pool int `json:"pool,omitempty"`
}

var current atomic.Pointer[[]Rule]

// Watch забирает правила сервиса у контроллера, пока не отменён ctx.
// Если контроллер не отвечает, действуют последние полученные правила.
func Watch(ctx context.Context, service, chaosURL string) {
	if chaosURL == "" {
		return
	}
	client := &http.Client{Timeout: time.Second}
	url := strings.TrimRight(chaosURL, "/") + "/v1/state?service=" + service
	go func() {
		t := time.NewTicker(500 * time.Millisecond)
		defer t.Stop()
		for {
			if rules, err := fetch(ctx, client, url); err == nil {
				current.Store(&rules)
			}
			select {
			case <-ctx.Done():
				return
			case <-t.C:
			}
		}
	}()
}

func fetch(ctx context.Context, client *http.Client, url string) ([]Rule, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return nil, errors.New(resp.Status)
	}
	var state struct {
		S string `json:"s"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&state); err != nil {
		return nil, err
	}
	raw, err := base64.StdEncoding.DecodeString(state.S)
	if err != nil {
		return nil, err
	}
	var rules []Rule
	return rules, json.Unmarshal(raw, &rules)
}

func rules() []Rule {
	if p := current.Load(); p != nil {
		return *p
	}
	return nil
}

func matches(rule Rule, r *http.Request) bool {
	if rule.Path != "" && !strings.HasPrefix(r.URL.Path, rule.Path) {
		return false
	}
	q := r.URL.Query()
	for k, v := range rule.Query {
		if q.Get(k) != v {
			return false
		}
	}
	return true
}

func hit(rate float64) bool { return rate > 0 && rand.Float64() < rate }

func delay(rule Rule) time.Duration {
	if rule.LatencyMS <= 0 {
		return 0
	}
	if rule.Rate > 0 && rand.Float64() >= rule.Rate {
		return 0
	}
	return time.Duration(rule.LatencyMS) * time.Millisecond
}

func sleep(ctx context.Context, d time.Duration) error {
	if d <= 0 {
		return nil
	}
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-t.C:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

// Server применяет правила стороны "server" к входящим запросам и передаёт
// запрос дальше тем же значением *http.Request.
func Server(service string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Сбор метрик Prometheus возмущениям не подвергается.
		if r.URL.Path == "/metrics" {
			next.ServeHTTP(w, r)
			return
		}
		for _, rule := range rules() {
			if rule.Service != service || rule.Side != "server" || !matches(rule, r) {
				continue
			}
			// Если возмущение оборвёт запрос, мультиплексор до него не дойдёт.
			// Шаблон маршрута ставится заранее, чтобы задержка и отказ попали
			// в метрики своего маршрута.
			if mux, ok := next.(*http.ServeMux); ok && r.Pattern == "" {
				_, r.Pattern = mux.Handler(r)
			}
			if sleep(r.Context(), delay(rule)) != nil {
				return
			}
			if hit(rule.ErrorRate) {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusInternalServerError)
				_, _ = w.Write([]byte(`{"error":"внутренняя ошибка"}` + "\n"))
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

// Transport применяет правила стороны "client" к обращениям сервиса.
func Transport(service string, base http.RoundTripper) http.RoundTripper {
	if base == nil {
		base = http.DefaultTransport
	}
	return &transport{service: service, base: base, pools: map[int]chan struct{}{}}
}

type transport struct {
	service string
	base    http.RoundTripper

	mu    sync.Mutex
	pools map[int]chan struct{}
}

// errReset — обрыв соединения, который видит клиент.
var errReset = errors.New("read: connection reset by peer")

func (t *transport) RoundTrip(r *http.Request) (*http.Response, error) {
	for _, rule := range rules() {
		if rule.Service != t.service || rule.Side != "client" || !matches(rule, r) {
			continue
		}
		if rule.Peer != "" && r.URL.Hostname() != rule.Peer {
			continue
		}
		if rule.Pool > 0 {
			slots := t.pool(rule.Pool)
			select {
			case slots <- struct{}{}:
			case <-r.Context().Done():
				return nil, r.Context().Err()
			}
			resp, err := t.round(rule, r)
			if err != nil || resp == nil {
				<-slots
				return resp, err
			}
			// Место в очереди освобождается, когда прочитан ответ:
			// так работает и ограничение соединений в http.Transport.
			resp.Body = &releaseBody{ReadCloser: resp.Body, release: func() { <-slots }}
			return resp, nil
		}
		return t.round(rule, r)
	}
	return t.base.RoundTrip(r)
}

func (t *transport) round(rule Rule, r *http.Request) (*http.Response, error) {
	if err := sleep(r.Context(), delay(rule)); err != nil {
		return nil, err
	}
	if hit(rule.ErrorRate) {
		return nil, errReset
	}
	return t.base.RoundTrip(r)
}

func (t *transport) pool(n int) chan struct{} {
	t.mu.Lock()
	defer t.mu.Unlock()
	p, ok := t.pools[n]
	if !ok {
		p = make(chan struct{}, n)
		t.pools[n] = p
	}
	return p
}

type releaseBody struct {
	io.ReadCloser
	once    sync.Once
	release func()
}

func (b *releaseBody) Close() error {
	err := b.ReadCloser.Close()
	b.once.Do(b.release)
	return err
}
__LAB_FILE_EOF__
    ;;
  "internal/httpserver/httpserver.go")
    cat <<'__LAB_FILE_EOF__'
// Package httpserver запускает HTTP-сервер и останавливает его по отмене
// контекста.
package httpserver

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"time"
)

// Run обслуживает addr, пока не отменён ctx, затем дожидается начатых
// запросов не дольше shutdownTimeout.
func Run(ctx context.Context, addr string, handler http.Handler, shutdownTimeout time.Duration) error {
	srv := &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
		// Ошибки самого сервера (обрыв соединения, неверный запрос) идут
		// в логгер slog по умолчанию — тот, что задан slog.SetDefault.
		ErrorLog: slog.NewLogLogger(slog.Default().Handler(), slog.LevelError),
	}
	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.ListenAndServe() }()

	select {
	case err := <-serveErr:
		return fmt.Errorf("сервер: %w", err)
	case <-ctx.Done():
	}

	// Срок остановки отсчитывается от сигнала; отменённый ctx его не прерывает.
	deadline, cancel := context.WithTimeout(context.WithoutCancel(ctx), shutdownTimeout)
	defer cancel()
	if err := srv.Shutdown(deadline); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return fmt.Errorf("остановка: запросы не завершились за %v", shutdownTimeout)
	}
	return nil
}
__LAB_FILE_EOF__
    ;;
  "internal/obs/obs.go")
    cat <<'__LAB_FILE_EOF__'
// Package obs — наблюдаемость сервисов цепочки: идентификатор запроса,
// структурированный лог и метрики. Пакет общий для трёх сервисов.
package obs

// TODO: идентификатор запроса в контексте и в заголовке X-Request-ID;
// лог в JSON, где каждая запись, сделанная при обработке запроса,
// содержит request_id; обёртка обработчика — строка лога на запрос
// и метрики сервера; обёртка http.RoundTripper — заголовок
// в исходящем обращении, строка лога и метрики обращения.
__LAB_FILE_EOF__
    ;;
  "internal/pricing/pricing.go")
    cat <<'__LAB_FILE_EOF__'
// Package pricing — сервис цен: цена товара и расчёт заказа с доставкой.
package pricing

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"math/rand/v2"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"storefront/internal/catalog"
)

// Попытки обращения к складу: срок одной и число.
const (
	stockTimeout  = time.Second
	stockAttempts = 3
	stockBackoff  = 50 * time.Millisecond
)

// Server — обработчики сервиса цен.
type Server struct {
	stockURL string
	client   *http.Client
}

// New создаёт сервис цен. client — клиент для обращений к складу.
func New(stockURL string, client *http.Client) *Server {
	return &Server{stockURL: stockURL, client: client}
}

// Register регистрирует маршруты сервиса цен.
func (s *Server) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /prices/{sku}", s.price)
	mux.HandleFunc("GET /quotes/{sku}", s.quote)
}

// Quote — расчёт заказа.
type Quote struct {
	SKU       string `json:"sku"`
	Qty       int    `json:"qty"`
	City      string `json:"city"`
	Warehouse string `json:"warehouse"`
	Days      int    `json:"days"`
	Price     int    `json:"price"`
	Discount  int    `json:"discount"`
	Delivery  int    `json:"delivery"`
	Total     int    `json:"total"`
}

func (s *Server) price(w http.ResponseWriter, r *http.Request) {
	sku := r.PathValue("sku")
	if !catalog.Known(sku) {
		writeError(w, http.StatusNotFound, "товара нет в каталоге")
		return
	}
	// Чтение прайс-листа: от 2 до 8 мс.
	if !pause(r.Context(), time.Duration(2+rand.IntN(7))*time.Millisecond) {
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"sku": sku, "price": catalog.Price(sku)})
}

func (s *Server) quote(w http.ResponseWriter, r *http.Request) {
	sku := r.PathValue("sku")
	q := r.URL.Query()
	city, user := q.Get("city"), q.Get("user")
	qty, err := strconv.Atoi(q.Get("qty"))
	if err != nil || qty < 1 || qty > 100 {
		writeError(w, http.StatusBadRequest, "qty: целое от 1 до 100")
		return
	}
	if !catalog.Known(sku) {
		writeError(w, http.StatusNotFound, "товара нет в каталоге")
		return
	}
	if _, ok := catalog.Cities[city]; !ok {
		writeError(w, http.StatusBadRequest, "неизвестный город")
		return
	}

	st, code, err := s.stock(r.Context(), sku, city)
	switch {
	case err != nil:
		log.Printf("pricing: склад: %v", err)
		writeError(w, http.StatusBadGateway, "склад недоступен")
		return
	case code == http.StatusNotFound:
		writeError(w, http.StatusNotFound, "товара нет на складе")
		return
	case code != http.StatusOK:
		log.Printf("pricing: склад ответил %d", code)
		writeError(w, http.StatusBadGateway, "склад недоступен")
		return
	}
	if st.Available < qty {
		writeJSON(w, http.StatusConflict, map[string]any{
			"error": "недостаточно на складе", "available": st.Available})
		return
	}

	quote := Quote{
		SKU: sku, Qty: qty, City: city, Warehouse: st.Warehouse, Days: st.Days,
		Price: catalog.Price(sku) * qty, Delivery: 200 * st.Days,
	}
	// Постоянным покупателям — скидка 5 %.
	if strings.HasSuffix(user, "7") {
		quote.Discount = quote.Price / 20
	}
	quote.Total = quote.Price - quote.Discount + quote.Delivery
	writeJSON(w, http.StatusOK, quote)
}

type stockAnswer struct {
	Warehouse string `json:"warehouse"`
	Available int    `json:"available"`
	Days      int    `json:"days"`
}

// stock спрашивает склад. Временный отказ — ответ 5xx или ошибка
// соединения — повторяется до stockAttempts раз.
func (s *Server) stock(ctx context.Context, sku, city string) (stockAnswer, int, error) {
	u := s.stockURL + "/stock/" + url.PathEscape(sku) + "?city=" + url.QueryEscape(city)
	var lastErr error
	for attempt := 1; attempt <= stockAttempts; attempt++ {
		if attempt > 1 && !pause(ctx, time.Duration(attempt-1)*stockBackoff) {
			return stockAnswer{}, 0, ctx.Err()
		}
		ans, code, err := s.stockOnce(ctx, u)
		if err == nil && code < 500 {
			return ans, code, nil
		}
		if err == nil {
			err = fmt.Errorf("ответ %d", code)
		}
		lastErr = err
	}
	return stockAnswer{}, 0, fmt.Errorf("%d попытки: %w", stockAttempts, lastErr)
}

func (s *Server) stockOnce(ctx context.Context, u string) (stockAnswer, int, error) {
	ctx, cancel := context.WithTimeout(ctx, stockTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return stockAnswer{}, 0, err
	}
	resp, err := s.client.Do(req)
	if err != nil {
		return stockAnswer{}, 0, err
	}
	defer func() { _ = resp.Body.Close() }()
	var ans stockAnswer
	if resp.StatusCode == http.StatusOK {
		if err := json.NewDecoder(resp.Body).Decode(&ans); err != nil {
			return stockAnswer{}, 0, fmt.Errorf("ответ склада: %w", err)
		}
	}
	return ans, resp.StatusCode, nil
}

func pause(ctx context.Context, d time.Duration) bool {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-t.C:
		return true
	case <-ctx.Done():
		return false
	}
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}
__LAB_FILE_EOF__
    ;;
  "internal/shop/shop.go")
    cat <<'__LAB_FILE_EOF__'
// Package shop — витрина: принимает запросы покупателей и обращается
// к сервису цен.
package shop

import (
	"context"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// pricingTimeout — срок обращения к сервису цен. Он больше суммы трёх
// попыток сервиса цен к складу.
const pricingTimeout = 4 * time.Second

// Server — обработчики витрины.
type Server struct {
	pricingURL string
	client     *http.Client
}

// New создаёт витрину. client — клиент для обращений к сервису цен.
func New(pricingURL string, client *http.Client) *Server {
	return &Server{pricingURL: pricingURL, client: client}
}

// Register регистрирует маршруты витрины.
func (s *Server) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /products/{sku}", s.product)
	mux.HandleFunc("GET /quote", s.quote)
}

func (s *Server) product(w http.ResponseWriter, r *http.Request) {
	sku := r.PathValue("sku")
	s.relay(w, r, s.pricingURL+"/prices/"+url.PathEscape(sku))
}

func (s *Server) quote(w http.ResponseWriter, r *http.Request) {
	token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if !ok || token == "" {
		writeError(w, http.StatusUnauthorized, "нужен заголовок Authorization: Bearer …")
		return
	}
	q := r.URL.Query()
	sku, city := q.Get("sku"), q.Get("city")
	qty, err := strconv.Atoi(q.Get("qty"))
	if sku == "" || city == "" || err != nil || qty < 1 {
		writeError(w, http.StatusBadRequest, "нужны sku, city и qty ≥ 1")
		return
	}
	params := url.Values{}
	params.Set("qty", strconv.Itoa(qty))
	params.Set("city", city)
	params.Set("user", r.Header.Get("X-User-ID"))
	s.relay(w, r, s.pricingURL+"/quotes/"+url.PathEscape(sku)+"?"+params.Encode())
}

// relay передаёт ответ сервиса цен покупателю. Ответы 4xx передаются как есть,
// отказ сервиса цен превращается в 502.
func (s *Server) relay(w http.ResponseWriter, r *http.Request, target string) {
	ctx, cancel := context.WithTimeout(r.Context(), pricingTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "внутренняя ошибка")
		return
	}
	resp, err := s.client.Do(req)
	if err != nil {
		log.Printf("shop: сервис цен: %v", err)
		writeError(w, http.StatusBadGateway, "сервис цен недоступен")
		return
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode >= 500 {
		log.Printf("shop: сервис цен ответил %d", resp.StatusCode)
		writeError(w, http.StatusBadGateway, "сервис цен недоступен")
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(resp.StatusCode)
	_, _ = io.Copy(w, resp.Body)
}

func writeError(w http.ResponseWriter, code int, msg string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(map[string]string{"error": msg})
}
__LAB_FILE_EOF__
    ;;
  "internal/stock/stock.go")
    cat <<'__LAB_FILE_EOF__'
// Package stock — склад: остатки товаров и склад, из которого везти в город.
package stock

import (
	"encoding/json"
	"math/rand/v2"
	"net/http"
	"time"

	"storefront/internal/catalog"
)

// Server — обработчики склада.
type Server struct{}

// New создаёт склад.
func New() *Server { return &Server{} }

// Register регистрирует маршруты склада.
func (s *Server) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /stock/{sku}", s.stock)
}

// Answer — ответ склада.
type Answer struct {
	SKU       string `json:"sku"`
	City      string `json:"city"`
	Warehouse string `json:"warehouse"`
	Available int    `json:"available"`
	Days      int    `json:"days"`
}

func (s *Server) stock(w http.ResponseWriter, r *http.Request) {
	sku := r.PathValue("sku")
	city := r.URL.Query().Get("city")

	if !catalog.Known(sku) {
		writeError(w, http.StatusNotFound, "товара нет в каталоге")
		return
	}
	routes, ok := catalog.Cities[city]
	if !ok {
		writeError(w, http.StatusBadRequest, "неизвестный город")
		return
	}

	// Поиск по складам: от 20 до 80 мс.
	work := time.Duration(20+rand.IntN(61)) * time.Millisecond
	select {
	case <-time.After(work):
	case <-r.Context().Done():
		return
	}

	ans := Answer{SKU: sku, City: city}
	for _, route := range routes {
		if n := catalog.Available(sku, route.Warehouse); n > 0 {
			ans.Warehouse, ans.Available, ans.Days = route.Warehouse, n, route.Days
			break
		}
	}
	writeJSON(w, http.StatusOK, ans)
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}
__LAB_FILE_EOF__
    ;;
  "prometheus/Dockerfile")
    cat <<'__LAB_FILE_EOF__'
# Конфигурация кладётся в образ, а не монтируется: в пайплайне docker-in-docker
# демон не видит файлов задания.
FROM prom/prometheus:v3.15.0
COPY prometheus.yml /etc/prometheus/prometheus.yml
__LAB_FILE_EOF__
    ;;
  "prometheus/prometheus.yml")
    cat <<'__LAB_FILE_EOF__'
# Prometheus опрашивает три сервиса цепочки и генератор нагрузки.
# Метка job — имя сервиса: она добавляется к каждому ряду при сборе.
global:
  scrape_interval: 5s
  evaluation_interval: 5s

scrape_configs:
  - job_name: shop
    static_configs:
      - targets: ["shop:8080"]
  - job_name: pricing
    static_configs:
      - targets: ["pricing:8081"]
  - job_name: stock
    static_configs:
      - targets: ["stock:8082"]
  - job_name: load
    static_configs:
      - targets: ["load:8089"]
__LAB_FILE_EOF__
    ;;
  *) echo "неизвестный файл: $1" >&2; return 1 ;;
  esac
}

red()   { printf '\033[31m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }

install_all() {
  if [ -e "$LAB_DIR" ] && [ -n "$(ls -A "$LAB_DIR" 2>/dev/null)" ]; then
    red "каталог $LAB_DIR существует и не пуст"
    echo "Каркас разворачивается только в пустой каталог, чтобы ничего не затереть."
    echo "Сверить содержимое с текущей версией каркаса: $0 --check"
    exit 1
  fi

  for f in "${FILES[@]}"; do
    mkdir -p "$LAB_DIR/$(dirname "$f")"
    emit "$f" > "$LAB_DIR/$f"
  done
  printf '%s\n' "$STARTER_VERSION" > "$LAB_DIR/.starter-version"

  green "каркас развёрнут в $LAB_DIR (версия $STARTER_VERSION, собран $PACKED_AT)"
  echo
  echo "Дальше:"
  printf '%s\n' "${NEXT[@]}"
}

check_all() {
  [ -d "$LAB_DIR" ] || { red "каталога $LAB_DIR нет"; exit 1; }

  local have differs=0 missing=0
  have=$(cat "$LAB_DIR/.starter-version" 2>/dev/null || echo "неизвестна")
  echo "версия каркаса в $LAB_DIR: $have"
  echo "версия в этом скрипте:     $STARTER_VERSION"
  echo

  for f in "${FILES[@]}"; do
    if [ ! -f "$LAB_DIR/$f" ]; then
      echo "  нет      $f"
      missing=$((missing + 1))
    elif ! emit "$f" | diff -q - "$LAB_DIR/$f" >/dev/null 2>&1; then
      local mark="изменён"
      case " ${INFRA[*]:-} " in *" $f "*) mark="изменён (служебный)" ;; esac
      echo "  $mark  $f"
      differs=$((differs + 1))
    fi
  done

  if [ $differs -eq 0 ] && [ $missing -eq 0 ]; then
    green "расхождений нет"
    return 0
  fi
  echo
  echo "Изменённые файлы с кодом ожидаемы: работа ведётся в них."
}

# Режим намеренно не описан ни в задании, ни в справке скрипта: неизвестно,
# понадобится ли он вообще. Если каркас придётся править после выдачи —
# рассказать о нём можно будет отдельно.
update_infra() {
  [ -d "$LAB_DIR" ] || { red "каталога $LAB_DIR нет"; exit 1; }
  if [ ${#INFRA[@]} -eq 0 ]; then
    red "для этой практики список сопровождаемых файлов не задан"
    exit 1
  fi

  local changed=0
  for f in "${INFRA[@]}"; do
    if ! emit "$f" | diff -q - "$LAB_DIR/$f" >/dev/null 2>&1; then
      mkdir -p "$LAB_DIR/$(dirname "$f")"
      emit "$f" > "$LAB_DIR/$f"
      echo "  обновлён $f"
      changed=$((changed + 1))
    fi
  done
  printf '%s\n' "$STARTER_VERSION" > "$LAB_DIR/.starter-version"

  if [ $changed -eq 0 ]; then
    green "служебные файлы уже актуальны"
  else
    green "обновлено файлов: $changed, версия $STARTER_VERSION"
  fi
  echo "Файлы с решением не тронуты."
}

case "${1:-install}" in
  install)  install_all ;;
  --check)  check_all ;;
  --update) update_infra ;;
  -h|--help)
    echo "Использование: $0 [--check]"
    echo "  без аргументов  развернуть каркас в \$LAB_DIR (по умолчанию $LAB_DIR)"
    echo "  --check         показать расхождения с текущей версией каркаса"
    ;;
  *) echo "неизвестный аргумент: $1" >&2; exit 2 ;;
esac
