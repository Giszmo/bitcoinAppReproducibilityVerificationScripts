#!/usr/bin/env bash
# mycelium-v0.5.0_build.sh - Mycelium Bitcoin Wallet (com.mycelium.wallet) Android reproducible build verification
# Version:          v0.5.0
# Organization:     WalletScrutiny.com
# Last modified by: Carol (Buzz), Claude Code for Danny
# Last modified on: 2026-12-22
# App ID:           com.mycelium.wallet
# Project:          https://github.com/mycelium-com/wallet-android
# Disclaimer: build verification only, not a security audit; provided as-is, without warranty.
#   Review before running; use lawfully, at your own risk.
# Steps: 1 read the official fat APK (--binary file, or a folder holding that one file; without --binary,
#   download mycelium.com's current APK): app ID, version, signer, ABIs, before any build. 2 build
#   upstream's builder image (ubuntu 22.04 by digest, Ubuntu snapshot with retries, checksummed SDK tools).
#   3 clone tag v<versionName>, check committed binaries (C11), Gradle :mbw:assembleProdnetRelease with a
#   fresh Gradle cache in the workspace (disorderfs under rootless podman). 3b rebuild the committed
#   libs/netcipher-2.2.1.jar from NetCipher's source and compare its sha256 (C11). 4 ws-buildlock writes
#   build-lock/build-lock.json (#1000), checked, verdict unaffected. 5 unzip and diff both APKs; decode
#   resources.arsc with apktool if it differs. 6 results block + COMPARISON_RESULTS.yaml.
#   Library ws-rb-core (#1023). A failure that says nothing about the source gives no verdict (#1036).
# Changelog: script-notes/android/com.mycelium.wallet/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict (no YAML); 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.5.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_NAME="$(basename -- "$SCRIPT_PATH")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "${SCRIPT_NAME} ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

# No -e and no ERR trap: diff, cmp and grep -c return 1 on legitimate results; each failure is handled where it happens.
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

APP_ID="com.mycelium.wallet"
REPO_URL="https://github.com/mycelium-com/wallet-android"
# mycelium.com's download button (wallet.mycelium.com): the current release only, no versioned URLs.
OFFICIAL_URL="https://mycelium-wallet.s3.amazonaws.com/apks/mbw-prodnet-release.apk"
MYCELIUM_SIGNER="b8e59d4a60b65290efb2716319e50b94e298d7a72c76c2119eb7d8d3afac302e"
# WS tools image (apktool, apksigner): APK checks before any build, resources.arsc decode.
WS_CONTAINER="docker.io/walletscrutiny/android:5@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# ubuntu:22.04 index digest (2026-10-14), as upstream's Dockerfile FROM line.
BASE_IMAGE="docker.io/library/ubuntu:22.04@sha256:5ec03bb3441e8b0bf3b4f9cd4629a1ae763010dc3035bb8da3ae6cf026486401"
APT_SNAPSHOT="20261015T000000Z"
# commandlinetools-linux-11076708_latest.zip; sha1 d313adb7... matches Google's repository2-3.xml.
SDK_TOOLS_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
# Downloads run curl in a pinned container (A1).
CURL_IMG="docker.io/curlimages/curl@sha256:935d9100e9ba842cdb060de42472c7ca90cfe9a7c96e4dacb55e79e560b3ff40"
# ws-buildlock 0.4.0 (#1000).
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"
# C11: libs/netcipher-2.2.1.jar, rebuilt from NetCipher's libnetcipher/src (see that section).
NC_JAR="libs/netcipher-2.2.1.jar" NC_REPO="https://gitlab.com/guardianproject/NetCipher.git"
NC_COMMIT="04932be61fd9bb8f9abd916f5e114f9c24af19ac" NC_TREE="0504217b03a04ac1670b556695231f727f648bbc"
NC_CORE_SHA="384f05dddec745390c0a0cc44c18292494759fdf1e07a28071a7095bb544c3f5"   # androidx core 1.10.0 .aar
NC_ANNO_SHA="60b10b5ef5769b79570172e015b8159405c92f034ba88b9391a977589c9deb4e"   # androidx annotation-jvm 1.6.0
PY_IMG="docker.io/library/python:3.13-slim@sha256:608ead88b4be5e5f73e861b3fc7cc07076c9565a907051140a252e4d7be36534"
# Gradle's wrapper checksum page holds this one (Gradle 6.5.1): proof it is the real list.
GRADLE_KNOWN_WRAPPER="70239e6ca1f0d5e3b2808ef6d82390cf9ad58d3a3a0d271677a51d1b89475857"

nov() { ws_no_verdict "$1"; }   # says nothing about the source (network, runtime, tools, script): exit 1, no YAML
inv() { ws_invalid "$1"; }      # wrong input: exit 2, no YAML

ws_refuse_root
trap ws_on_exit EXIT
trap 'exit 130' INT TERM

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|folder>] [--version <ver>] [--arch <abi>] [--type <t>] [--keep-container]

  --binary <path>   Official Mycelium APK (one fat APK, any file name), or a folder holding only that file.
                    Omitted: download mycelium.com's current APK (${OFFICIAL_URL}).
  --apk <path>      Alias for --binary
  --version <ver>   Expected version, e.g. 3.23.0.5 (tag v3.23.0.5); must match the APK
  --arch <abi>      Checked against the APK's ABIs (exit 2 on a mismatch); other values are logged only
  --type <t>        Accepted and logged (one fat APK per release)
  --keep-container  Keep this run's containers, images and big folders (same as WS_KEEP=1)
  -h, --help        Show this help

Needs podman or docker (and curl for the library). MEM_LIMIT=<n>g caps the build container.
Exit codes: 0 reproducible; 1 not reproducible, ftbfs, or no verdict (no YAML); 2 invalid input (no YAML).
EOF
}

version=""; binary=""; arch=""; build_type=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)        ws_require_value "$1" "${2:-}"; version="${2#v}"; shift 2 ;;
    --binary|--apk)   ws_require_value "$1" "${2:-}"; binary="$2";     shift 2 ;;
    --arch)           ws_require_value "$1" "${2:-}"; arch="$2";       shift 2 ;;
    --type)           ws_require_value "$1" "${2:-}"; build_type="$2"; shift 2 ;;
    --keep-container) WS_KEEP=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *)                ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -z "$version" || "$version" =~ ^[0-9]+(\.[0-9]+)+$ ]] || inv "Invalid --version '$version' (expected digits and dots, e.g. 3.23.0.5)"
if [[ -n "$binary" ]]; then
  [[ -f "$binary" || -d "$binary" ]] || inv "--binary not found (neither a file nor a folder): $binary"
  binary="$(realpath -- "$binary")"
fi
want_abi=""
case "$arch" in
  "") ;;
  arm64-v8a|arm64_v8a|arm64|aarch64) want_abi=arm64-v8a ;;
  armeabi-v7a|armeabi_v7a|armv7|arm) want_abi=armeabi-v7a ;;
  x86_64|x86-64|amd64) want_abi=x86_64 ;;
  x86|i686) want_abi=x86 ;;
  *) ws_info "--arch ${arch}: not an ABI name, logged only (one fat APK)" ;;
esac
[[ -z "$build_type" ]] || ws_info "--type ${build_type} logged only (one fat APK per release)"

ws_results_init
ws_engine
ws_workspace mycelium "${version:-apk}"
W="$WS_WORKDIR"
mkdir -p "$W"/{official,ctx,build,cmp,gradle-home,build-lock} || nov "Could not create the workspace folders"
IMG="localhost/ws-mycelium:${WS_RUN_ID}"
MEM_ARGS=(); [[ -z "${MEM_LIMIT:-}" ]] || MEM_ARGS=(--memory="$MEM_LIMIT")
SEC=(); [[ "$WS_ENGINE" != podman ]] || SEC=(--security-opt label=disable)   # SELinux hosts: workspace mounts
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)   # ws_ctr as a command, for child shells
GC=(-e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*')
BG_PID=""; BLF=""; HASHES=()

# Long container runs go to the background, so a stop (INT/TERM) is handled at once, not after the run.
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bg_wait bash -c 'l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" || rc=$?
  return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container of this run (removed at exit), through logged
  local n="mycelium-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" "${SEC[@]}" "$@"
}
pull() {  # pull IMAGE: 3 tries; registries fail at times (#1024)
  local i
  for i in 1 2 3; do
    ws_ctr image inspect "$1" >/dev/null 2>&1 && return 0
    ws_ctr pull -q "$1" >/dev/null && return 0
    [[ $i == 3 ]] || { ws_warn "Pull of $1 failed (try $i of 3); retrying in $((i * 30)) s"; sleep $((i * 30)); }
  done
  nov "Could not pull $1 (registry or network)"
}
ws_dl() {  # ws_dl URL OUT: curl in a pinned container, 0 when downloaded
  ws_ctr run --rm --entrypoint curl "$CURL_IMG" -fsSL --retry 5 --retry-all-errors --max-time 1800 "$1" < /dev/null > "$2"
}
# At exit (WS_KEEP=1 keeps them): the source tree and the Gradle cache, the big folders. The rest stays.
BIG=(src gradle-home)
big_rm() { local d; for d in "${BIG[@]}"; do chmod -R u+w -- "${W:?}/$d" 2>/dev/null; rm -rf -- "${W:?}/$d" 2>/dev/null || return 1; done; }
ws_cleanup_hook() {
  local x
  [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  big_rm || { ws_hand_back; big_rm; } || ws_warn "Could not remove ${BIG[*]} under ${W}."
}

cat <<EOF

== MYCELIUM WALLET - REPRODUCIBLE BUILD VERIFICATION ==
 Script:    ${SCRIPT_NAME} ${SCRIPT_VERSION}
 App ID:    ${APP_ID}
 Repo:      ${REPO_URL}
 Binary:    ${binary:-<download ${OFFICIAL_URL}>}
 Runtime:   ${WS_ENGINE} ($(ws_ctr --version 2>&1 | head -1))
 Workspace: ${W}
EOF

ws_section "OFFICIAL APK (checked before any build)"
OFF="$W/official/official.apk"
if [[ -z "$binary" ]]; then
  pull "$CURL_IMG"
  ws_dl "$OFFICIAL_URL" "$OFF.part" || nov "Download failed: ${OFFICIAL_URL}"
  mv -f "$OFF.part" "$OFF"
  LBL="downloaded from ${OFFICIAL_URL}"
elif [[ -d "$binary" ]]; then
  # ABS passes a folder when an asset has several files; Mycelium releases one fat APK.
  mapfile -t files < <(find "$binary" -maxdepth 1 -type f | sort)
  [[ ${#files[@]} -eq 1 ]] || inv "--binary folder holds ${#files[@]} files; Mycelium ships one fat APK, so pass that file alone. Split sets are not supported."
  cp -- "${files[0]}" "$OFF" || nov "Could not copy ${files[0]}"; LBL="${files[0]##*/} from ${binary}"
else
  cp -- "$binary" "$OFF" || nov "Could not copy ${binary}"; LBL="${binary##*/}"
fi
pull "$WS_CONTAINER"
rc=0
meta="$(ws_ctr run --rm "${SEC[@]}" -e HOME=/tmp -v "$OFF:/official.apk:ro" "$WS_CONTAINER" sh -c '
  apktool d -f -s --frame-path /tmp/fw -o /tmp/d /official.apk >/dev/null 2>&1 || exit 3
  echo "package=$(grep -o "package=\"[^\"]*\"" /tmp/d/AndroidManifest.xml | head -1 | cut -d\" -f2)"
  echo "split=$(grep -o " split=\"[^\"]*\"" /tmp/d/AndroidManifest.xml | head -1 | cut -d\" -f2)"
  echo "versionName=$(sed -n "s/^ *versionName: *'\''\{0,1\}\([^'\'']*\)'\''\{0,1\} *$/\1/p" /tmp/d/apktool.yml)"
  echo "versionCode=$(sed -n "s/^ *versionCode: *'\''\{0,1\}\([0-9]*\)'\''\{0,1\} *$/\1/p" /tmp/d/apktool.yml)"
  echo "abis=$(ls /tmp/d/lib 2>/dev/null | paste -sd, -)"
  echo "signer=$(apksigner verify --print-certs /official.apk 2>/dev/null | sed -n "s/^Signer #1 certificate SHA-256 digest: //p")"
')" || rc=$?
[[ $rc -ne 3 ]] || inv "apktool cannot read ${LBL}: not an APK (or corrupt)."
[[ $rc -eq 0 ]] || nov "Could not run the APK check container (exit ${rc})."
meta() { sed -n "s/^$1=//p" <<< "$meta" | head -1; }
PKG="$(meta package)" SPLIT="$(meta split)" VNAME="$(meta versionName)" VCODE="$(meta versionCode)"
ABIS="$(meta abis)" SIGNER="$(meta signer)" APP_HASH="$(ws_sha256 "$OFF")"
[[ "$PKG" == "$APP_ID" ]] || inv "APK package '${PKG}' is not ${APP_ID}; wrong APK."
[[ -z "$SPLIT" ]] || inv "The APK is the config split '${SPLIT}'; Mycelium ships one fat APK."
[[ -n "$SIGNER" ]] || inv "${LBL}: no valid APK signature."
[[ "$VNAME" =~ ^[0-9]+(\.[0-9]+)+$ ]] || inv "APK versionName '${VNAME}' is not a release version."
[[ "$VCODE" =~ ^[0-9]+$ ]] || inv "Could not read versionCode from the APK."
if [[ -n "$version" && "$version" != "$VNAME" ]]; then
  [[ -n "$binary" ]] || nov "mycelium.com serves ${VNAME}, not ${version}; it has no older APKs. Pass that version's APK with --binary."
  inv "--version ${version} does not match the APK's versionName ${VNAME}."
fi
if [[ -n "$want_abi" && -z "$ABIS" ]]; then ws_warn "--arch ${want_abi}: could not read the APK's ABIs; not checked"
elif [[ -n "$want_abi" && ",${ABIS}," != *",${want_abi},"* ]]; then inv "--arch ${want_abi}, but the APK holds '${ABIS}'"; fi
[[ -z "$binary" && -n "$version" ]] && HASHES=("$APP_HASH")   # YAML hashes: --version runs only
[[ "$SIGNER" == "$MYCELIUM_SIGNER" ]] || ws_warn "Signer ${SIGNER} is not Mycelium's ${MYCELIUM_SIGNER}"
TAG="v${VNAME}"
ws_ok "APK: ${PKG} ${VNAME} (${VCODE}), ABIs ${ABIS:-none}, signer ${SIGNER}, sha256 ${APP_HASH}; tag ${TAG}"

ws_section "BUILDER IMAGE (upstream's Dockerfile steps, pinned inputs)"
# apt-get update + install, retried: Ubuntu's snapshot server answers 500/503 at times (#1024, VSRA 53ee9b2a).
cat > "$W/ctx/apt-retry" <<'APT_END'
#!/bin/bash
for i in 1 2 3 4 5; do
  apt-get -o Acquire::Retries=3 update 2>&1 | tee /tmp/apt-update.log
  if [[ ${PIPESTATUS[0]} == 0 ]] && ! grep -qE '^(W|E): (Failed to fetch|Some index files)' /tmp/apt-update.log \
     && apt-get -o Acquire::Retries=3 install -y "$@"; then rm -f /tmp/apt-update.log; exit 0; fi
  [[ $i == 5 ]] || { echo "apt failed (try $i of 5); retrying in $((i * 30)) s"; sleep $((i * 30)); }
done
echo "apt failed 5 times"; exit 1
APT_END
cat > "$W/ctx/Dockerfile" <<'DOCKERFILE'
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
ARG APT_SNAPSHOT
ARG SDK_TOOLS_SHA256
ENV DEBIAN_FRONTEND=noninteractive
COPY apt-retry /usr/local/bin/apt-retry
# ca-certificates first from the image's default archive (apt still checks the
# archive signature), then every source switches to the fixed Ubuntu snapshot.
RUN chmod 0755 /usr/local/bin/apt-retry && apt-retry --no-install-recommends ca-certificates \
    && sed -i -E "s#https?://(archive|security)\.ubuntu\.com/ubuntu/?#https://snapshot.ubuntu.com/ubuntu/${APT_SNAPSHOT}/#" /etc/apt/sources.list \
    && rm -rf /var/lib/apt/lists/*

RUN dpkg --add-architecture i386 && \
    apt-retry wget openjdk-21-jdk git unzip diffutils disorderfs && \
    rm -rf /var/lib/apt/lists/* && apt-get autoremove -y && apt-get clean

ENV JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
ARG ANDROID_SDK_VERSION=11076708
ARG ANDROID_BUILD_TOOLS_VERSION=34.0.0
ARG ANDROID_NDK_VERSION=21.1.6352462
ARG ANDROID_PLATFORM_VERSION=34
ARG CMAKE_VERSION=3.22.1
ENV ANDROID_HOME=/opt/android-sdk
ENV ANDROID_SDK_HOME=${ANDROID_HOME} ANDROID_SDK_ROOT=${ANDROID_HOME} ANDROID_SDK=${ANDROID_HOME}
ENV PATH="${PATH}:${JAVA_HOME}/bin:${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/tools/bin:${ANDROID_HOME}/build-tools/${ANDROID_BUILD_TOOLS_VERSION}:${ANDROID_HOME}/platform-tools:${ANDROID_HOME}/ndk/${ANDROID_NDK_VERSION}:${ANDROID_HOME}/emulator"

RUN mkdir -p $ANDROID_HOME && cd $ANDROID_HOME && \
    wget -q --tries=5 https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_SDK_VERSION}_latest.zip && \
    echo "${SDK_TOOLS_SHA256}  commandlinetools-linux-${ANDROID_SDK_VERSION}_latest.zip" | sha256sum -c - && \
    unzip -q *commandlinetools*linux*.zip -d cmdline-tools/ && \
    rm *commandlinetools*linux*.zip && \
    mv cmdline-tools/cmdline-tools/ cmdline-tools/latest/ && \
    yes | sdkmanager --licenses >/dev/null

RUN for i in 1 2 3; do sdkmanager "platform-tools" "platforms;android-${ANDROID_PLATFORM_VERSION}" \
      "build-tools;${ANDROID_BUILD_TOOLS_VERSION}" "ndk;${ANDROID_NDK_VERSION}" "cmake;${CMAKE_VERSION}" && exit 0; \
      echo "sdkmanager failed (try $i of 3)"; sleep $((i * 30)); done; exit 1
DOCKERFILE
pull "$BASE_IMAGE"
ws_track_image "$IMG"
logged "$W/image.log" "${CTR[@]}" build --tag "$IMG" --build-arg BASE_IMAGE="$BASE_IMAGE" --build-arg APT_SNAPSHOT="$APT_SNAPSHOT" \
  --build-arg SDK_TOOLS_SHA256="$SDK_TOOLS_SHA256" --file "$W/ctx/Dockerfile" "$W/ctx" \
  || nov "Builder image failed (Ubuntu snapshot, Google's SDK server or registry; the source was not built). Log: $W/image.log"
ws_ok "Builder image: ${IMG}"

# disorderfs needs CAP_SYS_ADMIN and /dev/fuse. Only under rootless podman is that
# capability confined to the user namespace; under docker it is real root power.
use_disorderfs=false
if [[ "$WS_ENGINE" == podman && -e /dev/fuse ]]; then use_disorderfs=true
else ws_warn "disorderfs off (needs rootless podman and /dev/fuse); building straight from the checkout."; fi

ws_section "SOURCE BUILD (tag ${TAG}, :mbw:assembleProdnetRelease, 10-30 min)"
cat > "$W/ctx/build.sh" <<'BUILD_END'
#!/bin/bash
set -uo pipefail
export GRADLE_USER_HOME=/w/gradle-home
[[ -z "$(ls -A "$GRADLE_USER_HOME")" ]] || { echo "FATAL: the Gradle cache is not empty"; exit 8; }
cd /w || exit 9
git ls-remote --exit-code --tags "$REPO_URL" "refs/tags/${TAG}" >/dev/null; r=$?
[[ $r -ne 2 ]] || { echo "FATAL: tag ${TAG} is not in ${REPO_URL}"; exit 11; }
[[ $r -eq 0 ]] || { echo "FATAL: git ls-remote failed (${r})"; exit 10; }
git clone --quiet --branch "$TAG" --depth 1 "$REPO_URL" src || { echo "FATAL: clone failed"; exit 10; }
cd src || exit 9
sed -i 's|git@github.com:|https://github.com/|g' .gitmodules 2>/dev/null
git submodule update --init --recursive || { echo "FATAL: submodule update failed"; exit 10; }
git rev-parse HEAD > /w/build/commit.txt
echo "$(git cat-file -t "refs/tags/${TAG}" 2>/dev/null || echo none)" > /w/build/tag-type.txt
vn="$(sed -nE "s/^ *versionName '([^']+)'.*/\1/p" mbw/build.gradle | head -1)"
vc="$(sed -nE 's/^ *versionCode ([0-9]+).*/\1/p' mbw/build.gradle | head -1)"
if [[ -z "$vn" || -z "$vc" ]]; then echo "WARNING: could not read versionName/versionCode from mbw/build.gradle at ${TAG}"
elif [[ "$vn|$vc" != "$WANT_VNAME|$WANT_VCODE" ]]; then echo "FATAL: ${TAG} declares ${vn} (${vc}), the APK ${WANT_VNAME} (${WANT_VCODE})"; exit 14; fi
# C11: every compiled file committed in the checkout, with its sha256.
git ls-files -z --recurse-submodules | grep -zE '\.(jar|aar|so|a|dll|dylib|exe|dex|apk|class)$' | xargs -0 -r sha256sum > /w/build/committed.txt
rm -f local.properties
root=/w/src
if [[ "$USE_DISORDERFS" == true ]]; then
  mkdir -p /project && disorderfs --sort-dirents=yes --reverse-dirents=no /w/src/ /project/ || { echo "FATAL: disorderfs failed"; exit 9; }
  root=/project
fi
cd "$root" || exit 9
echo "=== $(git log -1 --format='%H %ci %s') ==="
echo "=== gradle :mbw:assembleProdnetRelease (fat APK) === $(date)"
./gradlew -x lint -x test clean :mbw:assembleProdnetRelease 2>&1 | tee /w/build/gradle-build.log
s=("${PIPESTATUS[@]}")
[[ ${s[1]} == 0 ]] || { echo "FATAL: Gradle log not written"; exit 9; }
if [[ ${s[0]} -ne 0 ]]; then
  (( s[0] >= 128 )) && { echo "FATAL: gradle killed by signal $((s[0] - 128))"; exit 6; }
  echo "FATAL: gradle failed (exit ${s[0]})"; exit 3
fi
cp mbw/build/outputs/apk/prodnet/release/mbw-prodnet-release.apk /w/build/built.apk || { echo "FATAL: built APK not found"; exit 13; }
[[ "$USE_DISORDERFS" != true ]] || { cd /; fusermount -u /project 2>/dev/null || umount /project 2>/dev/null; }
echo "=== Build complete $(date) ==="
BUILD_END
RUN_ARGS=(-v "$W:/w" -v "$W/ctx/build.sh:/build.sh:ro" -e "REPO_URL=${REPO_URL}" -e "TAG=${TAG}"
  -e "WANT_VNAME=${VNAME}" -e "WANT_VCODE=${VCODE}" -e "USE_DISORDERFS=${use_disorderfs}" "${GC[@]}" "${MEM_ARGS[@]}")
[[ "$use_disorderfs" != true ]] || RUN_ARGS+=(--device /dev/fuse --cap-add SYS_ADMIN)
BUILD_RC=0
ctr build "$W/build/container.log" "${RUN_ARGS[@]}" "$IMG" bash /build.sh || BUILD_RC=$?
COMMIT="$(cat "$W/build/commit.txt" 2>/dev/null)"
case "$BUILD_RC" in
  0) ;;
  3) # #1036: ftbfs only on a compiler or resource diagnostic; anything else gives no verdict.
     kind="$(ws_gradle_failure_kind "$W/build/gradle-build.log")"
     [[ "$kind" == source ]] || nov "Gradle failed (${kind}), not on a source diagnostic. Log: $W/build/gradle-build.log"
     why="$(grep -m1 -E '^e: |error:|AAPT: error' "$W/build/gradle-build.log" | cut -c1-200)"
     ws_error "Source build failed: ${why}"
     echo
     ws_results_block "$APP_ID" "$SIGNER" "$VNAME" "$VCODE" ftbfs "$APP_HASH" "${COMMIT:-N/A}" "(no build to compare: Gradle failed on a source diagnostic)"
     ws_write_yaml ftbfs "Mycelium ${VNAME} (${VCODE}), tag ${TAG} = commit ${COMMIT:-?}: Gradle :mbw:assembleProdnetRelease failed on a source diagnostic: ${why}. Official APK (${LBL}) sha256 ${APP_HASH}." "${HASHES[@]}"
     exit 1 ;;
  11) nov "Tag ${TAG} is not in ${REPO_URL} (yet?). No verdict: requeue once Mycelium pushes it." ;;
  14) nov "Tag ${TAG} does not declare the APK's version; see $W/build/container.log." ;;
  10) nov "Clone or submodule update failed (network). Log: $W/build/container.log" ;;
  6)  nov "Gradle was killed (out of memory or stopped; raise MEM_LIMIT). Log: $W/build/gradle-build.log" ;;
  *)  nov "Build container failed outside Gradle (exit ${BUILD_RC}: workspace, tooling, runtime or stop). Log: $W/build/container.log" ;;
esac
[[ -f "$W/build/built.apk" && "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "The build exited 0 but left no APK or commit."
TAG_TYPE="$(cat "$W/build/tag-type.txt" 2>/dev/null)"
case "$TAG_TYPE" in
  tag)    TAG_INFO="${TAG}: annotated -> ${COMMIT:0:10} (= built commit); signature not checked (no Mycelium key pinned)" ;;
  commit) TAG_INFO="${TAG}: lightweight -> ${COMMIT:0:10} (= built commit), carries no signature" ;;
  *)      TAG_INFO="${TAG}: type not read" ;;
esac
ws_ok "Built ${TAG} = ${COMMIT}; ${TAG_INFO}"

ws_section "COMMITTED BINARIES (C11)"
WRAP_BAD="" GCS="$W/cmp/gradle-checksums.html"
cat "$W/build/committed.txt" 2>/dev/null
pull "$CURL_IMG"
ws_dl "https://gradle.org/release-checksums/" "$GCS" || nov "Could not download Gradle's wrapper checksums (network)."
grep -qF "$GRADLE_KNOWN_WRAPPER" "$GCS" || nov "gradle.org's checksum page is not the expected list (maintenance page or new format)."
while read -r h p; do
  if grep -qF "$h" "$GCS"; then ws_ok "${p}: in Gradle's published wrapper checksums"
  else ws_warn "${p} ${h}: NOT in Gradle's published wrapper checksums"; WRAP_BAD+="${p} "; fi
done < <(grep -E ' (.*/)?gradle-wrapper\.jar$' "$W/build/committed.txt")
# Other committed jars/aars under libs/ (the app's files(...) folder) have no rebuild here.
NOT_REBUILT="$(grep -E ' libs/[^/]*\.(jar|aar)$' "$W/build/committed.txt" | grep -v " ${NC_JAR}\$" | awk '{print $2" "$1}')"
[[ -z "$NOT_REBUILT" ]] || ws_warn "Committed under libs/, not rebuilt from source: ${NOT_REBUILT}"

# libs/netcipher-2.2.1.jar ships in the APK (mbw, mbwlib: implementation files(...)), committed 2025-02-10 (e075c410).
# NetCipher has no 2.2.1 release: the classes are libnetcipher/src at upstream 04932be (tree 0504217b, unchanged
# through 4b1e7d3) plus a patch Mycelium never published, reconstructed from the jar's bytecode: support -> androidx
# annotation imports, both registerReceiver calls -> ContextCompat.registerReceiver(..., RECEIVER_EXPORTED), and
# blank lines that only move line numbers. javac -g, Java 8 target, as Gradle's Jar task. The zip's entry order and
# timestamps are taken from the committed jar (build-machine metadata); every byte of content is rebuilt.
NC_WANT="$(awk -v p="$NC_JAR" '$2==p{print $1}' "$W/build/committed.txt")" NC_GOT="" NC_DIFF=0 NC_CLS=""
if [[ -n "$NC_WANT" ]]; then
  ws_section "C11: REBUILD ${NC_JAR} FROM NETCIPHER SOURCE"
  mkdir -p "$W/nc" || nov "Could not create $W/nc"
  M="https://dl.google.com/android/maven2/androidx"
  ws_dl "$M/core/core/1.10.0/core-1.10.0.aar" "$W/nc/core.aar" && [[ "$(ws_sha256 "$W/nc/core.aar")" == "$NC_CORE_SHA" ]] \
    || nov "androidx core 1.10.0 (NetCipher's classpath) missing or not sha256 ${NC_CORE_SHA}"
  ws_dl "$M/annotation/annotation-jvm/1.6.0/annotation-jvm-1.6.0.jar" "$W/nc/annotation.jar" && [[ "$(ws_sha256 "$W/nc/annotation.jar")" == "$NC_ANNO_SHA" ]] \
    || nov "androidx annotation 1.6.0 (NetCipher's classpath) missing or not sha256 ${NC_ANNO_SHA}"
  cat > "$W/ctx/nc.sh" <<'NC_END'
#!/bin/bash
set -uo pipefail
cd /w/nc || exit 9
git clone -q "$NC_REPO" src || exit 10
cd src && git -c advice.detachedHead=false checkout -q "$NC_COMMIT" || exit 11
[[ "$(git rev-parse HEAD:libnetcipher/src)" == "$NC_TREE" ]] || { echo "FATAL: libnetcipher/src is not tree $NC_TREE"; exit 11; }
echo "NetCipher $(git log -1 --format='%H %ci %s')"
cd libnetcipher/src/info/guardianproject/netcipher || exit 9
O=proxy/OrbotHelper.java
sed -i 's/^import android\.support\.annotation\./import androidx.annotation./' NetCipher.java client/StrongBuilderBase.java \
  $O proxy/NetCipherURLStreamHandlerFactory.java proxy/SignatureUtils.java
sed -i -e 's/context\.registerReceiver(orbotStatusReceiver,$/ContextCompat.registerReceiver(context, orbotStatusReceiver,/' \
  -e 's/new IntentFilter(OrbotHelper\.ACTION_STATUS));$/new IntentFilter(OrbotHelper.ACTION_STATUS), ContextCompat.RECEIVER_EXPORTED);/' \
  -e 's/context\.registerReceiver(orbotInstallReceiver, filter);$/ContextCompat.registerReceiver(context, orbotInstallReceiver, filter, ContextCompat.RECEIVER_EXPORTED);/' \
  -e 's/^import androidx\.annotation\.Nullable;$/&\n\nimport androidx.core.content.ContextCompat;/' $O
sed -i 's/^import androidx\.annotation\.[A-Za-z]*;$/&\n\n/' NetCipher.java client/StrongBuilderBase.java
sed -i 's/^import androidx\.annotation\.[A-Za-z]*;$/&\n/' proxy/NetCipherURLStreamHandlerFactory.java proxy/SignatureUtils.java
[[ "$(grep -c 'ContextCompat\.registerReceiver(context, orbot' $O)" == 2 && "$(grep -c 'RECEIVER_EXPORTED);$' $O)" == 2 ]] \
  && ! grep -rq 'android\.support\.\|context\.registerReceiver' . || { echo "FATAL: the patch did not apply as expected"; exit 12; }
git diff | tee /w/nc/patch.diff
cd /w/nc/src/libnetcipher/src || exit 9
A="$ANDROID_HOME/platforms/android-34/android.jar"
unzip -p /w/nc/core.aar classes.jar > /w/nc/core.jar || exit 9
javac -version
javac -g -source 8 -target 8 -nowarn -encoding UTF-8 -bootclasspath "$A" -cp "$A:/w/nc/core.jar:/w/nc/annotation.jar" \
  -d /w/nc/classes $(find . -name '*.java') || exit 13
mkdir -p /w/nc/committed && cd /w/nc/committed && unzip -qo "/w/src/$NC_JAR" || exit 9
n=0 s=0
while IFS= read -r f; do n=$((n + 1)); if cmp -s "$f" "/w/nc/classes/$f"; then s=$((s + 1)); else echo "class differs or missing: $f"; fi
done < <(find . -name '*.class' | sed 's|^\./||' | sort)
x="$(cd /w/nc/classes && find . -name '*.class' | sed 's|^\./||' | sort | comm -13 <(cd /w/nc/committed && find . -name '*.class' | sed 's|^\./||' | sort) -)"
[[ -z "$x" ]] || echo "built only: $x"
echo "$s of $n class files identical$([[ -z "$x" ]] || echo ", $(grep -c . <<< "$x") built only")" | tee /w/nc/classes.txt
NC_END
  cat > "$W/ctx/ncjar.py" <<'PY_END'
# Zip the rebuilt classes like Gradle's Jar task: committed jar's entry order and timestamps, Unix modes, deflate,
# UTF-8 name flag (0x800); MANIFEST.MF is Gradle's default. A class missing from the rebuild is left out.
import os, struct, sys, zipfile
src = zipfile.ZipFile(sys.argv[1]); out = zipfile.ZipFile(sys.argv[2], 'w')
C = '/w/nc/classes/'
for e in src.infolist():
    n = e.filename; d = n.endswith('/')
    if n == 'META-INF/MANIFEST.MF': data = b'Manifest-Version: 1.0\r\n\r\n'
    elif d: data = b''
    elif os.path.realpath(C + n).startswith(C) and os.path.isfile(C + n): data = open(C + n, 'rb').read()
    else: print('not rebuilt: ' + n); continue
    z = zipfile.ZipInfo(n, date_time=e.date_time); z.compress_type = zipfile.ZIP_DEFLATED
    z.create_system = 3; z.create_version = 20; z.extract_version = 20
    z.external_attr = ((0o40755 if d else 0o100644) << 16) | (0x10 if d else 0)
    out.writestr(z, data)
out.close()
b = bytearray(open(sys.argv[2], 'rb').read())
for sig, off in ((b'PK\x03\x04', 6), (b'PK\x01\x02', 8)):
    i = b.find(sig)
    while i != -1:
        struct.pack_into('<H', b, i + off, struct.unpack_from('<H', b, i + off)[0] | 0x800); i = b.find(sig, i + 4)
open(sys.argv[2], 'wb').write(b)
PY_END
  rc=0
  ctr nc "$W/nc/nc.log" "${GC[@]}" -v "$W:/w" -v "$W/ctx/nc.sh:/nc.sh:ro" -e "NC_REPO=${NC_REPO}" -e "NC_COMMIT=${NC_COMMIT}" \
    -e "NC_TREE=${NC_TREE}" -e "NC_JAR=${NC_JAR}" "$IMG" bash /nc.sh || rc=$?
  case "$rc" in
    0) ;;
    10) nov "Clone of ${NC_REPO} failed (network). Log: $W/nc/nc.log" ;;
    11) nov "NetCipher ${NC_COMMIT} or its source tree ${NC_TREE} is gone upstream. Log: $W/nc/nc.log" ;;
    *)  nov "NetCipher rebuild failed outside the comparison (exit ${rc}: patch, javac or tooling). Log: $W/nc/nc.log" ;;
  esac
  pull "$PY_IMG"
  ctr ncjar "$W/nc/jar.log" -v "$W:/w" -v "$W/ctx/ncjar.py:/ncjar.py:ro" "$PY_IMG" \
    python3 /ncjar.py "/w/src/${NC_JAR}" /w/nc/netcipher-2.2.1.rebuilt.jar || nov "Zipping the rebuilt NetCipher classes failed. Log: $W/nc/jar.log"
  NC_GOT="$(ws_sha256 "$W/nc/netcipher-2.2.1.rebuilt.jar")" NC_CLS="$(cat "$W/nc/classes.txt" 2>/dev/null)"
  echo "  ${NC_JAR} source: NetCipher ${NC_COMMIT} (tree ${NC_TREE}) + reconstructed patch ($W/nc/patch.diff)"
  echo "  committed (used by the build): ${NC_WANT}"
  echo "  rebuilt:                       ${NC_GOT}   (${NC_CLS})"
  if [[ "$NC_GOT" == "$NC_WANT" ]]; then ws_ok "${NC_JAR}: rebuilt jar is byte-identical"
  else NC_DIFF=1; ws_warn "${NC_JAR}: rebuilt jar DIFFERS (C11 makes the verdict not_reproducible)"; fi
fi

ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
BL_SH="$W/ctx/ws-buildlock.sh" BL="$W/build-lock/build-lock.json"
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  ctr lock "$W/build-lock.log" "${GC[@]}" -v "$W:/w" -v "$BL_SH:/bl.sh:ro" -e "BL_SHA=${BUILDLOCK_SHA256}" "$IMG" bash -c '
    echo "${BL_SHA}  /bl.sh" | sha256sum -c --quiet - || { echo "ws-buildlock.sh altered after its check"; exit 1; }
    bash /bl.sh --out /w/build-lock --gradle-home /w/gradle-home --src /w/src --app-id "$1" --version "$2" --platform android --commit "$3"' \
    _ "$APP_ID" "$VNAME" "$COMMIT" >/dev/null
  # #1000: the file must name this build and hold Gradle rows; otherwise ABS must not find it under that name.
  bl_n="$(grep -c '^{"ecosystem":"gradle"' "$BL" 2>/dev/null)"
  if grep -qF "\"appId\":\"${APP_ID}\",\"appVersion\":\"${VNAME}\",\"platform\":\"android\",\"commit\":\"${COMMIT}\"" "$BL" 2>/dev/null \
     && [[ "${bl_n:-0}" -gt 0 ]]; then
    BLF="$BL"; ws_ok "build-lock.json: ${BL} (${bl_n} Gradle artifacts, sha256 $(ws_sha256 "$BL"))"
  else
    [[ ! -f "$BL" ]] || mv -f "$BL" "$W/build-lock/build-lock.rejected.json"
    ws_warn "build-lock.json failed its check (app, version, platform, commit or no Gradle rows); not offered. Log: $W/build-lock.log"
  fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with sha256 ${BUILDLOCK_SHA256}."; fi

ws_section "COMPARISON (unzipped APKs)"
cat > "$W/ctx/cmp.sh" <<'CMP_END'
#!/bin/bash
set -uo pipefail
cd /w/cmp || exit 3
rm -rf o b; mkdir o b
# A failed unzip or diff must never read as "no differences".
unzip -qq /w/official/official.apk -d o; r1=$?; unzip -qq /w/build/built.apk -d b; r2=$?
(( r1 < 2 && r2 < 2 )) && [[ -n "$(find o -type f -print -quit)" && -n "$(find b -type f -print -quit)" ]] || { echo "FATAL: unzip failed ($r1/$r2)"; exit 3; }
echo "files: $(find o -type f | wc -l) official, $(find b -type f | wc -l) built"
d="$(diff -rq o b)"; rc=$?; (( rc < 2 )) || { echo "FATAL: diff failed ($rc)"; exit 3; }
# Expand one-sided folders to files, so every file is judged by name.
while IFS= read -r l; do
  if [[ "$l" =~ ^Only\ in\ ([ob])(/[^:]*)?:\ (.*)$ ]]; then s="${BASH_REMATCH[1]}"; p="${BASH_REMATCH[2]#/}"; p="${p:+$p/}${BASH_REMATCH[3]}"
    if [[ -d "$s/$p" ]]; then (cd "$s" && find "$p" -type f | sort | sed "s|^|Only in $s: |"); else echo "Only in $s: $p"; fi
  elif [[ -n "$l" ]]; then printf '%s\n' "$l"; fi
done <<< "$d" > diff-full.txt
# D5: only root META-INF signature files present ONLY in the official APK, matched by file name.
sig_re='^Only in o: META-INF/([^/]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$'
grep -E  "$sig_re" diff-full.txt > diff-excluded.txt
grep -vE "$sig_re" diff-full.txt > diff-counted.txt
for f in $(sed -nE 's|^Files o/(.*) and b/.* differ$|\1|p' diff-counted.txt); do
  echo "$f: official $(sha256sum "o/$f" | cut -c1-64) built $(sha256sum "b/$f" | cut -c1-64)"
done > diff-hashes.txt
echo "TOTALS $(grep -c . diff-full.txt) $(grep -c . diff-excluded.txt) $(grep -c . diff-counted.txt)"
rm -rf o b
CMP_END
ctr cmp "$W/cmp/cmp.log" -v "$W:/w" -v "$W/ctx/cmp.sh:/cmp.sh:ro" "$IMG" bash /cmp.sh || nov "APK comparison failed (unzip or diff). Log: $W/cmp/cmp.log"
read -r _ RAW EXCL CNT < <(grep '^TOTALS' "$W/cmp/cmp.log") || nov "No comparison summary in $W/cmp/cmp.log"

# D6: resources.arsc decoded with apktool. Accepted only if decoded res/ is identical, or its sole
# difference is one random Crashlytics mapping_file_id line in values/strings.xml.
ARSC_NOTE=""
ARSC_LINE="Files o/resources.arsc and b/resources.arsc differ"
if grep -qxF "$ARSC_LINE" "$W/cmp/diff-counted.txt"; then
  ws_info "resources.arsc differs; decoding both APKs with apktool..."
  ctr arsc "$W/cmp/arsc.log" -e HOME=/tmp -v "$W:/w" "$WS_CONTAINER" sh -c '
    for s in official built; do
      f=/w/official/official.apk; [ "$s" = built ] && f=/w/build/built.apk
      rm -rf /w/cmp/$s-decoded; apktool d -f -s --frame-path /tmp/fw -o /w/cmp/$s-decoded "$f" >/dev/null 2>&1 || exit 3
    done
    diff -r /w/cmp/official-decoded/res /w/cmp/built-decoded/res > /w/cmp/diff-resources-decoded.txt; [ $? -le 1 ]' \
    || nov "apktool decode of resources.arsc failed. Log: $W/cmp/arsc.log"
  R="$W/cmp/diff-resources-decoded.txt"
  MF='^[<>] *<string name="com\.google\.firebase\.crashlytics\.mapping_file_id">[0-9a-f]{32}</string> *$'
  if [[ ! -s "$R" ]]; then ARSC_NOTE="resources.arsc: binary differs; decoded res/ identical; not counted."
  elif [[ "$(grep -c '^diff ' "$R")" == 1 ]] && grep -q '^diff .*/res/values/strings\.xml ' "$R" && ! grep -q '^Only in' "$R" \
       && [[ "$(grep -c '^<' "$R")" == 1 && "$(grep -c '^>' "$R")" == 1 ]] && [[ "$(grep -E '^[<>]' "$R" | grep -cvE "$MF")" == 0 ]]; then
    ARSC_NOTE="resources.arsc: binary differs; decoded res/ differs only in the random Crashlytics mapping_file_id; not counted."
  else ARSC_NOTE="resources.arsc: decoded res/ differs (cmp/diff-resources-decoded.txt); counted."; fi
  if [[ "$ARSC_NOTE" == *"not counted." ]]; then
    grep -vxF "$ARSC_LINE" "$W/cmp/diff-counted.txt" > "$W/cmp/diff-counted.tmp"; mv -f "$W/cmp/diff-counted.tmp" "$W/cmp/diff-counted.txt"
    CNT=$((CNT - 1))
  fi
  ws_info "$ARSC_NOTE"
fi

ws_section "RESULT"
WB="$(echo $WRAP_BAD)"
if [[ "$CNT" -eq 0 && -z "$WB" && "$NC_DIFF" -eq 0 ]]; then VERDICT=reproducible; EXIT_CODE=0; ws_ok "VERDICT: REPRODUCIBLE"
else VERDICT=not_reproducible; EXIT_CODE=1; ws_warn "VERDICT: NOT REPRODUCIBLE (${CNT} counted difference(s), wrappers not in Gradle's list: ${WB:-none}, netcipher jar differs: ${NC_DIFF})"; fi
ws_diff_preview "$W/cmp/diff-counted.txt"
D="raw=${RAW}, excluded=${EXCL} (official-only root META-INF signing files), counted=${CNT}"
[[ -z "$ARSC_NOTE" ]] || D+=$'\n'"${ARSC_NOTE}"
D+=$'\n'"C11: gradle-wrapper.jar outside Gradle's checksums: ${WB:-none}; not rebuilt: ${NOT_REBUILT:-none}"
NC_LINE="${NC_JAR}: $([[ -z "$NC_WANT" ]] && echo "not in this tag" || echo "$([[ $NC_DIFF -eq 0 ]] && echo MATCH || echo DIFFERS), rebuilt from NetCipher ${NC_COMMIT:0:10} + reconstructed patch; ${NC_CLS}")"
D+=$'\n'"C11: ${NC_LINE}"
echo
ws_results_block "$APP_ID" "$SIGNER" "$VNAME" "$VCODE" "$VERDICT" "$APP_HASH" "$COMMIT" "$D"$'\n'"tag: ${TAG_INFO}"
cat <<EOF

 Publish appHash: the official APK as given or downloaded (${LBL}). Other hashes, labelled:
   built (unsigned) mbw-prodnet-release.apk: $(ws_sha256 "$W/build/built.apk")
   differing files, official vs built: $W/cmp/diff-hashes.txt
 Full diff: $W/cmp/diff-full.txt (counted: diff-counted.txt)   Gradle log: $W/build/gradle-build.log
 Upstream fidelity: CI, GITHUB_ACTIONS unset; 'SKIP' lines in the Gradle log: $(grep -c SKIP "$W/build/gradle-build.log" 2>/dev/null)
 build-lock.json (attach as output file): ${BLF:-none}
EOF
ws_write_yaml "$VERDICT" "Mycelium ${VNAME} (${VCODE}), tag ${TAG} = commit ${COMMIT}. ${TAG_INFO}.
Official APK: ${LBL}; sha256 ${APP_HASH}.
Build: upstream's Dockerfile steps (ubuntu:22.04 by digest, apt snapshot ${APT_SNAPSHOT}, checksummed SDK tools), fresh Gradle cache; disorderfs: ${use_disorderfs}; Gradle :mbw:assembleProdnetRelease (fat APK).
Compared the unzipped APKs: ${RAW} raw differences; not counted: ${EXCL} root META-INF signing files (*.SF, *.RSA, *.DSA, *.EC, MANIFEST.MF) present only in the official APK.${ARSC_NOTE:+ ${ARSC_NOTE}}
Counted differences: ${CNT}.
C11: gradle-wrapper.jar outside Gradle's published checksums: ${WB:-none}. Committed under libs/, not rebuilt: ${NOT_REBUILT:-none}.
C11: ${NC_LINE}.${NC_WANT:+ Committed sha256 ${NC_WANT}, rebuilt ${NC_GOT}. NetCipher has no 2.2.1 release; the patch (androidx imports, ContextCompat.registerReceiver with RECEIVER_EXPORTED, blank lines) is reconstructed from the jar, Mycelium has not published it; zip entry order and timestamps come from the committed jar.}" "${HASHES[@]}"
exit "$EXIT_CODE"
