# Environment Setup

ReleaseLab uses GitHub Actions and GitHub Container Registry (GHCR) for CI/CD, and a local `kind` cluster running Argo CD and HashiCorp Vault (with the Vault Agent Injector) for GitOps and secrets management. Works identically on Windows (Git Bash + Docker Desktop), macOS, and Linux.

## Requirements

- Node.js 24 and npm
- Git, Bash, curl, and openssl
- Docker Desktop (or Docker Engine)
- `kubectl`, `kind`, and `helm`

On Windows, run shell scripts using Git Bash (`C:\Program Files\Git\bin\bash.exe`), not WSL's `C:\Windows\System32\bash.exe`.

## 1. Bootstrap `kind`, Argo CD, and Vault

```bash
bash scripts/bootstrap-cluster.sh
```

This script:

1. Creates the `kind` cluster `releaselab` using `infra/kind.yaml` (if absent).
2. Installs Argo CD `v3.2.0` into the `argocd` namespace and waits for `argocd-server`.
3. Installs HashiCorp Vault (dev mode + Agent Injector) via Helm into the `vault` namespace using `infra/vault/values.yaml`, then waits for `vault-0` and `vault-agent-injector`.
4. Creates the `releaselab` application namespace.

## 2. Configure Vault Kubernetes Auth

```bash
bash scripts/configure-vault.sh
```

This script idempotently:

- Writes the least-privilege policy `releaselab-app` (`infra/vault/app-policy.hcl`), permitting `read` only on `secret/data/releaselab/runtime`.
- Seeds `secret/releaselab/runtime` with a random 32-byte hex `api_key` (preserved on repeat runs) and `secret/releaselab/forbidden` as a negative-authorization fixture.
- Enables the `kubernetes` auth method pointing at `https://kubernetes.default.svc:443`.
- Creates role `releaselab-app` bound to `ServiceAccount/releaselab` in namespace `releaselab` with `token_no_default_policy=true` and `ttl=1h`.

No audience restriction is set on the role so standard projected Kubernetes ServiceAccount tokens authenticate cleanly with the Vault Agent Injector.

## 3. Deploy with Argo CD

Apply the GitOps application manifest (which points at `https://github.com/JozefKovalcin/releaselab.git`, path `deploy/overlays/dev`, branch `main`):

```bash
kubectl --context kind-releaselab apply -f argocd/application.yaml
kubectl --context kind-releaselab -n argocd get application releaselab -w
```

Argo CD syncs the `ServiceAccount`, `Service`, and `Deployment`. The Vault Agent Injector mutates the pod to run a `vault-agent-init` init container that authenticates as `releaselab` and renders `/vault/secrets/api-key` for the non-root API container (`RELEASELAB_API_KEY_FILE=/vault/secrets/api-key`).

## 4. Access the Argo CD UI

```bash
kubectl --context kind-releaselab -n argocd port-forward svc/argocd-server 8080:443
```

Open `https://localhost:8080` and log in as `admin` using the password stored in the `argocd-initial-admin-secret` secret in the `argocd` namespace.

## 5. GHCR package visibility

The deployment manifests contain no `imagePullSecrets` because `ghcr.io/jozefkovalcin/releaselab` is published as a public container package. If you fork this repository, switch your new GHCR package to **Public** under GitHub Package Settings (or add an `imagePullSecret` if keeping it private).

## Troubleshooting

| Symptom | Check |
| --- | --- |
| `ImagePullBackOff` | Verify GHCR package visibility is Public and tag matches `sha-<40-hex>` |
| `vault-agent-init` auth error | Re-run `scripts/configure-vault.sh` (dev Vault resets on pod restart) |
| API pod crashes on startup | Check `/vault/secrets/api-key` exists and `RELEASELAB_API_KEY_FILE` is set |
| Argo CD stays `OutOfSync` | Inspect `kubectl --context kind-releaselab -n argocd describe app releaselab` |

## Cleanup

```bash
kind delete cluster --name releaselab
```
