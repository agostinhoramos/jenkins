#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
HTPASSWD_FILE="${ROOT_DIR}/registry/auth/htpasswd"

if [ ! -f "${ENV_FILE}" ]; then
  echo "ERROR: ${ENV_FILE} not found. Run setup.sh first." >&2
  exit 1
fi

# shellcheck disable=SC1090
source "${ENV_FILE}"

if [ -z "${REGISTRY_USER:-}" ] || [ -z "${REGISTRY_PASSWORD:-}" ]; then
  echo "ERROR: REGISTRY_USER and REGISTRY_PASSWORD must be set in .env" >&2
  exit 1
fi

mkdir -p "${ROOT_DIR}/registry/auth"

if [ -f "${HTPASSWD_FILE}" ]; then
  echo "Registry htpasswd already exists at ${HTPASSWD_FILE}"
  exit 0
fi

echo "Generating registry htpasswd for user ${REGISTRY_USER}..."
docker run --rm httpd:2-alpine htpasswd -Bbn "${REGISTRY_USER}" "${REGISTRY_PASSWORD}" > "${HTPASSWD_FILE}"
chmod 600 "${HTPASSWD_FILE}"
echo "Created ${HTPASSWD_FILE}"
