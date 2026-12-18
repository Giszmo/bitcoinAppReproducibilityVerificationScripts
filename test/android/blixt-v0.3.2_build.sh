#!/usr/bin/env bash
# blixt-v0.3.2_build.sh - Blixt Wallet (com.blixtwallet) Android reproducible build verification
# Version:          v0.3.2
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-17
# Organization:     WalletScrutiny.com
# App ID:           com.blixtwallet
# Project:          https://github.com/smolcars/blixt-wallet
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s); clone tag v<version>, check versionName/Code. The developer builds on Windows
#   (C:/Users/CocoT1 paths in the official .so files), so we build in a Windows Server 2022 VM (golden image
#   overlay), WSL 1 for Hermes, at those paths: liblnd.so from the lnd commit its build info names (C11), then the app
#   (bundle... for a Play split set, assemble... for the GitHub APK); proto/lightning.js by the developer's
#   gen-proto (ad3ba2b) plus -p proto. Compare every ZIP entry. ws-rb-core (#1023); build-lock (#1000).
# Needs: podman (or docker), read/write /dev/kvm, the golden image and VM key (WS_WINDOWS_GOLDEN, WS_WINDOWS_KEY).
# Changelog: script-notes/android/com.blixtwallet/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="blixt-v0.3.2_build.sh"
SCRIPT_VERSION="v0.3.2"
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
# A1: curl in a pinned container; GITHUB_TOKEN on stdin, GitHub only.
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

APP_ID="com.blixtwallet"
REPO="smolcars/blixt-wallet"
LND_FORK="https://github.com/hsjoberg/lnd.git"
LND_UPSTREAM="https://github.com/lightningnetwork/lnd.git"
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# Linux tools and the base of lnd's proto image (golang:1.25.3-bookworm).
GO_IMG="docker.io/library/golang@sha256:4f43b271f9673eb7bd0cb3a49cc17b08d8d6ee110277e26dbacc93c43a5a7793"
# WSL 1 root filesystem: exported from this image.
DEB_IMG="docker.io/library/debian@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e"
WIN_IMAGE="docker.io/dockurr/windows@sha256:16fd7c39a3e48bb946d29c59dc6015942e5b900a1fa5d7e5552053bfc48ee2ea"
GOLDEN_DIR="${WS_WINDOWS_GOLDEN:-/var/lib/walletscrutiny-windows/golden-2022}"
VM_KEY="${WS_WINDOWS_KEY:-/var/lib/walletscrutiny-windows/vm-key/ws-windows-vm}"
VM_RAM="${WS_WINDOWS_RAM:-24G}" VM_CPUS="${WS_WINDOWS_CPUS:-8}"
# Windows tools. Go as the official liblnd.so names; bun newest at release; the developer's Node and JDK are not known.
DL=(
"go|https://go.dev/dl/go1.25.3.windows-amd64.zip|bc249a599c6fe9d0d4093c363856f6c6320dbbe05e5d5d8818b711fb4a14fc23"
"node|https://nodejs.org/dist/v22.22.0/node-v22.22.0-win-x64.zip|c97fa376d2becdc8863fcd3ca2dd9a83a9f3468ee7ccf7a6d076ec66a645c77a"
"bun|https://github.com/oven-sh/bun/releases/download/bun-v1.3.9/bun-windows-x64.zip|f4c1cf3549f6af986dc6535c40b4785ff1a7e7805e59637ec450fc11adb0c874"
"jdk21|https://cdn.azul.com/zulu/bin/zulu21.48.15-ca-jdk21.0.10-win_x64.zip|865f0eef96c277d178322c22e801da325c9f6c90a073a513e0889f162d81d268"
"jdk17|https://cdn.azul.com/zulu/bin/zulu17.68.203-ca-jdk17.0.20.1-win_x64.zip|552a335d5342c800fd03b45a23bb1136f5aa5562193542ece506d8c44b0c60d9"
"ct|https://dl.google.com/android/repository/commandlinetools-win-11076708_latest.zip|4d6931209eebb1bfb7c7e8b240a6a3cb3ab24479ea294f3539429574b1eec862")
GO_VERSION="go1.25.3"
# breez/lspd is gone: its go.mod from a fork, same commit, via a file proxy.
LM="proxy/github.com/breez/lspd/@v/v0.0.0-20210211151315-ece77f65e116.mod"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
# ws-buildlock 0.4.0 (Gradle rows; npm rows from bun.lock, #1045).
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"
PLATFORM="linux/amd64"

VERSION="" BINARY="" ARCH="" MODE="" W="" TAG="" COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH="" MINSDK=""
ABIS="" COUNTED=0 BG_PID="" SRC="" LNDC="" LND_DESC="" LND_DIRTY="" LIBLND_NOTE="" NITRO="" HASHES=()
VM_NAME="" VM_PORT="" TOOLS_IMG="" PROTO_IMG=""
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  a Google Play split set (directory, any file names) or the GitHub APK (file or directory)
  --version        read from the APK when omitted; without --binary the GitHub APK is downloaded
  --arch           arm64-v8a (the only ABI gradle.properties builds)
  --type           accepted for ABS; unused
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
[[ -z "$ARCH" || "$ARCH" == arm64-v8a ]] || inv "Unsupported --arch: ${ARCH} (gradle.properties builds arm64-v8a only)"
declare -a GIVEN=()
if [[ -d "$BINARY" ]]; then
  BINARY="$(realpath "$BINARY")"
  mapfile -t GIVEN < <(find "$BINARY" -maxdepth 1 -type f ! -name '.*' | sort)
  [[ "${#GIVEN[@]}" -gt 0 ]] || inv "${BINARY} holds no files."
elif [[ -n "$BINARY" ]]; then GIVEN=("$(realpath "$BINARY")"); fi

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
KEEP=(); [[ "$WS_ENGINE" != podman ]] || KEEP=(--group-add keep-groups)
WS_CHOWN_IMAGE="$WS_IMG"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
# At exit (WS_KEEP=1 keeps all): this run's containers, vm/, p/, gradle/, vmin/. Logs and results stay.
ws_cleanup_hook() {
  local x
  [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  big_rm || { ws_hand_back; big_rm; } || ws_warn "Could not remove ${W}/vm, p, gradle, vmin."
}
big_rm() { chmod -R u+w -- "${W}/p" "${W}/gradle" 2>/dev/null; rm -rf -- "${W}/vm" "${W}/p" "${W}/gradle" "${W}/vmin" 2>/dev/null; [[ ! -e "${W}/vm" && ! -e "${W}/p" ]]; }
# logged LOG CMD...: to the terminal and LOG (subshell: functions work); its exit code, 90 if LOG not written.
logged() {
  local l="$1" rc=0; shift
  ( trap - ERR; "$@" 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}" ) & BG_PID=$!
  wait "$BG_PID" || rc=$?; BG_PID=""; return $rc
}
tools() {  # tools ARGS...: a run of the tools image as the caller, workspace at /w
  # shellcheck disable=SC2046
  ws_ctr run --rm --platform "$PLATFORM" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w "$@"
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
  ws_workspace blixt "$VERSION" github; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  a="blixt-wallet-mainnet-${VERSION}.apk"
  fetch "https://api.github.com/repos/${REPO}/releases/tags/v${VERSION}" "${W}/release.json"
  want="$(gh_digest "${W}/release.json" "$a")"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "Release v${VERSION} publishes no (single) sha256 for ${a}."
  fetch "https://github.com/${REPO}/releases/download/v${VERSION}/${a}" "${W}/official/${a}" "$want"
  GIVEN=("${W}/official/${a}") HASHES=("$want")
fi
# Every given file by content (D2): no split attribute = base; splits share its versionCode and signer.
declare -A SPLIT_OF=()
base="" base_abi=""
for f in "${GIVEN[@]}"; do
  pl="$(probe "$f")" || { WS_NO_VERDICT=1; exit 1; }
  IFS='|' read -r pkg vn vc sp abi min sg <<< "$pl"
  [[ -n "$pkg" ]] || inv "${f##*/} is not an APK (no manifest)."
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
  SPLIT_OF["$f"]="${sp#config.}|${vc}|${sg}|${abi}"
  if [[ -z "$sp" ]]; then
    [[ -z "$base" ]] || inv "${base##*/} and ${f##*/} are both full APKs: give one split set or one APK."
    base="$f" VNAME="$vn" VCODE="$vc" MINSDK="$min" SIGNER="$sg" base_abi="$abi"
  fi
done
[[ -n "$base" ]] || inv "Only config splits given (no base APK). Give the whole split set."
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
  MODE=play
  [[ -z "$base_abi" ]] || inv "${base##*/} holds native code (${base_abi}) and comes with splits: not a Play split set."
  [[ -z "$ABIS" || "$ABIS" == arm64-v8a ]] || inv "ABI split ${ABIS}: gradle.properties builds arm64-v8a only (D3)."
  [[ -n "$ABIS" ]] || ws_warn "No ABI split given: only ${base##*/} is compared, so liblnd.so is not."
  SRC="Google Play split set (${#OFFICIAL[@]} APKs)"
else
  MODE=github
  [[ "$base_abi" == arm64-v8a ]] || inv "${base##*/} holds native code for ${base_abi}: the GitHub APK is arm64-v8a only (D3)."
  SRC="GitHub release APK"
fi
ARCH=arm64-v8a
GH_NOTE=""
if [[ "$MODE" == github && -n "$BINARY" ]]; then
  a="blixt-wallet-mainnet-${VNAME}.apk" r="${WS_CALLER_DIR}/.release.$$"
  if ws_dl "https://api.github.com/repos/${REPO}/releases/tags/v${VNAME}" "$r" 2>/dev/null; then
    want="$(gh_digest "$r" "$a")"
    if [[ "$want" =~ ^[0-9a-f]{64}$ ]]; then
      [[ "$want" == "$APP_HASH" ]] && GH_NOTE="It matches the sha256 GitHub publishes for ${a}." \
        || GH_NOTE="It does NOT match the sha256 GitHub publishes for ${a} (${want})."
    fi
  fi
  rm -f "$r"
  GH_NOTE="${GH_NOTE:-Not checked against GitHub: no release v${VNAME} with a published sha256 for ${a}.}"
  ws_info "Given APK: ${GH_NOTE}"
fi
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$VNAME" TAG="v${VNAME}"
ws_info "Official: ${SRC}, ${VNAME} (${VCODE}), ${ARCH}, signer ${SIGNER:-unknown}"

[[ -n "$W" ]] || { ws_workspace blixt "$VERSION" "$MODE"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp" "${W}/tools" "${W}/build-lock" "${W}/gradle" "${W}/p" "${W}/vm" "${W}/vmin"
n=0; for f in "${OFFICIAL[@]}"; do
  [[ "$f" -ef "${W}/official/${f##*/}" ]] || cp "$f" "${W}/official/${f##*/}"; n=$((n + 1))
done
[[ -r /dev/kvm && -w /dev/kvm ]] || nov "/dev/kvm is not readable and writable for $(id -un) (needs the kvm group)."
[[ -r "${GOLDEN_DIR}/storage/data.qcow2" && -r "${GOLDEN_DIR}/storage2/data2.qcow2" ]] || nov "No readable golden image at ${GOLDEN_DIR}."
[[ -r "$VM_KEY" ]] || nov "VM key ${VM_KEY} is not readable."

ws_section "TOOLS IMAGE"
fetch "$APKTOOL_URL" "${W}/tools/apktool.jar" "$APKTOOL_SHA256"
fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
TOOLS_IMG="localhost/ws-blixt-tools:${WS_RUN_ID}" PROTO_IMG="localhost/ws-blixt-proto:${WS_RUN_ID}"
printf 'FROM %s\nRUN apt-get update && apt-get install -y --no-install-recommends python3 openjdk-17-jre-headless unzip && rm -rf /var/lib/apt/lists/*\nCOPY apktool.jar bundletool.jar /opt/\n' "$GO_IMG" > "${W}/tools/Containerfile"
ws_track_image "$TOOLS_IMG"
targs=(--platform "$PLATFORM" -t "$TOOLS_IMG" -f "${W}/tools/Containerfile"); [[ "$WS_ENGINE" != podman ]] || targs=(--format docker --layers=false "${targs[@]}")
bg_wait "${CTR[@]}" build "${targs[@]}" "${W}/tools" || nov "Tools image build failed (network or registry?); see the output above."

ws_section "OFFICIAL liblnd.so BUILD INFO (disclosed)"
cat > "${W}/ws.py" <<'EOF'
import hashlib, os, re, subprocess, sys, xml.etree.ElementTree as ET, zipfile
def fsha(p):
    with open(p, 'rb') as f: return hashlib.sha256(f.read()).hexdigest()
def decode(apk, d):
    if not os.path.isdir(d):
        subprocess.run(['java', '-jar', '/opt/apktool.jar', 'd', '-f', '--no-src', '-o', d, apk], check=True, capture_output=True)
    return d
if sys.argv[1] == 'lnd':  # the official liblnd.so, from whichever APK holds it
    for p in sys.argv[2:]:
        z = zipfile.ZipFile(p)
        if 'lib/arm64-v8a/liblnd.so' in z.namelist(): open('official-liblnd.so', 'wb').write(z.read('lib/arm64-v8a/liblnd.so')); break
    sys.exit(0)
AN = '{http://schemas.android.com/apk/res/android}'
PLAY = {'com.android.stamp.source': lambda v: v == 'https://play.google.com/store',
        'com.android.stamp.type': lambda v: v == 'STAMP_TYPE_DISTRIBUTION_APK',
        'com.android.vending.derived.apk.id': lambda v: v.isdigit()}
SIG = re.compile(r'META-INF/(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC))')
def entries(z): return {i.filename: z.read(i) for i in z.infolist() if not i.is_dir()}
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
    a = entries(zipfile.ZipFile(off))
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
        if k in ('resources.arsc', 'AndroidManifest.xml') and k in a and k in b and decoded_same(off, bui, k, t):
            acc.write(f'{lab}: {k} ({"apktool-decoded res/ identical" if k[0] == "r" else "Google Play labels only"})\n'); continue
        where = 'only in official' if k not in b else 'only in built' if k not in a else 'differs'
        cnt.write(f'{lab}: {k} {where}\n'); nc += 1
    print(f'{lab}|{nc}|{fsha(off)}|{fsha(bui)}')
EOF
rel=(); for f in "${OFFICIAL[@]}"; do rel+=("official/${f##*/}"); done
tools --entrypoint python3 "$TOOLS_IMG" ws.py lnd "${rel[@]}" || nov "Could not read the official APK(s)."
[[ -s "${W}/official-liblnd.so" ]] || nov "No lib/arm64-v8a/liblnd.so in the official APK(s): give the GitHub APK or a split set with its arm64-v8a split."
# lnd commit, Go version, ldflags: from the official liblnd.so's build info (Blixt's source does not record them).
tools --entrypoint go "$TOOLS_IMG" version -m official-liblnd.so > "${W}/official-liblnd.buildinfo" || nov "go version -m could not read official-liblnd.so."
bi() { sed -n "s/^[[:space:]]*build[[:space:]]*$1=//p" "${W}/official-liblnd.buildinfo" | head -n1; }
LNDC="$(bi vcs.revision)" gov="$(head -n1 "${W}/official-liblnd.buildinfo" | awk '{print $2}')"
[[ "$LNDC" =~ ^[0-9a-f]{40}$ ]] || nov "The official liblnd.so names no lnd commit (vcs.revision)."
[[ "$gov" == "$GO_VERSION" ]] || nov "The official liblnd.so was built with ${gov:-an unknown Go}, this script pins ${GO_VERSION}: update the script."
OFF_LDF="$(bi -ldflags | tr -d '"')"
ws_info "Official liblnd.so: sha256 $(ws_sha256 "${W}/official-liblnd.so"), lnd commit ${LNDC}, ${gov}, ldflags ${OFF_LDF}, vcs.modified $(bi vcs.modified)"

ws_section "SOURCE (${REPO} ${TAG}; lnd ${LNDC})"
ws_git_checkout "$TOOLS_IMG" "https://github.com/${REPO}.git" "$TAG" "${W}/p/blixt-wallet"
COMMIT="$WS_COMMIT" TAG_TYPE="$WS_TAG_TYPE"
g="${W}/p/blixt-wallet/android/app/build.gradle"
grep -qE "^ +versionCode ${VCODE}\$" "$g" && grep -qE "^ +versionName \"${VERSION}\"\$" "$g" \
  || nov "android/app/build.gradle at ${TAG} is not versionName ${VERSION}, versionCode ${VCODE}."
# Upstream lnd with its tags (git describe) plus the fork commit; LF endings, as in the official .so.
logged "${W}/clone-lnd.log" tools --entrypoint sh "$TOOLS_IMG" -c '
  set -e; cd p; git clone --quiet --no-checkout "$1" lnd_use-this-one; cd lnd_use-this-one
  git fetch --quiet "$2" "$3"; git -c advice.detachedHead=false checkout --quiet "$3"
  sed -n "s/^distributionUrl=.*gradle-\([0-9.]*\)-bin\.zip$/\1/p" ../blixt-wallet/android/gradle/wrapper/gradle-wrapper.properties > /w/gradle-version.txt
  sha256sum ../blixt-wallet/android/gradle/wrapper/gradle-wrapper.jar | cut -d" " -f1 > /w/wrapper-sha.txt' sh "$LND_UPSTREAM" "$LND_FORK" "$LNDC" \
  || nov "lnd clone failed (see ${W}/clone-lnd.log)."
# C11: the committed gradle-wrapper.jar is a build tool; Gradle publishes its sha256 per version.
gv="$(cat "${W}/gradle-version.txt")"; [[ "$gv" =~ ^[0-9.]+$ ]] || nov "Could not read the Gradle version."
fetch "https://services.gradle.org/distributions/gradle-${gv}-wrapper.jar.sha256" "${W}/wrapper.sha256"
[[ "$(tr -d ' \n' < "${W}/wrapper.sha256")" == "$(cat "${W}/wrapper-sha.txt")" ]] || nov "gradle-wrapper.jar is not Gradle ${gv}'s published wrapper: not running it."
ws_ok "gradle-wrapper.jar matches Gradle ${gv}'s published sha256."
# bun.lock names the folder it expects turbo-lnd's GitHub tarball in; see the app step.
TURBO="$(grep -oE '"[a-z0-9]+-react-native-turbo-lnd-[0-9a-f]{7}"\]' "${W}/p/blixt-wallet/bun.lock" | head -n1 | tr -d '"]')"
[[ -n "$TURBO" ]] || nov "bun.lock names no react-native-turbo-lnd GitHub folder."

ws_section "lnd MOBILE BINDINGS (make mobile-rpc mobile-cgo-mode)"
ws_track_image "$PROTO_IMG"
sed "s|^FROM golang:1.25.3-bookworm\$|FROM ${GO_IMG}|" "${W}/p/lnd_use-this-one/lnrpc/Dockerfile" > "${W}/tools/Dockerfile.proto"
grep -q "^FROM ${GO_IMG}\$" "${W}/tools/Dockerfile.proto" || nov "lnrpc/Dockerfile is not FROM golang:1.25.3-bookworm: update the script."
pv="$(tools -w /w/p/lnd_use-this-one --entrypoint go "$TOOLS_IMG" list -f '{{.Version}}' -m google.golang.org/protobuf github.com/grpc-ecosystem/grpc-gateway/v2)" \
  || nov "go list could not read the protobuf versions."
targs=(--platform "$PLATFORM" -t "$PROTO_IMG" -f "${W}/tools/Dockerfile.proto" --build-arg "PROTOBUF_VERSION=$(sed -n 1p <<< "$pv")" --build-arg "GRPC_GATEWAY_VERSION=$(sed -n 2p <<< "$pv")")
[[ "$WS_ENGINE" != podman ]] || targs=(--format docker --layers=false "${targs[@]}")
bg_wait "${CTR[@]}" build "${targs[@]}" "${W}/p/lnd_use-this-one/lnrpc" || nov "lnd proto image build failed; see the output above."
# shellcheck disable=SC2046
logged "${W}/protos.log" ws_ctr run --rm --platform "$PLATFORM" $(ws_user_flags) -e HOME=/tmp -e UID="$(id -u)" -e COMPILE_MOBILE=1 -e SUBSERVER_PREFIX=1 \
  -v "${W}/p/lnd_use-this-one:/build" "$PROTO_IMG" || nov "lnd's gen_protos.sh failed (see ${W}/protos.log)."
tools -w /w/p/lnd_use-this-one --entrypoint sh "$TOOLS_IMG" -c 'sed -i "s/package lndmobile/package main/" mobile/*.go && git describe --tags --dirty > /w/lnd-describe.txt && git status --porcelain > /w/lnd-status.txt' \
  || nov "mobile-cgo-mode or git describe failed."
LND_DESC="$(cat "${W}/lnd-describe.txt")" LND_DIRTY="$(grep -c . "${W}/lnd-status.txt" || true)"
ws_info "lnd after mobile-rpc: ${LND_DESC}; ${LND_DIRTY} changed or new path(s) (${W}/lnd-status.txt). Official: ${OFF_LDF##*=}"

ws_section "WINDOWS TOOLS AND WSL ROOT FILESYSTEM"
for d in "${DL[@]}"; do IFS='|' read -r nm u h <<< "$d"; fetch "$u" "${W}/vmin/${nm}.zip" "$h"; done
mkdir -p "${W}/vmin/${LM%/*}"
fetch https://raw.githubusercontent.com/JssDWt/lspd/ece77f65e1160fd687ee11a620cb171aebd317e4/go.mod "${W}/vmin/$LM" e033f92092b20de9d0b8ec1809596a7f9fd6472684be7eacb9638f2195155dae
x="blixt-${WS_RUN_ID}-rootfs"; ws_track_container "$x"
ws_ctr create --name "$x" --platform "$PLATFORM" "$DEB_IMG" >/dev/null && ws_ctr export -o "${W}/vmin/rootfs.tar" "$x" \
  && ws_ctr rm "$x" >/dev/null || nov "Could not export the WSL root filesystem from ${DEB_IMG}."
cat > "${W}/vmin/bl.ps1" <<'PS1'
param([string]$P, [string]$T = 'x', [string]$A = 'x')
$ErrorActionPreference = 'Continue'; $ProgressPreference = 'SilentlyContinue'
$U = 'C:\Users\CocoT1'; $S = "$U\AppData\Local\Android\Sdk"; $W = 'C:\ws'; $B = "$U\Projects\blixt-wallet"; $L = "$U\Projects\lnd_use-this-one"
$env:ANDROID_HOME = $S; $env:ANDROID_SDK_ROOT = $S; $env:GRADLE_USER_HOME = "$U\.gradle"; $env:GOPATH = "$U\go"; $env:GOTOOLCHAIN = 'local'
$env:JAVA_HOME = "$W\jdk21"; $env:BUN_INSTALL_CACHE_DIR = "$U\.bun\install\cache"
$env:Path = "$W\jdk21\bin;$W\node;$W\bun;C:\Program Files\Go\bin;C:\Program Files\Git\cmd;$env:Path"
trap { "ERROR: $_"; exit 59 }
function X {  # X CODE CMD ARGS: no declared parameters, so no argument of CMD can bind to one;
  # @(): else a lone argument is a string, and @r splats its letters.
  $c, $e = $args[0, 1]; $r = @($args | Select-Object -Skip 2); if (!(Get-Command $e -ErrorAction SilentlyContinue)) { "not found: $e"; exit $c }
  $global:LASTEXITCODE = 0; & $e @r 2>&1 | ForEach-Object { "$_" }; if ($LASTEXITCODE) { "FAILED (exit $LASTEXITCODE): $e $r"; exit $c }
}
switch ($P) {
  'wsl' {
    Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -All -NoRestart -ErrorAction Stop | Out-Null
    Set-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem LongPathsEnabled 1 -Type DWord -ErrorAction Stop
  }
  'setup' {
    X 51 wsl --set-default-version 1; X 51 wsl --import deb "$W\wsl" "$W\rootfs.tar"; X 51 wsl /bin/true; X 51 wsl wslpath -u 'C:\'
    $to = @{ go = 'C:\Program Files\Go'; node = "$W\node"; bun = "$W\bun"; jdk21 = "$W\jdk21"; jdk17 = "$W\jdk17"; ct = "$S\cmdline-tools\latest" }
    foreach ($z in $to.Keys) {
      New-Item -ItemType Directory -Force "$W\x$z", (Split-Path $to[$z]) -ErrorAction Stop | Out-Null; X 51 tar -xf "$W\$z.zip" -C "$W\x$z"
      Move-Item (Get-ChildItem "$W\x$z")[0].FullName $to[$z] -ErrorAction Stop
    }
    ("y`n" * 40) | & "$S\cmdline-tools\latest\bin\sdkmanager.bat" --licenses | Out-Null
    # NDK 27 is react-native-nitro-tor's ndkVersion; without it Gradle fetches it mid-build. sdkmanager checks the SHA-1 Google
    # publishes: android-ndk-r27-windows.zip 0ea2756e6815356831bda3af358cce4cdb6a981e (sha256 342ceafd7581ae26a0bd650a5e0bbcd0aa2ee15eadfd7508b3dedeb1372d7596).
    X 51 "$S\cmdline-tools\latest\bin\sdkmanager.bat" platform-tools build-tools`;36.0.0 platforms`;android-36 ndk`;28.2.13676358 ndk`;27.0.12077973 cmake`;3.22.1
    X 51 git config --global safe.directory '*'; X 51 git config --global core.autocrlf false; X 51 git config --global core.longpaths true
    "go: $(go version); node $(node --version); bun $(bun --version); $(cmd /c 'java -version 2>&1' | Select-Object -First 1)"
  }
  'lnd' {
    # lnd's android-cgo target, arm64-v8a only (the app's only ABI).
    Set-Location $L; $env:CGO_ENABLED = '1'; $env:GOOS = 'android'; $env:GOARCH = 'arm64'
    $env:GOPROXY = 'file:///C:/ws/proxy,https://proxy.golang.org,direct'
    $env:CC = "$S\ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin\aarch64-linux-android35-clang.cmd"
    $r = 'autopilotrpc chainrpc invoicesrpc neutrinorpc peersrpc routerrpc signrpc verrpc walletrpc watchtowerrpc wtclientrpc'
    X 41 go build -v -buildmode=c-shared "-tags=mobile dev $r" -ldflags " -s -w -buildid= -X github.com/lightningnetwork/lnd/build.Commit=$T" -o build\android\arm64-v8a\liblnd.so github.com/lightningnetwork/lnd/mobile
    New-Item -ItemType Directory -Force "$W\out" -ErrorAction Stop | Out-Null; Copy-Item build\android\arm64-v8a\liblnd.so "$W\out\" -ErrorAction Stop
  }
  'app' {
    Set-Location $B; X 31 bun install --frozen-lockfile
    # The repo moved hsjoberg -> smolcars: bun caches the new owner, bun.lock wants $T, bun skips it silently.
    if (!(Test-Path node_modules\react-native-turbo-lnd\package.json)) {
      $c = Get-ChildItem $env:BUN_INSTALL_CACHE_DIR -Directory | Where-Object Name -like "@GH@*-react-native-turbo-lnd-$($T.Substring($T.Length - 7))@@@1" | Select-Object -First 1
      if (!$c) { "no turbo-lnd tarball in the bun cache"; exit 34 }
      "turbo-lnd: bun cache $($c.Name) linked as @GH@$T@@@1"; Copy-Item -Recurse $c.FullName "$env:BUN_INSTALL_CACHE_DIR\@GH@$T@@@1" -ErrorAction Stop
      X 31 bun install --frozen-lockfile; if (!(Test-Path node_modules\react-native-turbo-lnd\package.json)) { exit 34 }
    }
    X 31 git diff --quiet package.json bun.lock
    New-Item -ItemType Directory -Force android\app\src\main\jniLibs\arm64-v8a -ErrorAction Stop | Out-Null
    Copy-Item "$L\build\android\arm64-v8a\liblnd.so" android\app\src\main\jniLibs\arm64-v8a\ -ErrorAction Stop
    # proto/lightning.js (gitignored): gen-proto until ad3ba2b, name order, plus -p proto for imports of lightning.proto.
    $f = @(@(Get-ChildItem proto -Filter *.proto -File) + @(Get-ChildItem proto -Directory | ForEach-Object { Get-ChildItem $_.FullName -Filter *.proto -File }) |
      ForEach-Object { $_.FullName.Substring($B.Length + 1).Replace('\', '/') })
    X 35 node node_modules\protobufjs-cli\bin\pbjs -t static-module -w es6 --force-long -p proto -o proto/lightning.js @f
    X 35 node node_modules\protobufjs-cli\bin\pbts -o proto/lightning.d.ts proto/lightning.js
    "NITRO $((Get-FileHash node_modules\react-native-nitro-tor\android\src\main\jni\libs\arm64-v8a\libreactnativenitrotor-prebuilt.a).Hash)"
    # npx rejects package.json's overrides: autolinking runs rnc-cli with node.
    Set-Content "$W\npx.cmd" '@node node_modules\@react-native-community\cli\build\bin.js %2 %3'; $env:Path = "$W;$env:Path"
    Set-Location android; X 33 .\gradlew.bat $A --no-daemon --stacktrace "-Porg.gradle.java.installations.paths=$W\jdk17"
    Get-ChildItem app\build\outputs -Recurse -Include *.apk, *.aab | Copy-Item -Destination "$W\out\" -ErrorAction Stop
    Get-ChildItem "$W\out" | ForEach-Object { "OUT $($_.Name)" }
  }
}
PS1

ws_section "WINDOWS VM (dockur, overlay of ${GOLDEN_DIR}; RAM ${VM_RAM}, ${VM_CPUS} cores)"
# ssh/scp from the tools image; the VM listens on 127.0.0.1 and is per-run: host key not pinned.
SSH_OPTS=(-i /k -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ServerAliveInterval=30 -o ServerAliveCountMax=20 -o ConnectTimeout=15)
vm_ssh() { ws_ctr run --rm -i --network host -v "${W}/vm/key:/k:ro" --entrypoint ssh "$TOOLS_IMG" "${SSH_OPTS[@]}" -p "$VM_PORT" Docker@127.0.0.1 "$@"; }
vm_ps() { vm_ssh "powershell -NoProfile -ExecutionPolicy Bypass -File C:\\ws\\bl.ps1 $*" < /dev/null; }
vm_hash() { vm_ssh "powershell -NoProfile -Command (Get-FileHash '$1').Hash" < /dev/null | tr -d '\r\n' | tr 'A-F' 'a-f' || true; }
vm_scp() {  # vm_scp HOSTDIR FROM TO, HOSTDIR at /f. -O: an SFTP-mode download stops at 200 KiB with exit 0.
  local d="$1"; shift
  ws_ctr run --rm --network host -v "${W}/vm/key:/k:ro" -v "${d}:/f" --entrypoint scp "$TOOLS_IMG" -q -O "${SSH_OPTS[@]}" -P "$VM_PORT" "$@"
}
vm_put() { vm_scp "${W}/vmin" "/f/$1" "Docker@127.0.0.1:C:/ws/$1" && [[ "$(vm_hash "C:\\ws\\$1")" == "$(ws_sha256 "${W}/vmin/$1")" ]] || nov "Could not copy $1 into the VM intact."; }
vm_get() { vm_scp "$2" "Docker@127.0.0.1:C:/ws/out/$1" /f/ && [[ "$(vm_hash "C:\\ws\\out\\$1")" == "$(ws_sha256 "$2/$1")" ]] || nov "Could not copy $1 out of the VM intact."; }
vm_wait() {  # vm_wait WHAT: until SSH answers (15 min)
  for _ in $(seq 1 90); do
    vm_ssh "type C:\\OEM\\done.txt" < /dev/null > /dev/null 2>&1 && return 0
    [[ -n "$(ws_ctr ps -q --filter "name=${VM_NAME}")" ]] || nov "The VM container exited ($1)."
    sleep 10
  done
  nov "Windows did not answer over SSH within 15 min ($1)."
}
VM_NAME="blixt-${WS_RUN_ID}-vm"
install -m 600 "$VM_KEY" "${W}/vm/key"
mkdir -p "${W}/vm/storage" "${W}/vm/storage2"
cp "${GOLDEN_DIR}"/storage/windows.* "${W}/vm/storage/" && chmod u+w "${W}"/vm/storage/windows.* || nov "Could not copy the dockur state files."
for s in storage/data.qcow2:/golden storage2/data2.qcow2:/golden2; do  # copy-on-write; golden disks read-only
  d="${s%%:*}"; ws_ctr run --rm "${KEEP[@]}" --entrypoint qemu-img -v "${GOLDEN_DIR}/storage:/golden:ro" -v "${GOLDEN_DIR}/storage2:/golden2:ro" \
    -v "${W}/vm:/vm" "$WIN_IMAGE" create -q -f qcow2 -F qcow2 -b "${s#*:}/${d##*/}" "/vm/${d}" || nov "Could not create the overlay for ${d}."
done
ws_track_container "$VM_NAME"
ws_ctr run -d --name "$VM_NAME" "${KEEP[@]}" -e VERSION=2022 -e RAM_SIZE="$VM_RAM" -e CPU_CORES="$VM_CPUS" -e DISK_SIZE=64G -e DISK2_SIZE=32G -e DISK_FMT=qcow2 \
  -v "${W}/vm/storage:/storage" -v "${W}/vm/storage2:/storage2" -v "${GOLDEN_DIR}/storage:/golden:ro" -v "${GOLDEN_DIR}/storage2:/golden2:ro" \
  -p 127.0.0.1::22 --device /dev/kvm --device /dev/net/tun --cap-add NET_ADMIN --stop-timeout 120 "$WIN_IMAGE" > /dev/null || nov "Could not start the VM container."
VM_PORT="$(ws_ctr port "$VM_NAME" 22/tcp | head -n1)"; VM_PORT="${VM_PORT##*:}"
[[ "$VM_PORT" =~ ^[0-9]+$ ]] || nov "Could not read the VM's SSH port."
vm_wait boot; ws_ok "Windows is up (SSH on 127.0.0.1:${VM_PORT})."
d="${LM%/*}"; vm_ssh "mkdir C:\\ws C:\\Users\\CocoT1\\Projects C:\\ws\\${d//\//\\}" < /dev/null > /dev/null || nov "Could not create C:\\ws in the VM."
for f in bl.ps1 rootfs.tar go.zip node.zip bun.zip jdk21.zip jdk17.zip ct.zip "$LM"; do vm_put "$f"; done
# WSL 1 and long paths: the feature, one reboot, then the pinned Debian root filesystem (WSL 2 needs a newer Windows).
logged "${W}/vm-wsl.log" vm_ps -P wsl || nov "Could not enable WSL in the VM (see ${W}/vm-wsl.log)."
vm_ssh "shutdown /r /t 0" < /dev/null > /dev/null 2>&1 || true
for i in $(seq 1 60); do
  sleep 15; vm_wait reboot
  [[ "$(vm_ssh "powershell -NoProfile -Command (Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux).State" < /dev/null | tr -d '\r\n' || true)" == Enabled ]] && break
  [[ "$i" -lt 60 ]] || nov "WSL was not enabled 15 min after the reboot."
done
logged "${W}/vm-setup.log" vm_ps -P setup || nov "VM setup failed: WSL, Windows tools or Android SDK (see ${W}/vm-setup.log)."
ws_info "Sources into C:\\Users\\CocoT1\\Projects..."
tools --entrypoint tar "$TOOLS_IMG" -cf - -C /w/p blixt-wallet lnd_use-this-one \
  | vm_ssh "tar -xf - -C C:/Users/CocoT1/Projects" || nov "Could not copy the sources into the VM."

ws_section "liblnd.so (lnd ${LNDC}, Go ${GO_VERSION}, NDK 28.2.13676358 API 35, in the VM)"
logged "${W}/lnd-build.log" vm_ps -P lnd -T "$LND_DESC" || nov "liblnd.so build failed in the VM (see ${W}/lnd-build.log); no verdict."
vm_get liblnd.so "${W}/built"
lo="$(ws_sha256 "${W}/official-liblnd.so")" lb="$(ws_sha256 "${W}/built/liblnd.so")"
tools --entrypoint go "$TOOLS_IMG" version -m built/liblnd.so > "${W}/built-liblnd.buildinfo" 2>/dev/null || true
diff <(grep -vE '^[^[:space:]]' "${W}/official-liblnd.buildinfo") <(grep -vE '^[^[:space:]]' "${W}/built-liblnd.buildinfo") > "${W}/cmp/liblnd-buildinfo.diff" || true
if [[ "$lo" == "$lb" ]]; then LIBLND_NOTE="liblnd.so rebuilt from lnd ${LNDC}: identical to the official one (${lo})."
else LIBLND_NOTE="liblnd.so rebuilt from lnd ${LNDC} differs (official ${lo}, built ${lb}; build info: $(grep -c '^[<>]' "${W}/cmp/liblnd-buildinfo.diff" || true) line(s) differ). The app is built with ours, so it counts."; fi
ws_info "C11: ${LIBLND_NOTE}"
ws_diff_preview "${W}/cmp/liblnd-buildinfo.diff"

[[ "$MODE" == play ]] && TASK=bundleChainmainnetNormalRelease || TASK=assembleChainmainnetNormalRelease
ws_section "BUILD (${TASK}, Gradle ${gv} on Zulu JDK 21.0.10, toolchain JDK 17.0.20.1, Node 22.22.0, bun 1.3.9)"
rc=0; logged "${W}/build.log" vm_ps -P app -T "$TURBO" -A "$TASK" || rc=$?
NITRO="$(sed -n 's/^NITRO \([0-9A-F]\{64\}\).*/\1/p' "${W}/build.log" | tr 'A-F' 'a-f')"
grep -q '^turbo-lnd: bun cache' "${W}/build.log" && TURBO_NOTE=" turbo-lnd: bun cached it as smolcars-, bun.lock expects ${TURBO}; linked under that name, same bytes." || TURBO_NOTE=""
ftbfs_note=""
if [[ "$rc" -ne 0 ]]; then
  [[ "$rc" -ne 90 && "$rc" -lt 128 ]] || nov "Build exited ${rc} (log not written, killed or stopped); no verdict."
  kind="$(ws_gradle_failure_kind "${W}/build.log")"
  # ftbfs only from Gradle (exit 33), never bun (31), turbo-lnd (34), pbjs (35), setup (59) or the VM.
  [[ "$kind" == source && "$rc" -eq 33 ]] || nov "Build failed (exit ${rc}, ${kind}); not a source error in the Gradle step, no verdict. Log: ${W}/build.log"
  ws_error "The build reports a source error at ${COMMIT}."
  ftbfs_note="Blixt ${VERSION} (${SRC}): ${TASK} failed at tag ${TAG}, commit ${COMMIT}, with a compiler or bundler error. Log: build.log"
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
  d+=$'\n'"Tag ${TAG}: ${TAG_TYPE}, commit ${COMMIT}."
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "${VNAME:-$VERSION}" "${VCODE:-unknown}" "$1" "${APP_HASH:-unknown}" "${COMMIT:-unknown}" "$d"
  echo ""
  echo "appHash is the ${SRC}'s $([[ "$MODE" == play ]] && echo "base APK" || echo APK) as provided (publish this one); the hashes below are labelled."
  for i in "${!LABELS[@]}"; do echo "  ${LABELS[$i]}: official ${OFF_HASH[$i]}"; echo "  ${LABELS[$i]}: built    ${BUILT_HASH[$i]}"; done
  echo "  liblnd.so (arm64-v8a): official ${lo}"; echo "  liblnd.so (arm64-v8a): built    ${lb}"
  echo "  libreactnativenitrotor-prebuilt.a (react-native-nitro-tor, not rebuilt): ${NITRO:-unknown}"
  [[ -z "${BUILD_LOCK_FILE:-}" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
if [[ -n "$ftbfs_note" ]]; then
  results ftbfs "source error at ${COMMIT}"
  ws_write_yaml ftbfs "$ftbfs_note" "${HASHES[@]}"
  exit 1
fi

ws_section "OUTPUTS AND BUILD RECORD (ws-buildlock, verdict unaffected)"
mapfile -t outs < <(sed -n 's/^OUT \(.*\.a[pa][kb]\)\r\{0,1\}$/\1/p' "${W}/build.log")
[[ "${#outs[@]}" -eq 1 ]] || nov "${TASK} exited 0 but left ${#outs[@]} APK/AAB file(s) (see ${W}/build.log)."
vm_get "${outs[0]}" "${W}/built"; OUT="${outs[0]}"
vm_ssh "tar -cf - -C C:/Users/CocoT1/.gradle/caches/modules-2 files-2.1" < /dev/null \
  | { mkdir -p "${W}/gradle/caches/modules-2"; tools -i --entrypoint tar "$TOOLS_IMG" -xf - -C /w/gradle/caches/modules-2; } \
  || ws_warn "Could not copy the Gradle module cache out of the VM: build-lock.json lacks Gradle rows."
BUILD_LOCK_FILE=""; BL_SH="${W}/tools/ws-buildlock.sh"; bl_rc=0
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  tools --entrypoint bash "$TOOLS_IMG" /w/tools/ws-buildlock.sh --out /w/build-lock --gradle-home /w/gradle --src /w/p/blixt-wallet \
    --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" > "${W}/build-lock.log" 2>&1 || bl_rc=$?
  BL="${W}/build-lock/build-lock.json"
  if [[ "$bl_rc" -eq 0 && -s "$BL" ]] && grep -q '"ecosystem": *"gradle"' "$BL" && grep -q '"ecosystem": *"npm"' "$BL"; then
    BUILD_LOCK_FILE="$BL"; ws_ok "build-lock.json (gradle and npm rows): ${BL} (sha256 $(ws_sha256 "$BL"))"
  else ws_warn "No usable build-lock.json with gradle and npm rows (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

: > "${W}/cmp/pairs.txt"
if [[ "$MODE" == github ]]; then
  echo "official/${OFFICIAL[0]##*/}|built/${OUT}" > "${W}/cmp/pairs.txt"
else
  ws_section "RENDER (bundletool: every split the given set holds)"
  # Device spec: arm64-v8a, the set's languages, one run per density (xxhdpi if none), the base's minSdk.
  langs="" dpis=""
  for f in "${OFFICIAL[@]:1}"; do
    c="${SPLIT_OF[$f]}"
    case "$c" in
      arm64_v8a) ;;
      ldpi|mdpi|tvdpi|hdpi|xhdpi|xxhdpi|xxxhdpi) dpis+=" $c" ;;
      [a-z][a-z]|[a-z][a-z][a-z]|[a-z][a-z]_[A-Z][A-Z]) langs+="${langs:+,}\"${c/_/-}\"" ;;
      *) ws_warn "${f##*/}: split '${c}' of an unknown kind; a difference unless bundletool makes it." ;;
    esac
  done
  [[ "$MINSDK" =~ ^[0-9]+$ ]] || nov "Could not read the base's minSdkVersion."
  declare -A DPI=([ldpi]=120 [mdpi]=160 [tvdpi]=213 [hdpi]=240 [xhdpi]=320 [xxhdpi]=480 [xxxhdpi]=640)
  for d in ${dpis:-xxhdpi}; do
    printf '{"supportedAbis":["arm64-v8a"],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "${langs:-\"en\"}" "${DPI[$d]}" "$MINSDK" > "${W}/built/spec-${d}.json"
    logged "${W}/built/render-${d}.log" tools -w /w/built --entrypoint bash "$TOOLS_IMG" -c '
      set -e; rm -rf "r-$1"; mkdir "r-$1"
      java -jar /opt/bundletool.jar build-apks --bundle="$2" --output="r-$1/a.apks" --device-spec="spec-$1.json" --overwrite
      cd "r-$1" && unzip -q a.apks "splits/*.apk" && rm a.apks && ls splits' sh "$d" "$OUT" || nov "bundletool could not render the AAB (see ${W}/built/render-${d}.log)."
  done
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

ws_section "COMPARE"
summary="$(tools --entrypoint python3 "$TOOLS_IMG" ws.py cmp)" || nov "Comparison failed."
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
# Play set without the ABI split: count liblnd.so here.
if [[ "$lo" != "$lb" && -z "$ABIS" && "$MODE" == play ]]; then COUNTED=$((COUNTED + 1)); echo "liblnd.so (rebuilt, not in the given set) differs" >> "${W}/cmp/counted.txt"; fi

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
n_acc="$(wc -l < "${W}/cmp/accepted.txt" || true)"
results "$verdict"
[[ "$MODE" == play ]] && how="${TASK}, every given split rendered with bundletool 1.18.3 and paired by its split attribute" || how="${TASK}, ${OUT}"
ws_write_yaml "$verdict" "Blixt Wallet ${VERSION} (${VCODE}) ${SRC} vs tag ${TAG} (${TAG_TYPE}), commit ${COMMIT}.${GH_NOTE:+ ${GH_NOTE}}
Build: Windows Server 2022 VM at the developer's paths (C:/Users/CocoT1/..., as the official .so files record), Hermes via android/hermesc.cmd in WSL 1 (Debian 12): bun 1.3.9 install --frozen-lockfile, ${how}; Gradle on Zulu JDK 21.0.10, JDK 17.0.20.1 as toolchain, Node 22.22.0 (the developer's bun, Node and JDK versions are not known). Autolinking: rnc-cli via node (npx rejects the overrides).${TURBO_NOTE}
liblnd.so (C11): rebuilt in the VM from lnd ${LNDC} (named in its build info; upstream tags plus hsjoberg/lnd), android-cgo recipe, Go ${GO_VERSION} at C:/Program Files/Go, GOPATH C:/Users/CocoT1/go, NDK 28.2.13676358 API 35; Go bindings from lnd's proto image. Ours: ${LND_DESC}, ${LND_DIRTY} changed or new path(s); official: ${OFF_LDF##*=}. ${LIBLND_NOTE}
Not rebuilt (C11 rollout): libreactnativenitrotor-prebuilt.a from react-native-nitro-tor 0.5.2 (smolcars, npm; sha256 ${NITRO:-unknown}), linked into libcxx-react-native-nitro-tor.so.
github.com/breez/lspd is gone from GitHub and proxy.golang.org: lnd needs its go.mod at ece77f65e116 (via djkazic/breez v0.0.8), from the same commit in JssDWt/lspd (pinned, as go.sum) via a file proxy.
Not in git: proto/lightning.js and .d.ts, the developer's gen-proto (package.json until ad3ba2b) plus -p proto, which its imports need; protobufjs-cli 2.0.0 from bun.lock. The file order changes it: a possible cause if the JS bundle differs. Release signing: the repo's debug.keystore (signature only).
Compared: every ZIP entry by SHA-256 of its content. Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -gt 0 ]] && echo ": $(cut -d' ' -f2- "${W}/cmp/counted.txt" | head -n5 | paste -sd';' -)")$([[ -s "${W}/cmp/res-diff.txt" ]] && echo ". Decoded resources: $(head -n4 "${W}/cmp/res-diff.txt" | sed 's/^[^:]*: //' | paste -sd' ' -)"). Accepted (WS #574): ${n_acc// /} (root META-INF signing files, official only; Google Play SourceStamp and manifest labels; resources.arsc when the apktool-decoded res/ trees match)." "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
