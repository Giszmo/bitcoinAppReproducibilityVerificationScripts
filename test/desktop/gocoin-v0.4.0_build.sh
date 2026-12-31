#!/usr/bin/env bash
# ==============================================================================
# gocoin-v0.4.0_build.sh - Gocoin Reproducible Build Verification
# ==============================================================================
# Version:          v0.4.0
# Organization:     WalletScrutiny.com
# Last modified by: Daniel Andrei R. Garcia
# Last modified on: 2026-12-31
# Project:          https://github.com/piotrnar/gocoin
# ==============================================================================
# LICENSE: MIT License
#
# TECHNICAL DISCLAIMER:
# This script is provided for technical analysis and reproducible build
# verification purposes only. No warranty is provided regarding security,
# functionality, or fitness for any particular purpose. Users assume all
# risks associated with running this script and analyzing the software.
#
# LEGAL DISCLAIMER:
# This script is designed for legitimate security research and reproducible
# build verification. Users are responsible for ensuring compliance with all
# applicable laws and regulations. The developers assume no liability for any
# misuse or legal consequences arising from use of this script.
#
# Steps: 1. get the official archive (Linux, Windows or macOS); 2. clone the tag in a container; 3. check the PGP signatures
# on sha256sum.txt.asc and that it lists this archive; 4. build the developer's own build image, from release/Dockerfile
# of the tag; 5. run release/in-container.sh of the tag in it, with no network, the way release/release.sh does; 6. write
# build-lock/build-lock.json (GitLab #1000); 7. compare the archives byte for byte (the verdict), then every file
# inside (evidence).
# For 1.12.3 and later: older releases have no release folder and end with no verdict (gocoin-v0.2.0 is for 1.12.1).
# The build container gets no folder of this computer: files go in and out as a tar stream. The checks and the comparison
# run in another image, pinned here, not in the one made from the developer's Dockerfile.
# macOS: the program "client" needs Apple's compiler. This script, started on a Mac with --version and --output, builds
# only the two clients (Intel and Apple Silicon) with release/macos-client.sh of the tag, and gives no verdict.
# WalletScrutiny does that on a GitHub-hosted Mac. The run in a container then takes them with --mac-clients, builds
# everything else and compares.
# Shared steps come from ws-rb-core, pinned by sha256 below (GitLab #1023). Offline: WS_LIB_FILE=/path.
# Design notes and changelog: ws-notes/script-notes/desktop/gocoin/changelog.md (not in this file)
# ==============================================================================

set -euo pipefail
umask 022

SCRIPT_VERSION="v0.4.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$({ sha256sum "$SCRIPT_PATH" || shasum -a 256 "$SCRIPT_PATH"; } 2>/dev/null | cut -d' ' -f1 || true)"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "Script: gocoin-v0.4.0_build.sh ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
# ---- The part for a Mac: the two clients, nothing else. It ends here. Written for the Mac's own bash 3.2. ----
if [[ "$(uname -s)" == Darwin ]]; then
    V="" O=""
    while [[ $# -ge 2 ]]; do
        case "$1" in --version) V="${2#v}" ;; --output) O="$2" ;; *) break ;; esac
        shift 2
    done
    [[ $# -eq 0 && "$V" =~ ^[0-9]+(\.[0-9]+)+$ && -d "$O" ]] || { echo "[ERROR] On a Mac: --version <version> --output <existing folder>" >&2; exit 2; }
    O="$(cd "$O" && pwd)"; S="$(mktemp -d)"
    # All of the history: macos-client.sh fetches the tag from this clone, and git refuses that from a shallow one
    git clone -q --no-checkout https://github.com/piotrnar/gocoin "$S/gocoin"
    git -C "$S/gocoin" -c advice.detachedHead=false checkout -q "refs/tags/$V"
    M="$S/gocoin/release/macos-client.sh"
    [[ -f "$M" ]] || { echo "[ERROR] Gocoin $V has no release/macos-client.sh" >&2; exit 1; }
    echo "Gocoin $V, commit $(git -C "$S/gocoin" rev-parse HEAD), release/macos-client.sh sha256 $(shasum -a 256 "$M" | cut -d' ' -f1)"
    # Said in full, because bash 3.2 does not stop at a failed subshell
    { (cd "$O" && bash "$M" "$V" "$S/gocoin") && [[ -s "$O/client-amd64" && -s "$O/client-arm64" ]]; } \
        || { echo "[ERROR] release/macos-client.sh did not make both clients" >&2; exit 1; }
    rm -rf "$S"
    echo "Both clients are made. This is no verdict: a run in a container compares them, with --mac-clients."
    exit 0
fi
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

APP_ID="gocoin"
REPO_URL="https://github.com/piotrnar/gocoin"
GIT_IMAGE="docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf"
# golang:1.27.5-trixie, for the checks and the comparison (gpg, git, tar, python3, go, objdump). Never for the build.
TOOL_IMAGE="docker.io/library/golang@sha256:9e90ede802d84ae4c908cea5ebd9751386bd5c925d94e51c45b38844341e4e50"
# The developer's two keys. Trust comes from these fingerprints, so it does not matter which server sends a key.
KEY_OLD="AB9EA551E262A87A13BB90591BE7B545CDF3FD0E"
KEY_NEW="6526202F9AAF3FC02FB08F6AA6B457BF345E5823"
KEY_URLS=(
    "https://gocoin.pl/gocoin_links.html"   # both keys
    "https://github.com/piotrnar.gpg"       # the old one
    "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x${KEY_NEW}"
)
# The release folder of 1.12.3. This script repeats the few steps of release.sh and was reviewed with these files, so a
# file that changed gets a warning in the notes.
RELEASE_FILES=(
    "release.sh ed4c13ffc0f012da362475bb349d2c8de8eff193e8af59d19b1804b12e9771e8"
    "Dockerfile 214cb98c8e680dbbcc39f14ca2c59894fd92e84d977434a4439e6e76884f9338"
    "in-container.sh 83e9460ef4d4b21de61c809724218b297d9f845cae6c6d6e6741d61492703c29"
    "macos-client.sh 58dc17294f3d17d398fb8a75ba54f2505aa8f289c8f1c2dbe0bb8214a5690045"
)
# The only place a Mac run may be linked from
MAC_RUNS="https://github.com/WalletScrutiny/ios-builds/actions/runs"
# ws-buildlock 0.5.2 (GitLab #1000), pinned like the library
BUILDLOCK_REV="a9a1d2d517f2ad0b4de1d1b93bc626d460b0735c"
BUILDLOCK_SHA256="fe9e739e3ad485baea3610c347f5879d3e3a497450203316f52102614ede3c97"

VERSION="" ARCH="" BTYPE="" OFFICIAL_BINARY="" MAC_DIR="" MAC_ARCH="" MAC_GAP=""
OFFICIAL_HASH="" COMMIT="N/A" SIGNERS="N/A"

usage() {
    cat << USAGE
Gocoin Reproducible Build Verification Script (${SCRIPT_VERSION})

Usage: $(basename "$0") --version <version> [--arch <arch>] [--binary <file|dir>] [--mac-clients <dir>]
  --version <version>    Gocoin version, 1.12.3 or later (read from the archive name given to --binary when omitted)
  --arch <arch>          x86_64-linux-gnu (default; alias linux-amd64), win64, x86_64-apple-darwin (macos-amd64) or
                         arm64-apple-darwin (macos-arm64). One per run.
  --type <type>          Optional; each system has one archive: tar.gz (Linux, macOS) or zip (Windows).
  --mac-clients <dir>    Needed for macOS: the folder that the run on a Mac left, with client-amd64, client-arm64,
                         mac-job.log and MAC_BUILD.json. The clients may be in its folder "files".
  --binary <file|dir>    Local official archive (or a dir holding it); --apk is an alias.
  --no-cache             Accepted; the image is always built without cache.
  --keep-container       Keep container and image.
On a Mac: $(basename "$0") --version <version> --output <dir>   builds only the two macOS clients, gives no verdict.
Exit 0 reproducible | 1 differs, ftbfs or no verdict | 2 invalid params. Writes COMPARISON_RESULTS.yaml next to
this script, only for a real verdict. Organization: WalletScrutiny.com
USAGE
}

# Writes the YAML and the results block, then exits by the verdict.
finish() {  # verdict notes diff-text
    [[ -z "$MAC_GAP" ]] || ws_no_verdict "this run would give ${1}, but that is not written: ${MAC_GAP}. A macOS verdict needs the folder of a Mac run made with this file (--mac-clients)"
    ws_write_yaml "$1" "$2" "$OFFICIAL_HASH"
    ws_results_block "$APP_ID" "$SIGNERS" "$VERSION" N/A "$1" "$OFFICIAL_HASH" "$COMMIT" "$3"
    echo "Publish appHash (the official file as downloaded); other hashes above are evidence."
    if [[ "$1" == reproducible ]]; then exit 0; fi
    exit 1
}

# Long steps run in the background, so that INT and TERM stop them at once.
BG_PID=""
bg() { local rc=0; { trap - ERR; "$@"; } & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return "$rc"; }
end_tree() { local k; for k in $(cat "/proc/$1"/task/*/children 2>/dev/null || true); do end_tree "$k"; done; kill "$1" 2>/dev/null || true; }
# to OUT ERR COMMAND... (ERR "-" is the terminal): the redirect is inside the background step, so that a stop still prints its last lines here
to() { local o="$1" e="$2"; shift 2; case "$e" in -) "$@" > "$o" ;; "$o") "$@" > "$o" 2>&1 ;; *) "$@" > "$o" 2> "$e" ;; esac; }
ws_cleanup_hook() { [[ -z "$BG_PID" ]] || end_tree "$BG_PID"; }

# ---- Main ----
while [[ $# -gt 0 ]]; do
    case "$1" in
        --help|-h) usage; exit 0 ;;
        --version) ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
        --arch)    ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
        --type)    ws_require_value "$1" "${2:-}"; BTYPE="$2"; shift 2 ;;
        --binary|--apk) ws_require_value "$1" "${2:-}"; OFFICIAL_BINARY="$2"; shift 2 ;;
        --mac-clients) ws_require_value "$1" "${2:-}"; MAC_DIR="$2"; shift 2 ;;
        --no-cache) shift ;;
        --keep-container) WS_KEEP=1; shift ;;
        *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
    esac
done

ws_refuse_root
if [[ -n "$OFFICIAL_BINARY" ]]; then
    [[ -e "$OFFICIAL_BINARY" ]] || ws_invalid "--binary not found: $OFFICIAL_BINARY"
    OFFICIAL_BINARY="$(realpath "$OFFICIAL_BINARY")"
fi
# The official file's own name fills in what the caller left out
if [[ -f "$OFFICIAL_BINARY" && "$(basename "$OFFICIAL_BINARY")" =~ ^gocoin-([0-9][0-9.]*)-((linux|macos)-(amd64|arm64)\.tar\.gz|win\.zip)$ ]]; then
    VERSION="${VERSION:-${BASH_REMATCH[1]}}"
    if [[ -z "$ARCH" ]]; then
        case "${BASH_REMATCH[2]}" in win.zip) [[ -n "$BTYPE" ]] || ARCH=win64 ;; macos-*) ARCH="${BASH_REMATCH[2]%.tar.gz}" ;; esac
    fi
fi
[[ "$ARCH$BTYPE" != zip ]] || ARCH=win64
case "$ARCH" in
    ""|x86_64-linux-gnu|x86_64-linux|linux-amd64) ARCH=x86_64-linux-gnu OS=linux PKG_EXT=tar.gz PKG_SYS=linux-amd64 ;;
    win64|x86_64-windows|windows-amd64)           ARCH=win64 OS=windows PKG_EXT=zip PKG_SYS=win ;;
    x86_64-apple-darwin|macos-amd64)              ARCH=x86_64-apple-darwin MAC_ARCH=amd64 ;;
    arm64-apple-darwin|aarch64-apple-darwin|macos-arm64) ARCH=arm64-apple-darwin MAC_ARCH=arm64 ;;
    *) ws_invalid "Unsupported architecture: ${ARCH} (x86_64-linux-gnu, win64, x86_64-apple-darwin or arm64-apple-darwin)" ;;
esac
[[ -z "$MAC_ARCH" ]] || OS=macos PKG_EXT=tar.gz PKG_SYS="macos-${MAC_ARCH}"
[[ "${BTYPE:-$PKG_EXT}" == "$PKG_EXT" ]] || ws_invalid "--type ${BTYPE} does not go with --arch ${ARCH} (${PKG_EXT})"
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] || ws_invalid "Missing or invalid --version: '${VERSION}' (e.g. 1.12.3)"
TAG="$VERSION"   # Gocoin's tags have no v
if [[ -n "$MAC_ARCH" ]]; then
    [[ -n "$MAC_DIR" ]] || ws_invalid "--arch ${ARCH} needs --mac-clients <dir>: the macOS client can only be built on a Mac"
    [[ -d "$MAC_DIR" ]] || ws_invalid "--mac-clients is not a folder: ${MAC_DIR}"
    MAC_DIR="$(realpath "$MAC_DIR")"; MAC_FILES="$MAC_DIR"
    [[ ! -d "$MAC_DIR/files" ]] || MAC_FILES="$MAC_DIR/files"
    [[ -f "$MAC_FILES/client-$MAC_ARCH" ]] || ws_invalid "--mac-clients: no client-${MAC_ARCH} in ${MAC_FILES}"
elif [[ -n "$MAC_DIR" ]]; then
    ws_invalid "--mac-clients is only for macOS, not for --arch ${ARCH}"
fi

ws_install_traps
ws_results_init
ws_engine

echo "${WS_C_Y}DISCLAIMER:
Please examine this script yourself prior to running it.
This script is provided as-is without warranty and may contain bugs or
security vulnerabilities. Running this script will execute containers,
download source code, and perform builds that may consume
significant system resources (CPU, memory, disk space).
Use at your own risk and ensure you understand what the script does before
execution.${WS_C_0}"
sleep 3

ws_workspace "$APP_ID" "$VERSION" "$ARCH"
cd "$WS_WORKDIR"
ws_section "Gocoin ${TAG} (${ARCH})"

# ---- Official archive ----
TOP="gocoin-${VERSION}-${PKG_SYS}"
PKG_NAME="${TOP}.${PKG_EXT}"
mkdir -p official built ctx sig in out
OFFICIAL="${WS_WORKDIR}/official/${PKG_NAME}"
if [[ -n "$OFFICIAL_BINARY" ]]; then
    [[ ! -d "$OFFICIAL_BINARY" ]] || OFFICIAL_BINARY="${OFFICIAL_BINARY}/${PKG_NAME}"
    [[ -f "$OFFICIAL_BINARY" ]] || ws_invalid "--binary: no such file: ${OFFICIAL_BINARY}"
    ws_info "Using provided official file: ${OFFICIAL_BINARY}"
    cp -- "$OFFICIAL_BINARY" "$OFFICIAL"
else
    ws_info "Downloading official: ${REPO_URL}/releases/download/${TAG}/${PKG_NAME}"
    ws_fetch "${REPO_URL}/releases/download/${TAG}/${PKG_NAME}" "$OFFICIAL"
fi
OFFICIAL_HASH="$(ws_sha256 "$OFFICIAL")"
ws_ok "Official: ${PKG_NAME} sha256 ${OFFICIAL_HASH}"

# ---- Source: one clone in a container ----
ws_info "Cloning ${REPO_URL} at ${TAG}..."
ws_git_checkout "$GIT_IMAGE" "$REPO_URL" "$TAG" "${WS_WORKDIR}/src"
COMMIT="$WS_COMMIT" TAG_TYPE="$WS_TAG_TYPE"
[[ "$TAG_TYPE" != not-a-tag ]] || ws_invalid "${TAG} is not a tag in ${REPO_URL}"
[[ -f src/release/Dockerfile && -f src/release/in-container.sh && -f src/release/release.sh ]] \
    || ws_no_verdict "Gocoin ${TAG} has no release folder with build scripts. This script is for 1.12.3 and later; gocoin-v0.2.0_build.sh is for 1.12.1"

# ---- The clients from the Mac. They are only data here: nothing of them is started. ----
MAC_NOTE="The macOS archives of this release were not tested in this run."
if [[ -n "$MAC_ARCH" ]]; then
    # A macOS verdict needs proof of where the client comes from: the record and the log of a Mac run of WalletScrutiny,
    # made with this very file. Without them this run still builds and compares, and then ends with no verdict.
    MAC_URL="" MAC_LOG="" l=""
    if [[ -f "$MAC_DIR/MAC_BUILD.json" ]]; then
        MAC_URL="$(sed -nE "s|^ *\"run_url\": \"(${MAC_RUNS//./\\.}/[0-9]+)\",?\$|\1|p" "$MAC_DIR/MAC_BUILD.json" | head -n 1)"
        l="$(sed -nE 's/^ *"script_sha256": "([0-9a-f]{64})",?$/\1/p' "$MAC_DIR/MAC_BUILD.json" | head -n 1)"
        MAC_LOG="$(sed -nE 's/^ *"log_sha256": "([0-9a-f]{64})",?$/\1/p' "$MAC_DIR/MAC_BUILD.json" | head -n 1)"
    fi
    if [[ -z "$MAC_URL" ]]; then MAC_GAP="there is no MAC_BUILD.json with a link to a Mac run of WalletScrutiny"
    elif [[ "$l" != "$SCRIPT_SHA256" ]]; then MAC_GAP="the Mac run was made with another build script (sha256 ${l:-unknown}), not with this file"
    elif [[ ! -f "$MAC_DIR/mac-job.log" ]]; then MAC_GAP="there is no log of the Mac run (mac-job.log)"
    elif [[ "$(ws_sha256 "$MAC_DIR/mac-job.log")" != "$MAC_LOG" ]]; then MAC_GAP="mac-job.log is not the log that MAC_BUILD.json names"
    fi
    [[ -z "$MAC_GAP" ]] || ws_warn "No verdict will come out of this run: ${MAC_GAP}. It goes on, to show how the archives compare."
    for a in amd64 arm64; do
        [[ -f "$MAC_FILES/client-$a" ]] || continue
        cp -- "$MAC_FILES/client-$a" "in/client-$a"
        h="$(ws_sha256 "in/client-$a")"
        # The Mac's log names the sha256 of every file that the run made
        if [[ -f "$MAC_DIR/mac-job.log" ]] && ! grep -qE "^([^ ]+Z )?WS_FILE_SHA256=${h} client-${a}"$'\r?$' "$MAC_DIR/mac-job.log"; then
            ws_no_verdict "client-${a} (sha256 ${h}) is not a file that the log of the Mac run names"
        fi
        ws_ok "From the Mac: client-${a} sha256 ${h}"
    done
    MAC_NOTE="Only the Mac client was built on a GitHub-hosted Mac, outside our container, with release/macos-client.sh. All other programs were built in our container.
Mac client: sha256 $(ws_sha256 "in/client-$MAC_ARCH"), Mac run ${MAC_URL}, sha256 of its log ${MAC_LOG}"
fi

# ---- Signatures, and the parts of the build that release.sh prepares. Before the long steps. ----
# Fetched once, for this platform. With --platform on every run, podman would ask the registry again each time.
ws_ctr image inspect "$TOOL_IMAGE" &> /dev/null || ws_ctr pull -q --platform linux/amd64 "$TOOL_IMAGE" > /dev/null \
    || ws_no_verdict "the image with the tools for the checks could not be fetched"
# shellcheck disable=SC2207
UF=($(ws_user_flags) -e HOME=/tmp -v "$WS_WORKDIR":/w -w /w)
ws_fetch "${REPO_URL}/releases/download/${TAG}/sha256sum.txt.asc" "${WS_WORKDIR}/sig/sha256sum.txt.asc"
n=0
for u in "${KEY_URLS[@]}"; do
    n=$((n + 1))
    # One source that does not answer is no problem, as long as every key that signed arrives from another one
    curl -fsSL --retry 1 --max-time 25 -o "sig/keys-${n}.txt" "$u" < /dev/null || { rm -f "sig/keys-${n}.txt"; ws_warn "no answer from ${u}"; }
done
cat > "${WS_WORKDIR}/ctx/official.sh" << 'OFFICIAL_SH'
#!/bin/bash
# Exit 20-29: no verdict, the reason is the last line.
set -uo pipefail
export GNUPGHOME; GNUPGHOME="$(mktemp -d)"
for k in sig/keys-*.txt; do [[ ! -f "$k" ]] || sed 's/<[^>]*>//g' "$k" | gpg --batch --import >> sig/import.log 2>&1; done
# Only the signed text is used as the checksum list
rc=0; gpg --batch --status-fd 3 --output sig/sha256sum.txt --decrypt sig/sha256sum.txt.asc 3> sig/status.txt 2> sig/verify.log || rc=$?
count() { awk -v w="$1" '$1 == "[GNUPG:]" && $2 == w {n++} END {print n + 0}' sig/status.txt; }
nokey="$(awk '$2 == "ERRSIG" {print $NF}' sig/status.txt | paste -sd' ')"
[[ -z "$nokey" ]] || { echo "sha256sum.txt.asc has a signature that cannot be checked, because no key source sent key ${nokey} (sig/verify.log)"; exit 21; }
all="$(count NEWSIG)" good="$(count GOODSIG)"
[[ "$all" -ge 1 ]] || { echo "gpg found no signature in sha256sum.txt.asc, or it did not run (exit ${rc}): $(tail -n 1 sig/verify.log)"; exit 20; }
[[ "$rc" -eq 0 && "$good" -ge 1 && "$good" == "$all" && "$(count VALIDSIG)" == "$all" ]] \
    || { echo "sha256sum.txt.asc: ${good} of ${all} signatures are good (sig/verify.log)"; exit 22; }
signers=""
for f in $(awk '$2 == "VALIDSIG" {print $NF}' sig/status.txt | awk '!s[$0]++'); do
    case "$f" in "$KEY_OLD") w="the old key" ;; "$KEY_NEW") w="the new key" ;; *) echo "sha256sum.txt.asc is also signed by ${f}, which is not one of the developer's two known keys"; exit 23 ;; esac
    signers="${signers:+$signers, }$f ($w)"
done
pub="$(awk -v n="$PKG" '{g = $2; gsub(/^\*|\r$/, "", g)} g == n {print $1; exit}' sig/sha256sum.txt)"
[[ "$pub" =~ ^[0-9a-f]{64}$ ]] || { echo "the signed list has no line for ${PKG}"; exit 24; }
[[ "$pub" == "$OFFICIAL_HASH" ]] || { echo "${PKG} is ${OFFICIAL_HASH}, but the signed list says ${pub}"; exit 25; }
echo "PGP: sha256sum.txt.asc has ${good} good signature(s), by ${signers}. The official archive has the sha256 that this list gives."
if gpg --batch --with-colons --check-sigs "$KEY_NEW" 2> /dev/null | grep -q "^sig:!:[^:]*:[^:]*:${KEY_OLD:24}:"; then echo "PGP: the old key has signed the new key."; fi
# The tag's own signature: only reported
t="$(git -C src verify-tag --raw "$TAG" 2>&1)"; tk="$(awk '$2 == "VALIDSIG" {print $NF}' <<< "$t")"
if grep -q '^\[GNUPG:\] GOODSIG ' <<< "$t" && [[ "$tk" == "$KEY_OLD" || "$tk" == "$KEY_NEW" ]]; then echo "PGP: the tag ${TAG} has a good signature by ${tk}."
else echo "PGP: the tag ${TAG} has no good signature by one of the two keys."; fi
printf '%s\n' "${signers//,/}" > out/signers.txt
# As release.sh does it: the build scripts and the source come from the tag
[[ "$(git -C src rev-parse "refs/tags/$TAG^{commit}")" == "$COMMIT" ]] || { echo "the tag ${TAG} is not the checked out commit ${COMMIT}"; exit 26; }
{ git -C src archive "refs/tags/$TAG" release | tar -C ctx -xf - && git -C src bundle create -q /w/in/source.bundle "refs/tags/$TAG" && tar -C in -cf in.tar .; } \
    || { echo "the build scripts or the source could not be taken from the tag"; exit 26; }
OFFICIAL_SH
rc=0
CE=(-e PKG="$PKG_NAME" -e TOP="$TOP" -e TAG="$TAG" -e KEY_OLD="$KEY_OLD" -e KEY_NEW="$KEY_NEW" -e OFFICIAL_HASH="$OFFICIAL_HASH" -e COMMIT="$COMMIT")
bg to out/official-notes.txt - ws_ctr run --rm "${UF[@]}" --network none "${CE[@]}" "$TOOL_IMAGE" bash /w/ctx/official.sh || rc=$?
[[ "$rc" -eq 0 && -s in.tar ]] || { l="$(tail -n 1 out/official-notes.txt)"; ws_no_verdict "official file check (exit ${rc}): ${l:-it did not run, see above}"; }
while IFS= read -r l; do ws_ok "$l"; done < out/official-notes.txt
SIGNERS="$(cat out/signers.txt)"

# ---- The developer's build image ----
R="${WS_WORKDIR}/ctx/release"
REL_NOTE="Build scripts from the tag: release/Dockerfile sha256 $(ws_sha256 "$R/Dockerfile"), release/in-container.sh $(ws_sha256 "$R/in-container.sh")."
for l in "${RELEASE_FILES[@]}"; do
    [[ "$l" != macos-client.sh* || -n "$MAC_ARCH" ]] || continue
    [[ -f "$R/${l% *}" && "$(ws_sha256 "$R/${l% *}")" == "${l#* }" ]] || REL_NOTE="$REL_NOTE
WARNING: release/${l% *} is not the one of 1.12.3, which this script was made for."
done
if grep -iE '^FROM ' "$R/Dockerfile" | grep -qv '@sha256:'; then
    REL_NOTE="$REL_NOTE
WARNING: release/Dockerfile has a base image without a fixed sha256."
fi
BASE="$(sed -nE 's/^FROM +([^ ]+).*/\1/p' "$R/Dockerfile" | paste -sd' ')"
IMAGE="gocoin-build:${WS_RUN_ID}"; ws_track_image "$IMAGE"
ws_section "Build image (release/Dockerfile of ${TAG}, on ${BASE})"
# The log redirect sits inside the function: a stop must print its last lines on the terminal, not into image.log.
# Debian's snapshot server sometimes fails, so there are three tries.
image_build() {
    local i
    for i in 1 2 3; do
        ws_ctr build --no-cache --platform linux/amd64 -t "$IMAGE" "$R" >> "${WS_WORKDIR}/image.log" 2>&1 && return 0
        echo "== image try $i failed" >> "${WS_WORKDIR}/image.log"; [[ "$i" == 3 ]] || sleep 30
    done
    return 1
}
bg image_build || { tail -n 15 image.log; ws_no_verdict "build image failed (Gocoin's source was not compiled); see image.log"; }
ws_ctr run --rm --network none --platform linux/amd64 --entrypoint dpkg-query "$IMAGE" -W -f '${Package} ${Version}\n' > out/apt-versions.txt \
    || ws_no_verdict "the build image does not start"
ws_ok "Image ready: $IMAGE ($(wc -l < out/apt-versions.txt) packages, out/apt-versions.txt)"

# ---- Build: the same call as in release.sh. No network, no folder of this computer. ----
# It always makes the Linux and the Windows archive, and a macOS one for each client from the Mac. It first checks that
# such a client was built from the commit of the tag, for that processor and without changes.
ws_section "Build (release/in-container.sh ${TAG}, network off)"
BLOG="${WS_WORKDIR}/build.log"
CTR="gocoin-build-${WS_RUN_ID}"; ws_track_container "$CTR"
run_build() {
    { ws_ctr run --name "$CTR" -i --network none --platform linux/amd64 "$IMAGE" "$VERSION" \
        < "${WS_WORKDIR}/in.tar" 2>&1 >&3 | tee "$BLOG"; } 3> "${WS_WORKDIR}/out.tar"
}
rc=0; bg run_build || rc=$?
if [[ "$rc" -ne 0 ]]; then
    # ftbfs only when Go names an error in Gocoin's own code, and nothing else went wrong (#1036)
    SRCERR='^[^ :]+\.go:[0-9]+:[0-9]+: '
    BAD='dial tcp|module lookup|no required module|missing go\.sum|cannot find module|go: |is not in std|[Kk]illed|[Nn]o space left|[Cc]annot allocate|out of memory|[Tt]oo many open files|[Pp]ermission denied|[Rr]esource temporarily unavailable|[Ii]nput/output error|[Rr]ead-only file|fatal error|undefined reference|collect2|ld returned|gcc|cgo|STOP|exit status'
    if [[ "$rc" -eq 1 ]] && grep -qE "$SRCERR" "$BLOG" && ! grep -qE "$BAD" "$BLOG"; then
        l="$(grep -m1 -E "$SRCERR" "$BLOG")"
        finish ftbfs "Gocoin ${TAG} (${ARCH}): go build failed with a compiler error in the source, in the developer's own build, which makes the archives of all systems in one run. First error: ${l}. See build.log." "go build failed: ${l}"
    fi
    ws_no_verdict "build failed (exit ${rc}): $(tail -n 1 "$BLOG"); see build.log"
fi
ws_ctr run --rm "${UF[@]}" --network none "$TOOL_IMAGE" tar -C built --no-same-owner -xf out.tar \
    || ws_no_verdict "the files of the build could not be unpacked"
BUILT="${WS_WORKDIR}/built/${PKG_NAME}"
[[ -f "$BUILT" && ! -L "$BUILT" && -s "$BUILT" ]] || ws_no_verdict "the build made no ${PKG_NAME}"
BUILT_HASH="$(ws_sha256 "$BUILT")"
ws_ok "Built: ${PKG_NAME} sha256 ${BUILT_HASH}"

# ---- build-lock.json: packages the build fetched (GitLab #1000, ABS B10). Never changes the verdict. ----
ws_section "Build record (ws-buildlock; verdict unaffected)"
BL_NOTE="build-lock: none (see build-lock.log)."
if bg to build-lock.log build-lock.log ws_ctr run --rm "${UF[@]}" "$TOOL_IMAGE" bash -c '
        curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" \
        && echo "$2  /w/ws-buildlock.sh" | sha256sum -c --quiet - \
        && bash /w/ws-buildlock.sh --out /w/bl-staging --src /w/src --app-id "$3" --version "$4" --platform "$5" --commit "$6"' \
        sh "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "$OS" "$COMMIT" \
    && grep -q "\"commit\":\"${COMMIT}\"" bl-staging/build-lock.json 2>/dev/null; then
    mv -T bl-staging build-lock
    BL="${WS_WORKDIR}/build-lock/build-lock.json"
    BL_NOTE="build-lock/build-lock.json sha256 $(ws_sha256 "$BL"): $(grep -c '"ecosystem":' "$BL" || true) entries. The build has no network and the source has no Go dependencies; what the image holds is fixed in release/Dockerfile."
    ws_ok "$BL_NOTE"
else
    ws_warn "No usable build-lock.json; see ${WS_WORKDIR}/build-lock.log (verdict unaffected)"
fi

# ---- Verdict: the whole archive, hashed outside of any container ----
VERDICT=not_reproducible
if [[ "$OFFICIAL_HASH" == "$BUILT_HASH" ]] && cmp -s "$OFFICIAL" "$BUILT"; then VERDICT=reproducible; fi

# ---- Evidence: what is inside ----
cat > "${WS_WORKDIR}/ctx/compare.py" << 'COMPARE'
# Reads both archives as data and prints the notes. Any error here means no verdict.
import difflib, hashlib, os, struct, subprocess, sys, tarfile, tempfile, zipfile
pkg, top = os.environ["PKG"], os.environ["TOP"]
sha = lambda b: hashlib.sha256(b).hexdigest()

def zip_owner(extra):
    # Where a zip keeps user and group: Info-ZIP's fields "ux", "Ux" and "UX"
    found = []
    while len(extra) >= 4:
        kind, size = struct.unpack("<HH", extra[:4])
        d, extra = extra[4:4 + size], extra[4 + size:]
        if kind == 0x7875 and len(d) >= 3:
            n = d[1]
            found.append("%d:%d" % (int.from_bytes(d[2:2 + n], "little"), int.from_bytes(d[3 + n:3 + n + d[2 + n]], "little")))
        elif kind == 0x7855 and len(d) >= 4: found.append("%d:%d" % struct.unpack("<HH", d[:4]))
        elif kind == 0x5855 and len(d) >= 12: found.append("%d:%d" % struct.unpack("<HH", d[8:12]))
    return found

def read(path):
    rows, data = [], {}   # rows: name, mode, owner, size, date
    if path.endswith(".zip"):
        raw = open(path, "rb").read()
        with zipfile.ZipFile(path) as z:
            for i in z.infolist():
                a, b = struct.unpack("<HH", raw[i.header_offset + 26:i.header_offset + 30])   # the entry's local header
                own = zip_owner(i.extra) + zip_owner(raw[i.header_offset + 30 + a:i.header_offset + 30 + a + b])
                rows.append((i.filename, "%o" % (i.external_attr >> 16), "+".join(dict.fromkeys(own)) or "none", i.file_size, "%d-%02d-%02dT%02d:%02d:%02d" % i.date_time))
                if not i.is_dir(): data[i.filename] = z.read(i)
    else:
        with tarfile.open(path) as t:
            for i in t:
                rows.append((i.name + ("/" if i.isdir() else ""), "%s%o" % ("" if i.isdir() or i.isreg() else "type %r " % i.type, i.mode), "%d:%d(%s:%s)" % (i.uid, i.gid, i.uname, i.gname), i.size, i.mtime))
                if i.isreg(): data[i.name] = t.extractfile(i).read()
    return rows, data

off, blt = "official/" + pkg, "built/" + pkg
(orows, o), (brows, b) = read(off), read(blt)
print("Whole archive: official sha256 %s (%d bytes), ours %s (%d bytes)." % (sha(open(off, "rb").read()), os.path.getsize(off), sha(open(blt, "rb").read()), os.path.getsize(blt)))
for name, rows, data in (("official", orows, o), ("built", brows, b)):
    with open("out/%s.list" % name, "w") as f: f.writelines("%s\t%s\t%s\t%s\t%s\n" % r for r in rows)
    with open("out/%s-files.sha256" % name, "w") as f: f.writelines("%s  %s\n" % (sha(data[k]), k) for k in sorted(data))
differ = ["only official: " + k for k in o if k not in b] + ["only ours: " + k for k in b if k not in o] + ["differs: " + k for k in o if k in b and o[k] != b[k]]
with open("out/files-differing.txt", "w") as f: f.writelines(x + "\n" for x in sorted(differ))
print("Files inside: %d of %d differ%s." % (len(differ), len(o), "".join(", " + x for x in sorted(differ)[:5])))

# Each property on its own, so that the notes name only what was compared
om, bm = {r[0]: r for r in orows}, {r[0]: r for r in brows}
both = [k for k in om if k in bm]
def prop(label, i):
    n = sum(om[k][i] != bm[k][i] for k in both)
    return "%s %s" % (label, "same" if n == 0 else "DIFFERENT for %d of %d" % (n, len(both)))
owner = prop("owner", 2)
if {r[2] for r in orows + brows} == {"none"}: owner = "owner not stored in either zip"
names = sorted(r[0] for r in orows) == sorted(r[0] for r in brows)
print("Entries of the archive (%d official, %d ours; out/official.list, out/built.list): names %s, order %s, %s, %s, %s." % (
    len(orows), len(brows), "same" if names else "DIFFERENT", "same" if [r[0] for r in orows] == [r[0] for r in brows] else "DIFFERENT",
    prop("modes", 1), owner, prop("dates", 4)))

def macho(b):
    # Name, size and sha256 of every section of a 64-bit Mach-O program, and of what follows them (symbols, signature)
    out, at = [], 32
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        cmd, size = struct.unpack_from("<II", b, at)
        if cmd == 0x19:   # LC_SEGMENT_64
            seg, pos, length, n = b[at + 8:at + 24].rstrip(b"\0").decode(), *struct.unpack_from("<QQ", b, at + 40), struct.unpack_from("<I", b, at + 64)[0]
            if seg == "__LINKEDIT": out.append((seg, length, sha(b[pos:pos + length])))
            for k in range(at + 72, at + 72 + 80 * n, 80):
                addr, length, pos, kind = *struct.unpack_from("<QQI", b, k + 32), struct.unpack_from("<I", b, k + 64)[0] & 255
                stored = b"" if kind in (1, 12, 18) else b[pos:pos + length]   # zero-filled sections have no bytes in the file
                out.append((seg + "," + b[k:k + 16].rstrip(b"\0").decode(), length, sha(stored)))
        elif cmd == 0x1b: out.append(("LC_UUID", size, b[at + 8:at + 24].hex()))
        at += size
    return ["%s\t%d\t%s" % r for r in out]

def run(folder, *cmd):   # inside the folder, so that both sides print the same file name
    return subprocess.run(cmd, cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True).stdout.splitlines()[1:]
exe = ".exe" if pkg.endswith(".zip") else ""
tmp, same = tempfile.mkdtemp(), 0
for p in ("client", "wallet", "balio"):
    k = "%s/%s%s" % (top, p, exe)
    if k not in o or k not in b: print("%s%s: missing in one of the archives." % (p, exe)); continue
    if o[k] == b[k]: same += 1; print("%s%s: identical, sha256 %s." % (p, exe, sha(o[k]))); continue
    print("%s%s: DIFFERS. Official %s (%d bytes), ours %s (%d bytes), %d bytes differ in the common length." % (
        p, exe, sha(o[k]), len(o[k]), sha(b[k]), len(b[k]), sum(x != y for x, y in zip(o[k], b[k]))))
    dirs = [tmp + "/official", tmp + "/ours"]
    for d, x in zip(dirs, (o[k], b[k])):
        os.makedirs(d, exist_ok=True)
        with open(d + "/" + p, "wb") as f: f.write(x)
    for what, cmd in (("Go version, commit and settings", ("go", "version", "-m")), ("sizes and places of the parts", ("objdump", "-h", "-w"))):
        mac = cmd[0] == "objdump" and o[k][:4] == b[k][:4] == b"\xcf\xfa\xed\xfe"
        if mac: what, cmd = "parts", ("macho",)
        x, y = (macho(d[k]) for d in (o, b)) if mac else (run(d, *cmd, p) for d in dirs)
        out = "out/%s-%s.diff" % (p, cmd[0])
        with open(out, "w") as f: f.writelines(l + "\n" for l in difflib.unified_diff(x, y, "official", "ours", lineterm=""))
        print("%s%s: %s: %s." % (p, exe, what, "not readable" if not x or not y else "same" if x == y else "different (%s)" % out))
if o == b and open(off, "rb").read() != open(blt, "rb").read():
    print("All files inside are identical. Only the packing of the archives differs.")
with open("out/programs-identical.txt", "w") as f: f.write("%d\n" % same)
# The build also made the other system's archive; the signed list says whether that one matches too
signed = {l.split()[1].lstrip("*"): l.split()[0] for l in open("sig/sha256sum.txt") if len(l.split()) == 2}
for n in sorted(os.listdir("built")):
    if n != pkg and n in signed:
        h = sha(open("built/" + n, "rb").read())
        print("The same build also made %s, sha256 %s: %s the signed list." % (n, h, "as in" if h == signed[n] else "NOT as in"))
open("out/compared", "w").close()
COMPARE
ws_section "Comparing (archive = verdict; files inside = evidence)"
rc=0
bg to out/cmp-notes.txt compare.log ws_ctr run --rm "${UF[@]}" --network none "${CE[@]}" "$TOOL_IMAGE" python3 /w/ctx/compare.py || rc=$?
[[ "$rc" -eq 0 && -e out/compared ]] || ws_no_verdict "comparison (exit ${rc}): $(tail -n 1 compare.log)"
cat out/cmp-notes.txt
ws_diff_preview "${WS_WORKDIR}/out/files-differing.txt"
ws_info "All lists: ${WS_WORKDIR}/out/. To compare two of our own builds: diff out/built-files.sha256 of both runs."

NOTES="Gocoin ${TAG} ${ARCH}, built from ${COMMIT} (${TAG_TYPE} tag) with the developer's own release scripts, on ${BASE}. The verdict is the whole-file sha256 of ${PKG_NAME} (ABS C12).
$(cat out/cmp-notes.txt)
$(cat out/official-notes.txt)
${REL_NOTE}
${MAC_NOTE}
${BL_NOTE}"
finish "$VERDICT" "$NOTES" "$(sed -n '2p' out/cmp-notes.txt)
Programs identical: $(cat out/programs-identical.txt) of 3"
