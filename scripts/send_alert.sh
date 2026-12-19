#!/usr/bin/env bash
# ==============================================================================
# send_alert.sh - Alert dispatcher for Linux Server Health Monitor
# Writes structured alerts to logs/alerts.log and optionally sends a webhook
# notification to Slack or Discord when ALERT_WEBHOOK_URL is configured.
#
# Usage:
#   ./scripts/send_alert.sh <SEVERITY> <COMPONENT> <MESSAGE>
# Example:
#   ./scripts/send_alert.sh CRITICAL DISK "Root partition / is at 92%"
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG_FILE="${PROJECT_ROOT}/config/thresholds.conf"
SECRETS_FILE="${PROJECT_ROOT}/config/secrets.env"

# Load defaults from config file
# shellcheck source=../config/thresholds.conf
[[ -f "${CONFIG_FILE}" ]] && source "${CONFIG_FILE}"
# Load optional secrets file (gitignored)
[[ -f "${SECRETS_FILE}" ]] && source "${SECRETS_FILE}"

SEVERITY="${1:-INFO}"
COMPONENT="${2:-SYSTEM}"
MESSAGE="${3:-No details provided}"
HOST_NAME="${ALERT_HOST:-$(hostname 2>/dev/null || echo "unknown-host")}"
TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S %Z')"

ALERT_LOG="${ALERT_LOG_FILE:-logs/alerts.log}"
if [[ "${ALERT_LOG}" != /* ]]; then
    ALERT_LOG="${PROJECT_ROOT}/${ALERT_LOG}"
fi

mkdir -p "$(dirname "${ALERT_LOG}")"

# Append structured alert entry to local alert log
LOG_LINE="[${TIMESTAMP}] [${SEVERITY}] [${HOST_NAME}] [${COMPONENT}] ${MESSAGE}"
echo "${LOG_LINE}" >> "${ALERT_LOG}"

# Send optional webhook notification (Slack / Discord compatible JSON payload)
if [[ -n "${ALERT_WEBHOOK_URL:-}" ]]; then
    if command -v curl >/dev/null 2>&1; then
        ESCAPED_MSG="$(printf '%s' "${LOG_LINE}" | sed 's/\\/\\\\/g; s/"/\\"/g')"
        PAYLOAD="{\"text\":\"${ESCAPED_MSG}\",\"content\":\"${ESCAPED_MSG}\"}"
        if ! curl -fsS -m 5 -X POST \
            -H "Content-Type: application/json" \
            -d "${PAYLOAD}" \
            "${ALERT_WEBHOOK_URL}" >/dev/null 2>&1; then
            echo "[${TIMESTAMP}] [WARN] [${HOST_NAME}] [ALERT] Webhook delivery failed; alert saved locally." >> "${ALERT_LOG}"
        fi
    else
        echo "[${TIMESTAMP}] [WARN] [${HOST_NAME}] [ALERT] curl not found; webhook skipped." >> "${ALERT_LOG}"
    fi
fi

exit 0
