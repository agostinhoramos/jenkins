#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
CONTAINER="${NEXUS_CONTAINER:-nexus}"

if [ -f "${ENV_FILE}" ]; then
  # shellcheck disable=SC1090
  source "${ENV_FILE}"
fi

NEXUS_PORT="${NEXUS_PORT:-8081}"
NEXUS_DOCKER_PORT="${NEXUS_DOCKER_PORT:-8082}"
NEXUS_DOCKER_PROXY_PORT="${NEXUS_DOCKER_PROXY_PORT:-8083}"
NEXUS_ADMIN_PASSWORD="${NEXUS_ADMIN_PASSWORD:-changeme}"
NEXUS_DOCKER_REPO="${NEXUS_DOCKER_REPO:-docker-hosted}"
NEXUS_DOCKER_PROXY_REPO="${NEXUS_DOCKER_PROXY_REPO:-docker-hub}"
NEXUS_MAVEN_HOSTED_REPO="${NEXUS_MAVEN_HOSTED_REPO:-maven-releases}"
NEXUS_MAVEN_PROXY_REPO="${NEXUS_MAVEN_PROXY_REPO:-maven-central}"
NEXUS_NPM_HOSTED_REPO="${NEXUS_NPM_HOSTED_REPO:-npm-internal}"
NEXUS_NPM_PROXY_REPO="${NEXUS_NPM_PROXY_REPO:-npm-proxy}"
REGISTRY_USER="${REGISTRY_USER:-jenkins}"
REGISTRY_PASSWORD="${REGISTRY_PASSWORD:-changeme}"
DOCKER_REGISTRY="${DOCKER_REGISTRY:-localhost:${NEXUS_DOCKER_PORT}}"

NEXUS_BASE="http://localhost:${NEXUS_PORT}"

echo "Verifying Nexus Repository..."

if ! docker ps --format '{{.Names}}' | grep -qx "${CONTAINER}"; then
  echo "ERROR: Container ${CONTAINER} is not running." >&2
  exit 1
fi

if ! docker inspect -f '{{.State.Health.Status}}' "${CONTAINER}" 2>/dev/null | grep -q healthy; then
  echo "WARNING: Container ${CONTAINER} is not healthy yet." >&2
fi

if ! curl -sf "${NEXUS_BASE}/service/rest/v1/status" >/dev/null; then
  echo "ERROR: Nexus status endpoint not reachable at ${NEXUS_BASE}" >&2
  exit 1
fi
echo "Nexus status endpoint OK."

check_repo() {
  local name="$1"
  if curl -sf -u "admin:${NEXUS_ADMIN_PASSWORD}" \
      "${NEXUS_BASE}/service/rest/v1/repositories" \
      | grep -q "\"name\"[[:space:]]*:[[:space:]]*\"${name}\""; then
    echo "  repository ${name} OK"
  else
    echo "ERROR: Repository ${name} not found." >&2
    exit 1
  fi
}

echo "Checking repositories..."
check_repo "${NEXUS_DOCKER_REPO}"
check_repo "${NEXUS_DOCKER_PROXY_REPO}"
check_repo "${NEXUS_MAVEN_HOSTED_REPO}"
check_repo "${NEXUS_MAVEN_PROXY_REPO}"
check_repo "${NEXUS_NPM_HOSTED_REPO}"
check_repo "${NEXUS_NPM_PROXY_REPO}"

echo "Testing Docker login on ${DOCKER_REGISTRY}..."
if echo "${REGISTRY_PASSWORD}" | docker login "${DOCKER_REGISTRY}" -u "${REGISTRY_USER}" --password-stdin >/dev/null 2>&1; then
  echo "Docker login OK."
else
  echo "ERROR: Docker login failed for ${DOCKER_REGISTRY}." >&2
  echo "Ensure insecure-registries includes ports ${NEXUS_DOCKER_PORT} and ${NEXUS_DOCKER_PROXY_PORT}." >&2
  "${ROOT_DIR}/scripts/check-docker-insecure-registry.sh" || true
  exit 1
fi

echo "Nexus verification passed."
