package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"billing/internal/billing"
	"billing/internal/broker"
	"billing/internal/config"
	"billing/internal/storage"
)

func main() {
	if err := run(); err != nil {
		slog.Error("billing service stopped", "error", err)
		os.Exit(1)
	}
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return fmt.Errorf("invalid configuration: %w", err)
	}
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: cfg.LogLevel}))
	slog.SetDefault(logger)

	pool, err := pgxpool.New(context.Background(), cfg.DatabaseURL)
	if err != nil {
		return fmt.Errorf("database pool: %w", err)
	}
	defer pool.Close()
	pingCtx, pingCancel := context.WithTimeout(context.Background(), 10*time.Second)
	if err := pool.Ping(pingCtx); err != nil {
		pingCancel()
		return fmt.Errorf("database connection: %w", err)
	}
	pingCancel()

	brokerClient, err := broker.New(cfg.KafkaBrokers, cfg.KafkaTopic)
	if err != nil {
		return err
	}
	defer brokerClient.Close()

	store := storage.New(pool, cfg.IdempotencyTTL)
	server := &http.Server{
		Addr:              cfg.HTTPAddr,
		Handler:           billing.NewHandler(store, logger),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	ctx, stopSignal := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stopSignal()
	relay := billing.NewRelay(store, brokerClient, cfg.RelayInterval, cfg.RelayBatch, cfg.ShutdownTimeout, logger)
	relayStop := make(chan struct{})
	relayDone := make(chan struct{})
	go func() {
		defer close(relayDone)
		relay.Run(ctx, relayStop)
	}()

	serverErr := make(chan error, 1)
	go func() {
		serverErr <- server.ListenAndServe()
	}()

	select {
	case err := <-serverErr:
		close(relayStop)
		<-relayDone
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			return fmt.Errorf("HTTP server: %w", err)
		}
		return nil
	case <-ctx.Done():
	}

	logger.Info("shutdown started")
	shutdownCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), cfg.ShutdownTimeout)
	defer cancel()
	httpErr := server.Shutdown(shutdownCtx)
	close(relayStop)
	select {
	case <-relayDone:
	case <-shutdownCtx.Done():
		_ = server.Close()
		return fmt.Errorf("shutdown timed out: %w", shutdownCtx.Err())
	}
	if httpErr != nil {
		_ = server.Close()
		return fmt.Errorf("HTTP shutdown: %w", httpErr)
	}
	logger.Info("shutdown completed")
	return nil
}
