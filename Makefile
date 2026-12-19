.PHONY: live watch report test syntax cron-preview clean

live:
	bash scripts/health_monitor.sh

watch:
	bash scripts/health_monitor.sh --watch 5

report:
	bash scripts/health_monitor.sh --save-report --no-color

test:
	bash tests/smoke_test.sh

syntax:
	bash -n scripts/health_monitor.sh scripts/send_alert.sh scripts/install_cron.sh tests/smoke_test.sh

cron-preview:
	bash scripts/install_cron.sh

clean:
	rm -f logs/*.log reports/*.md
