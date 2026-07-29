#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
CONTAINER="${JENKINS_AGENT_CONTAINER:-jenkins-agent}"

if [ -f "${ENV_FILE}" ]; then
  # shellcheck disable=SC1090
  source "${ENV_FILE}"
fi

BUILDX_BUILDER="${BUILDX_BUILDER:-jenkins-ci}"

if ! docker ps --format '{{.Names}}' | grep -qx "${CONTAINER}"; then
  echo "ERROR: Container '${CONTAINER}' is not running." >&2
  exit 1
fi

echo "Verifying Docker CLI in ${CONTAINER}..."

docker exec "${CONTAINER}" docker --version
docker exec "${CONTAINER}" docker compose version
docker exec "${CONTAINER}" docker buildx version

if ! docker exec "${CONTAINER}" docker buildx ls | grep -q "${BUILDX_BUILDER}"; then
  echo "ERROR: Buildx builder '${BUILDX_BUILDER}' not found." >&2
  docker exec "${CONTAINER}" docker buildx ls || true
  exit 1
fi

echo "Buildx builder '${BUILDX_BUILDER}' is available."
