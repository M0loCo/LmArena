#!/usr/bin/env bash
#
# Каркас практики 03 (03-billing).
# Сгенерирован tools/pack-lab.sh — вручную не править.
#
# Развернуть каркас:      ./lab03-init.sh
# Сверить с текущей:      ./lab03-init.sh --check
#
set -euo pipefail

LAB_DIR="${LAB_DIR:-lab03}"
STARTER_VERSION="bf1b1671be35"
PACKED_AT="2026-10-02"

FILES=(
  ".golangci.yml"
  "Dockerfile"
  "Dockerfile.tools"
  "Makefile"
  "cmd/billing/main.go"
  "cmd/checker/main.go"
  "cmd/migrate/main.go"
  "docker-compose.yml"
  "go.mod"
  "go.sum"
  "internal/billing/billing.go"
  "internal/broker/broker.go"
  "internal/config/config.go"
  "internal/storage/storage.go"
  "migrations/0001_accounts.sql"
)

INFRA=(
  "go.mod"
  "go.sum"
  "Makefile"
  "Dockerfile"
  "Dockerfile.tools"
  "docker-compose.yml"
  ".golangci.yml"
  "cmd/checker/main.go"
  "cmd/migrate/main.go"
  "internal/broker/broker.go"
  "migrations/0001_accounts.sql"
)

NEXT=(
  '  cd lab03 && make up        # поднять базу, брокер, подписчика и сервис'
  '  cd lab03 && make migrate   # применить миграции'
  '  cd lab03 && make verify    # отчёт сверяющего подписчика'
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
RUN CGO_ENABLED=0 go build -o /out/billing ./cmd/billing

FROM alpine:3.21
COPY --from=build /out/billing /billing
EXPOSE 8080
ENTRYPOINT ["/billing"]
__LAB_FILE_EOF__
    ;;
  "Dockerfile.tools")
    cat <<'__LAB_FILE_EOF__'
# Образ готовых инструментов: сверяющий подписчик и мигратор.
#
# Миграции копируются в образ, а не монтируются: под docker-in-docker в CI
# демон не видит файлов задания. Поэтому make migrate пересобирает образ —
# так новая миграция попадает внутрь.
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /out/checker ./cmd/checker \
 && CGO_ENABLED=0 go build -o /out/migrate ./cmd/migrate

FROM alpine:3.21
COPY --from=build /out/checker /out/migrate /
COPY migrations /migrations
__LAB_FILE_EOF__
    ;;
  "Makefile")
    cat <<'__LAB_FILE_EOF__'
.PHONY: build test race lint up down migrate verify topic psql logs clean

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

# Останавливает систему и удаляет данные базы и топика.
down:
	docker compose down -v

# Пересобирает образ с миграциями и применяет те, что ещё не применены.
migrate:
	docker compose run --rm --build migrate

# Отчёт сверяющего подписчика: суммы событий против балансов в базе.
verify:
	@curl -sS localhost:8090/report

# Все сообщения топика, включая повторы.
topic:
	@curl -sS localhost:8090/topic

psql:
	docker compose exec postgres psql -U billing billing

logs:
	docker compose logs -f billing

clean:
	go clean -testcache
__LAB_FILE_EOF__
    ;;
  "cmd/billing/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда billing — сервис списаний.
package main

// TODO: прочитать конфигурацию, открыть хранилище и клиента брокера,
// запустить релей и HTTP-сервер. По SIGTERM остановиться корректно:
// дождаться начатых запросов и текущего цикла релея.
func main() {
	panic("не реализовано")
}
__LAB_FILE_EOF__
    ;;
  "cmd/checker/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда checker — сверяющий подписчик. Дан готовым, менять нельзя.
//
// Читает топик с начала и складывает списания по счетам, учитывая каждый
// charge_id один раз. По запросу сравнивает результат с балансами в базе.
//
//	GET /report              таблица расхождений
//	GET /report?format=json  то же для автопроверок
//	GET /topic               все сообщения топика, включая повторы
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
	"strconv"
	"strings"
	"sync"
	"syscall"
	"text/tabwriter"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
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
	dsn := os.Getenv("DATABASE_URL")
	brokers := os.Getenv("KAFKA_BROKERS")
	if dsn == "" || brokers == "" {
		return errors.New("нужны DATABASE_URL и KAFKA_BROKERS")
	}
	initial, err := strconv.ParseInt(env("INITIAL_BALANCE", "100000"), 10, 64)
	if err != nil {
		return fmt.Errorf("INITIAL_BALANCE: %w", err)
	}

	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()

	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		return fmt.Errorf("база: %w", err)
	}
	defer pool.Close()

	cl, err := kgo.NewClient(
		kgo.SeedBrokers(strings.Split(brokers, ",")...),
		kgo.ConsumeTopics(topic),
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
		initial:  initial,
		pool:     pool,
		admin:    kadm.NewClient(cl),
		charges:  map[string]event{},
		sums:     map[string]int64{},
		consumed: map[int32]int64{},
	}
	go c.consume(ctx, cl, log)

	mux := http.NewServeMux()
	mux.HandleFunc("GET /report", c.handleReport)
	mux.HandleFunc("GET /topic", c.handleTopic)
	srv := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}

	go func() {
		<-ctx.Done()
		shCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 2*time.Second)
		defer cancel()
		_ = srv.Shutdown(shCtx)
	}()

	log.Info("сверяющий подписчик запущен", "addr", addr, "topic", topic)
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

type message struct {
	Partition int32
	Offset    int64
	Key       string
	Value     string
}

type checker struct {
	topic   string
	initial int64
	pool    *pgxpool.Pool
	admin   *kadm.Client

	mu        sync.Mutex
	messages  []message
	charges   map[string]event // первое событие с данным charge_id
	sums      map[string]int64 // сумма списаний по счёту без повторов
	repeats   int              // повторы того же события
	conflicts []string         // тот же charge_id с другим содержимым
	invalid   []string         // сообщения, которые не разбираются
	consumed  map[int32]int64  // следующее непрочитанное смещение по разделам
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
		fetches.EachRecord(c.apply)
	}
}

func (c *checker) apply(r *kgo.Record) {
	c.mu.Lock()
	defer c.mu.Unlock()

	c.consumed[r.Partition] = r.Offset + 1
	c.messages = append(c.messages, message{r.Partition, r.Offset, string(r.Key), string(r.Value)})
	where := fmt.Sprintf("раздел %d, смещение %d", r.Partition, r.Offset)

	var e event
	if err := json.Unmarshal(r.Value, &e); err != nil {
		c.invalid = append(c.invalid, where+": тело не разбирается как JSON")
		return
	}
	switch {
	case e.ChargeID == "" || e.AccountID == "":
		c.invalid = append(c.invalid, where+": пустой charge_id или account_id")
		return
	case e.Amount <= 0:
		c.invalid = append(c.invalid, where+": amount не положителен")
		return
	case string(r.Key) != e.AccountID:
		c.invalid = append(c.invalid, where+": ключ сообщения не совпадает с account_id")
		return
	}

	if first, seen := c.charges[e.ChargeID]; seen {
		if first == e {
			c.repeats++
		} else {
			c.conflicts = append(c.conflicts, where+": "+e.ChargeID+" уже приходил с другим содержимым")
		}
		return
	}
	c.charges[e.ChargeID] = e
	c.sums[e.AccountID] += e.Amount
}

// caughtUp ждёт, пока прочитано всё, что было в топике на момент вызова.
// Без этого отчёт отставал бы от топика на время чтения.
func (c *checker) caughtUp(ctx context.Context) error {
	ends, err := c.admin.ListEndOffsets(ctx, c.topic)
	if err != nil {
		return err
	}
	want := map[int32]int64{}
	ends.Each(func(o kadm.ListedOffset) {
		if o.Err == nil {
			want[o.Partition] = o.Offset
		}
	})
	for {
		c.mu.Lock()
		done := true
		for p, end := range want {
			if c.consumed[p] < end {
				done = false
			}
		}
		c.mu.Unlock()
		if done {
			return nil
		}
		select {
		case <-ctx.Done():
			return errors.New("не удалось дочитать топик")
		case <-time.After(50 * time.Millisecond):
		}
	}
}

type accountRow struct {
	AccountID string `json:"account_id"`
	EventsSum int64  `json:"events_sum"`
	Balance   *int64 `json:"balance"` // nil — счёта нет в базе
	Diff      int64  `json:"diff"`    // списано в базе минус списано по событиям
}

type report struct {
	Accounts   []accountRow `json:"accounts"`
	Messages   int          `json:"messages"`
	Charges    int          `json:"charges"`
	Repeats    int          `json:"repeats"`
	Conflicts  []string     `json:"conflicts"`
	Invalid    []string     `json:"invalid"`
	Consistent bool         `json:"consistent"`
}

func (c *checker) build(ctx context.Context) (report, error) {
	balances := map[string]int64{}
	rows, err := c.pool.Query(ctx, "SELECT id, balance FROM accounts")
	if err != nil {
		return report{}, fmt.Errorf("чтение балансов (выполнен ли make migrate?): %w", err)
	}
	for rows.Next() {
		var id string
		var b int64
		if err := rows.Scan(&id, &b); err != nil {
			return report{}, err
		}
		balances[id] = b
	}
	if err := rows.Err(); err != nil {
		return report{}, err
	}

	if err := c.caughtUp(ctx); err != nil {
		return report{}, err
	}

	c.mu.Lock()
	defer c.mu.Unlock()

	ids := map[string]bool{}
	for id := range balances {
		ids[id] = true
	}
	for id := range c.sums {
		ids[id] = true
	}

	r := report{
		Messages:  len(c.messages),
		Charges:   len(c.charges),
		Repeats:   c.repeats,
		Conflicts: append([]string{}, c.conflicts...),
		Invalid:   append([]string{}, c.invalid...),
	}
	r.Consistent = len(r.Conflicts) == 0 && len(r.Invalid) == 0
	for id := range ids {
		row := accountRow{AccountID: id, EventsSum: c.sums[id]}
		if b, ok := balances[id]; ok {
			row.Balance = &b
			row.Diff = (c.initial - b) - row.EventsSum
		} else {
			row.Diff = -row.EventsSum
		}
		if row.Diff != 0 || row.Balance == nil {
			r.Consistent = false
		}
		r.Accounts = append(r.Accounts, row)
	}
	sort.Slice(r.Accounts, func(i, j int) bool { return r.Accounts[i].AccountID < r.Accounts[j].AccountID })
	return r, nil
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
	tw := tabwriter.NewWriter(w, 0, 0, 3, ' ', tabwriter.AlignRight)
	_, _ = fmt.Fprintln(tw, "счёт\tсписано по событиям\tбаланс\tрасхождение\t")
	for _, a := range r.Accounts {
		bal := "нет в базе"
		if a.Balance != nil {
			bal = strconv.FormatInt(*a.Balance, 10)
		}
		_, _ = fmt.Fprintf(tw, "%s\t%d\t%s\t%d\t\n", a.AccountID, a.EventsSum, bal, a.Diff)
	}
	_ = tw.Flush()

	_, _ = fmt.Fprintf(w, "\nрасхождение = списано в базе − списано по событиям\n")
	_, _ = fmt.Fprintf(w, "сообщений в топике: %d, различных charge_id: %d, повторов: %d\n",
		r.Messages, r.Charges, r.Repeats)
	for _, s := range r.Conflicts {
		_, _ = fmt.Fprintln(w, "конфликт:", s)
	}
	for _, s := range r.Invalid {
		_, _ = fmt.Fprintln(w, "негодное сообщение:", s)
	}
	if r.Consistent {
		_, _ = fmt.Fprintln(w, "расхождений нет")
	} else {
		_, _ = fmt.Fprintln(w, "есть расхождения; списание, которое релей ещё не отправил, тоже видно как расхождение")
	}
}

func (c *checker) handleTopic(w http.ResponseWriter, req *http.Request) {
	ctx, cancel := context.WithTimeout(req.Context(), 5*time.Second)
	defer cancel()
	if err := c.caughtUp(ctx); err != nil {
		http.Error(w, err.Error(), http.StatusServiceUnavailable)
		return
	}

	c.mu.Lock()
	msgs := append([]message{}, c.messages...)
	c.mu.Unlock()

	sort.Slice(msgs, func(i, j int) bool {
		if msgs[i].Partition != msgs[j].Partition {
			return msgs[i].Partition < msgs[j].Partition
		}
		return msgs[i].Offset < msgs[j].Offset
	})
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	for _, m := range msgs {
		_, _ = fmt.Fprintf(w, "раздел %d  смещение %-4d  ключ %-8s  %s\n", m.Partition, m.Offset, m.Key, m.Value)
	}
	_, _ = fmt.Fprintf(w, "всего сообщений: %d\n", len(msgs))
}

func env(name, def string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return def
}
__LAB_FILE_EOF__
    ;;
  "cmd/migrate/main.go")
    cat <<'__LAB_FILE_EOF__'
// Команда migrate применяет миграции из каталога к базе. Дана готовой.
//
// Миграции — файлы *.sql, применяются в порядке имён, каждая в своей
// транзакции. Применённые записываются в таблицу schema_migrations вместе
// с контрольной суммой: повторный запуск пропускает их, а изменённый после
// применения файл останавливает работу с подсказкой.
package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
)

// Произвольное число: под этим ключом держится advisory-блокировка, чтобы
// два одновременных запуска не применяли одну миграцию дважды.
const lockKey = 3_000_001

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "migrate:", err)
		os.Exit(1)
	}
}

func run() error {
	dsn := os.Getenv("DATABASE_URL")
	if dsn == "" {
		return errors.New("не задан DATABASE_URL")
	}
	dir := os.Getenv("MIGRATIONS_DIR")
	if dir == "" {
		dir = "/migrations"
	}

	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()

	conn, err := connect(ctx, dsn)
	if err != nil {
		return err
	}
	defer func() { _ = conn.Close(context.Background()) }()

	if _, err := conn.Exec(ctx, "SELECT pg_advisory_lock($1)", lockKey); err != nil {
		return fmt.Errorf("блокировка: %w", err)
	}

	if _, err := conn.Exec(ctx, `CREATE TABLE IF NOT EXISTS schema_migrations (
		name       text PRIMARY KEY,
		checksum   text NOT NULL,
		applied_at timestamptz NOT NULL DEFAULT now()
	)`); err != nil {
		return fmt.Errorf("таблица schema_migrations: %w", err)
	}

	files, err := filepath.Glob(filepath.Join(dir, "*.sql"))
	if err != nil {
		return err
	}
	if len(files) == 0 {
		return fmt.Errorf("в %s нет файлов *.sql", dir)
	}
	sort.Strings(files)

	for _, path := range files {
		if err := apply(ctx, conn, path); err != nil {
			return err
		}
	}
	return nil
}

// connect ждёт базу до срока ctx: при первом подъёме она принимает соединения
// не сразу.
func connect(ctx context.Context, dsn string) (*pgx.Conn, error) {
	for {
		conn, err := pgx.Connect(ctx, dsn)
		if err == nil {
			return conn, nil
		}
		select {
		case <-ctx.Done():
			return nil, fmt.Errorf("подключение к базе: %w", err)
		case <-time.After(time.Second):
		}
	}
}

func apply(ctx context.Context, conn *pgx.Conn, path string) error {
	name := filepath.Base(path)
	body, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	sum := sha256.Sum256(body)
	checksum := hex.EncodeToString(sum[:])

	var applied string
	err = conn.QueryRow(ctx, "SELECT checksum FROM schema_migrations WHERE name = $1", name).Scan(&applied)
	switch {
	case err == nil && applied == checksum:
		fmt.Printf("  уже применена  %s\n", name)
		return nil
	case err == nil:
		return fmt.Errorf("%s изменена после применения; чтобы применить заново, "+
			"начните с чистой базы: make down && make up && make migrate", name)
	case !errors.Is(err, pgx.ErrNoRows):
		return fmt.Errorf("%s: %w", name, err)
	}

	tx, err := conn.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(context.WithoutCancel(ctx)) }()

	// Простой протокол без параметров допускает несколько операторов в одном
	// вызове — файл миграции выполняется целиком.
	if _, err := tx.Exec(ctx, string(body)); err != nil {
		return fmt.Errorf("%s: %w", name, err)
	}
	if _, err := tx.Exec(ctx,
		"INSERT INTO schema_migrations (name, checksum) VALUES ($1, $2)", name, checksum); err != nil {
		return fmt.Errorf("%s: %w", name, err)
	}
	if err := tx.Commit(ctx); err != nil {
		return fmt.Errorf("%s: %w", name, err)
	}
	fmt.Printf("  применена      %s\n", name)
	return nil
}
__LAB_FILE_EOF__
    ;;
  "docker-compose.yml")
    cat <<'__LAB_FILE_EOF__'
# Значения переменных сервиса берутся из окружения, если заданы, иначе
# используются умолчания: RELAY_INTERVAL=1h docker compose up -d billing
# доходит до сервиса без правки файла.

x-database-url: &database-url "postgres://billing:billing@postgres:5432/billing?sslmode=disable"

services:
  postgres:
    image: postgres:17-alpine
    environment:
      POSTGRES_USER: billing
      POSTGRES_PASSWORD: billing
      POSTGRES_DB: billing
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U billing -d billing"]
      interval: 1s
      timeout: 3s
      retries: 30
    stop_grace_period: 5s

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
      # Топик создаётся при первом обращении. Три раздела — чтобы ключ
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

  billing:
    build: .
    depends_on:
      postgres:
        condition: service_healthy
      kafka:
        condition: service_healthy
    environment:
      HTTP_ADDR: "${HTTP_ADDR:-:8080}"
      DATABASE_URL: *database-url
      KAFKA_BROKERS: "kafka:9092"
      KAFKA_TOPIC: "${KAFKA_TOPIC:-charges}"
      RELAY_INTERVAL: "${RELAY_INTERVAL:-200ms}"
      RELAY_BATCH: "${RELAY_BATCH:-100}"
      IDEMPOTENCY_TTL: "${IDEMPOTENCY_TTL:-24h}"
      SHUTDOWN_TIMEOUT: "${SHUTDOWN_TIMEOUT:-5s}"
      LOG_LEVEL: "${LOG_LEVEL:-info}"
    ports:
      - "8080:8080"
    # Срок, после которого compose убивает контейнер сигналом KILL.
    # SHUTDOWN_TIMEOUT должен быть меньше, чтобы сервис успел закрыться сам.
    stop_grace_period: 10s

  checker:
    build:
      context: .
      dockerfile: Dockerfile.tools
    entrypoint: ["/checker"]
    depends_on:
      postgres:
        condition: service_healthy
      kafka:
        condition: service_healthy
    environment:
      HTTP_ADDR: ":8090"
      DATABASE_URL: *database-url
      KAFKA_BROKERS: "kafka:9092"
      KAFKA_TOPIC: "${KAFKA_TOPIC:-charges}"
      INITIAL_BALANCE: "100000"
    ports:
      - "8090:8090"
    stop_grace_period: 2s

  # Запускается только из make migrate.
  migrate:
    build:
      context: .
      dockerfile: Dockerfile.tools
    entrypoint: ["/migrate"]
    profiles: ["tools"]
    depends_on:
      postgres:
        condition: service_healthy
    environment:
      DATABASE_URL: *database-url
__LAB_FILE_EOF__
    ;;
  "go.mod")
    cat <<'__LAB_FILE_EOF__'
module billing

go 1.27

require (
	github.com/jackc/pgx/v5 v5.11.0
	github.com/twmb/franz-go v1.22.1
	github.com/twmb/franz-go/pkg/kadm v1.19.0
)

require (
	github.com/jackc/pgpassfile v1.0.0 // indirect
	github.com/jackc/pgservicefile v0.0.0-20240606120523-5a60cdf6a761 // indirect
	github.com/jackc/puddle/v2 v2.2.2 // indirect
	github.com/klauspost/compress v1.20.0 // indirect
	github.com/pierrec/lz4/v4 v4.1.30 // indirect
	github.com/twmb/franz-go/pkg/kmsg v1.14.0 // indirect
	golang.org/x/sync v0.17.0 // indirect
	golang.org/x/text v0.29.0 // indirect
)
__LAB_FILE_EOF__
    ;;
  "go.sum")
    cat <<'__LAB_FILE_EOF__'
github.com/davecgh/go-spew v1.1.0/go.mod h1:J7Y8YcW2NihsgmVo/mv3lAwl/skON4iLHjSsI+c5H38=
github.com/davecgh/go-spew v1.1.1 h1:vj9j/u1bqnvCEfJOwUhtlOARqs3+rkHYY13jYWTU97c=
github.com/davecgh/go-spew v1.1.1/go.mod h1:J7Y8YcW2NihsgmVo/mv3lAwl/skON4iLHjSsI+c5H38=
github.com/jackc/pgpassfile v1.0.0 h1:/6Hmqy13Ss2zCq62VdNG8tM1wchn8zjSGOBJ6icpsIM=
github.com/jackc/pgpassfile v1.0.0/go.mod h1:CEx0iS5ambNFdcRtxPj5JhEz+xB6uRky5eyVu/W2HEg=
github.com/jackc/pgservicefile v0.0.0-20240606120523-5a60cdf6a761 h1:iCEnooe7UlwOQYpKFhBabPMi4aNAfoODPEFNiAnClxo=
github.com/jackc/pgservicefile v0.0.0-20240606120523-5a60cdf6a761/go.mod h1:5TJZWKEWniPve33vlWYSoGYefn3gLQRzjfDlhSJ9ZKM=
github.com/jackc/pgx/v5 v5.11.0 h1:IzBBtyK9AHqf98cctWFifYSci2hgQR/cd56wB4p+ogg=
github.com/jackc/pgx/v5 v5.11.0/go.mod h1:mal1tBGAFfLHvZzaYh77YS/eC6IX9OWbRV1QIIM0Jn4=
github.com/jackc/puddle/v2 v2.2.2 h1:PR8nw+E/1w0GLuRFSmiioY6UooMp6KJv0/61nB7icHo=
github.com/jackc/puddle/v2 v2.2.2/go.mod h1:vriiEXHvEE654aYKXXjOvZM39qJ0q+azkZFrfEOc3H4=
github.com/klauspost/compress v1.20.0 h1:a3C1ke2ohxFymNlb2HWAHjDeKCI90scRskErZkR0ezA=
github.com/klauspost/compress v1.20.0/go.mod h1:LUdAzn7YLVvxLpc7y3V1m40wESHTgc1422pwwBSKYuI=
github.com/pierrec/lz4/v4 v4.1.30 h1:cchX8N2DVP668WkElI9QMwVyoNabLkq1LofDHFeIrdg=
github.com/pierrec/lz4/v4 v4.1.30/go.mod h1:EoQMVJgeeEOMsCqCzqFm2O0cJvljX2nGZjcRIPL34O4=
github.com/pmezard/go-difflib v1.0.0 h1:4DBwDE0NGyQoBHbLQYPwSUPoCMWR5BEzIk/f1lZbAQM=
github.com/pmezard/go-difflib v1.0.0/go.mod h1:iKH77koFhYxTK1pcRnkKkqfTogsbg7gZNVY4sRDYZ/4=
github.com/stretchr/objx v0.1.0/go.mod h1:HFkY916IF+rwdDfMAkV7OtwuqBVzrE8GR6GFx+wExME=
github.com/stretchr/testify v1.3.0/go.mod h1:M5WIy9Dh21IEIfnGCwXGc5bZfKNJtfHm1UVUgZn+9EI=
github.com/stretchr/testify v1.7.0/go.mod h1:6Fq8oRcR53rry900zMqJjRRixrwX3KX962/h/Wwjteg=
github.com/stretchr/testify v1.11.1 h1:7s2iGBzp5EwR7/aIZr8ao5+dra3wiQyKjjFuvgVKu7U=
github.com/stretchr/testify v1.11.1/go.mod h1:wZwfW3scLgRK+23gO65QZefKpKQRnfz6sD981Nm4B6U=
github.com/twmb/franz-go v1.22.1 h1:J7Xixbb7k0Itl39eaBot5PIblZh9IL3ZKYgo2yzlf40=
github.com/twmb/franz-go v1.22.1/go.mod h1:b2qISbZgMTJRcIsltVqPz4+Bb2Lw/9bN+/Gd0C07kYw=
github.com/twmb/franz-go/pkg/kadm v1.19.0 h1:5Nx/WWFkpNUi8Z55Skxvn9x5HOCjw+BUntSNB1kLglk=
github.com/twmb/franz-go/pkg/kadm v1.19.0/go.mod h1:emmsx5J7YPU9A7UHcSoz0fBMYVmCcJO2etylJeU0VHU=
github.com/twmb/franz-go/pkg/kmsg v1.14.0 h1:gSxrBEKWl3qnsx3QKWol5OEVujuPmIoDkhMt3didFKM=
github.com/twmb/franz-go/pkg/kmsg v1.14.0/go.mod h1:+DPt4NC8RmI6hqb8G09+3giKObE6uD2Eya6CfqBpeJY=
golang.org/x/sync v0.17.0 h1:l60nONMj9l5drqw6jlhIELNv9I0A4OFgRsG9k2oT9Ug=
golang.org/x/sync v0.17.0/go.mod h1:9KTHXmSnoGruLpwFjVSX0lNNA75CykiMECbovNTZqGI=
golang.org/x/text v0.29.0 h1:1neNs90w9YzJ9BocxfsQNHKuAT4pkghyXc4nhZ6sJvk=
golang.org/x/text v0.29.0/go.mod h1:7MhJOA9CD2qZyOKYazxdYMF85OwPdEr9jTtBpO7ydH4=
gopkg.in/check.v1 v0.0.0-20161208181325-20d25e280405/go.mod h1:Co6ibVJAznAaIkqp8huTwlJQCZ016jof/cbN4VW5Yz0=
gopkg.in/yaml.v3 v3.0.0-20200313102051-9f266ea9e77c/go.mod h1:K4uyk7z7BCEPqu6E+C64Yfv1cQ7kz7rIZviUmN+EgEM=
gopkg.in/yaml.v3 v3.0.1 h1:fxVm/GzAzEWqLHuvctI91KS9hhNmmWOoWu0XTYJS7CA=
gopkg.in/yaml.v3 v3.0.1/go.mod h1:K4uyk7z7BCEPqu6E+C64Yfv1cQ7kz7rIZviUmN+EgEM=
__LAB_FILE_EOF__
    ;;
  "internal/billing/billing.go")
    cat <<'__LAB_FILE_EOF__'
// Package billing — HTTP-слой сервиса и релей исходящих сообщений.
package billing

// TODO: маршруты POST /charges и GET /accounts/{id} из задания с записью
// в журнал по запросу; релей — горутина, которая переносит исходящие
// сообщения из базы в брокер.
__LAB_FILE_EOF__
    ;;
  "internal/broker/broker.go")
    cat <<'__LAB_FILE_EOF__'
// Package broker — клиент брокера сообщений. Дан готовым, менять нельзя.
//
// От брокера в этой практике нужна одна операция: записать сообщение в топик
// и дождаться подтверждения. Publish возвращает nil, только когда брокер
// подтвердил запись.
package broker

import (
	"context"
	"fmt"
	"time"

	"github.com/twmb/franz-go/pkg/kgo"
)

// Client публикует сообщения в один топик.
type Client struct {
	cl *kgo.Client
}

// New создаёт клиента. Соединение с брокером устанавливается при первой
// публикации, поэтому недоступный брокер здесь ошибкой не считается.
func New(brokers []string, topic string) (*Client, error) {
	cl, err := kgo.NewClient(
		kgo.SeedBrokers(brokers...),
		kgo.DefaultProduceTopic(topic),
		kgo.AllowAutoTopicCreation(),
		kgo.RequiredAcks(kgo.AllISRAcks()),
		kgo.ProducerLinger(0),
		// Буфер на одну запись. Пока брокер лежит, запись, отправка которой
		// оборвана по сроку, остаётся в буфере и может дойти позже; следующий
		// Publish ждёт места в буфере и обрывается по своему сроку. Так после
		// долгого отказа в топик попадает не больше одной лишней копии.
		kgo.MaxBufferedRecords(1),
		kgo.RecordDeliveryTimeout(10*time.Second),
	)
	if err != nil {
		return nil, fmt.Errorf("клиент брокера: %w", err)
	}
	return &Client{cl: cl}, nil
}

// Publish записывает сообщение с ключом key в топик и ждёт подтверждения.
//
// Ошибка означает, что подтверждения не было. Записал ли брокер сообщение,
// по ошибке узнать нельзя: подтверждение могло потеряться по дороге назад.
//
// Срок ctx соблюдается: по его истечении Publish возвращает ошибку, даже если
// запись уже ушла к брокеру и подтверждение ещё может прийти.
func (c *Client) Publish(ctx context.Context, key string, value []byte) error {
	rec := &kgo.Record{Key: []byte(key), Value: value}
	done := make(chan error, 1)
	// ProduceSync учитывает ctx, только пока запись ждёт места в буфере,
	// поэтому ожидание подтверждения сделано здесь.
	c.cl.Produce(ctx, rec, func(_ *kgo.Record, err error) { done <- err })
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
func (c *Client) Close() {
	c.cl.Close()
}
__LAB_FILE_EOF__
    ;;
  "internal/config/config.go")
    cat <<'__LAB_FILE_EOF__'
// Package config читает конфигурацию сервиса из переменных окружения.
package config

// TODO: разобрать переменные окружения из задания и проверить значения.
// Сервис с некорректной конфигурацией стартовать не должен.
__LAB_FILE_EOF__
    ;;
  "internal/storage/storage.go")
    cat <<'__LAB_FILE_EOF__'
// Package storage — работа с PostgreSQL.
package storage

// TODO: списание вместе с записью о ключе идемпотентности и исходящим
// сообщением в одной транзакции, чтение баланса, выборка и отметка
// исходящих сообщений для релея.
__LAB_FILE_EOF__
    ;;
  "migrations/0001_accounts.sql")
    cat <<'__LAB_FILE_EOF__'
-- Счета. Дано каркасом.
CREATE TABLE accounts (
    id      text PRIMARY KEY,
    balance bigint NOT NULL CHECK (balance >= 0)
);

INSERT INTO accounts (id, balance) VALUES
    ('acc-1', 100000),
    ('acc-2', 100000),
    ('acc-3', 100000);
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
  echo "Изменённые файлы с кодом — это нормально, работа в них и ведётся."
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
  echo "Файлы с вашим кодом не тронуты."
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
