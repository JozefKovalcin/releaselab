#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
CTX=${KUBE_CONTEXT:-kind-releaselab}
vault_exec() { kubectl --context "$CTX" -n vault exec -i vault-0 -- env VAULT_TOKEN=root vault "$@"; }

vault_exec policy write releaselab-app - < "$ROOT/infra/vault/app-policy.hcl" >/dev/null

if ! vault_exec kv get secret/releaselab/runtime >/dev/null 2>&1; then
  key=$(openssl rand -hex 32)
  printf '{"api_key":"%s"}' "$key" | vault_exec kv put secret/releaselab/runtime - >/dev/null
  unset key
fi
printf '{"example":"access-must-be-denied"}' | vault_exec kv put secret/releaselab/forbidden - >/dev/null

if ! vault_exec auth list | grep -q '^kubernetes/'; then
  vault_exec auth enable kubernetes >/dev/null
fi
vault_exec write auth/kubernetes/config kubernetes_host="https://kubernetes.default.svc:443" >/dev/null
vault_exec write auth/kubernetes/role/releaselab-app \
  bound_service_account_names=releaselab \
  bound_service_account_namespaces=releaselab \
  token_policies=releaselab-app \
  token_no_default_policy=true \
  ttl=1h >/dev/null

echo 'Vault Kubernetes Auth, least-privilege policy, and runtime/forbidden fixtures configured.'
