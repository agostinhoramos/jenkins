# Jenkins agent — Node.js dedicated (`nodejs-agent`)

Pipelines that run **lint, typecheck, and Jest** (Node.js toolchains) should use the agent label **`nodejs-agent`**.

Docker pipelines (Buildx + push to Nexus) continue on **`docker-agent`**. Both agents live in the same [`docker-compose.yml`](../docker-compose.yml).

---

## Stack layout

```text
.
├── docker-compose.yml           ← nodejs-agent service
├── Dockerfile.nodejs-agent      ← Node.js 20 inbound agent image
├── .env                         ← JENKINS_NODEJS_AGENT_SECRET
├── agent/
│   ├── Dockerfile               ← docker-agent (Buildx + Docker CLI)
│   └── nodejs-workspace/        ← nodejs-agent workspace (runtime)
└── controller/casc/jenkins.yaml ← JCasC node definition
```

Do **not** create a separate Compose file. Do **not** install Node.js on `docker-agent`.

---

## 1. Check if the agent already exists

On the CI host:

```bash
cd /path/to/jenkins

# Service in compose?
grep -E '^  nodejs-agent:' docker-compose.yml && echo 'nodejs-agent service defined' || echo 'missing — see section 2'

# Container running?
docker compose ps nodejs-agent

# Toolchain (if up)
docker compose exec nodejs-agent sh -c 'node --version && npm --version && git --version'
```

In Jenkins: **Manage Jenkins → Nodes** — node **`nodejs-agent`** should be online.

If the service, container, and node exist with Node 20.x, re-run the quality job.

---

## 2. Components (already in this repository)

### `Dockerfile.nodejs-agent`

Based on `jenkins/inbound-agent:latest-jdk21` with Node.js 20, npm, and git.

### Compose service

| Setting | Value |
|---------|--------|
| Container | `nodejs-agent` |
| Jenkins name | `nodejs-agent` |
| Label | `nodejs-agent` |
| WebSocket | enabled |
| Workspace | `./agent/nodejs-workspace` |
| SSH keys | `./controller/ssh` (read-only, shared with docker-agent) |

### Environment (`.env`)

```bash
JENKINS_NODEJS_AGENT_SECRET=<auto-filled by setup or from Jenkins UI>
```

---

## 3. Start or refresh the agent

Full stack:

```bash
chmod +x scripts/*.sh
./scripts/setup.sh
```

Or only the Node.js agent (controller must already be running):

```bash
docker compose build nodejs-agent
./scripts/fetch-agent-secret.sh nodejs-agent JENKINS_NODEJS_AGENT_SECRET
docker compose up -d nodejs-agent
./scripts/verify-nodejs-agent.sh

docker compose logs -f nodejs-agent
# Expect: Connected / node online in Jenkins
```

---

## 4. Pipeline usage

Declare the label in the Jenkinsfile:

```groovy
pipeline {
  agent { label 'nodejs-agent' }
  stages {
    stage('Verify Toolchain') {
      steps {
        sh 'node --version && npm --version && git --version'
      }
    }
    stage('Test') {
      steps {
        sh 'npm ci && npm test'
      }
    }
  }
}
```

Registry / Docker jobs keep **`docker-agent`**:

```groovy
agent { label 'docker-agent' }
```

---

## 5. Validate

1. **Manage Jenkins → Nodes** — `nodejs-agent` online (green)
2. Run a pipeline with `agent { label 'nodejs-agent' }`
3. Console output should show:
   - `Running on nodejs-agent in /home/jenkins/agent/workspace/...`
   - `node v20.x.x`, `npm`, `git` in toolchain stages

---

## Agent roles in this stack

| Compose service | Container | Jenkins label | Use |
|-----------------|-----------|---------------|-----|
| `jenkins-agent` | `jenkins-agent` | `docker-agent` | Buildx, Docker push (Nexus :8082) |
| **`nodejs-agent`** | **`nodejs-agent`** | **`nodejs-agent`** | Node.js lint, typecheck, unit tests |
| `jenkins-controller` | `jenkins-controller` | — | Jenkins UI |
| `nexus` | `nexus` | — | Artifact repository |

---

## What to avoid

| Avoid | Reason |
|-------|--------|
| Separate Compose file for Node | Duplicates the stack; extend this `docker-compose.yml` |
| Node.js on `docker-agent` | Mixes Docker builds with npm; bloated image |
| `agent any` in Node quality jobs | Job may run on an agent without Node |
| `docker.image('node:20').inside { }` | Bypasses the dedicated agent pattern |

---

## Related documentation

- [docker-buildx.md](docker-buildx.md) — Buildx and Nexus on `docker-agent`
- [nexus-repository.md](nexus-repository.md) — Docker registry on port 8082
- [README.md](README.md) — Remote agent installation patterns
