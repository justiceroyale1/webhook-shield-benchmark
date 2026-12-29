#!/usr/bin/env bash
set -e

SOURCE=${1:-stripe}
SCENARIO=${2:-spike}
TOPOLOGY=${3:-worker} # worker | scheduler | hybrid | db-only

# Set SKIP_BASELINE=1 to test only Webhook Shield
SKIP_BASELINE=${SKIP_BASELINE:-}

# Each run saves its settings and figures here
RUN_DIR=${RUN_DIR:-evidence/load-test/$(date +%Y%m%d-%H%M%S)/$TOPOLOGY-$SCENARIO}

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

# Redis saves every webhook to disk within a second, as recommended for storing webhooks
export BENCHMARK_REDIS_APPENDONLY="yes"
export BENCHMARK_CACHE_STORE="redis"
PROFILE_ARGS=""

# Configure topology-specific drivers, compose profiles, and drain timeouts
case "$TOPOLOGY" in
  worker)
    # Laravel's scheduler runs the consumer, so its container gets the CPU share
    # and memory that the separate stream-consumer container would have had
    export SCHEDULER_MEMORY="${SCHEDULER_MEMORY:-256M}"
    export SCHEDULER_CPU_SHARES="${SCHEDULER_CPU_SHARES:-768}"
    export BENCHMARK_QUEUE_CONNECTION="redis"
    export WEBHOOK_SHIELD_BUFFER_DRIVER="redis"
    export WEBHOOK_SHIELD_BUFFER_CONSUMER="daemon"
    DRAIN_TIMEOUT=800
    RESTART_SERVICES="worker scheduler"
    ;;
  scheduler)
    export BENCHMARK_QUEUE_CONNECTION="redis"
    export WEBHOOK_SHIELD_BUFFER_DRIVER="redis"
    export WEBHOOK_SHIELD_BUFFER_CONSUMER="queue"
    DRAIN_TIMEOUT=360
    RESTART_SERVICES="worker scheduler"
    ;;
  hybrid)
    export BENCHMARK_QUEUE_CONNECTION="redis"
    export WEBHOOK_SHIELD_BUFFER_DRIVER="database"
    export WEBHOOK_SHIELD_BUFFER_CONSUMER="queue"
    DRAIN_TIMEOUT=360
    RESTART_SERVICES="worker scheduler"
    ;;
  db-only)
    export BENCHMARK_QUEUE_CONNECTION="database"
    export BENCHMARK_CACHE_STORE="database"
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

  # An app that keeps everything in the database has no Redis
  if [ "$TOPOLOGY" = "db-only" ]; then
    $COMPOSE stop redis >/dev/null
  fi

  # The scheduler starts the consumer at the next full minute
  if [ "$TOPOLOGY" = "worker" ]; then
    echo "⏳ Waiting for the scheduler to start the consumer (up to 90s)..."
    for ((i = 0; i < 90; i++)); do
      consumer_is_running && return 0
      sleep 1
    done
    echo "❌ The consumer didn't start"
    exit 1
  fi
}

consumer_is_running() {
  $COMPOSE exec -T scheduler sh -c 'cat /proc/[0-9]*/cmdline 2>/dev/null | tr "\0" " "' | grep -q -- "webhook-shield:consume --max-time"
}

db_count() {
  $COMPOSE exec -T postgres psql -U "$DB_USER" -d "$DB_NAME" -tAc "$1" | tr -d '[:space:]'
}

# Records the settings that the running app really uses
save_settings() {
  {
    echo "topology=$TOPOLOGY source=$SOURCE scenario=$SCENARIO"
    echo "server_cores=$BENCHMARK_CPUSET k6_cores=$K6_CPUSET"
    echo "webhook_shield=$($COMPOSE exec -T php-fpm php -r 'require "vendor/autoload.php"; echo Composer\InstalledVersions::getPrettyVersion("justiceroyale1/laravel-webhook-shield");')"
    $COMPOSE exec -T php-fpm php -r '
      require "vendor/autoload.php";
      $app = require "bootstrap/app.php";
      $app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
      echo "laravel=", $app->version(), " php=", PHP_VERSION, "\n";
      foreach (["cache.default", "queue.default", "webhook-shield.queue.connection", "webhook-shield.strict_json_validation", "webhook-shield.buffer.driver", "webhook-shield.buffer.consumer", "webhook-shield.buffer.schedule_fallback", "webhook-shield.buffer.drain_batch_size", "webhook-shield.buffer.drain_max_batches"] as $key) {
          echo $key, "=", var_export(config($key), true), "\n";
      }'
    if [ "$TOPOLOGY" = "db-only" ]; then
      echo "redis=stopped"
    else
      echo "redis_appendonly=$($COMPOSE exec -T redis redis-cli CONFIG GET appendonly | tail -n 1 | tr -d '[:space:]')"
    fi
  } | tee "$RUN_DIR/settings.txt"
}

run_k6() {
  local mode=$1
  mkdir -p "$RUN_DIR"
  "${K6_CMD[@]}" run \
    -e BASE_URL="$BASE_URL" \
    -e STRIPE_SECRET="$STRIPE_SECRET" \
    -e GITHUB_SECRET="$GITHUB_SECRET" \
    -e SHOPIFY_SECRET="$SHOPIFY_SECRET" \
    -e MODE="$mode" \
    -e SOURCE="$SOURCE" \
    -e SCENARIO="$SCENARIO" \
    -e SUMMARY_FILE="$RUN_DIR/$mode.txt" \
    benchmarks/webhook-stress.js 2> >(grep -v "Request Failed" >&2)
}

if [ -z "$SKIP_BASELINE" ]; then
  echo "=================================================="
  echo "1/2 RUNNING BASELINE (No Shield) | $SOURCE | $SCENARIO | $TOPOLOGY"
  echo "    Target: $BASE_URL | Server Cores: $BENCHMARK_CPUSET | k6 Cores: $K6_CPUSET"
  echo "=================================================="
  reset_env
  run_k6 "baseline"

  BASELINE_PROCESSED=$(db_count "SELECT COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'baseline';")
fi

echo ""
echo "=================================================="
echo "2/2 RUNNING WEBHOOK SHIELD | $SOURCE | $SCENARIO | $TOPOLOGY"
echo "    Target: $BASE_URL | Server Cores: $BENCHMARK_CPUSET | k6 Cores: $K6_CPUSET"
echo "=================================================="
reset_env
mkdir -p "$RUN_DIR"
save_settings
run_k6 "shield"

# Errors that nginx caused itself, such as running out of connections, make a run
# unusable: those webhooks never reached the app
$COMPOSE logs --no-color --no-log-prefix web 2>&1 | grep -E '\[(warn|error|crit|alert|emerg)\]' > "$RUN_DIR/nginx-errors.txt" || true
NGINX_REFUSED=$(grep -cE 'worker_connections are not enough|No file descriptors|Too many open files' "$RUN_DIR/nginx-errors.txt" || true)
echo "nginx_out_of_connections=$NGINX_REFUSED" >> "$RUN_DIR/shield.txt"
if [ "$NGINX_REFUSED" -gt 0 ]; then
  echo "❌ Nginx ran out of connections $NGINX_REFUSED times. Don't use this run's figures: see $RUN_DIR/nginx-errors.txt"
  exit 1
fi

ACCEPTED=$(sed -n 's/^accepted=//p' "$RUN_DIR/shield.txt")

echo "⏳ Waiting for queue workers to finish draining (timeout: ${DRAIN_TIMEOUT}s)..."
SECONDS=0
while true; do
  INGESTED=$(db_count "SELECT COUNT(*) FROM webhook_shield_events;")
  PROCESSED=$(db_count "SELECT COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'shield';")

  # Every accepted webhook must have reached the database, not only the ones copied so far.
  # In duplicate_storm, k6 counts only the first copy of each webhook as accepted.
  if { [ "$INGESTED" -gt 0 ] && [ "$INGESTED" -ge "$ACCEPTED" ] && [ "$PROCESSED" -ge "$INGESTED" ]; } || [ "$SECONDS" -gt "$DRAIN_TIMEOUT" ]; then
    break
  fi
  echo "   Drained $PROCESSED / $INGESTED events (${SECONDS}s elapsed)..."
  sleep 2
done
DRAIN_SECONDS=$SECONDS

{
  echo "stored=$(db_count "SELECT COUNT(*) FROM webhook_shield_events;")"
  echo "waiting_to_be_queued=$(db_count "SELECT COUNT(*) FROM webhook_shield_events WHERE dispatched_at IS NULL;")"
  echo "handled=$(db_count "SELECT COUNT(DISTINCT event_id) FROM webhook_benchmark_logs WHERE mode = 'shield';")"
  echo "times_handled=$(db_count "SELECT COUNT(*) FROM webhook_benchmark_logs WHERE mode = 'shield';")"
  echo "seconds_to_finish_after_test=$DRAIN_SECONDS"
} >> "$RUN_DIR/shield.txt"

echo ""
echo "================= FINAL SUMMARY ($TOPOLOGY) =================="
if [ -z "$SKIP_BASELINE" ]; then
  echo "Baseline Processed (DB logs)       : ${BASELINE_PROCESSED:-0}"
fi
cat "$RUN_DIR/shield.txt"
echo "Saved in: $RUN_DIR"
echo "=============================================================="
