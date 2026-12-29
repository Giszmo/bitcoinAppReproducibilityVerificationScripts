#!/usr/bin/env bash
# ==============================================================================
# phoenixd-v0.1.0_build.sh - phoenixd Reproducible Build Verification
# ==============================================================================
# Version:          v0.1.0
# Organization:     WalletScrutiny.com
# Last modified by: Daniel Andrei R. Garcia
# Last modified on: 2026-12-28
# Project:          https://github.com/ACINQ/phoenixd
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
# Steps: 1. get the official zip (linux-x64, linux-arm64 or jvm); 2. check the PGP signature on SHA256SUMS.asc and
# the zip against it; 3. clone the tag in a container; 4. make the build image from the Temurin image upstream's
# .docker/Dockerfile names; 5. build with upstream's Gradle task, in the folder the official programs name
# (/home/pm/git/phoenixd); 6. record what the build downloaded in build-lock/build-lock.json (GitLab #1000);
# 7. compare the zips byte for byte (the verdict), then the files inside and the zip's file times (evidence), and
# list the ready-made libraries that are not rebuilt, with sha256.
# The zip stores the time each file was written, so its hash changes with every build. That counts as a difference;
# this script never copies those times from the official file.
# linux-arm64 is built on x86_64 too: upstream's Gradle file has the native Linux targets only there.
# The macOS files are not covered: they need a Mac.
# Shared steps come from ws-rb-core, pinned by sha256 below (GitLab #1023). Offline: WS_LIB_FILE=/path.
# Design notes and changelog: ws-notes/script-notes/desktop/phoenixd/changelog.md (not in this file)
# ==============================================================================

set -euo pipefail
umask 022

SCRIPT_VERSION="v0.1.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1 || true)"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "Script: phoenixd-v0.1.0_build.sh ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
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

APP_ID="phoenixd"
REPO_URL="https://github.com/ACINQ/phoenixd"
GIT_IMAGE="docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf"
# eclipse-temurin:21-jdk-jammy (index) as of 2026-12-28, Temurin 21.0.13.1+2: the tag upstream's Dockerfile names.
UPSTREAM_IMAGE="eclipse-temurin:21-jdk-jammy"
BASE_IMAGE="docker.io/library/${UPSTREAM_IMAGE}@sha256:22f88be5b263ffcbe2e2d70eeea13478a6010736146194f0bfb7f68d91d5bbf1"
# The release manager's key. SHA256SUMS.asc is signed by a subkey, so the primary key's fingerprint is what counts.
KEY_URL="https://acinq.co/pgp/padioupm.asc"
KEY_FPR="6AA45A4C209A2D3064CF66BEE434ED292E85643A"
# The official Linux programs hold source paths under this folder, so it has to be the same in our build.
RHOME="/home/pm"
RSRC="${RHOME}/git/phoenixd"
# ws-buildlock 0.5.0 (GitLab #1000), pinned like the library
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"

# The wrapper jar in the repo: Gradle published the same file with 8.3 and 8.4 (checked 2026-12-28)
WRAPPER_84="0336f591bc0ec9aa0c9988929b93ecc916b3c1d52aed202c7381db144aa0ef15"

VERSION="" ARCH="" BTYPE="" OFFICIAL_BINARY=""
OFFICIAL_HASH="" COMMIT="N/A"

usage() {
    cat << USAGE
phoenixd Reproducible Build Verification Script (${SCRIPT_VERSION})

Usage: $(basename "$0") --version <version> [--type <type>] [--arch <arch>] [--binary <file|dir>]
  --version <version>    phoenixd version, e.g. 0.9.5 (read from a phoenixd-<version>-<type>.zip name given to
                         --binary when omitted)
  --type <type>          linux-x64 (default), linux-arm64 or jvm. One type per run.
  --arch <arch>          x86_64-linux (linux-x64, jvm) or aarch64-linux (linux-arm64); -gnu may follow
  --binary <file|dir>    Local official zip (or a dir holding it); --apk is an alias.
  --no-cache             Accepted; the image is always built without cache.
  --keep-container       Keep container, image and downloads.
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

# The Gradle and Kotlin/Native downloads are several GB. Everything worth keeping from them is in the lists by then.
drop_downloads() {
    [[ "$WS_KEEP" != 1 && -n "${GH:-}" && -n "${KH:-}" ]] || return 0
    chmod -R u+w -- "$GH" "$KH" 2>/dev/null || true
    rm -rf -- "$GH" "$KH" 2>/dev/null || true
}
ws_cleanup_hook() {
    local x
    [[ "$WS_KEEP" == 1 || -z "$WS_ENGINE" ]] || for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
    drop_downloads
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
if [[ -f "$OFFICIAL_BINARY" && "$(basename "$OFFICIAL_BINARY")" =~ ^phoenixd-([0-9][0-9.]*)-(linux-x64|linux-arm64|jvm)\.zip$ ]]; then
    VERSION="${VERSION:-${BASH_REMATCH[1]}}"
    [[ -n "$BTYPE$ARCH" ]] || BTYPE="${BASH_REMATCH[2]}"
fi
ARCH="${ARCH%-gnu}"
case "${BTYPE:-$ARCH}" in
    ""|linux-x64|x86_64-linux)  BTYPE=linux-x64   WANT_ARCH=x86_64-linux  TASK=linuxX64DistZip   KTARGET=linux_x64 ;;
    linux-arm64|aarch64-linux)  BTYPE=linux-arm64 WANT_ARCH=aarch64-linux TASK=linuxArm64DistZip KTARGET=linux_arm64 ;;
    jvm)                        WANT_ARCH=x86_64-linux TASK=jvmDistZip KTARGET=jvm ;;
    *) ws_invalid "Unsupported type or architecture: ${BTYPE:-$ARCH} (types: linux-x64, linux-arm64, jvm)" ;;
esac
[[ "${ARCH:-$WANT_ARCH}" == "$WANT_ARCH" ]] || ws_invalid "--arch ${ARCH} does not go with --type ${BTYPE} (${WANT_ARCH})"
ARCH="$WANT_ARCH"
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] || ws_invalid "Missing or invalid --version: '${VERSION}' (e.g. 0.9.5)"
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
ws_section "phoenixd ${TAG} ${BTYPE} (${ARCH})"

# ---- Official zip ----
PKG_NAME="phoenixd-${VERSION}-${BTYPE}.zip"
REL="${REPO_URL}/releases/download/${TAG}"
mkdir -p official built ctx sig out
OFFICIAL="${WS_WORKDIR}/official/${PKG_NAME}"
if [[ -n "$OFFICIAL_BINARY" ]]; then
    [[ ! -d "$OFFICIAL_BINARY" ]] || OFFICIAL_BINARY="${OFFICIAL_BINARY}/${PKG_NAME}"
    [[ -f "$OFFICIAL_BINARY" ]] || ws_invalid "--binary: no such file: ${OFFICIAL_BINARY}"
    ws_info "Using provided official file: ${OFFICIAL_BINARY}"
    cp -- "$OFFICIAL_BINARY" "$OFFICIAL"
else
    ws_info "Downloading official: ${REL}/${PKG_NAME}"
    ws_fetch "${REL}/${PKG_NAME}" "$OFFICIAL"
fi
OFFICIAL_HASH="$(ws_sha256 "$OFFICIAL")"
ws_ok "Official: ${PKG_NAME} sha256 ${OFFICIAL_HASH}"
ws_fetch "${REL}/SHA256SUMS.asc" "${WS_WORKDIR}/sig/SHA256SUMS.asc"
ws_fetch "$KEY_URL" "${WS_WORKDIR}/sig/key.asc"

# ---- Source: one clone in a container ----
ws_info "Cloning ${REPO_URL} at ${TAG}..."
SRC="${WS_WORKDIR}/src" GH="${WS_WORKDIR}/gradle-home" KH="${WS_WORKDIR}/konan-home"
mkdir -p "$GH" "$KH"
ws_git_checkout "$GIT_IMAGE" "$REPO_URL" "$TAG" "$SRC"
COMMIT="$WS_COMMIT" TAG_TYPE="$WS_TAG_TYPE"
# The official jar holds its resource file as rw-rw-r--: the release manager's checkout was made with umask 002.
# Ours comes from the git image with 022, and Gradle copies a file's mode into the jar.
chmod -R g+w -- "$SRC"

grep -qE "^version=${VERSION//./\\.}\$" "${SRC}/gradle.properties" 2>/dev/null \
    || ws_no_verdict "${TAG}'s gradle.properties does not say version=${VERSION}"
grep -qE "^FROM .*${UPSTREAM_IMAGE//./\\.}( |\$)" "${SRC}/.docker/Dockerfile" 2>/dev/null \
    || ws_no_verdict "${TAG}'s .docker/Dockerfile does not build on ${UPSTREAM_IMAGE}: this script needs a new image pin"

# Committed build tool (ABS C11): gradle-wrapper.jar against Gradle's published checksum. Evidence only.
GV="$(sed -nE 's#^distributionUrl=.*/gradle-([0-9.]+)-(bin|all)\.zip.*#\1#p' "${SRC}/gradle/wrapper/gradle-wrapper.properties" 2>/dev/null | head -1 || true)"
WPUB="$(curl -fsSL --max-time 60 "https://services.gradle.org/distributions/gradle-${GV}-wrapper.jar.sha256" 2>/dev/null || true)"
WGOT="$(ws_sha256 "${SRC}/gradle/wrapper/gradle-wrapper.jar")"
if [[ ! "$WPUB" =~ ^[0-9a-f]{64}$ ]]; then WRAP_NOTE="gradle-wrapper.jar ${WGOT}: unchecked (Gradle ${GV:-?} checksum not fetched)."
elif [[ "$WPUB" == "$WGOT" ]]; then WRAP_NOTE="gradle-wrapper.jar matches Gradle ${GV}'s published checksum."
elif [[ "$WGOT" == "$WRAPPER_84" ]]; then WRAP_NOTE="gradle-wrapper.jar is the one Gradle published with 8.3 and 8.4 (the repo builds with Gradle ${GV})."
else WRAP_NOTE="gradle-wrapper.jar ${WGOT} is NOT Gradle ${GV}'s published ${WPUB}."; fi
ws_info "$WRAP_NOTE"

FREE_GB="$(df -Pk "$WS_WORKDIR" 2>/dev/null | awk 'NR == 2 {print int($4 / 1048576)}' || true)"
[[ "${FREE_GB:-99}" -ge 15 ]] || ws_warn "Only ${FREE_GB} GB free here; the build may need up to 15 GB"

# ---- Image: upstream's base with git, as in its Dockerfile, plus unzip for the comparison ----
cat > "${WS_WORKDIR}/ctx/Dockerfile" << 'DOCKEREOF'
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
ENV DEBIAN_FRONTEND=noninteractive
RUN printf '%s\n' 'APT::Update::Error-Mode "any";' 'Acquire::Retries "10";' > /etc/apt/apt.conf.d/99ws \
 && for i in 1 2 3 4 5 6; do apt-get update && apt-get install -y --no-install-recommends bash git unzip && break; echo "apt try $i failed"; sleep 30; done \
 && git --version && unzip -v | head -1 && gpg --version | head -1 && readelf --version | head -1 && perl -e 1
# The caller's uid under the release manager's name: Java reads the home folder from passwd.
ARG RUID
ARG RGID
RUN groupadd -o -g "$RGID" pm && useradd -o -u "$RUID" -g pm -M -d /home/pm -s /bin/bash pm \
 && mkdir -p /home/pm/git/phoenixd /home/pm/.gradle /home/pm/.konan && chown -R pm:pm /home/pm && java -version
DOCKEREOF
IMAGE="phoenixd-build:${WS_RUN_ID}"; ws_track_image "$IMAGE"
ws_section "Build image (${UPSTREAM_IMAGE}, pinned)"
# No cache: when several types run at the same time, one run's cleanup could remove layers another one still builds on
ws_ctr build --no-cache --platform linux/amd64 --build-arg "BASE_IMAGE=${BASE_IMAGE}" \
    --build-arg "RUID=$(id -u)" --build-arg "RGID=$(id -g)" -t "$IMAGE" "${WS_WORKDIR}/ctx" \
    || ws_no_verdict "build image failed (no source was compiled)"
ws_ok "Image ready: $IMAGE"
# shellcheck disable=SC2207
UF=(--platform linux/amd64 $(ws_user_flags))

# ---- Signature, checksum, and what the official file says about its own build. Before the long build. ----
cat > "${WS_WORKDIR}/ctx/official.sh" << 'OFFICIAL_SH'
#!/bin/bash
# Reads the official file as data only. Exit 20-25: no verdict, the reason is the last line.
set -uo pipefail
cd /w; export GNUPGHOME; GNUPGHOME="$(mktemp -d)"
gpg --batch --quiet --import sig/key.asc 2> sig/import.log || { echo "the PGP key could not be imported"; exit 20; }
# Only the signed text is used as the checksum list
gpg --batch --status-fd 3 --output sig/SHA256SUMS --decrypt sig/SHA256SUMS.asc 3> sig/status.txt 2> sig/verify.log
primary="$(awk '$2 == "VALIDSIG" {print $NF}' sig/status.txt)"
grep -q '^\[GNUPG:\] GOODSIG ' sig/status.txt || { echo "SHA256SUMS.asc has no good signature (see sig/verify.log)"; exit 21; }
[[ "$primary" == "$KEY_FPR" ]] || { echo "SHA256SUMS.asc is signed by ${primary:-an unknown key}, not by ${KEY_FPR}"; exit 21; }
pub="$(awk -v n="$PKG" '{f=$2; sub(/^\*/, "", f)} f == n {print $1; exit}' sig/SHA256SUMS)"
[[ "$pub" =~ ^[0-9a-f]{64}$ ]] || { echo "the signed SHA256SUMS has no line for ${PKG}"; exit 22; }
got="$(sha256sum "official/$PKG" | cut -d' ' -f1)"
[[ "$got" == "$pub" ]] || { echo "${PKG} is ${got}, but the signed SHA256SUMS says ${pub}"; exit 23; }
echo "PGP: good signature on SHA256SUMS.asc by key ${KEY_FPR}; the zip matches it."
top="${PKG%.zip}"; v="${VERSION}-${COMMIT:0:7}"
if [[ "$PKG" == *-jvm.zip ]]; then
    unzip -p "official/$PKG" "$top/lib/phoenixd-jvm-${VERSION}.jar" > /tmp/a.jar && unzip -p /tmp/a.jar fr/acinq/phoenixd/BuildVersions.class > /tmp/a.txt \
        || { echo "the official zip has no readable lib/phoenixd-jvm-${VERSION}.jar"; exit 24; }
else
    : > /tmp/a.txt
    for b in phoenixd phoenix-cli; do
        unzip -p "official/$PKG" "$top/$b" > /tmp/b && [[ -s /tmp/b ]] || { echo "the official zip has no readable ${b}"; exit 24; }
        dirs="$(grep -aoE '/[A-Za-z0-9_./-]+/src/nativeMain/kotlin/fr/acinq/phoenixd/' /tmp/b | sed 's#/src/nativeMain/.*##' | sort -u | paste -sd' ')"
        [[ "$dirs" == "$RSRC" ]] || { echo "the official ${b} was built in ${dirs:-an unnamed folder}, not in ${RSRC}: this script needs that folder"; exit 25; }
        # Kotlin/Native stores its texts as UTF-16
        strings -a -el -n 6 /tmp/b >> /tmp/a.txt
    done
    echo "The official programs name the build folder ${RSRC}, the same as ours."
fi
if grep -aqF "$v" /tmp/a.txt; then echo "The official file calls itself ${v}, as the tag's commit does."; else echo "The official file does not hold the text ${v}: it may be from another commit than the tag."; fi
OFFICIAL_SH
rc=0
ws_ctr run --rm "${UF[@]}" --network none -v "$WS_WORKDIR":/w -e PKG="$PKG_NAME" -e KEY_FPR="$KEY_FPR" -e RSRC="$RSRC" -e VERSION="$VERSION" \
    -e COMMIT="$COMMIT" "$IMAGE" bash /w/ctx/official.sh > "${WS_WORKDIR}/out/official-notes.txt" || rc=$?
[[ "$rc" -eq 0 ]] || ws_no_verdict "official file check (exit ${rc}): $(tail -n 1 "${WS_WORKDIR}/out/official-notes.txt")"
while IFS= read -r l; do ws_ok "$l"; done < "${WS_WORKDIR}/out/official-notes.txt"

# ---- Build, with download folders of this run only ----
RUN_ARGS=("${UF[@]}" -e HOME="$RHOME" -e USER=pm -v "${SRC}:${RSRC}" -v "${GH}:${RHOME}/.gradle" -v "${KH}:${RHOME}/.konan" -w "$RSRC")
ws_section "Build: gradlew ${TASK} in ${RSRC}"
GLOG="${WS_WORKDIR}/gradle.log"
CTR="phoenixd-build-${WS_RUN_ID}"; ws_track_container "$CTR"
# umask 002: the official zips hold group-writable files. In the background, so that INT and TERM stop it at once.
( ws_ctr run --name "$CTR" "${RUN_ARGS[@]}" "$IMAGE" bash -c '
        set -euo pipefail; umask 002
        ./gradlew --no-daemon --console=plain "$1"' sh "$TASK" 2>&1 | tee "$GLOG" || exit 1 ) &
if ! wait "$!"; then
    # ftbfs only when the log shows a compiler error in the source, else no verdict (#1036)
    # Kotlin/Native reports a failed linker or C compiler as "e: /path/tool invocation reported errors". A killed
    # linker prints that too, so the line is no compiler error in the source: left out before the log is classified.
    grep -vE '^e: /[^ ]+ invocation reported errors' "$GLOG" > "${GLOG}.cls" || true
    KIND="$(ws_gradle_failure_kind "${GLOG}.cls")"
    [[ "$KIND" == source ]] || ws_no_verdict "Gradle build failed (${KIND}); see $GLOG"
    finish ftbfs "phoenixd ${TAG} ${BTYPE}: ${TASK} failed with a compiler error in the source. See gradle.log." "Gradle build failed: compiler error"
fi
BUILT="${SRC}/build/distributions/${PKG_NAME}"
[[ -f "$BUILT" ]] || ws_no_verdict "the build succeeded but build/distributions/${PKG_NAME} is missing; there: $(find "${SRC}/build/distributions" -type f -printf '%f ' 2>/dev/null || true)"
cp -p -- "$BUILT" "${WS_WORKDIR}/built/"; BUILT="${WS_WORKDIR}/built/${PKG_NAME}"
ws_ok "Built: ${PKG_NAME} sha256 $(ws_sha256 "$BUILT")"

# ---- build-lock.json: what the build fetched (GitLab #1000, ABS B10). Never changes the verdict. ----
ws_section "Build record (ws-buildlock; verdict unaffected)"
BL_NOTE="build-lock: none (see build-lock.log)."
if ws_ctr run --rm "${RUN_ARGS[@]}" -v "$WS_WORKDIR":/w "$IMAGE" bash -c '
        curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" \
        && echo "$2  /w/ws-buildlock.sh" | sha256sum -c --quiet - \
        && bash /w/ws-buildlock.sh --out /w/bl-staging --gradle-home "$HOME/.gradle" --src "$PWD" \
             --app-id "$3" --version "$4" --platform linux --commit "$5"' \
        sh "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "$COMMIT" > "${WS_WORKDIR}/build-lock.log" 2>&1 \
    && grep -q "\"commit\":\"${COMMIT}\"" "${WS_WORKDIR}/bl-staging/build-lock.json" 2>/dev/null; then
    mv -T "${WS_WORKDIR}/bl-staging" "${WS_WORKDIR}/build-lock"
    BL="${WS_WORKDIR}/build-lock/build-lock.json"
    bl_rows() { grep -c "\"ecosystem\":\"$1\"" "$BL" || true; }
    BL_NOTE="build-lock/build-lock.json sha256 $(ws_sha256 "$BL"): $(bl_rows gradle) Gradle files, $(bl_rows committed) compiled files in the repo (ws-buildlock, this build's downloads only)."
    ws_ok "$BL_NOTE"
else
    ws_warn "No usable build-lock.json; see ${WS_WORKDIR}/build-lock.log (verdict unaffected)"
fi

# ---- Comparison: the zip (verdict), then what is inside (evidence) ----
cat > "${WS_WORKDIR}/ctx/compare.sh" << 'COMPARE'
#!/bin/bash
# Reads both zips as data; nothing from the official file is run.
set -uo pipefail
cd /w; OFF="official/$PKG"; BLT="built/$PKG"; X=/w/out; T="${PKG%.zip}"
h() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
OH=$(h "$OFF"); BH=$(h "$BLT"); [[ -n "$OH" && -n "$BH" ]] || exit 1
V=not_reproducible; [[ "$OH" == "$BH" ]] && V=reproducible
: > $X/files-differing.txt; : > $X/not-rebuilt.txt; : > $X/downloads.txt
say() { printf '%s\n' "$*" >> $X/cmp-notes.new; }
: > $X/cmp-notes.new
say "official sha256 ${OH} ($(stat -c %s "$OFF") bytes); rebuilt ${BH} ($(stat -c %s "$BLT") bytes)."

# Sets every file time in a zip to zero, in the list at its end and in front of each file
zero_times() {  # in out
    perl -e 'use strict; my ($i,$o)=@ARGV; open(my $f,"<:raw",$i) or die; local $/; my $d=<$f>; close $f;
        my $e=rindex($d,"PK\5\6"); die "no zip end" if $e<0; my ($n,$p)=(unpack("v",substr($d,$e+10,2)),unpack("V",substr($d,$e+16,4)));
        for (1..$n) { die "bad entry" unless substr($d,$p,4) eq "PK\1\2"; my $l=unpack("V",substr($d,$p+42,4)); die "bad header" unless substr($d,$l,4) eq "PK\3\4";
            substr($d,$p+12,4)="\0" x 4; substr($d,$l+10,4)="\0" x 4; $p+=46+unpack("v",substr($d,$p+28,2))+unpack("v",substr($d,$p+30,2))+unpack("v",substr($d,$p+32,2)); }
        open(my $g,">:raw",$o) or die; print $g $d; close $g or die;' "$1" "$2"
}
# One line per zip entry, in zip order: mode, size, stored size, method, name; and name, time
entries() { unzip -Z -l -T "$1" | awk 'NF == 9 && $2 ~ /^[0-9.]+$/ {print $1, $4, $6, $7, $9 > (o ".list"); print $9, $8 > (o ".times")}' o="$2"; }
rm -rf x; mkdir -p x/official x/built
if unzip -q "$OFF" -d x/official && unzip -q "$BLT" -d x/built && entries "$OFF" $X/official && entries "$BLT" $X/built; then
    # Our file hashes in one list: two runs of this script are compared with a plain diff of it
    for s in official built; do ( cd x/$s && find . -type f -printf '%P\n' | LC_ALL=C sort | xargs -r -d '\n' sha256sum ) > $X/$s-files.sha256; done
    n_off=$(wc -l < $X/official-files.sha256)
    awk 'NR == FNR {a[$2] = $1; next} {b[$2] = $1} END {for (f in a) if (!(f in b)) print "only official: " f; else if (a[f] != b[f]) print "differs: " f; for (f in b) if (!(f in a)) print "only ours: " f}' \
        $X/official-files.sha256 $X/built-files.sha256 | LC_ALL=C sort > $X/files-differing.txt
    n_diff=$(wc -l < $X/files-differing.txt)
    strip_sizes() { awk '{print $1, $4, $5}' "$1"; }
    if cmp -s <(strip_sizes $X/official.list) <(strip_sizes $X/built.list); then L="same names, modes, packing method and order"
    elif cmp -s <(strip_sizes $X/official.list | sort) <(strip_sizes $X/built.list | sort); then L="same names, modes and packing method, other order"
    else L="names, modes or packing method differ (out/zip-list.diff)"; fi
    diff $X/official.list $X/built.list > $X/zip-list.diff
    say "Files inside: ${n_diff} of ${n_off} differ. Zip list: ${L}."
    awk 'NR == FNR {a[$1] = $2; next} {t = ($1 in a) ? a[$1] : "none"; if (t != $2) print $1 " | official " t " | ours " $2}' $X/official.times $X/built.times > $X/zip-times.txt
    say "Zip file times (counted as a difference): $(wc -l < $X/zip-times.txt) of $(wc -l < $X/official.times) entries differ. Official $(awk '{print $2}' $X/official.times | sort | sed -n '1p;$p' | paste -sd'~' | sed 's/~/ to /'), ours $(awk '{print $2}' $X/built.times | sort | sed -n '1p;$p' | paste -sd'~' | sed 's/~/ to /')."
    if [[ "$V" != reproducible ]]; then
        if zero_times "$OFF" x/o.zip && zero_times "$BLT" x/b.zip; then
            if cmp -s x/o.zip x/b.zip; then say "With all file times set to zero in copies of both zips, the copies are identical: the times are the only difference."
            else say "With all file times set to zero in copies of both zips, the copies still differ."; fi
        else say "The check with the file times set to zero could not be made."; fi
    fi
    # Programs that differ: how much, in which parts
    if [[ "$PKG" != *-jvm.zip ]]; then for b in phoenixd phoenix-cli; do
        o="x/official/$T/$b"; m="x/built/$T/$b"; [[ -f "$o" && -f "$m" ]] || continue
        if cmp -s "$o" "$m"; then say "${b}: identical, sha256 $(h "$o")."; continue; fi
        say "${b}: differs. Official $(h "$o") ($(stat -c %s "$o") bytes), ours $(h "$m") ($(stat -c %s "$m") bytes), $(cmp -l "$o" "$m" 2>/dev/null | wc -l) bytes differ in the common length."
        for s in "$o" "$m"; do readelf -S -W "$s" | sed -nE 's/^ *\[ *[0-9]+\] +([^ ]+) +([A-Z][A-Z0-9_]*) +[0-9a-f]+ ([0-9a-f]+) ([0-9a-f]+) .*/\1 \2 \3 \4/p' > "$s.sec"; done
        while read -r name type at size; do
            read -r _ _ at2 size2 < <(awk -v n="$name" '$1 == n' "$m.sec") || { echo "$name | only official"; continue; }
            [[ "$type" != NOBITS ]] || { [[ "$size" == "$size2" ]] || echo "$name | official $((16#$size)) bytes, ours $((16#$size2)) | no content"; continue; }
            tail -c +$((16#$at + 1)) "$o" | head -c $((16#$size)) > x/s1; tail -c +$((16#$at2 + 1)) "$m" | head -c $((16#$size2)) > x/s2
            cmp -s x/s1 x/s2 || echo "$name | official $((16#$size)) bytes, ours $((16#$size2)) | $(cmp -l x/s1 x/s2 2>/dev/null | wc -l) bytes differ"
        done < "$o.sec" > "$X/sections-$b.txt"
        awk '{print $1}' "$m.sec" | grep -vxF -f <(awk '{print $1}' "$o.sec") | sed 's/$/ | only ours/' >> "$X/sections-$b.txt"
        say "${b}, parts that differ: $(awk '{print $1}' "$X/sections-$b.txt" | paste -sd, | sed 's/,/, /g')."
        diff <(readelf -p .comment "$o" 2>/dev/null | sed -n 's/^ *\[ *[0-9a-f]*\] *//p' | sort -u) <(readelf -p .comment "$m" 2>/dev/null | sed -n 's/^ *\[ *[0-9a-f]*\] *//p' | sort -u) > "$X/compilers-$b.txt" \
            && say "${b}: both name the same compilers." || say "${b}: the compiler names differ (out/compilers-$b.txt)."
    done; fi
    # Jars that differ: which files inside
    grep '^differs: .*\.jar$' $X/files-differing.txt | sed 's/^differs: //' | while IFS= read -r j; do
        rm -rf x/j1 x/j2; mkdir x/j1 x/j2; unzip -qq -o "x/official/$j" -d x/j1; unzip -qq -o "x/built/$j" -d x/j2
        echo "== $j"; diff -rq x/j1 x/j2
        diff <(unzip -Z -l -T "x/official/$j" | tail -n +3) <(unzip -Z -l -T "x/built/$j" | tail -n +3) > /dev/null || echo "zip list of this jar differs"
    done > $X/jars-differing.txt
    if [[ -s $X/jars-differing.txt ]]; then say "Jars that differ: $(sed -n 's/^== .*\///p' $X/jars-differing.txt | paste -sd, | sed 's/,/, /g'). Details in out/jars-differing.txt."; fi
else say "Unpacking failed: no comparison of the files inside."; fi

# ---- Not rebuilt: ready-made libraries, from this build's own download folders ----
M=$HOME/.gradle/caches/modules-2/files-2.1
coord() { echo "$1" | sed -E "s#^$M/([^/]+)/([^/]+)/([^/]+)/.*#\1:\2:\3#"; }
{
    if [[ "$PKG" == *-jvm.zip ]]; then
        find "x/official/$T/lib" -name '*.jar' ! -name "phoenixd-jvm-*" | LC_ALL=C sort | while IFS= read -r p; do
            a=$(h "$p"); q=$(find "$M" -type f -name "$(basename "$p")" -print -quit 2>/dev/null); c="not in our build"
            [[ -n "$q" ]] && { c="differs in ours"; [[ "$(h "$q")" == "$a" ]] && c="same in ours"; }
            nat=$(unzip -Z1 "$p" 2>/dev/null | grep -cE '\.(so|dll|dylib|jnilib)$'); [[ "$nat" == 0 ]] && nat="" || nat=", ${nat} native libraries inside"
            printf '%s | %s | %s%s\n' "$a" "$(coord "${q:-$(basename "$p")}")" "$c" "$nat"
        done
    else
        find "$M" -type f -name '*.klib' 2>/dev/null | LC_ALL=C sort | while IFS= read -r p; do
            s=$(unzip -Z1 "$p" 2>/dev/null | sed -n "s#^.*/targets/${KTARGET}/included/\(..*\)#\1#p" | LC_ALL=C sort | paste -sd' ')
            g=$(coord "$p"); [[ -n "$s" || "$g" == fr.acinq.*"${KTARGET/_/}"* ]] || continue
            printf '%s | %s | %s\n' "$(h "$p")" "$g" "${s:-Kotlin library}"
        done
    fi
} > $X/not-rebuilt.txt
# Kotlin/Native's own toolchain comes from JetBrains, outside Gradle's list
{ find "$HOME/.konan" -maxdepth 2 -type f \( -name '*.tar.gz' -o -name '*.zip' \) -exec sha256sum {} + 2>/dev/null
  find "$HOME/.konan" -mindepth 1 -maxdepth 2 -type d 2>/dev/null; } | sed "s#$HOME/##" | LC_ALL=C sort > $X/downloads.txt
rm -rf x/j1 x/j2 x/s1 x/s2 x/o.zip x/b.zip
mv $X/cmp-notes.new $X/cmp-notes.txt && echo "$V" > $X/verdict.txt
COMPARE

ws_section "Comparing (zip file = verdict; files inside = evidence)"
CMP="phoenixd-cmp-${WS_RUN_ID}"; ws_track_container "$CMP"
ws_ctr run --name "$CMP" "${RUN_ARGS[@]}" --network none -v "$WS_WORKDIR":/w -e PKG="$PKG_NAME" -e KTARGET="$KTARGET" "$IMAGE" \
    bash /w/ctx/compare.sh 2>&1 | tee "${WS_WORKDIR}/compare.log" || ws_no_verdict "comparison failed (see compare.log)"
[[ -s "${WS_WORKDIR}/out/verdict.txt" ]] || ws_no_verdict "comparison produced no verdict (see compare.log)"
VERDICT="$(cat "${WS_WORKDIR}/out/verdict.txt")"
cat "${WS_WORKDIR}/out/cmp-notes.txt"
ws_diff_preview "${WS_WORKDIR}/out/files-differing.txt"
NR="${WS_WORKDIR}/out/not-rebuilt.txt" NRN="$(grep -c . "${WS_WORKDIR}/out/not-rebuilt.txt" || true)"
ws_section "Not rebuilt: ${NRN} ready-made libraries (sha256 | package | content)"
cat "$NR"
ws_info "All lists: ${WS_WORKDIR}/out/. To compare two of our own builds: diff out/built-files.sha256 of both runs."

if [[ "$BTYPE" == jvm ]]; then
    NR_NOTE="Not rebuilt: ${NRN} Java libraries from Maven (every jar except phoenixd-jvm-${VERSION}.jar), $(grep -c 'same in ours' "$NR" || true) of them identical in our build. From ACINQ itself:"
else
    NR_NOTE="Not rebuilt: ${NRN} Kotlin packages from Maven that bring ready-made C code or come from ACINQ itself, and the Kotlin/Native compiler with its tools (out/downloads.txt). SQLite is compiled from the source text in the repo. The packages:"
fi
NOTES="phoenixd ${TAG} ${BTYPE} (${ARCH}), built from ${COMMIT} (${TAG_TYPE} tag) with ${TASK} in ${RSRC} on ${UPSTREAM_IMAGE} (${BASE_IMAGE##*@}); verdict is the whole-file sha256 of ${PKG_NAME} (ABS C12).
$(cat "${WS_WORKDIR}/out/cmp-notes.txt")
$(cat "${WS_WORKDIR}/out/official-notes.txt")
${NR_NOTE}
$(if [[ "$BTYPE" == jvm ]]; then grep '| fr\.acinq\.' "$NR" || true; else cat "$NR"; fi)
The macOS files of this release are not covered: they need a Mac.
${WRAP_NOTE}
${BL_NOTE}"
finish "$VERDICT" "$NOTES" "$(sed -n '2p' "${WS_WORKDIR}/out/cmp-notes.txt")"
