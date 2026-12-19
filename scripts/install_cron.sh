#!/usr/bin/env bash
# ==============================================================================
# install_cron.sh - Safely installs the server health monitor cron job
# Usage:
#   ./scripts/install_cron.sh            # Preview crontab entry (safe dry-run)
#   ./scripts/install_cron.sh --apply    # Install into current user's crontab
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CRON_ENTRY="*/15 * * * * cd ${PROJECT_ROOT} && ./scripts/health_monitor.sh --save-report --no-color >> ${PROJECT_ROOT}/logs/cron.log 2>&1"

if [[ "${1:-}" != "--apply" ]]; then
    echo "[DRY-RUN] Would add the following cron job:"
    echo "  ${CRON_ENTRY}"
    echo ""
    echo "To install for real on a Linux server, run:"
    echo "  ./scripts/install_cron.sh --apply"
    exit 0
fi

if ! command -v crontab >/dev/null 2>&1; then
    echo "Error: crontab command not found on this system." >&2
    exit 1
fi

EXISTING="$(crontab -l 2>/dev/null || true)"
if echo "${EXISTING}" | grep -qF "${PROJECT_ROOT}/scripts/health_monitor.sh"; then
    echo "Cron job already installed. No duplicate added."
    exit 0
fi

{
    [[ -n "${EXISTING}" ]] && echo "${EXISTING}"
    echo "${CRON_ENTRY}"
} | crontab -

echo "Installed cron job successfully:"
crontab -l | grep -F "${PROJECT_ROOT}/scripts/health_monitor.sh"
