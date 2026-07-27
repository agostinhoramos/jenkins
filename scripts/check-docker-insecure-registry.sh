#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
DAEMON_JSON="/etc/docker/daemon.json"

if [ -f "${ENV_FILE}" ]; then
  # shellcheck disable=SC1090
  source "${ENV_FILE}"
fi

REGISTRY_HOST="${DOCKER_REGISTRY:-localhost:5000}"

check_insecure_registry() {
  local host="$1"
  if [ ! -f "${DAEMON_JSON}" ]; then
    return 1
  fi
  grep -q "insecure-registries" "${DAEMON_JSON}" 2>/dev/null \
    && grep -q "${host}" "${DAEMON_JSON}" 2>/dev/null
}

if check_insecure_registry "${REGISTRY_HOST}" \
    || check_insecure_registry "127.0.0.1:${DOCKER_REGISTRY_PORT:-5000}" \
    || check_insecure_registry "localhost:${DOCKER_REGISTRY_PORT:-5000}"; then
  echo "Host Docker daemon has insecure-registries configured."
  exit 0
fi

echo "WARNING: ${REGISTRY_HOST} is not listed in ${DAEMON_JSON} insecure-registries." >&2
echo "Docker push/pull over HTTP will fail until you configure the host daemon:" >&2
echo >&2
cat >&2 <<'EOF'
Add or merge into /etc/docker/daemon.json:

{
  "insecure-registries": ["localhost:5000", "127.0.0.1:5000"]
}

Then restart Docker:

  sudo systemctl restart docker

EOF

exit 0
