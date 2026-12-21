#!/usr/bin/env bash
set -euo pipefail
image="${1:?Usage: bump-image.sh IMAGE sha-FULL_SHA}"
tag="${2:?Usage: bump-image.sh IMAGE sha-FULL_SHA}"
[[ "$image" =~ ^[a-z0-9][a-z0-9./:_-]*$ ]] || { echo 'Invalid lowercase image name' >&2; exit 1; }
[[ "$tag" =~ ^sha-[a-f0-9]{40}$ ]] || { echo 'Tag must be sha-<40-character commit SHA>' >&2; exit 1; }
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OVERLAY="$ROOT/deploy/overlays/dev"
if command -v kustomize >/dev/null 2>&1; then
  (cd "$OVERLAY" && kustomize edit set image "release-demo=${image}:${tag}")
else
  OVERLAY_PATH="$OVERLAY/kustomization.yaml" IMAGE_NAME="$image" IMAGE_TAG="$tag" ROOT_DIR="$ROOT" node -e '
    const fs = require("node:fs");
    const path = require("node:path");
    const { createRequire } = require("node:module");
    const req = createRequire(path.join(process.env.ROOT_DIR, "app", "package.json"));
    const YAML = req("yaml");
    const file = process.env.OVERLAY_PATH;
    const doc = YAML.parseDocument(fs.readFileSync(file, "utf8"));
    const images = doc.get("images");
    if (!images || !images.items || images.items.length === 0) {
      throw new Error("No images entry found in kustomization.yaml");
    }
    const target = images.items.find(item => item.get("name") === "release-demo") ?? images.items[0];
    target.set("newName", process.env.IMAGE_NAME);
    target.set("newTag", process.env.IMAGE_TAG);
    fs.writeFileSync(file, String(doc));
  '
fi
