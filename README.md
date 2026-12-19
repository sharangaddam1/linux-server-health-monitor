# Linux Server Health Monitor & Alerting Tool

A real-time system health monitoring script written in Bash. It reads live host metrics (no simulated data), checks them against configurable warning/critical thresholds, logs alerts, exports Markdown reports, and supports Slack/Discord webhook notifications.

Works natively on **Linux servers and WSL** (`/proc/stat`, `/proc/loadavg`, `free`, `df`, `ps`, `ss`, `systemctl`) and also runs live on **Windows via Git Bash** (PowerShell CIM, `df`, `netstat`).

---

## How It Works

```mermaid
flowchart LR
    A["Cron / --watch N"] --> B["health_monitor.sh"]
    C["config/thresholds.conf"] --> B
    B --> D["Live Host Metrics (Linux /proc & systemd or Windows CIM)"]
    D --> E{"Threshold Check"}
    E -- "OK (exit 0)" --> F["logs/monitor.log"]
    E -- "WARN (exit 1) / CRITICAL (exit 2)" --> G["send_alert.sh"]
    G --> H["logs/alerts.log"]
    G -. "Optional Webhook" .-> I["Slack / Discord"]
    B -- "--save-report" --> J["reports/health_report_*.md"]
    K["logrotate"] --> F
```

---

## Features

- **Real-time metrics only:** Reads live CPU, memory, disk usage, uptime, listening ports, top processes by memory, and critical services on the host running the script.
- **Live refresh mode (`--watch N`):** Updates continuously every `N` seconds until `Ctrl+C`.
- **Configurable thresholds:** Tune warning and critical limits in `config/thresholds.conf` without editing the script.
- **Standard exit codes:** Returns `0` (OK), `1` (WARN), or `2` (CRITICAL).
- **Alerts:** Writes timestamped alerts to `logs/alerts.log` and optionally posts to a Slack/Discord webhook using `ALERT_WEBHOOK_URL` (environment variable or gitignored `config/secrets.env`).
- **Markdown reports (`--save-report`):** Exports a timestamped summary report to `reports/`.
- **Cron and logrotate ready:** Includes `cron/server-health.cron`, safe dry-run installer `scripts/install_cron.sh`, and `logrotate/server-health`.
- **GitHub Actions CI:** Runs `bash -n`, `shellcheck`, and live tests on every push and pull request.

---

## Project Structure

```text
linux-server-health-monitor/
├── .github/workflows/ci.yml      # GitHub Actions syntax, ShellCheck & live tests
├── config/thresholds.conf        # Thresholds & service lists (Linux + Windows)
├── cron/server-health.cron       # Ready-to-use Cron schedule
├── logrotate/server-health       # Log rotation rule (14 days compressed)
├── scripts/
│   ├── health_monitor.sh         # Main real-time monitor script
│   ├── send_alert.sh             # Alert logger & optional webhook notifier
│   └── install_cron.sh           # Dry-run & safe cron installer
├── tests/smoke_test.sh           # Live automated tests
├── Makefile                      # Task shortcuts
└── README.md
```

---

## Quick Start

### On Linux / WSL
```bash
chmod +x scripts/*.sh tests/*.sh
./scripts/health_monitor.sh --save-report
./scripts/health_monitor.sh --watch 5
```

### On Windows Command Prompt (`cmd`)
```cmd
"C:\Program Files\Git\bin\bash.exe" scripts/health_monitor.sh --save-report
"C:\Program Files\Git\bin\bash.exe" scripts/health_monitor.sh --watch 5
```

### Run Automated Tests
```bash
bash tests/smoke_test.sh
```

### Schedule with Cron (Linux)
```bash
# Preview the crontab line first
bash scripts/install_cron.sh

# Install into crontab
./scripts/install_cron.sh --apply
```

### Optional Slack / Discord Alerts
Create `config/secrets.env` (gitignored):
```bash
ALERT_WEBHOOK_URL="https://hooks.slack.com/services/YOUR/WEBHOOK/URL"
```

---

## CLI Options

| Flag | Description |
| :--- | :--- |
| `--save-report` | Export a timestamped Markdown report in `reports/` |
| `--watch SECONDS` | Re-run live every N seconds until `Ctrl+C` |
| `--no-color` | Strip ANSI colors (for cron jobs and log files) |
| `--quiet` | Suppress console output (still logs & fires alerts) |
| `--config FILE` | Load a custom thresholds configuration file |
| `-h, --help` | Print usage help |

---

## License

MIT License. See [`LICENSE`](LICENSE).
