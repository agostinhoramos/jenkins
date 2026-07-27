# Nexus Repository

This stack uses **Sonatype Nexus Repository OSS** as the central artifact manager: Docker images, Maven dependencies, and npm packages.

## Overview

| Component | Port | Purpose |
|-----------|------|---------|
| Nexus UI | `8081` | Web administration, Maven/npm HTTP endpoints |
| Docker hosted (`docker-hosted`) | `8082` | Push/pull CI-built images |
| Docker proxy (`docker-hub`) | `8083` | Cached pulls from Docker Hub |
| Maven hosted (`maven-releases`) | — | Internal release artifacts |
| Maven proxy (`maven-central`) | — | Cached Maven Central |
| npm hosted (`npm-internal`) | — | Internal npm packages |
| npm proxy (`npm-proxy`) | — | Cached registry.npmjs.org |

All services are defined in [`docker-compose.yml`](../docker-compose.yml). Repositories and the CI user are created automatically by [`scripts/bootstrap-nexus.sh`](../scripts/bootstrap-nexus.sh).

## Quick start

After `./scripts/setup.sh`:

| Service | URL | Credentials |
|---------|-----|-------------|
| Nexus UI | http://localhost:8081 | `admin` / `NEXUS_ADMIN_PASSWORD` |
| Docker push | `localhost:8082` | `REGISTRY_USER` / `REGISTRY_PASSWORD` |
| Docker Hub cache | `localhost:8083` | same CI user (pull) |

Verify:

```bash
./scripts/verify-nexus.sh
```

## Host prerequisite (Docker)

Because Jenkins uses the **host** Docker socket, push and pull must target **`localhost:8082`** (not the Compose service name `nexus`).

Add Nexus Docker connectors to the host insecure registries list:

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

Run `./scripts/check-docker-insecure-registry.sh` to verify.

## Jenkins integration

JCasC creates:

| Item | Value |
|------|-------|
| Credential ID | `docker-registry-credentials` |
| Username | `REGISTRY_USER` (default `jenkins`) |
| Password | `REGISTRY_PASSWORD` |
| Global env | `DOCKER_REGISTRY=localhost:8082` |
| Global env | `NEXUS_URL=http://localhost:8081` |

### Docker Pipeline example

```groovy
pipeline {
  agent { label 'docker-agent' }
  environment {
    IMAGE = "${env.DOCKER_REGISTRY}/myapp:${env.BUILD_NUMBER}"
  }
  stages {
    stage('Push') {
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'docker-registry-credentials',
          usernameVariable: 'REG_USER',
          passwordVariable: 'REG_PASS'
        )]) {
          sh '''
            echo "$REG_PASS" | docker login "$DOCKER_REGISTRY" -u "$REG_USER" --password-stdin
            docker build -t "$IMAGE" .
            docker push "$IMAGE"
          '''
        }
      }
    }
  }
}
```

### Maven settings (reference)

Add to `settings.xml` or Pipeline:

```xml
<mirror>
  <id>nexus</id>
  <mirrorOf>*</mirrorOf>
  <url>http://localhost:8081/repository/maven-central/</url>
</mirror>
```

Deploy releases to: `http://localhost:8081/repository/maven-releases/`

### npm (reference)

```bash
npm config set registry http://localhost:8081/repository/npm-proxy/
# publish internal packages to:
# http://localhost:8081/repository/npm-internal/
```

## Environment variables

| Variable | Description | Default |
|----------|-------------|---------|
| `NEXUS_PORT` | Nexus UI port | `8081` |
| `NEXUS_DOCKER_PORT` | Docker hosted connector | `8082` |
| `NEXUS_DOCKER_PROXY_PORT` | Docker Hub proxy connector | `8083` |
| `NEXUS_URL` | Base URL for Maven/npm | `http://localhost:8081` |
| `NEXUS_ADMIN_PASSWORD` | Nexus admin password | `changeme` |
| `DOCKER_REGISTRY` | Docker push target | `localhost:8082` |
| `REGISTRY_USER` | CI user for Docker/Maven/npm | `jenkins` |
| `REGISTRY_PASSWORD` | CI user password | `changeme` |

Repository names are configurable via `NEXUS_DOCKER_REPO`, `NEXUS_MAVEN_HOSTED_REPO`, etc. in `.env`.

## Backup

Back up `nexus/data/` together with `controller/home/` and `controller/ssh/`. Nexus stores all blob data under this volume.

## Troubleshooting

### Nexus slow to start

First boot can take 2–3 minutes. The healthcheck allows 180 seconds before counting retries. Check logs:

```bash
docker compose logs nexus
```

### Docker push denied

1. Confirm `docker login localhost:8082` works with CI credentials.
2. Check insecure-registries (see above).
3. Re-run bootstrap: `./scripts/bootstrap-nexus.sh`

### Repository missing after upgrade

Re-run `./scripts/bootstrap-nexus.sh` — it is idempotent and skips existing repositories.

### Permission errors on `nexus/data`

Nexus runs as uid `200`. Fix ownership:

```bash
sudo chown -R 200:200 nexus/data
```

## Related files

- [`scripts/bootstrap-nexus.sh`](../scripts/bootstrap-nexus.sh) — repository and user bootstrap
- [`scripts/verify-nexus.sh`](../scripts/verify-nexus.sh) — post-setup verification
- [`docs/docker-buildx.md`](docker-buildx.md) — Buildx + registry cache pipelines

## Migration from Docker Registry v3

The legacy `registry:3` service and `registry/` data directory are removed automatically by [`scripts/remove-legacy-registry.sh`](../scripts/remove-legacy-registry.sh) during setup (also run manually before migrating).

For a full AI-agent or manual migration checklist, see [prompt-migrate-to-nexus.md](prompt-migrate-to-nexus.md).

Images from the old registry are **not** migrated to Nexus. Re-run CI pipelines to push to `localhost:8082`, or use `skopeo copy` manually. Update any hardcoded `localhost:5000` references to `DOCKER_REGISTRY` (`localhost:8082`).
