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

mkdir -p controller/home controller/ssh controller/logs agent/workspace agent/nodejs-workspace agent/docker-config nexus/data

if [ -d nexus/data ] && [ "$(stat -c '%u' nexus/data 2>/dev/null || echo 0)" != "200" ]; then
  echo "==> Setting nexus/data ownership (uid 200)..."
  if chown -R 200:200 nexus/data 2>/dev/null; then
    echo "nexus/data ownership updated."
  else
    echo "WARNING: Could not chown nexus/data to 200:200. Run: sudo chown -R 200:200 nexus/data" >&2
  fi
fi

echo "==> Removing legacy Docker Registry before Nexus..."
"${ROOT_DIR}/scripts/remove-legacy-registry.sh"

echo "==> Checking Docker insecure-registries for Nexus..."
"${ROOT_DIR}/scripts/check-docker-insecure-registry.sh"

echo "==> Building images..."
docker compose build

echo "==> Starting Nexus Repository..."
docker compose up -d nexus

echo "==> Waiting for Nexus to become healthy..."
NEXUS_TIMEOUT="${NEXUS_TIMEOUT:-300}"
NEXUS_ELAPSED=0
until docker compose ps nexus 2>/dev/null | grep -q "(healthy)"; do
  if [ "${NEXUS_ELAPSED}" -ge "${NEXUS_TIMEOUT}" ]; then
    echo "ERROR: Nexus did not become healthy within ${NEXUS_TIMEOUT}s." >&2
    docker compose logs nexus 2>&1 | tail -30
    exit 1
  fi
  sleep 10
  NEXUS_ELAPSED=$((NEXUS_ELAPSED + 10))
  echo "  still waiting... (${NEXUS_ELAPSED}s)"
done
echo "Nexus is healthy."

echo "==> Bootstrapping Nexus repositories and CI user..."
"${ROOT_DIR}/scripts/bootstrap-nexus.sh"
"${ROOT_DIR}/scripts/verify-nexus.sh"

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

echo "==> Fetching docker-agent secret..."
"${ROOT_DIR}/scripts/fetch-agent-secret.sh" docker-agent JENKINS_AGENT_SECRET

echo "==> Fetching nodejs-agent secret..."
"${ROOT_DIR}/scripts/fetch-agent-secret.sh" nodejs-agent JENKINS_NODEJS_AGENT_SECRET

echo "==> Starting Jenkins agents..."
docker compose up -d jenkins-agent nodejs-agent

echo "==> Verifying Docker Buildx on docker-agent..."
sleep 5
"${ROOT_DIR}/scripts/verify-buildx.sh"

echo "==> Verifying Node.js on nodejs-agent..."
sleep 5
"${ROOT_DIR}/scripts/verify-nodejs-agent.sh"

echo
echo "Setup complete."
echo "  Jenkins URL:   http://localhost:8080"
echo "  Nexus UI:      http://localhost:${NEXUS_PORT:-8081}"
echo "  Docker push:   ${DOCKER_REGISTRY:-localhost:8082}"
echo "  Docker proxy:  localhost:${NEXUS_DOCKER_PROXY_PORT:-8083}"
echo "  User (both):   admin / ${JENKINS_ADMIN_PASSWORD} (Jenkins)"
echo "                 admin / ${NEXUS_ADMIN_PASSWORD:-changeme} (Nexus)"
echo "  CI user:       ${REGISTRY_USER:-jenkins}"
echo
echo "Verify Nexus:"
echo "  ./scripts/verify-nexus.sh"
echo
echo "Verify buildx (docker-agent):"
echo "  ./scripts/verify-buildx.sh"
echo
echo "Verify Node.js (nodejs-agent):"
echo "  ./scripts/verify-nodejs-agent.sh"
echo
echo "Manage Jenkins -> Nodes -> docker-agent and nodejs-agent should show online."
