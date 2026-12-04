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
