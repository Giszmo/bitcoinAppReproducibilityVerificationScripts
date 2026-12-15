#!/usr/bin/env bash
# leather-v0.2.1_build.sh - Leather (io.leather.mobilewallet) Android reproducible build verification
# Version:          v0.2.1
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-15
# Organization:     WalletScrutiny.com
# App ID:           io.leather.mobilewallet
# Project:          https://github.com/leather-io/mono (apps/mobile)
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official Google Play split set (GitHub releases carry no APK); find the source commit;
#   clone it in a container; build the way upstream's .github/workflows/mobile:deploy-production.yml does
#   (pnpm install --ignore-scripts, panda-preset, pnpm -w build:mobile, expo prebuild --clean, versionCode,
#   gradlew bundleRelease -PunsignedRelease=true); render the AAB with bundletool; compare every ZIP entry.
#   Source commit: upstream releases by hand from branch dev, not from the tag. So the script takes the
#   newest successful public run of that workflow whose app.config.ts declares the version, or --commit.
#   It never falls back to the tag on its own.
#   Library ws-rb-core (#1023); build-lock.json with Gradle and pnpm rows (#1000, #1045).
# Changelog: script-notes/android/io.leather.mobilewallet/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs, or no verdict (then no YAML, #1036); 2 invalid input; 130 stopped.

SCRIPT_NAME="leather-v0.2.1_build.sh"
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

APP_ID="io.leather.mobilewallet"
REPO_URL="https://github.com/leather-io/mono.git"
RAW_URL="https://raw.githubusercontent.com/leather-io/mono"
WORKFLOW="mobile:deploy-production.yml"
RUNS_URL="https://api.github.com/repos/leather-io/mono/actions/workflows/${WORKFLOW}/runs?status=success&per_page=100"
TAG_PREFIX="@leather.io/mobile-v"
# Probe and clone image (aapt/apksigner in build-tools 29.0.3, git, unzip), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# Versions read in the public log of upstream's 2.118.0 release run (47881515006, 2026-12-07): node
# 22.23.5; Temurin "17.0.21+2" (the only 17.0.21 release with build 2 is 17.0.21.1+2); NDK 27.1.12297006
# and CMake 3.22.1 installed by Gradle. Build-tools and platform are React Native 0.88.1's defaults.
NODE_PIN="docker.io/library/node:22.23.5-bookworm@sha256:452a97b71465cc1dfb61eddf8e5f3b6f156bab7de21f37d25d8a61eaccc24844"
JDK_URL="https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_x64_linux_hotspot_17.0.21.1_2.tar.gz"
JDK_SHA256="0b0ac5eab6db6abaec68c9913bcddb31321e5da411c45073d520d9c125e6f7b4"
CT_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
CT_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
# ws-buildlock 0.4.0 (#1045: records pnpm packages too).
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"
# Expo SDK 58's template runs Gradle 9.4.1 but ships the wrapper jar of 9.3.1: both are checked.
GW_ALSO="9.3.1"
BUILD_TOOLS="37.0.0" NDK="27.1.12297006" SDK_PLATFORM="37.0"
# Upstream's build places (GitHub's runner). CMake and Gradle write these paths into native libraries.
BHOME=/home/runner BPATH=/home/runner/work/mono/mono SDK_DIR=/usr/local/lib/android/sdk
PLATFORM="linux/amd64"

VERSION="" BINARY="" ARCH="" COMMIT_ARG="" DOTENV="" W="" TAG="" COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
MINSDK="" ABIS="" COUNTED=0 BG_PID="" SRC="" BUILD_LOCK_FILE="" WRAPPER_NOTE="" PAIRIP_NOTE="" REV_NOTE=""
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML, exit 1
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: ${SCRIPT_NAME} --binary <dir> [--version <v>] [--arch <abi>] [--commit <sha>] [--dotenv <file>] [--type <t>]
  --binary, --apk  directory with the Google Play split set (base.apk + split_config.*.apk). Required:
                   Leather publishes no APK outside Google Play
  --version        release version; must match base.apk. Read from base.apk when omitted
  --arch           checked against the split set's ABI
  --commit         build this full 40-hex commit instead of looking up upstream's release run
  --dotenv         file with the EXPO_PUBLIC_* values upstream writes to apps/mobile/.env; without it the
                   build has none, and the JavaScript bundle is not expected to match
  --type           accepted for ABS compatibility; unused
  --help
GITHUB_TOKEN (optional) is used for the release-run lookup only.
Exit codes: 0 reproducible, 1 not_reproducible/ftbfs or no verdict (no YAML), 2 invalid parameters
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --commit)       ws_require_value "$1" "${2:-}"; COMMIT_ARG="$2"; shift 2 ;;
    --dotenv)       ws_require_value "$1" "${2:-}"; DOTENV="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" ]] || inv "--binary is required: Leather publishes no APK outside Google Play. Pass the directory of Play splits."
[[ -d "$BINARY" ]] || inv "--binary must be the directory of Play splits: ${BINARY}"
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Unsupported version string: ${VERSION}"
[[ -z "$COMMIT_ARG" || "$COMMIT_ARG" =~ ^[0-9a-f]{40}$ ]] || inv "--commit must be a full 40-character lowercase commit hash."
[[ -z "$DOTENV" || -f "$DOTENV" ]] || inv "--dotenv file not found: ${DOTENV}"
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86|x86_64) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
BINARY="$(realpath "$BINARY")"
[[ -f "${BINARY}/base.apk" ]] || inv "No base.apk in ${BINARY}."
OFFICIAL=("${BINARY}/base.apk")
while IFS= read -r f; do
  case "${f##*/}" in base.apk) ;; split_config.*.apk) OFFICIAL+=("$f") ;;
    *) inv "${f##*/} is not a Play split (base.apk, split_config.*.apk)." ;; esac
done < <(find "$BINARY" -maxdepth 1 -type f -name '*.apk' | sort)
[[ "${#OFFICIAL[@]}" -gt 1 ]] || inv "No split_config.*.apk next to base.apk: pass the whole Play split set."

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
WS_CHOWN_IMAGE="$WS_IMG"
TOOLS_IMG="localhost/ws-leather-tools:${WS_RUN_ID}"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1$([[ "$1" != https://api.github.com/* ]] || echo " (without GITHUB_TOKEN, GitHub allows 60 calls an hour)")"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
  [[ -z "$W" ]] || echo "$(ws_sha256 "$2")  $1" >> "${W}/downloads.txt"   # #1000: every download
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
  local n="leather-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus pnpm/npm/node network errors as infrastructure and
# TypeScript/Babel/Metro/CMake/Kotlin errors as source errors.
failure_kind() {
  local k; k="$(ws_gradle_failure_kind "$1")"
  if [[ "$k" == unknown ]]; then
    if grep -qE 'ETIMEDOUT|ECONNRESET|ECONNREFUSED|ENOTFOUND|EAI_AGAIN|ESOCKETTIMEDOUT|getaddrinfo|socket hang up|trouble with your network|Request failed "[45][0-9][0-9]|E5[0-9][0-9] |Could not (resolve|GET|download)|fetch failed|npm (ERR|error) network|ERR_PNPM_[A-Z_]*FETCH|ERR_SOCKET_TIMEOUT|Error when performing the request' "$1" 2>/dev/null; then k="infra: network error"
    elif grep -qE 'SyntaxError: |Unable to resolve module|error TS[0-9]+:|CMake Error|^e: file:|\.(c|cc|cpp|h|hpp|kt|java):[0-9]+:([0-9]+:)? error: ' "$1" 2>/dev/null; then k=source; fi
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
  local out  # mounts the one APK only, never its folder
  out="$(ws_ctr run --rm -v "$(readlink -f "$1"):/a/x.apk:ro" --entrypoint sh "$WS_IMG" -c "$PROBE_SH" sh /a/x.apk)" \
    || nov "Could not run the APK probe container (${WS_IMG})."
  printf '%s\n' "$out" | tail -n1
}

ws_section "PREPARATION"
# Every official APK: package checked first (D2); base.apk gives the version.
declare -A SPLIT_OF=()
for f in "${OFFICIAL[@]}"; do
  IFS='|' read -r pkg vn vc sp abi min sg < <(probe "$f") || true
  [[ -n "$pkg" ]] || nov "Could not read the manifest of ${f##*/}."
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
  SPLIT_OF["$f"]="${sp#config.}"
  if [[ "$f" == "${OFFICIAL[0]}" ]]; then
    [[ -z "$sp" ]] || inv "${f##*/} declares split '${sp}': not a base APK."
    VNAME="$vn" VCODE="$vc" ABIS="$abi" MINSDK="$min" SIGNER="$sg"
    APP_HASH="$(ws_sha256 "$f")"
  else
    [[ "$vc" == "$VCODE" ]] || inv "${f##*/} is versionCode ${vc}, base.apk ${VCODE}: not one split set."
    [[ "$sg" == "$SIGNER" ]] || inv "${f##*/} is signed by ${sg:-?}, base.apk by ${SIGNER:-?}: not one split set."
    [[ -z "$abi" ]] || ABIS="${ABIS:+$ABIS,}$abi"
  fi
done
[[ "$VNAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from base.apk."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match base.apk (${VNAME})."
VERSION="$VNAME" TAG="${TAG_PREFIX}${VNAME}" n="${#OFFICIAL[@]}"
[[ "$ABIS" == x86_64 ]] || ABIS="${ABIS//_/-}"
[[ -n "$ABIS" && "$ABIS" != *,* ]] || inv "The split set holds native code for '${ABIS:-none}', not one ABI."
[[ -z "$ARCH" || "$ARCH" == "$ABIS" ]] || inv "--arch ${ARCH} but the split set is ${ABIS}."
ARCH="$ABIS" SRC="Google Play split set (${n} APKs, ${ABIS})"
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), minSdk ${MINSDK}, signer ${SIGNER:-unknown}"

ws_workspace leather "$VERSION" "$ARCH"; W="$WS_WORKDIR"
mkdir -p "${W}/official" "${W}/built" "${W}/cmp" "${W}/tools" "${W}/build-lock" "${W}/gradle" "${W}/runs"
for f in "${OFFICIAL[@]}"; do cp "$f" "${W}/official/${f##*/}" || nov "Could not copy ${f##*/} into the workspace."; done

ws_section "SOURCE (upstream's release run, then a clone in a container)"
cfg_version() { sed -n "s/^const version = '\([^']*\)'.*/\1/p" "$1" | head -n1; }
if [[ -n "$COMMIT_ARG" ]]; then
  COMMIT="$COMMIT_ARG" REV_NOTE="--commit"
else
  fetch "$RUNS_URL" "${W}/runs/runs.json"
  mapfile -t shas < <(tr -d ' \n' < "${W}/runs/runs.json" | grep -oE '"head_sha":"[0-9a-f]{40}"' | cut -d'"' -f4 | awk '!s[$0]++' || true)
  [[ "${#shas[@]}" -gt 0 ]] || nov "GitHub lists no successful ${WORKFLOW} run: cannot tell which commit was released. Pass --commit."
  found=()
  for s in "${shas[@]}"; do
    fetch "${RAW_URL}/${s}/apps/mobile/app.config.ts" "${W}/runs/${s}.ts"
    [[ "$(cfg_version "${W}/runs/${s}.ts")" != "$VERSION" ]] || found+=("$s")
    [[ "${#found[@]}" -eq 0 || "$(cfg_version "${W}/runs/${s}.ts")" == "$VERSION" ]] || break  # older versions follow
  done
  [[ "${#found[@]}" -gt 0 ]] || nov "None of the ${#shas[@]} commits with a successful ${WORKFLOW} run declares ${VERSION}. The anonymous list can be out of date: set GITHUB_TOKEN, or pass --commit."
  COMMIT="${found[0]}" REV_NOTE="newest successful ${WORKFLOW} run that declares ${VERSION}"
  [[ "${#found[@]}" -eq 1 ]] || REV_NOTE+="; ${#found[@]} such runs on different commits"
fi
ws_info "Source commit: ${COMMIT} (${REV_NOTE})"
rc=0
ctr clone "${W}/clone.log" -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$WS_IMG" -c '
  set -eu
  t="$(git ls-remote --tags "$2" "refs/tags/$1" "refs/tags/$1^{}")" || exit 10
  tc="$(printf "%s\n" "$t" | awk "/\\^\\{\\}\$/ {print \$1}")"; [ -n "$tc" ] || tc="$(printf "%s\n" "$t" | awk "NR==1 {print \$1}")"
  mkdir src && cd src && git init -q && git remote add origin "$2"
  git fetch -q --depth 1 origin "$3" || exit 10
  git checkout -q FETCH_HEAD; git rev-parse HEAD > ../commit.txt
  { if [ -z "$tc" ]; then echo "Tag $1: does not exist upstream."
    else
      git fetch -q --depth 1 origin "refs/tags/$1:refs/tags/$1" || exit 10
      ty="$(git cat-file -t "refs/tags/$1")"
      echo "Tag $1 ($([ "$ty" = tag ] && echo annotated || echo "lightweight, cannot carry a signature")) -> ${tc}."
      if [ "$tc" = "$3" ]; then echo "The tag is the built commit."
      else echo "The tag is NOT the built commit. Under apps/mobile and packages:$(git diff --shortstat "$tc" HEAD -- apps/mobile packages | grep . || echo " no difference")."; fi
      [ "$ty" != tag ] || { git cat-file -p "refs/tags/$1" | grep -q "BEGIN PGP SIGNATURE" && echo "Tag signature: present, not verified (no keyring)." || echo "Tag signature: none."; }
    fi
    git cat-file -p HEAD | grep -qE "^gpgsig(-sha256)? " && echo "Commit signature: present, not verified (no keyring)." || echo "Commit signature: none."
  } > ../tag.txt
' sh "$TAG" "$REPO_URL" "$COMMIT" || rc=$?
[[ "$rc" -eq 0 ]] || nov "The clone failed (exit ${rc}, see ${W}/clone.log)."
[[ "$(cat "${W}/commit.txt" 2>/dev/null || true)" == "$COMMIT" ]] || nov "The clone is not at ${COMMIT}."
S="${W}/src"
got="$(cfg_version "${S}/apps/mobile/app.config.ts" 2>/dev/null || true)"
[[ "$got" == "$VERSION" ]] || inv "Commit ${COMMIT} declares version '${got:-?}' in apps/mobile/app.config.ts, not ${VERSION}."
# The script copies upstream's recipe; a commit that changes it needs a new script, not a guess.
for chk in ".github/workflows/${WORKFLOW}|distribution: temurin" ".github/workflows/${WORKFLOW}|java-version: '17'" \
  ".github/workflows/${WORKFLOW}|run: pnpm -w build:mobile" ".github/workflows/${WORKFLOW}|run: pnpm expo:prebuild" \
  ".github/workflows/${WORKFLOW}|bundle exec fastlane android build_android_aab" \
  ".github/actions/provision/action.yml|default: '22'" ".github/actions/provision/action.yml|run: pnpm install --ignore-scripts" \
  ".github/actions/provision/action.yml|run: pnpm turbo run build --filter=\"@leather.io/panda-preset\"" \
  "apps/mobile/fastlane/android/fastlane/Fastfile|task: \"bundle\"" "apps/mobile/fastlane/android/fastlane/Fastfile|\"unsignedRelease\" => \"true\"" \
  "apps/mobile/package.json|\"expo:prebuild\": \"expo prebuild --clean\"" "package.json|\"packageManager\": \"pnpm@"; do
  grep -qF -- "${chk#*|}" "${S}/${chk%%|*}" 2>/dev/null || nov "${chk%%|*} at ${COMMIT} does not say '${chk#*|}': update the script."
done
[[ -f "${S}/pnpm-lock.yaml" && ! -d "${S}/apps/mobile/android" ]] || nov "${COMMIT} is not a pnpm project without apps/mobile/android: update the script."
ws_ok "Commit ${COMMIT}"
cat "${W}/tag.txt"

ws_section "TOOLS IMAGE (node by digest; JDK 17, cmdline-tools, apktool, bundletool by sha256)"
GITHUB_TOKEN="" fetch "$APKTOOL_URL" "${W}/tools/apktool.jar" "$APKTOOL_SHA256"  # public tools: no token
GITHUB_TOKEN="" fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
cat > "${W}/tools/Containerfile" <<EOF
FROM ${NODE_PIN}
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl ca-certificates python3 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/jdk.tgz "${JDK_URL}" && echo "${JDK_SHA256}  /tmp/jdk.tgz" | sha256sum -c - \\
 && mkdir -p /opt/jdk17 && tar -xzf /tmp/jdk.tgz -C /opt/jdk17 --strip-components=1 && rm /tmp/jdk.tgz
ENV JAVA_HOME=/opt/jdk17 ANDROID_HOME=${SDK_DIR} ANDROID_SDK_ROOT=${SDK_DIR} COREPACK_ENABLE_DOWNLOAD_PROMPT=0
ENV PATH=/opt/jdk17/bin:${SDK_DIR}/cmdline-tools/latest/bin:\${PATH}
RUN mkdir -p ${SDK_DIR}/cmdline-tools && curl -fsSL -o /tmp/ct.zip "${CT_URL}" && echo "${CT_SHA256}  /tmp/ct.zip" | sha256sum -c - \\
 && unzip -q /tmp/ct.zip -d ${SDK_DIR}/cmdline-tools && mv ${SDK_DIR}/cmdline-tools/cmdline-tools ${SDK_DIR}/cmdline-tools/latest && rm /tmp/ct.zip
# sdkmanager checks each package against Google's index. The SDK stays writable: Gradle installs what
# else the project names (listed in the build log).
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platform-tools" "platforms;android-${SDK_PLATFORM}" "build-tools;${BUILD_TOOLS}" "build-tools;36.0.0" "ndk;${NDK}" "cmake;3.22.1" >/dev/null \\
 && chmod -R a+rwX ${SDK_DIR} && corepack enable
COPY apktool.jar bundletool.jar /opt/
EOF
ws_track_image "$TOOLS_IMG"
targs=(--platform "$PLATFORM" -t "$TOOLS_IMG" -f "${W}/tools/Containerfile"); [[ "$WS_ENGINE" != podman ]] || targs=(--format docker --layers=false "${targs[@]}")
bg_wait "${CTR[@]}" build "${targs[@]}" "${W}/tools" || nov "Tools image build failed (network or registry?); see the output above."

how="pnpm install --ignore-scripts, panda-preset, pnpm -w build:mobile, expo prebuild --clean, gradlew bundleRelease -PunsignedRelease=true in ${BPATH}/apps/mobile, versionCode ${VCODE}, bundletool 1.18.3 (every split the given set holds)"
ENV_NOTE="No apps/mobile/.env: upstream's EXPO_PUBLIC_* values are not in the repository, so assets/index.android.bundle is not expected to match."
DOT=()
if [[ -n "$DOTENV" ]]; then
  DOT=(-v "$(realpath "$DOTENV"):/dotenv:ro")
  ENV_NOTE="apps/mobile/.env supplied with --dotenv (names: $(sed -n 's/^\([A-Z_0-9]*\)=.*/\1/p' "$DOTENV" | paste -sd, -))."
fi
ws_section "BUILD (${how})"
ws_info "$ENV_NOTE"
# No token enters this container. Sentry upload is off (it needs upstream's token).
rc=0
ctr build "${W}/build.log" -e HOME="$BHOME" -e GRADLE_USER_HOME="${BHOME}/.gradle" -e "VC=${VCODE}" -e "VNAME=${VNAME}" \
  -e CI=true -e GITHUB_ACTIONS=true -e PROVISION_MOBILE=true -e EXPO_NO_TELEMETRY=1 -e TURBO_TELEMETRY_DISABLED=1 -e SENTRY_DISABLE_AUTO_UPLOAD=true \
  "${DOT[@]}" -v "${S}:${BPATH}" -v "${W}/gradle:${BHOME}/.gradle" -v "${W}/built:/out" -w "$BPATH" --entrypoint bash "$TOOLS_IMG" -c '
  set -eu
  echo "node $(node --version), pnpm $(pnpm --version), $(java -version 2>&1 | head -n1)"
  pnpm install --ignore-scripts || exit 31
  pnpm turbo run build --filter="@leather.io/panda-preset" || exit 32
  pnpm -w build:mobile || exit 32
  cd apps/mobile
  pnpm expo:prebuild || exit 33
  [ ! -f /dotenv ] || cp /dotenv .env   # upstream: fastlane writes it here, after prebuild
  # fastlane build_android_aab: versionCode = highest on the Play internal track + 1.
  sed -i -E "s/^([[:space:]]+)versionCode [0-9]+$/\1versionCode ${VC}/" android/app/build.gradle
  grep -qE "^ *versionCode ${VC}\$" android/app/build.gradle && grep -qE "^ *versionName \"${VNAME}\"\$" android/app/build.gradle || exit 35
  android/gradlew bundleRelease -p android/ -PunsignedRelease=true --no-daemon 2>&1 | tee /out/gradle.log | grep --line-buffered -vE "^[[:space:]]+at |^[[:space:]]*$"
  s="${PIPESTATUS[*]}"; set -- $s; [ "$2" = 0 ] || exit 90; [ "$1" = 0 ] || exit 34
  cp android/app/build/outputs/bundle/release/app-release.aab /out/app-release.aab
  sed -n "s/^distributionUrl=.*gradle-\([0-9.]*\)-[a-z]*\.zip$/\1/p" android/gradle/wrapper/gradle-wrapper.properties > /out/gradle-version.txt
  echo "SDK after the build: $(cd "$ANDROID_HOME" && ls -d build-tools/* platforms/* ndk/* cmake/* 2>/dev/null | paste -sd" " -)"' || rc=$?
ftbfs_note=""
if [[ "$rc" -ne 0 ]]; then
  [[ "$rc" -ne 90 && "$rc" -lt 125 ]] || nov "Build exited ${rc} (log not written, container not started, killed or stopped); no verdict."
  [[ "$rc" -ne 35 ]] || nov "The prebuild output changed shape (version lines in build.gradle): update the script."
  kind="$(failure_kind "${W}/build.log")"
  [[ "$kind" == source ]] || nov "Build failed (exit ${rc}, ${kind}); not a source error, no verdict. Log: ${W}/build.log"
  ws_error "The build reports a source error at ${COMMIT}."
  ftbfs_note="Leather ${VERSION} (${SRC}): the build (${how}) failed at commit ${COMMIT} (${REV_NOTE}) with a compiler or bundler error. ${ENV_NOTE} Log: build.log"
fi

# The accepted differences, one line per kind with the APKs it was found in.
accepted() { awk '{i = index($0, ": "); a = substr($0, 1, i - 1); k = substr($0, i + 2); if (!(k in f)) o[++n] = k; f[k] = f[k] (f[k] ? ", " : "") a} END {for (j = 1; j <= n; j++) print o[j] ": " f[o[j]]}' "${W}/cmp/accepted.txt"; }

results() {
  local i d=""
  if [[ "$1" == ftbfs ]]; then d="(no build to compare: $2)"$'\n'
  else
    for i in "${!LABELS[@]}"; do d+="${LABELS[$i]}: ${NCOUNT[$i]} differing entr(ies)"$'\n'; done
    if [[ "$COUNTED" -gt 0 ]]; then
      d+=$'\n'"Differing entries (first 5 of ${COUNTED}; full list: ${W}/cmp/counted.txt):"$'\n'
      d+="$(head -n5 "${W}/cmp/counted.txt" | sed 's/^/  /')"$'\n'
    fi
    [[ ! -s "${W}/cmp/accepted.txt" ]] || d+=$'\n'"Accepted differences, excluded from the verdict: $(wc -l < "${W}/cmp/accepted.txt")"$'\n'"$(accepted | sed 's/^/  /')"$'\n'
  fi
  d+=$'\n'"Revision, tag (and its signature):"$'\n'
  if [[ -s "${W}/tag.txt" ]]; then d+="$(cat "${W}/tag.txt")"; else d+="Tag: ${TAG:-unknown}"; fi
  d+=$'\n'"Source commit chosen by: ${REV_NOTE}"$'\n'"${ENV_NOTE}"
  [[ -z "$PAIRIP_NOTE" ]] || d+=$'\n'"$PAIRIP_NOTE"
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "${VNAME:-$VERSION}" "${VCODE:-unknown}" "$1" "${APP_HASH:-unknown}" "${COMMIT:-unknown}" "$d"
  echo ""
  echo "appHash is the ${SRC}'s base.apk as provided (publish this one); the hashes below are labelled."
  for i in "${!LABELS[@]}"; do echo "  ${LABELS[$i]}: official ${OFF_HASH[$i]}"; echo "  ${LABELS[$i]}: built    ${BUILT_HASH[$i]}"; done
  [[ -z "$WRAPPER_NOTE" ]] || echo "  ${WRAPPER_NOTE}"
  [[ -z "${BUILD_LOCK_FILE:-}" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
if [[ -n "$ftbfs_note" ]]; then
  results ftbfs "source error at ${COMMIT}"
  ws_write_yaml ftbfs "$ftbfs_note"
  exit 1
fi

ws_section "BUILD RECORD (ws-buildlock 0.4.0, verdict unaffected)"
BL_SH="${W}/tools/ws-buildlock.sh"; bl_rc=0
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  ctr lock "${W}/build-lock.log" --user 0 -v "${W}/build-lock:/build-lock" -v "${BL_SH}:/ws-buildlock.sh:ro" -v "${W}/gradle:/g:ro" \
    -v "${S}:/src:ro" --entrypoint bash "$TOOLS_IMG" /ws-buildlock.sh --out /build-lock --gradle-home /g --src /src \
    --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" > /dev/null || bl_rc=$?
  if [[ "$bl_rc" -eq 0 && -s "${W}/build-lock/build-lock.json" ]] && grep -q '"ecosystem": *"gradle"' "${W}/build-lock/build-lock.json"; then
    BUILD_LOCK_FILE="${W}/build-lock/build-lock.json"
    ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (sha256 $(ws_sha256 "$BUILD_LOCK_FILE"); rows: gradle $(grep -o '"ecosystem": *"gradle"' "$BUILD_LOCK_FILE" | wc -l), npm $(grep -o '"ecosystem": *"npm"' "$BUILD_LOCK_FILE" | wc -l))"
  else ws_warn "No usable build-lock.json (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi
# #1000: downloads outside the lockfiles (tools, images by digest), next to build-lock.json.
{ cat "${W}/downloads.txt"; printf 'image  %s\n' "$WS_IMG" "$CURL_IMG" "$NODE_PIN"
  printf '%s  %s\n' "$JDK_SHA256" "$JDK_URL" "$CT_SHA256" "$CT_URL"; } > "${W}/build-lock/downloads.txt" 2>/dev/null
ws_info "Downloads and images: ${W}/build-lock/downloads.txt"

# C11: the Gradle wrapper jar prebuild wrote is a build tool; check it against Gradle's published sha256.
ws_section "BUILD TOOLS (gradle-wrapper.jar vs Gradle's published sha256)"
GV="$(cat "${W}/built/gradle-version.txt" 2>/dev/null || true)" GWJ="${S}/apps/mobile/android/gradle/wrapper/gradle-wrapper.jar"
[[ "$GV" =~ ^[0-9]+(\.[0-9]+)+$ && -s "$GWJ" ]] || nov "Could not read the Gradle wrapper version or jar after prebuild."
gw_got="$(ws_sha256 "$GWJ")"
WRAPPER_NOTE="gradle-wrapper.jar (project on Gradle ${GV}): ${gw_got}, not the published sha256 of Gradle ${GV} or ${GW_ALSO}: MISMATCH"
for v in "$GV" $GW_ALSO; do
  GITHUB_TOKEN="" fetch "https://services.gradle.org/distributions/gradle-${v}-wrapper.jar.sha256" "${W}/tools/wrapper-${v}.sha256"
  [[ "$(tr -dc '0-9a-f' < "${W}/tools/wrapper-${v}.sha256")" == "$gw_got" ]] || continue
  WRAPPER_NOTE="gradle-wrapper.jar (project on Gradle ${GV}): ${gw_got}, the sha256 Gradle publishes for ${v}"; break
done
if [[ "$WRAPPER_NOTE" == *MISMATCH ]]; then ws_warn "$WRAPPER_NOTE"; else ws_ok "$WRAPPER_NOTE"; fi

[[ -s "${W}/built/app-release.aab" ]] || nov "The build exited 0 but left no app-release.aab."
: > "${W}/cmp/pairs.txt"
ws_section "RENDER (bundletool: every split the given set holds)"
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
  IFS='|' read -r pkg _ _ sp _ < <(probe "$b") || true
  [[ -n "$pkg" ]] || nov "Could not read the manifest of the built ${b##*/}."
  sp="${sp#config.}"; BUILT_OF["${sp:-base}"]="${b#"${W}"/}"
done
for f in "${OFFICIAL[@]}"; do
  c="${SPLIT_OF[$f]}"; m="${BUILT_OF[${c:-base}]:-}"
  [[ -n "$m" ]] || ws_warn "${f##*/} (split '${c:-base}'): no built counterpart, counted as a difference."
  echo "official/${f##*/}|${m}" >> "${W}/cmp/pairs.txt"
done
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
def manifest(d, strip):  # canonical XML, and the Play labels removed (official side only)
    root, gone = ET.parse(d + '/AndroidManifest.xml').getroot(), set()
    for parent in (list(root.iter()) if strip else []):
        for c in list(parent):
            k = c.get(AN + 'name')
            if c.tag == 'meta-data' and k in PLAY and PLAY[k](c.get(AN + 'value') or ''):
                parent.remove(c); gone.add(k)
    return ET.canonicalize(ET.tostring(root, encoding='unicode'), strip_text=True), gone
def moved(d):  # apktool takes uses-sdk and the version out of the manifest, into apktool.yml
    return re.findall(r'^(?:sdkInfo|versionInfo):\n(?:  .*\n)+', open(d + '/apktool.yml').read(), re.M)
def decoded_same(off, bui, k, t):  # false, or true; for a manifest the Play labels that were removed
    try:
        do, db = decode(off, f'cmp/dec/{t}_o'), decode(bui, f'cmp/dec/{t}_b')
        if k == 'resources.arsc': return res_tree(do) == res_tree(db)
        (mo, gone), (mb, _) = manifest(do, True), manifest(db, False)
        return ', '.join(sorted(gone)) if mo == mb and moved(do) == moved(db) else ''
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
        if k == 'AndroidManifest.xml' and k in a and k in b and (gone := decoded_same(off, bui, k, t)):
            acc.write(f'{lab}: {k} (Google Play labels only: {gone})\n'); continue
        where = 'only in official' if k not in b else 'only in built' if k not in a else 'differs'
        cnt.write(f'{lab}: {k} {where}\n'); nc += 1
    print(f'{lab}|{nc}|{fsha(off)}|{fsha(bui)}')
EOF
ws_track_container "leather-${WS_RUN_ID}-cmp"
summary="$(ws_ctr run --rm --name "leather-${WS_RUN_ID}-cmp" --platform "$PLATFORM" -e HOME=/tmp -v "${W}:/w" -w /w \
  --entrypoint python3 "$TOOLS_IMG" cmp.py)" || nov "Comparison failed."
while IFS='|' read -r lab nc oh bh; do
  [[ -n "$lab" ]] || continue
  LABELS+=("$lab") NCOUNT+=("$nc") OFF_HASH+=("$oh") BUILT_HASH+=("$bh"); COUNTED=$((COUNTED + nc))
  ws_info "${lab}: ${nc} differing"
done <<< "$summary"
[[ "${#LABELS[@]}" -eq "$n" ]] || nov "Comparison returned ${#LABELS[@]} result(s) for ${n} APKs."
if [[ "$WRAPPER_NOTE" == *MISMATCH ]]; then echo "build tool: $WRAPPER_NOTE" >> "${W}/cmp/counted.txt"; COUNTED=$((COUNTED + 1)); fi
ws_diff_preview "${W}/cmp/counted.txt"
# D6: a resources.arsc that differs is shown decoded (apktool), line by line.
for o in "${W}"/cmp/dec/*_o; do
  [[ -d "$o/res" && -d "${o%_o}_b/res" ]] && diff -r "$o/res" "${o%_o}_b/res" | grep -E '^[<>]' | sed -E "s/^< +/official /; s/^> +/built /; s|^|${o##*/}: |" >> "${W}/cmp/res-diff.txt" || true
done
ws_diff_preview "${W}/cmp/res-diff.txt"
# Google Play's automatic protection (pairip) can rewrite the app after upload. Only the manifest is searched for it.
if grep -qs 'com\.pairip\.' "${W}"/cmp/dec/*_o/AndroidManifest.xml; then
  PAIRIP_NOTE="The official manifest names PairIP (com.pairip.*), a protection Google Play can add after upload. It may explain manifest and dex differences; the dex contents were not inspected."
  ws_warn "$PAIRIP_NOTE"
fi

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(wc -l < "${W}/cmp/accepted.txt" || true)"
results "$verdict"
ws_write_yaml "$verdict" "Leather ${VERSION} (${VCODE}) ${SRC} vs commit ${COMMIT} (${REV_NOTE}). $(sed -n 1,2p "${W}/tag.txt" 2>/dev/null | paste -sd' ' -)
Build: ${how}. ${ENV_NOTE} versionCode from base.apk (upstream reads it from Google Play). react_native_dev_server_ip in resources.arsc is the build machine's IP and is never copied from the official APK. Sentry upload off (upstream's token). ${WRAPPER_NOTE}.${PAIRIP_NOTE:+ ${PAIRIP_NOTE}}
Compared: every ZIP entry by SHA-256 of its content. Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -gt 0 ]] && echo ": $(sed 's/^[^:]*: //' "${W}/cmp/counted.txt" | head -n30 | paste -sd';' -)")$([[ "$COUNTED" -gt 30 ]] && echo "; ...").
Accepted: ${n_acc// /}$([[ "$n_acc" -eq 0 ]] || echo ": $(accepted | paste -sd';' -)")."
[[ "$verdict" == reproducible ]] && exit 0
exit 1
