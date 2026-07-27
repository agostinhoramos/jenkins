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

mkdir -p controller/home controller/logs agent/workspace

echo "==> Building images..."
docker compose build

echo "==> Starting Jenkins controller..."
docker compose up -d jenkins-controller

echo "==> Waiting for Jenkins to become healthy..."
"${ROOT_DIR}/scripts/wait-for-jenkins.sh"

echo "==> Fetching agent secret..."
"${ROOT_DIR}/scripts/fetch-agent-secret.sh"

echo "==> Starting Jenkins agent..."
docker compose up -d jenkins-agent

echo
echo "Setup complete."
echo "  URL:      http://localhost:8080"
echo "  User:     admin"
echo "  Password: ${JENKINS_ADMIN_PASSWORD}"
echo
echo "Verify the agent:"
echo "  docker compose ps"
echo "  docker compose logs -f jenkins-agent"
echo
echo "Manage Jenkins -> Nodes -> docker-agent should show the agent as online."
