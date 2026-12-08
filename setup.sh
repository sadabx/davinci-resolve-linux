#!/usr/bin/env bash
set -euo pipefail

# Automated DaVinci Resolve (Studio / Free) setup for Linux.
#
# Supports: Arch (pacman/AUR), Debian/Ubuntu/Mint/Pop (apt), Fedora/RHEL/
#           Rocky/Alma/CentOS (dnf), openSUSE/SLES (zypper), and a generic
#           .run-installer fallback for anything else.
#
# SCOPE — what this does and does NOT do
#   DOES:     dependencies, GPU compute, Resolve install, XWayland fix,
#             optional license patch (--patch), optional audio helper.
#   DOES NOT: download DaVinci Resolve. This script never contacts
#             blackmagicdesign.com. You download the .zip yourself.
#
# Design notes:
#   * Distro family is detected from the package manager (robust), not from
#     /etc/os-release IDs (which lie on derivatives).
#   * Core deps are fatal; optional libs are best-effort (names differ a lot).
#   * Build/install happens in ~/.cache (never /tmp — Resolve needs ~60 GB).
#   * The patch layer is opt-in and never mangles an unknown binary.

EDITION="studio"
ZIP_PATH=""
DEB_FILE=""
GPU="auto"
SKIP_DEPS=false
SKIP_BUILD=false
SKIP_GPU=false
SKIP_WAYLAND=false
WITH_AUDIO_HELPER=false
KEEP_BUILD=false
DRY_RUN=false
PATCH=false
PATCH_HOOK=false

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

RED='\033[0;31m'; GRN='\033[0;32m'; YLW='\033[1;33m'; BLU='\033[0;34m'; NC='\033[0m'
log()  { printf "${BLU}==>${NC} %s\n" "$*"; }
ok()   { printf "${GRN}[+]${NC} %s\n" "$*"; }
warn() { printf "${YLW}[warn]${NC} %s\n" "$*"; }
err()  { printf "${RED}[error]${NC} %s\n" "$*" >&2; exit 1; }

run() {
  if [[ "$DRY_RUN" == true ]]; then
    printf "[dry-run] %s\n" "$*"
  else
    "$@"
  fi
}

usage() {
  cat <<'EOF'
Usage: ./setup.sh [OPTIONS]

  This script does NOT download DaVinci Resolve. Download the Linux .zip
  from Blackmagic Design, then point --zip at it (or drop it in ~/Downloads).

Install options:
  --zip <path>           Path to DaVinci_Resolve_[Studio_]<ver>_Linux.zip
  --deb <path>           Debian only: install a pre-built .deb (from MakeResolveDeb)
                         instead of running the .run installer
  --edition <type>       'studio' (default) or 'free'
  --gpu <vendor>         auto|nvidia|amd|intel (default: auto-detect)
  --skip-deps            Skip dependency installation
  --skip-gpu             Skip GPU driver/compute installation
  --skip-build           Skip Resolve install (e.g. already installed)
  --skip-wayland         Skip Wayland/XWayland .desktop override
  --with-audio-helper    Install resolve-audio-fix + Dolphin menu
  --keep-build           Keep the temporary extraction/build directory
  --dry-run              Print actions without executing them

Patch options (opt-in, Studio only):
  --patch                Apply the license patch + write license file
  --patch-hook           Also install the pacman hook (Arch only; implies --patch)
  --patch-only           Patch an existing install only (implies all --skip-* + --patch)

  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --zip)               [[ $# -ge 2 ]] || err "--zip requires a file path"; ZIP_PATH="$2"; shift 2 ;;
    --deb)               [[ $# -ge 2 ]] || err "--deb requires a file path"; DEB_FILE="$2"; shift 2 ;;
    --edition)           [[ $# -ge 2 ]] || err "--edition requires 'studio' or 'free'"; EDITION="$2"; shift 2 ;;
    --gpu)               [[ $# -ge 2 ]] || err "--gpu requires auto|nvidia|amd|intel"; GPU="$2"; shift 2 ;;
    --skip-deps)         SKIP_DEPS=true; shift ;;
    --skip-gpu)          SKIP_GPU=true; shift ;;
    --skip-build)        SKIP_BUILD=true; shift ;;
    --skip-wayland)      SKIP_WAYLAND=true; shift ;;
    --with-audio-helper) WITH_AUDIO_HELPER=true; shift ;;
    --keep-build)        KEEP_BUILD=true; shift ;;
    --dry-run)           DRY_RUN=true; shift ;;
    --patch)             PATCH=true; shift ;;
    --patch-hook)        PATCH=true; PATCH_HOOK=true; shift ;;
    --patch-only)        PATCH=true; SKIP_DEPS=true; SKIP_GPU=true; SKIP_BUILD=true; SKIP_WAYLAND=true; shift ;;
    -h|--help)           usage; exit 0 ;;
    *)                   err "Unknown option: $1 (use --help)" ;;
  esac
done

# ---------------------------------------------------------------------------
# Privilege handling (root / sudo / doas)
# ---------------------------------------------------------------------------
if [[ $EUID -eq 0 ]]; then
  SUDO=()
elif command -v sudo >/dev/null 2>&1; then
  SUDO=(sudo)
elif command -v doas >/dev/null 2>&1; then
  SUDO=(doas)
else
  err "Need root or sudo/doas. Run as a normal user with sudo, or as root."
fi

# ---------------------------------------------------------------------------
# Distro detection (by package manager)
# ---------------------------------------------------------------------------
FAMILY="unknown"
DISTRO_PRETTY="unknown"

detect_family() {
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    DISTRO_PRETTY="${PRETTY_NAME:-${NAME:-unknown}}"
  fi
  if   command -v pacman  >/dev/null 2>&1; then FAMILY=arch
  elif command -v apt-get >/dev/null 2>&1; then FAMILY=debian
  elif command -v dnf     >/dev/null 2>&1; then FAMILY=rpm
  elif command -v zypper  >/dev/null 2>&1; then FAMILY=suse
  elif command -v yum     >/dev/null 2>&1; then FAMILY=rpm
  else FAMILY=unknown; fi
  log "Distro: $DISTRO_PRETTY  (family: $FAMILY)"
}

# ---------------------------------------------------------------------------
# Package-manager abstraction (respects --dry-run)
# ---------------------------------------------------------------------------
pkg_refresh() {
  if [[ "$DRY_RUN" == true ]]; then printf "[dry-run] refresh package index (%s)\n" "$FAMILY"; return 0; fi
  case "$FAMILY" in
    arch)   "${SUDO[@]}" pacman -Sy --noconfirm ;;
    debian) "${SUDO[@]}" apt-get update ;;
    rpm)    "${SUDO[@]}" dnf makecache -y 2>/dev/null || "${SUDO[@]}" yum makecache -y ;;
    suse)   "${SUDO[@]}" zypper --non-interactive refresh ;;
    *) return 1 ;;
  esac
}

pkg_install() {
  [[ $# -gt 0 ]] || return 0
  if [[ "$DRY_RUN" == true ]]; then printf "[dry-run] install: %s\n" "$*"; return 0; fi
  case "$FAMILY" in
    arch)   "${SUDO[@]}" pacman -S --needed --noconfirm "$@" ;;
    debian) DEBIAN_FRONTEND=noninteractive "${SUDO[@]}" apt-get install -y "$@" ;;
    rpm)    "${SUDO[@]}" dnf install -y "$@" || "${SUDO[@]}" yum install -y "$@" ;;
    suse)   "${SUDO[@]}" zypper --non-interactive install "$@" ;;
    *) return 1 ;;
  esac
}

# ---------------------------------------------------------------------------
# Cleanup (global path so the trap can see it)
# ---------------------------------------------------------------------------
_BUILD_CLEANUP=""
cleanup_build() {
  if [[ -n "$_BUILD_CLEANUP" && -d "$_BUILD_CLEANUP" ]]; then
    rm -rf "$_BUILD_CLEANUP"
  fi
}
trap cleanup_build EXIT

# ---------------------------------------------------------------------------
# Manual download help (this repo never downloads Resolve)
# ---------------------------------------------------------------------------
print_download_help() {
  cat <<EOF >&2

  This script does NOT download DaVinci Resolve — by design.

  Get the installer manually (~5 minutes, no account required):

    1. Open:  https://www.blackmagicdesign.com/products/davinciresolve
    2. Click the DaVinci Resolve (or Studio) download button for Linux.
    3. A registration form appears. You do NOT need a real account.
       Click the small "Download Only" link at the BOTTOM-LEFT of the
       form to skip it and start the download.
    4. Save the file WITHOUT renaming it. Expected name:
         $ZIP_PATTERN
    5. Re-run this script, e.g.:
         ./setup.sh --zip ~/Downloads/DaVinci_Resolve_${EDITION}_*_Linux.zip
       ...or just drop it in ~/Downloads and re-run:
         ./setup.sh

EOF
}

case "$EDITION" in
  studio)
    AUR_PKG="davinci-resolve-studio"
    ZIP_PATTERN="DaVinci_Resolve_Studio_*_Linux.zip"
    ;;
  free)
    AUR_PKG="davinci-resolve"
    ZIP_PATTERN="DaVinci_Resolve_[0-9]*_Linux.zip"
    ;;
  *)
    err "Invalid edition '$EDITION'. Choose 'studio' or 'free'."
    ;;
esac

if [[ "$PATCH" == true && "$EDITION" == "free" ]]; then
  warn "Free edition selected — ignoring --patch/--patch-hook (no license is required)."
  PATCH=false
  PATCH_HOOK=false
fi

find_zip() {
  if [[ -n "$ZIP_PATH" ]]; then
    [[ -f "$ZIP_PATH" ]] || { warn "Zip file not found: $ZIP_PATH"; print_download_help; exit 1; }
    realpath "$ZIP_PATH"; return
  fi
  local search_dirs=("$HOME/Downloads" "$HOME/Downloads/Compressed" "$PWD")
  local match=""
  for dir in "${search_dirs[@]}"; do
    [[ -d "$dir" ]] || continue
    match="$(find "$dir" -maxdepth 1 -type f -name "$ZIP_PATTERN" | sort -V | tail -n 1 || true)"
    if [[ -n "$match" ]]; then realpath "$match"; return; fi
  done
  if [[ "$DRY_RUN" == true ]]; then
    warn "No $ZIP_PATTERN found; using placeholder path for dry-run." >&2
    printf "/path/to/DaVinci_Resolve_%s_21.0.4_Linux.zip\n" "$([[ "$EDITION" == "studio" ]] && echo "Studio" || echo "Free")"
    return
  fi
  warn "Could not find $ZIP_PATTERN in ~/Downloads, ~/Downloads/Compressed or $PWD."
  print_download_help; exit 1
}

# ---------------------------------------------------------------------------
# 1. Dependencies
# ---------------------------------------------------------------------------
install_base_deps() {
  if [[ "$SKIP_DEPS" == true ]]; then warn "Skipping dependencies (--skip-deps)."; return; fi
  pkg_refresh || warn "Package index refresh failed — continuing with what's cached."

  local core=(curl unzip git)
  [[ "$PATCH" == true ]] && core+=(perl)
  [[ "$FAMILY" == "arch" ]] && core+=(base-devel)

  log "Installing core dependencies: ${core[*]}"
  if ! pkg_install "${core[@]}"; then
    err "Could not install core dependencies (${core[*]}). Install them manually and re-run with --skip-deps."
  fi

  local opt=()
  case "$FAMILY" in
    arch)   opt=(libxcrypt-compat glu ffmpeg clinfo) ;;
    debian) opt=(libcrypt1 libglu1-mesa libncurses5 fakeroot ffmpeg clinfo) ;;
    rpm)    opt=(libxcrypt-compat mesa-libGLU ncurses-compat-libs fakeroot ffmpeg clinfo) ;;
    suse)   opt=(libxcrypt-compat libGLU1 libncurses5 fakeroot ffmpeg clinfo) ;;
  esac
  if [[ ${#opt[@]} -gt 0 ]]; then
    log "Installing optional libs (best-effort): ${opt[*]}"
    pkg_install "${opt[@]}" || warn "Some optional packages failed to install. Resolve usually still works; check manually if it doesn't."
  fi
  ok "Dependencies done."
}

# ---------------------------------------------------------------------------
# 2. GPU compute
# ---------------------------------------------------------------------------
install_gpu_compute() {
  if [[ "$SKIP_GPU" == true ]]; then log "Skipping GPU setup (--skip-gpu)."; return; fi

  if [[ "$GPU" == "auto" ]]; then
    local info
    info="$(lspci 2>/dev/null | grep -iE 'vga|3d|display' || true)"
    if   grep -qi "nvidia" <<< "$info"; then GPU="nvidia"
    elif grep -qiE "amd|ati|radeon" <<< "$info"; then GPU="amd"
    elif grep -qi "intel" <<< "$info"; then GPU="intel"
    else GPU="unknown"; fi
    log "Detected GPU vendor: $GPU"
  fi

  local pkgs=()
  case "$GPU:$FAMILY" in
    nvidia:arch)   pkgs=(nvidia-utils opencl-nvidia cuda) ;;
    nvidia:debian) pkgs=(nvidia-driver) ;;                       # non-free repo required
    nvidia:rpm)    pkgs=(akmod-nvidia xorg-x11-drv-nvidia-cuda) ;; # RPM Fusion required
    nvidia:suse)   pkgs=(nvidia-computeG06 nvidia-glG06) ;;
    amd:arch)      pkgs=(rocm-opencl-runtime) ;;
    amd:debian)    pkgs=(rocm-opencl-runtime) ;;
    amd:rpm)       pkgs=(rocm-opencl) ;;
    amd:suse)      pkgs=(rocm-opencl) ;;
    intel:arch)    pkgs=(intel-compute-runtime) ;;
    intel:debian)  pkgs=(intel-opencl-icd) ;;
    intel:rpm)     pkgs=(intel-opencl) ;;
    intel:suse)    pkgs=(intel-opencl) ;;
    *)             pkgs=() ;;
  esac

  if [[ ${#pkgs[@]} -eq 0 ]]; then
    warn "No supported GPU driver mapping for '$GPU' on '$FAMILY'. Install your OpenCL/CUDA driver manually."
    return
  fi

  log "Installing GPU compute: ${pkgs[*]}"
  if ! pkg_install "${pkgs[@]}"; then
    warn "GPU package install failed for $GPU on $FAMILY."
    # AMD/Intel OpenCL fallback via Mesa
    case "$GPU:$FAMILY" in
      amd:debian) pkg_install mesa-opencl-icd    || warn "Mesa OpenCL fallback failed too." ;;
      amd:rpm)    pkg_install mesa-libOpenCL     || warn "Mesa OpenCL fallback failed too." ;;
      amd:suse)   pkg_install Mesa-libOpenCL     || warn "Mesa OpenCL fallback failed too." ;;
    esac
    warn "You may need to enable non-free / RPM Fusion / Packman repositories, then re-run."
  fi

  if command -v clinfo >/dev/null 2>&1; then
    log "OpenCL devices:"
    clinfo -l 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------------------
# 3. Resolve install — distro dispatch
# ---------------------------------------------------------------------------
install_resolve_arch_aur() {
  [[ $EUID -eq 0 ]] && err "Arch AUR builds (makepkg) cannot run as root. Re-run as your normal user."
  local zip; zip="$(find_zip)"
  log "Using installer archive: $zip"
  local build_root="${XDG_CACHE_HOME:-$HOME/.cache}/davinci-resolve-build"
  local pkg_dir="$build_root/$AUR_PKG"
  if [[ "$KEEP_BUILD" == false && "$DRY_RUN" == false ]]; then _BUILD_CLEANUP="$pkg_dir"; fi
  log "Preparing AUR build in $pkg_dir..."
  run rm -rf "$pkg_dir"; run mkdir -p "$build_root"
  run git clone --depth 1 "https://aur.archlinux.org/${AUR_PKG}.git" "$pkg_dir"
  run cp "$zip" "$pkg_dir/"
  log "Building $AUR_PKG with makepkg..."
  if [[ "$DRY_RUN" == true ]]; then
    printf "[dry-run] (cd %q && makepkg -si --noconfirm)\n" "$pkg_dir"
  else
    ( cd "$pkg_dir" && makepkg -si --noconfirm )
  fi
  [[ "$KEEP_BUILD" == false ]] && { run rm -rf "$pkg_dir"; _BUILD_CLEANUP=""; }
  ok "$AUR_PKG installed."
}

install_resolve_run() {
  local zip; zip="$(find_zip)"
  command -v unzip >/dev/null 2>&1 || err "unzip is required (install it and re-run)."
  local extract_dir="${XDG_CACHE_HOME:-$HOME/.cache}/davinci-resolve-build/extract"
  if [[ "$KEEP_BUILD" == false && "$DRY_RUN" == false ]]; then _BUILD_CLEANUP="$extract_dir"; fi
  log "Extracting $(basename "$zip") ..."
  run rm -rf "$extract_dir"; run mkdir -p "$extract_dir"
  run unzip -q "$zip" -d "$extract_dir"
  local runfile
  runfile="$(find "$extract_dir" -maxdepth 2 -type f -name '*.run' | head -n1 || true)"
  [[ -n "$runfile" ]] || err "No .run installer found inside the zip."
  log "Found installer: $(basename "$runfile")"
  run chmod +x "$runfile"

  if [[ "$DRY_RUN" == true ]]; then
    printf "[dry-run] %s %q --accept-licenses --accept-messages --confirm-command install\n" "${SUDO[*]:-}" "$runfile"
    return
  fi

  # Try Qt Installer Framework silent flags, then -i, then interactive GUI.
  if "${SUDO[@]}" "$runfile" --accept-licenses --accept-messages --confirm-command install; then
    ok "Installed (silent)."
  elif "${SUDO[@]}" "$runfile" -i; then
    ok "Installed (-i)."
  else
    warn "Silent install failed. Launching interactive installer — accept the EULA in the window."
    "${SUDO[@]}" "$runfile" || err "Installer failed."
  fi

  [[ -x /opt/resolve/bin/resolve ]] || warn "Installer finished but /opt/resolve/bin/resolve not found — check the installer output."
  [[ "$KEEP_BUILD" == false ]] && { run rm -rf "$extract_dir"; _BUILD_CLEANUP=""; }
}

install_resolve() {
  if [[ "$SKIP_BUILD" == true ]]; then warn "Skipping Resolve install (--skip-build)."; return; fi

  if [[ -x /opt/resolve/bin/resolve ]]; then
    ok "DaVinci Resolve already installed at /opt/resolve — skipping install."
    return
  fi

  case "$FAMILY" in
    arch)
      install_resolve_arch_aur
      ;;
    debian)
      if [[ -n "$DEB_FILE" ]]; then
        [[ -f "$DEB_FILE" ]] || err "Deb file not found: $DEB_FILE"
        log "Installing provided .deb: $DEB_FILE"
        run "${SUDO[@]}" apt-get install -y "$DEB_FILE"
      else
        install_resolve_run
      fi
      ;;
    rpm|suse)
      install_resolve_run
      ;;
    *)
      warn "Unknown distro family — falling back to the generic .run installer."
      install_resolve_run
      ;;
  esac
}

# ---------------------------------------------------------------------------
# 4. License patch (opt-in)
# ---------------------------------------------------------------------------
apply_license_patch() {
  [[ "$PATCH" == false ]] && return

  log "Installing patch tool to /usr/local/bin/davinci-resolve-patch ..."
  run "${SUDO[@]}" install -Dm755 "$SCRIPT_DIR/scripts/patch-resolve.sh" /usr/local/bin/davinci-resolve-patch

  log "Applying license patch..."
  if [[ "$DRY_RUN" == true ]]; then
    printf "[dry-run] %s /usr/local/bin/davinci-resolve-patch\n" "${SUDO[*]:-}"
  else
    if ! "${SUDO[@]}" /usr/local/bin/davinci-resolve-patch; then
      err "Patching failed. If this is a new/unsupported Resolve version, try: ${SUDO[*]:-} /usr/local/bin/davinci-resolve-patch --force"
    fi
  fi
  ok "License patch applied."

  if [[ "$PATCH_HOOK" == false ]]; then
    warn "No auto-repatch hook installed. The patch will be LOST on the next Resolve upgrade."
    warn "Re-run with --patch-only after upgrades, or use --patch-hook (Arch only)."
    return
  fi

  if [[ "$FAMILY" != "arch" ]]; then
    warn "--patch-hook uses a pacman hook and is Arch-only. Skipping on $FAMILY."
    return
  fi

  log "Installing pacman hook (auto re-patch after upgrades)..."
  run "${SUDO[@]}" install -Dm644 "$SCRIPT_DIR/hooks/davinci-resolve-patch.hook" \
      /etc/pacman.d/hooks/davinci-resolve-patch.hook
  ok "Pacman hook installed."
}

# ---------------------------------------------------------------------------
# 5. Wayland / XWayland
# ---------------------------------------------------------------------------
apply_wayland_fix() {
  if [[ "$SKIP_WAYLAND" == true ]]; then log "Skipping Wayland fix (--skip-wayland)."; return; fi

  local sys_desktop="/usr/share/applications/DaVinciResolve.desktop"
  local user_dir="$HOME/.local/share/applications"
  local user_desktop="$user_dir/DaVinciResolve.desktop"

  if [[ "$DRY_RUN" == false && ! -f "$sys_desktop" ]]; then
    warn "$sys_desktop not found; skipping Wayland desktop override."
    return
  fi

  log "Applying XWayland compatibility fix to $user_desktop..."
  run mkdir -p "$user_dir"
  run cp "$sys_desktop" "$user_desktop"
  run sed -i 's|^Exec=/opt/resolve/bin/resolve %u|Exec=env QT_QPA_PLATFORM=xcb GDK_BACKEND=x11 /opt/resolve/bin/resolve %u|g' "$user_desktop"
  ok "XWayland desktop entry configured."
}

# ---------------------------------------------------------------------------
# 6. Audio helper
# ---------------------------------------------------------------------------
install_audio_helper() {
  [[ "$WITH_AUDIO_HELPER" == false ]] && return

  local bin_dir="$HOME/.local/bin"
  local service_dir="$HOME/.local/share/kio/servicemenus"

  log "Installing resolve-audio-fix to $bin_dir..."
  run mkdir -p "$bin_dir"
  run cp "$SCRIPT_DIR/scripts/resolve-audio-fix.sh" "$bin_dir/resolve-audio-fix"
  run chmod +x "$bin_dir/resolve-audio-fix"

  log "Installing Dolphin right-click service menu..."
  run mkdir -p "$service_dir"
  if [[ "$DRY_RUN" == true ]]; then
    printf "[dry-run] write %s/davinci-audio-convert.desktop\n" "$service_dir"
  else
    cat <<'EOF' > "$service_dir/davinci-audio-convert.desktop"
[Desktop Entry]
Type=Service
MimeType=video/mp4;video/quicktime;video/x-matroska;video/webm;
Actions=convertForResolve;

[Desktop Action convertForResolve]
Name=Convert for DaVinci Resolve (PCM Audio)
Icon=edit-copy
Exec=bash -c 'for f in "$@"; do ffmpeg -n -i "$f" -c:v copy -c:a pcm_s16le "${f%.*}_resolve.mov"; done' _ %F
EOF
  fi
  ok "Audio helper installed."
}

# ---------------------------------------------------------------------------
main() {
  detect_family
  install_base_deps
  install_gpu_compute
  install_resolve
  apply_license_patch
  apply_wayland_fix
  install_audio_helper

  echo
  ok "Done! Launch DaVinci Resolve from your application menu or run:"
  printf "  env QT_QPA_PLATFORM=xcb GDK_BACKEND=x11 /opt/resolve/bin/resolve\n"
  if [[ "$PATCH" == true ]]; then
    echo
    printf "  Patch tool:  %s /usr/local/bin/davinci-resolve-patch   (re-apply)\n" "${SUDO[*]:-}"
    printf "  Undo patch:  %s %s/scripts/uninstall-patch.sh\n" "${SUDO[*]:-}" "$SCRIPT_DIR"
  fi
  if [[ "$PATCH" == true && "$PATCH_HOOK" == false ]]; then
    warn "Reminder: no auto-repatch hook — re-apply after each Resolve upgrade."
  fi
}

main
