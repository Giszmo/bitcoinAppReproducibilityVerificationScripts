#!/usr/bin/env bash
# verusmobile-v0.1.1_build.sh - Verus Mobile (verus.io) Android reproducible build verification
# Version:          v0.1.1
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2027-01-01
# Organization:     WalletScrutiny.com
# App IDs:          com.verusmobile (GitHub release APK, universal)
#                   org.autonomoussoftwarefoundation.verusmobile.android (Google Play split set)
# Project:          https://github.com/VerusCoin/Verus-Mobile
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s), the package name selects the mode; fetch the source in a container
#   (GitHub: tag v<version>; Google Play: the commit of upstream's asf branch in PLAY_SRC); publish
#   the Java/Kotlin modules of upstream's wallet SDK to a local Maven folder, as its README says;
#   pnpm install --frozen-lockfile; Gradle assembleRelease (GitHub) or bundleRelease plus one
#   bundletool render per split (Google Play); compare every ZIP entry, write results.
#   Not rebuilt: ready-made libraries. They are listed with their sha256 (#1034).
#   Library ws-rb-core (#1023); build-lock.json (#1000).
# Changelog: script-notes/android/com.verusmobile/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="verusmobile-v0.1.1_build.sh"
SCRIPT_VERSION="v0.1.1"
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
      printf '%s\n' "$h" | "${c[@]}" run --rm -i --entrypoint curl "$CURL_IMG" -fsSL --retry 3 --retry-max-time 120 --max-time 1800 -H @- "$1" > "$2" && return 0
    else
      "${c[@]}" run --rm --entrypoint curl "$CURL_IMG" -fsSL --retry 3 --retry-max-time 120 --max-time 1800 "$1" < /dev/null > "$2" && return 0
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

unset CI CI_SERVER RELEASE   # upstream's Gradle file reads the last two; CI is set for Gradle only

GH_ID="com.verusmobile"
PLAY_ID="org.autonomoussoftwarefoundation.verusmobile.android"
REPO_URL="https://github.com/VerusCoin/Verus-Mobile.git"
API_URL="https://api.github.com/repos/VerusCoin/Verus-Mobile/releases/tags"
WSDK_URL="https://github.com/VerusCoin/verus-android-wallet-sdk.git"
# Google Play releases have no tag. version -> commit on the asf branch, and the build number that Play
# shows but the public source does not contain. A new Play release needs a line here.
declare -A PLAY_SRC=(
  [1.1.0-21]="5f5307c01ca216314c055520194f002893d90111 21"
)
# Signing certificates seen on the official files. Another one is reported, it does not stop the run.
declare -A CERT=(
  [github]="dfcf295209c6b09fd0025fd3949ce70d198d136c007fbb27865c74b42fd398e3"
  [play]="9427e63ca3972b95e648b9173f359c5db0625a964d65c93b925f3c554136bdba"
)
# Probe and clone image (aapt/apksigner in build-tools 29.0.3, git, unzip), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# Node by the tag's .nvmrc (index digest; amd64 is used). A new Node upstream needs a line here.
declare -A NODE_PINS=(
  [22.22.3]="docker.io/library/node:22.22.3-bookworm@sha256:2d178f2785b96dfbf62a416ca2e40f50e30150b4ff3320d706f0d96e90600eb3"
)
# pnpm by package.json's packageManager field: sha256 of npm's tarball (npm's sha512 checked too, 2026-12-31).
declare -A PNPM_PINS=([11.5.2]="749dc54fbd3dcde9e414baae32c177ca84770d3fcd69c8816d579adc3e6a2c99")
# Gradle's published checksums: the wrapper jars in both repositories, and the app's distribution
# (its wrapper properties name none; the wallet SDK's do).
declare -A WRAPPER_JARS=(
  [e996d452d2645e70c01c11143ca2d3742734a28da2bf61f25c82bdc288c9e637]="Gradle 6.8 to 7.0"
  [cb0da6751c2b753a16ac168bb354870ebb1e162e9083f116729cec9c781156b8]="Gradle 8.7"
)
declare -A GRADLE_DISTS=([gradle-8.10.2-all.zip]="2ab88d6de2c23e6adae7363ae6e29cbdd2a709e992929b48b6530fd0c7133bd6")
JDK_URL="https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.19%2B10/OpenJDK17U-jdk_x64_linux_hotspot_17.0.19_10.tar.gz"
JDK_SHA256="d8afc263758141a66e0e3aafc321e783f7016696f4eaea067d340a269037d331"
CT_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
CT_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
BUILDLOCK_REV="a9a1d2d517f2ad0b4de1d1b93bc626d460b0735c"      # ws-buildlock 0.5.2
BUILDLOCK_SHA256="fe9e739e3ad485baea3610c347f5879d3e3a497450203316f52102614ede3c97"
PLATFORM="linux/amd64"
# Upstream publishes no build path and the official files show none, so these are neutral. Checkouts,
# caches and Maven Local share one mount, or pnpm would put its store into the checkout.
BHOME="/home/verus" SDK="/opt/android-sdk"
APP_DIR="${BHOME}/Verus-Mobile" WSDK_DIR="${BHOME}/verus-android-wallet-sdk"
MAVEN_REL="android/local-maven/com"
# Ready-made native libraries that touch seeds, keys or signing, named in the notes.
KEYPARTS="libzcashwalletsdk.so (Verus's own Rust wallet library, shielded keys and transactions; AAR in upstream's repo), libconceal.so (encrypts older keychain entries; AAR in upstream's repo), libhermes.so, libhermestooling.so, libreactnative.so and libjsi.so (React Native, run and carry all JavaScript wallet code), libbarhopper_v3.so (Google ML Kit, closed source, reads scanned seeds and keys); and compiled JavaScript packages used as published: BitGoJS, ethers.js, verusid-ts-client, verus-typescript-primitives, blake2b-wasm"

VERSION="" BINARY="" ARCH="" MODE="" APP_ID="" W="" TAG="" REF="" COMMIT="" WSDK_COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
SET_BUILD="" BUILD_NOTE="" MINSDK="" ABIS="" COUNTED=0 BG_PID="" SRC="" HASHES=()
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML
vcode() {  # vcode x.y.z[-b]: upstream's versionCode formula
  local a b c n="${1#*-}"; [[ "$1" == *-* ]] || n=0
  IFS=. read -r a b c <<< "${1%%-*}"; echo $((10#$a * 1000000 + 10#$b * 10000 + 10#$c * 100 + 10#$n))
}

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  a GitHub release APK (VerusWallet-<version>.apk), or a directory holding exactly
                   that one APK, or a Google Play split set (directory: base.apk + split_config.*.apk)
  --version        release version, e.g. 1.1.1-1 (GitHub 1.1.0-20 or later; Google Play: ${!PLAY_SRC[*]});
                   read from the APK when omitted. Without --binary the GitHub release APK is
                   downloaded and checked against the release's published sha256
  --arch           arm64-v8a | armeabi-v7a | x86 | x86_64; checked against the APK(s). The GitHub APK
                   holds all four and is always compared whole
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

VRE='^[0-9]{1,3}\.[0-9]{1,2}\.[0-9]{1,2}(-[0-9]{1,2})?$'
[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
[[ -z "$BINARY" || -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
[[ -z "$VERSION" || "$VERSION" =~ $VRE ]] || inv "Unsupported version string: ${VERSION}"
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
else
  MODE=github
  [[ -z "${PLAY_SRC[$VERSION]:-}" ]] || inv "${VERSION} is a Google Play release: pass its split directory with --binary."
fi

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
WS_CHOWN_IMAGE="$WS_IMG"
TOOLS_IMG="localhost/ws-verusmobile-tools:${WS_RUN_ID}"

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
  local n="verusmobile-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus pnpm/metro network errors as infrastructure and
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
A=/opt/android-sdk/build-tools/29.0.3
b="$($A/aapt dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^\(alt-\)\{0,1\}native-code: //p' | tr -d "'" | tr '\n' ' ' | sed 's/ *$//; s/ \{1,\}/,/g')"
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
min_github() { [[ "$(vcode "$1")" -ge 1010020 ]] || inv "GitHub release ${1} is older than 1.1.0-20, the first one with the source layout this script builds."; }

ws_section "PREPARATION"
if [[ -z "$BINARY" ]]; then
  min_github "$VERSION"
  ws_workspace verusmobile "$VERSION" github; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  fetch "${API_URL}/v${VERSION}" "${W}/release.json"
  rel="$(tr -d ' \n' < "${W}/release.json" | sed 's/{"url":"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | grep -F "\"name\":\"VerusWallet-${VERSION}.apk\"" || true)"
  [[ "$(printf '%s' "$rel" | grep -c . || true)" -eq 1 ]] || nov "Release v${VERSION} has no single VerusWallet-${VERSION}.apk asset."
  want="$(printf '%s' "$rel" | grep -oE '"digest":"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' || true)"
  url="$(printf '%s' "$rel" | grep -oE '"browser_download_url":"https://github\.com/[^"]+\.apk"' | cut -d'"' -f4)"
  [[ -n "$want" && -n "$url" ]] || nov "Release v${VERSION} publishes no sha256 for VerusWallet-${VERSION}.apk."
  ws_info "Downloading ${url##*/} (published sha256 ${want})..."
  fetch "$url" "${W}/official/${url##*/}" "$want"
  OFFICIAL=("${W}/official/${url##*/}") HASHES=("$want")
fi

# Every official APK: package checked first (D2); base.apk (or the GitHub APK) gives the version.
declare -A SPLIT_OF=()
for f in "${OFFICIAL[@]}"; do
  IFS='|' read -r pkg vn vc sp abi min sg < <(probe "$f") || true
  [[ -n "$pkg" ]] || nov "Could not read the manifest of ${f##*/}."
  if [[ "$f" == "${OFFICIAL[0]}" ]]; then
    case "$pkg" in "$GH_ID"|"$PLAY_ID") ;; *) inv "Package mismatch: ${f##*/} is ${pkg}, expected ${GH_ID} or ${PLAY_ID}." ;; esac
    [[ -z "$sp" ]] || inv "${f##*/} declares split '${sp}': pass the whole Play split directory."
    [[ "$MODE" != github || "$pkg" == "$GH_ID" ]] || inv "${f##*/} is the Google Play app (${pkg}): pass the directory with base.apk and its split_config.*.apk files."
    [[ "$MODE" != play || "$pkg" == "$PLAY_ID" ]] || inv "base.apk is ${pkg}, the GitHub release: pass that APK on its own."
    APP_ID="$pkg" VNAME="$vn" VCODE="$vc" ABIS="$abi" MINSDK="$min" SIGNER="$sg" APP_HASH="$(ws_sha256 "$f")"
  else
    [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
    [[ "$vc" == "$VCODE" ]] || inv "${f##*/} is versionCode ${vc}, base.apk ${VCODE}: not one split set."
    [[ "$sg" == "$SIGNER" ]] || inv "${f##*/} is signed by ${sg:-?}, base.apk by ${SIGNER:-?}: not one split set."
    [[ -z "$abi" ]] || ABIS="${ABIS:+$ABIS,}$abi"
  fi
  SPLIT_OF["$f"]="${sp#config.}"
done
[[ "$VNAME" =~ $VRE && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from ${OFFICIAL[0]##*/}."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$VNAME"
[[ "$(vcode "$VERSION")" == "$VCODE" ]] || nov "versionCode ${VCODE} does not follow upstream's formula for ${VERSION}: update the script."
# D3: Play, one ABI split per given set; GitHub, one APK with all four ABIs.
[[ -z "$ARCH" || ",${ABIS}," == *",${ARCH},"* ]] || inv "--arch ${ARCH} but the given APK(s) hold ${ABIS:-no native code}."
if [[ "$MODE" == github ]]; then
  min_github "$VERSION"
  TAG="v${VERSION}" REF="tag v${VERSION}" SRC="GitHub release APK (universal: ${ABIS})"
else
  [[ -n "$ABIS" && "$ABIS" != *,* ]] || inv "The given split set holds native code for '${ABIS:-none}', not one ABI."
  ARCH="$ABIS" SRC="Google Play split set (${#OFFICIAL[@]} APKs)"
  [[ -n "${PLAY_SRC[$VERSION]:-}" ]] || nov "Google Play ${VERSION} has no tag upstream and this script knows no commit for it (known: ${!PLAY_SRC[*]}): update the script."
  read -r COMMIT SET_BUILD <<< "${PLAY_SRC[$VERSION]}"; REF="asf branch commit ${COMMIT:0:8}"
fi
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), minSdk ${MINSDK}, signer ${SIGNER:-unknown}"
[[ "$SIGNER" == "${CERT[$MODE]}" ]] || ws_warn "The signer is not the certificate seen on earlier official ${MODE} files (${CERT[$MODE]})."

[[ -n "$W" ]] || { ws_workspace verusmobile "$VERSION" "$MODE"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp" "${W}/tools" "${W}/build-lock" "${W}/home"
n=0; for f in "${OFFICIAL[@]}"; do
  [[ "$f" -ef "${W}/official/${f##*/}" ]] || cp "$f" "${W}/official/${f##*/}"; n=$((n + 1))
done
A="${W}/home/Verus-Mobile" D="${W}/home/verus-android-wallet-sdk"

ws_section "SOURCE (fetched in a container)"
# The build sees no .git: the official APKs say "NO_SUPPORTED_VCS_FOUND" (version-control-info). The app's
# git data waits in ${W}/git-data, which the build container does not mount, until the build record needs it.
# shellcheck disable=SC2046
ctr clone "${W}/clone.log" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w/home --entrypoint sh "$WS_IMG" -c '
  set -eu
  get() { git init -q "$1"; git -C "$1" remote add origin "$2"; git -C "$1" fetch -q --depth 1 origin "$3" || exit 10; }
  if [ -n "$1" ]; then
    git ls-remote --exit-code --tags "$3" "refs/tags/$1" >/dev/null || exit 20
    get Verus-Mobile "$3" "refs/tags/$1:refs/tags/$1"; cd Verus-Mobile; git checkout -q "refs/tags/$1"
  else get Verus-Mobile "$3" "$2"; cd Verus-Mobile; git checkout -q "$2"; fi
  c="$(git rev-parse HEAD)"; echo "$c" > /w/commit.txt
  { if [ -n "$1" ]; then
      t="$(git cat-file -t "refs/tags/$1" 2>/dev/null || echo missing)"; echo "Tag $1 ($t object) at commit $c."
      if [ "$t" = tag ]; then git tag -v "$1" 2>&1 | tail -n2 || true; fi
    else
      h="$(git ls-remote "$3" refs/heads/asf | cut -f1)"
      echo "No tag for this release: commit $c."; [ "$h" = "$c" ] && echo "It is the head of the asf branch." || echo "The asf branch is now at ${h:-(gone)}."
    fi
    git verify-commit HEAD >/dev/null 2>&1 && echo "Commit signature: valid." || echo "Commit signature: not verified."
  } > /w/tag.txt
  p="$(sed -n "s/.*\"sdk_commit\": *\"\([0-9a-f]\{40\}\)\".*/\1/p" "$5"/github/VerusCoin/verus-android-backend/*/build-provenance.json 2>/dev/null | sort -u)"
  [ "${#p}" -eq 40 ] || exit 30
  echo "$p" > /w/wallet-sdk-commit.txt; cd ..
  get verus-android-wallet-sdk "$4" "$p"; git -C verus-android-wallet-sdk checkout -q "$p"
  mv Verus-Mobile/.git /w/git-data; rm -rf verus-android-wallet-sdk/.git
' sh "$TAG" "$COMMIT" "$REPO_URL" "$WSDK_URL" "$MAVEN_REL" \
  || nov "Could not fetch the source: ${REF} or the wallet SDK commit it names is missing, or the network failed (see ${W}/clone.log)."
want="$COMMIT"; COMMIT="$(cat "${W}/commit.txt" 2>/dev/null || true)"; WSDK_COMMIT="$(cat "${W}/wallet-sdk-commit.txt" 2>/dev/null || true)"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ && ( -z "$want" || "$COMMIT" == "$want" ) ]] || nov "Could not read the commit of ${REF}."
ws_ok "Verus Mobile ${COMMIT}, wallet SDK ${WSDK_COMMIT}"

# The source must describe the version of the official file; Play's build number is added here.
G="${A}/android/app/build.gradle"
gv() { sed -n "s/^def version$1 = \([0-9]\{1,3\}\)$/\1/p" "$G" 2>/dev/null; }
src_build="$(gv Build)"
[[ "$(gv Major).$(gv Minor).$(gv Revision)" == "${VERSION%%-*}" && -n "$src_build" ]] || nov "android/app/build.gradle at ${REF} does not describe ${VERSION%%-*}: update the script."
if [[ -n "$SET_BUILD" ]]; then
  [[ "$src_build" == 0 ]] || nov "versionBuild at ${REF} is ${src_build}, not 0: update the script."
  sed -i "s/^def versionBuild = 0\$/def versionBuild = ${SET_BUILD}/" "$G"
  BUILD_NOTE="Build number ${SET_BUILD}: not in the public code. android/app/build.gradle at ${COMMIT:0:8} says versionBuild = 0; this script sets ${SET_BUILD}, the number Google Play shows, so versionCode and versionName can match. Without that change the public code makes ${VERSION%%-*}, not ${VERSION}."
  ws_warn "$BUILD_NOTE"
fi
[[ "$(vcode "${VERSION%%-*}-$(gv Build)")" == "$VCODE" ]] || nov "The source at ${REF} has build number ${src_build}, the official file is ${VERSION}."

# Committed build tools, against Gradle's published checksums (C11).
for f in "$A/android" "$D"; do
  h="$(ws_sha256 "${f}/gradle/wrapper/gradle-wrapper.jar" 2>/dev/null || true)"
  [[ -n "${WRAPPER_JARS[${h:-none}]:-}" ]] || nov "${f#"${W}"/home/}/gradle/wrapper/gradle-wrapper.jar (${h:-missing}) is no wrapper jar this script knows from Gradle."
  ws_ok "${f#"${W}"/home/}/gradle/wrapper/gradle-wrapper.jar ${h}: as published for ${WRAPPER_JARS[$h]}"
done
P="${A}/android/gradle/wrapper/gradle-wrapper.properties"
gd="$(sed -n 's/^distributionUrl=https\\:\/\/services\.gradle\.org\/distributions\/\(gradle-[0-9a-z.-]*\.zip\)$/\1/p' "$P")"
[[ -n "${GRADLE_DISTS[${gd:-none}]:-}" ]] || nov "The app's wrapper wants ${gd:-an unknown Gradle}, this script knows ${!GRADLE_DISTS[*]}: update the script."
grep -q '^distributionSha256Sum=' "$P" || printf '\ndistributionSha256Sum=%s\n' "${GRADLE_DISTS[$gd]}" >> "$P"
grep -q '^distributionSha256Sum=[0-9a-f]\{64\}$' "${D}/gradle/wrapper/gradle-wrapper.properties" || nov "The wallet SDK's wrapper names no Gradle checksum: update the script."
NODE_V="$(tr -d 'v[:space:]' < "${A}/.nvmrc" 2>/dev/null || true)"
[[ -n "${NODE_PINS[${NODE_V:-none}]:-}" ]] || nov "${REF} asks for Node ${NODE_V:-(no .nvmrc)}, this script has ${!NODE_PINS[*]}: update the script."
PNPM_V="$(sed -n 's/.*"packageManager": *"pnpm@\([0-9.]*\)".*/\1/p' "${A}/package.json")"
[[ -n "${PNPM_PINS[${PNPM_V:-none}]:-}" ]] || nov "${REF} asks for pnpm ${PNPM_V:-(none named)}, this script has ${!PNPM_PINS[*]}: update the script."

ws_section "TOOLS IMAGE (node ${NODE_V} by digest; pnpm, JDK 17, cmdline-tools, apktool, bundletool by sha256)"
fetch "$APKTOOL_URL" "${W}/tools/apktool.jar" "$APKTOOL_SHA256"
fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
fetch "https://registry.npmjs.org/pnpm/-/pnpm-${PNPM_V}.tgz" "${W}/tools/pnpm.tgz" "${PNPM_PINS[$PNPM_V]}"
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
# sdkmanager checks each package against Google's index: what upstream's README and both Gradle builds
# name. The SDK stays writable, a missing package is installed by Gradle (listed in the build log).
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platform-tools" "platforms;android-34" "platforms;android-36" \\
  "build-tools;34.0.0" "build-tools;35.0.0" "ndk;27.0.12077973" "cmake;3.22.1" >/dev/null && chmod -R a+rwX ${SDK}
COPY apktool.jar bundletool.jar pnpm.tgz /opt/
RUN mkdir /opt/pnpm && tar -xzf /opt/pnpm.tgz -C /opt/pnpm --strip-components=1 && chmod a+rx /opt/pnpm/bin/pnpm.mjs \\
 && ln -s /opt/pnpm/bin/pnpm.mjs /usr/local/bin/pnpm && mkdir -p ${BHOME} && chmod 0777 ${BHOME}
EOF
ws_track_image "$TOOLS_IMG"
targs=(--platform "$PLATFORM" -t "$TOOLS_IMG" -f "${W}/tools/Containerfile"); [[ "$WS_ENGINE" != podman ]] || targs=(--format docker --layers=false "${targs[@]}")
bg_wait "${CTR[@]}" build "${targs[@]}" "${W}/tools" || nov "Tools image build failed (network or registry?); see the output above."

TASK=":app:assembleRelease"; [[ "$MODE" == github ]] || TASK=":app:bundleRelease"
ws_section "BUILD (${MODE}: wallet SDK modules, pnpm install, Gradle ${TASK})"
# 1. The wallet SDK's Java/Kotlin modules into Maven Local (README: ./gradlew publishToMavenLocal). Its
#    Rust part is left out: the app takes the native backend from the AAR in its own repository.
# 2. pnpm install with the lockfile (upstream's install scripts run: jetify, patch-package).
# 3. Gradle, with a throwaway signing key where upstream has its own keystore.properties. CI=true is
#    upstream's own setting in 1.1.1 (package.json, dist-android); it turns off Metro's file watcher.
rc=0
# shellcheck disable=SC2046
ctr build "${W}/build.log" $(ws_user_flags) -e "HOME=${BHOME}" -e "GRADLE_USER_HOME=${BHOME}/.gradle" -e "ANDROID_USER_HOME=${BHOME}/.android" \
  -v "${W}/home:${BHOME}" -v "${W}/built:/out" -w "$APP_DIR" --entrypoint bash "$TOOLS_IMG" -c '
  set -eu
  echo "node $(node --version), pnpm $(pnpm --version), $(java -version 2>&1 | head -n1)"
  mkdir -p "$HOME/.android" "$HOME/.m2/repository"
  gw() { ./gradlew --no-daemon "-Duser.home=$HOME" "-Dmaven.repo.local=$HOME/.m2/repository" "$@"; }
  cd "$1"; mkdir -p backend-lib/build/rustJniLibs/android
  gw :lightwallet-client-lib:publishToMavenLocal :sdk-lib:publishToMavenLocal :sdk-incubator-lib:publishToMavenLocal -x :backend-lib:cargoBuild || exit 32
  (cd "$HOME/.m2/repository" && find . -name "*.aar" -exec sha256sum {} +) > /out/wallet-sdk-aars.txt
  [ -s /out/wallet-sdk-aars.txt ] || exit 32
  cd "$2"; pnpm install --frozen-lockfile || exit 31
  cd android
  keytool -genkeypair -keystore app/throwaway.keystore -storepass throwaway -keypass throwaway -alias throwaway -keyalg RSA -keysize 2048 \
    -validity 10000 -dname "CN=WalletScrutiny throwaway" 2>/dev/null || exit 34
  printf "storeFile=throwaway.keystore\nstorePassword=throwaway\nkeyAlias=throwaway\nkeyPassword=throwaway\n" > keystore.properties
  echo "=== app Gradle build ==="; CI=true gw "$3" || exit 33
  if [ "$4" = github ]; then cp app/build/outputs/apk/release/*.apk /out/; else cp app/build/outputs/bundle/release/app-release.aab /out/; fi
  # Native libraries compiled here: the link targets in the ninja files that CMake wrote.
  cd ..; find node_modules android -name build.ninja -exec sed -n "s/^build .*\/\(lib[^ \/]*\.so\): CX*_SHARED_LIBRARY_LINKER.*/\1/p" {} + | sort -u > /out/compiled.txt
  echo "SDK after the build: $(cd "$ANDROID_HOME" && ls -d build-tools/* platforms/* ndk/* cmake/* 2>/dev/null | paste -sd" " -)"' \
  sh "$WSDK_DIR" "$APP_DIR" "$TASK" "$MODE" || rc=$?
ftbfs_note=""
if [[ "$rc" -ne 0 ]]; then
  [[ "$rc" -ne 90 && "$rc" -lt 128 ]] || nov "Build exited ${rc} (log not written, killed or stopped); no verdict."
  # Only the app's own Gradle build can be ftbfs. The wallet SDK is built in a shortened way, so a
  # failure there says nothing about upstream's source; pnpm install fails on network or registry.
  case "$rc" in
    33) ;;
    32) nov "The wallet SDK modules could not be published to Maven Local; see ${W}/build.log" ;;
    31) nov "pnpm install failed (network, registry or an install script); see ${W}/build.log" ;;
    *)  nov "The build container failed outside Gradle (exit ${rc}); see ${W}/build.log" ;;
  esac
  sed -n '/^=== app Gradle build ===/,$p' "${W}/build.log" > "${W}/app-build.log"   # only this stage is judged
  kind="$(failure_kind "${W}/app-build.log")"
  [[ "$kind" == source ]] || nov "Build failed (exit ${rc}, ${kind}); not a source error, no verdict. Log: ${W}/build.log"
  ws_error "The build reports a source error at ${REF}."
  ftbfs_note="Verus Mobile ${VERSION} (${SRC}): the ${MODE} build failed at ${REF}, commit ${COMMIT}, with a compiler or bundler error. Log: build.log"
  [[ -z "$BUILD_NOTE" ]] || ftbfs_note+=$'\n'"$BUILD_NOTE"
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
  if [[ -s "${W}/tag.txt" ]]; then d+="$(cat "${W}/tag.txt")"; else d+="${REF}"; fi
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "${VNAME:-$VERSION}" "${VCODE:-unknown}" "$1" "${APP_HASH:-unknown}" "${COMMIT:-unknown}" "$d"
  [[ -z "$BUILD_NOTE" ]] || printf '\n%s\n' "$BUILD_NOTE"
  echo ""
  echo "appHash is the official $([[ "$MODE" == play ]] && echo base.apk || echo APK) as provided (publish this one); the hashes below are labelled."
  for i in "${!LABELS[@]}"; do echo "  ${LABELS[$i]}: official ${OFF_HASH[$i]}"; echo "  ${LABELS[$i]}: built    ${BUILT_HASH[$i]}"; done
  echo ""
  echo "Ready-made parts, not rebuilt by this script (a match does not prove what is inside them; one ABI shown):"
  (cd "$A" && find "$MAVEN_REL" -name '*.aar' -exec sha256sum {} + | sed 's/^/  in the repository: /')
  [[ ! -s "${W}/cmp/libs.txt" ]] || sed 's/^/  /' "${W}/cmp/libs.txt"
  echo "  Parts that touch keys: ${KEYPARTS}."
  [[ ! -s "${W}/built/wallet-sdk-aars.txt" ]] || { echo "Wallet SDK modules built here from ${WSDK_COMMIT}, without its Rust part:"; sed 's/^/  /' "${W}/built/wallet-sdk-aars.txt"; }
  [[ -z "${BUILD_LOCK_FILE:-}" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
if [[ -n "$ftbfs_note" ]]; then
  results ftbfs "source error at ${REF}"
  ws_write_yaml ftbfs "$ftbfs_note" "${HASHES[@]}"
  exit 1
fi

ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
# The app ID is our page's in both modes: the site refuses a build-lock.json with another one, such as
# the GitHub APK's com.verusmobile. With the git data back, the tool also lists the committed binaries.
BUILD_LOCK_FILE=""; BL_SH="${W}/tools/ws-buildlock.sh"; bl_rc=0
mv "${W}/git-data" "${A}/.git" || ws_warn "Could not put the git data back for the build record."
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  ctr lock "${W}/build-lock.log" --user 0 -v "${W}/build-lock:/build-lock" -v "${BL_SH}:/ws-buildlock.sh:ro" -v "${W}/home/.gradle:/g:ro" \
    -v "${A}:/src:ro" -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/src --entrypoint bash "$TOOLS_IMG" /ws-buildlock.sh --out /build-lock --gradle-home /g --src /src \
    --app-id "$PLAY_ID" --version "$VERSION" --platform android --commit "$COMMIT" > /dev/null || bl_rc=$?
  grep -F '[WARN]' "${W}/build-lock.log" || true   # the tool's own warnings, if any
  if [[ "$bl_rc" -eq 0 && -s "${W}/build-lock/build-lock.json" ]] && grep -q '"ecosystem": *"gradle"' "${W}/build-lock/build-lock.json"; then
    BUILD_LOCK_FILE="${W}/build-lock/build-lock.json"; ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (sha256 $(ws_sha256 "$BUILD_LOCK_FILE"))"
    grep -q '"ecosystem": *"npm"' "$BUILD_LOCK_FILE" || ws_warn "build-lock.json lists no JavaScript packages."
  else ws_warn "No usable build-lock.json (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

# Pairs to compare: official|built, built relative to ${W}.
: > "${W}/cmp/pairs.txt"
if [[ "$MODE" == github ]]; then
  b="built/VerusWallet-${VERSION}.apk"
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
        --aapt2="$ANDROID_HOME/build-tools/35.0.0/aapt2" --overwrite
      cd "r-$1" && unzip -q a.apks "splits/*.apk" && ls splits' sh "$d" || nov "bundletool could not render the AAB (see ${W}/built/render-${d}.log)."
  done
  # Pair by each APK's split attribute, never by file name.
  declare -A BUILT_OF=()
  for b in "${W}"/built/r-*/splits/*.apk; do
    IFS='|' read -r pk _ _ sp _ < <(probe "$b") || true; [[ -n "$pk" ]] || nov "Could not read the manifest of the built ${b##*/}."
    sp="${sp#config.}"; BUILT_OF["${sp:-base}"]="${b#"${W}"/}"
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
NOTE = re.compile(rb'\x04\0\0\0\x14\0\0\0\x03\0\0\0GNU\0(.{20})', re.S)  # linker build ID (sha1)
def size_note(a, b):  # information only, never the verdict: how much of one entry differs
    if len(a) != len(b): return f'{len(a)} bytes official, {len(b)} built'
    out = f'{sum(x != y for x, y in zip(a, b))} of {len(a)} bytes differ'
    ma, mb = NOTE.search(a), NOTE.search(b)
    if a[:4] == b'\x7fELF' and ma and mb and ma.start() == mb.start() and a[:ma.start(1)] == b[:mb.start(1)] and a[ma.end(1):] == b[mb.end(1):]:
        out += ', all in the 20-byte linker build ID; counted as a difference'
    return out
cnt, acc, inf, lib = (open(f'cmp/{n}.txt', 'w') for n in ('counted', 'accepted', 'sizes', 'libs'))
made = set(open('built/compiled.txt').read().split())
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
        if where == 'differs': inf.write(f'{lab}: {k}: {size_note(a[k], b[k])}\n')
    libs = sorted(k for k in a if re.fullmatch(r'lib/[^/]+/[^/]+\.so', k))
    one = 'lib/arm64-v8a/' if any(k.startswith('lib/arm64-v8a/') for k in libs) else libs[0].rsplit('/', 1)[0] + '/' if libs else ''
    for k in (k for k in libs if k.startswith(one)):
        if os.path.basename(k) not in made:
            lib.write(f'{k} in the official APK: {hashlib.sha256(a[k]).hexdigest()}{"" if a[k] == b.get(k) else " (ours differs)"}\n')
    print(f'{lab}|{nc}|{fsha(off)}|{fsha(bui)}')
EOF
ws_track_container "verusmobile-${WS_RUN_ID}-cmp"
# shellcheck disable=SC2046
summary="$(ws_ctr run --rm --name "verusmobile-${WS_RUN_ID}-cmp" --platform "$PLATFORM" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w \
  --entrypoint python3 "$TOOLS_IMG" cmp.py)" || nov "Comparison failed."
while IFS='|' read -r lab nc oh bh; do
  [[ -n "$lab" ]] || continue
  LABELS+=("$lab") NCOUNT+=("$nc") OFF_HASH+=("$oh") BUILT_HASH+=("$bh"); COUNTED=$((COUNTED + nc))
  ws_info "${lab}: ${nc} differing"
done <<< "$summary"
[[ "${#LABELS[@]}" -eq "$n" ]] || nov "Comparison returned ${#LABELS[@]} result(s) for ${n} APKs."
ws_diff_preview "${W}/cmp/counted.txt"
if [[ -s "${W}/cmp/sizes.txt" ]]; then echo "How much differs (first 10; full list: ${W}/cmp/sizes.txt):"; head -n10 "${W}/cmp/sizes.txt" | sed 's/^/  /'; fi
# D6: a resources.arsc that differs is shown decoded (apktool), line by line.
for o in "${W}"/cmp/dec/*_o; do
  [[ -d "$o/res" && -d "${o%_o}_b/res" ]] && diff -r "$o/res" "${o%_o}_b/res" | grep -E '^[<>]' | sed -E "s/^< +/official /; s/^> +/built /; s|^|${o##*/}: |" >> "${W}/cmp/res-diff.txt" || true
done
ws_diff_preview "${W}/cmp/res-diff.txt"

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(wc -l < "${W}/cmp/accepted.txt" || true)"
n_ids="$(grep -c 'linker build ID' "${W}/cmp/sizes.txt" || true)"
results "$verdict"
how="Java/Kotlin modules of the Verus wallet SDK at ${WSDK_COMMIT} published to Maven Local (without its Rust part), pnpm ${PNPM_V} install --frozen-lockfile, Gradle ${TASK} (Node ${NODE_V}, JDK 17)"
[[ "$MODE" == github ]] || how+="; every given split rendered with bundletool 1.18.3 and paired by its split attribute"
ws_write_yaml "$verdict" "Verus Mobile ${VERSION} (${VCODE}) ${SRC} vs ${REF}, commit ${COMMIT}.
Build: ${how}.${BUILD_NOTE:+
${BUILD_NOTE}}
Compared: every ZIP entry by SHA-256 of its content. Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -gt 0 ]] && echo ": $(head -n5 "${W}/cmp/counted.txt" | cut -d' ' -f2- | paste -sd';' -)")$([[ "$n_ids" -gt 0 ]] && echo ". ${n_ids} of them differ only in the 20-byte linker build ID; they count")$([[ -s "${W}/cmp/res-diff.txt" ]] && echo ". Decoded resources: $(head -n4 "${W}/cmp/res-diff.txt" | sed 's/^[^:]*: //' | paste -sd' ' -)"). Accepted (WS #574): ${n_acc// /} (root META-INF signing files, official only; Google Play SourceStamp and manifest labels; resources.arsc when the apktool-decoded res/ trees match).
Ready-made parts that touch keys, not rebuilt: ${KEYPARTS}." "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
