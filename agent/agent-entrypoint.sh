#!/usr/bin/env bash
set -euo pipefail

BUILDX_BUILDER="${BUILDX_BUILDER:-jenkins-ci}"

if command -v docker >/dev/null 2>&1 && docker buildx version >/dev/null 2>&1; then
  if ! docker buildx inspect "${BUILDX_BUILDER}" >/dev/null 2>&1; then
    # Only one "docker" driver builder can exist; remove auto-created default if needed.
    docker buildx rm default 2>/dev/null || true
    if ! docker buildx create --name "${BUILDX_BUILDER}" --driver docker --use 2>/dev/null; then
      docker buildx create --name "${BUILDX_BUILDER}" --driver docker-container --use
    fi
  else
    docker buildx use "${BUILDX_BUILDER}"
  fi
  docker buildx inspect --bootstrap >/dev/null 2>&1 || true
  echo "Buildx builder '${BUILDX_BUILDER}' ready."
fi

exec /usr/local/bin/jenkins-agent "$@"
