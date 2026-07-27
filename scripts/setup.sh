#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

echo "==> Jenkins Docker setup"
echo "Project directory: ${ROOT_DIR}"

if [ ! -f .env ]; then
  echo "Creating .env from .env.example..."
  cp .env.example .env
fi

# shellcheck disable=SC1091
source .env

if [ -S /var/run/docker.sock ]; then
  DETECTED_GID="$(stat -c '%g' /var/run/docker.sock)"
  echo "Detected Docker socket GID: ${DETECTED_GID}"
  if grep -q '^DOCKER_GID=' .env; then
    sed -i "s|^DOCKER_GID=.*|DOCKER_GID=${DETECTED_GID}|" .env
  else
    echo "DOCKER_GID=${DETECTED_GID}" >> .env
  fi
  # shellcheck disable=SC1091
  source .env
else
  echo "WARNING: /var/run/docker.sock not found. Using DOCKER_GID=${DOCKER_GID:-999}" >&2
fi

mkdir -p controller/home controller/ssh controller/logs agent/workspace agent/docker-config registry/data registry/auth

echo "==> Preparing Docker Registry..."
"${ROOT_DIR}/scripts/ensure-registry-auth.sh"
"${ROOT_DIR}/scripts/check-docker-insecure-registry.sh"

echo "==> Building images..."
docker compose build

echo "==> Starting Docker Registry..."
docker compose up -d registry

echo "==> Waiting for Docker Registry to become healthy..."
REGISTRY_TIMEOUT="${REGISTRY_TIMEOUT:-120}"
REGISTRY_ELAPSED=0
until docker compose ps registry 2>/dev/null | grep -q "(healthy)"; do
  if [ "${REGISTRY_ELAPSED}" -ge "${REGISTRY_TIMEOUT}" ]; then
    echo "ERROR: Docker Registry did not become healthy within ${REGISTRY_TIMEOUT}s." >&2
    docker compose logs registry 2>&1 | tail -20
    exit 1
  fi
  sleep 5
  REGISTRY_ELAPSED=$((REGISTRY_ELAPSED + 5))
  echo "  still waiting... (${REGISTRY_ELAPSED}s)"
done
echo "Docker Registry is healthy."

echo "==> Starting Jenkins controller..."
docker compose up -d jenkins-controller

echo "==> Waiting for Jenkins to become healthy..."
"${ROOT_DIR}/scripts/wait-for-jenkins.sh"

SSH_KEY_NAME="${JENKINS_SSH_KEY_NAME:-id_ed25519}"
SSH_PUBLIC_KEY="${ROOT_DIR}/controller/ssh/${SSH_KEY_NAME}.pub"
if [ -f "${SSH_PUBLIC_KEY}" ]; then
  echo "==> SSH public key (${SSH_PUBLIC_KEY}):"
  cat "${SSH_PUBLIC_KEY}"
  echo
else
  echo "WARNING: SSH public key not found at ${SSH_PUBLIC_KEY}" >&2
fi

echo "==> Fetching agent secret..."
"${ROOT_DIR}/scripts/fetch-agent-secret.sh"

echo "==> Starting Jenkins agent..."
docker compose up -d jenkins-agent

echo "==> Verifying Docker Buildx on agent..."
sleep 5
"${ROOT_DIR}/scripts/verify-buildx.sh"

echo
echo "Setup complete."
echo "  Jenkins URL:  http://localhost:8080"
echo "  User:         admin"
echo "  Password:     ${JENKINS_ADMIN_PASSWORD}"
echo "  Registry:     ${DOCKER_REGISTRY:-localhost:5000}"
echo "  Registry user:  ${REGISTRY_USER:-jenkins}"
echo
echo "Verify the registry:"
echo "  curl -u ${REGISTRY_USER:-jenkins}:\${REGISTRY_PASSWORD} http://localhost:${DOCKER_REGISTRY_PORT:-5000}/v2/_catalog"
echo
echo "Verify buildx:"
echo "  ./scripts/verify-buildx.sh"
echo
echo "Manage Jenkins -> Nodes -> docker-agent should show the agent as online."
