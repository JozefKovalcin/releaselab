# ReleaseLab

A DevOps GitOps portfolio project built around a small NestJS REST API. ReleaseLab uses GitHub Actions, GitHub Container Registry (GHCR), Docker, Kubernetes (`kind`), Argo CD, and HashiCorp Vault (Kubernetes Auth + Agent Injector) to build, test, publish, and deploy immutable, commit-SHA-tagged images through GitOps.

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

Argo CD watches `deploy/overlays/dev` directly on GitHub `main`. CI never needs access to the Kubernetes cluster, and commits under `deploy/**`, `docs/**`, or `README.md` do not trigger a build loop.

## Project status

End-to-end verified on GitHub Actions, GHCR, and a local `kind` cluster (`v1.34.3`) with Argo CD (`v3.2.0`) and Vault (Helm + Agent Injector):

- REST API with input validation, file/env API key auth (`RELEASELAB_API_KEY_FILE` / `RELEASELAB_API_KEY`), and in-memory storage.
- Unit and HTTP integration tests (4/4 passing), including rejected unauthorized writes (`401`) and Vault-injected secret file loading.
- [GitHub Actions CI/CD pipeline](https://github.com/JozefKovalcin/releaselab/actions/workflows/ci.yml) passing all four jobs (`build`, `test`, `publish_image`, `update_gitops`) on real releases ([run `50794215832`](https://github.com/JozefKovalcin/releaselab/actions/runs/50794215832) for `1.0.0`, [run `50795367568`](https://github.com/JozefKovalcin/releaselab/actions/runs/50795367568) for `1.1.0`).
- Public immutable container images published to [GHCR (`ghcr.io/jozefkovalcin/releaselab`)](https://github.com/JozefKovalcin/releaselab/pkgs/container/releaselab) with `sha-<40-hex-commit>` tags.
- Automated Kustomize overlay updates by `github-actions[bot]` with stale-build protection, concurrency serialization, and verified `paths-ignore` loop prevention.
- Argo CD synchronization (`Synced` / `Healthy`), automatic self-healing (`2 → 1` replicas in under 3 seconds), and GitOps rollback (`1.1.0 → 1.0.0`).
- Vault Kubernetes Auth (`releaselab-app` ServiceAccount role, `token_no_default_policy=true`) injecting `secret/data/releaselab/runtime` via Agent Injector, with denied access (`403 permission denied`) verified on `secret/data/releaselab/forbidden`.

![Argo CD Synced and Healthy](docs/assets/argocd-synced-healthy.png)

This is a local learning environment, not a production deployment. Vault runs in dev mode and application data is stored in memory (resetting on pod restart).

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
