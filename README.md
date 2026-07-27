# Jenkins Docker Stack

A fully automated Jenkins setup with a controller, an inbound WebSocket agent, Docker CLI support, and Configuration-as-Code (JCasC).

## Architecture

- **jenkins-controller** — Jenkins LTS (JDK 21), JCasC, plugin bootstrap, Docker socket access
- **jenkins-agent** — Inbound agent (JDK 21) connected via WebSocket, Docker socket access
- **scripts/** — Bootstrap automation for agent secret retrieval

```
Host docker.sock
       │
       ├── jenkins-controller:8080 / :50000
       └── jenkins-agent (WebSocket inbound)
```

## Prerequisites

- Docker Engine with Compose v2
- Access to `/var/run/docker.sock` (your user must be in the host `docker` group, or run with sufficient permissions)
- Ports `8080` and `50000` available on the host

## Quick Start

```bash
chmod +x scripts/*.sh
./scripts/setup.sh
```

Open [http://localhost:8080](http://localhost:8080) and log in:

| Field    | Default    |
|----------|------------|
| Username | `admin`    |
| Password | `changeme` |

Change `JENKINS_ADMIN_PASSWORD` in `.env` before running setup in any non-local environment.

## Project Layout

```
.
├── docker-compose.yml
├── .env.example          # copy → .env (created by setup.sh)
├── controller/
│   ├── Dockerfile
│   ├── plugins.txt
│   ├── casc/jenkins.yaml
│   ├── home/             # Jenkins home (runtime, gitignored)
│   ├── ssh/              # SSH keys (runtime, gitignored)
│   └── logs/             # Jenkins logs (runtime, gitignored)
├── agent/
│   ├── Dockerfile
│   └── workspace/        # Agent workspace (runtime, gitignored)
└── scripts/
    ├── setup.sh
    ├── wait-for-jenkins.sh
    └── fetch-agent-secret.sh
```

## Environment Variables

| Variable               | Description                                      | Default        |
|------------------------|--------------------------------------------------|----------------|
| `TZ`                   | Timezone for both containers                     | `Europe/Lisbon`|
| `JENKINS_JAVA_OPTS`    | JVM options (disables setup wizard)              | see `.env.example` |
| `JENKINS_ADMIN_PASSWORD` | Admin user password                          | `changeme`     |
| `JENKINS_AGENT_SECRET` | Inbound agent secret (auto-filled by setup)      | empty          |
| `DOCKER_GID`           | Host Docker socket group ID (auto-detected)      | `999`          |
| `JENKINS_SSH_KEY_TYPE` | SSH key algorithm                                | `ed25519`      |
| `JENKINS_SSH_KEY_NAME` | SSH key file name (without path)                 | `id_ed25519`   |
| `JENKINS_SSH_KEY_COMMENT` | SSH key comment (required)                    | `jenkins@company.com` |
| `JENKINS_SSH_KEY_PASSPHRASE` | SSH key passphrase (empty = none)          | empty          |
| `JENKINS_SSH_KNOWN_HOSTS` | Git hostnames for `known_hosts` (space-separated) | `github.com gitlab.com bitbucket.org` |

## SSH key

On the first controller start, an ed25519 key pair is generated automatically if it does not already exist. Keys are stored on the host at `controller/ssh/` and mounted into the container at `/var/jenkins_home/.ssh`. Git host keys (`known_hosts`) are populated automatically via `ssh-keyscan` for the hosts listed in `JENKINS_SSH_KNOWN_HOSTS`.

View the public key (add it as a deploy key on GitHub, GitLab, etc.):

```bash
cat controller/ssh/id_ed25519.pub
```

**GitHub:** open the repository → **Settings → Deploy keys → Add deploy key**, paste the public key, and enable read access.

Configure the key comment and optional passphrase via the `JENKINS_SSH_*` variables in `.env`. An empty passphrase is the default for unattended Git access; use a passphrase in environments where that trade-off is not acceptable.

The same SSH directory is mounted read-only on `jenkins-agent`, so Pipeline checkouts on agents use the same key.

Back up `controller/ssh/` together with `controller/home/` — the private key is gitignored and will not be committed.

## Manual Operations

### Start / stop

```bash
docker compose up -d
docker compose down
```

### Re-fetch agent secret

If the agent shows as offline after a controller reset:

```bash
./scripts/fetch-agent-secret.sh
docker compose up -d jenkins-agent
```

You can also copy the secret manually from **Manage Jenkins → Nodes → docker-agent**.

### Backup

Back up `controller/home/` and `controller/ssh/` to preserve jobs, credentials, plugin state, and SSH keys.

## Example Pipeline

Create a **Pipeline** job with:

```groovy
pipeline {
  agent { label 'docker-agent' }
  stages {
    stage('Verify') {
      steps {
        sh 'docker version'
        sh 'java -version'
      }
    }
  }
}
```

## Security Notes

- Mounting `/var/run/docker.sock` gives containers effective root access on the host. Restrict who can run builds and access Jenkins.
- Change the default admin password before exposing port `8080` beyond localhost.
- The default authorization strategy allows any logged-in user full access. Harden this for shared or production use.

## Troubleshooting

### Agent stays offline

1. Check logs: `docker compose logs jenkins-agent`
2. Re-fetch the secret: `./scripts/fetch-agent-secret.sh && docker compose up -d jenkins-agent`
3. Confirm the node exists: **Manage Jenkins → Nodes → docker-agent**

### `permission denied` on Docker commands inside Jenkins

The host Docker socket GID must match `DOCKER_GID` in `.env`. Re-run setup or update the value:

```bash
stat -c '%g' /var/run/docker.sock
```

Then rebuild: `docker compose build && docker compose up -d`

### First boot is slow

On the first start, Jenkins installs plugins from `controller/plugins.txt`. This can take several minutes. The healthcheck allows up to 120 seconds before counting retries.

### JCasC not applied

Ensure `controller/home/casc/jenkins.yaml` exists (copied from `ref/` on first boot). Check controller logs:

```bash
docker compose logs jenkins-controller
```

## License

Use and modify freely for your environment.
