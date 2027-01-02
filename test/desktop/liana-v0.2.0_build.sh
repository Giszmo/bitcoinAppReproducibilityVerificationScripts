#!/usr/bin/env bash
# ==============================================================================
# liana-v0.2.0_build.sh - Liana Desktop Wallet Reproducible Build Verification
# ==============================================================================
# Version:          v0.2.0
# Organization:     WalletScrutiny.com
# Last modified by: Daniel Andrei R. Garcia
# Last modified on: 2027-01-02
# Project:          https://github.com/wizardsardine/liana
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
# Six files of a release, one per run: Linux .tar.gz and .deb, Windows .exe (not codesigned), and for macOS the two .tar.gz
# files and the .dmg that is not codesigned. The codesigned .exe and .dmg are not covered.
# Steps: 1. get the official file; 2. clone the tag in a container; 3. check the PGP signature on the list of checksums and
# that it lists this file; 4. check that the release recipe of the tag (contrib/release/release.sh) is the one this script
# repeats; 5. build: the Linux programs with the project's Guix script, all others with its Nix flake; 6. pack with the
# commands and the pinned tools of the recipe; 7. write build-lock/build-lock.json (GitLab #1000); 8. compare the whole
# files (the verdict), then the packing, the files and the programs inside (evidence).
# The macOS files need Apple's Xcode 12.2 archive as a local file (--xcode). Without it there is no verdict for them.
# It is only read: nothing of it gets into the results, and its unpacked copy goes away with the build container.
# For 16.0 and later, as long as the recipe stays the same. Nothing is taken from the official file into our build.
# Design notes and changelog: ws-notes/script-notes/desktop/liana/changelog.md (not in this file)
# ==============================================================================
set -euo pipefail
umask 022

SCRIPT_VERSION="v0.2.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1 || true)"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "Script: liana-v0.2.0_build.sh ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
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

APP_ID="liana"
REPO_URL="https://github.com/wizardsardine/liana"
GIT_IMAGE="docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf"
# golang:1.27.5-trixie, for the checks and the comparison (gpg, git, tar, python3). Never for the build.
TOOL_IMAGE="docker.io/library/golang@sha256:9e90ede802d84ae4c908cea5ebd9751386bd5c925d94e51c45b38844341e4e50"
GUIX_BASE="docker.io/library/alpine@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f"   # 3.22
NIX_IMAGE="docker.io/nixos/nix@sha256:a09d508c2e46d3a4c7205ff3fa0d506d626a5a966c31e879df7efe737e22f003"      # 2.24.10
GUIX_VERSION="1.4.0" GUIX_SHA256="236ca7c9c5958b1f396c2924fcc5bc9d6fdebcb1b4cf3c7c6d46d4bf660ed9c9"
# Edouard Paris, named in doc/TRY.md of the source as the signer of the releases
KEY="5B63F3B97699C7EEF3B040B19B7F629A53E77B83"
# Apple's archive, from the project's instructions, and what nixpkgs expects of the unpacked app
XCODE_SHA256="28d352f8c14a43d9b8a082ac6338dc173cb153f964c6e8fb6ba389e5be528bd0"
XCODE_NAR="sha256-G8jku/9WB8Q1zgKWGbSv06bSWE385sPlc7xnfonjIJ4="
# ws-buildlock 0.5.3 (GitLab #1000), pinned like the library
BUILDLOCK_REV="7bbfddeced309af0ceef550c7b7254df2ad19bec"
BUILDLOCK_SHA256="8e5e50a4aea6d1b2db3399528151b92cb5573c9abdbe41fcd079dfb9759cedfd"
# The files of the recipe as they are in 16.0
KNOWN="16.0"
KNOWN_RELEASE="3af782f62bdf7ccffec0acd804e6492969ffce11dce383f38197664d56f22135  contrib/release/release.sh"
KNOWN_GUIX="2037dff5596798f27073b717c666b67db48e64dfb13c64c0c612eca2ee2be16d  contrib/reproducible/guix/guix-build.sh
bbddc0204ffe9f85111d07a2014c38dbd99192bf77e643a60b83596f692a39e2  contrib/reproducible/guix/build.sh"
KNOWN_NIX="71e534edcd7b1c1a92fd66ea036a820ac0b66d5a3636cf96eb4893dfe28537ac  nix/liana.nix"
KNOWN_DMG="d10b972ed229f0bd9dfcc207d8d840b10485b46a88371e64a64a8fc7982ce90b  contrib/release/macos/create-dmg.sh"

VERSION="" ARCH="" BTYPE="" OFFICIAL_BINARY="" XCODE=""
OFFICIAL_HASH="" COMMIT="N/A" SIGNER="N/A"

usage() {
    cat << USAGE
Liana Reproducible Build Verification Script (${SCRIPT_VERSION})

Usage: $(basename "$0") --version <version> [--type <type>] [--arch <arch>] [--binary <file|dir>] [--xcode <file>]
  --version <version>    Liana version, 16.0 or later
  --type <type>          tarball (default), deb, exe (Windows) or dmg (macOS, not codesigned). One file per run.
  --arch <arch>          tarball: x86_64-linux-gnu (default), x86_64-apple-darwin or aarch64-apple-darwin
                         deb:     x86_64-linux-gnu
                         exe:     x86_64-linux-gnu (default) or x86_64-pc-windows-gnu, both mean the same file
                         dmg:     universal2-apple-darwin (default)
  --binary <file|dir>    Local official file (or a dir holding it); --apk is an alias.
  --xcode <file>         macOS files only: your own copy of Apple's Xcode_12.2.xip. It is never uploaded or kept.
  --keep-container       Keep the containers (not for macOS files, because Apple's files are in there).
Needs Docker or Podman with privileged containers, internet and about 30 GB of free disk; for macOS files plan 120 GB.
Exit 0 reproducible | 1 differs, ftbfs or no verdict | 2 invalid params. Writes COMPARISON_RESULTS.yaml next to
this script, only for a real verdict. Organization: WalletScrutiny.com
USAGE
}

# Writes the YAML and the results block, then exits by the verdict.
finish() {  # verdict notes diff-text
    ws_write_yaml "$1" "$2" "$OFFICIAL_HASH"
    ws_results_block "$APP_ID" "$SIGNER" "$VERSION" N/A "$1" "$OFFICIAL_HASH" "$COMMIT" "$3"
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
        --xcode)   ws_require_value "$1" "${2:-}"; XCODE="$2"; shift 2 ;;
        --keep-container) WS_KEEP=1; shift ;;
        *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
    esac
done

ws_refuse_root
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] || ws_invalid "Missing or invalid --version: '${VERSION}' (e.g. 16.0)"
[[ "$(printf '%s\n' "$KNOWN" "$VERSION" | sort -V | head -n 1)" == "$KNOWN" ]] || ws_invalid "this script is for Liana ${KNOWN} and later, not for ${VERSION}"
TAG="v${VERSION}"
# PLATFORM goes into the build record. TARGET is the part of the Nix flake to build, empty for Linux.
case "${BTYPE:=tarball}:${ARCH}" in
    tarball:|tarball:x86_64-linux-gnu) ARCH=x86_64-linux-gnu PLATFORM=linux TARGET="" PKG_NAME="liana-${VERSION}-${ARCH}.tar.gz" ;;
    tarball:x86_64-apple-darwin|tarball:aarch64-apple-darwin) PLATFORM=macos TARGET="$ARCH" PKG_NAME="liana-${VERSION}-${ARCH}.tar.gz" ;;
    deb:|deb:x86_64-linux-gnu) ARCH=x86_64-linux-gnu PLATFORM=linux TARGET="" PKG_NAME="liana-${VERSION}-1_amd64.deb" ;;
    exe:|exe:x86_64-linux-gnu|exe:x86_64-pc-windows-gnu) ARCH="${ARCH:-x86_64-linux-gnu}" PLATFORM=windows TARGET=x86_64-pc-windows-gnu PKG_NAME="liana-${VERSION}-noncodesigned.exe" ;;
    dmg:|dmg:universal2-apple-darwin) ARCH=universal2-apple-darwin PLATFORM=macos TARGET="$ARCH" PKG_NAME="liana-${VERSION}-macos-noncodesigned.dmg" ;;
    *) ws_invalid "Unsupported --type and --arch: '${BTYPE}' with '${ARCH:-none}' (see --help)" ;;
esac
if [[ -n "$OFFICIAL_BINARY" ]]; then
    [[ -e "$OFFICIAL_BINARY" ]] || ws_invalid "--binary not found: $OFFICIAL_BINARY"
    OFFICIAL_BINARY="$(realpath "$OFFICIAL_BINARY")"
    [[ ! -d "$OFFICIAL_BINARY" ]] || OFFICIAL_BINARY="${OFFICIAL_BINARY}/${PKG_NAME}"
    [[ -f "$OFFICIAL_BINARY" ]] || ws_invalid "--binary: no such file: ${OFFICIAL_BINARY}"
    case "$(basename "$OFFICIAL_BINARY")" in
        *.deb) l=deb ;; *.exe) l=exe ;; *.dmg) l=dmg ;; *.tar.gz|*.tgz) l=tarball ;; *) l="" ;;
    esac
    [[ "$l" == "$BTYPE" || ( -z "$l" && "$BTYPE" == tarball ) ]] || ws_invalid "--binary $(basename "$OFFICIAL_BINARY") does not fit --type ${BTYPE}; name the right --type"
fi
[[ -z "$XCODE" || -f "$XCODE" ]] || ws_invalid "--xcode: no such file: $XCODE"

ws_install_traps
ws_results_init
# Before anything is fetched: without Apple's archive there is nothing to do for a macOS file
if [[ "$PLATFORM" == macos ]]; then
    [[ "$WS_KEEP" != 1 ]] || ws_warn "--keep-container is not used: the build container holds Apple's files, so it is always removed"
    WS_KEEP=0
    [[ -n "$XCODE" ]] || ws_no_verdict "the macOS files need Apple's Xcode_12.2.xip, given with --xcode <file>. Nothing was built."
    XCODE="$(realpath "$XCODE")"
    ws_info "Checking the sha256 of ${XCODE}..."
    l="$(ws_sha256 "$XCODE")"
    [[ "$l" == "$XCODE_SHA256" ]] || ws_no_verdict "--xcode has sha256 ${l}, not ${XCODE_SHA256}: this is not the Xcode_12.2.xip that Liana's instructions name"
    ws_ok "Xcode_12.2.xip has the sha256 from Liana's instructions"
elif [[ -n "$XCODE" ]]; then ws_info "--xcode is not needed for this file and is not used"; XCODE=""; fi
ws_engine

echo "${WS_C_Y}DISCLAIMER:
Please examine this script yourself prior to running it.
This script is provided as-is without warranty and may contain bugs or
security vulnerabilities. Running this script will execute privileged containers,
download source code, and perform builds that may consume
significant system resources (CPU, memory, disk space).
Use at your own risk and ensure you understand what the script does before
execution.${WS_C_0}"
sleep 3

ws_workspace "$APP_ID" "$VERSION" "${BTYPE}-${ARCH}"
cd "$WS_WORKDIR"
ws_section "Liana ${TAG} (${PKG_NAME})"

# ---- Official file ----
mkdir -p official built ctx in/b sig out
OFFICIAL="${WS_WORKDIR}/official/${PKG_NAME}"
DL="${REPO_URL}/releases/download/${TAG}"
if [[ -n "$OFFICIAL_BINARY" ]]; then
    ws_info "Using provided official file: ${OFFICIAL_BINARY}"
    cp -- "$OFFICIAL_BINARY" "$OFFICIAL"
else
    ws_info "Downloading official: ${DL}/${PKG_NAME}"
    ws_fetch "${DL}/${PKG_NAME}" "$OFFICIAL"
fi
OFFICIAL_HASH="$(ws_sha256 "$OFFICIAL")"
ws_ok "Official: ${PKG_NAME} sha256 ${OFFICIAL_HASH}"

# ---- Source: one clone in a container ----
ws_info "Cloning ${REPO_URL} at ${TAG}..."
ws_git_checkout "$GIT_IMAGE" "$REPO_URL" "$TAG" "${WS_WORKDIR}/src"
COMMIT="$WS_COMMIT" TAG_TYPE="$WS_TAG_TYPE"
[[ "$TAG_TYPE" != not-a-tag ]] || ws_invalid "${TAG} is not a tag in ${REPO_URL}"

# ---- The recipe. This script repeats the packing commands of release.sh, so they must still be the same. ----
RECIPE="contrib/release/release.sh"
{ cat << 'LINES'
exec nix develop "$PWD#release" --command "$0" "$@"
export SOURCE_DATE_EPOCH="$(git -c log.showsignature=false log --format=%at -1)"
export TZ=UTC
export TAR_OPTIONS="--owner=0 --group=0 --numeric-owner --sort=name"
LINES
case "$PLATFORM" in
linux) cat << 'LINES'
OUT_DIR="$BUILD_DIR" ./contrib/reproducible/guix/guix-build.sh
cp "$BUILD_DIR/x86_64-unknown-linux-gnu/release/lianad" "$BUILD_DIR/x86_64-unknown-linux-gnu/release/liana-cli" "$BUILD_DIR/x86_64-unknown-linux-gnu/release/liana-gui" ../README.md "$LINUX_DIR_NAME"
tar --mtime="@${SOURCE_DATE_EPOCH}" -czf "$LINUX_ARCHIVE" "$LINUX_DIR_NAME"
unzip ../contrib/release/debian/package.zip
sed -i "s/VERSION_PLACEHOLDER/$VERSION/g" ./package/DEBIAN/control
cp "$BUILD_DIR/x86_64-unknown-linux-gnu/release/lianad" "$BUILD_DIR/x86_64-unknown-linux-gnu/release/liana-cli" "$BUILD_DIR/x86_64-unknown-linux-gnu/release/liana-gui" ./package/usr/bin/
DIRNAME="$LIANA_PREFIX-1_amd64"
dpkg-deb -Zxz --build --root-owner-group "$DIRNAME"
LINES
;;
windows) cat << 'LINES'
nix build .#liana.release
cp "$NIX_BUILD_DIR/x86_64-pc-windows-gnu/liana-gui.exe" "$RELEASE_DIR/$LIANA_PREFIX-noncodesigned.exe"
LINES
;;
macos) cat << 'LINES'
nix build .#liana.release
cp "$NIX_BUILD_DIR/x86_64-apple-darwin/lianad" "$NIX_BUILD_DIR/x86_64-apple-darwin/liana-cli" "$NIX_BUILD_DIR/x86_64-apple-darwin/liana-gui" ../README.md "$LIANA_PREFIX-x86_64-apple-darwin"
tar --mtime="@${SOURCE_DATE_EPOCH}" -czf "$LIANA_PREFIX-x86_64-apple-darwin.tar.gz" "$LIANA_PREFIX-x86_64-apple-darwin"
cp "$NIX_BUILD_DIR/aarch64-apple-darwin/lianad" "$NIX_BUILD_DIR/aarch64-apple-darwin/liana-cli" "$NIX_BUILD_DIR/aarch64-apple-darwin/liana-gui" ../README.md "$LIANA_PREFIX-aarch64-apple-darwin"
tar --mtime="@${SOURCE_DATE_EPOCH}" -czf "$LIANA_PREFIX-aarch64-apple-darwin.tar.gz" "$LIANA_PREFIX-aarch64-apple-darwin"
unzip ../contrib/release/macos/Liana.app.zip
sed -i "s/VERSION_PLACEHOLDER/$VERSION/g" ./Liana.app/Contents/Info.plist
cp "$NIX_BUILD_DIR/universal2-apple-darwin/liana-gui" ./Liana.app/Contents/MacOS/Liana
../contrib/release/macos/create-dmg.sh Liana.app "$LIANA_PREFIX-macos-noncodesigned.dmg" "Liana $VERSION"
LINES
;;
esac; } > ctx/recipe.txt
[[ -f "src/$RECIPE" ]] || ws_no_verdict "${TAG} has no ${RECIPE}: the release recipe changed, this script needs an update"
# Only the part for Liana itself counts; the second part is for Liana Business.
sed '/^    # Build liana-business /,$d' "src/$RECIPE" > ctx/release-liana.sh
while IFS= read -r l; do
    grep -qF -- "$l" ctx/release-liana.sh || ws_no_verdict "${RECIPE} of ${TAG} no longer has \"${l}\": the release recipe changed, this script needs an update"
done < ctx/recipe.txt
REL_NOTE="Recipe: the commands of ${RECIPE} (sha256 $(ws_sha256 "src/$RECIPE"))."
case "$PLATFORM" in linux) l="$KNOWN_RELEASE
$KNOWN_GUIX" ;; windows) l="$KNOWN_RELEASE
$KNOWN_NIX" ;; *) l="$KNOWN_RELEASE
$KNOWN_NIX
$KNOWN_DMG" ;; esac
RECIPE_SAME=1
while read -r h f; do
    [[ -f "src/$f" ]] || ws_no_verdict "${TAG} has no ${f}: the release recipe changed, this script needs an update"
    [[ "$(ws_sha256 "src/$f")" == "$h" ]] || { RECIPE_SAME=0; REL_NOTE="$REL_NOTE
WARNING: ${f} is not the one of ${KNOWN}. The commands this script repeats are still in the recipe, but there may be new ones."; }
done <<< "$l"

# ---- Signature, before the long steps ----
# Fetched once, for this platform. With --platform on every run, podman would ask the registry again each time.
get_image() { local i; for i in 1 2 3; do ws_ctr image inspect "$1" &> /dev/null && return 0; ws_ctr pull -q --platform linux/amd64 "$1" > /dev/null && return 0; [[ "$i" == 3 ]] || sleep 20; done; return 1; }
bg get_image "$TOOL_IMAGE" || ws_no_verdict "the image with the tools for the checks could not be fetched"
# shellcheck disable=SC2207
UF=($(ws_user_flags) -e HOME=/tmp -v "$WS_WORKDIR":/w -w /w)
ws_fetch "${DL}/liana-${VERSION}-shasums.txt" "${WS_WORKDIR}/sig/shasums.txt"
ws_fetch "${DL}/liana-${VERSION}-shasums.txt.asc" "${WS_WORKDIR}/sig/shasums.txt.asc"
# Trust comes from the fingerprint in this script, so it does not matter who sends the key.
bg to sig/key.log sig/key.log ws_ctr run --rm "${UF[@]}" "$TOOL_IMAGE" bash -c 'for u in "https://keys.openpgp.org/vks/v1/by-fingerprint/$1" "https://edouard.paris/keys/$1.asc"; do
    curl -fsSL --retry 2 --max-time 60 -o sig/key.asc "$u" && grep -q "BEGIN PGP PUBLIC KEY" sig/key.asc && exit 0; done; exit 1' sh "$KEY" \
    || ws_no_verdict "the PGP key ${KEY} could not be fetched from keys.openpgp.org or edouard.paris: $(tail -n 1 sig/key.log)"
cat > ctx/official.sh << 'OFFICIAL_SH'
#!/bin/bash
# Exit 20-29: no verdict, the reason is the last line.
set -uo pipefail
export GNUPGHOME; GNUPGHOME="$(mktemp -d)"
gpg --batch --import sig/key.asc > sig/import.log 2>&1
rc=0; gpg --batch --status-fd 3 --verify sig/shasums.txt.asc sig/shasums.txt 3> sig/status.txt 2> sig/verify.log || rc=$?
count() { awk -v w="$1" '$1 == "[GNUPG:]" && $2 == w {n++} END {print n + 0}' sig/status.txt; }
all="$(count NEWSIG)" good="$(count GOODSIG)" old="$(count EXPKEYSIG)"
[[ "$all" -ge 1 ]] || { echo "gpg found no signature in shasums.txt.asc, or it did not run (exit ${rc}): $(tail -n 1 sig/verify.log)"; exit 20; }
[[ "$rc" -eq 0 && "$((good + old))" == "$all" && "$(count VALIDSIG)" == "$all" ]] || { echo "shasums.txt.asc: ${good} of ${all} signatures are good (sig/verify.log)"; exit 22; }
signers="$(awk '$2 == "VALIDSIG" {print $NF}' sig/status.txt | sort -u | paste -sd' ')"
[[ "$signers" == "$KEY" ]] || { echo "shasums.txt.asc is signed by ${signers}, not by the known key of Liana's releases"; exit 23; }
if [[ "$old" -gt 0 ]]; then
    # A key that ran out later does not harm a signature made before
    made="$(awk '$2 == "VALIDSIG" {print $5}' sig/status.txt | sort -n | tail -n 1)" end="$(awk '$2 == "KEYEXPIRED" {print $3}' sig/status.txt | sort -n | head -n 1)"
    [[ "$made" =~ ^[0-9]+$ && "$end" =~ ^[0-9]+$ && "$made" -lt "$end" ]] || { echo "shasums.txt.asc was signed when the key had already run out"; exit 27; }
fi
pub="$(awk -v n="$PKG" '{g = $2; gsub(/^\*|\r$/, "", g)} g == n {print $1}' sig/shasums.txt)"
[[ "$pub" =~ ^[0-9a-f]{64}$ ]] || { echo "the signed list has no line, or more than one, for ${PKG}"; exit 24; }
[[ "$pub" == "$OFFICIAL_HASH" ]] || { echo "${PKG} is ${OFFICIAL_HASH}, but the signed list says ${pub}"; exit 25; }
echo "PGP: the list of checksums has a good signature by ${signers}. The official file has the sha256 that this list gives."
[[ "$old" -eq 0 ]] || echo "PGP: this key ran out on $(date -u -d "@$end" +%F), after the signature was made."
# The signatures of the tag and the commit: only reported
for w in tag commit; do
    if [[ "$w" == tag ]]; then t="$(git -C src verify-tag --raw "$TAG" 2>&1)"; else t="$(git -C src verify-commit --raw "$COMMIT" 2>&1)"; fi
    k="$(awk '$2 == "VALIDSIG" {print $NF}' <<< "$t")"; e="$(awk '$2 == "ERRSIG" {print $3}' <<< "$t")"
    if [[ "$k" == "$KEY" ]] && grep -qE '^\[GNUPG:\] (GOODSIG|EXPKEYSIG) ' <<< "$t"; then echo "PGP: the ${w} has a good signature by the same key."
    elif [[ -n "$e" ]]; then echo "PGP: the ${w} is signed by key ${e}, which this script does not know, so this was not checked."
    else echo "PGP: the ${w} has no good signature by this key."; fi
done
[[ "$(git -C src rev-parse "refs/tags/$TAG^{commit}")" == "$COMMIT" ]] || { echo "the tag ${TAG} is not the checked out commit ${COMMIT}"; exit 26; }
touch out/signed
OFFICIAL_SH
rc=0
CE=(-e PKG="$PKG_NAME" -e TAG="$TAG" -e KEY="$KEY" -e OFFICIAL_HASH="$OFFICIAL_HASH" -e COMMIT="$COMMIT" -e PLATFORM="$PLATFORM")
bg to out/official-notes.txt - ws_ctr run --rm "${UF[@]}" --network none "${CE[@]}" "$TOOL_IMAGE" bash /w/ctx/official.sh || rc=$?
[[ "$rc" -eq 0 && -e out/signed ]] || { l="$(tail -n 1 out/official-notes.txt)"; ws_no_verdict "official file check (exit ${rc}): ${l:-it did not run, see above}"; }
while IFS= read -r l; do ws_ok "$l"; done < out/official-notes.txt
SIGNER="$KEY"

# ---- Build. Both containers are privileged, because Guix and Nix build in sandboxes of their own. ----
cat > in/b/guix.sh << 'GUIX_SH'
#!/bin/bash
# The Linux programs, with the project's own script. fd 3 is the result, everything else is the log.
set -euo pipefail
exec 3>&1 1>&2
step() { echo "WS-STEP $*"; }
step guix-setup
export GUIX_LOCPATH=/root/.guix-profile/lib/locale LC_ALL=en_US.UTF-8
f="guix-binary-$GUIX_VERSION.x86_64-linux.tar.xz"
cd /tmp
for i in 1 2 3; do wget -q -O "$f" "https://ftpmirror.gnu.org/gnu/guix/$f" && break; [[ "$i" == 3 ]] || sleep 20; done
echo "$GUIX_SHA256  $f" | sha256sum -c
tar xJf "$f" && mv var/guix /var/ && mv gnu / && rm -f "$f"
mkdir -p ~root/.config/guix
ln -sf /var/guix/profiles/per-user/root/current-guix ~root/.config/guix/current
export PATH="/root/.config/guix/current/bin:$PATH"
groupadd --system guixbuild
for i in $(seq -w 1 32); do useradd -g guixbuild -G guixbuild -d /var/empty -s "$(which nologin)" -c "Guix build user $i" --system "guixbuilder$i"; done
for k in bordeaux.guix.gnu.org ci.guix.gnu.org; do guix archive --authorize < ~root/.config/guix/current/share/guix/$k.pub; done
subs="https://ci.guix.gnu.org https://bordeaux.guix.gnu.org"
curl -fsS -o /dev/null --max-time 15 https://ci.guix.gnu.org/ || { echo "ci.guix.gnu.org does not answer, using bordeaux.guix.gnu.org only"; subs="https://bordeaux.guix.gnu.org"; }
guix-daemon --build-users-group=guixbuild --substitute-urls="$subs" 3>&- &
for i in $(seq 60); do [[ ! -S /var/guix/daemon-socket/socket ]] || break; sleep 1; done
step guix-build
cd /liana
BUILD_ROOT=/tmp/liana-guix-build OUT_DIR=/tmp/liana-guix-out JOBS="$(nproc)" ./contrib/reproducible/guix/guix-build.sh
step record
r=/result; mkdir -p "$r/programs" "$r/cargo-home"
for b in lianad liana-cli liana-gui; do cp -p "/tmp/liana-guix-out/x86_64-unknown-linux-gnu/release/$b" "$r/programs/"; done
# What "cargo vendor" fetched: the crates, and the commits of the git sources
cd /root/.cargo
cp -R --parents registry/cache "$r/cargo-home/"
find git/checkouts -mindepth 4 -maxdepth 4 -path '*/.git/HEAD' -exec cp --parents {} "$r/cargo-home/" \;
{ cargo --version; guix --version | head -n 1; } > "$r/tools.txt"
tar -C "$r" -cf - . >&3
step done
GUIX_SH
cat > in/b/nix.sh << 'NIX_SH'
#!/bin/bash
# The Windows and macOS programs from the project's Nix flake, and the packing for all. fd 3 is the result.
set -euo pipefail
exec 3>&1 1>&2
step() { echo "WS-STEP $*"; }
r=/result; mkdir -p "$r/cargo-home/registry/cache/index.crates.io-nix"
step start
nix --version
cd /liana
if [[ -e /xcode.xip ]]; then
    step xcode-unpack
    mkdir /x; cd /x
    # The steps that nixpkgs gives for this archive, with its own tools
    nix shell --inputs-from /liana nixpkgs#xar nixpkgs#pbzx nixpkgs#cpio --command bash -euo pipefail -c 'xar -xf /xcode.xip; pbzx -n Content | cpio -i'
    rm -f Content Metadata
    step xcode-check
    p="$(nix-store --add-fixed --recursive sha256 Xcode.app)"
    cd /liana; rm -rf /x
    nix path-info --json "$p" | grep -qF "\"narHash\":\"$XCODE_NAR\"" || { echo "the unpacked Xcode.app is not the one that nixpkgs expects"; exit 1; }
    echo "the unpacked Xcode.app is the one that nixpkgs expects ($XCODE_NAR)"
fi
if [[ -n "$TARGET" ]]; then
    step nix-build
    nix build -L ".#liana.$TARGET" --out-link /nix-out
    # What Nix fetched for cargo: every crate as it was downloaded, and the commits of the git sources
    step record
    for p in /nix/store/*-cargo-src-*; do
        [[ ! -f "$p" || "$p" == *.drv ]] || cp "$p" "$r/cargo-home/registry/cache/index.crates.io-nix/${p#*-cargo-src-}.crate"
    done
    for p in /nix/store/*-cargo-git-*; do
        [[ -d "$p" && "$p" =~ -([A-Za-z0-9_.]+)-([0-9a-f]{40})$ ]] || continue
        d="$r/cargo-home/git/checkouts/${BASH_REMATCH[1]}-nix/${BASH_REMATCH[2]:0:7}/.git"
        mkdir -p "$d"; echo "${BASH_REMATCH[2]}" > "$d/HEAD"
    done
fi
step pack
if [[ "$PKG" == *.exe ]]; then cp "/nix-out/$TARGET/liana-gui.exe" "$r/$PKG"
else nix develop "$PWD#release" --command bash /b/pack.sh; fi
{ nix --version; cat /tools.txt 2>/dev/null || true; } > "$r/tools.txt"
tar -C "$r" -cf - . >&3
step done
NIX_SH
cat > in/b/pack.sh << 'PACK_SH'
#!/bin/bash
# The packing commands of contrib/release/release.sh, inside the release shell of the flake
set -euxo pipefail
umask 022
export SOURCE_DATE_EPOCH; SOURCE_DATE_EPOCH="$(git -c log.showsignature=false log --format=%at -1)"
export TZ=UTC TAR_OPTIONS="--owner=0 --group=0 --numeric-owner --sort=name"
mkdir -p release_build; cd release_build
P="liana-$VERSION"
case "$PKG" in
    *.tar.gz)
        D="${PKG%.tar.gz}" B="/nix-out/$TARGET"
        [[ -n "$TARGET" ]] || B=/programs
        mkdir "$D"
        cp "$B/lianad" "$B/liana-cli" "$B/liana-gui" ../README.md "$D"
        tar --mtime="@${SOURCE_DATE_EPOCH}" -czf "$PKG" "$D" ;;
    *.deb)
        unzip ../contrib/release/debian/package.zip
        sed -i "s/VERSION_PLACEHOLDER/$VERSION/g" ./package/DEBIAN/control
        cp /programs/lianad /programs/liana-cli /programs/liana-gui ./package/usr/bin/
        mv ./package "$P-1_amd64"
        dpkg-deb -Zxz --build --root-owner-group "$P-1_amd64" ;;
    *.dmg)
        unzip ../contrib/release/macos/Liana.app.zip
        sed -i "s/VERSION_PLACEHOLDER/$VERSION/g" ./Liana.app/Contents/Info.plist
        cp "/nix-out/$TARGET/liana-gui" ./Liana.app/Contents/MacOS/Liana
        ../contrib/release/macos/create-dmg.sh Liana.app "$PKG" "Liana $VERSION" ;;
esac
cp "$PKG" /result/
{ tar --version | head -n 1; gzip --version | head -n 1; dpkg-deb --version | head -n 1; xorriso --version 2>/dev/null | grep -m 1 '^xorriso version' || true; } > /tools.txt
PACK_SH
pack_in() { # OUT EXTRA-COMMAND
    ws_ctr run --rm "${UF[@]}" --network none "$TOOL_IMAGE" bash -euc "mkdir /tmp/t; cp -a src /tmp/t/liana; cp -R in/b /tmp/t/b; $2; tar -C /tmp/t --owner=0 --group=0 -cf $1 \$(ls /tmp/t)" \
        || ws_no_verdict "the source could not be packed for the build"
}
# Liana's source goes in and the result comes out as a tar. No folder of this computer is in the container.
run_build() { # NAME IMAGE FIRST-COMMAND PODMAN-ARGUMENTS...
    local n="$1" i="$2" c="$3"; shift 3
    { ws_ctr run --name "ws-liana-${n}-${WS_RUN_ID}" -i --privileged "$@" "$i" sh -c "$c" < "${WS_WORKDIR}/in-${n}.tar" 2>&1 >&3 \
        | tee "${WS_WORKDIR}/${n}.log" | grep --line-buffered '^WS-STEP '; } 3> "${WS_WORKDIR}/out-${n}.tar"
}
# The first compiler error in Liana's own files, if cargo also says that a part of Liana could not be compiled (#1036)
source_error() {
    sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g; s/^[A-Za-z0-9._+-]+> //; s/\r$//' "$1" | awk '
        /^error(\[E[0-9]+\])?: / {
            if ($0 ~ /^error: could not compile `liana/) end = 1
            e = ($0 ~ /E0463|E0786|could not compile|linking with/) ? "" : $0; next }
        e != "" && $1 == "-->" { if (first == "" && $2 ~ /^liana[a-z0-9-]*\/([A-Za-z0-9_-]+\/)*[A-Za-z0-9_]+\.rs:[0-9]+:[0-9]+$/) first = e " (" $2 ")"; e = "" }
        /^[^ ]/ { e = "" }
        END { if (end && first != "") print first }'
}
BAD='[Kk]illed|signal: |[Nn]o space left|out of memory|[Cc]annot allocate|[Tt]oo many open files|[Pp]ermission denied|[Rr]esource temporarily unavailable|[Ii]nput/output error|[Rr]ead-only file|internal compiler error|hash mismatch|unable to download|Could not resolve|timed out'
build_step() { # NAME FIRST-COMMAND COMPILE-STEP IMAGE ARGUMENTS...
    local n="$1" c="$2" s="$3" i="$4" rc=0 e step; shift 4
    bg get_image "$i" || ws_no_verdict "the image for the ${n} build could not be fetched"
    ws_track_container "ws-liana-${n}-${WS_RUN_ID}"
    ws_info "This takes a while. Full log: ${WS_WORKDIR}/${n}.log"
    bg run_build "$n" "$i" "$c" "$@" || rc=$?
    # Gone at once, not only at the end: it is large, and for macOS it holds Apple's files
    [[ "$WS_KEEP" == 1 ]] || ws_ctr rm -f "ws-liana-${n}-${WS_RUN_ID}" > /dev/null 2>&1 || ws_warn "the ${n} container could not be removed yet"
    if [[ "$rc" -ne 0 ]]; then
        tail -n 15 "${n}.log"
        step="$(sed -nE 's/^WS-STEP //p' "${n}.log" | tail -n 1)"
        sed '1,/^WS-STEP '"$s"'$/d' "${n}.log" > out/last-step.log
        e="$(source_error out/last-step.log)"
        if [[ "$RECIPE_SAME" == 1 && "$step" == "$s" && -n "$e" ]] && ! grep -qE "$BAD" out/last-step.log; then
            finish ftbfs "Liana ${TAG} (${PKG_NAME}): the build failed with a compiler error in Liana's source. First error: ${e}. See ${n}.log." "build failed: ${e}"
        fi
        ws_no_verdict "build failed (exit ${rc}) in the step \"${step:-none}\"; see ${n}.log"
    fi
    mkdir "built/$n"
    ws_ctr run --rm "${UF[@]}" --network none "$TOOL_IMAGE" tar -C "built/$n" --no-same-owner -xf "out-${n}.tar" || ws_no_verdict "the files of the build could not be unpacked"
    rm -f -- "in-${n}.tar" "out-${n}.tar"
}
CARGO=nix
if [[ "$PLATFORM" == linux ]]; then
    ws_section "Build the Linux programs (contrib/reproducible/guix/guix-build.sh of ${TAG})"
    CARGO=guix
    pack_in in-guix.tar :
    build_step guix '{ for i in 1 2 3; do apk --no-cache add bash binutils bzip2 ca-certificates curl git make rust cargo shadow tar wget xz < /dev/null && break; sleep 20; done; } >&2; tar -xf - -C / && exec bash /b/guix.sh' \
        guix-build "$GUIX_BASE" -e GUIX_VERSION="$GUIX_VERSION" -e GUIX_SHA256="$GUIX_SHA256"
    pack_in in-nix.tar 'cp -pR built/guix/programs /tmp/t/programs'
else pack_in in-nix.tar :; fi
ws_section "${TARGET:+Build .#liana.${TARGET} and }pack ${PKG_NAME} (Nix flake of ${TAG})"
NA=(-e VERSION="$VERSION" -e PKG="$PKG_NAME" -e TARGET="$TARGET" -e XCODE_NAR="$XCODE_NAR"
    -e NIX_CONFIG=$'experimental-features = nix-command flakes\nsandbox = true\nsandbox-fallback = false')
[[ -z "$XCODE" ]] || NA+=(-v "$XCODE":/xcode.xip:ro)
build_step nix 'tar -xf - -C / && exec bash /b/nix.sh' nix-build "$NIX_IMAGE" "${NA[@]}"
BUILT="${WS_WORKDIR}/built/nix/${PKG_NAME}"
[[ -f "$BUILT" && ! -L "$BUILT" && -s "$BUILT" ]] || ws_no_verdict "the build made no ${PKG_NAME}"
BUILT_HASH="$(ws_sha256 "$BUILT")"
ws_ok "Built: ${PKG_NAME} sha256 ${BUILT_HASH}"

# ---- build-lock.json: packages the build fetched (GitLab #1000, ABS B10). Never changes the verdict. ----
ws_section "Build record (ws-buildlock; verdict unaffected)"
BL_NOTE="build-lock: none (see build-lock.log)."
if bg to build-lock.log build-lock.log ws_ctr run --rm "${UF[@]}" "$TOOL_IMAGE" bash -c '
        curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" \
        && echo "$2  /w/ws-buildlock.sh" | sha256sum -c --quiet - \
        && bash /w/ws-buildlock.sh --out /w/bl-staging --src /w/src --cargo-home "/w/built/$6/cargo-home" --app-id "$3" --version "$4" --platform "$7" --commit "$5"' \
        sh "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "$COMMIT" "$CARGO" "$PLATFORM" \
    && grep -q "\"commit\":\"${COMMIT}\"" bl-staging/build-lock.json 2>/dev/null; then
    mv -T bl-staging build-lock
    BL="${WS_WORKDIR}/build-lock/build-lock.json"
    l="$(grep -c '"ecosystem":"cargo"' "$BL" || true)"
    h="$(grep -c '^source = ' src/Cargo.lock || true)"
    BL_NOTE="build-lock/build-lock.json sha256 $(ws_sha256 "$BL"): ${l} of the ${h} outside Rust packages in Cargo.lock. The packages of Guix and Nix are not in it; the source pins them by commit."
    [[ "$l" == "$h" && "$l" -gt 0 ]] || BL_NOTE="$BL_NOTE
WARNING: these two numbers should be the same, so the build record is not complete."
    ws_ok "$BL_NOTE"
else
    ws_warn "No usable build-lock.json; see ${WS_WORKDIR}/build-lock.log (verdict unaffected)"
fi

# ---- Verdict: the whole file, hashed outside of any container ----
VERDICT=not_reproducible
if [[ "$OFFICIAL_HASH" == "$BUILT_HASH" ]] && cmp -s "$OFFICIAL" "$BUILT"; then VERDICT=reproducible; fi

# ---- Evidence: the packing, the files inside, the programs ----
cat > ctx/compare.py << 'COMPARE'
# Reads both files as data and prints the notes. Any error here means no verdict.
import glob, hashlib, io, json, lzma, os, plistlib, re, struct, sys, tarfile, zlib
pkg, platform, cargo = os.environ["PKG"], os.environ["PLATFORM"], sys.argv[1]
sha = lambda b: hashlib.sha256(b).hexdigest()
U = struct.unpack_from
def save(name, lines):
    with open("out/" + name, "w") as f: f.writelines(l + "\n" for l in lines)

def tar(raw, top, rows, data):   # rows: name -> properties, in the order of the archive
    with tarfile.open(fileobj=io.BytesIO(raw)) as t:
        for i in t:
            n = top + re.sub(r"^\./", "", i.name)
            rows[n] = {"type": i.type.decode() + i.linkname, "mode": "%o" % i.mode, "owner": "%d:%d(%s:%s)" % (i.uid, i.gid, i.uname, i.gname), "date": str(i.mtime)}
            if i.isreg(): data[n] = t.extractfile(i).read()

def iso(d, rows, data):   # the files of the disk image, from its ISO 9660 side with the Rock Ridge names
    if d[32768:32774] != b"\1CD001": raise SystemExit("no ISO 9660 file system in the dmg")
    def walk(at, size, path):
        sub, p = [], at * 2048
        while p < at * 2048 + size:
            n = d[p]
            if not n: p = (p // 2048 + 1) * 2048; continue
            e = d[p:p + n]; p += n
            if e[32] == 1 and e[33] < 2: continue   # "." and ".."
            name, mode, link, q = b"", 0, "", 33 + e[32] + (e[32] + 1) % 2
            while q + 4 <= len(e) and e[q + 2] > 3:
                s, body = e[q:q + 2], e[q + 4:q + e[q + 2]]; q += e[q + 2]
                if s == b"NM": name += body[1:]
                elif s == b"PX": mode = U("<I", body)[0]
                elif s == b"SL": link += body[1:].hex()
                elif s == b"CE":
                    b, o, l = (U("<I", body, k)[0] for k in (0, 8, 16)); e, q = d[b * 2048 + o:b * 2048 + o + l], 0
            r = path + (name or bytes(d[p - n + 33:p - n + 33 + d[p - n + 32]])).decode("utf-8", "replace")
            first, length, folder = U("<I", d, p - n + 2)[0], U("<I", d, p - n + 10)[0], d[p - n + 25] & 2
            rows[r] = {"type": "folder" if folder else "link " + link if link else "file", "mode": "%o" % mode, "date": d[p - n + 18:p - n + 25].hex(), "position": str(first)}
            if folder: sub.append((first, length, r + "/"))
            elif not link: data[r] = d[first * 2048:first * 2048 + length]
        for s in sub: walk(*s)
    walk(U("<I", d, 32768 + 158)[0], U("<I", d, 32768 + 166)[0], "")

def dmg(d, layers, rows, data):
    k = d[-512:]
    if k[:4] != b"koly": raise SystemExit("no trailer at the end of the dmg")
    start, length, xml, xlen = (U(">Q", k, o)[0] for o in (24, 32, 216, 224))
    table = plistlib.loads(d[xml:xml + xlen])["resource-fork"]
    img = {}
    for b in table["blkx"]:
        m = b["Data"]; base, off = U(">Q", m, 8)[0], U(">Q", m, 24)[0]
        for i in range(U(">I", m, 200)[0]):
            t, _, s, c, o, l = U(">IIQQQQ", m, 204 + 40 * i)
            z = d[start + off + o:start + off + o + l]
            if t == 0x80000005: z = zlib.decompress(z)
            elif t in (0, 2): z = bytes(512 * c)
            elif t in (0x7ffffffe, 0xffffffff): continue
            elif t != 1: raise SystemExit("unknown block type %x in the dmg" % t)
            if len(z) != 512 * c: raise SystemExit("a block of the dmg has the wrong size")
            img[base + s] = z
    blocks, img = img, bytearray()
    for s in sorted(blocks): img += bytes(512 * s - len(img)) + blocks[s]   # the partitions have gaps between them
    img = bytes(img)
    layers.update({"disk image inside (unpacked)": img, "compressed data": d[start:start + length], "table of blocks": d[xml:xml + xlen], "trailer": k})
    iso(img, rows, data)

def read(path):
    with open(path, "rb") as f: d = f.read()
    layers, rows, data = {}, {}, {}
    if pkg.endswith(".tar.gz"):
        z = zlib.decompressobj(31); t = z.decompress(d)
        layers.update({"gzip header (flags, date, system)": d[3:10], "tar inside (unpacked)": t, "compressed data": d[10:]}); tar(t, "", rows, data)
    elif pkg.endswith(".deb"):
        if d[:8] != b"!<arch>\n": raise SystemExit("not a deb file")
        p, heads = 8, []
        while p < len(d):
            h = d[p:p + 60].decode(); n, size = h[:16].strip().rstrip("/"), int(h[48:58]); b = d[p + 60:p + 60 + size]; p += 60 + size + size % 2
            heads.append("%s date %s owner %s:%s mode %s" % (n, *h[16:48].split()))
            if n.endswith(".tar.xz"):
                t = lzma.decompress(b); layers[n + " (packed)"] = b; layers[n + " (unpacked)"] = t; tar(t, n.split(".")[0] + ":/", rows, data)
            else: layers[n] = b
        layers["names, order, dates and owners of the parts"] = "; ".join(heads).encode()
    elif pkg.endswith(".dmg"): dmg(d, layers, rows, data)
    else: data[pkg] = d; rows[pkg] = {}
    return d, layers, rows, data

def parts(d, top=""):   # the parts of a program (Linux, Windows, macOS) -> name: bytes
    r = {}
    def put(n, b): r[top + n + ("" if top + n not in r else " #%d" % len(r))] = b
    if d[:4] == b"\x7fELF":
        at, (size, n, names) = U("<Q", d, 40)[0], U("<HHH", d, 58)
        h = [U("<IIQQQQ", d, at + size * i) for i in range(n)]
        for s in h[1:]: o = h[names][4] + s[0]; put(d[o:d.index(b"\0", o)].decode(), b"%d" % s[5] if s[1] == 8 else d[s[4]:s[4] + s[5]])
        put("headers", d[:64] + d[at:])
    elif d[:2] == b"MZ":
        pe = U("<I", d, 60)[0]; n, at = U("<H", d, pe + 6)[0], pe + 24 + U("<H", d, pe + 20)[0]; end = 0
        put("headers", d[:at + 40 * n])
        for i in range(at, at + 40 * n, 40):
            size, o = U("<II", d, i + 16); put(d[i:i + 8].rstrip(b"\0").decode(), d[o:o + size]); end = max(end, o + size if size else 0)
        put("after the last section", d[end:])
    elif d[:4] == b"\xca\xfe\xba\xbe":
        for i in range(U(">I", d, 4)[0]):
            c, _, o, size, _ = U(">5I", d, 8 + 20 * i); r.update(parts(d[o:o + size], {0x1000007: "Intel ", 0x100000c: "Apple Silicon "}.get(c, "%x " % c)))
    elif d[:4] == b"\xcf\xfa\xed\xfe":
        p = 32
        for i in range(U("<I", d, 16)[0]):
            c, size = U("<II", d, p); put("load command %x" % (c & 0xffff), d[p:p + size])
            if c == 0x19:
                n, o, l = d[p + 8:p + 24].rstrip(b"\0").decode(), *U("<QQ", d, p + 40)
                if n == "__LINKEDIT": put(n, d[o:o + l])
                for q in range(p + 72, p + 72 + 80 * U("<I", d, p + 64)[0], 80):
                    if U("<I", d, q + 64)[0] & 255 not in (1, 12, 18): o = U("<I", d, q + 48)[0]; put(n + "," + d[q:q + 16].rstrip(b"\0").decode(), d[o:o + U("<Q", d, q + 40)[0]])
            p += size
    return r

x, xl, xr, xd = read("official/" + pkg)
y, yl, yr, yd = read("built/nix/" + pkg)
if not xd or not yd: raise SystemExit("no files found inside the %s file" % ("built" if xd else "official"))
print("Whole file: official sha256 %s (%d bytes), ours %s (%d bytes)." % (sha(x), len(x), sha(y), len(y)))
for side, rows, data in (("official", xr, xd), ("built", yr, yd)):
    save(side + ".list", ["\t".join([n, *("%s=%s" % p for p in rows[n].items())]) for n in rows])
    save(side + "-files.sha256", ["%s  %s" % (sha(data[n]), n) for n in sorted(data)])
show = lambda b: b.decode() if len(b) < 400 and b.isascii() and b.decode().isprintable() else b.hex() if len(b) < 16 else "sha256 %s (%d bytes)" % (sha(b), len(b))
packing = ["%s: official %s, ours %s" % (n, *(show(l[n]) if n in l else "missing" for l in (xl, yl))) for n in dict.fromkeys([*xl, *yl]) if xl.get(n) != yl.get(n)]
if xl: print("Packing: %s" % ("every layer is the same (%s)." % "; ".join(xl) if not packing else "%d of %d layers differ: %s." % (len(packing), len({**xl, **yl}), "; ".join(packing))))
both = [n for n in xr if n in yr]
props = ["%s, %s: official %s, ours %s" % (n, k, xr[n].get(k), yr[n].get(k)) for n in both for k in xr[n] if xr[n].get(k) != yr[n].get(k)]
if [n for n in yr if n in xr] != both: props.append("the order of the entries: official %s, ours %s" % (", ".join(xr), ", ".join(yr)))
save("packing-differing.txt", packing + props)
if xl:
    print("Entries inside (out/official.list, out/built.list): %d official, %d ours. %s" % (len(xr), len(yr), "Names, order, types, modes, owners and dates are the same." if not props and list(xr) == list(yr)
        else "%d of their properties differ (all in out/packing-differing.txt): %s." % (len(props), "; ".join(props[:12])) if props else "Some names are only on one side, see below."))
differ = sorted(["only official: " + n for n in xr if n not in yr] + ["only ours: " + n for n in yr if n not in xr] + ["differs: " + n for n in xd if n in yd and xd[n] != yd[n]])
save("files-differing.txt", differ)
if xl: print("Files inside: %d of %d differ%s." % (len(differ), len({**xd, **yd}), "".join(", " + n for n in differ[:12])))
if xl and not differ and x != y: print("Every file inside is identical. Only the packing differs, as named above." + (" The files were read from the ISO 9660 side of the disk image. A Mac uses its HFS+ side, and the image is not the same, so check that side too." if "disk image inside (unpacked)" in xl and packing[0].startswith("disk") else ""))
lines = []
for n in xd:
    a = parts(xd[n])
    if not a: continue
    if n not in yd: print("Program %s: only in the official file." % n)
    elif xd[n] == yd[n]: print("Program %s: identical, sha256 %s." % (n, sha(xd[n])))
    else:
        b = parts(yd[n])
        rows = ["%s: official %s, ours %s" % (k, *("%d bytes %s" % (len(z[k]), sha(z[k])[:16]) if k in z else "missing" for z in (a, b))) for k in dict.fromkeys([*a, *b]) if a.get(k) != b.get(k)]
        lines += [n + "\t" + r for r in rows]
        print("Program %s: DIFFERS. Official %s (%d bytes), ours %s (%d bytes), %d bytes differ in the common length. %d of %d parts differ (out/parts-differing.txt): %s." % (
            n, sha(xd[n]), len(xd[n]), sha(yd[n]), len(yd[n]), sum(p != q for p, q in zip(xd[n], yd[n])), len(rows), len({**a, **b}), ", ".join(r.split(":")[0] for r in rows[:15])))
save("parts-differing.txt", lines)

# Ready-made libraries (ABS C11): listed for information, they never change the verdict
other = r"i686|aarch64|msvc|gnullvm|win32n|/tests?/|/test-data/|wit-bindgen|arm64" + ("" if platform == "windows" else "|windows|nasm")
libs = []
for c in sorted(glob.glob("built/%s/cargo-home/registry/cache/*/*.crate" % cargo)):
    with tarfile.open(c) as t: f = [i.name for i in t if i.isfile() and re.search(r"\.(a|so|so\.[\d.]+|lib|dll|dylib|o|obj|tbd)$", i.name) and not re.search(other, i.name)]
    if f:
        with open(c, "rb") as h: libs.append({"crate": os.path.basename(c)[:-6], "crate_sha256": sha(h.read()), "files": f})
with open("out/ready-made-libraries.json", "w") as f: json.dump(libs, f, indent=1)
print("Ready-made libraries for this system in the Rust packages, not built by us: %s." % ("; ".join("%s (%d files, e.g. %s)" % (l["crate"], len(l["files"]), os.path.basename(l["files"][0])) for l in libs) or "none"))
open("out/compared", "w").close()
COMPARE
ws_section "Comparing (whole file = verdict; packing and files inside = evidence)"
rc=0
bg to out/cmp-notes.txt compare.log ws_ctr run --rm "${UF[@]}" --network none "${CE[@]}" "$TOOL_IMAGE" python3 /w/ctx/compare.py "$CARGO" || rc=$?
[[ "$rc" -eq 0 && -e out/compared ]] || ws_no_verdict "comparison (exit ${rc}): $(tail -n 1 compare.log)"
cat out/cmp-notes.txt
ws_diff_preview "${WS_WORKDIR}/out/files-differing.txt"
ws_info "All lists: ${WS_WORKDIR}/out/. To compare two of our own builds: diff out/built-files.sha256 of both runs."
[[ "$VERDICT" == reproducible || "$RECIPE_SAME" == 1 ]] || ws_no_verdict "${PKG_NAME} differs, but the release recipe of ${TAG} is not the one of ${KNOWN} that this script repeats. This script needs an update first."

XCODE_NOTE=""
[[ -z "$XCODE" ]] || XCODE_NOTE="
Apple's Xcode 12.2 (closed, sha256 ${XCODE_SHA256}, unpacked ${XCODE_NAR}) gave the headers and the lists of system functions for the build. We made no copy of it: the build container was removed."
NOTES="Liana ${TAG}, ${PKG_NAME}, built from ${COMMIT} (${TAG_TYPE} tag). The verdict is the whole-file sha256 of ${PKG_NAME} (ABS C12).
$(cat out/cmp-notes.txt)
$(cat out/official-notes.txt)
${REL_NOTE}
Tools: $(cat built/*/tools.txt | sort -u | paste -sd';' | sed 's/;/; /g').${XCODE_NOTE}
${BL_NOTE}
The other files of this release, also the codesigned ones, were not tested in this run."
finish "$VERDICT" "$NOTES" "$(grep -E '^(Packing|Entries|Files inside|Program|Every file)' out/cmp-notes.txt || true)"
