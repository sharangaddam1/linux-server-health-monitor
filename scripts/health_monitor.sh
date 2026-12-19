#!/usr/bin/env bash
# ==============================================================================
# health_monitor.sh - Real-Time System Health Monitor & Alerting Tool
#
# Collects LIVE metrics with zero simulated or hardcoded data:
#   - Linux / WSL : /proc/stat, /proc/loadavg, free, df, ps, ss, systemctl
#   - Windows     : PowerShell CIM (CPU, RAM, OS, uptime, services, processes),
#                   df, netstat (when executed via Git Bash / MSYS / Cygwin)
#
# Options:
#   --save-report       Save a timestamped Markdown report into reports/
#   --watch SECONDS     Re-run continuously every N seconds (live dashboard)
#   --no-color          Disable ANSI color codes (recommended for cron/logs)
#   --quiet             Suppress console output (still logs & triggers alerts)
#   --config FILE       Use a custom thresholds config file
#   -h, --help          Show usage information
#
# Exit Codes:
#   0 = All checks OK
#   1 = One or more WARNING thresholds exceeded
#   2 = One or more CRITICAL thresholds exceeded
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG_FILE="${PROJECT_ROOT}/config/thresholds.conf"
SEND_ALERT="${SCRIPT_DIR}/send_alert.sh"

# Default CLI flags
SAVE_REPORT=false
NO_COLOR=false
QUIET_MODE=false
WATCH_INTERVAL=0

usage() {
    sed -n '2,23p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

# Parse command-line arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --save-report)
            SAVE_REPORT=true
            shift
            ;;
        --watch)
            [[ $# -ge 2 ]] || { echo "Error: --watch requires seconds (e.g. --watch 5)" >&2; exit 3; }
            [[ "$2" =~ ^[0-9]+$ && "$2" -gt 0 ]] || { echo "Error: --watch value must be a positive integer" >&2; exit 3; }
            WATCH_INTERVAL="$2"
            shift 2
            ;;
        --no-color)
            NO_COLOR=true
            shift
            ;;
        --quiet)
            QUIET_MODE=true
            shift
            ;;
        --config)
            [[ $# -ge 2 ]] || { echo "Error: --config requires a file path" >&2; exit 3; }
            CONFIG_FILE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 3
            ;;
    esac
done

# Load configuration
if [[ -f "${CONFIG_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${CONFIG_FILE}"
fi

CPU_WARN_THRESHOLD="${CPU_WARN_THRESHOLD:-70}"
CPU_CRIT_THRESHOLD="${CPU_CRIT_THRESHOLD:-85}"
MEM_WARN_THRESHOLD="${MEM_WARN_THRESHOLD:-75}"
MEM_CRIT_THRESHOLD="${MEM_CRIT_THRESHOLD:-90}"
DISK_WARN_THRESHOLD="${DISK_WARN_THRESHOLD:-75}"
DISK_CRIT_THRESHOLD="${DISK_CRIT_THRESHOLD:-85}"
LOAD_WARN_RATIO="${LOAD_WARN_RATIO:-0.8}"
LOAD_CRIT_RATIO="${LOAD_CRIT_RATIO:-1.5}"
CRITICAL_SERVICES="${CRITICAL_SERVICES:-ssh cron nginx}"
WINDOWS_SERVICES="${WINDOWS_SERVICES:-EventLog Winmgmt Dnscache}"
LOG_DIR="${LOG_DIR:-logs}"
REPORT_DIR="${REPORT_DIR:-reports}"

# Resolve relative paths against project root
[[ "${LOG_DIR}" != /* ]] && LOG_DIR="${PROJECT_ROOT}/${LOG_DIR}"
[[ "${REPORT_DIR}" != /* ]] && REPORT_DIR="${PROJECT_ROOT}/${REPORT_DIR}"
mkdir -p "${LOG_DIR}" "${REPORT_DIR}"

# Color setup
if [[ "${NO_COLOR}" == true || ! -t 1 ]]; then
    RED=""; YELLOW=""; GREEN=""; CYAN=""; BOLD=""; RESET=""
else
    RED="\033[0;31m"
    YELLOW="\033[0;33m"
    GREEN="\033[0;32m"
    CYAN="\033[0;36m"
    BOLD="\033[1m"
    RESET="\033[0m"
fi

# Detect runtime platform
UNAME_S="$(uname -s 2>/dev/null || echo "Unknown")"
IS_WINDOWS=false
case "${UNAME_S}" in
    MINGW*|MSYS*|CYGWIN*) IS_WINDOWS=true ;;
esac

# Helper: integer percentage threshold evaluation
evaluate_percent() {
    local value="$1"
    local warn="$2"
    local crit="$3"

    if [[ "${value}" -ge "${crit}" ]]; then
        echo "CRITICAL"
    elif [[ "${value}" -ge "${warn}" ]]; then
        echo "WARN"
    else
        echo "OK"
    fi
}

# Helper: portable floating-point >= comparison
float_gte() {
    awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 >= b + 0) }'
}

# Helper: record one check result and trigger alert if WARN/CRITICAL
record_status() {
    local status="$1"
    local component="$2"
    local detail="$3"
    local badge_color="${GREEN}"

    case "${status}" in
        OK)
            PASS_COUNT=$((PASS_COUNT + 1))
            badge_color="${GREEN}"
            ;;
        WARN)
            WARN_COUNT=$((WARN_COUNT + 1))
            badge_color="${YELLOW}"
            [[ ${MAX_EXIT_CODE} -lt 1 ]] && MAX_EXIT_CODE=1
            ALERTS_TRIGGERED+=("WARN|${component}|${detail}")
            if [[ -f "${SEND_ALERT}" ]]; then
                ALERT_HOST="${HOST_NAME}" bash "${SEND_ALERT}" "WARN" "${component}" "${detail}"
            fi
            ;;
        CRITICAL)
            CRIT_COUNT=$((CRIT_COUNT + 1))
            badge_color="${RED}"
            MAX_EXIT_CODE=2
            ALERTS_TRIGGERED+=("CRITICAL|${component}|${detail}")
            if [[ -f "${SEND_ALERT}" ]]; then
                ALERT_HOST="${HOST_NAME}" bash "${SEND_ALERT}" "CRITICAL" "${component}" "${detail}"
            fi
            ;;
    esac

    if [[ "${QUIET_MODE}" == false ]]; then
        printf "  ${badge_color}[%-8s]${RESET} %-14s %s\n" "${status}" "${component}" "${detail}"
    fi
    REPORT_LINES+=("| ${status} | ${component} | ${detail} |")
}

# Collect live metrics from Windows host (Git Bash / MSYS / Cygwin)
collect_windows_metrics() {
    PLATFORM_LABEL="LIVE (Windows via Git Bash)"
    HOST_NAME="$(hostname 2>/dev/null || echo "unknown-host")"
    CPU_CORES="$(nproc 2>/dev/null || echo 1)"

    local ps_out
    ps_out="$(powershell.exe -NoProfile -NonInteractive -Command '
        $os = Get-CimInstance Win32_OperatingSystem
        $cpuVal = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average
        if ($null -eq $cpuVal) { $cpuVal = 0 }
        $totalMb = [math]::Round($os.TotalVisibleMemorySize / 1024)
        $freeMb = [math]::Round($os.FreePhysicalMemory / 1024)
        $usedMb = $totalMb - $freeMb
        $memPct = if ($totalMb -gt 0) { [math]::Round(($usedMb * 100) / $totalMb) } else { 0 }
        $up = (Get-Date) - $os.LastBootUpTime
        $upStr = "{0}d {1}h {2}m" -f $up.Days, $up.Hours, $up.Minutes
        Write-Output ("OS=" + $os.Caption)
        Write-Output ("KERNEL=" + $os.Version)
        Write-Output ("UPTIME=" + $upStr)
        Write-Output ("CPU=" + [math]::Round($cpuVal))
        Write-Output ("MEM_TOTAL=" + $totalMb)
        Write-Output ("MEM_USED=" + $usedMb)
        Write-Output ("MEM_PCT=" + $memPct)
    ' | tr -d '\r')"

    OS_INFO="$(echo "${ps_out}" | awk -F= '/^OS=/{print substr($0,4)}')"
    KERNEL_INFO="$(echo "${ps_out}" | awk -F= '/^KERNEL=/{print substr($0,8)}')"
    UPTIME_INFO="$(echo "${ps_out}" | awk -F= '/^UPTIME=/{print substr($0,8)}')"
    CPU_USAGE="$(echo "${ps_out}" | awk -F= '/^CPU=/{print $2}')"
    MEM_TOTAL_MB="$(echo "${ps_out}" | awk -F= '/^MEM_TOTAL=/{print $2}')"
    MEM_USED_MB="$(echo "${ps_out}" | awk -F= '/^MEM_USED=/{print $2}')"
    MEM_USAGE="$(echo "${ps_out}" | awk -F= '/^MEM_PCT=/{print $2}')"

    CPU_USAGE="${CPU_USAGE:-0}"
    MEM_TOTAL_MB="${MEM_TOTAL_MB:-0}"
    MEM_USED_MB="${MEM_USED_MB:-0}"
    MEM_USAGE="${MEM_USAGE:-0}"
    HAS_LOAD_AVG=false
    ZOMBIE_COUNT=-1

    # Real disk usage via df -hP (use NF offsets so paths with spaces like "Program Files" parse cleanly)
    DISK_ENTRIES=()
    while IFS= read -r line; do
        local mount_pt pct used size
        mount_pt="$(echo "${line}" | awk '{print $NF}')"
        pct="$(echo "${line}" | awk '{gsub(/%/,"",$(NF-1)); print $(NF-1)}')"
        used="$(echo "${line}" | awk '{print $(NF-3)}')"
        size="$(echo "${line}" | awk '{print $(NF-4)}')"
        if [[ "${pct}" =~ ^[0-9]+$ ]]; then
            DISK_ENTRIES+=("${mount_pt}|${pct}|${used}/${size}")
        fi
    done < <(df -hP | tail -n +2)

    # Real Windows services status
    SERVICE_ENTRIES=()
    for svc in ${WINDOWS_SERVICES}; do
        local state
        state="$(powershell.exe -NoProfile -NonInteractive -Command "(Get-Service -Name '${svc}' -ErrorAction SilentlyContinue).Status" | tr -d '\r')"
        if [[ "${state}" == "Running" ]]; then
            SERVICE_ENTRIES+=("${svc}|active")
        elif [[ -z "${state}" ]]; then
            SERVICE_ENTRIES+=("${svc}|not-found")
        else
            SERVICE_ENTRIES+=("${svc}|${state}")
        fi
    done

    # Real listening TCP/UDP ports
    if command -v netstat >/dev/null 2>&1; then
        OPEN_PORTS="$(netstat -ano 2>/dev/null | awk '/LISTENING/ {split($2,a,":"); p=a[length(a)]; if (p ~ /^[0-9]+$/) print p}' | sort -nu | head -n 15 | tr '\n' ' ' | sed 's/ /, /g; s/, $//')"
        [[ -z "${OPEN_PORTS}" ]] && OPEN_PORTS="none detected"
    else
        OPEN_PORTS="unavailable"
    fi

    # Real top processes by memory (WorkingSet MB)
    TOP_PROCESSES="$(powershell.exe -NoProfile -NonInteractive -Command '
        Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 5 |
        ForEach-Object {
            "{0,7}  {1,8:N1} MB  {2}" -f $_.Id, ($_.WorkingSet64 / 1MB), $_.ProcessName
        }
    ' | tr -d '\r')"
    TOP_PROCESSES="$(printf "    PID      MEMORY  PROCESS\n%s" "${TOP_PROCESSES}")"
}

# Collect live metrics from Linux / WSL host
collect_linux_metrics() {
    PLATFORM_LABEL="LIVE (Linux)"
    HOST_NAME="$(hostname 2>/dev/null || echo "unknown-host")"
    if [[ -f /etc/os-release ]]; then
        OS_INFO="$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release)"
    else
        OS_INFO="${UNAME_S}"
    fi
    KERNEL_INFO="$(uname -r 2>/dev/null || echo "unknown")"
    UPTIME_INFO="$(uptime -p 2>/dev/null || uptime 2>/dev/null || echo "unavailable")"
    CPU_CORES="$(nproc 2>/dev/null || echo 1)"

    # Real CPU usage from /proc/stat delta (1-second sample window)
    if [[ -r /proc/stat ]]; then
        read -r _ u1 n1 s1 i1 w1 irq1 sirq1 st1 _ < /proc/stat
        sleep 1
        read -r _ u2 n2 s2 i2 w2 irq2 sirq2 st2 _ < /proc/stat
        local total1 total2 idle_diff total_diff
        total1=$((u1 + n1 + s1 + i1 + w1 + irq1 + sirq1 + st1))
        total2=$((u2 + n2 + s2 + i2 + w2 + irq2 + sirq2 + st2))
        idle_diff=$(( (i2 + w2) - (i1 + w1) ))
        total_diff=$((total2 - total1))
        if [[ "${total_diff}" -gt 0 ]]; then
            CPU_USAGE=$(( (100 * (total_diff - idle_diff)) / total_diff ))
        else
            CPU_USAGE=0
        fi
    else
        CPU_USAGE=0
    fi

    # Real memory usage from free -m
    if command -v free >/dev/null 2>&1; then
        read -r MEM_TOTAL_MB MEM_USED_MB <<< "$(free -m | awk '/^Mem:/ {print $2, $3}')"
        MEM_USAGE=$(( (MEM_USED_MB * 100) / (MEM_TOTAL_MB > 0 ? MEM_TOTAL_MB : 1) ))
    else
        MEM_TOTAL_MB=0; MEM_USED_MB=0; MEM_USAGE=0
    fi

    # Real load average
    if [[ -r /proc/loadavg ]]; then
        read -r LOAD_1M LOAD_5M LOAD_15M _ < /proc/loadavg
        HAS_LOAD_AVG=true
    else
        HAS_LOAD_AVG=false
    fi

    # Real zombie process count
    if command -v ps >/dev/null 2>&1; then
        ZOMBIE_COUNT="$(ps -eo stat= 2>/dev/null | grep -c '^Z' || true)"
    else
        ZOMBIE_COUNT=0
    fi

    # Real disk usage (skip virtual filesystems)
    DISK_ENTRIES=()
    if command -v df >/dev/null 2>&1; then
        while IFS= read -r line; do
            local mount_pt pct used size
            mount_pt="$(echo "${line}" | awk '{print $NF}')"
            pct="$(echo "${line}" | awk '{gsub(/%/,"",$(NF-1)); print $(NF-1)}')"
            used="$(echo "${line}" | awk '{print $(NF-3)}')"
            size="$(echo "${line}" | awk '{print $(NF-4)}')"
            if [[ "${pct}" =~ ^[0-9]+$ ]]; then
                DISK_ENTRIES+=("${mount_pt}|${pct}|${used}/${size}")
            fi
        done < <(df -hP -x tmpfs -x devtmpfs -x squashfs 2>/dev/null | tail -n +2 || df -hP | tail -n +2)
    fi

    # Real systemd services check
    SERVICE_ENTRIES=()
    for svc in ${CRITICAL_SERVICES}; do
        local state
        if command -v systemctl >/dev/null 2>&1; then
            state="$(systemctl is-active "${svc}" 2>/dev/null || echo "inactive")"
        else
            state="n/a (systemctl unavailable)"
        fi
        SERVICE_ENTRIES+=("${svc}|${state}")
    done

    # Real listening ports
    if command -v ss >/dev/null 2>&1; then
        OPEN_PORTS="$(ss -tulpn 2>/dev/null | awk 'NR>1 {print $5}' | awk -F: '{print $NF}' | sort -nu | head -n 15 | tr '\n' ' ' | sed 's/ /, /g; s/, $//' || echo "none")"
        [[ -z "${OPEN_PORTS}" ]] && OPEN_PORTS="none detected"
    elif command -v netstat >/dev/null 2>&1; then
        OPEN_PORTS="$(netstat -tuln 2>/dev/null | awk 'NR>2 {print $4}' | awk -F: '{print $NF}' | sort -nu | head -n 15 | tr '\n' ' ' | sed 's/ /, /g; s/, $//' || echo "none")"
        [[ -z "${OPEN_PORTS}" ]] && OPEN_PORTS="none detected"
    else
        OPEN_PORTS="unavailable (install iproute2)"
    fi

    # Real top processes by memory
    if command -v ps >/dev/null 2>&1; then
        TOP_PROCESSES="$(ps -eo pid,pcpu,pmem,comm --sort=-pmem 2>/dev/null | head -n 6 || echo "ps output unavailable")"
    else
        TOP_PROCESSES="ps command unavailable"
    fi
}

run_once() {
    MAX_EXIT_CODE=0
    PASS_COUNT=0
    WARN_COUNT=0
    CRIT_COUNT=0
    ALERTS_TRIGGERED=()
    REPORT_LINES=()

    TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S %Z')"
    FILE_STAMP="$(date '+%Y%m%d_%H%M%S')"

    if [[ "${IS_WINDOWS}" == true ]]; then
        collect_windows_metrics
    else
        collect_linux_metrics
    fi

    if [[ "${QUIET_MODE}" == false ]]; then
        echo ""
        echo -e "${BOLD}${CYAN}====================================================================${RESET}"
        echo -e "${BOLD}${CYAN}  SYSTEM HEALTH MONITOR  |  ${PLATFORM_LABEL}${RESET}"
        echo -e "${BOLD}${CYAN}====================================================================${RESET}"
        echo -e "  Host      : ${BOLD}${HOST_NAME}${RESET}"
        echo -e "  OS/Kernel : ${OS_INFO}  |  ${KERNEL_INFO}"
        echo -e "  Uptime    : ${UPTIME_INFO}"
        echo -e "  Timestamp : ${TIMESTAMP}"
        echo -e "  CPU Cores : ${CPU_CORES}"
        echo -e "${CYAN}--------------------------------------------------------------------${RESET}"
        echo -e "${BOLD}  LIVE HEALTH CHECKS${RESET}"
        echo -e "${CYAN}--------------------------------------------------------------------${RESET}"
    fi

    # 1. CPU
    local cpu_status
    cpu_status="$(evaluate_percent "${CPU_USAGE}" "${CPU_WARN_THRESHOLD}" "${CPU_CRIT_THRESHOLD}")"
    record_status "${cpu_status}" "CPU" "${CPU_USAGE}% used (warn: ${CPU_WARN_THRESHOLD}%, crit: ${CPU_CRIT_THRESHOLD}%)"

    # 2. Memory
    local mem_status
    mem_status="$(evaluate_percent "${MEM_USAGE}" "${MEM_WARN_THRESHOLD}" "${MEM_CRIT_THRESHOLD}")"
    record_status "${mem_status}" "MEMORY" "${MEM_USAGE}% used (${MEM_USED_MB}MB / ${MEM_TOTAL_MB}MB, warn: ${MEM_WARN_THRESHOLD}%, crit: ${MEM_CRIT_THRESHOLD}%)"

    # 3. Load average (Linux)
    if [[ "${HAS_LOAD_AVG}" == true ]]; then
        local load_ratio load_status
        load_ratio="$(awk -v l="${LOAD_1M}" -v c="${CPU_CORES}" 'BEGIN { printf "%.2f", l / (c > 0 ? c : 1) }')"
        if float_gte "${load_ratio}" "${LOAD_CRIT_RATIO}"; then
            load_status="CRITICAL"
        elif float_gte "${load_ratio}" "${LOAD_WARN_RATIO}"; then
            load_status="WARN"
        else
            load_status="OK"
        fi
        record_status "${load_status}" "LOAD_AVG" "${LOAD_1M}, ${LOAD_5M}, ${LOAD_15M} (1m ratio: ${load_ratio} per core)"
    fi

    # 4. Disks
    local entry mount_pt pct ratio disk_status
    for entry in "${DISK_ENTRIES[@]}"; do
        IFS='|' read -r mount_pt pct ratio <<< "${entry}"
        disk_status="$(evaluate_percent "${pct}" "${DISK_WARN_THRESHOLD}" "${DISK_CRIT_THRESHOLD}")"
        record_status "${disk_status}" "DISK ${mount_pt}" "${pct}% used (${ratio}, warn: ${DISK_WARN_THRESHOLD}%, crit: ${DISK_CRIT_THRESHOLD}%)"
    done

    # 5. Zombie processes (Linux)
    if [[ "${ZOMBIE_COUNT}" -ge 0 ]]; then
        if [[ "${ZOMBIE_COUNT}" -gt 0 ]]; then
            record_status "WARN" "ZOMBIES" "${ZOMBIE_COUNT} zombie process(es) detected"
        else
            record_status "OK" "ZOMBIES" "0 zombie processes"
        fi
    fi

    # 6. Services
    local svc state
    for entry in "${SERVICE_ENTRIES[@]}"; do
        IFS='|' read -r svc state <<< "${entry}"
        if [[ "${state}" == "active" ]]; then
            record_status "OK" "SVC ${svc}" "running (active)"
        elif [[ "${state}" == n/a* ]]; then
            record_status "OK" "SVC ${svc}" "${state}"
        else
            record_status "CRITICAL" "SVC ${svc}" "service is ${state}!"
        fi
    done

    if [[ "${QUIET_MODE}" == false ]]; then
        echo -e "${CYAN}--------------------------------------------------------------------${RESET}"
        echo -e "${BOLD}  LISTENING PORTS${RESET}"
        echo -e "  ${OPEN_PORTS}"
        echo -e "${CYAN}--------------------------------------------------------------------${RESET}"
        echo -e "${BOLD}  TOP PROCESSES BY MEMORY${RESET}"
        echo "${TOP_PROCESSES}" | sed 's/^/  /'
        echo -e "${CYAN}--------------------------------------------------------------------${RESET}"
        echo -e "${BOLD}  SUMMARY${RESET} : ${GREEN}${PASS_COUNT} OK${RESET} | ${YELLOW}${WARN_COUNT} WARN${RESET} | ${RED}${CRIT_COUNT} CRITICAL${RESET}  (Exit Code: ${MAX_EXIT_CODE})"
        if [[ ${#ALERTS_TRIGGERED[@]} -gt 0 ]]; then
            echo -e "  ${YELLOW}Alerts logged to: ${LOG_DIR}/alerts.log${RESET}"
        fi
        echo -e "${BOLD}${CYAN}====================================================================${RESET}"
        echo ""
    fi

    # Append execution summary line to monitor.log
    echo "[${TIMESTAMP}] host=${HOST_NAME} platform=${PLATFORM_LABEL} ok=${PASS_COUNT} warn=${WARN_COUNT} crit=${CRIT_COUNT} exit=${MAX_EXIT_CODE}" >> "${LOG_DIR}/monitor.log"

    # Optional Markdown report export
    if [[ "${SAVE_REPORT}" == true ]]; then
        local report_file="${REPORT_DIR}/health_report_${HOST_NAME}_${FILE_STAMP}.md"
        {
            echo "# System Health Report: \`${HOST_NAME}\`"
            echo ""
            echo "- **Generated:** ${TIMESTAMP}"
            echo "- **Platform:** ${PLATFORM_LABEL}"
            echo "- **OS / Kernel:** ${OS_INFO} / ${KERNEL_INFO}"
            echo "- **Uptime:** ${UPTIME_INFO}"
            echo "- **CPU Cores:** ${CPU_CORES}"
            echo "- **Result:** ${PASS_COUNT} OK | ${WARN_COUNT} WARN | ${CRIT_COUNT} CRITICAL (Exit code \`${MAX_EXIT_CODE}\`)"
            echo ""
            echo "## Check Results"
            echo ""
            echo "| Status | Component | Details |"
            echo "| :--- | :--- | :--- |"
            printf '%s\n' "${REPORT_LINES[@]}"
            echo ""
            echo "## Listening Ports"
            echo ""
            echo "\`${OPEN_PORTS}\`"
            echo ""
            echo "## Top Processes by Memory"
            echo ""
            echo '```text'
            echo "${TOP_PROCESSES}"
            echo '```'
        } > "${report_file}"

        if [[ "${QUIET_MODE}" == false ]]; then
            echo -e "Report saved to: ${report_file}"
        fi
    fi
}

# Run once or loop continuously when --watch is set
if [[ "${WATCH_INTERVAL}" -gt 0 ]]; then
    trap 'echo ""; echo "Stopped live monitoring."; exit 0' INT TERM
    while true; do
        clear 2>/dev/null || true
        run_once
        echo "Refreshing every ${WATCH_INTERVAL}s (press Ctrl+C to stop)..."
        sleep "${WATCH_INTERVAL}"
    done
else
    run_once
    exit "${MAX_EXIT_CODE}"
fi
