#!/usr/bin/env bash

EXPERIMENT="queue-loss"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

# Everything here happens on a separate Redis server, so the jobs and cache in
# the main one are never at risk.
export COMPOSE_PROFILES="queue-loss"
REDIS_SERVICE="queue-loss-redis"

RUN_ID="$(date +%s)"
PROOF_QUEUE="queue-loss-proof"
JOBS=100
WEBHOOKS=50

# ---------------------------------------------------------
# Helpers
# ---------------------------------------------------------

# Starts an empty Redis server with the given redis-server options.
start_redis_with() {
    log "Starting an empty Redis server with: ${1:-default settings}"

    export QUEUE_LOSS_REDIS_OPTIONS="$1"
    remove_test_redis
    compose up -d --wait "$REDIS_SERVICE"
}

remove_test_redis() {
    compose rm --force --stop --volumes queue-loss-redis
}

# Runs PHP code in the app, connected to the test Redis server.
#   run_php <code> [NAME=value]
run_php() {
    local code="$1"
    local setting="${2:-REDIS_HOST=queue-loss-redis}"

    compose exec -T \
        -e REDIS_HOST=queue-loss-redis \
        -e "$setting" \
        php-fpm php artisan tinker --execute="$code"
}

# Queues the test jobs. No worker listens to this queue, so they stay in it.
queue_jobs() {
    log "Queueing $JOBS jobs..."

    run_php "
        foreach (range(1, $JOBS) as \$number) {
            App\Jobs\ProcessExperimentWebhook::dispatch('job_'.\$number)->onQueue('$PROOF_QUEUE');
        }
    "
}

# Ends Redis without warning, as a crash or power cut would.
crash_redis() {
    # Longer than the one second between append-only file saves.
    sleep 2
    log "Crashing Redis..."
    compose kill --signal SIGKILL "$REDIS_SERVICE"
    compose up -d --wait "$REDIS_SERVICE"
}

stop_and_start_redis() {
    log "Stopping Redis normally, then starting it again..."
    compose stop "$REDIS_SERVICE"
    compose up -d --wait "$REDIS_SERVICE"
}

cleanup_experiment() {
    remove_test_redis
}

# ---------------------------------------------------------
# C1 to C4: Redis stops while jobs are waiting
# ---------------------------------------------------------

#   test_restart <scenario> <explanation> <redis options> <crash or stop> <expected jobs>
test_restart() {
    local name="$1"
    local before

    start_redis_with "$3"
    queue_jobs
    before=$(queue_depth "$PROOF_QUEUE")

    if [[ "$4" == crash ]]; then
        crash_redis
    else
        stop_and_start_redis
    fi

    check "$name" "$2" \
        "JOBS_BEFORE=$JOBS JOBS_AFTER=$5" \
        "JOBS_BEFORE=$before JOBS_AFTER=$(queue_depth "$PROOF_QUEUE")"
}

# ---------------------------------------------------------
# E1 and E2: The cache fills the memory that the queue shares
# ---------------------------------------------------------

#   test_full_cache <scenario> <explanation> <eviction policy> <expected jobs> <cache writes refused>
test_full_cache() {
    local name="$1"
    local before refused

    start_redis_with "--maxmemory 16mb --maxmemory-policy $3"
    queue_jobs
    before=$(queue_depth "$PROOF_QUEUE")

    log "Writing 48 MB to a cache with 16 MB of space..."

    refused=$(
        run_php "
            try {
                foreach (range(1, 4800) as \$number) {
                    Cache::put('filler_'.\$number, str_repeat('x', 10_000), 3600);
                }
                echo 'no';
            } catch (Throwable \$exception) {
                echo str_contains(\$exception->getMessage(), 'OOM') ? 'yes' : \$exception->getMessage();
            }
        " | tail -n 1 | tr -d '\r'
    )

    check "$name" "$2" \
        "JOBS_BEFORE=$JOBS JOBS_AFTER=$4 CACHE_WRITES_REFUSED=$5" \
        "JOBS_BEFORE=$before JOBS_AFTER=$(queue_depth "$PROOF_QUEUE") CACHE_WRITES_REFUSED=$refused"
}

# ---------------------------------------------------------
# K1 and K2: Someone runs cache:clear
# ---------------------------------------------------------

#   test_cache_clear <scenario> <explanation> <cache connection> <expected jobs>
test_cache_clear() {
    local name="$1"
    local before

    start_redis_with ""
    queue_jobs
    before=$(queue_depth "$PROOF_QUEUE")

    log "Running cache:clear, with the cache on the '$3' Redis connection..."

    compose exec -T \
        -e REDIS_HOST=queue-loss-redis \
        -e CACHE_STORE=redis \
        -e "REDIS_CACHE_CONNECTION=$3" \
        php-fpm php artisan cache:clear

    check "$name" "$2" \
        "JOBS_BEFORE=$JOBS JOBS_AFTER=$4" \
        "JOBS_BEFORE=$before JOBS_AFTER=$(queue_depth "$PROOF_QUEUE")"
}

# ---------------------------------------------------------
# W1 and W2: Webhook Shield stores webhooks in the same Redis server
# ---------------------------------------------------------

#   test_webhook_shield <scenario> <explanation> <redis options> <expected webhooks>
test_webhook_shield() {
    local name="$1"
    local event="evt_${RUN_ID}_${name%%-*}"
    local replies before events

    start_redis_with "$3"

    log "Sending $WEBHOOKS webhooks to Webhook Shield..."

    mapfile -t events < <(seq -f "${event}_%g" "$WEBHOOKS")
    replies=$(send_together "$name" "${events[@]}")
    before=$(events_in_redis "$event")
    crash_redis

    check "$name" "$2" \
        "HTTP=202x$WEBHOOKS STORED_BEFORE=$WEBHOOKS STORED_AFTER=$4" \
        "HTTP=$replies STORED_BEFORE=$before STORED_AFTER=$(events_in_redis "$event")"
}

# ---------------------------------------------------------
# W3: Webhook Shield without Redis, when its database crashes
# ---------------------------------------------------------

# These count every event whose ID starts with the given text.
stored_rows() {
    db_query "SELECT COUNT(*) FROM webhook_shield_events WHERE idempotency_key LIKE '$1%';"
}

waiting_jobs() {
    db_query "
        SELECT COUNT(*)
        FROM jobs
        JOIN webhook_shield_events AS events
            ON jobs.payload LIKE '%' || events.id || '%'
        WHERE events.idempotency_key LIKE '$1%';
    "
}

handled_events() {
    db_query "SELECT COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'experiment' AND event_id LIKE '$1%';"
}

test_webhook_shield_database() {
    local name="W3-shield-database-crash"
    local event="evt_${RUN_ID}_W3"
    local replies stored_before jobs_before stored_after jobs_after handled events

    # With no worker, the jobs stay in the queue until after the crash.
    compose stop worker

    log "Sending $WEBHOOKS webhooks to Webhook Shield, with Redis stopped..."

    mapfile -t events < <(seq -f "${event}_%g" "$WEBHOOKS")
    replies=$(send_together "$name" "${events[@]}")
    stored_before=$(stored_rows "$event")
    jobs_before=$(waiting_jobs "$event")

    log "Crashing PostgreSQL..."
    compose kill --signal SIGKILL postgres
    ensure_postgres_available

    stored_after=$(stored_rows "$event")
    jobs_after=$(waiting_jobs "$event")

    log "Starting the worker..."
    compose up -d --wait --no-deps worker
    handled=$(wait_for_value "$WEBHOOKS" 30 handled_events "$event")

    check "$name" \
        "Crash of PostgreSQL kept every accepted webhook and its job" \
        "HTTP=202x$WEBHOOKS STORED_BEFORE=$WEBHOOKS STORED_AFTER=$WEBHOOKS JOBS_BEFORE=$WEBHOOKS JOBS_AFTER=$WEBHOOKS HANDLED=$WEBHOOKS REDIS=stopped" \
        "HTTP=$replies STORED_BEFORE=$stored_before STORED_AFTER=$stored_after JOBS_BEFORE=$jobs_before JOBS_AFTER=$jobs_after HANDLED=$handled REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# Run
# ---------------------------------------------------------

main() {
    echo "Queue:    $PROOF_QUEUE"
    echo "Evidence: $PROOF_DIR"
    echo

    enable_cleanup
    REDIS_SERVICE=redis start_environment

    test_restart C1-crash-snapshots \
        "Crash with Redis's default snapshots lost every job" \
        "" crash 0
    test_restart C2-stop-snapshots \
        "Normal stop with Redis's default snapshots kept every job" \
        "" stop "$JOBS"
    test_restart C3-stop-no-saving \
        "Normal stop with saving turned off lost every job" \
        '--save "" --appendonly no' stop 0
    test_restart C4-crash-append-only \
        "Crash with the append-only file kept every job" \
        "--appendonly yes" crash "$JOBS"

    test_full_cache E1-full-cache-eviction \
        "Redis removed the waiting jobs to make room for the cache" \
        allkeys-lru 0 no
    test_full_cache E2-full-cache-no-eviction \
        "Redis kept the jobs and refused new cache entries" \
        noeviction "$JOBS" yes

    test_cache_clear K1-clear-separate-database \
        "Clearing a cache in its own Redis database kept every job" \
        cache "$JOBS"
    test_cache_clear K2-clear-shared-database \
        "Clearing a cache that shares the queue's Redis database lost every job" \
        default 0

    configure_app EXPERIMENT_REDIS_HOST=queue-loss-redis

    test_webhook_shield W1-shield-crash-snapshots \
        "Crash with default snapshots lost webhooks that were already accepted" \
        "" 0
    test_webhook_shield W2-shield-crash-append-only \
        "Crash with the append-only file kept every accepted webhook" \
        "--appendonly yes" "$WEBHOOKS"

    remove_test_redis
    use_database_without_redis
    test_webhook_shield_database

    finish 11 || return 1

    echo
    echo "ALL ELEVEN CHECKS PASSED."
    echo "Conclusion: Redis settings decide whether waiting jobs and webhooks stored in Redis survive."
}

main "$@"
