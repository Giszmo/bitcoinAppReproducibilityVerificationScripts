#!/usr/bin/env bash
# coconut-v0.2.0_build.sh - Coconut Wallet (onl.coconut.wallet) Android reproducible build verification
# Version:          v0.2.0
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-26
# Organization:     WalletScrutiny.com
# App ID:           onl.coconut.wallet
# Project:          https://github.com/noncelab/coconut_wallet
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official Google Play splits; clone tag v<version>; build a toolchain image with the tag's
#   Flutter and the Go and Rust versions named in the official libraries; choose the package versions as of
#   the tag's commit (upstream has no lock files); run upstream's release lane (android/fastlane/Fastfile)
#   in the folder the official libraries name; render with bundletool; compare every ZIP entry.
#   Library ws-rb-core (#1023); build-lock.json (#1000).
#   The three .env files are not public: they come from the official APK and are never shown.
#   WS_KEEP=1 keeps images, containers and sources. WS_MIN_FREE_GB: free GB asked for (default 50).
# Changelog: script-notes/android/onl.coconut.wallet/changelog.md
# Exit: 0 reproducible; 1 not reproducible or no verdict; 2 invalid input or no library. A failed build is no
#   verdict: without upstream lock files, the cause can be a package version this script chose.

SCRIPT_NAME="coconut-v0.2.0_build.sh"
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

APP_ID="onl.coconut.wallet"
APP_NAME="Coconut Wallet"
REPO_URL="https://github.com/noncelab/coconut_wallet.git"
# Probe, git and apktool image (build-tools 29.0.3, apktool 2.4.1), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# python:3.13-slim: reads the version lists and compares the APKs.
PY_IMG="docker.io/library/python@sha256:608ead88b4be5e5f73e861b3fc7cc07076c9565a907051140a252e4d7be36534"
APT_SNAPSHOT="20261220T000000Z"
# Used only when the official libraries name none; these are the values in the official 1.3.0.
GO_VERSION="1.26.4" RUST_VERSION="1.97.1" BSRC="/Users/doey/workspace/coconut_wallet-worktrees/wallet-develop"
BUNDLETOOL_VERSION="1.18.3"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
BUILDLOCK_VERSION="0.5.0"
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"
PLATFORM="linux/amd64"
MIN_FREE_GB="${WS_MIN_FREE_GB:-50}"

VERSION="" BINARY="" ARCH="" W="" TAG="" TAG_NOTE="" COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH=""
TSDK="" ABIS="" COUNTED=0 BG_PID="" TOOL_NOTE=""
declare -a OFFICIAL=() LABELS=() NCOUNT=() OFF_HASH=() BUILT_HASH=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML
stop() { WS_NO_VERDICT=1; exit 1; }  # after a nov in a subshell

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: ${SCRIPT_NAME} --binary <dir> [--version <v>] [--arch <abi>] [--commit <sha>] [--type <t>]
  --binary, --apk  a directory with one Google Play split set (base APK + config splits, any names)
  --version        e.g. 1.3.0; read from the APK when omitted
  --arch           arm64-v8a | armeabi-v7a | x86_64; checked against the splits
  --commit         full source commit; default: tag v<version>
  --type           accepted for ABS; unused
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --commit)       ws_require_value "$1" "${2:-}"; COMMIT="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" ]] || inv "--binary is required: the app is only on Google Play, which offers no download."
[[ -d "$BINARY" ]] || inv "--binary must be a directory with the whole Google Play split set: ${BINARY}"
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Unsupported version string: ${VERSION}"
[[ -z "$COMMIT" || "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || inv "--commit needs the full 40-digit commit ID."
[[ "$MIN_FREE_GB" =~ ^[0-9]{1,5}$ ]] || inv "WS_MIN_FREE_GB must be a whole number of GB, not '${MIN_FREE_GB}'."
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
declare -a GIVEN=()
BINARY="$(realpath "$BINARY")"
mapfile -t GIVEN < <(find "$BINARY" -maxdepth 1 -type f ! -name '.*' | sort)
[[ "${#GIVEN[@]}" -gt 1 ]] || inv "${BINARY} holds ${#GIVEN[@]} file(s): give the whole split set."

ws_results_init
ws_engine
CTR=(docker) UF=(--user "$(id -u):$(id -g)")
# Rootless podman: root in the container is the caller outside. keep-id would copy the whole image.
[[ "$WS_ENGINE" != podman ]] || { CTR=(podman --cgroup-manager=cgroupfs); UF=(--user 0:0); }
WS_CHOWN_IMAGE="$WS_IMG"
APP_IMG="localhost/coconut-build:${WS_RUN_ID}"
BUILD_CTR="coconut-${WS_RUN_ID}-build"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
# At exit, unless WS_KEEP=1: removes containers, source, .env copies and decoded APKs.
ws_cleanup_hook() {
  local x="$BG_PID"
  [[ -z "$x" ]] || { kill $(cat "/proc/$x/task/$x/children" 2>/dev/null) "$x"; wait "$x"; } 2>/dev/null || true
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  big_rm || { ws_hand_back; big_rm; } || ws_warn "Could not remove ${W}/src, ${W}/env and the decoded APKs."
}
big_rm() { rm -rf -- "${W}/src" "${W}/env" "${W}/cmp/dec" "${W}/built/r.apks" 2>/dev/null; }
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bash -c 'trap "" TTOU; l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" & BG_PID=$!
  wait "$BG_PID" || rc=$?
  BG_PID=""; return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container, writing as the caller, through logged
  local n="coconut-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "${UF[@]}" "$@"
}
read -r -d '' PROBE_SH <<'EOP' || true
A=/opt/android-sdk/build-tools/29.0.3
b="$($A/aapt dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^native-code: //p' | tr -d "'" | tr ' ' ',')"
t="$(printf '%s\n' "$b" | sed -n "s/^targetSdkVersion:'\([0-9]*\)'.*/\1/p")"
s="$($A/apksigner verify --print-certs "$1" 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
echo "${n}|$(g versionName)|$(g versionCode)|$(g split)|${abi}|${t}|${s}"
EOP

probe() {  # probe APK: one |-separated line, see PROBE_SH. No verdict when the container fails.
  local d out
  d="$(cd "$(dirname "$1")" && pwd -P)"
  out="$(ws_ctr run --rm --platform "$PLATFORM" -v "${d}:/a:ro" --entrypoint sh "$WS_IMG" -c "$PROBE_SH" sh "/a/$(basename "$1")")" \
    && out="$(printf '%s\n' "$out" | tail -n1)" && [[ "$out" == *'|'*'|'*'|'*'|'*'|'*'|'* ]] \
    || nov "Could not run the APK probe container on ${1##*/}."
  printf '%s\n' "$out"
}

ws_section "PREPARATION"
# Every given file by content (D2). The one without a split attribute is the base APK.
declare -A SPLIT_OF=()
base=""
for f in "${GIVEN[@]}"; do
  pl="$(probe "$f")" || stop
  IFS='|' read -r pkg vn vc sp abi ts sg <<< "$pl"
  [[ -n "$pkg" ]] || inv "${f##*/} is not an APK (no manifest)."
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f##*/} is ${pkg}, expected ${APP_ID}."
  SPLIT_OF["$f"]="${sp#config.}|${vc}|${sg}|${abi}"
  if [[ -z "$sp" ]]; then
    [[ -z "$base" ]] || inv "${base##*/} and ${f##*/} are both base APKs: give one split set."
    base="$f" VNAME="$vn" VCODE="$vc" TSDK="$ts" SIGNER="$sg"
  fi
done
[[ -n "$base" ]] || inv "No base APK: give the whole split set."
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
[[ "$ABIS" =~ ^(arm64-v8a|armeabi-v7a|x86_64)$ ]] || inv "The split set must hold one ABI split; it holds: ${ABIS:-none}."
[[ "$dens" != *" "* ]] || inv "The split set holds several density splits (${dens}): give the set of one device."
[[ -z "$ARCH" || "$ARCH" == "$ABIS" ]] || inv "--arch ${ARCH}, but the split set is ${ABIS}."
[[ "$TSDK" =~ ^[0-9]+$ ]] || nov "Could not read targetSdkVersion from ${base##*/}."
[[ -n "$dens" ]] || { dens=xxhdpi; ws_warn "No density split given: bundletool renders for xxhdpi (480)."; }
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
ws_info "Official: Google Play split set (${n} APKs), ${VNAME} (${VCODE}), ${ABIS}, signer ${SIGNER:-unknown}"

ws_workspace coconut "$VNAME"; W="$WS_WORKDIR"
mkdir -p "${W}/official" "${W}/built" "${W}/cmp/dec" "${W}/tools/ctx" "${W}/build-lock" "${W}/env"
for f in "${OFFICIAL[@]}"; do cp "$f" "${W}/official/${f##*/}" || nov "Could not copy ${f##*/} into the workspace."; done

ws_section "OFFICIAL LIBRARIES (tool names only)"
cat > "${W}/tools/cmp.py" <<'EOP'
# info: tool names and .env files of the official APKs. pins: published checksums. scan: entry hashes. judge: counts.
import hashlib, json, os, re, sys, xml.etree.ElementTree as ET, zipfile
AN = '{http://schemas.android.com/apk/res/android}'
PLAY = {'com.android.stamp.source': r'https://play\.google\.com/store', 'com.android.stamp.type': r'STAMP_TYPE_[A-Z_]+',
        'com.android.vending.derived.apk.id': r'[0-9]+'}
SIG = re.compile(r'META-INF/(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC))')
MF, ARSC = 'AndroidManifest.xml', 'resources.arsc'
OURS = re.compile(r'lib(app|gojni|trezor_bridge|bark_ffi_dart|payjoin_ffi_wrapper|dartjni)\.so')
MADE = re.compile(r'lib(flutter|realm_dart|barhopper_v3|datastore_shared_counter|jnidispatch|image_processing_util_jni|surface_util_jni|c\+\+_shared)\.so')
TOOLS = [rb'\bgo1\.[0-9]+(?:\.[0-9]+)?(?![0-9.])', rb'rustc version [0-9]+\.[0-9]+\.[0-9]+', rb'clang version [0-9.]+', rb'LLD [0-9.]+', rb'[0-9]+\.[0-9]+\.[0-9]+(?= \(stable\))']
def sha(f):
    h = hashlib.sha256()
    while c := f.read(1 << 20): h.update(c)
    return h.hexdigest()
def fsha(p):
    with open(p, 'rb') as f: return sha(f)
def found(d, rx): return sorted({m.decode('latin1') for m in re.findall(rx, d)})
def natives(p):
    with zipfile.ZipFile(p) as z: return {n: z.read(n) for n in z.namelist() if n.startswith('lib/') and n.endswith('.so')}
def pairip(p):  # where the APK names Google's PairIP
    out = set()
    with zipfile.ZipFile(p) as z:
        for n in z.namelist():
            if 'pairipcore' in n: out.add(n.split('/')[-1])
            elif re.fullmatch(r'classes[0-9]*\.dex', n) and b'com/pairip' in z.read(n): out.add(n)
            elif n == MF and any(x in z.read(n) for x in (b'com.pairip', 'com.pairip'.encode('utf-16le'))): out.add(n)
    return out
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
def res_diff(o, b):  # every decoded file that differs or exists on one side only, with its differing lines
    fo, fb, out = res_files(o), res_files(b), []
    if not fo or not fb: return ['res/ was not decoded']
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
def moved(d):  # apktool moves uses-sdk, the version and a changed package name to apktool.yml
    return re.findall(r'^(?:packageInfo|sdkInfo|versionInfo):\n(?:  .*\n)+', open(d + '/apktool.yml').read(), re.M)
mode, args = sys.argv[1], sys.argv[2:]
if mode == 'info':
    libs, pip = {}, set()
    for p in args:
        pip |= pairip(p)
        for n, d in natives(p).items(): s = n.split('/')[-1]; libs[s] = libs.get(s, b'') + d
        with zipfile.ZipFile(p) as z:
            for n in z.namelist():
                if re.fullmatch(r'assets/flutter_assets/(mainnet|regtest|testnet)\.env', n): open('env/' + n.split('/')[-1], 'wb').write(z.read(n))
    print('dart', *found(libs.get('libflutter.so', b''), TOOLS[4]))
    print('go', *found(libs.get('libgojni.so', b''), rb'\bgo(1\.[0-9]+(?:\.[0-9]+)?)(?![0-9.])'))
    print('rust', *found(libs.get('libtrezor_bridge.so', b''), rb'rustc version ([0-9]+\.[0-9]+\.[0-9]+)'))
    print('folder', *found(b'\0'.join(libs.values()), rb'/(?:Users|home)/[\w./-]{1,120}?(?=/(?:rust/trezor-connect-rs|\.dart_tool)/)'))
    print('date', *found(libs.get('libapp.so', b''), rb'(?<![0-9.])20[0-9]{2}\.[01][0-9]\.[0-3][0-9](?![0-9.])'))
    print('pairip', *sorted(pip)); sys.exit()
if mode == 'pins':  # FLUTTER GO: the Flutter commit and Dart version, and Go's sha256, as published
    f = [r for r in json.load(open('tools/flutter.json'))['releases'] if r['channel'] == 'stable' and r['version'] == args[0]]
    g = [x['sha256'] for r in json.load(open('tools/go.json')) if r['version'] == 'go' + args[1] for x in r['files'] if x['filename'] == f'go{args[1]}.linux-amd64.tar.gz']
    if not f or len(g) != 1: sys.exit('version not in the published lists')
    print(f[0]['hash'], f[0]['dart_sdk_version'].split()[0], g[0], sep='|'); sys.exit()
pairs = [l.rstrip('\n').split('|') for l in open('cmp/pairs.txt')]
if mode == 'scan':
    out, dec = [], open('cmp/decode.txt', 'w')
    for i, (off, bui, _) in enumerate(pairs):
        a, b = entries(off), entries(bui) if bui else {}
        out.append([a, b, fsha(off), fsha(bui) if bui else 'none'])
        if any(k in a and k in b and a[k] != b[k] for k in (MF, ARSC)): dec.write(f'{i}|{off}|{bui}\n')
    json.dump(out, open('cmp/scan.json', 'w')); sys.exit()
cnt, acc, rd = (open(f'cmp/{x}.txt', 'w') for x in ('counted', 'accepted', 'decoded-diff'))
libs, tools, crates, pip = [], [], [], [set(), set()]
for i, ((off, bui, lab), (a, b, ho, hb)) in enumerate(zip(pairs, json.load(open('cmp/scan.json')))):
    nc, do, db = 0, f'cmp/dec/{i}_o', f'cmp/dec/{i}_b'
    pip[0] |= pairip(off); no = natives(off); nb = natives(bui) if bui else {}
    if bui: pip[1] |= pairip(bui)
    for k in sorted(no):
        s = k.split('/')[-1]; w = 'ready-made, not rebuilt' if MADE.fullmatch(s) else 'built in this run' if OURS.fullmatch(s) else 'origin unknown'
        libs.append(f'{k[4:]} {a[k][0]} {w}, {"missing" if k not in b else "identical" if a[k] == b[k] else "differs"}\n')
        for rx, o in ((b'|'.join(TOOLS), tools), (rb'registry/src/[^/\0]+/([a-z0-9_-]+-[0-9][\w.+-]*)/', crates)):
            x, y = set(found(no[k], rx)), set(found(nb.get(k, b''), rx))
            if k in nb and x != y: o.append(f'{s}: official {", ".join(sorted(x - y)) or "-"}; ours {", ".join(sorted(y - x)) or "-"}\n')
    if not bui: cnt.write(f'{lab}: no built counterpart\n'); print(lab, 1, ho, hb, sep='|'); continue
    for k in sorted(set(a) | set(b)):
        if k in a and k in b and a[k] == b[k]: continue
        both, why = k in a and k in b, ''
        if k not in b and SIG.fullmatch(k): why = 'signature file, official only'
        elif k == 'stamp-cert-sha256' and k not in b and a[k][1] == 32: why = 'Google Play SourceStamp, 32 bytes, official only'
        elif both and k == ARSC:
            d = res_diff(do, db); rd.writelines(f'{lab}: {x}\n' for x in d)
            if not d: why = 'binary-only; the decoded res/ trees are identical'
        elif both and k == MF:
            (mo, np), (mb, _), yo, yb = manifest(do, True), manifest(db, False), moved(do), moved(db)
            if np and mo == mb and yo and yo == yb: why = f'{np} Google Play labels only: stamp.source, stamp.type or derived.apk.id'
        if why: acc.write(f'{lab}: {k} ({why})\n'); continue
        cnt.write(f'{lab}: {k} {"differs" if both else "only in official" if k in a else "only in built"}\n'); nc += 1
    print(lab, nc, ho, hb, sep='|')
for f, x in (('native', libs), ('tools', tools), ('crates', crates)): open(f'cmp/{f}.txt', 'w').writelines(x)
open('cmp/pairip.txt', 'w').write(f'official: {", ".join(sorted(pip[0])) or "none"}; our build: {", ".join(sorted(pip[1])) or "none"}\n')
EOP
py() { local m="$1" l="$2"; shift 2; ctr "cmp-$m" "$l" -v "${W}:/w" -w /w --entrypoint python3 "$PY_IMG" tools/cmp.py "$m" "$@"; }
off=(); for f in "${OFFICIAL[@]}"; do off+=("official/${f##*/}"); done
py info "${W}/info.txt" "${off[@]}" || nov "Could not read the official APKs (see ${W}/info.txt)."
val() { sed -n "s/^$1 *//p" "${W}/info.txt" | tr -d '\r'; }
for f in mainnet regtest testnet; do [[ -s "${W}/env/${f}.env" ]] || nov "The official APK holds no ${f}.env, which the build needs."; done
odart="$(val dart)" odate="$(val date)" pip="$(val pairip)"
note() { ws_warn "$1"; TOOL_NOTE+="${TOOL_NOTE:+ }$1"; }
pick() {  # pick VAR VALUE PATTERN NAME: the official value, or the default with a note
  if [[ "$2" =~ $3 ]]; then printf -v "$1" %s "$2"; else note "The official libraries name no single $4 (${2:-none}): built with ${!1}."; fi
}
pick GO_VERSION "$(val go)" '^1(\.[0-9]+){1,2}$' "Go version"
pick RUST_VERSION "$(val rust)" '^1(\.[0-9]+){2}$' "Rust version for the Trezor library"
pick BSRC "$(val folder)" '^/(Users|home)/[A-Za-z0-9_-]+(/[A-Za-z0-9_-][A-Za-z0-9._-]*)+$' "build folder"
DEVHOME="$(cut -d/ -f1-3 <<< "$BSRC")" OUT="${BSRC}/build/app/outputs/bundle/mainnetRelease/app-mainnet-release.aab"
[[ -z "$pip" ]] || ws_warn "The official app holds Google's PairIP code (${pip}). Google Play adds it after the upload: this result cannot be reproducible."

ws_section "SOURCE (cloned in a container)"
TAG="v${VNAME}"; rc=0
ctr clone "${W}/clone.log" -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$WS_IMG" -c '
  git clone --quiet --no-checkout --filter=blob:none "$1" src && cd src || exit 10
  t="$(git rev-parse -q --verify "refs/tags/$2^{commit}")"; c="${3:-$t}"; [ -n "$c" ] || exit 11
  git rev-list --all > ../revs.txt && [ -s ../revs.txt ] || exit 10
  grep -qx "$c" ../revs.txt || exit 12
  git -c advice.detachedHead=false checkout --quiet "$c" && [ "$(git rev-parse HEAD)" = "$c" ] || exit 10
  echo "$c" > ../commit.txt; TZ=UTC git log -1 --date=format-local:%Y-%m-%dT%H:%M:%S --format=%cd > ../cut.txt
  sig() { git cat-file "$1" "$2" | grep -qE "^(gpgsig|-----BEGIN .*SIGNATURE)" && echo "signed (signature not checked)." || echo "not signed."; }
  { if [ -z "$t" ]; then echo "Upstream has no tag $2."
    elif [ "$t" != "$c" ]; then echo "Tag $2 is another commit: $t."
    elif [ "$(git cat-file -t "refs/tags/$2")" != tag ]; then echo "Tag $2 is this commit; it is lightweight, without a signature."
    else echo "Tag $2 is this commit; it is annotated and $(sig tag "refs/tags/$2")"; fi
    echo "The commit is $(sig commit HEAD)"
  } > ../tag.txt' sh "$REPO_URL" "$TAG" "$COMMIT" || rc=$?
case "$rc" in
  0) ;;
  11) nov "${REPO_URL} has no tag ${TAG}. Give --commit." ;;
  12) inv "--commit ${COMMIT} is not in ${REPO_URL}." ;;
  *) nov "Clone or checkout of ${REPO_URL} failed (exit ${rc}; see ${W}/clone.log)." ;;
esac
COMMIT="$(cat "${W}/commit.txt")" CUT="$(cat "${W}/cut.txt")"
cat "${W}/tag.txt"; TAG_NOTE="$(sed -n '1{/this commit/!p}' "${W}/tag.txt")"
[[ "$CUT" =~ ^20[0-9-]{8}T[0-9:]{8}$ ]] || nov "Could not read the commit time (${CUT})."
FLUTTER_VERSION="$(tr -d ' \n' 2>/dev/null < "${W}/src/.fvmrc" | sed -n 's/.*"flutter":"\([0-9.]*\)".*/\1/p')"
[[ -n "$FLUTTER_VERSION" ]] || nov "No Flutter version in .fvmrc: the script needs an update."
sdate="$(grep -rhoE "RELEASE_DATE *= *['\"][0-9.]+" "${W}/src/lib" | grep -oE '[0-9.]+$' | head -n1 || true)"
DATE_NOTE="Release date text in the source: ${sdate:-none}; in the official libapp.so: ${odate:-not found}."
ws_info "$DATE_NOTE"
fetch "https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json" "${W}/tools/flutter.json"
fetch "https://go.dev/dl/?mode=json&include=all" "${W}/tools/go.json"
py pins "${W}/pins.txt" "$FLUTTER_VERSION" "$GO_VERSION" || nov "Flutter ${FLUTTER_VERSION} or Go ${GO_VERSION} is not in the published release lists."
IFS='|' read -r FLUTTER_COMMIT DART_VERSION GO_SHA256 < "${W}/pins.txt"
[[ "$odart" == "$DART_VERSION" ]] || note "The official libflutter.so names Dart ${odart:-(none)}; the tag's Flutter ${FLUTTER_VERSION} has ${DART_VERSION}."
ws_info "Tools: Flutter ${FLUTTER_VERSION} (Dart ${DART_VERSION}), Go ${GO_VERSION}, Rust ${RUST_VERSION}, folder ${BSRC}. Package versions as of ${CUT} UTC."

a='{{.DockerRootDir}}'; [[ "$WS_ENGINE" != podman ]] || a='{{.Store.GraphRoot}}'
a="$(ws_ctr info --format "$a" 2>/dev/null || true)"
g="$(df -Pk -- "${a:-/none}" 2>/dev/null | awk 'NR == 2 {printf "%d", $4 / 1048576}' || true)"
[[ -n "$g" ]] || ws_warn "Free space of the container storage unknown (${a:-no path}): not checked."
[[ "${g:-$MIN_FREE_GB}" -ge "$MIN_FREE_GB" ]] || nov "Not enough disk space in ${a}: ${g} GB free, ${MIN_FREE_GB} GB asked for."

ws_section "TOOLCHAIN IMAGE"
fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
BL_SH="${W}/tools/ws-buildlock.sh"
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then :
else rm -f "$BL_SH"; ws_warn "No ws-buildlock.sh with the expected sha256: this run writes no build-lock.json."; fi
# Java takes its home folder from /etc/passwd, not from HOME. The NDK is the one this Flutter names.
cat > "${W}/tools/Containerfile" <<'EOD'
FROM docker.io/library/ubuntu@sha256:008173c23f95b170204355c12626cb5a965d779a7e1283b09e9cffbb1bf33ca3
ARG SNAPSHOT FLUTTER FCOMMIT DART GO GOSHA RUST DEVHOME
ENV DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 HOME=$DEVHOME FLUTTER_SUPPRESS_ANALYTICS=true
ENV ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk ANDROID_NDK_HOME=/opt/ndk JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
ENV PATH=$PATH:/opt/flutter/bin:$DEVHOME/.cargo/bin:$DEVHOME/go/bin:/opt/cargo-tools/bin:/usr/local/go/bin:/opt/android-sdk/cmdline-tools/latest/bin
# No CA certificates at first; apt checks Ubuntu's signature either way.
RUN mkdir -p "$HOME" && sed -i "s#^\(root:.*\):/root:#\1:$HOME:#" /etc/passwd && [ "$(getent passwd root | cut -d: -f6)" = "$HOME" ] \
 && printf 'Types: deb\nURIs: https://snapshot.ubuntu.com/ubuntu/%s\nSuites: noble noble-updates noble-security\nComponents: main universe\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$SNAPSHOT" > /etc/apt/sources.list.d/ubuntu.sources \
 && printf 'Acquire::Check-Valid-Until "false";\nAcquire::Retries "3";\nAPT::Update::Error-Mode "any";\n' > /etc/apt/apt.conf.d/99ws \
 && n="-o Acquire::https::Verify-Peer=false" && apt-get $n update && apt-get $n install -y --no-install-recommends ca-certificates \
 && apt-get update && apt-get install -y --no-install-recommends \
      curl file git python3 unzip zip xz-utils build-essential cmake ninja-build pkg-config clang libclang-dev \
      libdbus-1-dev libssl-dev protobuf-compiler openjdk-17-jdk-headless \
 && rm -rf /var/lib/apt/lists/*
# For rootless podman: no foreign file owners.
RUN printf '#!/bin/sh\nexec /usr/bin/tar --no-same-owner "$@"\n' > /usr/local/bin/tar && chmod 0755 /usr/local/bin/tar
RUN git config --global --add safe.directory '*' \
 && git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$FLUTTER" https://github.com/flutter/flutter.git /opt/flutter \
 && test "$(git -C /opt/flutter rev-parse HEAD)" = "$FCOMMIT" && flutter precache --android \
 && flutter --version > /tmp/v && cat /tmp/v && grep -qF "Dart $DART " /tmp/v
RUN curl -fsSL --retry 3 -o /tmp/ct.zip https://dl.google.com/android/repository/commandlinetools-linux-14742923_latest.zip \
 && echo "04453066b540409d975c676d781da1477479dde3761310f1a7eb92a1dfb15af7  /tmp/ct.zip" | sha256sum -c - \
 && mkdir -p "$ANDROID_HOME/cmdline-tools" && unzip -q /tmp/ct.zip -d /tmp/ct && mv /tmp/ct/cmdline-tools "$ANDROID_HOME/cmdline-tools/latest" \
 && rm -rf /tmp/ct /tmp/ct.zip && yes | sdkmanager --licenses > /dev/null \
 && ndk="$(grep -rhoE 'ndkVersion(: String)? = "[0-9.]+"' /opt/flutter/packages/flutter_tools/gradle/src/main | cut -d'"' -f2)" && echo "NDK: $ndk" \
 && sdkmanager platform-tools "build-tools;34.0.0" "build-tools;36.0.0" "platforms;android-31" "platforms;android-34" \
      "platforms;android-35" "platforms;android-36" "ndk;$ndk" "cmake;3.22.1" > /tmp/sdk.log || { tail -n 20 /tmp/sdk.log; exit 1; }; \
    ln -s "$ANDROID_HOME/ndk/$ndk" /opt/ndk && test -f /opt/ndk/source.properties
RUN curl -fsSL --retry 3 -o /tmp/rustup-init https://static.rust-lang.org/rustup/archive/1.28.2/x86_64-unknown-linux-gnu/rustup-init \
 && echo "20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c  /tmp/rustup-init" | sha256sum -c - \
 && chmod 0755 /tmp/rustup-init && /tmp/rustup-init -y --profile minimal --default-toolchain none --no-modify-path && rm /tmp/rustup-init \
 && rustup set auto-self-update disable \
 && rustup toolchain install "$RUST" --profile minimal --no-self-update -t aarch64-linux-android,armv7-linux-androideabi,x86_64-linux-android \
 && rustup default "$RUST" \
 && CARGO_HOME=/tmp/ch cargo install cargo-ndk --version 4.1.2 --locked --root /opt/cargo-tools && rm -rf /tmp/ch
RUN curl -fsSL --retry 3 -o /tmp/go.tar.gz "https://go.dev/dl/go${GO}.linux-amd64.tar.gz" && echo "$GOSHA  /tmp/go.tar.gz" | sha256sum -c - \
 && tar -C /usr/local -xzf /tmp/go.tar.gz && rm /tmp/go.tar.gz && go env -w GOTOOLCHAIN=local && go version
EOD
bargs=(--platform "$PLATFORM" --force-rm); [[ "$WS_ENGINE" != podman ]] || bargs+=(--layers=false)
for a in SNAPSHOT="$APT_SNAPSHOT" FLUTTER="$FLUTTER_VERSION" FCOMMIT="$FLUTTER_COMMIT" DART="$DART_VERSION" GO="$GO_VERSION" GOSHA="$GO_SHA256" RUST="$RUST_VERSION" DEVHOME="$DEVHOME"; do bargs+=(--build-arg "$a"); done
ws_track_image "$APP_IMG"
logged "${W}/image.log" "${CTR[@]}" build "${bargs[@]}" -f "${W}/tools/Containerfile" -t "$APP_IMG" "${W}/tools/ctx" \
  || nov "The toolchain image could not be built (see ${W}/image.log)."
NDK_VERSION="$(sed -n 's/^NDK: \([0-9.]*\).*/\1/p' "${W}/image.log" | head -n1)"

cat > "${W}/tools/deps.py" <<'EOP'
# Upstream commits no lock files. serve CUT: pub.dev and crates.io package lists without versions published
# after CUT. seed: pubspec.lock from upstream's own package list. check: how many of those versions were kept.
import http.server, json, re, sys, time, urllib.error, urllib.request
LIST = 'lib/oss_licenses.dart'
def get(u):
    for t in range(4):
        try:
            with urllib.request.urlopen(u, timeout=60) as r: return 200, r.read()
        except urllib.error.HTTPError as e:
            if e.code < 500 and e.code != 429: return e.code, b''
        except OSError: pass
        time.sleep(3 * t + 1)
    return 502, b''
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        p, cut = self.path, sys.argv[2]; crates = p.startswith('/cargo/')
        c, d = get('https://index.crates.io' + p[6:] if crates else 'https://pub.dev' + p)
        if c == 200 and crates and p != '/cargo/config.json':  # lines without a date stay in
            d = b'\n'.join(l for l in d.splitlines() if l and json.loads(l).get('pubtime', '')[:19] <= cut)
        elif c == 200 and re.fullmatch('/api/packages/[^/]+', p):
            j = json.loads(d); j.pop('advisoriesUpdated', None)
            j['versions'] = [v for v in j['versions'] if v['published'][:19] <= cut]
            if j['versions']: j['latest'] = j['versions'][-1]
            d = json.dumps(j).encode() if j['versions'] else b''
        if c == 200 and not d: c = 404
        self.send_response(c); self.send_header('Content-Length', str(len(d))); self.end_headers(); self.wfile.write(d)
def listed():
    try: s = open(LIST, encoding='utf-8').read()
    except FileNotFoundError: return {}
    return {m[1]: m[2] for m in re.finditer(r"\n  name: '([^']+)',.*?\n  version: '([^']+)',(.*?)\n\);", s, re.S) if 'isSdk: true' not in m[3]}
m = sys.argv[1]
if m == 'serve': http.server.ThreadingHTTPServer(('127.0.0.1', 8099), H).serve_forever()
elif m == 'seed':
    with open('pubspec.lock', 'w') as f:
        f.write('packages:\n')
        for n, v in listed().items(): f.write(f'  {n}:\n    dependency: transitive\n    description:\n      name: {n}\n      url: "http://127.0.0.1:8099"\n    source: hosted\n    version: "{v}"\n')
else:
    now = dict(re.findall(r'^  (\S+):\n(?:    .*\n)*?    source: hosted\n    version: "([^"]+)"', open('pubspec.lock').read(), re.M)); l = listed()
    diff = [f'{n} {l[n]} -> {now[n]}' for n in sorted(l) if n in now and now[n] != l[n]]
    print(f'{len(now)} packages from pub.dev: {sum(now.get(n) == v for n, v in l.items())} as in upstream\'s {LIST}, {len(set(now) - set(l))} not listed there, {len(diff)} in another version{": " if diff else ""}{", ".join(diff)}.')
EOP
cat > "${W}/tools/build.sh" <<'EOP'
# build.sh FOLDER VERSION CODE CUT BUILDLOCK-ARGS: exit 71 = a step before the compile failed.
set -uo pipefail
s="$1" v="$2" b="$3" cut="$4"; shift 4; o=/tmp/ws-out; mkdir -p "$o/build-lock" "$o/locks"
die() { echo "Stopped: $*"; exit 71; }
retry() { local i; for i in 1 2 3; do "$@" && return 0; sleep $((i * 10)); done; return 1; }
mkdir -p "${s%/*}" && cp -r --no-preserve=ownership --preserve=mode,links,timestamps /src "$s" && cp /env/*.env "$s/" && cd "$s" || die "source copy"
make -n gomobile-android trezor-android > /dev/null || die "Makefile does not parse"
echo "== Package versions as of $cut UTC"
python3 /t/deps.py serve "$cut" & px=$!
retry curl -fsS -o /dev/null http://127.0.0.1:8099/cargo/config.json || die "package list server"
if [ ! -f pubspec.lock ]; then
  python3 /t/deps.py seed || die "upstream's package list"
  PUB_CACHE=/tmp/pc PUB_HOSTED_URL=http://127.0.0.1:8099 retry flutter pub get || die "Dart package versions"
  sed -i 's#http://127\.0\.0\.1:8099#https://pub.dev#' pubspec.lock; rm -rf /tmp/pc .dart_tool
  python3 /t/deps.py check | tee "$o/versions.txt"
fi
retry flutter pub get --enforce-lockfile || die "Dart packages"
# Plugins built from Rust source each name their own Rust version.
while read -r f; do (cd "${f%/*}" && retry rustup toolchain install --no-self-update) || die "Rust for $f"; done \
  < <(find ~/.pub-cache/hosted third_party -name rust-toolchain.toml -not -path '*/example/*' 2>/dev/null)
# Rust versions that the folder's own Rust can compile, as in the official 1.3.0 libraries.
for d in rust/trezor-bridge third_party/*/rust; do
  [ -f "$d/Cargo.toml" ] && [ ! -f "$d/Cargo.lock" ] || continue
  (cd "$d" && CARGO_HOME=/tmp/ch CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback retry cargo --config 'source.crates-io.replace-with="cut"' \
    --config 'source.cut.registry="sparse+http://127.0.0.1:8099/cargo/"' generate-lockfile) || die "Rust package versions for $d"
done
kill $px; rm -rf /tmp/ch
for f in pubspec.lock rust/*/Cargo.lock third_party/*/rust/Cargo.lock; do [ ! -f "$f" ] || cp "$f" "$o/locks/${f//\//_}"; done
echo "== Generated Dart files (fastlane pre_deploy)"
flutter pub run build_runner clean && flutter pub run build_runner build --delete-conflicting-outputs && dart run realm generate \
  && flutter pub run slang && dart format . --line-length=120 > /dev/null || die "generated Dart files"
git diff --name-only HEAD > "$o/changed.txt"
echo "== Go and Rust libraries"
m="$(cd go && retry go mod download && go list -m -f '{{.Version}}' golang.org/x/mobile)" && retry go install "golang.org/x/mobile/cmd/gomobile@$m" "golang.org/x/mobile/cmd/gobind@$m" && gomobile init || die "gomobile"
(cd go && go list -m -f '{{if .Replace}}{{.Path}} is replaced by {{.Replace}}{{end}}' all | grep . | sort -u) > "$o/go-replace.txt"
make gomobile-android && make trezor-android || exit $?
echo "== App"
keytool -genkeypair -keystore android/app/ws.jks -storetype PKCS12 -alias ws -storepass wsverify -keypass wsverify -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=WalletScrutiny" \
  && printf 'keyAlias=ws\nstoreFile=ws.jks\n' > android/key_mainnet.properties || die "throwaway key"
export ANDROID_SIGNING_STORE_PASSWORD=wsverify ANDROID_SIGNING_KEY_PASSWORD=wsverify
flutter clean && retry flutter pub get --enforce-lockfile || die "Dart packages"
flutter build appbundle --flavor mainnet --release --dart-define=USE_FIREBASE=true --build-name="$v" --build-number="$b" || exit $?
{ git ls-files -z | sed -z "s|^|$s/|"; find ~/.pub-cache/git ~/.cargo/git/checkouts ~/.pub-cache/hosted/*/coconut_* -type f -not -path '*/.git/*' -print0 2>/dev/null; } | xargs -0r file -N -F '|' \
  | awk -F'|' '$1 ~ /\.(so|a|aar|jar|dll|dylib|lib)$/ || $2 ~ /ELF|Mach-O|ar archive|PE32/ {print $1}' > "$o/binaries.txt"
[ ! -f /t/ws-buildlock.sh ] || timeout 1800 bash /t/ws-buildlock.sh --gradle-home ~/.gradle --pub-cache ~/.pub-cache --cargo-home ~/.cargo --src "$s" --out "$o/build-lock" "$@" > "$o/build-lock.log" 2>&1 \
  || { echo "ws-buildlock failed, exit $?"; rm -f "$o/build-lock/build-lock.json"; }
exit 0
EOP
RECIPE="android/fastlane/Fastfile, lane release_android_mainnet"
ws_section "BUILD (${RECIPE})"
ws_track_container "$BUILD_CTR"
rc=0
logged "${W}/build.log" "${CTR[@]}" run --name "$BUILD_CTR" --platform "$PLATFORM" --ulimit nofile=65536:65536 -v "${W}/src:/src:ro" -v "${W}/env:/env:ro" -v "${W}/tools:/t:ro" "$APP_IMG" \
  bash /t/build.sh "$BSRC" "$VNAME" "$VCODE" "$CUT" --app-id "$APP_ID" --version "$VNAME" --platform android --commit "$COMMIT" || rc=$?

TOOLS_USED="Flutter ${FLUTTER_VERSION}, NDK ${NDK_VERSION}, Go ${GO_VERSION}, Rust ${RUST_VERSION} for the Trezor library"
ws_ctr cp "${BUILD_CTR}:/tmp/ws-out/." "${W}/" || ws_warn "Could not copy the build record out of the build container."
line() { paste -sd' ' "${W}/$1" 2>/dev/null || true; }
VER_NOTE="Upstream publishes no lock files: package versions are inferred, the newest as of the commit time, Dart ones starting from upstream's own list. $(line versions.txt)"
GO_NOTE="$(line go-replace.txt)"; GO_NOTE="Go module ${GO_NOTE:-replacements: none}."
[[ "$rc" -eq 0 ]] || nov "The build failed (exit ${rc}; 71 = a step before the compile; see ${W}/build.log)."
BUILT="${W}/built/${OUT##*/}"
ws_ctr cp "${BUILD_CTR}:${OUT}" "$BUILT" && [[ -s "$BUILT" ]] || nov "The build exited 0, but ${OUT} could not be copied out."
[[ "${WS_KEEP:-0}" == 1 ]] || ws_ctr rm -f "$BUILD_CTR" > /dev/null || true
ws_ok "Built ${OUT##*/}, sha256 $(ws_sha256 "$BUILT")"

ws_section "BUILD RECORD (ws-buildlock ${BUILDLOCK_VERSION}, verdict unaffected)"
BUILD_LOCK_FILE="" BL="${W}/build-lock/build-lock.json"
bln() { grep -o "\"ecosystem\": *\"$1\"" "$BL" 2>/dev/null | wc -l || true; }
n_gra="$(bln gradle)" n_pub="$(bln pub)" n_car="$(bln cargo)"
if [[ "$n_gra" -gt 0 && "$n_pub" -gt 0 && "$n_car" -gt 0 ]]; then
  BUILD_LOCK_FILE="$BL" LOCK_NOTE="build-lock.json (ws-buildlock ${BUILDLOCK_VERSION}) lists ${n_gra} Gradle files, ${n_pub} Dart packages and ${n_car} Rust packages; Go modules are not in it."
else
  [[ ! -e "$BL" ]] || mv -f -- "$BL" "${BL%.json}.incomplete.json"
  LOCK_NOTE="No usable build-lock.json for this run (${n_gra} Gradle, ${n_pub} Dart, ${n_car} Rust rows)."
fi
ws_info "$LOCK_NOTE"; ws_info "$VER_NOTE"
C11="Repo and packages not searched for committed compiled files."
[[ ! -f "${W}/binaries.txt" ]] || C11="Committed compiled files in the repo, its Git packages and coconut_* packages: $(sed "s#^${BSRC}/##" "${W}/binaries.txt" | paste -sd' ' - | grep . || echo none)."
[[ ! -s "${W}/changed.txt" ]] || C11+=" Upstream's own generators and formatter rewrote $(grep -c . "${W}/changed.txt") committed file(s)."
ws_info "$C11"
a="$(grep -nwm3 SKIP "${W}/build.log" | cut -c1-160 | paste -sd';' - || true)"
[[ -z "$a" ]] || ws_warn "The build log says SKIP: ${a}"

ws_section "RENDER (bundletool ${BUNDLETOOL_VERSION})"
printf '{"supportedAbis":["%s"],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "$ABIS" "${langs:-\"en-US\"}" "${DPI[$dens]}" "$TSDK" > "${W}/built/device-spec.json"
ws_info "Device: $(cat "${W}/built/device-spec.json")"
# Play writes the old language codes (iw, in, ji) into splits0.xml: useOldISOCodes (GitLab #574).
ctr render "${W}/built/render.log" -e HOME=/tmp -v "${W}/built:/b" -v "${W}/tools:/t:ro" -w /b --entrypoint bash "$APP_IMG" -c '
  echo "bundletool named in the bundle: $(unzip -p "$1" BundleConfig.pb | tr -c "[:print:]" "\n" | grep -Eom1 "^[0-9]+\.[0-9]+\.[0-9]+$")"
  java -Djava.locale.useOldISOCodes=true -jar /t/bundletool.jar build-apks --bundle="$1" --output=r.apks --mode=default --device-spec=device-spec.json --overwrite || exit 42
  unzip -q -o r.apks "*.apk" -d r && find r -name "*.apk"' _ "${BUILT##*/}" || nov "bundletool could not render the bundle (see ${W}/built/render.log)."
declare -A BUILT_OF=()
while read -r b; do
  pl="$(probe "$b" < /dev/null)" || stop
  IFS='|' read -r _ vn vc sp _ <<< "$pl"; sp="${sp#config.}"
  [[ -n "$sp" || ( "$vn" == "$VNAME" && "$vc" == "$VCODE" ) ]] || nov "Our build is ${vn} (${vc}), the official one ${VNAME} (${VCODE})."
  [[ -z "${BUILT_OF[${sp:-base}]:-}" ]] || nov "bundletool made two APKs for split '${sp:-base}'."
  BUILT_OF["${sp:-base}"]="${b#"${W}"/}"
done < <(find "${W}/built/r" -type f -name '*.apk' | sort)
: > "${W}/cmp/pairs.txt"  # official|built|label, files relative to ${W}
for f in "${OFFICIAL[@]}"; do
  c="${SPLIT_OF[$f]:-base}"; m="${BUILT_OF[$c]:-}"; unset "BUILT_OF[$c]"
  echo "official/${f##*/}|${m}|${c}" >> "${W}/cmp/pairs.txt"
done
[[ "${#BUILT_OF[@]}" -eq 0 ]] || ws_warn "Built splits not in the given set, not compared: ${!BUILT_OF[*]}"

ws_section "COMPARE"
py scan "${W}/cmp/scan.log" || nov "The APKs could not be read entry by entry (see ${W}/cmp/scan.log)."
if [[ -s "${W}/cmp/decode.txt" ]]; then
  ws_info "Decoding $(grep -c . "${W}/cmp/decode.txt") pair(s) with apktool..."
  ctr decode "${W}/cmp/apktool.log" -e HOME=/tmp -e _JAVA_OPTIONS=-Duser.home=/tmp -v "${W}:/w" -w /w --entrypoint bash "$WS_IMG" -c '
    while IFS="|" read -r i o b; do
      for x in "o|$o" "b|$b"; do
        d="cmp/dec/${i}_${x%%|*}"; apktool d -f -s -o "$d" "${x#*|}" < /dev/null && [ -s "$d/AndroidManifest.xml" ] || exit 1
      done
    done < cmp/decode.txt' > /dev/null || nov "apktool could not decode an APK (see ${W}/cmp/apktool.log)."
fi
py judge "${W}/cmp/judge.log" > /dev/null || nov "Comparison failed (see ${W}/cmp/judge.log)."
while IFS='|' read -r lab nc oh bh; do
  [[ "$nc" =~ ^[0-9]+$ && "$oh" =~ ^[0-9a-f]{64}$ ]] || nov "Unexpected comparison output: ${lab}"
  LABELS+=("$lab") NCOUNT+=("$nc") OFF_HASH+=("$oh") BUILT_HASH+=("$bh"); COUNTED=$((COUNTED + nc))
done < "${W}/cmp/judge.log"
[[ "${#LABELS[@]}" -eq "$n" ]] || nov "Comparison returned ${#LABELS[@]} result(s) for ${n} APKs."
ws_diff_preview "${W}/cmp/counted.txt"
ws_diff_preview "${W}/cmp/decoded-diff.txt"
made="$(grep 'ready-made' "${W}/cmp/native.txt" | awk '{print $1 " " $2 " (" $NF ")"}' | paste -sd';' - || true)"
other="$(grep -v 'ready-made' "${W}/cmp/native.txt" | sed -E 's/^([^ ]+) [0-9a-f]+ /\1: /' | paste -sd';' - || true)"
PIP_NOTE="Google's PairIP code, $(cat "${W}/cmp/pairip.txt")."
ws_info "$PIP_NOTE"
ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
d=""
for i in "${!LABELS[@]}"; do d+="${LABELS[$i]}: ${NCOUNT[$i]} differing entr(ies)"$'\n'; done
[[ "$COUNTED" -eq 0 ]] || d+=$'\n'"First 5 of ${COUNTED} differing entries (all: ${W}/cmp/counted.txt):"$'\n'"$(head -n5 "${W}/cmp/counted.txt" | sed 's/^/  /')"$'\n'
d+=$'\n'"Accepted differences, not in the verdict: $(grep -c . "${W}/cmp/accepted.txt" || true) (${W}/cmp/accepted.txt)"$'\n'
d+=$'\n'"Tag and signatures:"$'\n'"$(cat "${W}/tag.txt")"$'\n\n'"${GO_NOTE}"
echo ""
ws_results_block "$APP_ID" "${SIGNER:-unknown}" "$VNAME" "$VCODE" "$verdict" "$APP_HASH" "$COMMIT" "$d"
echo ""
echo "inputKind: split. appHash is the official base APK (publish this one)."
for i in "${!LABELS[@]}"; do echo "  ${LABELS[$i]}: official ${OFF_HASH[$i]} (${OFFICIAL[$i]##*/})"; echo "  ${LABELS[$i]}: built    ${BUILT_HASH[$i]}"; done
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Workspace: ${W}"
ws_write_yaml "$verdict" "${APP_NAME} ${VNAME} (${VCODE}), Google Play split set (${n} APKs, ${ABIS}), vs commit ${COMMIT} (${TAG}).${TAG_NOTE:+ ${TAG_NOTE}}
Build: ${RECIPE}, after pre_deploy's generators. ${TOOLS_USED}; folder ${BSRC}; throwaway key.${TOOL_NOTE:+ ${TOOL_NOTE}}
${VER_NOTE} ${GO_NOTE}
Not public: the .env files (taken from the official APK) and google-services.json (missing here). ${DATE_NOTE}
Compared: splits rendered with bundletool ${BUNDLETOOL_VERSION} (${dens}, SDK ${TSDK}, languages ${langs:-\"en-US\"}), paired by split attribute. Every ZIP entry's content counts, not ZIP order, compression, times or the APK signing block. Set aside: root META-INF signing files, Play's 32-byte SourceStamp and three manifest labels, and resources.arsc when the decoded res/ trees are identical.
Differing entries: ${COUNTED} over ${n} APK(s)$([[ "$COUNTED" -eq 0 ]] || echo ": $(head -n5 "${W}/cmp/counted.txt" | paste -sd';' -)"). Set aside: $(grep -c . "${W}/cmp/accepted.txt" || true).
${PIP_NOTE} Compilers that differ: $(head -n6 "${W}/cmp/tools.txt" | paste -sd'|' - | grep . || echo none). Rust packages that differ: $(head -n6 "${W}/cmp/crates.txt" | cut -c1-300 | paste -sd'|' - | grep . || echo none).
Dependencies: ${LOCK_NOTE}
Ready-made libraries, not rebuilt (official sha256, our copy): ${made:-none}.
Other native libraries: ${other:-none}. ${C11}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
