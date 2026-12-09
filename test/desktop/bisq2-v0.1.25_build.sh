#!/usr/bin/env bash
# ==============================================================================
# bisq2-v0.1.25_build.sh - Bisq 2 Desktop Reproducible Build Verification
# ==============================================================================
# Version:          v0.1.25
# Organization:     WalletScrutiny.com
# Last modified by: Daniel Andrei R. Garcia
# Last modified on: 2026-12-08
# Project:          https://github.com/bisq-network/bisq2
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
# Steps (deb/rpm): 1. get the official installer; 2. clone the tag in a container; 3. build an image, Debian
# 12 (deb) or Fedora 43 (rpm), with the Corretto JDK the release bundles; 4. build the installers with a
# fresh Gradle home (Gradle resolves the official sandy and tor binaries and checks them by the sha256 the tag
# pins); 5. record the build's downloads in build-lock/build-lock.json (GitLab #1000); 6. compare whole-file
# sha256 (the verdict) and list every differing file (evidence).
# Steps (sandy): the sandy binary Bisq bundles is also its own release (bisq-network/sandy). It gets its own
# verdict: rebuilt from the tag of the version Bisq pins, in that tag's reproduce.Dockerfile, and its
# x86_64-unknown-linux-musl archive compared byte for byte with the release asset.
# Shared steps come from ws-rb-core, pinned by sha256 below (GitLab #1023). Offline: WS_LIB_FILE=/path.
# Design notes and changelog: ws-notes/script-notes/desktop/bisq2/changelog.md (not in this file)
# ==============================================================================

set -euo pipefail
# Checkout files are packed into the jars with their on-disk mode; pin it (as in bisq1desktop).
umask 022

SCRIPT_VERSION="v0.1.25"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1 || true)"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "Script: bisq2-v0.1.25_build.sh ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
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

APP_ID="bisq2"
REPO_URL="https://github.com/bisq-network/bisq2"
SANDY_REPO="https://github.com/bisq-network/sandy"
SANDY_TARGET="x86_64-unknown-linux-musl"
GIT_IMAGE="docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf"
# debian:12, amd64 manifest of the index; its dpkg packs xz in blocks like the official deb (zstd on Ubuntu).
BASE_IMAGE="docker.io/library/debian:12@sha256:bcaa875e17c4f1b71b5713e1ae5ae9ae71d1c4613ddd356fce7a6f5c27b6a82e"
FEDORA_IMAGE="docker.io/library/fedora:43@sha256:f01112b9a1f1d0504ad962d9adfa401425033f8ab067e0a821904ebdde5b8ca5"
# The JDK the official 2.1.16 installers bundle (lib/runtime/release: Corretto-21.0.13.1.2). Since 2.1.16 the
# build's verifyBuildEnvironment needs vendor Amazon.com Inc. and Java 21.0.13.1 or later; Zulu fails it.
JDK_NAME="amazon-corretto-21.0.13.1.2-linux-x64"
JDK_URL="https://corretto.aws/downloads/resources/21.0.13.1.2/${JDK_NAME}.tar.gz"
JDK_SHA256="2aaa2a9a43143b20ff0b28c8d0da27407b97dc40b160d9a2f60a26965815e948"
# ws-buildlock (GitLab #1000), pinned like the library
BUILDLOCK_REV="6eb3c49f860de9b6fbe152cb0c71dd9a4413a979"
BUILDLOCK_SHA256="fc1d41a45cd1fb455edab9478078c827937761c85966272f4487930f718f8812"

VERSION="" ARCH="" BTYPE="" OFFICIAL_BINARY="" NO_CACHE=false
OFFICIAL_HASH="" COMMIT="N/A"

usage() {
    cat << USAGE
Bisq 2 Desktop Reproducible Build Verification Script (${SCRIPT_VERSION})

Usage: $(basename "$0") --version <version> [--arch x86_64-linux-gnu] [--type deb|rpm|sandy] [--binary <file|dir>]
  --version <version>    Bisq 2 version, e.g. 2.1.16 (read from a Bisq-<ver>.<type> name given to --binary
                         when omitted)
  --arch <arch>          x86_64-linux-gnu (also x86_64-linux)
  --type <type>          deb (default) | rpm: the installer, whole-file verdict
                         sandy: the sandy release archive this Bisq version pins, its own verdict
  --binary <file|dir>    Local official file (or a dir holding it); --apk is an alias.
  --no-cache             Build images without cache.   --keep-container  Keep containers and images.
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

# A failed build: ftbfs only when the log names the source's own fault (a compiler error), else no verdict.
build_failed() {  # label log kind
    case "$3" in
        source*)
            ws_write_yaml ftbfs "$1 failed for ${VERSION} (${3}). See $(basename "$2")." "$OFFICIAL_HASH"
            ws_results_block "$APP_ID" N/A "$VERSION" N/A ftbfs "$OFFICIAL_HASH" "$COMMIT" "$1 failed: $3"
            exit 1 ;;
        *) ws_no_verdict "$1 failed (${3}); see $2" ;;
    esac
}

# The official file: --binary (file, or dir holding NAME), else the download. Sets OFFICIAL and OFFICIAL_HASH.
get_official() {  # name url [sha256]
    local cand
    OFFICIAL="${WS_WORKDIR}/$1"
    if [[ -n "$OFFICIAL_BINARY" ]]; then
        cand="$OFFICIAL_BINARY"
        [[ ! -d "$cand" ]] || cand="$cand/$1"
        [[ -f "$cand" ]] || ws_invalid "--binary: no $1 at $OFFICIAL_BINARY"
        [[ "$(basename "$cand")" == "$1" ]] || ws_invalid "--binary $(basename "$cand") is not $1 (check --version and --type)"
        ws_info "Using provided official file: $cand"
        cp "$cand" "$OFFICIAL"
    else
        ws_info "Downloading official: $2"
        ws_fetch "$2" "$OFFICIAL" "${3:-}"
    fi
    OFFICIAL_HASH="$(ws_sha256 "$OFFICIAL")"
    ws_ok "Official: $1 sha256 ${OFFICIAL_HASH}"
}

# Commit time of a checkout, read in a container (the host needs no git).
commit_epoch() {
    # shellcheck disable=SC2046
    ws_ctr run --rm $(ws_user_flags) -e HOME=/tmp -v "$1:/s:ro" --entrypoint git "$GIT_IMAGE" \
        -c safe.directory='*' -C /s log -1 --format=%ct HEAD
}

# ---- sandy: its own verdict (ABS C12) ----
verify_sandy() {
    local tor_kts="${SRC}/tor/tor/build.gradle.kts" meta="${SRC}/gradle/verification-metadata.xml"
    local sv name pin ssrc cargo img log epoch df built k
    sv="$(sed -nE 's/^val sandyVersion = "([0-9.]+)"$/\1/p' "$tor_kts" 2>/dev/null | head -1 || true)"
    [[ -n "$sv" ]] || ws_invalid "Bisq ${VERSION} pins no sandy version (${tor_kts#"$WS_WORKDIR"/}); --type sandy needs 2.1.16 or later"
    name="sandy-${sv}-${SANDY_TARGET}.tar.gz"
    pin="$(grep -A1 "artifact name=\"${name}\"" "$meta" | sed -nE 's/.*sha256 value="([0-9a-f]{64})".*/\1/p' | head -1 || true)"
    [[ -n "$pin" ]] || ws_no_verdict "no sha256 pin for ${name} in the tag's verification-metadata.xml"
    ws_info "Bisq ${VERSION} pins sandy ${sv}: ${name} sha256 ${pin}"
    get_official "$name" "${SANDY_REPO}/releases/download/v${sv}/${name}" "$pin"

    ssrc="${WS_WORKDIR}/sandy-src"; cargo="${WS_WORKDIR}/sandy-cargo"; mkdir -p "$cargo"
    ws_git_checkout "$GIT_IMAGE" "$SANDY_REPO" "v${sv}" "$ssrc"
    COMMIT="$WS_COMMIT"
    [[ -f "${ssrc}/scripts/reproduce.Dockerfile" ]] || ws_no_verdict "sandy v${sv} has no scripts/reproduce.Dockerfile"
    epoch="$(commit_epoch "$ssrc")" || ws_no_verdict "could not read the commit time of sandy v${sv}"
    # Upstream's own build environment; the only change is a fully qualified base image name (podman refuses
    # short names), same digest.
    df="${WS_WORKDIR}/sandy.Dockerfile"
    sed -E 's#^(FROM( --platform=[^ ]+)? )debian:#\1docker.io/library/debian:#' "${ssrc}/scripts/reproduce.Dockerfile" > "$df"
    img="bisq2-sandy:${WS_RUN_ID}"; ws_track_image "$img"
    ws_section "sandy v${sv}: build image from its reproduce.Dockerfile"
    # shellcheck disable=SC2046
    ws_ctr build $([[ "$NO_CACHE" != true ]] || echo --no-cache) --platform linux/amd64 -f "$df" -t "$img" "$ssrc" \
        || ws_no_verdict "sandy build image failed (no source was compiled)"

    # As scripts/reproduce.sh: crates fetched with network, then built and packed without (release-*.sh of the tag).
    local -a run=(run --rm --platform linux/amd64 -e HOME=/tmp -e CARGO_HOME=/tmp/cargo -v "${ssrc}:/tmp/sandy" -v "${cargo}:/tmp/cargo" -w /tmp/sandy)
    # shellcheck disable=SC2046
    ws_ctr "${run[@]}" $(ws_user_flags) "$img" sh -euc 'scripts/release-fetch.sh' 2>&1 | tee "${WS_WORKDIR}/sandy-fetch.log" \
        || ws_no_verdict "sandy crate fetch failed (see sandy-fetch.log)"
    log="${WS_WORKDIR}/sandy-build.log"
    ws_section "sandy v${sv}: build ${SANDY_TARGET} (no network)"
    # shellcheck disable=SC2046
    if ! ws_ctr "${run[@]}" $(ws_user_flags) --network none -e CARGO_NET_OFFLINE=true -e SOURCE_DATE_EPOCH="$epoch" "$img" \
            sh -euc 'scripts/release-build.sh "$1" && scripts/release-pack.sh "$1"' sh "$SANDY_TARGET" 2>&1 | tee "$log"; then
        k=unknown; grep -qE '^error(\[E[0-9]+\])?: |could not compile' "$log" && k="source: Rust compile error"
        build_failed "sandy ${sv} build" "$log" "$k"
    fi
    built="${ssrc}/dist/${name}"
    [[ -f "$built" ]] || ws_no_verdict "sandy build succeeded but ${name} is missing"
    cp "$built" "${WS_WORKDIR}/built-${name}"
    local bh oh_bin bh_bin v=not_reproducible notes
    bh="$(ws_sha256 "$built")"
    # Unpacked in a container (evidence only): the binary's own hash, and a listing diff.
    # shellcheck disable=SC2046
    ws_ctr run --rm $(ws_user_flags) -v "${WS_WORKDIR}:/w" -w /w --entrypoint sh "$GIT_IMAGE" -c '
        mkdir -p x-official x-built && tar -xzf "$1" -C x-official && tar -xzf "$2" -C x-built || exit 1
        for d in x-official x-built; do sha256sum $(find "$d" -type f -name sandy) | cut -d" " -f1 > "$d.sha"; done
        diff -r x-official x-built > sandy-diff.txt 2>&1; exit 0' sh "$(basename "$OFFICIAL")" "built-${name}" \
        || ws_no_verdict "could not unpack the sandy archives"
    oh_bin="$(cat "${WS_WORKDIR}/x-official.sha")"; bh_bin="$(cat "${WS_WORKDIR}/x-built.sha")"
    printf '%s\n' "official ${name}: ${OFFICIAL_HASH}" "rebuilt  ${name}: ${bh}" "Bisq ${VERSION} pin:      ${pin}" \
        "official sandy binary: ${oh_bin}" "rebuilt  sandy binary: ${bh_bin}" | tee "${WS_WORKDIR}/sandy-hashes.txt"
    [[ "$bh" != "$OFFICIAL_HASH" ]] || v=reproducible
    notes="sandy ${sv} (${SANDY_TARGET}), the sandbox binary Bisq 2 ${VERSION} bundles, rebuilt from tag v${sv} (${COMMIT}) in the tag's scripts/reproduce.Dockerfile with its release-fetch/release-build/release-pack scripts; own verdict (ABS C12), not Bisq's.
official archive sha256 ${OFFICIAL_HASH} (Bisq's pin ${pin}); rebuilt ${bh}.
sandy binary inside: official ${oh_bin}; rebuilt ${bh_bin}.
Deviation: the Dockerfile's base image is named docker.io/library/debian (same digest), since podman refuses short names."
    finish "$v" "$notes" "$( [[ "$v" == reproducible ]] || echo "archive sha256 differs; see sandy-diff.txt")"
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
BTYPE="${BTYPE:-deb}"
case "$BTYPE" in
    deb|rpm|sandy) ;;
    exe) ws_invalid "--type exe is not supported since v0.1.25: its CI workflow pins Zulu 21.0.11, which Bisq 2.1.16's build check refuses, and the wallet's builds: list deb and rpm only" ;;
    *) ws_invalid "Unsupported type: $BTYPE (deb|rpm|sandy)" ;;
esac
case "${ARCH:-x86_64-linux-gnu}" in
    x86_64-linux|x86_64-linux-gnu) ARCH=x86_64-linux-gnu ;;
    *) ws_invalid "Unsupported architecture: $ARCH (x86_64-linux-gnu)" ;;
esac
if [[ -z "$VERSION" && -n "$OFFICIAL_BINARY" && -f "$OFFICIAL_BINARY" ]]; then
    VERSION="$(basename "$OFFICIAL_BINARY" | sed -n 's/^Bisq-\([0-9][0-9.]*\)\.[a-z]*$/\1/p')"
fi
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] || ws_invalid "Missing or invalid --version: '${VERSION}' (e.g. 2.1.16)"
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

ws_workspace bisq2 "$VERSION" "${ARCH}_${BTYPE}"
cd "$WS_WORKDIR"
ws_section "Bisq 2 ${TAG} ${BTYPE} (${ARCH})"

SRC="${WS_WORKDIR}/src"
if [[ "$BTYPE" == sandy ]]; then
    ws_info "Cloning ${REPO_URL} at ${TAG} with submodules (for the sandy pin)..."
    ws_git_checkout "$GIT_IMAGE" "$REPO_URL" "$TAG" "$SRC"
    verify_sandy
fi

# ---- Official installer ----
if [[ "$BTYPE" == deb ]]; then PKG_NAME="Bisq-${VERSION}.deb" BUILT_NAME="bisq2_${VERSION}-1_amd64.deb"
else PKG_NAME="Bisq-${VERSION}.rpm" BUILT_NAME="bisq2-${VERSION}-1.x86_64.rpm"; fi
get_official "$PKG_NAME" "${REPO_URL}/releases/download/${TAG}/${PKG_NAME}"

# ---- Source: one clone in a container ----
ws_info "Cloning ${REPO_URL} at ${TAG} with submodules..."
ws_git_checkout "$GIT_IMAGE" "$REPO_URL" "$TAG" "$SRC"
COMMIT="$WS_COMMIT"

# Committed build tools (ABS C11): each gradle-wrapper.jar against Gradle's published checksum. Evidence only.
WRAP_NOTE=""
for w in "" tor/; do
    gv="$(sed -nE 's#^distributionUrl=.*/gradle-([0-9.]+)-(bin|all)\.zip.*#\1#p' "${SRC}/${w}gradle/wrapper/gradle-wrapper.properties" 2>/dev/null | head -1 || true)"
    [[ -n "$gv" ]] || continue
    pub="$(curl -fsSL --max-time 60 "https://services.gradle.org/distributions/gradle-${gv}-wrapper.jar.sha256" 2>/dev/null || true)"
    got="$(ws_sha256 "${SRC}/${w}gradle/wrapper/gradle-wrapper.jar")"
    if [[ -z "$pub" ]]; then n="unchecked (Gradle ${gv} checksum not fetched)"
    elif [[ "$pub" == "$got" ]]; then n="matches Gradle ${gv}'s published checksum"
    else n="${got} is NOT Gradle ${gv}'s published ${pub}"; fi
    WRAP_NOTE="${WRAP_NOTE}${w}gradle/wrapper/gradle-wrapper.jar ${n}. "
done
ws_info "$WRAP_NOTE"

# ---- Build image ----
IMAGE="bisq2-builder:${WS_RUN_ID}"
ws_track_image "$IMAGE"
# The official deb and rpm come from two hosts: the rpm's jars are deflated by zlib-ng (RPM 6.0.2, requires
# zlib-ng-compat), the deb's by classic zlib. So: deb on Debian 12, rpm on Fedora 43 (RPM 6.0.2, zlib-ng).
if [[ "$BTYPE" == deb ]]; then
    OS_NAME="Debian 12"
    OS_STEPS="FROM ${BASE_IMAGE}
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y git curl wget unzip fakeroot rpm dpkg cpio binutils procps libasound2 libxi6 libxrender1 libxtst6 apt-transport-https gnupg lsb-release tor && rm -rf /var/lib/apt/lists/*"
else
    OS_NAME="Fedora 43"
    # generateInstallers builds deb and rpm, so dpkg too. The libraries jpackage resolves into the rpm's Requires
    # must be installed (official: alsa-lib, libX11, libXau, libXext, libXi, libXrender, libXtst, libxcb,
    # xdg-utils, zlib-ng-compat).
    OS_STEPS="FROM ${FEDORA_IMAGE}
RUN dnf -y install git curl wget unzip cpio binutils procps-ng rpm-build dpkg findutils diffutils tar gzip xz glibc-common alsa-lib libX11 libXau libXext libXi libXrender libXtst libxcb xdg-utils zlib-ng-compat && dnf clean all"
fi
ws_section "Build image (${OS_NAME}, ${JDK_NAME})"
# shellcheck disable=SC2046
ws_ctr build $([[ "$NO_CACHE" != true ]] || echo --no-cache) --platform linux/amd64 -t "$IMAGE" - <<DOCKEREOF || ws_no_verdict "build image failed (no source was compiled)"
${OS_STEPS}
ENV TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
# The build runs as root in the container: package files are owned by root without a fakeroot wrapper.
RUN printf '#!/bin/sh\nexec "\$@"\n' > /usr/local/bin/fakeroot && chmod 755 /usr/local/bin/fakeroot
RUN curl -fsSL --retry 3 -o /tmp/jdk.tgz ${JDK_URL} \\
 && echo "${JDK_SHA256}  /tmp/jdk.tgz" | sha256sum -c - \\
 && mkdir -p /usr/lib/jvm && tar -xzf /tmp/jdk.tgz -C /usr/lib/jvm && rm /tmp/jdk.tgz
ENV JAVA_HOME=/usr/lib/jvm/${JDK_NAME}
ENV PATH=/usr/lib/jvm/${JDK_NAME}/bin:\$PATH
RUN java -version
DOCKEREOF
ws_ok "Image ready: $IMAGE"

# ---- Build: a fresh Gradle home, only this build's downloads (GitLab #1000) ----
GH="${WS_WORKDIR}/gradle-home"; mkdir -p "$GH"
LOG="${WS_WORKDIR}/build.log"
CTR="bisq2-build-${WS_RUN_ID}"; ws_track_container "$CTR"
ws_section "Build: gradlew clean build -x test; generateInstallers"
if ! ws_ctr run --platform linux/amd64 --name "$CTR" -e GRADLE_USER_HOME=/gradle-home \
        -e JAVA_TOOL_OPTIONS="-Duser.timezone=UTC -Dfile.encoding=UTF-8" \
        -v "$SRC":/build/bisq2 -v "$GH":/gradle-home -w /build/bisq2 "$IMAGE" bash -c '
        set -e; umask 022
        git config --global --add safe.directory "*"
        export SOURCE_DATE_EPOCH="$(git log -1 --format=%ct HEAD)"
        echo "[INFO] SOURCE_DATE_EPOCH: $SOURCE_DATE_EPOCH"
        ./gradlew --no-daemon clean build -x test
        ./gradlew --no-daemon :apps:desktop:desktop-app-launcher:clean
        ./gradlew --no-daemon :apps:desktop:desktop-app-launcher:generateInstallers' 2>&1 | tee "$LOG"; then
    build_failed "Gradle build" "$LOG" "$(ws_gradle_failure_kind "$LOG")"
fi
BUILT="${SRC}/apps/desktop/desktop-app-launcher/build/packaging/jpackage/packages/${BUILT_NAME}"
[[ -f "$BUILT" && "$(stat -c %s "$BUILT")" -gt 1048576 ]] || ws_no_verdict "build succeeded but ${BUILT_NAME} is missing or truncated"
mkdir -p "${WS_WORKDIR}/built"; cp "$BUILT" "${WS_WORKDIR}/built/"; BUILT="${WS_WORKDIR}/built/${BUILT_NAME}"
ws_ok "Built: ${BUILT_NAME} sha256 $(ws_sha256 "$BUILT")"

# ---- build-lock.json: what the build fetched (GitLab #1000, ABS B10). Never changes the verdict. ----
ws_section "Build record (ws-buildlock; verdict unaffected)"
BL_NOTE="build-lock: none (see build-lock.log)."
if ws_ctr run --rm --platform linux/amd64 -v "$WS_WORKDIR":/w "$IMAGE" bash -c '
        git config --global --add safe.directory "*"
        curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" \
        && echo "$2  /w/ws-buildlock.sh" | sha256sum -c --quiet - \
        && bash /w/ws-buildlock.sh --out /w/bl-staging --gradle-home /w/gradle-home --src /w/src \
             --app-id "$3" --version "$4" --platform linux --commit "$5"' \
        sh "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "$COMMIT" > "${WS_WORKDIR}/build-lock.log" 2>&1 \
    && grep -q "\"commit\":\"${COMMIT}\"" "${WS_WORKDIR}/bl-staging/build-lock.json" 2>/dev/null; then
    mv -T "${WS_WORKDIR}/bl-staging" "${WS_WORKDIR}/build-lock"
    BL_NOTE="build-lock/build-lock.json sha256 $(ws_sha256 "${WS_WORKDIR}/build-lock/build-lock.json") (ws-buildlock, Gradle home of this build only)."
    ws_ok "$BL_NOTE"
else
    ws_warn "No usable build-lock.json; see ${WS_WORKDIR}/build-lock.log (verdict unaffected)"
fi

# ---- Comparison + evidence, in the build image ----
cat > "${WS_WORKDIR}/compare.sh" << 'COMPARE'
#!/bin/bash
set -uo pipefail
cd /w; OFF="/w/$PKG_NAME"; BLT="/w/built/$BUILT_NAME"; D=/w/comparison-detail.txt; L=/w/files-differing.txt
OH=$(sha256sum "$OFF" | cut -d' ' -f1); BH=$(sha256sum "$BLT" | cut -d' ' -f1)
printf '%s\n' "official sha256: $OH ($(stat -c %s "$OFF") bytes)" "rebuilt  sha256: $BH ($(stat -c %s "$BLT") bytes)" | tee "$D"
O=/w/ex/official; B=/w/ex/built; mkdir -p "$O" "$B"; : > "$L"
if [[ "$BTYPE" == deb ]]; then
    dpkg-deb -R "$OFF" "$O" && dpkg-deb -R "$BLT" "$B"; X=$?
    lst() { dpkg-deb --fsys-tarfile "$1" | tar -tv --numeric-owner | awk '{o=$1" "$2;$1=$2=$3=$4=$5="";print o$0}' | sort -k3; }
    { echo "--- deb members ---"; ar t "$OFF"; echo "vs"; ar t "$BLT"; } >> "$D"
else
    ( cd "$O" && rpm2cpio "$OFF" | cpio -idm --quiet ) && ( cd "$B" && rpm2cpio "$BLT" | cpio -idm --quiet ); X=$?
    lst() { rpm -qp --qf '[%{FILEMODES:octal} %{FILEUSERNAME}:%{FILEGROUPNAME} %{FILENAMES}\n]' "$1"; }
    { echo "--- rpm header ---"; for p in "$OFF" "$BLT"; do
        rpm -qp --qf 'RPMVERSION=%{RPMVERSION} PAYLOAD=%{PAYLOADCOMPRESSOR} BUILDHOST=%{BUILDHOST} BUILDTIME=%{BUILDTIME}\n' "$p"
        rpm -qp --requires "$p" | paste -sd' '; done; } >> "$D" 2>&1
fi
MODES=$(diff <(lst "$OFF" 2>/dev/null) <(lst "$BLT" 2>/dev/null) | tee /w/diff_modes.txt | grep -c '^[<>]')
AREAS="extraction failed: no file comparison"
if [[ "$X" -eq 0 ]]; then
    cd /w/ex; diff -rq --no-dereference official built > "$L"
    { echo "--- content differences ---"; diff -ru --no-dereference official built; } >> "$D" 2>&1
    n() { grep -cE "$1" "$L"; }
    T=$(wc -l < "$L"); APP=$(n 'opt/bisq2/lib/app[/ :]'); RT=$(n 'opt/bisq2/lib/runtime[/ :]')
    AREAS="Differing files: ${T} of $(find official -type f | wc -l) (Bisq app files: ${APP}; bundled Java runtime: ${RT}; other: $((T-APP-RT))). File type/mode/owner lines differing: ${MODES}."
    # Differing jars: the entries whose CRC or size differ (evidence, no extraction)
    grep -oE 'official/opt/bisq2/lib/app/[^ ]+\.jar' "$L" | while read -r j; do
        e() { unzip -v "$1" 2>/dev/null | awk 'NF>=8 && length($7)==8 && $7 ~ /^[0-9a-f]+$/ {print $8, $1, $7}' | sort; }
        echo "=== ${j#official/}"; diff <(e "$j") <(e "built/${j#official/}") | grep '^[<>]' | head -50
    done > /w/jar-entries.txt
fi
echo "$AREAS" | tee -a "$D"
jdk() { sed -n 's/^IMPLEMENTOR_VERSION="\(.*\)"/\1/p' "$1/opt/bisq2/lib/runtime/release" 2>/dev/null || true; }
JN="Bundled JDK: official $(jdk "$O"); rebuilt $(jdk "$B")."
# Markers Gradle writes into a JDK it provisioned itself: upstream's leak, never added here (Danny, 2026-12-08).
MK=$(cd "$O" && find opt/bisq2/lib/runtime -maxdepth 1 \( -name .ready -o -name provisioned.ok \) 2>/dev/null | sort | tr '\n' ' ')
[[ -z "$MK" ]] || JN="$JN Only in the official runtime, Gradle's JDK-provisioning markers (counted): ${MK% }."
[[ "$BTYPE" != deb ]] || JN="$JN deb members: official $(ar t "$OFF" | paste -sd' '); rebuilt $(ar t "$BLT" | paste -sd' ')."
echo "$JN" | tee -a "$D"
V=not_reproducible; [[ "$OH" == "$BH" ]] && V=reproducible
printf '%s\n' "official sha256 ${OH}; rebuilt ${BH}." "$AREAS" "$JN" > /w/cmp-notes.txt
echo "$V" > /w/cmp-verdict.txt
COMPARE

ws_section "Comparing (whole file = verdict; unpacked trees = evidence)"
CMP="bisq2-cmp-${WS_RUN_ID}"; ws_track_container "$CMP"
ws_ctr run --platform linux/amd64 --name "$CMP" -e BTYPE="$BTYPE" -e PKG_NAME="$PKG_NAME" -e BUILT_NAME="$BUILT_NAME" \
    -v "$WS_WORKDIR":/w "$IMAGE" bash /w/compare.sh 2>&1 | tee "${WS_WORKDIR}/compare.log" \
    || ws_no_verdict "comparison failed (see compare.log)"
[[ -s "${WS_WORKDIR}/cmp-verdict.txt" ]] || ws_no_verdict "comparison produced no verdict (see compare.log)"
VERDICT="$(cat "${WS_WORKDIR}/cmp-verdict.txt")"
ws_diff_preview "${WS_WORKDIR}/files-differing.txt"
ws_info "Full comparison: ${WS_WORKDIR}/comparison-detail.txt | jar entries: ${WS_WORKDIR}/jar-entries.txt"

NOTES="Bisq 2 ${TAG} ${BTYPE} (${ARCH}), built from ${COMMIT} on ${OS_NAME} with ${JDK_NAME}; verdict is the whole-file sha256 of ${PKG_NAME} (ABS C12).
$(cat "${WS_WORKDIR}/cmp-notes.txt")
${WRAP_NOTE}
Bundled sandy and tor are the official binaries, fetched and checked by the build against the tag's pinned sha256. sandy has its own verdict (--type sandy); tor (Tor Browser archive) is not rebuilt separately yet.
${BL_NOTE}"
echo "$NOTES"
finish "$VERDICT" "$NOTES" "$(sed -n '2p' "${WS_WORKDIR}/cmp-notes.txt")"
