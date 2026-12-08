#!/usr/bin/env bash
set -e

SOURCE=${1:-stripe}
SCENARIO=${2:-spike}
TOPOLOGY=${3:-worker} # worker | scheduler | db-only

# Safely load .env variables if .env exists
if [ -f .env ]; then
  while IFS='=' read -r key value; do
    # Skip empty lines, comments, and Bash readonly variables (like UID/EUID)
    [[ -z "$key" || "$key" =~ ^[[:space:]]*# || "$key" == "UID" || "$key" == "EUID" ]] && continue
    # Strip surrounding single or double quotes and trailing carriage returns
    value="${value%$'\r'}"
    value="${value%\"}"
    value="${value#\"}"
    value="${value%\'}"
    value="${value#\'}"
    export "$key=$value"
  done < .env
fi

# Isolate server containers (cores 0,1) from k6 load generator (cores 2+ if available)
HOST_CORES=$(nproc 2>/dev/null || echo 2)
export BENCHMARK_CPUSET="${BENCHMARK_CPUSET:-0,1}"

if command -v taskset >/dev/null 2>&1 && [ "$HOST_CORES" -ge 4 ]; then
  K6_CPUSET="${K6_CPUSET:-2-$((HOST_CORES - 1))}"
  K6_CMD=(taskset -c "$K6_CPUSET" k6)
elif command -v taskset >/dev/null 2>&1 && [ "$HOST_CORES" -eq 3 ]; then
  K6_CPUSET="${K6_CPUSET:-2}"
  K6_CMD=(taskset -c "$K6_CPUSET" k6)
else
  K6_CPUSET="unpinned (host has ${HOST_CORES} cores)"
  K6_CMD=(k6)
fi

# Configure topology-specific drivers, compose profiles, and drain timeouts
case "$TOPOLOGY" in
  worker)
    PROFILE_ARGS="--profile stream-worker"
    export BENCHMARK_QUEUE_CONNECTION="redis"
    export WEBHOOK_SHIELD_BUFFER_DRIVER="redis"
    export WEBHOOK_SHIELD_BUFFER_CONSUMER="daemon"
    DRAIN_TIMEOUT=800
    RESTART_SERVICES="worker stream-consumer scheduler"
    ;;
  scheduler)
    PROFILE_ARGS=""
    export BENCHMARK_QUEUE_CONNECTION="redis"
    export WEBHOOK_SHIELD_BUFFER_DRIVER="redis"
    export WEBHOOK_SHIELD_BUFFER_CONSUMER="queue"
    DRAIN_TIMEOUT=360
    RESTART_SERVICES="worker scheduler"
    ;;
  hybrid)
    PROFILE_ARGS=""
    export BENCHMARK_QUEUE_CONNECTION="redis"
    export WEBHOOK_SHIELD_BUFFER_DRIVER="database"
    export WEBHOOK_SHIELD_BUFFER_CONSUMER="queue"
    DRAIN_TIMEOUT=360
    RESTART_SERVICES="worker scheduler"
    ;;
  db-only)
    PROFILE_ARGS=""
    export BENCHMARK_QUEUE_CONNECTION="database"
    export WEBHOOK_SHIELD_BUFFER_DRIVER="database"
    export WEBHOOK_SHIELD_BUFFER_CONSUMER="queue"
    DRAIN_TIMEOUT=480
    RESTART_SERVICES="worker scheduler"
    ;;
  *)
    echo "❌ Unknown topology: '$TOPOLOGY' (expected: worker | scheduler | hybrid | db-only)"
    exit 1
    ;;
esac

COMPOSE="docker compose -f compose.dev.yaml -f compose.benchmark.yaml $PROFILE_ARGS"

# Resolve URLs, secrets, and DB credentials from .env with safe fallbacks
BASE_URL="http://127.0.0.1:${NGINX_PORT:-80}"
STRIPE_SECRET="${STRIPE_WEBHOOK_SECRET:-whsec_test_secret}"
GITHUB_SECRET="${GITHUB_WEBHOOK_SECRET:-gh_test_secret}"
SHOPIFY_SECRET="${SHOPIFY_WEBHOOK_SECRET:-shpss_test_secret}"
DB_USER="${DB_USERNAME:-laravel}"
DB_NAME="${DB_DATABASE:-app}"

reset_env() {
  echo "🔄 Resetting 2vCPU / 4GB benchmark environment [topology=$TOPOLOGY | server_cores=$BENCHMARK_CPUSET | k6_cores=$K6_CPUSET]..."
  docker compose -f compose.dev.yaml -f compose.benchmark.yaml --profile stream-worker down -v --remove-orphans >/dev/null 2>&1
  $COMPOSE up -d --wait
  $COMPOSE exec -T php-fpm php artisan migrate --force >/dev/null
  $COMPOSE exec -T php-fpm php artisan optimize >/dev/null
  $COMPOSE restart $RESTART_SERVICES >/dev/null
}

run_k6() {
  local mode=$1
  "${K6_CMD[@]}" run \
    -e BASE_URL="$BASE_URL" \
    -e STRIPE_SECRET="$STRIPE_SECRET" \
    -e GITHUB_SECRET="$GITHUB_SECRET" \
    -e SHOPIFY_SECRET="$SHOPIFY_SECRET" \
    -e MODE="$mode" \
    -e SOURCE="$SOURCE" \
    -e SCENARIO="$SCENARIO" \
    benchmarks/webhook-stress.js 2> >(grep -v "Request Failed" >&2)
}

echo "=================================================="
echo "1/2 RUNNING BASELINE (No Shield) | $SOURCE | $SCENARIO | $TOPOLOGY"
echo "    Target: $BASE_URL | Server Cores: $BENCHMARK_CPUSET | k6 Cores: $K6_CPUSET"
echo "=================================================="
reset_env
run_k6 "baseline"

BASELINE_PROCESSED=$($COMPOSE exec -T postgres psql -U "$DB_USER" -d "$DB_NAME" -tAc "SELECT COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'baseline';" | tr -d '[:space:]')

echo ""
echo "=================================================="
echo "2/2 RUNNING WEBHOOK SHIELD | $SOURCE | $SCENARIO | $TOPOLOGY"
echo "    Target: $BASE_URL | Server Cores: $BENCHMARK_CPUSET | k6 Cores: $K6_CPUSET"
echo "=================================================="
reset_env
run_k6 "shield"

echo "⏳ Waiting for queue workers to finish draining (timeout: ${DRAIN_TIMEOUT}s)..."
SECONDS=0
while true; do
  INGESTED=$($COMPOSE exec -T postgres psql -U "$DB_USER" -d "$DB_NAME" -tAc "SELECT COUNT(*) FROM webhook_shield_events;" | tr -d '[:space:]')
  PROCESSED=$($COMPOSE exec -T postgres psql -U "$DB_USER" -d "$DB_NAME" -tAc "SELECT COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'shield';" | tr -d '[:space:]')

  if [ "$INGESTED" -gt 0 ] && [ "$PROCESSED" -ge "$INGESTED" ] || [ "$SECONDS" -gt "$DRAIN_TIMEOUT" ]; then
    break
  fi
  echo "   Drained $PROCESSED / $INGESTED events (${SECONDS}s elapsed)..."
  sleep 0.5
done

SHIELD_INGESTED=$($COMPOSE exec -T postgres psql -U "$DB_USER" -d "$DB_NAME" -tAc "SELECT COUNT(*) FROM webhook_shield_events;" | tr -d '[:space:]')
OUTBOX_PENDING=$($COMPOSE exec -T postgres psql -U "$DB_USER" -d "$DB_NAME" -tAc "SELECT COUNT(*) FROM webhook_shield_events WHERE dispatched_at IS NULL;" | tr -d '[:space:]')
SHIELD_PROCESSED=$($COMPOSE exec -T postgres psql -U "$DB_USER" -d "$DB_NAME" -tAc "SELECT COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'shield';" | tr -d '[:space:]')

echo ""
echo "================= FINAL SUMMARY ($TOPOLOGY) =================="
echo "Baseline Processed (DB logs)       : ${BASELINE_PROCESSED:-0}"
echo "Shield Ingested (DB webhook_events): ${SHIELD_INGESTED:-0}"
echo "Shield Stuck Outbox Rows           : ${OUTBOX_PENDING:-0}"
echo "Shield Worker Processed            : ${SHIELD_PROCESSED:-0}"
echo "=============================================================="
