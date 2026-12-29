#!/usr/bin/env bash
#
# Runs the same load test against each way of storing webhooks, then prints one
# table. Used for Part 2 of the article series.
#
#   bash benchmarks/compare-storage.sh                      all four setups
#   bash benchmarks/compare-storage.sh scheduler db-only    only these
#   RUN_ROOT=evidence/load-test/<folder> bash benchmarks/compare-storage.sh hybrid
#                                                           add to an earlier run
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ "$#" -eq 0 ]; then
  set -- scheduler db-only worker hybrid
fi

RUN_ROOT=${RUN_ROOT:-evidence/load-test/$(date +%Y%m%d-%H%M%S)}
FAILED=""

value() {
  sed -n "s/^$2=//p" "$RUN_ROOT/$1-spike/shield.txt"
}

for topology in "$@"; do
  SKIP_BASELINE=1 RUN_DIR="$RUN_ROOT/$topology-spike" \
    bash benchmarks/run.sh stripe spike "$topology" || FAILED="$FAILED $topology"
done

{
  echo "| Setup | Sent | Accepted | Timed out | Over 5 s | Other errors | p50 (ms) | p95 (ms) | Stored | Handled | Finished after (s) |"
  echo "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"
  for topology in scheduler worker hybrid db-only; do
    [ -f "$RUN_ROOT/$topology-spike/shield.txt" ] || continue
    errors=$(($(value "$topology" status_503) + $(value "$topology" other_errors)))
    echo "| $topology | $(value "$topology" sent) | $(value "$topology" accepted) | $(value "$topology" timed_out) | $(value "$topology" over_5s) | $errors | $(value "$topology" p50_ms) | $(value "$topology" p95_ms) | $(value "$topology" stored) | $(value "$topology" handled) | $(value "$topology" seconds_to_finish_after_test) |"
  done
} | tee "$RUN_ROOT/table.md"

echo "Saved in: $RUN_ROOT"

if [ -n "$FAILED" ]; then
  echo "FAILED:$FAILED"
  exit 1
fi
