#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
JENKINS_URL="${JENKINS_URL:-http://localhost:8080}"
MAX_ATTEMPTS="${MAX_ATTEMPTS:-30}"
INTERVAL="${INTERVAL:-10}"

AGENT_NAME="${1:-docker-agent}"
SECRET_VAR="${2:-JENKINS_AGENT_SECRET}"

if [ ! -f "${ENV_FILE}" ]; then
  echo "ERROR: ${ENV_FILE} not found. Run setup.sh first." >&2
  exit 1
fi

# shellcheck disable=SC1090
source "${ENV_FILE}"

if [ -z "${JENKINS_ADMIN_PASSWORD:-}" ]; then
  echo "ERROR: JENKINS_ADMIN_PASSWORD is not set in .env" >&2
  exit 1
fi

fetch_crumb() {
  curl -sf -u "admin:${JENKINS_ADMIN_PASSWORD}" \
    "${JENKINS_URL}/crumbIssuer/api/json" \
    | sed -n 's/.*"crumb":"\([^"]*\)".*/\1/p'
}

fetch_secret_via_script() {
  local crumb="$1"
  local groovy
  groovy="import jenkins.model.Jenkins
def computer = Jenkins.instance.getComputer(\"${AGENT_NAME}\")
if (computer == null) {
  println \"ERROR: Node ${AGENT_NAME} not found\"
  System.exit(1)
}
println computer.getJnlpMac()"

  curl -sf -u "admin:${JENKINS_ADMIN_PASSWORD}" \
    -H "Jenkins-Crumb: ${crumb}" \
    --data-urlencode "script=${groovy}" \
    --data-urlencode "crumb=${crumb}" \
    "${JENKINS_URL}/scriptText"
}

fetch_secret_via_jnlp() {
  curl -sf -u "admin:${JENKINS_ADMIN_PASSWORD}" \
    "${JENKINS_URL}/computer/${AGENT_NAME}/jenkins-agent.jnlp" \
    | grep -o '<argument>[^<]*</argument>' \
    | head -1 \
    | sed 's/<[^>]*>//g'
}

write_secret() {
  local secret="$1"

  if grep -q "^${SECRET_VAR}=" "${ENV_FILE}"; then
    sed -i "s|^${SECRET_VAR}=.*|${SECRET_VAR}=${secret}|" "${ENV_FILE}"
  else
    echo "${SECRET_VAR}=${secret}" >> "${ENV_FILE}"
  fi
}

echo "Fetching inbound agent secret for ${AGENT_NAME}..."

attempt=1
while [ "${attempt}" -le "${MAX_ATTEMPTS}" ]; do
  CRUMB="$(fetch_crumb || true)"
  SECRET=""

  if [ -n "${CRUMB}" ]; then
    SECRET="$(fetch_secret_via_jnlp 2>/dev/null || true)"
    if [ -z "${SECRET}" ] || [[ "${SECRET}" == *"<html>"* ]]; then
      SECRET="$(fetch_secret_via_script "${CRUMB}" 2>/dev/null || true)"
    fi
  else
    SECRET="$(fetch_secret_via_jnlp 2>/dev/null || true)"
  fi

  if [ -n "${SECRET}" ] && [[ "${SECRET}" != ERROR:* ]] && [[ "${SECRET}" != *"<html>"* ]]; then
    SECRET="$(echo "${SECRET}" | tr -d '\r\n')"
    write_secret "${SECRET}"
    echo "${SECRET_VAR} written to ${ENV_FILE}"
    exit 0
  fi

  echo "  waiting for ${AGENT_NAME} node and JCasC (attempt ${attempt}/${MAX_ATTEMPTS})..."
  sleep "${INTERVAL}"
  attempt=$((attempt + 1))
done

echo "ERROR: Failed to retrieve agent secret for ${AGENT_NAME} after ${MAX_ATTEMPTS} attempts." >&2
exit 1
