#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="$HOME/T3CodeFrontends"
REPO_DIR="$BASE_DIR/t3code-profiles"
PATCH_DIR="$BASE_DIR/patches"

detect_t3_version() {
  local asar="${1:-/opt/t3code-nightly-bin/resources/app.asar}"
  if [[ ! -f "$asar" ]]; then
    echo "Cannot find $asar; pass the T3 Code version as the first argument." >&2
    exit 1
  fi
  python3 - "$asar" <<'PY'
import json, struct, sys
with open(sys.argv[1], "rb") as f:
    f.seek(4)
    hdr_size = struct.unpack("<I", f.read(4))[0]
    f.seek(12)
    header_len = struct.unpack("<I", f.read(4))[0]
    header = json.loads(f.read(header_len).decode("utf-8"))
    pkg = header["files"]["package.json"]
    f.seek(8 + hdr_size + int(pkg["offset"]))
    data = json.loads(f.read(pkg["size"]).decode("utf-8"))
    print(data["version"])
PY
}

VERSION="${1:-$(detect_t3_version)}"
TAG="v${VERSION}"
BRANCH="profiles-${TAG}"

echo "==> Target T3 Code version: ${VERSION} (tag ${TAG})"

if [[ ! -d "$REPO_DIR/.git" ]]; then
  mkdir -p "$BASE_DIR"
  git clone https://github.com/pingdotgg/t3code "$REPO_DIR"
else
  git -C "$REPO_DIR" fetch --tags origin
fi

if ! git -C "$REPO_DIR" rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
  echo "Tag ${TAG} not found in pingdotgg/t3code." >&2
  exit 1
fi

git -C "$REPO_DIR" am --abort >/dev/null 2>&1 || true
git -C "$REPO_DIR" checkout -B "$BRANCH" "$TAG"

echo "==> Applying patches from ${PATCH_DIR}"
git -C "$REPO_DIR" am --3way "$PATCH_DIR"/*.patch

if [[ -f "$HOME/.config/vite-plus/env" ]]; then
  # shellcheck disable=SC1091
  . "$HOME/.config/vite-plus/env"
fi

if ! command -v vp >/dev/null 2>&1; then
  echo "Vite+ (vp) not found. Install it with: curl -fsSL https://vite.plus | VP_NODE_MANAGER=no bash" >&2
  exit 1
fi

echo "==> Installing dependencies and building apps/web"
(cd "$REPO_DIR" && vp i)
(cd "$REPO_DIR/apps/web" && vp build)

echo ""
echo "Done! Custom frontend built at:"
echo "  ${REPO_DIR}/apps/web/dist"
