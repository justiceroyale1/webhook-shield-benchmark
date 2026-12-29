# Provider Retry After a Failed Dispatch

**Part 1:** Beyond `Job::dispatch()`: Why Laravel Webhooks Need Durable Ingestion

**Claim tested:** if an app saves a webhook but fails to queue its job, the provider's retry may not repair it.

The [dual-write experiment](dual-write-failure.md) showed that an app can save a webhook and still lose its job. Many providers send a webhook again after an error, so it is easy to assume that the retry fixes this. This experiment sends that retry to an endpoint that ignores repeats, which webhook endpoints are usually advised to do.

`P1` and `P2` test plain Laravel code. The other seven scenarios test Webhook Shield:

* **Before the webhook is stored:** its storage is down (`W1` and `W2`).
* **After it is stored, but before it is queued:** the job can't be added to the queue (`W3`).
* **While it is being processed:** the handler fails (`F1` and `F2`), or the worker crashes (`C1` and `C2`).

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment). The plain Laravel endpoint works like this:

```php
$event = WebhookEvent::firstOrCreate(
    ['event_id' => $request->string('id')->toString()],
    [
        'provider' => 'stripe',
        'payload' => $request->all(),
        'status' => 'ingested',
    ],
);

if (! $event->wasRecentlyCreated) {
    return response()->json(['status' => 'duplicate']);
}

ProcessExperimentWebhook::dispatch($event->event_id);

return response()->json(['status' => 'accepted'], 202);
```

It saves the event, stops if the event was already saved, and otherwise sends a job to the Redis queue.

---

## Scenarios

| ID | Endpoint | First Request | Second Request | Expected Outcome |
| :--- | :--- | :--- | :--- | :--- |
| **`P1`** | Plain Laravel | Redis is running | Redis is running | Processed once, repeat ignored |
| **`P2`** | Plain Laravel | Redis is stopped | Redis is running | Saved, but never processed |
| **`W1`** | Webhook Shield, Redis storage | Redis is stopped | Redis is running | Processed once |
| **`W2`** | Webhook Shield, database storage | PostgreSQL is stopped | PostgreSQL is running | Processed once |
| **`W3`** | Webhook Shield, database storage | The job can't be queued | The queue works again | Repeat ignored, then processed once by the relay |
| **`F1`** | Webhook Shield, Redis storage | The handler fails | Sent after the failure | Repeat ignored, then processed once by a manual replay |
| **`F2`** | Webhook Shield, database storage | The handler fails | Sent after the failure | Repeat ignored, then processed once by a manual replay |
| **`C1`** | Webhook Shield, Redis storage | The worker crashes | None | Processed once by a new worker |
| **`C2`** | Webhook Shield, database storage | The worker crashes | None | Processed once by a new worker |

`P1` shows that the endpoint works when nothing fails. Only the Redis outage is different in `P2`.

The database storage scenarios (`W2`, `W3`, `F2` and `C2`) are for apps that don't have Redis. The webhooks, the queue and the cache are all in PostgreSQL, and Redis is stopped the whole time. PostgreSQL is then the only service whose failure can stop a webhook from being stored, so that is the outage tested in `W2`.

### Saved but Not Queued

`W3` causes the same problem as `P2`: the webhook is saved, but its job is not. The script does this by renaming the `jobs` table while the first request is handled.

Webhook Shield covers this with a **transactional outbox**: a record, saved with the data, of what still has to be sent. Here, the stored webhook is that record, because its `dispatched_at` column stays empty until a worker starts on it or the relay queues it. The `webhook-shield:relay` command finds webhooks with an empty `dispatched_at`, queues them and fills in the column. Laravel's scheduler normally runs it every minute. In `W3`, the script runs it once by hand.

Redis storage has no matching scenario, because the webhook waits in the Redis Stream until its job is queued.

### Failures During Processing

In `F1` and `F2`, the handler throws an exception on its first attempt. The script then sends the webhook again and waits 10 seconds, because Webhook Shield plans its first retry for about 5 seconds after a failure. Finally, it runs `webhook-shield:replay` for that webhook.

In `C1` and `C2`, the script kills the worker while the handler is working, then starts it again. Laravel gives the job to a worker again once a waiting time, `retry_after`, has passed. The script shortens it from 90 seconds to 20 for these two checks.

---

## Pass Criteria

A scenario passes only if every value matches. For `P2`, `PASS` means that the failure was reproduced.

| ID | First Reply | Second Reply | Events Stored at the End | Jobs Left in Queue | Times Handled |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`P1`** | `202` | `200` (repeat) | `1` | `0` | `1` |
| **`P2`** | `500` | `200` (repeat) | `1` | `0` | `0` |
| **`W1`** | `503` | `202` (accepted) | `1` | `0` | `1` |
| **`W2`** | `503` | `202` (accepted) | `1` | `0` | `1` |

| ID | First Reply | Second Reply | State After the Failure | Times Handled Before the Fix | Fix | Times Handled at the End |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`W3`** | `202` | `200` (repeat) | Stored once, with no job in the queue | `0` | Relay | `1` |
| **`F1`** and **`F2`** | `202` | `200` (repeat) | `failed`, after `1` attempt | `0` | Manual replay | `1` |
| **`C1`** and **`C2`** | `202` | None | `processing` | `0` | New worker | `1`, on attempt `2` |

Each scenario uses a new event ID. Before the first request, the script confirms that the event has not been saved or handled. For `P2`, it also confirms that the queue holds no job for the event. "Jobs Left in Queue" counts only jobs for that event. `W1`, `F1` and `C1` store the event in the Redis Stream first. The others store it in PostgreSQL. For `F1`, `F2`, `C1` and `C2`, the script also checks that the final status is `delivered`. For the database storage scenarios, it checks that Redis is stopped.

In `P2`, the second reply is the dangerous one. It tells the provider that all is well, so the provider stops retrying, although nothing was processed.

---

## Results (29 December 2026)

**9 of 9 scenarios passed** in about 3 minutes 20 seconds, including restarting the services.

| ID | First Reply | Second Reply | After the Failure | Fix | Times Handled at the End | Result |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`P1`** | `202` | `200` (repeat) | No failure | None | `1` | **PASS** |
| **`P2`** | `500` | `200` (repeat) | Saved, with no job in the queue | None | `0` | **PASS** |
| **`W1`** | `503` | `202` (accepted) | Not stored | Provider's retry | `1` | **PASS** |
| **`W2`** | `503` | `202` (accepted) | Not stored | Provider's retry | `1` | **PASS** |
| **`W3`** | `202` | `200` (repeat) | Stored, with no job in the queue | Relay | `1` | **PASS** |
| **`F1`** | `202` | `200` (repeat) | `failed`, after `1` attempt | Manual replay | `1` | **PASS** |
| **`F2`** | `202` | `200` (repeat) | `failed`, after `1` attempt | Manual replay | `1` | **PASS** |
| **`C1`** | `202` | None | `processing` | New worker | `1`, on attempt `2` | **PASS** |
| **`C2`** | `202` | None | `processing` | New worker | `1`, on attempt `2` | **PASS** |

### Key Takeaways

* **A provider's retry helps only if nothing was stored:** It repaired both storage outages (`W1` and `W2`). Once a webhook was stored, every retry was ignored as a repeat (`P2`, `W3`, `F1` and `F2`).
* **A saved webhook needs something that looks for it:** The plain endpoint saved the webhook but never processed it (`P2`). Webhook Shield was in the same position in `W3`, and its relay queued the webhook.
* **A worker crash repairs itself:** The job stayed in the queue, and a new worker processed it with both storage options (`C1` and `C2`).
* **A failed handler does not:** Webhook Shield v0.3.0 kept the webhook but didn't try it again. A manual replay processed it with both storage options (`F1` and `F2`).

These figures come from [`evidence/provider-retry/20261229-173436/`](../../../evidence/provider-retry/20261229-173436/). They are for Webhook Shield v0.3.0.

An earlier run with Webhook Shield v0.1.0, on 25 December 2026, had the same outcomes. Its evidence is in [`evidence/provider-retry/20261225-100820/`](../../../evidence/provider-retry/20261225-100820/).

---

## Limits

* The script sends the retry itself, a few seconds after the first request. Real providers choose their own timing, and some don't retry at all.
* The script waits five seconds after the retry before deciding that no job ran.
* **Failed handlers are not retried automatically.** Webhook Shield v0.3.0 works out when the next attempt is due, but nothing starts it. `F1` and `F2` pass because they reproduce this. Until it is fixed, a failed webhook has to be replayed by hand.
* `W3` tests the outbox in Webhook Shield, not in the plain endpoint. A plain Laravel app can do the same, but it has to record which webhooks were queued and look for the ones that weren't.
* `W3` runs the relay once. What happens when the relay runs again while a job is still waiting is covered in [Outbox Recovery](../part-2/outbox-recovery.md).
* In `C1` and `C2`, the handler starts twice, and the crash comes before it saves anything. A handler that crashes after saving part of its work must be safe to run again.
* The handler failures are not tested in plain Laravel, where a queue worker can retry a failed job itself.

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=provider-retry
```

It takes about three minutes. The script stops and restarts Redis and PostgreSQL, kills the queue worker twice and briefly renames the `jobs` table. It puts everything back at the end.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker, all with the current code.
3. Runs `P1`, `P2`, `W1`, `F1` and `C1`. For Webhook Shield, it runs the stream consumer once after each request so that the webhook can be processed.
4. Restarts the app with database storage, stops Redis and runs `W2`, `W3`, `F2` and `C2`.
5. Restores every service and setting, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/provider-retry/<date>-<time>/`:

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
| `experiments/provider-retry/run.sh` | Runs the scenarios and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `app/Http/Controllers/ProviderRetryProofController.php` | Plain Laravel endpoint that ignores repeats |
| `app/Jobs/ProcessExperimentWebhook.php` | Job that records each time it finishes |
| `app/Webhooks/ExperimentWebhookHandler.php` | The same for Webhook Shield, and can be told to fail |
