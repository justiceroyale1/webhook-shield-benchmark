# Durable Acknowledgement

**Part 1:** Beyond `Job::dispatch()`: Why Laravel Webhooks Need Durable Ingestion

**Claim tested:** Webhook Shield tells the provider that a webhook was accepted only after storing it.

A webhook provider stops sending an event once it gets a success reply. If the app replies before the event is stored, a failure at that moment loses the event for good. This experiment sends real, signed Stripe webhooks to Webhook Shield while its storage is running, stopped and running again, then checks what was stored.

A `202` reply means that Webhook Shield has taken responsibility for the webhook. It does not mean that the webhook has been processed. [Asynchronous Processing](asynchronous-processing.md) covers that.

This experiment does not show that stored webhooks survive a storage crash. [Queue Loss](queue-loss.md) covers that.

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment). It runs three times, once for each setup:

| Setup | Webhooks Stored In | Jobs Queued In | Laravel Cache | Redis |
| :--- | :--- | :--- | :--- | :--- |
| **Redis** (the default) | Redis Stream | Redis | Redis | Needed |
| **Database** | PostgreSQL | PostgreSQL | PostgreSQL | Stopped for the whole run |
| **Hybrid** | PostgreSQL | Redis | Redis | Needed for the queue and the cache |

* **Database** is for apps that don't have Redis. The cache has to move too, because Webhook Shield uses it to limit how fast webhooks are processed. These settings select it:

  ```env
  WEBHOOK_SHIELD_BUFFER_DRIVER=database
  WEBHOOK_SHIELD_QUEUE_CONNECTION=database
  CACHE_STORE=database
  ```

* **Hybrid** is for apps that have Redis, but want each webhook kept in PostgreSQL. If Redis loses a job, the webhook itself is still in the database. If Redis is already set up to keep its data after a crash, the default setup is usually the better choice.

The stream consumer and the scheduler are stopped during the run, so nothing moves the stored webhooks while they are being checked.

---

## Scenarios

| ID | Setup | Condition | Expected Outcome |
| :--- | :--- | :--- | :--- |
| **`R1`** | Redis | Redis is running | Stored, then accepted |
| **`R2`** | Redis | Redis is stopped | Refused, nothing stored |
| **`R3`** | Redis | The webhook from `R2` is sent again, with Redis running | Stored, then accepted |
| **`R4`** | Redis | One webhook is sent 20 times at once | One accepted, 19 recognised as repeats |
| **`D1`** | Database | PostgreSQL is running | Stored, then accepted |
| **`D2`** | Database | PostgreSQL is stopped | Refused, nothing stored |
| **`D3`** | Database | The webhook from `D2` is sent again, with PostgreSQL running | Stored, then accepted |
| **`D4`** | Database | One webhook is sent 20 times at once | One accepted, 19 recognised as repeats |
| **`D5`** | Database | Redis is stopped and the worker is running | Stored, queued and handled without Redis |
| **`H1`** | Hybrid | The Redis queue is stopped, but PostgreSQL is running | Stored and accepted, then queued later |

In `H1`, Webhook Shield saves the webhook but can't send its job to the queue. Once Redis is back, the script runs `webhook-shield:relay`, the command that finds stored webhooks with no job and queues them. Webhook Shield normally schedules this command every minute.

---

## Pass Criteria

A scenario passes only if every value matches. Each run uses new event IDs, and the "before" counts confirm that nothing is stored under an ID when its scenario starts.

| ID | HTTP Status | Stored Before | Stored After | Times Handled |
| :--- | :--- | :--- | :--- | :--- |
| **`R1`**, **`D1`** | `202` | `0` | `1` | Not checked |
| **`R2`**, **`D2`** | `503` | `0` | `0` | Not checked |
| **`R3`**, **`D3`** | `202` | `0` | `1` | Not checked |
| **`R4`**, **`D4`** | `202` once, `200` 19 times | `0` | `1` | Not checked |
| **`D5`** | `202` | `0` | `1` | `0` before, `1` after, with Redis still stopped |
| **`H1`** | `202` | `0` | `1` | `0` before the relay, `1` after |

---

## Results (29 December 2026)

**10 of 10 checks passed** in 55 seconds, including restarting the services.

| ID | HTTP Status | Stored Before | Stored After | Times Handled | Result |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`R1`** | `202` | `0` | `1` | Not checked | **PASS** |
| **`R2`** | `503` | `0` | `0` | Not checked | **PASS** |
| **`R3`** | `202` | `0` | `1` | Not checked | **PASS** |
| **`R4`** | `202` once, `200` 19 times | `0` | `1` | Not checked | **PASS** |
| **`D1`** | `202` | `0` | `1` | Not checked | **PASS** |
| **`D2`** | `503` | `0` | `0` | Not checked | **PASS** |
| **`D3`** | `202` | `0` | `1` | Not checked | **PASS** |
| **`D4`** | `202` once, `200` 19 times | `0` | `1` | Not checked | **PASS** |
| **`D5`** | `202` | `0` | `1` | `0` before, `1` after, with Redis still stopped | **PASS** |
| **`H1`** | `202` | `0` | `1` | `0` before the relay, `1` after | **PASS** |

### Key Takeaways

* **A webhook that could not be stored was never accepted:** With its storage stopped, Webhook Shield replied `503` and stored nothing (`R2`, `D2`). The body of the reply was `{"error":"Temporary internal failure"}`. A provider that retries after an error would send the webhook again, and the second attempt was stored and accepted (`R3`, `D3`).
* **Repeats were stored once:** Of 20 copies sent at the same time, one was accepted and 19 were recognised as repeats, in both Redis and PostgreSQL (`R4`, `D4`).
* **Webhook Shield can run without Redis:** With the webhooks, the queue and the cache in PostgreSQL, a webhook was stored, queued and handled while Redis was stopped (`D5`).
* **In the hybrid setup, losing the queue did not lose the webhook:** It was stored and accepted with Redis stopped. The relay queued it once Redis was back, and it was handled (`H1`).

These figures come from [`evidence/durable-ack/20261229-175804/`](../../../evidence/durable-ack/20261229-175804/). They are for Webhook Shield v0.3.0.

An earlier run with Webhook Shield v0.1.0, on 25 December 2026, had the same outcomes. Its evidence is in [`evidence/durable-ack/20261225-083113/`](../../../evidence/durable-ack/20261225-083113/).

---

## Limits

* `R1` to `R4` and `D1` to `D4` check storage only. They do not check how many times the handler ran.
* Redis and PostgreSQL are stopped cleanly before the request. The experiment does not cover storage failing halfway through a request.
* The script sends the retry itself. Whether a real provider retries, how often and for how long depends on the provider.
* `H1` runs the relay once, by hand. What happens when the relay runs again while a job is still waiting is covered in [Outbox Recovery](../part-2/outbox-recovery.md).

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=durable-ack
```

The script stops and restarts Redis and PostgreSQL. It also restarts the app once for each setup, and puts it back to the Redis setup at the end.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker, all with the current code.
3. Runs `R1` to `R4` with Redis storage.
4. Restarts the app with the database setup, stops Redis and runs `D1` to `D5`.
5. Starts Redis, restarts the app with the hybrid setup and runs `H1`.
6. Restores every service and setting, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/durable-ack/<date>-<time>/`:

| File | Contents |
| :--- | :--- |
| `results.txt` | Result and explanation for each check |
| `<check>-observations.txt` | Expected and actual values for each check |
| `<request>-http-status.txt` | HTTP status returned by the app |
| `<request>-response.json` | Full response from the app |
| `<request>-seconds.txt` | Seconds until the reply |

For `R4` and `D4`, one file holds the HTTP status of all 20 replies.


### Where the Code Lives

| File | Purpose |
| :--- | :--- |
| `experiments/durable-ack/run.sh` | Runs the scenarios and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `app/Webhooks/ExperimentWebhookHandler.php` | Handler that records each time it finishes |
| `compose.experiments.yaml` | Tells the worker to use that handler, and sets the queue and the cache |
