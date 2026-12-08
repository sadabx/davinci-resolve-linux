# DaVinci Resolve Studio — Linux Setup (all distros)

Automated **setup** for running **DaVinci Resolve Studio** (or the free edition) on Linux:
dependency installation, GPU compute drivers, Resolve installation, Wayland/XWayland
compatibility, and a Linux audio workflow helper. Works on **Arch, Debian/Ubuntu, Fedora/RHEL/
Rocky, openSUSE**, and falls back to the generic `.run` installer on anything else.

The installer is **clean by default**. The license patch layer is **opt-in** via `--patch`.

---

## Supported distributions

The family is detected from the **package manager**, so derivatives work too.

| Family | Package manager | Examples | Resolve install method |
|--------|-----------------|----------|------------------------|
| `arch` | `pacman` | Arch, Manjaro, EndeavourOS, CachyOS | AUR `makepkg` (builds from zip) |
| `debian` | `apt-get` | Debian, Ubuntu, Mint, Pop!_OS, Kali | `.run` installer, or `--deb` (MakeResolveDeb) |
| `rpm` | `dnf` / `yum` | Fedora, RHEL, Rocky, Alma, CentOS Stream | `.run` installer |
| `suse` | `zypper` | openSUSE Leap/Tumbleweed, SLES | `.run` installer |
| other | detected | anything else | `.run` fallback |

> The `rpm`/`suse` families use Blackmagic's official **`.run` installer** — Rocky Linux is
> Blackmagic's officially supported Linux distro, so this is the intended path.

---

## ⚠️ Scope: this repo does not download DaVinci Resolve

This project is **setup only**. It never contacts `blackmagicdesign.com` and never fetches
the installer archive. You download the `.zip` yourself once, then this script takes over.

Reasons this is intentional:

- The vendor URL expires and is tied to a form session; hardcoding it breaks.
- The Arch AUR package stopped auto-fetching the vendor zip, so `makepkg` already expects a local file.
- Keeping the download manual keeps this repo free of vendor URLs, credentials, and expiry churn.

> **Disclaimer:** No binary is modified unless you explicitly pass `--patch`. DaVinci Resolve
> Studio is commercial software — you are expected to own a valid license. Use at your own risk.

---

## Step 0 — Get the installer zip (manual, ~5 min)

1. Open <https://www.blackmagicdesign.com/products/davinciresolve>
2. Click the download button for **DaVinci Resolve** (free) or **DaVinci Resolve Studio**, Linux.
3. A registration form appears. **You do not need a real account.**
   Click the small **"Download Only"** link at the **bottom-left** of the form — this skips
   the form entirely and starts the download.
4. Save the file **without renaming it**. Expected names:
   - Studio: `DaVinci_Resolve_Studio_<version>_Linux.zip`
   - Free: `DaVinci_Resolve_<version>_Linux.zip`
5. Leave it in `~/Downloads` (or `~/Downloads/Compressed`), or note the path for `--zip`.

If the download link reports *"This URL is invalid or has expired"*, go back to the page and click
**Download Only** again — the link is generated per session.

---

## What it automates

| Step | Action | Flag to skip |
|------|--------|--------------|
| 1 | Dependencies via your distro's package manager (core fatal, libs best-effort) | `--skip-deps` |
| 2 | GPU compute (NVIDIA / AMD / Intel, auto-detected via `lspci`) | `--skip-gpu` |
| 3 | Resolve install — AUR on Arch, `.run` elsewhere | `--skip-build` |
| 4 | **Optional** license patch + `blackmagic.lic` + pacman re-patch hook | *(off by default)* |
| 5 | XWayland `.desktop` override (`QT_QPA_PLATFORM=xcb GDK_BACKEND=x11`) | `--skip-wayland` |
| 6 | **Optional** `resolve-audio-fix` (PCM remux) + Dolphin menu | *(off by default)* |

---

## Repository layout

```
davinci-resolve-linux/
├── bootstrap.sh                      # curl one-liner bootstrapper
├── setup.sh                          # main installer (multi-distro)
├── scripts/
│   ├── patch-resolve.sh              # idempotent patch + license writer (installed to /usr/local/bin)
│   ├── uninstall-patch.sh            # removes hook + tool, restores resolve.orig
│   └── resolve-audio-fix.sh          # AAC -> PCM lossless remux helper
├── hooks/
│   └── davinci-resolve-patch.hook    # pacman hook (Arch only; installed with --patch-hook)
├── LICENSE
├── README.md
└── .gitignore
```

> Note: the folder used to be called `davinci-resolve-arch`; it's now `davinci-resolve-linux`
> because the installer is multi-distro.

---

## Quick start

### One-line `curl` shortcut
```bash
curl -fsSL https://raw.githubusercontent.com/sadabx/davinci-resolve-linux/main/bootstrap.sh | bash
```

Pass any flags after `bash -s --`:
```bash
curl -fsSL https://raw.githubusercontent.com/sadabx/davinci-resolve-linux/main/bootstrap.sh | bash -s -- --with-audio-helper
```

### Or clone manually
```bash
git clone https://github.com/sadabx/davinci-resolve-linux.git
cd davinci-resolve-linux
chmod +x setup.sh scripts/*.sh

# zip already in ~/Downloads:
./setup.sh

# or point at it explicitly:
./setup.sh --zip ~/Downloads/DaVinci_Resolve_Studio_21.0.4_Linux.zip
```

Zip discovery order: `--zip` → `~/Downloads` → `~/Downloads/Compressed` → current directory.
If nothing is found, the script prints the Step 0 instructions and exits **without downloading**.

---

## Flags

```
Install:
  --zip <path>           Path to DaVinci_Resolve_[Studio_]<ver>_Linux.zip
  --deb <path>           Debian only: install a pre-built .deb (MakeResolveDeb) instead of .run
  --edition <type>       'studio' (default) or 'free'
  --gpu <vendor>         auto|nvidia|amd|intel (default: auto)
  --skip-deps            Skip dependency installation
  --skip-gpu             Skip GPU driver/compute installation
  --skip-build           Skip Resolve install
  --skip-wayland         Skip XWayland .desktop override
  --with-audio-helper    Install resolve-audio-fix + Dolphin menu
  --keep-build           Keep the temporary extraction/build directory
  --dry-run              Print actions without executing them

Patch (opt-in, Studio only):
  --patch                Apply patch + write license after install
  --patch-hook           Also install the pacman re-patch hook (Arch only; implies --patch)
  --patch-only           Patch an existing install only (implies all --skip-* + --patch)
```

Typical combinations:

```bash
./setup.sh                                      # clean install, no patch
./setup.sh --patch                              # install + patch
./setup.sh --patch-hook                         # Arch: install + patch + survive upgrades
./setup.sh --edition free --with-audio-helper   # free edition + audio helper
./setup.sh --deb ./davinci-resolve_21.0.4.deb   # Debian: install a MakeResolveDeb package
./setup.sh --dry-run                            # preview everything
```

---

## Per-distro notes

### Arch
- Run `./setup.sh` as your **normal user** (not `root` / `sudo`), since `makepkg` refuses to run as root.
- Installs `base-devel`, builds the AUR package `davinci-resolve-studio` with `makepkg`.
- `--patch-hook` installs a **pacman hook** that re-applies the patch after upgrades.

### Debian / Ubuntu / Mint / Pop
- Default: extracts the zip and runs Blackmagic's `.run` installer.
- NVIDIA needs the **non-free**/`restricted` repo enabled (the script tries `nvidia-driver`).
- Prefer a proper package? Build one with [MakeResolveDeb](https://www.danieltufvesson.com/makeresolvedeb)
  and install with `--deb ./davinci-resolve_<ver>.deb`. That bundles the library fixes for you.

### Fedora / RHEL / Rocky / Alma
- Rocky is Blackmagic's **officially supported** Linux distro; the `.run` path is native here.
- Enable **RPM Fusion** for NVIDIA (`akmod-nvidia`) and for `ffmpeg` (the audio helper needs it).
- The script installs `nvidia-compute`/CUDA runtime via the driver packages; no full toolkit needed.

### openSUSE / SLES
- `.run` installer; enable the **NVIDIA** repo for `nvidia-computeG06`, and **Packman** for `ffmpeg`.

### Anything else
- Falls back to the `.run` installer. Install your OpenCL/CUDA driver and `unzip`/`curl`/`git` first.

---

## The patch layer

`--patch` does three things:

1. Installs `scripts/patch-resolve.sh` to `/usr/local/bin/davinci-resolve-patch`.
2. Runs it: backs up `/opt/resolve/bin/resolve` **once** to `resolve.orig`, applies the three
   byte patches, writes `/opt/resolve/.license/blackmagic.lic`.
3. `--patch-hook` additionally installs a pacman hook (Arch only) to re-apply after upgrades.

### Why the hook matters (and why it's Arch-only)

The patch lives inside the binary. A package upgrade replaces that binary, so the patch is gone.
On Arch the hook re-runs the patch tool **after** every install/upgrade transaction:

```ini
[Trigger]
Operation = Install
Operation = Upgrade
Type = Package
Target = davinci-resolve-studio

[Action]
Description = Re-applying DaVinci Resolve license patch...
When = PostTransaction
Exec = /bin/sh -c 'test -x /usr/local/bin/davinci-resolve-patch && /usr/local/bin/davinci-resolve-patch --quiet || true'
```

The `test -x` guard means the hook is harmless if you remove the tool. On other distros there is
no package-manager hook (the `.run` has no upgrade manager), so re-run `--patch-only` after you
reinstall Resolve. (You could wire the same logic into an `apt`/`dnf` post-invoke hook — the
script tells you when the patch is unprotected.)

### Safety behaviour of the patch tool

| Binary state | Result |
|---|---|
| Already patched | No-op, license rewritten |
| Known unpatched signature | Back up once → patch → verify |
| Unknown signature (new version) | **Aborts, modifies nothing**, tells you to use `--force` |

It never silently mangles an unsupported build.

### Manual use

```bash
sudo /usr/local/bin/davinci-resolve-patch            # apply / re-apply
sudo /usr/local/bin/davinci-resolve-patch --force    # override unknown-signature guard
sudo /usr/local/bin/davinci-resolve-patch --quiet    # quiet (used by the Arch hook)
sudo ./scripts/uninstall-patch.sh                    # undo everything, restore original
```

---

## Post-install verification

### GPU / OpenCL

```bash
clinfo -l
```

In Resolve: **Preferences → Memory and GPU** — NVIDIA should show `CUDA` (or `Auto`); AMD/Intel `OpenCL`.

### Patch applied?

```bash
perl -0777 -ne 'my $c = () = /\x03\x00\x89\x45\xFC\x83\x7D\xFC\x00\xEB\x11/g; print "patched_markers=$c\n"' /opt/resolve/bin/resolve
cat /opt/resolve/.license/blackmagic.lic
```

### Audio on Linux

Resolve on Linux does **not** decode AAC audio in `.mp4`/`.mov` — imported clips appear silent.

**OBS (record it right):** Settings → Output → **Advanced** → Recording tab:
- Format: `Hybrid MOV (.mov)` or `QuickTime (.mov)`
- Video Encoder: your GPU encoder
- **Audio Encoder: `FFmpeg PCM (16-bit)`**

**Existing files:** run the helper (lossless video copy, ~1–2 s):

```bash
./scripts/resolve-audio-fix.sh video1.mp4 video2.mkv
# or, if installed:
~/.local/bin/resolve-audio-fix video.mp4
```

---

## Pushing to your own GitHub repo

```bash
cd davinci-resolve-linux
git branch -M main
git remote add origin git@github.com:<you>/davinci-resolve-linux.git
git push -u origin main
```

The included `.gitignore` keeps `*.zip` out of the repo — the installer archive never gets committed.

---

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `Could not find DaVinci_Resolve_*_Linux.zip` | Follow **Step 0** (Download Only link); keep the filename unchanged |
| Downloaded file is `.run` instead of `.zip` | You grabbed the wrong file — pick the Linux **zip** |
| "This URL is invalid or has expired" | Re-open the download page, click **Download Only** again |
| NVIDIA OpenCL missing on Debian/Ubuntu | Enable **non-free**/`restricted`, install `nvidia-driver` |
| NVIDIA OpenCL missing on Fedora/RHEL | Enable **RPM Fusion**, install `akmod-nvidia xorg-x11-drv-nvidia-cuda` |
| `ffmpeg` missing on Fedora | Enable **RPM Fusion**, `dnf install ffmpeg` |
| Build/install fails with no disk space | Need ~60 GB free in `~/.cache`; `/tmp` is tmpfs and is deliberately avoided |
| `.run` installer opens a GUI / asks for EULA | The script tries silent flags first; if it can't, accept once in the window — everything else is already automated |
| `No known patch signature found` | Resolve version unsupported — verify with `--force`, or wait for a pattern update |
| Patch lost after reinstall | No hook on non-Arch — re-run `sudo ./setup.sh --patch-only` |
| App crashes on launch under Wayland | Re-run `./setup.sh --skip-deps --skip-gpu --skip-build` or launch with `env QT_QPA_PLATFORM=xcb GDK_BACKEND=x11 /opt/resolve/bin/resolve` |
| `clinfo` shows no devices | Install the right compute driver (`--gpu nvidia|amd|intel`) |
| Imported clips have no audio | Run `resolve-audio-fix.sh` (AAC → PCM) |
