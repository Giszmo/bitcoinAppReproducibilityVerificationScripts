#!/bin/bash
#
# specterwindows_build.sh - Specter Desktop Windows (specterd) Reproducible Build Verifier
# Version: v0.1.0
# Last modified by: Danny Garcia, Carol (Buzz), Claude Code
# Last modified on: 2026-12-02
# Organization: WalletScrutiny.com
# Project: https://github.com/cryptoadvance/specter-desktop
# LICENSE: MIT License
#
# TECHNICAL DISCLAIMER: provided for reproducible build verification only, without warranty of
# security, functionality or fitness for any purpose. Users assume all risks of running it.
# LEGAL DISCLAIMER: an independent verification tool, not affiliated with or endorsed by Specter.
# All trademarks belong to their respective owners.
#
# Rebuilds specterd-vX.Y.Z-win64.zip like release.yml job build-specterd-windows at the release tag,
# in a Windows Server 2022 VM (dockurr/windows, per-run overlay of a read-only golden image), with the
# release runner's SDK. The verdict compares the zip byte for byte. Diagnostics: specterd.exe, a zip
# of the rebuilt exe with the official mtime, and on an exe difference both PyInstaller archives.
#
# Shared steps come from ws-rb-core 1.1.0, pinned by sha256. Usage: --help.
#

set -euo pipefail

SCRIPT_VERSION="v0.1.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1)" || true
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
printf '%s %s sha256:%s\n' "$(basename "$SCRIPT_PATH")" "$SCRIPT_VERSION" "$SCRIPT_SHA256"

# ---- WalletScrutiny library (GitLab #1023), pinned by sha256 ------------------
# Goes in each build script right after its self-hash line, before anything else.
# Source: WS_LIB_FILE (offline, must match), else the cache, else GitLab by
# commit. Nothing else. A wrong hash is rejected whichever source sent it.
# No matching copy, or a different version inside: no verdict, no YAML, exit 2.
# First, before anything can fail: no earlier verdict may survive this run. A run
# that holds this folder's lock is still writing its own; that one stays, and the
# library refuses this run when it takes the lock.
WS_LIB_DIR0="$(dirname "$(readlink -f "$0")")"
if command -v flock >/dev/null 2>&1; then
  flock -n "$WS_LIB_DIR0/.comparison_results.lock" true 2>/dev/null && rm -f -- "$WS_LIB_DIR0/COMPARISON_RESULTS.yaml"
else
  WS_LIB_P="$(cat "$WS_LIB_DIR0/.comparison_results.lock.d/pid" 2>/dev/null || true)"
  case "$WS_LIB_P" in ''|*[!0-9]*) WS_LIB_P="";; esac
  { [ -n "$WS_LIB_P" ] && kill -0 "$WS_LIB_P" 2>/dev/null; } || rm -f -- "$WS_LIB_DIR0/COMPARISON_RESULTS.yaml"
fi
WS_LIB=ws-rb-core WS_LIB_VERSION=1.1.0
WS_LIB_REV=3bafe3b5961f11bcf1fa4fbbe3f4f206d53a61d0 WS_LIB_SHA256=4f0920dc8edb1e07aefbb4748d72fd3cc011eb769aaa40de8b5a6a9026312c7e
ws_lib_load() {
  local c f u t=""
  ws_lib_ok() { [ "$(sha256sum "$1" 2>/dev/null | cut -d' ' -f1)" = "$WS_LIB_SHA256" ]; }
  if [ -n "${WS_LIB_FILE:-}" ]; then
    f="$WS_LIB_FILE"
    ws_lib_ok "$f" || { echo "[FAIL] WS_LIB_FILE $f is not sha256 $WS_LIB_SHA256: no verdict" >&2; exit 2; }
  else
    # Cache in XDG_CACHE_HOME or HOME; with neither, or no way to create it, a
    # temporary folder for this run only. Every copy is hash-checked either way.
    c="${XDG_CACHE_HOME:-${HOME:+$HOME/.cache}}"
    if [ -n "$c" ] && mkdir -p "$c/ws-rb-lib" 2>/dev/null; then c="$c/ws-rb-lib"
    else t="$(mktemp -d 2>/dev/null)" || { echo "[FAIL] no folder to fetch $WS_LIB into: no verdict" >&2; exit 2; }; c="$t"; fi
    f="$c/$WS_LIB_SHA256.sh"
    if ! ws_lib_ok "$f"; then
      u="https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$WS_LIB_REV/scripts/rb/lib/$WS_LIB-$WS_LIB_VERSION.sh"
      curl -fsSL --max-time 60 -o "$f.$$" "$u" 2>/dev/null && ws_lib_ok "$f.$$" && mv -f "$f.$$" "$f"
      rm -f "$f.$$"
    fi
  fi
  ws_lib_ok "$f" || { [ -z "$t" ] || rm -rf -- "$t"; echo "[FAIL] $WS_LIB $WS_LIB_VERSION ($WS_LIB_SHA256) unavailable or altered: no verdict" >&2; exit 2; }
  # 1.1.0 and later mount this file into the build container (WS_LIB_PATH)
  # and remove a temporary folder on exit; for 1.0.0 it goes now.
  WS_LIB_PATH="$f" WS_LIB_TMP="$t"
  . "$f"
  [ -z "$t" ] || [ -n "${WS_LIB_MOUNT:-}" ] || rm -rf -- "$t"
  [ "${WS_LIB_LOADED_VERSION:-}" = "$WS_LIB_VERSION" ] || { echo "[FAIL] $f holds ${WS_LIB_LOADED_VERSION:-no version}, not $WS_LIB_VERSION: no verdict" >&2; exit 2; }
  echo "Library: $WS_LIB $WS_LIB_VERSION sha256: $WS_LIB_SHA256"
}
ws_lib_load


APP_ID="specter"
APP_NAME="Specter Desktop specterd (Windows)"
GH_REPO="cryptoadvance/specter-desktop"
MIN_VERSION="2.4.0"

APP_VERSION=""
APP_ARCH="x86_64-windows"
APP_TYPE="tarball"
BINARY_PATH=""
GIT_IMAGE="${GIT_IMAGE:-docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf}"
WIN_IMAGE="docker.io/dockurr/windows@sha256:16fd7c39a3e48bb946d29c59dc6015942e5b900a1fa5d7e5552053bfc48ee2ea"
GOLDEN_DIR="${WS_WINDOWS_GOLDEN:-/var/lib/walletscrutiny-windows/golden-2022}"
VM_KEY="${WS_WINDOWS_KEY:-/var/lib/walletscrutiny-windows/vm-key/ws-windows-vm}"
VM_RAM="${WS_WINDOWS_RAM:-8G}"
WORK_DIR=""
VM_NAME=""
VM_PORT=""
SSH_HELPER=""
TOOLS_USER=()
RESOLVED_COMMIT="unknown"
ASSET_NAME=""
OFF_SHA="N/A"
OFF_EXE_SHA="N/A"
BUILT_SHA="N/A"
CTL_SHA=""
BUILT_EXE_SHA="N/A"
CUTOFF=""
HASHSEED="not set"
SDE="not set"
DIFF_NOTE=""
DLL_NOTE=""
DLL_SRC_NOTE=""
PE_NOTE=""
ZIP_NOTE=""
PHASE_TIMES=""
# Elapsed time of a phase, for the results block.
phase_done() { PHASE_TIMES+="${1}: $(( (SECONDS - PHASE_T0) / 60 )) min $(( (SECONDS - PHASE_T0) % 60 )) s"$'\n'; PHASE_T0=$SECONDS; }
PHASE_T0=0

# "Specter Signer 2026", named in the v2.3.0 release notes (same key as specterdesktop_build.sh).
SIGNER_FPR="9DC33CA830589DE3B3225C26EEF5756B2EA42349"
SIG_MANIFEST_STATUS="[WARNING] Manifest signature not checked"
SIG_DIGEST_STATUS="[WARNING] Digests not checked against a signed manifest"
SIG_WARNINGS=""

# The 2.4.0 release job 141781893400 ran on windows-2025-vs2026 20261123.321.1: SDK 10.1.26100.9457,
# setup-python 3.10.11, pip 26.3, PyInstaller 6.11.1, hooks-contrib 2026.10, 7-Zip 26.06. Keep nw.ps1 in sync.
SDK_VERSION="10.1.26100.9457"
PY_VERSION="3.10.11"
# libusb 1.0.23 release (libusb-1.0.23.7z, MS64/dll), as committed in pyinstaller/windll.
LIBUSB_SHA="bcf88a319e018888316305f3ee777229643c723eb02f779b08d4da55aef7e723"

die_build() { ws_error "$1"; ws_write_yaml ftbfs "$1"; exit "$WS_EXIT_FAIL"; }
die_provenance() { ws_no_verdict "PROVENANCE FAILURE: $1. The artifact compared is not the file upstream signed."; }

# Tools from the pinned git image, WORK_DIR at /w.
tools_c() {
    local tool="$1"; shift
    ws_ctr run --rm "${TOOLS_USER[@]}" -e GITHUB_TOKEN -v "${WORK_DIR}:/w" -w /w \
        --entrypoint "$tool" "$GIT_IMAGE" "$@"
}
gpg_c() { tools_c gpg --homedir /w/gnupg --no-autostart "$@"; }

# GitHub hosts: token first, then anonymous. Other hosts never see the token.
gh_wget() {
    local rel="${1#"${WORK_DIR}"/}" url="$2"
    case "$url" in
        https://github.com/*|https://api.github.com/*) ;;
        *) GITHUB_TOKEN="" tools_c wget -q -O "$rel" "$url" 2>/dev/null; return ;;
    esac
    # shellcheck disable=SC2016
    tools_c sh -c 'if [ -n "${GITHUB_TOKEN:-}" ]; then
            wget -q --header="Authorization: token ${GITHUB_TOKEN}" -O "$1" "$2" 2>/dev/null && exit 0
            echo "[WARN] Token download failed, retrying anonymously: $2"
        fi
        wget -q -O "$1" "$2" 2>/dev/null' sh "$rel" "$url"
}

ws_sha256() { [[ -f "$1" ]] && sha256sum "$1" | awk '{print $1}' || echo "N/A"; }

is_rootless() {
    local r=""
    case "$WS_ENGINE" in
        podman) r="$(ws_ctr info --format '{{.Host.Security.Rootless}}' 2>/dev/null || true)" ;;
        docker) ws_ctr info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless && r=true ;;
    esac
    [[ "$r" == "true" ]]
}

parse_args() {
    if [[ $# -eq 0 ]]; then
        echo "Usage: $0 --version VERSION [--binary FILE|DIR] [--arch x86_64-windows] [--type tarball] [--golden DIR]"
        exit "$WS_EXIT_INVALID"
    fi
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --version) ws_require_value "$1" "${2:-}"; APP_VERSION="$2"; shift 2 ;;
            --binary)  ws_require_value "$1" "${2:-}"; BINARY_PATH="$2"; shift 2 ;;
            --arch)    ws_require_value "$1" "${2:-}"; APP_ARCH="$2"; shift 2 ;;
            --type)    ws_require_value "$1" "${2:-}"; APP_TYPE="$2"; shift 2 ;;
            --golden)  ws_require_value "$1" "${2:-}"; GOLDEN_DIR="$2"; shift 2 ;;
            --apk)
                if [[ $# -ge 2 && "${2:-}" != --* ]]; then shift 2; else shift; fi
                ws_warn "--apk is not applicable for desktop builds (ignored)" ;;
            --help) show_help; exit 0 ;;
            *) ws_unknown_arg "$@"; shift "$WS_SHIFT" ;;
        esac
    done
    [[ -n "$APP_VERSION" ]] || ws_invalid "--version is required"
    APP_VERSION="${APP_VERSION#v}"
    [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "Invalid --version '${APP_VERSION}' (expected e.g. 2.4.0)"
    case "$APP_ARCH" in
        x86_64-windows|win64|windows) APP_ARCH="x86_64-windows" ;;
        *) ws_invalid "Unsupported --arch '${APP_ARCH}'; only x86_64-windows is implemented" ;;
    esac
    case "$APP_TYPE" in
        tarball|specterd|zip) APP_TYPE="tarball" ;;
        *) ws_invalid "Unsupported --type '${APP_TYPE}'; only tarball (specterd-vX.Y.Z-win64.zip) is implemented, the installer is not yet" ;;
    esac
    [[ "$(printf '%s\n' "$MIN_VERSION" "$APP_VERSION" | sort -V | head -1)" == "$MIN_VERSION" ]] \
        || ws_invalid "Version ${APP_VERSION} predates ${MIN_VERSION}; the Windows toolchain is pinned from the ${MIN_VERSION} release job"
    ASSET_NAME="specterd-v${APP_VERSION}-win64.zip"
    if [[ -n "$BINARY_PATH" ]]; then
        [[ -e "$BINARY_PATH" ]] || ws_invalid "--binary path does not exist: $BINARY_PATH"
        BINARY_PATH="$(realpath "$BINARY_PATH")"
        # ABS passes a directory when a submission has several files.
        if [[ -d "$BINARY_PATH" ]]; then
            [[ -f "$BINARY_PATH/$ASSET_NAME" ]] || ws_invalid "--binary directory holds no ${ASSET_NAME}"
            BINARY_PATH="$BINARY_PATH/$ASSET_NAME"
        fi
        [[ "$(head -c 4 "$BINARY_PATH" | od -An -tx1 | tr -d ' \n')" == 504b0304 ]] || ws_invalid "--binary is not a ZIP file"
    fi
}

show_help() {
    cat << 'EOF'
specterwindows_build.sh - Specter Desktop specterd (Windows) Reproducible Build Verification

USAGE: specterwindows_build.sh --version VERSION [OPTIONS]
  --version VERSION    Release version, 2.4.0 or later (v prefix optional)
  --binary FILE|DIR    Official specterd-vX.Y.Z-win64.zip, or a folder holding it (skips the download)
  --arch ARCH          x86_64-windows (default, only value)
  --type TYPE          tarball (default, only value: the specterd zip)
  --golden DIR         Golden image folder (default $WS_WINDOWS_GOLDEN, else /var/lib/...)

ENVIRONMENT: GITHUB_TOKEN (GitHub downloads), WS_WINDOWS_GOLDEN, WS_WINDOWS_KEY (VM SSH key), WS_WINDOWS_RAM (8G)

REQUIREMENTS: podman or docker, read/write /dev/kvm, read access to the golden image and VM key; a
normal user. The Windows SDK, Python and 7-Zip are installed per run in the throwaway VM, hash-checked.

EXIT CODES: 0 reproducible (zip byte-for-byte equal); 1 differences, ftbfs, or no verdict (host,
network, VM); 2 invalid parameters or ws-rb-core not loaded; 130 interrupted (no verdict)

OUTPUT: COMPARISON_RESULTS.yaml next to this script; $WORK_DIR/built/ (rebuilt zip and exe),
$WORK_DIR/diff/ (zip cmp, manifests, DLL versions)
EOF
}

setup_workdir() {
    ws_workspace specterwin "$APP_VERSION" "$APP_ARCH"
    WORK_DIR="$WS_WORKDIR"
    mkdir -p "$WORK_DIR"/{official,built,vm,diff}
}

# Run first by ws_on_exit: remove the VM, hand files back, delete vm/ (overlays, key copy).
ws_cleanup_hook() {
    [[ -z "$VM_NAME" ]] || ws_ctr rm -f "$VM_NAME" > /dev/null 2>&1 || true
    [[ -z "$SSH_HELPER" ]] || ws_ctr rm -f "$SSH_HELPER" > /dev/null 2>&1 || true
    [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] || return 0
    ws_hand_back
    chmod -R u+rwX "$WORK_DIR" > /dev/null 2>&1 || true
    rm -rf "${WORK_DIR}/vm" || true
}

check_prereqs() {
    local f ends
    [[ -r /dev/kvm && -w /dev/kvm ]] || ws_no_verdict "/dev/kvm is not readable and writable for $(id -un) (needs the kvm group)"
    [[ -e /dev/net/tun ]] || ws_no_verdict "/dev/net/tun is missing"
    for f in storage/data.qcow2 storage2/data2.qcow2 storage/windows.boot GOLDEN-INFO.txt; do
        [[ -r "${GOLDEN_DIR}/${f}" ]] || ws_no_verdict "Golden image file not readable: ${GOLDEN_DIR}/${f} (needs the windows-images group)"
    done
    [[ -r "$VM_KEY" ]] || ws_no_verdict "VM SSH key not readable: ${VM_KEY}"
    ends="$(grep -oE 'evaluation ends ~?[0-9]{4}-[0-9]{2}-[0-9]{2}' "${GOLDEN_DIR}/GOLDEN-INFO.txt" | grep -oE '[0-9-]{10}' | head -1 || true)"
    [[ -n "$ends" ]] || ws_no_verdict "GOLDEN-INFO.txt has no 'evaluation ends YYYY-MM-DD' line"
    [[ "$(date -u +%F)" < "$ends" ]] || ws_no_verdict "The golden image's Windows evaluation ended on ${ends}; rebuild it (#984 runbook)"
    ws_ok "Prerequisites: /dev/kvm, golden image ${GOLDEN_DIR} (evaluation ends ${ends}), VM key"
}

prepare_official() {
    local dest="${WORK_DIR}/official/${ASSET_NAME}" url="https://github.com/${GH_REPO}/releases/download/v${APP_VERSION}/${ASSET_NAME}"
    if [[ -n "$BINARY_PATH" ]]; then
        [[ "$(basename "$BINARY_PATH")" == "$ASSET_NAME" ]] \
            || ws_warn "--binary is named $(basename "$BINARY_PATH"), expected ${ASSET_NAME}; compared as ${ASSET_NAME}"
        cp "$BINARY_PATH" "$dest"
    else
        ws_info "Downloading official release: $url"
        gh_wget "$dest" "$url" || ws_no_verdict "Failed to download: $url"
    fi
    OFF_SHA="$(ws_sha256 "$dest")"
    ws_ok "Official ${ASSET_NAME} ($(stat -c%s "$dest") bytes) sha256 ${OFF_SHA}"
    # shellcheck disable=SC2016
    tools_c sh -c 'unzip -p "official/$1" specterd.exe > official/specterd.exe' sh "$ASSET_NAME" \
        || ws_no_verdict "The official zip has no specterd.exe"
    OFF_EXE_SHA="$(ws_sha256 "${WORK_DIR}/official/specterd.exe")"
    ws_ok "Official specterd.exe sha256 ${OFF_EXE_SHA}"
}

# SHA256SUMS signed by the pinned key; a signed manifest that disagrees is fatal (no verdict).
verify_official_signature() {
    local base="https://github.com/${GH_REPO}/releases/download/v${APP_VERSION}" out listed signed=false
    echo ""; ws_info "Verifying release manifest signature (gpg in a container)..."
    if ! gh_wget "${WORK_DIR}/SHA256SUMS" "${base}/SHA256SUMS" || ! gh_wget "${WORK_DIR}/SHA256SUMS.asc" "${base}/SHA256SUMS.asc"; then
        SIG_MANIFEST_STATUS="[WARNING] SHA256SUMS or SHA256SUMS.asc not published"
        SIG_WARNINGS+=$'\n- No signed manifest was retrievable; digests not cross-checked.'
        return 0
    fi
    mkdir -p "${WORK_DIR}/gnupg"; chmod 700 "${WORK_DIR}/gnupg"
    if GITHUB_TOKEN="" tools_c wget -q -T 60 -O signer.asc \
            "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x${SIGNER_FPR}" 2>/dev/null \
            && gpg_c --batch --quiet --import /w/signer.asc >/dev/null 2>&1; then
        out="$(gpg_c --batch --status-fd 1 --verify /w/SHA256SUMS.asc /w/SHA256SUMS 2>/dev/null || true)"
        grep -q "^\[GNUPG:\] BADSIG " <<<"$out" && ws_no_verdict "SHA256SUMS.asc is a BAD signature"
        if grep -q "^\[GNUPG:\] GOODSIG " <<<"$out" && grep -qE "^\[GNUPG:\] VALIDSIG ${SIGNER_FPR} " <<<"$out"; then
            signed=true
            SIG_MANIFEST_STATUS="[OK] Good signature on SHA256SUMS from pinned key ${SIGNER_FPR}"
            ws_ok "Good signature on SHA256SUMS from the pinned release key"
        else
            SIG_MANIFEST_STATUS="[WARNING] No valid signature from ${SIGNER_FPR} on SHA256SUMS"
            SIG_WARNINGS+=$'\n- gpg reported no valid signature from the pinned key over the release manifest.'
        fi
    else
        SIG_MANIFEST_STATUS="[WARNING] Release key ${SIGNER_FPR} could not be retrieved"
        SIG_WARNINGS+=$'\n- The pinned release key could not be fetched; signature not verified.'
    fi
    SIG_DIGEST_STATUS="[OK] Measured digest matches the signed manifest"
    listed="$(awk -v n="$ASSET_NAME" '$2 == n || $2 == "*" n {print $1}' "${WORK_DIR}/SHA256SUMS")"
    if [[ "${listed,,}" != "$OFF_SHA" ]]; then
        [[ "$signed" == true ]] && die_provenance "${ASSET_NAME} is missing from, or does not match, the signed SHA256SUMS"
        SIG_WARNINGS+=$'\n'"- ${ASSET_NAME} does not match the (unverified) manifest entry."
    fi
    [[ "$signed" == true ]] || SIG_DIGEST_STATUS="[WARNING] Digest checked only against an unverified manifest"
}

resolve_commit() {
    local out
    out="$(ws_ctr run --rm "$GIT_IMAGE" ls-remote "https://github.com/${GH_REPO}.git" \
        "refs/tags/v${APP_VERSION}^{}" "refs/tags/v${APP_VERSION}" 2>/dev/null || true)"
    RESOLVED_COMMIT="$(printf '%s\n' "$out" | awk 'END{print $1}')"
    [[ "$RESOLVED_COMMIT" =~ ^[0-9a-f]{40}$ ]] \
        || ws_no_verdict "Could not resolve tag v${APP_VERSION} to a commit; refusing to attribute a build to it"
    ws_ok "Tag v${APP_VERSION} = commit ${RESOLVED_COMMIT}"
}

# The tag's release.yml must still run the replayed steps; PYTHONHASHSEED and SOURCE_DATE_EPOCH come
# from its job when set (not in 2.4.0).
check_workflow() {
    local wf="${WORK_DIR}/release.yml" job="${WORK_DIR}/job-windows.yml" l v
    gh_wget "$wf" "https://raw.githubusercontent.com/${GH_REPO}/${RESOLVED_COMMIT}/.github/workflows/release.yml" \
        || ws_no_verdict "Could not fetch release.yml at ${RESOLVED_COMMIT}"
    awk '/^  build-specterd-windows:/{f=1;print;next} f&&/^  [A-Za-z0-9_-]+:/{f=0} f' "$wf" > "$job"
    [[ -s "$job" ]] || ws_no_verdict "release.yml at the tag has no build-specterd-windows job"
    grep -qE "^  PYTHON_VERSION: [\"']?3\.10[\"']?$" "$wf" || ws_no_verdict "release.yml does not set PYTHON_VERSION 3.10; this script pins Python ${PY_VERSION}"
    while IFS= read -r l; do
        grep -qF -- "$l" "$job" || ws_no_verdict "release.yml build-specterd-windows no longer runs '${l}'; update this script"
    done << 'EOF'
runs-on: windows-latest
python-version: ${{ env.PYTHON_VERSION }}
pip install virtualenv
virtualenv --python=python${{ env.PYTHON_VERSION }} .buildenv
pip install colorama
pip install -r requirements.txt --require-hashes
pip install -e ".[test]"
pip install build==0.10.0
python -m build
pip install ./dist/cryptoadvance_specter-*.whl
pip install -r requirements.txt
echo "$VERSION" > pyinstaller/version.txt
pyinstaller specterd.spec
7z a ../../release/specterd-${VERSION}-win64.zip specterd.exe
EOF
    for v in PYTHONHASHSEED SOURCE_DATE_EPOCH; do
        l="$(awk -v k="$v:" '$1 == k {x=$2; gsub(/["\047]/, "", x); print x; exit}' "$job")"
        [[ -z "$l" || "$l" =~ ^[0-9]+$ ]] || ws_no_verdict "release.yml sets ${v} to '${l}', which this script does not handle"
        [[ -z "$l" ]] && continue
        if [[ "$v" == PYTHONHASHSEED ]]; then HASHSEED="$l"; else SDE="$l"; fi
    done
    ws_ok "release.yml build-specterd-windows matches the replayed steps (PYTHONHASHSEED ${HASHSEED}, SOURCE_DATE_EPOCH ${SDE})"
}

# ssh/scp from a helper container on the host network; the VM port listens on 127.0.0.1 only.
# The VM is per-run and local, so its host key is not pinned.
SSH_OPTS=(-i /k -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
          -o ServerAliveInterval=30 -o ServerAliveCountMax=20 -o ConnectTimeout=15)
# SSH_NAME (optional) names the helper container, so the EXIT trap can remove it.
vm_ssh() {
    local n=(); [[ -n "${SSH_NAME:-}" ]] && n=(--name "$SSH_NAME")
    ws_ctr run --rm -i "${n[@]}" --network host -v "${WORK_DIR}/vm/key:/k:ro" --entrypoint ssh \
        "$GIT_IMAGE" "${SSH_OPTS[@]}" -p "$VM_PORT" Docker@127.0.0.1 "$@"
}
# A failed copy means no verdict, except while diffing a known mismatch (COPY_SOFT=true):
# then it only warns, so the verdict stays not_reproducible.
COPY_SOFT=false
copy_fail() { [[ "$COPY_SOFT" == true ]] && { ws_warn "$1"; return 1; }; ws_no_verdict "$1"; }
# Copy a host file into the VM, then check its sha256 there.
vm_push() {
    local src="$1" dst="$2" got
    ws_ctr run --rm --network host -v "${WORK_DIR}/vm/key:/k:ro" -v "${src}:/f:ro" --entrypoint scp \
        "$GIT_IMAGE" "${SSH_OPTS[@]}" -P "$VM_PORT" /f "Docker@127.0.0.1:${dst//\\//}" > /dev/null 2>&1 \
        || ws_ctr run --rm --network host -v "${WORK_DIR}/vm/key:/k:ro" -v "${src}:/f:ro" --entrypoint scp \
            "$GIT_IMAGE" -O "${SSH_OPTS[@]}" -P "$VM_PORT" /f "Docker@127.0.0.1:${dst//\\//}" > /dev/null \
        || { copy_fail "Could not copy $(basename "$src") into the VM"; return 1; }
    got="$(vm_ssh "powershell -NoProfile -Command (Get-FileHash '${dst}').Hash" | tr -d '\r\n' | tr 'A-F' 'a-f')"
    [[ "$got" == "$(ws_sha256 "$src")" ]] || { copy_fail "Copy of $(basename "$src") into the VM is corrupt"; return 1; }
}
# Stream a VM file out over SSH, then check it against Get-FileHash.
vm_pull() {
    local src="$1" dst="$2" want
    vm_ssh "powershell -NoProfile -Command \"\$f=[IO.File]::OpenRead('${src}');\$f.CopyTo([Console]::OpenStandardOutput());\$f.Close()\"" > "$dst" \
        || { copy_fail "Could not copy ${src} out of the VM"; return 1; }
    want="$(vm_ssh "powershell -NoProfile -Command (Get-FileHash '${src}').Hash" | tr -d '\r\n' | tr 'A-F' 'a-f')"
    [[ "$want" == "$(ws_sha256 "$dst")" ]] || { copy_fail "Copy of ${src} out of the VM is corrupt"; return 1; }
}

start_vm() {
    local s
    VM_NAME="specterwin-$(date +%s)-$$"
    install -m 600 "$VM_KEY" "${WORK_DIR}/vm/key"
    mkdir -p "${WORK_DIR}/vm/storage" "${WORK_DIR}/vm/storage2"
    # dockur state files (windows.vars must be writable).
    cp "${GOLDEN_DIR}"/storage/windows.* "${WORK_DIR}/vm/storage/"
    chmod u+w "${WORK_DIR}"/vm/storage/windows.*
    local extra=(); [[ "$WS_ENGINE" == podman ]] && extra=(--group-add keep-groups)
    # Copy-on-write overlays; the golden disks are only ever opened read-only.
    for s in "storage/data.qcow2:/golden" "storage2/data2.qcow2:/golden2"; do
        local disk="${s%%:*}" mnt="${s#*:}"
        ws_ctr run --rm "${extra[@]}" --entrypoint qemu-img \
            -v "${GOLDEN_DIR}/storage:/golden:ro" -v "${GOLDEN_DIR}/storage2:/golden2:ro" -v "${WORK_DIR}/vm:/vm" \
            "$WIN_IMAGE" create -q -f qcow2 -F qcow2 -b "${mnt}/${disk##*/}" "/vm/${disk}" \
            || ws_no_verdict "Could not create the qcow2 overlay for ${disk}"
    done
    ws_info "Starting Windows VM ${VM_NAME} (RAM ${VM_RAM}, 4 cores)..."
    ws_ctr run -d --name "$VM_NAME" "${extra[@]}" \
        -e VERSION=2022 -e RAM_SIZE="$VM_RAM" -e CPU_CORES=4 -e DISK_SIZE=64G -e DISK2_SIZE=32G -e DISK_FMT=qcow2 \
        -v "${WORK_DIR}/vm/storage:/storage" -v "${WORK_DIR}/vm/storage2:/storage2" \
        -v "${GOLDEN_DIR}/storage:/golden:ro" -v "${GOLDEN_DIR}/storage2:/golden2:ro" \
        -p 127.0.0.1::22 --device /dev/kvm --device /dev/net/tun --cap-add NET_ADMIN --stop-timeout 120 \
        "$WIN_IMAGE" > /dev/null || ws_no_verdict "Could not start the Windows VM container"
    VM_PORT="$(ws_ctr port "$VM_NAME" 22/tcp | head -1)"; VM_PORT="${VM_PORT##*:}"
    [[ "$VM_PORT" =~ ^[0-9]+$ ]] || ws_no_verdict "Could not read the VM's SSH port"
    for _ in $(seq 1 90); do
        vm_ssh "type C:\\OEM\\done.txt" > /dev/null 2>&1 && { ws_ok "Windows is up (SSH on 127.0.0.1:${VM_PORT})"; phase_done "VM boot"; return 0; }
        ws_ctr ps -q --filter "name=${VM_NAME}" | grep -q . || ws_no_verdict "The VM container exited during boot"
        sleep 10
    done
    ws_no_verdict "Windows did not answer over SSH within 15 min"
}

# Runs inside Windows. Starts under PowerShell 5.1, installs pwsh 7 if needed, then re-runs itself
# under pwsh (whose native stderr does not trip -ErrorAction Stop).
write_vm_script() {
    cat > "${WORK_DIR}/nw.ps1" << 'PS1'
param([string]$Phase, [string]$Tag = 'x', [string]$Commit = 'x', [string]$Arg1 = 'x', [string]$Arg2 = 'x', [string]$Arg3 = 'x')
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$T = 'C:\tools'
function Need($ok, $what) { if (-not $ok) { throw "Toolchain check failed: $what" } }
function Get-Pinned($url, $sha, $name) {
    New-Item -ItemType Directory -Force C:\nw\dl | Out-Null
    $p = Join-Path C:\nw\dl $(if ($name) { $name } else { ($url -split '/')[-1] })
    Write-Host "Downloading $url"
    Invoke-WebRequest -UseBasicParsing $url -OutFile $p
    if ((Get-FileHash $p -Algorithm SHA256).Hash -ne $sha.ToUpper()) { throw "sha256 mismatch: $url" }
    $p
}
if ($PSVersionTable.PSVersion.Major -lt 7) {
    if (!(Test-Path "$T\pwsh\pwsh.exe")) {
        Expand-Archive (Get-Pinned 'https://github.com/PowerShell/PowerShell/releases/download/v7.6.6/PowerShell-7.6.6-win-x64.zip' '02fe458be20493fbdf43f61ea20610b811ee6c738ab1676c61b9cfcd1a33c860') "$T\pwsh"
    }
    & "$T\pwsh\pwsh.exe" -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Phase $Phase -Tag $Tag -Commit $Commit -Arg1 $Arg1 -Arg2 $Arg2 -Arg3 $Arg3
    exit $LASTEXITCODE
}
function Lap($name) { Write-Host ("NW-TIME {0}: {1} min {2} s" -f $name, [int][math]::Floor($sw.Elapsed.TotalMinutes), $sw.Elapsed.Seconds); $sw.Restart() }
function Ver($f) { if (Test-Path $f) { (Get-Item $f).VersionInfo.FileVersion -replace ' .*' } else { 'missing' } }
# setup-python's layout: RUNNER_TOOL_CACHE\Python\<version>\x64, on PATH with Scripts.
$py = 'C:\hostedtoolcache\windows\Python\3.10.11\x64'
$src = 'D:\a\specter-desktop\specter-desktop'
$bash = 'C:\Program Files\Git\bin\bash.exe'
if ($Phase -eq 'build') {
    # Arg1 = official zip in the VM, Arg2 = PYTHONHASHSEED, Arg3 = SOURCE_DATE_EPOCH ('x' = unset).
    $sw = [Diagnostics.Stopwatch]::StartNew()
    tzutil /s UTC
    try { Add-MpPreference -ExclusionPath 'C:\nw', 'D:\a', 'C:\hostedtoolcache'; Set-MpPreference -DisableRealtimeMonitoring $true }
    catch { Write-Warning "Defender not configured (continuing): $_" }
    # The 2.4.0 runner's SDK, all features (its installer edits the machine PATH).
    $sdk = { (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like 'Windows Software Development Kit*' } | ForEach-Object DisplayVersion) -join ', ' }
    if ((& $sdk) -notmatch '10\.1\.26100\.9457') {
        $p = Start-Process (Get-Pinned 'https://download.microsoft.com/download/46742ab5-6592-4968-a793-129e7f3bc55a/KIT_BUNDLE_WINDOWSSDK_MEDIACREATION/winsdksetup.exe' 'b0bdbad38ae74c40ccae8cdbcf229807627fba2bc3100be28301c4ba884f755e') -Wait -PassThru `
            -ArgumentList '/features', '+', '/quiet', '/norestart', '/ceip', 'off', '/log', 'C:\nw\sdk.log'
        Need ($p.ExitCode -in 0, 3010) "Windows SDK installer exit code $($p.ExitCode)"
    }
    Need ((& $sdk) -match '10\.1\.26100\.9457') "Windows SDK 10.1.26100.9457 not installed (have: $(& $sdk))"
    $kit = "${env:ProgramFiles(x86)}\Windows Kits\10"
    $w = 'C:\Windows\System32'
    Write-Host "SW-SDKDLL ucrtbase: SDK $(Ver "$kit\Redist\10.0.26100.0\ucrt\DLLs\x64\ucrtbase.dll"), System32 $(Ver $w\ucrtbase.dll); msvcp140: System32 $(Ver $w\msvcp140.dll)"
    Lap 'Windows SDK'
    if (!(Test-Path "$py\python.exe")) {
        $z = Get-Pinned 'https://github.com/actions/python-versions/releases/download/3.10.11-11114431484/python-3.10.11-win32-x64.zip' 'c7c029492644331f01facb97382d1f145882b162d920f6b58b297af22bf459c4'
        Expand-Archive $z C:\nw\py -Force
        # setup.ps1 upgrades pip to the newest; the release got 26.3.
        $s = (Get-Content C:\nw\py\setup.ps1 -Raw).Replace('pip install --upgrade --force-reinstall pip ', 'pip install --force-reinstall pip==26.3 ')
        Need ($s -match 'pip==26\.3') 'setup.ps1 pip line not found'
        Set-Content C:\nw\py\setup.ps1 $s
        Push-Location C:\nw\py; $env:RUNNER_TOOL_CACHE = 'C:\hostedtoolcache\windows'; & .\setup.ps1; Pop-Location
    }
    $env:Path = "$py;$py\Scripts;$([Environment]::GetEnvironmentVariable('Path', 'Machine'))"
    Need ((& python --version) -eq 'Python 3.10.11') "python $(& python --version), want 3.10.11"
    Need ((& python -m pip --version) -match '^pip 26\.3 ') "pip $(& python -m pip --version), want 26.3"
    Need (Test-Path $bash) "Git Bash missing ($bash)"
    if (!(Test-Path "$T\7z\7z.exe")) {
        $p = Start-Process (Get-Pinned 'https://github.com/ip7z/7zip/releases/download/26.06/7z2606-x64.exe' '9b697f65ecc2d9b0152f5ee96d72dde522a7827690349d9307935dacf40f42ec') -Wait -PassThru -ArgumentList '/S', "/D=$T\7z"
        Need ($p.ExitCode -eq 0) "7-Zip installer exit code $($p.ExitCode)"
    }
    $env:Path = "$T\7z;$env:Path"
    Need ((Get-Command 7z).Source -eq "$T\7z\7z.exe" -and (Ver "$T\7z\7z.exe") -match '^26\.06\b') "7-Zip $(Ver "$T\7z\7z.exe"), want 26.06"
    Write-Host "SW-PATH $env:Path"
    Write-Host "Toolchain: PASS (SDK $(& $sdk), Python 3.10.11, pip 26.3, 7-Zip 26.06, $(& git --version), pwsh $($PSVersionTable.PSVersion))"
    Lap 'Python'

    # Runner's checkout path and Git default core.autocrlf=true (the release has CRLF text files).
    git config --global core.autocrlf true
    Need ((git config --global core.autocrlf) -eq 'true') 'git core.autocrlf could not be set'
    if (Test-Path $src) { Remove-Item -Recurse -Force $src }
    git clone --quiet --branch $Tag "https://github.com/cryptoadvance/specter-desktop.git" $src
    Need ($LASTEXITCODE -eq 0) "git clone of $Tag failed"
    $head = (git -C $src rev-parse HEAD).Trim()
    Need ($head -eq $Commit) "checkout HEAD $head is not tag commit $Commit"
    # PyPI as of the official zip's specterd.exe time stamp (runner clock: UTC).
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zf = [IO.Compression.ZipFile]::OpenRead($Arg1)
    $cut = ($zf.Entries | Where-Object Name -eq 'specterd.exe').LastWriteTime.DateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"); $zf.Dispose()
    Write-Host "SW-CUTOFF $cut"
    $env:PIP_UPLOADED_PRIOR_TO = $cut; $env:PIP_DISABLE_PIP_VERSION_CHECK = '1'
    $env:GITHUB_REF = "refs/tags/$Tag"; $env:PYTHON_VERSION = '3.10'
    if ($Arg2 -ne 'x') { $env:PYTHONHASHSEED = $Arg2 }
    if ($Arg3 -ne 'x') { $env:SOURCE_DATE_EPOCH = $Arg3 }
    Set-Location $src
    # release.yml steps, as one Git Bash script with the job's shell flags.
    & $bash --noprofile --norc -e -o pipefail C:/nw/steps.sh 2>&1 | ForEach-Object { "$_" }
    if ($LASTEXITCODE) { Write-Host "NW-FAIL steps.sh exit code $LASTEXITCODE"; throw 'build failed' }
    Lap 'build'
    # Control zip: rebuilt exe with the official NTFS mtime (central directory extra field 0x000a).
    $b = [IO.File]::ReadAllBytes($Arg1); $e = $b.Length - 22; $ft = $null
    if ([BitConverter]::ToUInt32($b, $e) -eq 0x06054b50) {
        $c = [BitConverter]::ToUInt32($b, $e + 16); $x = $c + 46 + [BitConverter]::ToUInt16($b, $c + 28); $end = $x + [BitConverter]::ToUInt16($b, $c + 30)
        while ($x + 20 -le $end) {
            if ([BitConverter]::ToUInt16($b, $x) -eq 10 -and [BitConverter]::ToUInt16($b, $x + 8) -eq 1) { $ft = [BitConverter]::ToInt64($b, $x + 12); break }
            $x += 4 + [BitConverter]::ToUInt16($b, $x + 2)
        }
    }
    if ($null -ne $ft) {
        New-Item -ItemType Directory -Force C:\nw\ctl | Out-Null; Copy-Item "$src\pyinstaller\dist\specterd.exe" C:\nw\ctl\
        (Get-Item C:\nw\ctl\specterd.exe).LastWriteTimeUtc = [DateTime]::FromFileTimeUtc($ft)
        Push-Location C:\nw\ctl; & 7z a -bso0 -bsp0 C:\nw\ctl.zip specterd.exe; Pop-Location
        Write-Host "SW-CTLZIP $((Get-FileHash C:\nw\ctl.zip).Hash.ToLower())"
    }
    # Where PyInstaller took each DLL from (Analysis TOC).
    Get-ChildItem "$src\pyinstaller\build" -Recurse -Filter 'Analysis-*.toc' | ForEach-Object { Get-Content $_.FullName -Raw } |
        Select-String -AllMatches "\('([^']+\.dll)',\s*'([^']+)',\s*'BINARY'\)" | ForEach-Object { $_.Matches } |
        ForEach-Object { "SW-DLLSRC $($_.Groups[1].Value)|$($_.Groups[2].Value -replace '\\\\', '\')|$(Ver ($_.Groups[2].Value -replace '\\\\', '\'))" } | Sort-Object -Unique
    Write-Host "NW-BUILD-DONE"
}
elseif ($Phase -eq 'compare') {
    # Arg1 = official zip. Manifests and DLL versions of both PyInstaller archives to C:\nwcmp.
    $c = 'C:\nwcmp'; New-Item -ItemType Directory -Force "$c\official", "$c\built" | Out-Null
    Expand-Archive $Arg1 "$c\official" -Force
    Copy-Item "$src\pyinstaller\dist\specterd.exe" "$c\built\"
    $x = Get-Pinned 'https://raw.githubusercontent.com/extremecoders-re/pyinstxtractor/815d31cf26bc71e62f851b2e549452e7b7c9dd98/pyinstxtractor.py' '94e0b6c9d5151bbeefc7e7452e96e24b396c2dbfcb0348e5f12c4c0865fefe58'
    foreach ($s in 'official', 'built') {
        Push-Location "$c\$s"; & "$py\python.exe" $x specterd.exe *> "$c\pyinstxtractor-$s.log"; Pop-Location
        $d = "$c\$s\specterd.exe_extracted"
        Need (Test-Path $d) "pyinstxtractor could not unpack the $s specterd.exe"
        Get-ChildItem $d -Recurse -File | ForEach-Object {
            '{0}  {1}' -f (Get-FileHash $_.FullName).Hash.ToLower(), [IO.Path]::GetRelativePath($d, $_.FullName).Replace('\', '/')
        } | Set-Content "$c\m-$s" -Encoding ascii
        $b = [IO.File]::ReadAllBytes("$c\$s\specterd.exe"); $pe = [BitConverter]::ToInt32($b, 60)
        "$s $([BitConverter]::ToUInt32($b, $pe + 8))" | Add-Content "$c\pe-timestamps.txt"
    }
    $o = "$c\official\specterd.exe_extracted"; $n = "$c\built\specterd.exe_extracted"
    (@(Get-ChildItem $o -Filter *.dll) + @(Get-ChildItem $n -Filter *.dll)).Name | Sort-Object -Unique | ForEach-Object {
        $a = Ver "$o\$_"; $v = Ver "$n\$_"
        $h = if ((Test-Path "$o\$_") -and (Test-Path "$n\$_") -and (Get-FileHash "$o\$_").Hash -eq (Get-FileHash "$n\$_").Hash) { 'identical' } else { 'differs' }
        "$_|$a|$v|$h"
    } | Set-Content "$c\dll-versions.txt" -Encoding ascii
}
PS1
}

write_steps() {
    # release.yml build-specterd-windows steps, "Install and build" to "Package release".
    # SW-STEP marks how far it got: only a failure at compile can become ftbfs.
    cat > "${WORK_DIR}/steps.sh" << 'SH'
echo SW-STEP=deps
pip install virtualenv
virtualenv --python=python${PYTHON_VERSION} .buildenv
source .buildenv/Scripts/activate
pip install colorama  # Windows-only transitive dep of click, not in requirements.txt
pip install -r requirements.txt --require-hashes
pip install -e ".[test]"
pip install build==0.10.0
echo SW-STEP=compile
python -m build
echo SW-STEP=deps
pip install ./dist/cryptoadvance_specter-*.whl
cd pyinstaller
pip install -r requirements.txt
cd ..
pip freeze > /c/nw/pip-freeze.txt
sha256sum pyinstaller/windll/libusb-1.0.dll pyinstaller/tor/tor-win64-*.tar.xz .buildenv/Lib/site-packages/embit/util/prebuilt/*windows*.dll | sed 's/^/SW-PREBUILT /' || true
echo SW-STEP=compile
VERSION=${GITHUB_REF#refs/tags/}
echo "$VERSION" > pyinstaller/version.txt
cd pyinstaller
pyinstaller specterd.spec
cd ..
echo SW-STEP=package
mkdir -p release
cd pyinstaller/dist
7z a ../../release/specterd-${VERSION}-win64.zip specterd.exe
cd ../..
echo SW-STEP=done
SH
}

# Network, memory and disk errors must never become ftbfs: ABS publishes any YAML.
ENV_ERRORS='MemoryError|ENOSPC|No space left|ConnectionError|Read timed out|HTTP error 5[0-9][0-9]|Could not resolve host|Temporary failure in name resolution|ProxyError|SSLError'
COMPILE_ERRORS='SyntaxError|ModuleNotFoundError|ImportError|pyinstaller: error|PyInstaller\.[A-Za-z.]*Error|ERROR: Could not find a version|ERROR: No matching distribution|error: subprocess-exited-with-error'

run_build() {
    local log="${WORK_DIR}/build.log" step
    ws_info "Copying the build driver, steps and official zip into the VM..."
    vm_ssh "mkdir C:\\nw" > /dev/null 2>&1 || true
    vm_push "${WORK_DIR}/nw.ps1" 'C:\nw\nw.ps1'
    vm_push "${WORK_DIR}/steps.sh" 'C:\nw\steps.sh'
    vm_push "${WORK_DIR}/official/${ASSET_NAME}" "C:\\nw\\${ASSET_NAME}"
    local seed=x sde=x
    [[ "$HASHSEED" == "not set" ]] || seed="$HASHSEED"
    [[ "$SDE" == "not set" ]] || sde="$SDE"
    ws_info "Building inside Windows (SDK ${SDK_VERSION}, Python ${PY_VERSION}, then release.yml's steps): about 30-60 min..."
    # In the background so INT/TERM run the trap now (it removes the VM), not after the build.
    SSH_HELPER="specterwin-ssh-$(date +%s)-$$"
    { SSH_NAME="$SSH_HELPER" vm_ssh "powershell -NoProfile -ExecutionPolicy Bypass -File C:\\nw\\nw.ps1 -Phase build -Tag v${APP_VERSION} -Commit ${RESOLVED_COMMIT} -Arg1 C:\\nw\\${ASSET_NAME} -Arg2 ${seed} -Arg3 ${sde}" < /dev/null 2>&1 \
        | tr -d '\r' | tee "$log" || true; } &
    # A failed SSH session is judged from build.log below, not by the ERR trap.
    wait $! || true
    if ! grep -q '^NW-BUILD-DONE' "$log"; then
        # Toolchain not passed: no verdict. [^$] skips pwsh's echo of the throw.
        grep -q '^Toolchain: PASS' "$log" \
            || ws_no_verdict "Windows toolchain setup failed (build.log in the workspace): $(grep -m1 -oE '(Toolchain check failed|sha256 mismatch): [^$].*' "$log" | cut -c1-200)"
        grep -q '^NW-FAIL' "$log" || ws_no_verdict "Build stopped with no upstream failure logged (SSH, VM or clone; build.log in the workspace)"
        step="$(sed -n 's/^SW-STEP=//p' "$log" | tail -1)"
        if [[ "$step" == compile ]] && ! grep -qE "$ENV_ERRORS" "$log" && grep -qE "$COMPILE_ERRORS" "$log"; then
            die_build "Tag v${APP_VERSION} failed to build specterd.exe on Windows (step compile; build.log in the workspace)"
        fi
        ws_no_verdict "Build failed at step ${step:-setup} with no source compile error (network, memory, disk or tooling; build.log in the workspace)"
    fi
    CUTOFF="$(sed -n 's/^SW-CUTOFF //p' "$log" | head -1)"
    grep -nE 'SKIP|Skipping' "$log" > "${WORK_DIR}/skip_lines.txt" || true
    if [[ -s "${WORK_DIR}/skip_lines.txt" ]]; then
        ws_warn "$(wc -l < "${WORK_DIR}/skip_lines.txt") build log lines mention SKIP/Skipping (skip_lines.txt)"
        SIG_WARNINGS+=$'\n'"- $(wc -l < "${WORK_DIR}/skip_lines.txt") build log lines mention SKIP/Skipping; review skip_lines.txt in the workspace."
    fi
    PHASE_TIMES+="$(sed -nE 's/^NW-TIME (.*)$/\1/p' "$log")"$'\n'
    PHASE_T0=$SECONDS
    ws_info "Copying the zip, specterd.exe and pip-freeze.txt out of the VM..."
    vm_pull "D:\\a\\specter-desktop\\specter-desktop\\release\\${ASSET_NAME}" "${WORK_DIR}/built/${ASSET_NAME}"
    vm_pull "D:\\a\\specter-desktop\\specter-desktop\\pyinstaller\\dist\\specterd.exe" "${WORK_DIR}/built/specterd.exe"
    COPY_SOFT=true; vm_pull 'C:\nw\pip-freeze.txt' "${WORK_DIR}/pip-freeze.txt" || true; COPY_SOFT=false
    BUILT_SHA="$(ws_sha256 "${WORK_DIR}/built/${ASSET_NAME}")"
    BUILT_EXE_SHA="$(ws_sha256 "${WORK_DIR}/built/specterd.exe")"
    CTL_SHA="$(sed -n 's/^SW-CTLZIP //p' "$log" | head -1)"
    ws_ok "Rebuilt ${ASSET_NAME} sha256 ${BUILT_SHA}, specterd.exe ${BUILT_EXE_SHA}"
    phase_done "copy-out"
}

# Differing entries between the manifests m-official and m-built.
diff_manifests() {
    local d="${WORK_DIR}/diff" n p
    awk 'NR==FNR {o[substr($0,67)]=$1; next} {b[substr($0,67)]=$1}
        END {for (k in o) if (!(k in b)) print k, o[k], "MISSING"; else if (o[k] != b[k]) print k, o[k], b[k]
             for (k in b) if (!(k in o)) print k, "MISSING", b[k]}' "$d/m-official" "$d/m-built" | LC_ALL=C sort > "$d/differing.txt"
    n="$(wc -l < "$d/differing.txt")"; p="$(grep -c '\.pyc ' "$d/differing.txt" || true)"
    DIFF_NOTE="${n} of $(wc -l < "$d/m-official") PyInstaller archive files differ, ${p} of them .pyc (diff/differing.txt)"
    ws_warn "$DIFF_NOTE"; head -n 5 "$d/differing.txt"
}

# DLL versions on both sides and where PyInstaller took them from.
report_dlls() {
    local f="${WORK_DIR}/diff/dll-versions.txt" n
    [[ -s "$f" ]] || { DLL_NOTE="DLL versions not read"; return 0; }
    n="$(grep -c '|differs$' "$f" || true)"
    DLL_NOTE="${n} of $(wc -l < "$f") bundled DLLs differ (diff/dll-versions.txt); ucrtbase.dll $(awk -F'|' '$1=="ucrtbase.dll"{print $2" vs "$3}' "$f"), MSVCP140.dll $(awk -F'|' 'tolower($1)=="msvcp140.dll"{print $2" vs "$3}' "$f")"
    ws_info "$DLL_NOTE"
    n="$(grep -ciE '^SW-DLLSRC (api-ms-win-|ucrtbase|msvcp140|vcruntime140)[^|]*\|C:\\Windows\\' "${WORK_DIR}/build.log" || true)"
    DLL_SRC_NOTE="${n} runtime DLLs (UCRT, MSVCP140, VCRUNTIME140) taken from C:\\Windows (build.log SW-DLLSRC lines)"
    if [[ "$n" -gt 0 ]]; then
        ws_warn "PyInstaller took ${n} runtime DLLs from this Server 2022 VM's C:\\Windows, not the SDK"
        SIG_WARNINGS+=$'\n'"- ${n} UCRT/VC runtime DLLs came from this Server 2022 VM's C:\\Windows (diff/dll-versions.txt); a Server 2025 golden image may be needed."
    fi
}

compare_artifacts() {
    echo ""; echo "======================================================"
    echo "ARTIFACT COMPARISON (${ASSET_NAME} byte for byte)"; echo "======================================================"
    echo "${ASSET_NAME}"; echo "  official ${OFF_SHA}"; echo "  rebuilt  ${BUILT_SHA}"
    echo "specterd.exe (diagnostic)"; echo "  official ${OFF_EXE_SHA}"; echo "  rebuilt  ${BUILT_EXE_SHA}"
    local verdict=not_reproducible rc=1 f
    if [[ "$OFF_SHA" == "$BUILT_SHA" ]]; then
        ws_ok "${ASSET_NAME} is byte-for-byte IDENTICAL"; verdict=reproducible; rc=0
    else
        # shellcheck disable=SC2016
        tools_c sh -c 'cmp -l "official/$1" "built/$1" > diff/zip-cmp.txt' sh "$ASSET_NAME" || true
        ZIP_NOTE="the zip differs in $(wc -l < "${WORK_DIR}/diff/zip-cmp.txt") bytes (diff/zip-cmp.txt)"
        if [[ "$CTL_SHA" == "$OFF_SHA" ]]; then ZIP_NOTE+="; with the official mtime it is identical: only 7z's stored build time differs"
        elif [[ -n "$CTL_SHA" ]]; then ZIP_NOTE+="; with the official mtime it still differs"; fi
        ws_warn "$ZIP_NOTE"; [[ "$OFF_EXE_SHA" != "$BUILT_EXE_SHA" ]] || head -n 5 "${WORK_DIR}/diff/zip-cmp.txt"
    fi
    if [[ "$OFF_EXE_SHA" == "$BUILT_EXE_SHA" ]]; then
        ws_ok "specterd.exe is byte-for-byte identical"
    else
        ws_warn "specterd.exe differs; unpacking both PyInstaller archives in the VM..."
        COPY_SOFT=true
        if vm_ssh "C:\\tools\\pwsh\\pwsh.exe -NoProfile -File C:\\nw\\nw.ps1 -Phase compare -Arg1 C:\\nw\\${ASSET_NAME}" > "${WORK_DIR}/compare.log" 2>&1; then
            for f in m-official m-built dll-versions.txt pe-timestamps.txt; do
                vm_pull "C:\\nwcmp\\${f}" "${WORK_DIR}/diff/${f}" || DIFF_NOTE="the manifests could not be copied out of the VM"
            done
            sed -i 's/\r$//' "${WORK_DIR}"/diff/*
            [[ -n "$DIFF_NOTE" ]] || diff_manifests
            PE_NOTE="PE timestamps official $(awk '$1=="official"{print $2}' "${WORK_DIR}/diff/pe-timestamps.txt"), rebuilt $(awk '$1=="built"{print $2}' "${WORK_DIR}/diff/pe-timestamps.txt")"
        else
            DIFF_NOTE="the PyInstaller archives could not be unpacked in the VM (compare.log)"
        fi
        COPY_SOFT=false
        report_dlls
    fi
    phase_done "compare"
    local ctx="${ZIP_NOTE:+${ZIP_NOTE^}.
}Built tag v${APP_VERSION} (${RESOLVED_COMMIT}) like release.yml job build-specterd-windows, in a Windows Server 2022 VM (${WIN_IMAGE##*@}; the release used windows-2025): SDK ${SDK_VERSION}, Python ${PY_VERSION}, pip 26.3, 7-Zip 26.06, Git Bash, core.autocrlf=true, runner paths, PYTHONHASHSEED ${HASHSEED}, SOURCE_DATE_EPOCH ${SDE}, PyPI as of ${CUTOFF}.
Compared ${ASSET_NAME} byte for byte (official ${OFF_SHA}, rebuilt ${BUILT_SHA}); specterd.exe official ${OFF_EXE_SHA}, rebuilt ${BUILT_EXE_SHA}.
${DIFF_NOTE:+${DIFF_NOTE}. }${PE_NOTE:+${PE_NOTE}. }${DLL_NOTE:+${DLL_NOTE}. ${DLL_SRC_NOTE}.}"
    ws_write_yaml "$verdict" "$ctx" "$OFF_SHA"
    return "$rc"
}

emit_verification_summary() {
    local verdict d
    verdict="$(awk '/^verdict:/{print $2}' "${WS_RESULTS_FILE}" 2>/dev/null)"
    echo ""
    echo "HASH LEGEND"
    echo "  appHash     sha256 of the official ${ASSET_NAME} as distributed (equal to its SHA256SUMS line)."
    echo "  rebuilt     the rebuilt zip; specterd.exe hashes are diagnostics, not to publish."
    echo "  scriptHash  sha256 of this script; libHash of the ws-rb-core library it loaded."
    echo ""
    d="${ASSET_NAME}: official ${OFF_SHA}, rebuilt ${BUILT_SHA}"$'\n'"  ${ZIP_NOTE:-identical}"$'\n'
    if [[ "$OFF_EXE_SHA" == "$BUILT_EXE_SHA" ]]; then d+="specterd.exe: identical (${OFF_EXE_SHA})"$'\n'
    else d+="specterd.exe: official ${OFF_EXE_SHA}, rebuilt ${BUILT_EXE_SHA}"$'\n'"  ${DIFF_NOTE:-not diffed}"$'\n'"  ${DLL_NOTE}"$'\n'; fi
    d+=$'\n'"Revision, tag (and its signature):"$'\n'"tag:            v${APP_VERSION}"$'\n'"commit:         ${RESOLVED_COMMIT}"$'\n\n'
    d+="Signature Summary:"$'\n'"${SIG_MANIFEST_STATUS}"$'\n'"${SIG_DIGEST_STATUS}"$'\n'
    d+="[WARNING] Tag signature not checked by this script"$'\n'"[WARNING] Commit signature not checked by this script"$'\n\n'"Keys used:"$'\n'
    if [[ "$SIG_MANIFEST_STATUS" == "[OK]"* ]]; then d+="Manifest signed with: ${SIGNER_FPR}"; else d+="None established"; fi
    d+=$'\n\n'"Warnings:${SIG_WARNINGS:-}"
    ws_results_block "$APP_ID" N/A "$APP_VERSION" N/A "$verdict" "$OFF_SHA" "$RESOLVED_COMMIT" "$d"
    echo ""
    echo "Build environment:"
    echo "VM image:       ${WIN_IMAGE}"
    echo "golden image:   ${GOLDEN_DIR}"
    echo "toolchain:      Windows SDK ${SDK_VERSION}, Python ${PY_VERSION} (actions/python-versions), pip 26.3, 7-Zip 26.06, pwsh 7.6.6"
    echo "SDK/System DLLs: $(sed -n 's/^SW-SDKDLL //p' "${WORK_DIR}/build.log" | head -1)"
    echo "PyInstaller:    $(grep -m1 -oE 'PyInstaller: [^ ]+, contrib hooks: [^ ]+' "${WORK_DIR}/build.log" || echo 'not logged') (release: 6.11.1, 2026.10)"
    echo "Platform:       $(grep -m1 -oE 'Platform: [^ ]+' "${WORK_DIR}/build.log" || echo 'not logged') (release: Windows-10-10.0.26100-SP0)"
    echo "Bundled prebuilt binaries (C11):"; sed -n 's/^SW-PREBUILT /  /p' "${WORK_DIR}/build.log"
    grep -q "^SW-PREBUILT ${LIBUSB_SHA} " "${WORK_DIR}/build.log" || echo "[WARNING] libusb-1.0.dll is not libusb 1.0.23's release DLL (${LIBUSB_SHA})"
    [[ "$APP_VERSION" == 2.4.0 ]] || echo "[WARNING] Toolchain versions were confirmed for 2.4.0 only; check them against this release's CI run"
    echo ""
    echo "Elapsed time per phase:"
    printf '%s' "$PHASE_TIMES"
    echo ""
    echo "Limitations:"
    echo "- Release built on Server 2025, this VM is Server 2022: DLLs from C:\\Windows differ (build.log SW-DLLSRC)."
    echo "- The SDK bootstrapper is pinned; its installer checks the payloads' Microsoft signatures."
    echo "- PyPI packages outside requirements.txt (virtualenv, build, PyInstaller, deps) resolve by date, not hash."
    echo "- Not rebuilt (C11): tor.exe in tor-win64-*.tar.xz (dev-built 0.4.8.0-alpha-dev), embit's libsecp256k1 DLL."
    echo ""
}

main() {
    echo ""; echo "======================================================"
    echo "${APP_NAME} Reproducible Build Verifier ${SCRIPT_VERSION}"
    echo "======================================================"; echo ""
    ws_refuse_root
    ws_install_traps
    parse_args "$@"
    ws_results_init
    ws_engine
    # Tools run as the caller (rootless: container root is the caller).
    is_rootless || TOOLS_USER=(--user "$(id -u):$(id -g)")
    WS_CHOWN_IMAGE="$GIT_IMAGE"
    check_prereqs
    setup_workdir
    ws_info "Version: ${APP_VERSION}  Arch: ${APP_ARCH}  Type: ${APP_TYPE}"

    prepare_official
    verify_official_signature
    resolve_commit
    check_workflow
    write_vm_script
    write_steps
    PHASE_T0=$SECONDS
    start_vm
    run_build

    local verdict_exit=0
    compare_artifacts || verdict_exit=$?
    ws_ctr rm -f "$VM_NAME" > /dev/null 2>&1 && VM_NAME=""

    emit_verification_summary
    echo ""
    echo "======================================================"
    echo "RESULTS (machine-readable verdict in COMPARISON_RESULTS.yaml)"
    echo "======================================================"
    cat "${WS_RESULTS_FILE}"
    echo ""
    echo "Work directory: ${WORK_DIR}"
    echo "Rebuilt zip and specterd.exe: ${WORK_DIR}/built/"
    echo "======================================================"
    exit "$verdict_exit"
}

main "$@"
