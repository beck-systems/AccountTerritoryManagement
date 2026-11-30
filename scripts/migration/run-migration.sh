#!/usr/bin/env bash
# Runs migrate-v1-data.apex against the default org until it reports "Accounts left: 0".
# Prints each pass's MIGRATION report lines and, inside GitHub Actions, writes them to the
# run summary. Exits non-zero if the script fails to compile or throws, or if Accounts are
# still left after the last pass.
#
# Usage: scripts/migration/run-migration.sh [max_passes] [target_org]
set -euo pipefail

MAX_PASSES="${1:-20}"
TARGET_ORG="${2:-}"
SCRIPT="$(dirname "$0")/migrate-v1-data.apex"
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
ORG_FLAG=()
if [ -n "$TARGET_ORG" ]; then
  ORG_FLAG=(--target-org "$TARGET_ORG")
fi

echo "## v1 → v2 data migration" >> "$SUMMARY"
previous_left=""

for pass in $(seq 1 "$MAX_PASSES"); do
  echo "::group::Pass $pass"
  json="$(sf apex run --file "$SCRIPT" "${ORG_FLAG[@]}" --json 2>/dev/null || true)"

  compiled="$(jq -r '.result.compiled // false' <<<"$json")"
  success="$(jq -r '.result.success // false' <<<"$json")"
  if [ "$compiled" != "true" ] || [ "$success" != "true" ]; then
    problem="$(jq -r '[.result.compileProblem, .result.exceptionMessage, .result.exceptionStackTrace, .message] | map(select(. != null and . != "")) | join("\n")' <<<"$json")"
    echo "::endgroup::"
    echo "::error::Migration pass $pass failed: ${problem:-unknown error (no JSON output)}"
    printf '\n**Pass %s failed:**\n```\n%s\n```\n' "$pass" "$problem" >> "$SUMMARY"
    exit 1
  fi

  # Debug lines look like: 12:00:00.1 (123)|USER_DEBUG|[150]|ERROR|MIGRATION Accounts left: 0
  # Only read USER_DEBUG lines: the log also echoes the script source (EXECUTION/STATEMENT
  # lines), which contains the literal text 'MIGRATION ' + line); and would end up in the report.
  report="$(jq -r '.result.logs // ""' <<<"$json" | grep '|USER_DEBUG|' | grep -o 'MIGRATION .*' | sed 's/^MIGRATION //' || true)"
  echo "$report"
  echo "::endgroup::"
  printf '\n**Pass %s**\n\n%s\n' "$pass" "$(sed 's/^/- /' <<<"$report")" >> "$SUMMARY"

  if grep -q '^Accounts left: 0' <<<"$report"; then
    echo "Migration complete after $pass pass(es)."
    printf '\n✅ Data migration complete. The phase 2 cleanup (cleanup_v1) is now safe to run.\n' >> "$SUMMARY"
    exit 0
  fi
  left="$(grep -o '^Accounts left: [0-9]*' <<<"$report" | grep -o '[0-9]*$' || true)"
  if [ -z "$left" ]; then
    echo "::error::Pass $pass produced no 'Accounts left' line; stopping."
    exit 1
  fi
  if [ "$left" = "$previous_left" ]; then
    echo "::error::No progress in pass $pass ($left Accounts still left). See the 'not migrated' lines above, fix those Accounts, then run again."
    printf '\n❌ Stopped: no progress (%s Accounts left). Fix the Accounts listed above and run again.\n' "$left" >> "$SUMMARY"
    exit 1
  fi
  previous_left="$left"
done

echo "::error::Accounts are still left after $MAX_PASSES passes. Run the workflow again."
exit 1
