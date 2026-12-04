#!/usr/bin/env bash
#
# Каркас практики 04 (04-notifier).
# Сгенерирован tools/pack-lab.sh — вручную не править.
#
# Развернуть каркас:      ./lab04-init.sh
# Сверить с текущей:      ./lab04-init.sh --check
#
set -euo pipefail

LAB_DIR="${LAB_DIR:-lab04}"
STARTER_VERSION="7e743e2430e4"
PACKED_AT="2026-10-15"

FILES=(
  ".golangci.yml"
  "Dockerfile"
  "Dockerfile.tools"
  "Makefile"
  "cmd/checker/main.go"
  "cmd/gateway/main.go"
  "cmd/generator/main.go"
  "cmd/notifier/main.go"
  "docker-compose.yml"
  "go.mod"
  "go.sum"
  "internal/broker/broker.go"
  "internal/config/config.go"
  "internal/notifier/notifier.go"
)

INFRA=(
  "go.mod"
  "go.sum"
  "Makefile"
  "Dockerfile"
  "Dockerfile.tools"
  "docker-compose.yml"
  ".golangci.yml"
  "cmd/gateway/main.go"
  "cmd/generator/main.go"
  "cmd/checker/main.go"
  "internal/broker/broker.go"
)

NEXT=(
  '  cd lab04 && make up        # поднять брокер, шлюз, генератор, сверку и отправщик'
  '  cd lab04 && make emit      # записать события в топик'
  '  cd lab04 && make verify    # отчёт сверки'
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
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /out/notifier ./cmd/notifier

FROM alpine:3.21
COPY --from=build /out/notifier /notifier
EXPOSE 8080
ENTRYPOINT ["/notifier"]
__LAB_FILE_EOF__
    ;;
  "Dockerfile.tools")
    cat <<'__LAB_FILE_EOF__'
# Образ готовых инструментов: шлюз, генератор событий и сверка.
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /out/gateway ./cmd/gateway \
 && CGO_ENABLED=0 go build -o /out/generator ./cmd/generator \
 && CGO_ENABLED=0 go build -o /out/checker ./cmd/checker

FROM alpine:3.21
COPY --from=build /out/gateway /out/generator /out/checker /
__LAB_FILE_EOF__
    ;;
  "Makefile")
    cat <<'__LAB_FILE_EOF__'
.PHONY: build test race lint up down emit verify lag topic dlq groups gateway-mode gateway-stats logs clean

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

# Останавливает систему и удаляет топики, смещения группы, отметки в Redis
# и письма шлюза.
down:
	docker compose down -v

# Записывает события в топик:
#   make emit EMIT='{"count":100,"accounts":5,"duplicates":10,"invalid":3,"blocked":2}'
EMIT ?= {"count":10,"accounts":3}
emit:
	@curl -sS -X POST localhost:8091/emit -H 'Content-Type: application/json' -d '$(EMIT)'

# Отчёт сверки: события против писем и топика недоставленных.
verify:
	@curl -sS localhost:8090/report

# Счётчики и отставание отправщика.
lag:
	@curl -sS localhost:8080/stats

# Сообщения топика событий.
topic:
	@curl -sS localhost:8090/topic

# Сообщения топика недоставленных с причинами.
dlq:
	@curl -sS localhost:8090/dlq

# Состояние группы по данным брокера: смещения и отставание по разделам.
groups:
	@docker compose exec kafka /opt/kafka/bin/kafka-consumer-groups.sh \
		--bootstrap-server localhost:9092 --describe --all-groups

# Задаёт возмущения шлюза:
#   make gateway-mode MODE='{"latency_ms":500}'
MODE ?= {}
gateway-mode:
	@curl -sS -X POST localhost:9090/admin/mode -H 'Content-Type: application/json' -d '$(MODE)'

gateway-stats:
	@curl -sS localhost:9090/admin/stats

logs:
	docker compose logs -f notifier

clean:
	go clean -testcache
__LAB_FILE_EOF__
    ;;
  "cmd/checker/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда checker — сверка. Дана готовой, менять нельзя.
//
// Читает топик событий и топик недоставленных с начала, запрашивает у шлюза
// принятые письма и сопоставляет одно с другим.
//
//	GET /report              отчёт
//	GET /report?format=json  то же для автопроверок
//	GET /topic               сообщения топика событий
//	GET /dlq                 сообщения топика недоставленных с причинами
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/twmb/franz-go/pkg/kadm"
	"github.com/twmb/franz-go/pkg/kgo"
)

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "checker:", err)
		os.Exit(1)
	}
}

func run() error {
	addr := env("HTTP_ADDR", ":8090")
	topic := env("KAFKA_TOPIC", "charges")
	dlq := env("DLQ_TOPIC", "charges.dlq")
	gateway := env("GATEWAY_URL", "http://gateway:9090")
	brokers := os.Getenv("KAFKA_BROKERS")
	if brokers == "" {
		return errors.New("нужен KAFKA_BROKERS")
	}

	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()

	cl, err := kgo.NewClient(
		kgo.SeedBrokers(strings.Split(brokers, ",")...),
		kgo.ConsumeTopics(topic, dlq),
		kgo.ConsumeResetOffset(kgo.NewOffset().AtStart()),
		kgo.AllowAutoTopicCreation(),
		kgo.FetchMaxWait(500*time.Millisecond),
	)
	if err != nil {
		return fmt.Errorf("брокер: %w", err)
	}
	defer cl.Close()

	c := &checker{
		topic:    topic,
		dlq:      dlq,
		gateway:  strings.TrimRight(gateway, "/"),
		admin:    kadm.NewClient(cl),
		http:     &http.Client{Timeout: 3 * time.Second},
		consumed: map[string]map[int32]int64{topic: {}, dlq: {}},
	}
	go c.consume(ctx, cl, log)

	mux := http.NewServeMux()
	mux.HandleFunc("GET /report", c.handleReport)
	mux.HandleFunc("GET /topic", c.handleTopic)
	mux.HandleFunc("GET /dlq", c.handleDLQ)
	srv := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}

	go func() {
		<-ctx.Done()
		shCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 2*time.Second)
		defer cancel()
		_ = srv.Shutdown(shCtx)
	}()

	log.Info("сверка запущена", "addr", addr, "topic", topic, "dlq", dlq)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

type event struct {
	ChargeID  string `json:"charge_id"`
	AccountID string `json:"account_id"`
	Amount    int64  `json:"amount"`
	CreatedAt string `json:"created_at"`
}

// valid повторяет проверку полей из задания.
func (e event) valid() bool {
	return e.ChargeID != "" && e.AccountID != "" && e.Amount > 0
}

type message struct {
	Partition int32  `json:"partition"`
	Offset    int64  `json:"offset"`
	Key       string `json:"key"`
	Value     string `json:"value"`
	Reason    string `json:"reason,omitempty"` // только для недоставленных
}

type letter struct {
	N         int    `json:"n"`
	ChargeID  string `json:"charge_id"`
	AccountID string `json:"account_id"`
	Amount    int64  `json:"amount"`
}

type checker struct {
	topic, dlq, gateway string
	admin               *kadm.Client
	http                *http.Client

	mu       sync.Mutex
	events   []message                  // топик событий в порядке чтения
	dead     []message                  // топик недоставленных
	consumed map[string]map[int32]int64 // следующее непрочитанное смещение
}

func (c *checker) consume(ctx context.Context, cl *kgo.Client, log *slog.Logger) {
	for {
		fetches := cl.PollFetches(ctx)
		if ctx.Err() != nil {
			return
		}
		fetches.EachError(func(t string, p int32, err error) {
			log.Warn("ошибка чтения топика", "topic", t, "partition", p, "error", err.Error())
		})
		fetches.EachRecord(func(r *kgo.Record) {
			m := message{Partition: r.Partition, Offset: r.Offset, Key: string(r.Key), Value: string(r.Value)}
			c.mu.Lock()
			defer c.mu.Unlock()
			c.consumed[r.Topic][r.Partition] = r.Offset + 1
			if r.Topic == c.topic {
				c.events = append(c.events, m)
				return
			}
			for _, h := range r.Headers {
				if h.Key == "reason" {
					m.Reason = string(h.Value)
				}
			}
			c.dead = append(c.dead, m)
		})
	}
}

// caughtUp ждёт, пока прочитано всё, что было в обоих топиках на момент вызова.
func (c *checker) caughtUp(ctx context.Context) error {
	ends, err := c.admin.ListEndOffsets(ctx, c.topic, c.dlq)
	if err != nil {
		return err
	}
	type tp struct {
		t string
		p int32
	}
	want := map[tp]int64{}
	ends.Each(func(o kadm.ListedOffset) {
		if o.Err == nil {
			want[tp{o.Topic, o.Partition}] = o.Offset
		}
	})
	for {
		c.mu.Lock()
		done := true
		for k, end := range want {
			if c.consumed[k.t][k.p] < end {
				done = false
			}
		}
		c.mu.Unlock()
		if done {
			return nil
		}
		select {
		case <-ctx.Done():
			return errors.New("не удалось дочитать топики")
		case <-time.After(50 * time.Millisecond):
		}
	}
}

func (c *checker) letters(ctx context.Context) ([]letter, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.gateway+"/admin/letters", nil)
	if err != nil {
		return nil, err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, fmt.Errorf("шлюз недоступен: %w", err)
	}
	defer func() { _ = resp.Body.Close() }()
	var out []letter
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return nil, fmt.Errorf("ответ шлюза не разбирается: %w", err)
	}
	return out, nil
}

type report struct {
	Messages  int `json:"messages"`  // сообщений в топике событий
	Events    int `json:"events"`    // различных корректных событий
	Repeats   int `json:"repeats"`   // повторов корректных событий
	Invalid   int `json:"invalid"`   // некорректных сообщений
	Letters   int `json:"letters"`   // писем, принятых шлюзом
	DeadTotal int `json:"dlq_total"` // сообщений в топике недоставленных

	DeadByReason map[string]int `json:"dlq_by_reason"`

	Pending         []string `json:"pending"`           // событие без письма и не в недоставленных
	InvalidNotDead  []string `json:"invalid_not_dead"`  // некорректное сообщение не в недоставленных
	DuplicateLetter []string `json:"duplicate_letters"` // больше одного письма на событие
	OutOfOrder      []string `json:"out_of_order"`      // письма счёта не в порядке событий
	UnknownLetters  []string `json:"unknown_letters"`   // письмо без события в топике
	BadDead         []string `json:"bad_dlq"`           // недоставленное без причины, с неизвестной причиной или без исходного сообщения
	SentAndDead     []string `json:"sent_and_dead"`     // событие и с письмом, и в недоставленных

	Consistent bool `json:"consistent"`
}

var reasons = map[string]bool{"invalid": true, "rejected": true}

func (c *checker) build(ctx context.Context) (report, error) {
	if err := c.caughtUp(ctx); err != nil {
		return report{}, err
	}
	letters, err := c.letters(ctx)
	if err != nil {
		return report{}, err
	}

	c.mu.Lock()
	defer c.mu.Unlock()

	r := report{
		Messages: len(c.events), Letters: len(letters), DeadTotal: len(c.dead),
		DeadByReason: map[string]int{},
		// Пустые списки отдаются в JSON как [], а не null.
		Pending: []string{}, InvalidNotDead: []string{}, DuplicateLetter: []string{},
		OutOfOrder: []string{}, UnknownLetters: []string{}, BadDead: []string{}, SentAndDead: []string{},
	}

	// Топик событий: первое появление каждого charge_id и его место в разделе.
	type first struct {
		e      event
		order  int // номер в порядке чтения; внутри раздела совпадает с порядком смещений
		part   int32
		offset int64
	}
	firsts := map[string]first{}
	var ids []string
	invalid := map[string]int{} // тело некорректного сообщения → сколько раз встретилось
	invalidKnown := map[string]bool{}
	var invalidWhere []string
	for i, m := range c.events {
		var e event
		if err := json.Unmarshal([]byte(m.Value), &e); err != nil || !e.valid() {
			r.Invalid++
			invalid[m.Value]++
			invalidKnown[m.Value] = true
			invalidWhere = append(invalidWhere, fmt.Sprintf("раздел %d, смещение %d", m.Partition, m.Offset))
			continue
		}
		if _, seen := firsts[e.ChargeID]; seen {
			r.Repeats++
			continue
		}
		firsts[e.ChargeID] = first{e, i, m.Partition, m.Offset}
		ids = append(ids, e.ChargeID)
	}
	r.Events = len(firsts)

	// Топик недоставленных.
	deadEvents := map[string]string{} // charge_id → причина
	for _, m := range c.dead {
		where := fmt.Sprintf("раздел %d, смещение %d", m.Partition, m.Offset)
		r.DeadByReason[m.Reason]++
		if !reasons[m.Reason] {
			r.BadDead = append(r.BadDead, where+": причина "+quote(m.Reason)+" не из задания")
			continue
		}
		var e event
		if err := json.Unmarshal([]byte(m.Value), &e); err != nil || !e.valid() {
			if !invalidKnown[m.Value] {
				r.BadDead = append(r.BadDead, where+": такого сообщения нет в топике событий")
				continue
			}
			if invalid[m.Value] == 0 {
				// Повторная публикация в недоставленные после перезапуска отправщика.
				continue
			}
			if m.Reason != "invalid" {
				r.BadDead = append(r.BadDead, where+": некорректное сообщение с причиной "+m.Reason)
			}
			invalid[m.Value]--
			continue
		}
		if _, ok := firsts[e.ChargeID]; !ok {
			r.BadDead = append(r.BadDead, where+": события "+e.ChargeID+" нет в топике событий")
			continue
		}
		if m.Reason == "invalid" {
			r.BadDead = append(r.BadDead, where+": корректное событие "+e.ChargeID+" с причиной invalid")
		}
		deadEvents[e.ChargeID] = m.Reason
	}
	left := 0
	for _, n := range invalid {
		left += n
	}
	if left > 0 {
		// Каких именно сообщений не хватает, по телу не определить, если
		// тела совпадают; перечисляются все некорректные.
		r.InvalidNotDead = append(r.InvalidNotDead,
			fmt.Sprintf("в недоставленных не хватает %d из %d: %s", left, r.Invalid, strings.Join(invalidWhere, "; ")))
	}

	// Письма.
	perCharge := map[string]int{}
	lastOrder := map[string]int{} // счёт → место последнего события, по которому ушло письмо
	for _, l := range letters {
		f, ok := firsts[l.ChargeID]
		if !ok {
			r.UnknownLetters = append(r.UnknownLetters, fmt.Sprintf("письмо %d: события %s нет в топике", l.N, l.ChargeID))
			continue
		}
		perCharge[l.ChargeID]++
		if perCharge[l.ChargeID] > 1 {
			r.DuplicateLetter = append(r.DuplicateLetter, fmt.Sprintf("письмо %d: %s уже отправлено", l.N, l.ChargeID))
			continue
		}
		if last, seen := lastOrder[f.e.AccountID]; seen && f.order < last {
			r.OutOfOrder = append(r.OutOfOrder,
				fmt.Sprintf("письмо %d: %s (счёт %s, смещение %d) ушло после более позднего события",
					l.N, l.ChargeID, f.e.AccountID, f.offset))
			continue
		}
		lastOrder[f.e.AccountID] = f.order
	}

	for _, id := range ids {
		_, dead := deadEvents[id]
		sent := perCharge[id] > 0
		f := firsts[id]
		switch {
		case !sent && !dead:
			r.Pending = append(r.Pending, fmt.Sprintf("%s (раздел %d, смещение %d)", id, f.part, f.offset))
		case sent && dead:
			r.SentAndDead = append(r.SentAndDead, fmt.Sprintf("%s: причина %s", id, deadEvents[id]))
		}
	}

	r.Consistent = len(r.Pending) == 0 && len(r.InvalidNotDead) == 0 && len(r.DuplicateLetter) == 0 &&
		len(r.OutOfOrder) == 0 && len(r.UnknownLetters) == 0 && len(r.BadDead) == 0 && len(r.SentAndDead) == 0
	return r, nil
}

func quote(s string) string {
	if s == "" {
		return "не указана"
	}
	return "«" + s + "»"
}

func (c *checker) handleReport(w http.ResponseWriter, req *http.Request) {
	ctx, cancel := context.WithTimeout(req.Context(), 5*time.Second)
	defer cancel()

	r, err := c.build(ctx)
	if err != nil {
		http.Error(w, err.Error(), http.StatusServiceUnavailable)
		return
	}
	if req.URL.Query().Get("format") == "json" {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(r)
		return
	}

	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	p := func(format string, a ...any) { _, _ = fmt.Fprintf(w, format, a...) }

	p("сообщений в топике событий      %6d\n", r.Messages)
	p("  различных корректных событий  %6d\n", r.Events)
	p("  повторов                      %6d\n", r.Repeats)
	p("  некорректных                  %6d\n", r.Invalid)
	p("писем принято шлюзом            %6d\n", r.Letters)
	p("сообщений в недоставленных      %6d\n", r.DeadTotal)
	var rs []string
	for reason := range r.DeadByReason {
		rs = append(rs, reason)
	}
	sort.Strings(rs)
	for _, reason := range rs {
		name := reason
		if name == "" {
			name = "(без причины)"
		}
		p("  %-30s%6d\n", name, r.DeadByReason[reason])
	}
	p("\n")

	section := func(title string, items []string) {
		p("%-48s%6d\n", title, len(items))
		for i, s := range items {
			if i == 10 {
				p("    … и ещё %d\n", len(items)-10)
				break
			}
			p("    %s\n", s)
		}
	}
	section("событий без письма и не в недоставленных", r.Pending)
	section("некорректных сообщений не в недоставленных", r.InvalidNotDead)
	section("повторных писем", r.DuplicateLetter)
	section("писем не в порядке событий счёта", r.OutOfOrder)
	section("писем без события в топике", r.UnknownLetters)
	section("негодных сообщений в недоставленных", r.BadDead)
	section("событий и с письмом, и в недоставленных", r.SentAndDead)
	p("\n")

	if r.Consistent {
		p("расхождений нет\n")
	} else {
		p("ЕСТЬ РАСХОЖДЕНИЯ\n")
		p("событие, которое отправщик ещё не обработал, видно как «без письма»;\n")
		p("повторное письмо бывает после KILL отправщика и при потерянном ответе шлюза\n")
	}
}

func (c *checker) handleTopic(w http.ResponseWriter, req *http.Request) {
	c.dump(w, req, func() []message { return c.events })
}

func (c *checker) handleDLQ(w http.ResponseWriter, req *http.Request) {
	c.dump(w, req, func() []message { return c.dead })
}

func (c *checker) dump(w http.ResponseWriter, req *http.Request, pick func() []message) {
	ctx, cancel := context.WithTimeout(req.Context(), 5*time.Second)
	defer cancel()
	if err := c.caughtUp(ctx); err != nil {
		http.Error(w, err.Error(), http.StatusServiceUnavailable)
		return
	}
	c.mu.Lock()
	msgs := append([]message{}, pick()...)
	c.mu.Unlock()
	sort.SliceStable(msgs, func(i, j int) bool {
		if msgs[i].Partition != msgs[j].Partition {
			return msgs[i].Partition < msgs[j].Partition
		}
		return msgs[i].Offset < msgs[j].Offset
	})

	if req.URL.Query().Get("format") == "json" {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(msgs)
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	for _, m := range msgs {
		reason := ""
		if m.Reason != "" {
			reason = "  причина=" + m.Reason
		}
		_, _ = fmt.Fprintf(w, "раздел %d  смещение %-5d ключ=%-10s%s  %s\n", m.Partition, m.Offset, m.Key, reason, m.Value)
	}
	_, _ = fmt.Fprintf(w, "всего: %d\n", len(msgs))
}

func env(name, def string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return def
}
__LAB_FILE_EOF__
    ;;
  "cmd/gateway/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда gateway — внешний шлюз отправки писем с управляемыми возмущениями.
// Дан готовым, менять незачем.
//
//	POST /send          принять письмо
//	POST /admin/mode    задать возмущения
//	GET  /admin/stats   счётчики
//	GET  /admin/letters принятые письма в порядке приёма
//	POST /admin/reset   обнулить счётчики и снять возмущения; письма остаются
//
// Каждый принятый запрос — отправленное письмо: повторов шлюз не распознаёт.
// charge_id он использует только для учёта: по нему видно, сколько писем
// ушло повторно.
package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"math/rand/v2"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

func main() {
	addr := os.Getenv("HTTP_ADDR")
	if addr == "" {
		addr = ":9090"
	}
	g := &gateway{perCharge: map[string]int{}}

	mux := http.NewServeMux()
	mux.HandleFunc("POST /send", g.handleSend)
	mux.HandleFunc("POST /admin/mode", g.handleMode)
	mux.HandleFunc("GET /admin/stats", g.handleStats)
	mux.HandleFunc("GET /admin/letters", g.handleLetters)
	mux.HandleFunc("POST /admin/reset", g.handleReset)

	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	log.Info("шлюз запущен", "addr", addr)
	srv := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		fmt.Fprintln(os.Stderr, "gateway:", err)
		os.Exit(1)
	}
}

// mode — возмущения шлюза.
type mode struct {
	LatencyMS int     `json:"latency_ms"` // задержка каждого ответа
	ErrorRate float64 `json:"error_rate"` // доля запросов, отвергнутых с 503 до приёма письма
	LoseRate  float64 `json:"lose_rate"`  // доля запросов, где письмо принято, а ответ — 500
	Down      bool    `json:"down"`       // не отвечать и держать соединение
}

type letter struct {
	N         int    `json:"n"` // порядковый номер приёма
	ChargeID  string `json:"charge_id"`
	AccountID string `json:"account_id"`
	Amount    int64  `json:"amount"`
}

type stats struct {
	Requests    int `json:"requests"`      // запросов POST /send
	Letters     int `json:"letters"`       // принятых писем, включая повторные
	Duplicates  int `json:"duplicates"`    // писем сверх первого на один charge_id
	Rejected    int `json:"rejected"`      // ответов 400 и 422
	Errors      int `json:"errors"`        // ответов 503
	Lost        int `json:"lost"`          // письмо принято, ответ 500
	InFlightMax int `json:"in_flight_max"` // максимум одновременных запросов
}

type gateway struct {
	mu        sync.Mutex
	mode      mode
	stats     stats
	inFlight  int
	letters   []letter
	perCharge map[string]int // charge_id → число писем
}

type sendRequest struct {
	ChargeID  string `json:"charge_id"`
	AccountID string `json:"account_id"`
	Amount    int64  `json:"amount"`
}

func (g *gateway) handleSend(w http.ResponseWriter, r *http.Request) {
	g.mu.Lock()
	m := g.mode
	g.stats.Requests++
	g.inFlight++
	if g.inFlight > g.stats.InFlightMax {
		g.stats.InFlightMax = g.inFlight
	}
	g.mu.Unlock()
	defer func() {
		g.mu.Lock()
		g.inFlight--
		g.mu.Unlock()
	}()

	if m.Down {
		// Тело дочитывается: пока оно не прочитано, сервер не замечает,
		// что клиент закрыл соединение, и контекст запроса не отменяется.
		_, _ = io.Copy(io.Discard, http.MaxBytesReader(w, r.Body, 1<<16))
		<-r.Context().Done()
		return
	}
	if m.LatencyMS > 0 {
		select {
		case <-time.After(time.Duration(m.LatencyMS) * time.Millisecond):
		case <-r.Context().Done():
			return
		}
	}

	var req sendRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<16)).Decode(&req); err != nil {
		g.reject(w, http.StatusBadRequest, "тело не разбирается")
		return
	}
	switch {
	case req.ChargeID == "" || req.AccountID == "" || req.Amount <= 0:
		g.reject(w, http.StatusBadRequest, "нужны charge_id, account_id и положительный amount")
		return
	case strings.HasPrefix(req.AccountID, "blocked-"):
		g.reject(w, http.StatusUnprocessableEntity, "получатель отказался от писем")
		return
	}

	if m.ErrorRate > 0 && rand.Float64() < m.ErrorRate {
		g.mu.Lock()
		g.stats.Errors++
		g.mu.Unlock()
		writeJSON(w, http.StatusServiceUnavailable, map[string]string{"error": "шлюз перегружен"})
		return
	}

	g.mu.Lock()
	n := len(g.letters) + 1
	g.letters = append(g.letters, letter{n, req.ChargeID, req.AccountID, req.Amount})
	g.stats.Letters++
	g.perCharge[req.ChargeID]++
	if g.perCharge[req.ChargeID] > 1 {
		g.stats.Duplicates++
	}
	lose := m.LoseRate > 0 && rand.Float64() < m.LoseRate
	if lose {
		g.stats.Lost++
	}
	g.mu.Unlock()

	if lose {
		// Письмо принято, но отправитель об этом не узнает.
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "внутренняя ошибка"})
		return
	}
	writeJSON(w, http.StatusAccepted, map[string]any{"letter": n})
}

func (g *gateway) reject(w http.ResponseWriter, code int, msg string) {
	g.mu.Lock()
	g.stats.Rejected++
	g.mu.Unlock()
	writeJSON(w, code, map[string]string{"error": msg})
}

func (g *gateway) handleMode(w http.ResponseWriter, r *http.Request) {
	var m mode
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&m); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "режим не разбирается: " + err.Error()})
		return
	}
	if m.LatencyMS < 0 || m.ErrorRate < 0 || m.ErrorRate > 1 || m.LoseRate < 0 || m.LoseRate > 1 {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "latency_ms ≥ 0, доли — от 0 до 1"})
		return
	}
	g.mu.Lock()
	g.mode = m
	g.mu.Unlock()
	writeJSON(w, http.StatusOK, m)
}

func (g *gateway) handleStats(w http.ResponseWriter, _ *http.Request) {
	g.mu.Lock()
	s := g.stats
	g.mu.Unlock()
	writeJSON(w, http.StatusOK, s)
}

func (g *gateway) handleLetters(w http.ResponseWriter, _ *http.Request) {
	g.mu.Lock()
	out := append([]letter{}, g.letters...)
	g.mu.Unlock()
	writeJSON(w, http.StatusOK, out)
}

func (g *gateway) handleReset(w http.ResponseWriter, _ *http.Request) {
	g.mu.Lock()
	// Принятые письма остаются: отправленное письмо не отзывается,
	// и сверка сопоставляет письма со всеми событиями топика.
	g.mode = mode{}
	g.stats = stats{}
	g.inFlight = 0
	g.mu.Unlock()
	writeJSON(w, http.StatusOK, map[string]string{"status": "сброшено"})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}
__LAB_FILE_EOF__
    ;;
  "cmd/generator/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда generator — источник событий о списаниях. Дан готовым, менять незачем.
//
//	POST /emit  записать события в топик
//
// Тело запроса — JSON, все поля необязательны:
//
//	{"count": 100, "accounts": 5, "duplicates": 0, "invalid": 0, "blocked": 0}
//
// count — корректных событий по счетам acc-1 … acc-N; duplicates — сколько
// из них записать дважды, байт в байт; invalid — сообщений, которые
// не разбираются или не проходят проверку полей; blocked — корректных событий
// по счёту blocked-1, письма которому шлюз отвергает.
package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	mrand "math/rand/v2"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/twmb/franz-go/pkg/kgo"
)

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "generator:", err)
		os.Exit(1)
	}
}

func run() error {
	addr := env("HTTP_ADDR", ":8091")
	topic := env("KAFKA_TOPIC", "charges")
	brokers := os.Getenv("KAFKA_BROKERS")
	if brokers == "" {
		return errors.New("нужен KAFKA_BROKERS")
	}

	cl, err := kgo.NewClient(
		kgo.SeedBrokers(strings.Split(brokers, ",")...),
		kgo.DefaultProduceTopic(topic),
		kgo.AllowAutoTopicCreation(),
		kgo.RequiredAcks(kgo.AllISRAcks()),
	)
	if err != nil {
		return fmt.Errorf("брокер: %w", err)
	}
	defer cl.Close()

	mux := http.NewServeMux()
	mux.HandleFunc("POST /emit", func(w http.ResponseWriter, r *http.Request) { handleEmit(w, r, cl) })

	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	log.Info("генератор запущен", "addr", addr, "topic", topic)
	srv := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

type emitRequest struct {
	Count      int `json:"count"`
	Accounts   int `json:"accounts"`
	Duplicates int `json:"duplicates"`
	Invalid    int `json:"invalid"`
	Blocked    int `json:"blocked"`
}

type event struct {
	ChargeID  string `json:"charge_id"`
	AccountID string `json:"account_id"`
	Amount    int64  `json:"amount"`
	CreatedAt string `json:"created_at"`
}

func handleEmit(w http.ResponseWriter, r *http.Request, cl *kgo.Client) {
	req := emitRequest{Count: 10, Accounts: 3}
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	// Пустое тело — значения по умолчанию.
	if err := dec.Decode(&req); err != nil && !errors.Is(err, io.EOF) {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "запрос не разбирается: " + err.Error()})
		return
	}
	if req.Count < 0 || req.Accounts < 1 || req.Duplicates < 0 || req.Duplicates > req.Count ||
		req.Invalid < 0 || req.Blocked < 0 || req.Count+req.Invalid+req.Blocked > 100000 {
		writeJSON(w, http.StatusBadRequest, map[string]string{
			"error": "count ≥ 0, accounts ≥ 1, 0 ≤ duplicates ≤ count, invalid ≥ 0, blocked ≥ 0, всего не больше 100000"})
		return
	}

	var recs []*kgo.Record
	for i := range req.Count {
		acc := fmt.Sprintf("acc-%d", i%req.Accounts+1)
		rec := record(acc, newEvent(acc))
		recs = append(recs, rec)
		if i < req.Duplicates {
			// Повтор — та же запись ещё раз, как после повторной публикации релеем.
			recs = append(recs, &kgo.Record{Key: rec.Key, Value: rec.Value})
		}
	}
	for range req.Blocked {
		recs = append(recs, record("blocked-1", newEvent("blocked-1")))
	}
	for i := range req.Invalid {
		recs = append(recs, invalidRecord(i))
	}

	// Некорректные и отклоняемые сообщения расходятся по потоку, а порядок
	// корректных событий одного счёта сохраняется: перестановка меняет
	// местами только записи с разными ключами.
	shuffleKeepingKeyOrder(recs)

	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	if err := cl.ProduceSync(ctx, recs...).FirstErr(); err != nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]string{"error": "запись в топик: " + err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]int{
		"messages":   len(recs),
		"events":     req.Count,
		"duplicates": req.Duplicates,
		"invalid":    req.Invalid,
		"blocked":    req.Blocked,
	})
}

func newEvent(account string) event {
	b := make([]byte, 8)
	_, _ = rand.Read(b)
	return event{
		ChargeID:  "chg_" + hex.EncodeToString(b),
		AccountID: account,
		Amount:    int64(100 + mrand.IntN(9900)),
		CreatedAt: time.Now().UTC().Format(time.RFC3339Nano),
	}
}

func record(key string, e event) *kgo.Record {
	v, _ := json.Marshal(e)
	return &kgo.Record{Key: []byte(key), Value: v}
}

// invalidRecord возвращает сообщение одного из четырёх негодных видов.
func invalidRecord(i int) *kgo.Record {
	key := []byte(fmt.Sprintf("acc-%d", i%3+1))
	e := newEvent(string(key))
	switch i % 4 {
	case 0:
		return &kgo.Record{Key: key, Value: []byte("это не JSON")}
	case 1:
		e.ChargeID = ""
	case 2:
		e.Amount = 0
	case 3:
		e.AccountID = ""
	}
	v, _ := json.Marshal(e)
	return &kgo.Record{Key: key, Value: v}
}

// shuffleKeepingKeyOrder переставляет записи случайно, сохраняя взаимный
// порядок записей с одинаковым ключом.
func shuffleKeepingKeyOrder(recs []*kgo.Record) {
	byKey := map[string][]*kgo.Record{}
	keys := make([]string, len(recs))
	for i, r := range recs {
		k := string(r.Key)
		keys[i] = k
		byKey[k] = append(byKey[k], r)
	}
	mrand.Shuffle(len(keys), func(i, j int) { keys[i], keys[j] = keys[j], keys[i] })
	for i, k := range keys {
		recs[i] = byKey[k][0]
		byKey[k] = byKey[k][1:]
	}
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
  "cmd/notifier/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда notifier — отправщик писем о списаниях.
package main

// TODO: прочитать конфигурацию, создать потребителя и клиента топика
// недоставленных (internal/broker), клиента Redis, запустить чтение,
// обработку и HTTP-сервер с GET /stats. По SIGTERM остановиться корректно:
// доработать полученное, закоммитить обработанное, закрыть клиентов.
func main() {
	panic("не реализовано")
}
__LAB_FILE_EOF__
    ;;
  "docker-compose.yml")
    cat <<'__LAB_FILE_EOF__'
# Значения переменных отправщика берутся из окружения, если заданы, иначе
# используются умолчания: WORKERS=1 docker compose up -d notifier
# доходит до сервиса без правки файла.

services:
  kafka:
    image: apache/kafka:4.1.0
    environment:
      KAFKA_NODE_ID: 1
      KAFKA_PROCESS_ROLES: broker,controller
      KAFKA_LISTENERS: PLAINTEXT://:9092,CONTROLLER://:9093
      KAFKA_ADVERTISED_LISTENERS: PLAINTEXT://kafka:9092
      KAFKA_CONTROLLER_LISTENER_NAMES: CONTROLLER
      KAFKA_LISTENER_SECURITY_PROTOCOL_MAP: CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
      KAFKA_CONTROLLER_QUORUM_VOTERS: 1@kafka:9093
      KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR: 1
      KAFKA_TRANSACTION_STATE_LOG_REPLICATION_FACTOR: 1
      KAFKA_TRANSACTION_STATE_LOG_MIN_ISR: 1
      KAFKA_GROUP_INITIAL_REBALANCE_DELAY_MS: 0
      # Топики создаются при первом обращении. Три раздела — чтобы ключ
      # сообщения влиял на то, куда оно попадёт.
      KAFKA_AUTO_CREATE_TOPICS_ENABLE: "true"
      KAFKA_NUM_PARTITIONS: 3
      KAFKA_HEAP_OPTS: "-Xms256m -Xmx512m"
    healthcheck:
      test: ["CMD-SHELL", "/opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null"]
      interval: 3s
      timeout: 15s
      retries: 40
      start_period: 5s
    stop_grace_period: 10s

  redis:
    image: redis:7.4-alpine
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 1s
      timeout: 3s
      retries: 30
    stop_grace_period: 5s

  gateway:
    build:
      context: .
      dockerfile: Dockerfile.tools
    entrypoint: ["/gateway"]
    environment:
      HTTP_ADDR: ":9090"
    ports:
      - "9090:9090"
    stop_grace_period: 2s

  generator:
    build:
      context: .
      dockerfile: Dockerfile.tools
    entrypoint: ["/generator"]
    depends_on:
      kafka:
        condition: service_healthy
    environment:
      HTTP_ADDR: ":8091"
      KAFKA_BROKERS: "kafka:9092"
      KAFKA_TOPIC: "${KAFKA_TOPIC:-charges}"
    ports:
      - "8091:8091"
    stop_grace_period: 2s

  checker:
    build:
      context: .
      dockerfile: Dockerfile.tools
    entrypoint: ["/checker"]
    depends_on:
      kafka:
        condition: service_healthy
    environment:
      HTTP_ADDR: ":8090"
      KAFKA_BROKERS: "kafka:9092"
      KAFKA_TOPIC: "${KAFKA_TOPIC:-charges}"
      DLQ_TOPIC: "${DLQ_TOPIC:-charges.dlq}"
      GATEWAY_URL: "http://gateway:9090"
    ports:
      - "8090:8090"
    stop_grace_period: 2s

  notifier:
    build: .
    depends_on:
      kafka:
        condition: service_healthy
      redis:
        condition: service_healthy
      gateway:
        condition: service_started
    environment:
      HTTP_ADDR: "${HTTP_ADDR:-:8080}"
      KAFKA_BROKERS: "kafka:9092"
      KAFKA_TOPIC: "${KAFKA_TOPIC:-charges}"
      KAFKA_GROUP: "${KAFKA_GROUP:-notifier}"
      DLQ_TOPIC: "${DLQ_TOPIC:-charges.dlq}"
      GATEWAY_URL: "http://gateway:9090"
      GATEWAY_TIMEOUT: "${GATEWAY_TIMEOUT:-1s}"
      RETRY_BASE: "${RETRY_BASE:-100ms}"
      RETRY_MAX_DELAY: "${RETRY_MAX_DELAY:-5s}"
      WORKERS: "${WORKERS:-4}"
      REDIS_ADDR: "redis:6379"
      DEDUP_TTL: "${DEDUP_TTL:-168h}"
      SHUTDOWN_TIMEOUT: "${SHUTDOWN_TIMEOUT:-5s}"
      LOG_LEVEL: "${LOG_LEVEL:-info}"
    ports:
      - "8080:8080"
    # Срок, после которого compose убивает контейнер сигналом KILL.
    # SHUTDOWN_TIMEOUT должен быть меньше, чтобы отправщик успел закрыться сам.
    stop_grace_period: 10s
__LAB_FILE_EOF__
    ;;
  "go.mod")
    cat <<'__LAB_FILE_EOF__'
module notifier

go 1.27

require (
	// Клиент Redis для отметок об отправленных письмах. Подключён заранее:
	// go.sum готов, и сборка в контейнере не ищет зависимостей.
	github.com/redis/go-redis/v9 v9.23.0
	github.com/twmb/franz-go v1.22.1
	github.com/twmb/franz-go/pkg/kadm v1.19.0
)

require (
	github.com/cespare/xxhash/v2 v2.3.0 // indirect
	github.com/klauspost/compress v1.20.0 // indirect
	github.com/pierrec/lz4/v4 v4.1.30 // indirect
	github.com/twmb/franz-go/pkg/kmsg v1.14.0 // indirect
	go.uber.org/atomic v1.12.0 // indirect
	golang.org/x/sys v0.48.0 // indirect
)
__LAB_FILE_EOF__
    ;;
  "go.sum")
    cat <<'__LAB_FILE_EOF__'
github.com/bsm/ginkgo/v2 v2.12.0 h1:Ny8MWAHyOepLGlLKYmXG4IEkioBysk6GpaRTLC8zwWs=
github.com/bsm/ginkgo/v2 v2.12.0/go.mod h1:SwYbGRRDovPVboqFv0tPTcG1sN61LM1Z4ARdbAV9g4c=
github.com/bsm/gomega v1.27.10 h1:yeMWxP2pV2fG3FgAODIY8EiRE3dy0aeFYt4l7wh6yKA=
github.com/bsm/gomega v1.27.10/go.mod h1:JyEr/xRbxbtgWNi8tIEVPUYZ5Dzef52k01W3YH0H+O0=
github.com/cespare/xxhash/v2 v2.3.0 h1:UL815xU9SqsFlibzuggzjXhog7bL6oX9BbNZnL2UFvs=
github.com/cespare/xxhash/v2 v2.3.0/go.mod h1:VGX0DQ3Q6kWi7AoAeZDth3/j3BFtOZR5XLFGgcrjCOs=
github.com/klauspost/compress v1.20.0 h1:a3C1ke2ohxFymNlb2HWAHjDeKCI90scRskErZkR0ezA=
github.com/klauspost/compress v1.20.0/go.mod h1:LUdAzn7YLVvxLpc7y3V1m40wESHTgc1422pwwBSKYuI=
github.com/klauspost/cpuid/v2 v2.4.0 h1:S6Hrbc7+ywsr0r+RLapfGBHfyefhCTwEh3A0tV913Dw=
github.com/klauspost/cpuid/v2 v2.4.0/go.mod h1:19jmZ9mjzoF//ddRSUsv0zfBTJWh3QJh9FNxZTMrGxU=
github.com/pierrec/lz4/v4 v4.1.30 h1:cchX8N2DVP668WkElI9QMwVyoNabLkq1LofDHFeIrdg=
github.com/pierrec/lz4/v4 v4.1.30/go.mod h1:EoQMVJgeeEOMsCqCzqFm2O0cJvljX2nGZjcRIPL34O4=
github.com/redis/go-redis/v9 v9.23.0 h1:/TTVdJa8BRNsybwwGGnmiYktHNlUXtbOQxlWpHBPL3s=
github.com/redis/go-redis/v9 v9.23.0/go.mod h1:EWP2UUk+XDaI1s5nQB5mablZN6vccXlmBQTyfnF87D0=
github.com/stretchr/testify v1.12.1 h1:EuwCh5fleGS7H32xRwO3wRGT7DxrDhLAT6FF8MpWDWE=
github.com/stretchr/testify v1.12.1/go.mod h1:MDEgiDPPsNp5cuIrHPPCyornHKgEVbtFUmoNlxoYthg=
github.com/twmb/franz-go v1.22.1 h1:J7Xixbb7k0Itl39eaBot5PIblZh9IL3ZKYgo2yzlf40=
github.com/twmb/franz-go v1.22.1/go.mod h1:b2qISbZgMTJRcIsltVqPz4+Bb2Lw/9bN+/Gd0C07kYw=
github.com/twmb/franz-go/pkg/kadm v1.19.0 h1:5Nx/WWFkpNUi8Z55Skxvn9x5HOCjw+BUntSNB1kLglk=
github.com/twmb/franz-go/pkg/kadm v1.19.0/go.mod h1:emmsx5J7YPU9A7UHcSoz0fBMYVmCcJO2etylJeU0VHU=
github.com/twmb/franz-go/pkg/kmsg v1.14.0 h1:gSxrBEKWl3qnsx3QKWol5OEVujuPmIoDkhMt3didFKM=
github.com/twmb/franz-go/pkg/kmsg v1.14.0/go.mod h1:+DPt4NC8RmI6hqb8G09+3giKObE6uD2Eya6CfqBpeJY=
github.com/zeebo/xxh3 v1.1.0 h1:s7DLGDK45Dyfg7++yxI0khrfwq9661w9EN78eP/UZVs=
github.com/zeebo/xxh3 v1.1.0/go.mod h1:IisAie1LELR4xhVinxWS5+zf1lA4p0MW4T+w+W07F5s=
go.uber.org/atomic v1.12.0 h1:BvcXdFKuviU4fTL/f+SxdQ5qJX/Jix8pAkgdUcb3XOE=
go.uber.org/atomic v1.12.0/go.mod h1:I6c4cg+6HCxRjfjSsYtApoFILnpc0CGUdGkXVqbYVNk=
go.yaml.in/yaml/v3 v3.0.5 h1:N6y/pJk8buWs9NY5ERU2HSMfm+IuD/OtfdAnq6kESPw=
go.yaml.in/yaml/v3 v3.0.5/go.mod h1:HVTZu1O7/Vkt2N+BFy8Zza+lnLsABggaTM2ZpNIGuKg=
golang.org/x/sys v0.48.0 h1:bbX/i/6MgT9BVLM9RT1thmxL04yeTAhbEz4SyadbXoo=
golang.org/x/sys v0.48.0/go.mod h1:hNLxWAXmnKAxqDtdwIYC4bM9oQPEecfsnNMuSxOs3og=
__LAB_FILE_EOF__
    ;;
  "internal/broker/broker.go")
    cat <<'__LAB_FILE_EOF__'
// Package broker — готовые части работы с брокером. Менять нельзя.
//
// Потребителя создаёт NewConsumer; читает, коммитит и закрывает его
// отправщик сам, методами *kgo.Client:
//
//	fetches := cl.PollRecords(ctx, n)  // ждёт записи; при отмене ctx возвращается
//	fetches.Records()                  // записи в порядке разделов и смещений
//	cl.CommitRecords(ctx, records...)  // коммитит смещение за последней записью каждого раздела
//	cl.AllowRebalance()                // после обработки и коммита того, что вернул PollRecords
//	cl.Close()                         // выходит из группы и закрывает соединения
//
// Producer публикует в топик недоставленных, Lag считает отставание группы.
package broker

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/twmb/franz-go/pkg/kadm"
	"github.com/twmb/franz-go/pkg/kgo"
)

// NewConsumer создаёт клиента, читающего topic в группе group.
//
// Автоматический коммит выключен: смещения коммитит отправщик. Новая группа
// читает топик с начала. Ребалансировка откладывается, пока отправщик
// обрабатывает полученные записи: её разрешает вызов AllowRebalance, который
// обязателен после каждого PollRecords, вернувшего записи, и перед Close.
//
// Срок сессии — 6 секунд. Участника, убитого без выхода из группы, брокер
// считает живым до истечения этого срока и его разделы никому не отдаёт:
// отправщик, поднятый после KILL, начинает читать через несколько секунд.
// После Close участник выходит из группы сам, и задержки нет.
func NewConsumer(brokers []string, group, topic string) (*kgo.Client, error) {
	cl, err := kgo.NewClient(
		kgo.SeedBrokers(brokers...),
		kgo.ConsumerGroup(group),
		kgo.ConsumeTopics(topic),
		kgo.ConsumeResetOffset(kgo.NewOffset().AtStart()),
		kgo.DisableAutoCommit(),
		kgo.BlockRebalanceOnPoll(),
		kgo.SessionTimeout(6*time.Second),
		kgo.HeartbeatInterval(2*time.Second),
		kgo.AllowAutoTopicCreation(),
		kgo.FetchMaxWait(500*time.Millisecond),
	)
	if err != nil {
		return nil, fmt.Errorf("потребитель: %w", err)
	}
	return cl, nil
}

// Lag возвращает отставание группы по разделам топика: конец лога минус
// закоммиченное смещение. Раздел без закоммиченного смещения отстаёт
// на всё, что в нём хранится.
func Lag(ctx context.Context, cl *kgo.Client, group, topic string) (map[int32]int64, error) {
	lags, err := kadm.NewClient(cl).Lag(ctx, group)
	if err != nil {
		return nil, fmt.Errorf("отставание: %w", err)
	}
	g, ok := lags[group]
	if !ok {
		return nil, errors.New("отставание: группа не найдена")
	}
	if g.FetchErr != nil {
		return nil, fmt.Errorf("отставание: %w", g.FetchErr)
	}
	out := map[int32]int64{}
	for p, l := range g.Lag[topic] {
		if l.Err != nil {
			return nil, fmt.Errorf("отставание: раздел %d: %w", p, l.Err)
		}
		out[p] = l.Lag
	}
	return out, nil
}

// Producer публикует сообщения в один топик.
type Producer struct {
	cl *kgo.Client
}

// NewProducer создаёт публикующего клиента. Соединение устанавливается при
// первой публикации, поэтому недоступный брокер здесь ошибкой не считается.
func NewProducer(brokers []string, topic string) (*Producer, error) {
	cl, err := kgo.NewClient(
		kgo.SeedBrokers(brokers...),
		kgo.DefaultProduceTopic(topic),
		kgo.AllowAutoTopicCreation(),
		kgo.RequiredAcks(kgo.AllISRAcks()),
		kgo.ProducerLinger(0),
		// Буфер на одну запись: запись, ожидание которой оборвано по сроку,
		// остаётся в буфере и может дойти позже, а следующий Publish ждёт
		// места и обрывается по своему сроку. Так после долгого отказа
		// в топик попадает не больше одной лишней копии.
		kgo.MaxBufferedRecords(1),
		kgo.RecordDeliveryTimeout(10*time.Second),
	)
	if err != nil {
		return nil, fmt.Errorf("публикация: %w", err)
	}
	return &Producer{cl: cl}, nil
}

// Publish записывает сообщение в топик и ждёт подтверждения.
//
// Ошибка означает, что подтверждения не было. Записал ли брокер сообщение,
// по ошибке узнать нельзя: подтверждение могло потеряться по дороге назад.
// Срок ctx соблюдается.
func (p *Producer) Publish(ctx context.Context, key, value []byte, headers map[string]string) error {
	rec := &kgo.Record{Key: key, Value: value}
	for k, v := range headers {
		rec.Headers = append(rec.Headers, kgo.RecordHeader{Key: k, Value: []byte(v)})
	}
	done := make(chan error, 1)
	p.cl.Produce(ctx, rec, func(_ *kgo.Record, err error) { done <- err })
	select {
	case err := <-done:
		if err != nil {
			return fmt.Errorf("публикация: %w", err)
		}
		return nil
	case <-ctx.Done():
		return fmt.Errorf("публикация: подтверждения нет: %w", ctx.Err())
	}
}

// Close закрывает соединения с брокером.
func (p *Producer) Close() {
	p.cl.Close()
}
__LAB_FILE_EOF__
    ;;
  "internal/config/config.go")
    cat <<'__LAB_FILE_EOF__'
// Package config читает конфигурацию отправщика из переменных окружения.
package config

// TODO: разобрать переменные окружения из задания и проверить значения.
// Отправщик с некорректной конфигурацией стартовать не должен.
__LAB_FILE_EOF__
    ;;
  "internal/notifier/notifier.go")
    cat <<'__LAB_FILE_EOF__'
// Package notifier — отправщик: читает события о списаниях и передаёт их шлюзу.
package notifier

// TODO: клиент шлюза с различением временного и окончательного отказа;
// отметки об отправленных письмах в Redis; обработка события с повторами
// временных отказов и переносом в топик недоставленных; цикл чтения, который
// раздаёт события рабочим и коммитит смещения обработанных; счётчики
// и отставание для GET /stats.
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
