#!/usr/bin/env bash

EXPERIMENT="durable-ack"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

RUN_ID="$(date +%s)"
COPIES=20

# ---------------------------------------------------------
# Redis storage: R1, R2, R3, R4
# ---------------------------------------------------------

test_redis_storage() {
    local new_event="evt_${RUN_ID}_redis_up"
    local outage_event="evt_${RUN_ID}_redis_down"
    local copied_event="evt_${RUN_ID}_redis_copies"
    local before status after copies

    log "R1: Sending a webhook with Redis running..."

    before=$(events_in_redis "$new_event")
    status=$(send_webhook R1-storage-up "$new_event")
    after=$(events_in_redis "$new_event")

    check R1-storage-up \
        "Webhook stored, then accepted" \
        "HTTP=202 STORED_BEFORE=0 STORED_AFTER=1" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after"

    log "R2: Sending a webhook with Redis stopped..."

    before=$(events_in_redis "$outage_event")
    compose stop redis
    status=$(send_webhook R2-storage-down "$outage_event")
    ensure_redis_available
    after=$(events_in_redis "$outage_event")

    check R2-storage-down \
        "Webhook could not be stored, so it was refused" \
        "HTTP=503 STORED_BEFORE=0 STORED_AFTER=0" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after"

    log "R3: Sending the refused webhook again..."

    before=$(events_in_redis "$outage_event")
    status=$(send_webhook R3-sent-again "$outage_event")
    after=$(events_in_redis "$outage_event")

    check R3-sent-again \
        "Refused webhook was accepted when sent again" \
        "HTTP=202 STORED_BEFORE=0 STORED_AFTER=1" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after"

    log "R4: Sending one webhook $COPIES times at once..."

    mapfile -t copies < <(yes "$copied_event" | head -n "$COPIES")
    before=$(events_in_redis "$copied_event")
    status=$(send_together R4-copies "${copies[@]}")
    after=$(events_in_redis "$copied_event")

    check R4-copies \
        "One copy accepted, the rest recognised as repeats" \
        "HTTP=200x$((COPIES - 1)),202x1 STORED_BEFORE=0 STORED_AFTER=1" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after"
}

# ---------------------------------------------------------
# Database storage and database queue, with Redis stopped: D1, D2, D3, D4, D5
# ---------------------------------------------------------

test_database_storage() {
    local new_event="evt_${RUN_ID}_database_up"
    local outage_event="evt_${RUN_ID}_database_down"
    local copied_event="evt_${RUN_ID}_database_copies"
    local processed_event="evt_${RUN_ID}_database_processed"
    local before status after copies handled_before handled_after redis

    log "D1: Sending a webhook with PostgreSQL running..."

    before=$(events_in_database "$new_event")
    status=$(send_webhook D1-storage-up "$new_event")
    after=$(events_in_database "$new_event")

    check D1-storage-up \
        "Webhook stored, then accepted" \
        "HTTP=202 STORED_BEFORE=0 STORED_AFTER=1" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after"

    log "D2: Sending a webhook with PostgreSQL stopped..."

    before=$(events_in_database "$outage_event")
    compose stop postgres
    status=$(send_webhook D2-storage-down "$outage_event")
    ensure_postgres_available
    after=$(events_in_database "$outage_event")

    check D2-storage-down \
        "Webhook could not be stored, so it was refused" \
        "HTTP=503 STORED_BEFORE=0 STORED_AFTER=0" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after"

    log "D3: Sending the refused webhook again..."

    before=$(events_in_database "$outage_event")
    status=$(send_webhook D3-sent-again "$outage_event")
    after=$(events_in_database "$outage_event")

    check D3-sent-again \
        "Refused webhook was accepted when sent again" \
        "HTTP=202 STORED_BEFORE=0 STORED_AFTER=1" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after"

    log "D4: Sending one webhook $COPIES times at once..."

    mapfile -t copies < <(yes "$copied_event" | head -n "$COPIES")
    before=$(events_in_database "$copied_event")
    status=$(send_together D4-copies "${copies[@]}")
    after=$(events_in_database "$copied_event")

    check D4-copies \
        "One copy accepted, the rest recognised as repeats" \
        "HTTP=200x$((COPIES - 1)),202x1 STORED_BEFORE=0 STORED_AFTER=1" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after"

    log "D5: Sending a webhook and waiting for the worker, with Redis still stopped..."

    # The worker may have exited while PostgreSQL was stopped in D2.
    compose restart --no-deps worker

    before=$(events_in_database "$processed_event")
    handled_before=$(times_handled "$processed_event")
    status=$(send_webhook D5-no-redis "$processed_event")
    after=$(events_in_database "$processed_event")
    handled_after=$(wait_for_value 1 20 times_handled "$processed_event")
    redis=$(service_state redis)

    check D5-no-redis \
        "Webhook stored, queued and handled without Redis" \
        "HTTP=202 STORED_BEFORE=0 STORED_AFTER=1 HANDLED_BEFORE=0 HANDLED_AFTER=1 REDIS=stopped" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after HANDLED_BEFORE=$handled_before HANDLED_AFTER=$handled_after REDIS=$redis"
}

# ---------------------------------------------------------
# Database storage and Redis queue: H1
# ---------------------------------------------------------

test_hybrid_setup() {
    local event="evt_${RUN_ID}_queue_down"
    local before status after handled_before handled_after

    log "H1: Sending a webhook with the Redis queue stopped..."

    before=$(events_in_database "$event")
    compose stop redis
    status=$(send_webhook H1-queue-down "$event")
    after=$(events_in_database "$event")

    ensure_redis_available
    compose restart worker
    sleep 2
    handled_before=$(times_handled "$event")

    log "Running the relay, which queues stored webhooks that have no job..."

    compose exec -T php-fpm php artisan webhook-shield:relay --grace=0
    handled_after=$(wait_for_value 1 20 times_handled "$event")

    check H1-queue-down \
        "Webhook accepted without a queue, then queued by the relay" \
        "HTTP=202 STORED_BEFORE=0 STORED_AFTER=1 HANDLED_BEFORE_RELAY=0 HANDLED_AFTER_RELAY=1" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$after HANDLED_BEFORE_RELAY=$handled_before HANDLED_AFTER_RELAY=$handled_after"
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

    log "PART 1: Webhook Shield stores webhooks in Redis"
    test_redis_storage

    log "PART 2: Webhook Shield stores and queues webhooks in PostgreSQL, without Redis"
    configure_app \
        WEBHOOK_SHIELD_BUFFER_DRIVER=database \
        BENCHMARK_QUEUE_CONNECTION=database \
        EXPERIMENT_CACHE_STORE=database
    compose stop redis
    test_database_storage

    log "PART 3: Webhook Shield stores webhooks in PostgreSQL and queues them in Redis"
    ensure_redis_available
    configure_app \
        WEBHOOK_SHIELD_BUFFER_DRIVER=database \
        BENCHMARK_QUEUE_CONNECTION=redis \
        EXPERIMENT_CACHE_STORE=redis
    test_hybrid_setup

    finish 10 || return 1

    echo
    echo "ALL TEN CHECKS PASSED."
    echo "Conclusion: Webhook Shield accepted a webhook only once it was stored."
}

main "$@"
