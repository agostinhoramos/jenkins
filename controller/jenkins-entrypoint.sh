#!/usr/bin/env bash
set -euo pipefail

SSH_DIR="/var/jenkins_home/.ssh"
KEY_NAME="${JENKINS_SSH_KEY_NAME:-id_ed25519}"
KEY="${SSH_DIR}/${KEY_NAME}"
KEY_TYPE="${JENKINS_SSH_KEY_TYPE:-ed25519}"
KEY_COMMENT="${JENKINS_SSH_KEY_COMMENT:-}"
KEY_PASSPHRASE="${JENKINS_SSH_KEY_PASSPHRASE:-}"

if [ -z "${KEY_COMMENT}" ]; then
  echo "ERROR: JENKINS_SSH_KEY_COMMENT must be set in .env" >&2
  exit 1
fi

mkdir -p "${SSH_DIR}"
chmod 700 "${SSH_DIR}"

if [ ! -f "${KEY}" ]; then
  ssh-keygen \
    -t "${KEY_TYPE}" \
    -C "${KEY_COMMENT}" \
    -f "${KEY}" \
    -N "${KEY_PASSPHRASE}"
  chmod 600 "${KEY}"
  chmod 644 "${KEY}.pub"
  echo "Generated SSH key at ${KEY}"
fi

KNOWN_HOSTS="${SSH_DIR}/known_hosts"
SSH_KNOWN_HOSTS="${JENKINS_SSH_KNOWN_HOSTS:-github.com gitlab.com bitbucket.org}"

for host in ${SSH_KNOWN_HOSTS}; do
  if [ ! -f "${KNOWN_HOSTS}" ] || ! grep -q "${host}" "${KNOWN_HOSTS}" 2>/dev/null; then
    ssh-keyscan -H "${host}" >> "${KNOWN_HOSTS}" 2>/dev/null || true
    echo "Added ${host} to known_hosts"
  fi
done

if [ -f "${KNOWN_HOSTS}" ]; then
  chmod 644 "${KNOWN_HOSTS}"
fi

exec /usr/local/bin/jenkins.sh "$@"
