# Pipeline Design and GitOps Mechanics

ReleaseLab runs its complete build, test, image publication, and GitOps update lifecycle on GitHub Actions using `GITHUB_TOKEN` with minimal per-job permissions.

## Workflow stages (`.github/workflows/ci.yml`)

| Job | Permissions | Purpose |
| --- | --- | --- |
| `build` | `contents: read` | `npm ci && npm run build`, `node scripts/validate.mjs`, `kubectl kustomize deploy/overlays/dev`, upload `app/dist/` |
| `test` | `contents: read` | Download `app/dist/`, run unit/HTTP tests with masked ephemeral key, run `bash scripts/test-gitops.sh`, upload JUnit report |
| `publish_image` | `contents: read`, `packages: write` | Build runtime image from verified `dist/` with `APP_VERSION` & `COMMIT_SHA`; push `ghcr.io/<owner>/<repo>:sha-<full-sha>` on `main` |
| `update_gitops` | `contents: write` | Serialized push (`concurrency: gitops-main`) updating `deploy/overlays/dev/kustomization.yaml` via `scripts/update-gitops.sh` |

## Loop prevention

Both `push` and `pull_request` triggers ignore non-build inputs:

```yaml
paths-ignore:
  - 'deploy/**'
  - 'docs/**'
  - 'README.md'
```

Because `update_gitops` and manual GitOps rollbacks only touch `deploy/overlays/dev/kustomization.yaml`, neither triggers another CI pipeline run.

## Immutable SHA tags

Every published image is tagged `sha-<40-char-commit-sha>` (for example, `ghcr.io/jozefkovalcin/releaselab:sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9`). `scripts/bump-image.sh` rejects mutable tags (such as `latest`), uppercase repository paths, or unprefixed SHAs. The `Dockerfile` also sets `org.opencontainers.image.source` so GHCR automatically links container packages to the repository.

## Stale-build protection and serialization

`update_gitops` runs under `concurrency: { group: gitops-main, cancel-in-progress: false }`. Before editing the overlay, `scripts/update-gitops.sh`:

1. Fetches `origin/main` and checks that `GITHUB_SHA` is still an ancestor of `HEAD`.
2. Checks `git log -1 "$GITHUB_SHA..HEAD" -- app scripts Dockerfile .dockerignore .github/workflows/ci.yml` to ensure no newer build-relevant commit exists.
3. Skips the push if a newer revision exists or if the target image tag is already committed (idempotency).
4. Retries a rejected non-force push up to three times after refetching.

Credentials are supplied via a temporary `GIT_ASKPASS` helper script using `x-access-token` and `GITHUB_TOKEN`; no token is embedded in the remote URL or printed to logs.

## Runtime secrets via Vault Kubernetes Auth

CI tests use a freshly generated, masked ephemeral `RELEASELAB_API_KEY`. Runtime pods never receive static secrets from Git or CI:

- The pod runs with `ServiceAccount/releaselab`.
- Vault Agent Injector (`vault.hashicorp.com/agent-pre-populate-only: "true"`) authenticates to Vault via `auth/kubernetes/login` using role `releaselab-app`.
- The attached policy (`releaselab-app`, with `token_no_default_policy=true`) grants `read` strictly on `secret/data/releaselab/runtime`.
- The API reads `/vault/secrets/api-key` via `RELEASELAB_API_KEY_FILE` while running as UID/GID `1000` with a read-only root filesystem and all Linux capabilities dropped.
