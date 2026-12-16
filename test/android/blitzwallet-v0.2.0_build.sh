#!/usr/bin/env bash
# blitzwallet-v0.2.0_build.sh - Blitz Wallet (com.blitzwallet) Android reproducible build verification
# Version:          v0.2.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-15
# Organization:     WalletScrutiny.com
# App ID:           com.blitzwallet
# Project:          https://github.com/BlitzWallet/BlitzWallet
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s) by content (any file names); find the revision whose
#   android/app/build.gradle holds the APK's versionName and versionCode (pinned per release, else a
#   matching tag Android-v<version>, else the only matching commit); build it the way the developer's
#   package.json scripts do, at the paths the official native libraries record (upstream has no
#   release CI): yarn install --immutable, then
#   - Google Play split set: ./gradlew bundleRelease (playstoreBuild), render every split the set
#     holds with bundletool, compare split by split;
#   - GitHub release APK (arm64-v8a split or universal): ./gradlew assembleRelease (apkBuild);
#   compare every ZIP entry, write results. Library ws-rb-core (#1023); build-lock.json (#1000).
#   .env is not public: the JS bundle is built without it and its difference is counted.
#   At exit the run's source tree and Gradle home (~24 GB) are removed; WS_KEEP=1 keeps them.
# Changelog: script-notes/android/com.blitzwallet/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="blitzwallet-v0.2.0_build.sh"
SCRIPT_VERSION="v0.2.0"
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

APP_ID="com.blitzwallet"
REPO_URL="https://github.com/BlitzWallet/BlitzWallet.git"
API_URL="https://api.github.com/repos/BlitzWallet/BlitzWallet/releases/tags"
# Revisions checked by hand, "<versionName>-<versionCode>=<commit>". 0.7.17 (148): no tag holds it
# (Android-v0.7.17 is 0.7.18/149); versionCode 148 spans 050b8699..75ad7b30, and the official dex has
# no expo-blur/expo-background-task classes, which 75ad7b30 removed. It is the last commit with 148.
declare -A REV_PIN=([0.7.17-148]=75ad7b30f5bcc4cf37d051512fefbb5f2feae6ec)
# Probe image (aapt/apksigner in build-tools 29.0.3), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# Upstream's only workflow (ci.yml) uses Node "20"; package.json pins Yarn 3.6.4 (packageManager,
# Corepack). Gradle runs on JDK 21, with JDK 17 as the toolchain React Native sets for Kotlin modules:
# the official dex has no com.horcrux.svg.VirtualViewManager$2, the switch-map class javac 17 writes
# for a nested enum and javac 21 does not. With JDK 21 all dex files match (tested on 0.7.17).
NODE_PIN="docker.io/library/node:20.20.2-bookworm@sha256:8f693eaa7e0a8e71560c9a82b55fd54c2ae920a2ba5d2cde28bac7d1c01c9ba5"
JDK_URL="https://cdn.azul.com/zulu/bin/zulu17.68.203-ca-jdk17.0.20.1-linux_x64.tar.gz"
JDK_SHA256="4ef843383724c7cee278b90aabe41c9ae172a3b2584ab0e086857bb536ef060f"
JDK21_URL="https://cdn.azul.com/zulu/bin/zulu21.48.15-ca-jdk21.0.10-linux_x64.tar.gz"
JDK21_SHA256="7f15f667580a8977962dc0a709cf2a097cc71244614fad3f236debce9d1c2670"
CT_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
CT_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
# ws-buildlock 0.4.0 (Gradle rows, and npm rows from node_modules/.yarn-state.yml for Yarn 2+, #1045).
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"
PLATFORM="linux/amd64"
# The developer's paths, as the official native libraries record them (/Users/blakekaufman/BlitzWallet/
# node_modules/..., /Users/blakekaufman/.gradle/caches/8.14.3/...). The SDK sits at macOS's default.
DEV_HOME="/Users/blakekaufman"
SRC_DIR="${DEV_HOME}/BlitzWallet"
SDK="${DEV_HOME}/Library/Android/sdk"
# build.gradle's ABI splits: versionCode * 1000 + digit; the universal APK keeps versionCode.
declare -A ABI_OF=([1]=armeabi-v7a [2]=x86 [3]=arm64-v8a [4]=x86_64)
# GitHub release assets per ABI.
declare -A GH_ASSET=([arm64-v8a]="-arm.apk" [universal]=".apk")
# google-services.json values the Google Services plugin writes into resources.
GS_KEYS="google_app_id gcm_defaultSenderId google_api_key project_id google_storage_bucket"

VERSION="" BINARY="" ARCH="" MODE="" W="" TAG="" COMMIT="" REV_HOW="" TREE_NOTE="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
MINSDK="" ABIS="" PAIRED=0 COUNTED=0 BG_PID="" SRC="" ENV_KEYS="" GS_NOTE="" PREBUILT="" HASHES=()
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  a Google Play split set (a directory: base APK + config splits, any file
                   names, e.g. ABS's <sha256>.bin), or one GitHub release APK (arm64-v8a
                   split or universal), or a directory holding exactly that one APK
  --version        release version; read from the APK when omitted. Without --binary the
                   GitHub asset of release Android-v<version> is downloaded (Android-v<v>-arm.apk
                   for arm64-v8a, Android-v<v>.apk for universal) and checked against GitHub's sha256
  --arch           arm64-v8a (default) | armeabi-v7a | universal; checked against the APKs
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
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|universal) ;; *) inv "Unsupported --arch: ${ARCH} (build.gradle builds arm64-v8a and armeabi-v7a)" ;; esac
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
TOOLS_IMG="localhost/ws-blitz-tools:${WS_RUN_ID}"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
# At exit, whatever the result (WS_KEEP=1 keeps all): this run's containers, src/ and gradle/ (~24 GB),
# and once pairing worked, a.apks and every built APK not compared. Logs, cmp/, build-lock/, official/,
# the AAB stay.
ws_cleanup_hook() {
  local x
  [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  big_rm || { ws_hand_back; big_rm; } || ws_warn "Could not remove ${W}/src and ${W}/gradle."
  [[ "$PAIRED" == 1 ]] || return 0
  apk_rm || { ws_hand_back; apk_rm; } || ws_warn "Could not remove the built APKs that were not compared."
}
big_rm() { chmod -R u+w -- "${W}/src" "${W}/gradle" 2>/dev/null; rm -rf -- "${W}/src" "${W}/gradle" 2>/dev/null; }
apk_rm() {  # every built APK not named in cmp/pairs.txt, and a.apks
  local x rc=0; [[ -s "${W}/cmp/pairs.txt" ]] || return 0
  while read -r x; do grep -qxF -- "${x#"${W}"/}" <(cut -d'|' -f2 "${W}/cmp/pairs.txt") || rm -f -- "$x" 2>/dev/null || rc=1
  done < <(find "${W}/built" -type f \( -name '*.apk' -o -name a.apks \)); return $rc
}
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bg_wait bash -c 'l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" || rc=$?
  return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container (removed at exit) through logged
  local n="blitz-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus Yarn/Gradle network errors as infrastructure and
# TypeScript/Babel/Metro errors as source errors. The caller takes "source" from the Gradle step only.
failure_kind() {
  local k; k="$(ws_gradle_failure_kind "$1")"
  if [[ "$k" == unknown ]]; then
    if grep -qE 'ETIMEDOUT|ECONNRESET|ENOTFOUND|EAI_AGAIN|getaddrinfo|socket hang up|E5[0-9][0-9] |Could not (resolve|GET|download)|could not resolve plugin artifact|fetch failed|YN0001: .*(Request|RequestError|HTTPError)|YN0035' "$1" 2>/dev/null; then k="infra: network error"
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

probe() {  # probe APK: one |-separated line, see PROBE_SH. No verdict when the container fails.
  local d out
  d="$(cd "$(dirname "$1")" && pwd -P)"
  out="$(ws_ctr run --rm -v "${d}:/a:ro" --entrypoint sh "$WS_IMG" -c "$PROBE_SH" sh "/a/$(basename "$1")")" \
    && out="$(printf '%s\n' "$out" | tail -n1)" && [[ "$out" == *'|'*'|'*'|'*'|'*'|'*'|'* ]] \
    || nov "Could not run the APK probe container (${WS_IMG}) on ${1##*/}."
  printf '%s\n' "$out"
}
gh_digest() {  # gh_digest RELEASE_JSON ASSET: GitHub's published sha256 of ASSET, or nothing
  tr -d ' \n' < "$1" | sed 's/{"url":"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | grep -F "\"name\":\"$2\"" | grep -oE '"digest":"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' || true
}

ws_section "PREPARATION"
if [[ -z "$BINARY" ]]; then
  ARCH="${ARCH:-arm64-v8a}"
  [[ -n "${GH_ASSET[$ARCH]:-}" ]] || inv "GitHub publishes no ${ARCH} APK (only arm64-v8a and universal)."
  ws_workspace blitzwallet "$VERSION" "github-$ARCH"; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  fetch "${API_URL}/Android-v${VERSION}" "${W}/release.json"
  a="Android-v${VERSION}${GH_ASSET[$ARCH]}"; want="$(gh_digest "${W}/release.json" "$a")"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "Release Android-v${VERSION} publishes no (single) sha256 for ${a}."
  ws_info "Downloading ${a} (published sha256 ${want})..."
  fetch "https://github.com/BlitzWallet/BlitzWallet/releases/download/Android-v${VERSION}/${a}" "${W}/official/${a}" "$want"
  GIVEN=("${W}/official/${a}") HASHES=("$want")
fi

# Every given file by content (D2): the package first; the one without a split attribute is the
# base (or the GitHub APK) and gives the version; config splits must share its versionCode and signer.
declare -A SPLIT_OF=()
base="" base_abi=""
for f in "${GIVEN[@]}"; do
  pl="$(probe "$f")" || { WS_NO_VERDICT=1; exit 1; }  # nov in the subshell said why
  IFS='|' read -r pkg vn vc sp abi min sg <<< "$pl"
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
  [[ "$ARCH" != universal ]] || inv "--arch universal is for the GitHub universal APK, not a Play split set."
  [[ -z "$ABIS" || -z "$ARCH" || "$ARCH" == "$ABIS" ]] || inv "--arch ${ARCH} but the split set is ${ABIS}."
  [[ -z "$ABIS" || "$ABIS" == arm64-v8a || "$ABIS" == armeabi-v7a ]] || inv "ABI split ${ABIS}: build.gradle builds arm64-v8a and armeabi-v7a only."
  [[ -n "$ABIS" ]] || ws_warn "No ABI split given: only ${base##*/} is compared; bundletool renders for ${ARCH:-arm64-v8a}."
  ARCH="${ABIS:-${ARCH:-arm64-v8a}}"
  SRC="Google Play split set (${#OFFICIAL[@]} APKs)"
else
  # GitHub release APK: the ABI split's versionCode carries the ABI digit; the universal APK does not.
  MODE=github
  if [[ "$VCODE" -ge 1000 && "$base_abi" != *,* ]]; then
    d=$((VCODE % 1000)) VCODE=$((VCODE / 1000)); gabi="${ABI_OF[$d]:-}"
    [[ -n "$gabi" && "$base_abi" == "$gabi" ]] || inv "versionCode $((VCODE * 1000 + d)) is not an ABI split of build.gradle (native code ${base_abi})."
  else
    gabi=universal
    [[ "$base_abi" == *arm64-v8a* && "$base_abi" == *armeabi-v7a* ]] || inv "${base##*/} is versionCode ${VCODE} but holds native code for ${base_abi:-none}: not the universal APK."
  fi
  [[ -z "$ARCH" || "$ARCH" == "$gabi" ]] || inv "--arch ${ARCH} but the given APK is ${gabi}."
  ARCH="$gabi" SRC="GitHub release APK (${gabi})"
fi
GH_NOTE=""
if [[ "$MODE" == github && -n "$BINARY" ]]; then
  # C12: the given file against GitHub's published sha256 of the matching release asset.
  a="Android-v${VNAME}${GH_ASSET[$ARCH]:-}" r="${WS_CALLER_DIR}/.release.$$"
  if [[ -z "${GH_ASSET[$ARCH]:-}" ]]; then GH_NOTE="Not checked against GitHub: GitHub publishes no ${ARCH} APK."
  elif ws_dl "${API_URL}/Android-v${VNAME}" "$r" 2>/dev/null; then
    want="$(gh_digest "$r" "$a")"
    if [[ "$want" =~ ^[0-9a-f]{64}$ ]]; then
      [[ "$want" == "$APP_HASH" ]] && GH_NOTE="It matches the sha256 GitHub publishes for ${a}." \
        || GH_NOTE="It does NOT match the sha256 GitHub publishes for ${a} (${want})."
    fi
  fi
  rm -f "$r"
  GH_NOTE="${GH_NOTE:-Not checked against GitHub: no release Android-v${VNAME} with a published sha256 for ${a}.}"
  ws_info "Given APK: ${GH_NOTE}"
fi
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$VNAME"
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), ${ARCH}, minSdk ${MINSDK}, signer ${SIGNER:-unknown}"

[[ -n "$W" ]] || { ws_workspace blitzwallet "$VERSION" "$MODE-$ARCH"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp" "${W}/tools" "${W}/build-lock" "${W}/gradle"
n=0; for f in "${OFFICIAL[@]}"; do
  [[ "$f" -ef "${W}/official/${f##*/}" ]] || cp "$f" "${W}/official/${f##*/}"; n=$((n + 1))
done

ws_section "TOOLS IMAGE (node 20.20.2 by digest; Zulu JDK 17 and 21, cmdline-tools, apktool, bundletool by sha256)"
fetch "$APKTOOL_URL" "${W}/tools/apktool.jar" "$APKTOOL_SHA256"
fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
cat > "${W}/tools/Containerfile" <<EOF
FROM ${NODE_PIN}
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl ca-certificates python3 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/jdk.tgz "${JDK_URL}" && echo "${JDK_SHA256}  /tmp/jdk.tgz" | sha256sum -c - \\
 && mkdir -p /opt/jdk17 && tar -xzf /tmp/jdk.tgz -C /opt/jdk17 --strip-components=1 && rm /tmp/jdk.tgz
RUN curl -fsSL -o /tmp/jdk.tgz "${JDK21_URL}" && echo "${JDK21_SHA256}  /tmp/jdk.tgz" | sha256sum -c - \\
 && mkdir -p /opt/jdk21 && tar -xzf /tmp/jdk.tgz -C /opt/jdk21 --strip-components=1 && rm /tmp/jdk.tgz
ENV JAVA_HOME=/opt/jdk17 ANDROID_HOME=${SDK} ANDROID_SDK_ROOT=${SDK}
ENV PATH=/opt/jdk17/bin:${SDK}/cmdline-tools/latest/bin:\${PATH}
RUN mkdir -p ${SDK}/cmdline-tools && curl -fsSL -o /tmp/ct.zip "${CT_URL}" && echo "${CT_SHA256}  /tmp/ct.zip" | sha256sum -c - \\
 && unzip -q /tmp/ct.zip -d ${SDK}/cmdline-tools && mv ${SDK}/cmdline-tools/cmdline-tools ${SDK}/cmdline-tools/latest && rm /tmp/ct.zip
# sdkmanager checks each package against Google's index. The SDK stays writable: Gradle installs the
# NDK, CMake and platforms the revision names (build log).
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platform-tools" "build-tools;36.0.0" >/dev/null && chmod -R a+rwX ${SDK}
# Yarn from package.json's packageManager through Corepack, never prompting (B4).
ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0 COREPACK_ENABLE_AUTO_PIN=0
RUN rm -f /usr/local/bin/yarn /usr/local/bin/yarnpkg && corepack enable
COPY apktool.jar bundletool.jar /opt/
RUN mkdir -p ${SRC_DIR} && chmod -R 0777 ${DEV_HOME}
EOF
ws_track_image "$TOOLS_IMG"
targs=(--platform "$PLATFORM" -t "$TOOLS_IMG" -f "${W}/tools/Containerfile"); [[ "$WS_ENGINE" != podman ]] || targs=(--format docker --layers=false "${targs[@]}")
bg_wait "${CTR[@]}" build "${targs[@]}" "${W}/tools" || nov "Tools image build failed (network or registry?); see the output above."

ws_section "PUBLIC BUILD VALUES (read from the official APK)"
# The secrets plugin puts MAPS_API_KEY (android/secrets.properties, not in git) into the manifest and
# BuildConfig; it is public in the APK. google-services.json is in git and only checked here.
# shellcheck disable=SC2046
ws_ctr run --rm --platform "$PLATFORM" $(ws_user_flags) -v "${W}/official:/a:ro" --entrypoint sh "$TOOLS_IMG" -c \
  'a="$ANDROID_HOME/build-tools/36.0.0/aapt2"; "$a" dump resources "/a/$1" && echo "#MANIFEST" && "$a" dump xmltree --file AndroidManifest.xml "/a/$1"' \
  sh "${base##*/}" > "${W}/official-res.txt" 2>/dev/null || nov "aapt2 could not read the resources of ${base##*/}."
res_str() {  # res_str NAME: the default value of string/NAME
  awk -v k="string/$1" '$1 == "resource" && $3 == k {f = 1; next} f && /^ +\(\) "/ {sub(/^ +\(\) "/, ""); sub(/"$/, ""); print; exit} f && $1 == "resource" {exit}' "${W}/official-res.txt"
}
MAPS="$(sed -n '/^#MANIFEST/,$p' "${W}/official-res.txt" | grep -A1 '"com.google.android.geo.API_KEY"' | sed -n 's/.*android:value([^)]*)="\([^"]*\)".*/\1/p' | head -n1)"
[[ "$MAPS" =~ ^[A-Za-z0-9_-]+$ ]] || nov "No com.google.android.geo.API_KEY value in ${base##*/}'s manifest: cannot write secrets.properties."
ws_info "MAPS_API_KEY read from the official manifest (secrets.properties)."

ws_section "SOURCE (clone in a container; the revision with the APK's versionName and versionCode)"
# shellcheck disable=SC2046
rc=0
ctr clone "${W}/clone.log" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$TOOLS_IMG" -c '
  set -u; v="$1" c="$2" pin="$4" t="Android-v$1"
  git clone --quiet --filter=blob:none --no-checkout "$3" src || exit 10
  cd src
  ok() { g="$(git show "$1:android/app/build.gradle" 2>/dev/null)" || return 1
    printf "%s\n" "$g" | grep -qE "^ +versionCode $c\$" && printf "%s\n" "$g" | grep -qE "^ +versionName \"$v\"\$"; }
  if [ -n "$pin" ]; then r="$pin"; how="commit pinned in the script for $v ($c)"
  elif r="$(git rev-parse -q --verify "refs/tags/$t^{commit}")" && ok "$r"; then how="tag $t"
  else
    # Every commit that sets this versionCode, then its first-parent successors until it changes.
    : > ../cand.txt
    for b in $(git log --all --format=%H -G"^ +versionCode $c\$" -- android/app/build.gradle); do
      ok "$b" || continue
      for x in "$b" $(git rev-list --reverse --first-parent --ancestry-path "$b..origin/HEAD"); do ok "$x" || break; echo "$x" >> ../cand.txt; done
    done
    sort -u -o ../cand.txt ../cand.txt; n="$(grep -c . ../cand.txt)"
    [ "$n" -gt 0 ] || exit 20; [ "$n" -eq 1 ] || exit 21
    r="$(cat ../cand.txt)"; how="the only commit with versionName $v, versionCode $c"
  fi
  git checkout -q "$r" || exit 10
  ok HEAD || exit 22
  git rev-parse HEAD > ../commit.txt; echo "$how" > ../how.txt
  # The keys the app reads from .env (react-native-dotenv inlines them into the JS bundle).
  git grep -ohE "process\.env\.[A-Z][A-Z0-9_]*" -- "*.js" "*.jsx" "*.ts" "*.tsx" ":(exclude)__tests__" ":(exclude)functions" ":(exclude)scripts" ":(exclude)web-shims" \
    | sed "s/^process\.env\.//" | grep -vxE "NODE_ENV|EXPO_PUBLIC_[A-Z0-9_]*" | sort -u > ../env-keys.txt
  # The wrapper Gradle runs, against the version distributionUrl names.
  sed -n "s/^distributionUrl=.*gradle-\([0-9.]*\)-\(bin\|all\)\.zip$/\1/p" android/gradle/wrapper/gradle-wrapper.properties > ../gradle-version.txt
  sha256sum android/gradle/wrapper/gradle-wrapper.jar | cut -d" " -f1 > ../wrapper-sha.txt
  if k="$(git cat-file -t "refs/tags/$t" 2>/dev/null)"; then
    tc="$(git rev-parse "refs/tags/$t^{commit}")"
    if [ "$tc" = "$(git rev-parse HEAD)" ]; then echo "Tag $t is this commit." > ../tree.txt
    else echo "Tag $t is commit $tc ($(git show "$tc:android/app/build.gradle" | grep -oE "versionName \"[^\"]*\"|versionCode [0-9]+" | paste -sd" " -)), not the built commit; $(git rev-list --count "HEAD..$tc" 2>/dev/null) commit(s) after it." > ../tree.txt; fi
  else k=missing; fi
  { echo "Revision: $how, commit $(git rev-parse HEAD)."
    echo "Tag $t: $k$([ "$k" = commit ] && echo " (lightweight, no signature)")."
    [ "$k" != tag ] || git tag -v "$t" 2>&1 | tail -n2 || true
    git verify-commit HEAD >/dev/null 2>&1 && echo "Commit signature: valid." || echo "Commit signature: not verified."
  } > ../tag.txt
' sh "$VERSION" "$VCODE" "$REPO_URL" "${REV_PIN[${VERSION}-${VCODE}]:-}" || rc=$?
case "$rc" in
  0) ;;
  20) nov "No revision upstream has versionName ${VERSION}, versionCode ${VCODE} in android/app/build.gradle." ;;
  21) nov "$(grep -c . "${W}/cand.txt") commits have versionName ${VERSION}, versionCode ${VCODE} and the APK records none (no CI): the built revision is ambiguous. Add it to REV_PIN once found. Candidates: ${W}/cand.txt" ;;
  22) nov "build.gradle at the chosen revision is not versionName ${VERSION}, versionCode ${VCODE}." ;;
  *) nov "Clone failed (exit ${rc}; see ${W}/clone.log)." ;;
esac
COMMIT="$(cat "${W}/commit.txt" 2>/dev/null || true)" REV_HOW="$(cat "${W}/how.txt" 2>/dev/null || true)" TREE_NOTE="$(cat "${W}/tree.txt" 2>/dev/null || true)"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the commit of the revision."
TAG="Android-v${VERSION}"
ws_ok "Commit ${COMMIT} (${REV_HOW}). ${TREE_NOTE}"
# C11: the committed gradle-wrapper.jar is a build tool; Gradle publishes its sha256 per version.
gv="$(cat "${W}/gradle-version.txt")"; [[ "$gv" =~ ^[0-9.]+$ ]] || nov "Could not read the Gradle version from gradle-wrapper.properties."
fetch "https://services.gradle.org/distributions/gradle-${gv}-wrapper.jar.sha256" "${W}/wrapper.sha256"
[[ "$(tr -d ' \n' < "${W}/wrapper.sha256")" == "$(cat "${W}/wrapper-sha.txt")" ]] \
  || nov "gradle-wrapper.jar ($(cat "${W}/wrapper-sha.txt")) is not Gradle ${gv}'s published wrapper: not running it."
ws_ok "gradle-wrapper.jar matches Gradle ${gv}'s published sha256."
ENV_KEYS="$(paste -sd' ' "${W}/env-keys.txt")"
ws_warn ".env is not public: the JS bundle is built without ${ENV_KEYS:-its keys}; assets/index.android.bundle is expected to differ."
# google-services.json is in git: each value the APK carries must be in it.
GS_MISS=""
for k in $GS_KEYS; do
  v="$(res_str "$k")"; [[ -z "$v" ]] || grep -qF "\"$v\"" "${W}/src/android/app/google-services.json" 2>/dev/null || GS_MISS+="${GS_MISS:+, }$k"
done
GS_NOTE="google-services.json from git$([[ -n "$GS_MISS" ]] && echo ", but the APK's ${GS_MISS} differ from it" || echo ", matching the APK's values")"
ws_info "${GS_NOTE}"
: > "${W}/src/.env"
printf 'MAPS_API_KEY=%s\n' "$MAPS" > "${W}/src/android/secrets.properties"

ws_section "BUILD (${MODE}: $([[ "$MODE" == play ]] && echo "playstoreBuild, bundleRelease" || echo "apkBuild, assembleRelease"))"
[[ "$MODE" == play ]] && TASK=bundleRelease || TASK=assembleRelease
rc=0
# The developer's layout: checkout at SRC_DIR, HOME=DEV_HOME. Gradle's home set by name: Java takes
# the home from the passwd entry, not $HOME, and paths under it end up in the native libraries.
# The release signing config reads my-release-key.keystore and two variables: a throwaway key.
# shellcheck disable=SC2046
ctr build "${W}/build.log" $(ws_user_flags) -e HOME="$DEV_HOME" -e GRADLE_USER_HOME="${DEV_HOME}/.gradle" \
  -e MY_STORE_PASSWORD=wsthrowaway -e MY_KEY_PASSWORD=wsthrowaway \
  -v "${W}/src:${SRC_DIR}" -v "${W}/gradle:${DEV_HOME}/.gradle" -v "${W}/built:/out" -w "$SRC_DIR" --entrypoint bash "$TOOLS_IMG" -c '
  set -eu
  echo "node $(node --version), yarn $(yarn --version), toolchain $(java -version 2>&1 | head -n1), Gradle on $(/opt/jdk21/bin/java -version 2>&1 | head -n1)"
  yarn install --immutable || exit 31
  git diff --quiet -- package.json yarn.lock || { echo "package.json or yarn.lock changed during install"; exit 31; }
  keytool -genkeypair -keystore android/app/my-release-key.keystore -alias my-key-alias -storepass wsthrowaway -keypass wsthrowaway \
    -keyalg RSA -keysize 2048 -validity 3650 -dname CN=wsthrowaway >/dev/null 2>&1 || exit 32
  cd android && JAVA_HOME=/opt/jdk21 PATH="/opt/jdk21/bin:$PATH" ./gradlew "$1" --no-daemon --stacktrace -Porg.gradle.java.installations.paths=/opt/jdk17 || exit 33
  if [ "$1" = bundleRelease ]; then cp app/build/outputs/bundle/release/app-release.aab /out/
  else cp app/build/outputs/apk/release/*.apk /out/; fi
  cd .. && find . -path "*/.cxx/*" -name build.ninja -exec grep -ohE "^build [^ :]+\.so: [A-Z_]*SHARED_LIBRARY_LINKER" {} + \
    | sed -E "s/^build ([^ :]+): .*/\1/; s#.*/##" | sort -u > /out/from-source.txt
  echo "SDK after the build: $(cd "$ANDROID_HOME" && ls -d build-tools/* platforms/* ndk/* cmake/* 2>/dev/null | paste -sd" " -)"' sh "$TASK" || rc=$?
ftbfs_note=""
if [[ "$rc" -ne 0 ]]; then
  [[ "$rc" -ne 90 && "$rc" -lt 128 ]] || nov "Build exited ${rc} (log not written, killed or stopped); no verdict."
  kind="$(failure_kind "${W}/build.log")"
  # ftbfs only from the Gradle step (exit 33): yarn install (31) and the keystore (32) are never the source.
  [[ "$kind" == source && "$rc" -eq 33 ]] || nov "Build failed (exit ${rc}, ${kind}); not a source error in the Gradle step, no verdict. Log: ${W}/build.log"
  ws_error "The build reports a source error at ${COMMIT}."
  ftbfs_note="Blitz Wallet ${VERSION} (${SRC}): the ${TASK} build failed at ${REV_HOW}, commit ${COMMIT}, with a compiler or bundler error. Log: build.log"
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
  BL="${W}/build-lock/build-lock.json"
  if [[ "$bl_rc" -eq 0 && -s "$BL" ]] && grep -q '"ecosystem": *"gradle"' "$BL" && grep -q '"ecosystem": *"npm"' "$BL"; then
    BUILD_LOCK_FILE="$BL"; ws_ok "build-lock.json (gradle and npm rows): ${BL} (sha256 $(ws_sha256 "$BL"))"
  else ws_warn "No usable build-lock.json with gradle and npm rows (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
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
      arm64_v8a|armeabi_v7a) ;;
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
    pl="$(probe "$b")" || { WS_NO_VERDICT=1; exit 1; }
    IFS='|' read -r _ _ _ sp _ <<< "$pl"; sp="${sp#config.}"; BUILT_OF["${sp:-base}"]="${b#"${W}"/}"
  done
  for f in "${OFFICIAL[@]}"; do
    c="${SPLIT_OF[$f]}"; m="${BUILT_OF[${c:-base}]:-}"
    [[ -n "$m" ]] || ws_warn "${f##*/} (split '${c:-base}'): no built counterpart, counted as a difference."
    echo "official/${f##*/}|${m}" >> "${W}/cmp/pairs.txt"
  done
fi
[[ "$(grep -c . "${W}/cmp/pairs.txt")" -eq "$n" ]] || nov "Pairing failed: $(grep -c . "${W}/cmp/pairs.txt") pairs for ${n} official APKs."
PAIRED=1

ws_section "COMPARE"
cat > "${W}/cmp.py" <<'EOF'
import hashlib, os, re, struct, subprocess, xml.etree.ElementTree as ET, zipfile
AN = '{http://schemas.android.com/apk/res/android}'
PLAY = {'com.android.stamp.source': lambda v: v == 'https://play.google.com/store',
        'com.android.stamp.type': lambda v: v == 'STAMP_TYPE_DISTRIBUTION_APK',
        'com.android.vending.derived.apk.id': lambda v: v.isdigit()}
SIG = re.compile(r'META-INF/(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC))')
def fsha(p):
    with open(p, 'rb') as f: return hashlib.sha256(f.read()).hexdigest()
def elf_secs(d):  # {section name: (type, flags, addr, size, content)}
    c64, en = d[4] == 2, '<' if d[5] == 1 else '>'
    off, (ent, num, sx) = struct.unpack_from(en + ('Q' if c64 else 'I'), d, 0x28 if c64 else 0x20)[0], struct.unpack_from(en + 'HHH', d, 0x3A if c64 else 0x2E)
    sh = [struct.unpack_from(en + ('IIQQQQ' if c64 else 'IIIIII'), d, off + i * ent) for i in range(num)]
    st = d[sh[sx][4]:sh[sx][4] + sh[sx][5]]
    return {st[s[0]:st.index(b'\0', s[0])]: s[1:4] + (s[5], b'' if s[1] == 8 else d[s[4]:s[4] + s[5]]) for s in sh}
def elf_head(d):  # ELF header without e_shoff, plus the program headers
    c64, en = d[4] == 2, '<' if d[5] == 1 else '>'
    po = struct.unpack_from(en + ('Q' if c64 else 'I'), d, 0x20 if c64 else 0x1C)[0]
    pe, pn = struct.unpack_from(en + 'HH', d, 0x36 if c64 else 0x2A)
    return d[:0x28 if c64 else 0x20] + d[0x30 if c64 else 0x24:0x40 if c64 else 0x34] + d[po:po + pe * pn]
def so_meta_only(x, y):  # headers and every ELF section equal except the compiler string and the build ID
    try:
        sx, sy = elf_secs(x), elf_secs(y)
        return x[:4] == b'\x7fELF' and elf_head(x) == elf_head(y) and sx.keys() == sy.keys() and all(sx[k] == sy[k] for k in sx if k not in (b'.comment', b'.note.gnu.build-id'))
    except (struct.error, ValueError, IndexError): return False
def dex_id(d):
    n, o = struct.unpack_from('<II', d, 0x38); s = set()
    for p in struct.unpack_from(f'<{n}I', d, o):
        while d[p] & 0x80: p += 1
        s.add(d[p + 1:d.index(b'\0', p + 1)])
    return struct.unpack_from('<12I', d, 0x38)[::2], s
DEX = re.compile(r'classes\d*\.dex')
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
meta, pip = open('cmp/so-meta.txt', 'w'), open('cmp/pairip.txt', 'w')
for line in open('cmp/pairs.txt'):
    off, bui = line.strip().split('|')
    lab = os.path.basename(off)
    a = entries(zipfile.ZipFile(off))
    so |= {os.path.basename(k) for k in a if k.startswith('lib/') and k.endswith('.so')}
    if not bui:
        cnt.write(f'{lab}: no built counterpart\n'); print(f'{lab}|1|{fsha(off)}|none'); continue
    b = entries(zipfile.ZipFile(bui))
    nc, t = 0, lab[:-4]
    pi = [k for k in a if DEX.fullmatch(k) and b'Lcom/pairip/' in a[k]]
    if b'com.pairip' in a.get('AndroidManifest.xml', b'').replace(b'\0', b''): pi.insert(0, 'AndroidManifest.xml')
    if pi:
        bi, m = {j: dex_id(b[j]) for j in filter(DEX.fullmatch, b)}, []
        for k in sorted(filter(DEX.fullmatch, a), key=lambda k: int(k[7:-4] or 1)):
            i = dex_id(a[k]); h = [j for j in bi if bi[j] == i]
            m.append(f'{k} = {h[0]}' if len(h) == 1 else f'{k}: no clear pair')
        pip.write(f'{lab}: in {", ".join(pi)}; {"; ".join(m)}.\n')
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
        if where == 'differs' and k.endswith('.so') and so_meta_only(a[k], b[k]): meta.write(f'{lab}: {k}\n')
    print(f'{lab}|{nc}|{fsha(off)}|{fsha(bui)}')
open('cmp/so.txt', 'w').write(''.join(f'{s}\n' for s in sorted(so)))
EOF
ws_track_container "blitz-${WS_RUN_ID}-cmp"
# shellcheck disable=SC2046
summary="$(ws_ctr run --rm --name "blitz-${WS_RUN_ID}-cmp" --platform "$PLATFORM" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w \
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
  [[ -d "$o/res" && -d "${o%_o}_b/res" ]] && diff -r "$o/res" "${o%_o}_b/res" | grep -E '^[<>]' | sed -E "s/^< +/official /; s/^> +/built /; s|^|${o##*/}: |; s#(name=\"react_native_dev_server_ip\"[^>]*>)[^<]*#\1(the build machine's address, not shown)#" >> "${W}/cmp/res-diff.txt" || true
done
ws_diff_preview "${W}/cmp/res-diff.txt"
# C11: native libraries in the official APK(s) that no CMake target of this build linked.
PREBUILT="$(grep -vxF -f "${W}/built/from-source.txt" "${W}/cmp/so.txt" 2>/dev/null | paste -sd' ' - || true)"
[[ -s "${W}/cmp/so.txt" ]] && ws_info "C11: prebuilt native libraries, not rebuilt from source: ${PREBUILT:-none}"
BUNDLE_NOTE=""
grep -q ': assets/index.android.bundle ' "${W}/cmp/counted.txt" && BUNDLE_NOTE=" assets/index.android.bundle is counted: upstream's .env is not public, so the bundle was built without ${ENV_KEYS:-it}; publishing the non-secret values would let it match."

n_so="$(grep -cE '\.so differs$' "${W}/cmp/counted.txt" || true)" n_meta="$(grep -c . "${W}/cmp/so-meta.txt" || true)" SO_NOTE=""
[[ "$n_meta" -eq 0 ]] || SO_NOTE=" ${n_meta} of the ${n_so} differing native libraries differ only in .comment (the compiler's name and version) and .note.gnu.build-id: every other ELF section is identical (checked section by section; list in cmp/so-meta.txt). They still count."
[[ -z "$SO_NOTE" ]] || ws_info "${SO_NOTE# }"

PAIRIP_NOTE=""; [[ ! -s "${W}/cmp/pairip.txt" ]] || { PAIRIP_NOTE=" Official names PairIP (com.pairip.*), built not: $(paste -sd' ' "${W}/cmp/pairip.txt") Dex pairs (official = built) by equal strings and string, type, proto, field, method, class counts. All counted."; ws_warn "${PAIRIP_NOTE# }"; }
ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(wc -l < "${W}/cmp/accepted.txt" || true)"
results "$verdict"
if [[ "$MODE" == play ]]; then how="package.json's playstoreBuild (yarn install --immutable, ./gradlew bundleRelease); every given split rendered with bundletool 1.18.3 and paired by its split attribute"
else how="package.json's apkBuild (yarn install --immutable, ./gradlew assembleRelease), app-${ARCH}-release.apk"; fi
ws_write_yaml "$verdict" "Blitz Wallet ${VERSION} (${VCODE}) ${SRC} vs ${REV_HOW}, commit ${COMMIT}.${TREE_NOTE:+ ${TREE_NOTE}}${GH_NOTE:+ ${GH_NOTE}}
Build: ${how}; no release CI upstream, so the developer's paths as the official libraries record them (${SRC_DIR}, Gradle home ${DEV_HOME}/.gradle), Node 20.20.2 (ci.yml), Yarn from packageManager, Gradle on Zulu JDK 21.0.10 with JDK 17.0.20.1 as its toolchain.
Inputs not in git: .env (react-native-dotenv; the app reads ${ENV_KEYS:-none}) left empty, as its values are not public.${BUNDLE_NOTE} MAPS_API_KEY (secrets.properties) read from the official manifest, where it is public. ${GS_NOTE}. Release signing: a throwaway key (signature only).
Not rebuilt from source (C11): prebuilt native libraries ${PREBUILT:-none}.
Compared: every ZIP entry by SHA-256 of its content. Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -gt 0 ]] && echo ": $(cut -d' ' -f2- "${W}/cmp/counted.txt" | head -n5 | paste -sd';' -)")$([[ -s "${W}/cmp/res-diff.txt" ]] && echo ". Decoded resources: $(head -n4 "${W}/cmp/res-diff.txt" | sed 's/^[^:]*: //' | paste -sd' ' -)"). Accepted (WS #574): ${n_acc// /} (root META-INF signing files, official only; Google Play SourceStamp and manifest labels; resources.arsc when the apktool-decoded res/ trees match).${SO_NOTE}${PAIRIP_NOTE}" "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
