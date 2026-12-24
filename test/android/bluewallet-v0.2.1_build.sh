#!/usr/bin/env bash
# bluewallet-v0.2.1_build.sh - BlueWallet Android reproducible build verification (fat APK)
# Version:          v0.2.1
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-22
# Organization:     WalletScrutiny.com
# App ID:           io.bluewallet.bluewallet
# Project:          https://github.com/BlueWallet/BlueWallet
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official fat APK (Play, re-signed by Play App Signing, or the GitHub release APK signed
#   by BlueWallet; with only --version the GitHub release APK is downloaded and checked against the
#   release's published sha256). Pin the commit from the versionCode: from 8.0.5 it encodes a Release
#   workflow run, whose commit and branch (built into the JS bundle) the GitHub API gives; before, it
#   was a unix timestamp: the newest first-parent master commit before it declaring the versionName. Build in an
#   Ubuntu 24.04 image with upstream CI's pins and paths: npm ci --omit=dev, then gradlew assembleRelease
#   with Bugsnag uploads off. Compare every entry of the unzipped APKs; a difference is excluded only
#   when it earns a class with printed evidence (root signing files, Play SourceStamp, Play manifest
#   meta-data, decoded-identical resources). A differing random Bugsnag BUILD_UUID is NOT excluded:
#   upstream can fix it (https://github.com/BlueWallet/BlueWallet/issues/9160).
#   Library ws-rb-core (#1023); build-lock.json from the Gradle cache and npm tree (#1000) never
#   changes the verdict. A network or package-server failure ends with no verdict, never ftbfs (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_NAME="bluewallet-v0.2.1_build.sh"
SCRIPT_VERSION="v0.2.1"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "${SCRIPT_NAME} ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

set -uo pipefail

# ---- WalletScrutiny library (GitLab #1023), pinned by sha256: standard loader ----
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
  WS_LIB_PATH="$f" WS_LIB_TMP="$t"
  . "$f"
  [ -z "$t" ] || [ -n "${WS_LIB_MOUNT:-}" ] || rm -rf -- "$t"
  [ "${WS_LIB_LOADED_VERSION:-}" = "$WS_LIB_VERSION" ] || { echo "[FAIL] $f holds ${WS_LIB_LOADED_VERSION:-no version}, not $WS_LIB_VERSION: no verdict" >&2; exit 2; }
  echo "Library: $WS_LIB $WS_LIB_VERSION sha256: $WS_LIB_SHA256"
}
ws_lib_load

APP_ID="io.bluewallet.bluewallet"
REPO_URL="https://github.com/BlueWallet/BlueWallet"
API_URL="https://api.github.com/repos/BlueWallet/BlueWallet/releases/tags"
# Release workflow (.github/workflows/build-ios-release-pullrequest.yml, "Plan Release" job, from 8.0.5):
# BUILD_NUMBER = 1904000000 + GITHUB_RUN_NUMBER * 10 + GITHUB_RUN_ATTEMPT is the Android versionCode.
RUNS_URL="https://api.github.com/repos/BlueWallet/BlueWallet/actions/workflows/build-ios-release-pullrequest.yml/runs"
RUN_BASE=1904000000
# Upstream CI (ubuntu-24.04 runner) builds here; matched, since NDK/prefab paths end up in every .so.
CI_PATH="/home/runner/work/BlueWallet/BlueWallet"
BASE_IMG="docker.io/library/ubuntu:24.04@sha256:a08e551cb33850e4740772b38217fc1796a66da2506d312abe51acda354ff061"
BUILDLOCK_REV="6eb3c49f860de9b6fbe152cb0c71dd9a4413a979"
BUILDLOCK_SHA256="fc1d41a45cd1fb455edab9478078c827937761c85966272f4487930f718f8812"

VERSION="" BINARY="" ARCH="" REV_ARG="${WS_GIT_REVISION:-}" W="" BG_PID="" HASHES=() BUILD_LOCK_FILE=""
VNAME="" VCODE="" SIGNER="" APP_HASH="" COMMIT="" REV_SOURCE="" TAG_INFO=""
RUN_NO="" RUN_ATT="" RUN_EVENT="" RUN_BRANCH="" RUN_SHA="" RUN_TS="" HEAD_REF=""

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>] [--git-revision <sha>]
  --binary, --apk  the official fat APK (Play or GitHub release), or a directory holding exactly one .apk
  --version        release version; read from the APK when omitted. Without --binary the GitHub release
                   APK of this version is downloaded and checked against its published sha256
  --arch           optional; must be one of the APK's ABIs (the fat APK is compared whole)
  --type           accepted for ABS compatibility; unused
  --git-revision   commit to build (7-40 hex; also WS_GIT_REVISION). Default: the commit of the Release
                   workflow run encoded in the versionCode (from 8.0.5), else the newest first-parent
                   master commit before the versionCode timestamp that declares the versionName
  --help
Env: GITHUB_TOKEN (optional, GitHub API only; raises the API rate limit); MEM_LIMIT (docker only, default 24g).
Exit codes: 0 reproducible, 1 not_reproducible/ftbfs/no verdict, 2 invalid parameters
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    --git-revision) ws_require_value "$1" "${2:-}"; REV_ARG="$2"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
  if [[ -d "$BINARY" ]]; then
    mapfile -t apks < <(find "$BINARY" -maxdepth 1 -type f -name '*.apk')
    [[ "${#apks[@]}" -eq 1 ]] || inv "--binary directory must hold exactly one .apk (found ${#apks[@]}); BlueWallet ships one fat APK."
    BINARY="${apks[0]}"
  fi
  [[ -f "$BINARY" ]] || inv "--binary is not a regular file: ${BINARY}"
  BINARY="$(realpath "$BINARY")"
fi
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|x86) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9][0-9A-Za-z._-]*$ ]] || inv "Unsafe version string: ${VERSION}"
[[ -z "$REV_ARG" || "$REV_ARG" =~ ^[0-9a-fA-F]{7,40}$ ]] || inv "--git-revision must be 7-40 hex characters (got: '${REV_ARG}')."

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
MEM_ARGS=(); if [[ "$WS_ENGINE" == docker ]]; then MEM_LIMIT="${MEM_LIMIT-24g}"; [[ -z "$MEM_LIMIT" ]] || MEM_ARGS=(--memory="$MEM_LIMIT"); fi
IMG="localhost/ws-bluewallet:${WS_RUN_ID}"

# The APK's own version is read inside the build image; until then the workspace is named by --version.
ws_workspace bluewallet "${VERSION:-apk}"
W="$WS_WORKDIR"
mkdir -p "${W}/ctx" "${W}/official" "${W}/src" "${W}/gradle-home" "${W}/out" "${W}/cmp" "${W}/build-lock" || nov "Cannot populate ${W}."
for c in api dl meta build lock-get lock compare; do ws_track_container "bluewallet-${WS_RUN_ID}-${c}"; done

# Background + wait: a signal acts at once; the exit hook stops and reaps it.
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
ws_cleanup_hook() { [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true; }
# bx STAGE [run options] -- CMD...: a named container in the build image, as the caller, HOME as on CI.
bx() {
  local n="bluewallet-${WS_RUN_ID}-$1"; local -a o=(); shift
  while [[ $# -gt 0 && "$1" != -- ]]; do o+=("$1"); shift; done; shift
  # shellcheck disable=SC2046
  ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/home/runner "${o[@]}" "$IMG" "$@"
}
# bxlog STAGE LOG [run options] -- CMD...: bx in the background, output to the terminal and LOG.
# Returns the container's exit code, or 90 if LOG could not be written.
bxlog() {
  local s="$1" l="$2" rc=0; shift 2
  bg_wait bash -c 'l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" bx "$s" "$@" || rc=$?
  return $rc
}
export -f bx ws_ctr ws_user_flags; export IMG WS_RUN_ID

ws_section "BUILD IMAGE (Ubuntu 24.04 by digest; upstream CI's node, JDK, SDK and NDK pins)"
# Pins are what upstream's Android release job used for 8.0.5 (Release run 12332, job 154876771640):
# node 24.22.3 with npm 12.2.2 installed globally, Temurin 17.0.21.1+2 (runner path 17.0.21-2), SDK 36 /
# build-tools 36.0.0 / NDK 28.2.13676358; AGP auto-installs NDK 27.0.12077973 (realm) and CMake 3.22.1.
# From 8.0.4 (RN 0.88) SDK 37 / build-tools 37.0.0 too. All are pre-installed, since the SDK is
# read-only for the build user. Paths match the runner.
cat > "${W}/ctx/Dockerfile" <<EOF
FROM ${BASE_IMG}
ARG DEBIAN_FRONTEND=noninteractive
ENV TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip wget curl ca-certificates xz-utils \\
  && rm -rf /var/lib/apt/lists/*
RUN cd /tmp && wget -q https://nodejs.org/dist/v24.22.3/node-v24.22.3-linux-x64.tar.xz \\
  && echo "4f2b175a6d53a5c617a80dba2676238a0688cef28c6da4eba35c7d844e66fcfb  node-v24.22.3-linux-x64.tar.xz" | sha256sum -c - \\
  && mkdir -p /opt/hostedtoolcache/node/24.22.3/x64 \\
  && tar -xJf node-v24.22.3-linux-x64.tar.xz -C /opt/hostedtoolcache/node/24.22.3/x64 --strip-components=1 && rm node-v24.22.3-linux-x64.tar.xz \\
  && wget -q https://registry.npmjs.org/npm/-/npm-12.2.2.tgz \\
  && echo "07fecbf753e2c3bc10ebeb3e9ed8738f6a0cc1292998b79e2e9f1dd2a5525e0c  npm-12.2.2.tgz" | sha256sum -c - \\
  && PATH=/opt/hostedtoolcache/node/24.22.3/x64/bin:\$PATH npm install --global --no-audit --no-fund ./npm-12.2.2.tgz \\
  && rm npm-12.2.2.tgz && test "\$(PATH=/opt/hostedtoolcache/node/24.22.3/x64/bin:\$PATH npm --version)" = 12.2.2
RUN cd /tmp && wget -q -O jdk.tar.gz "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_x64_linux_hotspot_17.0.21.1_2.tar.gz" \\
  && echo "0b0ac5eab6db6abaec68c9913bcddb31321e5da411c45073d520d9c125e6f7b4  jdk.tar.gz" | sha256sum -c - \\
  && mkdir -p /opt/hostedtoolcache/Java_Temurin-Hotspot_jdk/17.0.21-2/x64 \\
  && tar -xzf jdk.tar.gz -C /opt/hostedtoolcache/Java_Temurin-Hotspot_jdk/17.0.21-2/x64 --strip-components=1 && rm jdk.tar.gz
ENV JAVA_HOME=/opt/hostedtoolcache/Java_Temurin-Hotspot_jdk/17.0.21-2/x64 ANDROID_HOME=/usr/local/lib/android/sdk \\
    ANDROID_SDK_ROOT=/usr/local/lib/android/sdk
ENV PATH=/opt/hostedtoolcache/node/24.22.3/x64/bin:/usr/local/lib/android/sdk/cmdline-tools/latest/bin:/usr/local/lib/android/sdk/platform-tools:/opt/hostedtoolcache/Java_Temurin-Hotspot_jdk/17.0.21-2/x64/bin:\$PATH
RUN mkdir -p \$ANDROID_HOME/cmdline-tools && cd \$ANDROID_HOME/cmdline-tools \\
  && wget -q https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip -O ct.zip \\
  && echo "2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258  ct.zip" | sha256sum -c - \\
  && unzip -q ct.zip && rm ct.zip && mv cmdline-tools latest
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platforms;android-36" "build-tools;36.0.0" "platforms;android-37.0" \\
    "build-tools;37.0.0" "platform-tools" "ndk;28.2.13676358" "ndk;27.0.12077973" "cmake;3.22.1" >/dev/null \\
  && chmod -R a+rX \$ANDROID_HOME
RUN wget -q -O /opt/apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar \\
  && echo "dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423  /opt/apktool.jar" | sha256sum -c - && chmod 0644 /opt/apktool.jar
RUN mkdir -p /tmp/afw /home/runner/work/BlueWallet/BlueWallet /home/runner/.gradle \\
  && chmod 0777 /tmp /tmp/afw /home/runner /home/runner/work /home/runner/work/BlueWallet /home/runner/.gradle
WORKDIR /home/runner/work
EOF
ws_track_image "$IMG"
bargs=(-f "${W}/ctx/Dockerfile" -t "$IMG"); [[ "$WS_ENGINE" != podman ]] || bargs=(--format docker "${bargs[@]}")
bg_wait "${CTR[@]}" build "${bargs[@]}" "${W}/ctx" || nov "Build image failed (network, apt, mirror or registry?); see the output above."
ws_ok "Image ${IMG} built (per-run, removed at exit)."

if [[ -z "$BINARY" ]]; then
  ws_section "OFFICIAL APK (GitHub release ${VERSION}; tagged v${VERSION} up to 8.0.4, ${VERSION} from 8.0.5)"
  # The token (if set) goes into a private wgetrc in the container's /tmp (printf is a builtin), never on
  # a command line; no redirects, so the header goes to api.github.com only.
  # One request per tag spelling; wget exits 8 on an HTTP error (404: try the next one).
  bx api -e GITHUB_TOKEN -- sh -c 'umask 077; c="$(mktemp)" || exit 9
    if [ -n "${GITHUB_TOKEN:-}" ]; then printf "header = Authorization: Bearer %s\n" "$GITHUB_TOKEN" > "$c" || exit 9; fi
    for u in "$@"; do wget --config="$c" --max-redirect=0 -q -O - --tries=3 --timeout=60 "$u"; r=$?; [ $r -eq 8 ] || break; done
    rm -f "$c"; exit $r' \
    sh "${API_URL}/v${VERSION}" "${API_URL}/${VERSION}" > "${W}/release.json" \
    || nov "GitHub API request for release v${VERSION} / ${VERSION} failed (network, rate limit or no such release)."
  line="$(tr -d '\n' < "${W}/release.json" | sed 's/"url": *"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | grep -E "\"name\": *\"BlueWallet-${VERSION//./\\.}-[0-9]+\.apk\"" || true)"
  [[ "$(printf '%s\n' "$line" | grep -c . || true)" -eq 1 ]] || nov "Release ${VERSION} has no single BlueWallet-${VERSION}-<code>.apk asset."
  asset="$(printf '%s\n' "$line" | grep -oE '"name": *"[^"]+"' | head -n1 | sed 's/.*"\([^"]*\)"$/\1/' || true)"
  want="$(printf '%s\n' "$line" | grep -oE '"digest": *"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' | head -n1 || true)"
  url="$(printf '%s\n' "$line" | grep -oE '"browser_download_url": *"https://github\.com/[^"]+"' | sed 's/.*"\(https:[^"]*\)"$/\1/' | head -n1 || true)"
  [[ -n "$want" && -n "$url" ]] || nov "Asset ${asset} has no published sha256 or download URL."
  ws_info "Downloading ${asset} (published sha256 ${want})..."
  bx dl -v "${W}/official:/o" -- wget -q -O /o/app.apk --tries=3 --timeout=300 "$url" || nov "Download of ${asset} failed."
  got="$(ws_sha256 "${W}/official/app.apk")"
  [[ "$got" == "$want" ]] || { rm -f "${W}/official/app.apk"; nov "sha256 mismatch for ${asset}: expected ${want}, got ${got}."; }
  BINARY="${W}/official/app.apk"; HASHES=("$got")
else
  cp "$BINARY" "${W}/official/app.apk" || nov "Cannot copy ${BINARY}."
fi
APP_HASH="$(ws_sha256 "${W}/official/app.apk")"

ws_section "OFFICIAL APK METADATA"
cat > "${W}/ctx/meta.sh" <<'EOF'
BT="${ANDROID_HOME}/build-tools/36.0.0" A=/w/official/app.apk O=/w/out
info="$("$BT/aapt2" dump badging $A 2>/dev/null)" || exit 3
p="$(printf '%s\n' "$info" | grep '^package:' | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
split="$(printf '%s\n' "$info" | sed -n "s/.*split='\([^']*\)'.*/\1/p" | head -n1)"
abis="$(printf '%s\n' "$info" | sed -n "s/^native-code: //p" | tr -d "'")"
sv="$("$BT/apksigner" verify --verbose --print-certs $A 2>/dev/null)" || exit 4
signer="$(printf '%s\n' "$sv" | awk '/Signer #1 certificate SHA-256/ {print $NF; exit}')"
stamp="$(printf '%s\n' "$sv" | grep -c 'Verified for SourceStamp: true')"
agp="$(unzip -p $A META-INF/com/android/build/gradle/app-metadata.properties 2>/dev/null | sed -n 's/^androidGradlePluginVersion=//p' | head -n1)"
"$BT/aapt2" dump xmltree --file AndroidManifest.xml $A > $O/manifest-official.txt 2>/dev/null || exit 5
uuid="$(grep -A1 'android:name([^)]*)="com.bugsnag.android.BUILD_UUID"' $O/manifest-official.txt | sed -n 's/.*android:value([^)]*)="\([^"]*\)".*/\1/p' | head -n1)"
# The react-native gradle plugin writes the BUILD HOST's LAN IP into this release resource
# (AgpConfiguratorUtils.configureDevServerLocation); -PreactNativeDevServerIp overrides it.
devip="$("$BT/aapt2" dump resources $A 2>/dev/null | grep -A1 'string/react_native_dev_server_ip' | sed -n 's/.*"\([0-9.]*\)".*/\1/p' | head -n1)"
echo "[META] SourceStamp: ${stamp}; AGP: ${agp:-none}; Bugsnag BUILD_UUID: ${uuid:-none}; dev_server_ip: ${devip:-none}; ABIs: ${abis:-none}" >&2
echo "$(g name)|$(g versionName)|$(g versionCode)|${split}|${signer}|${agp}|${uuid}|${devip}|${abis}"
EOF
meta="$(bx meta -v "${W}:/w" -- bash /w/ctx/meta.sh | tail -n1)" || nov "APK metadata read failed (aapt2 or apksigner verify); see the output above."
IFS='|' read -r pkg VNAME VCODE split SIGNER OFF_AGP OFF_UUID DEV_IP ABIS <<< "$meta"
[[ -n "$pkg" ]] || nov "Could not read the manifest of the official APK."
[[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: the APK is ${pkg}, expected ${APP_ID}."
[[ -z "$split" ]] || inv "The APK is config split '${split}'; BlueWallet ships one fat APK, not splits."
[[ "$SIGNER" =~ ^[0-9a-f]{64}$ ]] || nov "No verified signer for the official APK."
[[ -n "$VNAME" && "$VNAME" =~ ^[0-9][0-9A-Za-z._-]*$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read a usable versionName/versionCode (${VNAME}/${VCODE})."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
[[ -z "$ARCH" || " ${ABIS} " == *" ${ARCH} "* ]] || inv "--arch ${ARCH} is not among the APK's ABIs (${ABIS})."
VERSION="$VNAME"
BUILD_TIME=""
if [[ "$VCODE" =~ ^[1-9][0-9]{9}$ ]] && (( VCODE > RUN_BASE )); then
  RUN_NO=$(( (VCODE - RUN_BASE) / 10 )) RUN_ATT=$(( VCODE % 10 ))
  (( RUN_ATT >= 1 )) || nov "versionCode ${VCODE} encodes attempt 0, which upstream never writes."
elif [[ "$VCODE" =~ ^[0-9]{10}$ ]]; then BUILD_TIME="$(date -u -d "@${VCODE}" '+%Y-%m-%d %H:%M:%S UTC')"; fi
ws_ok "${APP_ID} ${VNAME} (versionCode ${VCODE}${BUILD_TIME:+ = build time $BUILD_TIME}${RUN_NO:+ = Release run $RUN_NO attempt $RUN_ATT}), signer ${SIGNER}, sha256 ${APP_HASH}"
if [[ -n "$RUN_NO" ]]; then
  ws_section "RELEASE RUN (versionCode ${VCODE} = ${RUN_BASE} + 10 x run ${RUN_NO} + attempt ${RUN_ATT})"
  # Runs come newest first, 100 per page: jump to the page the run number implies, then step.
  cat > "${W}/ctx/run.mjs" <<'EOF'
const [url, want] = [process.argv[2], Number(process.argv[3])];
const h = { 'User-Agent': 'walletscrutiny-rb', Accept: 'application/vnd.github+json' };
if (process.env.GITHUB_TOKEN) h.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
const page = async p => {
  const r = await fetch(`${url}?per_page=100&page=${p}`, { headers: h, redirect: 'error', signal: AbortSignal.timeout(60000) });
  if (!r.ok) { console.error(`GitHub API: HTTP ${r.status}`); process.exit(3); }
  return (await r.json()).workflow_runs || [];
};
const top = (await page(1))[0]?.run_number ?? 0;
let p = Math.max(1, Math.floor((top - want) / 100) + 1);
for (let i = 0; i < 6 && p >= 1; i++) {
  const runs = await page(p);
  const hit = runs.find(r => r.run_number === want);
  if (hit) {
    console.log([hit.event, hit.head_sha, Math.floor(Date.parse(hit.created_at) / 1000), hit.run_attempt, hit.html_url, hit.head_branch].join('|'));
    process.exit(0);
  }
  if (!runs.length) break;
  p += want < runs[runs.length - 1].run_number ? 1 : -1;
}
console.error(`Run ${want} not found (newest is ${top}).`); process.exit(4);
EOF
  run="$(bx api -e GITHUB_TOKEN -v "${W}:/w" -- node /w/ctx/run.mjs "$RUNS_URL" "$RUN_NO" | tail -n1)" \
    || nov "GitHub API lookup of Release run ${RUN_NO} failed (network, rate limit or no such run)."
  IFS='|' read -r RUN_EVENT RUN_SHA RUN_TS run_atts run_url RUN_BRANCH <<< "$run"  # branch last: may hold any char
  [[ "$RUN_SHA" =~ ^[0-9a-f]{40}$ && "$RUN_TS" =~ ^[0-9]+$ && "$run_atts" =~ ^[0-9]+$ ]] || nov "Unusable data for Release run ${RUN_NO}: ${run}"
  [[ "$RUN_BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] || nov "Release run ${RUN_NO} has an unexpected branch name: ${RUN_BRANCH}"
  (( RUN_ATT <= run_atts )) || nov "versionCode names attempt ${RUN_ATT}, but Release run ${RUN_NO} had ${run_atts}."
  # scripts/current-branch.sh prints GITHUB_HEAD_REF when set (pull_request runs), else reads git's ref names.
  case "$RUN_EVENT" in
    pull_request) HEAD_REF="$RUN_BRANCH" ;;
    push|workflow_dispatch) HEAD_REF="" ;;
    *) nov "Release run ${RUN_NO} has unknown event '${RUN_EVENT}'." ;;
  esac
  ws_ok "Release run ${RUN_NO}: ${RUN_EVENT} on ${RUN_BRANCH}, commit ${RUN_SHA}, started $(date -u -d "@${RUN_TS}" '+%Y-%m-%d %H:%M:%S UTC'), ${run_url}"
  [[ "$RUN_EVENT" != pull_request ]] || ws_warn "Pull request run: the commit may not be on master; the branch name is built in."
  [[ -z "$REV_ARG" || "$RUN_SHA" == "${REV_ARG,,}"* ]] || ws_warn "--git-revision ${REV_ARG} is not the run's commit ${RUN_SHA}; building ${REV_ARG} as asked."
fi
if [[ -n "$REV_ARG" ]]; then REV_SOURCE="--git-revision ${REV_ARG}"
elif [[ -n "$RUN_NO" ]]; then REV_SOURCE="commit of upstream Release run ${RUN_NO} attempt ${RUN_ATT} (${RUN_EVENT} on ${RUN_BRANCH}), decoded from versionCode ${VCODE}"
elif [[ -n "$BUILD_TIME" ]]; then REV_SOURCE="newest first-parent master commit before versionCode timestamp ${BUILD_TIME} declaring versionName ${VNAME}"
else REV_SOURCE="oldest first-parent master commit declaring versionName ${VNAME} (versionCode is not a timestamp)"; fi
ws_info "Revision: ${REV_SOURCE}"
[[ -n "$OFF_UUID" ]] || ws_warn "No Bugsnag BUILD_UUID in the official manifest; the built one will carry one unless upstream removed the plugin."
[[ -n "$DEV_IP" ]] && ws_info "react_native_dev_server_ip=${DEV_IP}: passed as -PreactNativeDevServerIp (build input, like versionCode)" \
  || ws_warn "No react_native_dev_server_ip resource in the official APK; the built one will carry this container's IP."

# Upload/report tasks would push NDK symbols and a build report to BlueWallet's Bugsnag account
# from OUR build; the manifest UUID task stays enabled as in CI.
cat > "${W}/ctx/no-upload.gradle" <<'EOF'
allprojects { p ->
  p.plugins.withId('com.bugsnag.android.gradle') {
    def b = p.extensions.getByName('bugsnag')
    ['uploadJvmMappings','uploadNdkMappings','uploadReactNativeMappings','reportBuilds'].each { b."$it".set(false) }
  }
}
EOF
# Exit codes: 10 clone, 11 revision not found or not pinnable, 12 checkout, 13 npm ci, 14 Gradle, 15 no APK,
# 16 no Gradle wrapper checksum (network), 17 the Release run's commit declares another versionName.
cat > "${W}/ctx/build.sh" <<'EOF'
set -uo pipefail
umask 022
export GRADLE_USER_HOME=/home/runner/.gradle   # CI's: the prefab include path under it is baked into libappmodules.so
git config --global --add safe.directory '*'
echo "=== Clone ${REPO_URL} === $(date)"
git clone --quiet "$REPO_URL" "$CI_PATH" || exit 10
cd "$CI_PATH" || exit 10
gvn() { git show "$1:android/app/build.gradle" 2>/dev/null | sed -n 's/^ *versionName *"\([^"]*\)".*/\1/p' | head -n1; }
if [[ -n "$REV" ]]; then
  git rev-parse -q --verify "${REV}^{commit}" >/dev/null || git fetch -q origin "$REV" 2>/dev/null
  REF="$(git rev-parse -q --verify "${REV}^{commit}")" || { echo "Revision ${REV} is not in ${REPO_URL}."; exit 11; }
  git merge-base --is-ancestor "$REF" origin/master || echo "NOTE: ${REF} is not reachable from origin/master"
  if [[ "$(gvn "$REF")" != "$VNAME" ]]; then
    echo "${REF:0:10} declares versionName $(gvn "$REF"), the APK is ${VNAME}"
    [[ -z "$RUN_EVENT" || -n "$REV_USER" ]] || exit 17
  fi
elif [[ -n "$BUILD_TS" ]]; then
  # CI: BUILD_NUMBER=$(date +%s) is taken ~3 min after checkout, so the built commit is the last
  # first-parent master commit before that second.
  REF="$(git rev-list -1 --first-parent --before="@${BUILD_TS}" origin/master)"
  [[ -n "$REF" ]] || { echo "No master commit before ${BUILD_TS}."; exit 11; }
  echo "  chosen: $(git log -1 --format='%h %ci %s' "$REF" | cut -c1-100)"
  NEXT="$(git rev-list --first-parent --reverse --after="@${BUILD_TS}" origin/master | head -n1)"
  [[ -z "$NEXT" ]] || echo "  next:   $(git log -1 --format='%h %ci %s' "$NEXT" | cut -c1-100) (after the build, excluded)"
  [[ "$(gvn "$REF")" == "$VNAME" ]] || { echo "Commit ${REF:0:10} declares versionName $(gvn "$REF"), the APK is ${VNAME}; pass --git-revision."; exit 11; }
else
  REF=""
  for c in $(git rev-list --first-parent origin/master); do
    if [[ "$(gvn "$c")" == "$VNAME" ]]; then REF="$c"; elif [[ -n "$REF" ]]; then break; fi
  done
  [[ -n "$REF" ]] || { echo "No master commit declares versionName ${VNAME}."; exit 11; }
  echo "AMBIGUOUS: versionCode is not a timestamp; building the oldest candidate. Pass --git-revision."
fi
# The release tag: type, signature presence and distance from the built commit (report only).
t="v${VNAME}"; git rev-parse -q --verify "refs/tags/$t" >/dev/null || t="$VNAME"
if git rev-parse -q --verify "refs/tags/$t" >/dev/null; then
  ty="$(git cat-file -t "refs/tags/$t")"; tc="$(git rev-parse "$t^{commit}")"
  sg=unsigned; git cat-file -p "refs/tags/$t" 2>/dev/null | grep -q 'BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE' && sg="signature present, not verified"
  rel="at the built commit"; [[ "$tc" == "$REF" ]] || rel="$(git rev-list --count "$REF..$tc" 2>/dev/null) commits after the built commit"
  echo "Tag $t: $([[ $ty == tag ]] && echo annotated || echo lightweight), ${sg}, commit ${tc:0:10}, ${rel}" > /w/out/tag.txt
else echo "No tag v${VNAME} or ${VNAME} in the repository" > /w/out/tag.txt; fi
# scripts/current-branch.sh writes the branch name into current-branch.json, which the JS bundle embeds.
if [[ -n "$RUN_EVENT" ]]; then
  # actions/checkout with ref <sha>: detached HEAD, no local branches, origin/<branch> at the commit
  # (no origin/HEAD). Other branches now at this commit are dropped: they cannot be dated.
  git checkout -q --detach "$REF" || exit 12
  git for-each-ref --format='%(refname)' refs/heads refs/remotes | while read -r r; do git update-ref --no-deref -d "$r"; done
  [[ "$RUN_EVENT" == pull_request ]] || git update-ref "refs/remotes/origin/${RUN_BRANCH}" "$REF" || exit 12
  echo "  CI checkout: detached, refs $(git for-each-ref --format='%(refname:short)' refs/remotes), GITHUB_HEAD_REF='${GITHUB_HEAD_REF}'"
else
  git checkout -q -B master "$REF" || exit 12
  git branch -q -u origin/master master 2>/dev/null
fi
git rev-parse HEAD > /w/out/commit.txt
echo "=== Revision under build: $(git log -1 --pretty=format:'%H %ci %s' | cut -c1-120)"
# scripts/release-notes.sh embeds `git log <newest tag>..HEAD` (newest by `git tag | sort`) into
# release-notes.json: drop tags created after the build, and the release's own lightweight tag on
# HEAD (it carries its commit's date), so the tag set matches CI's.
if [[ -n "$BUILD_TS" ]]; then
  late="$(git for-each-ref --format='%(creatordate:unix) %(refname:short)' refs/tags | awk -v t="$BUILD_TS" '$1>t{print $2}')"
  [[ -z "$late" ]] || { echo "Tags created after the build, removed locally: $(echo $late)"; git tag -d $late >/dev/null; }
  own="$(git for-each-ref --points-at HEAD --format='%(objecttype) %(refname:short)' refs/tags | awk -v v="$VNAME" '$1=="commit" && ($2==v || $2=="v"v){print $2}')"
  [[ -z "$own" ]] || { echo "Lightweight release tag on the built commit, removed locally: $(echo $own)"; git tag -d $own >/dev/null; }
fi
echo "  newest tag by sort: $(git tag | sort | tail -n1)"
# C11: the one committed binary is a build tool; check it against Gradle's published checksum.
wv="$(sed -n 's/^distributionUrl=.*gradle-\([0-9][0-9.]*\)-\(bin\|all\)\.zip$/\1/p' android/gradle/wrapper/gradle-wrapper.properties)"
[[ -n "$wv" ]] || { echo "No Gradle version in gradle-wrapper.properties"; exit 16; }
pub="$(curl -fsSL --retry 3 --max-time 60 "https://services.gradle.org/distributions/gradle-${wv}-wrapper.jar.sha256")" || exit 16
got="$(sha256sum android/gradle/wrapper/gradle-wrapper.jar | cut -d' ' -f1)"
[[ "$got" == "$pub" ]] && m=matches || m=MISMATCH
echo "gradle-wrapper.jar sha256 ${got} ${m} Gradle ${wv}'s published ${pub}" | tee /w/out/wrapper.txt
echo "=== Toolchain: node $(node --version), npm $(npm --version), $(java -version 2>&1 | head -n1)"
echo "=== npm ci --omit=dev === $(date)"
npm ci --omit=dev --no-audit --no-fund > /w/out/npm-ci.log 2>&1 || { tail -n 40 /w/out/npm-ci.log; exit 13; }
tail -n 3 /w/out/npm-ci.log
echo "  current-branch.json: $(cat current-branch.json 2>/dev/null)"
echo "  release-notes.json: $(wc -c < release-notes.json 2>/dev/null) bytes"
sed -n 's/^agp *= *"\([^"]*\)".*/\1/p' node_modules/@react-native/gradle-plugin/gradle/libs.versions.toml > /w/out/agp.txt 2>/dev/null
# fastlane's version_name_and_update_code!: versionCode <- BUILD_NUMBER.
sed -i -E "s/versionCode[[:space:]]+[0-9]+/versionCode ${VCODE}/" android/app/build.gradle
echo "=== Working tree changes before Gradle (expected: versionCode only)"; git diff --stat
echo "=== gradlew assembleRelease === $(date)"
cd android
./gradlew assembleRelease --no-daemon --stacktrace --console=plain -I /w/ctx/no-upload.gradle \
  ${DEV_IP:+-PreactNativeDevServerIp=$DEV_IP} > /w/out/gradle-build.log 2>&1
rc=$?
grep -E '^> Task :app:(createBundle|externalNativeBuild|package|processBugsnag)|BUILD (SUCCESSFUL|FAILED)|What went wrong' /w/out/gradle-build.log | head -n 12
[[ $rc -eq 0 ]] || { tail -n 40 /w/out/gradle-build.log; exit 14; }
apk=app/build/outputs/apk/release/app-release-unsigned.apk; [[ -f "$apk" ]] || apk=app/build/outputs/apk/release/app-release.apk
[[ -f "$apk" ]] || { ls app/build/outputs/apk/release; exit 15; }
cp "$apk" /w/out/built.apk || exit 15
echo "=== Built $(basename "$apk"), sha256 $(sha256sum /w/out/built.apk | cut -d' ' -f1) === $(date)"
EOF

# FTBFS only for a failure the source itself caused; everything else is no verdict (#1036, B5).
results() {
  local d="$2"
  d+=$'\n\n'"Revision: ${COMMIT:-unknown} (${REV_SOURCE})"$'\n'"${TAG_INFO:-Tag: not read}"
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "${VNAME:-$VERSION}" "${VCODE:-unknown}" "$1" "${APP_HASH:-unknown}" "${COMMIT:-unknown}" "$d"
  echo ""
  echo "Hash legend: appHash = SHA-256 of the official APK as supplied or downloaded (publish this one)."
  [[ ! -f "${W}/out/built.apk" ]] || echo "  built (unsigned, evidence only): $(ws_sha256 "${W}/out/built.apk")"
  [[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
ftbfs() {
  ws_error "$1"
  results ftbfs "(no build to compare: $1)"
  ws_write_yaml ftbfs "${APP_ID} ${VNAME} (versionCode ${VCODE}) at commit ${COMMIT:-unknown} (${REV_SOURCE}): $1 Official APK SHA-256 ${APP_HASH}." "${HASHES[@]}"
  exit 1
}
# npm failure: network/registry -> no verdict; a lockfile that does not match package.json -> source.
npm_kind() {
  local hit
  hit="$(grep -m1 -E 'ETIMEDOUT|ECONNRESET|ECONNREFUSED|EAI_AGAIN|ENOTFOUND|ENETUNREACH|EHOSTUNREACH|socket hang up|code E(5[0-9][0-9]|429|408)|(500|502|503|504) (Internal|Bad Gateway|Service|Gateway)|network (request|error)|fetch failed|ENOSPC|ENOMEM' "$1" 2>/dev/null || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"
  elif grep -qE 'code (EUSAGE|ERESOLVE|ELOCKVERIFY)|can only install packages when your package.json and package-lock.json' "$1" 2>/dev/null; then echo source
  else echo unknown; fi
}

ws_section "BUILD (clone, npm ci --omit=dev, gradlew assembleRelease; 30-90 min)"
rc=0
bxlog build "${W}/build.log" "${MEM_ARGS[@]}" --add-host upload.bugsnag.com:127.0.0.1 --add-host build.bugsnag.com:127.0.0.1 \
  -e "REPO_URL=${REPO_URL}" -e "CI_PATH=${CI_PATH}" -e "VNAME=${VNAME}" -e "VCODE=${VCODE}" \
  -e "REV=${REV_ARG:-$RUN_SHA}" -e "REV_USER=${REV_ARG}" -e "RUN_EVENT=${RUN_EVENT}" -e "RUN_BRANCH=${RUN_BRANCH}" \
  -e "GITHUB_HEAD_REF=${HEAD_REF}" -e "BUILD_TS=$([[ -n "$BUILD_TIME" ]] && echo "$VCODE" || echo "$RUN_TS")" -e "DEV_IP=${DEV_IP}" \
  -v "${W}:/w" -v "${W}/src:${CI_PATH}" -v "${W}/gradle-home:/home/runner/.gradle" -- bash /w/ctx/build.sh || rc=$?
COMMIT="$(cat "${W}/out/commit.txt" 2>/dev/null || true)"
TAG_INFO="$(cat "${W}/out/tag.txt" 2>/dev/null || true)"
case "$rc" in
  0) ;;
  10) nov "git clone of ${REPO_URL} failed (network?)." ;;
  11) [[ -z "$REV_ARG" ]] || inv "--git-revision ${REV_ARG} is not a commit in ${REPO_URL}."
      nov "No source revision could be pinned (${REV_SOURCE}): the APK cannot be matched to published source. Nothing was built." ;;
  12) nov "Checkout of the pinned revision failed." ;;
  13) kind="$(npm_kind "${W}/out/npm-ci.log")"
      [[ "$kind" == source ]] || nov "npm ci failed (${kind}); not a source error, no verdict. Log: ${W}/out/npm-ci.log"
      ftbfs "npm ci failed: package-lock.json does not match package.json." ;;
  14) kind="$(ws_gradle_failure_kind "${W}/out/gradle-build.log")"
      [[ "$kind" == source ]] || nov "Gradle failed (${kind}); not a source error, no verdict. Log: ${W}/out/gradle-build.log"
      ftbfs "gradlew assembleRelease failed with a compiler or resource error." ;;
  16) nov "Could not read Gradle's published gradle-wrapper.jar checksum (network?)." ;;
  17) nov "Release run ${RUN_NO}'s commit does not declare versionName ${VNAME}; nothing built." ;;
  15) nov "Gradle succeeded but no release APK was found under app/build/outputs/apk/release." ;;
  *) nov "Build container exited ${rc} (not run, killed or log not written); no verdict. Log: ${W}/build.log" ;;
esac
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the built commit."
ws_ok "Built from ${COMMIT}. ${TAG_INFO}"
WRAP="$(cat "${W}/out/wrapper.txt" 2>/dev/null || true)"
[[ -n "$WRAP" ]] || nov "No gradle-wrapper.jar check result."
BUILT_AGP="$(cat "${W}/out/agp.txt" 2>/dev/null || true)"
if [[ -n "$OFF_AGP" && -n "$BUILT_AGP" ]]; then
  [[ "$OFF_AGP" == "$BUILT_AGP" ]] && ws_ok "AGP ${BUILT_AGP} on both sides" || ws_warn "AGP: official ${OFF_AGP}, revision declares ${BUILT_AGP}"
fi

ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
bl_rc=0
if bx lock-get -v "${W}:/w" -- curl -fsSL --max-time 60 -o /w/ctx/ws-buildlock.sh \
     "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   && [[ "$(ws_sha256 "${W}/ctx/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then
  bx lock -v "${W}:/w" -- bash /w/ctx/ws-buildlock.sh --out /w/build-lock --gradle-home /w/gradle-home --src /w/src \
    --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" > "${W}/build-lock.log" 2>&1 || bl_rc=$?
  bl_n="$(grep -o '"ecosystem": *"gradle"' "${W}/build-lock/build-lock.json" 2>/dev/null | wc -l || true)"
  if [[ "$bl_rc" -eq 0 && "${bl_n:-0}" -gt 0 ]]; then BUILD_LOCK_FILE="${W}/build-lock/build-lock.json"
    ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (${bl_n} Gradle artifacts, sha256 $(ws_sha256 "$BUILD_LOCK_FILE"))"
    grep '^Lockfile after the build' "${W}/build-lock.log" || true
  else ws_warn "No usable build-lock.json (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

ws_section "COMPARE (every entry; a difference is excluded only with printed evidence)"
cat > "${W}/ctx/compare.sh" <<'EOF'
set -uo pipefail
APKTOOL="java -jar /opt/apktool.jar" BT="${ANDROID_HOME}/build-tools/36.0.0"
AAPT2="$BT/aapt2" o=/w/official/app.apk b=/w/out/built.apk C=/w/cmp
# SourceStamp: Play injects it after the build. Earned, never excluded by name.
stamp_ok() {
  local n sz
  n=$(unzip -l "$o" 2>/dev/null | awk '{print $NF}' | grep -cx 'stamp-cert-sha256')
  [[ "$n" -eq 1 ]] || { echo "      stamp: ${n} root entries, expected 1"; return 1; }
  [[ ! -e /tmp/b/stamp-cert-sha256 ]] || { echo "      stamp: present in BUILT too"; return 1; }
  sz=$(stat -c%s /tmp/o/stamp-cert-sha256 2>/dev/null || echo -1)
  [[ "$sz" -eq 32 ]] || { echo "      stamp: ${sz} bytes, expected 32"; return 1; }
  "$BT/apksigner" verify --verbose --print-certs "$o" 2>/dev/null | grep -q 'Verified for SourceStamp: true' \
    || { echo "      stamp: apksigner SourceStamp not verified"; return 1; }
  echo "      stamp: 1 root entry, official only, 32 bytes, apksigner SourceStamp OK"
}
# AndroidManifest: accepted only if the Bugsnag BUILD_UUID is the same on both sides and the sole
# remaining delta is Play's distribution meta-data, official only. A differing BUILD_UUID (random per
# build unless the manifest sets one, https://github.com/BlueWallet/BlueWallet/issues/9160) is NOT
# accepted: both values are printed, the rest is still checked with it equated, and it counts.
U='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
uuid_of() { grep -A1 'android:name([^)]*)="com.bugsnag.android.BUILD_UUID"' "$1" | sed -n 's/.*android:value([^)]*)="\([^"]*\)".*/\1/p' | head -n1; }
manifest_ok() {
  local d left bad n m uo ub
  "$AAPT2" dump xmltree --file AndroidManifest.xml "$o" > /tmp/mo.txt 2>/dev/null || return 1
  "$AAPT2" dump xmltree --file AndroidManifest.xml "$b" > /tmp/mb.txt 2>/dev/null || return 1
  diff /tmp/mo.txt /tmp/mb.txt > $C/diff_manifest_raw.txt
  uo="$(uuid_of /tmp/mo.txt)"; ub="$(uuid_of /tmp/mb.txt)"; UUID_DIFF=0
  if [[ -n "$uo" || -n "$ub" ]]; then
    echo "      manifest: com.bugsnag.android.BUILD_UUID official=${uo:-<none>} built=${ub:-<none>}"
    if [[ "$uo" != "$ub" ]]; then
      [[ "$uo" =~ ^${U}$ && "$ub" =~ ^${U}$ ]] || { echo "      manifest: BUILD_UUID missing or malformed on one side"; return 1; }
      UUID_DIFF=1; sed -i "s/\"${ub}\"/\"${uo}\"/g" /tmp/mb.txt
    fi
  fi
  d="$(diff /tmp/mo.txt /tmp/mb.txt)"; printf '%s\n' "$d" > $C/diff_manifest_uuid_equated.txt
  printf '%s\n' "$d" | grep -q '^>' && { echo "      manifest: BUILT-only lines:"; printf '%s\n' "$d" | grep '^>' | head -n3 | sed 's/^/        /'; return 1; }
  left="$(printf '%s\n' "$d" | grep '^<' | sed 's/^< *//')"
  bad="$(printf '%s\n' "$left" | grep -vE '^E: meta-data|^A: [^ ]*android:name\(0x[0-9a-f]+\)="com\.android\.(stamp\.source|stamp\.type|vending\.derived\.apk\.id)"|^A: [^ ]*android:value\(0x[0-9a-f]+\)="(https://play\.google\.com/store|STAMP_TYPE_DISTRIBUTION_APK)"|^A: [^ ]*android:value\(0x[0-9a-f]+\)=[0-9]+$')"
  [[ -z "$(printf '%s' "$bad" | tr -d '[:space:]')" ]] || { echo "      manifest: unexpected official-only line(s):"; printf '%s\n' "$bad" | head -n3 | sed 's/^/        /'; return 1; }
  n=$(printf '%s\n' "$left" | grep -c '^E: meta-data'); m=$(printf '%s\n' "$left" | grep -c 'android:name(0x[0-9a-f]*)="com\.android\.')
  # GitHub release APK (BlueWallet's key, no SourceStamp): no Play meta-data expected, so nothing may be left.
  if [[ "$n" -eq 0 && -z "$(printf '%s' "$left" | tr -d '[:space:]')" ]]; then
    "$BT/apksigner" verify --verbose "$o" 2>/dev/null | grep -q 'Verified for SourceStamp: true' \
      && { echo "      manifest: SourceStamp present but no Play meta-data block"; return 1; }
    echo "      manifest: identical once BUILD_UUID is equated (not Play-distributed, no Play meta-data expected)"
  else
    [[ "$n" -ge 1 && "$n" -eq "$m" ]] || { echo "      manifest: $n block(s) vs $m Play name(s)"; return 1; }
    echo "      manifest: ${n} official-only Play meta-data block(s), none built-only:"
    printf '%s\n' "$left" | grep -vE '^E: meta-data' | sed 's/^A: [^ ]*android:/        /'
  fi
  [[ "$UUID_DIFF" -eq 0 ]] && return 0
  echo "      manifest: BUILD_UUID differs (random per build): NOT accepted, upstream can fix it:"
  echo "        https://github.com/BlueWallet/BlueWallet/issues/9160"
  return 1
}
# resources.arsc: accepted only when the apktool-decoded res/ trees are identical.
arsc_ok() {
  local rd
  $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/do "$o" >/dev/null 2>&1 || { echo "      arsc: decode failed (official)"; return 1; }
  $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/db "$b" >/dev/null 2>&1 || { echo "      arsc: decode failed (built)"; return 1; }
  [[ -d /tmp/do/res && -d /tmp/db/res ]] || { echo "      arsc: no res/ after decode"; return 1; }
  rd="$(diff -r /tmp/do/res /tmp/db/res 2>/tmp/rderr)"
  [[ $? -le 1 && ! -s /tmp/rderr ]] || { echo "      arsc: diff of decoded res/ failed"; return 1; }
  printf '%s\n' "$rd" > $C/diff_resources_decoded.txt
  [[ -z "$(printf '%s' "$rd" | tr -d '[:space:]')" ]] && { echo "      arsc: decoded res/ identical (binary packing only)"; return 0; }
  echo "      arsc: decoded res/ differs:"; printf '%s\n' "$rd" | head -n3 | sed 's/^/        /'; return 1
}
echo "  official: sha256 $(sha256sum "$o" | cut -d' ' -f1)"
echo "  built:    sha256 $(sha256sum "$b" | cut -d' ' -f1)"
rm -rf /tmp/o /tmp/b; mkdir -p /tmp/o /tmp/b
# unzip exit 1 is a warning only; anything above is no verdict. Readable, so diff can never skip a file.
unzip -q -o "$o" -d /tmp/o; [[ $? -le 1 ]] || exit 3
unzip -q -o "$b" -d /tmp/b; [[ $? -le 1 ]] || exit 3
chmod -R u+rwX /tmp/o /tmp/b || exit 3
echo "  entries: $(find /tmp/o -type f | wc -l) official, $(find /tmp/b -type f | wc -l) built"
nso=0 nsm=0 nbad=""
while IFS= read -r so; do rel="${so#/tmp/o/}"; nso=$((nso + 1))
  if [[ -f "/tmp/b/${rel}" ]] && cmp -s "$so" "/tmp/b/${rel}"; then nsm=$((nsm + 1)); else nbad+="${rel}"$'\n'; fi
done < <(find /tmp/o -name '*.so' -type f | sort)
echo "  native libs: ${nsm}/${nso} byte-identical"
[[ -z "$nbad" ]] || printf '%s' "$nbad" | head -n5 | sed 's/^/    differs or missing: /'
echo "  JS bundle:   $(cmp -s /tmp/o/assets/index.android.bundle /tmp/b/assets/index.android.bundle && echo identical || echo DIFFERS) (assets/index.android.bundle)"
dx="$(cd /tmp/o && ls classes*.dex 2>/dev/null | while read -r f; do cmp -s "$f" "/tmp/b/$f" || printf '%s ' "$f"; done)"
echo "  dex:         ${dx:-all identical}"
raw="$(diff -rq /tmp/o /tmp/b 2>/tmp/differr)"; r=$?
[[ $r -le 1 && ! -s /tmp/differr ]] || { echo "  diff failed (exit $r): $(head -c 300 /tmp/differr)"; exit 3; }
printf '%s\n' "$raw" | grep -v '^$' > $C/diff-unzipped.txt
n=$(grep -c . $C/diff-unzipped.txt)
# Signing: excluded only when official-only, at the root META-INF/ and named *.SF/*.RSA/*.DSA/*.EC or
# MANIFEST.MF. A signing-named entry that is built-only, nested or on both sides counts.
SIGN_OK='^Only in /tmp/o/META-INF: ([^ /]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$'
# The other classes: exactly these root entries, nothing deeper.
P_STAMP='^Only in /tmp/o: stamp-cert-sha256$'
P_MANI='^Files /tmp/o/AndroidManifest\.xml and /tmp/b/AndroidManifest\.xml differ$'
P_ARSC='^Files /tmp/o/resources\.arsc and /tmp/b/resources\.arsc differ$'
D=$C/diff-unzipped.txt
c_sign=$(grep -cE "$SIGN_OK" $D) c_stamp=$(grep -cE "$P_STAMP" $D) c_mani=$(grep -cE "$P_MANI" $D) c_arsc=$(grep -cE "$P_ARSC" $D)
c_sbad=$(grep -E '\.(SF|RSA|DSA|EC)( |$)|MANIFEST\.MF( |$)' $D | grep -vcE "$SIGN_OK")
a_sign=0 a_stamp=0 a_mani=0 a_arsc=0
echo "  accepted-class evidence"
if [[ "$c_sign" -gt 0 ]]; then a_sign=$c_sign
  echo "      signing: ${c_sign} official-only root META-INF entries excluded: $(grep -E "$SIGN_OK" $C/diff-unzipped.txt | sed 's/^[^:]*: //' | sort | paste -sd' ' -)"; fi
[[ "$c_sbad" -eq 0 ]] || echo "      signing: ${c_sbad} signing-named entries built-only, nested or on both sides: counted"
if [[ "$c_stamp" -gt 0 ]]; then if stamp_ok; then a_stamp=$c_stamp; else echo "      stamp: not earned, counted"; fi; fi
if [[ "$c_mani" -gt 0 ]]; then if manifest_ok; then a_mani=$c_mani; else echo "      manifest: not earned, counted (diff_manifest_raw.txt)"; fi; fi
if [[ "$c_arsc" -gt 0 ]]; then if arsc_ok; then a_arsc=$c_arsc; else echo "      arsc: not earned, counted"; fi; fi
grep -q 'baseline\.prof' $C/diff-unzipped.txt && echo "      baseline.prof: never accepted (embeds dex checksums), counted"
acc=$((a_sign + a_stamp + a_mani + a_arsc)); un=$((n - acc))
[[ "$un" -ge 0 ]] || { echo "  accepted ${acc} > raw ${n}: bookkeeping error"; exit 3; }
# Counted entries, for the results block: every raw line not in an accepted class.
re="$SIGN_OK"; [[ "$a_stamp" -eq 0 ]] || re+="|$P_STAMP"; [[ "$a_mani" -eq 0 ]] || re+="|$P_MANI"; [[ "$a_arsc" -eq 0 ]] || re+="|$P_ARSC"
grep -vE "$re" $D > $C/counted.txt
echo "TOTALS ${n} ${a_sign} ${a_stamp} ${a_mani} ${a_arsc} ${un}" > $C/summary.txt
echo "=== comparison: raw ${n}, accepted ${acc}, unaccounted ${un} ==="
EOF
rc=0; bxlog compare "${W}/cmp/comparison.log" -v "${W}:/w" -- bash /w/ctx/compare.sh || rc=$?
tot="$(grep '^TOTALS' "${W}/cmp/summary.txt" 2>/dev/null || true)"
[[ "$rc" -eq 0 && -n "$tot" ]] || nov "Comparison failed (exit ${rc}) or wrote no totals; see ${W}/cmp/comparison.log."
read -r _ RAW T_SIGN T_STAMP T_MANI T_ARSC T_UN <<< "$tot"
for x in "$RAW" "$T_SIGN" "$T_STAMP" "$T_MANI" "$T_ARSC" "$T_UN"; do [[ "$x" =~ ^[0-9]+$ ]] || nov "Malformed comparison totals: ${tot}"; done
[[ "$T_UN" -eq "$(grep -c . "${W}/cmp/counted.txt" 2>/dev/null || true)" ]] || nov "Counted entries (${W}/cmp/counted.txt) disagree with the totals: ${tot}"
BUILT_UUID="$(grep -o 'BUILD_UUID official=[^ ]* built=[^ ]*' "${W}/cmp/comparison.log" | head -n1 | sed 's/.*built=//' || true)"
grep -q 'AndroidManifest\.xml' "${W}/cmp/diff-unzipped.txt" || BUILT_UUID="$OFF_UUID"   # identical manifests

ws_section "RESULT"
if [[ "$WRAP" == *MISMATCH* ]]; then verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (the committed gradle-wrapper.jar fails Gradle's published checksum)"
elif [[ "$T_UN" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE (every difference earned a class with printed evidence)"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${T_UN} unaccounted)"; fi
d="Raw differences: ${RAW}; accepted ${T_SIGN} signing + ${T_STAMP} SourceStamp + ${T_MANI} manifest + ${T_ARSC} resources; unaccounted ${T_UN}"
[[ "$T_UN" -eq 0 ]] || d+=$'\n'"Unaccounted (first 5; full list: ${W}/cmp/counted.txt):"$'\n'"$(head -n5 "${W}/cmp/counted.txt" | sed 's|/tmp/[ob]/||g; s/^/  /')"
d+=$'\n'"${WRAP}"
[[ -z "$OFF_UUID$BUILT_UUID" ]] || d+=$'\n'"Bugsnag BUILD_UUID: official ${OFF_UUID:-none}, built ${BUILT_UUID:-none}"
results "$verdict" "$d"
uuid_note=""
[[ -z "$OFF_UUID" || -z "$BUILT_UUID" || "$OFF_UUID" == "$BUILT_UUID" ]] || uuid_note=" Bugsnag BUILD_UUID official ${OFF_UUID} vs built ${BUILT_UUID}: random per build by the Bugsnag gradle plugin, counted as unaccounted since v0.1.7 because upstream can fix it (https://github.com/BlueWallet/BlueWallet/issues/9160)."
ws_write_yaml "$verdict" "${APP_ID} ${VNAME} (versionCode ${VCODE}${BUILD_TIME:+ = build time $BUILD_TIME}${RUN_NO:+ = Release run $RUN_NO attempt $RUN_ATT}), official APK SHA-256 ${APP_HASH}, signer ${SIGNER}.
Built from ${REPO_URL} commit ${COMMIT} (${REV_SOURCE}). ${TAG_INFO}
Raw differences ${RAW}: signing ${T_SIGN}, SourceStamp ${T_STAMP}, manifest ${T_MANI}, resources ${T_ARSC} accepted with evidence; unaccounted ${T_UN}.${uuid_note}
Committed binaries: only android/gradle/wrapper/gradle-wrapper.jar, a build tool: ${WRAP}." "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
