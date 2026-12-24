#!/usr/bin/env bash
# bullbitcoin-v0.9.1_build.sh - Bull Bitcoin (com.bullbitcoin.mobile) Android reproducible build verification
# Version:          v0.9.1
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-24
# Organization:     WalletScrutiny.com
# App ID:           com.bullbitcoin.mobile
# Project:          https://github.com/SatoshiPortal/bullbitcoin-mobile
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s) by content; find the upstream tag for their version (also tags with a
#   suffix, such as v6.13.4+219 or v6.15.102-fss-rescue); check the free disk space; build with
#   upstream's own Containerfile.tools, Containerfile.app and "make android release" recipe, then
#   - GitHub release APK (one APK for all ABIs): flutter build apk, compared as it is;
#   - Google Play split set, or a universal APK made by Play: flutter build appbundle, rendered with
#     bundletool, compared split by split;
#   compare every ZIP entry, write results. Library ws-rb-core (#1023); build-lock.json (#1000).
#   A run builds the whole toolchain: about 60 GB of container storage, given back at exit.
#   WS_KEEP=1 keeps images, containers and sources. WS_MIN_FREE_GB changes the free space asked for.
# Changelog: script-notes/android/com.bullbitcoin.mobile/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="bullbitcoin-v0.9.1_build.sh"
SCRIPT_VERSION="v0.9.1"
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

APP_ID="com.bullbitcoin.mobile"
APP_NAME="Bull Bitcoin"
REPO="SatoshiPortal/bullbitcoin-mobile"
REPO_URL="https://github.com/${REPO}.git"
RAW_URL="https://raw.githubusercontent.com/${REPO}/refs/tags"
RELEASES_URL="https://api.github.com/repos/${REPO}/releases?per_page=100"
# Probe, git and apktool image (build-tools 29.0.3, apktool 2.4.1), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# python:3.13-slim: reads GitHub's release list and compares the APKs.
PY_IMG="docker.io/library/python@sha256:608ead88b4be5e5f73e861b3fc7cc07076c9565a907051140a252e4d7be36534"
# bundletool splits the bundle, so it must be the version upstream's Android Gradle plugin puts into
# the bundle (AGP 8.12.2: 1.18.1); checked against BundleConfig.pb before rendering.
BUNDLETOOL_VERSION="1.18.1"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar"
BUNDLETOOL_SHA256="675786493983787ffa11550bdb7c0715679a44e1643f3ff980a529e9c822595c"
# ws-buildlock runs inside the build container, where upstream's image keeps the download folders.
# This commit is not on master yet (walletScrutinyCom !2244): if the merge drops it, change the pin.
BUILDLOCK_VERSION="0.5.0"
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"
GRADLE_DIR="/home/bull/.gradle"
PUB_DIR="/home/bull/.pub-cache"
CARGO_DIR="/home/bull/.cargo"
BUILDLOCK_ARGS=(--gradle-home "$GRADLE_DIR" --pub-cache "$PUB_DIR" --cargo-home "$CARGO_DIR" --src /app)
PLATFORM="linux/amd64"
GRADLE_HEAP="4g"
MIN_FREE_GB="${WS_MIN_FREE_GB:-70}"

VERSION="" BINARY="" ARCH="" KIND="" W="" TAG="" TAG_NOTE="" REL_TAG="" COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
TSDK="" ABIS="" GH_NOTE="" SRC="" COUNTED=0 BG_PID="" WATCH_PID="" STORE="" SPACE0="" HASHES=()
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  the GitHub release APK, a universal APK made by Google Play, or a directory with
                   a Google Play split set (base APK + config splits, any file names, e.g. ABS's
                   <sha256>.bin) or with exactly one full APK
  --version        release version, e.g. 6.16.0 or 6.15.102-fss-rescue; read from the APK when
                   omitted. Without --binary the APK of that GitHub release is downloaded and
                   checked against the sha256 GitHub publishes
  --arch           arm64-v8a | armeabi-v7a | x86_64 | universal; checked against the APK(s)
  --type           accepted for ABS compatibility; unused
  --help
Environment: WS_MIN_FREE_GB  free GB the container storage must have (default 70)
Exit codes: 0 reproducible, 1 not_reproducible/ftbfs/no verdict, 2 invalid parameters
USAGE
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
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([+-][A-Za-z0-9.+-]{1,40})?$ ]] || inv "Unsupported version string: ${VERSION}"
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
TOOLS_IMG="localhost/bull-tools:${WS_RUN_ID}"
APP_IMG="localhost/bull-app:${WS_RUN_ID}"
BUILD_CTR="bull-${WS_RUN_ID}-build"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
# Free space of the container storage in GB. Empty when the host cannot see it (engine in a VM).
free_gb() { df -Pk -- "$STORE" 2>/dev/null | awk 'NR == 2 {printf "%d", $4 / 1048576}' || true; }
space_report() {  # space_report STAGE
  local now; now="$(free_gb)"
  [[ -z "$SPACE0" || -z "$now" ]] || ws_info "Disk: ${now} GB free ${1} (${SPACE0} GB before the build)."
}
# At exit (WS_KEEP=1 keeps all): this run's containers, the source, decoded APKs and the raw .apks file.
ws_cleanup_hook() {
  local x low
  for x in "$BG_PID" "$WATCH_PID"; do [[ -z "$x" ]] || { kill $(cat "/proc/$x/task/$x/children" 2>/dev/null) "$x"; wait "$x"; } 2>/dev/null || true; done
  if [[ -n "$SPACE0" && -s "${W}/space.txt" ]]; then
    low="$(grep -E '^[0-9]+$' "${W}/space.txt" | sort -n | head -n1)"
    [[ -z "$low" ]] || ws_info "Disk: at most $((SPACE0 - low)) GB of container storage in use by this run at once (lowest free: ${low} GB; other builds on this machine distort it)."
  fi
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  big_rm || { ws_hand_back; big_rm; } || ws_warn "Could not remove ${W}/src and the decoded APKs."
}
big_rm() { rm -rf -- "${W}/src" "${W}/cmp/dec" "${W}/built/r.apks" 2>/dev/null; }
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bg_wait bash -c 'trap "" TTOU; l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" || rc=$?
  return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container, writing as the caller, through logged
  local n="bull-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "${UF[@]}" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus Dart, Cargo and git network or memory errors
# (infrastructure, checked first) and Dart and Rust compiler errors (source).
failure_kind() {
  local hit
  hit="$(grep -m1 -E 'SocketException|HandshakeException|HttpException|ClientException|Failed host lookup|Could not resolve host|unable to access|spurious network error|error: failed to (get|download|fetch)|RPC failed|early EOF|signal: 9|SIGKILL|out of memory|Cannot allocate memory|daemon disappeared|No space left' "$1" 2>/dev/null || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(ws_gradle_failure_kind "$1")"
  [[ "$hit" != unknown ]] || ! grep -qE '\.dart:[0-9]+:[0-9]+: Error: |(^|[[:space:]])error\[E[0-9]{4}\]: ' "$1" 2>/dev/null || hit=source
  echo "$hit"
}

# The input form comes from the manifest: fused.modules = a universal APK made by Google Play;
# split or requiredSplitTypes = part of a split set; none = an APK straight from Gradle.
read -r -d '' PROBE_SH <<'EOP' || true
A=/opt/android-sdk/build-tools/29.0.3
b="$($A/aapt dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^native-code: //p' | tr -d "'" | tr ' ' ',')"
t="$(printf '%s\n' "$b" | sed -n "s/^targetSdkVersion:'\([0-9]*\)'.*/\1/p")"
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
# gh_apks FILE version|sha256 VALUE: the .apk assets of the matching releases, as tag|name|url|sha256.
gh_apks() {
  ws_ctr run --rm -i --platform "$PLATFORM" --entrypoint python3 "$PY_IMG" -c '
import json, sys
by, want = sys.argv[1:]
for r in json.load(sys.stdin):
    t = r["tag_name"]; v = t[1:] if t[:1] == "v" else t
    for a in r["assets"]:
        d = (a.get("digest") or "").removeprefix("sha256:")
        if a["name"].endswith(".apk") and (d == want if by == "sha256" else v == want or v.startswith((want + "+", want + "-"))):
            print(t, a["name"], a["browser_download_url"], d, sep="|")' "$2" "$3" < "$1"
}

ws_section "PREPARATION"
if [[ -z "$BINARY" ]]; then
  ws_workspace bullbitcoin "$VERSION" github; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  fetch "$RELEASES_URL" "${W}/releases.json"
  rows="$(gh_apks "${W}/releases.json" version "$VERSION")" || nov "Could not read GitHub's release list."
  exact="$(awk -F'|' -v w="$VERSION" '{t = $1; sub(/^v/, "", t)} t == w' <<< "$rows")"; rows="${exact:-$rows}"
  [[ -n "$rows" ]] || nov "GitHub has no release of version ${VERSION} with an APK."
  [[ "$(grep -c . <<< "$rows")" -eq 1 ]] || inv "Several release APKs fit version ${VERSION}: $(cut -d'|' -f1,2 <<< "$rows" | paste -sd' ' -). Give the full version, e.g. --version $(head -n1 <<< "$rows" | sed 's/^v//; s/|.*//')."
  IFS='|' read -r REL_TAG a u want <<< "$rows"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "GitHub publishes no sha256 for ${a}."
  ws_info "Downloading ${a} of release ${REL_TAG} (published sha256 ${want})..."
  fetch "$u" "${W}/official/${a}" "$want"
  GIVEN=("${W}/official/${a}") HASHES=("$want") GH_NOTE="Downloaded from GitHub release ${REL_TAG}, with the sha256 GitHub publishes."
fi

# Every given file by content (D2): the package first; the one without a split attribute is the full
# or base APK and gives the version; config splits must share its versionCode and signer.
declare -A SPLIT_OF=()
base="" base_abi=""
for f in "${GIVEN[@]}"; do
  pl="$(probe "$f")" || { WS_NO_VERDICT=1; exit 1; }  # nov in the subshell said why
  IFS='|' read -r pkg vn vc sp abi ts sg k <<< "$pl"
  [[ -n "$pkg" ]] || inv "${f##*/} is not an APK (no manifest)."
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
  SPLIT_OF["$f"]="${sp#config.}|${vc}|${sg}|${abi}"
  if [[ -z "$sp" ]]; then
    [[ -z "$base" ]] || inv "${base##*/} and ${f##*/} are both full or base APKs: give one split set or one APK."
    base="$f" VNAME="$vn" VCODE="$vc" TSDK="$ts" SIGNER="$sg" base_abi="$abi" KIND="$k"
  fi
done
[[ -n "$base" ]] || inv "Only config splits given (no base APK): a split alone cannot be verified. Give the whole split set."
[[ "$KIND" != unread ]] || nov "Could not read the manifest of ${base##*/}: input form unknown."
[[ "$VNAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+([+-][A-Za-z0-9.+-]+)?$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from ${base##*/}."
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
  # The splits describe the device: bundletool builds one ABI and one density per device.
  [[ "$n" -gt 1 ]] || inv "${base##*/} is one file of a Google Play split set: give the whole set (base APK and every config split) as a directory."
  [[ "$ABIS" =~ ^(arm64-v8a|armeabi-v7a|x86_64)$ ]] || inv "The split set must hold one ABI split; it holds: ${ABIS:-none}."
  [[ "$dens" != *" "* ]] || inv "The split set holds several density splits (${dens}): give the set of one device."
  [[ -z "$ARCH" || "$ARCH" == "$ABIS" ]] || inv "--arch ${ARCH}, but the split set is ${ABIS}."
  [[ "$TSDK" =~ ^[0-9]+$ ]] || nov "Could not read targetSdkVersion from ${base##*/}."
  [[ -n "$dens" ]] || { dens=xxhdpi; ws_warn "No density split given: bundletool renders for xxhdpi (480)."; }
  ARCH="$ABIS" SRC="Google Play split set (${n} APKs, ${ABIS})"
else
  [[ "$n" -eq 1 ]] || inv "${base##*/} is a full APK (${KIND}) and comes with config splits: give one or the other."
  [[ -n "$base_abi" ]] || inv "${base##*/} holds no native code: not a full ${APP_NAME} APK."
  [[ -z "$ARCH" || "$ARCH" == universal || ",${base_abi}," == *",${ARCH},"* ]] || inv "--arch ${ARCH}, but ${base##*/} holds ${base_abi}."
  ARCH="$base_abi"
  [[ "$KIND" == fat ]] && SRC="full APK as Gradle builds it (GitHub release form)" || SRC="universal APK made by Google Play"
fi
[[ -z "$VERSION" || "$VERSION" == "$VNAME" || "$VERSION" == "$VNAME"[+-]* ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), ${ARCH}, signer ${SIGNER:-unknown}"
ws_info "inputKind: ${KIND}"

[[ -n "$W" ]] || { ws_workspace bullbitcoin "$VNAME" "$KIND"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp/dec" "${W}/tools" "${W}/build-lock"
for f in "${OFFICIAL[@]}"; do [[ "$f" -ef "${W}/official/${f##*/}" ]] || cp "$f" "${W}/official/${f##*/}" || nov "Could not copy ${f##*/} into the workspace."; done
if [[ "$KIND" == fat && -z "$GH_NOTE" ]]; then
  # C12: the given file against the sha256 GitHub publishes for its release files.
  rows=""
  if ws_dl "$RELEASES_URL" "${W}/releases.json" && rows="$(gh_apks "${W}/releases.json" sha256 "$APP_HASH")"; then
    if [[ -n "$rows" ]]; then IFS='|' read -r REL_TAG a _ <<< "$rows"; GH_NOTE="The APK has the sha256 GitHub publishes for ${a} of release ${REL_TAG}."
    else GH_NOTE="The APK's sha256 is NOT among those GitHub publishes for ${APP_NAME}'s latest 100 releases."; fi
  else GH_NOTE="Not checked against GitHub's published sha256: GitHub did not give the release list (often its limit for anonymous requests; GITHUB_TOKEN lifts it)."; fi
fi
[[ -z "$GH_NOTE" ]] || ws_info "$GH_NOTE"

ws_section "TAG (the one whose pubspec.yaml holds the APK's version and code)"
want="$VNAME"; [[ "$VERSION" != "$VNAME"[+-]* ]] || want="$VERSION"
ctr tags "${W}/tags.log" --entrypoint git "$WS_IMG" ls-remote --tags --refs "$REPO_URL" > /dev/null || nov "Could not list the tags of ${REPO_URL}."
mapfile -t CANDS < <(sed -n 's|^[0-9a-f]\{40\}[[:space:]]*refs/tags/||p' "${W}/tags.log" | tr -d '\r' \
  | awk -v w="$want" '{t = $0; sub(/^v/, "", t)} t == w || index(t, w "+") == 1 || index(t, w "-") == 1')
[[ "${#CANDS[@]}" -gt 0 ]] || nov "Upstream has no tag for version ${want}."
MATCH=() SEEN=""
for t in "${CANDS[@]}"; do
  fetch "${RAW_URL}/${t//+/%2B}/pubspec.yaml" "${W}/pubspec.txt"
  p="$(sed -n "s/^version:[[:space:]]*[\"']\{0,1\}\([^[:space:]\"'#]*\).*/\1/p" "${W}/pubspec.txt" | head -n1)"
  SEEN+="${SEEN:+, }${t} says ${p:-nothing}"
  [[ "$p" != "${VNAME}+${VCODE}" ]] || MATCH+=("$t")
done
ws_info "pubspec.yaml versions: ${SEEN}; the APK is ${VNAME}+${VCODE}."
[[ "${#MATCH[@]}" -gt 0 ]] || { MATCH=("${CANDS[@]}"); TAG_NOTE="No tag's pubspec.yaml holds the APK's version ${VNAME}+${VCODE} (${SEEN})."; }
if [[ "${#MATCH[@]}" -eq 1 ]]; then TAG="${MATCH[0]}"
else  # several: the tag of the APK's own GitHub release, else the plain version tag
  for x in "$REL_TAG" "v${want}" "$want"; do
    for t in "${MATCH[@]}"; do [[ -n "$TAG" || "$t" != "$x" ]] || TAG="$t"; done
  done
fi
[[ -n "$TAG" ]] || nov "Several tags fit ${want} (${SEEN}) and nothing says which one the APK is from. Name it with --version."
[[ -z "$TAG_NOTE" ]] || ws_warn "$TAG_NOTE"

ws_section "SOURCE (${TAG}, cloned in a container)"
rc=0
ctr clone "${W}/clone.log" -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$WS_IMG" -c '
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$1" "$2" src || exit 10
  cd src || exit 10
  git rev-parse HEAD > ../commit.txt || exit 10
  k="$(git cat-file -t "refs/tags/$1")" || exit 10
  { echo "Built from tag $1, commit $(cat ../commit.txt)."
    if [ "$k" != tag ]; then echo "The tag is lightweight, so it has no signature."
    elif git cat-file tag "refs/tags/$1" | grep -q "^-----BEGIN .*SIGNATURE"; then echo "The tag is annotated and signed; the signature was not checked against a key."
    else echo "The tag is annotated, not signed."; fi
    if git cat-file commit HEAD | grep -q "^gpgsig"; then echo "The commit is signed; the signature was not checked against a key."
    else echo "The commit is not signed."; fi
  } > ../tag.txt' sh "$TAG" "$REPO_URL" || rc=$?
[[ "$rc" -eq 0 ]] || nov "Clone of ${TAG} failed (exit ${rc}; see ${W}/clone.log)."
COMMIT="$(cat "${W}/commit.txt" 2>/dev/null || true)"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the commit of ${TAG}."
cat "${W}/tag.txt"
for f in makefile Containerfile.tools Containerfile.app .fvmrc android/gradle.properties; do
  [[ -f "${W}/src/${f}" ]] || nov "Tag ${TAG} has no ${f}, so upstream publishes no release recipe there that this script can follow (6.16.0 has one; v6.15.102-fss-rescue has none)."
done
[[ "$(grep -cE '^FROM ' "${W}/src/Containerfile.app")" == 1 ]] && grep -qE '^FROM bull-tools[[:space:]]*$' "${W}/src/Containerfile.app" \
  || nov "Containerfile.app at ${TAG} no longer starts only FROM bull-tools: upstream's recipe changed, the script needs an update."
prop() { sed -n "s/^android\.$1=//p" "${W}/src/android/gradle.properties" | head -n1 | tr -d '[:space:]'; }
# The same values "make container-tools" passes.
declare -A BA=([FLUTTER_VERSION]="$(tr -d ' \n\r' < "${W}/src/.fvmrc" | sed -n 's/.*"flutter":"\([^"]*\)".*/\1/p')"
  [JVM_TARGET]="$(prop jvmTarget)" [ANDROID_API_LEVEL]="$(prop compileSdk)" [ANDROID_BUILD_TOOLS]="$(prop buildToolsVersion)"
  [ANDROID_NDK]="$(prop ndkVersion)" [BDK_RUST_VERSION]="$(sed -n 's/^BDK_RUST_VERSION ?= *//p' "${W}/src/makefile" | head -n1 | tr -d '[:space:]')")
targs=() RECIPE=""
for k in FLUTTER_VERSION JVM_TARGET ANDROID_API_LEVEL ANDROID_BUILD_TOOLS ANDROID_NDK BDK_RUST_VERSION; do
  [[ "${BA[$k]}" =~ ^[A-Za-z0-9._-]+$ ]] || nov "Could not read ${k} at ${TAG} ('${BA[$k]}'): cannot follow upstream's container-tools recipe."
  targs+=(--build-arg "${k}=${BA[$k]}"); RECIPE+="${RECIPE:+, }${k}=${BA[$k]}"
done
ws_info "Upstream's values: ${RECIPE}"

ws_section "DISK SPACE (container storage)"
if [[ "$WS_ENGINE" == podman ]]; then STORE="$(ws_ctr info --format '{{.Store.GraphRoot}}' 2>/dev/null || true)"
else STORE="$(ws_ctr info --format '{{.DockerRootDir}}' 2>/dev/null || true)"; fi
[[ -z "$STORE" ]] || SPACE0="$(free_gb)"
if [[ "$SPACE0" =~ ^[0-9]+$ ]]; then
  ws_info "${STORE}: ${SPACE0} GB free, ${MIN_FREE_GB} GB asked for."
  [[ "$SPACE0" -ge "$MIN_FREE_GB" ]] || nov "Not enough disk space for the build: ${SPACE0} GB free in ${STORE}, ${MIN_FREE_GB} GB needed (a build takes about 60 GB). Nothing was built."
  ( trap - ERR EXIT; exec 9>&-; while :; do free_gb; echo; sleep 20; done ) > "${W}/space.txt" 2>/dev/null < /dev/null &
  WATCH_PID=$!
else SPACE0=""; ws_warn "Free space of the container storage unknown (${STORE:-no path}): not checked. A build takes about 60 GB."; fi

ws_section "IMAGES (upstream's Containerfile.tools and Containerfile.app)"
fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
bargs=(--platform "$PLATFORM" --force-rm); [[ "$WS_ENGINE" != podman ]] || bargs+=(--layers=false)
ws_track_image "$APP_IMG"; ws_track_image "$TOOLS_IMG"
logged "${W}/image-tools.log" "${CTR[@]}" build "${bargs[@]}" -f "${W}/src/Containerfile.tools" -t "$TOOLS_IMG" "${targs[@]}" "${W}/src" \
  || nov "Upstream's tools image could not be built (packages, downloads or disk; see ${W}/image-tools.log)."
space_report "after the tools image"
# The only change to upstream's files: the name of the tools image, in a copy outside the source.
sed -E "s|^FROM bull-tools[[:space:]]*\$|FROM ${TOOLS_IMG}|" "${W}/src/Containerfile.app" > "${W}/tools/Containerfile.app"
logged "${W}/image-app.log" "${CTR[@]}" build "${bargs[@]}" -f "${W}/tools/Containerfile.app" -t "$APP_IMG" --build-arg GRADLE_HEAP="$GRADLE_HEAP" "${W}/src" \
  || nov "Upstream's app image could not be built (packages, code generation or disk; see ${W}/image-app.log)."
space_report "after the app image"

if [[ "$KIND" == fat ]]; then FORM=apk OUT=/app/build/app/outputs/flutter-apk/app-production-release.apk
else FORM=appbundle OUT=/app/build/app/outputs/bundle/productionRelease/app-production-release.aab; fi
BUILT="${W}/built/${OUT##*/}"
ws_section "BUILD (flutter build ${FORM} --release --flavor production)"
BL_SH="${W}/tools/ws-buildlock.sh"; blm=()
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then chmod 0644 "$BL_SH"; blm=(-v "${BL_SH}:/ws-buildlock.sh:ro")
else ws_warn "No ws-buildlock.sh with the expected sha256: this run writes no build-lock.json."; fi
ws_track_container "$BUILD_CTR"
rc=0
# The exports and the build command are those of upstream's makefile. ws-buildlock and the list of
# binaries committed in the app's repo and Git packages (C11) come after it and cannot change its exit code.
logged "${W}/build.log" "${CTR[@]}" run --name "$BUILD_CTR" --platform "$PLATFORM" --ulimit nofile=65536:65536 "${blm[@]}" "$APP_IMG" bash -c '
  SOURCE_DATE_EPOCH=$(git -C /app log -1 --format=%ct) &&
  CARGO_ENCODED_RUSTFLAGS=$(printf "%s\037%s\037%s" "--remap-path-prefix=$HOME/.cargo=/cargo" "--remap-path-prefix=$HOME/.rustup=/rustup" "--remap-path-prefix=/app=/build") &&
  CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 &&
  CARGO_NET_GIT_FETCH_WITH_CLI=true &&
  export SOURCE_DATE_EPOCH CARGO_ENCODED_RUSTFLAGS CARGO_PROFILE_RELEASE_CODEGEN_UNITS CARGO_NET_GIT_FETCH_WITH_CLI &&
  cd /app || exit 71
  fvm flutter build "$1" --release --flavor production || exit $?
  pub="$2" cargo="$3"; shift 3; o=/tmp/ws-out; mkdir -p "$o/build-lock"
  for d in /app "$pub"/git/*/ "$cargo"/git/checkouts/*/*/; do
    [ ! -e "$d/.git" ] || git -C "$d" ls-files | grep -E "\.(so|a|aar|jar|dll|dylib|lib)$" | sed "s|^|${d%/}/|"
  done > "$o/git-binaries.txt"
  [ ! -f /ws-buildlock.sh ] || timeout 1800 bash /ws-buildlock.sh --out "$o/build-lock" "$@" > "$o/build-lock.log" 2>&1 \
    || { echo "ws-buildlock failed, exit $?"; rm -f "$o/build-lock/build-lock.json"; }
  exit 0' _ "$FORM" "$PUB_DIR" "$CARGO_DIR" "${BUILDLOCK_ARGS[@]}" --app-id "$APP_ID" --version "$VNAME" --platform android --commit "$COMMIT" || rc=$?
space_report "after the app build"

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
  ws_write_yaml ftbfs "${APP_NAME} ${VNAME} (${VCODE}), ${SRC}: flutter build ${FORM} --release --flavor production failed at tag ${TAG}, commit ${COMMIT}, with a compiler error, in upstream's own container images. Log: build.log${TAG_NOTE:+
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
  ws_ok "${BL} (sha256 $(ws_sha256 "$BL"))"
else
  [[ ! -e "$BL" ]] || mv -f -- "$BL" "${BL%.json}.incomplete.json"
  LOCK_NOTE="No usable build-lock.json for this run."
  ws_warn "No complete build-lock.json (${n_gra} Gradle, ${n_pub} Dart, ${n_car} Rust rows; see ${W}/build-lock.log)."
fi
ws_info "$LOCK_NOTE"
# gradle-wrapper.jar only starts Gradle; anything else named here could end up in the app.
GIT_BINS="$(grep -v '/gradle-wrapper\.jar$' "${W}/git-binaries.txt" 2>/dev/null | paste -sd' ' - || true)"
if [[ -f "${W}/git-binaries.txt" ]]; then C11="Compiled files committed in the app's repo or its Dart and Rust Git packages: ${GIT_BINS:-none}."; else C11="Repo and Git packages not searched for compiled files."; fi
ws_info "$C11"

# Pairs to compare: official|built|label, files relative to ${W}.
: > "${W}/cmp/pairs.txt"
if [[ "$KIND" == fat ]]; then echo "official/${base##*/}|built/${BUILT##*/}|APK" > "${W}/cmp/pairs.txt"
else
  ws_section "RENDER (bundletool ${BUNDLETOOL_VERSION})"
  if [[ "$KIND" == split ]]; then
    printf '{"supportedAbis":["%s"],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "$ABIS" "${langs:-\"en-US\"}" "${DPI[$dens]}" "$TSDK" > "${W}/built/device-spec.json"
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
  [[ "$rc" -ne 41 ]] || nov "The bundle was not made with bundletool ${BUNDLETOOL_VERSION} (see ${W}/built/render.log): another version would make differences of its own. Update the pin."
  [[ "$rc" -eq 0 ]] || nov "bundletool could not render the bundle (exit ${rc}; see ${W}/built/render.log)."
  # Pair by each APK's split attribute, never by file name.
  declare -A BUILT_OF=()
  while read -r b; do
    pl="$(probe "$b" < /dev/null)" || { WS_NO_VERDICT=1; exit 1; }
    IFS='|' read -r _ _ _ sp _ <<< "$pl"; sp="${sp#config.}"
    [[ -z "${BUILT_OF[${sp:-base}]:-}" ]] || nov "bundletool made two APKs for split '${sp:-base}'."
    BUILT_OF["${sp:-base}"]="${b#"${W}"/}"
  done < <(find "${W}/built/r" -type f -name '*.apk' | sort)
  for f in "${OFFICIAL[@]}"; do
    c="${SPLIT_OF[$f]:-base}"; m="${BUILT_OF[$c]:-}"; unset "BUILT_OF[$c]"
    [[ -n "$m" ]] || ws_warn "${f##*/} (split '${c}'): no built counterpart, counted as a difference."
    echo "official/${f##*/}|${m}|${c}" >> "${W}/cmp/pairs.txt"
  done
  [[ "${#BUILT_OF[@]}" -eq 0 ]] || ws_warn "Built splits the given set does not hold, not compared: ${!BUILT_OF[*]}"
fi
[[ "$(grep -c . "${W}/cmp/pairs.txt")" -eq "$n" ]] || nov "Pairing failed: $(grep -c . "${W}/cmp/pairs.txt") pairs for ${n} official APKs."

ws_section "COMPARE"
cat > "${W}/cmp/cmp.py" <<'EOP'
# scan: sha256 of every entry of every pair, and which pairs apktool must decode. judge: the counts.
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
cnt, acc, rd, libs = open('cmp/counted.txt', 'w'), open('cmp/accepted.txt', 'w'), open('cmp/decoded-diff.txt', 'w'), set()
for i, ((off, bui, lab), (a, b, ho, hb)) in enumerate(zip(pairs, json.load(open('cmp/scan.json')))):
    nc, do, db = 0, f'cmp/dec/{i}_o', f'cmp/dec/{i}_b'
    libs |= {os.path.basename(k) for k in a if k.startswith('lib/') and k.endswith('.so')}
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
open('cmp/so.txt', 'w').write(''.join(f'{s}\n' for s in sorted(libs)))
EOP
py() { ctr "cmp-$1" "${W}/cmp/$1.log" -v "${W}:/w" -w /w --entrypoint python3 "$PY_IMG" cmp/cmp.py "$1" "$KIND"; }
py scan || nov "The APKs could not be read entry by entry (see ${W}/cmp/scan.log)."
if [[ -s "${W}/cmp/decode.txt" ]]; then
  ws_info "Decoding $(grep -c . "${W}/cmp/decode.txt") pair(s) with apktool..."
  ctr decode "${W}/cmp/apktool.log" -e HOME=/tmp -e _JAVA_OPTIONS=-Duser.home=/tmp -v "${W}:/w" -w /w --entrypoint bash "$WS_IMG" -c '
    while IFS="|" read -r i o b; do
      for x in "o|$o" "b|$b"; do
        d="cmp/dec/${i}_${x%%|*}"; apktool d -f -s -o "$d" "${x#*|}" < /dev/null && [ -s "$d/AndroidManifest.xml" ] || exit 1
        rm -rf "$d/lib" "$d/assets" "$d/unknown" "$d/original" "$d"/*.dex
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
LIBS="$(paste -sd' ' "${W}/cmp/so.txt")"

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(grep -c . "${W}/cmp/accepted.txt" || true)"
results "$verdict"
case "$KIND" in
  fat) how="flutter build apk, compared as built. Only root META-INF signing files are set aside" ;;
  split) how="flutter build appbundle; splits rendered with bundletool ${BUNDLETOOL_VERSION} (the version named in the bundle) for ${ABIS}, ${dens}, SDK ${TSDK}, languages ${langs:-\"en-US\"}, and paired by their split attribute" ;;
  universal) how="flutter build appbundle, rendered with bundletool ${BUNDLETOOL_VERSION} (the version named in the bundle), --mode=universal" ;;
esac
[[ "$KIND" == fat ]] || how+=". Set aside: root META-INF signing files, Play's 32-byte SourceStamp, Play's three manifest labels, and resources.arsc when the decoded res/ trees are identical"
ws_write_yaml "$verdict" "${APP_NAME} ${VNAME} (${VCODE}), ${SRC}, vs tag ${TAG}, commit ${COMMIT}. inputKind: ${KIND}.${TAG_NOTE:+ ${TAG_NOTE}}${GH_NOTE:+ ${GH_NOTE}}
Build: upstream's Containerfile.tools, Containerfile.app and 'make android release' recipe (${RECIPE}); no source file changed, no signing key. Debian packages in the tools image are the current ones, as upstream does it.
Compared: ${how}. The uncompressed content of every ZIP entry counts, byte for byte; not ZIP order, compression, timestamps or the APK signing block.
Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -eq 0 ]] || echo ": $(head -n5 "${W}/cmp/counted.txt" | paste -sd';' -)"). Set aside: ${n_acc}.
Dependencies: ${LOCK_NOTE}
Native libraries in the official APK(s): ${LIBS:-none}. ${C11}" "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
