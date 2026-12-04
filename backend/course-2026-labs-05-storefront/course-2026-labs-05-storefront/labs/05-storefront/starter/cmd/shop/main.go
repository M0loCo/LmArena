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
