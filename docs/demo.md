# Verified End-to-End Demonstration

All scenarios below were executed and verified on December 21, 2026 against GitHub Actions, GHCR, and a local `kind` cluster running Argo CD `v3.2.0` and HashiCorp Vault (Helm chart with Agent Injector). No secrets, passwords, or tokens are printed or committed.

## 1. GitHub Actions → GHCR → Kustomize Commit (`1.0.0`)

- Source commit: `3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9` (`fix(test): set git author identity in isolated GitOps test worker`)
- Workflow run: [`50794215832`](https://github.com/JozefKovalcin/releaselab/actions/runs/50794215832) — **Success**
  - `build`: 13s
  - `test`: 16s
  - `publish_image`: 24s → `ghcr.io/jozefkovalcin/releaselab:sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9`
  - `update_gitops`: 15s → commit `8ec5b59348bb5c5fa41edf28a8c436d14abb85e2` (`chore(gitops): deploy sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9`) modifying only `deploy/overlays/dev/kustomization.yaml`
- Anonymous GHCR pull check:

```text
Digest: sha256:b75b6c12d8880dd56b45438ba315b1521586ab881ac859afd8d9e99537f51d63
Status: Downloaded newer image for ghcr.io/jozefkovalcin/releaselab:sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9
```

- Verified that bot commit `8ec5b59` did **not** trigger a duplicate CI run (`paths-ignore: ['deploy/**']`).

## 2. Argo CD Sync (`Synced` / `Healthy`)

```text
application.argoproj.io/releaselab created
[1] Synced Progressing 8ec5b59348bb5c5fa41edf28a8c436d14abb85e2
[4] Synced Healthy 8ec5b59348bb5c5fa41edf28a8c436d14abb85e2
deployment "releaselab" successfully rolled out
```

![Argo CD Synced and Healthy](assets/argocd-synced-healthy.png)

Visible resource tree: `Application/releaselab` → `Service/releaselab`, `ServiceAccount/releaselab`, and `Deployment/releaselab` (`rev:1`) → `ReplicaSet/releaselab-57df74556` → `Pod/releaselab-57df74556-44frq` (`Running`, `1/1`).

## 3. Vault Kubernetes Auth & Least Privilege

### Init container (`vault-agent-init`) log excerpt

```text
2026-12-21T11:52:34.855Z [INFO]  agent.auth.handler: authenticating
2026-12-21T11:52:34.893Z [INFO]  agent.auth.handler: authentication successful, sending token to sinks
2026-12-21T11:52:34.894Z [INFO]  agent.sink.file: token written: path=/home/vault/.vault-token
2026-12-21T11:52:34.903Z [INFO]  agent: (runner) rendered "(dynamic)" => "/vault/secrets/api-key"
```

### Scoped ServiceAccount login and denied-path verification

Authenticated with a projected token from `ServiceAccount/releaselab` against `auth/kubernetes/login` (`role=releaselab-app`):

```text
login_ok=true policies=[releaselab-app] ttl=3600s metadata={"role":"releaselab-app","service_account_name":"releaselab","service_account_namespace":"releaselab","service_account_secret_name":"","service_account_uid":"028afe6b-134c-4f37-9903-723e91e654f6"}
allowed_read=OK path=secret/data/releaselab/runtime version=1 keys=[api_key]
forbidden_read_exit=2
Error reading secret/data/releaselab/forbidden: Error making API request.

URL: GET http://127.0.0.1:8200/v1/secret/data/releaselab/forbidden
Code: 403. Errors:

* 1 error occurred:
	* permission denied
```

### Live Pod API verification (using Vault-injected key file)

```text
GET /health -> 200 {"status":"ok"}
GET /version -> 200 {"version":"1.0.0","commitSha":"3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9"}
POST /releases (invalid key) -> 401
POST /releases (Vault-injected key) -> 201 {"id":"91465665-5cba-46d6-a32a-ab179de87126","version":"1.0.0","notes":"vault-k8s-auth-verified","createdAt":"2026-12-21T11:54:00.865Z"}
GET /releases -> 200 count=2
```

## 4. Argo CD Self-Healing (`2 → 1` replicas)

```text
Before: 2026-12-21T11:56:41.6949916Z
releaselab   1     1     1
Scale to 2: 2026-12-21T11:56:41.7718261Z
deployment.apps/releaselab scaled
11:56:41Z spec/curr/ready=2 2 1 | argocd=Synced Healthy
11:56:44Z spec/curr/ready=1 1 1 | argocd=Synced Healthy
11:56:46Z spec/curr/ready=1 1 1 | argocd=Synced Healthy

LAST SEEN   TYPE     REASON              OBJECT                  MESSAGE
4m13s       Normal   ScalingReplicaSet   deployment/releaselab   Scaled up replica set releaselab-57df74556 from 0 to 1
5s          Normal   ScalingReplicaSet   deployment/releaselab   Scaled up replica set releaselab-57df74556 from 1 to 2
4s          Normal   ScalingReplicaSet   deployment/releaselab   Scaled down replica set releaselab-57df74556 from 2 to 1
```

Argo CD detected the out-of-band replica drift and restored `replicas: 1` from Git in under 3 seconds.

## 5. New Release (`1.1.0`) & GitOps Rollback (`1.0.0`)

### Forward release (`1.1.0`)

- Source commit: `6f8638d265b4bd7aaeb8972b5e99e8a6e434d8cb` (`feat: bump application version to 1.1.0`)
- Workflow run: [`50795367568`](https://github.com/JozefKovalcin/releaselab/actions/runs/50795367568) — **Success** (`build` 12s, `test` 15s, `publish_image` 26s, `update_gitops` 10s)
- Bot GitOps commit: `0cfc15c6c626115f4160c7c9bc98dc3ec263548b` (`chore(gitops): deploy sha-6f8638d265b4bd7aaeb8972b5e99e8a6e434d8cb`)

```text
[0] Synced Healthy 8ec5b59348bb5c5fa41edf28a8c436d14abb85e2 | ghcr.io/jozefkovalcin/releaselab:sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9
[1] Synced Progressing 0cfc15c6c626115f4160c7c9bc98dc3ec263548b | ghcr.io/jozefkovalcin/releaselab:sha-6f8638d265b4bd7aaeb8972b5e99e8a6e434d8cb
[3] Synced Healthy 0cfc15c6c626115f4160c7c9bc98dc3ec263548b | ghcr.io/jozefkovalcin/releaselab:sha-6f8638d265b4bd7aaeb8972b5e99e8a6e434d8cb
deployment "releaselab" successfully rolled out
1.1.0 GET /version -> {"version":"1.1.0","commitSha":"6f8638d265b4bd7aaeb8972b5e99e8a6e434d8cb"}
```

### Rollback via Git (`1.0.0`)

```bash
bash scripts/bump-image.sh ghcr.io/jozefkovalcin/releaselab sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9
git add deploy/overlays/dev/kustomization.yaml
git commit -m "chore(gitops): roll back development image to sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9"
git push origin main
```

- Rollback commit: `908ce04a34244151233ba069d97829d49173bbe0`

```text
[0] Synced Healthy 0cfc15c6c626115f4160c7c9bc98dc3ec263548b | ghcr.io/jozefkovalcin/releaselab:sha-6f8638d265b4bd7aaeb8972b5e99e8a6e434d8cb
[1] Synced Progressing 908ce04a34244151233ba069d97829d49173bbe0 | ghcr.io/jozefkovalcin/releaselab:sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9
[2] Synced Healthy 908ce04a34244151233ba069d97829d49173bbe0 | ghcr.io/jozefkovalcin/releaselab:sha-3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9
deployment "releaselab" successfully rolled out
Rollback 1.0.0 GET /version -> {"version":"1.0.0","commitSha":"3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9"}
```

Checked `gh run list --limit 3` afterwards: the latest workflow run remained `50795367568` (`6f8638d`), confirming the `deploy/**` rollback commit triggered **no** CI loop.

## Re-run the checks yourself

```bash
# Smoke test against a running cluster
kubectl --context kind-releaselab -n releaselab port-forward svc/releaselab 3000:80
bash scripts/smoke-test.sh http://127.0.0.1:3000 3132b4cbc4d314a0139d8d924e405d5dfb5cc0a9

# Self-heal check
kubectl --context kind-releaselab -n releaselab scale deployment/releaselab --replicas=2
kubectl --context kind-releaselab -n releaselab get deployment releaselab -w
```
