#!/usr/bin/env bash
#
# Shared helpers for the experiments. Each experiments/<name>/run.sh sets
# EXPERIMENT, then sources this file.

set -Eeuo pipefail

: "${EXPERIMENT:?Set EXPERIMENT before sourcing common.sh}"

# ---------------------------------------------------------
# Configuration
# ---------------------------------------------------------

SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$SOURCE_DIR"

# Load .env values needed by this script.
if [[ -f .env ]]; then
    while IFS='=' read -r key value; do
        [[ -z "$key" || "$key" =~ ^[[:space:]]*# ]] && continue
        [[ "$key" == "UID" || "$key" == "EUID" ]] && continue

        value="${value%$'\r'}"
        value="${value%\"}"
        value="${value#\"}"
        value="${value%\'}"
        value="${value#\'}"

        export "$key=$value"
    done < .env
fi

COMPOSE_FILES=(
    -f compose.dev.yaml
    -f compose.benchmark.yaml
    -f compose.experiments.yaml
)

COMPOSE=(
    docker compose
    --profile stream-worker
    "${COMPOSE_FILES[@]}"
)

BASE_URL="http://127.0.0.1:${NGINX_PORT:-80}"

DB_USER="${DB_USERNAME:-laravel}"
DB_NAME="${DB_DATABASE:-app}"

STRIPE_SECRET="${STRIPE_WEBHOOK_SECRET:-whsec_test_secret}"

PROOF_DIR="${PROOF_DIR:-evidence/${EXPERIMENT}/$(date +%Y%m%d-%H%M%S)}"

RESPONSE_DIR="$PROOF_DIR"

mkdir -p "$PROOF_DIR"
: > "$PROOF_DIR/results.txt"

# Every experiment starts with Webhook Shield storing webhooks in Redis, with
# the queue and the cache in Redis too, and with the main Redis server.
export WEBHOOK_SHIELD_BUFFER_DRIVER=redis
export WEBHOOK_SHIELD_BUFFER_CONSUMER=daemon
export BENCHMARK_QUEUE_CONNECTION=redis
export EXPERIMENT_CACHE_STORE=redis
export EXPERIMENT_REDIS_HOST=redis
export EXPERIMENT_QUEUE_RETRY_AFTER=90

APP_RECONFIGURED=false

# The Compose service that the Redis helpers talk to.
REDIS_SERVICE=redis

PASS_COUNT=0
FAIL_COUNT=0

# Background services that would process or re-queue webhooks during a run.
BACKGROUND_SERVICES=(stream-consumer scheduler)
SERVICES_TO_RESTORE=()

# ---------------------------------------------------------
# General helpers
# ---------------------------------------------------------

log() {
    # stderr, so callers can capture a function's result from stdout.
    echo "[$(date '+%H:%M:%S')] $*" >&2
}

compose() {
    "${COMPOSE[@]}" "$@"
}

record_result() {
    local name="$1"
    local passed="$2"
    local details="$3"

    {
        echo "Experiment: $name"
        echo "Result: $passed"
        echo "Details: $details"
        echo "----------------------------------------"
    } >> "$PROOF_DIR/results.txt"

    if [[ "$passed" == "PASS" ]]; then
        PASS_COUNT=$((PASS_COUNT + 1))
        echo "  PASS: $name"
    else
        FAIL_COUNT=$((FAIL_COUNT + 1))
        echo "  FAIL: $name"
        echo "        $details"
    fi
}

# Prints the results and returns non-zero unless every check passed.
finish() {
    local expected="$1"

    echo
    echo "================================================================================"
    echo " FINAL RESULTS"
    echo "================================================================================"

    cat "$PROOF_DIR/results.txt"

    echo "--------------------------------------------------------------------------------"
    printf "PASS: %s\n" "$PASS_COUNT"
    printf "FAIL: %s\n" "$FAIL_COUNT"
    echo "Evidence: $PROOF_DIR"
    echo "================================================================================"

    [[ "$FAIL_COUNT" -eq 0 ]] && [[ "$PASS_COUNT" -eq "$expected" ]]
}

# Compares "NAME=value" pairs, saves them as evidence and records the result.
#   check <scenario> <explanation> <expected pairs> <actual pairs>
check() {
    local name="$1"
    local explanation="$2"
    local expected="$3"
    local actual="$4"

    {
        echo "Expected: $expected"
        echo "Actual:   $actual"
    } > "$PROOF_DIR/${name}-observations.txt"

    if [[ "$actual" == "$expected" ]]; then
        record_result "$name" PASS "$explanation ($actual)"
    else
        record_result "$name" FAIL "Expected $expected; got $actual"
    fi
}

# Runs a command until it prints the expected value or the time runs out,
# then prints the last value.
#   wait_for_value <expected value> <seconds> <command> [arguments]
wait_for_value() {
    local expected="$1"
    local deadline=$((SECONDS + $2))
    local value
    shift 2

    while true; do
        value=$("$@")

        if [[ "$value" == "$expected" ]] || ((SECONDS >= deadline)); then
            echo "$value"
            return 0
        fi

        sleep 0.5
    done
}

# ---------------------------------------------------------
# Redis helpers
# ---------------------------------------------------------

redis_command() {
    compose exec -T "$REDIS_SERVICE" redis-cli "$@"
}

wait_for_redis() {
    local attempt

    for ((attempt = 1; attempt <= 30; attempt++)); do
        if [[ "$(redis_command PING 2>/dev/null)" == PONG* ]]; then
            return 0
        fi

        sleep 1
    done

    log "Redis failed to become ready."
    return 1
}

ensure_redis_available() {
    log "Making sure Redis is running..."

    compose up -d redis
    wait_for_redis
}

# Prints the number of jobs waiting in a Laravel queue.
queue_depth() {
    local queue="$1"
    local key

    key=$(
        redis_command --raw --scan --pattern "*queues:${queue}" |
            grep -E "queues:${queue}\$" |
            head -n 1 || true
    )

    if [[ -z "$key" ]]; then
        echo 0
    else
        redis_command --raw LLEN "$key" | tr -d '[:space:]'
    fi
}

# Prints how many jobs waiting in the default Redis queue belong to one event.
# Jobs from other events, such as those left by an earlier experiment, are not
# counted. Give the ID that the job carries: the event ID for the plain Laravel
# jobs, or the ID from webhook_shield_id for Webhook Shield's.
jobs_in_redis() {
    local id="$1"
    local key

    if [[ -z "$id" ]]; then
        echo "unknown-event"
        return 0
    fi

    key=$(
        redis_command --raw --scan --pattern "*queues:default" |
            grep -E "queues:default\$" |
            head -n 1 || true
    )

    if [[ -z "$key" ]]; then
        echo 0
    else
        redis_command --raw LRANGE "$key" 0 -1 | grep -cF "$id" || true
    fi
}

# Prints the ID that Webhook Shield gave a webhook, taken from its saved reply.
webhook_shield_id() {
    sed -n 's/.*"event_id":"\([^"]*\)".*/\1/p' "$PROOF_DIR/$1-response.json"
}

# Prints how many of the latest 200 Stripe webhooks stored in Redis by Webhook
# Shield belong to an event. Give the start of an ID to match several events.
events_in_redis() {
    local event_id="$1"
    local key

    key=$(
        redis_command --raw --scan --pattern '*{stripe}:stream' |
            head -n 1 || true
    )

    if [[ -z "$key" ]]; then
        echo 0
    else
        redis_command --raw XREVRANGE "$key" + - COUNT 200 |
            grep -c "\"id\":\"${event_id}" || true
    fi
}

# ---------------------------------------------------------
# Database helpers
# ---------------------------------------------------------

db_query() {
    compose exec -T postgres \
        psql -X -q -A -t \
        -v ON_ERROR_STOP=1 \
        -U "$DB_USER" \
        -d "$DB_NAME" \
        -c "$1" | tr -d '[:space:]'
}

ensure_postgres_available() {
    local attempt

    log "Making sure PostgreSQL is running..."

    compose up -d postgres

    for ((attempt = 1; attempt <= 30; attempt++)); do
        if [[ "$(db_query 'SELECT 1;' 2>/dev/null)" == 1 ]]; then
            return 0
        fi

        sleep 1
    done

    log "PostgreSQL failed to become ready."
    return 1
}

# ---------------------------------------------------------
# HTTP helpers
# ---------------------------------------------------------

# Sends a JSON body and prints the HTTP status, or 000 if there was no reply.
# The reply and the time it took, in seconds, are saved as evidence.
#   post_json <scenario> <path> <body> [extra curl arguments]
post_json() {
    local name="$1"
    local path="$2"
    local body="$3"
    local result
    shift 3

    result=$(curl \
        --silent \
        --show-error \
        --max-time 45 \
        --output "$RESPONSE_DIR/${name}-response.json" \
        --write-out '%{http_code} %{time_total}' \
        -X POST "${BASE_URL}${path}" \
        -H 'Content-Type: application/json' \
        -H 'Accept: application/json' \
        "$@" \
        -d "$body") || result="000 0"

    echo "${result#* }" > "$RESPONSE_DIR/${name}-seconds.txt"
    echo "${result%% *}" | tee "$RESPONSE_DIR/${name}-http-status.txt"
}

# Sends a webhook to Webhook Shield, signed the way Stripe signs them.
#   send_webhook <scenario> <event id> [seconds of work] [attempts that must fail]
send_webhook() {
    local name="$1"
    local event_id="$2"
    local work_seconds="${3:-0}"
    local fail_attempts="${4:-0}"
    local timestamp body signature

    timestamp=$(date +%s)
    body="{\"id\":\"${event_id}\",\"type\":\"invoice.paid\",\"data\":{\"object\":{\"work_seconds\":${work_seconds},\"fail_attempts\":${fail_attempts}}}}"
    signature=$(
        printf '%s.%s' "$timestamp" "$body" |
            openssl dgst -sha256 -hmac "$STRIPE_SECRET" |
            sed 's/^.*= *//'
    )

    post_json "$name" /webhook-shield/ingest/stripe "$body" \
        -H "Stripe-Signature: t=${timestamp},v1=${signature}"
}

# Sends several webhooks at once and prints how many replies had each status,
# such as "200x19,202x1". Every status is saved in one evidence file.
#   send_together <scenario> <event id>...
send_together() {
    local name="$1"
    local number=0
    local event_id RESPONSE_DIR
    shift

    # The separate replies go in a temporary folder, not in the evidence.
    RESPONSE_DIR=$(mktemp -d)

    for event_id in "$@"; do
        number=$((number + 1))
        send_webhook "$number" "$event_id" > /dev/null &
    done

    wait

    cat "$RESPONSE_DIR"/*-http-status.txt | sort > "$PROOF_DIR/${name}-http-status.txt"
    uniq -c "$PROOF_DIR/${name}-http-status.txt" |
        awk '{ printf "%s%sx%s", separator, $2, $1; separator = "," }'
}

# ---------------------------------------------------------
# Webhook Shield state
# ---------------------------------------------------------

# Prints the number of database rows for an event.
events_in_database() {
    db_query "SELECT COUNT(*) FROM webhook_shield_events WHERE idempotency_key = '$1';"
}

# Prints the number of jobs waiting in the database queue for an event.
jobs_in_database() {
    db_query "
        SELECT COUNT(*)
        FROM jobs
        JOIN webhook_shield_events AS events
            ON jobs.payload LIKE '%' || events.id || '%'
        WHERE events.idempotency_key = '$1';
    "
}

event_status() {
    db_query "SELECT status FROM webhook_shield_events WHERE idempotency_key = '$1';"
}

# Prints how many times the handler finished its work for an event.
times_handled() {
    db_query "SELECT COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'experiment' AND event_id = '$1';"
}

# ---------------------------------------------------------
# Services
# ---------------------------------------------------------

service_is_running() {
    [[ -n "$(compose ps --status running -q "$1")" ]]
}

service_state() {
    if service_is_running "$1"; then echo running; else echo stopped; fi
}

stop_background_services() {
    local service

    for service in "${BACKGROUND_SERVICES[@]}"; do
        if service_is_running "$service"; then
            log "Stopping ${service}..."
            SERVICES_TO_RESTORE+=("$service")
            compose stop "$service"
        fi
    done
}

# Nginx remembers the address of the PHP-FPM container, which can change when
# Compose creates the container again. Reloading makes nginx look it up.
refresh_php_address() {
    compose exec -T web nginx -s reload
}

# Starts the services that an experiment needs, running the current code.
start_environment() {
    log "Starting benchmark infrastructure..."

    stop_background_services

    compose up -d --wait web php-fpm postgres redis worker
    wait_for_redis

    # OPcache runs with validate_timestamps=0 here, so PHP keeps serving
    # the old routes and classes until its processes restart.
    log "Restarting PHP-FPM and the queue worker..."

    compose restart php-fpm worker
    compose up -d --wait web php-fpm worker
    refresh_php_address

    sleep 2

    log "Infrastructure ready."
}

# Restarts the app with different settings, given as NAME=value pairs.
# compose.benchmark.yaml and compose.experiments.yaml read these variables.
configure_app() {
    log "Restarting the app with $*..."

    APP_RECONFIGURED=true
    export "$@"

    compose up -d --wait --no-deps php-fpm worker
    refresh_php_address

    sleep 2
}

# Moves the webhooks, the queue and the cache to PostgreSQL, then stops Redis,
# as in an app that doesn't have it.
use_database_without_redis() {
    configure_app \
        WEBHOOK_SHIELD_BUFFER_DRIVER=database \
        BENCHMARK_QUEUE_CONNECTION=database \
        EXPERIMENT_CACHE_STORE=database

    compose stop redis
}

cleanup() {
    local exit_code=$?

    trap - EXIT INT TERM

    log "Running experiment cleanup..."

    REDIS_SERVICE=redis

    if ! { ensure_postgres_available && ensure_redis_available && compose up -d worker; }; then
        log "WARNING: PostgreSQL, Redis or the worker could not be restored."
        exit_code=1
    fi

    if declare -F cleanup_experiment > /dev/null && ! cleanup_experiment; then
        log "WARNING: The experiment could not undo all its changes."
        exit_code=1
    fi

    if [[ "$APP_RECONFIGURED" == true ]] && ! configure_app \
        WEBHOOK_SHIELD_BUFFER_DRIVER=redis \
        BENCHMARK_QUEUE_CONNECTION=redis \
        EXPERIMENT_CACHE_STORE=redis \
        EXPERIMENT_REDIS_HOST=redis \
        EXPERIMENT_QUEUE_RETRY_AFTER=90; then
        log "WARNING: The app's default settings could not be restored."
        exit_code=1
    fi

    if ((${#SERVICES_TO_RESTORE[@]} > 0)); then
        log "Restoring ${SERVICES_TO_RESTORE[*]}..."

        if ! compose start "${SERVICES_TO_RESTORE[@]}"; then
            log "WARNING: Could not restart ${SERVICES_TO_RESTORE[*]}."
            exit_code=1
        fi
    fi

    log "Cleanup completed with exit code $exit_code."

    exit "$exit_code"
}

# Cleanup runs on normal exit, errors, and handled signals.
enable_cleanup() {
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
}
