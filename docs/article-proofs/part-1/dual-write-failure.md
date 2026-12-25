# Dual-Write Failure

**Part 1:** Beyond `Job::dispatch()`: Why Laravel Webhooks Need Durable Ingestion

**Claim tested:** saving a webhook to the database does not guarantee that its job reaches the queue.

This experiment shows what happens when a Laravel app writes to two systems, a **database** and a **queue**, and only one of the writes takes effect. This is the **dual-write problem**. Each scenario sends one real HTTP request, creates a controlled condition, then checks what is left in PostgreSQL and Redis.

It tests plain Laravel queue dispatching, with and without `afterCommit()`. It does not test Webhook Shield.

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment), with these additions:

* **Queue:** Redis, using a dedicated queue named `dual-write-proof`
* **Worker:** one `queue:work` process (`--queue=dual-write-proof,webhooks,default --sleep=0.1 --tries=1`)
* **Isolation:** the Webhook Shield stream consumer and the scheduler are stopped during the run, so they can't affect the results

---

## Scenarios

| ID | Scenario | `afterCommit()` | Order of Events | Failure Introduced | Expected Outcome |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`A1`** | Dispatch failure | No | Commit, then dispatch | Redis is stopped before the request | Event saved, job lost |
| **`B1`** | Early worker execution | No | Dispatch, then roll back | Transaction rolls back after the worker runs | Worker can't find the event |
| **`A2`** | Deferred dispatch failure | Yes | Commit, then dispatch | Redis is stopped before the request | Event saved, job lost |
| **`B2`** | Deferred dispatch | Yes | Defer, then roll back | Transaction rolls back before the job is sent | Job discarded |

The letter is the type of failure, and the number is the phase:

* **`A`:** the database write succeeds, but the queue write fails.
* **`B`:** the job is dispatched inside a transaction that later rolls back.
* **Phase 1 (`A1`, `B1`):** without `afterCommit()`.
* **Phase 2 (`A2`, `B2`):** with `afterCommit()`.

### How Each Scenario Works

1. **`A1` (Dispatch Failure):** The script stops Redis and sends a request. The app commits the event to PostgreSQL, then tries to dispatch the job and fails. The script starts Redis again and checks both systems.
2. **`B1` (Early Worker Execution):** The app opens a transaction, saves the event and dispatches the job straight away. It keeps the transaction open until the worker has run, then rolls back. The worker looks for an event that has not been committed, so it can't see it.
3. **`A2` (Deferred Dispatch Failure):** This is the same Redis outage as `A1`, but the job is dispatched inside the transaction with `afterCommit()`. Laravel waits for the commit, then tries to send the job and fails.
4. **`B2` (Deferred Dispatch):** This is the same rollback as `B1`, but with `afterCommit()`. Laravel holds the job until the transaction ends. The transaction rolls back, so the job is never sent.

---

## Pass Criteria

A scenario passes only if every value matches. `PASS` means the expected behaviour was reproduced. For `A1`, `B1` and `A2`, that behaviour is a failure your app would need to handle.

| ID | HTTP Status | Event Rows Before | Event Rows After | Jobs Left in Queue | Worker Acknowledgement |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`A1`** | `500` | `0` | `1` | `0` | Not checked |
| **`B1`** | `200` | `0` | `0` | `0` | `missing` |
| **`A2`** | `500` | `0` | `1` | `0` | Not checked |
| **`B2`** | `200` | `0` | `0` | `0` | `null` |

The event rows are counted in PostgreSQL. Each scenario uses a new event ID, and the count before confirms that nothing is stored under that ID yet.

The worker acknowledgement is a value that the job writes to Redis: `missing` if it could not find the event, or `found` if it could. `null` means that no job had written a value when the script checked.

---

## Results (25 December 2026)

**4 of 4 scenarios passed** in 45 seconds, including starting and restarting the services.

| ID | HTTP Status | Event Rows Before | Event Rows After | Jobs Left in Queue | Worker Acknowledgement | Result |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`A1`** | `500` | `0` | `1` | `0` | Not checked | **PASS** |
| **`B1`** | `200` | `0` | `0` | `0` | `missing` | **PASS** |
| **`A2`** | `500` | `0` | `1` | `0` | Not checked | **PASS** |
| **`B2`** | `200` | `0` | `0` | `0` | `null` | **PASS** |

### 1. Queue Unavailable After the Commit (`A1` and `A2`)

Both requests saved the event and failed to queue the job. The response was the same in each case, apart from the event ID:

```json
{
    "event_id": "dw_A1-no-after-commit_1798183489_9999",
    "database_committed": true,
    "dispatch_succeeded": false,
    "error": "php_network_getaddresses: getaddrinfo for redis failed: Name or service not known"
}
```

#### Key Takeaways
* **`afterCommit()` does not prevent this failure:** `A1` and `A2` ended in the same state, with one event saved and no job in the queue. `afterCommit()` changes when the job is sent, not whether Redis is available to receive it.
* **A retry does not always repair it:** The app returned HTTP `500`, so a webhook provider that retries would send the event again. If the app checks for duplicates, it can find the saved row, treat the retry as a repeat and never queue the job. The [provider retry experiment](provider-retry.md) tests this.

### 2. Transaction Rolled Back After Dispatch (`B1` and `B2`)

In both requests the transaction rolled back and no event was saved. What differed was whether the job ran:

| Observation | `B1` (without `afterCommit()`) | `B2` (with `afterCommit()`) |
| :--- | :--- | :--- |
| Worker ran the job | **Yes** | **No** |
| What the worker saw | Event missing | Nothing to process |
| Job left in the queue | `0` | `0` |

#### Key Takeaways
* **A worker can run before the data is ready:** In `B1`, the worker ran while the transaction was still open and could not find the event. A real job at this point would fail, or act on an event that was never saved.
* **`afterCommit()` prevents this failure:** In `B2`, the rollback discarded the job, so the worker had nothing to process.

---

## What the Results Mean

| Problem | Does `afterCommit()` solve it? | What does |
| :--- | :--- | :--- |
| Job runs before the transaction commits | **Yes** | `afterCommit()` |
| Job is queued for data that is rolled back | **Yes** | `afterCommit()` |
| Queue is unavailable after the commit | **No** | A recorded "not yet queued" state, and a process that re-queues those events |

The last fix is known as a **transactional outbox**. The app saves the event together with a marker showing that it still needs to be queued. A separate process looks for those events and queues them once the queue is available again.

## Limits

* Each scenario sends **one request per run**. The results show that these failures can happen, not how often they happen.
* `B1` holds the transaction open until the worker has run. This makes a timing problem happen every time. In a real app, it would depend on how quickly the worker picks up the job.
* `B2` checks for the job straight after the rollback. It does not wait to see whether one arrives later.
* `A1` and `A2` stop Redis cleanly before the request. They do not cover Redis failing during a request, or losing jobs that were already queued.

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=dual-write
```

The script stops and restarts Redis, and deletes the Redis keys for the `dual-write-proof` queue.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker.
3. Restarts PHP-FPM and the worker, so both run the current code. OPcache does not check for changed files in this setup.
4. Runs `A1`, `B1`, `A2` and `B2`, and clears the test queue before each one.
5. Restores the services it stopped, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/dual-write/<date>-<time>/`:

| File | Contents |
| :--- | :--- |
| `results.txt` | Result and explanation for each scenario |
| `<scenario>-http-status.txt` | HTTP status returned by the app |
| `<scenario>-response.json` | Full response from the app |
| `<scenario>-seconds.txt` | Seconds until the reply |
| `<scenario>-observations.txt` | Database rows before and after, queue depth and, for `B1` and `B2`, the worker acknowledgement |

The results above come from [`evidence/dual-write/20261225-082426/`](../../../evidence/dual-write/20261225-082426/). The script ended with:

```text
PASS: 4
FAIL: 0

ALL FOUR EXPERIMENTS PASSED.
Conclusion: afterCommit() addresses B, but does not address A.
```

### Where the Code Lives

| File | Purpose |
| :--- | :--- |
| `experiments/dual-write/run.sh` | Runs the scenarios and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `app/Http/Controllers/DualWriteProofController.php` | Endpoints that create each failure |
| `app/Jobs/InspectDualWriteEvent.php` | Job that reports whether the worker can see the event |
| `compose.experiments.yaml` | Points the worker at the `dual-write-proof` queue |
