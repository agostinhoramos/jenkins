# Docker Buildx on Jenkins agents

This document describes how this stack supports **Docker Buildx** pipelines: multi-stage builds, registry layer cache, and push to Nexus Docker hosted. The agent image installs Buildx and bootstraps a named builder at container start.

## Overview

| Component | Purpose |
|-----------|---------|
| Jenkins controller | Runs Pipeline jobs from SCM |
| Jenkins agent (`docker-agent`) | Executes `docker buildx build` and pushes to Nexus |
| Docker Engine + **buildx** | BuildKit builds; multi-stage Dockerfiles can target specific stages |
| Nexus Docker hosted (`localhost:8082`) | Stores images for layer cache and deployment |
| Jenkins credential `docker-registry-credentials` | Username/password for Docker login |

All of the above are defined in [`docker-compose.yml`](../docker-compose.yml) in this repository. See [nexus-repository.md](nexus-repository.md) for full Nexus setup.

## Quick start

1. Start the full stack (Nexus, controller, agent):

```bash
cd /path/to/jenkins
chmod +x scripts/*.sh
./scripts/setup.sh
```

2. Confirm services are healthy:

```bash
docker compose ps
./scripts/verify-nexus.sh
./scripts/verify-buildx.sh
```

3. Create a **Pipeline** job in Jenkins:
   - Pipeline from SCM → Git repo → branch
   - Script path: `Jenkinsfile`
   - Agent label must match a node with Docker + buildx (e.g. `docker-agent`)

See also: [Installing agents on other machines](README.md) if you add remote build agents.

## Expected services (Jenkins docker-compose)

| Service | Purpose | Expected |
|---------|---------|----------|
| Jenkins controller | UI and pipeline orchestration | Web UI at `:8080` |
| Jenkins agent | Label `docker-agent`; runs `docker buildx build` | Connected to controller |
| Nexus Docker hosted | `localhost:8082` — image cache and push target | `sonatype/nexus3` |

Typical pipelines push to `${DOCKER_REGISTRY}/<image>:latest` and use that tag for `--cache-from`.

### Insecure registry (required)

The Jenkins agent uses the **host** Docker socket. Push/pull to `http://localhost:8082` requires TLS to be disabled for that connector on the **host**.

Add to `/etc/docker/daemon.json` on the CI host:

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

Restart Docker:

```bash
sudo systemctl restart docker
```

Verify with:

```bash
./scripts/check-docker-insecure-registry.sh
```

Remote agents that push to this registry need the same setting for the controller's IP/hostname (see [docs/README.md](README.md)).

## Jenkins agent setup

Most agent requirements are **automated** by this repository:

| Requirement | How it is handled |
|-------------|-------------------|
| Docker CLI | Installed in [`agent/Dockerfile`](../agent/Dockerfile) |
| Docker Compose | `docker-compose-plugin` in agent image (`docker compose`) |
| Docker Buildx | `docker-buildx-plugin` in agent image |
| Buildx builder (default `jenkins-ci`) | Bootstrapped by [`agent/agent-entrypoint.sh`](../agent/agent-entrypoint.sh) on agent start |
| Docker socket | Mounted from host in [`docker-compose.yml`](../docker-compose.yml) |
| Registry credentials | JCasC credential `docker-registry-credentials` |
| Builder persistence | `./agent/docker-config` mounted to `/home/jenkins/.docker` |

Configure the builder name via `.env`:

```env
BUILDX_BUILDER=jenkins-ci
```

### Manual verification

```bash
docker exec jenkins-agent docker compose version
docker exec jenkins-agent docker buildx version
docker exec jenkins-agent docker buildx ls
./scripts/verify-buildx.sh
```

### Local build test

From your application repository (adjust paths and image name):

```bash
export IMAGE=myapp
export DOCKERFILE=Dockerfile
export BUILD_CONTEXT=.

docker pull "localhost:8082/${IMAGE}:latest" || true
docker exec jenkins-agent docker buildx build \
  --builder "${BUILDX_BUILDER:-jenkins-ci}" \
  --file "${DOCKERFILE}" \
  --cache-from "type=registry,ref=localhost:8082/${IMAGE}:latest" \
  --build-arg BUILDKIT_INLINE_CACHE=1 \
  --load \
  -t "${IMAGE}:test" \
  "${BUILD_CONTEXT}"
```

## Jenkins credential

JCasC creates a global credential automatically (no manual step required):

| Field | Value |
|-------|-------|
| ID | `docker-registry-credentials` |
| Type | Username with password |
| Username | `REGISTRY_USER` from `.env` (default `jenkins`) |
| Password | `REGISTRY_PASSWORD` from `.env` |

Example usage in a Pipeline push stage:

```groovy
docker.withRegistry("http://${env.DOCKER_REGISTRY}", 'docker-registry-credentials') { ... }
```

## Typical buildx pipeline pattern

1. `docker pull ${DOCKER_REGISTRY}/<image>:latest` — warm layer cache (ignore failure on first run)
2. `docker buildx build ... --load` — build with BuildKit (optionally `--target <stage>` for multi-stage Dockerfiles)
3. Tag `<image>:${BUILD_NUMBER}` and `<image>:latest`
4. Push both tags to `${DOCKER_REGISTRY}/<image>`

Buildx and the configured builder are pre-installed on the agent. Remote agents must install **docker-buildx-plugin** themselves.

## Registry cache behaviour

| Build type | Expected behaviour |
|------------|-------------------|
| First build (cold cache) | Full build; duration depends on base image and dependencies |
| Rebuild, dependency layers unchanged | Most layers cached from `${DOCKER_REGISTRY}/<image>:latest` |
| Rebuild after dependency change | Affected layers rebuild; subsequent builds cache again |

Push `latest` after each successful pipeline run so the next build can use `--cache-from`.

## Troubleshooting

### `BuildKit is enabled but the buildx component is missing`

Buildx is not installed on the agent. Rebuild the agent image:

```bash
docker compose build jenkins-agent && docker compose up -d jenkins-agent
./scripts/verify-buildx.sh
```

### `denied: requested access to the resource is denied` on push

- Check `docker-registry-credentials` in Jenkins (**Manage Jenkins → Credentials**)
- Confirm `insecure-registries` includes `localhost:8082` on the host
- Test manually: `docker login localhost:8082 -u jenkins -p changeme`

### `failed to solve: ... RUN --mount=type=cache`

BuildKit is not active. Use `docker buildx build`, not legacy `docker build` with `DOCKER_BUILDKIT=1` on an agent without the buildx plugin.

### Multi-stage Dockerfile builds the wrong stage

Use `docker buildx build --target <stage>` to select a specific stage. Legacy builders may not honour BuildKit stage selection reliably.

### Agent stays offline

See the main [README.md](../README.md) troubleshooting section and [docs/README.md](README.md) for remote agent setup.

## Related files

- [`docker-compose.yml`](../docker-compose.yml) — controller, agent, Nexus
- [`docs/nexus-repository.md`](nexus-repository.md) — Nexus setup and Maven/npm
- [`agent/Dockerfile`](../agent/Dockerfile) — Docker CLI + Buildx
- [`agent/agent-entrypoint.sh`](../agent/agent-entrypoint.sh) — builder bootstrap
- [`controller/casc/jenkins.yaml`](../controller/casc/jenkins.yaml) — credentials and global env
- [`scripts/verify-buildx.sh`](../scripts/verify-buildx.sh) — post-setup Buildx check
