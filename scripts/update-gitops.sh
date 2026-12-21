#!/usr/bin/env bash
set -euo pipefail
: "${GITHUB_SHA:?}" "${GITHUB_REF_NAME:?}" "${GITHUB_REPOSITORY:?}" "${GITHUB_TOKEN:?}" "${IMAGE_NAME:?}"
DEFAULT_BRANCH="${DEFAULT_BRANCH:-main}"
SERVER_URL="${GITHUB_SERVER_URL:-https://github.com}"
[[ "$GITHUB_REF_NAME" == "$DEFAULT_BRANCH" ]] || { echo 'Only default branch may update GitOps' >&2; exit 1; }
TAG="sha-${GITHUB_SHA}"
cd "$(dirname "$0")/.."
askpass=$(mktemp)
trap 'rm -f "$askpass"' EXIT
cat > "$askpass" <<'EOF'
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' x-access-token ;;
  *) printf '%s\n' "$GITHUB_TOKEN" ;;
esac
EOF
chmod 700 "$askpass"
export GIT_ASKPASS="$askpass" GIT_TERMINAL_PROMPT=0
git remote set-url origin "${SERVER_URL}/${GITHUB_REPOSITORY}.git"
git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
for attempt in 1 2 3; do
  git fetch origin "$DEFAULT_BRANCH"
  git checkout -B gitops-update "origin/$DEFAULT_BRANCH"
  newer=$(git log -1 --format=%H "$GITHUB_SHA..HEAD" -- app scripts Dockerfile .dockerignore .github/workflows/ci.yml)
  if ! git merge-base --is-ancestor "$GITHUB_SHA" HEAD || [[ -n "$newer" ]]; then
    echo 'A newer application/build input exists; skip stale deployment.'
    exit 0
  fi
  bash scripts/bump-image.sh "$IMAGE_NAME" "$TAG"
  git add deploy/overlays/dev/kustomization.yaml
  git diff --cached --quiet && { echo 'Desired version already committed'; exit 0; }
  git commit -m "chore(gitops): deploy ${TAG}"
  if git push origin "HEAD:refs/heads/$DEFAULT_BRANCH"; then exit 0; fi
done
echo 'Branch changed repeatedly; retry the GitOps job' >&2
exit 1
