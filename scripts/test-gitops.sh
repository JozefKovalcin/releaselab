#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
command -v git >/dev/null
render_kustomize() {
  if command -v kustomize >/dev/null 2>&1; then
    kustomize build "$1"
  else
    kubectl kustomize "$1"
  fi
}
mkdir -p "$ROOT/.local"
tmp=$(mktemp -d "$ROOT/.local/gitops-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
git init --bare --initial-branch=main "$tmp/upstream.git" >/dev/null
git init --initial-branch=main "$tmp/seed" >/dev/null
cp -R "$ROOT/deploy" "$ROOT/scripts" "$tmp/seed/"
cp "$ROOT/.gitattributes" "$tmp/seed/"
mkdir -p "$tmp/seed/app"
cp "$ROOT/app/package.json" "$tmp/seed/app/"
if [[ -d "$ROOT/app/node_modules/yaml" ]]; then
  mkdir -p "$tmp/seed/app/node_modules"
  cp -R "$ROOT/app/node_modules/yaml" "$tmp/seed/app/node_modules/yaml"
fi
cd "$tmp/seed"
printf 'source A\n' > app/input.txt
git config user.name 'ReleaseLab Test'
git config user.email 'test@example.invalid'
git config core.autocrlf false
git add deploy scripts .gitattributes app/package.json app/input.txt && git commit -qm 'source A'
sha_a=$(git rev-parse HEAD)
git remote add origin "$tmp/upstream.git"
git push -q -u origin main
git clone -q "$tmp/upstream.git" "$tmp/worker"
git -C "$tmp/worker" config user.name 'ReleaseLab Test'
git -C "$tmp/worker" config user.email 'test@example.invalid'
git -C "$tmp/worker" config core.autocrlf false
if [[ -d "$ROOT/app/node_modules/yaml" ]]; then
  mkdir -p "$tmp/worker/app/node_modules"
  cp -R "$ROOT/app/node_modules/yaml" "$tmp/worker/app/node_modules/yaml"
fi
printf 'source B\n' > "$tmp/worker/app/input.txt"
git -C "$tmp/worker" add app/input.txt && git -C "$tmp/worker" commit -qm 'source B'
sha_b=$(git -C "$tmp/worker" rev-parse HEAD)
git -C "$tmp/worker" push -q
export GITHUB_SERVER_URL="$tmp" GITHUB_REPOSITORY=upstream DEFAULT_BRANCH=main GITHUB_REF_NAME=main
export IMAGE_NAME=ghcr.io/test/releaselab GITHUB_TOKEN=local-test-placeholder
run_update() { (cd "$tmp/worker"; GITHUB_SHA="$1" bash scripts/update-gitops.sh); }
run_update "$sha_a"
[[ "$(git --git-dir="$tmp/upstream.git" rev-parse main)" == "$sha_b" ]]
run_update "$sha_b"
git -C "$tmp/worker" fetch -q origin
[[ "$(git -C "$tmp/worker" diff --name-only "$sha_b" origin/main)" == deploy/overlays/dev/kustomization.yaml ]]
git -C "$tmp/worker" show origin/main:deploy/overlays/dev/kustomization.yaml | grep -q "sha-${sha_b}"
deployed=$(git -C "$tmp/worker" rev-parse origin/main)
run_update "$sha_b"
[[ "$(git --git-dir="$tmp/upstream.git" rev-parse main)" == "$deployed" ]]
git -C "$tmp/worker" fetch -q origin main
git -C "$tmp/worker" checkout -q -B main origin/main
printf 'docs only\n' > "$tmp/worker/README.md"
git -C "$tmp/worker" add README.md && git -C "$tmp/worker" commit -qm 'docs only'
git -C "$tmp/worker" push -q origin HEAD:main
docs=$(git -C "$tmp/worker" rev-parse HEAD)
run_update "$sha_b"
[[ "$(git --git-dir="$tmp/upstream.git" rev-parse main)" == "$docs" ]]
git -C "$tmp/worker" fetch -q origin main
git -C "$tmp/worker" checkout -q -B main origin/main
git -C "$tmp/worker" switch -qc feature
printf 'source C\n' > "$tmp/worker/app/input.txt"
git -C "$tmp/worker" add app/input.txt && git -C "$tmp/worker" commit -qm 'source C'
git -C "$tmp/worker" switch -q main
printf 'more docs\n' >> "$tmp/worker/README.md"
git -C "$tmp/worker" add README.md && git -C "$tmp/worker" commit -qm 'more docs'
git -C "$tmp/worker" merge -q --no-ff feature -m 'merge source C'
sha_merge=$(git -C "$tmp/worker" rev-parse HEAD)
git -C "$tmp/worker" push -q origin HEAD:main
run_update "$sha_b"
[[ "$(git --git-dir="$tmp/upstream.git" rev-parse main)" == "$sha_merge" ]]
run_update "$sha_merge"
git -C "$tmp/worker" fetch -q origin
git -C "$tmp/worker" show origin/main:deploy/overlays/dev/kustomization.yaml | grep -q "sha-${sha_merge}"
cd "$tmp/worker"
bash scripts/bump-image.sh "$IMAGE_NAME" "sha-${sha_a}"
render_kustomize deploy/overlays/dev | grep -q "${IMAGE_NAME}:sha-${sha_a}"
git add deploy/overlays/dev/kustomization.yaml
git commit -qm 'rollback through Git'
git push -q origin HEAD:main
git --git-dir="$tmp/upstream.git" show main:deploy/overlays/dev/kustomization.yaml | grep -q "sha-${sha_a}"
if bash scripts/bump-image.sh "$IMAGE_NAME" invalid 2>/dev/null; then
  echo 'Invalid image tag was accepted' >&2; exit 1
fi
if bash scripts/bump-image.sh "$IMAGE_NAME" "$sha_a" 2>/dev/null; then
  echo 'Unprefixed SHA tag was accepted' >&2; exit 1
fi
echo 'GitOps integration passed: stale builds, idempotency, docs-only commits, merge commits, rollback and sha- tag validation.'
