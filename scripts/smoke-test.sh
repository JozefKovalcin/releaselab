#!/usr/bin/env bash
set -euo pipefail
base=${1:-http://127.0.0.1:3000}
sha=${2:?Usage: smoke-test.sh URL EXPECTED_SHA}
health=$(curl -fsS --max-time 10 "$base/health")
version=$(curl -fsS --max-time 10 "$base/version")
releases=$(curl -fsS --max-time 10 "$base/releases")
node -e '
  const [health, version, releases, sha] = process.argv.slice(1);
  if (JSON.parse(health).status !== "ok") throw new Error("Unhealthy status");
  if (JSON.parse(version).commitSha !== sha) throw new Error(`Expected commitSha ${sha}, got ${version}`);
  if (!Array.isArray(JSON.parse(releases))) throw new Error("Releases must be an array");
' "$health" "$version" "$releases" "$sha"
code=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -X POST "$base/releases" \
  -H 'Content-Type: application/json' -H 'X-API-Key: incorrect-api-key' -d '{"version":"9.0.0"}')
[[ "$code" == 401 ]]
if [[ -n "${RELEASELAB_API_KEY:-}" ]]; then
  ok_code=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -X POST "$base/releases" \
    -H 'Content-Type: application/json' -H "X-API-Key: ${RELEASELAB_API_KEY}" \
    -d '{"version":"9.0.0","notes":"smoke-test"}')
  [[ "$ok_code" == 201 ]]
  echo "Smoke passed: healthy API, expected commit $sha, unauthorized write denied (401), authorized write accepted (201)."
else
  echo "Smoke passed: healthy API, expected commit $sha, unauthorized write denied (401)."
fi
