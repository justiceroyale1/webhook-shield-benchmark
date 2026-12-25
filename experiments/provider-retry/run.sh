#!/usr/bin/env bash

EXPERIMENT="provider-retry"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

RUN_ID="$(date +%s)"

# How long to wait before deciding that a job will not run.
QUIET_SECONDS=5

# Webhook Shield plans its first retry about 5 seconds after a failure, give or
# take 20%, so this is long enough to see whether that retry happens.
RETRY_QUIET_SECONDS=10

# The crash checks: how long the handler works, and how long Laravel waits
# before it gives a crashed worker's job to another worker (90 by default).
CRASH_WORK_SECONDS=8
CRASH_RETRY_AFTER=20

# ---------------------------------------------------------
# Helpers
# ---------------------------------------------------------

send_to_plain_endpoint() {
    post_json "$1" /experiments/provider-retry "{\"id\":\"$2\",\"type\":\"invoice.paid\"}"
}

saved_events() {
    db_query "SELECT COUNT(*) FROM webhook_events WHERE event_id = '$1';"
}

# Queues the webhooks that Webhook Shield stored in Redis. With database storage
# they are queued as they arrive, so there is nothing to do.
queue_stored_webhooks() {
    if [[ "$WEBHOOK_SHIELD_BUFFER_DRIVER" == redis ]]; then
        compose exec -T php-fpm php artisan webhook-shield:consume --once >&2
    fi
}

# Prints the attempts that Webhook Shield has counted for a webhook.
attempts_made() {
    db_query "SELECT attempts FROM webhook_shield_events WHERE idempotency_key = '$1';"
}

rename_table() {
    db_query "ALTER TABLE IF EXISTS $1 RENAME TO $2;"
}

# Puts the jobs table back if the run stopped during W3.
cleanup_experiment() {
    if [[ "$(db_query "SELECT to_regclass('jobs') IS NULL;")" == t ]]; then
        rename_table jobs_unavailable jobs
    fi
}

# ---------------------------------------------------------
# P1 and P2: Plain Laravel endpoint that ignores repeats
# ---------------------------------------------------------

test_plain_with_queue() {
    local event="evt_${RUN_ID}_plain_up"
    local saved_before handled_before first again handled

    log "P1: Sending a webhook twice to the plain endpoint, with Redis running..."

    saved_before=$(saved_events "$event")
    handled_before=$(times_handled "$event")
    first=$(send_to_plain_endpoint P1-plain-queue-up-first "$event")
    handled=$(wait_for_value 1 20 times_handled "$event")
    again=$(send_to_plain_endpoint P1-plain-queue-up-again "$event")

    sleep "$QUIET_SECONDS"

    if [[ "$handled" == 1 ]]; then
        handled=$(times_handled "$event")
    fi

    check P1-plain-queue-up \
        "Webhook processed once, and the repeat ignored" \
        "FIRST=202 AGAIN=200 SAVED_BEFORE=0 SAVED_AFTER=1 QUEUED_AFTER=0 HANDLED_BEFORE=0 HANDLED_AFTER=1" \
        "FIRST=$first AGAIN=$again SAVED_BEFORE=$saved_before SAVED_AFTER=$(saved_events "$event") QUEUED_AFTER=$(jobs_in_redis "$event") HANDLED_BEFORE=$handled_before HANDLED_AFTER=$handled"
}

test_plain_without_queue() {
    local event="evt_${RUN_ID}_plain_down"
    local saved_before handled_before queued_before first again

    log "P2: Sending a webhook to the plain endpoint, with Redis stopped..."

    saved_before=$(saved_events "$event")
    handled_before=$(times_handled "$event")
    queued_before=$(jobs_in_redis "$event")
    compose stop redis
    first=$(send_to_plain_endpoint P2-plain-queue-down-first "$event")
    ensure_redis_available

    log "Sending it again, as a provider would..."

    again=$(send_to_plain_endpoint P2-plain-queue-down-again "$event")
    sleep "$QUIET_SECONDS"

    check P2-plain-queue-down \
        "The retry was ignored as a repeat, so the webhook was never processed" \
        "FIRST=500 AGAIN=200 SAVED_BEFORE=0 SAVED_AFTER=1 QUEUED_BEFORE=0 QUEUED_AFTER=0 HANDLED_BEFORE=0 HANDLED_AFTER=0" \
        "FIRST=$first AGAIN=$again SAVED_BEFORE=$saved_before SAVED_AFTER=$(saved_events "$event") QUEUED_BEFORE=$queued_before QUEUED_AFTER=$(jobs_in_redis "$event") HANDLED_BEFORE=$handled_before HANDLED_AFTER=$(times_handled "$event")"
}

# ---------------------------------------------------------
# W1: The same outage with Webhook Shield, using Redis storage
# ---------------------------------------------------------

test_webhook_shield() {
    local event="evt_${RUN_ID}_shield_down"
    local stored_before handled_before first again handled

    log "W1: Sending a webhook to Webhook Shield, with Redis stopped..."

    stored_before=$(events_in_redis "$event")
    handled_before=$(times_handled "$event")
    compose stop redis
    first=$(send_webhook W1-shield-redis-down-first "$event")
    ensure_redis_available

    log "Sending it again, as a provider would..."

    again=$(send_webhook W1-shield-redis-down-again "$event")

    compose exec -T php-fpm php artisan webhook-shield:consume --once
    handled=$(wait_for_value 1 20 times_handled "$event")

    check W1-shield-redis-down \
        "The retry was accepted and the webhook was processed" \
        "FIRST=503 AGAIN=202 STORED_BEFORE=0 STORED_AFTER=1 QUEUED_AFTER=0 HANDLED_BEFORE=0 HANDLED_AFTER=1" \
        "FIRST=$first AGAIN=$again STORED_BEFORE=$stored_before STORED_AFTER=$(events_in_redis "$event") QUEUED_AFTER=$(jobs_in_redis "$(webhook_shield_id W1-shield-redis-down-again)") HANDLED_BEFORE=$handled_before HANDLED_AFTER=$handled"
}

# ---------------------------------------------------------
# W2: Webhook Shield without Redis, when its database is down
# ---------------------------------------------------------

test_webhook_shield_database() {
    local event="evt_${RUN_ID}_shield_database_down"
    local stored_before handled_before first again handled

    log "W2: Sending a webhook to Webhook Shield, with PostgreSQL and Redis stopped..."

    stored_before=$(events_in_database "$event")
    handled_before=$(times_handled "$event")
    compose stop postgres
    first=$(send_webhook W2-shield-database-down-first "$event")
    ensure_postgres_available

    log "Sending it again, as a provider would..."

    again=$(send_webhook W2-shield-database-down-again "$event")

    # The worker may have exited while PostgreSQL was stopped.
    compose restart --no-deps worker
    handled=$(wait_for_value 1 20 times_handled "$event")

    check W2-shield-database-down \
        "The retry was accepted and the webhook was processed" \
        "FIRST=503 AGAIN=202 STORED_BEFORE=0 STORED_AFTER=1 QUEUED_AFTER=0 HANDLED_BEFORE=0 HANDLED_AFTER=1 REDIS=stopped" \
        "FIRST=$first AGAIN=$again STORED_BEFORE=$stored_before STORED_AFTER=$(events_in_database "$event") QUEUED_AFTER=$(wait_for_value 0 5 jobs_in_database "$event") HANDLED_BEFORE=$handled_before HANDLED_AFTER=$handled REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# W3: Webhook Shield without Redis, when queueing the job fails
# ---------------------------------------------------------

test_queueing_failure() {
    local event="evt_${RUN_ID}_shield_queue_down"
    local stored_before handled_before first again queued handled

    log "W3: Sending a webhook to Webhook Shield, with the jobs table unavailable..."

    stored_before=$(events_in_database "$event")
    handled_before=$(times_handled "$event")
    rename_table jobs jobs_unavailable
    first=$(send_webhook W3-shield-queue-down-first "$event")
    rename_table jobs_unavailable jobs

    log "Sending it again, as a provider might..."

    again=$(send_webhook W3-shield-queue-down-again "$event")

    # The worker may have exited while the table was unavailable.
    compose restart --no-deps worker
    sleep "$QUIET_SECONDS"
    queued=$(jobs_in_database "$event")
    handled=$(times_handled "$event")

    log "Running the relay, which queues stored webhooks that have no job..."

    compose exec -T php-fpm php artisan webhook-shield:relay --grace=0

    check W3-shield-queue-down \
        "The stored webhook was queued by the relay and processed, although its repeat was ignored" \
        "FIRST=202 AGAIN=200 STORED_BEFORE=0 STORED_AFTER=1 QUEUED_BEFORE_RELAY=0 HANDLED_BEFORE=0 HANDLED_BEFORE_RELAY=0 HANDLED_AFTER_RELAY=1 REDIS=stopped" \
        "FIRST=$first AGAIN=$again STORED_BEFORE=$stored_before STORED_AFTER=$(events_in_database "$event") QUEUED_BEFORE_RELAY=$queued HANDLED_BEFORE=$handled_before HANDLED_BEFORE_RELAY=$handled HANDLED_AFTER_RELAY=$(wait_for_value 1 20 times_handled "$event") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# F1 and F2: The handler fails after the webhook was accepted
# ---------------------------------------------------------

#   test_handler_failure <scenario> <expected state of Redis>
test_handler_failure() {
    local name="$1"
    local redis="$2"
    local event="evt_${RUN_ID}_${name%%-*}_handler_fails"
    local handled_before first again status attempts handled

    log "${name%%-*}: Sending a webhook whose handler fails on the first attempt..."

    handled_before=$(times_handled "$event")
    first=$(send_webhook "${name}-first" "$event" 0 1)
    queue_stored_webhooks
    wait_for_value failed 20 event_status "$event" > /dev/null

    log "Sending it again, then waiting ${RETRY_QUIET_SECONDS} seconds for an automatic retry..."

    again=$(send_webhook "${name}-again" "$event" 0 1)
    queue_stored_webhooks
    sleep "$RETRY_QUIET_SECONDS"
    status=$(event_status "$event")
    attempts=$(attempts_made "$event")
    handled=$(times_handled "$event")

    log "Replaying the failed webhook by hand..."

    compose exec -T php-fpm php artisan webhook-shield:replay "$(webhook_shield_id "${name}-first")"

    check "$name" \
        "The failed webhook was kept but not retried, and a manual replay processed it" \
        "FIRST=202 AGAIN=200 STATUS=failed ATTEMPTS=1 HANDLED_BEFORE=0 HANDLED_BEFORE_REPLAY=0 HANDLED_AFTER_REPLAY=1 FINAL_STATUS=delivered REDIS=$redis" \
        "FIRST=$first AGAIN=$again STATUS=$status ATTEMPTS=$attempts HANDLED_BEFORE=$handled_before HANDLED_BEFORE_REPLAY=$handled HANDLED_AFTER_REPLAY=$(wait_for_value 1 20 times_handled "$event") FINAL_STATUS=$(wait_for_value delivered 5 event_status "$event") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# C1 and C2: The worker crashes while it handles a webhook
# ---------------------------------------------------------

#   test_worker_crash <scenario> <expected state of Redis>
test_worker_crash() {
    local name="$1"
    local redis="$2"
    local event="evt_${RUN_ID}_${name%%-*}_worker_crash"
    local handled_before first status handled

    log "${name%%-*}: Sending a webhook, then crashing the worker while it is being handled..."

    handled_before=$(times_handled "$event")
    first=$(send_webhook "$name" "$event" "$CRASH_WORK_SECONDS")
    queue_stored_webhooks
    wait_for_value processing 20 event_status "$event" > /dev/null
    compose kill worker
    status=$(event_status "$event")
    handled=$(times_handled "$event")

    log "Starting the worker again, and waiting for Laravel to give it the job..."

    compose up -d --no-deps worker

    check "$name" \
        "The webhook was still queued after the crash, and was processed without a retry from the provider" \
        "HTTP=202 STATUS_AT_CRASH=processing HANDLED_BEFORE=0 HANDLED_AT_CRASH=0 HANDLED_AFTER=1 FINAL_STATUS=delivered ATTEMPTS=2 REDIS=$redis" \
        "HTTP=$first STATUS_AT_CRASH=$status HANDLED_BEFORE=$handled_before HANDLED_AT_CRASH=$handled HANDLED_AFTER=$(wait_for_value 1 60 times_handled "$event") FINAL_STATUS=$(wait_for_value delivered 5 event_status "$event") ATTEMPTS=$(attempts_made "$event") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# Run
# ---------------------------------------------------------

main() {
    echo "Targets:  ${BASE_URL}/experiments/provider-retry"
    echo "          ${BASE_URL}/webhook-shield/ingest/stripe"
    echo "Evidence: $PROOF_DIR"
    echo

    enable_cleanup
    start_environment

    test_plain_with_queue
    test_plain_without_queue
    test_webhook_shield
    test_handler_failure F1-redis-handler-fails running
    configure_app EXPERIMENT_QUEUE_RETRY_AFTER="$CRASH_RETRY_AFTER"
    test_worker_crash C1-redis-worker-crash running

    use_database_without_redis
    test_webhook_shield_database
    test_queueing_failure
    test_handler_failure F2-database-handler-fails stopped
    test_worker_crash C2-database-worker-crash stopped

    finish 9 || return 1

    echo
    echo "ALL NINE CHECKS PASSED."
    echo "Conclusion: a provider's retry can't repair a webhook that is already stored, so the app has to."
}

main "$@"
