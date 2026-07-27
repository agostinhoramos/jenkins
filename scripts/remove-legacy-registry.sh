#!/usr/bin/env bash
set -euo pipefail

# Remove the legacy Docker Registry v3 stack (registry:3, registry/data, port 5000)
# before starting Sonatype Nexus Repository.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

LEGACY_DIR="${ROOT_DIR}/registry"
REMOVED=0

echo "==> Removing legacy Docker Registry (registry:3)..."

if docker ps -a --format '{{.Names}}' | grep -qx 'docker-registry'; then
  echo "Stopping and removing container docker-registry..."
  docker stop docker-registry 2>/dev/null || true
  docker rm docker-registry 2>/dev/null || true
  REMOVED=1
fi

if docker compose ps -a registry 2>/dev/null | grep -q registry; then
  echo "Stopping compose service registry (if defined)..."
  docker compose rm -sf registry 2>/dev/null || true
  REMOVED=1
fi

if [ -d "${LEGACY_DIR}" ]; then
  echo "Removing ${LEGACY_DIR}..."
  if rm -rf "${LEGACY_DIR}" 2>/dev/null; then
    echo "Deleted ${LEGACY_DIR}"
  elif command -v sudo >/dev/null 2>&1 && sudo rm -rf "${LEGACY_DIR}" 2>/dev/null; then
    echo "Deleted ${LEGACY_DIR} (via sudo — data was owned by root from the old container)"
  else
    echo "ERROR: Could not delete ${LEGACY_DIR}. Run: sudo rm -rf ${LEGACY_DIR}" >&2
    exit 1
  fi
  REMOVED=1
fi

if docker images --format '{{.Repository}}:{{.Tag}}' | grep -qx 'registry:3'; then
  echo "Removing unused image registry:3..."
  docker rmi registry:3 2>/dev/null || echo "WARNING: Could not remove registry:3 image (may be in use)." >&2
  REMOVED=1
fi

if docker images --format '{{.Repository}}:{{.Tag}}' | grep -qx 'registry:2'; then
  echo "Removing unused image registry:2..."
  docker rmi registry:2 2>/dev/null || true
  REMOVED=1
fi

if [ -f .env ]; then
  if grep -q '^DOCKER_REGISTRY_PORT=' .env || grep -q '^REGISTRY_AUTH_REALM=' .env; then
    echo "Cleaning obsolete .env variables (DOCKER_REGISTRY_PORT, REGISTRY_AUTH_REALM)..."
    sed -i '/^DOCKER_REGISTRY_PORT=/d; /^REGISTRY_AUTH_REALM=/d' .env
    if grep -q '^DOCKER_REGISTRY=localhost:5000' .env; then
      sed -i 's|^DOCKER_REGISTRY=localhost:5000|DOCKER_REGISTRY=localhost:8082|' .env
      echo "Updated DOCKER_REGISTRY from localhost:5000 to localhost:8082 in .env"
    fi
    REMOVED=1
  fi
fi

if [ "${REMOVED}" -eq 0 ]; then
  echo "No legacy Docker Registry artifacts found."
else
  echo "Legacy Docker Registry cleanup complete."
fi
