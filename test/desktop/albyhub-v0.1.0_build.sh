#!/usr/bin/env bash
# ==============================================================================
# albyhub-v0.1.0_build.sh - Alby Hub Reproducible Build Verification
# ==============================================================================
# Version:          v0.1.0
# Organization:     WalletScrutiny.com
# Last modified by: Daniel Andrei R. Garcia
# Last modified on: 2027-01-02
# Project:          https://github.com/getAlby/hub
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
# Two files of a release, one per run: the Linux server file (--type server, the default) and the Linux desktop file
# (--type desktop), both for x86_64. The Docker image is not covered.
# Steps: 1. get the official archive; 2. clone the tag in a container; 3. check the PGP signature on manifest.txt and that
# it lists this archive; 4. check that the release recipe of the tag (.github/workflows) is the one this script repeats;
# 5. make an image like the GitHub runner of the release: same Ubuntu packages, Go, Node and folders; 6. build in it with
# the commands of the recipe; 7. write build-lock/build-lock.json (GitLab #1000); 8. compare the archives byte for byte
# (the verdict), then the files, programs and web files inside (evidence).
# For 1.24.11 and later. Nothing is taken from the official archive into our build, no date either.
# Design notes and changelog: ws-notes/script-notes/desktop/albyhub/changelog.md (not in this file)
# ==============================================================================
set -euo pipefail
umask 022

SCRIPT_VERSION="v0.1.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1 || true)"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "Script: albyhub-v0.1.0_build.sh ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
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

APP_ID="albyhub"
REPO_URL="https://github.com/getAlby/hub"
GIT_IMAGE="docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf"
# golang:1.27.5-trixie, for the checks and the comparison (gpg, git, tar, python3, go). Never for the build.
TOOL_IMAGE="docker.io/library/golang@sha256:9e90ede802d84ae4c908cea5ebd9751386bd5c925d94e51c45b38844341e4e50"
# Ubuntu from just before the snapshots below, so that the packages only ever go up to them
BASE_JAMMY="docker.io/library/ubuntu@sha256:b000e69a50ff940390233025e7a337fb8469b509e2334fa4d018ac30f3e18cdb"   # jammy-20261114.1
BASE_NOBLE="docker.io/library/ubuntu@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391"   # noble-20261120.1
# The keys that Alby names in scripts/keys as the signers of its releases
KEYS="5D92185938E6DBF893DCCC5BA5EABD8835092B08 44034424C3B03D81C2DC34D1A52447D15BFBF455"
YARN="1.22.22" YARN_SHA256="c17d3797fb9a9115bf375e31bfd30058cac6bc9c3b8807a3d8cb2094794b51ca"
# ws-buildlock 0.5.3 (GitLab #1000), pinned like the library
BUILDLOCK_REV="7bbfddeced309af0ceef550c7b7254df2ad19bec"
BUILDLOCK_SHA256="8e5e50a4aea6d1b2db3399528151b92cb5573c9abdbe41fcd079dfb9759cedfd"

# What the public log of Alby's release run says about 1.24.11: https://github.com/getAlby/hub/actions/runs/51263680656
KNOWN="1.24.11"
KNOWN_GO="1.26.10" KNOWN_GO_SHA256="ccfe7ae822d2c2f41f4fe7c956199967a4dac22d0ee0d2b2bfdb440aab3b20c5"
KNOWN_NODE="22.24.0" KNOWN_NODE_SHA256="d97f6cf3dcda8aac8401ffc168b0e6b6debb387a10816752e40e4bc88de33fa2"
# Days of the runner images (ubuntu22/20261213.390 and ubuntu24/20261129.29), and the time of the desktop job's own apt step
KNOWN_SNAP_SERVER="20261213T000000Z" KNOWN_SNAP_DESKTOP="20261129T000000Z" KNOWN_SNAP_DESKTOP2="20261223T061400Z"
# Package versions named in that log, in the runner images' lists and in the official programs
EXPECT_SERVER="gcc-11=11.4.0-1ubuntu1~22.04.4 binutils=2.38-4ubuntu2.14 libc6-dev=2.35-0ubuntu3.19 patchelf=0.14.3-1"
EXPECT_DESKTOP="gcc-13=13.3.0-6ubuntu2~24.04.1 binutils=2.42-4ubuntu2.12 patchelf=0.18.0-1.1build1 tar=1.35+dfsg-3ubuntu0.4
libwebkit2gtk-4.1-dev=2.52.6-0ubuntu0.24.04.2 libgtk-3-dev=3.24.41-4ubuntu1.3 libglib2.0-dev=2.80.0-6ubuntu3.10"

VERSION="" ARCH="" BTYPE="" OFFICIAL_BINARY=""
OFFICIAL_HASH="" COMMIT="N/A" SIGNERS="N/A"

usage() {
    cat << USAGE
Alby Hub Reproducible Build Verification Script (${SCRIPT_VERSION})

Usage: $(basename "$0") --version <version> [--type <type>] [--arch <arch>] [--binary <file|dir>]
  --version <version>    Alby Hub version, 1.24.11 or later
  --type <type>          server (default): albyhub-Server-Linux-x86_64.tar.bz2
                         desktop:          albyhub-Desktop-Linux.tar.bz2
                         One per run. Read from the archive name given to --binary when omitted.
  --arch <arch>          x86_64-linux-gnu (default and only one; alias linux-amd64)
  --binary <file|dir>    Local official archive (or a dir holding it); --apk is an alias.
  --no-cache             Accepted; the image is always built without cache.
  --keep-container       Keep container and image.
Exit 0 reproducible | 1 differs, ftbfs or no verdict | 2 invalid params. Writes COMPARISON_RESULTS.yaml next to
this script, only for a real verdict. Organization: WalletScrutiny.com
USAGE
}

# Writes the YAML and the results block, then exits by the verdict.
finish() {  # verdict notes diff-text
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
[[ -n "$BTYPE" || "$(basename "$OFFICIAL_BINARY")" != albyhub-Desktop-Linux.tar.bz2 ]] || BTYPE=desktop
case "$ARCH" in
    ""|x86_64-linux-gnu|x86_64-linux|linux-amd64|x86_64) ARCH=x86_64-linux-gnu ;;
    *) ws_invalid "Unsupported architecture: ${ARCH} (only x86_64-linux-gnu)" ;;
esac
case "$BTYPE" in
    ""|server) BTYPE=server TOP="albyhub-Server-Linux-x86_64" PROGRAM="bin/albyhub" LIBFILE="lib/libldk_node.so"
        WORKFLOW=.github/workflows/http.yml WORKFLOW_SHA256="c0f6af578e77d438ddefd054b821d06e06e8e8e0c9b26485da56a0749e768b09"
        BASE="$BASE_JAMMY" REL=jammy ;;
    desktop) TOP="albyhub-Desktop-Linux" PROGRAM="albyhub-Desktop-Linux/bin/Alby Hub" LIBFILE="albyhub-Desktop-Linux/lib/libldk_node.so"
        WORKFLOW=.github/workflows/wails.yml WORKFLOW_SHA256="82e4547a84243cc32026c14884a052ac97b136109fb7a69a81fbdf722cf101ca"
        BASE="$BASE_NOBLE" REL=noble ;;
    *) ws_invalid "Unsupported type: ${BTYPE} (server or desktop)" ;;
esac
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "Missing or invalid --version: '${VERSION}' (e.g. 1.24.11)"
[[ "$(printf '%s\n' "$KNOWN" "$VERSION" | sort -V | head -n 1)" == "$KNOWN" ]] || ws_invalid "this script is for Alby Hub ${KNOWN} and later, not for ${VERSION}"
TAG="v${VERSION}"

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

ws_workspace "$APP_ID" "$VERSION" "$BTYPE"
cd "$WS_WORKDIR"
ws_section "Alby Hub ${TAG} (${BTYPE}, ${ARCH})"

# ---- Official archive ----
PKG_NAME="${TOP}.tar.bz2"
mkdir -p official built ctx/image in/b sig out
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

# ---- The recipe. This script repeats the commands of the release workflow, so they must still be the same. ----
[[ -f "src/$WORKFLOW" ]] || ws_no_verdict "${TAG} has no ${WORKFLOW}: the release recipe changed, this script needs an update"
H="$(ws_sha256 "src/$WORKFLOW")"
REL_NOTE="Recipe: the commands of ${WORKFLOW} (sha256 ${H}), without its tests."
# The commands, without the spaces in front
if [[ "$BTYPE" == server ]]; then cat > ctx/recipe.txt << 'RECIPE'
os: ubuntu-22.04
apt-get install -y patchelf gcc
go-version-file: "./go.mod"
run: go get -v -t -d ./...
yarn install
yarn build:http
run: go build ${{ env.GOTAGS }} -o build/bin/${{ env.PACKAGE_NAME }}/bin/${{ env.EXEC_NAME }} -ldflags "-X 'github.com/getAlby/hub/version.Tag=${{ env.TAG }}'" cmd/http/main.go
cp `go list -m -f "{{.Dir}}" github.com/getAlby/ldk-node-go`/ldk_node/${{ matrix.build.alby_arch }}/libldk_node.so ./build/bin/${{ env.PACKAGE_NAME }}/lib/
patchelf --force-rpath --set-rpath '$ORIGIN/../lib' ./build/bin/${{ env.PACKAGE_NAME }}/bin/${{ env.EXEC_NAME }}
tar -cjf ./build/out/${{ env.PACKAGE_NAME }}.tar.bz2 -C ./build/bin/${{ env.PACKAGE_NAME }} .
RECIPE
else cat > ctx/recipe.txt << 'RECIPE'
{ platform: linux/amd64, os: ubuntu-24.04 }
apt-get install -y patchelf
go-version-file: "./go.mod"
run: go get -v -t -d ./...
apt-get install libgtk-3-0 libwebkit2gtk-4.1-dev gcc-aarch64-linux-gnu
run: mkdir -p build && cp appicon.png build
run: wails build --platform linux/amd64 -webview2 embed -o "${{ env.EXEC_NAME }}" -tags "wails,webkit2_41" -ldflags "-X 'github.com/getAlby/hub/version.Tag=${{ env.TAG }}'"
cp `go list -m -f "{{.Dir}}" github.com/getAlby/ldk-node-go`/ldk_node/x86_64-unknown-linux-gnu/libldk_node.so ./build/bin/${{ env.PACKAGE_NAME }}/lib/
patchelf --force-rpath --set-rpath '$ORIGIN/../lib' "./build/bin/${{ env.PACKAGE_NAME }}/bin/${{ env.EXEC_NAME }}"
tar -cjf ./build/out/${{ env.PACKAGE_NAME }}.tar.bz2 -C ./build/bin .
RECIPE
fi
while IFS= read -r l; do
    grep -qF -- "$l" "src/$WORKFLOW" || ws_no_verdict "${WORKFLOW} of ${TAG} no longer has \"${l}\": the release recipe changed, this script needs an update"
done < ctx/recipe.txt
if [[ "$H" != "$WORKFLOW_SHA256" ]]; then
    REL_NOTE="$REL_NOTE
WARNING: ${WORKFLOW} is not the one of ${KNOWN}. The commands this script repeats are still in it, but there may be new ones."
fi
GO="$(sed -nE 's/^go ([0-9]+\.[0-9]+\.[0-9]+)$/\1/p' src/go.mod)"; l="$(sed -nE 's/^toolchain go([0-9.]+)$/\1/p' src/go.mod)"; GO="${l:-$GO}"
NODE_LINE="$(sed -nE 's/^ *node-version: "?([0-9]+)\.x"?$/\1/p' "src/$WORKFLOW")"
WAILS="$(sed -nE 's|.*go install github\.com/wailsapp/wails/v2/cmd/wails@(v[0-9.]+)$|\1|p' "src/$WORKFLOW")"
[[ "$GO" =~ ^[0-9.]+$ && "$NODE_LINE" =~ ^[0-9]+$ && ( "$BTYPE" == server || "$WAILS" =~ ^v[0-9.]+$ ) ]] \
    || ws_no_verdict "the Go, Node or Wails version could not be read from go.mod and ${WORKFLOW} of ${TAG}"
grep -qF "\"packageManager\": \"yarn@${YARN}+" src/frontend/package.json || ws_no_verdict "frontend/package.json of ${TAG} no longer names Yarn ${YARN}: this script needs an update"

# ---- Signatures, before the long steps ----
# Fetched once, for this platform. With --platform on every run, podman would ask the registry again each time.
ws_ctr image inspect "$TOOL_IMAGE" &> /dev/null || ws_ctr pull -q --platform linux/amd64 "$TOOL_IMAGE" > /dev/null \
    || ws_no_verdict "the image with the tools for the checks could not be fetched"
# shellcheck disable=SC2207
UF=($(ws_user_flags) -e HOME=/tmp -v "$WS_WORKDIR":/w -w /w)
ws_fetch "${REPO_URL}/releases/download/${TAG}/manifest.txt" "${WS_WORKDIR}/sig/manifest.txt"
ws_fetch "${REPO_URL}/releases/download/${TAG}/manifest.txt.asc" "${WS_WORKDIR}/sig/manifest.txt.asc"
cat > ctx/official.sh << 'OFFICIAL_SH'
#!/bin/bash
# Exit 20-29: no verdict, the reason is the last line.
set -uo pipefail
export GNUPGHOME; GNUPGHOME="$(mktemp -d)"
# The keys come from the source. Trust comes from the fingerprints in the script, so it does not matter who sends a key.
for k in src/scripts/keys/*.asc; do [[ ! -f "$k" ]] || gpg --batch --import "$k" >> sig/import.log 2>&1; done
rc=0; gpg --batch --status-fd 3 --verify sig/manifest.txt.asc sig/manifest.txt 3> sig/status.txt 2> sig/verify.log || rc=$?
count() { awk -v w="$1" '$1 == "[GNUPG:]" && $2 == w {n++} END {print n + 0}' sig/status.txt; }
all="$(count NEWSIG)" good="$(count GOODSIG)"
[[ "$all" -ge 1 ]] || { echo "gpg found no signature in manifest.txt.asc, or it did not run (exit ${rc}): $(tail -n 1 sig/verify.log)"; exit 20; }
[[ "$rc" -eq 0 && "$good" == "$all" && "$(count VALIDSIG)" == "$all" ]] \
    || { echo "manifest.txt.asc: ${good} of ${all} signatures are good (sig/verify.log)"; exit 22; }
signers="$(awk '$2 == "VALIDSIG" {print $NF}' sig/status.txt | sort -u | paste -sd' ')"
for f in $signers; do [[ " $KEYS " == *" $f "* ]] || { echo "manifest.txt.asc is signed by ${f}, which is not one of the two known keys of Alby"; exit 23; }; done
pub="$(awk -v n="./$PKG" '{g = $2; gsub(/^\*|\r$/, "", g)} g == n {print $1}' sig/manifest.txt)"
[[ "$pub" =~ ^[0-9a-f]{64}$ ]] || { echo "the signed list has no line, or more than one, for ${PKG}"; exit 24; }
[[ "$pub" == "$OFFICIAL_HASH" ]] || { echo "${PKG} is ${OFFICIAL_HASH}, but the signed list says ${pub}"; exit 25; }
echo "PGP: manifest.txt has a good signature by ${signers}. The official archive has the sha256 that this list gives."
# The signatures of the tag and the commit: only reported
for w in tag commit; do
    if [[ "$w" == tag ]]; then t="$(git -C src verify-tag --raw "$TAG" 2>&1)"; else t="$(git -C src verify-commit --raw "$COMMIT" 2>&1)"; fi
    k="$(awk '$2 == "VALIDSIG" {print $NF}' <<< "$t")"; e="$(awk '$2 == "ERRSIG" {print $3}' <<< "$t")"
    if [[ -n "$k" && " $KEYS " == *" $k "* ]] && grep -q '^\[GNUPG:\] GOODSIG ' <<< "$t"; then echo "PGP: the ${w} has a good signature by ${k}."
    elif [[ -n "$e" ]]; then echo "PGP: the ${w} is signed by key ${e}, which is not in scripts/keys, so this was not checked."
    else echo "PGP: the ${w} has no good signature by one of the two keys."; fi
done
printf '%s\n' "$signers" > out/signers.txt
[[ "$(git -C src rev-parse "refs/tags/$TAG^{commit}")" == "$COMMIT" ]] || { echo "the tag ${TAG} is not the checked out commit ${COMMIT}"; exit 26; }
OFFICIAL_SH
rc=0
CE=(-e PKG="$PKG_NAME" -e PROGRAM="$PROGRAM" -e LIBFILE="$LIBFILE" -e TAG="$TAG" -e KEYS="$KEYS" -e OFFICIAL_HASH="$OFFICIAL_HASH" -e COMMIT="$COMMIT")
bg to out/official-notes.txt - ws_ctr run --rm "${UF[@]}" --network none "${CE[@]}" "$TOOL_IMAGE" bash /w/ctx/official.sh || rc=$?
[[ "$rc" -eq 0 && -s out/signers.txt ]] || { l="$(tail -n 1 out/official-notes.txt)"; ws_no_verdict "official file check (exit ${rc}): ${l:-it did not run, see above}"; }
while IFS= read -r l; do ws_ok "$l"; done < out/official-notes.txt
SIGNERS="$(cat out/signers.txt)"

# ---- Versions of Go, Node and the Ubuntu packages ----
if [[ "$VERSION" == "$KNOWN" ]]; then
    [[ "$GO" == "$KNOWN_GO" && "$NODE_LINE" == "${KNOWN_NODE%%.*}" ]] || ws_no_verdict "go.mod or ${WORKFLOW} of ${TAG} names another Go or Node than this script knows"
    GO_SHA256="$KNOWN_GO_SHA256" NODE="$KNOWN_NODE" NODE_SHA256="$KNOWN_NODE_SHA256"
    NODE_WHY="the version in the public log of Alby's release run (${REPO_URL}/actions/runs/51263680656)"
    if [[ "$BTYPE" == server ]]; then SNAP1="$KNOWN_SNAP_SERVER" SNAP2="" EXPECT="$EXPECT_SERVER"
    else SNAP1="$KNOWN_SNAP_DESKTOP" SNAP2="$KNOWN_SNAP_DESKTOP2" EXPECT="$EXPECT_DESKTOP"; fi
else
    # A later release: nobody has read its log yet. The day on which Alby packed the archive tells which versions were new.
    cat > ctx/pick.py << 'PICK'
import datetime, json, re, sys, tarfile, urllib.request
pkg, go, line = sys.argv[1:]
get = lambda u: urllib.request.urlopen(u, timeout=60).read().decode()
with tarfile.open("official/" + pkg) as t: day = datetime.datetime.fromtimestamp(max(i.mtime for i in t), datetime.timezone.utc).date()
gosha = [f["sha256"] for r in json.loads(get("https://go.dev/dl/?mode=json&include=all")) for f in r["files"] if f["filename"] == "go%s.linux-amd64.tar.gz" % go]
# GitHub offers a new Node about two days after its release
old = str(day - datetime.timedelta(days=2))
node = max((tuple(map(int, r["version"][1:].split("."))) for r in json.loads(get("https://nodejs.org/dist/index.json")) if r["version"].startswith("v%s." % line) and r["date"] <= old))
node = ".".join(map(str, node))
nodesha = re.findall(r"^([0-9a-f]{64})  node-v%s-linux-x64\.tar\.xz$" % re.escape(node), get("https://nodejs.org/dist/v%s/SHASUMS256.txt" % node), re.M)
print(gosha[0], node, nodesha[0], day.strftime("%Y%m%dT000000Z"))
PICK
    bg to out/pick.txt pick.log ws_ctr run --rm "${UF[@]}" "$TOOL_IMAGE" python3 /w/ctx/pick.py "$PKG_NAME" "$GO" "$NODE_LINE" \
        || ws_no_verdict "the versions of Go and Node could not be looked up: $(tail -n 1 pick.log)"
    read -r GO_SHA256 NODE NODE_SHA256 SNAP1 < out/pick.txt
    SNAP2="" EXPECT=""; [[ "$BTYPE" == server ]] || SNAP2="$SNAP1"
    NODE_WHY="the newest ${NODE_LINE}.x two days before Alby packed the archive, by our own rule; the log of the release run says for sure"
fi
ws_ok "Go ${GO} (go.mod). Node ${NODE}: ${NODE_WHY}. Ubuntu packages of ${SNAP1}${SNAP2:+ and ${SNAP2}}."

# ---- Build image: like the GitHub runner, with its folders, because their names end up in the programs ----
cat > ctx/image/Dockerfile << 'DOCKERFILE'
ARG BASE
FROM ${BASE}
ARG REL SNAP1 SNAP2 GO GO_SHA256 NODE NODE_SHA256 YARN YARN_SHA256
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
# No CA certificates at first; apt checks Ubuntu's signature either way.
RUN rm -f /etc/apt/sources.list.d/* \
 && src() { for s in "$REL" "$REL-updates" "$REL-security"; do echo "deb [signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] https://snapshot.ubuntu.com/ubuntu/$1 $s main universe"; done > /etc/apt/sources.list; } \
 && printf 'Acquire::Check-Valid-Until "false";\nAcquire::Retries "3";\nAPT::Update::Error-Mode "any";\n' > /etc/apt/apt.conf.d/99ws \
 && src "$SNAP1" && n="-o Acquire::https::Verify-Peer=false" && apt-get $n update && apt-get $n install -y --no-install-recommends ca-certificates \
 && apt-get update && apt-get dist-upgrade -y \
 && apt-get install -y --no-install-recommends build-essential bzip2 curl file git patchelf pkg-config xz-utils \
 && if [ -n "$SNAP2" ]; then src "$SNAP2" && apt-get update && apt-get install -y libgtk-3-0 libwebkit2gtk-4.1-dev gcc-aarch64-linux-gnu; fi \
 && rm -rf /var/lib/apt/lists/*
RUN g="/opt/hostedtoolcache/go/$GO/x64" n="/opt/hostedtoolcache/node/$NODE/x64" && mkdir -p "$g" "$n" /opt/yarn && cd /tmp \
 && curl -fsSL --retry 3 -o go.tgz "https://go.dev/dl/go$GO.linux-amd64.tar.gz" \
 && curl -fsSL --retry 3 -o node.txz "https://nodejs.org/dist/v$NODE/node-v$NODE-linux-x64.tar.xz" \
 && curl -fsSL --retry 3 -o yarn.tgz "https://registry.npmjs.org/yarn/-/yarn-$YARN.tgz" \
 && printf '%s  %s\n' "$GO_SHA256" go.tgz "$NODE_SHA256" node.txz "$YARN_SHA256" yarn.tgz | sha256sum -c - \
 && tar --no-same-owner --strip-components=1 -C "$g" -xzf go.tgz && tar --no-same-owner --strip-components=1 -C "$n" -xJf node.txz \
 && tar --no-same-owner --strip-components=1 -C /opt/yarn -xzf yarn.tgz && ln -s /opt/yarn/bin/yarn.js /usr/local/bin/yarn && chmod 0755 /opt/yarn/bin/yarn.js \
 && rm -f go.tgz node.txz yarn.tgz && useradd -m -s /bin/bash -u 1001 runner
ENV PATH=/opt/hostedtoolcache/node/${NODE}/x64/bin:/opt/hostedtoolcache/go/${GO}/x64/bin:/home/runner/go/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ENV HOME=/home/runner GOTOOLCHAIN=local
USER runner
WORKDIR /home/runner
DOCKERFILE
IMAGE="localhost/ws-albyhub-build:${WS_RUN_ID}"; ws_track_image "$IMAGE"
ws_section "Build image (Ubuntu ${REL}, Go ${GO}, Node ${NODE}, Yarn ${YARN})"
# The log redirect sits inside the function: a stop must print its last lines on the terminal, not into image.log.
# Ubuntu's snapshot server sometimes fails, so there are three tries.
image_build() {
    local i x a=()
    for x in BASE REL SNAP1 SNAP2 GO GO_SHA256 NODE NODE_SHA256 YARN YARN_SHA256; do a+=(--build-arg "$x=${!x}"); done
    for i in 1 2 3; do
        ws_ctr build --no-cache --platform linux/amd64 "${a[@]}" -t "$IMAGE" "${WS_WORKDIR}/ctx/image" >> "${WS_WORKDIR}/image.log" 2>&1 && return 0
        echo "== image try $i failed" >> "${WS_WORKDIR}/image.log"; [[ "$i" == 3 ]] || sleep 30
    done
    return 1
}
bg image_build || { tail -n 15 image.log; ws_no_verdict "build image failed (Alby Hub's source was not compiled); see image.log"; }
ws_ctr run --rm --network none --entrypoint dpkg-query "$IMAGE" -W -f '${Package}=${Version}\n' > out/apt-versions.txt \
    || ws_no_verdict "the build image does not start"
PKG_NOTE="Build tools: Ubuntu ${REL} packages of ${SNAP1}${SNAP2:+ and ${SNAP2}}, Go ${GO}, Yarn ${YARN}${WAILS:+, Wails ${WAILS}}."
for l in $EXPECT; do
    grep -qxF -- "$l" out/apt-versions.txt || PKG_NOTE="$PKG_NOTE
WARNING: Alby's release run had ${l}, our image has $(grep -F -- "${l%%=*}=" out/apt-versions.txt | head -n 1 || true)."
done
ws_ok "Image ready: $IMAGE ($(wc -l < out/apt-versions.txt) packages, out/apt-versions.txt)"

# ---- Build: the commands of the workflow, in its order. No folder of this computer is in the container. ----
cat > in/b/build.sh << 'BUILD_SH'
#!/bin/bash
set -euo pipefail
exec 3>&1 1>&2   # the result goes out on 3, everything else is the log
step() { echo "WS-STEP $*"; }
step start
cd /home/runner/work/hub/hub
ldk() { cp "$(go list -m -f '{{.Dir}}' github.com/getAlby/ldk-node-go)/ldk_node/x86_64-unknown-linux-gnu/libldk_node.so" "./build/bin/$TOP/lib/"; }
LD="-X 'github.com/getAlby/hub/version.Tag=$TAG'"
step modules
go get -v -t -d ./...
if [[ "$BTYPE" == server ]]; then
    # The workflow runs "go test ./..." here, for which it makes this folder. The tests are left out.
    mkdir frontend/dist && touch frontend/dist/tmp
    step web-packages; (cd frontend && yarn install)
    step web;          (cd frontend && yarn build:http)
    mkdir -p "./build/bin/$TOP/lib"
    step program
    CGO_ENABLED=1 go build -o "build/bin/$TOP/bin/albyhub" -ldflags "$LD" cmd/http/main.go
    step pack
    ldk
    patchelf --force-rpath --set-rpath '$ORIGIN/../lib' "./build/bin/$TOP/bin/albyhub"
    chmod +x "build/bin/$TOP/bin/albyhub"
    mkdir -p ./build/out
    tar -cjf "./build/out/$TOP.tar.bz2" -C "./build/bin/$TOP" .
    tags=(); main=./cmd/http
else
    step wails
    go install "github.com/wailsapp/wails/v2/cmd/wails@$WAILS"
    mkdir -p build && cp appicon.png build
    step program   # with "yarn install" and "yarn build:wails" inside, from wails.json
    wails build --platform linux/amd64 -webview2 embed -o "Alby Hub" -tags "wails,webkit2_41" -ldflags "$LD"
    step pack
    mkdir -p "./build/bin/$TOP/lib"
    ldk
    mkdir -p "./build/bin/$TOP/bin"
    mv "./build/bin/Alby Hub" "./build/bin/$TOP/bin/"
    patchelf --force-rpath --set-rpath '$ORIGIN/../lib' "./build/bin/$TOP/bin/Alby Hub"
    chmod +x "build/bin/$TOP/bin/Alby Hub"
    mkdir -p ./build/out
    tar -cjf "./build/out/$TOP.tar.bz2" -C ./build/bin .
    tags=(-tags desktop,wails,webkit2_41,wv2runtime.embed,production); main=.
fi
step record
r=/home/runner/result; mkdir -p "$r"
cp "build/out/$TOP.tar.bz2" frontend/yarn.lock "$r/"
git status --porcelain --untracked-files=no > "$r/source-changed.txt"
{ go version; echo "node $(node --version)"; echo "yarn $(yarn --version)"; gcc --version | head -n 1; patchelf --version; } > "$r/tools.txt"
# Ready-made libraries for this system in the Go modules that the program uses: module, version, its sum in go.sum, sha256, file
go list -deps "${tags[@]}" -f '{{with .Module}}{{if not .Main}}{{.Path}} {{.Version}} {{.Dir}}{{end}}{{end}}' "$main" | sort -u > "$r/modules.txt"
while read -r m v d; do
    { find "$d" -type f \( -name '*.a' -o -name '*.so' -o -name '*.so.*' -o -name '*.syso' \) | grep -E 'linux[_-]amd64|(x86_64|amd64)[^/]*linux' || true; } | sort | while IFS= read -r f; do
        printf '%s\t%s\t%s\t%s\t%s\n' "$m" "$v" "$(awk -v m="$m" -v v="$v" '$1 == m && $2 == v {print $3}' go.sum)" "$(sha256sum "$f" | cut -d' ' -f1)" "${f#"$d"/}"
    done
done < "$r/modules.txt" > "$r/libraries.tsv"
tar -C "$r" -cf - . >&3
step done
BUILD_SH
ws_ctr run --rm "${UF[@]}" --network none "$TOOL_IMAGE" bash -c 'mkdir -p /tmp/t/work/hub && cp -a src /tmp/t/work/hub/hub && cp -R in/b /tmp/t/b && tar -C /tmp/t -cf in.tar .' \
    || ws_no_verdict "the source could not be packed for the build"
ws_section "Build (${WORKFLOW} of ${TAG})"
BLOG="${WS_WORKDIR}/build.log"
CTR="ws-albyhub-build-${WS_RUN_ID}"; ws_track_container "$CTR"
ws_info "This takes a while. Full log: ${BLOG}"
run_build() {
    { ws_ctr run --name "$CTR" -i -e TOP="$TOP" -e TAG="$TAG" -e BTYPE="$BTYPE" -e WAILS="$WAILS" "$IMAGE" \
        bash -c 'tar -xf - && exec bash b/build.sh' < "${WS_WORKDIR}/in.tar" 2>&1 >&3 | tee "$BLOG" | grep --line-buffered '^WS-STEP '; } 3> "${WS_WORKDIR}/out.tar"
}
rc=0; bg run_build || rc=$?
if [[ "$rc" -ne 0 ]]; then
    tail -n 15 "$BLOG"
    # ftbfs only when a compiler names an error in Alby Hub's own code, and nothing else went wrong (#1036)
    sed -n '/^WS-STEP /h;//!H;${x;p}' "$BLOG" > out/last-step.log
    STEP="$(sed -nE '1s/^WS-STEP //p' out/last-step.log)"
    SRCERR='^ *((\./)?([A-Za-z0-9_-]+/)*[A-Za-z0-9_]+\.go:[0-9]+:[0-9]+: |src/[^ ]+\([0-9]+,[0-9]+\): error TS)'
    BAD='dial tcp|module lookup|no required module|missing go\.sum|cannot find module|is not in std|[Kk]illed|[Nn]o space left|ENOSPC|[Cc]annot allocate|out of memory|[Tt]oo many open files|[Pp]ermission denied|[Rr]esource temporarily unavailable|[Ii]nput/output error|[Rr]ead-only file|fatal error|undefined reference|collect2|ld returned|gcc|cgo|ENOTFOUND|EAI_AGAIN|ETIMEDOUT|ECONN|ESOCKET|network|TLS handshake|Cannot find module|TS2307'
    if [[ "$H" == "$WORKFLOW_SHA256" && ( "$STEP" == web || "$STEP" == program ) ]] && grep -qE "$SRCERR" out/last-step.log && ! grep -qE "$BAD" out/last-step.log; then
        l="$(grep -m1 -E "$SRCERR" out/last-step.log)"
        finish ftbfs "Alby Hub ${TAG} (${BTYPE}): the build failed with a compiler error in the source, in the step \"${STEP}\". First error: ${l}. Node ${NODE}: ${NODE_WHY}. See build.log." "build failed: ${l}"
    fi
    ws_no_verdict "build failed (exit ${rc}) in the step \"${STEP:-none}\"; see build.log"
fi
ws_ctr run --rm "${UF[@]}" --network none "$TOOL_IMAGE" tar -C built --no-same-owner -xf out.tar \
    || ws_no_verdict "the files of the build could not be unpacked"
BUILT="${WS_WORKDIR}/built/${PKG_NAME}"
[[ -f "$BUILT" && ! -L "$BUILT" && -s "$BUILT" ]] || ws_no_verdict "the build made no ${PKG_NAME}"
BUILT_HASH="$(ws_sha256 "$BUILT")"
ws_ok "Built: ${PKG_NAME} sha256 ${BUILT_HASH}"

# ---- build-lock.json: packages the build fetched (GitLab #1000, ABS B10). Never changes the verdict. ----
ws_section "Build record (ws-buildlock; verdict unaffected)"
LOCK_NOTE="yarn install left yarn.lock as it is in the tag."
if ! cmp -s built/yarn.lock src/frontend/yarn.lock; then
    LOCK_NOTE="yarn install changed yarn.lock. The build record is made from the changed one (built/yarn.lock)."
    cp built/yarn.lock src/frontend/yarn.lock
fi
BL_NOTE="build-lock: none (see build-lock.log)."
if bg to build-lock.log build-lock.log ws_ctr run --rm "${UF[@]}" "$TOOL_IMAGE" bash -c '
        curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" \
        && echo "$2  /w/ws-buildlock.sh" | sha256sum -c --quiet - \
        && bash /w/ws-buildlock.sh --out /w/bl-staging --src /w/src --app-id "$3" --version "$4" --platform linux --commit "$5"' \
        sh "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "$COMMIT" \
    && grep -q "\"commit\":\"${COMMIT}\"" bl-staging/build-lock.json 2>/dev/null; then
    mv -T bl-staging build-lock
    BL="${WS_WORKDIR}/build-lock/build-lock.json"
    BL_NOTE="build-lock/build-lock.json sha256 $(ws_sha256 "$BL"): $(grep -c '"ecosystem":' "$BL" || true) entries, npm packages only. The Go modules of both programs are in out/official-go.txt and out/built-go.txt."
    ws_ok "$BL_NOTE"
else
    ws_warn "No usable build-lock.json; see ${WS_WORKDIR}/build-lock.log (verdict unaffected)"
fi

# ---- Verdict: the whole archive, hashed outside of any container ----
VERDICT=not_reproducible
if [[ "$OFFICIAL_HASH" == "$BUILT_HASH" ]] && cmp -s "$OFFICIAL" "$BUILT"; then VERDICT=reproducible; fi

# ---- Evidence: what is inside ----
cat > ctx/compare.py << 'COMPARE'
# Reads both archives as data and prints the notes. Any error here means no verdict.
import datetime, difflib, hashlib, json, os, re, struct, subprocess, tarfile, tempfile
pkg, program, libfile = os.environ["PKG"], os.environ["PROGRAM"], os.environ["LIBFILE"]
sha = lambda b: hashlib.sha256(b).hexdigest()
raw = lambda p: open(p, "rb").read()
def save(name, lines):
    with open("out/" + name, "w") as f: f.writelines(l + "\n" for l in lines)
utc = lambda t: datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")

def read(path):
    rows, data = [], {}   # rows: name, mode, owner, size, date
    with tarfile.open(path) as t:
        for i in t:
            kind = "" if i.isdir() or i.isreg() else "type %r " % i.type
            name = i.name[2:] if i.name.startswith("./") else i.name
            rows.append((name + ("/" if i.isdir() else ""), "%s%o" % (kind, i.mode), "%d:%d(%s:%s)" % (i.uid, i.gid, i.uname, i.gname), i.size, i.mtime))
            if i.isreg(): data[name] = t.extractfile(i).read()
    return rows, data

off, blt = "official/" + pkg, "built/" + pkg
(orows, o), (brows, b) = read(off), read(blt)
print("Whole archive: official sha256 %s (%d bytes), ours %s (%d bytes)." % (sha(raw(off)), os.path.getsize(off), sha(raw(blt)), os.path.getsize(blt)))
for name, rows, data in (("official", orows, o), ("built", brows, b)):
    save(name + ".list", ["%s\t%s\t%s\t%s\t%s" % r for r in rows])
    save(name + "-files.sha256", ["%s  %s" % (sha(data[k]), k) for k in sorted(data)])
differ = sorted(["only official: " + k for k in o if k not in b] + ["only ours: " + k for k in b if k not in o] + ["differs: " + k for k in o if k in b and o[k] != b[k]])
save("files-differing.txt", differ)
print("Files inside: %d of %d differ%s." % (len(differ), len(o), "".join(", " + x for x in differ[:5])))

# Each property on its own, so that the notes name only what was compared
om, bm = {r[0]: r for r in orows}, {r[0]: r for r in brows}
both = [k for k in om if k in bm]
def prop(label, i):
    n = sum(om[k][i] != bm[k][i] for k in both)
    return "%s %s" % (label, "same" if n == 0 else "DIFFERENT for %d of %d" % (n, len(both)))
print("Entries of the archive (%d official, %d ours; out/official.list, out/built.list): names %s, order %s, %s, %s, %s." % (
    len(orows), len(brows), "same" if sorted(om) == sorted(bm) else "DIFFERENT", "same" if [r[0] for r in orows] == [r[0] for r in brows] else "DIFFERENT",
    prop("modes", 1), prop("owner", 2), prop("dates", 4)))
if prop("", 4) != " same":
    print("The dates are the time of packing, official from %s, ours from %s. They alone make two archives differ. The order of the entries comes from the disk of the computer that packs." % (utc(min(r[4] for r in orows)), utc(min(r[4] for r in brows))))

if libfile in o and libfile in b:
    print("%s: %s." % (libfile, "identical, sha256 " + sha(o[libfile]) if o[libfile] == b[libfile] else "DIFFERS, official %s, ours %s" % (sha(o[libfile]), sha(b[libfile]))))
else: print("%s: missing in one of the archives." % libfile)

def elf(d):
    # Sections (name -> size, bytes) and functions (name -> bytes) of a 64-bit program
    shoff, (size, n, names) = struct.unpack_from("<Q", d, 40)[0], struct.unpack_from("<HHH", d, 58)
    h = [struct.unpack_from("<IIQQQQIIQQ", d, shoff + size * i) for i in range(n)]
    text = lambda at: d[at:d.index(b"\0", at)].decode("utf-8", "replace")
    sec = {text(h[names][4] + s[0]): (s[5], b"" if s[1] == 8 else d[s[4]:s[4] + s[5]]) for s in h if s[1]}
    fun = {}
    for s in h:
        if s[1] != 2: continue   # the symbol table
        for at in range(s[4], s[4] + s[5], 24):
            nm, info, _, idx, addr, length = struct.unpack_from("<IBBHQQ", d, at)
            if info & 15 == 2 and length and 0 < idx < n:
                p = addr - h[idx][3] + h[idx][4]
                fun.setdefault(text(h[s[6]][4] + nm), []).append(sha(d[p:p + length]))
    return sec, fun

def embedded(d):
    # Go keeps the web files in the program as they are, with a table of 48 bytes per file: name, content, hash
    at, n = struct.unpack_from("<Q", d, 32)[0], struct.unpack_from("<H", d, 56)[0]
    load = [h for h in (struct.unpack_from("<IIQQQQ", d, at + 56 * i) for i in range(n)) if h[0] == 1]
    def text(at):   # the two strings of an entry, or None
        if at < 0 or at + 32 > len(d): return None
        r = []
        for p, l in (struct.unpack_from("<QQ", d, at), struct.unpack_from("<QQ", d, at + 16)):
            o = next((p - h[3] + h[2] for h in load if h[3] <= p and p + l <= h[3] + h[5]), None)
            if o is None and l: return None
            r.append(d[o:o + l] if l else b"")
        return r if re.fullmatch(rb"(frontend/)?(dist/[ -~]*)?", r[0]) and r[0] else None
    for m in re.finditer(rb"(?:frontend/)?dist/index\.html", d):
        for s in {m.start(), m.end() - 15}:
            v = next((s - h[2] + h[3] for h in load if h[2] <= s < h[2] + h[5]), 0)
            at = d.find(struct.pack("<QQ", v, m.end() - s)) if v else -1
            if at < 0: continue
            while text(at - 48): at -= 48
            files = {}
            while (e := text(at)):
                if not e[0].endswith(b"/"): files[e[0].decode().removeprefix("frontend/")] = e[1]
                at += 48
            return files
    return {}

tmp = tempfile.mkdtemp()
base = os.path.basename(program)
if program not in o or program not in b: print('Program "%s": missing in one of the archives.' % base)
else:
    x, y = o[program], b[program]
    info = []
    for side, d in (("official", x), ("built", y)):
        with open(tmp + "/p", "wb") as f: f.write(d)
        r = subprocess.run(("go", "version", "-m", "p"), cwd=tmp, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True).stdout.splitlines()
        save(side + "-go.txt", r); info.append(r)
    if x == y:
        print('Program "%s": identical, sha256 %s.' % (base, sha(x)))
    else:
        print('Program "%s": DIFFERS. Official %s (%d bytes), ours %s (%d bytes), %d bytes differ in the common length.' % (base, sha(x), len(x), sha(y), len(y), sum(p != q for p, q in zip(x, y))))
        (s, f), (t, g) = elf(x), elf(y)
        rows = ["%s\tofficial %s\tours %s" % (k, *(str(z[k][0]) + " bytes " + sha(z[k][1])[:16] if k in z else "missing" for z in (s, t))) for k in dict.fromkeys([*s, *t]) if s.get(k) != t.get(k)]
        save("sections-differing.txt", rows)
        print("Parts of the program: %d of %d differ (out/sections-differing.txt): %s." % (len(rows), len({*s, *t}), ", ".join(r.split("\t")[0] for r in rows)))
        if f and g:
            rows = [("only official: " if k not in g else "only ours: " if k not in f else "differs: ") + k for k in sorted({*f, *g}) if f.get(k) != g.get(k)]
            save("functions-differing.txt", rows)
            print("Functions: %d of %d differ (out/functions-differing.txt). A moved address also counts as a difference." % (len(rows), len({*f, *g})))
        else: print("Functions: not compared, because a program without a list of its functions has nothing to go by.")
        rows = list(difflib.unified_diff(*info, "official", "ours", lineterm=""))
        save("go-info.diff", rows)
        print("Go version, modules and build settings: %s." % ("not readable" if not all(info) else "different (out/go-info.diff)" if rows else "same"))
        cc = [sorted({v.decode() for v in z.get(".comment", (0, b""))[1].split(b"\0") if v}) for z in (s, t)]
        print("Compilers named in the program: %s." % ("same" if cc[0] == cc[1] else "official %s, ours %s" % tuple("; ".join(c) for c in cc)))

    web = [embedded(z) for z in (x, y)]
    if not web[1]: raise SystemExit("the web files in our program were not found")
    for side, w in zip(("official", "ours"), web):
        for k in w:
            if re.fullmatch(r"[\w./-]+", k) and ".." not in k:
                f = "out/web/%s/%s" % (side, k); os.makedirs(os.path.dirname(f), exist_ok=True)
                with open(f, "wb") as h: h.write(w[k])
    rows = [("only official: " if k not in web[1] else "only ours: " if k not in web[0] else "differs: ") + k for k in sorted({*web[0], *web[1]}) if web[0].get(k) != web[1].get(k)]
    save("web-differing.txt", rows)
    print("Web interface inside the program: %d files official, %d ours, %s" % (len(web[0]), len(web[1]), "all identical." if not rows else "%d differ (out/web-differing.txt, the files are in out/web): %s." % (len(rows), ", ".join(rows[:6]))))
if o == b and raw(off) != raw(blt): print("All files inside are identical. Only the packing of the archives differs.")

# Ready-made libraries (ABS C11): listed for information, they never change the verdict
libs = []
for l in open("built/libraries.tsv"):
    m, v, s, h, f = l.rstrip("\n").split("\t")
    use = "copied into the archive as " + libfile if h == sha(b.get(libfile, b"")) else "linked into the program" if f.endswith((".a", ".syso")) else "in the module, not in the archive"
    libs.append({"name": os.path.basename(f), "version": v, "source": "Go module %s, file %s" % (m, f), "module_sum": s, "sha256": h, "use": use})
    print("Ready-made library, not built by us: %s, %s %s, sha256 %s, %s." % (os.path.basename(f), m, v, h, use))
with open("out/ready-made-libraries.json", "w") as f: json.dump(libs, f, indent=1)
if not any("copied" in l["use"] for l in libs): raise SystemExit("the library in our archive is not in the list of ready-made libraries")
open("out/compared", "w").close()
COMPARE
ws_section "Comparing (archive = verdict; files inside = evidence)"
rc=0
bg to out/cmp-notes.txt compare.log ws_ctr run --rm "${UF[@]}" --network none "${CE[@]}" "$TOOL_IMAGE" python3 /w/ctx/compare.py || rc=$?
[[ "$rc" -eq 0 && -e out/compared ]] || ws_no_verdict "comparison (exit ${rc}): $(tail -n 1 compare.log)"
cat out/cmp-notes.txt
ws_diff_preview "${WS_WORKDIR}/out/files-differing.txt"
ws_info "All lists: ${WS_WORKDIR}/out/. To compare two of our own builds: diff out/built-files.sha256 of both runs."

NODE_NOTE="Node ${NODE} built the web interface: ${NODE_WHY}."
NOTES="Alby Hub ${TAG}, Linux ${BTYPE} file, built from ${COMMIT} (${TAG_TYPE} tag) on ${BASE}. The verdict is the whole-file sha256 of ${PKG_NAME} (ABS C12).
$(cat out/cmp-notes.txt)
${NODE_NOTE}
$(cat out/official-notes.txt)
${REL_NOTE}
${PKG_NOTE}
Alby's run took Go's build cache from an earlier run; ours starts empty.
${LOCK_NOTE}
${BL_NOTE}
The other files of this release and the Docker image were not tested in this run."
finish "$VERDICT" "$NOTES" "$(grep -E '^(Files inside|Entries|Program|Web interface)' out/cmp-notes.txt)"
