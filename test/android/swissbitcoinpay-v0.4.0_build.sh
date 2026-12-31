#!/usr/bin/env bash
# swissbitcoinpay-v0.4.0_build.sh - Swiss Bitcoin Pay (sattle.me) Android reproducible build verification
# Version:          v0.4.0
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-31
# Organization:     WalletScrutiny.com
# App ID:           ch.swissbitcoinpay.checkout
# Project:          https://github.com/SwissBitcoinPay/app
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s); clone tag v<version> in a container; build with the public values
#   upstream has published, and a fake fee address when the tag has none (see FEE_FAKE); then
#   - Google Play split set: build the AAB as EAS Build does (npm ci, expo prebuild, Gradle
#     bundleRelease, at EAS's paths), render every split the set holds with bundletool, compare
#     split by split;
#   - GitHub release APK (one ABI, 3.1.0 or later): run upstream's scripts/fdroid-build-apk.sh at the
#     paths of its release job (GitHub's Ubuntu runner), compare with the official APK;
#   compare every ZIP entry, write results. Library ws-rb-core (#1023); build-lock.json (#1000).
# Changelog: script-notes/android/ch.swissbitcoinpay.checkout/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="swissbitcoinpay-v0.4.0_build.sh"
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

# EAS builds without CI set here; the GitHub build gets CI and GITHUB_ACTIONS as its runner sets them.
unset CI GITHUB_ACTIONS

APP_ID="ch.swissbitcoinpay.checkout"
REPO_URL="https://github.com/SwissBitcoinPay/app.git"
API_URL="https://api.github.com/repos/SwissBitcoinPay/app/releases/tags"
# Probe and clone image (aapt/apksigner in build-tools 29.0.3, git, unzip), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# Node by the tag's .nvmrc (index digests; amd64 is used). A new Node upstream needs a line here.
declare -A NODE_PINS=(
  [24.23.0]="docker.io/library/node:24.23.0-bookworm@sha256:9a870218441ce75f25e49dff2ab2a8eefd47004b77da810b4b51986adf4cffcc"
  [24.24.0]="docker.io/library/node:24.24.0-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f"
)
JDK_URL="https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.19%2B10/OpenJDK17U-jdk_x64_linux_hotspot_17.0.19_10.tar.gz"
JDK_SHA256="d8afc263758141a66e0e3aafc321e783f7016696f4eaea067d340a269037d331"
CT_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
CT_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
BUILDLOCK_REV="010ccd795bc19e2d7dfedd09e06b8f7dd6706e41"      # ws-buildlock 0.5.1
BUILDLOCK_SHA256="b6fd96c054761bece504948c85a2a51c05e29188dfcbc4765b01185ce436b21d"
# Public values as upstream published them (its F-Droid recipe, fdroiddata !60569).
# The official APK must hold the same ones, or there is no verdict.
RPID="app.sattle.me" OFF_EMAIL="hello@sattle.me"
BKEY="MIIBgDCCATKgAwIBAgIHP4g2BTDZdTAFBgMrZXAwEDEOMAwGA1UEAxMFQnJlZXowHhcNMjYwOTAxMTMyMTUyWhcNMzYwODI5MTMyMTUyWjAyMSAwHgYDVQQKDBdTd2lzcyBCaXRjb2luIFBheSBTw6BybDEOMAwGA1UEAxMFSmltbXkwKjAFBgMrZXADIQDQg/XL3yA8HKIgyimHU/Qbpxy0tvzris1fDUtEs6ldd6OBiDCBhTAOBgNVHQ8BAf8EBAMCBaAwDAYDVR0TAQH/BAIwADAdBgNVHQ4EFgQU2jmj7l5rSw0yVb/vlWAYkK/YBwkwHwYDVR0jBBgwFoAU3qrWklbzjed0khb8TLYgsmsomGswJQYDVR0RBB4wHIEaaGVsbG9Ac3dpc3MtYml0Y29pbi1wYXkuY2gwBQYDK2VwA0EAR7HSKpcmOhLOqh4Q1lyB81SifWxgd3HOx39QJ8SqhWomgXGdqEiIoDLdkYgySypkR/Uovb3JlAH+NnJivlj3Dg=="
# 3.1.0 on: the Spark address that receives the company's fees is not in upstream's source, and its
# build stops without one. This script never takes it from the official APK (Danny, 2026-12-31): it
# prints that one, builds with this fake (as long as a real one, but no valid address: its characters
# and checksum are wrong), and counts the difference. An address in the tag itself is used.
FEE_VAR="EXPO_PUBLIC_SATTLE_FEE_SPARK_ADDRESS"
FEE_FAKE="spark1fakeaddressbywalletscrutinynotfromthedevelopers000000000000000"
PLATFORM="linux/amd64"
EAS_DIR="/home/expo/workingdir/build" GH_DIR="/home/runner/work/app/app"
declare -A FD_ABI=([armeabi-v7a]=1 [x86]=2 [arm64-v8a]=3 [x86_64]=4)

VERSION="" BINARY="" ARCH="" MODE="" W="" TAG="" COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
FEE="" FEE_OFF="" FEE_NOTE="" MINSDK="" ABIS="" O_RPID="" O_BKEY="" EMAIL_N=0 COUNTED=0 BG_PID="" SRC="" HASHES=()
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

old_github() {  # 3.0.x GitHub APKs came from F-Droid's image, with a recipe script 3.1.0 removed
  local a b c; IFS=. read -r a b c <<< "$1"
  [[ $((a * 1000000 + b * 1000 + c)) -ge 3001000 ]] || inv "The GitHub APK of ${1} was built in another way; use swissbitcoinpay-v0.3.1_build.sh."
}
nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  a Google Play split set (directory: base.apk + split_config.*.apk), or one
                   GitHub release APK (ch.swissbitcoinpay.checkout_<abi>.apk), or a directory
                   holding exactly that one APK
  --version        release version (GitHub 3.1.0 or later, Play 3.0.0 or later);
                   read from the APK when omitted. Without --binary the GitHub release APK for
                   --arch is downloaded and checked against the release's published sha256
  --arch           arm64-v8a (default) | armeabi-v7a | x86 | x86_64; checked against the APKs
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
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|x86) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
if [[ -d "$BINARY" ]]; then
  BINARY="$(realpath "$BINARY")"
  mapfile -t apks < <(find "$BINARY" -maxdepth 1 -type f -name '*.apk' | sort)
  if [[ -f "${BINARY}/base.apk" ]]; then
    MODE=play OFFICIAL=("${BINARY}/base.apk")
    for f in "${apks[@]}"; do
      case "${f##*/}" in base.apk) ;; split_config.*.apk) OFFICIAL+=("$f") ;;
        *) inv "${f##*/} is not a Play split (base.apk, split_config.*.apk); pass a GitHub APK on its own." ;; esac
    done
  elif [[ "${#apks[@]}" -eq 1 ]]; then MODE=github OFFICIAL=("${apks[0]}")
  else inv "${BINARY} holds no base.apk and ${#apks[@]} APKs: give a Play split set or one GitHub APK."; fi
elif [[ -n "$BINARY" ]]; then
  MODE=github OFFICIAL=("$(realpath "$BINARY")")
  [[ "${BINARY##*/}" != split_config.* ]] || inv "${BINARY##*/} is a config split: pass the whole split directory."
fi

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
WS_CHOWN_IMAGE="$WS_IMG"
TOOLS_IMG="localhost/ws-swissbitcoinpay-tools:${WS_RUN_ID}"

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
  local n="swissbitcoinpay-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus npm/metro network errors as infrastructure and
# TypeScript/Babel/Metro errors as source errors.
failure_kind() {
  local k; k="$(ws_gradle_failure_kind "$1")"
  if [[ "$k" == unknown ]]; then
    if grep -qE 'ETIMEDOUT|ECONNRESET|ENOTFOUND|EAI_AGAIN|getaddrinfo|socket hang up|E5[0-9][0-9] |Could not (resolve|GET|download)|fetch failed' "$1" 2>/dev/null; then k="infra: network error"
    elif grep -qE 'SyntaxError: |Unable to resolve module|error TS[0-9]+:' "$1" 2>/dev/null; then k=source; fi
  fi
  echo "$k"
}

read -r -d '' PROBE_SH <<'EOF' || true
A=/opt/android-sdk/build-tools/29.0.3 em="$2"
b="$($A/aapt dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^native-code: //p' | tr -d "'" | tr ' ' ',')"
min="$(printf '%s\n' "$b" | sed -n "s/^sdkVersion:'\([0-9]*\)'.*/\1/p")"
s="$($A/apksigner verify --print-certs "$1" 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
rp="$(unzip -p "$1" assets/app.config 2>/dev/null | grep -oE '"passkeyRpId":"[a-z0-9.-]+"' | cut -d'"' -f4)"
unzip -p "$1" assets/index.android.bundle > /tmp/b 2>/dev/null
k="$(grep -aoE 'MIIB[A-Za-z0-9+/=]{8,}' /tmp/b | head -n1)"
if [ -n "$k" ]; then  # DER length in the first bytes: the key ends exactly there
  set -- $(printf %s "$k" | cut -c1-8 | base64 -d 2>/dev/null | od -An -tx1)
  k="$(printf %s "$k" | cut -c1-$(( ($((0x$3$4)) + 6) / 3 * 4 )))"
fi
e="$(grep -ac "$em" /tmp/b)"
echo "${n}|$(g versionName)|$(g versionCode)|$(g split)|${abi}|${min}|${s}|${rp}|${k}|${e}"
EOF

probe() {  # probe APK: one |-separated line, see PROBE_SH
  local d out
  d="$(cd "$(dirname "$1")" && pwd -P)"
  out="$(ws_ctr run --rm -v "${d}:/a:ro" --entrypoint sh "$WS_IMG" -c "$PROBE_SH" sh "/a/$(basename "$1")" "$OFF_EMAIL")" \
    || nov "Could not run the APK probe container (${WS_IMG})."
  printf '%s\n' "$out" | tail -n1
}

ws_section "PREPARATION"
if [[ -z "$BINARY" ]]; then
  MODE=github ARCH="${ARCH:-arm64-v8a}"
  [[ "${VERSION%%.*}" -ge 3 ]] || inv "Swiss Bitcoin Pay ${VERSION} is v2; use swissbitcoinpay-v0.2.2_build.sh."
  old_github "$VERSION"
  ws_workspace swissbitcoinpay "$VERSION" "$ARCH"; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  fetch "${API_URL}/v${VERSION}" "${W}/release.json"
  rel="$(tr -d ' \n' < "${W}/release.json" | sed 's/{"url":"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | grep -E "\"name\":\"${APP_ID//./\\.}_${ARCH}\\.apk\"" || true)"
  [[ "$(printf '%s' "$rel" | grep -c . || true)" -eq 1 ]] || nov "Release v${VERSION} has no single ${APP_ID}_${ARCH}.apk asset."
  want="$(printf '%s' "$rel" | grep -oE '"digest":"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' || true)"
  url="$(printf '%s' "$rel" | grep -oE '"browser_download_url":"https://github\.com/[^"]+\.apk"' | cut -d'"' -f4)"
  [[ -n "$want" && -n "$url" ]] || nov "Release v${VERSION} publishes no sha256 for ${url##*/}."
  ws_info "Downloading ${url##*/} (published sha256 ${want})..."
  fetch "$url" "${W}/official/${url##*/}" "$want"
  OFFICIAL=("${W}/official/${url##*/}") HASHES=("$want")
fi

# Every official APK: package checked first (D2); base.apk (or the GitHub APK) gives the version.
declare -A SPLIT_OF=()
for f in "${OFFICIAL[@]}"; do
  IFS='|' read -r pkg vn vc sp abi min sg rp k e < <(probe "$f") || true
  [[ -n "$pkg" ]] || nov "Could not read the manifest of ${f##*/}."
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
  SPLIT_OF["$f"]="${sp#config.}"
  if [[ "$f" == "${OFFICIAL[0]}" ]]; then
    [[ -z "$sp" ]] || inv "${f##*/} declares split '${sp}': pass the whole Play split directory."
    VNAME="$vn" VCODE="$vc" ABIS="$abi" MINSDK="$min" SIGNER="$sg" O_RPID="$rp" O_BKEY="$k" EMAIL_N="${e:-0}"
    APP_HASH="$(ws_sha256 "$f")"
  else
    [[ "$vc" == "$VCODE" ]] || inv "${f##*/} is versionCode ${vc}, base.apk ${VCODE}: not one split set."
    [[ "$sg" == "$SIGNER" ]] || inv "${f##*/} is signed by ${sg:-?}, base.apk by ${SIGNER:-?}: not one split set."
    [[ -z "$abi" ]] || ABIS="${ABIS:+$ABIS,}$abi"
  fi
done
[[ "$VNAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from ${OFFICIAL[0]##*/}."
[[ "${VNAME%%.*}" -ge 3 ]] || inv "Swiss Bitcoin Pay ${VNAME} is v2; use swissbitcoinpay-v0.2.2_build.sh."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$VNAME" TAG="v${VNAME}"
# D3: one ABI per given set (Play: the ABI split; GitHub: the APK's native code).
[[ -n "$ABIS" && "$ABIS" != *,* ]] || inv "The given APK(s) hold native code for '${ABIS:-none}', not one ABI."
[[ -z "$ARCH" || "$ARCH" == "$ABIS" ]] || inv "--arch ${ARCH} but the given APK(s) are ${ABIS}."
ARCH="$ABIS"
if [[ "$MODE" == github ]]; then
  old_github "$VERSION"
  [[ "${VCODE: -1}" == "${FD_ABI[$ARCH]}" ]] || inv "versionCode ${VCODE} is not the F-Droid build of ${ARCH}: is this a GitHub release APK?"
  SRC="GitHub release APK (${ARCH})"
else SRC="Google Play split set (${#OFFICIAL[@]} APKs)"; fi
# The published build values must be the ones the official APK was built with.
[[ "$O_RPID" == "$RPID" ]] || nov "Official passkeyRpId '${O_RPID}' is not upstream's published ${RPID}: update the script."
[[ "$O_BKEY" == "$BKEY" ]] || nov "The official bundle's Breez API key is not upstream's published EXPO_PUBLIC_BREEZ_API_KEY: update the script."
[[ "$EMAIL_N" -gt 0 ]] || nov "${OFF_EMAIL} is not in the official bundle: upstream changed EXPO_PUBLIC_OPEN_FOOD_FACTS_EMAIL; update the script."
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), ${ARCH}, minSdk ${MINSDK}, signer ${SIGNER:-unknown}"
ws_info "Build values: PASSKEY_RP_ID=${RPID} EXPO_PUBLIC_OPEN_FOOD_FACTS_EMAIL=${OFF_EMAIL} EXPO_PUBLIC_BREEZ_API_KEY=${BKEY:0:24}... ($(printf %s "$BKEY" | sha256sum | cut -c1-16))"

[[ -n "$W" ]] || { ws_workspace swissbitcoinpay "$VERSION" "$MODE-$ARCH"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp" "${W}/tools" "${W}/build-lock" "${W}/gradle"
n=0; for f in "${OFFICIAL[@]}"; do
  [[ "$f" -ef "${W}/official/${f##*/}" ]] || cp "$f" "${W}/official/${f##*/}"; n=$((n + 1))
done

ws_section "SOURCE (clone in a container)"
# shellcheck disable=SC2046
ctr clone "${W}/clone.log" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$WS_IMG" -c '
  set -eu
  git ls-remote --exit-code --tags "$2" "refs/tags/$1" >/dev/null || exit 20
  git clone --quiet --branch "$1" "$2" src || exit 10
  cd src; git rev-parse HEAD > ../commit.txt
  t="$(git cat-file -t "refs/tags/$1" 2>/dev/null || echo missing)"
  { echo "Tag $1 ($t object) at commit $(git rev-parse HEAD)."
    if [ "$t" = tag ]; then git tag -v "$1" 2>&1 | tail -n2 || true; fi
    git verify-commit HEAD >/dev/null 2>&1 && echo "Commit signature: valid." || echo "Commit signature: not verified."
  } > ../tag.txt
' sh "$TAG" "$REPO_URL" || nov "No tag ${TAG}, or the clone failed (see ${W}/clone.log)."
COMMIT="$(cat "${W}/commit.txt" 2>/dev/null || true)"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the commit of ${TAG}."
[[ -f "${W}/src/.env.example" && -f "${W}/src/scripts/fdroid-build-apk.sh" && -f "${W}/src/eas.json" ]] || nov "${TAG} has no .env.example, eas.json or scripts/fdroid-build-apk.sh: not the 3.x layout."
[[ "$MODE" != github || ! -f "${W}/src/scripts/fdroid-recipe.js" ]] || nov "${TAG} still has the F-Droid recipe script; use swissbitcoinpay-v0.3.1_build.sh."
for v in EXPO_PUBLIC_BREEZ_API_KEY PASSKEY_RP_ID EXPO_PUBLIC_OPEN_FOOD_FACTS_EMAIL; do
  grep -qE "^#? *${v}=" "${W}/src/.env.example" || ws_warn ".env.example at ${TAG} does not name ${v}."
done
# The fee address: the tag's own if upstream ever writes one there, else the fake.
if grep -qE "^#? *${FEE_VAR}=" "${W}/src/.env.example"; then
  mapfile -t fees < <(grep -rhoE --exclude-dir=.git --exclude-dir=__tests__ "${FEE_VAR}[^0-9A-Za-z]{1,12}spark1[0-9a-z]{20,200}" "${W}/src" | grep -oE 'spark1[0-9a-z]+' | sort -u || true)
  [[ "${#fees[@]}" -le 1 ]] || nov "${TAG} names ${#fees[@]} different fee addresses: update the script."
  FEE="${fees[0]:-$FEE_FAKE}"
fi
ws_ok "Commit ${COMMIT}"

# Both builds use the tag's Node: EAS from eas.json, the release job from .nvmrc. It must be pinned.
NODE_V="$(tr -d 'v[:space:]' < "${W}/src/.nvmrc" 2>/dev/null || true)"
[[ -n "${NODE_PINS[${NODE_V:-none}]:-}" ]] || nov "${TAG} asks for Node ${NODE_V:-(no .nvmrc)}, this script has ${!NODE_PINS[*]}: update the script."
# Home, SDK and checkout sit where the official build has them: the native libraries embed Gradle's
# home, and the NDK's path goes into their build IDs.
if [[ "$MODE" == play ]]; then BHOME=/home/expo SDK=/home/expo/Android/Sdk SRC_DIR="$EAS_DIR"
else BHOME=/home/runner SDK=/usr/local/lib/android/sdk SRC_DIR="$GH_DIR"; fi

ws_section "TOOLS IMAGE (node ${NODE_V} by digest; JDK 17, cmdline-tools, apktool, bundletool by sha256)"
fetch "$APKTOOL_URL" "${W}/tools/apktool.jar" "$APKTOOL_SHA256"
fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
cat > "${W}/tools/Containerfile" <<EOF
FROM ${NODE_PINS[$NODE_V]}
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl ca-certificates binutils python3 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/jdk.tgz "${JDK_URL}" && echo "${JDK_SHA256}  /tmp/jdk.tgz" | sha256sum -c - \\
 && mkdir -p /opt/jdk17 && tar -xzf /tmp/jdk.tgz -C /opt/jdk17 --strip-components=1 && rm /tmp/jdk.tgz
ENV JAVA_HOME=/opt/jdk17 ANDROID_HOME=${SDK} ANDROID_SDK_ROOT=${SDK}
ENV PATH=/opt/jdk17/bin:${SDK}/cmdline-tools/latest/bin:\${PATH}
RUN mkdir -p ${SDK}/cmdline-tools && curl -fsSL -o /tmp/ct.zip "${CT_URL}" && echo "${CT_SHA256}  /tmp/ct.zip" | sha256sum -c - \\
 && unzip -q /tmp/ct.zip -d ${SDK}/cmdline-tools && mv ${SDK}/cmdline-tools/cmdline-tools ${SDK}/cmdline-tools/latest && rm /tmp/ct.zip
# sdkmanager checks each package against Google's index. The SDK stays writable: Gradle installs the
# NDK, CMake and platforms the generated project names (listed in the build log).
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platform-tools" "build-tools;36.0.0" >/dev/null && chmod -R a+rwX ${SDK}
COPY apktool.jar bundletool.jar /opt/
RUN mkdir -p ${SRC_DIR} ${BHOME}/work/_temp && chmod -R 0777 ${BHOME}
EOF
ws_track_image "$TOOLS_IMG"
targs=(--platform "$PLATFORM" -t "$TOOLS_IMG" -f "${W}/tools/Containerfile"); [[ "$WS_ENGINE" != podman ]] || targs=(--format docker --layers=false "${targs[@]}")
bg_wait "${CTR[@]}" build "${targs[@]}" "${W}/tools" || nov "Tools image build failed (network or registry?); see the output above."

if [[ -n "$FEE" ]]; then
  ws_section "FEE ADDRESS"
  # The official bundle packs its strings without separators: the checksum (bech32m) tells the end.
  cat > "${W}/fee.py" <<'EOF'
import re, sys, zipfile
C = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l'
def valid(s):
    if any(c not in C for c in s[6:]): return False
    k = 1
    for v in [ord(c) >> 5 for c in 'spark'] + [0] + [ord(c) & 31 for c in 'spark'] + [C.index(c) for c in s[6:]]:
        t = k >> 25; k = (k & 0x1ffffff) << 5 ^ v
        for i, g in enumerate((0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3)): k ^= g if t >> i & 1 else 0
    return k == 0x2bc830a3
b = zipfile.ZipFile(sys.argv[1]).read('assets/index.android.bundle')
found = {s[:n] for s in (m.decode() for m in re.findall(rb'spark1[0-9a-z]{20,200}', b)) for n in range(26, len(s) + 1) if valid(s[:n])}
print(' '.join(sorted(found)))
EOF
  # shellcheck disable=SC2046
  FEE_OFF="$(ws_ctr run --rm --platform "$PLATFORM" $(ws_user_flags) -v "${W}:/w:ro" --entrypoint python3 "$TOOLS_IMG" /w/fee.py "/w/official/${OFFICIAL[0]##*/}")" || nov "Could not read the official bundle for its fee address."
  ws_info "Fee address in the official APK: ${FEE_OFF:-none found}"
  if [[ "$FEE" == "$FEE_FAKE" ]]; then
    ws_warn "Upstream's source does not publish it, and its build stops without one. Ours uses a FAKE address, not the official one: ${FEE}"
    FEE_NOTE="Fee address (${FEE_VAR}): not in upstream's source. The official APK holds ${FEE_OFF:-none that this script finds}; our build used a fake one, ${FEE}, so the JavaScript bundle must differ."
  else
    ws_info "Fee address in the source at ${TAG}, used in our build: ${FEE}"
    FEE_NOTE="Fee address (${FEE_VAR}): ${FEE}, from upstream's source; the official APK holds ${FEE_OFF:-none that this script finds}."
  fi
fi

ws_section "BUILD (${MODE}: $([[ "$MODE" == play ]] && echo "EAS production profile, AAB" || echo "upstream's scripts/fdroid-build-apk.sh ${ARCH}"))"
ENVV=(-e "EXPO_PUBLIC_BREEZ_API_KEY=${BKEY}" -e "PASSKEY_RP_ID=${RPID}" -e "EXPO_PUBLIC_OPEN_FOOD_FACTS_EMAIL=${OFF_EMAIL}")
[[ -z "$FEE" ]] || ENVV+=(-e "${FEE_VAR}=${FEE}")
rc=0
if [[ "$MODE" == play ]]; then
  # EAS Build, profile production (eas.json): APP_VARIANT=production, its GRADLE_OPTS and Node (read
  # from the tag's eas.json, through "extends"; another Node there ends without a verdict), the EAS
  # environment's values, EAS_BUILD and the commit EAS sets; npm ci, expo prebuild, :app:bundleRelease
  # in EAS's working directory, Gradle's home where EAS has it (the native libraries embed its path;
  # Java would take the home from the passwd entry, not $HOME).
  # shellcheck disable=SC2046
  ctr build "${W}/build.log" $(ws_user_flags) -e HOME=/home/expo -e GRADLE_USER_HOME=/home/expo/.gradle "${ENVV[@]}" -e APP_VARIANT=production \
    -e EAS_BUILD=true -e EAS_BUILD_PLATFORM=android -e EAS_BUILD_PROFILE=production -e "EAS_BUILD_GIT_COMMIT_HASH=${COMMIT}" \
    -v "${W}/src:${EAS_DIR}" -v "${W}/gradle:/home/expo/.gradle" -v "${W}/built:/out" -w "$EAS_DIR" --entrypoint bash "$TOOLS_IMG" -c '
    set -eu
    echo "node $(node --version), npm $(npm --version), $(java -version 2>&1 | head -n1)"
    eas() { node -p "const b=require(\"./eas.json\").build,g=n=>{const p=b[n];return $1??(p.extends?g(p.extends):\"\")};g(\"production\")"; }
    en="$(eas p.node)" || exit 34
    [ "v$en" = "$(node --version)" ] || { echo "eas.json asks for Node $en"; exit 35; }
    GRADLE_OPTS="$(eas "p.android?.env?.GRADLE_OPTS??p.env?.GRADLE_OPTS")" || exit 34
    if [ -n "$GRADLE_OPTS" ]; then export GRADLE_OPTS; else unset GRADLE_OPTS; fi
    echo "GRADLE_OPTS from eas.json: ${GRADLE_OPTS:-(none)}"
    npm ci --no-audit --no-fund || exit 31
    npx expo prebuild --no-install --platform android || exit 32
    cd android && ./gradlew --no-daemon :app:bundleRelease || exit 33
    cp app/build/outputs/bundle/release/app-release.aab /out/app-release.aab
    echo "SDK after the build: $(cd "$ANDROID_HOME" && ls -d build-tools/* platforms/* ndk/* cmake/* 2>/dev/null | paste -sd" " -)"' || rc=$?
else
  # Upstream's release job (release-production.yml, fdroid-build, ubuntu-24.04): npm ci, then its
  # script, which reads GRADLE_OPTS from eas.json and leaves the APK unsigned. The runner's variables.
  # shellcheck disable=SC2046
  ctr build "${W}/build.log" $(ws_user_flags) -e HOME="$BHOME" -e GRADLE_USER_HOME="${BHOME}/.gradle" "${ENVV[@]}" -e "EXPO_PUBLIC_GIT_COMMIT=${COMMIT}" \
    -e CI=true -e GITHUB_ACTIONS=true -e "TMPDIR=${BHOME}/work/_temp" \
    -v "${W}/src:${GH_DIR}" -v "${W}/gradle:${BHOME}/.gradle" -v "${W}/built:/out" -w "$GH_DIR" --entrypoint bash "$TOOLS_IMG" -c '
    set -eu
    echo "node $(node --version), npm $(npm --version), $(java -version 2>&1 | head -n1)"
    npm ci --no-audit --no-fund || exit 31
    scripts/fdroid-build-apk.sh "$1" /out || exit 33
    echo "SDK after the build: $(cd "$ANDROID_HOME" && ls -d build-tools/* platforms/* ndk/* cmake/* 2>/dev/null | paste -sd" " -)"' sh "$ARCH" || rc=$?
fi
ftbfs_note=""
if [[ "$rc" -ne 0 ]]; then
  [[ "$rc" -ne 90 && "$rc" -lt 128 ]] || nov "Build exited ${rc} (log not written, killed or stopped); no verdict."
  # 34, 35 (Play): the tag's eas.json is not plain JSON (EAS also reads JSON5), or names another Node.
  [[ "$MODE" != play || ( "$rc" -ne 34 && "$rc" -ne 35 ) ]] || nov "eas.json at ${TAG} is not plain JSON or asks for another Node than ${NODE_V} (exit ${rc}; see ${W}/build.log): update the script."
  kind="$(failure_kind "${W}/build.log")"
  [[ "$kind" == source ]] || nov "Build failed (exit ${rc}, ${kind}); not a source error, no verdict. Log: ${W}/build.log"
  ws_error "The build reports a source error at ${TAG}."
  ftbfs_note="Swiss Bitcoin Pay ${VERSION} (${SRC}): the ${MODE} build failed at ${TAG}, commit ${COMMIT}, with a compiler or bundler error. Log: build.log"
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
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "${VNAME:-$VERSION}" "${VCODE:-unknown}" "$1" "${APP_HASH:-unknown}" "${COMMIT:-unknown}" "$d"
  [[ -z "$FEE_NOTE" ]] || printf '\n%s\n' "$FEE_NOTE"
  echo ""
  echo "appHash is the ${SRC:-official APK}'s $([[ "$MODE" == play ]] && echo base.apk || echo APK) as provided (publish this one); the hashes below are labelled."
  for i in "${!LABELS[@]}"; do echo "  ${LABELS[$i]}: official ${OFF_HASH[$i]}"; echo "  ${LABELS[$i]}: built    ${BUILT_HASH[$i]}"; done
  [[ -z "${BUILD_LOCK_FILE:-}" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
if [[ -n "$ftbfs_note" ]]; then
  results ftbfs "source error at ${TAG}"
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
    grep -q '"ecosystem": *"npm"' "$BUILD_LOCK_FILE" || ws_warn "build-lock.json lists no JavaScript packages."
  else ws_warn "No usable build-lock.json (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

# Pairs to compare: official|built, built relative to ${W}.
: > "${W}/cmp/pairs.txt"
if [[ "$MODE" == github ]]; then
  b="built/${APP_ID}_${VCODE}.apk"
  [[ -s "${W}/${b}" ]] || nov "The build exited 0 but left no ${b##*/}."
  echo "official/${OFFICIAL[0]##*/}|${b}" > "${W}/cmp/pairs.txt"
else
  [[ -s "${W}/built/app-release.aab" ]] || nov "The build exited 0 but left no app-release.aab."
  ws_section "RENDER (bundletool: every split the given set holds)"
  # Device spec from the set: its ABI; every language split; each density split in a run of its
  # own (xxhdpi when none); sdkVersion = base.apk's minSdkVersion, which bundletool writes as the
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
  [[ "$MINSDK" =~ ^[0-9]+$ ]] || nov "Could not read base.apk's minSdkVersion."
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
import collections, hashlib, os, re, struct, subprocess, sys, xml.etree.ElementTree as ET, zipfile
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
def hbc(x):  # Hermes bytecode 99: (number of functions, strings in id order)
    h = struct.unpack_from('<8I', x, 32)
    if x[:12] != bytes.fromhex('c61fbc03c103191f63000000') or h[0] != len(x): raise ValueError('not Hermes bytecode 99')
    t = 128 + h[2] * 12 + (h[3] + h[4]) * 4; o = t + h[5] * 4; s = o + h[6] * 8
    out = []
    for e in struct.unpack_from(f'<{h[5]}I', x, t):
        off, n = e >> 1 & 0x7fffff, e >> 24
        if n == 255: off, n = struct.unpack_from('<II', x, o + 8 * off)
        out.append(x[s + off:s + off + n * (1 + (e & 1))])
    return h[2], out
def bundle_note(a, b):  # information only, never the verdict: how much of the JavaScript bundle differs
    out = f'{len(a)} bytes official, {len(b)} built' if len(a) != len(b) else f'{sum(x != y for x, y in zip(a, b))} of {len(a)} bytes differ'
    try:
        (fa, sa), (fb, sb) = hbc(a), hbc(b)
        ca, cb = collections.Counter(sa), collections.Counter(sb)
        oa, ob = sorted((ca - cb).elements()), sorted((cb - ca).elements())
        with open('cmp/bundle-strings.txt', 'w') as f:
            f.writelines(f'official only: {x!r}\n' for x in oa); f.writelines(f'built only: {x!r}\n' for x in ob)
        out += (f'. Hermes packs and numbers all strings together, so one changed string moves most bytes; by content: {len(sa)} strings official, '
                f'{len(sb)} built, {len(oa)} only official, {len(ob)} only built (cmp/bundle-strings.txt); {fa} functions official, {fb} built')
        if fa == fb and [oa, ob] == [[x.encode()] for x in sys.argv[1:3]]: out += '. The fee address is the only string that differs'
    except Exception as e: out += f' (strings not compared: {e})'
    return out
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
        if k == 'assets/index.android.bundle' and where == 'differs':
            open('cmp/bundle.txt', 'w').write(bundle_note(a[k], b[k]) + '\n')
    print(f'{lab}|{nc}|{fsha(off)}|{fsha(bui)}')
EOF
ws_track_container "swissbitcoinpay-${WS_RUN_ID}-cmp"
# shellcheck disable=SC2046
summary="$(ws_ctr run --rm --name "swissbitcoinpay-${WS_RUN_ID}-cmp" --platform "$PLATFORM" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w \
  --entrypoint python3 "$TOOLS_IMG" cmp.py ${FEE:+"$FEE_OFF" "$FEE"})" || nov "Comparison failed."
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
if [[ -s "${W}/cmp/bundle.txt" ]]; then
  FEE_NOTE+="${FEE_NOTE:+ }assets/index.android.bundle: $(cat "${W}/cmp/bundle.txt")."
fi
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(wc -l < "${W}/cmp/accepted.txt" || true)"
results "$verdict"
if [[ "$MODE" == play ]]; then how="EAS production profile rebuilt (Node ${NODE_V}, npm ci, expo prebuild, :app:bundleRelease in ${EAS_DIR}); every given split rendered with bundletool 1.18.3 and paired by its split attribute"
else how="upstream's scripts/fdroid-build-apk.sh ${ARCH} after npm ci (Node ${NODE_V}), at the paths of its GitHub release job"; fi
ws_write_yaml "$verdict" "Swiss Bitcoin Pay ${VERSION} (${VCODE}) ${SRC} vs tag ${TAG}, commit ${COMMIT}.
Build: ${how}. Breez API key, passkey domain and contact e-mail are the ones upstream published, checked against the official APK.${FEE_NOTE:+
${FEE_NOTE}}
Compared: every ZIP entry by SHA-256 of its content. Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -gt 0 ]] && echo ": $(head -n5 "${W}/cmp/counted.txt" | cut -d' ' -f2- | paste -sd';' -)")$([[ -s "${W}/cmp/res-diff.txt" ]] && echo ". Decoded resources: $(head -n4 "${W}/cmp/res-diff.txt" | sed 's/^[^:]*: //' | paste -sd' ' -)"). Accepted (WS #574): ${n_acc// /} (root META-INF signing files, official only; Google Play SourceStamp and manifest labels; resources.arsc when the apktool-decoded res/ trees match)." "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
