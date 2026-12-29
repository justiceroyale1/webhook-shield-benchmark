# Outbox Recovery

**Part 2:** Building a Resilient Webhook Pipeline in Laravel with Redis Streams and a Database Outbox

**Claim tested:** a webhook that is stored in the database reaches the queue in the end, even if the queue was down or lost its job, and is still handled once.

Webhook Shield's table works as an **outbox**: a record, saved with the data, of what still has to be sent. Its `dispatched_at` column shows whether a webhook has been queued. A command called the **relay**, `webhook-shield:relay`, looks for webhooks that still need a job and queues them. Laravel's scheduler normally runs it every minute.

Part 1 showed that the relay queues a webhook once the queue is back. See [Durable Acknowledgement](../part-1/durable-acknowledgement.md) (`H1`) and [Provider Retry](../part-1/provider-retry.md) (`W3`). This experiment covers what those left out: running the relay while the queue is still down, running it again while a job is waiting, and losing a job that was already queued.

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment), with Webhook Shield v0.3.0. It runs three times, once for each setup:

| Setup | Letter | Webhooks Stored In | Jobs Queued In | Redis |
| :--- | :--- | :--- | :--- | :--- |
| **Redis** (the default) | `R` | Redis Stream, then PostgreSQL | Redis | Needed |
| **Hybrid** | `H` | PostgreSQL | Redis | Needed for the queue and the cache |
| **Database** | `D` | PostgreSQL | PostgreSQL | Stopped for the whole run |

The stream consumer and the scheduler are stopped, so the relay runs only when the script runs it.

### The Relay's Waiting Times

The relay waits before it acts, so that it doesn't queue a webhook that is already on its way:

* **15 seconds** for a webhook that has not been marked as queued.
* **Five minutes** for one that has been marked, but that no worker has started.

The script uses these default times. Instead of waiting, it moves the time stored on the webhook back by the right number of seconds.

---

## Scenarios

| ID | Setups | Condition | Expected Outcome |
| :--- | :--- | :--- | :--- |
| **`1`**: queue down | `H`, `D` | The queue is down when the webhook arrives, and when the relay runs | Accepted and stored. The relay fails, and the webhook stays unmarked |
| **`2`**: queue back | `H`, `D` | The queue is back, and the relay runs again | Left alone at 5 seconds, queued at 20 seconds, then handled |
| **`3`**: job lost | `R`, `H`, `D` | The webhook is queued, then its job is lost | Queued again after five minutes, not before, then handled |
| **`4`**: two copies | `R`, `H`, `D` | The webhook waits longer than five minutes, so it is queued twice, and two workers start | Handled once |

Each ID is a setup and a number, such as `H1`. There is no `R1` or `R2`, because with Redis storage the webhook waits in the stream until its job is queued.

In the hybrid setup, the script takes the queue down by stopping Redis. In the database setup, the queue is a table, so the script renames the `jobs` table for a moment. A job is "lost" when the script deletes it from the queue.

In `4`, the handler takes 8 seconds, so both workers have taken a copy before the first one finishes.

---

## Pass Criteria

A scenario passes only if every value matches.

| ID | HTTP Status | Relay | Marked as Queued | Jobs Waiting | Times Handled |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`1`** | `202` | Fails | No | Queue is down | `0` before and after |
| **`2`** | Sent in `1` | Works, both times | Yes | `0` before, `0` at 5 seconds, `1` at 20 seconds | `1` |
| **`3`** | `202` | Runs at 4:30, 4:45 and 5:01 | Yes | `1` when queued, `1` at 4:30, `0` once lost, `0` at 4:45, `1` at 5:01 | `0` before, `1` after |
| **`4`** | `202` | Runs at 5:01 | Yes | `2` before the workers start, `0` while the handler runs | `0` before, `0` while the handler runs, `1` at the end, in `1` attempt |

The script also confirms that the webhook is not stored before `1` and `3`, that it is still stored after `1`, and that its final status is `delivered` in `2`, `3` and `4`. It checks that Redis is stopped for the database setup and running for the others, except in `H1`, where stopping it is the test.

"Jobs Waiting" counts only the jobs for that webhook that a worker could take at that moment.

---

## Results (29 December 2026)

**10 of 10 checks passed** in about 2 minutes 35 seconds, including restarting the services.

| ID | HTTP Status | Relay | Marked as Queued | Jobs Waiting | Times Handled at the End | Result |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`H1`** | `202` | Failed | No | Queue was down | `0` | **PASS** |
| **`D1`** | `202` | Failed | No | Queue was down | `0` | **PASS** |
| **`H2`** | Sent in `H1` | Worked, both times | Yes | `0` before, `0` at 5 seconds, `1` at 20 seconds | `1` | **PASS** |
| **`D2`** | Sent in `D1` | Worked, both times | Yes | `0` before, `0` at 5 seconds, `1` at 20 seconds | `1` | **PASS** |
| **`R3`** | `202` | Ran at 4:30, 4:45 and 5:01 | Yes | `1` when queued, `1` at 4:30, `0` once lost, `0` at 4:45, `1` at 5:01 | `1` | **PASS** |
| **`H3`** | `202` | Ran at 4:30, 4:45 and 5:01 | Yes | `1` when queued, `1` at 4:30, `0` once lost, `0` at 4:45, `1` at 5:01 | `1` | **PASS** |
| **`D3`** | `202` | Ran at 4:30, 4:45 and 5:01 | Yes | `1` when queued, `1` at 4:30, `0` once lost, `0` at 4:45, `1` at 5:01 | `1` | **PASS** |
| **`R4`** | `202` | Ran at 5:01 | Yes | `2` before the workers started, `0` while the handler ran | `1`, in `1` attempt | **PASS** |
| **`H4`** | `202` | Ran at 5:01 | Yes | `2` before the workers started, `0` while the handler ran | `1`, in `1` attempt | **PASS** |
| **`D4`** | `202` | Ran at 5:01 | Yes | `2` before the workers started, `0` while the handler ran | `1`, in `1` attempt | **PASS** |

### Key Takeaways

* **A webhook stayed safe while the queue was down:** It was accepted and stored, and the failed relay left it unmarked, so the next run could find it (`H1`, `D1`). Once the queue was back, the relay queued it and it was handled (`H2`, `D2`).
* **The relay did not queue a waiting webhook again too early:** At 4 minutes 30 seconds, there was still only one job (`R3`, `H3`, `D3`).
* **A lost job was replaced after five minutes:** The relay did nothing at 4 minutes 45 seconds, and queued the webhook again at 5 minutes 1 second (`R3`, `H3`, `D3`).
* **Two copies in the queue did not mean handling it twice:** Two workers took a copy each while the handler was running, but the webhook was handled once, in one attempt (`R4`, `H4`, `D4`).

These figures come from [`evidence/outbox-recovery/20261229-172513/`](../../../evidence/outbox-recovery/20261229-172513/).

---

## Limits

* The script moves the recorded times instead of waiting 15 seconds or five minutes.
* The script runs the relay itself. It does not test the scheduler that normally runs it.
* Each scenario uses one webhook. It does not test how long the relay takes to clear thousands.
* In `4`, the handler finishes normally. If a worker crashes halfway through, the webhook is handled again from the start, so a handler must be safe to run twice.

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=outbox-recovery
```

It takes about two and a half minutes.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker, all with the current code.
3. Runs `R3` and `R4` with Redis storage. It runs the stream consumer once after each webhook, so that the webhook is queued.
4. Restarts the app with the hybrid setup and runs `H1` to `H4`.
5. Restarts the app with the database setup, stops Redis and runs `D1` to `D4`.
6. Restores every service, setting and table, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/outbox-recovery/<date>-<time>/`:

| File | Contents |
| :--- | :--- |
| `results.txt` | Result and explanation for each check |
| `<check>-observations.txt` | Expected and actual values for each check |
| `relay-output.txt` | What the relay printed, including its errors while the queue was down |
| `<request>-http-status.txt` | HTTP status returned by the app |
| `<request>-response.json` | Full response from the app |
| `<request>-seconds.txt` | Seconds until the reply |

### Where the Code Lives

| File | Purpose |
| :--- | :--- |
| `experiments/outbox-recovery/run.sh` | Runs the scenarios and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `app/Webhooks/ExperimentWebhookHandler.php` | Handler that records each time it finishes, and can be told to work slowly |
| `compose.experiments.yaml` | Tells the worker to use that handler, and sets the queue and the cache |
