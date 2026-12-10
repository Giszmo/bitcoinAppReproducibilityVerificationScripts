#!/usr/bin/env bash
# edge-v0.4.0_build.sh - Edge Wallet (co.edgesecure.app) Android reproducible build verification
# Version:          v0.4.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-10
# Organization:     WalletScrutiny.com
# App ID:           co.edgesecure.app
# Project:          https://github.com/EdgeApp/edge-react-gui
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s); clone tag v<version> (or --commit) in a container; build as
#   upstream's scripts/deploy.ts does, with a FAKE edgeKey.json made inside the build container
#   (Edge's real key is private, EdgeApp/edge-react-gui#5647):
#   - one APK with one ABI (GitHub release APK, or Play's base.apk): gradlew assembleRelease -PabiSplits;
#   - one APK with both ABIs: gradlew bundleRelease, bundletool --mode=universal;
#   - a Play split set: gradlew bundleRelease, bundletool renders every split it holds;
#   compare every ZIP entry, write results. Library ws-rb-core (#1023); build-lock.json (#1000, #1045).
# Changelog: script-notes/android/co.edgesecure.app/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="edge-v0.4.0_build.sh"
SCRIPT_VERSION="v0.4.0"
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

APP_ID="co.edgesecure.app"
REPO_URL="https://github.com/EdgeApp/edge-react-gui.git"
API_URL="https://api.github.com/repos/EdgeApp/edge-react-gui/releases/tags"
# Probe and clone image (aapt/apksigner in build-tools 29.0.3, git, unzip), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# Upstream's Jenkinsfile: jdk '17', nodejs '22'. Node 22.22.0 (index digest; amd64 is used).
NODE_PIN="docker.io/library/node:22.22.0-bookworm@sha256:20a424ecd1d2064a44e12fe287bf3dae443aab31dc5e0c0cb6c74bef9c78911c"
JDK_URL="https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.19%2B10/OpenJDK17U-jdk_x64_linux_hotspot_17.0.19_10.tar.gz"
JDK_SHA256="d8afc263758141a66e0e3aafc321e783f7016696f4eaea067d340a269037d331"
CT_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
CT_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
# ws-buildlock 0.4.0 (#1045: records npm packages too).
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"
# android/build.gradle at v4.53.1: buildToolsVersion, ndkVersion, compileSdkVersion. The tag is checked.
BUILD_TOOLS="36.1.0" NDK="27.1.12297006" SDK_PLATFORM="36"
# Upstream gradle.properties sets -Xmx4g, which ran out of memory on 4.51.0. Heap size changes memory
# headroom only, not compiler input or output.
GRADLE_JVMARGS="-Xmx8g -XX:MaxMetaspaceSize=1g"
PLATFORM="linux/amd64"
SRC_DIR="/build/app"   # source path inside the build container (as in v0.3.0)
declare -A ABI_OFFSET=([armeabi-v7a]=1 [arm64-v8a]=2)   # android/app/build.gradle abiVersionOffsets

VERSION="" BINARY="" ARCH="" COMMIT_ARG="" MODE="" W="" TAG="" COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
MINSDK="" ABIS="" BUILD_VC="" COUNTED=0 BG_PID="" SRC="" HASHES=() BUILD_LOCK_FILE=""
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--commit <sha>] [--type <t>]
  --binary, --apk  one APK (a GitHub release APK <abi>.<versionCode>.apk, Play's base.apk, or a
                   two-ABI APK), or a Google Play split set (directory: base.apk + split_config.*.apk)
  --version        release version; read from the APK when omitted. Without --binary the GitHub
                   release APK for --arch is downloaded and checked against the release's sha256
  --arch           arm64-v8a (default) | armeabi-v7a; checked against the APK(s)
  --commit         build this full 40-hex commit instead of tag v<version>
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
    --commit)       ws_require_value "$1" "${2:-}"; COMMIT_ARG="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
[[ -z "$BINARY" || -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Unsupported version string: ${VERSION}"
[[ -z "$COMMIT_ARG" || "$COMMIT_ARG" =~ ^[0-9a-f]{40}$ ]] || inv "--commit must be a full 40-character lowercase commit hash."
case "$ARCH" in ""|arm64-v8a|armeabi-v7a) ;; *) inv "Unsupported --arch: ${ARCH} (Edge ships arm64-v8a and armeabi-v7a)" ;; esac
if [[ -d "$BINARY" ]]; then
  BINARY="$(realpath "$BINARY")"
  mapfile -t apks < <(find "$BINARY" -maxdepth 1 -type f -name '*.apk' | sort)
  if [[ -f "${BINARY}/base.apk" && "${#apks[@]}" -gt 1 ]]; then
    MODE=splits OFFICIAL=("${BINARY}/base.apk")
    for f in "${apks[@]}"; do
      case "${f##*/}" in base.apk) ;; split_config.*.apk) OFFICIAL+=("$f") ;;
        *) inv "${f##*/} is not a Play split (base.apk, split_config.*.apk); pass a single APK on its own." ;; esac
    done
  elif [[ "${#apks[@]}" -eq 1 ]]; then MODE=single OFFICIAL=("${apks[0]}")
  else inv "${BINARY} holds ${#apks[@]} APKs and no split set: give a Play split set or one APK."; fi
elif [[ -n "$BINARY" ]]; then
  MODE=single OFFICIAL=("$(realpath "$BINARY")")
  [[ "${BINARY##*/}" != split_config.* ]] || inv "${BINARY##*/} is a config split: pass the whole split directory."
fi

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
WS_CHOWN_IMAGE="$WS_IMG"
TOOLS_IMG="localhost/ws-edge-tools:${WS_RUN_ID}"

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
  local n="edge-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus npm/node network errors as infrastructure and
# TypeScript/Babel/Metro/CMake errors as source errors.
failure_kind() {
  local k; k="$(ws_gradle_failure_kind "$1")"
  if [[ "$k" == unknown ]]; then
    if grep -qE 'ETIMEDOUT|ECONNRESET|ENOTFOUND|EAI_AGAIN|getaddrinfo|socket hang up|E5[0-9][0-9] |Could not (resolve|GET|download)|fetch failed|npm (ERR|error) network' "$1" 2>/dev/null; then k="infra: network error"
    elif grep -qE 'SyntaxError: |Unable to resolve module|error TS[0-9]+:|CMake Error|\.(c|cc|cpp|h|hpp):[0-9]+:[0-9]+: error: ' "$1" 2>/dev/null; then k=source; fi
  fi
  echo "$k"
}

read -r -d '' PROBE_SH <<'EOF' || true
A=/opt/android-sdk/build-tools/29.0.3
b="$($A/aapt dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(unzip -Z1 "$1" 2>/dev/null | sed -n 's|^lib/\([^/]*\)/.*|\1|p' | sort -u | paste -sd, -)"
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
  MODE=single ARCH="${ARCH:-arm64-v8a}"
  ws_workspace edge "$VERSION" "$ARCH"; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  # Release assets since 4.52: <abi>.<versionCode>.apk (and an Edge.<version> universal file).
  fetch "${API_URL}/v${VERSION}" "${W}/release.json"
  rel="$(tr -d ' \n' < "${W}/release.json" | sed 's/{"url":"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | grep -E "\"name\":\"${ARCH}\\.[0-9]+\\.apk\"" || true)"
  [[ "$(printf '%s' "$rel" | grep -c . || true)" -eq 1 ]] || nov "Release v${VERSION} has no single ${ARCH}.<versionCode>.apk asset."
  want="$(printf '%s' "$rel" | grep -oE '"digest":"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' || true)"
  url="$(printf '%s' "$rel" | grep -oE '"browser_download_url":"https://github\.com/[^"]+\.apk"' | cut -d'"' -f4)"
  [[ -n "$want" && -n "$url" ]] || nov "Release v${VERSION} publishes no sha256 for ${url##*/}."
  ws_info "Downloading ${url##*/} (published sha256 ${want})..."
  fetch "$url" "${W}/official/${url##*/}" "$want"
  OFFICIAL=("${W}/official/${url##*/}") HASHES=("$want")
fi

# Every official APK: package checked first (D2); base.apk (or the single APK) gives the version.
declare -A SPLIT_OF=()
for f in "${OFFICIAL[@]}"; do
  IFS='|' read -r pkg vn vc sp abi min sg < <(probe "$f") || true
  [[ -n "$pkg" ]] || nov "Could not read the manifest of ${f##*/}."
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
  SPLIT_OF["$f"]="${sp#config.}"
  if [[ "$f" == "${OFFICIAL[0]}" ]]; then
    [[ -z "$sp" ]] || inv "${f##*/} declares split '${sp}': pass the whole Play split directory."
    VNAME="$vn" VCODE="$vc" ABIS="$abi" MINSDK="$min" SIGNER="$sg"
    APP_HASH="$(ws_sha256 "$f")"
  else
    [[ "$vc" == "$VCODE" ]] || inv "${f##*/} is versionCode ${vc}, base.apk ${VCODE}: not one split set."
    [[ "$sg" == "$SIGNER" ]] || inv "${f##*/} is signed by ${sg:-?}, base.apk by ${SIGNER:-?}: not one split set."
    [[ -z "$abi" ]] || ABIS="${ABIS:+$ABIS,}$abi"
  fi
done
[[ "$VNAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from ${OFFICIAL[0]##*/}."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$VNAME" TAG="v${VNAME}" BUILD_VC="$VCODE"
# D3: Edge's per-ABI APK carries one ABI; its versionCode is the build number plus the ABI offset,
# and the build must use the plain build number (Gradle adds the offset back).
if [[ "$MODE" == single ]]; then
  case "$ABIS" in
    arm64-v8a|armeabi-v7a)
      MODE=abisplit BUILD_VC=$((VCODE - ABI_OFFSET[$ABIS]))
      SRC="single APK, one ABI (${ABIS})" ;;
    arm64-v8a,armeabi-v7a|armeabi-v7a,arm64-v8a)
      MODE=universal SRC="single APK, both ABIs (universal)" ;;
    *) inv "${OFFICIAL[0]##*/} holds native code for '${ABIS:-none}': Edge ships arm64-v8a and armeabi-v7a." ;;
  esac
else
  [[ -n "$ABIS" && "$ABIS" != *,* ]] || inv "The split set holds native code for '${ABIS:-none}', not one ABI."
  ABIS="${ABIS//_/-}" SRC="Google Play split set (${#OFFICIAL[@]} APKs)"
fi
[[ -z "$ARCH" || "$MODE" == universal || "$ARCH" == "$ABIS" ]] || inv "--arch ${ARCH} but the given APK(s) are ${ABIS}."
[[ "$MODE" == universal ]] || ARCH="$ABIS"
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), build versionCode ${BUILD_VC}, minSdk ${MINSDK}, signer ${SIGNER:-unknown}"

[[ -n "$W" ]] || { ws_workspace edge "$VERSION" "$MODE-${ARCH:-all}"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp" "${W}/tools" "${W}/build-lock" "${W}/gradle"
n=0; for f in "${OFFICIAL[@]}"; do
  [[ "$f" -ef "${W}/official/${f##*/}" ]] || cp "$f" "${W}/official/${f##*/}"; n=$((n + 1))
done

ws_section "SOURCE (clone in a container)"
rc=0
# Tag v<version>, or --commit as an explicit override; never a silent fallback.
ctr clone "${W}/clone.log" -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$WS_IMG" -c '
  set -eu
  t="$(git ls-remote --tags "$2" "refs/tags/$1" "refs/tags/$1^{}")" || exit 10
  tc="$(printf "%s\n" "$t" | awk "/\\^\\{\\}\$/ {print \$1}")"; [ -n "$tc" ] || tc="$(printf "%s\n" "$t" | awk "NR==1 {print \$1}")"
  ref="${3:-$tc}"; [ -n "$ref" ] || exit 20
  mkdir src && cd src && git init -q && git remote add origin "$2"
  git fetch -q --depth 1 origin "$ref" || exit 10
  git checkout -q FETCH_HEAD; git rev-parse HEAD > ../commit.txt
  { if [ -z "$tc" ]; then echo "No tag $1 upstream; built --commit $3."
    else
      git fetch -q --depth 1 origin "refs/tags/$1:refs/tags/$1" || exit 10
      ty="$(git cat-file -t "refs/tags/$1")"
      echo "Tag $1 ($([ "$ty" = tag ] && echo annotated || echo "lightweight, cannot carry a signature")) -> ${tc}$([ -n "$3" ] && echo "; built --commit $3 (override)")."
      [ "$ty" != tag ] || { git cat-file -p "refs/tags/$1" | grep -q "BEGIN PGP SIGNATURE" && echo "Tag signature: present, not verified (no keyring)." || echo "Tag signature: none."; }
    fi
    git cat-file -p HEAD | grep -qE "^gpgsig(-sha256)? " && echo "Commit signature: present, not verified (no keyring)." || echo "Commit signature: none."
  } > ../tag.txt
' sh "$TAG" "$REPO_URL" "$COMMIT_ARG" || rc=$?
[[ "$rc" -ne 20 ]] || inv "No tag ${TAG} in ${REPO_URL}. Pass --commit <sha> to build a specific commit."
[[ "$rc" -eq 0 ]] || nov "The clone failed (exit ${rc}, see ${W}/clone.log)."
COMMIT="$(cat "${W}/commit.txt" 2>/dev/null || true)"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the commit of ${TAG}."
[[ -z "$COMMIT_ARG" || "$COMMIT" == "$COMMIT_ARG" ]] || nov "Checked out ${COMMIT}, wanted ${COMMIT_ARG}."
# The image holds what android/build.gradle asks for; a tag that asks for more needs a new script.
for v in "buildToolsVersion = \"${BUILD_TOOLS}\"" "ndkVersion = \"${NDK}\"" "compileSdkVersion = ${SDK_PLATFORM}"; do
  grep -qF "$v" "${W}/src/android/build.gradle" || nov "android/build.gradle at ${TAG} does not say ${v}: update the script."
done
grep -qE "abiVersionOffsets = \['armeabi-v7a': 1, 'arm64-v8a': 2\]" "${W}/src/android/app/build.gradle" \
  || nov "android/app/build.gradle at ${TAG} has other abiVersionOffsets: update the script."
[[ -f "${W}/src/edgeKey.example.json" ]] || ws_warn "${TAG} has no edgeKey.example.json; the fake key is written anyway."
ws_ok "Commit ${COMMIT}"
cat "${W}/tag.txt"

ws_section "TOOLS IMAGE (node 22.22.0 by digest; JDK 17, cmdline-tools, apktool, bundletool by sha256)"
fetch "$APKTOOL_URL" "${W}/tools/apktool.jar" "$APKTOOL_SHA256"
fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
cat > "${W}/tools/Containerfile" <<EOF
FROM ${NODE_PIN}
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl ca-certificates python3 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/jdk.tgz "${JDK_URL}" && echo "${JDK_SHA256}  /tmp/jdk.tgz" | sha256sum -c - \\
 && mkdir -p /opt/jdk17 && tar -xzf /tmp/jdk.tgz -C /opt/jdk17 --strip-components=1 && rm /tmp/jdk.tgz
ENV JAVA_HOME=/opt/jdk17 ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk
ENV PATH=/opt/jdk17/bin:/opt/android-sdk/cmdline-tools/latest/bin:\${PATH}
RUN mkdir -p /opt/android-sdk/cmdline-tools && curl -fsSL -o /tmp/ct.zip "${CT_URL}" && echo "${CT_SHA256}  /tmp/ct.zip" | sha256sum -c - \\
 && unzip -q /tmp/ct.zip -d /opt/android-sdk/cmdline-tools && mv /opt/android-sdk/cmdline-tools/cmdline-tools /opt/android-sdk/cmdline-tools/latest && rm /tmp/ct.zip
# sdkmanager checks each package against Google's index. The SDK stays writable: Gradle installs what
# else the project names (listed in the build log).
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platform-tools" "platforms;android-${SDK_PLATFORM}" "build-tools;${BUILD_TOOLS}" "ndk;${NDK}" "cmake;3.22.1" >/dev/null \\
 && chmod -R a+rwX /opt/android-sdk
COPY apktool.jar bundletool.jar /opt/
EOF
ws_track_image "$TOOLS_IMG"
targs=(--platform "$PLATFORM" -t "$TOOLS_IMG" -f "${W}/tools/Containerfile"); [[ "$WS_ENGINE" != podman ]] || targs=(--format docker --layers=false "${targs[@]}")
bg_wait "${CTR[@]}" build "${targs[@]}" "${W}/tools" || nov "Tools image build failed (network or registry?); see the output above."

if [[ "$MODE" == abisplit ]]; then how="gradlew assembleRelease -PabiSplits (per-ABI APK, ${ARCH}), versionCode ${BUILD_VC} + ${ABI_OFFSET[$ARCH]}"
else how="gradlew bundleRelease + bundletool 1.18.3 ($([[ "$MODE" == universal ]] && echo "--mode=universal" || echo "every split the given set holds"))"; fi
ws_section "BUILD (${how})"
# No token and no host file enters this container. The fake edgeKey.json is written here, inside it:
# the real one is Edge's private secret, and libedge_api_signer.so embeds it XOR-split with fresh
# random pads (scripts/makeApiSigner.ts), so that library differs between any two builds anyway.
rc=0
ctr build "${W}/build.log" -e HOME=/root -e GRADLE_USER_HOME=/root/.gradle -e "VNAME=${VNAME}" -e "VC=${BUILD_VC}" \
  -e "MODE=${MODE}" -e "ABI=${ARCH}" -e "JVMARGS=${GRADLE_JVMARGS}" \
  -v "${W}/src:${SRC_DIR}" -v "${W}/gradle:/root/.gradle" -v "${W}/built:/out" -w "$SRC_DIR" --entrypoint bash "$TOOLS_IMG" -c '
  set -eu
  printf "{\n  \"apiKey\": \"walletscrutiny-fake-api-key\",\n  \"apiSecret\": \"%s\"\n}\n" "$(printf "%064d" 0 | tr 0 f)" > edgeKey.json
  echo "FAKE edgeKey.json written in the container: apiKey walletscrutiny-fake-api-key, apiSecret 32 bytes of 0xff."
  pm="$(node -p "require(\"./package.json\").packageManager || \"\"")"
  case "$pm" in npm@*) npm install -g "$pm" >/dev/null || exit 31 ;; "") ;; *) echo "packageManager $pm is not npm"; exit 34 ;; esac
  echo "node $(node --version), npm $(npm --version), $(java -version 2>&1 | head -n1)"
  npm ci --no-audit --no-fund || exit 31
  npm run prepare || exit 32
  # As upstream scripts/updateVersion.ts, with the values of the official APK:
  sed -i -E "s/versionName \"[0-9.]+\"/versionName \"${VNAME}\"/; s/versionCode [0-9]+/versionCode ${VC}/" android/app/build.gradle
  grep -qE "versionCode ${VC}\$" android/app/build.gradle && grep -qF "versionName \"${VNAME}\"" android/app/build.gradle || exit 35
  cd android
  # The console drops Java stack-frame lines only (D8 prints hundreds of thousands for the Zcash SDK);
  # /out/gradle.log has everything.
  if [ "$MODE" = abisplit ]; then t="assembleRelease -PabiSplits"; else t=bundleRelease; fi
  ./gradlew $t --no-daemon "-Dorg.gradle.jvmargs=${JVMARGS}" 2>&1 | tee /out/gradle.log | grep --line-buffered -vE "^[[:space:]]+at |^[[:space:]]*$"
  s="${PIPESTATUS[*]}"; set -- $s; [ "$2" = 0 ] || exit 90; [ "$1" = 0 ] || exit 33
  if [ "$MODE" = abisplit ]; then cp "app/build/outputs/apk/release/app-${ABI}-release.apk" /out/app.apk
  else cp app/build/outputs/bundle/release/app-release.aab /out/app-release.aab; fi
  echo "SDK after the build: $(cd "$ANDROID_HOME" && ls -d build-tools/* platforms/* ndk/* cmake/* 2>/dev/null | paste -sd" " -)"' || rc=$?
ftbfs_note=""
if [[ "$rc" -ne 0 ]]; then
  [[ "$rc" -ne 90 && "$rc" -lt 128 ]] || nov "Build exited ${rc} (log not written, killed or stopped); no verdict."
  [[ "$rc" -ne 34 && "$rc" -ne 35 ]] || nov "${TAG} does not use npm, or its build.gradle version lines changed: update the script."
  kind="$(failure_kind "${W}/build.log")"
  [[ "$kind" == source ]] || nov "Build failed (exit ${rc}, ${kind}); not a source error, no verdict. Log: ${W}/build.log"
  ws_error "The build reports a source error at ${TAG}."
  ftbfs_note="Edge ${VERSION} (${SRC}): the build (${how}) failed at ${TAG}, commit ${COMMIT}, with a compiler or bundler error, using a fake edgeKey.json. Log: build.log"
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
  d+=$'\n'$'\n'"Built with a FAKE edgeKey.json (Edge's real API key is private): libedge_api_signer.so cannot match."
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "${VNAME:-$VERSION}" "${VCODE:-unknown}" "$1" "${APP_HASH:-unknown}" "${COMMIT:-unknown}" "$d"
  echo ""
  echo "appHash is the ${SRC:-official APK}'s $([[ "$MODE" == splits ]] && echo base.apk || echo APK) as provided (publish this one); the hashes below are labelled."
  for i in "${!LABELS[@]}"; do echo "  ${LABELS[$i]}: official ${OFF_HASH[$i]}"; echo "  ${LABELS[$i]}: built    ${BUILT_HASH[$i]}"; done
  [[ -z "${BUILD_LOCK_FILE:-}" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
if [[ -n "$ftbfs_note" ]]; then
  results ftbfs "source error at ${TAG}"
  ws_write_yaml ftbfs "$ftbfs_note" "${HASHES[@]}"
  exit 1
fi

ws_section "BUILD RECORD (ws-buildlock 0.4.0, verdict unaffected)"
BL_SH="${W}/tools/ws-buildlock.sh"; bl_rc=0
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  ctr lock "${W}/build-lock.log" --user 0 -v "${W}/build-lock:/build-lock" -v "${BL_SH}:/ws-buildlock.sh:ro" -v "${W}/gradle:/g:ro" \
    -v "${W}/src:/src:ro" --entrypoint bash "$TOOLS_IMG" /ws-buildlock.sh --out /build-lock --gradle-home /g --src /src \
    --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" > /dev/null || bl_rc=$?
  if [[ "$bl_rc" -eq 0 && -s "${W}/build-lock/build-lock.json" ]] && grep -q '"ecosystem": *"gradle"' "${W}/build-lock/build-lock.json"; then
    BUILD_LOCK_FILE="${W}/build-lock/build-lock.json"
    ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (sha256 $(ws_sha256 "$BUILD_LOCK_FILE"); rows: gradle $(grep -o '"ecosystem": *"gradle"' "$BUILD_LOCK_FILE" | wc -l), npm $(grep -o '"ecosystem": *"npm"' "$BUILD_LOCK_FILE" | wc -l))"
  else ws_warn "No usable build-lock.json (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

# Pairs to compare: official|built, built relative to ${W}.
: > "${W}/cmp/pairs.txt"
if [[ "$MODE" == abisplit ]]; then
  [[ -s "${W}/built/app.apk" ]] || nov "The build exited 0 but left no app-${ARCH}-release.apk."
  echo "official/${OFFICIAL[0]##*/}|built/app.apk" > "${W}/cmp/pairs.txt"
else
  [[ -s "${W}/built/app-release.aab" ]] || nov "The build exited 0 but left no app-release.aab."
  ws_section "RENDER (bundletool)"
  if [[ "$MODE" == universal ]]; then
    ctr render "${W}/built/render.log" -v "${W}/built:/b" -w /b --entrypoint bash "$TOOLS_IMG" -c '
      set -e; rm -rf r-u; mkdir r-u
      java -jar /opt/bundletool.jar build-apks --bundle=app-release.aab --output=r-u/a.apks --mode=universal \
        --aapt2="$ANDROID_HOME/build-tools/'"${BUILD_TOOLS}"'/aapt2" --overwrite
      cd r-u && unzip -q a.apks universal.apk' || nov "bundletool could not render the AAB (see ${W}/built/render.log)."
    echo "official/${OFFICIAL[0]##*/}|built/r-u/universal.apk" > "${W}/cmp/pairs.txt"
  else
    # Device spec from the set: its ABI; every language split; each density split in a run of its own
    # (xxhdpi when none); sdkVersion = base.apk's minSdkVersion (bundletool's lower bound).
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
    [[ "$MINSDK" =~ ^[0-9]+$ ]] || nov "Could not read base.apk's minSdkVersion."
    ws_info "Splits to build: ABI ${ARCH}; languages ${langs:-\"en\" (none given)}; densities${dpis:- xxhdpi (none given)}"
    declare -A DPI=([ldpi]=120 [mdpi]=160 [tvdpi]=213 [hdpi]=240 [xhdpi]=320 [xxhdpi]=480 [xxxhdpi]=640)
    for d in ${dpis:-xxhdpi}; do
      printf '{"supportedAbis":["%s"],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "$ARCH" "${langs:-\"en\"}" "${DPI[$d]}" "$MINSDK" > "${W}/built/spec-${d}.json"
      ctr render-"$d" "${W}/built/render-${d}.log" -v "${W}/built:/b" -w /b --entrypoint bash "$TOOLS_IMG" -c '
        set -e; rm -rf "r-$1"; mkdir "r-$1"
        java -jar /opt/bundletool.jar build-apks --bundle=app-release.aab --output="r-$1/a.apks" --device-spec="spec-$1.json" \
          --aapt2="$ANDROID_HOME/build-tools/$2/aapt2" --overwrite
        cd "r-$1" && unzip -q a.apks "splits/*.apk" && ls splits' sh "$d" "$BUILD_TOOLS" || nov "bundletool could not render the AAB (see ${W}/built/render-${d}.log)."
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
cnt, acc = open('cmp/counted.txt', 'w'), open('cmp/accepted.txt', 'w')
for line in open('cmp/pairs.txt'):
    off, bui = line.strip().split('|')
    lab = os.path.basename(off)
    if not bui:
        cnt.write(f'{lab}: no built counterpart\n'); print(f'{lab}|1|{fsha(off)}|none'); continue
    a, b = entries(zipfile.ZipFile(off)), entries(zipfile.ZipFile(bui))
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
EOF
ws_track_container "edge-${WS_RUN_ID}-cmp"
summary="$(ws_ctr run --rm --name "edge-${WS_RUN_ID}-cmp" --platform "$PLATFORM" -e HOME=/tmp -v "${W}:/w" -w /w \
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

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(wc -l < "${W}/cmp/accepted.txt" || true)"
results "$verdict"
signer_diff="$(grep -c 'lib/[^/]*/libedge_api_signer\.so ' "${W}/cmp/counted.txt" || true)"
ws_write_yaml "$verdict" "Edge ${VERSION} (${VCODE}) ${SRC} vs ${TAG}, commit ${COMMIT}. $(grep -m1 '^Tag ' "${W}/tag.txt" 2>/dev/null)
Build: ${how}, with a FAKE edgeKey.json made in the build container (apiKey walletscrutiny-fake-api-key, apiSecret 0xff bytes), because Edge's real key is private (github.com/EdgeApp/edge-react-gui/issues/5647). libedge_api_signer.so holds the key XOR-split with fresh random pads each build (scripts/makeApiSigner.ts), so it can never match$([[ "$signer_diff" -gt 0 ]] && echo "; it differs here" || echo "; it did not differ here"). Also not public: env.json/keys.json values, google-services.json (sample used), Sentry settings.
Compared: every ZIP entry by SHA-256 of its content. Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -gt 0 ]] && echo ": $(sed 's/^[^:]*: //' "${W}/cmp/counted.txt" | head -n30 | paste -sd';' -)")$([[ "$COUNTED" -gt 30 ]] && echo "; ...").
Accepted: ${n_acc// /} (root META-INF signing files, official only; Google Play SourceStamp and manifest labels; resources.arsc when the apktool-decoded res/ trees match)." "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
