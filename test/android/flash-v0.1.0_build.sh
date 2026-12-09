#!/usr/bin/env bash
# flash-v0.1.0_build.sh - Flash (com.lnflash) Android reproducible build verification
# Version:          v0.1.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-09
# Organization:     WalletScrutiny.com
# App ID:           com.lnflash
# Project:          https://github.com/lnflash/flash-mobile
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s) by content (any file names); find the revision upstream's
#   android-deploy.yml built (tag android/v<version>-<versionCode>, else the "bump version to
#   <version> (<versionCode>)" commit) and check its build.gradle; write .env, google-services.json and
#   gradle.properties as that workflow does, with the public values read from the official APK and a
#   throwaway signing key; then
#   - Google Play split set: :app:bundleRelease (fastlane's beta lane), render every split the set
#     holds with bundletool, compare split by split;
#   - GitHub release APK (one ABI or universal): assembleRelease, as the workflow's next step;
#   compare every ZIP entry, write results. Library ws-rb-core (#1023); build-lock.json (#1000).
# Changelog: script-notes/android/com.lnflash/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="flash-v0.1.0_build.sh"
SCRIPT_VERSION="v0.1.0"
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
# A1: no host curl. Every download runs curl in a digest-pinned container; GITHUB_TOKEN goes to curl
# on stdin (GitHub only), never on a command line.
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
      ws_dl "$u" "$f.$$" 2>/dev/null && ws_lib_ok "$f.$$" && mv -f "$f.$$" "$f"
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

APP_ID="com.lnflash"
REPO_URL="https://github.com/lnflash/flash-mobile.git"
API_URL="https://api.github.com/repos/lnflash/flash-mobile/releases/tags"
# Probe image (aapt/apksigner in build-tools 29.0.3), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# android-deploy.yml: setup-node "24" (Yarn 1 ships with the image), Zulu JDK 17, ubuntu-latest.
NODE_PIN="docker.io/library/node:24.23.0-bookworm@sha256:9a870218441ce75f25e49dff2ab2a8eefd47004b77da810b4b51986adf4cffcc"
JDK_URL="https://cdn.azul.com/zulu/bin/zulu17.68.203-ca-jdk17.0.20.1-linux_x64.tar.gz"
JDK_SHA256="4ef843383724c7cee278b90aabe41c9ae172a3b2584ab0e086857bb536ef060f"
CT_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
CT_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
# ws-buildlock with Yarn 1 support (rows from yarn.lock).
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"
PLATFORM="linux/amd64"
# The GitHub runner's paths: native libraries can embed the checkout's and the SDK's paths.
SRC_DIR="/home/runner/work/flash-mobile/flash-mobile"
SDK="/usr/local/lib/android/sdk"
# build.gradle's ABI splits: versionCode = digit * 10000000 + versionCode; the universal APK keeps it.
declare -A ABI_OF=([1]=armeabi-v7a [2]=x86 [3]=arm64-v8a [4]=x86_64)
# google-services.json values the Google Services plugin writes into resources.
GS_KEYS="google_app_id gcm_defaultSenderId google_api_key google_crash_reporting_api_key google_storage_bucket project_id default_web_client_id firebase_database_url"

VERSION="" BINARY="" ARCH="" MODE="" W="" TAG="" COMMIT="" REV_HOW="" TREE_NOTE="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
MINSDK="" ABIS="" ENV_N=0 COUNTED=0 BG_PID="" SRC="" ENV_KEYS="" GS_NAMES="" PREBUILT="" HASHES=()
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  a Google Play split set (a directory: base APK + config splits, any file
                   names, e.g. ABS's <sha256>.bin), or one GitHub release APK (one ABI or
                   universal), or a directory holding exactly that one APK
  --version        release version; read from the APK when omitted. Without --binary the
                   GitHub release APK app-<arch>-release.apk of android/v<version> is downloaded
                   and checked against GitHub's published sha256
  --arch           arm64-v8a (default) | armeabi-v7a | x86 | x86_64 | universal; checked
                   against the APKs
  --type           accepted for ABS compatibility; unused
  --help
Exit codes: 0 reproducible, 1 not_reproducible/ftbfs/no verdict, 2 invalid parameters
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
[[ -z "$BINARY" || -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Unsupported version string: ${VERSION}"
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|x86|universal) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
declare -a GIVEN=()
if [[ -d "$BINARY" ]]; then
  BINARY="$(realpath "$BINARY")"
  mapfile -t GIVEN < <(find "$BINARY" -maxdepth 1 -type f ! -name '.*' | sort)
  [[ "${#GIVEN[@]}" -gt 0 ]] || inv "${BINARY} holds no files."
elif [[ -n "$BINARY" ]]; then GIVEN=("$(realpath "$BINARY")"); fi

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
WS_CHOWN_IMAGE="$WS_IMG"
TOOLS_IMG="localhost/ws-flash-tools:${WS_RUN_ID}"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
ws_cleanup_hook() { [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true; }
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bg_wait bash -c 'l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" || rc=$?
  return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container (removed at exit) through logged
  local n="flash-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus Yarn/Metro network errors as infrastructure and
# TypeScript/Babel/Metro errors as source errors.
failure_kind() {
  local k; k="$(ws_gradle_failure_kind "$1")"
  if [[ "$k" == unknown ]]; then
    if grep -qE 'ETIMEDOUT|ECONNRESET|ENOTFOUND|EAI_AGAIN|getaddrinfo|socket hang up|E5[0-9][0-9] |Could not (resolve|GET|download)|fetch failed|There appears to be trouble with your network' "$1" 2>/dev/null; then k="infra: network error"
    elif grep -qE 'SyntaxError: |Unable to resolve module|error TS[0-9]+:' "$1" 2>/dev/null; then k=source; fi
  fi
  echo "$k"
}

read -r -d '' PROBE_SH <<'EOF' || true
A=/opt/android-sdk/build-tools/29.0.3
b="$($A/aapt dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^native-code: //p' | tr -d "'" | tr ' ' ',')"
min="$(printf '%s\n' "$b" | sed -n "s/^sdkVersion:'\([0-9]*\)'.*/\1/p")"
s="$($A/apksigner verify --print-certs "$1" 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
echo "${n}|$(g versionName)|$(g versionCode)|$(g split)|${abi}|${min}|${s}"
EOF

probe() {  # probe APK: one |-separated line, see PROBE_SH
  local d out
  d="$(cd "$(dirname "$1")" && pwd -P)"
  out="$(ws_ctr run --rm -v "${d}:/a:ro" --entrypoint sh "$WS_IMG" -c "$PROBE_SH" sh "/a/$(basename "$1")")" \
    || nov "Could not run the APK probe container (${WS_IMG})."
  printf '%s\n' "$out" | tail -n1
}

ws_section "PREPARATION"
if [[ -z "$BINARY" ]]; then
  ARCH="${ARCH:-arm64-v8a}"
  ws_workspace flash "$VERSION" "github-$ARCH"; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  fetch "${API_URL}/android/v${VERSION}" "${W}/release.json"
  rel="$(tr -d ' \n' < "${W}/release.json" | sed 's/{"url":"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | grep -F "\"name\":\"app-${ARCH}-release.apk\"" || true)"
  [[ "$(printf '%s' "$rel" | grep -c . || true)" -eq 1 ]] || nov "Release android/v${VERSION} has no app-${ARCH}-release.apk asset."
  want="$(printf '%s' "$rel" | grep -oE '"digest":"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' || true)"
  url="$(printf '%s' "$rel" | grep -oE '"browser_download_url":"https://github\.com/[^"]+\.apk"' | cut -d'"' -f4)"
  [[ -n "$want" && -n "$url" ]] || nov "Release android/v${VERSION} publishes no sha256 for app-${ARCH}-release.apk."
  ws_info "Downloading ${url##*/} (published sha256 ${want})..."
  fetch "$url" "${W}/official/${url##*/}" "$want"
  GIVEN=("${W}/official/${url##*/}") HASHES=("$want")
fi

# Every given file by content (D2): the package first; the one without a split attribute is the
# base (or the GitHub APK) and gives the version; config splits must share its versionCode and signer.
declare -A SPLIT_OF=()
base="" base_abi=""
for f in "${GIVEN[@]}"; do
  IFS='|' read -r pkg vn vc sp abi min sg < <(probe "$f") || true
  [[ -n "$pkg" ]] || inv "${f##*/} is not an APK (no manifest)."
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
  SPLIT_OF["$f"]="${sp#config.}|${vc}|${sg}|${abi}"
  if [[ -z "$sp" ]]; then
    [[ -z "$base" ]] || inv "${base##*/} and ${f##*/} are both full APKs: give one split set or one APK."
    base="$f" VNAME="$vn" VCODE="$vc" MINSDK="$min" SIGNER="$sg" base_abi="$abi"
  fi
done
[[ -n "$base" ]] || inv "Only config splits given (${#GIVEN[@]}: no base APK); a split alone cannot be rebuilt or compared. Give the whole split set."
OFFICIAL=("$base")
for f in "${GIVEN[@]}"; do
  [[ "$f" != "$base" ]] || continue
  IFS='|' read -r sp vc sg abi <<< "${SPLIT_OF[$f]}"
  [[ "$vc" == "$VCODE" ]] || inv "${f##*/} is versionCode ${vc}, the base ${VCODE}: not one split set."
  [[ "$sg" == "$SIGNER" ]] || inv "${f##*/} is signed by ${sg:-?}, the base by ${SIGNER:-?}: not one split set."
  [[ -z "$abi" ]] || ABIS="${ABIS:+$ABIS,}$abi"
  OFFICIAL+=("$f"); SPLIT_OF["$f"]="$sp"
done
SPLIT_OF["$base"]=""
APP_HASH="$(ws_sha256 "$base")"
[[ "$VNAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from ${base##*/}."
if [[ "${#OFFICIAL[@]}" -gt 1 || -z "$base_abi" ]]; then
  # Play: the base holds no native code; the ABI comes from the ABI split (none: a base alone).
  MODE=play
  [[ -z "$base_abi" ]] || inv "${base##*/} holds native code (${base_abi}) and comes with splits: not a Play split set."
  [[ "$ABIS" != *,* ]] || inv "The split set holds more than one ABI split (${ABIS})."
  [[ "$ARCH" != universal ]] || inv "--arch universal is for a GitHub universal APK, not a Play split set."
  [[ -z "$ABIS" || -z "$ARCH" || "$ARCH" == "$ABIS" ]] || inv "--arch ${ARCH} but the split set is ${ABIS}."
  [[ -n "$ABIS" ]] || ws_warn "No ABI split given: only ${base##*/} is compared; bundletool renders for ${ARCH:-arm64-v8a}."
  ARCH="${ABIS:-${ARCH:-arm64-v8a}}"
  SRC="Google Play split set (${#OFFICIAL[@]} APKs)"
else
  # GitHub release APK: the ABI split's versionCode carries the ABI digit; the universal APK does not.
  MODE=github
  if [[ "$VCODE" -ge 10000000 ]]; then
    d=$((VCODE / 10000000)) VCODE=$((VCODE % 10000000)); gabi="${ABI_OF[$d]:-}"
    [[ -n "$gabi" && "$base_abi" == "$gabi" ]] || inv "versionCode $((d * 10000000 + VCODE)) is not an ABI split of build.gradle (native code ${base_abi})."
  else
    gabi=universal
    [[ "$base_abi" == *,*,*,* ]] || inv "${base##*/} is versionCode ${VCODE} but holds native code for ${base_abi} only: not a universal APK."
  fi
  [[ -z "$ARCH" || "$ARCH" == "$gabi" ]] || inv "--arch ${ARCH} but the given APK is ${gabi}."
  ARCH="$gabi" SRC="GitHub release APK (${gabi})"
fi
GH_NOTE=""
if [[ "$MODE" == github && -n "$BINARY" ]]; then
  # C12: the given file against GitHub's published sha256 of app-<abi>-release.apk.
  for t in "android/v${VNAME}" "v${VNAME}-beta"; do
    ws_dl "${API_URL}/${t}" "${W:-.}/.release.$$" 2>/dev/null || continue
    want="$(tr -d ' \n' < "${W:-.}/.release.$$" | sed 's/{"url":"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
      | grep -F "\"name\":\"app-${ARCH}-release.apk\"" | grep -oE '"digest":"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' || true)"
    [[ -z "$want" ]] || { [[ "$want" == "$APP_HASH" ]] && GH_NOTE="It matches the sha256 GitHub publishes for app-${ARCH}-release.apk of release ${t}." \
      || GH_NOTE="It does NOT match the sha256 GitHub publishes for app-${ARCH}-release.apk of release ${t} (${want})."; }
    break
  done
  rm -f "${W:-.}/.release.$$"
  GH_NOTE="${GH_NOTE:-Not checked against GitHub: no release with a published sha256 for app-${ARCH}-release.apk found.}"
  ws_info "Given APK: ${GH_NOTE}"
fi
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$VNAME"
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), ${ARCH}, minSdk ${MINSDK}, signer ${SIGNER:-unknown}"

[[ -n "$W" ]] || { ws_workspace flash "$VERSION" "$MODE-$ARCH"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp" "${W}/tools" "${W}/build-lock" "${W}/gradle"
n=0; for f in "${OFFICIAL[@]}"; do
  [[ "$f" -ef "${W}/official/${f##*/}" ]] || cp "$f" "${W}/official/${f##*/}"; n=$((n + 1))
done

ws_section "TOOLS IMAGE (node 24.23.0 by digest; Zulu JDK 17, cmdline-tools, apktool, bundletool by sha256)"
fetch "$APKTOOL_URL" "${W}/tools/apktool.jar" "$APKTOOL_SHA256"
fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
cat > "${W}/tools/Containerfile" <<EOF
FROM ${NODE_PIN}
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl ca-certificates python3 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/jdk.tgz "${JDK_URL}" && echo "${JDK_SHA256}  /tmp/jdk.tgz" | sha256sum -c - \\
 && mkdir -p /opt/jdk17 && tar -xzf /tmp/jdk.tgz -C /opt/jdk17 --strip-components=1 && rm /tmp/jdk.tgz
ENV JAVA_HOME=/opt/jdk17 ANDROID_HOME=${SDK} ANDROID_SDK_ROOT=${SDK}
ENV PATH=/opt/jdk17/bin:${SDK}/cmdline-tools/latest/bin:\${PATH}
RUN mkdir -p ${SDK}/cmdline-tools && curl -fsSL -o /tmp/ct.zip "${CT_URL}" && echo "${CT_SHA256}  /tmp/ct.zip" | sha256sum -c - \\
 && unzip -q /tmp/ct.zip -d ${SDK}/cmdline-tools && mv ${SDK}/cmdline-tools/cmdline-tools ${SDK}/cmdline-tools/latest && rm /tmp/ct.zip
# The SDK sits where GitHub's ubuntu runner has it. sdkmanager checks each package against Google's
# index. It stays writable: Gradle installs the NDK, CMake and platforms the tag names (build log).
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platform-tools" "build-tools;36.0.0" >/dev/null && chmod -R a+rwX ${SDK}
COPY apktool.jar bundletool.jar /opt/
RUN mkdir -p ${SRC_DIR} && chmod -R 0777 /home/runner
EOF
ws_track_image "$TOOLS_IMG"
targs=(--platform "$PLATFORM" -t "$TOOLS_IMG" -f "${W}/tools/Containerfile"); [[ "$WS_ENGINE" != podman ]] || targs=(--format docker --layers=false "${targs[@]}")
bg_wait "${CTR[@]}" build "${targs[@]}" "${W}/tools" || nov "Tools image build failed (network or registry?); see the output above."

ws_section "PUBLIC BUILD VALUES (read from the official APK)"
# android-deploy.yml writes .env (secret DOT_ENV) and google-services.json (secret GOOGLE_SERVICES_JSON).
# react-native-config turns every .env line into a string resource named after its key; the Google
# Services plugin writes its values as string resources too. Both are public in the APK.
# shellcheck disable=SC2046
ws_ctr run --rm --platform "$PLATFORM" $(ws_user_flags) -v "${W}/official:/a:ro" --entrypoint sh "$TOOLS_IMG" -c \
  '"$ANDROID_HOME/build-tools/36.0.0/aapt2" dump resources "/a/$1"' sh "${base##*/}" > "${W}/official-res.txt" 2>/dev/null \
  || nov "aapt2 could not read the resources of ${base##*/}."
res_str() {  # res_str NAME: the default value of string/NAME
  awk -v k="string/$1" '$1 == "resource" && $3 == k {f = 1; next} f && /^ +\(\) "/ {sub(/^ +\(\) "/, ""); sub(/"$/, ""); print; exit} f && $1 == "resource" {exit}' "${W}/official-res.txt"
}
: > "${W}/env.txt"
for k in $(grep -oE '^ +resource 0x[0-9a-f]+ string/[A-Z][A-Z0-9_]*$' "${W}/official-res.txt" | sed 's|.*string/||'); do
  v="$(res_str "$k")"
  [[ "$v" =~ ^[A-Za-z0-9+/=:.,_@-]+$ ]] || nov "string/${k} holds characters this script does not write into .env as is: update the script."
  printf '%s=%s\n' "$k" "$v" >> "${W}/env.txt"; ENV_KEYS+="${ENV_KEYS:+, }$k"; ENV_N=$((ENV_N + 1))
done
[[ -n "$ENV_KEYS" ]] || nov "No react-native-config values in ${base##*/}: not built from a .env as android-deploy.yml does."
declare -A GS=()
for k in $GS_KEYS; do
  v="$(res_str "$k")"; [[ -n "$v" ]] || continue
  [[ "$v" =~ ^[A-Za-z0-9+/=:.,_@-]+$ ]] || nov "string/${k} holds characters this script does not write into google-services.json: update the script."
  GS[$k]="$v"; GS_NAMES+="${GS_NAMES:+, }$k"
done
for k in google_app_id gcm_defaultSenderId google_api_key project_id; do [[ -n "${GS[$k]:-}" ]] || nov "string/${k} missing: cannot rebuild google-services.json."; done
[[ "${GS[google_crash_reporting_api_key]:-}" == "${GS[google_api_key]}" ]] || nov "google_crash_reporting_api_key differs from google_api_key: not one google-services.json api_key."
ws_info ".env (${ENV_N} keys): ${ENV_KEYS}"
ws_info "google-services.json values: ${GS_NAMES}"

ws_section "SOURCE (clone in a container; the revision android-deploy.yml built)"
# Tag android/v<ver>-<code> is the bump commit fastlane made; without it, the commit with that
# message (pushed back by the workflow); several candidates must agree outside ios/. Its build.gradle
# must hold the APK's versionName and versionCode.
# shellcheck disable=SC2046
ctr clone "${W}/clone.log" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$TOOLS_IMG" -c '
  set -u; v="$1" c="$2"
  git clone --quiet --filter=blob:none --no-checkout "$3" src || exit 10
  cd src; t="android/v$v-$c"
  if r="$(git rev-parse -q --verify "refs/tags/$t^{commit}")"; then how="tag $t"
  else
    m="chore(android): bump version to $v ($c)"
    set -- $(git log --all --format=%H -F --grep="$m"); [ "$#" -gt 0 ] || exit 20
    r="$1"; how="commit \"$m\" (no tag $t)"
    for o in "$@"; do git diff --quiet "$r" "$o" -- . ":(exclude)ios" || exit 21; done
    [ "$#" -eq 1 ] || how="$how, $# commits with that message, identical outside ios/"
  fi
  git checkout -q "$r" || exit 10
  grep -qE "^ +versionCode $c\$" android/app/build.gradle && grep -qE "^ +versionName \"$v\"\$" android/app/build.gradle || exit 22
  git rev-parse HEAD > ../commit.txt; echo "$how" > ../how.txt
  git log --format= -p HEAD -- app/types/declaration.d.ts .env.example | grep -oE "^[+-] *export const [A-Z][A-Z0-9_]*|^[+-]#? *[A-Z][A-Z0-9_]*=" \
    | grep -oE "[A-Z][A-Z0-9_]{2,}" | sort -u > ../env-declared.txt
  if git rev-parse -q --verify "refs/tags/android/v$v^{commit}" >/dev/null; then
    d="$(git diff --name-only "android/v$v" HEAD -- . ":(exclude)ios" | paste -sd" " -)"
    [ "$d" = android/app/build.gradle ] && echo "Outside ios/ it is tag android/v$v plus the version bump." > ../tree.txt \
      || echo "Outside ios/ it differs from tag android/v$v in: ${d:-nothing}." > ../tree.txt
  fi
  k="$(git cat-file -t "refs/tags/$t" 2>/dev/null || echo missing)"
  { echo "Revision: $how, commit $(git rev-parse HEAD)."
    [ "$k" != tag ] || git tag -v "$t" 2>&1 | tail -n2 || true
    git verify-commit HEAD >/dev/null 2>&1 && echo "Commit signature: valid." || echo "Commit signature: not verified."
  } > ../tag.txt
' sh "$VERSION" "$VCODE" "$REPO_URL"; rc=$?
case "$rc" in
  0) ;;
  20) nov "No revision: no tag android/v${VERSION}-${VCODE} and no commit \"bump version to ${VERSION} (${VCODE})\" upstream; the official APK records none (version-control-info)." ;;
  21) nov "Several \"bump version to ${VERSION} (${VCODE})\" commits differ outside ios/: the built revision is ambiguous." ;;
  22) nov "build.gradle at the found revision is not versionName ${VERSION}, versionCode ${VCODE}." ;;
  *) nov "Clone failed (exit ${rc}; see ${W}/clone.log)." ;;
esac
COMMIT="$(cat "${W}/commit.txt" 2>/dev/null || true)" REV_HOW="$(cat "${W}/how.txt" 2>/dev/null || true)" TREE_NOTE="$(cat "${W}/tree.txt" 2>/dev/null || true)"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the commit of the revision."
TAG="android/v${VERSION}-${VCODE}"
ws_ok "Commit ${COMMIT} (${REV_HOW}). ${TREE_NOTE}"
# Every .env key read from the APK must be one upstream's @env declaration (app/types/declaration.d.ts)
# or .env.example names, at this revision or before: a library's ALL_CAPS string is not a .env line.
for k in ${ENV_KEYS//,/}; do
  grep -qxF "$k" "${W}/env-declared.txt" 2>/dev/null || nov "string/${k} is not a key upstream's declaration.d.ts or .env.example ever named: not a .env value; update the script."
done
# android-deploy.yml at that revision writes gradle.properties; its secrets become a throwaway key.
WF="${W}/src/.github/workflows/android-deploy.yml"
sed -n '/cat > android\/gradle.properties << .EOF./,/^ *EOF$/p' "$WF" 2>/dev/null | sed '1d;$d;s/^ *//' \
  | sed -E 's/\$\{\{ *secrets\.[A-Z_]+ *\}\}/wsthrowaway/g' > "${W}/gradle.properties"
grep -q '^reactNativeArchitectures=' "${W}/gradle.properties" && grep -q '^MYAPP_UPLOAD_STORE_FILE=release-keystore.jks$' "${W}/gradle.properties" \
  || nov "android-deploy.yml at ${COMMIT:0:12} writes no gradle.properties this script knows: not the deploy workflow's layout."
cp "${W}/gradle.properties" "${W}/src/android/gradle.properties"
cp "${W}/env.txt" "${W}/src/.env"
oauth=""; [[ -z "${GS[default_web_client_id]:-}" ]] || oauth="{\"client_id\":\"${GS[default_web_client_id]}\",\"client_type\":3}"
{ printf '{"project_info":{"project_number":"%s","project_id":"%s"%s},\n' "${GS[gcm_defaultSenderId]}" "${GS[project_id]}" \
    "${GS[firebase_database_url]:+,\"firebase_url\":\"${GS[firebase_database_url]}\"}${GS[google_storage_bucket]:+,\"storage_bucket\":\"${GS[google_storage_bucket]}\"}"
  printf ' "client":[{"client_info":{"mobilesdk_app_id":"%s","android_client_info":{"package_name":"%s"}},\n' "${GS[google_app_id]}" "$APP_ID"
  printf '  "oauth_client":[%s],"api_key":[{"current_key":"%s"}],"services":{"appinvite_service":{"other_platform_oauth_client":[]}}}],\n' \
    "$oauth" "${GS[google_api_key]}"
  printf ' "configuration_version":"1"}\n'; } > "${W}/src/android/app/google-services.json"

ws_section "BUILD (${MODE}: $([[ "$MODE" == play ]] && echo "fastlane beta lane, bundleRelease" || echo "android-deploy.yml, assembleRelease"))"
[[ "$MODE" == play ]] && TASK=bundleRelease || TASK=assembleRelease
rc=0
# The runner's layout: checkout at SRC_DIR, HOME=/home/runner, CI and GITHUB_ACTIONS set; yarn
# install --frozen-lockfile, then Gradle in android/ as fastlane (bundle, Release) or the APK step runs it.
# Gradle's home set by name: Java takes the home from the passwd entry, not $HOME, and the prefab
# header paths under it end up in the native libraries.
# shellcheck disable=SC2046
ctr build "${W}/build.log" $(ws_user_flags) -e HOME=/home/runner -e GRADLE_USER_HOME=/home/runner/.gradle -e CI=true -e GITHUB_ACTIONS=true \
  -v "${W}/src:${SRC_DIR}" -v "${W}/gradle:/home/runner/.gradle" -v "${W}/built:/out" -w "$SRC_DIR" --entrypoint bash "$TOOLS_IMG" -c '
  set -eu
  echo "node $(node --version), yarn $(yarn --version), $(java -version 2>&1 | head -n1)"
  yarn install --frozen-lockfile || exit 31
  keytool -genkeypair -keystore android/app/release-keystore.jks -alias wsthrowaway -storepass wsthrowaway -keypass wsthrowaway \
    -keyalg RSA -keysize 2048 -validity 3650 -dname CN=wsthrowaway >/dev/null 2>&1 || exit 32
  cd android && ./gradlew "$1" --no-daemon --stacktrace || exit 33
  if [ "$1" = bundleRelease ]; then cp app/build/outputs/bundle/release/app-release.aab /out/
  else cp app/build/outputs/apk/release/*.apk /out/; fi
  cd .. && find . -path "*/.cxx/*" -name build.ninja -exec grep -ohE "^build [^ :]+\.so: [A-Z_]*SHARED_LIBRARY_LINKER" {} + \
    | sed -E "s/^build ([^ :]+): .*/\1/; s#.*/##" | sort -u > /out/from-source.txt
  echo "SDK after the build: $(cd "$ANDROID_HOME" && ls -d build-tools/* platforms/* ndk/* cmake/* 2>/dev/null | paste -sd" " -)"' sh "$TASK" || rc=$?
ftbfs_note=""
if [[ "$rc" -ne 0 ]]; then
  [[ "$rc" -ne 90 && "$rc" -lt 128 ]] || nov "Build exited ${rc} (log not written, killed or stopped); no verdict."
  kind="$(failure_kind "${W}/build.log")"
  [[ "$kind" == source ]] || nov "Build failed (exit ${rc}, ${kind}); not a source error, no verdict. Log: ${W}/build.log"
  ws_error "The build reports a source error at ${COMMIT}."
  ftbfs_note="Flash ${VERSION} (${SRC}): the ${TASK} build failed at ${REV_HOW}, commit ${COMMIT}, with a compiler or bundler error. Log: build.log"
fi

results() {
  local i d=""
  if [[ "$1" == ftbfs ]]; then d="(no build to compare: $2)"$'\n'
  else
    for i in "${!LABELS[@]}"; do d+="${LABELS[$i]}: ${NCOUNT[$i]} differing entr(ies)"$'\n'; done
    if [[ "$COUNTED" -gt 0 ]]; then
      d+=$'\n'"Differing entries (first 5 of ${COUNTED}; full list: ${W}/cmp/counted.txt):"$'\n'
      d+="$(head -n5 "${W}/cmp/counted.txt" | sed 's/^/  /')"$'\n'
    fi
    [[ ! -s "${W}/cmp/accepted.txt" ]] || d+=$'\n'"Accepted differences, excluded from the verdict: $(wc -l < "${W}/cmp/accepted.txt") (full list: ${W}/cmp/accepted.txt)"$'\n'
  fi
  d+=$'\n'"Revision, tag (and its signature):"$'\n'
  if [[ -s "${W}/tag.txt" ]]; then d+="$(cat "${W}/tag.txt")"; else d+="Tag: ${TAG:-unknown}"; fi
  [[ -z "$TREE_NOTE" ]] || d+=$'\n'"$TREE_NOTE"
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "${VNAME:-$VERSION}" "${VCODE:-unknown}" "$1" "${APP_HASH:-unknown}" "${COMMIT:-unknown}" "$d"
  echo ""
  echo "appHash is the ${SRC:-official APK}'s $([[ "$MODE" == play ]] && echo "base APK" || echo APK) as provided (publish this one); the hashes below are labelled."
  for i in "${!LABELS[@]}"; do echo "  ${LABELS[$i]}: official ${OFF_HASH[$i]}"; echo "  ${LABELS[$i]}: built    ${BUILT_HASH[$i]}"; done
  [[ -z "${BUILD_LOCK_FILE:-}" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
if [[ -n "$ftbfs_note" ]]; then
  results ftbfs "source error at ${COMMIT}"
  ws_write_yaml ftbfs "$ftbfs_note" "${HASHES[@]}"
  exit 1
fi

ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
BUILD_LOCK_FILE=""; BL_SH="${W}/tools/ws-buildlock.sh"; bl_rc=0
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  ctr lock "${W}/build-lock.log" --user 0 -v "${W}/build-lock:/build-lock" -v "${BL_SH}:/ws-buildlock.sh:ro" -v "${W}/gradle:/g:ro" \
    -v "${W}/src:/src:ro" --entrypoint bash "$TOOLS_IMG" /ws-buildlock.sh --out /build-lock --gradle-home /g --src /src \
    --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" > /dev/null || bl_rc=$?
  if [[ "$bl_rc" -eq 0 && -s "${W}/build-lock/build-lock.json" ]] && grep -q '"ecosystem": *"gradle"' "${W}/build-lock/build-lock.json"; then
    BUILD_LOCK_FILE="${W}/build-lock/build-lock.json"; ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (sha256 $(ws_sha256 "$BUILD_LOCK_FILE"))"
  else ws_warn "No usable build-lock.json (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

# Pairs to compare: official|built, built relative to ${W}.
: > "${W}/cmp/pairs.txt"
if [[ "$MODE" == github ]]; then
  [[ -s "${W}/built/app-${ARCH}-release.apk" ]] || nov "assembleRelease exited 0 but left no app-${ARCH}-release.apk."
  echo "official/${OFFICIAL[0]##*/}|built/app-${ARCH}-release.apk" > "${W}/cmp/pairs.txt"
else
  [[ -s "${W}/built/app-release.aab" ]] || nov "The build exited 0 but left no app-release.aab."
  ws_section "RENDER (bundletool: every split the given set holds)"
  # Device spec from the set: its ABI; every language split; each density split in a run of its
  # own (xxhdpi when none); sdkVersion = the base's minSdkVersion, which bundletool writes as the
  # lower bound of the variant Play delivered.
  langs="" dpis=""
  for f in "${OFFICIAL[@]:1}"; do
    c="${SPLIT_OF[$f]}"
    case "$c" in
      arm64_v8a|armeabi_v7a|x86|x86_64) ;;
      ldpi|mdpi|tvdpi|hdpi|xhdpi|xxhdpi|xxxhdpi) dpis+=" $c" ;;
      [a-z][a-z]|[a-z][a-z][a-z]|[a-z][a-z]_[A-Z][A-Z]) langs+="${langs:+,}\"${c/_/-}\"" ;;
      *) ws_warn "${f##*/}: split '${c}' of an unknown kind; a difference unless bundletool makes it." ;;
    esac
  done
  [[ "$MINSDK" =~ ^[0-9]+$ ]] || nov "Could not read the base's minSdkVersion."
  ws_info "Splits to build: ABI ${ARCH}; languages ${langs:-\"en\" (none given)}; densities${dpis:- xxhdpi (none given)}"
  declare -A DPI=([ldpi]=120 [mdpi]=160 [tvdpi]=213 [hdpi]=240 [xhdpi]=320 [xxhdpi]=480 [xxxhdpi]=640)
  for d in ${dpis:-xxhdpi}; do
    printf '{"supportedAbis":["%s"],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "$ARCH" "${langs:-\"en\"}" "${DPI[$d]}" "$MINSDK" > "${W}/built/spec-${d}.json"
    ctr render-"$d" "${W}/built/render-${d}.log" -v "${W}/built:/b" -w /b --entrypoint bash "$TOOLS_IMG" -c '
      set -e; rm -rf "r-$1"; mkdir "r-$1"
      java -jar /opt/bundletool.jar build-apks --bundle=app-release.aab --output="r-$1/a.apks" --device-spec="spec-$1.json" \
        --aapt2="$ANDROID_HOME/build-tools/36.0.0/aapt2" --overwrite
      cd "r-$1" && unzip -q a.apks "splits/*.apk" && ls splits' sh "$d" || nov "bundletool could not render the AAB (see ${W}/built/render-${d}.log)."
  done
  # Pair by each APK's split attribute, never by file name.
  declare -A BUILT_OF=()
  for b in "${W}"/built/r-*/splits/*.apk; do
    IFS='|' read -r _ _ _ sp _ < <(probe "$b") || true; sp="${sp#config.}"; BUILT_OF["${sp:-base}"]="${b#"${W}"/}"
  done
  for f in "${OFFICIAL[@]}"; do
    c="${SPLIT_OF[$f]}"; m="${BUILT_OF[${c:-base}]:-}"
    [[ -n "$m" ]] || ws_warn "${f##*/} (split '${c:-base}'): no built counterpart, counted as a difference."
    echo "official/${f##*/}|${m}" >> "${W}/cmp/pairs.txt"
  done
fi
[[ "$(grep -c . "${W}/cmp/pairs.txt")" -eq "$n" ]] || nov "Pairing failed: $(grep -c . "${W}/cmp/pairs.txt") pairs for ${n} official APKs."

ws_section "COMPARE"
cat > "${W}/cmp.py" <<'EOF'
import hashlib, os, re, subprocess, xml.etree.ElementTree as ET, zipfile
AN = '{http://schemas.android.com/apk/res/android}'
PLAY = {'com.android.stamp.source': lambda v: v == 'https://play.google.com/store',
        'com.android.stamp.type': lambda v: v == 'STAMP_TYPE_DISTRIBUTION_APK',
        'com.android.vending.derived.apk.id': lambda v: v.isdigit()}
SIG = re.compile(r'META-INF/(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC))')
def fsha(p):
    with open(p, 'rb') as f: return hashlib.sha256(f.read()).hexdigest()
def entries(z): return {i.filename: z.read(i) for i in z.infolist() if not i.is_dir()}
def decode(apk, d):
    if not os.path.isdir(d):
        subprocess.run(['java', '-jar', '/opt/apktool.jar', 'd', '-f', '--no-src', '-o', d, apk], check=True, capture_output=True)
    return d
def res_tree(d):
    return {os.path.relpath(os.path.join(r, f), d): fsha(os.path.join(r, f)) for r, _, fs in os.walk(d + '/res') for f in fs}
def manifest(d, strip):  # canonical XML, and how many Play labels were removed (official side only)
    root, n = ET.parse(d + '/AndroidManifest.xml').getroot(), 0
    for parent in (list(root.iter()) if strip else []):
        for c in list(parent):
            k = c.get(AN + 'name')
            if c.tag == 'meta-data' and k in PLAY and PLAY[k](c.get(AN + 'value') or ''):
                parent.remove(c); n += 1
    return ET.canonicalize(ET.tostring(root, encoding='unicode'), strip_text=True), n
def moved(d):  # apktool takes uses-sdk and the version out of the manifest, into apktool.yml
    return re.findall(r'^(?:sdkInfo|versionInfo):\n(?:  .*\n)+', open(d + '/apktool.yml').read(), re.M)
def decoded_same(off, bui, k, t):
    try:
        do, db = decode(off, f'cmp/dec/{t}_o'), decode(bui, f'cmp/dec/{t}_b')
        if k == 'resources.arsc': return res_tree(do) == res_tree(db)
        (mo, n), (mb, _) = manifest(do, True), manifest(db, False)
        return n > 0 and mo == mb and moved(do) == moved(db)
    except (subprocess.CalledProcessError, ET.ParseError, OSError): return False
cnt, acc, so = open('cmp/counted.txt', 'w'), open('cmp/accepted.txt', 'w'), set()
for line in open('cmp/pairs.txt'):
    off, bui = line.strip().split('|')
    lab = os.path.basename(off)
    a = entries(zipfile.ZipFile(off))
    so |= {os.path.basename(k) for k in a if k.startswith('lib/') and k.endswith('.so')}
    if not bui:
        cnt.write(f'{lab}: no built counterpart\n'); print(f'{lab}|1|{fsha(off)}|none'); continue
    b = entries(zipfile.ZipFile(bui))
    nc, t = 0, lab[:-4]
    for k in sorted(set(a) | set(b)):
        if k in a and k in b and a[k] == b[k]: continue
        if k not in b and SIG.fullmatch(k):
            acc.write(f'{lab}: {k} (signature file, official only)\n'); continue
        if k == 'stamp-cert-sha256' and k not in b and len(a[k]) == 32:
            acc.write(f'{lab}: {k} (Google Play SourceStamp, 32 bytes, official only)\n'); continue
        if k == 'resources.arsc' and k in a and k in b and decoded_same(off, bui, k, t):
            acc.write(f'{lab}: {k} (binary-only; apktool-decoded res/ identical)\n'); continue
        if k == 'AndroidManifest.xml' and k in a and k in b and decoded_same(off, bui, k, t):
            acc.write(f'{lab}: {k} (Google Play labels only: stamp.source, stamp.type, derived.apk.id)\n'); continue
        where = 'only in official' if k not in b else 'only in built' if k not in a else 'differs'
        cnt.write(f'{lab}: {k} {where}\n'); nc += 1
    print(f'{lab}|{nc}|{fsha(off)}|{fsha(bui)}')
open('cmp/so.txt', 'w').write(''.join(f'{s}\n' for s in sorted(so)))
EOF
ws_track_container "flash-${WS_RUN_ID}-cmp"
# shellcheck disable=SC2046
summary="$(ws_ctr run --rm --name "flash-${WS_RUN_ID}-cmp" --platform "$PLATFORM" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w \
  --entrypoint python3 "$TOOLS_IMG" cmp.py)" || nov "Comparison failed."
while IFS='|' read -r lab nc oh bh; do
  [[ -n "$lab" ]] || continue
  LABELS+=("$lab") NCOUNT+=("$nc") OFF_HASH+=("$oh") BUILT_HASH+=("$bh"); COUNTED=$((COUNTED + nc))
  ws_info "${lab}: ${nc} differing"
done <<< "$summary"
[[ "${#LABELS[@]}" -eq "$n" ]] || nov "Comparison returned ${#LABELS[@]} result(s) for ${n} APKs."
ws_diff_preview "${W}/cmp/counted.txt"
# D6: a resources.arsc that differs is shown decoded (apktool), line by line.
for o in "${W}"/cmp/dec/*_o; do
  [[ -d "$o/res" && -d "${o%_o}_b/res" ]] && diff -r "$o/res" "${o%_o}_b/res" | grep -E '^[<>]' | sed -E "s/^< +/official /; s/^> +/built /; s|^|${o##*/}: |" >> "${W}/cmp/res-diff.txt" || true
done
ws_diff_preview "${W}/cmp/res-diff.txt"
# C11: native libraries in the official APK(s) that no CMake target of this build linked.
PREBUILT="$(grep -vxF -f "${W}/built/from-source.txt" "${W}/cmp/so.txt" 2>/dev/null | paste -sd' ' - || true)"
[[ -s "${W}/cmp/so.txt" ]] && ws_info "C11: prebuilt native libraries, not rebuilt from source: ${PREBUILT:-none}"

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(wc -l < "${W}/cmp/accepted.txt" || true)"
results "$verdict"
if [[ "$MODE" == play ]]; then how="fastlane's beta lane rebuilt (yarn install --frozen-lockfile, ./gradlew bundleRelease); every given split rendered with bundletool 1.18.3 and paired by its split attribute"
else how="android-deploy.yml's APK step rebuilt (yarn install --frozen-lockfile, ./gradlew assembleRelease), app-${ARCH}-release.apk"; fi
ws_write_yaml "$verdict" "Flash ${VERSION} (${VCODE}) ${SRC} vs ${REV_HOW}, commit ${COMMIT}.${TREE_NOTE:+ ${TREE_NOTE}}${GH_NOTE:+ ${GH_NOTE}}
Build: ${how}; the runner's paths, Node 24.23.0, Zulu JDK 17.0.20.1. Read from the official APK, where they are public string resources, and written as android-deploy.yml does: .env (react-native-config, keys checked against upstream's @env declaration: ${ENV_KEYS}); google-services.json (${GS_NAMES}). gradle.properties from the workflow, its secrets and the keystore replaced by a throwaway key (signature only).
Not rebuilt from source (C11): prebuilt native libraries ${PREBUILT:-none}.
Compared: every ZIP entry by SHA-256 of its content. Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -gt 0 ]] && echo ": $(cut -d' ' -f2- "${W}/cmp/counted.txt" | head -n5 | paste -sd';' -)")$([[ -s "${W}/cmp/res-diff.txt" ]] && echo ". Decoded resources: $(head -n4 "${W}/cmp/res-diff.txt" | sed 's/^[^:]*: //' | paste -sd' ' -)"). Accepted (WS #574): ${n_acc// /} (root META-INF signing files, official only; Google Play SourceStamp and manifest labels; resources.arsc when the apktool-decoded res/ trees match)." "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
