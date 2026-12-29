#!/usr/bin/env bash

EXPERIMENT="outbox-recovery"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

RUN_ID="$(date +%s)"

# How long the handler works in the two-copies checks, so that a second worker
# can pick up the other copy while the first is still busy.
WORK_SECONDS=8

# How long to wait before deciding that a webhook will not be handled again. A
# copy that finds the webhook locked tries again after 5 seconds.
QUIET_SECONDS=8

# The setup being tested: hybrid, database or redis.
SETUP=""

# ---------------------------------------------------------
# Helpers
# ---------------------------------------------------------

rename_table() {
    db_query "ALTER TABLE IF EXISTS $1 RENAME TO $2;"
}

# Makes the queue unavailable. In the hybrid setup the queue is in Redis. In
# the database setup it is the jobs table.
take_queue_down() {
    if [[ "$SETUP" == hybrid ]]; then
        compose stop redis
    else
        rename_table jobs jobs_unavailable
    fi
}

bring_queue_back() {
    if [[ "$SETUP" == hybrid ]]; then
        ensure_redis_available
    else
        rename_table jobs_unavailable jobs
    fi
}

# Prints "yes" while the queue can't be reached.
queue_is_down() {
    if [[ "$SETUP" == hybrid ]]; then
        [[ "$(service_state redis)" == stopped ]] && echo yes || echo no
    else
        [[ "$(db_query "SELECT to_regclass('jobs') IS NULL;")" == t ]] && echo yes || echo no
    fi
}

# Redis must stay stopped in the database setup, and be back in the others.
expected_redis() {
    if [[ "$SETUP" == database ]]; then echo stopped; else echo running; fi
}

# Prints the ID that Webhook Shield gave to a stored webhook.
stored_id() {
    db_query "SELECT id FROM webhook_shield_events WHERE idempotency_key = '$1';"
}

# Prints how many jobs for an event a worker could take now. A job that was put
# back to try again later is not counted.
jobs_waiting() {
    if [[ "$SETUP" == database ]]; then
        db_query "
            SELECT COUNT(*) FROM jobs
            WHERE reserved_at IS NULL
                AND available_at <= EXTRACT(EPOCH FROM NOW())
                AND payload LIKE '%$(stored_id "$1")%';
        "
    else
        jobs_in_redis "$(stored_id "$1")"
    fi
}

# Removes an event's waiting jobs, as when the queue loses its data.
lose_jobs() {
    local id key job
    id=$(stored_id "$1")

    if [[ "$SETUP" == database ]]; then
        db_query "DELETE FROM jobs WHERE payload LIKE '%${id}%';"
        return 0
    fi

    key=$(redis_command --raw --scan --pattern '*queues:default' | grep -E 'queues:default$' | head -n 1)

    while IFS= read -r job; do
        redis_command --raw LREM "$key" 0 "$job" > /dev/null < /dev/null
    done < <(redis_command --raw LRANGE "$key" 0 -1 | grep -F "$id")
}

# Prints "yes" if Webhook Shield has recorded that the webhook was queued.
marked_as_queued() {
    if [[ "$(db_query "SELECT dispatched_at IS NOT NULL FROM webhook_shield_events WHERE idempotency_key = '$1';")" == t ]]; then
        echo yes
    else
        echo no
    fi
}

# Moves a recorded time to the given number of seconds ago, instead of waiting.
#   set_age <event> <column> <seconds>
set_age() {
    db_query "
        UPDATE webhook_shield_events
        SET $2 = (NOW() AT TIME ZONE 'UTC') - INTERVAL '$3 seconds'
        WHERE idempotency_key = '$1';
    "
}

# Runs the relay the way the scheduler does, with its default waiting times.
# Prints "ok", or "failed" if it couldn't queue what it found.
run_relay() {
    if compose exec -T php-fpm php artisan webhook-shield:relay \
        >> "$PROOF_DIR/relay-output.txt" 2>&1; then
        echo ok
    else
        echo failed
    fi
}

# Starts a second worker for a short time, next to the usual one.
start_second_worker() {
    compose exec -T \
        -e 'WEBHOOK_SHIELD_STRIPE_HANDLER=App\Webhooks\ExperimentWebhookHandler' \
        php-fpm php artisan queue:work "$BENCHMARK_QUEUE_CONNECTION" \
        --sleep=0.1 --tries=1 --max-time=20 > /dev/null 2>&1 &
    SECOND_WORKER=$!
}

# Puts the jobs table back if the run stopped while it was renamed.
cleanup_experiment() {
    if [[ "$(db_query "SELECT to_regclass('jobs') IS NULL;")" == t ]]; then
        rename_table jobs_unavailable jobs
    fi
}

# ---------------------------------------------------------
# The queue is down when a webhook arrives
# ---------------------------------------------------------

#   test_queue_outage <letter>
test_queue_outage() {
    local letter="$1"
    local event="evt_${RUN_ID}_${letter}_outage"
    local stored_before handled_before status stored marked down relay jobs_before too_new jobs handled

    log "${letter}1: Sending a webhook with the queue down ($SETUP setup)..."

    compose stop worker
    stored_before=$(events_in_database "$event")
    handled_before=$(times_handled "$event")
    take_queue_down
    status=$(send_webhook "${letter}1-queue-down" "$event")
    stored=$(events_in_database "$event")

    log "Running the relay while the queue is still down..."

    set_age "$event" created_at 20
    down=$(queue_is_down)
    relay=$(run_relay)
    marked=$(marked_as_queued "$event")

    check "${letter}1-queue-down" \
        "The webhook was stored, and the relay left it unmarked because it couldn't queue it" \
        "HTTP=202 STORED_BEFORE=0 STORED_AFTER=1 QUEUE_DOWN=yes RELAY=failed STILL_STORED=1 MARKED_AS_QUEUED=no HANDLED_BEFORE=0 HANDLED_AFTER=0 REDIS=stopped" \
        "HTTP=$status STORED_BEFORE=$stored_before STORED_AFTER=$stored QUEUE_DOWN=$down RELAY=$relay STILL_STORED=$(events_in_database "$event") MARKED_AS_QUEUED=$marked HANDLED_BEFORE=$handled_before HANDLED_AFTER=$(times_handled "$event") REDIS=$(service_state redis)"

    log "${letter}2: Bringing the queue back, then running the relay again..."

    bring_queue_back
    jobs_before=$(jobs_waiting "$event")

    # The relay ignores a webhook until it is 15 seconds old.
    set_age "$event" created_at 5
    relay=$(run_relay)
    too_new=$(jobs_waiting "$event")
    set_age "$event" created_at 20
    relay="$relay,$(run_relay)"
    jobs=$(jobs_waiting "$event")
    marked=$(marked_as_queued "$event")

    compose up -d --wait --no-deps worker
    handled=$(wait_for_value 1 20 times_handled "$event")

    check "${letter}2-queue-back" \
        "The relay queued the webhook once it was more than 15 seconds old, and it was handled" \
        "JOBS_BEFORE=0 RELAY=ok,ok JOBS_AT_5S=0 JOBS_AT_20S=1 MARKED_AS_QUEUED=yes HANDLED=1 STATUS=delivered REDIS=$(expected_redis)" \
        "JOBS_BEFORE=$jobs_before RELAY=$relay JOBS_AT_5S=$too_new JOBS_AT_20S=$jobs MARKED_AS_QUEUED=$marked HANDLED=$handled STATUS=$(wait_for_value delivered 5 event_status "$event") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# The five-minute rule
# ---------------------------------------------------------

# Sends a webhook and prints the HTTP status. The webhook is then stored, with
# its job waiting for a worker.
#   queue_one_webhook <scenario> <event> [seconds of work]
queue_one_webhook() {
    send_webhook "$@"

    if [[ "$SETUP" == redis ]]; then
        compose exec -T php-fpm php artisan webhook-shield:consume --once >&2
    fi
}

#   test_five_minutes <letter>
test_five_minutes() {
    local letter="$1"
    local event="evt_${RUN_ID}_${letter}_lost"
    local name="${letter}3-job-lost"
    local stored_before handled_before status queued waiting lost early late handled

    log "${letter}3: Queueing a webhook with no worker running ($SETUP setup)..."

    compose stop worker
    stored_before=$(events_in_database "$event")
    handled_before=$(times_handled "$event")
    status=$(queue_one_webhook "$name" "$event")
    queued=$(jobs_waiting "$event")

    log "Running the relay 4 minutes 30 seconds after it was queued..."

    set_age "$event" dispatched_at 270
    run_relay > /dev/null
    waiting=$(jobs_waiting "$event")

    log "Losing the job, then running the relay just before and just after five minutes..."

    lose_jobs "$event"
    lost=$(jobs_waiting "$event")
    set_age "$event" dispatched_at 285
    run_relay > /dev/null
    early=$(jobs_waiting "$event")
    set_age "$event" dispatched_at 301
    run_relay > /dev/null
    late=$(jobs_waiting "$event")

    compose up -d --wait --no-deps worker
    handled=$(wait_for_value 1 20 times_handled "$event")

    check "$name" \
        "The relay left a queued webhook alone for five minutes, then queued it again, and it was handled" \
        "HTTP=202 STORED_BEFORE=0 HANDLED_BEFORE=0 JOBS=1 JOBS_AT_4M30S=1 JOBS_ONCE_LOST=0 JOBS_AT_4M45S=0 JOBS_AT_5M01S=1 HANDLED=1 STATUS=delivered REDIS=$(expected_redis)" \
        "HTTP=$status STORED_BEFORE=$stored_before HANDLED_BEFORE=$handled_before JOBS=$queued JOBS_AT_4M30S=$waiting JOBS_ONCE_LOST=$lost JOBS_AT_4M45S=$early JOBS_AT_5M01S=$late HANDLED=$handled STATUS=$(wait_for_value delivered 5 event_status "$event") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# Two copies of the same job
# ---------------------------------------------------------

#   test_two_copies <letter>
test_two_copies() {
    local letter="$1"
    local event="evt_${RUN_ID}_${letter}_copies"
    local name="${letter}4-two-copies"
    local handled_before status copies taken during

    log "${letter}4: Queueing a webhook twice, by letting it wait longer than five minutes ($SETUP setup)..."

    compose stop worker
    handled_before=$(times_handled "$event")
    status=$(queue_one_webhook "$name" "$event" "$WORK_SECONDS")
    set_age "$event" dispatched_at 301
    run_relay > /dev/null
    copies=$(jobs_waiting "$event")

    log "Starting two workers, with a handler that takes $WORK_SECONDS seconds..."

    start_second_worker
    compose up -d --wait --no-deps worker
    taken=$(wait_for_value 0 "$WORK_SECONDS" jobs_waiting "$event")
    during=$(event_status "$event"):$(times_handled "$event")

    wait_for_value 1 30 times_handled "$event" > /dev/null
    sleep "$QUIET_SECONDS"
    wait "$SECOND_WORKER" || true

    check "$name" \
        "Both copies were taken while the handler was running, but the webhook was handled once" \
        "HTTP=202 HANDLED_BEFORE=0 COPIES=2 WAITING_ONCE_TAKEN=0 STATUS:HANDLED_THEN=processing:0 HANDLED=1 ATTEMPTS=1 STATUS=delivered REDIS=$(expected_redis)" \
        "HTTP=$status HANDLED_BEFORE=$handled_before COPIES=$copies WAITING_ONCE_TAKEN=$taken STATUS:HANDLED_THEN=$during HANDLED=$(times_handled "$event") ATTEMPTS=$(db_query "SELECT attempts FROM webhook_shield_events WHERE idempotency_key = '$event';") STATUS=$(event_status "$event") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# Run
# ---------------------------------------------------------

main() {
    echo "Target:   ${BASE_URL}/webhook-shield/ingest/stripe"
    echo "Evidence: $PROOF_DIR"
    echo

    enable_cleanup
    start_environment

    log "PART 1: Webhooks and queue in Redis (the default)"
    SETUP=redis
    test_five_minutes R
    test_two_copies R

    log "PART 2: Webhooks in PostgreSQL, queue in Redis"
    SETUP=hybrid
    configure_app WEBHOOK_SHIELD_BUFFER_DRIVER=database
    test_queue_outage H
    test_five_minutes H
    test_two_copies H

    log "PART 3: Webhooks and queue in PostgreSQL, with Redis stopped"
    SETUP=database
    use_database_without_redis
    test_queue_outage D
    test_five_minutes D
    test_two_copies D

    finish 10 || return 1

    echo
    echo "ALL TEN CHECKS PASSED."
    echo "Conclusion: a stored webhook outlived a queue outage and a lost job, and was still handled once."
}

main "$@"
