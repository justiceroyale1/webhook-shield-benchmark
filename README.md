# Laravel Webhook Shield — Benchmark Harness

An isolated, resource-constrained Docker benchmark suite for evaluating [justiceroyale1/laravel-webhook-shield](https://github.com/justiceroyale1/laravel-webhook-shield) against a baseline Laravel 13 ingestion endpoint under high-concurrency k6 load scenarios.

---

## Prerequisites

* **Docker & Docker Compose v2** (`docker compose`)
* **k6** installed locally on your host machine ([installation guide](https://k6.io))
* **GNU Make** & **`taskset`** (`util-linux`, used to isolate k6 CPU cores from server containers)

---

## Quick Start

### 1. Clone the Repository

```bash
git clone https://github.com/justiceroyale1/webhook-shield-benchmark.git
cd webhook-shield-benchmark
```

### 2. Initialize the Environment

Run `make setup` to install Composer dependencies (`Laravel:^13.17` and `justiceroyale1/laravel-webhook-shield:^0.3` from Packagist, which needs PHP 8.4 or later; the containers run PHP 8.5), copy `.env.example` to `.env`, generate an application key, and run database migrations:

```bash
make setup
```

*(On Linux/WSL, set `UID` and `GID` in `.env` if needed so container file permissions match your host user.)*

### 3. Verify Webhook Secrets & Handlers

Ensure your `.env` defines the test secrets used by k6 (or rely on the built-in fallbacks):

```env
STRIPE_WEBHOOK_SECRET=whsec_test_secret
GITHUB_WEBHOOK_SECRET=gh_test_secret
SHOPIFY_WEBHOOK_SECRET=shpss_test_secret
```

Confirm `config/webhook-shield.php` maps each provider (`stripe`, `github`, `shopify`) to `App\Webhooks\BenchmarkWebhookHandler::class`.

---

## Running Benchmarks

Use `make bench-run` to execute a full automated comparison. Every run automatically resets the benchmark database volume, runs migrations, caches configuration (`php artisan optimize`), restarts background workers, executes the **Baseline** k6 run (`/webhooks/baseline/{source}`), resets the environment again, executes the **Webhook Shield** k6 run (`/webhook-shield/ingest/{source}`), and waits for all buffered events to drain completely.

### Default Run (`stripe` / `spike` / `worker`)

```bash
make bench-run
```

### Customizing Source, Scenario, Topology, and CPU Pinning

```bash
make bench-run SOURCE=github SCENARIO=duplicate_storm TOPOLOGY=scheduler
make bench-run SOURCE=shopify SCENARIO=mixed_traffic TOPOLOGY=db-only
make bench-run TIER=4vcpu-8gb K6_CPUSET=4-7
```

| Parameter | Default | Options | Description |
| :--- | :--- | :--- | :--- |
| `SOURCE` | `stripe` | `stripe`, `github`, `shopify` | Webhook provider payload & signature format. |
| `SCENARIO` | `spike` | `spike`, `duplicate_storm`, `mixed_traffic` | k6 load profile defined in `benchmarks/webhook-stress.js`. |
| `TOPOLOGY` | `worker` | `worker`, `scheduler`, `hybrid`, `db-only` | Queue and buffer deployment architecture. |
| `TIER` | `2vcpu-4gb` | Directory under `docker/benchmark/` | Resource constraint profile applied to containers. |
| `CPUSET` | `0,1` *(auto from `TIER`)* | e.g., `0`, `0,1`, `0-3` | Host CPU cores pinned to the server containers (`1vcpu-2gb` -> `0`, `2vcpu-4gb` -> `0,1`, `4vcpu-8gb` -> `0-3`). |
| `K6_CPUSET` | *(remaining host cores)* | e.g., `2-7`, `4-7` | Host CPU cores pinned to `k6` via `taskset` so load generation never competes with server containers. |

---

## Load Scenarios (`benchmarks/webhook-stress.js`)

| Scenario | Load Profile | Duration & Scale | What It Tests |
| :--- | :--- | :--- | :--- |
| **`spike`** *(default)* | Ramping arrival rate (`10 -> 20 -> 250 -> 10` req/s) | `45s` (`2,000` pre-allocated / `2,500` max VUs) | Sudden traffic burst (~4,824 requests) exceeding PHP-FPM workers and Postgres connection limits. |
| **`duplicate_storm`** | Constant arrival rate (`150` req/s across 20 colliding IDs) | `20s` (`1,500` pre-allocated / `2,000` max VUs) | High-concurrency idempotency deduplication and lock contention (`200` vs `202`). |
| **`mixed_traffic`** | Ramping webhook spike (`10 -> 200 -> 10` req/s) + `15` req/s `/up` user traffic | `40s` (`1,650` pre-allocated / `2,200` max VUs combined) | App responsiveness and end-user latency under simultaneous webhook DDoS load. |

---

## Performance & Benchmarks

Webhook Shield is tested under CPU- and memory-constrained Docker environments (`2vcpu-4gb`) across traffic spikes, concurrent duplicate storms, and noisy-neighbor workloads.

See [BENCHMARK.md](BENCHMARK.md) for full methodology, topology comparisons (`worker`, `scheduler`, `hybrid`, `db-only`), and reproduction steps.

## Benchmark Topologies

Switch between four deployment architectures dynamically using the `TOPOLOGY` variable:

| Topology | Buffer Driver | Buffer Consumer | Queue Connection | Active Daemons | Drain Timeout |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`worker`** *(default)* | `redis` | `daemon` | `redis` | `worker` (6× `queue:work`), `stream-consumer` (`webhook-shield:consume`), `scheduler` (`schedule:work`) | `800s` |
| **`scheduler`** | `redis` | `queue` | `redis` | `worker` (6× `queue:work`), `scheduler` (`schedule:work`) | `360s` |
| **`hybrid`** | `database` | `queue` | `redis` | `worker` (6× `queue:work`), `scheduler` (`schedule:work`) | `360s` |
| **`db-only`** | `database` | `queue` | `database` | `worker` (6× `queue:work`), `scheduler` (`schedule:work`) | `480s` |

### How Each Topology Works

1. **`worker` (Full Production Setup):** Incoming webhooks are deduplicated via Lua and appended to provider-sharded Redis Streams. A dedicated continuous daemon (`php artisan webhook-shield:consume`) drains the stream in real time into Postgres and bulk-dispatches `ProcessWebhookJob` onto Redis for `queue:work`.
2. **`scheduler` (Zero-Daemon Redis Setup):** Webhooks buffer in Redis Streams without a dedicated stream consumer container. Laravel's scheduler (`schedule:work`) sweeps batches every minute via `webhook-shield:consume --once` and debounced queue jobs.
3. **`hybrid` (Transactional Outbox + Redis Queue):** Incoming webhooks write directly to the PostgreSQL transactional outbox (`webhook_shield_events` with `dispatched_at = NULL`) for immediate SQL durability upon `202 Accepted`, then offload `ProcessWebhookJob` execution onto fast Redis-backed `queue:work` workers (with `RelayUndispatchedWebhooksCommand` as a self-healing fallback).
4. **`db-only` (Zero-Redis Setup):** Incoming webhooks bypass Redis entirely and write directly to the SQL transactional outbox (`webhook_shield_events` with `dispatched_at = NULL`). The scheduler relays undispatched rows onto the PostgreSQL `database` queue every minute via `RelayUndispatchedWebhooksCommand`.

---

## Resource Constraints (`2vCPU / 4GB` Tier)

Rather than artificially throttling individual services with rigid per-container CFS quotas, `compose.benchmark.yaml` pins all active containers to the same **`2` host CPU cores (`cpuset: "0,1"`)** and enforces a **4096 MB (4 GB) RAM** cap across the stack. Services naturally share and borrow idle CPU cycles during bursts while `cpu_shares` prioritizes foreground HTTP ingestion (`1024`) over background draining (`512`):

| Service | CPU Pinning (`cpuset`) | Relative Weight (`cpu_shares`) | Memory Limit | Notes |
| :--- | :--- | :--- | :--- | :--- |
| **`web` (Nginx)** | `0,1` | `1024` | `128 MB` | Reverse proxy handling incoming k6 HTTP connections. |
| **`php-fpm`** | `0,1` | `1024` | `1152 MB` | Xdebug disabled (`XDEBUG_MODE=off`); tuned pool limits. |
| **`worker`** | `0,1` | `512` | `512 MB` | Runs 6 concurrent `php artisan queue:work --sleep=0.1` processes (`WORKER_PROCESSES=6`). |
| **`stream-consumer`** | `0,1` | `512` | `128 MB` | Enabled only when `TOPOLOGY=worker` (`--profile stream-worker`). |
| **`scheduler`** | `0,1` | `256` | `128 MB` | Runs `php artisan schedule:work` for 1-minute sweeps and outbox relay. |
| **`postgres`** | `0,1` | `1024` | `1536 MB` | Uses isolated `postgres-data-benchmark` volume (`max_connections=60`). |
| **`redis`** | `0,1` | `512` | `512 MB` | Configured with `maxmemory 384mb` and `noeviction` policy. |
| **Total** | **2.00 vCPU (shared)** | — | **4096 MB** | `k6` runs separately on cores `2+` via `taskset`. |

---

## Reproducible Failure Experiments

The benchmarks measure speed. The experiments check what happens to webhooks when part of the system fails. Each one sends real requests to the running app, causes a specific condition such as a Redis crash, then checks what is left in PostgreSQL, Redis and the queue.

They support a four-part article series on reliable webhooks in Laravel. These are the experiments for Part 1:

| Experiment | What It Tests | Code Tested |
| :--- | :--- | :--- |
| [`dual-write`](docs/article-proofs/part-1/dual-write-failure.md) | Whether a webhook can be saved while its job is lost, with and without `afterCommit()` | Plain Laravel |
| [`durable-ack`](docs/article-proofs/part-1/durable-acknowledgement.md) | Whether a webhook is accepted only after it is stored, in Redis or PostgreSQL | Webhook Shield |
| [`async-processing`](docs/article-proofs/part-1/asynchronous-processing.md) | Whether the reply is sent before the work is done | Both |
| [`provider-retry`](docs/article-proofs/part-1/provider-retry.md) | Whether a webhook is still processed after its job is lost, its handler fails or the worker crashes | Both |
| [`queue-loss`](docs/article-proofs/part-1/queue-loss.md) | Whether waiting jobs and stored webhooks survive a crash, a restart, a full cache or a cleared cache | Both |

These are the experiments for Part 2:

| Experiment | What It Tests | Code Tested |
| :--- | :--- | :--- |
| [`signature-checks`](docs/article-proofs/part-2/signature-checks.md) | Whether fake, changed and old messages are refused | Webhook Shield |
| [`concurrent-duplicates`](docs/article-proofs/part-2/concurrent-duplicates.md) | Whether copies that arrive together, or late, are stored and handled once | Both |
| [`redis-ingestion`](docs/article-proofs/part-2/redis-ingestion.md) | Whether webhooks get from Redis to the database after an outage or a crash, and what a full stream loses | Webhook Shield |
| [`outbox-recovery`](docs/article-proofs/part-2/outbox-recovery.md) | Whether a stored webhook reaches the queue after the queue fails or loses its job | Webhook Shield |

### Setup

Start the services and apply the database migrations:

```bash
make bench
make artisan cmd="migrate --force"
```

The experiments use `compose.dev.yaml` and `compose.benchmark.yaml`, with changes from `compose.experiments.yaml`:

* The queue worker runs a single process that also reads the `dual-write` test queue.
* Stripe webhooks go to a handler that records each time it finishes.
* Every experiment that tests Webhook Shield also runs it without Redis, with the webhooks, the queue and the cache in PostgreSQL.
* `queue-loss` gets its own Redis server, so it can be crashed and filled safely.

### Run

```bash
# Run every experiment
make experiments

# Run one experiment
make experiments EXPERIMENT=durable-ack

# Run several
make experiments EXPERIMENT="durable-ack queue-loss"
```

Each run saves its results in `evidence/<experiment>/<date>-<time>/`. The command exits with a non-zero status if any check fails.

> **Warning:** The experiments stop and restart services, and change the queue worker's settings. Run them only against this benchmark setup, not during a benchmark. Run `make bench` before your next benchmark to put the settings back.

See [EXPERIMENTS.md](EXPERIMENTS.md) for the test environment, the latest results and how to add an experiment.

---

## Useful Makefile Commands

* **Monitor live container CPU/RAM usage during a test:**
  ```bash
  make stats
  ```
* **Start or reset the constrained benchmark stack manually:**
  ```bash
  make bench TOPOLOGY=worker
  make bench-reset TOPOLOGY=worker
  ```
* **Update the package from Packagist inside the benchmark container:**
  ```bash
  make composer cmd="update justiceroyale1/laravel-webhook-shield"
  ```
* **Run an Artisan command inside the benchmark environment:**
  ```bash
  make artisan cmd="webhook-shield:stats"
  ```
* **Tear down all benchmark containers:**
  ```bash
  make bench-down
  ```
