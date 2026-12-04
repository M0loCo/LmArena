.PHONY: build test race lint up down clean provider-mode stats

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

down:
	docker compose down -v

clean:
	go clean -testcache

provider-mode:
	curl -s -X POST localhost:9090/admin/mode -H 'Content-Type: application/json' -d '$(MODE)'

stats:
	@curl -s localhost:9090/admin/stats; echo
