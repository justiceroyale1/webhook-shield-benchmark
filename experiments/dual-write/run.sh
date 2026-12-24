#!/usr/bin/env bash

set -Eeuo pipefail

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
ENDPOINT="${BASE_URL}/experiments/dual-write"

DB_USER="${DB_USERNAME:-laravel}"
DB_NAME="${DB_DATABASE:-app}"

PROOF_QUEUE="dual-write-proof"
PROOF_TIMEOUT=20

PROOF_DIR="${PROOF_DIR:-evidence/dual-write/$(date +%Y%m%d-%H%M%S)}"

mkdir -p "$PROOF_DIR"

PASS_COUNT=0
FAIL_COUNT=0

STREAM_CONSUMER_WAS_RUNNING=false
REDIS_OUTAGE_ACTIVE=false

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

# ---------------------------------------------------------
# Redis helpers
# ---------------------------------------------------------

redis_command() {
    compose exec -T redis redis-cli "$@"
}

wait_for_redis() {
    local attempt

    for ((attempt = 1; attempt <= 30; attempt++)); do
        if redis_command PING 2>/dev/null | grep -q PONG; then
            return 0
        fi

        sleep 1
    done

    log "Redis failed to become ready."
    return 1
}

ensure_redis_available() {
    log "Ensuring Redis is running and healthy..."

    compose up -d --wait redis
    wait_for_redis
}

reset_redis() {
    ensure_redis_available
    REDIS_OUTAGE_ACTIVE=false
}

queue_depth() {
    local key

    key=$(
        redis_command --raw --scan \
            --pattern '*queues:dual-write-proof' |
            grep -E 'queues:dual-write-proof$' |
            head -n 1 || true
    )

    if [[ -z "$key" ]]; then
        echo 0
    else
        redis_command --raw LLEN "$key" | tr -d '[:space:]'
    fi
}

clear_proof_queue() {
    local keys

    keys=$(redis_command --raw --scan \
        --pattern '*dual-write-proof*' || true)

    if [[ -n "$keys" ]]; then
        while IFS= read -r key; do
            [[ -n "$key" ]] && redis_command DEL "$key" >/dev/null
        done <<< "$keys"
    fi
}

redis_ack() {
    local event_id="$1"

    compose exec -T php-fpm php artisan tinker \
        --execute="echo Illuminate\Support\Facades\Redis::get('dual-write-proof:${event_id}:observed') ?? 'null';" \
        2>/dev/null | tail -n 1 | tr -d '\r'
}

wait_for_ack() {
    local event_id="$1"
    local attempt
    local acknowledgement="null"

    log "Waiting for worker acknowledgement..."

    for ((attempt = 1; attempt <= PROOF_TIMEOUT * 2; attempt++)); do
        acknowledgement=$(redis_ack "$event_id")

        if [[ -n "$acknowledgement" && "$acknowledgement" != "null" ]]; then
            echo "$acknowledgement"
            return 0
        fi

        sleep 0.5
    done

    echo "$acknowledgement"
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

event_exists() {
    local event_id="$1"

    db_query "
        SELECT COUNT(*)
        FROM webhook_events
        WHERE event_id = '${event_id}';
    "
}

# ---------------------------------------------------------
# HTTP helpers
# ---------------------------------------------------------

send_request() {
    local name="$1"
    local endpoint="$2"
    local event_id="$3"
    local after_commit="$4"

    local response_file="$PROOF_DIR/${name}-response.json"
    local status

    if status=$(curl \
        --silent \
        --show-error \
        --max-time 45 \
        --output "$response_file" \
        --write-out '%{http_code}' \
        -X POST "$ENDPOINT/$endpoint" \
        -H 'Content-Type: application/json' \
        -H 'Accept: application/json' \
        -d "{
            \"event_id\": \"$event_id\",
            \"after_commit\": $after_commit
        }"); then
        :
    else
        status="000"
    fi

    echo "$status" > "$PROOF_DIR/${name}-http-status.txt"

    echo "$status"
}

# ---------------------------------------------------------
# Stream consumer lifecycle
# ---------------------------------------------------------

stream_consumer_is_running() {
    local container

    container=$(compose ps --status running -q stream-consumer)

    [[ -n "$container" ]]
}

stop_stream_consumer() {
    if stream_consumer_is_running; then
        log "Stopping stream consumer..."
        compose stop stream-consumer
    else
        log "Stream consumer is already stopped."
    fi
}

restore_stream_consumer() {
    local restoration_failed=false

    if [[ "$REDIS_OUTAGE_ACTIVE" == true ]] ||
       [[ "$STREAM_CONSUMER_WAS_RUNNING" == true ]]; then

        if ensure_redis_available; then
            REDIS_OUTAGE_ACTIVE=false
        else
            log "WARNING: Redis could not be restored."
            restoration_failed=true
        fi
    fi

    if [[ "$STREAM_CONSUMER_WAS_RUNNING" == true ]]; then
        if [[ "$restoration_failed" == false ]]; then
            log "Restoring stream consumer..."

            if ! compose start stream-consumer; then
                log "WARNING: Could not restart stream consumer."
                restoration_failed=true
            fi
        else
            log "Stream consumer remains stopped because Redis is unavailable."
        fi
    else
        log "Stream consumer was not running initially; leaving it stopped."
    fi

    [[ "$restoration_failed" == false ]]
}

cleanup() {
    local exit_code=$?

    trap - EXIT INT TERM

    log "Running experiment cleanup..."

    if ! restore_stream_consumer; then
        if [[ "$exit_code" -eq 0 ]]; then
            exit_code=1
        fi
    fi

    log "Cleanup completed with exit code $exit_code."

    exit "$exit_code"
}

# ---------------------------------------------------------
# Infrastructure
# ---------------------------------------------------------

start_environment() {
    log "Starting benchmark infrastructure..."

    # The stream consumer must not interfere with the
    # queue-worker experiments or deliberate Redis outages.
    stop_stream_consumer

    compose up -d --wait \
        web php-fpm postgres redis worker

    wait_for_redis

    log "Restarting PHP-FPM and the queue worker..."

    compose restart php-fpm worker
    compose up -d --wait web php-fpm worker

    sleep 2

    clear_proof_queue

    log "Infrastructure ready."
}

# ---------------------------------------------------------
# Experiment A: Database succeeds, dispatch fails
# ---------------------------------------------------------

run_dispatch_failure() {
    local name="$1"
    local after_commit="$2"

    local event_id="dw_${name}_$(date +%s)_${RANDOM}"

    local status
    local db_count
    local depth

    log "Running $name (after_commit=$after_commit)..."

    clear_proof_queue

    # Record the outage before stopping Redis so cleanup
    # can recover even if the next command fails.
    REDIS_OUTAGE_ACTIVE=true

    log "Stopping Redis for the HTTP request..."
    compose stop redis

    status=$(send_request \
        "$name" \
        "dispatch-failure" \
        "$event_id" \
        "$after_commit")

    # Redis must be healthy before inspecting evidence.
    reset_redis

    db_count=$(event_exists "$event_id")
    depth=$(queue_depth)

    {
        echo "HTTP status: $status"
        echo "Database records: $db_count"
        echo "Queue depth: $depth"
    } > "$PROOF_DIR/${name}-observations.txt"

    # Redis connection failure should produce HTTP 500.
    if [[ "$db_count" == "1" ]] &&
       [[ "$depth" == "0" ]] &&
       [[ "$status" == "500" ]]; then

        record_result "$name" PASS \
            "Database record persisted; queue dispatch failed with HTTP 500."

    else
        record_result "$name" FAIL \
            "Expected HTTP=500 DB=1 QUEUE=0; got HTTP=$status DB=$db_count QUEUE=$depth"
    fi
}

# ---------------------------------------------------------
# Experiment B: Worker executes before database rollback
# ---------------------------------------------------------

run_rollback() {
    local name="$1"
    local after_commit="$2"

    local event_id="dw_${name}_$(date +%s)_${RANDOM}"

    local status
    local db_count
    local depth
    local acknowledgement

    log "Running $name (after_commit=$after_commit)..."

    reset_redis
    clear_proof_queue

    # An earlier Redis outage can make the worker quit, so start it fresh.
    compose restart worker
    sleep 2

    status=$(send_request \
        "$name" \
        "rollback" \
        "$event_id" \
        "$after_commit")

    db_count=$(event_exists "$event_id")
    depth=$(queue_depth)

    if [[ "$after_commit" == "false" ]]; then
        # The job is dispatched before the transaction rolls back.
        # Wait for the worker to record its missing-event observation.
        acknowledgement=$(wait_for_ack "$event_id")
    else
        # afterCommit prevents the job from being dispatched
        # when the transaction rolls back.
        acknowledgement=$(redis_ack "$event_id")
    fi

    {
        echo "HTTP status: $status"
        echo "Database records: $db_count"
        echo "Queue depth: $depth"
        echo "Worker acknowledgement: $acknowledgement"
    } > "$PROOF_DIR/${name}-observations.txt"

    if [[ "$after_commit" == "false" ]]; then

        if [[ "$db_count" == "0" ]] &&
           [[ "$acknowledgement" == "missing" ]] &&
           [[ "$status" == "200" ]]; then

            record_result "$name" PASS \
                "Worker executed before rollback and could not find the event."

        else
            record_result "$name" FAIL \
                "Expected HTTP=200 DB=0 ACK=missing; got HTTP=$status DB=$db_count ACK=$acknowledgement"
        fi

    else

        if [[ "$db_count" == "0" ]] &&
           [[ "$acknowledgement" == "null" ]] &&
           [[ "$depth" == "0" ]] &&
           [[ "$status" == "200" ]]; then

            record_result "$name" PASS \
                "Rollback discarded the after-commit job."

        else
            record_result "$name" FAIL \
                "Expected HTTP=200 DB=0 ACK=null QUEUE=0; got HTTP=$status DB=$db_count ACK=$acknowledgement QUEUE=$depth"
        fi

    fi
}

# ---------------------------------------------------------
# Experiment matrix
# ---------------------------------------------------------

print_experiment_matrix() {
    echo
    echo "================================================================================"
    echo " LARAVEL DUAL-WRITE EXPERIMENT MATRIX"
    echo "================================================================================"

    printf "%-5s %-25s %-24s %-25s\n" \
        "ID" "SCENARIO" "TRANSACTION" "EXPECTED OUTCOME"

    echo "--------------------------------------------------------------------------------"

    printf "%-5s %-25s %-24s %-25s\n" \
        "A1" \
        "Dispatch failure" \
        "Commit, then dispatch" \
        "DB persists, job lost"

    printf "%-5s %-25s %-24s %-25s\n" \
        "B1" \
        "Early worker execution" \
        "Dispatch, then rollback" \
        "Worker cannot find event"

    printf "%-5s %-25s %-24s %-25s\n" \
        "A2" \
        "Deferred dispatch failure" \
        "Commit, then dispatch" \
        "DB persists, job lost"

    printf "%-5s %-25s %-24s %-25s\n" \
        "B2" \
        "Deferred dispatch" \
        "Defer, then rollback" \
        "Job discarded"

    echo "--------------------------------------------------------------------------------"
    echo " A = Database/queue dual-write failure"
    echo " B = Worker executes before database commit"
    echo
    echo " PHASE 1: WITHOUT afterCommit()  -> A1, B1"
    echo " PHASE 2: WITH afterCommit()     -> A2, B2"
    echo "================================================================================"
    echo
}

# ---------------------------------------------------------
# Execute experiment matrix
# ---------------------------------------------------------

main() {
    : > "$PROOF_DIR/results.txt"

    print_experiment_matrix

    echo "Target:   $ENDPOINT"
    echo "Queue:    $PROOF_QUEUE"
    echo "Evidence: $PROOF_DIR"
    echo

    if stream_consumer_is_running; then
        STREAM_CONSUMER_WAS_RUNNING=true
        log "Stream consumer is initially running."
    else
        log "Stream consumer is initially stopped."
    fi

    # Cleanup runs on normal exit, errors, and handled signals.
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    start_environment

    log "PHASE 1: WITHOUT afterCommit()"

    run_dispatch_failure "A1-no-after-commit" false
    run_rollback "B1-no-after-commit" false

    echo
    log "PHASE 2: WITH afterCommit()"

    run_dispatch_failure "A2-with-after-commit" true
    run_rollback "B2-with-after-commit" true

    # -----------------------------------------------------
    # Final verdict
    # -----------------------------------------------------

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

    if [[ "$FAIL_COUNT" -gt 0 ]] || [[ "$PASS_COUNT" -ne 4 ]]; then
        return 1
    fi

    echo
    echo "ALL FOUR EXPERIMENTS PASSED."
    echo "Conclusion: afterCommit() addresses B, but does not address A."
}

main "$@"
