#!/usr/bin/env bash
# ==============================================================================
# gocoin-v0.2.0_build.sh - Gocoin Reproducible Build Verification
# ==============================================================================
# Version:          v0.2.0
# Organization:     WalletScrutiny.com
# Last modified by: Daniel Andrei R. Garcia
# Last modified on: 2026-12-28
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
# Steps: 1. get the official archive (Linux or Windows); 2. clone the tag in a container; 3. make the build image
# from Ubuntu packages of a fixed date; 4. check the PGP signature and the signed checksums, and read from the official
# programs which Go, C compilers and folders made them; 5. fetch the build tools, pinned by sha256; 6. build with the
# network off: libsecp256k1 from Bitcoin Core's source, then client, wallet and balio, then the archive; 7. write
# build-lock/build-lock.json (GitLab #1000); 8. compare the archives byte for byte (the verdict), then every file
# inside (evidence).
# Windows is built with the Windows tools under Wine: the official programs hold Windows folder names.
# The archives store the time of each file, so their hash changes with every packing. That counts as a difference;
# this script never copies those times from the official file.
# macOS is not part of this version: those programs need a Mac, and that build is not tested yet.
# Shared steps come from ws-rb-core, pinned by sha256 below (GitLab #1023). Offline: WS_LIB_FILE=/path.
# Design notes and changelog: ws-notes/script-notes/desktop/gocoin/changelog.md (not in this file)
# ==============================================================================

set -euo pipefail
umask 022

SCRIPT_VERSION="v0.2.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1 || true)"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "Script: gocoin-v0.2.0_build.sh ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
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
# ubuntu:26.04 (index) as of 2026-12-28; every package comes from the archive as it was at SNAPSHOT
BASE_IMAGE="docker.io/library/ubuntu@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd"
SUITE="resolute" SNAPSHOT="20261228T000000Z"
# The developer's key. Every archive holds a sha256sum.txt.asc signed with it.
KEY_URL="https://github.com/piotrnar.gpg"
KEY_FPR="AB9EA551E262A87A13BB90591BE7B545CDF3FD0E"
# ws-buildlock 0.5.0 (GitLab #1000), pinned like the library
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"
# Go releases with a pinned hash; for any other one, go.dev's published hash is used
GO_PINS="
174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91  go1.27.5.linux-amd64.tar.gz
d32fac0b088b92c35df5c230fd5e8a71f3b68c5196c5c53dd349cbcb989e1847  go1.27.5.windows-amd64.zip"
MINGIT_URL="https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/MinGit-2.56.1.2-64-bit.zip"
MINGIT_SHA256="e9a9cad9be796c049d2bf709aadb728d85615011675b8e0c67548bda66f30d28"
# libsecp256k1 is not in Gocoin's source: the developer installs it from a Bitcoin Core checkout. These two commits hold
# the copies the official 1.12.1 clients name in their debug info. A client with another copy ends with no verdict.
CORE_URL="https://github.com/bitcoin/bitcoin"
CORE_LINUX="ba9050ac9b359d7725bd2308431c0a4fd2fd38ed"
CORE_WIN="336b8be37b2260d8e902b93f1761265a0aefa496"
# The C compilers named in the official clients
GCC_LINUX="GCC: (Ubuntu 15.2.0-16ubuntu1) 15.2.0"
GCC_WIN="GCC: (Rev5, Built by MSYS2 project) 16.1.0,GCC: (Rev8, Built by MSYS2 project) 15.2.0"
# MSYS2 packages: "a" made libsecp256k1, "b" the client, "ab" both
MSYS_URL="https://repo.msys2.org/mingw/ucrt64" MSYS_PRE="mingw-w64-ucrt-x86_64-"
MSYS_PINS="
a 96f3e0ffb2863f47f7471af7b57a4d4b1a7f823c85a5eea36dd1e03c6e8fc6f0 gcc-15.2.0-8
a 7e660afc9c49d7b55aec94c289564a2b32240c41a7937cbe77912320bdf63458 gcc-libs-15.2.0-8
a 2652e2a09fbdb29e7eebce73e1a26a403a936567598baa3b76d51b3eda6b443f binutils-2.45-2
a af002a6e7c2062aad05a634c4bf0c896288e8e2c0b42f61ca75a77d46d919e6d crt-git-13.0.0.r124.g2717de84e-1
a 7cc664c329f484411bc8254231eef7ffb4bd0f4daf41cc4600c652e11fa34f61 headers-git-13.0.0.r124.g2717de84e-1
a 201f24f2aad1f105ed38b9154932d735249d214bbb75e2224c1a4faba2ac38c4 winpthreads-13.0.0.r124.g2717de84e-1
a a4035ba7658aa31ab9bcbddf413ba0a81449bc2b87fc4937f26c7ab18545d529 libwinpthread-13.0.0.r124.g2717de84e-1
a 4cd9f334abed608e2b6c90151a20ee6645ed0a8f9b1fd5a57b0244df2af63a0f mpfr-4.2.2-1
a 3a464e20548ad82f18000cba25060e71ab852458d61e0546a5cd8804e9b322e5 mpc-1.3.1-2
a 6b875c9ea05969cd4d802c1fc68edd158c269447e8dbf1baee02dec28603e74c libiconv-1.18-1
a 5098d2965b1faf8845f2def72afa6ed97648420f508603e880dbcac1b7e0256a gettext-runtime-0.26-1
a b0288e983af4d3f949976f4f226249eb20119f7b1bfd3d1beee943b2baca28fb zlib-1.3.1-1
a a05acb75b5f31d1dc27727662c6b60e6cd822fbb1b74261610ff3011de6fadc8 zstd-1.5.7-1
ab e82a75968a556484a50084578238a84eb60fb93e34986fd6695c537975bd39ea gmp-6.3.0-2
ab f23edcbe1206429e6fdb5f1dfc3053cf08c0d5bd1d8135a948a75146d65ce394 isl-0.27-1
ab 6d1c9e2ab75aace04d30fb43974b24d5505bfd7872ca23fea773fc9ae70bd248 windows-default-manifest-6.4-4
b 2b5be791133f5fafac2537ad9d1579c9a421b791d7bf57fba6fb54484ec59622 gcc-16.1.0-5
b 4dab54c95756da3e18ca375ae4c7fdeb709fc04bf209eb131c120e27704fb5b3 gcc-libs-16.1.0-5
b 32ed684d21ba1665ebb4093c71931b90ad445b8a948d32d22122b5855d49019e binutils-2.46-4
b c81c6eb9fa59b759ae08ce83be9b3b6d55ff5894b192fc37350964d26a10e904 crt-14.0.0.r98.g19f5121a2-1
b 5b968542345874856df070a5eb7558279309a27129a0ca3b70a904989222150e headers-14.0.0.r98.g19f5121a2-1
b ddbb70d28681c3c42cda59ebbc7e94eb912e6d3a6e52491911d03b57c59ee247 winpthreads-14.0.0.r98.g19f5121a2-1
b 13adabf058d83b01bf504773081cdc9813aa85a9401dad62188cd513d4c56a8a libwinpthread-14.0.0.r98.g19f5121a2-1
b 6b70a275d2ec75c70aa50a236c218e6b7ee9a5ab4c6d52cb0b580267b7d200fe mpfr-4.2.2-3
b f06556e811c711ce91609484e31d358e4f495811ba29813bf2284a3b236d82ce mpc-1.4.1-1
b 9a500f38c2b91808741c62fae746b3e9110b33a1ecf5c30fa0c66dbedddf7e16 libiconv-1.19-1
b ba693dda4ac375af76ce481ff3a6e7481286546cc7dc6d56c7021dae34084157 gettext-runtime-1.0-1
b 841401182976d2f9e17e5c0ebaac51f2a8014140ea53d67625e91c8fb3c85ea0 zlib-1.3.2-2
b dbdb8427280046a2b41697780aa4c52983b708082b0da4755951dc3bea96ca89 zstd-1.5.7-2"

VERSION="" ARCH="" BTYPE="" OFFICIAL_BINARY=""
OFFICIAL_HASH="" COMMIT="N/A"

usage() {
    cat << USAGE
Gocoin Reproducible Build Verification Script (${SCRIPT_VERSION})

Usage: $(basename "$0") --version <version> [--arch <arch>] [--binary <file|dir>]
  --version <version>    Gocoin version, e.g. 1.12.1 (read from the archive name given to --binary when omitted)
  --arch <arch>          x86_64-linux-gnu (default; alias linux-amd64) or win64. One per run; macOS is not covered.
  --type <type>          Optional; each system has one archive: tar.gz (Linux) or zip (Windows).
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
    ws_results_block "$APP_ID" "$KEY_FPR" "$VERSION" N/A "$1" "$OFFICIAL_HASH" "$COMMIT" "$3"
    echo "Publish appHash (the official file as downloaded); other hashes above are evidence."
    if [[ "$1" == reproducible ]]; then exit 0; fi
    exit 1
}

# Long steps run in the background, so that INT and TERM stop them at once.
BG_PID=""
bg() { local rc=0; { trap - ERR; "$@"; } & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return "$rc"; }
end_tree() { local k; for k in $(cat "/proc/$1"/task/*/children 2>/dev/null || true); do end_tree "$k"; done; kill "$1" 2>/dev/null || true; }
ws_cleanup_hook() { [[ -z "$BG_PID" ]] || end_tree "$BG_PID"; }

# Every download of a build tool goes through here and into the list of build inputs.
fetch_input() {  # url sha256 file-name
    ws_fetch "$1" "${WS_WORKDIR}/dl/$3" "$2"
    printf '%s  %s\n' "$2" "$1" >> "${WS_WORKDIR}/out/build-inputs.txt"
}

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
# The official file's own name fills in what the caller left out
if [[ -f "$OFFICIAL_BINARY" && "$(basename "$OFFICIAL_BINARY")" =~ ^gocoin-([0-9][0-9.]*)-(linux-amd64\.tar\.gz|win\.zip)$ ]]; then
    VERSION="${VERSION:-${BASH_REMATCH[1]}}"
    if [[ -z "$ARCH$BTYPE" && "${BASH_REMATCH[2]}" == win.zip ]]; then ARCH=win64; fi
fi
[[ "$ARCH$BTYPE" != zip ]] || ARCH=win64
case "$ARCH" in
    ""|x86_64-linux-gnu|x86_64-linux|linux-amd64) ARCH=x86_64-linux-gnu OS=linux PKG_EXT=tar.gz PKG_SYS=linux-amd64 GCC_WANT="$GCC_LINUX" CORE="$CORE_LINUX" ;;
    win64|x86_64-windows|windows-amd64)           ARCH=win64 OS=windows PKG_EXT=zip PKG_SYS=win GCC_WANT="$GCC_WIN" CORE="$CORE_WIN" ;;
    *mac*|*darwin*) ws_invalid "--arch ${ARCH}: macOS is not part of this version" ;;
    *) ws_invalid "Unsupported architecture: ${ARCH} (x86_64-linux-gnu or win64)" ;;
esac
[[ "${BTYPE:-$PKG_EXT}" == "$PKG_EXT" ]] || ws_invalid "--type ${BTYPE} does not go with --arch ${ARCH} (${PKG_EXT})"
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] || ws_invalid "Missing or invalid --version: '${VERSION}' (e.g. 1.12.1)"
TAG="$VERSION"   # Gocoin's tags have no v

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
mkdir -p official built ctx sig out dl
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
ws_fetch "$KEY_URL" "${WS_WORKDIR}/sig/key.asc"

# ---- Source: one clone in a container ----
ws_info "Cloning ${REPO_URL} at ${TAG}..."
ws_git_checkout "$GIT_IMAGE" "$REPO_URL" "$TAG" "${WS_WORKDIR}/src"
COMMIT="$WS_COMMIT" TAG_TYPE="$WS_TAG_TYPE"

# ---- Image: Ubuntu packages of a fixed date only. If that archive does not answer, there is no verdict. ----
PKGS="ca-certificates curl git make autoconf automake libtool perl binutils gpg gpg-agent unzip zip"
if [[ "$OS" == linux ]]; then PKGS="$PKGS gcc libc6-dev libgmp-dev"
else PKGS="$PKGS wine wine64 xvfb xauth zstd binutils-mingw-w64-x86-64 procps"; fi
# The archive is https only, and the base image has no list of certificate authorities yet
ws_ctr run --rm --entrypoint cat "$GIT_IMAGE" /etc/ssl/certs/ca-certificates.crt > "${WS_WORKDIR}/ctx/ca.crt" \
    || ws_no_verdict "could not read the CA list from ${GIT_IMAGE}"
cat > "${WS_WORKDIR}/ctx/apt.sh" << 'APT'
set -eu
rm -f /etc/apt/sources.list.d/*
for s in "$SUITE" "$SUITE-updates" "$SUITE-security"; do
    echo "deb [signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] https://snapshot.ubuntu.com/ubuntu/$SNAPSHOT $s main universe"
done > /etc/apt/sources.list
printf '%s\n' 'APT::Update::Error-Mode "any";' 'Acquire::Retries "5";' 'Acquire::https::Timeout "60";' \
    'Acquire::https::CAInfo "/ca.crt";' 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99ws
for i in 1 2 3 4 5 6; do
    if apt-get update -q && apt-get install -y -q --no-install-recommends $PKGS; then ok=1; break; fi
    echo "apt try $i failed"; sleep 30
done
[ "${ok:-0}" = 1 ]
dpkg-query -W -f='${Package} ${Version}\n' > /apt-versions.txt
APT
cat > "${WS_WORKDIR}/ctx/Dockerfile" << 'DOCKEREOF'
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
ENV DEBIAN_FRONTEND=noninteractive
COPY apt.sh ca.crt /
ARG SUITE
ARG SNAPSHOT
ARG PKGS
RUN sh /apt.sh
# The caller's uid under the developer's name. /usr/local is where Go and libsecp256k1 go.
ARG RUID
ARG RGID
RUN groupadd -o -g "$RGID" bi && useradd -o -u "$RUID" -g bi -m -d /home/bi -s /bin/bash bi && chown -R bi:bi /usr/local
DOCKEREOF
IMAGE="gocoin-build:${WS_RUN_ID}"; ws_track_image "$IMAGE"
ws_section "Build image (ubuntu:26.04, pinned; packages of ${SNAPSHOT})"
# The log redirect sits inside the function: a stop must print its last lines on the terminal, not into image.log
image_build() {
    ws_ctr build --no-cache --platform linux/amd64 --build-arg "BASE_IMAGE=${BASE_IMAGE}" --build-arg "SUITE=${SUITE}" \
        --build-arg "SNAPSHOT=${SNAPSHOT}" --build-arg "PKGS=${PKGS}" --build-arg "RUID=$(id -u)" --build-arg "RGID=$(id -g)" \
        -t "$IMAGE" "${WS_WORKDIR}/ctx" > "${WS_WORKDIR}/image.log" 2>&1
}
bg image_build \
    || { tail -n 15 "${WS_WORKDIR}/image.log"; ws_no_verdict "build image failed (no source was compiled); see image.log"; }
# shellcheck disable=SC2207
UF=(--platform linux/amd64 $(ws_user_flags) -e HOME=/home/bi -e USER=bi -v "$WS_WORKDIR":/w)
ws_ctr run --rm "${UF[@]}" --network none "$IMAGE" cat /apt-versions.txt > "${WS_WORKDIR}/out/apt-versions.txt" \
    || ws_no_verdict "the build image does not start"
ws_ok "Image ready: $IMAGE ($(wc -l < "${WS_WORKDIR}/out/apt-versions.txt") packages, out/apt-versions.txt)"

# ---- Helpers for the containers, which read the programs as data ----
cat > "${WS_WORKDIR}/ctx/lib.sh" << 'LIB'
h() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
if [[ "$OS" == linux ]]; then EXE="" ARC=www.tar.gz START=start.sh; else EXE=.exe ARC=www.zip START=start.bat; fi
PROGS="client$EXE wallet$EXE balio$EXE"
unpack() { mkdir -p "$2" && case "$1" in *.zip) unzip -q "$1" -d "$2" ;; *) tar -xzpf "$1" --no-same-owner -C "$2" ;; esac; }
# What Go writes into each program about its build
goinfo() { perl -0777 -ne 'print "go=$1\n" if /\xff Go buildinf:.{18}.(go[0-9.]+)/s; while (/\nbuild\t(-[a-z]+|vcs\.\w+|CGO_\w+|GO\w+)=([^\n]*)/g) {print "$1=$2\n"}' "$1" | LC_ALL=C sort -u; }
gccs() { strings -a "$1" | grep '^GCC: (' | LC_ALL=C sort -u | paste -sd, || true; }
# Names and line numbers of libsecp256k1's functions: they tell one copy of its source from another
secp_lines() {
    objdump --dwarf=info "$1" 2>/dev/null | awk '/DW_TAG_compile_unit/ {cu = 1; in_ = 0} /DW_AT_name/ {n = $NF; if (cu) {in_ = (n ~ /src\/secp256k1\.c$/); cu = 0}}
        /DW_AT_decl_line/ {if (in_ && sp && n ~ /^secp256k1_/) print n, $NF; sp = 0} /DW_TAG_/ {sp = /DW_TAG_subprogram/}' | LC_ALL=C sort -u
}
LIB

# ---- Signature, checksums, and what the official programs say about their own build. Before the long steps. ----
cat > "${WS_WORKDIR}/ctx/official.sh" << 'OFFICIAL_SH'
#!/bin/bash
# Reads the official file as data only. Exit 20-29: no verdict, the reason is the last line.
set -uo pipefail
cd /w; . ctx/lib.sh; export GNUPGHOME; GNUPGHOME="$(mktemp -d)"; D="x/official/$TOP"
unpack "official/$PKG" x/official 2> /dev/null && [[ -d "$D" ]] || { echo "the official file cannot be unpacked to a folder ${TOP}"; exit 20; }
[[ "$(ls -A x/official)" == "$TOP" ]] || { echo "the official archive holds more than the folder ${TOP}"; exit 20; }
gpg --batch --quiet --import sig/key.asc 2> sig/import.log || { echo "the PGP key could not be imported (sig/import.log)"; exit 21; }
# Only the signed text is used as the checksum list
gpg --batch --status-fd 3 --output sig/sha256sum.txt --decrypt "$D/sha256sum.txt.asc" 3> sig/status.txt 2> sig/verify.log
primary="$(awk '$2 == "VALIDSIG" {print $NF}' sig/status.txt)"
grep -q '^\[GNUPG:\] GOODSIG ' sig/status.txt || { echo "sha256sum.txt.asc has no good signature (sig/verify.log)"; exit 22; }
[[ "$primary" == "$KEY_FPR" ]] || { echo "sha256sum.txt.asc is signed by ${primary:-an unknown key}, not by ${KEY_FPR}"; exit 22; }
n=0
for f in $PROGS miners.json "$START" wallet.cfg "$ARC"; do
    pub="$(awk -v n="$f" '{g = $2; sub(/^\*/, "", g)} g == n {print $1; exit}' sig/sha256sum.txt)"
    [[ "$pub" =~ ^[0-9a-f]{64}$ ]] || { echo "the signed list has no line for ${f}"; exit 23; }
    [[ "$(h "$D/$f")" == "$pub" ]] || { echo "${f} is $(h "$D/$f"), but the signed list says ${pub}"; exit 24; }
    n=$((n + 1))
done
echo "PGP: good signature on sha256sum.txt.asc by key ${KEY_FPR}; all ${n} files it lists match. It does not list the www folder."
# Go, folders and settings must be ones this script can repeat
one() { sort -u | paste -sd' '; }
gov="$(for p in $PROGS; do goinfo "$D/$p" | sed -n 's/^go=//p'; done | one)"
[[ "$gov" =~ ^go1\.[0-9]+(\.[0-9]+)?$ ]] || { echo "the official programs name no single Go version (${gov:-none})"; exit 25; }
src="$(for p in $PROGS; do t="${p%.exe}"; [[ "$t" != balio ]] || t=tools/balio; grep -aoE "[A-Za-z]?:?/[A-Za-z0-9_./-]+/$t/main\.go" "$D/$p" | sed "s#/$t/main\.go\$##"; done | one)"
if [[ "$OS" == linux ]]; then ok='^/home/bi(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)+$' wantgo=/usr/local/go; else ok='^C:/Users(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)+$' wantgo=c:/go; fi
[[ "$src" =~ $ok ]] || { echo "the official programs were built in '${src}': this script cannot use that folder"; exit 26; }
goroot="$(for p in $PROGS; do grep -aoE '[A-Za-z]?:?/[A-Za-z0-9_./-]+/src/runtime/proc\.go' "$D/$p" | sed 's#/src/runtime/proc\.go$##'; done | one)"
[[ "$goroot" == "$wantgo" ]] || { echo "the official programs name the Go folder '${goroot}', not ${wantgo}: this script needs an update"; exit 26; }
base="-buildmode=exe -compiler=gc" c="CGO_CPPFLAGS= CGO_CXXFLAGS= CGO_ENABLED=1 CGO_LDFLAGS="
for p in $PROGS; do
    case "$OS $p" in
        linux*)      want="$base CGO_CFLAGS= $c GOAMD64=v1 GOARCH=amd64 GOOS=linux" ;;
        *client.exe) want="$base -ldflags=-extldflags=-static CGO_CFLAGS=-DSECP256K1_STATIC $c GOAMD64=v1 GOARCH=amd64 GOOS=windows" ;;
        *)           want="$base CGO_ENABLED=0 GO386=sse2 GOARCH=386 GOOS=windows" ;;
    esac
    got="$(goinfo "$D/$p" | grep -vE '^(go|vcs\..*)=' | paste -sd' ')"
    [[ "$got" == "$want" ]] || { echo "the official ${p} was built with other settings than this script uses: ${got}"; exit 27; }
    rev="$(goinfo "$D/$p" | sed -n 's/^vcs\.revision=//p')" mod="$(goinfo "$D/$p" | sed -n 's/^vcs\.modified=//p')"
    [[ "$rev" == "$COMMIT" && "$mod" == false ]] || echo "WARNING: the official ${p} names commit ${rev:-none} (modified: ${mod:-unknown}), the tag is ${COMMIT}."
done
gcc="$(gccs "$D/client$EXE")"
[[ "$gcc" == "$GCC_WANT" ]] || { echo "the official client names the C compilers '${gcc}', not '${GCC_WANT}': this script needs new pins"; exit 28; }
secp_lines "$D/client$EXE" > out/secp-official.txt
[[ "$(wc -l < out/secp-official.txt)" -ge 100 ]] || { echo "the official client has no readable debug info for libsecp256k1"; exit 29; }
printf 'GOV=%s\nSRCDIR=%s\n' "$gov" "$src" > out/facts.txt
echo "The official programs name ${gov} and the source folder ${src}; the client also names ${gcc//,GCC/ and GCC}. The build uses the same."
OFFICIAL_SH
rc=0
CE=(-e OS="$OS" -e PKG="$PKG_NAME" -e TOP="$TOP" -e KEY_FPR="$KEY_FPR" -e COMMIT="$COMMIT" -e GCC_WANT="$GCC_WANT")
ws_ctr run --rm "${UF[@]}" --network none "${CE[@]}" "$IMAGE" bash /w/ctx/official.sh > "${WS_WORKDIR}/out/official-notes.txt" || rc=$?
[[ "$rc" -eq 0 ]] || ws_no_verdict "official file check (exit ${rc}): $(tail -n 1 "${WS_WORKDIR}/out/official-notes.txt")"
while IFS= read -r l; do ws_ok "$l"; done < "${WS_WORKDIR}/out/official-notes.txt"
GOV="$(sed -n 's/^GOV=//p' "${WS_WORKDIR}/out/facts.txt")" SRCDIR="$(sed -n 's/^SRCDIR=//p' "${WS_WORKDIR}/out/facts.txt")"

# ---- Build inputs: everything the build uses besides the image and the source, with sha256 ----
ws_section "Fetching the build tools (list: out/build-inputs.txt)"
if [[ "$OS" == linux ]]; then GO_FILE="${GOV}.linux-amd64.tar.gz"; else GO_FILE="${GOV}.windows-amd64.zip"; fi
GO_SHA="$(awk -v f="$GO_FILE" '$2 == f {print $1}' <<< "$GO_PINS")"
if [[ -z "$GO_SHA" ]]; then
    ws_fetch "https://go.dev/dl/?mode=json&include=all" "${WS_WORKDIR}/dl/go.json"
    GO_SHA="$(tr -d ' \n\t' < "${WS_WORKDIR}/dl/go.json" | sed 's/{/\n/g' | grep -F "\"filename\":\"${GO_FILE}\"" | sed -nE 's/.*"sha256":"([0-9a-f]{64})".*/\1/p' || true)"
    [[ "$GO_SHA" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "go.dev publishes no hash for ${GO_FILE}"
fi
fetch_input "https://go.dev/dl/${GO_FILE}" "$GO_SHA" "$GO_FILE"
if [[ "$OS" == windows ]]; then
    fetch_input "$MINGIT_URL" "$MINGIT_SHA256" mingit.zip
    while read -r _ sum p; do
        [[ -z "$p" ]] || fetch_input "${MSYS_URL}/${MSYS_PRE}${p}-any.pkg.tar.zst" "$sum" "${p}.pkg.tar.zst"
    done <<< "$MSYS_PINS"
fi
# Bitcoin Core at one commit, only the libsecp256k1 folder. Git checks the content against the commit.
bg ws_ctr run --rm "${UF[@]}" "$IMAGE" bash -c '
    set -e; mkdir /w/core; cd /w/core; git init -q; git remote add origin "$1"; git sparse-checkout set src/secp256k1
    for i in 1 2 3 4; do git fetch -q --depth 1 --filter=blob:none origin "$2" && git -c advice.detachedHead=false checkout -q "$2" && break; echo "try $i failed"; sleep 15; done
    [ "$(git rev-parse HEAD)" = "$2" ] && [ -f src/secp256k1/autogen.sh ]' sh "$CORE_URL" "$CORE" \
    || ws_no_verdict "could not fetch src/secp256k1 of Bitcoin Core ${CORE}"
printf 'commit %s  %s (src/secp256k1)\n' "$CORE" "$CORE_URL" >> "${WS_WORKDIR}/out/build-inputs.txt"
ws_ok "$(wc -l < "${WS_WORKDIR}/out/build-inputs.txt") inputs fetched and checked"

# ---- Build and pack, with the network off ----
cat > "${WS_WORKDIR}/ctx/build.sh" << 'BUILD'
#!/bin/bash
# Exit 30: a build tool or libsecp256k1 failed. Exit 31: Go failed on Gocoin's own code (see go.log).
set -euo pipefail
. /w/ctx/lib.sh; umask 022
stop() { echo "$*"; exit 30; }
P="/w/built/$TOP"; mkdir -p "$P"; : > /w/go.log
git config --global advice.detachedHead false
export GOTOOLCHAIN=local GOFLAGS=-p=4 GOPROXY=off
if [[ "$OS" == linux ]]; then
    tar -C /usr/local -xzf "/w/dl/$GO_FILE" || stop "Go could not be unpacked"
    export PATH=/usr/local/go/bin:$PATH
    mkdir -p /home/bi/DEV; cp -a /w/core /home/bi/DEV/bitcoin; cd /home/bi/DEV/bitcoin/src/secp256k1
    echo "== libsecp256k1 of Bitcoin Core $CORE"
    { ./autogen.sh && ./configure --enable-module-schnorrsig --enable-experimental && make -j4 && make install; } > /w/secp.log 2>&1 || { tail -n 15 /w/secp.log; stop "libsecp256k1 failed (secp.log)"; }
    L=/usr/local/lib/libsecp256k1.a; S="$SRCDIR"
    build() { go build -o "$P/$1" .; }
else
    export WINEPREFIX=/home/bi/wp WINEDEBUG=-all; D=$WINEPREFIX/drive_c; W="$(command -v wine)" || stop "no wine"
    xvfb-run -a wineboot -i > /w/wine.log 2>&1 || true
    [[ -d "$D/windows/system32" ]] || stop "Wine's Windows folder was not made (wine.log)"
    unzip -q "/w/dl/$GO_FILE" -d "$D" && mkdir -p "$D/git" "$D/out" "$D/msys64/home/Bi/bitcoin" && unzip -q /w/dl/mingit.zip -d "$D/git" || stop "a Windows tool could not be unpacked"
    while read -r set _ p; do
        [[ -n "$p" ]] || continue
        for t in a b; do [[ "$set" != *$t* ]] || { mkdir -p "$HOME/$t"; tar --zstd -xf "/w/dl/$p.pkg.tar.zst" -C "$HOME/$t" --exclude='.*' || stop "$p could not be unpacked"; }; done
    done <<< "$MSYS_PINS"
    use() { rm -rf "$D/msys64/ucrt64"; mv "$HOME/$1/ucrt64" "$D/msys64/ucrt64"; "$W" 'c:\msys64\ucrt64\bin\gcc.exe' --version | head -n 1; }
    export WINEPATH='c:\msys64\ucrt64\bin;c:\go\bin;c:\git\cmd'
    for t in gcc ld; do printf '#!/bin/sh\nexec %s "c:\\\\msys64\\\\ucrt64\\\\bin\\\\%s.exe" "$@"\n' "$W" $t > /usr/local/bin/w-$t; chmod +x /usr/local/bin/w-$t; done
    echo "== libsecp256k1 of Bitcoin Core $CORE"; use a
    cp -a /w/core/. "$D/msys64/home/Bi/bitcoin/"; cd "$D/msys64/home/Bi/bitcoin/src/secp256k1"; I="$D/msys64/inst"
    { ./autogen.sh && ./configure --build=x86_64-pc-linux-gnu --host=x86_64-w64-mingw32 "--prefix=$I" --disable-dependency-tracking --disable-tests \
        --disable-exhaustive-tests --disable-benchmark CC=w-gcc LD=w-ld && make V=1 -j3 && make install; } > /w/secp.log 2>&1 || { tail -n 15 /w/secp.log; stop "libsecp256k1 failed (secp.log)"; }
    # The import library and the DLL have to be there too: they change the official client's link step
    use b; cp -a "$I/lib/." "$D/msys64/ucrt64/lib/"; cp -a "$I/bin/." "$D/msys64/ucrt64/bin/"; cp "$I"/include/* "$D/msys64/ucrt64/include/"
    L="$I/lib/libsecp256k1.a"; S="$D/${SRCDIR#C:/}"
    # Go asks Git for the commit; the files have no Windows modes and another owner
    export GOROOT='c:\go' GOAMD64=v1 CC=gcc GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' GIT_CONFIG_KEY_1=core.filemode GIT_CONFIG_VALUE_1=false
    build() {
        if [[ "$1" == client.exe ]]; then CGO_ENABLED=1 GOARCH=amd64 CGO_CFLAGS=-DSECP256K1_STATIC "$W" go build -ldflags=-extldflags=-static -o 'c:\out\'"$1" .
        else CGO_ENABLED=0 GOARCH=386 "$W" go build -o 'c:\out\'"$1" .; fi && cp "$D/out/$1" "$P/$1"
    }
fi
echo "   libsecp256k1.a sha256 $(h "$L")"; cp "$L" /w/built/
mkdir -p "$(dirname "$S")"; cp -a /w/src "$S"; cd "$S"
[[ -z "$(git status --porcelain)" ]] || stop "the source is not clean"
cp client/speedups/sipasec.go client/   # git-ignored, so the source still counts as unchanged
for p in $PROGS; do
    d="${p%.exe}"; [[ "$d" != balio ]] || d=tools/balio
    echo "== go build in $d"; cd "$S/$d"
    build "$p" 2>&1 | tee -a /w/go.log || exit 31
    [[ -s "$P/$p" ]] || stop "go build made no $p"
done
# The archive. Upstream publishes no packing script; names, modes and owner follow the official files.
cd "$S"; cp client/miners.json "client/$START" wallet/wallet.cfg "$P/"; cp -r client/www "$P/www"
cp -p "/w/x/official/$TOP/sha256sum.txt.asc" "$P/"   # the developer's signature, which nobody else can make
if [[ "$OS" == linux ]]; then
    chmod -R u=rwX,g=rwX,o=rX "$P"; chmod 775 "$P/client" "$P/wallet" "$P/balio" "$P/start.sh"; chmod 644 "$P/sha256sum.txt.asc"
    pk() { tar --sort=name --owner=bi:1000 --group=bi:1000 -czf "$1" "$2"; }
else
    chmod -R a=rwX "$P"; find "$P" -type f -exec chmod 666 {} +; chmod 777 "$P"/*.exe "$P/start.bat"
    # The official order: folder by folder, each one sorted, the last subfolder first
    pk() { find "$2" -printf '%d\t%h\t%p\n' | LC_ALL=C sort -t $'\t' -k1,1n -k2,2r -k3,3 | cut -f 3 | zip -q "$1" -@; }
fi
{ (cd "$P" && pk "$ARC" www && if [[ "$OS" == linux ]]; then chmod 664 "$ARC"; else chmod 666 "$ARC"; fi) && cd /w/built && pk "$PKG" "$TOP"; } || stop "packing failed"
BUILD
ws_section "Build (network off)"
BLOG="${WS_WORKDIR}/build.log"
CTR="gocoin-build-${WS_RUN_ID}"; ws_track_container "$CTR"
run_build() {
    ws_ctr run --name "$CTR" --network none "${UF[@]}" "${CE[@]}" -e SRCDIR="$SRCDIR" -e GO_FILE="$GO_FILE" -e CORE="$CORE" -e MSYS_PINS="$MSYS_PINS" \
        "$IMAGE" bash /w/ctx/build.sh 2>&1 | tee "$BLOG"
}
rc=0; bg run_build || rc=$?
if [[ "$rc" -ne 0 ]]; then
    # ftbfs only when Go names an error in Gocoin's own code, and nothing else went wrong (#1036)
    GL="${WS_WORKDIR}/go.log"
    BAD='dial tcp|module lookup|no required module|missing go\.sum|cannot find module|go: |is not in std|killed|[Nn]o space left|[Cc]annot allocate|out of memory|[Ii]nput/output error|fatal error|undefined reference|collect2|ld returned|gcc|cgo|wine|exit status'
    if [[ "$rc" -eq 31 ]] && grep -qE '^[^ :]+\.go:[0-9]+:[0-9]+: ' "$GL" && ! grep -qE "$BAD" "$GL"; then
        finish ftbfs "Gocoin ${TAG} (${ARCH}): go build failed with a compiler error in the source. See go.log." "go build failed: $(grep -m1 -E '^[^ :]+\.go:[0-9]+:[0-9]+: ' "$GL")"
    fi
    ws_no_verdict "build failed (exit ${rc}): $(tail -n 1 "$BLOG"); see build.log"
fi
BUILT="${WS_WORKDIR}/built/${PKG_NAME}"
[[ -s "$BUILT" ]] || ws_no_verdict "the build made no ${PKG_NAME}"
ws_ok "Built: ${PKG_NAME} sha256 $(ws_sha256 "$BUILT")"

# ---- build-lock.json: packages the build fetched (GitLab #1000, ABS B10). Never changes the verdict. ----
ws_section "Build record (ws-buildlock; verdict unaffected)"
BL_NOTE="build-lock: none (see build-lock.log)."
if ws_ctr run --rm "${UF[@]}" "$IMAGE" bash -c '
        curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" \
        && echo "$2  /w/ws-buildlock.sh" | sha256sum -c --quiet - \
        && bash /w/ws-buildlock.sh --out /w/bl-staging --src /w/src --app-id "$3" --version "$4" --platform "$5" --commit "$6"' \
        sh "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "$OS" "$COMMIT" > "${WS_WORKDIR}/build-lock.log" 2>&1 \
    && grep -q "\"commit\":\"${COMMIT}\"" "${WS_WORKDIR}/bl-staging/build-lock.json" 2>/dev/null; then
    mv -T "${WS_WORKDIR}/bl-staging" "${WS_WORKDIR}/build-lock"
    BL="${WS_WORKDIR}/build-lock/build-lock.json"
    BL_NOTE="build-lock/build-lock.json sha256 $(ws_sha256 "$BL"): $(grep -c '"ecosystem":' "$BL" || true) entries. Gocoin has no Go dependencies and no compiled files in its repo; the build tools are in out/build-inputs.txt."
    ws_ok "$BL_NOTE"
else
    ws_warn "No usable build-lock.json; see ${WS_WORKDIR}/build-lock.log (verdict unaffected)"
fi

# ---- Comparison: the archive (verdict), then what is inside (evidence) ----
cat > "${WS_WORKDIR}/ctx/compare.sh" << 'COMPARE'
#!/bin/bash
# Reads both archives as data. Exit 40: no verdict, the reason is the last line.
set -uo pipefail
cd /w; . ctx/lib.sh; OFF="official/$PKG" BLT="built/$PKG" X=/w/out; O="x/official/$TOP" M="x/built/$TOP"
OH=$(h "$OFF"); BH=$(h "$BLT"); [[ -n "$OH" && -n "$BH" ]] || { echo "an archive cannot be read"; exit 40; }
V=not_reproducible; [[ "$OH" == "$BH" ]] && V=reproducible
N=$X/cmp-notes.new; : > $N; say() { printf '%s\n' "$*" >> $N; }
unpack "$BLT" x/built || { echo "our archive cannot be unpacked"; exit 40; }
say "Whole archive: official sha256 ${OH} ($(stat -c %s "$OFF") bytes), ours ${BH} ($(stat -c %s "$BLT") bytes)."
# Two lists per archive: mode, owner, size, name (in archive order) and name, time
entries() {
    case "$1" in
        *.zip) unzip -Z -l -T "$1" | awk -v o="$2" 'NF == 9 && $2 ~ /^[0-9.]+$/ {print $1, "-", $4, $9 > (o ".list"); print $9, $8 > (o ".times")}' ;;
        *) tar --numeric-owner --full-time -tvzf "$1" | awk -v o="$2" '{print $1, $2, $3, $6 > (o ".list"); print $6, $4 "T" $5 > (o ".times")}' ;;
    esac
}
lists() {  # label official ours file-prefix
    entries "$2" "$X/$4-official"; entries "$3" "$X/$4-ours"
    local a="$X/$4-official" b="$X/$4-ours" l t
    # The size of the inner www archive follows from its own times, so it is left out here and compared on its own
    nosize() { awk -v s="/$ARC" '{if (substr($4, length($4) - length(s) + 1) == s) $3 = "-"; print}' "$1"; }
    if cmp -s <(nosize $a.list) <(nosize $b.list); then l="same names, modes, owner and order"
    elif cmp -s <(nosize $a.list | LC_ALL=C sort) <(nosize $b.list | LC_ALL=C sort); then l="same names, modes and owner, other order"
    else l="names, modes, owner or sizes differ (out/$4-official.list and out/$4-ours.list)"; fi
    t=$(awk 'NR == FNR {a[$1] = $2; next} !($1 in a) || a[$1] != $2' $a.times $b.times | wc -l)
    say "$1 list: ${l}. File dates: ${t} of $(wc -l < $a.times) differ."
}
for s in official built; do ( cd "x/$s/$TOP" && find . -type f -printf '%P\n' | LC_ALL=C sort | xargs -r -d '\n' sha256sum ) > $X/$s-files.sha256; done
awk 'NR == FNR {a[$2] = $1; next} {b[$2] = $1} END {for (f in a) if (!(f in b)) print "only official: " f; else if (a[f] != b[f]) print "differs: " f; for (f in b) if (!(f in a)) print "only ours: " f}' \
    $X/official-files.sha256 $X/built-files.sha256 | LC_ALL=C sort > $X/files-differing.txt
say "Files inside: $(wc -l < $X/files-differing.txt) of $(wc -l < $X/official-files.sha256) differ$([[ -s $X/files-differing.txt ]] && sed 's/^/, /' $X/files-differing.txt | head -n 5 | tr -d '\n')."
np=0
for p in $PROGS; do
    if cmp -s "$O/$p" "$M/$p"; then say "${p}: identical, sha256 $(h "$O/$p")."; np=$((np + 1)); continue; fi
    say "${p}: DIFFERS. Official $(h "$O/$p") ($(stat -c %s "$O/$p") bytes), ours $(h "$M/$p") ($(stat -c %s "$M/$p") bytes), $(cmp -l "$O/$p" "$M/$p" 2>/dev/null | wc -l) bytes differ in the common length."
    if diff <(goinfo "$O/$p") <(goinfo "$M/$p") > "$X/goinfo-$p.diff"; then say "${p}: both name the same Go version, commit and settings."; else say "${p}: the Go version, commit or settings differ (out/goinfo-$p.diff)."; fi
    for s in "$O/$p" "$M/$p"; do objdump -h "$s" 2>/dev/null | awk '$1 ~ /^[0-9]+$/ {print $2, $3, $6}' > x/sec.$([[ "$s" == "$O/$p" ]] && echo o || echo m); done
    diff x/sec.o x/sec.m > "$X/sections-$p.diff" || say "${p}: the sizes or places of some parts differ (out/sections-$p.diff)."
done
# The client holds a copy of libsecp256k1. Another copy than the pinned one says nothing about Gocoin's source.
if ! cmp -s "$O/client$EXE" "$M/client$EXE"; then
    secp_lines "$M/client$EXE" > $X/secp-ours.txt
    if ! cmp -s $X/secp-official.txt $X/secp-ours.txt; then echo "the official client holds another copy of libsecp256k1 than Bitcoin Core ${CORE} (out/secp-official.txt, out/secp-ours.txt): this script needs a new pin"; exit 40; fi
    say "client$EXE: the function lines of libsecp256k1 are the same in both, so the library's source is not the cause."
fi
if ! cmp -s "$O/$ARC" "$M/$ARC"; then
    if unpack "$O/$ARC" x/wo && unpack "$M/$ARC" x/wm; then
        if diff -r x/wo x/wm > $X/www-archive.diff; then say "${ARC}: the contents are identical ($(find x/wo -type f | wc -l) files). The archive itself differs because it stores the file dates."
        else say "${ARC}: the contents differ (out/www-archive.diff)."; fi
        lists "${ARC}" "$O/$ARC" "$M/$ARC" www
    else say "${ARC}: could not be unpacked for a comparison of its contents."; fi
    say "sha256 of ${ARC}: official $(h "$O/$ARC"), ours $(h "$M/$ARC")."
fi
diff -r "$O/www" "$M/www" > $X/www-folder.diff && say "www folder: identical to the source." || say "www folder: differs (out/www-folder.diff)."
if [[ "$V" != reproducible ]]; then lists "Archive" "$OFF" "$BLT" archive; fi
if [[ "$V" != reproducible && "$np" == 3 && "$(cat $X/files-differing.txt)" == "differs: $ARC" && -e $X/www-archive.diff && ! -s $X/www-archive.diff ]]; then
    say "All 3 programs are identical, and so is every other file except ${ARC}, which has the same contents. Only the packing of the archives differs."
fi
echo "$np" > $X/programs-identical.txt
mv $N $X/cmp-notes.txt && echo "$V" > $X/verdict.txt
COMPARE

ws_section "Comparing (archive = verdict; files inside = evidence)"
CMP="gocoin-cmp-${WS_RUN_ID}"; ws_track_container "$CMP"
rc=0
ws_ctr run --name "$CMP" --network none "${UF[@]}" "${CE[@]}" -e CORE="$CORE" "$IMAGE" bash /w/ctx/compare.sh > "${WS_WORKDIR}/compare.log" 2>&1 || rc=$?
[[ "$rc" -eq 0 && -s "${WS_WORKDIR}/out/verdict.txt" ]] || ws_no_verdict "comparison (exit ${rc}): $(tail -n 1 "${WS_WORKDIR}/compare.log")"
VERDICT="$(cat "${WS_WORKDIR}/out/verdict.txt")"
cat "${WS_WORKDIR}/out/cmp-notes.txt"
ws_diff_preview "${WS_WORKDIR}/out/files-differing.txt"
ws_info "All lists: ${WS_WORKDIR}/out/. To compare two of our own builds: diff out/built-files.sha256 of both runs."

if [[ "$OS" == linux ]]; then HOW="GCC 15.2.0 and Ubuntu 26.04 packages of ${SNAPSHOT}"
else HOW="MSYS2's GCC 15.2.0 (libsecp256k1) and 16.1.0 (client), run under Wine on Ubuntu 26.04 packages of ${SNAPSHOT}"; fi
NOTES="Gocoin ${TAG} ${ARCH}, built from ${COMMIT} (${TAG_TYPE} tag) with ${GOV}, ${HOW}. The verdict is the whole-file sha256 of ${PKG_NAME} (ABS C12).
$(cat "${WS_WORKDIR}/out/cmp-notes.txt")
$(cat "${WS_WORKDIR}/out/official-notes.txt")
libsecp256k1 is not in Gocoin's source. It was built from Bitcoin Core ${CORE}, whose copy fits the official client's debug info.
The macOS programs of this release were not tested: they need a Mac.
Upstream publishes no packing script. Our archive was packed by this script, with the developer's sha256sum.txt.asc copied in.
${BL_NOTE}"
finish "$VERDICT" "$NOTES" "$(sed -n '2p' "${WS_WORKDIR}/out/cmp-notes.txt")
Programs identical: $(cat "${WS_WORKDIR}/out/programs-identical.txt") of 3"
