# Default stacks
DEV_COMPOSE = docker compose -f compose.dev.yaml
BENCH_COMPOSE = docker compose -f compose.dev.yaml -f compose.benchmark.yaml

# Default benchmark arguments (e.g., make bench-run SOURCE=github SCENARIO=spike TOPOLOGY=scheduler)
SOURCE ?= stripe
SCENARIO ?= spike
TOPOLOGY ?= worker
TIER ?= 2vcpu-4gb

# Map TOPOLOGY to Compose profile and queue/buffer drivers for manual bench targets
ifeq ($(TOPOLOGY),worker)
  BENCH_PROFILE = --profile stream-worker
  BENCH_ENV = BENCHMARK_TIER=$(TIER) BENCHMARK_QUEUE_CONNECTION=redis WEBHOOK_SHIELD_BUFFER_DRIVER=redis WEBHOOK_SHIELD_BUFFER_CONSUMER=daemon
else ifeq ($(TOPOLOGY),scheduler)
  BENCH_PROFILE =
  BENCH_ENV = BENCHMARK_TIER=$(TIER) BENCHMARK_QUEUE_CONNECTION=redis WEBHOOK_SHIELD_BUFFER_DRIVER=redis WEBHOOK_SHIELD_BUFFER_CONSUMER=queue
else ifeq ($(TOPOLOGY),db-only)
  BENCH_PROFILE =
  BENCH_ENV = BENCHMARK_TIER=$(TIER) BENCHMARK_QUEUE_CONNECTION=database WEBHOOK_SHIELD_BUFFER_DRIVER=database WEBHOOK_SHIELD_BUFFER_CONSUMER=queue
else
  $(error Invalid TOPOLOGY '$(TOPOLOGY)'. Expected: worker | scheduler | db-only)
endif

.PHONY: dev dev-down bench bench-down bench-reset bench-run bench-shell artisan composer setup stats

## --- Normal Development (Unconstrained) ---
dev:
	$(DEV_COMPOSE) up -d

dev-down:
	$(DEV_COMPOSE) down

## --- Constrained Benchmark Environment ---
bench:
	$(BENCH_ENV) $(BENCH_COMPOSE) $(BENCH_PROFILE) up -d

bench-down:
	$(BENCH_COMPOSE) --profile stream-worker down

bench-reset:
	$(BENCH_COMPOSE) --profile stream-worker down -v --remove-orphans
	$(BENCH_ENV) $(BENCH_COMPOSE) $(BENCH_PROFILE) up -d --wait
	$(BENCH_COMPOSE) exec -T php-fpm php artisan migrate --force
	$(BENCH_COMPOSE) exec -T php-fpm php artisan optimize
	$(BENCH_COMPOSE) $(BENCH_PROFILE) restart

## --- Run Full Automated Comparison ---
bench-run:
	BENCHMARK_TIER=$(TIER) ./benchmarks/run.sh $(SOURCE) $(SCENARIO) $(TOPOLOGY)

## --- Enter Benchmark PHP Container ---
bench-shell:
	$(BENCH_COMPOSE) exec php-fpm bash

## --- Run One-Off Artisan Commands in Benchmark ---
artisan:
	$(BENCH_COMPOSE) exec php-fpm php artisan $(cmd)

## --- Run Any Composer Command via Workspace ---
composer:
	$(BENCH_COMPOSE) --profile tools run --rm workspace composer $(cmd)

setup:
	$(BENCH_COMPOSE) --profile tools run --rm workspace composer install --no-interaction
	cp -n .env.example .env || true
	$(BENCH_COMPOSE) up -d --wait
	$(BENCH_COMPOSE) exec -T php-fpm php artisan key:generate
	$(BENCH_COMPOSE) exec -T php-fpm php artisan migrate --force

## --- Monitor Live CPU / RAM Limits ---
stats:
	docker stats
