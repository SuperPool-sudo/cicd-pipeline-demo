# CI/CD pipeline: test → build → staging → approve → production

A complete delivery pipeline for a containerized app, implemented **twice** — in **GitHub Actions** and **GitLab CI** — with the same flow:

```mermaid
flowchart LR
    PR[Pull / Merge request] --> T[Lint + tests<br/>real Postgres & Redis]
    M[Merge to main] --> T2[Lint + tests] --> B[Build image<br/>tag = commit SHA<br/>layer cache]
    B --> S[Deploy to staging<br/>healthcheck + smoke test]
    S --> A{Manual approve}
    A --> P[Deploy to production<br/>healthcheck + smoke test]
    P -. unhealthy .-> R[Automatic rollback<br/>to previous image]
```

## Features

- **Tests against real services** — PostgreSQL and Redis run as CI service containers, not mocks.
- **Immutable images** — every build is tagged with the commit SHA, so any version can be redeployed exactly.
- **Build cache** — GitHub Actions cache / `--cache-from` in GitLab: rebuilds take seconds when only code changes.
- **Staging first, production on approval** — GitHub Environments with required reviewers / GitLab `when: manual`.
- **Safe deploys** — `deploy/deploy.sh` waits for the container healthcheck; if the new version is unhealthy it **rolls back automatically** and fails the job.
- **One-click rollback** — GitHub: *Actions → Rollback → Run workflow*; GitLab: *Environments → Rollback*.
- **No parallel deploys** — `concurrency` / `resource_group` per environment.
- **Secrets per environment** — staging and production use different servers and keys; nothing in the repo.
- **Injection-safe inputs** — workflow inputs are validated before reaching the shell.

## Repository layout

```
.
├── app/                         # demo FastAPI app
├── tests/                       # integration tests
├── Dockerfile                   # multi-stage, non-root, HEALTHCHECK
├── .github/workflows/
│   ├── ci-cd.yml                # main pipeline
│   ├── deploy.yml               # reusable deploy job
│   └── rollback.yml             # manual rollback
├── .gitlab-ci.yml               # same pipeline for GitLab
└── deploy/
    ├── docker-compose.yml       # what runs on the server
    └── deploy.sh                # pull → restart → healthcheck → rollback
```

## Setup

### 1. Server (once per environment)

```bash
sudo mkdir -p /opt/app && sudo chown $USER /opt/app
# copy deploy/docker-compose.yml to /opt/app and create /opt/app/.env:
#   POSTGRES_USER=app
#   POSTGRES_PASSWORD=<strong password>
#   POSTGRES_DB=app
#   APP_IMAGE=            # filled by the pipeline
# log in to the registry once (token with read:packages / read_registry):
docker login ghcr.io       # or your GitLab registry
```

Create a dedicated deploy user with an SSH key that can only run Docker in `/opt/app`.

### 2a. GitHub Actions

*Settings → Environments*: create `staging` and `production` (add **Required reviewers** to `production`). In each environment add:

| Secret | Value |
|---|---|
| `SSH_HOST` | server IP / hostname |
| `SSH_USER` | deploy user |
| `SSH_PRIVATE_KEY` | private key of the deploy user |
| `SSH_KNOWN_HOSTS` | output of `ssh-keyscan <host>` (no blind trust) |

Then set the repository variable `DEPLOY_ENABLED=true` (*Settings → Secrets and variables → Actions → Variables*) — until then the pipeline only tests and builds.

Optional environment variable `APP_URL` (e.g. `https://staging.example.com`) enables the smoke test.

### 2b. GitLab CI

*Settings → CI/CD → Variables*, scoped to `staging` / `production`: the same `SSH_HOST`, `SSH_USER`, `SSH_PRIVATE_KEY` (File), `SSH_KNOWN_HOSTS` (File), `APP_URL`. The `build` job needs a runner with Docker-in-Docker (privileged).

## Run tests locally

```bash
docker run -d --name pg -e POSTGRES_USER=app -e POSTGRES_PASSWORD=app -e POSTGRES_DB=app -p 5432:5432 postgres:16-alpine
docker run -d --name rd -p 6379:6379 redis:7-alpine
export DATABASE_URL=postgresql://app:app@localhost:5432/app REDIS_URL=redis://localhost:6379/0
pip install -r requirements.txt -r requirements-dev.txt
pytest -q
```
