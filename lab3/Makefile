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

down:
	docker compose down -v

migrate:
	docker compose run --rm --build migrate

verify:
	@curl -sS localhost:8090/report

topic:
	@curl -sS localhost:8090/topic

psql:
	docker compose exec postgres psql -U billing billing

logs:
	docker compose logs -f billing

clean:
	go clean -testcache
