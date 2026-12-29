# Asynchronous Processing

**Part 1:** Beyond `Job::dispatch()`: Why Laravel Webhooks Need Durable Ingestion

**Claim tested:** Webhook Shield replies to the provider before the webhook is processed, and the work happens later in the background.

Providers wait only a short time for a reply. If the app does all its work first, a slow step can make the provider give up and send the webhook again. This experiment checks what exists at the moment of the reply, and compares the reply time with an endpoint that does the work first.

It shows the order in which things happen. It does not measure how fast Webhook Shield is, or show that a failed handler is retried. For speed, see [BENCHMARK.md](../../../BENCHMARK.md).

---

## Architecture

```mermaid
flowchart LR
    P[Webhook provider] -->|1. sends the webhook| A[Webhook Shield endpoint]
    A -->|2. stores it| S[(Redis Stream)]
    A -->|3. replies: accepted| P
    S -->|4. read by| C[Stream consumer]
    C -->|5. saves a row| D[(PostgreSQL)]
    C -->|6. sends a job| Q[(Redis queue)]
    Q -->|7. picked up by| W[Queue worker]
    W -->|8. runs| H[Your handler]
```

The provider's part ends at step 3. Steps 4 to 8 happen in the background.

That is the default setup, with Redis storage. With database storage, there is no stream and no stream consumer:

```mermaid
flowchart LR
    P[Webhook provider] -->|1. sends the webhook| A[Webhook Shield endpoint]
    A -->|2. stores it| D[(PostgreSQL)]
    A -->|3. adds a job| Q[(Database queue)]
    A -->|4. replies: accepted| P
    Q -->|5. picked up by| W[Queue worker]
    W -->|6. runs| H[Your handler]
```

Adding a job only writes a row to PostgreSQL. The work itself still happens after the reply.

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment), with these changes:

* **Storage:** Redis for `S1` and `S3`, and PostgreSQL for `S4` and `S5`
* **No Redis in `S4` and `S5`:** the webhooks, the queue and the cache are all in PostgreSQL, and Redis is stopped, as in an app that doesn't have it:

  ```env
  WEBHOOK_SHIELD_BUFFER_DRIVER=database
  WEBHOOK_SHIELD_QUEUE_CONNECTION=database
  CACHE_STORE=database
  ```

* **Stream consumer:** used only with Redis storage. It is stopped, then run once at a chosen moment with `webhook-shield:consume --once`. In a real app it runs all the time. Running it once lets the script check the state between the steps.
* **Handler:** records when it finishes, and can be told to take five seconds

---

## Scenarios

| ID | Endpoint | Condition | Expected Outcome |
| :--- | :--- | :--- | :--- |
| **`S1`** | Webhook Shield, Redis storage | The worker and the stream consumer are stopped | Accepted at once, processed only after both have run |
| **`S2`** | Plain Laravel, work done before the reply | The work takes five seconds | The reply waits for the work |
| **`S3`** | Webhook Shield, Redis storage | The handler takes five seconds | The reply does not wait, and the work finishes later |
| **`S4`** | Webhook Shield, database storage | Redis and the worker are stopped | Accepted at once, processed only after the worker has run |
| **`S5`** | Webhook Shield, database storage | Redis is stopped, and the handler takes five seconds | The reply does not wait, and the work finishes later |

---

## Pass Criteria

Each scenario uses a new event ID. Before the webhook is sent, the script confirms that the event has not been handled. For `S1` and `S4`, it also confirms that the event is not stored yet.

**Redis storage, step by step.** `S1` is checked three times: after the reply, after the stream consumer has run, and after the worker has started.

| Check | HTTP Status | In Redis Stream | Database Row | Jobs Waiting | Times Handled |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`S1`**, after the reply | `202` | `1` | None | `0` | `0` |
| **`S1`**, after the consumer | Already sent | `1` | `pending` | `1` | `0` |
| **`S1`**, after the worker | Already sent | `1` | `delivered` | `0` | `1` |

"Jobs Waiting" counts only jobs for this event.

The webhook stays in the Redis Stream after it has been processed. The consumer marks it as done instead of deleting it, and Redis removes old entries once the stream reaches its size limit.

**Database storage, step by step.** `S4` is checked twice, with Redis stopped both times. There is no stream consumer, so there is no step between the reply and the worker.

| Check | HTTP Status | Database Row | Jobs Waiting | Times Handled |
| :--- | :--- | :--- | :--- | :--- |
| **`S4`**, after the reply | `202` | `pending` | `1` | `0` |
| **`S4`**, after the worker | Already sent | `delivered` | `0` | `1` |

**Five seconds of work.** "Handled later" counts only work that finished after the reply. For `S2`, the script waits five more seconds to confirm that nothing else ran.

| Check | HTTP Status | Reply Took Under Five Seconds | Handled When the Reply Arrived | Handled Later |
| :--- | :--- | :--- | :--- | :--- |
| **`S2`** | `200` | No | `1` | `0` |
| **`S3`** | `202` | Yes | `0` | `1` |
| **`S5`** | `202` | Yes | `0` | `1` |

---

## Results (29 December 2026)

**8 of 8 checks passed** in 49 seconds, including restarting the services.

**Redis storage, step by step**

| Check | HTTP Status | In Redis Stream | Database Row | Jobs Waiting | Times Handled | Result |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`S1`**, after the reply | `202` | `1` | None | `0` | `0` | **PASS** |
| **`S1`**, after the consumer | Already sent | `1` | `pending` | `1` | `0` | **PASS** |
| **`S1`**, after the worker | Already sent | `1` | `delivered` | `0` | `1` | **PASS** |

**Database storage, step by step, with Redis stopped**

| Check | HTTP Status | Database Row | Jobs Waiting | Times Handled | Result |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`S4`**, after the reply | `202` | `pending` | `1` | `0` | **PASS** |
| **`S4`**, after the worker | Already sent | `delivered` | `0` | `1` | **PASS** |

**Five seconds of work**

| Check | HTTP Status | Seconds Until the Reply | Handled When the Reply Arrived | Handled Later | Result |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`S2`**, work done before the reply | `200` | `5.084` | `1` | `0` | **PASS** |
| **`S3`**, Webhook Shield with Redis storage | `202` | `0.022` | `0` | `1` | **PASS** |
| **`S5`**, Webhook Shield with database storage | `202` | `0.038` | `0` | `1` | **PASS** |

### Key Takeaways

* **The reply does not mean that the work is done:** When Webhook Shield replied, the webhook was stored but had not been handled (`S1`, `S4`). It was handled only after the worker started.
* **Slow work does not delay the reply:** With a handler that takes five seconds, Webhook Shield replied in under `0.05` seconds with either storage option (`S3`, `S5`). The endpoint that did the work first took `5.084` seconds (`S2`).
* **Both storage options behave the same way for the provider:** With database storage, Redis was stopped and no stream consumer was needed.

These figures come from [`evidence/async-processing/20261229-173331/`](../../../evidence/async-processing/20261229-173331/). They are for Webhook Shield v0.3.0.

An earlier run with Webhook Shield v0.1.0, on 25 December 2026, had the same outcomes. Its evidence is in [`evidence/async-processing/20261225-092757/`](../../../evidence/async-processing/20261225-092757/), and the Part 1 article quotes its reply time of `0.029` seconds.

---

## Limits

* Each scenario sends one webhook. The reply times show that one endpoint waits and the other does not. They are not a benchmark.
* The five seconds of work is a pause, not real work. It stands in for a slow step such as calling another service.
* With Redis storage, the stream consumer runs once, by hand, between the reply and the worker. In a real app it runs all the time.

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=async-processing
```

The script stops and starts the queue worker, and stops Redis for `S4` and `S5`. It restarts the app with database storage, and puts it back to Redis storage at the end.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker, all with the current code.
3. Runs `S1`, `S2` and `S3`.
4. Restarts the app with database storage, stops Redis and runs `S4` and `S5`.
5. Prints the reply times of `S2`, `S3` and `S5` together.
6. Restores every service and setting, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/async-processing/<date>-<time>/`:

| File | Contents |
| :--- | :--- |
| `results.txt` | Result and explanation for each check |
| `<check>-observations.txt` | Expected and actual values for each check |
| `<request>-http-status.txt` | HTTP status returned by the app |
| `<request>-response.json` | Full response from the app |
| `<request>-seconds.txt` | Seconds until the reply |


### Where the Code Lives

| File | Purpose |
| :--- | :--- |
| `experiments/async-processing/run.sh` | Runs the scenarios and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `app/Http/Controllers/AsyncProcessingProofController.php` | Endpoint that does the work before replying |
| `app/Webhooks/ExperimentWebhookHandler.php` | Webhook Shield handler that can take five seconds |
| `app/Services/ExperimentWorkService.php` | The pause, and the record that the work finished |
| `compose.experiments.yaml` | Tells the worker to use that handler, and sets the queue and the cache |
