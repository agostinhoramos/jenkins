#!/usr/bin/env bash
set -euo pipefail

CONTAINER="${NODEJS_AGENT_CONTAINER:-nodejs-agent}"
NODE_MAJOR="${NODEJS_MAJOR_VERSION:-20}"

echo "Verifying Node.js agent in ${CONTAINER}..."

if ! docker ps --format '{{.Names}}' | grep -qx "${CONTAINER}"; then
  echo "ERROR: Container ${CONTAINER} is not running." >&2
  exit 1
fi

node_version="$(docker exec "${CONTAINER}" node --version)"
npm_version="$(docker exec "${CONTAINER}" npm --version)"
git_version="$(docker exec "${CONTAINER}" git --version)"

echo "  node ${node_version}"
echo "  npm ${npm_version}"
echo "  ${git_version}"

if ! echo "${node_version}" | grep -q "^v${NODE_MAJOR}\\."; then
  echo "ERROR: Expected Node.js ${NODE_MAJOR}.x, got ${node_version}." >&2
  exit 1
fi

echo "Node.js agent verification passed."
