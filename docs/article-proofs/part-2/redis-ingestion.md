# Redis Ingestion

**Part 2:** Building a Resilient Webhook Pipeline in Laravel with Redis Streams and a Database Outbox

**Claim tested:** with Redis storage, Webhook Shield copies webhooks to the database by itself, and keeps accepting them while the database is down. If the stream reaches its limit, the oldest webhooks are lost.

With Redis storage, a webhook is first added to a **Redis Stream**, a list that keeps things in the order they arrived. It is then copied to the database and queued. This experiment checks what does the copying, what happens when a part of it stops, and what a full stream costs.

Part 1 already followed one webhook through each step, but ran the copying by hand. See [Asynchronous Processing](../part-1/asynchronous-processing.md). In this experiment, nothing is run by hand in `Q1` to `D2`.

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment), with Webhook Shield v0.3.0 and these additions:

* **Scheduler:** Laravel's scheduler is stopped for `Q1` and `Q2`, and running for `A1`, `D1` and `D2`. Its memory limit is raised from 128 MB to 512 MB, because it starts several PHP processes at once.
* **Separate Redis server:** `F1` and `M1` use `queue-loss-redis`, the server from the [queue loss experiment](../part-1/queue-loss.md), so they can't push out webhooks in the main one. It starts empty each time, with the append-only file turned on.

Two settings choose what copies the webhooks:

| `WEBHOOK_SHIELD_BUFFER_CONSUMER` | What Copies the Webhooks | Used In |
| :--- | :--- | :--- |
| `queue` (the default) | The app, just after it replies, with a check by the scheduler every minute | `Q1`, `Q2`, `A1` |
| `daemon` | A separate program, which the scheduler starts every minute and which runs for 90 seconds | `D1`, `D2` |

This experiment has no database storage scenarios, because these steps exist only with Redis storage. Database storage was tested for the same outage in Part 1: with PostgreSQL stopped, it [refused the webhook](../part-1/durable-acknowledgement.md) (`D2`).

---

## Scenarios

| ID | Condition | Expected Outcome |
| :--- | :--- | :--- |
| **`Q1`** | Default setup, with only the queue worker running | Handled within 5 seconds |
| **`Q2`** | The same, with 20 different webhooks at once | All handled within 10 seconds |
| **`A1`** | PostgreSQL is stopped when the webhook arrives | Accepted, then handled once PostgreSQL is back |
| **`D1`** | Daemon setup, with nothing copying webhooks yet | The scheduler starts the consumer, and the webhook is handled |
| **`D2`** | The consumer is crashed | The scheduler starts another, and the webhook is handled |
| **`F1`** | 300 webhooks are sent to a stream limited to about 100 | The oldest are lost |
| **`M1`** | 100,000 webhooks of 3,000 characters each are stored | Memory measured, and the stream stops growing |

In `Q2`, some webhooks arrive while the app is already copying others. Webhook Shield queues one more copying job about a second later for those.

In `D2`, the crash is a `SIGKILL`, so the consumer can't finish anything. The script crashes it just after it starts, near the beginning of a minute, so the wait for the next one is close to the longest possible.

In `F1`, the limit is set with `WEBHOOK_SHIELD_MAX_STREAM_LENGTH`. The default is 100,000.

---

## Pass Criteria

A scenario passes only if every value matches. For `F1`, `PASS` means that the loss was reproduced.

| ID | HTTP Status | State Before | State After | Times Handled |
| :--- | :--- | :--- | :--- | :--- |
| **`Q1`** | `202` | Not stored | In Redis and in the database, with the scheduler and the separate consumer stopped | `0` before, `1` within 5 seconds |
| **`Q2`** | `202` for all 20 | None handled | The scheduler and the separate consumer still stopped | All 20 once, within 10 seconds |
| **`A1`** | `202`, with PostgreSQL stopped | Not stored | In Redis during the outage, and in the database after it | `0` before, `1` within 150 seconds |
| **`D1`** | `202` | No consumer running | A consumer running within 70 seconds | `0` before, `1` within 10 seconds |
| **`D2`** | `202` | No consumer running after the crash | A consumer running | `0` before, `1` within 70 seconds of the crash |
| **`F1`** | `202` for all 300 | Redis empty, then the first webhook stored | The first webhook gone, the last one kept, and 100 to 199 left | Only the ones that were left |
| **`M1`** | Not sent over HTTP | Redis using less than 10 MB | 100,000 stored, using 300 to 450 MB, and under 100,200 after 1,000 more | Not handled |

Redis removes old entries in groups, so a stream can hold a few more than its limit. That is why `F1` and `M1` allow a range.

---

## Results (29 December 2026)

**7 of 7 scenarios passed** in about 5 minutes 20 seconds, including restarting the services.

| ID | HTTP Status | State Before | State After | Times Handled | Result |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`Q1`** | `202` | Not stored | In Redis and in the database | `1`, within 5 seconds | **PASS** |
| **`Q2`** | `202` for all 20 | None handled | The scheduler and the separate consumer still stopped | All 20 once, within 10 seconds | **PASS** |
| **`A1`** | `202`, with PostgreSQL stopped | Not stored | In Redis during the outage, and in the database after it | `1`, `99` seconds after PostgreSQL was back | **PASS** |
| **`D1`** | `202` | No consumer running | A consumer running | `1`, within 10 seconds | **PASS** |
| **`D2`** | `202` | No consumer running after the crash | A consumer running | `1`, `58` seconds after the crash | **PASS** |
| **`F1`** | `202` for all 300 | Redis empty, then the first webhook stored | The first webhook gone, the last one kept, and `100` left | Only the 100 that were left | **PASS** |
| **`M1`** | Not sent over HTTP | Redis using less than 10 MB | 100,000 stored, using `363` MB, and still 100,000 after 1,000 more | Not handled | **PASS** |

### Key Takeaways

* **The default setup needed no extra program:** The app copied the webhooks itself after replying, with the scheduler and the separate consumer stopped (`Q1`, `Q2`).
* **A stopped database did not stop webhooks from being accepted:** The webhook waited in Redis, and was handled `99` seconds after PostgreSQL was back (`A1`).
* **A crashed consumer was replaced by the scheduler:** The webhook sent after the crash was handled `58` seconds after it (`D2`).
* **A full stream loses webhooks:** With a limit of about 100, 200 of the 300 accepted webhooks were removed before anything had copied them, and they were never handled (`F1`). The limit has to be larger than the number of webhooks that could arrive during an outage.
* **100,000 webhooks of 3,000 characters needed `363` MB:** The stream then stopped growing (`M1`).

These figures come from [`evidence/redis-ingestion/20261229-175904/`](../../../evidence/redis-ingestion/20261229-175904/).

---

## Limits

* The times for `A1` and `D2` depend on when in the minute the outage ends or the crash happens. The app may also need up to a minute to take over webhooks that it had read, but couldn't save, when the database stopped.
* `A1` stops PostgreSQL cleanly before the request, for a few seconds. It does not test a long outage under heavy traffic, when the stream could reach its limit.
* If the scheduler's check is killed while it runs, such as when a container runs out of memory, Laravel skips that check for up to five minutes. This happened in a trial run with the 128 MB limit, and `A1` took longer than its 150 seconds. It is not one of the scenarios.
* `D2` crashes the consumer while it is waiting for webhooks. It does not test a crash after the consumer has read a webhook but before it has saved it.
* `F1` uses a limit of about 100 to reach it quickly, and nothing copies the webhooks while they arrive.
* `M1` adds the webhooks with the same class that the endpoint uses, not over HTTP. Their contents are random, and each has a different ID. The total includes the 100,000 IDs that Redis remembers.
* Real webhooks have different sizes, so an app should be measured with its own.

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=redis-ingestion
```

It takes about five minutes, mostly spent waiting for the scheduler. The separate Redis server needs about 450 MB of free memory for `M1`.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker, all with the current code.
3. Restarts the app with the default consumer and runs `Q1` and `Q2`.
4. Stops PostgreSQL, sends the webhook for `A1`, then starts PostgreSQL and the scheduler and waits.
5. Restarts the app and the scheduler with the daemon consumer, and runs `D1` and `D2`.
6. Starts the separate Redis server, runs `F1`, empties the server and runs `M1`.
7. Removes the separate Redis server and restores every service and setting, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/redis-ingestion/<date>-<time>/`:

| File | Contents |
| :--- | :--- |
| `results.txt` | Result and explanation for each check |
| `<check>-observations.txt` | Expected and actual values for each check |
| `<check>-summary.txt` | Seconds waited, webhooks lost, or memory used |
| `M1-…-redis-info.txt` | Redis's own report of its memory |
| `<request>-http-status.txt` | HTTP status returned by the app |
| `<request>-response.json` | Full response from the app |
| `<request>-seconds.txt` | Seconds until the reply |

### Where the Code Lives

| File | Purpose |
| :--- | :--- |
| `experiments/redis-ingestion/run.sh` | Runs the scenarios and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `app/Webhooks/ExperimentWebhookHandler.php` | Handler that records each time it finishes |
| `compose.experiments.yaml` | Passes the stream's limit to the app, and defines `queue-loss-redis` |
