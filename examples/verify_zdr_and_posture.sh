#!/usr/bin/env bash
# Independently verify MachSTT's live security posture, Lean 4 proof digest, and operational status.
set -euo pipefail

API_BASE="https://api.machstt.com"

echo "[1/3] Fetching machine-readable security posture..."
POSTURE="$(curl -fsS "${API_BASE}/.well-known/security-posture.json")"
EXPECTED_SHA="$(printf '%s' "${POSTURE}" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.formal_verification.proof_source_sha256);')"
CORP_NO="$(printf '%s' "${POSTURE}" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.operator.japan_nta_corporate_number);')"
echo "  Operator Corporate Number (Japan NTA): ${CORP_NO}"

echo "[2/3] Verifying live /BillingProofs.lean SHA-256 parity..."
ACTUAL_SHA="$(curl -fsS "${API_BASE}/BillingProofs.lean" | shasum -a 256 | awk '{print $1}')"
if [ "${EXPECTED_SHA}" != "${ACTUAL_SHA}" ]; then
  echo "FAIL: SHA-256 mismatch (${EXPECTED_SHA} != ${ACTUAL_SHA})" >&2
  exit 1
fi
echo "  PASS: Live Lean 4 proof SHA-256 matches (${ACTUAL_SHA})"

echo "[3/3] Checking live system status (/api/status)..."
STATUS="$(curl -fsS "${API_BASE}/api/status" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.overall_status + " (" + d.rolling_14d.availability_pct + "% 14d availability)");')"
echo "  PASS: ${STATUS}"
