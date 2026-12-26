#!/usr/bin/env bash
# stackwallet-v0.2.0_build.sh - Stack Wallet (com.cypherstack.stackwallet) Android reproducible build verification
# Version:          v0.2.0
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-26
# Organization:     WalletScrutiny.com
# App ID:           com.cypherstack.stackwallet
# Project:          https://github.com/cypherstack/stack_wallet
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s); clone the commit the official libapp.so names (else tag
#   build_<number>); stop if the official libraries come from another Flutter or Go than pinned here;
#   build a toolchain image; run upstream's prebuild.sh, build_app.sh and flutter build in the
#   maintainer's folder layout; compare every ZIP entry: a GitHub release APK as built, a Google Play
#   split set or universal APK after rendering with bundletool. Library ws-rb-core (#1023);
#   build-lock.json (#1000). API keys found only in the official app are counted, never shown.
#   WS_KEEP=1 keeps images, containers and sources. WS_MIN_FREE_GB: free GB asked for (default 70).
# Changelog: script-notes/android/com.cypherstack.stackwallet/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="stackwallet-v0.2.0_build.sh"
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
# A1: curl runs in a pinned container; GITHUB_TOKEN goes to it on stdin (GitHub only).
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

APP_ID="com.cypherstack.stackwallet"
APP_NAME="Stack Wallet"
REPO="cypherstack/stack_wallet"
REPO_URL="https://github.com/${REPO}.git"
RELEASES_URL="https://api.github.com/repos/${REPO}/releases?per_page=100"
# Probe, git and apktool image (build-tools 29.0.3, apktool 2.4.1), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# python:3.13-slim: reads GitHub's release list and compares the APKs.
PY_IMG="docker.io/library/python@sha256:608ead88b4be5e5f73e861b3fc7cc07076c9565a907051140a252e4d7be36534"
APT_SNAPSHOT="20261220T000000Z"
# Read from the official 2.7.5 libraries: Dart in libflutter.so, Go in libmwebd.so. Upstream's
# Dockerfile names Flutter 3.47.2 and Go 1.24.13. Each plugin pins its own Rust version.
FLUTTER_VERSION="3.47.7" DART_VERSION="3.13.5" GO_VERSION="1.24.4"
RUST_VERSIONS="1.89.0 1.90.0 1.94.1"
# Must be the version named in the bundle (from AGP 9.1.1); checked before rendering.
BUNDLETOOL_VERSION="1.18.3"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
BUILDLOCK_VERSION="0.5.0"
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"
# The maintainer's folder: its path is inside the official native libraries.
BSRC="/home/diego/Desktop/releases/stack_wallet"
PLATFORM="linux/amd64"
MIN_FREE_GB="${WS_MIN_FREE_GB:-70}"

VERSION="" BINARY="" ARCH="" KIND="" W="" TAG="" TAG_NOTE="" COMMIT="" HOW="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
MSDK="" ABIS="" GH_NOTE="" SRC="" BUILD_NUM="" COUNTED=0 BG_PID="" STORE="" SPACE0="" HASHES=()
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML
stop() { WS_NO_VERDICT=1; exit 1; }  # after a nov in a subshell

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--commit <sha>] [--type <t>]
  --binary, --apk  a GitHub release APK, a universal APK made by Google Play, or a directory with
                   one full APK or a Google Play split set (base APK + config splits, any names)
  --version        e.g. 2.7.5; read from the APK when omitted. Without --binary, that version's APK
                   is downloaded from GitHub and checked against the sha256 GitHub publishes
  --arch           arm64-v8a | armeabi-v7a | x86_64 | universal (all ABIs in one APK); checked against
                   the APK(s); picks the GitHub download (arm64-v8a when omitted)
  --commit         full source commit; by default the one the official libapp.so names, else the tag
  --type           accepted for ABS; unused
Environment and exit codes: see the top of this script
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --commit)       ws_require_value "$1" "${2:-}"; COMMIT="$2" HOW="given with --commit"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
[[ -z "$BINARY" || -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Unsupported version string: ${VERSION}"
[[ -z "$COMMIT" || "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || inv "--commit needs the full 40-digit commit ID."
[[ "$MIN_FREE_GB" =~ ^[0-9]{1,5}$ ]] || inv "WS_MIN_FREE_GB must be a whole number of GB, not '${MIN_FREE_GB}'."
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|universal) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
declare -a GIVEN=()
if [[ -d "$BINARY" ]]; then
  BINARY="$(realpath "$BINARY")"
  mapfile -t GIVEN < <(find "$BINARY" -maxdepth 1 -type f ! -name '.*' | sort)
  [[ "${#GIVEN[@]}" -gt 0 ]] || inv "${BINARY} holds no files."
elif [[ -n "$BINARY" ]]; then GIVEN=("$(realpath "$BINARY")"); fi

ws_results_init
ws_engine
CTR=(docker) UF=(--user "$(id -u):$(id -g)")
# Rootless podman: root in the container is the caller outside. keep-id would copy the whole image.
[[ "$WS_ENGINE" != podman ]] || { CTR=(podman --cgroup-manager=cgroupfs); UF=(--user 0:0); }
WS_CHOWN_IMAGE="$WS_IMG"
APP_IMG="localhost/stackwallet-build:${WS_RUN_ID}"
BUILD_CTR="stackwallet-${WS_RUN_ID}-build"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1 (a 403 from GitHub is its anonymous limit: set GITHUB_TOKEN)"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
# Free GB of the container storage; empty when the host cannot see it.
free_gb() { df -Pk -- "$STORE" 2>/dev/null | awk 'NR == 2 {printf "%d", $4 / 1048576}' || true; }
# At exit, unless WS_KEEP=1: this run's containers, the source, decoded APKs and the .apks file go.
ws_cleanup_hook() {
  local x="$BG_PID"
  [[ -z "$x" ]] || { kill $(cat "/proc/$x/task/$x/children" 2>/dev/null) "$x"; wait "$x"; } 2>/dev/null || true
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  big_rm || { ws_hand_back; big_rm; } || ws_warn "Could not remove ${W}/src and the decoded APKs."
}
big_rm() { rm -rf -- "${W}/src" "${W}/cmp/dec" "${W}/built/r.apks" 2>/dev/null; }
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bash -c 'trap "" TTOU; l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" & BG_PID=$!
  wait "$BG_PID" || rc=$?
  BG_PID=""; return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container, writing as the caller, through logged
  local n="stackwallet-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "${UF[@]}" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus network, memory and toolchain errors of Dart, Cargo
# and git (infrastructure, checked first) and Dart and Rust compiler errors (source).
failure_kind() {
  local hit
  hit="$(grep -m1 -E 'SocketException|HandshakeException|HttpException|ClientException|Failed host lookup|Could not resolve host|unable to access|spurious network error|error: failed to (get|download|fetch)|RPC failed|early EOF|signal: 9|SIGKILL|out of memory|Cannot allocate memory|daemon disappeared|No space left|error\[E(0463|0514)\]|linker .* not found|rustup could not|error: toolchain ' "$1" 2>/dev/null || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(ws_gradle_failure_kind "$1")"
  [[ "$hit" != unknown ]] || ! grep -qE '\.dart:[0-9]+:[0-9]+: Error: |(^|[[:space:]])error\[E[0-9]{4}\]: ' "$1" 2>/dev/null || hit=source
  echo "$hit"
}

# Input form, from the manifest: fused.modules = universal APK made by Google Play; split or
# requiredSplitTypes = part of a split set; none = an APK straight from Gradle.
read -r -d '' PROBE_SH <<'EOP' || true
A=/opt/android-sdk/build-tools/29.0.3
b="$($A/aapt dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^native-code: //p' | tr -d "'" | tr ' ' ',')"
t="$(printf '%s\n' "$b" | sed -n "s/^sdkVersion:'\([0-9]*\)'.*/\1/p")"
s="$($A/apksigner verify --print-certs "$1" 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
x="$($A/aapt dump xmltree "$1" AndroidManifest.xml 2>/dev/null)"; k=unread
if printf '%s\n' "$x" | grep -q '^ *E: manifest'; then
  if printf '%s\n' "$x" | grep -q 'fused\.modules'; then k=universal
  elif printf '%s\n' "$x" | grep -qE 'requiredSplitTypes|split="'; then k=split
  else k=fat; fi
fi
echo "${n}|$(g versionName)|$(g versionCode)|$(g split)|${abi}|${t}|${s}|${k}"
EOP

probe() {  # probe APK: one |-separated line, see PROBE_SH. No verdict when the container fails.
  local d out
  d="$(cd "$(dirname "$1")" && pwd -P)"
  out="$(ws_ctr run --rm --platform "$PLATFORM" -v "${d}:/a:ro" --entrypoint sh "$WS_IMG" -c "$PROBE_SH" sh "/a/$(basename "$1")")" \
    && out="$(printf '%s\n' "$out" | tail -n1)" && [[ "$out" == *'|'*'|'*'|'*'|'*'|'*'|'*'|'* ]] \
    || nov "Could not run the APK probe container (${WS_IMG}) on ${1##*/}."
  printf '%s\n' "$out"
}
# gh_apks FILE NAME: the release assets with that name, as tag|url|sha256.
gh_apks() {
  ws_ctr run --rm -i --platform "$PLATFORM" --entrypoint python3 "$PY_IMG" -c '
import json, sys
for r in json.load(sys.stdin):
    for a in r["assets"]:
        if a["name"] == sys.argv[1]: print(r["tag_name"], a["browser_download_url"], (a.get("digest") or "").removeprefix("sha256:"), sep="|")' "$2" < "$1"
}

ws_section "PREPARATION"
if [[ -z "$BINARY" ]]; then
  ws_workspace stackwallet "$VERSION" github; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  # Release tags carry the build number, not the version, so the file name picks the release.
  a="${ARCH:-arm64-v8a}"; [[ "$a" == universal ]] && a="sw-v${VERSION}-release.apk" || a="sw-v${VERSION}-${a}-release.apk"
  fetch "$RELEASES_URL" "${W}/releases.json"
  rows="$(gh_apks "${W}/releases.json" "$a")" || nov "Could not read GitHub's release list."
  [[ "$(grep -c . <<< "$rows")" -eq 1 ]] || nov "GitHub's latest 100 releases do not hold exactly one ${a}."
  IFS='|' read -r rel u want <<< "$rows"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "GitHub publishes no sha256 for ${a}."
  fetch "$u" "${W}/official/${a}" "$want"
  GIVEN=("${W}/official/${a}") HASHES=("$want") GH_NOTE="Downloaded from GitHub release ${rel}, with the sha256 GitHub publishes."
fi

# Every given file by content (D2). The one without a split attribute is the full or base APK.
declare -A SPLIT_OF=()
base="" base_abi=""
for f in "${GIVEN[@]}"; do
  pl="$(probe "$f")" || stop
  IFS='|' read -r pkg vn vc sp abi ms sg k <<< "$pl"
  [[ -n "$pkg" ]] || inv "${f##*/} is not an APK (no manifest)."
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
  SPLIT_OF["$f"]="${sp#config.}|${vc}|${sg}|${abi}"
  if [[ -z "$sp" ]]; then
    [[ -z "$base" ]] || inv "${base##*/} and ${f##*/} are both full or base APKs: give one split set or one APK."
    base="$f" VNAME="$vn" VCODE="$vc" MSDK="$ms" SIGNER="$sg" base_abi="$abi" KIND="$k"
  fi
done
[[ -n "$base" ]] || inv "No base APK: give the whole split set."
[[ "$KIND" != unread ]] || nov "Could not read the manifest of ${base##*/}: input form unknown."
[[ "$VNAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from ${base##*/}."
OFFICIAL=("$base"); dens="" langs=""
declare -A DPI=([ldpi]=120 [mdpi]=160 [tvdpi]=213 [hdpi]=240 [xhdpi]=320 [xxhdpi]=480 [xxxhdpi]=640)
for f in "${GIVEN[@]}"; do
  [[ "$f" != "$base" ]] || continue
  IFS='|' read -r sp vc sg abi <<< "${SPLIT_OF[$f]}"
  [[ "$vc" == "$VCODE" ]] || inv "${f##*/} is versionCode ${vc}, the base ${VCODE}: not one split set."
  [[ "$sg" == "$SIGNER" ]] || inv "${f##*/} is signed by ${sg:-?}, the base by ${SIGNER:-?}: not one split set."
  case "$sp" in
    arm64_v8a|armeabi_v7a|x86_64) ABIS="${ABIS:+$ABIS,}$abi" ;;
    ldpi|mdpi|tvdpi|hdpi|xhdpi|xxhdpi|xxxhdpi) dens="${dens:+$dens }$sp" ;;
    [a-z][a-z]|[a-z][a-z][a-z]|[a-z][a-z]_[A-Z][A-Z]) langs+="${langs:+,}\"${sp/_/-}\"" ;;
    *) ws_warn "${f##*/}: split '${sp}' of an unknown kind; a difference unless bundletool makes it." ;;
  esac
  OFFICIAL+=("$f"); SPLIT_OF["$f"]="$sp"
done
SPLIT_OF["$base"]=""; n="${#OFFICIAL[@]}"
APP_HASH="$(ws_sha256 "$base")"
if [[ "$KIND" == split ]]; then
  [[ "$n" -gt 1 ]] || inv "${base##*/} is one file of a Google Play split set: give the whole set as a directory."
  [[ "$ABIS" =~ ^(arm64-v8a|armeabi-v7a|x86_64)$ ]] || inv "The split set must hold one ABI split; it holds: ${ABIS:-none}."
  [[ "$dens" != *" "* ]] || inv "The split set holds several density splits (${dens}): give the set of one device."
  [[ -z "$ARCH" || "$ARCH" == "$ABIS" ]] || inv "--arch ${ARCH}, but the split set is ${ABIS}."
  [[ "$MSDK" =~ ^[0-9]+$ ]] || nov "Could not read minSdkVersion from ${base##*/}."
  [[ -n "$dens" ]] || { dens=xxhdpi; ws_warn "No density split given: bundletool renders for xxhdpi (480)."; }
  ARCH="$ABIS" SRC="Google Play split set (${n} APKs, ${ABIS})"
else
  [[ "$n" -eq 1 ]] || inv "${base##*/} is a full APK (${KIND}): give it without config splits."
  [[ -n "$base_abi" ]] || inv "${base##*/} holds no native code: not a full ${APP_NAME} APK."
  [[ -z "$ARCH" || ",${base_abi}," == *",${ARCH},"* || ( "$ARCH" == universal && "$base_abi" == *,* ) ]] || inv "--arch ${ARCH}, but ${base##*/} holds ${base_abi}."
  ARCH="$base_abi"
  [[ "$KIND" == fat ]] && SRC="APK as Gradle builds it (GitHub release form)" || SRC="universal APK made by Google Play"
fi
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), ${ARCH}, signer ${SIGNER:-unknown}"
ws_info "inputKind: ${KIND}"

[[ -n "$W" ]] || { ws_workspace stackwallet "$VNAME" "$KIND"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp/dec" "${W}/tools" "${W}/build-lock"
for f in "${OFFICIAL[@]}"; do [[ "$f" -ef "${W}/official/${f##*/}" ]] || cp "$f" "${W}/official/${f##*/}" || nov "Could not copy ${f##*/} into the workspace."; done
# flutter build apk --split-per-abi adds this to the version code.
declare -A ABI_ADD=([armeabi-v7a]=1000 [arm64-v8a]=2000 [x86_64]=4000)
BUILD_NUM="$VCODE"; [[ "$KIND" != fat || "$ARCH" == *,* ]] || BUILD_NUM=$((VCODE - ${ABI_ADD[$ARCH]:-$VCODE}))
[[ "$BUILD_NUM" -gt 0 ]] || nov "Version code ${VCODE} does not fit a per-ABI APK for ${ARCH}."

ws_section "SOURCE (cloned in a container)"
TAG="build_${BUILD_NUM}"; rc=0
ctr clone "${W}/clone.log" -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$WS_IMG" -c '
  git clone --quiet --no-checkout --filter=blob:none "$1" src && cd src && git rev-list --all > ../revs.txt && [ -s ../revs.txt ] || exit 10
  git rev-parse -q --verify "refs/tags/$2^{commit}" > ../tagcommit.txt || :' sh "$REPO_URL" "$TAG" || rc=$?
[[ "$rc" -eq 0 ]] || nov "Clone of ${REPO_URL} failed (exit ${rc}; see ${W}/clone.log)."
tag_commit="$(cat "${W}/tagcommit.txt")"
# Prints upstream commit IDs and the Dart and Go versions; no other string of the app.
cat > "${W}/tools/info.py" <<'EOP'
import re, sys, zipfile
revs, libs = set(open('revs.txt').read().split()), {}
for p in sys.argv[1:]:
    with zipfile.ZipFile(p) as z:
        for n in z.namelist():
            if n.startswith('lib/'): s = n.split('/')[-1]; libs[s] = libs.get(s, b'') + z.read(n)
def seen(lib, rx): return sorted({m.decode() for m in re.findall(rx, libs.get(lib, b''))})
print('commit', *[c for c in seen('libapp.so', rb'(?<![0-9a-f])[0-9a-f]{40}(?![0-9a-f])') if c in revs])
print('dart', *seen('libflutter.so', rb'[0-9]+\.[0-9]+\.[0-9]+(?= \((?:stable|beta|dev|main)\))'))
print('go', *seen('libmwebd.so', rb'go[0-9]+\.[0-9]+\.[0-9]+'))
EOP
off=(); for f in "${OFFICIAL[@]}"; do off+=("official/${f##*/}"); done
ctr info "${W}/info.txt" -v "${W}:/w:ro" -w /w --entrypoint python3 "$PY_IMG" tools/info.py "${off[@]}" || nov "Could not read the official native libraries (see ${W}/info.txt)."
val() { sed -n "s/^$1 *//p" "${W}/info.txt" | tr -d '\r'; }
read -ra named <<< "$(val commit)"
if [[ -n "$COMMIT" ]]; then grep -qx "$COMMIT" "${W}/revs.txt" || inv "--commit ${COMMIT} is not in ${REPO_URL}."
elif [[ "${#named[@]}" -eq 1 ]]; then COMMIT="${named[0]}" HOW="named in the official libapp.so"
elif [[ -z "$tag_commit" ]]; then nov "No tag ${TAG}, and the official libapp.so names ${#named[@]} upstream commits. Give --commit."
elif [[ "${#named[@]}" -eq 0 ]]; then COMMIT="$tag_commit" HOW="from tag ${TAG}; the official libapp.so names no upstream commit"
elif [[ " ${named[*]} " == *" ${tag_commit} "* ]]; then COMMIT="$tag_commit" HOW="from tag ${TAG}; also named in the official libapp.so"
else nov "Tag ${TAG} is none of the ${#named[@]} upstream commits the official libapp.so names. Give --commit."; fi
if [[ -z "$tag_commit" ]]; then TAG_NOTE="Upstream has no tag ${TAG}."
elif [[ "$tag_commit" != "$COMMIT" ]]; then TAG_NOTE="Tag ${TAG} is another commit: ${tag_commit}."; fi
[[ -z "$TAG_NOTE" ]] || ws_warn "$TAG_NOTE"
# Another Flutter or Go version would give differences or errors of our own making.
dart="$(val dart)" go="$(val go)"
ws_info "Official libraries: Dart ${dart:-not found}, ${go:-Go not found}."
[[ "$dart" == "$DART_VERSION" ]] || nov "This script builds with Dart ${DART_VERSION} (Flutter ${FLUTTER_VERSION}), the official APK did not: update the pins."
[[ -z "$go" || "$go" == "go${GO_VERSION}" ]] || nov "This script builds with go${GO_VERSION}, the official APK did not: update the pin."
ctr checkout "${W}/checkout.log" -e HOME=/tmp -v "${W}:/w" -w /w/src --entrypoint sh "$WS_IMG" -c '
  git -c advice.detachedHead=false checkout --quiet "$1" && [ "$(git rev-parse HEAD)" = "$1" ] || exit 10
  sig() { if git cat-file "$1" "$2" | grep -qE "^(gpgsig|-----BEGIN .*SIGNATURE)"; then echo "signed; the signature was not checked against a key."; else echo "not signed."; fi; }
  { echo "Built from commit $1 ($3)."
    if [ "$(cat ../tagcommit.txt)" != "$1" ]; then :
    elif [ "$(git cat-file -t "refs/tags/$2")" != tag ]; then echo "Tag $2 is this commit; it is lightweight, so it has no signature."
    else echo "Tag $2 is this commit; it is annotated and $(sig tag "refs/tags/$2")"; fi
    echo "The commit is $(sig commit HEAD)"
  } > ../tag.txt' sh "$COMMIT" "$TAG" "$HOW" || nov "Checkout of ${COMMIT} failed (see ${W}/checkout.log)."
cat "${W}/tag.txt"
for f in scripts/prebuild.sh scripts/build_app.sh pubspec.lock; do
  [[ -f "${W}/src/${f}" ]] || nov "Commit ${COMMIT} has no ${f}: upstream's recipe changed, the script needs an update."
done

ws_section "DISK SPACE (container storage)"
a='{{.DockerRootDir}}'; [[ "$WS_ENGINE" != podman ]] || a='{{.Store.GraphRoot}}'
STORE="$(ws_ctr info --format "$a" 2>/dev/null || true)"
[[ -z "$STORE" ]] || SPACE0="$(free_gb)"
if [[ "$SPACE0" =~ ^[0-9]+$ ]]; then
  [[ "$SPACE0" -ge "$MIN_FREE_GB" ]] || nov "Not enough disk space in ${STORE}: ${SPACE0} GB free, ${MIN_FREE_GB} GB asked for."
else SPACE0=""; ws_warn "Free space of the container storage unknown (${STORE:-no path}): not checked."; fi

ws_section "TOOLCHAIN IMAGE"
[[ "$KIND" == fat ]] || fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
BL_SH="${W}/tools/ws-buildlock.sh"; blm=()
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then chmod 0644 "$BL_SH"; blm=(-v "${BL_SH}:/ws-buildlock.sh:ro")
else ws_warn "No ws-buildlock.sh with the expected sha256: this run writes no build-lock.json."; fi
mkdir -p "${W}/tools/ctx"
# SDK packages: upstream's list. sdkmanager has no older platforms;* revisions to pin.
cat > "${W}/tools/Containerfile" <<'EOD'
FROM docker.io/library/ubuntu@sha256:008173c23f95b170204355c12626cb5a965d779a7e1283b09e9cffbb1bf33ca3
ARG SNAPSHOT
ARG FLUTTER
ARG DART
ARG GO
ARG RUST
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 LC_ALL=C.UTF-8 HOME=/home/diego FLUTTER_SUPPRESS_ANALYTICS=true
ENV ANDROID_HOME=/home/diego/Android/Sdk ANDROID_SDK_ROOT=/home/diego/Android/Sdk JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/flutter/bin:/home/diego/.cargo/bin:/usr/local/go/bin:/home/diego/Android/Sdk/cmdline-tools/latest/bin
# No CA certificates at first; apt checks Ubuntu's signature on the lists either way.
RUN printf 'Types: deb\nURIs: https://snapshot.ubuntu.com/ubuntu/%s\nSuites: noble noble-updates noble-security\nComponents: main universe\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$SNAPSHOT" > /etc/apt/sources.list.d/ubuntu.sources \
 && printf 'Acquire::Check-Valid-Until "false";\nAcquire::Retries "3";\nAPT::Update::Error-Mode "any";\n' > /etc/apt/apt.conf.d/99ws \
 && apt-get -o Acquire::https::Verify-Peer=false update \
 && apt-get -o Acquire::https::Verify-Peer=false install -y --no-install-recommends ca-certificates \
 && apt-get update && apt-get install -y --no-install-recommends \
      curl wget file git gnupg python3 unzip zip xz-utils rsync build-essential cmake ninja-build pkg-config \
      clang libclang-dev libssl-dev zlib1g-dev libstdc++-12-dev openjdk-21-jdk-headless \
 && rm -rf /var/lib/apt/lists/*
# Rootless podman cannot set the foreign owners some archives name.
RUN printf '#!/bin/sh\nexec /usr/bin/tar --no-same-owner "$@"\n' > /usr/local/bin/tar && chmod 0755 /usr/local/bin/tar
RUN curl -fsSL --retry 3 -o /tmp/ct.zip https://dl.google.com/android/repository/commandlinetools-linux-14742923_latest.zip \
 && echo "04453066b540409d975c676d781da1477479dde3761310f1a7eb92a1dfb15af7  /tmp/ct.zip" | sha256sum -c - \
 && mkdir -p "$ANDROID_HOME/cmdline-tools" && unzip -q /tmp/ct.zip -d /tmp/ct && mv /tmp/ct/cmdline-tools "$ANDROID_HOME/cmdline-tools/latest" \
 && rm -rf /tmp/ct /tmp/ct.zip && yes | sdkmanager --licenses > /dev/null \
 && sdkmanager platform-tools "build-tools;35.0.0" "build-tools;36.0.0" "build-tools;37.0.0" \
      "platforms;android-32" "platforms;android-33" "platforms;android-34" "platforms;android-35" "platforms;android-36" "platforms;android-37.0" \
      "ndk;28.0.13004108" "ndk;28.2.13676358" "cmake;3.22.1" > /tmp/sdk.log || { tail -n 20 /tmp/sdk.log; exit 1; }
RUN curl -fsSL --retry 3 -o /tmp/rustup-init https://static.rust-lang.org/rustup/archive/1.28.2/x86_64-unknown-linux-gnu/rustup-init \
 && echo "20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c  /tmp/rustup-init" | sha256sum -c - \
 && chmod 0755 /tmp/rustup-init && /tmp/rustup-init -y --profile minimal --default-toolchain none --no-modify-path && rm /tmp/rustup-init \
 && rustup set auto-self-update disable \
 && for t in $RUST; do rustup toolchain install "$t" --profile minimal --no-self-update -t aarch64-linux-android,armv7-linux-androideabi,x86_64-linux-android || exit 1; done \
 && rustup default "${RUST%% *}"
# Dart's build hooks do not pass GOTOOLCHAIN on, so it goes into Go's own settings.
RUN curl -fsSL --retry 3 -o /tmp/go.tar.gz "https://go.dev/dl/go${GO}.linux-amd64.tar.gz" && echo "77e5da33bb72aeaef1ba4418b6fe511bc4d041873cbf82e5aa6318740df98717  /tmp/go.tar.gz" | sha256sum -c - \
 && tar -C /usr/local -xzf /tmp/go.tar.gz && rm /tmp/go.tar.gz && go env -w GOTOOLCHAIN=local && go version
RUN git config --global --add safe.directory '*' && git config --global advice.detachedHead false \
 && git clone --quiet --depth 1 --branch "$FLUTTER" https://github.com/flutter/flutter.git /opt/flutter \
 && test "$(git -C /opt/flutter rev-parse HEAD)" = abaf9c523780a608bd46686fd5e53740a07077f8 && flutter precache --android \
 && flutter --version > /tmp/v && cat /tmp/v && grep -qF "Dart $DART " /tmp/v
EOD
bargs=(--platform "$PLATFORM" --force-rm); [[ "$WS_ENGINE" != podman ]] || bargs+=(--layers=false)
ws_track_image "$APP_IMG"
logged "${W}/image.log" "${CTR[@]}" build "${bargs[@]}" -f "${W}/tools/Containerfile" -t "$APP_IMG" --build-arg SNAPSHOT="$APT_SNAPSHOT" --build-arg FLUTTER="$FLUTTER_VERSION" \
  --build-arg DART="$DART_VERSION" --build-arg GO="$GO_VERSION" --build-arg RUST="$RUST_VERSIONS" "${W}/tools/ctx" \
  || nov "The toolchain image could not be built (packages, downloads or disk; see ${W}/image.log)."

O="${BSRC}/build/app/outputs"
if [[ "$KIND" != fat ]]; then FORM=(appbundle) OUT="${O}/bundle/release/app-release.aab"
elif [[ "$ARCH" == *,* ]]; then FORM=(apk) OUT="${O}/flutter-apk/app-release.apk"
else FORM=(apk --split-per-abi) OUT="${O}/flutter-apk/app-${ARCH}-release.apk"; fi
BUILT="${W}/built/${OUT##*/}" RECIPE="prebuild.sh, build_app.sh -v ${VNAME} -b ${BUILD_NUM} -p android -a stack_wallet, flutter build ${FORM[*]} --release"
ws_section "BUILD (${RECIPE})"
ws_track_container "$BUILD_CTR"
rc=0
# prebuild.sh writes empty API keys. key.properties is upstream's own way to name a signing key; ours is
# a throwaway. The build lock and the C11 list cannot change the exit code.
logged "${W}/build.log" "${CTR[@]}" run --name "$BUILD_CTR" --platform "$PLATFORM" --ulimit nofile=65536:65536 -v "${W}/src:/src:ro" "${blm[@]}" "$APP_IMG" bash -c '
  s="$1" v="$2" b="$3" n="$4"; shift 4; form=("${@:1:n}"); shift "$n"
  mkdir -p "${s%/*}" && cp -r --no-preserve=ownership --preserve=mode,links,timestamps /src "$s" && cd "$s/scripts" || exit 71
  ./prebuild.sh || exit 71
  [ "$(grep -c "^const " ../lib/external_api_keys.dart)" = "$(grep -c "= \"\";$" ../lib/external_api_keys.dart)" ] || { echo "The API key file is not empty."; exit 71; }
  echo yes | ./build_app.sh -v "$v" -b "$b" -p android -a stack_wallet || exit $?
  cd "$s" || exit 71
  printf "sdk.dir=%s\nflutter.sdk=/opt/flutter\n" "$ANDROID_HOME" > android/local.properties
  keytool -genkeypair -keystore android/ws.jks -storetype PKCS12 -alias ws -storepass wsverify -keypass wsverify -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=WalletScrutiny" || exit 71
  printf "storeFile=../ws.jks\nstorePassword=wsverify\nkeyPassword=wsverify\nkeyAlias=ws\n" > android/key.properties
  flutter pub get && flutter build "${form[@]}" --release || exit $?
  o=/tmp/ws-out; mkdir -p "$o/build-lock"
  git diff --quiet HEAD -- pubspec.lock || echo changed > "$o/lock-changed.txt"
  for d in "$s" ~/.pub-cache/git/*/ ~/.cargo/git/checkouts/*/*/; do
    [ ! -e "$d/.git" ] || git -C "$d" ls-files | grep -E "\.(so|a|aar|jar|dll|dylib|lib)$" | sed "s|^|${d%/}/|"
  done > "$o/git-binaries.txt"
  [ ! -f /ws-buildlock.sh ] || timeout 1800 bash /ws-buildlock.sh --gradle-home /root/.gradle --pub-cache ~/.pub-cache --cargo-home ~/.cargo --src "$s" --out "$o/build-lock" "$@" > "$o/build-lock.log" 2>&1 \
    || { echo "ws-buildlock failed, exit $?"; rm -f "$o/build-lock/build-lock.json"; }
  exit 0' _ "$BSRC" "$VNAME" "$BUILD_NUM" "${#FORM[@]}" "${FORM[@]}" --app-id "$APP_ID" --version "$VNAME" --platform android --commit "$COMMIT" || rc=$?
[[ -z "$SPACE0" ]] || ws_info "Disk: $(free_gb) GB free after the build, ${SPACE0} GB before."

results() {
  local i d=""
  if [[ "$1" == ftbfs ]]; then d="(no build to compare: $2)"$'\n'
  else
    for i in "${!LABELS[@]}"; do d+="${LABELS[$i]}: ${NCOUNT[$i]} differing entr(ies)"$'\n'; done
    if [[ "$COUNTED" -gt 0 ]]; then
      d+=$'\n'"Differing entries (first 5 of ${COUNTED}; full list: ${W}/cmp/counted.txt):"$'\n'
      d+="$(head -n5 "${W}/cmp/counted.txt" | sed 's/^/  /')"$'\n'
    fi
    [[ ! -s "${W}/cmp/accepted.txt" ]] || d+=$'\n'"Accepted differences, excluded from the verdict: $(grep -c . "${W}/cmp/accepted.txt") (full list: ${W}/cmp/accepted.txt)"$'\n'
  fi
  d+=$'\n'"Revision, tag (and its signature):"$'\n'"$(cat "${W}/tag.txt")${TAG_NOTE:+$'\n'${TAG_NOTE}}"
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "$VNAME" "$VCODE" "$1" "$APP_HASH" "$COMMIT" "$d"
  echo ""
  echo "inputKind: ${KIND} (${SRC})"
  echo "appHash is the official $([[ "$KIND" == split ]] && echo "base APK" || echo APK) as provided (publish this one); the hashes below are labelled."
  for i in "${!LABELS[@]}"; do echo "  ${LABELS[$i]}: official ${OFF_HASH[$i]} (${OFFICIAL[$i]##*/})"; echo "  ${LABELS[$i]}: built    ${BUILT_HASH[$i]}"; done
  [[ -z "${BUILD_LOCK_FILE:-}" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Dependencies: ${LOCK_NOTE:-no build, so none recorded.}"
  echo "Workspace: ${W}"
}
if [[ "$rc" -ne 0 ]]; then
  [[ "$rc" -ne 71 && "$rc" -ne 90 && "$rc" -lt 125 ]] || nov "The build exited ${rc} (not started, log not written, killed or stopped)."
  kind="$(failure_kind "${W}/build.log")"
  [[ "$kind" == source ]] || nov "The build failed (exit ${rc}, ${kind}), without a compiler error in the source. Log: ${W}/build.log"
  ws_error "The build reports a compiler error at ${COMMIT}."
  results ftbfs "compiler error at ${COMMIT}"
  ws_write_yaml ftbfs "${APP_NAME} ${VNAME} (${VCODE}), ${SRC}: the build failed at commit ${COMMIT} with a compiler error. Recipe: ${RECIPE}; Flutter ${FLUTTER_VERSION}, Go ${GO_VERSION}, Rust ${RUST_VERSIONS// /, }. Log: build.log${TAG_NOTE:+
${TAG_NOTE}}" "${HASHES[@]}"
  exit 1
fi
ws_ctr cp "${BUILD_CTR}:${OUT}" "$BUILT" && [[ -s "$BUILT" ]] || nov "The build exited 0, but ${OUT} could not be copied out."
ws_ctr cp "${BUILD_CTR}:/tmp/ws-out/." "${W}/" || ws_warn "Could not copy the build record out of the build container."
[[ "${WS_KEEP:-0}" == 1 ]] || ws_ctr rm -f "$BUILD_CTR" > /dev/null || true
ws_ok "Built ${OUT##*/}, sha256 $(ws_sha256 "$BUILT")"

ws_section "BUILD RECORD (ws-buildlock ${BUILDLOCK_VERSION}, verdict unaffected)"
BUILD_LOCK_FILE="" BL="${W}/build-lock/build-lock.json"
bln() { grep -o "\"ecosystem\": *\"$1\"" "$BL" 2>/dev/null | wc -l || true; }
n_gra="$(bln gradle)" n_pub="$(bln pub)" n_car="$(bln cargo)"
if [[ "$n_gra" -gt 0 && "$n_pub" -gt 0 && "$n_car" -gt 0 ]]; then
  BUILD_LOCK_FILE="$BL" LOCK_NOTE="build-lock.json (ws-buildlock ${BUILDLOCK_VERSION}) lists ${n_gra} Gradle files, ${n_pub} Dart packages and ${n_car} Rust packages."
else
  [[ ! -e "$BL" ]] || mv -f -- "$BL" "${BL%.json}.incomplete.json"
  LOCK_NOTE="No usable build-lock.json for this run."
  ws_warn "No complete build-lock.json (${n_gra} Gradle, ${n_pub} Dart, ${n_car} Rust rows; see ${W}/build-lock.log)."
fi
ws_info "$LOCK_NOTE"
# gradle-wrapper.jar only starts Gradle; anything else named here could end up in the app.
GIT_BINS="$(grep -v '/gradle-wrapper\.jar$' "${W}/git-binaries.txt" 2>/dev/null | paste -sd' ' - || true)"
if [[ -f "${W}/git-binaries.txt" ]]; then C11="Compiled files in the repo or its Dart and Rust Git packages: ${GIT_BINS:-none}."; else C11="Repo and Git packages not searched for compiled files."; fi
ws_info "$C11"
[[ ! -s "${W}/lock-changed.txt" ]] || { a="flutter pub get changed upstream's pubspec.lock."; C11+=" $a"; ws_warn "$a"; }
a="$(grep -nwm3 SKIP "${W}/build.log" | cut -c1-160 | paste -sd';' - || true)"
[[ -z "$a" ]] || ws_warn "The build log says SKIP: ${a}"
same_version() {  # same_version PROBE_LINE
  local vn vc; IFS='|' read -r _ vn vc _ <<< "$1"
  [[ "$vn" == "$VNAME" && "$vc" == "$VCODE" ]] || nov "Our build is ${vn} (${vc}), the official one ${VNAME} (${VCODE}): probably the wrong commit."
}

# Pairs to compare: official|built|label, files relative to ${W}.
: > "${W}/cmp/pairs.txt"
if [[ "$KIND" == fat ]]; then
  pl="$(probe "$BUILT")" || stop; same_version "$pl"
  echo "official/${base##*/}|built/${BUILT##*/}|APK" > "${W}/cmp/pairs.txt"
else
  ws_section "RENDER (bundletool ${BUNDLETOOL_VERSION})"
  if [[ "$KIND" == split ]]; then
    printf '{"supportedAbis":["%s"],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "$ABIS" "${langs:-\"en-US\"}" "${DPI[$dens]}" "$MSDK" > "${W}/built/device-spec.json"
    ws_info "Device: $(cat "${W}/built/device-spec.json")"
  fi
  # Play writes the old language codes (iw, in, ji) into splits0.xml: useOldISOCodes (GitLab #574).
  rc=0
  ctr render "${W}/built/render.log" -e HOME=/tmp -v "${W}/built:/b" -v "${W}/tools:/t:ro" -w /b --entrypoint bash "$APP_IMG" -c '
    v="$(unzip -p "$1" BundleConfig.pb | tr -c "[:print:]" "\n" | grep -Eom1 "^[0-9]+\.[0-9]+\.[0-9]+$")"
    echo "bundletool in the bundle: ${v:-unreadable}"; [ "$v" = "$2" ] || exit 41
    a=(--mode=universal); [ "$3" != split ] || a=(--mode=default --device-spec=device-spec.json)
    java -Djava.locale.useOldISOCodes=true -jar /t/bundletool.jar build-apks --bundle="$1" --output=r.apks "${a[@]}" --overwrite || exit 42
    unzip -q -o r.apks "*.apk" -d r && find r -name "*.apk"' _ "${BUILT##*/}" "$BUNDLETOOL_VERSION" "$KIND" || rc=$?
  [[ "$rc" -ne 41 ]] || nov "The bundle names another bundletool than ${BUNDLETOOL_VERSION} (see ${W}/built/render.log): update the pin."
  [[ "$rc" -eq 0 ]] || nov "bundletool could not render the bundle (exit ${rc}; see ${W}/built/render.log)."
  declare -A BUILT_OF=()
  while read -r b; do
    pl="$(probe "$b" < /dev/null)" || stop
    IFS='|' read -r _ _ _ sp _ <<< "$pl"; sp="${sp#config.}"
    [[ -n "$sp" ]] || same_version "$pl"
    [[ -z "${BUILT_OF[${sp:-base}]:-}" ]] || nov "bundletool made two APKs for split '${sp:-base}'."
    BUILT_OF["${sp:-base}"]="${b#"${W}"/}"
  done < <(find "${W}/built/r" -type f -name '*.apk' | sort)
  for f in "${OFFICIAL[@]}"; do
    c="${SPLIT_OF[$f]:-base}"; m="${BUILT_OF[$c]:-}"; unset "BUILT_OF[$c]"
    [[ -n "$m" ]] || ws_warn "${f##*/} (split '${c}'): no built counterpart, counted as a difference."
    echo "official/${f##*/}|${m}|${c}" >> "${W}/cmp/pairs.txt"
  done
  [[ "${#BUILT_OF[@]}" -eq 0 ]] || ws_warn "Built splits not in the given set, not compared: ${!BUILT_OF[*]}"
fi
[[ "$(grep -c . "${W}/cmp/pairs.txt")" -eq "$n" ]] || nov "Pairing failed: $(grep -c . "${W}/cmp/pairs.txt") pairs for ${n} official APKs."
ws_section "COMPARE"
cat > "${W}/cmp/cmp.py" <<'EOP'
# scan: hashes of all entries, and which pairs apktool must decode. judge: the counts.
import hashlib, json, os, re, sys, xml.etree.ElementTree as ET, zipfile
AN = '{http://schemas.android.com/apk/res/android}'
PLAY = {'com.android.stamp.source': r'https://play\.google\.com/store', 'com.android.stamp.type': r'STAMP_TYPE_[A-Z_]+',
        'com.android.vending.derived.apk.id': r'[0-9]+'}
SIG = re.compile(r'META-INF/(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC))')
MF, ARSC = 'AndroidManifest.xml', 'resources.arsc'
def sha(f):
    h = hashlib.sha256()
    while c := f.read(1 << 20): h.update(c)
    return h.hexdigest()
MADE = re.compile(r'lib(isar|sqlite3|flutter|c\+\+_shared|(monero|wownero|salvium)_libwallet2_api_c)\.so')
OURS = re.compile(r'lib(app|epic_cash_wallet|mwc_wallet|tor_ffi_plugin|hrf_api|xelis_wallet_flutter|mwebd|flutter_libsparkmobile|secp256k1)\.so')
def keys(p, k):  # key-like strings: only their number is written
    with zipfile.ZipFile(p) as z:
        return {x for x in re.findall(rb'[A-Za-z0-9_-]{20,}', z.read(k)) if re.search(rb'[0-9]', x) and re.search(rb'[A-Za-z]', x)}
def fsha(p):
    with open(p, 'rb') as f: return sha(f)
def entries(p):  # {name: [sha256, size]}; an unreadable entry raises, a repeated name stops the run
    e = {}
    with zipfile.ZipFile(p) as z:
        for i in z.infolist():
            if i.is_dir(): continue
            if i.filename in e: sys.exit(f'{p}: two entries named {i.filename}')
            with z.open(i) as f: e[i.filename] = [sha(f), i.file_size]
    if not e: sys.exit(f'{p}: no entries')
    return e
def res_files(d):
    return {os.path.relpath(os.path.join(r, f), d): os.path.join(r, f) for r, _, fs in os.walk(d + '/res') for f in fs}
def lines(p):
    try: return open(p, encoding='utf-8').read().splitlines()
    except (UnicodeDecodeError, FileNotFoundError): return []
def res_diff(o, b):  # differing decoded files, with their differing lines
    fo, fb, out = res_files(o), res_files(b), []
    for k in sorted(set(fo) | set(fb)):
        if k in fo and k in fb and fsha(fo[k]) == fsha(fb[k]): continue
        out.append(f'{k} {"only in official" if k not in fb else "only in built" if k not in fo else "differs"}')
        lo, lb = lines(fo.get(k, '')), lines(fb.get(k, '')); so, sb = set(lo), set(lb)
        out += [f'{k} official {x.strip()}' for x in lo if x not in sb] + [f'{k} built {x.strip()}' for x in lb if x not in so]
    return out
def manifest(d, strip):  # canonical XML, and how many Play labels were taken out (official side only)
    root, n = ET.parse(f'{d}/{MF}').getroot(), 0
    for parent in (list(root.iter()) if strip else []):
        for c in list(parent):
            k = c.get(AN + 'name')
            if c.tag == 'meta-data' and k in PLAY and set(c.attrib) == {AN + 'name', AN + 'value'} and re.fullmatch(PLAY[k], c.get(AN + 'value')):
                parent.remove(c); n += 1
    return ET.canonicalize(ET.tostring(root, encoding='unicode'), strip_text=True), n
def moved(d):  # apktool moves uses-sdk and the version from the manifest to apktool.yml
    return re.findall(r'^(?:sdkInfo|versionInfo):\n(?:  .*\n)+', open(d + '/apktool.yml').read(), re.M)
pairs = [l.rstrip('\n').split('|') for l in open('cmp/pairs.txt')]
kind = sys.argv[2]
if sys.argv[1] == 'scan':
    out, dec = [], open('cmp/decode.txt', 'w')
    for i, (off, bui, _) in enumerate(pairs):
        a, b = entries(off), entries(bui) if bui else {}
        out.append([a, b, fsha(off), fsha(bui) if bui else 'none'])
        if any(k in a and k in b and a[k] != b[k] for k in (MF, ARSC)): dec.write(f'{i}|{off}|{bui}\n')
    json.dump(out, open('cmp/scan.json', 'w')); sys.exit()
cnt, acc, rd, libs = open('cmp/counted.txt', 'w'), open('cmp/accepted.txt', 'w'), open('cmp/decoded-diff.txt', 'w'), []
for i, ((off, bui, lab), (a, b, ho, hb)) in enumerate(zip(pairs, json.load(open('cmp/scan.json')))):
    nc, do, db = 0, f'cmp/dec/{i}_o', f'cmp/dec/{i}_b'
    for k in sorted(a):
        if not (k.startswith('lib/') and k.endswith('.so')): continue
        s = k.split('/')[-1]; w = 'ready-made, not rebuilt yet' if MADE.fullmatch(s) else 'built in this run' if OURS.fullmatch(s) else 'origin unknown'
        libs.append(f'{k[4:]} {a[k][0]} {w}, {"missing" if k not in b else "identical" if a[k] == b[k] else "differs"}\n')
        if s == 'libapp.so' and k in b and a[k] != b[k]: open('cmp/keys.txt', 'w').write(str(len(keys(off, k) - keys(bui, k))))
    if not bui: cnt.write(f'{lab}: no built counterpart\n'); print(lab, 1, ho, hb, sep='|'); continue
    for k in sorted(set(a) | set(b)):
        if k in a and k in b and a[k] == b[k]: continue
        both, why = k in a and k in b, ''
        if k not in b and SIG.fullmatch(k): why = 'signature file, official only'
        elif kind != 'fat' and k == 'stamp-cert-sha256' and k not in b and a[k][1] == 32: why = 'Google Play SourceStamp, 32 bytes, official only'
        elif both and k == ARSC:
            d = res_diff(do, db); rd.writelines(f'{lab}: {x}\n' for x in d)
            if not d: rd.write(f'{lab}: {k} binary-only, the decoded res/ trees are identical\n')
            if kind != 'fat' and not d: why = 'binary-only; the decoded res/ trees are identical'
        elif both and k == MF:
            (mo, np), (mb, _), yo, yb = manifest(do, kind != 'fat'), manifest(db, False), moved(do), moved(db)
            if np and mo == mb and yo and yo == yb: why = f'{np} Google Play labels only: stamp.source, stamp.type or derived.apk.id'
        if why: acc.write(f'{lab}: {k} ({why})\n'); continue
        cnt.write(f'{lab}: {k} {"differs" if both else "only in official" if k in a else "only in built"}\n'); nc += 1
    print(lab, nc, ho, hb, sep='|')
open('cmp/native.txt', 'w').writelines(libs)
EOP
py() { ctr "cmp-$1" "${W}/cmp/$1.log" -v "${W}:/w" -w /w --entrypoint python3 "$PY_IMG" cmp/cmp.py "$1" "$KIND"; }
py scan || nov "The APKs could not be read entry by entry (see ${W}/cmp/scan.log)."
if [[ -s "${W}/cmp/decode.txt" ]]; then
  ws_info "Decoding $(grep -c . "${W}/cmp/decode.txt") pair(s) with apktool..."
  ctr decode "${W}/cmp/apktool.log" -e HOME=/tmp -e _JAVA_OPTIONS=-Duser.home=/tmp -v "${W}:/w" -w /w --entrypoint bash "$WS_IMG" -c '
    while IFS="|" read -r i o b; do
      for x in "o|$o" "b|$b"; do
        d="cmp/dec/${i}_${x%%|*}"; apktool d -f -s -o "$d" "${x#*|}" < /dev/null && [ -s "$d/AndroidManifest.xml" ] || exit 1
      done
    done < cmp/decode.txt' > /dev/null || nov "apktool could not decode an APK (see ${W}/cmp/apktool.log)."
fi
py judge > /dev/null || nov "Comparison failed (see ${W}/cmp/judge.log)."
while IFS='|' read -r lab nc oh bh; do
  [[ "$nc" =~ ^[0-9]+$ && "$oh" =~ ^[0-9a-f]{64}$ ]] || nov "Unexpected comparison output: ${lab}"
  LABELS+=("$lab") NCOUNT+=("$nc") OFF_HASH+=("$oh") BUILT_HASH+=("$bh"); COUNTED=$((COUNTED + nc))
  ws_info "${lab}: ${nc} differing"
done < "${W}/cmp/judge.log"
[[ "${#LABELS[@]}" -eq "$n" ]] || nov "Comparison returned ${#LABELS[@]} result(s) for ${n} APKs."
ws_diff_preview "${W}/cmp/counted.txt"
ws_diff_preview "${W}/cmp/decoded-diff.txt"
made="$(grep 'ready-made' "${W}/cmp/native.txt" | awk '{print $1 " " $2 " (" $NF ")"}' | paste -sd';' - || true)"
other="$(grep -v 'ready-made' "${W}/cmp/native.txt" | sed -E 's/^([^ ]+) [0-9a-f]+ /\1: /' | paste -sd';' - || true)"
KEY_NOTE=""
a="$(cat "${W}/cmp/keys.txt" 2>/dev/null || true)"
[[ "${a:-0}" == 0 ]] || KEY_NOTE="Only the official libapp.so holds ${a} key-like strings (20 or more letters and digits; counted, never shown). The public source leaves its API keys empty, in lib/external_api_keys.dart."
[[ -z "$KEY_NOTE" ]] || ws_info "$KEY_NOTE"
ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(grep -c . "${W}/cmp/accepted.txt" || true)"
results "$verdict"
case "$KIND" in
  fat) how="flutter build ${FORM[*]}, compared as built. Only root META-INF signing files are set aside" ;;
  split) how="flutter build appbundle; splits rendered with bundletool ${BUNDLETOOL_VERSION} for ${ABIS}, ${dens}, SDK ${MSDK}, languages ${langs:-\"en-US\"}, and paired by their split attribute" ;;
  universal) how="flutter build appbundle, rendered with bundletool ${BUNDLETOOL_VERSION}, --mode=universal" ;;
esac
[[ "$KIND" == fat ]] || how+=". Set aside: root META-INF signing files, Play's 32-byte SourceStamp, Play's three manifest labels, and resources.arsc when the decoded res/ trees are identical"
ws_write_yaml "$verdict" "${APP_NAME} ${VNAME} (${VCODE}), ${SRC}, vs commit ${COMMIT} (${HOW}). inputKind: ${KIND}.${TAG_NOTE:+ ${TAG_NOTE}}${GH_NOTE:+ ${GH_NOTE}}
Build: ${RECIPE}. Flutter ${FLUTTER_VERSION} and Go ${GO_VERSION} as in the official libraries, Rust ${RUST_VERSIONS// /, } as the plugins pin it, Ubuntu packages of ${APT_SNAPSHOT%T*}; the maintainer's folder names; throwaway key; no source file changed.
Compared: ${how}. The uncompressed content of every ZIP entry counts, byte for byte; not ZIP order, compression, timestamps or the APK signing block.
Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -eq 0 ]] || echo ": $(head -n5 "${W}/cmp/counted.txt" | paste -sd';' -)"). Set aside: ${n_acc}.${KEY_NOTE:+
${KEY_NOTE}}
Dependencies: ${LOCK_NOTE} Go modules are not in it.
Ready-made libraries, not rebuilt yet (official sha256, our copy): ${made:-none}.
Other native libraries: ${other:-none}. ${C11}" "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
