#!/usr/bin/env bash

EXPERIMENT="async-processing"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

RUN_ID="$(date +%s)"
WORK_SECONDS=5

# How long to wait before deciding that no more work will be done.
QUIET_SECONDS=5

# ---------------------------------------------------------
# Helpers
# ---------------------------------------------------------

# Copies webhooks from Redis to the database and queues their jobs. In a real
# app this command runs all the time. Here it runs once, so that the state can
# be checked between the steps.
run_stream_consumer() {
    compose exec -T php-fpm php artisan webhook-shield:consume --once
}

# Prints "yes" if a reply arrived before the handler could have finished.
replied_early() {
    awk -v limit="$WORK_SECONDS" \
        '{ print ($1 < limit) ? "yes" : "no" }' "$PROOF_DIR/$1-seconds.txt"
}

# ---------------------------------------------------------
# S1: Redis storage, with nothing running that could process the webhook
# ---------------------------------------------------------

test_stopped_worker() {
    local event="evt_${RUN_ID}_stopped"
    local name="S1-worker-stopped"
    local redis_before rows_before handled_before status stored rows

    log "S1: Sending a webhook with the worker stopped..."

    redis_before=$(events_in_redis "$event")
    rows_before=$(events_in_database "$event")
    handled_before=$(times_handled "$event")
    compose stop worker

    status=$(send_webhook "$name" "$event")
    stored=$(events_in_redis "$event")
    rows=$(events_in_database "$event")

    check "${name}-1-after-reply" \
        "Accepted and stored in Redis, with no work done" \
        "IN_REDIS_BEFORE=0 IN_DATABASE_BEFORE=0 HANDLED_BEFORE=0 HTTP=202 IN_REDIS=1 IN_DATABASE=0 JOBS_WAITING=0 HANDLED=0" \
        "IN_REDIS_BEFORE=$redis_before IN_DATABASE_BEFORE=$rows_before HANDLED_BEFORE=$handled_before HTTP=$status IN_REDIS=$stored IN_DATABASE=$rows JOBS_WAITING=$(jobs_in_redis "$(webhook_shield_id "$name")") HANDLED=$(times_handled "$event")"

    log "Running the stream consumer, with the worker still stopped..."

    run_stream_consumer

    check "${name}-2-after-consumer" \
        "Copied to the database and waiting for a worker" \
        "IN_REDIS=1 STATUS=pending JOBS_WAITING=1 HANDLED=0" \
        "IN_REDIS=$(events_in_redis "$event") STATUS=$(event_status "$event") JOBS_WAITING=$(jobs_in_redis "$(webhook_shield_id "$name")") HANDLED=$(times_handled "$event")"

    log "Starting the worker..."

    compose up -d --wait worker
    status=$(wait_for_value delivered 30 event_status "$event")

    check "${name}-3-after-worker" \
        "Processed once the worker was running" \
        "IN_REDIS=1 STATUS=delivered JOBS_WAITING=0 HANDLED=1" \
        "IN_REDIS=$(events_in_redis "$event") STATUS=$status JOBS_WAITING=$(jobs_in_redis "$(webhook_shield_id "$name")") HANDLED=$(times_handled "$event")"
}

# ---------------------------------------------------------
# S2 and S3: The work takes five seconds, with Redis storage in S3
# ---------------------------------------------------------

test_slow_work_inline() {
    local event="evt_${RUN_ID}_inline"
    local name="S2-slow-work-inline"
    local handled_before handled_at_reply handled_later status

    log "S2: Sending a webhook to an endpoint that does the work before replying..."

    handled_before=$(times_handled "$event")
    status=$(post_json "$name" /experiments/async-processing/inline \
        "{\"id\":\"${event}\",\"data\":{\"object\":{\"work_seconds\":${WORK_SECONDS}}}}")

    handled_at_reply=$(times_handled "$event")
    sleep "$QUIET_SECONDS"
    handled_later=$(($(times_handled "$event") - handled_at_reply))

    check "$name" \
        "The provider waited for the work to finish" \
        "HTTP=200 REPLIED_BEFORE_WORK_FINISHED=no HANDLED_BEFORE=0 HANDLED_AT_REPLY=1 HANDLED_LATER=0" \
        "HTTP=$status REPLIED_BEFORE_WORK_FINISHED=$(replied_early "$name") HANDLED_BEFORE=$handled_before HANDLED_AT_REPLY=$handled_at_reply HANDLED_LATER=$handled_later"
}

test_slow_work_background() {
    local event="evt_${RUN_ID}_background"
    local name="S3-slow-work-background"
    local handled_before status handled_at_reply handled_later

    log "S3: Sending a webhook to Webhook Shield, with a handler that takes ${WORK_SECONDS} seconds..."

    handled_before=$(times_handled "$event")
    status=$(send_webhook "$name" "$event" "$WORK_SECONDS")
    handled_at_reply=$(times_handled "$event")

    run_stream_consumer
    handled_later=$(wait_for_value 1 30 times_handled "$event")

    check "$name" \
        "The provider did not wait, and the work finished later" \
        "HTTP=202 REPLIED_BEFORE_WORK_FINISHED=yes HANDLED_BEFORE=0 HANDLED_AT_REPLY=0 HANDLED_LATER=1" \
        "HTTP=$status REPLIED_BEFORE_WORK_FINISHED=$(replied_early "$name") HANDLED_BEFORE=$handled_before HANDLED_AT_REPLY=$handled_at_reply HANDLED_LATER=$handled_later"
}

# ---------------------------------------------------------
# S4 and S5: Database storage and database queue, with Redis stopped
# ---------------------------------------------------------

test_database_stopped_worker() {
    local event="evt_${RUN_ID}_database_stopped"
    local name="S4-database-worker-stopped"
    local rows_before handled_before status

    log "S4: Sending a webhook with the worker and Redis stopped..."

    rows_before=$(events_in_database "$event")
    handled_before=$(times_handled "$event")
    compose stop worker

    status=$(send_webhook "$name" "$event")

    check "${name}-1-after-reply" \
        "Accepted, stored and queued in the database, with no work done" \
        "IN_DATABASE_BEFORE=0 HANDLED_BEFORE=0 HTTP=202 STATUS=pending JOBS_WAITING=1 HANDLED=0 REDIS=stopped" \
        "IN_DATABASE_BEFORE=$rows_before HANDLED_BEFORE=$handled_before HTTP=$status STATUS=$(event_status "$event") JOBS_WAITING=$(jobs_in_database "$event") HANDLED=$(times_handled "$event") REDIS=$(service_state redis)"

    log "Starting the worker, with Redis still stopped..."

    compose up -d --wait --no-deps worker
    status=$(wait_for_value delivered 30 event_status "$event")

    check "${name}-2-after-worker" \
        "Processed once the worker was running" \
        "STATUS=delivered JOBS_WAITING=0 HANDLED=1 REDIS=stopped" \
        "STATUS=$status JOBS_WAITING=$(wait_for_value 0 5 jobs_in_database "$event") HANDLED=$(times_handled "$event") REDIS=$(service_state redis)"
}

test_database_slow_work() {
    local event="evt_${RUN_ID}_database_background"
    local name="S5-database-slow-work"
    local handled_before status handled_at_reply handled_later

    log "S5: Sending a webhook with Redis stopped, and a handler that takes ${WORK_SECONDS} seconds..."

    handled_before=$(times_handled "$event")
    status=$(send_webhook "$name" "$event" "$WORK_SECONDS")
    handled_at_reply=$(times_handled "$event")
    handled_later=$(wait_for_value 1 30 times_handled "$event")

    check "$name" \
        "The provider did not wait, and the work finished later" \
        "HTTP=202 REPLIED_BEFORE_WORK_FINISHED=yes HANDLED_BEFORE=0 HANDLED_AT_REPLY=0 HANDLED_LATER=1 REDIS=stopped" \
        "HTTP=$status REPLIED_BEFORE_WORK_FINISHED=$(replied_early "$name") HANDLED_BEFORE=$handled_before HANDLED_AT_REPLY=$handled_at_reply HANDLED_LATER=$handled_later REDIS=$(service_state redis)"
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

    test_stopped_worker
    test_slow_work_inline
    test_slow_work_background

    use_database_without_redis
    test_database_stopped_worker
    test_database_slow_work

    echo
    echo "Seconds until the reply:"
    echo "  Work done before replying:    $(cat "$PROOF_DIR/S2-slow-work-inline-seconds.txt")"
    echo "  Background, Redis storage:    $(cat "$PROOF_DIR/S3-slow-work-background-seconds.txt")"
    echo "  Background, database storage: $(cat "$PROOF_DIR/S5-database-slow-work-seconds.txt")"

    finish 8 || return 1

    echo
    echo "ALL EIGHT CHECKS PASSED."
    echo "Conclusion: Webhook Shield replied before the work was done, and the work was done later."
}

main "$@"
