# Concurrent Duplicates

**Part 2:** Building a Resilient Webhook Pipeline in Laravel with Redis Streams and a Database Outbox

**Claim tested:** when copies of a webhook arrive together, an app stores only one of them if it checks and stores in a single step.

Webhook providers sometimes send the same webhook twice. An app can look for the webhook's ID before saving it, but two copies that arrive together can both look before either has been saved. This experiment sends 50 copies of a webhook at once, 100 times over, to four different endpoints. It then checks what happens when a repeat arrives long after the original.

`P1` and `P2` test plain Laravel code. `W1`, `W2`, `L1` and `L2` test Webhook Shield.

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment), with Webhook Shield v0.3.0. The stream consumer and the scheduler are stopped during the run.

`P1` looks for the event, then saves it. The table has no rule against repeats:

```php
if (WebhookEvent::where('event_id', $id)->exists()) {
    return response()->json(['duplicate' => true]);
}

WebhookEvent::create([/* ... */]);

return response()->json(['accepted' => true], 202);
```

`P2` tries to save the event straight away. Its table has a **unique index**, a rule that no two rows can have the same provider and event ID, so the database decides whether the event is a repeat:

```php
$added = DB::table('unique_webhook_events')->insertOrIgnore([/* ... */]);

if ($added === 0) {
    return response()->json(['duplicate' => true]);
}

return response()->json(['accepted' => true], 202);
```

Webhook Shield uses a short script inside Redis in `W1`, and a unique index in `W2`. For `W2` and `L2`, the webhooks, the queue and the cache are all in PostgreSQL, and Redis is stopped.

---

## Scenarios

| ID | Endpoint | What Is Sent | Expected Outcome |
| :--- | :--- | :--- | :--- |
| **`P1`** | Plain Laravel, check then save | 50 copies at once, 100 rounds | Some events stored more than once |
| **`P2`** | Plain Laravel, unique index | 50 copies at once, 100 rounds | Every event stored once |
| **`W1`** | Webhook Shield, Redis storage | 50 copies at once, 100 rounds | Every webhook stored once and handled once |
| **`W2`** | Webhook Shield, database storage | 50 copies at once, 100 rounds | Every webhook stored once and handled once |
| **`L1`** | Webhook Shield, Redis storage | One repeat, after Redis has forgotten the ID | Accepted again, but stored in the database once and handled once |
| **`L2`** | Webhook Shield, database storage | One repeat, three days later | Recognised as a repeat, and handled once |

Each round uses a new event. Webhook Shield gets 100 rounds too, because a fault that appears only in some rounds could be missed in a short test.

Redis remembers a webhook's ID for 24 hours by default. For `L1`, the script sets `WEBHOOK_SHIELD_IDEMPOTENCY_TTL` to 2 seconds instead of waiting. For `L2`, it moves the times on the stored row back by three days.

---

## Pass Criteria

A scenario passes only if every value matches. For `P1`, `PASS` means that the failure was reproduced.

| ID | Rounds With 1 Copy Accepted and 49 Repeats | Events Stored | Events Stored More Than Once | Times Handled |
| :--- | :--- | :--- | :--- | :--- |
| **`P1`** | Not used: more than one can be accepted | `100` | At least `1` | No handler |
| **`P2`** | `100` | `100` | `0` | No handler |
| **`W1`** | `100` | `100` in Redis, `100` in the database | `0` in both | Every webhook once |
| **`W2`** | `100` | `100` in the database | `0` | Every webhook once |

| ID | First Reply | Handled Before the Repeat | Reply to the Repeat | Copies in Redis | Rows in the Database | Times Handled at the End |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`L1`** | `202` | `1` | `202` (accepted) | `2` | `1` | `1` |
| **`L2`** | `202` | `1` | `200` (repeat) | Redis is stopped | `1` | `1` |

The script confirms that nothing is stored under the event IDs before each scenario. For `P1`, it also confirms that no request failed. For `L1`, it confirms that Redis has forgotten the ID before the repeat is sent, and that no job is left waiting. For `W2` and `L2`, it confirms that Redis is stopped.

---

## Results (29 December 2026)

**6 of 6 scenarios passed** in about 4 minutes 15 seconds, including restarting the services.

| ID | Rounds With 1 Copy Accepted and 49 Repeats | Events Stored | Events Stored More Than Once | Times Handled | Result |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`P1`** | Not used | `100` | `58` | No handler | **PASS** |
| **`P2`** | `100` | `100` | `0` | No handler | **PASS** |
| **`W1`** | `100` | `100` in Redis, `100` in the database | `0` in both | Every webhook once | **PASS** |
| **`W2`** | `100` | `100` in the database | `0` | Every webhook once | **PASS** |

| ID | First Reply | Handled Before the Repeat | Reply to the Repeat | Copies in Redis | Rows in the Database | Times Handled at the End | Result |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`L1`** | `202` | `1` | `202` (accepted) | `2` | `1` | `1` | **PASS** |
| **`L2`** | `202` | `1` | `200` (repeat) | Redis is stopped | `1` | `1` | **PASS** |

### Key Takeaways

* **Checking first and saving second let repeats through:** `58` of the 100 events were stored more than once, and one of them was stored `10` times (`P1`).
* **A unique index closed the gap:** With the same 50 copies at once, every event was stored once (`P2`).
* **Webhook Shield accepted one copy each time:** The other 49 were recognised as repeats, with Redis storage (`W1`) and with database storage (`W2`), and every webhook was handled once.
* **A late repeat did no harm:** Redis had forgotten the ID and accepted the webhook again, but the database kept only the original, and it was handled once (`L1`). With database storage, the repeat was still recognised when the row was three days old (`L2`).

These figures come from [`evidence/concurrent-duplicates/20261229-172043/`](../../../evidence/concurrent-duplicates/20261229-172043/).

---

## Limits

* How often `P1` fails depends on the computer, the number of PHP processes and how close together the copies arrive. The result shows that it can happen, not how often it would happen in another app.
* All 50 copies come from one `curl` process on the same computer. PHP-FPM runs 20 processes here, so at most 20 copies are handled at the same moment.
* `L1` shortens the time that Redis remembers an ID. It does not wait 24 hours.
* `L2` changes the recorded times. It does not wait three days.
* If old rows are deleted from the database, a repeat that arrives after that is treated as new.

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=concurrent-duplicates
```

It takes about three minutes. The script runs any new migrations first, because `P2` needs the `unique_webhook_events` table.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker, all with the current code, and runs the migrations.
3. Runs `P1`, `P2` and `W1`. For `W1`, it runs the stream consumer once at the end so that the webhooks can be handled.
4. Restarts the app with a 2-second memory for IDs and runs `L1`.
5. Restarts the app with database storage, stops Redis and runs `W2` and `L2`.
6. Restores every service and setting, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/concurrent-duplicates/<date>-<time>/`:

| File | Contents |
| :--- | :--- |
| `results.txt` | Result and explanation for each check |
| `<check>-observations.txt` | Expected and actual values for each check |
| `<check>-replies.txt` | How many replies had each HTTP status, for every round |
| `<check>-times-stored.txt` | How many times each event was stored in the database |
| `W1-…-times-in-stream.txt` | How many times each event was stored in Redis |
| `P1-…-summary.txt` | How many events were stored more than once |
| `L1-…` and `L2-…-response.json` | Full response to each request |

### Where the Code Lives

| File | Purpose |
| :--- | :--- |
| `experiments/concurrent-duplicates/run.sh` | Runs the scenarios and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `app/Http/Controllers/ConcurrentDuplicatesProofController.php` | The two plain Laravel endpoints |
| `database/migrations/…_create_unique_webhook_events_table.php` | The table with the unique index |
| `compose.experiments.yaml` | Passes the memory for IDs to the app |
