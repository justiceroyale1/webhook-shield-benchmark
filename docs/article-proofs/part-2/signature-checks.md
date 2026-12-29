# Signature Checks

**Part 2:** Building a Resilient Webhook Pipeline in Laravel with Redis Streams and a Database Outbox

**Claim tested:** Webhook Shield stores a message only if its signature shows that it is genuine and unchanged.

Anyone who finds an app's webhook address can send messages to it. To prove that a message is genuine, a provider sends a **signature** with it: a short code worked out from the message and a secret that only the provider and the app know. This experiment sends genuine and fake messages to Webhook Shield, in the formats of Stripe, GitHub and Shopify, then checks the reply and what was stored.

---

## Setup

This experiment uses the [shared test environment](../../../EXPERIMENTS.md#test-environment), with Webhook Shield v0.3.0. It runs twice, once for each kind of storage:

| Setup | Letter | Webhooks Stored In | Redis |
| :--- | :--- | :--- | :--- |
| **Redis** (the default) | `R` | Redis Stream | Running |
| **Database** | `D` | PostgreSQL | Stopped for the whole run |

The script signs each message itself, the way the provider does, with the test secrets from `.env`:

| Provider | Signature Header | What Is Signed |
| :--- | :--- | :--- |
| **Stripe** | `Stripe-Signature` | The time and the message |
| **GitHub** | `X-Hub-Signature-256` | The message |
| **Shopify** | `X-Shopify-Hmac-Sha256` | The message |

---

## Scenarios

| Scenario | Providers | What Is Sent | Expected Outcome |
| :--- | :--- | :--- | :--- |
| **`genuine`** | All three | A correctly signed message | Accepted and stored |
| **`wrong-secret`** | All three | A message signed with a different secret | Refused |
| **`no-signature`** | All three | A message without the signature header | Refused |
| **`changed`** | All three | A signed message whose amount was changed from 5000 to 9000 | Refused |
| **`re-encoded`** | All three | A signed message with the same data but different spacing | Refused |
| **`4-minutes-old`** | Stripe | A correctly signed message, signed 4 minutes ago | Accepted and stored |
| **`10-minutes-old`** | Stripe | A correctly signed message, signed 10 minutes ago | Refused |

That is 17 checks for each kind of storage, 34 in total. A check's name joins the letter, the provider and the scenario, such as `R-github-changed`.

`re-encoded` is what happens when an app turns the message into an array and back into text before checking it. The data is the same, but the text that was signed is not.

Only Stripe has the last two, because the GitHub and Shopify signatures don't include a time. Webhook Shield's limit is five minutes.

---

## Pass Criteria

A check passes only if every value matches.

| Scenario | HTTP Status | Stored Before | Stored After |
| :--- | :--- | :--- | :--- |
| **`genuine`** and **`4-minutes-old`** | `202` | `0` | `1` |
| **`wrong-secret`**, **`no-signature`**, **`changed`**, **`re-encoded`** and **`10-minutes-old`** | `401` | `0` | `0` |

Each message has its own ID, and the script counts how many times that ID is stored. It also checks that Redis is running for `R` and stopped for `D`.

---

## Results (29 December 2026)

**34 of 34 checks passed** in about a minute, including restarting the services. The results were the same with Redis storage (`R`) and database storage (`D`).

| Message | Stripe | GitHub | Shopify | HTTP Status | Stored Before | Stored After | Result |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`genuine`** | Accepted | Accepted | Accepted | `202` | `0` | `1` | **PASS** |
| **`4-minutes-old`** | Accepted | Not sent | Not sent | `202` | `0` | `1` | **PASS** |
| **`wrong-secret`** | Refused | Refused | Refused | `401` | `0` | `0` | **PASS** |
| **`no-signature`** | Refused | Refused | Refused | `401` | `0` | `0` | **PASS** |
| **`changed`** | Refused | Refused | Refused | `401` | `0` | `0` | **PASS** |
| **`re-encoded`** | Refused | Refused | Refused | `401` | `0` | `0` | **PASS** |
| **`10-minutes-old`** | Refused | Not sent | Not sent | `401` | `0` | `0` | **PASS** |

The two messages with an age are sent only for Stripe, because the signatures from GitHub and Shopify don't include a time.

### Key Takeaways

* **Every fake message was refused, and none was stored:** All 26 messages that should have been refused left nothing behind, in Redis or in PostgreSQL.
* **Every genuine message was accepted:** That includes the Stripe message signed four minutes earlier, which is inside the five-minute limit.
* **The exact text matters:** A message with the same data but different spacing was refused, because the signature covers the text as it was sent (`re-encoded`).

These figures come from [`evidence/signature-checks/20261229-171924/`](../../../evidence/signature-checks/20261229-171924/).

---

## Limits

* The script builds the messages itself. They are not real messages from Stripe, GitHub or Shopify.
* It does not test a genuine message that someone copies and sends again. With Stripe, the ID is inside the signed message, so the copy has the same ID and is treated as a repeat, which [Concurrent Duplicates](concurrent-duplicates.md) covers. GitHub and Shopify send the ID in a header that is not signed, so a copy sent with a different ID would look new.
* It does not measure the time taken to compare signatures.
* It does not test signature checks written for other providers.

---

## Reproducing the Experiment

Follow the [setup steps](../../../EXPERIMENTS.md#running-the-experiments), then run:

```bash
make experiments EXPERIMENT=signature-checks
```

It takes about one minute.

### What the Script Does

1. Stops the stream consumer and the scheduler, if they are running.
2. Starts the web server, PHP-FPM, PostgreSQL, Redis and the queue worker, all with the current code.
3. Sends all 17 messages with Redis storage.
4. Restarts the app with database storage, stops Redis and sends 17 new messages.
5. Restores every service and setting, even if the run fails or is interrupted.

### Evidence Files

Each run saves these files in `evidence/signature-checks/<date>-<time>/`:

| File | Contents |
| :--- | :--- |
| `results.txt` | Result and explanation for each check |
| `<check>-observations.txt` | Expected and actual values for each check |
| `<check>-http-status.txt` | HTTP status returned by the app |
| `<check>-response.json` | Full response from the app |
| `<check>-seconds.txt` | Seconds until the reply |

### Where the Code Lives

| File | Purpose |
| :--- | :--- |
| `experiments/signature-checks/run.sh` | Signs and sends the messages, and checks the results |
| `experiments/lib/common.sh` | Helpers shared by all the experiments |
| `compose.experiments.yaml` | Sets the storage, the queue and the cache |
