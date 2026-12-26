#!/usr/bin/env bash
# ==============================================================================
# ashigarudesktop-v0.1.1_build.sh - Ashigaru Desktop Reproducible Build Verification
# ==============================================================================
# Version:          v0.1.1
# Organization:     WalletScrutiny.com
# Last modified by: Daniel Andrei R. Garcia
# Last modified on: 2026-12-26
# Project:          https://github.com/linkinparkrulz/ashigaru-desktop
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
# Steps: 1. get the official Linux x86_64 AppImage and check it against the release's SHA256SUMS;
# 2. clone the tag in a container; 3. build an Ubuntu 22.04 image like upstream's GitHub runner (same gcc,
# CMake, Rust and Temurin JDK); 4. build the swap engine (Rust and Monero C++) with the tag's own swap-engine/fetch.sh
# and swap-engine-build-env.sh, at the runner's paths, because some paths end up in the library; 5. build the
# AppImage around that engine (gradlew packageAppImage); 6. record what the build downloaded in
# build-lock/build-lock.json (GitLab #1000); 7. compare the AppImages byte for byte (the verdict), then the
# unpacked files (evidence), and list every ready-made file that is not rebuilt, with its sha256.
# The AppImage stores the time each inner file was written, which is the moment of packing, so its hash changes with
# every build. This script never copies those times from the official file.
# Differences from upstream's job: its cargo test, cargo clippy and Gradle test steps are not run, and the
# MinGW and NSIS packages (Windows only) are not installed.
# Shared steps come from ws-rb-core, pinned by sha256 below (GitLab #1023). Offline: WS_LIB_FILE=/path.
# Design notes and changelog: ws-notes/script-notes/desktop/ashigarudesktop/changelog.md (not in this file)
# ==============================================================================

set -euo pipefail
# Checkout files keep their on-disk mode in the package; use the runner's umask.
umask 022

SCRIPT_VERSION="v0.1.1"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1 || true)"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "Script: ashigarudesktop-v0.1.1_build.sh ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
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

APP_ID="ashigarudesktop"
REPO_URL="https://github.com/linkinparkrulz/ashigaru-desktop"
GIT_IMAGE="docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf"
# ubuntu:22.04 of 2026-11-14 (index): older than the snapshot below, so apt only ever upgrades.
BASE_IMAGE="docker.io/library/ubuntu:22.04@sha256:b000e69a50ff940390233025e7a337fb8469b509e2334fa4d018ac30f3e18cdb"
# The runner image of the 2.1.0 release (ubuntu-22.04, 20261213.390.1) had this gcc; the official engine names it
# in its .comment section. Ubuntu has replaced it since, so apt reads the archive as of that day.
APT_SNAPSHOT="20261213T000000Z"
GCC_PKG="11.4.0-1ubuntu1~22.04.4"
# Rust as swap-engine.yaml installs it. The hashes are those of channel-rust-1.92.0.toml.
RUST_VERSION="1.92.0"
RUST_DIST="https://static.rust-lang.org/dist/2025-12-11"
RUSTC_SHA256="78b2dd9c6b1fcd2621fa81c611cf5e2d6950690775038b585c64f364422886e0"
CARGO_SHA256="e5e12be2c7126a7036c8adf573078a28b92611f5767cc9bd0a6f7c83081df103"
RUSTSTD_SHA256="5f106805ed86ebf8df287039e53a45cf974391ef4d088c2760776b05b8e48b5d"
RUST_TARGET="x86_64-unknown-linux-gnu"
# The runner image's own CMake, which configures Monero. The hash is from Kitware's cmake-3.31.6-SHA-256.txt.
CMAKE_VERSION="3.31.6"
CMAKE_SHA256="5a1133ff103c71eb5120e2cc3de922733e7d8a26a98ae716397e8676adb367bf"
# Temurin as package-platforms.yaml installs it: this exact version line, at the folder setup-java uses.
JDK_YAML="21.0.13+100000002.0.LTS"
JDK_NAME="Temurin 21.0.13.1+2"
JDK_URL="https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jdk_x64_linux_hotspot_21.0.13.1_2.tar.gz"
JDK_SHA256="bb8a93f9ae6e7a693b2b721e85dbeff26ae1a77447985a8d7afcdd9c7cf6222e"
JDK_DIR="/opt/hostedtoolcache/Java_Temurin-Hotspot_jdk/21.0.13-100000002.0.LTS/x64"
# The runner's checkout folder. Monero's own libraries are compiled without a path map, so it must be the same.
RHOME="/home/runner"
RSRC="${RHOME}/work/ashigaru-desktop/ashigaru-desktop"
# ws-buildlock 0.5.0 (GitLab #1000), pinned like the library
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"

VERSION="" ARCH="" BTYPE="" OFFICIAL_BINARY="" NO_CACHE=false
OFFICIAL_HASH="" COMMIT="N/A"

usage() {
    cat << USAGE
Ashigaru Desktop Reproducible Build Verification Script (${SCRIPT_VERSION})

Usage: $(basename "$0") --version <version> [--arch x86_64-linux-gnu] [--type appimage] [--binary <file|dir>]
  --version <version>    Ashigaru Desktop version, e.g. 2.1.0 (read from an Ashigaru-<ver>-x86_64.AppImage name
                         given to --binary when omitted)
  --arch <arch>          x86_64-linux-gnu (also x86_64-linux)
  --type <type>          appimage
  --binary <file|dir>    Local official AppImage (or a dir holding it); --apk is an alias.
  --no-cache             Build images without cache.   --keep-container  Keep containers, images and build files.
Exit 0 reproducible | 1 differs, ftbfs or no verdict | 2 invalid params. Writes COMPARISON_RESULTS.yaml next to
this script, only for a real verdict. Organization: WalletScrutiny.com
USAGE
}

# Writes the YAML and the results block, then exits by the verdict.
finish() {  # verdict notes diff-text
    ws_write_yaml "$1" "$2" "$OFFICIAL_HASH"
    ws_results_block "$APP_ID" N/A "$VERSION" N/A "$1" "$OFFICIAL_HASH" "$COMMIT" "$3"
    echo "Publish appHash (the official file as downloaded); other hashes above are evidence."
    if [[ "$1" == reproducible ]]; then exit 0; fi
    exit 1
}

# A failed build: ftbfs only when the log names the source's own fault (a compiler error), else no verdict (#1036).
build_failed() {  # label log kind
    case "$3" in
        source*) finish ftbfs "$1 failed for ${VERSION} (${3}). See $(basename "$2")." "$1 failed: $3" ;;
        *) ws_no_verdict "$1 failed (${3}); see $2" ;;
    esac
}

# ws_gradle_failure_kind for the Rust and C++ build: network, disk, memory and missing tools first, then only a
# compiler diagnostic with a file position or a Rust error code counts as the source's fault.
native_failure_kind() {  # log
    local hit
    [[ -s "$1" ]] || { echo unknown; return 0; }
    hit="$(grep -m1 -E 'curl: \([0-9]+\)|[Cc]ould not resolve|Temporary failure|[Cc]onnection (timed out|refused|reset)|[Oo]peration timed out|spurious network error|failed to (download|fetch|get successful)|unable to access|early EOF|[Cc]hecksum (mismatch|for .* changed)|sha256sum: WARNING|No space left on device|[Cc]annot allocate memory|out of memory|signal: [0-9]+|Killed|internal compiler error|Disk quota|Too many open files|HTTP[/ 0-9.]* (429|50[0-9])|error: 50[0-9]' "$1" || true)"
    if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
    hit="$(grep -m1 -E 'fatal error: .*No such file or directory|command not found|is not installed|linker .* not found' "$1" || true)"
    if [[ -n "$hit" ]]; then echo "tool missing in our image: ${hit:0:160}"; return 0; fi
    hit="$(grep -E '^error\[E[0-9]{4}\]|:[0-9]+:[0-9]+: error: ' "$1" | grep -m1 -v conftest || true)"
    if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; else echo unknown; fi
}

# The official file: --binary (file, or dir holding NAME), else the download. Sets OFFICIAL and OFFICIAL_HASH.
get_official() {  # name url
    local cand
    OFFICIAL="${WS_WORKDIR}/$1"
    if [[ -n "$OFFICIAL_BINARY" ]]; then
        cand="$OFFICIAL_BINARY"
        [[ ! -d "$cand" ]] || cand="$cand/$1"
        [[ -f "$cand" ]] || ws_invalid "--binary: no $1 at $OFFICIAL_BINARY"
        ws_info "Using provided official file: $cand"
        cp "$cand" "$OFFICIAL"
    else
        ws_info "Downloading official: $2"
        ws_fetch "$2" "$OFFICIAL"
    fi
    OFFICIAL_HASH="$(ws_sha256 "$OFFICIAL")"
    ws_ok "Official: $1 sha256 ${OFFICIAL_HASH}"
}

# ---- Main ----
while [[ $# -gt 0 ]]; do
    case "$1" in
        --help|-h) usage; exit 0 ;;
        --version) ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
        --arch)    ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
        --type)    ws_require_value "$1" "${2:-}"; BTYPE="$2"; shift 2 ;;
        --binary|--apk) ws_require_value "$1" "${2:-}"; OFFICIAL_BINARY="$2"; shift 2 ;;
        --no-cache) NO_CACHE=true; shift ;;
        --keep-container) WS_KEEP=1; shift ;;
        *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
    esac
done

ws_refuse_root
[[ "${BTYPE:-appimage}" == appimage ]] || ws_invalid "Unsupported type: $BTYPE (appimage)"
BTYPE=appimage
case "${ARCH:-x86_64-linux-gnu}" in
    x86_64-linux|x86_64-linux-gnu) ARCH=x86_64-linux-gnu ;;
    *) ws_invalid "Unsupported architecture: $ARCH (x86_64-linux-gnu)" ;;
esac
if [[ -z "$VERSION" && -f "$OFFICIAL_BINARY" ]]; then
    VERSION="$(basename "$OFFICIAL_BINARY" | sed -n 's/^Ashigaru-\([0-9][0-9.]*\)-x86_64\.AppImage$/\1/p')"
fi
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] || ws_invalid "Missing or invalid --version: '${VERSION}' (e.g. 2.1.0)"
TAG="v${VERSION}"
if [[ -n "$OFFICIAL_BINARY" ]]; then
    [[ -e "$OFFICIAL_BINARY" ]] || ws_invalid "--binary not found: $OFFICIAL_BINARY"
    OFFICIAL_BINARY="$(realpath "$OFFICIAL_BINARY")"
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

ws_workspace "$APP_ID" "$VERSION" "${ARCH}_${BTYPE}"
cd "$WS_WORKDIR"
ws_section "Ashigaru Desktop ${TAG} ${BTYPE} (${ARCH})"

# ---- Official AppImage, checked against the release's own checksum file ----
PKG_NAME="Ashigaru-${VERSION}-x86_64.AppImage"
ENGINE_ASSET="swap-engine-${RUST_TARGET}-libashigaru_swap.so"
REL="${REPO_URL}/releases/download/${TAG}"
get_official "$PKG_NAME" "${REL}/${PKG_NAME}"
ws_fetch "${REL}/SHA256SUMS" "${WS_WORKDIR}/SHA256SUMS"
published() { awk -v n="$1" '{f=$2; sub(/^\*/, "", f)} f == n {print $1; exit}' "${WS_WORKDIR}/SHA256SUMS"; }
PUB="$(published "$PKG_NAME")"
[[ "$PUB" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "the release's SHA256SUMS has no line for ${PKG_NAME}"
[[ "$PUB" == "$OFFICIAL_HASH" ]] || ws_no_verdict "${PKG_NAME} is ${OFFICIAL_HASH}, but the release's SHA256SUMS says ${PUB}"
ws_ok "The file matches the release's SHA256SUMS"
ENGINE_PUB="$(published "$ENGINE_ASSET")"; ENGINE_PUB="${ENGINE_PUB:-none}"

# ---- Source: one clone in a container, at the folder the build will see ----
ws_info "Cloning ${REPO_URL} at ${TAG}..."
SRC="${WS_WORKDIR}/work/ashigaru-desktop/ashigaru-desktop"
CH="${WS_WORKDIR}/cargo-home" GH="${WS_WORKDIR}/gradle-home"
mkdir -p "$(dirname "$SRC")" "$CH" "$GH" "${WS_WORKDIR}/ctx" "${WS_WORKDIR}/built"
ws_git_checkout "$GIT_IMAGE" "$REPO_URL" "$TAG" "$SRC"
COMMIT="$WS_COMMIT"

# The pins above belong to the tools this tag's workflows name. Another version may need other ones.
WF="${SRC}/.github/workflows"
grep -qF "rustup toolchain install ${RUST_VERSION} " "${WF}/swap-engine.yaml" 2>/dev/null \
    || ws_no_verdict "${TAG}'s swap-engine.yaml does not install Rust ${RUST_VERSION}: this script needs new pins"
grep -qF "java-version: '${JDK_YAML}'" "${WF}/package-platforms.yaml" 2>/dev/null \
    || ws_no_verdict "${TAG}'s package-platforms.yaml does not use Java ${JDK_YAML}: this script needs new pins"

# Committed build tool (ABS C11): gradle-wrapper.jar against Gradle's published checksum. Evidence only.
GV="$(sed -nE 's#^distributionUrl=.*/gradle-([0-9.]+)-(bin|all)\.zip.*#\1#p' "${SRC}/gradle/wrapper/gradle-wrapper.properties" 2>/dev/null | head -1 || true)"
WPUB="$(curl -fsSL --max-time 60 "https://services.gradle.org/distributions/gradle-${GV}-wrapper.jar.sha256" 2>/dev/null || true)"
WGOT="$(ws_sha256 "${SRC}/gradle/wrapper/gradle-wrapper.jar")"
if [[ -z "$WPUB" ]]; then WRAP_NOTE="gradle-wrapper.jar ${WGOT}: unchecked (Gradle ${GV:-?} checksum not fetched)."
elif [[ "$WPUB" == "$WGOT" ]]; then WRAP_NOTE="gradle-wrapper.jar matches Gradle ${GV}'s published checksum."
else WRAP_NOTE="gradle-wrapper.jar ${WGOT} is NOT Gradle ${GV}'s published ${WPUB}."; fi
ws_info "$WRAP_NOTE"

FREE_GB="$(df -Pk "$WS_WORKDIR" 2>/dev/null | awk 'NR == 2 {print int($4 / 1048576)}' || true)"
[[ "${FREE_GB:-99}" -ge 40 ]] || ws_warn "Only ${FREE_GB} GB free here; the engine build may need up to 40 GB"

# ---- Images: "build" is the runner, "compare" adds squashfs-tools, which upstream's runner lacks ----
cat > "${WS_WORKDIR}/ctx/Dockerfile" << 'DOCKEREOF'
ARG BASE_IMAGE
FROM ${BASE_IMAGE} AS build
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8
ARG APT_SNAPSHOT
ARG GCC_PKG
RUN printf '%s\n' '#!/bin/sh' 'for i in 1 2 3 4 5 6; do apt-get update && apt-get install -y --no-install-recommends "$@" && exit 0; echo "apt try $i failed"; sleep 60; done; exit 1' > /usr/local/bin/apt-retry \
 && chmod 755 /usr/local/bin/apt-retry \
 && printf '%s\n' 'APT::Update::Error-Mode "any";' 'Acquire::Retries "10";' 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99ws \
 && apt-retry ca-certificates \
 && sed -i -E "s#https?://(archive|security)\.ubuntu\.com/ubuntu/?#https://snapshot.ubuntu.com/ubuntu/${APT_SNAPSHOT}/#" /etc/apt/sources.list \
 && ! grep -E '^deb .*(archive|security)\.ubuntu\.com' /etc/apt/sources.list
# First line: the packages of swap-engine.yaml for Linux. Second line: what else the runner image already has and
# the build uses.
RUN apt-retry autoconf build-essential pkg-config libtool ccache make cmake gcc g++ git curl lbzip2 gperf \
      automake bison bzip2 file libtool-bin patch perl python3 unzip xz-utils zip desktop-file-utils libglib2.0-0 procps \
 && test "$(dpkg-query -W -f '${Version}' gcc-11)" = "$GCC_PKG" && test "$(dpkg-query -W -f '${Version}' g++-11)" = "$GCC_PKG"
ARG CMAKE_VERSION
ARG CMAKE_SHA256
# In /usr/local/bin like on the runner, ahead of Ubuntu's 3.22.1 in /usr/bin
RUN curl -fsSL --retry 5 -o /tmp/cmake.tgz "https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-linux-x86_64.tar.gz" \
 && echo "${CMAKE_SHA256}  /tmp/cmake.tgz" | sha256sum -c - && tar -xzf /tmp/cmake.tgz --strip-components=1 -C /usr/local && rm /tmp/cmake.tgz \
 && test "$(cmake --version | head -1)" = "cmake version ${CMAKE_VERSION}"
ARG RUST_VERSION
ARG RUST_DIST
ARG RUST_TARGET
ARG RUSTC_SHA256
ARG CARGO_SHA256
ARG RUSTSTD_SHA256
ENV RUST_DIR=/home/runner/.rustup/toolchains/${RUST_VERSION}-${RUST_TARGET}
RUN set -e; mkdir -p /tmp/rust "$RUST_DIR"; cd /tmp/rust; \
    for c in "rustc $RUSTC_SHA256" "cargo $CARGO_SHA256" "rust-std $RUSTSTD_SHA256"; do \
      n="${c% *}-${RUST_VERSION}-${RUST_TARGET}"; \
      curl -fsSL --retry 5 -o r.tar.xz "${RUST_DIST}/${n}.tar.xz"; echo "${c#* }  r.tar.xz" | sha256sum -c -; \
      tar -xJf r.tar.xz; "./${n}/install.sh" --prefix="$RUST_DIR" --disable-ldconfig; rm -rf "$n" r.tar.xz; \
    done; rm -rf /tmp/rust
ARG JDK_URL
ARG JDK_SHA256
ARG JDK_DIR
RUN curl -fsSL --retry 5 -o /tmp/jdk.tgz "$JDK_URL" && echo "${JDK_SHA256}  /tmp/jdk.tgz" | sha256sum -c - \
 && mkdir -p "$JDK_DIR" && tar -xzf /tmp/jdk.tgz --strip-components=1 -C "$JDK_DIR" && rm /tmp/jdk.tgz
ENV JAVA_HOME=${JDK_DIR} PATH=${JDK_DIR}/bin:${RUST_DIR}/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
# The caller's uid under the runner's name: Java reads the home folder from passwd.
ARG RUID
ARG RGID
RUN groupadd -o -g "$RGID" runner && useradd -o -u "$RUID" -g runner -M -d /home/runner -s /bin/bash runner \
 && mkdir -p /home/runner/work /home/runner/.cargo /home/runner/.gradle \
 && chown runner:runner /home/runner /home/runner/work /home/runner/.cargo /home/runner/.gradle
RUN java -version && rustc --version && cargo --version && gcc --version

FROM build AS compare
RUN apt-retry squashfs-tools
DOCKEREOF

BARGS=()
for a in BASE_IMAGE APT_SNAPSHOT GCC_PKG CMAKE_VERSION CMAKE_SHA256 RUST_VERSION RUST_DIST RUST_TARGET RUSTC_SHA256 CARGO_SHA256 RUSTSTD_SHA256 JDK_URL JDK_SHA256 JDK_DIR; do
    BARGS+=(--build-arg "$a=${!a}")
done
BARGS+=(--build-arg "RUID=$(id -u)" --build-arg "RGID=$(id -g)" --platform linux/amd64)
IMAGE="ashigarudesktop-build:${WS_RUN_ID}" CMP_IMAGE="ashigarudesktop-compare:${WS_RUN_ID}"
ws_track_image "$IMAGE"; ws_track_image "$CMP_IMAGE"
ws_section "Build image (Ubuntu 22.04 as of ${APT_SNAPSHOT}, Rust ${RUST_VERSION}, ${JDK_NAME})"
# shellcheck disable=SC2046
ws_ctr build $([[ "$NO_CACHE" != true ]] || echo --no-cache) "${BARGS[@]}" --target build -t "$IMAGE" "${WS_WORKDIR}/ctx" \
    || ws_no_verdict "build image failed (no source was compiled)"
ws_ctr build "${BARGS[@]}" --target compare -t "$CMP_IMAGE" "${WS_WORKDIR}/ctx" \
    || ws_no_verdict "compare image failed (no source was compiled)"
ws_ok "Images ready: $IMAGE, $CMP_IMAGE"

# Both build steps: the runner's folders and variables, as the caller, with download folders of this run only.
# shellcheck disable=SC2207
RUN_ARGS=(--platform linux/amd64 $(ws_user_flags) -e HOME="$RHOME" -e USER=runner -e CI=true -e GITHUB_ACTIONS=true
    -e GITHUB_WORKSPACE="$RSRC" -v "${WS_WORKDIR}/work:${RHOME}/work" -v "${CH}:${RHOME}/.cargo" -v "${GH}:${RHOME}/.gradle" -w "$RSRC")

# ---- Swap engine: Rust and Monero C++, as swap-engine.yaml ----
ws_section "Swap engine: fetch.sh, then cargo build -p ashigaru-swap (Rust ${RUST_VERSION})"
ELOG="${WS_WORKDIR}/engine.log" ENGINE="${WS_WORKDIR}/built/libashigaru_swap.so"
CTR="ashigarudesktop-engine-${WS_RUN_ID}"; ws_track_container "$CTR"
if ! ws_ctr run --name "$CTR" "${RUN_ARGS[@]}" -e CARGO_HTTP_MULTIPLEXING=false -e CARGO_NET_RETRY=10 -e CARGO_TERM_COLOR=never \
        -e T="$RUST_TARGET" -v "${WS_WORKDIR}/built:/out" "$IMAGE" bash -c '
        set -euo pipefail; umask 022
        swap-engine/fetch.sh
        [ -f swap-engine/Cargo.lock.overlay ] || { echo "no Cargo.lock.overlay: the release needs one"; exit 1; }
        # The tag writes its compiler settings itself: path maps and SOURCE_DATE_EPOCH (the commit time).
        export GITHUB_ENV=/tmp/github-env; : > "$GITHUB_ENV"
        bash .github/scripts/swap-engine-build-env.sh "$T"
        while IFS= read -r l; do echo "env: $l"; export "${l?}"; done < "$GITHUB_ENV"
        cd swap-engine/build/eigenwallet
        : > /out/engine-compile-started
        CARGO_PROFILE_RELEASE_STRIP=symbols CARGO_PROFILE_RELEASE_LTO=thin CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 \
            cargo build -p ashigaru-swap --lib --target "$T" --release --locked
        cp "target/$T/release/libashigaru_swap.so" /out/
        # The source archives Monero downloads for its own libraries (their sha256 is pinned in monero-depends)
        find target/debug/monero-depends -type f -path "*/sources/*" ! -name ".*" -exec sha256sum {} + | sed "s#  .*/#  #" | sort -k2 > /out/monero-depends-sources.txt || true' \
        2>&1 | tee "$ELOG"; then
    [[ -f "${WS_WORKDIR}/built/engine-compile-started" ]] || ws_no_verdict "fetching the engine's source failed; see $ELOG"
    build_failed "Swap engine build" "$ELOG" "$(native_failure_kind "$ELOG")"
fi
[[ -s "$ENGINE" ]] || ws_no_verdict "the engine build succeeded but libashigaru_swap.so is missing"
ENGINE_HASH="$(ws_sha256 "$ENGINE")"
ws_ok "Built: libashigaru_swap.so sha256 ${ENGINE_HASH} (release SHA256SUMS: ${ENGINE_PUB})"
EW="${SRC}/swap-engine/build/eigenwallet"
# ws-buildlock skips folders named "build": give it the lockfile cargo used, to name the packages from git.
cp "${EW}/Cargo.lock" "${WS_WORKDIR}/built/Cargo.lock"
# The compiler output is large; it is only useful when the engine differs.
if [[ "$ENGINE_HASH" == "$ENGINE_PUB" && "$WS_KEEP" != 1 ]]; then rm -rf -- "${EW}/target"; fi

# ---- AppImage, as package-platforms.yaml ----
ws_section "AppImage: gradlew packageAppImage (${JDK_NAME})"
mkdir -p "${SRC}/src/main/resources/linux-x86-64"
cp "$ENGINE" "${SRC}/src/main/resources/linux-x86-64/"
GLOG="${WS_WORKDIR}/gradle.log"
CTR="ashigarudesktop-gradle-${WS_RUN_ID}"; ws_track_container "$CTR"
if ! ws_ctr run --name "$CTR" "${RUN_ARGS[@]}" -e VERSION="$VERSION" "$IMAGE" bash -c '
        set -euo pipefail; umask 022
        ./gradlew --no-daemon --console=plain packageAppImage' 2>&1 | tee "$GLOG"; then
    build_failed "Gradle build" "$GLOG" "$(ws_gradle_failure_kind "$GLOG")"
fi
BUILT="${SRC}/build/distributions/${PKG_NAME}"
[[ -f "$BUILT" && "$(stat -c %s "$BUILT")" -gt 1048576 ]] || ws_no_verdict "build succeeded but ${PKG_NAME} is missing or truncated"
cp -p "$BUILT" "${WS_WORKDIR}/built/"; BUILT="${WS_WORKDIR}/built/${PKG_NAME}"
ws_ok "Built: ${PKG_NAME} sha256 $(ws_sha256 "$BUILT")"

# ---- build-lock.json: what the build fetched (GitLab #1000, ABS B10). Never changes the verdict. ----
ws_section "Build record (ws-buildlock; verdict unaffected)"
BL_NOTE="build-lock: none (see build-lock.log)."
cp "${WS_WORKDIR}/built/Cargo.lock" "${SRC}/swap-engine/Cargo.lock"
if ws_ctr run --rm "${RUN_ARGS[@]}" -v "$WS_WORKDIR":/w "$IMAGE" bash -c '
        curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" \
        && echo "$2  /w/ws-buildlock.sh" | sha256sum -c --quiet - \
        && bash /w/ws-buildlock.sh --out /w/bl-staging --gradle-home "$HOME/.gradle" --cargo-home "$HOME/.cargo" --src "$PWD" \
             --app-id "$3" --version "$4" --platform linux --commit "$5"' \
        sh "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "$COMMIT" > "${WS_WORKDIR}/build-lock.log" 2>&1 \
    && grep -q "\"commit\":\"${COMMIT}\"" "${WS_WORKDIR}/bl-staging/build-lock.json" 2>/dev/null; then
    mv -T "${WS_WORKDIR}/bl-staging" "${WS_WORKDIR}/build-lock"
    BL="${WS_WORKDIR}/build-lock/build-lock.json"
    bl_rows() { grep -c "\"ecosystem\":\"$1\"" "$BL" || true; }
    BL_NOTE="build-lock/build-lock.json sha256 $(ws_sha256 "$BL"): $(bl_rows gradle) Gradle files, $(bl_rows cargo) Rust packages, $(bl_rows committed) compiled files in the repo (ws-buildlock, this build's downloads only)."
    ws_ok "$BL_NOTE"
else
    ws_warn "No usable build-lock.json; see ${WS_WORKDIR}/build-lock.log (verdict unaffected)"
fi
rm -f -- "${SRC}/swap-engine/Cargo.lock"

# ---- Comparison in the compare image: the file (verdict), then what is inside (evidence) ----
cat > "${WS_WORKDIR}/compare.sh" << 'COMPARE'
#!/bin/bash
# Reads both AppImages as data; nothing from the official file is run.
set -uo pipefail
cd /w; OFF="/w/$PKG_NAME"; BLT="/w/built/$PKG_NAME"; D=/w/comparison-detail.txt; L=/w/files-differing.txt; N=/w/not-rebuilt.txt
h() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
OH=$(h "$OFF"); BH=$(h "$BLT")
printf '%s\n' "official sha256: $OH ($(stat -c %s "$OFF") bytes)" "rebuilt  sha256: $BH ($(stat -c %s "$BLT") bytes)" | tee "$D"
V=not_reproducible; [[ -n "$OH" && "$OH" == "$BH" ]] && V=reproducible
O=/w/ex/official; B=/w/ex/built; mkdir -p /w/ex; : > "$L"; : > "$N"
# An AppImage is an ELF runtime with a SquashFS behind it
offset() { readelf -h "$1" 2>/dev/null | awk '/Start of section headers/ {o=$5} /Size of section headers/ {s=$5} /Number of section headers/ {n=$5} END {print o + s * n}'; }
# appimagetool stores a 16-byte checksum of the packed files in the runtime (section .digest_md5). It is set to zero
# here, so that the ready-made program itself is compared and listed, not a number that follows the file times.
zero_digest() {  # runtime
    local o="" s=""
    read -r o s < <(readelf -S -W "$1" 2>/dev/null | sed 's/^ *\[ *[0-9]*\] *//' | awk '$1 == ".digest_md5" {print $4, $5}')
    [[ -n "$o" && -n "$s" ]] || return 0
    dd if=/dev/zero of="$1" bs=1 seek=$((16#$o)) count=$((16#$s)) conv=notrunc status=none
}
unpack() {  # file dir
    local at; at=$(offset "$1"); [[ "$at" -gt 0 ]] || return 1
    head -c "$at" "$1" > "$2.runtime" && zero_digest "$2.runtime" && unsquashfs -no-xattrs -q -n -o "$at" -d "$2" "$1" > /dev/null \
        && jimage extract --dir "$2-modules" "$2/usr/lib/runtime/lib/modules" \
        && unsquashfs -s -o "$at" "$1" | grep -E 'Creation|Compression|Block size|inodes' > "$2.superblock"
}
INNER="Unpacking failed: no comparison of the files inside."; TIMES=""; EN=""
if unpack "$OFF" "$O" && unpack "$BLT" "$B"; then
    cd /w/ex
    diff -rq --no-dereference official built > "$L"; T=$(grep -c . "$L")
    diff -rq official-modules built-modules > /w/modules-differing.txt; M=$(grep -c . /w/modules-differing.txt)
    lst() { ( cd "$1" && find . -printf '%y %m %p -> %l\n' | sort -k3 ); }
    MO=$(diff <(lst official) <(lst built) | tee /w/diff_modes.txt | grep -c '^[<>]')
    RT=differs; cmp -s official.runtime built.runtime && RT=identical
    INNER="Files inside: ${T} of $(find official -type f | wc -l) differ. In the Java image (usr/lib/runtime/lib/modules) ${M} of $(find official-modules -type f | wc -l) files differ. File type/mode/name lines differing: ${MO}. AppImage runtime, without its checksum of the packed files: ${RT}."
    if [[ "$V" != reproducible && "$T$M$MO$RT" == 000identical ]]; then
        INNER="${INNER} So every file inside is identical; only SquashFS metadata, such as file times, differs ($(cmp -l "$OFF" "$BLT" 2>/dev/null | wc -l) bytes)."
    fi
    ft() { find "$1" -printf '%T@\n' | sort -n | sed -n '1p;$p' | while IFS= read -r t; do date -u -d "@${t%.*}" '+%F %T'; done | uniq | paste -sd'~' | sed 's/~/ to /'; }
    TIMES="Times of the files inside, UTC: official $(ft official); rebuilt $(ft built)."
    E=com.sparrowwallet.sparrow/linux-x86-64/libashigaru_swap.so
    EO=$(h "official-modules/$E"); EB=$(h "built-modules/$E"); ES=differs; [[ -n "$EO" && "$EO" == "$EB" ]] && ES=identical
    EN="Swap engine libashigaru_swap.so, rebuilt from source: ${ES}. Official AppImage ${EO:-missing}; rebuilt ${EB:-missing}; release SHA256SUMS ${ENGINE_PUB}."
    { echo "--- files ---"; cat "$L"; echo "--- files in lib/modules ---"; cat /w/modules-differing.txt; echo "--- type, mode, name ---"; cat /w/diff_modes.txt
      echo "--- SquashFS official / rebuilt ---"; cat official.superblock built.superblock; } >> "$D"
    cat /w/modules-differing.txt >> "$L"
    # Every ready-made compiled file in the official AppImage: ELF, PE, Mach-O or ar by its first bytes, nested jars,
    # and Tor's packed files. The engine is left out: it is rebuilt.
    { echo official.runtime; find official official-modules -type f ! -name '*.class' ! -path "official-modules/$E" -print0 | perl -0ne '
        chomp; my $p=$_; my $b=""; if (open(my $f,"<:raw",$p)) { read($f,$b,8); }
        # cafebabe is a Mach-O file for several CPUs only with a small count; Java classes have their version there
        my $fat = $b =~ /^\xca\xfe\xba\xbe/ && unpack("N",substr($b,4,4)."\0\0\0\0") < 45;
        print "$p\n" if $fat || $b =~ /^(\x7fELF|MZ|\xcf\xfa\xed\xfe|\xce\xfa\xed\xfe|!<arch>)/ || $p =~ /\.jar$/ || $p =~ /kmp\.tor\.resource.*\.gz$/;' | sort
    } | while IFS= read -r p; do
        case "$p" in
            official.runtime) o="AppImage runtime (inside appimagetool; checksum field zeroed)" ;;
            official-modules/javafx.*) o="JavaFX (Maven)" ;;
            *kmp.tor.resource*) o="Tor (kmp-tor, Maven)" ;;
            *sparrowwallet.drongo/native/*) o="libsecp256k1 (committed in the source)" ;;
            *com/sun/jna/*) o="JNA (Maven)" ;;
            *libargon2*) o="Argon2 (argon2-jvm, Maven)" ;;
            official/usr/bin/Ashigaru|official/usr/lib/libapplauncher.so|official/usr/lib/runtime/*|official-modules/java.*|official-modules/jdk.*) o="Java runtime (Temurin)" ;;
            *) o="other" ;;
        esac
        a=$(h "$p"); b=$(h "built${p#official}"); c="differs in ours"; [[ "$a" == "$b" ]] && c="same in ours"; [[ -n "$b" ]] || c="missing in ours"
        printf '%s | %s | %s | %s\n' "$a" "$o" "$c" "${p#official}"
    done | sed -E 's#\| -modules/#| lib/modules:/#; s#\| \.runtime$#| (start of the AppImage)#' > "$N"
fi
printf '%s\n' "official sha256 ${OH}; rebuilt ${BH}." "$INNER" "$EN" "$TIMES" | tee -a "$D" > /w/cmp-notes.txt
sed 1d /w/cmp-notes.txt
echo "$V" > /w/cmp-verdict.txt
COMPARE

ws_section "Comparing (AppImage file = verdict; files inside = evidence)"
CMP="ashigarudesktop-cmp-${WS_RUN_ID}"; ws_track_container "$CMP"
# shellcheck disable=SC2046
ws_ctr run --platform linux/amd64 $(ws_user_flags) --name "$CMP" -e PKG_NAME="$PKG_NAME" -e ENGINE_PUB="$ENGINE_PUB" \
    -v "$WS_WORKDIR":/w "$CMP_IMAGE" bash /w/compare.sh 2>&1 | tee "${WS_WORKDIR}/compare.log" \
    || ws_no_verdict "comparison failed (see compare.log)"
[[ -s "${WS_WORKDIR}/cmp-verdict.txt" ]] || ws_no_verdict "comparison produced no verdict (see compare.log)"
VERDICT="$(cat "${WS_WORKDIR}/cmp-verdict.txt")"
ws_diff_preview "${WS_WORKDIR}/files-differing.txt"
NR="${WS_WORKDIR}/not-rebuilt.txt"
NRN="$(grep -c . "$NR" || true) ready-made compiled files inside the AppImage (full list with sha256 in the log)"
[[ -s "$NR" ]] || NRN="the ready-made compiled files inside the AppImage (list not made: an AppImage could not be unpacked)"
ws_section "Not rebuilt: $(grep -c . "$NR" || true) ready-made files in the official AppImage (sha256 | origin | ours | path)"
cat "$NR"
ws_info "Full comparison: ${WS_WORKDIR}/comparison-detail.txt | not rebuilt: ${NR} | Monero source archives: ${WS_WORKDIR}/built/monero-depends-sources.txt"

# The notes name the main ones; the other Java runtime files are one count.
MAIN="$(grep -vE '\| Java runtime \(Temurin\) \|' "$NR" || true; grep -E '/(libjvm\.so|libapplauncher\.so|bin/Ashigaru|bin/java)$' "$NR" || true)"
NOTES="Ashigaru Desktop ${TAG} ${BTYPE} (${ARCH}), built from ${COMMIT} on Ubuntu 22.04 with ${JDK_NAME}, Rust ${RUST_VERSION}, gcc ${GCC_PKG} and CMake ${CMAKE_VERSION}; verdict is the whole-file sha256 of ${PKG_NAME} (ABS C12).
$(cat "${WS_WORKDIR}/cmp-notes.txt")
Not rebuilt: ${NRN}, plus the Java libraries from Maven, Rust's own standard library (linked into the engine) and appimagetool (build tool). The main ones:
${MAIN}
Upstream's test and lint steps (cargo test, cargo clippy, Gradle tests) were not run here.
${WRAP_NOTE}
${BL_NOTE}"
echo "$NOTES"
finish "$VERDICT" "$NOTES" "$(sed -n '2p' "${WS_WORKDIR}/cmp-notes.txt")"
