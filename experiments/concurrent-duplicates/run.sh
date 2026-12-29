#!/usr/bin/env bash

EXPERIMENT="concurrent-duplicates"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

RUN_ID="$(date +%s)"
ROUNDS=100
COPIES=50

# How long Redis remembers a webhook's ID in L1. The default is 24 hours.
SHORT_MEMORY_SECONDS=2

# How long to wait before deciding that a webhook will not be handled again.
QUIET_SECONDS=5

# ---------------------------------------------------------
# Helpers
# ---------------------------------------------------------

# Sends the same request several times at once, from one curl process so that
# the copies start as close together as possible. Prints one HTTP status per
# reply. The number added to the address only tells the copies apart.
#   send_copies <path> <body> [extra curl arguments]
send_copies() {
    local path="$1"
    local body="$2"
    shift 2

    curl \
        --silent \
        --max-time 45 \
        --parallel --parallel-immediate --parallel-max "$COPIES" \
        --output /dev/null \
        --write-out '%{http_code}\n' \
        -X POST "${BASE_URL}${path}?copy=[1-${COPIES}]" \
        -H 'Content-Type: application/json' \
        -H 'Accept: application/json' \
        "$@" \
        -d "$body" || true
}

# Prints the header that Stripe would send with a body.
stripe_signature() {
    local timestamp
    timestamp=$(date +%s)

    printf 'Stripe-Signature: t=%s,v1=%s' "$timestamp" "$(
        printf '%s.%s' "$timestamp" "$1" |
            openssl dgst -sha256 -hmac "$STRIPE_SECRET" |
            sed 's/^.*= *//'
    )"
}

# Runs every round of a scenario. Each round uses a new event.
#   send_rounds <scenario> <event prefix> <path> <signed or unsigned>
send_rounds() {
    local name="$1"
    local prefix="$2"
    local path="$3"
    local round body statuses
    local signature=()

    for ((round = 1; round <= ROUNDS; round++)); do
        body="{\"id\":\"${prefix}_${round}\",\"type\":\"invoice.paid\",\"data\":{\"object\":{}}}"

        if [[ "$4" == signed ]]; then
            signature=(-H "$(stripe_signature "$body")")
        fi

        statuses=$(send_copies "$path" "$body" "${signature[@]}" | sort | uniq -c |
            awk '{ printf "%s%sx%s", separator, $2, $1; separator = "," }')

        echo "round=$round replies=$statuses"
    done > "$PROOF_DIR/${name}-replies.txt"
}

# Prints the number of rounds in which exactly one copy was accepted and every
# other copy was recognised as a repeat.
rounds_with_one_accepted() {
    grep -c "replies=200x$((COPIES - 1)),202x1\$" "$PROOF_DIR/$1-replies.txt" || true
}

# Prints the number of rounds in which a request failed or got no reply.
rounds_with_errors() {
    sed -n 's/.*replies=//p' "$PROOF_DIR/$1-replies.txt" |
        awk -v copies="$COPIES" -F, '{
            sent = 0
            for (i = 1; i <= NF; i++) {
                split($i, reply, "x")
                if (reply[1] == 200 || reply[1] == 202) sent += reply[2]
            }
            if (sent != copies) bad++
        } END { print bad + 0 }'
}

# Saves how many times each event of a scenario was stored, then prints
# "<events stored> <events stored more than once>".
#   count_stored <scenario> <table> <column> <event prefix>
count_stored() {
    compose exec -T postgres psql -X -q -A -t -v ON_ERROR_STOP=1 -U "$DB_USER" -d "$DB_NAME" -c "
        SELECT $3, COUNT(*) FROM $2 WHERE $3 LIKE '$4\\_%' GROUP BY $3 ORDER BY COUNT(*) DESC, $3;
    " > "$PROOF_DIR/$1-times-stored.txt"

    awk -F'|' '{ events++; if ($2 > 1) repeated++ } END { print events + 0, repeated + 0 }' \
        "$PROOF_DIR/$1-times-stored.txt"
}

# The same for webhooks that are still in the Redis Stream.
count_in_stream() {
    local key
    key=$(redis_command --raw --scan --pattern '*{stripe}:stream' | head -n 1)

    redis_command --raw XREVRANGE "$key" + - COUNT 10000 |
        { grep -oE "\"id\":\"$2_[0-9]+\"" || true; } | sort | uniq -c > "$PROOF_DIR/$1-times-in-stream.txt"

    awk '{ events++; if ($1 > 1) repeated++ } END { print events + 0, repeated + 0 }' \
        "$PROOF_DIR/$1-times-in-stream.txt"
}

# Print how many of a scenario's events were handled, and how many times the
# handler ran for them in total.
events_handled() {
    db_query "SELECT COUNT(DISTINCT event_id) || '/' || COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'experiment' AND event_id LIKE '$1\\_%';"
}

run_stream_consumer() {
    compose exec -T php-fpm php artisan webhook-shield:consume --once >&2
}

# Prints "yes" if Redis still remembers the ID of a webhook.
id_remembered() {
    if [[ -n "$(redis_command --raw --scan --pattern "*{stripe}:idem:$1")" ]]; then
        echo yes
    else
        echo no
    fi
}

cleanup_experiment() {
    export EXPERIMENT_IDEMPOTENCY_TTL=86400
}

# ---------------------------------------------------------
# P1 and P2: Plain Laravel, without and with a unique index
# ---------------------------------------------------------

test_check_then_save() {
    local name="P1-check-then-save"
    local prefix="evt_${RUN_ID}_P1"
    local before events repeated found

    log "P1: Sending $COPIES copies at once to code that checks, then saves. $ROUNDS rounds..."

    read -r before _ < <(count_stored "$name" webhook_events event_id "$prefix")
    send_rounds "$name" "$prefix" /experiments/concurrent-duplicates/check-then-save unsigned
    read -r events repeated < <(count_stored "$name" webhook_events event_id "$prefix")

    if ((repeated > 0)); then found=yes; else found=no; fi

    echo "$repeated of $ROUNDS events were stored more than once." |
        tee "$PROOF_DIR/${name}-summary.txt"

    check "$name" \
        "Some events were stored more than once: $repeated of $ROUNDS" \
        "STORED_BEFORE=0 EVENTS_STORED=$ROUNDS ROUNDS_WITH_ERRORS=0 ANY_STORED_TWICE=yes" \
        "STORED_BEFORE=$before EVENTS_STORED=$events ROUNDS_WITH_ERRORS=$(rounds_with_errors "$name") ANY_STORED_TWICE=$found"
}

test_unique_index() {
    local name="P2-unique-index"
    local prefix="evt_${RUN_ID}_P2"
    local before events repeated

    log "P2: The same, with a unique index on the table..."

    read -r before _ < <(count_stored "$name" unique_webhook_events event_id "$prefix")
    send_rounds "$name" "$prefix" /experiments/concurrent-duplicates/unique-index unsigned
    read -r events repeated < <(count_stored "$name" unique_webhook_events event_id "$prefix")

    check "$name" \
        "Every event was stored once" \
        "STORED_BEFORE=0 ONE_ACCEPTED=$ROUNDS EVENTS_STORED=$ROUNDS STORED_TWICE=0" \
        "STORED_BEFORE=$before ONE_ACCEPTED=$(rounds_with_one_accepted "$name") EVENTS_STORED=$events STORED_TWICE=$repeated"
}

# ---------------------------------------------------------
# W1 and W2: Webhook Shield, with each kind of storage
# ---------------------------------------------------------

test_redis_storage() {
    local name="W1-shield-redis"
    local prefix="evt_${RUN_ID}_W1"
    local before in_stream in_stream_twice events repeated

    log "W1: Sending $COPIES copies at once to Webhook Shield with Redis storage. $ROUNDS rounds..."

    read -r before _ < <(count_stored "$name" webhook_shield_events idempotency_key "$prefix")
    send_rounds "$name" "$prefix" /webhook-shield/ingest/stripe signed
    read -r in_stream in_stream_twice < <(count_in_stream "$name" "$prefix")

    run_stream_consumer
    wait_for_value "$ROUNDS/$ROUNDS" 30 events_handled "$prefix" > /dev/null
    sleep "$QUIET_SECONDS"
    read -r events repeated < <(count_stored "$name" webhook_shield_events idempotency_key "$prefix")

    check "$name" \
        "Every webhook was stored once and handled once" \
        "STORED_BEFORE=0 ONE_ACCEPTED=$ROUNDS IN_REDIS=$ROUNDS IN_REDIS_TWICE=0 IN_DATABASE=$ROUNDS IN_DATABASE_TWICE=0 EVENTS_HANDLED/TIMES_HANDLED=$ROUNDS/$ROUNDS" \
        "STORED_BEFORE=$before ONE_ACCEPTED=$(rounds_with_one_accepted "$name") IN_REDIS=$in_stream IN_REDIS_TWICE=$in_stream_twice IN_DATABASE=$events IN_DATABASE_TWICE=$repeated EVENTS_HANDLED/TIMES_HANDLED=$(events_handled "$prefix")"
}

test_database_storage() {
    local name="W2-shield-database"
    local prefix="evt_${RUN_ID}_W2"
    local before events repeated

    log "W2: The same with database storage, and Redis stopped..."

    read -r before _ < <(count_stored "$name" webhook_shield_events idempotency_key "$prefix")
    send_rounds "$name" "$prefix" /webhook-shield/ingest/stripe signed

    wait_for_value "$ROUNDS/$ROUNDS" 30 events_handled "$prefix" > /dev/null
    sleep "$QUIET_SECONDS"
    read -r events repeated < <(count_stored "$name" webhook_shield_events idempotency_key "$prefix")

    check "$name" \
        "Every webhook was stored once and handled once" \
        "STORED_BEFORE=0 ONE_ACCEPTED=$ROUNDS IN_DATABASE=$ROUNDS IN_DATABASE_TWICE=0 EVENTS_HANDLED/TIMES_HANDLED=$ROUNDS/$ROUNDS REDIS=stopped" \
        "STORED_BEFORE=$before ONE_ACCEPTED=$(rounds_with_one_accepted "$name") IN_DATABASE=$events IN_DATABASE_TWICE=$repeated EVENTS_HANDLED/TIMES_HANDLED=$(events_handled "$prefix") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# L1 and L2: A repeat that arrives late
# ---------------------------------------------------------

test_late_repeat_redis() {
    local name="L1-late-repeat-redis"
    local event="evt_${RUN_ID}_L1"
    local before first handled_first remembered again in_redis

    log "L1: Sending a webhook, with Redis told to remember its ID for ${SHORT_MEMORY_SECONDS} seconds..."

    before=$(events_in_database "$event")
    first=$(send_webhook "${name}-first" "$event")
    run_stream_consumer
    handled_first=$(wait_for_value 1 20 times_handled "$event")
    remembered=$(wait_for_value no 15 id_remembered "$event")

    log "Sending it again, after Redis has forgotten it..."

    again=$(send_webhook "${name}-again" "$event")
    in_redis=$(events_in_redis "$event")
    run_stream_consumer
    sleep "$QUIET_SECONDS"

    check "$name" \
        "Redis accepted the late repeat, but the database kept only the original and it was handled once" \
        "FIRST=202 AGAIN=202 STORED_BEFORE=0 HANDLED_BEFORE_REPEAT=1 REMEMBERED=no IN_REDIS=2 IN_DATABASE=1 JOBS_WAITING=0 HANDLED=1" \
        "FIRST=$first AGAIN=$again STORED_BEFORE=$before HANDLED_BEFORE_REPEAT=$handled_first REMEMBERED=$remembered IN_REDIS=$in_redis IN_DATABASE=$(events_in_database "$event") JOBS_WAITING=$(jobs_in_redis "$(webhook_shield_id "${name}-again")") HANDLED=$(times_handled "$event")"
}

test_late_repeat_database() {
    local name="L2-late-repeat-database"
    local event="evt_${RUN_ID}_L2"
    local before first handled_first again

    log "L2: Sending a webhook with database storage, and Redis stopped..."

    before=$(events_in_database "$event")
    first=$(send_webhook "${name}-first" "$event")
    handled_first=$(wait_for_value 1 20 times_handled "$event")

    log "Making it look three days old, then sending it again..."

    db_query "
        UPDATE webhook_shield_events
        SET created_at = created_at - INTERVAL '3 days',
            received_at = received_at - INTERVAL '3 days',
            dispatched_at = dispatched_at - INTERVAL '3 days',
            processed_at = processed_at - INTERVAL '3 days'
        WHERE idempotency_key = '$event';
    "
    again=$(send_webhook "${name}-again" "$event")
    sleep "$QUIET_SECONDS"

    check "$name" \
        "The database still recognised the repeat after three days" \
        "FIRST=202 AGAIN=200 STORED_BEFORE=0 HANDLED_BEFORE_REPEAT=1 IN_DATABASE=1 HANDLED=1 REDIS=stopped" \
        "FIRST=$first AGAIN=$again STORED_BEFORE=$before HANDLED_BEFORE_REPEAT=$handled_first IN_DATABASE=$(events_in_database "$event") HANDLED=$(times_handled "$event") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# Run
# ---------------------------------------------------------

main() {
    echo "Targets:  ${BASE_URL}/experiments/concurrent-duplicates"
    echo "          ${BASE_URL}/webhook-shield/ingest/stripe"
    echo "Evidence: $PROOF_DIR"
    echo

    enable_cleanup
    start_environment
    compose exec -T php-fpm php artisan migrate --force

    test_check_then_save
    test_unique_index
    test_redis_storage

    configure_app EXPERIMENT_IDEMPOTENCY_TTL="$SHORT_MEMORY_SECONDS"
    test_late_repeat_redis

    use_database_without_redis
    test_database_storage
    test_late_repeat_database

    finish 6 || return 1

    echo
    echo "ALL SIX CHECKS PASSED."
    echo "Conclusion: checking and then saving lets some copies through. Doing both in one step does not."
}

main "$@"
