#!/usr/bin/env bash
# ==============================================================================
# smoke_test.sh - Automated tests against live system metrics
# Verifies Bash syntax, --help, live execution exit code, log file, and report.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MONITOR="${PROJECT_ROOT}/scripts/health_monitor.sh"

echo "1/4 Checking Bash syntax..."
for file in "${PROJECT_ROOT}"/scripts/*.sh "${PROJECT_ROOT}"/tests/*.sh; do
    bash -n "${file}"
    echo "    OK: $(basename "${file}")"
done

echo "2/4 Checking --help output..."
HELP_OUT="$(bash "${MONITOR}" --help)"
echo "${HELP_OUT}" | grep -q "Options:"
echo "    OK: --help works"

echo "3/4 Running live health check with --save-report --no-color..."
TMP_BEFORE="$(find "${PROJECT_ROOT}/reports" -maxdepth 1 -name '*.md' | wc -l | tr -d ' ')"
set +e
bash "${MONITOR}" --save-report --no-color >/dev/null
EXIT_CODE=$?
set -e

if [[ "${EXIT_CODE}" -ne 0 && "${EXIT_CODE}" -ne 1 && "${EXIT_CODE}" -ne 2 ]]; then
    echo "    FAIL: unexpected exit code ${EXIT_CODE} (expected 0, 1, or 2)" >&2
    exit 1
fi
echo "    OK: live check completed with valid exit code ${EXIT_CODE}"

echo "4/4 Verifying monitor log and Markdown report creation..."
TMP_AFTER="$(find "${PROJECT_ROOT}/reports" -maxdepth 1 -name '*.md' | wc -l | tr -d ' ')"
if [[ "${TMP_AFTER}" -le "${TMP_BEFORE}" ]]; then
    echo "    FAIL: expected a new Markdown report in reports/" >&2
    exit 1
fi
if [[ ! -s "${PROJECT_ROOT}/logs/monitor.log" ]]; then
    echo "    FAIL: expected logs/monitor.log to be non-empty" >&2
    exit 1
fi
echo "    OK: report and monitor.log generated from live host metrics"

echo ""
echo "ALL LIVE TESTS PASSED."
