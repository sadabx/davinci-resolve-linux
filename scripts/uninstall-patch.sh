#!/usr/bin/env bash
# ------------------------------------------------------------------
# Remove ONLY the patch layer:
#   - pacman hook (if present)
#   - /usr/local/bin/davinci-resolve-patch
#   - restored original binary (from bin/resolve.orig)
#   - license file
# DaVinci Resolve itself stays installed and untouched otherwise.
# ------------------------------------------------------------------
set -euo pipefail

RESOLVE_DIR="${RESOLVE_DIR:-/opt/resolve}"
BIN="$RESOLVE_DIR/bin/resolve"
BACKUP="$BIN.orig"
LIC_FILE="$RESOLVE_DIR/.license/blackmagic.lic"

ok()   { printf '[+] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
die()  { printf '[x] %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root (e.g. sudo $0)"

rm -f /etc/pacman.d/hooks/davinci-resolve-patch.hook
ok "Pacman hook removed (if present)."

rm -f /usr/local/bin/davinci-resolve-patch
ok "Patch tool removed (if present)."

if [[ -f "$BACKUP" ]]; then
  mv -f "$BACKUP" "$BIN"
  ok "Restored original $BIN"
else
  warn "No backup at $BACKUP — binary left as-is."
fi

rm -f "$LIC_FILE"
ok "License file removed (if present)."

ok "Patch layer removed. DaVinci Resolve itself is still installed."
