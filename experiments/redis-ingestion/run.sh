#!/usr/bin/env bash

EXPERIMENT="redis-ingestion"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

# F1 and M1 fill the separate Redis server that queue-loss also uses, so the
# webhooks in the main one are never at risk.
export COMPOSE_PROFILES="queue-loss"
TEST_REDIS="queue-loss-redis"

# The scheduler starts several PHP processes at once. The benchmark's limit of
# 128 MB is too low for that, so Linux can kill the check that copies missed
# webhooks. Laravel then skips the check until its lock expires, 5 minutes later.
NORMAL_SCHEDULER_MEMORY="${SCHEDULER_MEMORY:-128M}"
export SCHEDULER_MEMORY=512M

RUN_ID="$(date +%s)"

# How many webhooks arrive together in Q2.
BURST=20

# F1: the limit, and how many webhooks are sent.
SMALL_LIMIT=100
SENT_TO_SMALL_STREAM=300

# M1: Webhook Shield's default limit, and the size of each webhook.
DEFAULT_LIMIT=100000
PAYLOAD_CHARACTERS=3000

# ---------------------------------------------------------
# Helpers
# ---------------------------------------------------------

# Starts Laravel's scheduler with the current settings, as in a real app. The
# other experiments keep it stopped.
start_scheduler() {
    log "Starting the scheduler..."
    # Removes a lock left by a check that was running when the scheduler was
    # stopped, which would make Laravel skip that check for up to 5 minutes.
    compose exec -T php-fpm php artisan schedule:clear-cache
    compose up -d --no-deps scheduler
}

# Prints the process IDs of the stream consumers that the scheduler started.
# The image has no "ps", so this looks in /proc.
consumer_ids() {
    compose exec -T scheduler sh -c '
        for process in /proc/[0-9]*; do
            if tr "\0" " " < "$process/cmdline" 2>/dev/null | grep -q "webhook-shield:[c]onsume --max-time"; then
                echo "${process#/proc/}"
            fi
        done
    '
}

consumer_running() {
    if [[ -n "$(consumer_ids)" ]]; then echo yes; else echo no; fi
}

crash_consumers() {
    # shellcheck disable=SC2046
    compose exec -T scheduler sh -c 'kill -9 "$@" 2>/dev/null; true' sh $(consumer_ids)
}

# Prints how many events with an ID that starts with the given text were
# handled, and how many times the handler ran for them.
events_handled() {
    db_query "SELECT COUNT(DISTINCT event_id) || '/' || COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'experiment' AND event_id LIKE '$1%';"
}

yes_if() {
    if (("$@")); then echo yes; else echo no; fi
}

start_test_redis() {
    log "Starting an empty Redis server..."
    export QUEUE_LOSS_REDIS_OPTIONS="--appendonly yes"
    remove_test_redis
    compose up -d --wait "$TEST_REDIS"
}

remove_test_redis() {
    compose rm --force --stop --volumes "$TEST_REDIS"
}

test_redis_command() {
    REDIS_SERVICE="$TEST_REDIS" redis_command "$@"
}

test_stream_key() {
    test_redis_command --raw --scan --pattern '*{stripe}:stream' | head -n 1
}

test_stream_length() {
    test_redis_command --raw XLEN "$(test_stream_key)" | tr -d '[:space:]'
}

cleanup_experiment() {
    export EXPERIMENT_MAX_STREAM_LENGTH="$DEFAULT_LIMIT"
    export WEBHOOK_SHIELD_BUFFER_CONSUMER=daemon
    export SCHEDULER_MEMORY="$NORMAL_SCHEDULER_MEMORY"

    # Puts back the scheduler's settings, but leaves it stopped. The shared
    # cleanup starts it again if it was running before the experiment.
    compose stop scheduler
    compose up --no-start --no-deps scheduler
    remove_test_redis
}

# ---------------------------------------------------------
# Q1 and Q2: The default setup copies webhooks from Redis by itself
# ---------------------------------------------------------

test_default_pickup() {
    local name="Q1-default-pickup"
    local event="evt_${RUN_ID}_Q1"
    local stored_before handled_before status handled

    log "Q1: Sending a webhook with the default setup, and nothing else running but the queue worker..."

    stored_before=$(events_in_redis "$event")
    handled_before=$(times_handled "$event")
    status=$(send_webhook "$name" "$event")
    handled=$(wait_for_value 1 5 times_handled "$event")

    check "$name" \
        "The app copied the webhook to the database after replying, and it was handled within 5 seconds" \
        "HTTP=202 STORED_BEFORE=0 HANDLED_BEFORE=0 IN_REDIS=1 IN_DATABASE=1 HANDLED_WITHIN_5S=1 SCHEDULER=stopped CONSUMER=stopped" \
        "HTTP=$status STORED_BEFORE=$stored_before HANDLED_BEFORE=$handled_before IN_REDIS=$(events_in_redis "$event") IN_DATABASE=$(events_in_database "$event") HANDLED_WITHIN_5S=$handled SCHEDULER=$(service_state scheduler) CONSUMER=$(service_state stream-consumer)"
}

test_default_burst() {
    local name="Q2-default-burst"
    local event="evt_${RUN_ID}_Q2_"
    local before replies events handled

    log "Q2: Sending $BURST different webhooks at once..."

    mapfile -t events < <(seq -f "${event}%g" "$BURST")
    before=$(events_handled "$event")
    replies=$(send_together "$name" "${events[@]}")
    handled=$(wait_for_value "$BURST/$BURST" 10 events_handled "$event")

    check "$name" \
        "Every webhook was handled within 10 seconds, although some arrived while the app was already copying" \
        "HTTP=202x$BURST HANDLED_BEFORE=0/0 EVENTS_HANDLED/TIMES_HANDLED=$BURST/$BURST SCHEDULER=stopped CONSUMER=stopped" \
        "HTTP=$replies HANDLED_BEFORE=$before EVENTS_HANDLED/TIMES_HANDLED=$handled SCHEDULER=$(service_state scheduler) CONSUMER=$(service_state stream-consumer)"
}

# ---------------------------------------------------------
# A1: The database is down when a webhook arrives
# ---------------------------------------------------------

test_database_down() {
    local name="A1-database-down"
    local event="evt_${RUN_ID}_A1"
    local stored_before rows_before handled_before status stored postgres started handled seconds

    log "A1: Sending a webhook with PostgreSQL stopped..."

    stored_before=$(events_in_redis "$event")
    rows_before=$(events_in_database "$event")
    handled_before=$(times_handled "$event")
    compose stop postgres
    status=$(send_webhook "$name" "$event")
    postgres=$(service_state postgres)
    stored=$(events_in_redis "$event")

    log "Starting PostgreSQL, the worker and the scheduler, then waiting. Nothing is run by hand..."

    ensure_postgres_available
    started=$SECONDS
    # The worker may have exited while PostgreSQL was stopped.
    compose restart --no-deps worker
    start_scheduler
    handled=$(wait_for_value 1 150 times_handled "$event")
    seconds=$((SECONDS - started))

    echo "Handled $seconds seconds after PostgreSQL was back." | tee "$PROOF_DIR/${name}-summary.txt"

    check "$name" \
        "The webhook was accepted without the database, then handled $seconds seconds after it was back" \
        "HTTP=202 POSTGRES=stopped STORED_BEFORE=0 ROWS_BEFORE=0 HANDLED_BEFORE=0 IN_REDIS=1 IN_DATABASE_AFTER=1 HANDLED_AFTER=1" \
        "HTTP=$status POSTGRES=$postgres STORED_BEFORE=$stored_before ROWS_BEFORE=$rows_before HANDLED_BEFORE=$handled_before IN_REDIS=$stored IN_DATABASE_AFTER=$(events_in_database "$event") HANDLED_AFTER=$handled"
}

# ---------------------------------------------------------
# D1 and D2: The daemon consumer, started and replaced by the scheduler
# ---------------------------------------------------------

test_daemon() {
    local name="D1-daemon-started"
    local event="evt_${RUN_ID}_D1"
    local running_before running handled_before status handled crashed still_running seconds

    log "D1: Switching to WEBHOOK_SHIELD_BUFFER_CONSUMER=daemon..."

    compose stop scheduler
    configure_app WEBHOOK_SHIELD_BUFFER_CONSUMER=daemon
    start_scheduler
    running_before=$(consumer_running)

    log "Waiting for the scheduler to start a consumer, which it does at the start of each minute..."

    running=$(wait_for_value yes 70 consumer_running)
    handled_before=$(times_handled "$event")
    status=$(send_webhook "$name" "$event")
    handled=$(wait_for_value 1 10 times_handled "$event")

    check "$name" \
        "The scheduler started a consumer, which copied the webhook" \
        "CONSUMER_BEFORE=no CONSUMER_AFTER=yes HTTP=202 HANDLED_BEFORE=0 HANDLED_WITHIN_10S=1" \
        "CONSUMER_BEFORE=$running_before CONSUMER_AFTER=$running HTTP=$status HANDLED_BEFORE=$handled_before HANDLED_WITHIN_10S=$handled"

    name="D2-daemon-crash"
    event="evt_${RUN_ID}_D2"

    log "D2: Crashing the consumer, then sending a webhook..."

    handled_before=$(times_handled "$event")
    crash_consumers
    crashed=$SECONDS
    still_running=$(consumer_running)
    status=$(send_webhook "$name" "$event")
    handled=$(wait_for_value 1 80 times_handled "$event")
    seconds=$((SECONDS - crashed))

    echo "Handled $seconds seconds after the crash." | tee "$PROOF_DIR/${name}-summary.txt"

    # The next minute starts at most 60 seconds after the crash. The other ten
    # are for the new consumer to start and the worker to do its part.
    check "$name" \
        "The scheduler replaced the crashed consumer, and the webhook was handled $seconds seconds after the crash" \
        "CONSUMER_AFTER_CRASH=no HTTP=202 HANDLED_BEFORE=0 CONSUMER_AT_END=yes HANDLED_AFTER=1 WITHIN_70_SECONDS=yes" \
        "CONSUMER_AFTER_CRASH=$still_running HTTP=$status HANDLED_BEFORE=$handled_before CONSUMER_AT_END=$(consumer_running) HANDLED_AFTER=$handled WITHIN_70_SECONDS=$(yes_if seconds '<=' 70)"

    compose stop scheduler
}

# ---------------------------------------------------------
# F1: More webhooks arrive than the stream may keep
# ---------------------------------------------------------

# Prints "yes" if the test stream holds a webhook.
in_test_stream() {
    if test_redis_command --raw XRANGE "$(test_stream_key)" - + | grep -qF "\"id\":\"$1\""; then
        echo yes
    else
        echo no
    fi
}

test_full_stream() {
    local name="F1-full-stream"
    local event="evt_${RUN_ID}_F1_"
    local number status accepted=0 length_before oldest_before oldest newest length handled

    start_test_redis
    configure_app \
        EXPERIMENT_REDIS_HOST="$TEST_REDIS" \
        EXPERIMENT_MAX_STREAM_LENGTH="$SMALL_LIMIT"

    log "F1: Sending $SENT_TO_SMALL_STREAM webhooks to a stream limited to about $SMALL_LIMIT, with nothing copying them..."

    length_before=$(test_redis_command --raw DBSIZE | tr -d '[:space:]')

    # In order, so that the oldest and the newest are known.
    for ((number = 1; number <= SENT_TO_SMALL_STREAM; number++)); do
        status=$(RESPONSE_DIR="$SCRATCH_DIR" send_webhook webhook "${event}${number}")
        [[ "$status" == 202 ]] && accepted=$((accepted + 1))
        ((number == 1)) && oldest_before=$(in_test_stream "${event}1")
    done

    length=$(test_stream_length)
    oldest=$(in_test_stream "${event}1")
    newest=$(in_test_stream "${event}${SENT_TO_SMALL_STREAM}")

    log "Copying and handling everything that is left..."

    compose exec -T php-fpm php artisan webhook-shield:consume --once
    compose exec -T \
        -e 'WEBHOOK_SHIELD_STRIPE_HANDLER=App\Webhooks\ExperimentWebhookHandler' \
        php-fpm php artisan queue:work redis --stop-when-empty > /dev/null
    handled=$(events_handled "$event")

    echo "Accepted: $accepted. Left in the stream: $length. Handled: ${handled%/*}. Lost: $((accepted - ${handled%/*}))." |
        tee "$PROOF_DIR/${name}-summary.txt"

    check "$name" \
        "Redis removed the oldest webhooks, which were accepted but never handled ($length of $accepted were left)" \
        "ACCEPTED=$SENT_TO_SMALL_STREAM REDIS_KEYS_BEFORE=0 OLDEST_STORED_AT_FIRST=yes OLDEST_LEFT=no NEWEST_LEFT=yes LIMIT_KEPT=yes SOME_LOST=yes ONLY_WHAT_WAS_LEFT_HANDLED=yes" \
        "ACCEPTED=$accepted REDIS_KEYS_BEFORE=$length_before OLDEST_STORED_AT_FIRST=$oldest_before OLDEST_LEFT=$oldest NEWEST_LEFT=$newest LIMIT_KEPT=$(yes_if length '>=' SMALL_LIMIT '&&' length '<' '2 * SMALL_LIMIT') SOME_LOST=$(yes_if length '<' accepted) ONLY_WHAT_WAS_LEFT_HANDLED=$([[ "$handled" == "$length/$length" ]] && echo yes || echo no)"
}

# ---------------------------------------------------------
# M1: Memory used by a stream at the default limit
# ---------------------------------------------------------

# Adds webhooks to the test server with the same class that Webhook Shield's
# endpoint uses, because sending this many over HTTP takes too long.
#   fill_stream <first number> <last number>
fill_stream() {
    compose exec -T php-fpm php artisan tinker --execute="
        \$buffer = app(WebhookShield\Application\Contracts\IngestBufferContract::class);
        foreach (range($1, $2) as \$number) {
            \$id = 'evt_${RUN_ID}_M1_'.\$number;
            \$start = '{\"id\":\"'.\$id.'\",\"type\":\"invoice.paid\",\"filler\":\"';
            \$buffer->push(new WebhookShield\Application\DTOs\WebhookEnvelope(
                eventId: (string) Str::uuid7(),
                source: 'stripe',
                eventType: 'invoice.paid',
                idempotencyKey: \$id,
                payload: str_pad(\$start, $PAYLOAD_CHARACTERS - 2, bin2hex(random_bytes(2000))).'\"}',
                headers: [],
            ));
        }
    "
}

used_megabytes() {
    test_redis_command --raw INFO memory |
        tr -d '\r' | awk -F: '$1 == "used_memory" { printf "%d", $2 / 1024 / 1024 }'
}

test_stream_memory() {
    local name="M1-stream-memory"
    local empty full length length_after characters

    start_test_redis
    configure_app EXPERIMENT_MAX_STREAM_LENGTH="$DEFAULT_LIMIT"
    empty=$(used_megabytes)

    log "M1: Filling a stream with $DEFAULT_LIMIT webhooks of $PAYLOAD_CHARACTERS characters each..."

    fill_stream 1 "$DEFAULT_LIMIT"
    length=$(test_stream_length)
    full=$(used_megabytes)
    characters=$(
        test_redis_command --raw XREVRANGE "$(test_stream_key)" + - COUNT 1 |
            tail -n 1 | tr -d '\r\n' | wc -c
    )
    test_redis_command INFO memory > "$PROOF_DIR/${name}-redis-info.txt"

    log "Adding 1,000 more..."

    fill_stream $((DEFAULT_LIMIT + 1)) $((DEFAULT_LIMIT + 1000))
    length_after=$(test_stream_length)

    echo "Redis used $empty MB when empty and $full MB with $length webhooks. After 1,000 more, the stream held $length_after." |
        tee "$PROOF_DIR/${name}-summary.txt"

    check "$name" \
        "Redis used $full MB for $length webhooks, and the stream stopped growing ($length_after after 1,000 more)" \
        "CHARACTERS=$PAYLOAD_CHARACTERS STORED=$DEFAULT_LIMIT EMPTY_UNDER_10_MB=yes FULL_300_TO_450_MB=yes STOPPED_GROWING=yes" \
        "CHARACTERS=$characters STORED=$length EMPTY_UNDER_10_MB=$(yes_if empty '<' 10) FULL_300_TO_450_MB=$(yes_if full '>=' 300 '&&' full '<=' 450) STOPPED_GROWING=$(yes_if length_after '>=' DEFAULT_LIMIT '&&' length_after '<' DEFAULT_LIMIT + 200)"
}

# ---------------------------------------------------------
# Run
# ---------------------------------------------------------

main() {
    echo "Target:   ${BASE_URL}/webhook-shield/ingest/stripe"
    echo "Evidence: $PROOF_DIR"
    echo

    SCRATCH_DIR=$(mktemp -d)

    enable_cleanup
    start_environment

    configure_app WEBHOOK_SHIELD_BUFFER_CONSUMER=queue
    test_default_pickup
    test_default_burst
    test_database_down
    test_daemon
    test_full_stream
    test_stream_memory

    finish 7 || return 1

    echo
    echo "ALL SEVEN CHECKS PASSED."
    echo "Conclusion: Redis storage kept accepting webhooks without the database, but a full stream dropped its oldest ones."
}

main "$@"
