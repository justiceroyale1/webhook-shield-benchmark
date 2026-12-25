# Queue Loss

**Part 1:** Beyond `Job::dispatch()`: Why Laravel Webhooks Need Durable Ingestion

**Claim tested:** jobs that are already waiting in a Redis queue can be lost, and Redis settings decide whether they are.

Redis keeps its data in memory. Whether that data survives a restart, a full cache or a cleared cache depends on how Redis and Laravel are set up. This experiment puts 100 jobs in a Redis queue, causes one of those events, then counts the jobs that are left.

`W1` and `W2` repeat the crash with webhooks that Webhook Shield has stored in Redis. Webhook Shield depends on the same Redis settings as any other data in Redis. `W3` crashes PostgreSQL instead, for apps that use Webhook Shield without Redis.

This experiment does not cover jobs that a worker had already started when it crashed.

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment), with these additions:

* **Redis:** a separate server named `queue-loss-redis`, so the crashes can't touch the data in the main one. Each scenario starts it empty.
* **No Redis in `W3`:** the webhooks, the queue and the cache are all in PostgreSQL, and Redis is stopped. The crash is done to the benchmark's own PostgreSQL server, because the webhooks are stored there.
* **Queue:** `queue-loss-proof`. No worker listens to it, so the jobs stay where they are.

### Terms Used Here

* **Snapshot:** a copy of all the data that Redis saves to disk from time to time. With the default settings, that can take from one minute to an hour, depending on how many changes there are. Redis also saves one when it is stopped normally.
* **Append-only file:** a log on disk of every change. By default, Redis makes sure it reaches the disk once a second.
* **Eviction:** when Redis reaches its memory limit, it can delete existing data to make room. The setting `noeviction` turns this off.

---

## Scenarios

| ID | Event | Redis Setting | Expected Outcome |
| :--- | :--- | :--- | :--- |
| **`C1`** | Crash | Default snapshots | Every job lost |
| **`C2`** | Normal stop | Default snapshots | Every job kept |
| **`C3`** | Normal stop | Saving to disk turned off | Every job lost |
| **`C4`** | Crash | Append-only file | Every job kept |
| **`E1`** | Cache fills the memory | `allkeys-lru`, which deletes the least recently used data | Every job lost |
| **`E2`** | Cache fills the memory | `noeviction` | Every job kept, new cache entries refused |
| **`K1`** | `php artisan cache:clear` | Cache and queue in separate Redis databases, as in a new Laravel app | Every job kept |
| **`K2`** | `php artisan cache:clear` | Cache and queue in the same Redis database | Every job lost |
| **`W1`** | Crash | Default snapshots | Every webhook stored by Webhook Shield lost |
| **`W2`** | Crash | Append-only file | Every webhook stored by Webhook Shield kept |
| **`W3`** | PostgreSQL crash | Redis is stopped | Every webhook and its job kept, then handled |

A crash means that Redis, or PostgreSQL in `W3`, is ended with `SIGKILL`, so it has no chance to save anything.

---

## Pass Criteria

A scenario passes only if every value matches. `PASS` means the expected behaviour was reproduced, even when that behaviour is losing every job.

| ID | Waiting Before | Waiting After | Other Check |
| :--- | :--- | :--- | :--- |
| **`C1`**, **`C3`**, **`K2`** | `100` jobs | `0` | None |
| **`C2`**, **`C4`**, **`K1`** | `100` jobs | `100` | None |
| **`E1`** | `100` jobs | `0` | No cache write refused |
| **`E2`** | `100` jobs | `100` | Cache writes refused |
| **`W1`** | `50` webhooks | `0` | All 50 replies were `202` |
| **`W2`** | `50` webhooks | `50` | All 50 replies were `202` |
| **`W3`** | `50` webhooks and `50` jobs | `50` webhooks and `50` jobs | All 50 replies were `202`, and all 50 webhooks were handled once the worker started |

---

## Results (25 December 2026)

**11 of 11 scenarios passed** in 1 minute 54 seconds, including restarting the services.

| ID | Event | Setting | Waiting Before | Waiting After | Other Check | Result |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`C1`** | Crash | Default snapshots | `100` jobs | `0` | None | **PASS** |
| **`C2`** | Normal stop | Default snapshots | `100` jobs | `100` | None | **PASS** |
| **`C3`** | Normal stop | Saving to disk turned off | `100` jobs | `0` | None | **PASS** |
| **`C4`** | Crash | Append-only file | `100` jobs | `100` | None | **PASS** |
| **`E1`** | Cache fills the memory | `allkeys-lru` | `100` jobs | `0` | No cache write refused | **PASS** |
| **`E2`** | Cache fills the memory | `noeviction` | `100` jobs | `100` | Cache writes refused | **PASS** |
| **`K1`** | `cache:clear` | Separate Redis databases | `100` jobs | `100` | None | **PASS** |
| **`K2`** | `cache:clear` | Same Redis database | `100` jobs | `0` | None | **PASS** |
| **`W1`** | Crash | Default snapshots | `50` webhooks | `0` | All 50 replies were `202` | **PASS** |
| **`W2`** | Crash | Append-only file | `50` webhooks | `50` | All 50 replies were `202` | **PASS** |
| **`W3`** | PostgreSQL crash | Redis is stopped | `50` webhooks and `50` jobs | `50` webhooks and `50` jobs | All 50 replies were `202`, and all 50 webhooks were handled | **PASS** |

### Key Takeaways

* **A crash can empty the queue:** With the default snapshots, all 100 jobs were lost (`C1`). With the append-only file, all 100 survived (`C4`).
* **A normal stop is safe only if Redis saves to disk:** The default settings kept every job (`C2`). With saving turned off, every job was lost (`C3`).
* **A shared cache can delete the queue without an error:** When the cache filled the memory, `allkeys-lru` removed all 100 jobs and refused nothing (`E1`). `noeviction` kept the jobs and refused new cache entries instead (`E2`). Clearing the cache also deleted the queue when both used the same Redis database (`K2`).
* **Webhook Shield is only as safe as its storage:** With Redis storage and default snapshots, all 50 accepted webhooks were lost in the crash (`W1`). The append-only file kept all 50 (`W2`). With database storage, all 50 webhooks and their jobs survived a PostgreSQL crash and were handled afterwards (`W3`).

These figures come from [`evidence/queue-loss/20261225-093635/`](../../../evidence/queue-loss/20261225-093635/).

---

## Limits

* `C1` and `W1` crash Redis a few seconds after the data arrives, before the next snapshot is due. A crash straight after a snapshot would lose less.
* `C4` and `W2` wait two seconds before the crash. With the default setting, the append-only file can still lose about the last second of changes.
* `SIGKILL` ends the Redis or PostgreSQL process but not the computer. A power cut or a failed disk can lose more.
* `E1` uses a 16 MB limit so that the cache fills quickly. In a real app this takes longer, and Redis may delete other data before it reaches the queue.
* `E2` keeps the waiting jobs, but a full Redis also refuses new jobs and new webhooks until there is room again.

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=queue-loss
```

The script crashes and fills only its own Redis server, `queue-loss-redis`, and removes it at the end. For `W3`, it also crashes the benchmark's PostgreSQL server, which recovers its data when it starts again. It restarts the app with different settings for `W1`, `W2` and `W3`.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker, all with the current code.
3. For each scenario, starts an empty `queue-loss-redis` server with the settings for that scenario.
4. Adds the jobs or webhooks, causes the event and counts what is left.
5. For `W3`, restarts the app with database storage, stops Redis, crashes PostgreSQL, counts what is left, then starts the worker.
6. Removes `queue-loss-redis` and restores every service and setting, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/queue-loss/<date>-<time>/`:

| File | Contents |
| :--- | :--- |
| `results.txt` | Result and explanation for each check |
| `<check>-observations.txt` | Expected and actual values for each check |
| `W1-…`, `W2-…` and `W3-…-http-status.txt` | HTTP status of all 50 replies |


### Where the Code Lives

| File | Purpose |
| :--- | :--- |
| `experiments/queue-loss/run.sh` | Runs the scenarios and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `app/Jobs/ProcessExperimentWebhook.php` | The job that is queued |
| `compose.experiments.yaml` | Defines `queue-loss-redis` |
