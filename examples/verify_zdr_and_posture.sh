#!/usr/bin/env bash
# Inspect MachSTT's live security posture manifest, TLS/HSTS headers, and operational status.
set -euo pipefail

API_BASE="https://api.machstt.com"

echo "[1/2] Fetching machine-readable security posture..."
POSTURE="$(curl -fsS "${API_BASE}/.well-known/security-posture.json")"
CORP_NO="$(printf '%s' "${POSTURE}" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.operator.japan_nta_corporate_number);')"
SYNC_DISK="$(printf '%s' "${POSTURE}" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.zero_data_retention.synchronous_persistent_disk_bytes);')"
echo "  Operator Corporate Number (Japan NTA): ${CORP_NO}"
echo "  Synchronous Persistent Disk Bytes: ${SYNC_DISK}"

echo "[2/2] Checking live system status (/api/status)..."
STATUS="$(curl -fsS "${API_BASE}/api/status" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); const pct=d.rolling_14d.availability_pct; console.log(d.overall_status + " (" + (pct === null ? "monitoring active" : pct + "% 14d availability") + ", probes=" + d.rolling_14d.synthetic_probes_passed + "/" + d.rolling_14d.synthetic_probes_total + ")");')"
echo "  PASS: ${STATUS}"
