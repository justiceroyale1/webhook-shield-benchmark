#!/usr/bin/env bash

EXPERIMENT="dual-write"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

ENDPOINT="${BASE_URL}/experiments/dual-write"
PROOF_QUEUE="dual-write-proof"
PROOF_TIMEOUT=20

# ---------------------------------------------------------
# Helpers
# ---------------------------------------------------------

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

event_exists() {
    local event_id="$1"

    db_query "
        SELECT COUNT(*)
        FROM webhook_events
        WHERE event_id = '${event_id}';
    "
}

send_request() {
    local name="$1"
    local endpoint="$2"
    local event_id="$3"
    local after_commit="$4"

    post_json "$name" "/experiments/dual-write/$endpoint" "{
        \"event_id\": \"$event_id\",
        \"after_commit\": $after_commit
    }"
}

# ---------------------------------------------------------
# Experiment A: Database succeeds, dispatch fails
# ---------------------------------------------------------

run_dispatch_failure() {
    local name="$1"
    local after_commit="$2"

    local event_id="dw_${name}_$(date +%s)_${RANDOM}"

    local status
    local db_before
    local db_count
    local depth

    log "Running $name (after_commit=$after_commit)..."

    clear_proof_queue

    log "Stopping Redis for the HTTP request..."
    compose stop redis

    db_before=$(event_exists "$event_id")
    status=$(send_request \
        "$name" \
        "dispatch-failure" \
        "$event_id" \
        "$after_commit")

    # Redis must be healthy before inspecting evidence.
    ensure_redis_available

    db_count=$(event_exists "$event_id")
    depth=$(queue_depth "$PROOF_QUEUE")

    {
        echo "HTTP status: $status"
        echo "Database records before: $db_before"
        echo "Database records after: $db_count"
        echo "Queue depth: $depth"
    } > "$PROOF_DIR/${name}-observations.txt"

    # Redis connection failure should produce HTTP 500.
    if [[ "$db_before" == "0" ]] &&
       [[ "$db_count" == "1" ]] &&
       [[ "$depth" == "0" ]] &&
       [[ "$status" == "500" ]]; then

        record_result "$name" PASS \
            "Database record persisted; queue dispatch failed with HTTP 500."

    else
        record_result "$name" FAIL \
            "Expected HTTP=500 DB_BEFORE=0 DB=1 QUEUE=0; got HTTP=$status DB_BEFORE=$db_before DB=$db_count QUEUE=$depth"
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
    local db_before
    local db_count
    local depth
    local acknowledgement

    log "Running $name (after_commit=$after_commit)..."

    ensure_redis_available
    clear_proof_queue

    # An earlier Redis outage can make the worker quit, so start it fresh.
    compose restart worker
    sleep 2

    db_before=$(event_exists "$event_id")
    status=$(send_request \
        "$name" \
        "rollback" \
        "$event_id" \
        "$after_commit")

    db_count=$(event_exists "$event_id")
    depth=$(queue_depth "$PROOF_QUEUE")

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
        echo "Database records before: $db_before"
        echo "Database records after: $db_count"
        echo "Queue depth: $depth"
        echo "Worker acknowledgement: $acknowledgement"
    } > "$PROOF_DIR/${name}-observations.txt"

    if [[ "$after_commit" == "false" ]]; then

        if [[ "$db_before" == "0" ]] &&
           [[ "$db_count" == "0" ]] &&
           [[ "$acknowledgement" == "missing" ]] &&
           [[ "$depth" == "0" ]] &&
           [[ "$status" == "200" ]]; then

            record_result "$name" PASS \
                "Worker executed before rollback and could not find the event."

        else
            record_result "$name" FAIL \
                "Expected HTTP=200 DB_BEFORE=0 DB=0 ACK=missing QUEUE=0; got HTTP=$status DB_BEFORE=$db_before DB=$db_count ACK=$acknowledgement QUEUE=$depth"
        fi

    else

        if [[ "$db_before" == "0" ]] &&
           [[ "$db_count" == "0" ]] &&
           [[ "$acknowledgement" == "null" ]] &&
           [[ "$depth" == "0" ]] &&
           [[ "$status" == "200" ]]; then

            record_result "$name" PASS \
                "Rollback discarded the after-commit job."

        else
            record_result "$name" FAIL \
                "Expected HTTP=200 DB_BEFORE=0 DB=0 ACK=null QUEUE=0; got HTTP=$status DB_BEFORE=$db_before DB=$db_count ACK=$acknowledgement QUEUE=$depth"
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
    print_experiment_matrix

    echo "Target:   $ENDPOINT"
    echo "Queue:    $PROOF_QUEUE"
    echo "Evidence: $PROOF_DIR"
    echo

    enable_cleanup
    start_environment
    clear_proof_queue

    log "PHASE 1: WITHOUT afterCommit()"

    run_dispatch_failure "A1-no-after-commit" false
    run_rollback "B1-no-after-commit" false

    echo
    log "PHASE 2: WITH afterCommit()"

    run_dispatch_failure "A2-with-after-commit" true
    run_rollback "B2-with-after-commit" true

    finish 4 || return 1

    echo
    echo "ALL FOUR EXPERIMENTS PASSED."
    echo "Conclusion: afterCommit() addresses B, but does not address A."
}

main "$@"
