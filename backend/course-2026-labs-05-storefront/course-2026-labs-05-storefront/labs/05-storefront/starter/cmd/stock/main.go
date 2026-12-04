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
