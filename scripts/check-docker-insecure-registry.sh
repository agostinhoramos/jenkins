#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
DAEMON_JSON="/etc/docker/daemon.json"

if [ -f "${ENV_FILE}" ]; then
  # shellcheck disable=SC1090
  source "${ENV_FILE}"
fi

NEXUS_DOCKER_PORT="${NEXUS_DOCKER_PORT:-8082}"
NEXUS_DOCKER_PROXY_PORT="${NEXUS_DOCKER_PROXY_PORT:-8083}"
DOCKER_REGISTRY="${DOCKER_REGISTRY:-localhost:${NEXUS_DOCKER_PORT}}"

check_insecure_registry() {
  local host="$1"
  if [ ! -f "${DAEMON_JSON}" ]; then
    return 1
  fi
  grep -q "insecure-registries" "${DAEMON_JSON}" 2>/dev/null \
    && grep -q "${host}" "${DAEMON_JSON}" 2>/dev/null
}

HOSTS=(
  "${DOCKER_REGISTRY}"
  "localhost:${NEXUS_DOCKER_PORT}"
  "127.0.0.1:${NEXUS_DOCKER_PORT}"
  "localhost:${NEXUS_DOCKER_PROXY_PORT}"
  "127.0.0.1:${NEXUS_DOCKER_PROXY_PORT}"
)

for host in "${HOSTS[@]}"; do
  if check_insecure_registry "${host}"; then
    echo "Host Docker daemon has insecure-registries configured for ${host}."
    exit 0
  fi
done

echo "WARNING: Nexus Docker connectors are not listed in ${DAEMON_JSON} insecure-registries." >&2
echo "Docker push/pull over HTTP will fail until you configure the host daemon:" >&2
echo >&2
cat >&2 <<EOF
Add or merge into /etc/docker/daemon.json:

{
  "insecure-registries": [
    "localhost:${NEXUS_DOCKER_PORT}",
    "127.0.0.1:${NEXUS_DOCKER_PORT}",
    "localhost:${NEXUS_DOCKER_PROXY_PORT}",
    "127.0.0.1:${NEXUS_DOCKER_PROXY_PORT}"
  ]
}

Then restart Docker:

  sudo systemctl restart docker

EOF

exit 0
