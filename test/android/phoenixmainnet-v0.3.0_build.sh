#!/usr/bin/env bash
# phoenixmainnet-v0.3.0_build.sh - Phoenix (fr.acinq.phoenix.mainnet) Android reproducible build verification
# Version:          v0.3.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-21
# Organization:     WalletScrutiny.com
# App ID:           fr.acinq.phoenix.mainnet
# Project:          https://github.com/ACINQ/phoenix
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK (GitHub asset; Play's base.apk, a universal APK too; or, without --binary,
#   the GitHub asset checked against GitHub's sha256). In a container that follows ACINQ's Dockerfile, clone
#   the whole repo at tag android-v<versionName> and run :phoenix-android:assembleRelease. The app embeds
#   `git rev-parse --short HEAD`: from 2.9.0 as written (full clone); before 2.9.0 pinned to 9 characters,
#   as ACINQ's releases had them. Rebuild ACINQ's own libraries the build pulled (secp256k1-kmp,
#   bitcoin-kmp, lightning-kmp) from their tags and compare them with the files Gradle used (C11). Check
#   every gradle-wrapper.jar against Gradle's published checksums. Compare every ZIP entry of the APK.
#   ws-rb-core (#1023), build-lock (#1000).
# Changelog: script-notes/android/fr.acinq.phoenix.mainnet/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="phoenixmainnet-v0.3.0_build.sh"
SCRIPT_VERSION="v0.3.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "${SCRIPT_NAME} ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

set -uo pipefail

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
# A1: downloads run curl in a pinned container; GITHUB_TOKEN on stdin, GitHub only.
CURL_IMG="docker.io/curlimages/curl@sha256:935d9100e9ba842cdb060de42472c7ca90cfe9a7c96e4dacb55e79e560b3ff40"
ws_dl() {  # ws_dl URL OUT: 0 when downloaded
  local e h=""; local -a c
  [[ -n "${GITHUB_TOKEN:-}" && "$1" =~ ^https://(api\.)?github\.com/ ]] && h="Authorization: Bearer ${GITHUB_TOKEN}"
  for e in podman docker; do
    [[ -z "${WS_ENGINE:-}" || "$WS_ENGINE" == "$e" ]] && command -v "$e" >/dev/null 2>&1 || continue
    c=("$e"); [[ "$e" != podman ]] || c+=(--cgroup-manager=cgroupfs)
    if [[ -n "$h" ]]; then
      printf '%s\n' "$h" | "${c[@]}" run --rm -i --entrypoint curl "$CURL_IMG" -fsSL --retry 3 --max-time 1800 -H @- "$1" > "$2" && return 0
    else
      "${c[@]}" run --rm --entrypoint curl "$CURL_IMG" -fsSL --retry 3 --max-time 1800 "$1" < /dev/null > "$2" && return 0
    fi
  done
  return 1
}

APP_ID="fr.acinq.phoenix.mainnet"
ACINQ_SIGNER="ed550bd5d607d342b61bbbbb94ffd4dde43f845171f63d3ae47573a95a132629"   # GitHub and Play releases
GH="https://github.com/ACINQ"
API="https://api.github.com/repos/ACINQ/phoenix"
# ws-buildlock 0.4.0 (#1000).
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"

VERSION="" BINARY="" ARCH="" W="" COMMIT="" SIG="" BLF="" BG_PID="" LBL="" FTBFS=""
declare -a HASHES=()
# git inside containers: the checkout is owned by another uid there.
GC=(-e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*')

nov() { ws_no_verdict "$1"; }   # runtime, network, tool, script or missing-tag problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters or input: exit 2, no YAML

ws_refuse_root
ws_install_traps

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    -h|--help)      echo "Usage: ${SCRIPT_NAME} [--binary <apk|folder with base.apk>] [--version <v>] [--arch <abi>] [--type <t>]"; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
[[ -z "$BINARY" || -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Unsupported version string: ${VERSION}"
case "$ARCH" in ""|universal|arm64-v8a|armeabi-v7a|x86|x86_64) ;; *) inv "Unsupported --arch ${ARCH} (Phoenix ships one universal APK)" ;; esac

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
ws_workspace phoenix "${VERSION:-apk}"; W="$WS_WORKDIR"
mkdir -p "$W"/{official,built,cmp,ctx,gradle,lgradle,libs,m2,build-lock}
IMG="localhost/ws-phoenix:${WS_RUN_ID}"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
# At exit (WS_KEEP=1 keeps all): this run's containers, then the source trees, Gradle homes and Maven repo.
BIG=(src gradle lgradle libs m2)
ws_cleanup_hook() {
  local x
  [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  big_rm || { ws_hand_back; big_rm; } || ws_warn "Could not remove ${BIG[*]} under ${W}."
}
big_rm() { local d; for d in "${BIG[@]}"; do chmod -R u+w -- "${W:?}/$d" 2>/dev/null; rm -rf -- "${W:?}/$d" 2>/dev/null || return 1; done; }
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bg_wait bash -c 'l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" || rc=$?
  return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container (removed at exit) through logged
  local n="phoenix-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" "$@"
}
gh_assets() {  # gh_assets RELEASE_JSON: "<sha256> <name>" per asset with a published digest
  tr -d ' \n' < "$1" | sed 's/{"url":"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | sed -nE 's/.*"name":"([^"]+)".*"digest":"sha256:([0-9a-f]{64})".*/\2 \1/p'
}

ws_section "BUILD IMAGE"
cat > "$W/ctx/Dockerfile" <<'DOCKERFILE_PHX'
# ubuntu:24.04 by digest (the one ABS resolved for v0.2.10 on 2026-12-17); ACINQ's Dockerfile says ubuntu:24.04
FROM docker.io/library/ubuntu@sha256:b70dd3c4c01054b2d52f59986b17a9b070612a0a8eee1bc8a8dde885bd120e18
ARG DEBIAN_FRONTEND=noninteractive
ENV LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8 LANGUAGE=en_US:en
ENV ANDROID_HOME=/usr/local/android-sdk
ENV PATH=${PATH}:${ANDROID_HOME}/tools/bin:${ANDROID_HOME}/platform-tools
ENV JAVA_OPTS="-Dprofile.encoding=UTF-8 -Dsun.jnu.encoding=UTF-8 -Dfile.encoding=UTF-8"
# As ACINQ's Dockerfile at the tag: packages, command-line tools 8092744, build-tools 33.0.2, android-33.
# Gradle installs the SDK packages the app needs beyond these, as in ACINQ's image.
RUN apt-get update -y && apt-get install -y software-properties-common locales && apt-get update -y && \
    locale-gen en_US.UTF-8 && apt-get install -y openjdk-17-jdk wget git unzip dos2unix
RUN mkdir /usr/local/android-sdk && cd /usr/local/android-sdk && \
    wget -q https://dl.google.com/android/repository/commandlinetools-linux-8092744_latest.zip && \
    echo "d71f75333d79c9c6ef5c39d3456c6c58c613de30e6a751ea0dbd433e8f8b9cbf  commandlinetools-linux-8092744_latest.zip" | sha256sum -c - && \
    unzip -q commandlinetools-linux-8092744_latest.zip && mv cmdline-tools latest && mkdir cmdline-tools && \
    mv latest cmdline-tools && rm commandlinetools-linux-8092744_latest.zip
RUN echo y | $ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager "build-tools;33.0.2" "platforms;android-33" && \
    (yes | $ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager --licenses >/dev/null || true)
# Not in ACINQ's image, for the C11 library rebuilds only (their CI: JDK 21, cmake, a C toolchain and the
# aarch64 cross compiler, which secp256k1-kmp's JVM publication needs). The app build sets JAVA_HOME to JDK 17.
RUN apt-get install -y --no-install-recommends openjdk-21-jdk-headless build-essential cmake g++-aarch64-linux-gnu binutils-aarch64-linux-gnu && \
    rm -rf /var/lib/apt/lists/*
ADD https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar /opt/apktool.jar
RUN echo "dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423  /opt/apktool.jar" | sha256sum -c -
ENV JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
DOCKERFILE_PHX
ba=(); [[ "$WS_ENGINE" != podman ]] || ba=(--layers=false)
ws_track_image "$IMG"
logged "$W/image.log" "${CTR[@]}" build "${ba[@]}" -t "$IMG" "$W/ctx" || nov "Build image failed (network, mirror or registry). Log: $W/image.log"

read -r -d '' PROBE_SH <<'EOF' || true
A=/usr/local/android-sdk/build-tools/33.0.2
b="$($A/aapt2 dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^native-code: //p' | tr -d "'" | tr ' ' ',')"
s="$($A/apksigner verify --verbose --print-certs "$1" 2>/dev/null | sed -nE '/^Signer( #[0-9]+| \(minSdkVersion=[^)]*\)) certificate SHA-256 digest:/{s/.*digest: //;p;}' | sort -u | paste -sd, -)"
echo "${n}|$(g versionName)|$(g versionCode)|$(g split)|${abi}|${s}"
EOF
probe() {  # probe APK: pkg|versionName|versionCode|split|ABIs|signer
  local out
  out="$(ws_ctr run --rm -v "$(dirname "$1"):/a:ro" "$IMG" sh -c "$PROBE_SH" sh "/a/${1##*/}")" \
    && out="$(printf '%s\n' "$out" | tail -n1)" && [[ "$out" == *'|'*'|'*'|'*'|'*'|'* ]] \
    || nov "Could not run the APK probe on ${1##*/}."
  printf '%s\n' "$out"
}

ws_section "OFFICIAL APK"
OFF="$W/official/official.apk"
if [[ -z "$BINARY" ]]; then
  fetch "$API/releases/tags/android-v$VERSION" "$W/release.json"
  want="" a=""
  read -r want a < <(gh_assets "$W/release.json" | grep -E " phoenix-[0-9]+-${VERSION//./\\.}-mainnet\.apk$" | head -n1) || true
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "Release android-v${VERSION} publishes no sha256 for a phoenix-*-${VERSION}-mainnet.apk"
  fetch "$GH/phoenix/releases/download/android-v$VERSION/$a" "$OFF" "$want"
  HASHES=("$want") LBL="GitHub asset $a (sha256 matches GitHub)"
elif [[ -d "$BINARY" ]]; then
  # Play installs Phoenix as one universal base.apk (2.9.0: the GitHub APK's entries, other signing block).
  n="$(find "$BINARY" -maxdepth 1 -name '*.apk' | wc -l)"
  [[ -f "$BINARY/base.apk" && "$n" -eq 1 ]] || inv "Phoenix ships one universal APK, on Play too: the folder must hold only base.apk. Splits mean Play changed delivery; this script then needs an update."
  cp -- "$BINARY/base.apk" "$OFF" || nov "Could not copy $BINARY/base.apk"; LBL="base.apk from ${BINARY}"
else
  cp -- "$BINARY" "$OFF" || nov "Could not copy $BINARY"; LBL="${BINARY##*/}"
fi
pl="$(probe "$OFF")" || exit 1
IFS='|' read -r PKG VNAME VCODE SPLIT ABIS SIGNER <<< "$pl"
[[ "$PKG" == "$APP_ID" ]] || inv "APK app ID is ${PKG:-unreadable}, not ${APP_ID}"
[[ -n "$SIGNER" ]] || inv "${OFF##*/}: no valid APK signature"
[[ -z "$SPLIT" ]] || inv "The APK is the config split '${SPLIT}'; Phoenix ships one universal APK"
[[ -z "$ARCH" || "$ARCH" == universal || ",$ABIS," == *",$ARCH,"* ]] || inv "--arch ${ARCH} but the APK holds ${ABIS}"
[[ "$VNAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from the APK"
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} but the APK is ${VNAME}"
VERSION="$VNAME" APP_HASH="$(ws_sha256 "$OFF")" TAG="android-v$VNAME"
[[ "$SIGNER" == "$ACINQ_SIGNER" ]] || ws_warn "Signer ${SIGNER} is not ACINQ's ${ACINQ_SIGNER}"
if [[ -n "$BINARY" ]]; then
  ga=""; ws_dl "$API/releases/tags/$TAG" "$W/release.json" && ga="$(gh_assets "$W/release.json" | awk -v h="$APP_HASH" '$1==h{print $2; exit}')"
  LBL="${LBL}, $([[ -n "$ga" ]] && echo "the GitHub asset $ga" || echo "not a GitHub asset (Play's file, or GitHub unreachable)")"
fi
ws_ok "${VERSION} (${VCODE}), signer ${SIGNER}, ABIs ${ABIS}: ${LBL}"

ws_section "SOURCE (whole repo, tag ${TAG})"
rc=0 UF=()   # rootless podman: container root is the caller; docker: run as the caller
[[ "$WS_ENGINE" != docker ]] || UF=(--user "$(id -u):$(id -g)")
out="$(ws_ctr run --rm "${UF[@]}" "${GC[@]}" -e HOME=/tmp -v "$W:/w" -w /w --entrypoint sh "$IMG" -c '
  git clone --quiet "$1" src || exit 10
  cd src || exit 13
  git rev-parse --verify --quiet "refs/tags/$2^{commit}" >/dev/null || exit 11
  git -c advice.detachedHead=false checkout --quiet "refs/tags/$2" || exit 13
  printf "%s %s\n" "$(git rev-parse HEAD)" "$(git cat-file -t "refs/tags/$2")"' sh "$GH/phoenix.git" "$TAG")" || rc=$?
case "$rc" in
  0) ;;
  10) nov "git clone failed: $GH/phoenix.git" ;;
  11) nov "Tag ${TAG} is not in ${GH}/phoenix (yet?). No verdict: requeue once ACINQ pushes it." ;;
  *) nov "Checkout of ${TAG} failed (exit ${rc})" ;;
esac
COMMIT="${out%% *}"; [[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the commit of ${TAG}"
case "${out##* }" in tag) TAG_INFO="Tag ${TAG}: annotated (its signature is not checked)" ;; *) TAG_INFO="Tag ${TAG}: lightweight, so it carries no signature" ;; esac
G="$W/src/phoenix-android/build.gradle.kts"
src_vn="$(sed -nE 's/^ *versionName = "([^"]+)".*/\1/p' "$G" | head -n1)"
src_vc="$(sed -nE 's/^ *versionCode = ([0-9]+).*/\1/p' "$G" | head -n1)"
[[ "$src_vn|$src_vc" == "$VERSION|$VCODE" ]] || nov "Tag ${TAG} says ${src_vn:-?} (${src_vc:-?}), the APK ${VERSION} (${VCODE})"
ws_ok "${TAG} = ${COMMIT}"
# Embedded short hash: 2.9.0 and later as written; earlier official APKs held 9 characters.
SHORT9=0; [[ "$(printf '%s\n' 2.9.0 "$VERSION" | sort -V | head -n1)" == 2.9.0 ]] || SHORT9=1

ws_section "GRADLE WRAPPERS (C11 build tools)"
fetch "https://gradle.org/release-checksums/" "$W/gradle-checksums.html"
# The page must be the real list (it holds the Gradle 6.5.1 wrapper's checksum), or a wrapper would wrongly count as unknown.
grep -qF 70239e6ca1f0d5e3b2808ef6d82390cf9ad58d3a3a0d271677a51d1b89475857 "$W/gradle-checksums.html" || nov "gradle.org's checksum page is not the expected list (maintenance page or new format)"
WRAP_BAD=""
wrap_check() {  # wrap_check NAME JAR
  local h; h="$(ws_sha256 "$2")"
  if grep -qF "$h" "$W/gradle-checksums.html"; then ws_ok "$1 gradle-wrapper.jar ${h}: in Gradle's published checksums"
  else ws_warn "$1 gradle-wrapper.jar ${h}: NOT in Gradle's published checksums"; WRAP_BAD+="$1 "; fi
}
wrap_check phoenix "$W/src/gradle/wrapper/gradle-wrapper.jar"

ws_section "APP BUILD (:phoenix-android:assembleRelease, about 30 min)"
cat > "$W/ctx/build.sh" <<'APP_BUILD_END'
#!/bin/bash
set -euo pipefail
cd /home/ubuntu/phoenix
# ACINQ's Dockerfile: no local.properties, unix line ends, executable wrapper.
rm -f local.properties
find . -type f -print0 | xargs -0 dos2unix -q --
chmod +x gradlew
S=--short
if [[ "$WS_SHORT9" == 1 ]]; then
  find . -name build.gradle.kts -print0 | xargs -0 sed -i -e 's/--short HEAD/--short=9 HEAD/g' -e 's/"--verify", "--short"/"--verify", "--short=9"/g'
  ! grep -rnE --include=build.gradle.kts -- '"--short"|--short HEAD' . || { echo "ERROR: an unpinned --short is left"; exit 67; }
  S=--short=9
fi
grep -rn --include=build.gradle.kts -- 'rev-parse' . || true
h="$(git rev-parse --verify "$S" HEAD)"
echo "Embedded commit hash: ${h} (${#h} characters, git rev-parse --verify ${S} HEAD)"
echo "${h} ${#h}" > /out/short-hash.txt
./gradlew --no-daemon --no-build-cache --no-configuration-cache clean :phoenix-android:assembleRelease
mkdir -p /out/apk; cp phoenix-android/build/outputs/apk/release/*.apk /out/apk/
echo "SDK after the build: $(ls "$ANDROID_HOME/platforms" "$ANDROID_HOME/build-tools" | tr '\n' ' ')"
APP_BUILD_END
rc=0
ctr app "$W/build.log" "${GC[@]}" -e WS_SHORT9="$SHORT9" -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 \
  -v "$W/src:/home/ubuntu/phoenix" -v "$W/gradle:/root/.gradle" -v "$W/built:/out" -v "$W/ctx/build.sh:/b.sh:ro" \
  "$IMG" bash /b.sh || rc=$?
case "$rc" in
  0) ;;
  67) nov "The 9-character hash patch left an unpinned --short (the build files changed)" ;;
  *) [[ "$rc" -ne 90 && "$rc" -lt 128 ]] || nov "Build exited ${rc} (log not written, killed or stopped)"
     k="$(ws_gradle_failure_kind "$W/build.log")"
     [[ "$k" == source ]] || nov "Build failed (exit ${rc}, ${k}); not a compiler error in the source. Log: $W/build.log"
     FTBFS="the build failed at ${TAG} with a compiler or resource error (exit ${rc}). Log: build.log" ;;
esac
read -r SHORT SHORTLEN < "$W/built/short-hash.txt" 2>/dev/null || SHORT="" SHORTLEN=""
HASHLINE="Embedded commit hash: ${SHORT:-not read} (${SHORTLEN:-?} characters, $([[ "$SHORT9" == 1 ]] && echo "pinned to 9, before 2.9.0" || echo "as ACINQ's build files say"))"
if ws_dl "https://api.github.com/repos/ACINQ/phoenix/commits/$COMMIT" "$W/commit.json"; then
  SIG="$(tr -d ' \n' < "$W/commit.json" | grep -oE '"verification":\{"verified":(true|false),"reason":"[a-z_]+"' | sed -E 's/.*:(true|false),.*:"(.*)"/\1 (\2)/' || true)"
fi
SIG="GitHub's commit signature check: ${SIG:-not read}"

results() {  # results VERDICT DIFFTEXT
  echo
  ws_results_block "$APP_ID" "$SIGNER" "$VERSION" "$VCODE" "$1" "$APP_HASH" "$COMMIT" "$2"$'\n'"${TAG_INFO}"$'\n'"${SIG}"$'\n'"${HASHLINE}"
  echo
  echo "appHash is the official APK as given (publish this one): ${LBL}. Labelled hashes:"
  echo "  official ${OFF##*/}: ${APP_HASH}"
  for f in "$W/built/apk"/*.apk; do [[ -f "$f" ]] && echo "  built    ${f##*/}: $(ws_sha256 "$f")"; done
  [[ ! -s "$W/cmp/c11.txt" ]] || { echo "ACINQ libraries (C11), sha256 of the file Gradle used vs our rebuild:"; sed 's/^/  /' "$W/cmp/c11.txt"; }
  [[ -z "$BLF" ]] || echo "build-lock.json (attach as output file): ${BLF}"
}
if [[ -n "$FTBFS" ]]; then
  ws_error "Phoenix ${VERSION}: ${FTBFS}"
  results ftbfs "(no build to compare: ${FTBFS})"
  ws_write_yaml ftbfs "Phoenix ${VERSION} (${VCODE}): ${FTBFS}" "${HASHES[@]}"
  exit 1
fi
BUILT="$(find "$W/built/apk" -name 'phoenix-*-mainnet-release.apk' -print -quit 2>/dev/null)"
[[ -f "$BUILT" ]] || nov "The build exited 0 but left no phoenix-*-mainnet-release.apk"

ws_section "ACINQ LIBRARIES (C11: rebuilt from their tags, compared with the files Gradle used)"
# Every fr.acinq file Gradle fetched for the app build (fresh Gradle home), minus sources, docs and metadata.
INV="$W/cmp/c11-used.txt"
find "$W/gradle/caches/modules-2/files-2.1" -mindepth 5 -maxdepth 5 -type f -path '*/fr.acinq.*' \( -name '*.jar' -o -name '*.aar' \) \
  ! -name '*-sources.jar' ! -name '*-javadoc.jar' ! -name '*metadata*' 2>/dev/null \
  | sed "s|^$W/gradle/caches/modules-2/files-2.1/||" | sort > "$INV"
[[ -s "$INV" ]] || nov "No fr.acinq library in the Gradle cache after the build: cannot check C11"
# repo version tasks, one line per library release; artifacts without a task are listed as not rebuilt.
: > "$W/ctx/libs.txt"
while IFS=/ read -r g a v _; do
  case "$a" in
    secp256k1-kmp-jvm)           r=secp256k1-kmp t=":publishJvmPublicationToMavenLocal" ;;
    secp256k1-kmp-jni-jvm)       r=secp256k1-kmp t=":jni:jvm:all:publishJvmPublicationToMavenLocal" ;;
    # -jni-jvm-linux is not rebuilt: ACINQ's CI compiles it with the runner's GCC (15.2.0 for 0.26.0), and its .so files are not in the APK.
    secp256k1-kmp-jni-android)   r=secp256k1-kmp t=":jni:android:publishAndroidPublicationToMavenLocal" ;;
    bitcoin-kmp-jvm)             r=bitcoin-kmp   t=":publishJvmPublicationToMavenLocal" ;;
    lightning-kmp-core-jvm)      r=lightning-kmp t=":lightning-kmp-core:publishJvmPublicationToMavenLocal" ;;
    *) continue ;;
  esac
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || nov "Unexpected version ${v} for ${g}:${a}"
  echo "$r $v $t" >> "$W/ctx/libs.txt"
done < "$INV"
awk '{k=$1" "$2; t[k]=t[k]" "$3} END{for(k in t) print k t[k]}' "$W/ctx/libs.txt" | sort > "$W/ctx/libs2.txt"
cat "$W/ctx/libs2.txt"
cat > "$W/ctx/libs.sh" <<'LIBS_BUILD_END'
#!/bin/bash
set -uo pipefail
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64; export PATH="$JAVA_HOME/bin:$PATH"
# Folders as on ACINQ's CI (GitHub Actions): the Build IDs of the Android .so files depend on them.
mkdir -p /usr/local/lib/android && mv "$ANDROID_HOME" /usr/local/lib/android/sdk || exit 21
export ANDROID_HOME=/usr/local/lib/android/sdk ANDROID_SDK_ROOT=/usr/local/lib/android/sdk
while read -r repo ver tasks; do
  d="/home/runner/work/$repo/$repo"; echo; echo "=== $repo v$ver: $tasks ==="
  {
    git clone --quiet "https://github.com/ACINQ/$repo.git" "$d" || exit 10
    git -C "$d" rev-parse --verify --quiet "refs/tags/v$ver^{commit}" >/dev/null || exit 11
    git -C "$d" -c advice.detachedHead=false checkout --quiet "refs/tags/v$ver" || exit 10
    git -C "$d" submodule update --quiet --init --recursive || exit 10
    echo "v$ver = $(git -C "$d" rev-parse HEAD)"
    # shellcheck disable=SC2086
    (cd "$d" && ./gradlew --no-daemon $tasks) || exit 20
  } < /dev/null
done < /ctx/libs2.txt
LIBS_BUILD_END
rc=0
ctr libs "$W/libs.log" "${GC[@]}" -v "$W/ctx:/ctx:ro" -v "$W/libs:/home/runner/work" -v "$W/m2:/root/.m2" -v "$W/lgradle:/root/.gradle" \
  "$IMG" bash /ctx/libs.sh || rc=$?
case "$rc" in
  0) ;;
  11) nov "A library tag the app build pins is missing upstream (see libs.log)" ;;
  *) nov "C11 library rebuild failed (exit ${rc}, $(ws_gradle_failure_kind "$W/libs.log")). Log: $W/libs.log" ;;
esac
for d in "$W"/libs/*/*/; do [[ -f "$d/gradle/wrapper/gradle-wrapper.jar" ]] && wrap_check "$(basename "$d")" "$d/gradle/wrapper/gradle-wrapper.jar"; done
C11_D=0 C11_N=0
while IFS= read -r p; do
  f="${p##*/}" u="$W/gradle/caches/modules-2/files-2.1/$p"
  r="$(find "$W/m2/repository/fr/acinq" -type f -name "$f" -print -quit 2>/dev/null)"
  if [[ -z "$r" ]]; then echo "NOT REBUILT $f $(ws_sha256 "$u")"; C11_N=$((C11_N + 1))
  elif [[ "$(ws_sha256 "$u")" == "$(ws_sha256 "$r")" ]]; then echo "MATCH       $f $(ws_sha256 "$u")"
  else echo "DIFFER      $f used $(ws_sha256 "$u") rebuilt $(ws_sha256 "$r")"; C11_D=$((C11_D + 1)); fi
done < "$INV" > "$W/cmp/c11.txt"
cat "$W/cmp/c11.txt"
C11_NR="$(awk '$1=="NOT"{printf "%s%s", s, $3; s=", "}' "$W/cmp/c11.txt")"

ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
BL_SH="$W/ctx/ws-buildlock.sh" BL="$W/build-lock/build-lock.json"
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  ctr lock "$W/build-lock.log" "${GC[@]}" -v "$W/build-lock:/build-lock" -v "$BL_SH:/bl.sh:ro" -v "$W/gradle:/g:ro" -v "$W/src:/src:ro" \
    "$IMG" bash /bl.sh --out /build-lock --gradle-home /g --src /src --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" >/dev/null \
    && [[ -s "$BL" ]] && grep -q '"ecosystem": *"gradle"' "$BL" && BLF="$BL" && ws_ok "build-lock.json: ${BL} (sha256 $(ws_sha256 "$BL"))" \
    || ws_warn "No usable build-lock.json with gradle rows (see ${W}/build-lock.log)."
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

ws_section "COMPARE (every ZIP entry)"
cp -- "$OFF" "$W/cmp/official.apk"; cp -- "$BUILT" "$W/cmp/built.apk"
cat > "$W/ctx/cmp.sh" <<'CMP_END'
#!/bin/bash
set -uo pipefail
cd /c || exit 3; rm -rf o b xo xb; mkdir o b
# A failed unzip or diff must never read as "no differences".
unzip -q official.apk -d o; r1=$?; unzip -q built.apk -d b; r2=$?
(( r1 == 0 && r2 == 0 )) && [[ -n "$(find o -type f -print -quit)" && -n "$(find b -type f -print -quit)" ]] || { echo "FATAL: unzip failed ($r1/$r2)"; exit 3; }
echo "files: $(find o -type f | wc -l) official, $(find b -type f | wc -l) built"
d="$(diff -rq o b)"; rc=$?; (( rc < 2 )) || { echo "FATAL: diff failed ($rc)"; exit 3; }
# Expand one-sided directories to files.
d="$(while IFS= read -r l; do
  if [[ "$l" =~ ^Only\ in\ ([ob])(/[^:]*)?:\ (.*)$ ]]; then s="${BASH_REMATCH[1]}"; p="${BASH_REMATCH[2]#/}"; p="${p:+$p/}${BASH_REMATCH[3]}"
    if [[ -d "$s/$p" ]]; then (cd "$s" && find "$p" -type f | sort | sed "s|^|Only in $s: |"); else echo "Only in $s: $p"; fi
  elif [[ -n "$l" ]]; then printf '%s\n' "$l"; fi; done <<< "$d")"
printf '%s\n' "$d" > diff-unzipped.txt
# Signing: JAR signature files directly under META-INF/, official side only (D5).
sig="$(grep -E '^Only in o: META-INF/[^/]+\.(SF|RSA|DSA|EC)$|^Only in o: META-INF/MANIFEST\.MF$' <<< "$d" || true)"
cnt="$(grep -vxF -f <(printf '%s\n' "$sig") <<< "$d" | grep . || true)"
[[ -n "$sig" ]] || cnt="$d"
acc=0
# resources.arsc: decoded with apktool first (D6); identical decoded res/ is accepted (WS #574).
if grep -q '^Files o/resources\.arsc and b/resources\.arsc differ$' <<< "$cnt"; then
  if java -jar /opt/apktool.jar d -f --no-src --no-debug-info official.apk -o xo >/dev/null 2>&1 \
     && java -jar /opt/apktool.jar d -f --no-src --no-debug-info built.apk -o xb >/dev/null 2>&1 && [[ -d xo/res && -d xb/res ]]; then
    if diff -r xo/res xb/res > diff-resources-decoded.txt; then echo "resources.arsc: decoded res/ identical (accepted)"; acc=1
    else echo "resources.arsc: decoded res/ differs (counted), see diff-resources-decoded.txt"; fi
  else echo "resources.arsc: apktool decode failed (counted)"; fi
fi
[[ "$acc" == 0 ]] || cnt="$(grep -vxF 'Files o/resources.arsc and b/resources.arsc differ' <<< "$cnt" || true)"
printf '%s\n' "$cnt" | grep . > diff-counted.txt || true
for f in $(sed -nE 's|^Files o/(.*) and b/.* differ$|\1|p' diff-counted.txt); do echo "$f: official $(sha256sum "o/$f" | cut -c1-64) built $(sha256sum "b/$f" | cut -c1-64)"; done > diff-hashes.txt
echo "TOTALS $(grep -c . <<< "$d") $(grep -c . <<< "$sig") $(grep -c . diff-counted.txt) $acc"
rm -rf o b xo xb
CMP_END
ctr cmp "$W/cmp/cmp.log" -v "$W/cmp:/c" -v "$W/ctx/cmp.sh:/cmp.sh:ro" "$IMG" bash /cmp.sh || nov "APK comparison failed (unzip, diff or apktool)"
read -r _ T M N ACC < <(grep '^TOTALS' "$W/cmp/cmp.log") || nov "No comparison summary"
rm -f "$W/cmp/official.apk" "$W/cmp/built.apk"
ws_diff_preview "$W/cmp/diff-counted.txt"

ws_section "RESULT"
WB="$(echo $WRAP_BAD)"
D="APK: ${T} diff(s), ${M} META-INF signing (official only), ${ACC} accepted (resources.arsc, decoded res/ identical), ${N} counted; full list cmp/diff-counted.txt, hashes cmp/diff-hashes.txt"
D+=$'\n'"C11: ${C11_D} rebuilt ACINQ file(s) differ, ${C11_N} not rebuilt${C11_NR:+ (${C11_NR})}; cmp/c11.txt"
D+=$'\n'"Gradle wrappers outside Gradle's published checksums: ${WB:-none}"
if [[ "$N" -eq 0 && "$C11_D" -eq 0 && -z "$WB" ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${N} APK diff(s), ${C11_D} library diff(s), wrappers: ${WB:-ok})"; fi
results "$verdict" "$D"
ws_write_yaml "$verdict" "Phoenix ${VERSION} (${VCODE}), tag ${TAG} = commit ${COMMIT}. ${TAG_INFO}. ${SIG}. ${HASHLINE}.
Official: ${LBL}; appHash ${APP_HASH}.
Build: ACINQ's Dockerfile steps (ubuntu 24.04 by digest, JDK 17), :phoenix-android:assembleRelease from a full clone.
Compared every ZIP entry: ${T} diff(s), ${M} META-INF signing files (official only), ${ACC} accepted (resources.arsc with identical decoded res/), ${N} counted.
C11: ACINQ libraries rebuilt from their tags: ${C11_D} differ from the files the build used; not rebuilt: ${C11_NR:-none} (darwin/mingw jars need macOS/Windows hosts; the linux jar is not in the APK). Gradle wrappers not in Gradle's checksums: ${WB:-none}.${BLF:+ build-lock.json in the workspace.}" "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
