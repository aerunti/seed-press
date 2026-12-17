#!/usr/bin/env bash
# Compact the analytics raw log keeping the last N days (default 30), preserving
# daily summaries in analytics.log.days. Schedule via cron/systemd timer.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DAYS="${1:-${SEEDPRESS_ANALYTICS_RETENTION_DAYS:-30}}"
cd "$ROOT"
[ -x build/seedpress ] || bash tools/build.sh >/dev/null
exec ./build/seedpress analytics-compact "$DAYS"
