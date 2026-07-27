#!/usr/bin/env bash
set -euo pipefail

JENKINS_URL="${JENKINS_URL:-http://localhost:8080}"
TIMEOUT="${TIMEOUT:-600}"
INTERVAL="${INTERVAL:-5}"

elapsed=0
echo "Waiting for Jenkins at ${JENKINS_URL} (timeout: ${TIMEOUT}s)..."

while [ "${elapsed}" -lt "${TIMEOUT}" ]; do
  if curl -sf "${JENKINS_URL}/login" >/dev/null 2>&1; then
    echo "Jenkins is ready."
    exit 0
  fi

  sleep "${INTERVAL}"
  elapsed=$((elapsed + INTERVAL))
  echo "  still waiting... (${elapsed}s)"
done

echo "ERROR: Jenkins did not become ready within ${TIMEOUT}s." >&2
exit 1
