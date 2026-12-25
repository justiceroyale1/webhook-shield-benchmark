# Webhook Reliability Experiments

These experiments test the claims made in a four-part article series on building reliable webhook systems in Laravel. Each one sends real requests to a running app, creates a specific condition or failure, then checks what is left in the database, Redis and the queue.

This page lists the experiments and explains how to run them. Each completed experiment has its own page with its method, results and limits. For load and performance tests, see [BENCHMARK.md](BENCHMARK.md).

---

## Status

| Part | Article | Experiments | Completed |
| :--- | :--- | :--- | :--- |
| **1** | Beyond `Job::dispatch()`: Why Laravel Webhooks Need Durable Ingestion | Storing a webhook safely before replying | `5` |
| **2** | Building a Resilient Webhook Pipeline in Laravel with Redis Streams and SQL Outbox | Storing webhooks in Redis or a database, and recovering from outages | `0` |
| **3** | Handling Webhook Failures: Retries, Crash Recovery, Idempotency and Replay | Recovering when processing fails | `0` |
| **4** | How Much Can a Laravel Webhook Pipeline Handle? Benchmarking Redis Streams and SQL Outbox | Measuring ingestion, processing and recovery | `0` |

The experiments for each part are published with its article. An experiment is listed below only after it has been run and its evidence saved.

---

## Completed Experiments

### Part 1: Durable Ingestion

| Experiment | Question | Command | Latest Result |
| :--- | :--- | :--- | :--- |
| [Dual-write failure](docs/article-proofs/part-1/dual-write-failure.md) | If an app saves a webhook and then dispatches a job, can one succeed without the other? | `make experiments EXPERIMENT=dual-write` | **4 of 4 passed**, 25 December 2026 |
| [Durable acknowledgement](docs/article-proofs/part-1/durable-acknowledgement.md) | Does Webhook Shield accept a webhook only after storing it? | `make experiments EXPERIMENT=durable-ack` | **10 of 10 passed**, 25 December 2026 |
| [Asynchronous processing](docs/article-proofs/part-1/asynchronous-processing.md) | Does Webhook Shield reply before the webhook is processed? | `make experiments EXPERIMENT=async-processing` | **8 of 8 passed**, 25 December 2026 |
| [Provider retry](docs/article-proofs/part-1/provider-retry.md) | Is a webhook still processed after its job is lost, its handler fails or the worker crashes? | `make experiments EXPERIMENT=provider-retry` | **9 of 9 passed**, 25 December 2026 |
| [Queue loss](docs/article-proofs/part-1/queue-loss.md) | Do waiting jobs and stored webhooks survive a crash, a full cache or a cleared cache? | `make experiments EXPERIMENT=queue-loss` | **11 of 11 passed**, 25 December 2026 |

---

## Reading the Results

* **`PASS` means the expected behaviour was reproduced.** In some experiments, that behaviour is a failure your app would need to handle.
* **An experiment shows that something can happen, not how often it happens.** Rates and speeds belong in [BENCHMARK.md](BENCHMARK.md).
* **Each page states what it tests.** Some experiments use plain Laravel code to show a problem. Others test Webhook Shield. One is not evidence for the other.

---

## Test Environment

All experiments share this environment. A page says so if its experiment changes any of it.

* **Hardware Tier:** `2vcpu-4gb` by default (`CPUSET=0,1` pinned to application services)
* **Runtime:** PHP 8.5 (PHP-FPM + OPcache enabled), Laravel 13.43.0
* **Datastores:** PostgreSQL 18, Redis 8
* **Webhook Shield:** v0.1.0
* **Compose Files:** `compose.dev.yaml`, `compose.benchmark.yaml` and `compose.experiments.yaml`

> **Note:** Redis runs without the append-only file in this environment. A page must say so if its experiment depends on Redis keeping data after a restart.

---

## Running the Experiments

```bash
# 1. Install dependencies, start the containers and run the migrations
make setup

# 2. Run one experiment by name
make experiments EXPERIMENT=dual-write

# Or run all of them
make experiments

# 3. Stop the containers when you are done
make experiments-down
```

If the containers are already set up, apply any new migrations first:

```bash
make bench
make artisan cmd="migrate --force"
```

`make experiments` exits with a non-zero status if any check fails.

The experiments change the queue worker's settings. Run `make bench` before the next benchmark to put them back.

> **Warning:** Experiments stop and restart services, and delete their own test data. Run them only against this benchmark setup.

---

## Evidence

Each run saves its evidence in a new folder, `evidence/<experiment>/<date>-<time>/`. The run quoted on an experiment's page is kept in the repository, so its figures can be checked.

Each experiment's page records:

1. The claim being tested, and what it does not show.
2. The code and the command used to run it.
3. The output of the run.
4. The database, Redis and queue state after the run.
5. The limits and assumptions.

---

## Adding an Experiment

| What | Where |
| :--- | :--- |
| Script that runs the experiment and checks the results | `experiments/<experiment>/run.sh` |
| Helpers shared by every script | `experiments/lib/common.sh` |
| Evidence from each run | `evidence/<experiment>/<date>-<time>/` |
| Page with the method, results and limits | `docs/article-proofs/part-<number>/<experiment>.md` |
| Entry in this file | **Completed Experiments**, once it has passed |

Use real PostgreSQL, Redis and queue services rather than mocks. An experiment must check every value it reports, restore any service it stops, and exit with a non-zero status when a check fails.
