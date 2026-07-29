# Jenkins Docker Stack

A fully automated Jenkins setup with a controller, an inbound WebSocket agent, Docker CLI support, and Configuration-as-Code (JCasC).

## Architecture

- **jenkins-controller** — Jenkins LTS (JDK 21), JCasC, plugin bootstrap, Docker socket access
- **jenkins-agent** (`docker-agent`) — Inbound agent (JDK 21) with Docker CLI, **Buildx**, WebSocket, Docker socket access
- **nodejs-agent** — Inbound agent (JDK 21) with **Node.js 20**, npm, git; WebSocket (UI quality pipelines)
- **nexus** — Sonatype Nexus Repository OSS (Docker, Maven, npm) on ports `8081`–`8083`
- **scripts/** — Bootstrap automation for Nexus, agent secret, and Buildx verification

```
Host docker.sock
       │
       ├── jenkins-controller:8080 / :50000
       ├── jenkins-agent / docker-agent (WebSocket, Docker + Buildx)
       ├── nodejs-agent (WebSocket, Node.js 20)
       └── nexus:8081 (UI) / :8082 (Docker push) / :8083 (Docker Hub proxy)
```

## Prerequisites

- Docker Engine with Compose v2
- Access to `/var/run/docker.sock` (your user must be in the host `docker` group, or run with sufficient permissions)
- Ports `8080`, `50000`, `8081`, `8082`, and `8083` available on the host
- ~2–4 GB RAM available for Nexus (first boot is slow)
- Host Docker configured for Nexus Docker connectors (see [Nexus Repository](#nexus-repository))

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
├── Dockerfile.nodejs-agent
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
│   ├── agent-entrypoint.sh
│   ├── docker-config/    # Buildx builder state (runtime, gitignored)
│   ├── workspace/        # docker-agent workspace (runtime, gitignored)
│   └── nodejs-workspace/ # nodejs-agent workspace (runtime, gitignored)
├── nexus/
│   └── data/             # Nexus blob store (runtime, gitignored)
└── scripts/
    ├── setup.sh
    ├── wait-for-jenkins.sh
    ├── fetch-agent-secret.sh
    ├── bootstrap-nexus.sh
    ├── remove-legacy-registry.sh
    ├── verify-nexus.sh
    ├── verify-buildx.sh
    ├── verify-nodejs-agent.sh
    └── check-docker-insecure-registry.sh
├── docs/
│   ├── README.md         # Remote agent installation
│   ├── nodejs-agent.md   # Node.js dedicated agent
│   ├── nexus-repository.md
│   └── docker-buildx.md  # Buildx pipelines and registry cache
```

## Environment Variables

| Variable               | Description                                      | Default        |
|------------------------|--------------------------------------------------|----------------|
| `TZ`                   | Timezone for both containers                     | `Europe/Lisbon`|
| `JENKINS_JAVA_OPTS`    | JVM options (disables setup wizard)              | see `.env.example` |
| `JENKINS_ADMIN_PASSWORD` | Admin user password                          | `changeme`     |
| `JENKINS_AGENT_SECRET` | Inbound secret for `docker-agent` (auto-filled)    | empty          |
| `JENKINS_NODEJS_AGENT_SECRET` | Inbound secret for `nodejs-agent` (auto-filled) | empty          |
| `DOCKER_GID`           | Host Docker socket group ID (auto-detected)      | `999`          |
| `JENKINS_SSH_KEY_TYPE` | SSH key algorithm                                | `ed25519`      |
| `JENKINS_SSH_KEY_NAME` | SSH key file name (without path)                 | `id_ed25519`   |
| `JENKINS_SSH_KEY_COMMENT` | SSH key comment (required)                    | `jenkins@company.com` |
| `JENKINS_SSH_KEY_PASSPHRASE` | SSH key passphrase (empty = none)          | empty          |
| `JENKINS_SSH_KNOWN_HOSTS` | Git hostnames for `known_hosts` (space-separated) | `github.com gitlab.com bitbucket.org` |
| `NEXUS_PORT`             | Nexus UI port                                    | `8081`         |
| `NEXUS_DOCKER_PORT`      | Docker hosted connector (push target)              | `8082`         |
| `NEXUS_DOCKER_PROXY_PORT`| Docker Hub proxy connector                       | `8083`         |
| `NEXUS_URL`              | Nexus base URL (Maven/npm)                         | `http://localhost:8081` |
| `NEXUS_ADMIN_PASSWORD`   | Nexus admin password                               | `changeme`     |
| `DOCKER_REGISTRY`        | Docker push/pull address (hosted connector)        | `localhost:8082` |
| `REGISTRY_USER`          | CI user for Docker/Maven/npm                       | `jenkins`      |
| `REGISTRY_PASSWORD`      | CI user password                                   | `changeme`     |
| `BUILDX_BUILDER`         | Buildx builder name bootstrapped on the agent    | `jenkins-ci`   |

## Docker Buildx

The agent image includes Docker CLI, **Docker Compose** (`docker compose`), and Buildx. The configured builder (default `jenkins-ci`) is bootstrapped on start. Use Buildx in Pipelines for BuildKit features, multi-stage builds, and registry layer cache.

Full setup, cache behaviour, and troubleshooting: **[docs/docker-buildx.md](docs/docker-buildx.md)**.

Verify Buildx after setup:

```bash
./scripts/verify-buildx.sh
```

## Node.js agent

UI quality pipelines (lint, typecheck, Jest) run on **`nodejs-agent`** (Node.js 20). Docker/Buildx jobs stay on **`docker-agent`**.

Full setup and pipeline examples: **[docs/nodejs-agent.md](docs/nodejs-agent.md)**.

```bash
./scripts/verify-nodejs-agent.sh
```

## Nexus Repository

The stack includes **Sonatype Nexus Repository OSS** with automated bootstrap for Docker, Maven, and npm repositories. Data is stored in `nexus/data/`.

| Connector | Port | Use |
|-----------|------|-----|
| UI | `8081` | Administration, Maven/npm HTTP |
| Docker hosted | `8082` | CI image push/pull (`DOCKER_REGISTRY`) |
| Docker Hub proxy | `8083` | Cached public image pulls |

Full setup, Maven/npm URLs, and troubleshooting: **[docs/nexus-repository.md](docs/nexus-repository.md)**. Migration prompt: **[docs/prompt-migrate-to-nexus.md](docs/prompt-migrate-to-nexus.md)**.

Because Jenkins uses the **host** Docker socket, push and pull must target **`localhost:8082`** (not the Compose service name `nexus`).

### Host prerequisite

Add Nexus Docker connectors to the host insecure registries list (HTTP only):

```json
{
  "insecure-registries": [
    "localhost:8082",
    "127.0.0.1:8082",
    "localhost:8083",
    "127.0.0.1:8083"
  ]
}
```

Save as `/etc/docker/daemon.json`, then restart Docker:

```bash
sudo systemctl restart docker
```

Run `./scripts/check-docker-insecure-registry.sh` to verify the configuration.

### Verify Nexus

```bash
./scripts/verify-nexus.sh
curl -u admin:changeme http://localhost:8081/service/rest/v1/status
docker login localhost:8082 -u jenkins -p changeme
```

### Jenkins credentials

JCasC creates a global credential **`docker-registry-credentials`** (username/password from `REGISTRY_USER` / `REGISTRY_PASSWORD`). Global environment variables **`DOCKER_REGISTRY`** and **`NEXUS_URL`** are available in all Pipelines.

### Example Pipeline (buildx, cache, and push)

```groovy
pipeline {
  agent { label 'docker-agent' }
  environment {
    IMAGE_NAME = 'myapp'
    IMAGE = "${env.DOCKER_REGISTRY}/${env.IMAGE_NAME}:${env.BUILD_NUMBER}"
    CACHE_REF = "${env.DOCKER_REGISTRY}/${env.IMAGE_NAME}:latest"
  }
  stages {
    stage('Build and push') {
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'docker-registry-credentials',
          usernameVariable: 'REG_USER',
          passwordVariable: 'REG_PASS'
        )]) {
          sh '''
            echo "$REG_PASS" | docker login "$DOCKER_REGISTRY" -u "$REG_USER" --password-stdin
            docker pull "$CACHE_REF" || true
            docker buildx build \
              --builder "${BUILDX_BUILDER:-jenkins-ci}" \
              --cache-from "type=registry,ref=$CACHE_REF" \
              --build-arg BUILDKIT_INLINE_CACHE=1 \
              --load \
              -t "$IMAGE" \
              -t "${DOCKER_REGISTRY}/${IMAGE_NAME}:latest" \
              .
            docker push "$IMAGE"
            docker push "${DOCKER_REGISTRY}/${IMAGE_NAME}:latest"
          '''
        }
      }
    }
  }
}
```

Back up `nexus/data/` together with Jenkins data if you need to preserve pushed images.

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

Back up `controller/home/`, `controller/ssh/`, and `nexus/data/` to preserve jobs, credentials, SSH keys, and Nexus artifacts.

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

### Registry push fails (HTTP / insecure)

Ensure `/etc/docker/daemon.json` lists `localhost:8082` and `localhost:8083` under `insecure-registries` and Docker has been restarted. Run `./scripts/check-docker-insecure-registry.sh`.

### Nexus not healthy

First boot can take 2–3 minutes. Check logs: `docker compose logs nexus`. Re-run bootstrap: `./scripts/bootstrap-nexus.sh`.

### Buildx missing or builder not found

Rebuild the agent and verify:

```bash
docker compose build jenkins-agent && docker compose up -d jenkins-agent
./scripts/verify-buildx.sh
```

See [docs/docker-buildx.md](docs/docker-buildx.md) for BuildKit cache mounts and multi-stage build errors.

### JCasC not applied

Ensure `controller/home/casc/jenkins.yaml` exists (copied from `ref/` on first boot). Check controller logs:

```bash
docker compose logs jenkins-controller
```

## License

Use and modify freely for your environment.
