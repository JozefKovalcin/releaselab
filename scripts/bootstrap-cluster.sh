#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
for tool in kind kubectl helm curl; do command -v "$tool" >/dev/null; done
if ! kind get clusters | grep -qx releaselab; then
  kind create cluster --config "$ROOT/infra/kind.yaml"
fi
kubectl --context kind-releaselab create namespace argocd --dry-run=client -o yaml | kubectl --context kind-releaselab apply -f -
version=${ARGOCD_VERSION:-v3.2.0}
manifest=$(mktemp)
trap 'rm -f "$manifest"' EXIT
curl -fsSL "https://raw.githubusercontent.com/argoproj/argo-cd/${version}/manifests/install.yaml" -o "$manifest"
kubectl --context kind-releaselab apply --server-side --force-conflicts -n argocd -f "$manifest"
kubectl --context kind-releaselab -n argocd rollout status deployment/argocd-server --timeout=300s

helm repo add hashicorp https://helm.releases.hashicorp.com --force-update
helm --kube-context kind-releaselab upgrade --install vault hashicorp/vault \
  --namespace vault --create-namespace \
  --values "$ROOT/infra/vault/values.yaml"
kubectl --context kind-releaselab -n vault wait --for=condition=Ready pod/vault-0 --timeout=300s
kubectl --context kind-releaselab -n vault rollout status deployment/vault-agent-injector --timeout=300s

kubectl --context kind-releaselab create namespace releaselab --dry-run=client -o yaml | kubectl --context kind-releaselab apply -f -
echo 'Cluster, Argo CD, and Vault (with Agent Injector) are ready. Run scripts/configure-vault.sh next.'
