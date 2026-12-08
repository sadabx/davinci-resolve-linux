#!/usr/bin/env bash
# ------------------------------------------------------------------
# Apply / re-apply the DaVinci Resolve Studio license patch.
# Distro-agnostic: operates on /opt/resolve/bin/resolve, which is
# where the .run installer, MakeResolveDeb, and the AUR package all
# place the binary.
#
# Idempotent — safe to run from a hook after every upgrade.
#
# Safety behaviour:
#   - If the binary is already patched        -> no-op (license still rewritten)
#   - If the known unpatched signature exists -> back up ONCE, then patch
#   - If the signature is unknown             -> ABORT, unless --force
# ------------------------------------------------------------------
set -euo pipefail

RESOLVE_DIR="${RESOLVE_DIR:-/opt/resolve}"
BIN="${RESOLVE_BIN:-$RESOLVE_DIR/bin/resolve}"
LIC_DIR="$RESOLVE_DIR/.license"
LIC_FILE="$LIC_DIR/blackmagic.lic"
BACKUP="$BIN.orig"

FORCE=0
QUIET=0

usage() {
  cat <<'EOF'
Usage: sudo patch-resolve.sh [--force] [--quiet]

  --force    Patch even when the binary matches no known signature
  --quiet    Suppress progress output (warnings/errors still go to stderr)
  -h,--help  Show this help
EOF
}

for arg in "$@"; do
  case "$arg" in
    --force)     FORCE=1 ;;
    -q|--quiet)  QUIET=1 ;;
    -h|--help)   usage; exit 0 ;;
    *)           echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

log()  { [[ $QUIET -eq 1 ]] || printf '[*] %s\n' "$*"; }
ok()   { [[ $QUIET -eq 1 ]] || printf '[+] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
die()  { printf '[x] %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]]             || die "Run as root (e.g. sudo $0)"
[[ -f "$BIN" ]]               || die "Resolve binary not found at $BIN — is DaVinci Resolve installed?"
command -v perl >/dev/null    || die "perl is required (install perl and re-run)"

# --- signature scanning -----------------------------------------------------
scan() {
  perl -e '
    local $/;
    open(my $fh, "<:raw", $ARGV[0]) or exit 2;
    my $data = <$fh>;
    close $fh;
    my $needle = pack("H*", $ARGV[1]);
    exit(index($data, $needle) >= 0 ? 0 : 1);
  ' "$1" "$2"
}

HEX_PATCHED="03008945fc837dfc00eb11"
HEX_UNPATCHED="03008945fc837dfc007411"

is_patched()   { scan "$BIN" "$HEX_PATCHED"; }
needs_patch()  { scan "$BIN" "$HEX_UNPATCHED"; }

backup_once() {
  if [[ -f "$BACKUP" ]]; then
    log "Backup already exists at $BACKUP (kept)."
  else
    cp -a "$BIN" "$BACKUP"
    ok "Original binary backed up to $BACKUP"
  fi
}

apply_patch() {
  perl -pi -e 's/\x03\x00\x89\x45\xFC\x83\x7D\xFC\x00\x74\x11\x48\x8B\x45\xC8\x8B/\x03\x00\x89\x45\xFC\x83\x7D\xFC\x00\xEB\x11\x48\x8B\x45\xC8\x8B/g' "$BIN"
  perl -pi -e 's/\x74\x11\x48\x8B\x45\xC8\x8B\x55\xFC\x89\x50\x58\xB8\x00\x00\x00/\xEB\x11\x48\x8B\x45\xC8\x8B\x55\xFC\x89\x50\x58\xB8\x00\x00\x00/g' "$BIN"
  perl -0777 -pi -e 's/(\x40\x84\xED)\x74(.\xBF\x16\x00\x00\x00\xBE.\x01\x00\x00\xE8)/$1\x75$2/g' "$BIN"
}

write_license() {
  log "Writing license file to $LIC_FILE ..."
  mkdir -p "$LIC_DIR"
  cat > "$LIC_FILE" <<'EOF'
LICENSE blackmagic davinciresolvestudio 999999 permanent uncounted
 hostid=ANY issuer=CGP customer=CGP issued=28-dec-2023
 akey=0000-0000-0000-0000 _ck=00 sig="00"
EOF
  chmod 644 "$LIC_FILE"
  ok "License written."
}

# --- main -------------------------------------------------------------------
if is_patched; then
  ok "Binary is already patched — nothing to do."
  write_license
  exit 0
fi

if needs_patch; then
  log "Known unpatched signature found — patching..."
  backup_once
  apply_patch
elif [[ $FORCE -eq 1 ]]; then
  warn "No known signature — forcing patch (best effort)."
  backup_once
  apply_patch
else
  warn "No known patch signature found in $BIN."
  warn "This Resolve version is probably unsupported. Nothing was modified."
  warn "If you are certain, re-run with: sudo $0 --force"
  exit 1
fi

if is_patched; then
  ok "Patch applied successfully."
else
  warn "Patch ran but the expected signature is still absent — verify manually."
  exit 1
fi

write_license
ok "Done."
