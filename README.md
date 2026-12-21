# ReleaseLab

[![CI/CD](https://github.com/JozefKovalcin/releaselab/actions/workflows/ci.yml/badge.svg)](https://github.com/JozefKovalcin/releaselab/actions/workflows/ci.yml)
[![GHCR](https://img.shields.io/badge/GHCR-public%20image-blue?logo=github)](https://github.com/JozefKovalcin/releaselab/pkgs/container/releaselab)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

A DevOps GitOps portfolio project built around a NestJS REST API. ReleaseLab uses GitHub Actions, GitHub Container Registry (GHCR), Docker, Kubernetes (`kind`), Argo CD, and HashiCorp Vault (Kubernetes Auth + Agent Injector) to build, test, publish, and deploy immutable `sha-<commit>` images through GitOps.

## Architecture

```text
GitHub repository (main)
  └─ GitHub Actions (paths-ignore: deploy/**, docs/**, README.md)
      ├─ build          → compiled TypeScript + YAML/Kustomize validation
      ├─ test           → unit & HTTP integration tests + GitOps script tests
      ├─ publish_image  → ghcr.io/jozefkovalcin/releaselab:sha-<commit-sha>
      └─ update_gitops  → commit updating deploy/overlays/dev/kustomization.yaml
                                      │
                                 Argo CD sync (prune + selfHeal)
                                      │
                             Kubernetes (kind)
                                      ├─ Vault Agent Injector (Kubernetes Auth)
                                      │    └─ /vault/secrets/api-key (least privilege)
                                      └─ ReleaseLab API pod (non-root, read-only FS)
```

Argo CD watches `deploy/overlays/dev` directly on GitHub `main`. CI never requires Kubernetes cluster access, and commits under `deploy/**`, `docs/**`, or `README.md` do not trigger a build loop.

## Verified end-to-end

Verified on GitHub Actions, GHCR, and a local `kind` cluster (`v1.34.3`) with Argo CD (`v3.2.0`) and HashiCorp Vault (Helm + Agent Injector):

| Capability | Verified outcome | Evidence |
| --- | --- | --- |
| CI/CD & GHCR | All 4 jobs passing on real releases; public immutable `sha-<40-hex>` images published without manual auth | [Run `50794215832`](https://github.com/JozefKovalcin/releaselab/actions/runs/50794215832) (`1.0.0`), [Run `50795367568`](https://github.com/JozefKovalcin/releaselab/actions/runs/50795367568) (`1.1.0`), [GHCR package](https://github.com/JozefKovalcin/releaselab/pkgs/container/releaselab) |
| GitOps updates & loop guard | `github-actions[bot]` commits only `deploy/overlays/dev/kustomization.yaml`; zero duplicate CI runs triggered | Commits `8ec5b59`, `0cfc15c` ([logs](docs/demo.md#1-github-actions--ghcr--kustomize-commit-100)) |
| Argo CD sync & self-heal | App reaches `Synced` / `Healthy`; out-of-band `2 → 1` replica drift automatically restored in < 3 s | Screenshot below & [self-heal log](docs/demo.md#4-argo-cd-self-healing-2--1-replicas) |
| GitOps rollback | `1.1.0 → 1.0.0` rolled back through Git with no CI loop (`deploy/overlays/dev` remains pinned to `sha-3132b4c...`) | Commit `908ce04` ([rollback log](docs/demo.md#5-new-release-110--gitops-rollback-100)) |
| Vault Kubernetes Auth | `releaselab-app` role (`token_no_default_policy=true`) renders `/vault/secrets/api-key`; `403` denied on forbidden path; API returns `401` vs `201` | [Vault & API logs](docs/demo.md#3-vault-kubernetes-auth--least-privilege) |
| App & script tests | 4/4 unit & HTTP tests (including `RELEASELAB_API_KEY_FILE`), stale-build guard, idempotency, merge & rollback tests | `npm test`, `scripts/test-gitops.sh` |

![Argo CD Synced and Healthy](docs/assets/argocd-synced-healthy.png)

> This is a local learning environment, not a production deployment. Vault runs in dev mode and application data is stored in memory (resetting on pod restart).

## API

| Endpoint | Description | Authentication |
| --- | --- | --- |
| `GET /health` | Health check | None |
| `GET /version` | Application version and commit SHA | None |
| `GET /releases` | List releases | None |
| `POST /releases` | Create a release | `X-API-Key` |

```json
{
  "version": "1.2.3",
  "notes": "Release description"
}
```

Invalid requests return `400`; missing or incorrect API keys return `401`.

## Run locally

Requires Node.js 24, npm, and Bash.

```bash
cd app
npm ci
npm run build
npm test
export RELEASELAB_API_KEY="$(openssl rand -hex 32)"
npm start
```

In another terminal:

```bash
curl http://localhost:3000/health
curl http://localhost:3000/version
curl http://localhost:3000/releases
```

Local tests generate an ephemeral API key. CI requires an injected key. JUnit reports are written to `app/reports/junit.xml`.

## Delivery pipeline

| Job | Purpose |
| --- | --- |
| `build` | Compile TypeScript (`app/dist/`), validate YAML & workflow invariants, render Kustomize overlay |
| `test` | Run unit/HTTP integration tests with masked ephemeral key and isolated GitOps script tests |
| `publish_image` | Build container image from verified `dist/` and push immutable `sha-<commit-sha>` tag to GHCR on `main` |
| `update_gitops` | Commit updated `deploy/overlays/dev/kustomization.yaml` on `main` (serialized, stale-build guarded) |

Image publication and GitOps updates run only on pushes to `main`. Deployment-only and documentation commits are ignored via `paths-ignore`.

## Repository layout

```text
app/                       NestJS REST API and tests
.github/workflows/ci.yml   Primary GitHub Actions CI/CD pipeline
Dockerfile                 Multi-stage runtime image (non-root, OCI source label)
infra/                     kind cluster config and Vault Helm values / policy
deploy/                    Kubernetes base manifests and dev Kustomize overlay
argocd/                    Argo CD Application manifest
scripts/                   Bootstrap, Vault config, smoke, and GitOps automation
docs/                      Setup guide, pipeline design, demo evidence, screenshot
```

## Documentation

- [Verified release, Vault, self-heal, and rollback evidence](docs/demo.md)
- [Environment setup (`kind` + Argo CD + Vault)](docs/setup.md)
- [Pipeline design and GitOps mechanics](docs/ci-migration.md)

## Configuration checks

Run from the repository root after installing application dependencies:

```bash
node scripts/validate.mjs
for file in scripts/*.sh; do bash -n "$file"; done
kubectl kustomize deploy/overlays/dev
bash scripts/test-gitops.sh
```

The GitOps test uses isolated temporary repositories and does not push to GitHub.
