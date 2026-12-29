# Performance & Resilience Benchmarks

> **Note:** Benchmark results 1 to 3 below were measured with Webhook Shield v0.1.0 on 8 December 2026. The scripts now use v0.3 and different settings, so new runs aren't directly comparable. See the [storage comparison with v0.3.0](#storage-comparison-with-v030-part-2) and [what changed](#changes-since-these-results).

Webhook Shield is benchmarked against a standard synchronous Laravel webhook controller (`baseline`) using **k6** inside resource-constrained Docker containers. These tests measure HTTP ingestion latency (`202 Accepted`), concurrency deduplication, backlog drain speed, and noisy-neighbor isolation under realistic traffic spikes.

---

## Test Environment

* **Hardware Tier:** `2vcpu-4gb` (`CPUSET=0,1` pinned to application services; `k6` load generator isolated to separate host CPU cores via `K6_CPUSET`)
* **Runtime:** PHP 8.5 (PHP-FPM + OPcache enabled), Laravel 13.43.0
* **Datastores:** PostgreSQL, Redis
* **Configuration Defaults:** `drain_batch_size => 500`, `drain_max_batches => 20`, `max_stream_length => 100000`, `strict_json_validation => false`
* **Providers Tested:** Stripe (HMAC-SHA256 hex + timestamp), GitHub (SHA-256 hex), Shopify (HMAC-SHA256 base64)
* **Baseline Definition:** A standard Laravel controller that verifies the HMAC signature, then does the work (one database insert and a 150 ms delay) before returning `200 OK`. It does not check for duplicates.

> **Note:** Redis ran **without the append-only file** in these benchmarks, so a Redis crash could lose webhooks that were already accepted. Turning it on makes Redis write more to disk. Its effect on these figures has not been measured.

---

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

## Load Scenarios (`benchmarks/webhook-stress.js`)

| Scenario | Load Profile | Duration & Scale | What It Tests |
| :--- | :--- | :--- | :--- |
| **`spike`** *(default)* | Ramping arrival rate (`10 -> 20 -> 250 -> 10` req/s) | `45s` (`maxVUs: 2,000`) | Sudden traffic burst (~4,824 requests) exceeding PHP-FPM workers and Postgres connection limits. |
| **`duplicate_storm`** | Constant arrival rate (`150` req/s across 20 colliding IDs) | `20s` (`maxVUs: 1,500`) | High-concurrency idempotency deduplication and lock contention (`200` vs `202`). |
| **`mixed_traffic`** | Ramping webhook spike (`10 -> 200 -> 10` req/s) + `15` req/s `/up` user traffic | `40s` (`maxVUs: 1,500`) | App responsiveness and end-user latency under simultaneous webhook DDoS load. |

---

## Benchmark Results (`TIER=2vcpu-4gb`)

### 1. Burst Traffic Spike Across All Topologies (`SCENARIO=spike`)
Simulates **~4,823** incoming webhooks ramping up to **250 req/s** over 45 seconds (with 150ms downstream handler latency).

| Topology / Mode | HTTP p50 | HTTP p90 | HTTP p95 | Fast (`< 250 ms`) | HTTP Accepted (`202` / `200`) | Persisted & Processed | Total Drain Time |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`baseline`** *(Sync Controller)* | `16.07 s` | `30.00 s` | `30.00 s` | `203` *(4.6%)* | `3,677 / 4,449` *(772 timeouts)* | `4,344` *(105 lost)* | `N/A` *(Sync)* |
| **`worker`** (`redis` / `daemon` / `redis`) | **`702.55 ms`** | **`2.47 s`** | **`2.60 s`** | **`1,080` *(22.4%)*** | **`4,823 / 4,823`** *(100%)* | **`4,823` *(0 lost)*** | **`~95 s`** |
| **`scheduler`** (`redis` / `queue` / `redis`) | **`675.90 ms`** | **`4.27 s`** | **`4.37 s`** | **`1,708` *(35.4%)*** | **`4,823 / 4,823`** *(100%)* | **`4,823` *(0 lost)*** | **`~95 s`** |
| **`hybrid`** (`database` / `queue` / `redis`) | `13.05 s` | `30.00 s` | `30.00 s` | `235` *(5.1%)* | `4,071 / 4,581` *(510 timeouts)* | `4,580` *(1 lost)* | `~68 s` |
| **`db-only`** (`database` / `queue` / `database`) | `13.63 s` | `30.00 s` | `30.00 s` | `229` *(5.0%)* | `3,961 / 4,552` *(591 timeouts)* | `4,551` *(1 lost)* | `~74 s` |

> **Note:** On `2vcpu-4gb`, **`scheduler`** records slightly more `< 250 ms` responses (`35.4%` vs. `22.4%`) during low-traffic ramp phases because no continuous `stream-consumer` daemon is actively polling and competing for CPU. During the `250 req/s` peak surge, however, **`worker`** achieves **~40% lower p95 tail latency** (`2.60 s` vs. `4.37 s`) by isolating continuous stream draining from the `queue:work` processes running the `150 ms` downstream handlers.

#### Key Takeaways
* **Zero Dropped Traffic with Redis Buffering:** Both `worker` and `scheduler` achieved a **100% HTTP acceptance rate (`4,823 / 4,823`)** and **0 lost events**, cutting median response latency by **~96%** (`675–702 ms` vs. `16.07 s` baseline) and staying well under upstream provider timeout thresholds.
* **Best Peak Stability (`worker`):** Isolating stream consumption into a dedicated daemon prevents batch SQL inserts from contending with queue workers during peak spikes, keeping p95 latency at **`2.60 s`** (compared to `4.37 s` in `scheduler` and `30.00 s` timeouts in `baseline`).
* **Transactional Durability Without Redis (`hybrid` & `db-only`):** Even when direct PostgreSQL writes saturate under a 250 req/s burst on 2 vCPUs, the transactional outbox still persisted and processed **99.98%** of incoming webhooks (`1` lost vs. `105` lost in `baseline`) with **0 stuck outbox rows**.

### 2. Concurrent Duplicate Storm (`SCENARIO=duplicate_storm`, `TOPOLOGY=worker`)
Fires **~3,000 concurrent requests** (150 req/s for 20s) colliding on a small pool of shared event IDs (`evt_collision_0..2`) to stress-test atomic Redis Lua deduplication and race-condition locks.

| Metric | `baseline` | `worker` (`shield`) |
| :--- | :--- | :--- |
| **HTTP p50 Latency** | `14.38 s` | **`2.81 s`** |
| **HTTP p90 Latency** | `24.77 s` | **`4.78 s`** |
| **HTTP p95 Latency** | `25.27 s` | **`4.97 s`** |
| **Fast (`< 250 ms`)** | `0` *(0%)* | **`146` *(4.9%)*** |
| **HTTP Accepted (`202` / `200`)** | `2,769 / 2,770` *(230 k6 dropped + 1 timeout)* | **`3,001 / 3,001`** *(100%)* |
| **Unique Events Persisted & Executed** | `2,769` *(2,766 duplicate executions!)* | **`3` *(Exact — 0 duplicates)*** |
| **Duplicates Rejected Early (`200 OK`)** | `0` | **`2,998` *(100% of duplicates)*** |


#### Key Takeaways
* **100% Race-Condition Protection:** Under 150 req/s of concurrent collisions, `baseline` executed duplicate business logic **2,769 times** (resulting in **2,766 duplicate side effects**), whereas Webhook Shield atomically caught **2,998 duplicates** in Redis and executed each unique event **exactly once (`3 / 3`)**.
* **5.1× Faster Median Response Under Contention:** Rejecting duplicates at the Redis Lua boundary before touching PostgreSQL or queues cut p50 latency from **`14.38 s`** down to **`2.81 s`** and p95 latency by **80%** (`4.97 s` vs. `25.27 s`).

### 3. Noisy-Neighbor Isolation (`SCENARIO=mixed_traffic`, `TOPOLOGY=worker`)
Simulates a **200 req/s webhook flood** alongside **15 req/s of normal SaaS user traffic** (`GET /up` — ~600 user requests over 40s).

| Metric | `baseline` | `worker` (`shield`) |
| :--- | :--- | :--- |
| **Normal User Requests Succeeded (`200`)** | `373 / 600` *(62.2% — 227 failed)* | **`601 / 601`** *(100%)* |
| **Fast User Responses (`< 300 ms`)** | `189 / 600` *(31.5%)* | **`575 / 601`** *(95.7%)* |
| **Webhooks Accepted (`202` / `200`)** | `4,063 / 4,063` *(137 k6 dropped)* | **`4,199 / 4,199`** *(100%)* |
| **Fast Webhook Ingestion (`< 250 ms`)** | `401 / 4,063` *(9.9%)* | **`3,689 / 4,199`** *(87.9%)* |
| **Combined HTTP p50 Latency** | `8.22 s` | **`9.48 ms`** |
| **Combined HTTP p90 Latency** | `22.31 s` | **`267.44 ms`** |
| **Combined HTTP p95 Latency** | `23.38 s` | **`317.26 ms`** |
| **Total Drain Time** | `N/A` *(Sync)* | **`~73 s`** *(0 lost, 0 stuck)* |

#### Key Takeaways
* **Zero User Downtime During Webhook Floods:** Under `baseline`, a 200 req/s webhook burst starved PHP-FPM workers and caused **37.8% (`227 / 600`) of end-user requests to fail**. With Webhook Shield (`worker`), **100% (`601 / 601`)** of user requests succeeded and **95.7%** completed in under `300 ms`.
* **867× Lower Median Latency:** Decoupling ingestion onto Redis Streams kept combined median HTTP latency at **`9.48 ms`** (vs. `8.22 s` baseline), with **87.9%** of webhooks acknowledged in under `250 ms`.

---

## Choosing a Topology

* **Use `worker`** for high-throughput production environments needing sub-10ms `202` ingestion, zero database writes on ingress, and continuous real-time stream draining.
* **Use `scheduler`** when you want fast Redis Stream ingestion without managing a separate long-running consumer daemon.
* **Use `hybrid`** when compliance requires immediate PostgreSQL persistence before returning `202 Accepted`, while still offloading job execution to Redis workers.
* **Use `db-only`** for low-to-moderate traffic applications running without Redis.

---

## Reproducing the Benchmarks

```bash
# 1. Initialize benchmark containers and install dependencies
make setup

# 2. Run the default comparison (Stripe | spike | worker | 2vcpu-4gb)
make bench-run

# 3. Run specific topologies and scenarios
make bench-run SOURCE=stripe SCENARIO=spike TOPOLOGY=worker
make bench-run SOURCE=stripe SCENARIO=spike TOPOLOGY=scheduler
make bench-run SOURCE=stripe SCENARIO=spike TOPOLOGY=hybrid
make bench-run SOURCE=stripe SCENARIO=spike TOPOLOGY=db-only
make bench-run SOURCE=stripe SCENARIO=duplicate_storm TOPOLOGY=worker
make bench-run SOURCE=shopify SCENARIO=mixed_traffic TOPOLOGY=worker
```

---

## Storage Comparison With v0.3.0 (Part 2)

Measured on 29 December 2026 with Webhook Shield v0.3.0: `SCENARIO=spike`, `TIER=2vcpu-4gb`, one run per topology, without the baseline. The settings are the "Scripts now" column in [Changes Since These Results](#changes-since-these-results). Evidence: [`evidence/load-test/20261229-154031`](evidence/load-test/20261229-154031).

| Topology | Sent | Accepted | Timed out (30 s) | Fast (`< 250 ms`) | Slower than 5 s | HTTP p50 | HTTP p95 | Stored and processed | Finished after the test |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`scheduler`** | `4,823` | `4,823` | `0` | `1,512` *(31%)* | `0` | `722 ms` | `2.83 s` | `4,823` | `96 s` |
| **`worker`** | `4,823` | `4,823` | `0` | `1,613` *(33%)* | `0` | `766 ms` | `3.15 s` | `4,823` | `98 s` |
| **`hybrid`** | `4,610` | `4,610` | `0` | `237` *(5%)* | `3,387` *(73%)* | `12.94 s` | `28.99 s` | `4,610` | `68 s` |
| **`db-only`** | `4,485` | `3,704` | `781` | `218` *(5%)* | `3,394` *(76%)* | `15.99 s` | `30.00 s` | `4,485` | `85 s` |

* **Every webhook sent was stored and processed exactly once**, including the 781 that timed out in `db-only`.
* **`hybrid` and `db-only` received fewer webhooks.** Replies were so slow that k6 reached its limit of 2,500 waiting requests and couldn't send 213 and 339 of the planned webhooks. With the full load, their figures would probably be worse.
* **`scheduler` and `worker` are too close to separate** in one run each.

---

## Changes Since These Results

| Setting | Results above | Scripts now |
| :--- | :--- | :--- |
| Webhook Shield | v0.1.0 | v0.3 |
| Redis append-only file | Off | On, saved to disk every second |
| `drain_batch_size` / `drain_max_batches` | `500` / `20` | `100` / `10` (the package's defaults) |
| `strict_json_validation` | `false` | `true` (the package's default) |
| `worker` topology | Separate `stream-consumer` container | Laravel's scheduler runs the consumer |
| `db-only` topology | Cache in Redis | Cache in PostgreSQL, Redis stopped |
| Simulated work | One database insert, 150 ms delay and one Redis counter | One database insert and 150 ms delay |
| Nginx limits per process | 1,024 connections | 8,192 connections and 16,384 open files, so that Nginx itself doesn't refuse webhooks |

Each run saves its settings and figures in `evidence/load-test/<date>-<time>/`. To compare every way of storing webhooks, without the baseline:

```bash
bash benchmarks/compare-storage.sh
```
