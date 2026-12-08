#!/usr/bin/env bash
set -euo pipefail

# One-liner bootstrapper for davinci-resolve-linux.
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/sadabx/davinci-resolve-linux/main/bootstrap.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/sadabx/davinci-resolve-linux/main/bootstrap.sh | bash -s -- --with-audio-helper

REPO_URL="https://github.com/sadabx/davinci-resolve-linux"
BRANCH="main"
TARGET_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/davinci-resolve-linux"

if command -v git >/dev/null 2>&1; then
  if [[ -d "$TARGET_DIR/.git" ]]; then
    git -C "$TARGET_DIR" pull --ff-only
  else
    rm -rf "$TARGET_DIR"
    git clone --depth 1 --branch "$BRANCH" "${REPO_URL}.git" "$TARGET_DIR"
  fi
elif command -v curl >/dev/null 2>&1 && command -v tar >/dev/null 2>&1; then
  rm -rf "$TARGET_DIR"
  mkdir -p "$TARGET_DIR"
  curl -fsSL "${REPO_URL}/archive/refs/heads/${BRANCH}.tar.gz" | tar -xz --strip-components=1 -C "$TARGET_DIR"
else
  echo "[error] Either 'git' or 'curl' + 'tar' is required." >&2
  exit 1
fi

cd "$TARGET_DIR"
chmod +x setup.sh scripts/*.sh
exec ./setup.sh "$@"
