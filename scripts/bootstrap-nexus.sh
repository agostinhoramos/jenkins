#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
CONTAINER="${NEXUS_CONTAINER:-nexus}"

if [ ! -f "${ENV_FILE}" ]; then
  echo "ERROR: ${ENV_FILE} not found." >&2
  exit 1
fi

# shellcheck disable=SC1090
source "${ENV_FILE}"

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

NEXUS_BASE="http://localhost:${NEXUS_PORT}"

wait_for_nexus() {
  local timeout="${NEXUS_BOOTSTRAP_TIMEOUT:-300}"
  local elapsed=0
  echo "Waiting for Nexus at ${NEXUS_BASE}..."
  until curl -sf "${NEXUS_BASE}/service/rest/v1/status" >/dev/null 2>&1; do
    if [ "${elapsed}" -ge "${timeout}" ]; then
      echo "ERROR: Nexus did not become ready within ${timeout}s." >&2
      exit 1
    fi
    sleep 5
    elapsed=$((elapsed + 5))
    echo "  still waiting... (${elapsed}s)"
  done
  echo "Nexus is ready."
}

resolve_admin_password() {
  if docker exec "${CONTAINER}" test -f /nexus-data/admin.password 2>/dev/null; then
    ADMIN_PASS="$(docker exec "${CONTAINER}" cat /nexus-data/admin.password | tr -d '\r\n')"
    echo "Using initial admin password from admin.password"
    return 0
  fi
  ADMIN_PASS="${NEXUS_ADMIN_PASSWORD}"
}

nexus_curl() {
  curl -sf -u "admin:${ADMIN_PASS}" "$@"
}

change_admin_password() {
  if docker exec "${CONTAINER}" test -f /nexus-data/admin.password 2>/dev/null; then
    echo "Setting admin password from .env..."
    curl -sf -u "admin:${ADMIN_PASS}" \
      -X PUT "${NEXUS_BASE}/service/rest/v1/security/users/admin/change-password" \
      -H "Content-Type: text/plain" \
      --data-binary "${NEXUS_ADMIN_PASSWORD}"
    ADMIN_PASS="${NEXUS_ADMIN_PASSWORD}"
    echo "Admin password updated."
  fi
}

disable_anonymous_access() {
  local current
  current="$(nexus_curl "${NEXUS_BASE}/service/rest/v1/security/anonymous")"
  if echo "${current}" | grep -q '"enabled"[[:space:]]*:[[:space:]]*true'; then
    echo "Disabling anonymous access..."
    nexus_curl -X PUT "${NEXUS_BASE}/service/rest/v1/security/anonymous" \
      -H "Content-Type: application/json" \
      -d '{"enabled": false, "userId": "anonymous", "realmName": "NexusAuthorizingRealm"}'
  else
    echo "Anonymous access already disabled."
  fi
}

repo_exists() {
  local name="$1"
  nexus_curl "${NEXUS_BASE}/service/rest/v1/repositories" \
    | grep -q "\"name\"[[:space:]]*:[[:space:]]*\"${name}\""
}

nexus_post() {
  local url="$1"
  local body="$2"
  local http_code
  http_code="$(curl -s -o /tmp/nexus-post-response.json -w '%{http_code}' \
    -u "admin:${ADMIN_PASS}" -X POST "${url}" \
    -H "Content-Type: application/json" -d "${body}")"
  if [ "${http_code}" -ge 200 ] && [ "${http_code}" -lt 300 ]; then
    return 0
  fi
  if [ "${http_code}" = "400" ] && grep -q "duplicated key" /tmp/nexus-post-response.json 2>/dev/null; then
    echo "  (already exists)"
    return 0
  fi
  echo "ERROR: POST ${url} failed with HTTP ${http_code}" >&2
  cat /tmp/nexus-post-response.json >&2
  return 1
}

create_docker_hosted() {
  local name="$1"
  local port="$2"
  if repo_exists "${name}"; then
    echo "Repository ${name} already exists."
    return 0
  fi
  echo "Creating docker hosted repository ${name} on port ${port}..."
  nexus_post "${NEXUS_BASE}/service/rest/v1/repositories/docker/hosted" "{
      \"name\": \"${name}\",
      \"online\": true,
      \"storage\": {
        \"blobStoreName\": \"default\",
        \"strictContentTypeValidation\": true,
        \"writePolicy\": \"allow\"
      },
      \"docker\": {
        \"v1Enabled\": false,
        \"forceBasicAuth\": true,
        \"httpPort\": ${port}
      }
    }"
}

create_docker_proxy() {
  local name="$1"
  local port="$2"
  if repo_exists "${name}"; then
    echo "Repository ${name} already exists."
    return 0
  fi
  echo "Creating docker proxy repository ${name} on port ${port}..."
  nexus_post "${NEXUS_BASE}/service/rest/v1/repositories/docker/proxy" "{
      \"name\": \"${name}\",
      \"online\": true,
      \"storage\": {
        \"blobStoreName\": \"default\",
        \"strictContentTypeValidation\": true
      },
      \"proxy\": {
        \"remoteUrl\": \"https://registry-1.docker.io\",
        \"contentMaxAge\": 1440,
        \"metadataMaxAge\": 1440
      },
      \"negativeCache\": {
        \"enabled\": true,
        \"timeToLive\": 1440
      },
      \"httpClient\": {
        \"blocked\": false,
        \"autoBlock\": true
      },
      \"docker\": {
        \"v1Enabled\": false,
        \"forceBasicAuth\": true,
        \"httpPort\": ${port}
      },
      \"dockerProxy\": {
        \"indexType\": \"HUB\",
        \"cacheForeignLayers\": false
      }
    }"
}

create_maven_hosted() {
  local name="$1"
  if repo_exists "${name}"; then
    echo "Repository ${name} already exists."
    return 0
  fi
  echo "Creating maven hosted repository ${name}..."
  nexus_post "${NEXUS_BASE}/service/rest/v1/repositories/maven/hosted" "{
      \"name\": \"${name}\",
      \"online\": true,
      \"storage\": {
        \"blobStoreName\": \"default\",
        \"strictContentTypeValidation\": true,
        \"writePolicy\": \"allow_once\"
      },
      \"maven\": {
        \"versionPolicy\": \"RELEASE\",
        \"layoutPolicy\": \"STRICT\"
      }
    }"
}

create_maven_proxy() {
  local name="$1"
  if repo_exists "${name}"; then
    echo "Repository ${name} already exists."
    return 0
  fi
  echo "Creating maven proxy repository ${name}..."
  nexus_post "${NEXUS_BASE}/service/rest/v1/repositories/maven/proxy" "{
      \"name\": \"${name}\",
      \"online\": true,
      \"storage\": {
        \"blobStoreName\": \"default\",
        \"strictContentTypeValidation\": true
      },
      \"proxy\": {
        \"remoteUrl\": \"https://repo1.maven.org/maven2/\",
        \"contentMaxAge\": 1440,
        \"metadataMaxAge\": 1440
      },
      \"negativeCache\": {
        \"enabled\": true,
        \"timeToLive\": 1440
      },
      \"httpClient\": {
        \"blocked\": false,
        \"autoBlock\": true
      },
      \"maven\": {
        \"versionPolicy\": \"RELEASE\",
        \"layoutPolicy\": \"STRICT\"
      }
    }"
}

create_npm_hosted() {
  local name="$1"
  if repo_exists "${name}"; then
    echo "Repository ${name} already exists."
    return 0
  fi
  echo "Creating npm hosted repository ${name}..."
  nexus_post "${NEXUS_BASE}/service/rest/v1/repositories/npm/hosted" "{
      \"name\": \"${name}\",
      \"online\": true,
      \"storage\": {
        \"blobStoreName\": \"default\",
        \"strictContentTypeValidation\": true,
        \"writePolicy\": \"allow_once\"
      }
    }"
}

create_npm_proxy() {
  local name="$1"
  if repo_exists "${name}"; then
    echo "Repository ${name} already exists."
    return 0
  fi
  echo "Creating npm proxy repository ${name}..."
  nexus_post "${NEXUS_BASE}/service/rest/v1/repositories/npm/proxy" "{
      \"name\": \"${name}\",
      \"online\": true,
      \"storage\": {
        \"blobStoreName\": \"default\",
        \"strictContentTypeValidation\": true
      },
      \"proxy\": {
        \"remoteUrl\": \"https://registry.npmjs.org\",
        \"contentMaxAge\": 1440,
        \"metadataMaxAge\": 1440
      },
      \"negativeCache\": {
        \"enabled\": true,
        \"timeToLive\": 1440
      },
      \"httpClient\": {
        \"blocked\": false,
        \"autoBlock\": true
      }
    }"
}

create_ci_role() {
  if nexus_curl "${NEXUS_BASE}/service/rest/v1/security/roles/ci-deploy" >/dev/null 2>&1; then
    echo "CI role ci-deploy already exists."
    return 0
  fi
  echo "Creating CI role ci-deploy..."
  local privileges
  privileges="[
        \"nx-repository-view-docker-*-*\",
        \"nx-repository-admin-docker-${NEXUS_DOCKER_REPO}-*\",
        \"nx-repository-admin-docker-${NEXUS_DOCKER_PROXY_REPO}-*\",
        \"nx-repository-view-maven2-*-*\",
        \"nx-repository-admin-maven2-${NEXUS_MAVEN_HOSTED_REPO}-*\",
        \"nx-repository-admin-maven2-${NEXUS_MAVEN_PROXY_REPO}-*\",
        \"nx-repository-view-npm-*-*\",
        \"nx-repository-admin-npm-${NEXUS_NPM_HOSTED_REPO}-*\",
        \"nx-repository-admin-npm-${NEXUS_NPM_PROXY_REPO}-*\"
      ]"
  nexus_post "${NEXUS_BASE}/service/rest/v1/security/roles" "{
      \"id\": \"ci-deploy\",
      \"name\": \"ci-deploy\",
      \"description\": \"CI push/pull for Docker, Maven, and npm repositories\",
      \"privileges\": ${privileges},
      \"roles\": []
    }"
}

create_ci_user() {
  create_ci_role
  if nexus_curl "${NEXUS_BASE}/service/rest/v1/security/users" \
      | grep -q "\"userId\"[[:space:]]*:[[:space:]]*\"${REGISTRY_USER}\""; then
    echo "Updating CI user ${REGISTRY_USER}..."
    nexus_curl -X PUT "${NEXUS_BASE}/service/rest/v1/security/users/${REGISTRY_USER}" \
      -H "Content-Type: application/json" \
      -d "{
        \"userId\": \"${REGISTRY_USER}\",
        \"firstName\": \"Jenkins\",
        \"lastName\": \"CI\",
        \"emailAddress\": \"${REGISTRY_USER}@localhost\",
        \"source\": \"default\",
        \"status\": \"active\",
        \"roles\": [\"ci-deploy\"]
      }"
    curl -sf -u "admin:${ADMIN_PASS}" \
      -X PUT "${NEXUS_BASE}/service/rest/v1/security/users/${REGISTRY_USER}/change-password" \
      -H "Content-Type: text/plain" \
      --data-binary "${REGISTRY_PASSWORD}" >/dev/null
    return 0
  fi
  echo "Creating CI user ${REGISTRY_USER}..."
  nexus_curl -X POST "${NEXUS_BASE}/service/rest/v1/security/users/" \
    -H "Content-Type: application/json" \
    -d "{
      \"userId\": \"${REGISTRY_USER}\",
      \"firstName\": \"Jenkins\",
      \"lastName\": \"CI\",
      \"emailAddress\": \"${REGISTRY_USER}@localhost\",
      \"password\": \"${REGISTRY_PASSWORD}\",
      \"status\": \"active\",
      \"roles\": [\"ci-deploy\"]
    }"
}

if ! docker ps --format '{{.Names}}' | grep -qx "${CONTAINER}"; then
  echo "ERROR: Container ${CONTAINER} is not running. Start Nexus first." >&2
  exit 1
fi

wait_for_nexus
resolve_admin_password
change_admin_password
disable_anonymous_access
create_docker_hosted "${NEXUS_DOCKER_REPO}" "${NEXUS_DOCKER_PORT}"
create_docker_proxy "${NEXUS_DOCKER_PROXY_REPO}" "${NEXUS_DOCKER_PROXY_PORT}"
create_maven_hosted "${NEXUS_MAVEN_HOSTED_REPO}"
create_maven_proxy "${NEXUS_MAVEN_PROXY_REPO}"
create_npm_hosted "${NEXUS_NPM_HOSTED_REPO}"
create_npm_proxy "${NEXUS_NPM_PROXY_REPO}"
create_ci_user

echo "Nexus bootstrap complete."
