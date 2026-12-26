#!/usr/bin/env bash
# shapeshift-v0.2.0_build.sh - reproducible-build check of ShapeShift (Android)
# Version:          v0.2.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-26
# Project:          https://github.com/shapeshift/mobile-app
# App ID:           com.shapeshift.droid_shapeshift
# License: MIT. Changelog: script-notes/android/com.shapeshift.droid_shapeshift/changelog.md
#
# ShapeShift is an Expo (SDK 54, React Native 0.81) WebView shell around https://app.shapeshift.com, built on
# Expo's EAS cloud. Official files:
#   splits     Google Play: a directory with base.apk and split_config.*.apk
#   universal  Solana dApp Store: one APK. With --version only, the script downloads it and checks the sha256
#              published on chain.
# Steps: read the official file(s), pick the commit, build as EAS does, make splits with bundletool, compare file by
# file, write COMPARISON_RESULTS.yaml beside this script.
#
# Source commit: the newest commit on main whose app.json declares the version and that is not newer than the
# commitTime expo-updates wrote into assets/app.manifest. --commit overrides this. Tags are only reported.
#
# A difference is accepted only for a named, checked reason: signature files, what Google Play adds to splits,
# or a resources.arsc that decodes to the same resources. Everything else counts, the random id that
# expo-updates writes into assets/app.manifest included: https://github.com/shapeshift/mobile-app/issues/168
#
# Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict. A network, download, memory or
# tool failure gives no verdict (#1036); ftbfs needs a compiler or resource error in the Gradle log.
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only; not a security audit.
# Use only where authorized and lawful.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.2.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"; SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "$(basename "$SCRIPT_PATH") $SCRIPT_VERSION sha256:${SCRIPT_SHA256}"

# No -e: the library's ERR trap makes every unguarded failure no verdict.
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
      curl -fsSL --max-time 60 -o "$f.$$" "$u" 2>/dev/null && ws_lib_ok "$f.$$" && mv -f "$f.$$" "$f"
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

APP_ID="com.shapeshift.droid_shapeshift"
REPO_URL="https://github.com/shapeshift/mobile-app"
ISSUE_URL="https://github.com/shapeshift/mobile-app/issues/168"
EXPECTED_SIGNER="a94bd24546617ea514165d874107d2ac27530db618c115dd2cfa44fb486581b2"   # the repo's config.yaml
export SOLANA_RPC="${SOLANA_RPC:-https://api.mainnet-beta.solana.com}"
EAS_HOME="/home/expo"; EAS_PATH="/home/expo/workingdir/build"
BUNDLETOOL_VERSION="1.18.3"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BERRY_SHA256="311cd84f5f144680cc21b4bbbdeba97d1a5f32ee8a2eae7037ccbdeff8a3c1ce"   # @yarnpkg/cli-dist 3.2.3 on npm
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"      # ws-buildlock 0.5.0
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"

nov() { ws_no_verdict "$1"; }   # exit 1, no YAML
inv() { ws_invalid "$1"; }      # exit 2, no YAML

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --binary <apk | directory> [options]
       $(basename "$SCRIPT_PATH") --version <v> [options]
 --binary, --apk  The Solana dApp Store APK, or a directory of Google Play splits (base.apk + split_config.*.apk)
 --version        e.g. 3.7.1. With --binary: must agree with the APK. Alone: download the dApp Store APK
 --commit         Build this commit instead of the one the script picks
 --arch           Must agree with the official files. --type: accepted, not used
Environment: WS_DEVICE_SDK (Android API level of the phone the splits came from, default 36), SOLANA_RPC,
MEM_LIMIT (container memory limit; default 12g with docker, none with podman).
USAGE
}

ws_refuse_root
ws_install_traps

version_arg=""; binary_arg=""; commit_arg=""; arch_arg=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)      ws_require_value "$1" "${2:-}"; version_arg="${2#v}"; shift 2 ;;
    --apk|--binary) ws_require_value "$1" "${2:-}"; binary_arg="$2"; shift 2 ;;
    --commit)       ws_require_value "$1" "${2:-}"; commit_arg="${2,,}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; arch_arg="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; ws_info "$1 $2 accepted, not used"; shift 2 ;;
    -h|--help)      trap - EXIT; usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 3.7.1)"
[[ -z "$commit_arg" || "$commit_arg" =~ ^[0-9a-f]{7,40}$ ]] || inv "--commit must be 7 to 40 hex digits"
[[ -n "$binary_arg" || -n "$version_arg" ]] || { usage; inv "--binary or --version is required"; }
SDK="${WS_DEVICE_SDK:-36}"; [[ "$SDK" =~ ^[0-9]+$ ]] || inv "WS_DEVICE_SDK must be a number, not '${SDK}'"
[[ "$WS_CALLER_DIR" != *[:$'\n']* ]] || inv "The current folder's path must not contain a colon or a newline"

MODE=""; declare -a INPUTS=()
if [[ -d "$binary_arg" ]]; then
  MODE=splits; binary_arg="$(readlink -f "$binary_arg")"
  [[ -f "${binary_arg}/base.apk" ]] || inv "The --binary directory has no base.apk: ${binary_arg}"
  shopt -s nullglob; all=("$binary_arg"/*.apk); cfgs=("$binary_arg"/split_config.*.apk); shopt -u nullglob
  [[ ${#cfgs[@]} -gt 0 ]] || inv "No split_config.*.apk next to base.apk"
  [[ ${#all[@]} -eq $((${#cfgs[@]} + 1)) ]] || inv "The directory may hold only base.apk and split_config.*.apk"
  INPUTS=("${binary_arg}/base.apk" "${cfgs[@]}")
elif [[ -f "$binary_arg" ]]; then MODE=universal; INPUTS=("$(readlink -f "$binary_arg")")
elif [[ -n "$binary_arg" ]]; then inv "--binary not found: ${binary_arg}"; fi
want_abi=""
if [[ -n "$arch_arg" ]]; then
  case "$arch_arg" in
    arm64-v8a|arm64_v8a|arm64|aarch64) want_abi=arm64-v8a ;; armeabi-v7a|armeabi_v7a|armv7|arm) want_abi=armeabi-v7a ;;
    x86_64|x86-64|amd64) want_abi=x86_64 ;; x86|i686) want_abi=x86 ;;
    *) inv "--arch '${arch_arg}' is not an Android ABI" ;;
  esac
  [[ "$MODE" != splits || -f "${binary_arg}/split_config.${want_abi//-/_}.apk" ]] \
    || inv "--arch ${want_abi}: the official split set has no split_config.${want_abi//-/_}.apk"
fi

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine

CN="shapeshift-${WS_RUN_ID}"
for c in clone dl meta blget build sig render pair cmp; do ws_track_container "${CN}-${c}"; done
# Rootless podman on some hosts cannot set memory limits, so there it is opt-in.
MEM_ARGS=(); [[ "$WS_ENGINE" == podman ]] || MEM_LIMIT="${MEM_LIMIT-12g}"
[[ -z "${MEM_LIMIT:-}" ]] || MEM_ARGS=(--memory="$MEM_LIMIT")
# shellcheck disable=SC2046
crun() { local n="${CN}-$1"; shift; ws_ctr run --rm --name "$n" $(ws_user_flags) -e "HOME=${EAS_HOME}" "${MEM_ARGS[@]}" "$@"; }
# bg LOG COMMAND...: runs in the background, because bash defers a stop while a foreground command runs.
BG=""; NET=""
bg() { local rc=0 log="$1"; shift
  { "$@" 2>&1 | tee "$log" || exit "${PIPESTATUS[0]}"; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k; for k in $(ps -o pid= --ppid "$1" 2>/dev/null); do kill_tree "$k"; done; kill "$1" 2>/dev/null; return 0; }
ws_cleanup_hook() {
  [[ -z "$BG" ]] || kill_tree "$BG"
  [[ -n "$NET" && "$WS_KEEP" != 1 ]] || return 0
  # A network can go only after its container.
  ws_ctr rm -f "${CN}-build" &>/dev/null || true
  ws_ctr network rm "$NET" &>/dev/null || true
}

ws_workspace shapeshift "${version_arg:-apk}"
WS="$WS_WORKDIR"; META="${WS}/metadata"; BLD="${WS}/built"; CMP="${WS}/comparison"; CTX="${WS}/ctx"; DL="${WS}/official"; BL_DIR="${WS}/build-lock"
IMG="localhost/ws-shapeshift:${WS_RUN_ID}"; ws_track_image "$IMG"
mkdir "$META" "$BLD" "$CMP" "$CTX" "$DL" "$BL_DIR" || nov "Cannot populate workspace ${WS}"
declare -a OFFICIAL=() YAML_HASHES=()
for f in "${INPUTS[@]}"; do
  n="$(basename "$f" | tr -c 'A-Za-z0-9._\n-' '_')"; n="${n%.apk}.apk"
  cp -- "$f" "${DL}/${n}" || nov "Cannot copy ${f}"
  OFFICIAL+=("${DL}/${n}")
done

ws_section "Build container image"
# EAS image for SDK 54 (ubuntu-24.04-jdk-17-ndk-r27b): Node 20.19.4, JDK 17, NDK r27b (27.1.12297006).
cat > "${CTX}/Dockerfile" <<DOCKERFILE_END
FROM docker.io/library/node:20.19.4-bookworm@sha256:572a90df10a58ebb7d3f223d661d964a6c2383a9c2b5763162b4f631c53dc56a
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl ca-certificates binutils \\
  && rm -rf /var/lib/apt/lists/*
RUN cd /tmp && curl -fsSL -o jdk.tar.gz "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.19%2B10/OpenJDK17U-jdk_x64_linux_hotspot_17.0.19_10.tar.gz" \\
  && echo "d8afc263758141a66e0e3aafc321e783f7016696f4eaea067d340a269037d331  jdk.tar.gz" | sha256sum -c - \\
  && mkdir -p /opt/jdk17 && tar -xzf jdk.tar.gz -C /opt/jdk17 --strip-components=1 && rm jdk.tar.gz
# EAS keeps the SDK in ~/Android/Sdk; the NDK path is hashed into the build IDs of the native libs.
ENV JAVA_HOME=/opt/jdk17 ANDROID_HOME=${EAS_HOME}/Android/Sdk ANDROID_SDK_ROOT=${EAS_HOME}/Android/Sdk
ENV PATH=/opt/jdk17/bin:${EAS_HOME}/Android/Sdk/cmdline-tools/latest/bin:${EAS_HOME}/Android/Sdk/platform-tools:\$PATH
RUN mkdir -p \$ANDROID_HOME/cmdline-tools && cd \$ANDROID_HOME/cmdline-tools \\
  && curl -fsSL -o ct.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip \\
  && echo "2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258  ct.zip" | sha256sum -c - \\
  && unzip -q ct.zip && rm ct.zip && mv cmdline-tools latest
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platforms;android-36" "build-tools;36.0.0" \\
    "build-tools;35.0.0" "platform-tools" "ndk;27.1.12297006" "cmake;3.22.1" >/dev/null && chmod -R a+rwX \$ANDROID_HOME
RUN cd /opt && curl -fsSL -o apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar \\
  && echo "${APKTOOL_SHA256}  apktool.jar" | sha256sum -c - \\
  && curl -fsSL -o bundletool.jar https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar \\
  && echo "${BUNDLETOOL_SHA256}  bundletool.jar" | sha256sum -c - && chmod 0644 apktool.jar bundletool.jar
RUN mkdir -p /opt/sol && cd /opt/sol && npm init -y >/dev/null && npm install --no-audit --no-fund @solana/web3.js@1.98.4 >/dev/null
RUN mkdir -p ${EAS_HOME}/workingdir /tmp/afw && chmod 0777 ${EAS_HOME} ${EAS_HOME}/workingdir ${EAS_HOME}/Android /tmp/afw
WORKDIR ${EAS_HOME}/workingdir
DOCKERFILE_END
bg "${CTX}/image.log" ws_ctr build -t "$IMG" -f "${CTX}/Dockerfile" "$CTX" \
  || nov "The build image could not be built (see ctx/image.log)."

ws_section "Source: ${REPO_URL}"
bg "${BLD}/clone.log" crun clone -e GIT_TERMINAL_PROMPT=0 -v "${BLD}:/out" "$IMG" git clone -q "$REPO_URL" /out/src \
  || nov "git clone of ${REPO_URL} failed."

if [[ -z "$MODE" ]]; then
  ws_section "Official APK from the Solana dApp Store (${version_arg})"
  cat > "${CTX}/dl.js" <<'DL_END'
// Release NFT addresses from config.yaml history -> Metaplex metadata -> install file for the version.
const { PublicKey, Connection } = require('/opt/sol/node_modules/@solana/web3.js');
const fs = require('fs'); const want = process.argv[2], rpc = process.env.SOLANA_RPC;
const MP = new PublicKey('metaqbxxUerdq28cj1RbAWkYQm3ybzjb6a8bt518x1s');
const addrs = [...new Set(fs.readFileSync('/out/addrs.txt', 'utf8').split('\n').filter(Boolean))];
(async () => {
  const c = new Connection(rpc); const seen = []; let failed = 0;
  for (const a of addrs) {
    let mint; try { mint = new PublicKey(a); } catch { continue; }
    const [pda] = PublicKey.findProgramAddressSync([Buffer.from('metadata'), MP.toBuffer(), mint.toBuffer()], MP);
    const info = await c.getAccountInfo(pda); if (!info) continue;
    const uri = (info.data.toString('latin1').match(/https:\/\/arweave\.net\/[\w-]+/) || [])[0]; if (!uri) continue;
    const r = await fetch(uri); if (!r.ok) { failed = r.status; continue; }
    const ext = ((await r.json()).extensions || {}).solana_dapp_store || {};
    const ad = ext.android_details || {}; seen.push(`${a}=${ad.version}`);
    if (ad.android_package !== 'com.shapeshift.droid_shapeshift' || ad.version !== want) continue;
    const f = (ext.files || []).find(x => x.purpose === 'install');
    if (f) { console.log(`${a}|${ad.version_code}|${f.uri}|${f.sha256}|${f.size}`); return; }
  }
  if (failed) throw `metadata fetch failed (HTTP ${failed})`;
  console.error(`no dApp Store release for ${want}; releases seen: ${seen.join(' ') || 'none'}`); process.exit(4);
})().catch(e => { console.error(String(e).replaceAll(rpc, 'RPC')); process.exit(1); });
DL_END
  # The address may hold an API key: only its host is ever printed.
  rpc_host="$(sed -E 's#^[a-z]+://##; s#[/?].*##; s#.*@##' <<< "$SOLANA_RPC")"
  rc=0; rel="$(crun dl -e SOLANA_RPC -v "${BLD}:/out" -v "${CTX}/dl.js:/dl.js:ro" "$IMG" bash -o pipefail -c 'cd /out/src &&
    git log -p --format= -- config.yaml | sed -n "s/^[+ ] *address: *\([1-9A-HJ-NP-Za-km-z]\{32,44\}\)$/\1/p" > /out/addrs.txt && [ -s /out/addrs.txt ] &&
    exec node /dl.js "$1"' _ "$version_arg")" || rc=$?
  [[ $rc -ne 4 ]] || inv "No Solana dApp Store release found for ${version_arg}; supply the official file with --binary"
  [[ $rc -eq 0 && -n "$rel" ]] || nov "The dApp Store lookup failed (Solana RPC ${rpc_host})."
  IFS='|' read -r rel_addr _ rel_uri rel_sha rel_size <<< "$rel"
  [[ "$rel_uri" == https://* && "$rel_sha" =~ ^[0-9a-f]{64}$ ]] || nov "The dApp Store entry ${rel_addr} has no usable address or sha256."
  ws_info "Release NFT ${rel_addr}: ${rel_uri} (${rel_size} B)"
  apk="${DL}/shapeshift-${version_arg}.apk"
  # Any Arweave gateway may serve it: the sha256 decides.
  bg "${CTX}/download.log" crun dl -v "${DL}:/dl" "$IMG" bash -c 'for u in "$2" https://{arweave.net/raw,ar-io.dev}/"${2##*/}"; do curl -fsSL --retry 3 --max-time 1800 -o "/dl/$1" "$u" && exit; done; exit 1' \
    _ "${apk##*/}" "$rel_uri" || nov "The APK download failed."
  [[ "$(ws_sha256 "$apk")" == "$rel_sha" ]] || nov "The downloaded APK does not match the sha256 published on chain (${rel_sha})."
  ws_ok "The APK matches the sha256 published on chain (${rel_sha})"
  MODE=universal; OFFICIAL=("$apk"); YAML_HASHES=("$rel_sha")
fi

ws_section "Official file (${MODE})"
# One line per APK in apks.txt. commitTime: a positive whole number, "malformed:<value>" or empty.
# Exit 2: not a file for this script.
cat > "${CTX}/meta.sh" <<'META_END'
#!/bin/bash
set -uo pipefail
BT="$ANDROID_HOME/build-tools/36.0.0"
bad() { echo "[ERROR] $1" >&2; exit 2; }
fail() { echo "[ERROR] $1" >&2; exit 1; }
ctjs='const m = JSON.parse(process.argv[1] ? require("fs").readFileSync(process.argv[1], "utf8") : "")
const v = m === null ? null : m.commitTime
console.log(v === undefined ? "" : Number.isSafeInteger(v) && v > 0 ? String(v) : "malformed:" + JSON.stringify(v).replace(/[^A-Za-z0-9 ".:+_-]/g, "?").slice(0, 40))'
: > /m/apks.txt; echo "  file|package|version|versionCode|split|ABIs|signer|commitTime|dev-server IPv4"
for A in /official/*.apk; do
  n="${A##*/}"; rc=0
  unzip -Z1 "$A" > /tmp/l 2>/dev/null || rc=$?
  [ "$rc" -le 1 ] || { [ -r "$A" ] || fail "$n cannot be read"; bad "$n is not an APK (not a ZIP file)"; }
  grep -qx AndroidManifest.xml /tmp/l || bad "$n is not an APK (no AndroidManifest.xml)"
  i="$("$BT/aapt2" dump badging "$A" 2>/tmp/e)"; p="$(grep '^package:' <<< "$i")"
  [ -n "$p" ] || fail "aapt2 cannot read the manifest of $n: $(head -c 300 /tmp/e)"
  g() { sed -n "s/.* $1='\([^']*\)'.*/\1/p" <<< "$p"; }
  pkg="$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<< "$p")"
  abis="$(sed -n "s/^native-code: //p" <<< "$i" | tr -d "'" | tr ' ' ',')"
  if ! "$BT/apksigner" verify --print-certs "$A" > /tmp/s 2>&1; then
    grep -q 'DOES NOT VERIFY' /tmp/s && bad "the signature of $n does not verify: $(head -c 300 /tmp/s)"
    fail "apksigner failed on $n: $(head -c 300 /tmp/s)"
  fi
  signer="$(awk '/Signer #1 certificate SHA-256/{print $NF; exit}' /tmp/s)"; [ -n "$signer" ] || fail "apksigner names no signer for $n"
  ct=""
  if grep -qx assets/app.manifest /tmp/l; then
    unzip -p "$A" assets/app.manifest > /tmp/am || fail "cannot unpack assets/app.manifest of $n"
    ct="$(node -e "$ctjs" /tmp/am 2>/tmp/e)" || { grep -q SyntaxError /tmp/e || fail "node failed on assets/app.manifest: $(head -c 300 /tmp/e)"; ct="malformed:not JSON"; }
  fi
  devip="$("$BT/aapt2" dump resources "$A" 2>/dev/null | grep -A1 'string/react_native_dev_server_ip' | sed -n 's/.*"\([0-9.]*\)".*/\1/p' | head -1)"
  echo "$n|$pkg|$(g versionName)|$(g versionCode)|$(g split)|$abis|$signer|$ct|$devip" >> /m/apks.txt
  echo "  $(tail -1 /m/apks.txt)"
done
META_END
rc=0; crun meta --network none -v "${DL}:/official:ro" -v "${META}:/m" -v "${CTX}/meta.sh:/meta.sh:ro" "$IMG" bash /meta.sh || rc=$?
[[ $rc -ne 2 ]] || inv "Not a file for this script (see the error above)"
[[ $rc -eq 0 ]] || nov "Could not read the official file(s) (exit ${rc})."
[[ "$(wc -l < "${META}/apks.txt")" -eq ${#OFFICIAL[@]} ]] || nov "Incomplete metadata for the official files."
main="$(basename "${OFFICIAL[0]}")"
IFS='|' read -r _ _ vname vcode main_split abis signer commit_time dev_ip < <(awk -F'|' -v f="$main" '$1 == f' "${META}/apks.txt")
[[ -z "$(awk -F'|' -v a="$APP_ID" '$2 != a' "${META}/apks.txt")" ]] || inv "Not every official APK is ${APP_ID}"
[[ -z "$main_split" ]] || inv "${main} is the split '${main_split}'; pass the directory with base.apk and its splits"
[[ "$vname" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$vcode" =~ ^[0-9]+$ ]] || nov "Unexpected versionName or versionCode in ${main}: '${vname}' ('${vcode}')."
[[ "$(cut -d'|' -f4,7 "${META}/apks.txt" | sort -u | wc -l)" -eq 1 ]] || inv "The supplied files mix version codes or signers"
[[ -z "$version_arg" || "$version_arg" == "$vname" ]] || inv "--version ${version_arg} disagrees with ${main} (${vname})"
if [[ "$MODE" == universal ]]; then
  for a in arm64-v8a armeabi-v7a x86 x86_64; do
    [[ ",${abis}," == *",${a},"* ]] || inv "${main} is not the universal APK (ABIs: ${abis:-none}); for Google Play pass the split directory"
  done
fi
if [[ "$signer" != "$EXPECTED_SIGNER" ]]; then
  [[ ${#YAML_HASHES[@]} -eq 0 ]] || nov "The downloaded APK has an unknown signer (${signer})."
  ws_warn "Signer ${signer} is not the one the repo's config.yaml records (${EXPECTED_SIGNER})"
fi
app_hash="$(ws_sha256 "${OFFICIAL[0]}")"
# Only a valid commitTime is ever used as a number or copied.
ct_num=""; ct_bad=""
case "$commit_time" in malformed:*) ct_bad="${commit_time#malformed:}" ;; *) ct_num="$commit_time" ;; esac
[[ -z "$ct_bad" ]] || ws_warn "The official commitTime is malformed (${ct_bad}): it is not copied and does not choose the commit."
ws_ok "${APP_ID} ${vname} (${vcode}), ${main} sha256 ${app_hash}"

if [[ "$MODE" == splits ]]; then
  ABIS=(); DEN=""; LOCS=()
  for f in "${OFFICIAL[@]}"; do
    c="$(basename "$f" .apk)"; c="${c#split_config.}"; d=""
    case "$c" in
      base) ;;
      arm64_v8a) ABIS+=(arm64-v8a) ;; armeabi_v7a) ABIS+=(armeabi-v7a) ;; x86_64|x86) ABIS+=("$c") ;;
      ldpi) d=120;; mdpi) d=160;; tvdpi) d=213;; hdpi) d=240;; xhdpi) d=320;; xxhdpi) d=480;; xxxhdpi) d=640;;
      [a-z][a-z]|[a-z][a-z][a-z]) LOCS+=("$c") ;;
      *) nov "The official split '${c}' is of a kind this script does not know." ;;
    esac
    [[ -z "$d" || -z "$DEN" ]] || inv "The splits are for two screen densities; pass the splits of one phone"
    DEN="${d:-$DEN}"
  done
  [[ ${#ABIS[@]} -gt 0 ]] || ABIS=("${want_abi:-arm64-v8a}"); [[ ${#LOCS[@]} -gt 0 ]] || LOCS=(en)
  abij="$(printf '"%s",' "${ABIS[@]}")"; locj="$(printf '"%s",' "${LOCS[@]}")"
  printf '{"supportedAbis":[%s],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "${abij%,}" "${locj%,}" "${DEN:-480}" "$SDK" > "${BLD}/device-spec.json"
  ws_info "Device spec: $(cat "${BLD}/device-spec.json")"
fi

# build.sh exits 3 if Gradle fails, 4 if there is no such commit, 5 if this script does not fit the release,
# 6 if yarn or expo prebuild fails.
cat > "${CTX}/build.sh" <<'BUILD_END'
#!/bin/bash
set -uo pipefail
umask 022
V="$1"; VCODE="$2"; WANT="$3"; CT="$4"; TASK="$5"; PROFILE="$6"; CT_BAD="$7"
git config --global --add safe.directory '*'
cp -a /out/src "$EAS_PATH" && cd "$EAS_PATH" || exit 1
die() { echo "FATAL: $2"; exit "$1"; }
unfit() { die 5 "eas.json profile ${PROFILE} does not fit this script: $1"; }
appv() { git show "$1:app.json" 2>/dev/null | sed -n 's/^  "version": "\([^"]*\)".*/\1/p'; }
if [[ -n "$WANT" ]]; then
  c="$(git rev-parse -q --verify "${WANT}^{commit}")" || die 4 "--commit ${WANT} is not in the repo"
  pick=commit; src="--commit"
else
  c=""; first=""
  while read -r h t; do
    [[ "$(appv "$h")" == "$V" ]] || continue; first="$h"
    if [[ -z "$CT" || "$t" -le $((CT/1000)) ]]; then c="$h"; break; fi
  done < <(git log --first-parent --format='%H %ct' origin/HEAD)
  if [[ -n "$c" && -n "$CT" ]]; then pick=time; src="newest commit on main declaring ${V} at or before commitTime ${CT}"
  elif [[ -n "$c" ]]; then pick=newest; src="newest commit on main declaring ${V}"
  elif [[ -n "$first" ]]; then c="$first"; pick=oldest; src="oldest commit on main declaring ${V}"
  else die 4 "no commit on main declares version ${V} in app.json"; fi
fi
git checkout -q "$c" || exit 1
# Tags are read, never assumed. A signature is reported, not checked: no key is pinned here.
tags=""
while read -r t; do
  [[ -n "$t" ]] || continue
  if [[ "$(git cat-file -t "refs/tags/$t")" != tag ]]; then k="lightweight, not signed"
  elif git cat-file tag "refs/tags/$t" | grep -q '^-----BEGIN .*SIGNATURE-----$'; then k="signed, not checked"
  else k="annotated, not signed"; fi
  tags+="${tags:+; }$t ($k)"
done < <(git tag --points-at HEAD)
{ echo "COMMIT=$(git rev-parse HEAD)"; echo "COMMIT_TIME=$(git log -1 --format=%ct)"; echo "PICK=${pick}"; echo "SOURCE=${src}"
  echo "TAGS=${tags}"; echo "NEWEST_TAG=$(git for-each-ref --sort=-creatordate --count=1 --format='%(refname:short) (%(creatordate:short))' refs/tags)"; } > /out/src.env
git log -1 --format='  built: %H %ci %s'; echo "  source: ${src}"
[[ "$(appv HEAD)" == "$V" ]] || die 4 "app.json there declares $(appv HEAD), not ${V}"
# Any profile setting this image does not reproduce stops the run.
IFS='|' read -r CHANNEL EAS_NODE EAS_OTHER <<<"$(node -e 'const b=JSON.parse(require("fs").readFileSync("eas.json")).build[process.argv[1]]||{},a=b.android||{};
console.log([b.channel||"",b.node||"",["env","extends","image"].filter(k=>b[k]).concat(["image","ndk","env"].filter(k=>a[k]).map(k=>"android."+k)).join(",")].join("|"))' "$PROFILE")"
[[ -n "$CHANNEL" ]] || unfit "it has no channel"
[[ -z "$EAS_NODE" || "v${EAS_NODE}" == "$(node --version)" ]] || unfit "it wants node ${EAS_NODE}, this image has $(node --version)"
[[ -z "$EAS_OTHER" ]] || unfit "it sets ${EAS_OTHER}"
Y=.yarn/releases/yarn-3.2.3.cjs
echo "${BERRY_SHA256}  $Y" | sha256sum -c --quiet - || die 5 "$Y is not the published Yarn 3.2.3"

export CI=1 EAS_BUILD=true EAS_BUILD_PLATFORM=android NODE_ENV=production GRADLE_USER_HOME="${HOME}/.gradle"
# The template's 512m metaspace kills KSP (expo-updates). JVM sizing does not change the output.
mkdir -p "$GRADLE_USER_HOME" && echo "org.gradle.jvmargs=-Xmx4g -XX:MaxMetaspaceSize=2g" > "$GRADLE_USER_HOME/gradle.properties"
# The official bundle holds exactly the EXPO_PUBLIC_* values of .env.template.
cp .env.template .env || die 5 "no .env.template"
run() { local code="$1"; echo "=== $2 === $(date -u)"; shift 2
  "$@" > /out/step.log 2>&1 || { tail -40 /out/step.log; cat /out/step.log >> /out/build.log; cp /out/step.log /out/fail.log; die "$code" "step failed"; }
  cat /out/step.log >> /out/build.log; }
run 6 "yarn install --immutable" node "$Y" install --immutable
# expo-updates writes the wall clock as commitTime. A valid official one is copied, like versionCode.
if [[ -n "$CT$CT_BAD" ]]; then
  F=node_modules/expo-updates/utils/build/createManifestForBuildAsync.js
  grep -q 'commitTime: new Date().getTime(),' "$F" || die 5 "expo-updates no longer writes commitTime the way this script expects"
fi
if [[ -n "$CT" ]]; then
  sed -i "s/commitTime: new Date().getTime(),/commitTime: ${CT},/" "$F"
  grep -q "commitTime: ${CT}," "$F" || die 5 "commitTime pin failed"
fi
run 6 "expo prebuild --platform android" npx expo prebuild --no-install --platform android
# EAS writes the profile's update channel into the manifest.
M=android/app/src/main/AndroidManifest.xml
sed -i "/android:name=\"expo.modules.updates.EXPO_UPDATE_URL\"/a\\    <meta-data android:name=\"expo.modules.updates.UPDATES_CONFIGURATION_REQUEST_HEADERS_KEY\" android:value=\"{\&quot;expo-channel-name\&quot;:\&quot;${CHANNEL}\&quot;}\"/>" "$M"
grep -q 'UPDATES_CONFIGURATION_REQUEST_HEADERS_KEY' "$M" || die 5 "channel injection failed"
sed -i -E "s/^([[:space:]]+)versionCode [0-9]+$/\1versionCode ${VCODE}/" android/app/build.gradle
grep -qE "versionCode ${VCODE}$" android/app/build.gradle || die 5 "versionCode injection failed"
cd android || exit 1
run 3 "gradle ${TASK}" timeout 4h ./gradlew "$TASK" --no-daemon --max-workers=4
case "$TASK" in *bundleRelease) f=bundle/release/app-release.aab ;; *) f=apk/release/app-release.apk ;; esac
cp "app/build/outputs/$f" /out/ || die 1 "Gradle left no $f"
# build-lock.json: read from this container's Gradle cache and node_modules. It never changes the verdict.
BL=/lock/ws-buildlock.sh
if [[ -f $BL ]] && echo "${BUILDLOCK_SHA256}  $BL" | sha256sum -c --quiet -; then
  timeout 1800 bash "$BL" --out /lock --gradle-home "$GRADLE_USER_HOME" --src "$EAS_PATH" --app-id "$APP_ID" \
    --version "$V" --platform android --commit "$(git rev-parse HEAD)" > /lock/build-lock.log 2>&1 || echo "  ws-buildlock failed"
fi
exit 0
BUILD_END
TASK=":app:assembleRelease"; PROFILE="dapp-store"
[[ "$MODE" == universal ]] || { TASK=":app:bundleRelease"; PROFILE="production"; }
ws_section "Build ${vname}: gradle ${TASK}, eas.json profile ${PROFILE}"
crun blget -v "${BL_DIR}:/bl" "$IMG" curl -fsSL --max-time 60 -o /bl/ws-buildlock.sh \
  "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
  || ws_warn "ws-buildlock could not be fetched"
# RN writes the build host's IPv4 into react_native_dev_server_ip, so the container gets the official one.
NET_ARGS=()
if [[ "$dev_ip" =~ ^(10\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])|192\.168)\.[0-9]+\.[0-9]+$ && "${dev_ip##*.}" != 1 ]]; then
  # A parallel run may hold this subnet: wait, and never build on another address.
  for _ in {1..20}; do
    if ws_ctr network create --subnet "${dev_ip%.*}.0/24" "ws-shapeshift-net-${WS_RUN_ID}" >/dev/null 2>"${CTX}/network.log"; then
      NET="ws-shapeshift-net-${WS_RUN_ID}"; NET_ARGS=(--network "$NET" --ip "$dev_ip"); break
    fi
    ws_warn "No ${dev_ip%.*}.0/24 network yet (see ctx/network.log); retrying in 30 s"
    bg /dev/null sleep 30
  done
  [[ -n "$NET" ]] || nov "Could not create a ${dev_ip%.*}.0/24 network for ${dev_ip}."
fi
# Our patterns come first: a network, memory or disk failure is never the source's fault.
failure_kind() {
  local k; k="$(ws_gradle_failure_kind "$1")"
  if [[ "$k" == infra:* ]]; then :
  elif grep -qE 'ETIMEDOUT|ECONNRESET|ENOTFOUND|EAI_AGAIN|getaddrinfo|socket hang up|fetch failed|heap out of memory|ENOMEM|ENOSPC|EMFILE|[Tt]oo many open files|Network is unreachable|daemon disappeared' "$1"; then k="infra: network, memory or disk"
  elif [[ "$k" == unknown ]] && grep -qE '^SyntaxError: |Unable to resolve module|\.(c|cc|cpp|h|hpp):[0-9]+(:[0-9]+)?: (fatal )?error:' "$1"; then k=source; fi
  echo "$k"
}
rc=0
bg "${BLD}/container.log" crun build "${NET_ARGS[@]}" -e "EAS_PATH=${EAS_PATH}" -e "APP_ID=${APP_ID}" -e "BERRY_SHA256=${BERRY_SHA256}" -e "BUILDLOCK_SHA256=${BUILDLOCK_SHA256}" \
  -v "${BLD}:/out" -v "${BL_DIR}:/lock" -v "${CTX}/build.sh:/build.sh:ro" "$IMG" \
  timeout 5h bash /build.sh "$vname" "$vcode" "$commit_arg" "$ct_num" "$TASK" "$PROFILE" "$ct_bad" || rc=$?
envv() { sed -n "s/^$1=//p" "${BLD}/src.env"; }
case $rc in
  0) ;;
  3) kind="$(failure_kind "${BLD}/fail.log")"
     [[ "$kind" == source ]] || nov "Gradle failed (${kind}) without a compiler or resource error (see built/fail.log)."
     ws_write_yaml ftbfs "${APP_ID} ${vname} (${vcode}) at $(envv COMMIT) ($(envv SOURCE)) does not build with gradle ${TASK}: compiler or resource error. Official ${main} SHA-256 ${app_hash}." "${YAML_HASHES[@]}"
     ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" ftbfs "$app_hash" "$(envv COMMIT)" "No build to compare: compiler or resource error (see built/fail.log)."
     exit 1 ;;
  4) [[ -z "$commit_arg" ]] || inv "--commit ${commit_arg} is not a commit of ${vname} (see the FATAL line above)"
     nov "No source commit for ${vname} (see built/container.log)." ;;
  5) nov "This script cannot reproduce this release as written (see built/container.log)." ;;
  *) nov "The build stopped before or after Gradle (exit ${rc}; see built/container.log)." ;;
esac
commit="$(envv COMMIT)"; rev_source="$(envv SOURCE)"; pick="$(envv PICK)"; tags="$(envv TAGS)"; newest_tag="$(envv NEWEST_TAG)"; commit_ts="$(envv COMMIT_TIME)"
[[ "$commit" =~ ^[0-9a-f]{40}$ && "$commit_ts" =~ ^[0-9]+$ ]] || nov "The build reported no commit or commit time."
ws_info "Skipped steps in the build log: $(grep -cE '\bSKIP(PED)?\b' "${BLD}/build.log" || true)"
BUILD_LOCK_FILE="${BL_DIR}/build-lock.json"
n_gradle="$(grep -o '"ecosystem": *"gradle"' "$BUILD_LOCK_FILE" 2>/dev/null | wc -l || true)"
n_npm="$(grep -o '"ecosystem": *"npm"' "$BUILD_LOCK_FILE" 2>/dev/null | wc -l || true)"
ws_info "build-lock.json: ${n_gradle} Gradle and ${n_npm} npm entries"
[[ "$n_gradle" -gt 0 && "$n_npm" -gt 0 ]] || { ws_warn "No complete build-lock.json (see ${BL_DIR}); the verdict is unaffected"; BUILD_LOCK_FILE=""; }
# Reported only: GitHub's view of the commit signature.
sig_js='let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const v=JSON.parse(s).commit.verification;console.log(v.verified+" ("+v.reason+")")})'
bg "${BLD}/commit-signature.txt" crun sig -e GITHUB_TOKEN "$IMG" bash -c 'g() { curl -fsS --max-time 30 "$@" 2>/dev/null; }
  { [[ "${GITHUB_TOKEN:-}" ]] && g -H @- "$1" <<< "Authorization: Bearer $GITHUB_TOKEN" || g "$1"; } | node -e "$2" 2>/dev/null' \
  _ "https://api.github.com/repos/shapeshift/mobile-app/commits/${commit}" "$sig_js" >/dev/null || true
commit_sig="$(grep -xE '(true|false) \([a-z_]+\)' "${BLD}/commit-signature.txt" || true)"

declare -a PAIRS=()   # "official-path|built-path"
if [[ "$MODE" == universal ]]; then PAIRS+=("${OFFICIAL[0]}|${BLD}/app-release.apk")
else
  ws_section "Our splits (bundletool ${BUNDLETOOL_VERSION})"
  bg "${BLD}/bundletool.log" crun render --network none -v "${BLD}:/out" "$IMG" bash -c 'set -e; mkdir /out/rendered
    java -jar /opt/bundletool.jar build-apks --bundle=/out/app-release.aab --output=/out/rendered/built.apks \
      --device-spec=/out/device-spec.json --aapt2=$ANDROID_HOME/build-tools/36.0.0/aapt2 --overwrite
    cd /out/rendered && unzip -q -o built.apks "splits/*.apk" && ls splits/' \
    || nov "bundletool could not make splits from our bundle (see built/bundletool.log)."
  # Paired by the split name in the manifest.
  crun pair --network none -v "${DL}:/official:ro" -v "${BLD}:/out" "$IMG" bash -o pipefail -c '
    cfg() { p=$("$ANDROID_HOME/build-tools/36.0.0/aapt2" dump badging "$1" 2>/dev/null | grep "^package:") || exit 1; s=$(sed -n "s/.* split=.\([^\x27]*\).*/\1/p" <<< "$p"); echo "${s#config.}"; }
    for o in /official/base.apk /official/split_config.*.apk; do co=$(cfg "$o") || exit 1; m=""
      for b in /out/rendered/splits/*.apk; do cb=$(cfg "$b") || exit 1; [[ "$cb" != "$co" ]] || { m="$b"; break; }; done
      echo "$(basename "$o")|${co:-base}|${m:+rendered/splits/$(basename "$m")}"; done' > "${BLD}/pairs.txt" || nov "Pairing the official splits with ours failed."
  while IFS='|' read -r o c b; do
    if [[ -n "$b" ]]; then ws_info "${o} (split '${c}') <-> ${b}"
    else ws_warn "Our bundle gives no split '${c}' (${o}): counted as a difference"; fi
    PAIRS+=("${DL}/${o}|${b:+${BLD}/${b}}")
  done < "${BLD}/pairs.txt"
fi
[[ ${#PAIRS[@]} -eq ${#OFFICIAL[@]} && ${#PAIRS[@]} -gt 0 ]] || nov "Only ${#PAIRS[@]} of ${#OFFICIAL[@]} official APKs paired."

ws_section "Comparison"
# A difference is accepted only with printed evidence: root signature files, Play's SourceStamp and manifest
# meta-data (splits only), or a resources.arsc that apktool decodes to the same files. All else is material.
cat > "${CTX}/compare.sh" <<'CMP_END'
#!/bin/bash
set -uo pipefail
o=/official.apk; b=/built.apk; tag="$1"; mode="$2"; preview="$3"; out=/out
BT="$ANDROID_HOME/build-tools/36.0.0"; AAPT2="$BT/aapt2"; APKTOOL="java -jar /opt/apktool.jar"
rm -rf /tmp/o /tmp/b; mkdir -p /tmp/o /tmp/b
# A failed unzip or diff must never read as "no differences" (exit before the summary -> host aborts).
unzip -q -o "$o" -d /tmp/o; r1=$?; unzip -q -o "$b" -d /tmp/b; r2=$?
(( r1 < 2 && r2 < 2 )) && [[ -n $(find /tmp/o -type f -print -quit) && -n $(find /tmp/b -type f -print -quit) ]] || { echo "FATAL: unzip failed ($tag: $r1/$r2)"; exit 3; }
echo "  official: $(sha256sum "$o" | cut -c1-64)  ($(find /tmp/o -type f | wc -l) entries)"
echo "  built:    $(sha256sum "$b" | cut -c1-64)  ($(find /tmp/b -type f | wc -l) entries)"
expand_dirs() { while IFS= read -r l; do
  if [[ "$l" =~ ^Only\ in\ (/tmp/[ob])(/[^:]*)?:\ (.*)$ ]]; then
    r="${BASH_REMATCH[1]}"; d="${BASH_REMATCH[2]#/}"; p="${d:+$d/}${BASH_REMATCH[3]}"
    if [[ -d "$r/$p" ]]; then (cd "$r" && find "$p" -type f | sort | sed "s|^|Only in $r: |"); else printf 'Only in %s: %s\n' "$r" "$p"; fi
    continue; fi
  printf '%s\n' "$l"; done; }
raw="$(diff -rq /tmp/o /tmp/b)"; rc=$?; (( rc < 2 )) || { echo "FATAL: diff failed ($tag: rc $rc)"; exit 3; }
raw="$(expand_dirs <<<"$raw")" || { echo "FATAL: expand_dirs failed ($tag)"; exit 3; }; printf '%s\n' "$raw" > "$out/diff_${tag}.txt"
n=$(printf '%s\n' "$raw" | grep -vc '^$')
: > "$out/native_${tag}.txt"; nso=0; nsm=0
while IFS= read -r so; do
  rel="${so#/tmp/o/}"; nso=$((nso+1))
  if [[ -f "/tmp/b/$rel" ]] && cmp -s "$so" "/tmp/b/$rel"; then nsm=$((nsm+1)); continue; fi
  for side in o b; do f="/tmp/$side/$rel"; [[ -f "$f" ]] || { echo "$rel [$side] MISSING" >> "$out/native_${tag}.txt"; continue; }
    bp="$(strings "$f" | grep -oE '/(home|Users|root|build|tmp)/[^ ]*' | head -1 | cut -c1-80)"
    echo "$rel [$side] $(stat -c%s "$f") B; ${bp:-no build path}" >> "$out/native_${tag}.txt"; done
done < <(find /tmp/o -name '*.so' -type f | sort)
dx="$(cd /tmp/o && ls classes*.dex 2>/dev/null | while read -r f; do cmp -s "$f" "/tmp/b/$f" || printf '%s ' "$f"; done)"
js=""; [[ -f /tmp/o/assets/index.android.bundle ]] && js="index.android.bundle $(cmp -s /tmp/o/assets/index.android.bundle /tmp/b/assets/index.android.bundle && echo same || echo DIFFERS)"
echo "  native libs ${nsm}/${nso} identical; dex differing: ${dx:-none}; JS: ${js:-none in this APK}"
[[ -s "$out/native_${tag}.txt" ]] && echo "  native evidence: native_${tag}.txt"
c_sign=$(printf '%s\n' "$raw" | grep -cE '^Only in /tmp/o: META-INF/([^/ ]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$')
c_stamp=$(grep -cx 'Only in /tmp/o: stamp-cert-sha256' <<<"$raw"); c_mani=$(grep -c '^Files /tmp/o/AndroidManifest\.xml ' <<<"$raw")
c_arsc=$(grep -c '^Files /tmp/o/resources\.arsc ' <<<"$raw"); c_upd=$(grep -c '^Files /tmp/o/assets/app\.manifest ' <<<"$raw")
a_sign=$c_sign; a_stamp=0; a_mani=0; a_arsc=0; only_id=0
[[ $c_sign -gt 0 ]] && echo "      signing: ${c_sign} official-only root META-INF signature entr(ies)"
if [[ $c_stamp -gt 0 ]]; then
  if [[ "$mode" == splits && ! -e /tmp/b/stamp-cert-sha256 && "$(stat -c%s /tmp/o/stamp-cert-sha256 2>/dev/null)" == "32" ]] && grep -q 'Verified for SourceStamp: true' <<<"$("$BT/apksigner" verify --verbose "$o" 2>/dev/null)"; then
    a_stamp=$c_stamp; echo "      stamp: official-only 32-byte stamp-cert-sha256, apksigner SourceStamp OK (Play injects it)"
  else echo "      stamp: NOT EARNED -> material"; fi
fi
if [[ $c_mani -gt 0 && "$mode" != splits ]]; then
  echo "      manifest: NOT EARNED (no Play injection outside Play splits) -> material"
elif [[ $c_mani -gt 0 ]]; then
  "$AAPT2" dump xmltree --file AndroidManifest.xml "$o" > /tmp/mo.txt 2>/dev/null && "$AAPT2" dump xmltree --file AndroidManifest.xml "$b" > /tmp/mb.txt 2>/dev/null \
    && [[ -s /tmp/mo.txt && -s /tmp/mb.txt ]] || { echo "      manifest: NOT EARNED (aapt2 dump failed) -> material"; : > /tmp/mo.txt; echo x > /tmp/mb.txt; }
  d="$(diff /tmp/mo.txt /tmp/mb.txt)"; printf '%s\n' "$d" > "$out/diff_manifest_${tag}.txt"
  left="$(printf '%s\n' "$d" | grep '^<' | sed 's/^< *//')"
  # Official-only entries, each name followed by its own value. diff may shift the "E:" lines, so those are counted.
  bad="$(printf '%s\n' "$left" | awk '
    /^E: meta-data/ { e++; next }
    !w && /android:name\(0x[0-9a-f]+\)="com\.android\.stamp\.source"/ { w="src"; n++; next }
    !w && /android:name\(0x[0-9a-f]+\)="com\.android\.stamp\.type"/ { w="typ"; n++; next }
    !w && /android:name\(0x[0-9a-f]+\)="com\.android\.vending\.derived\.apk\.id"/ { w="id"; n++; next }
    w=="src" && /android:value\(0x[0-9a-f]+\)="https:\/\/play\.google\.com\/store"/ { w=""; next }
    w=="typ" && /android:value\(0x[0-9a-f]+\)="STAMP_TYPE_DISTRIBUTION_APK"/ { w=""; next }
    w=="id" && /android:value\(0x[0-9a-f]+\)=[0-9]+$/ { w=""; next }
    NF { print }
    END { if (w != "" || e != n) print "unpaired meta-data" }')"
  if printf '%s\n' "$d" | grep -q '^>' || [[ -z "$(printf '%s' "$left" | tr -d '[:space:]')" || -n "$(printf '%s' "$bad" | tr -d '[:space:]')" ]]; then
    echo "      manifest: NOT EARNED -> material (diff_manifest_${tag}.txt)"
  else a_mani=$c_mani; echo "      manifest: only Play distribution meta-data, official-only"; fi
fi
if [[ $c_arsc -gt 0 ]]; then
  if rm -rf /tmp/do /tmp/db && $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/do "$o" >/dev/null 2>&1 \
     && $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/db "$b" >/dev/null 2>&1 && [[ -d /tmp/do/res && -d /tmp/db/res ]]; then
    rd="$(diff -r /tmp/do/res /tmp/db/res)"; rdrc=$?; printf '%s\n' "$rd" > "$out/diff_resources_decoded_${tag}.txt"
    if (( rdrc == 0 )); then a_arsc=$c_arsc; echo "      arsc: apktool-decoded res/ IDENTICAL (binary packing artifact)"
    elif (( rdrc > 1 )); then echo "      arsc: NOT EARNED (decoded diff failed, rc $rdrc) -> material"
    else echo "      arsc: decoded res/ differs -> material (diff_resources_decoded_${tag}.txt)"; fi
  else echo "      arsc: NOT EARNED (apktool decode failed) -> material"; fi
fi
if [[ $c_upd -gt 0 ]]; then
  # expo-updates hard-codes crypto.randomUUID() in createManifestForBuildAsync.js. No rebuild can repeat it, but
  # upstream can derive it from the bundle, so it counts. This only says whether it is the sole change in the file.
  strip='const m=JSON.parse(require("fs").readFileSync(process.argv[1]));if(!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(m.id))process.exit(1);delete m.id;process.stdout.write(JSON.stringify(m))'
  idof='console.log(JSON.parse(require("fs").readFileSync(process.argv[1])).id)'
  so="$(node -e "$strip" /tmp/o/assets/app.manifest 2>/dev/null)"; sb="$(node -e "$strip" /tmp/b/assets/app.manifest 2>/dev/null)"
  if [[ -n "$so" && "$so" == "$sb" ]]; then only_id=1
    echo "      app.manifest: only expo-updates' random id differs -> material (upstream can fix it)"
    echo "        official id $(node -e "$idof" /tmp/o/assets/app.manifest 2>/dev/null), built id $(node -e "$idof" /tmp/b/assets/app.manifest 2>/dev/null)"
  else echo "      app.manifest: differs beyond the id -> material"; fi
fi
printf '%s\n' "$raw" | grep -q 'baseline\.prof' && echo "      baseline.prof: never auto-accepted (embeds dex checksums) -> material"
acc=$((a_sign+a_stamp+a_mani+a_arsc)); un=$((n-acc)); (( un >= 0 )) || { echo "FATAL: accepted ${acc} exceeds raw ${n} ($tag)"; exit 3; }
echo "TOTALS ${n} ${acc} ${un} $(( un == 1 && only_id == 1 ? 1 : 0 ))" > "$out/summary_${tag}.txt"
echo "  raw ${n}, accepted ${acc}, unaccounted ${un}  (full list: diff_${tag}.txt)"
printf '%s\n' "$raw" | grep -v '^$' | head -n "$preview" | cut -c1-200 | sed 's/^/    /'
CMP_END
tot_raw=0; tot_acc=0; tot_un=0; pair_notes=""; files_lines=""; id_only=0; shown=0
for p in "${PAIRS[@]}"; do
  o="${p%%|*}"; b="${p#*|}"; tag="$(basename "$o" .apk)"
  echo; echo "-- $(basename "$o") <-> ${b:+$(basename "$b")} --"
  if [[ -z "$b" ]]; then
    tot_un=$((tot_un+1)); tot_raw=$((tot_raw+1)); pair_notes+="${tag}: no built counterpart (1 unaccounted); "
    files_lines+="$(basename "$o") - ${tag} - none - 0 (DOESN'T MATCH)"$'\n'; continue
  fi
  bg "${CMP}/${tag}.log" crun cmp --network none -v "${o}:/official.apk:ro" -v "${b}:/built.apk:ro" -v "${CMP}:/out" -v "${CTX}/compare.sh:/compare.sh:ro" \
    "$IMG" bash /compare.sh "$tag" "$MODE" "$((5-shown))" || true   # the summary decides
  # compare.sh counts a difference whose tool failed; here that is no verdict.
  if grep -qE 'NOT EARNED \((aapt2 dump|apktool decode|decoded diff) failed' "${CMP}/${tag}.log"; then nov "A tool failed while comparing ${tag} (see comparison/${tag}.log)."; fi
  read -r _ r a u i 2>/dev/null < "${CMP}/summary_${tag}.txt" || nov "The comparison of ${tag} did not finish (see comparison/${tag}.log)."
  [[ "$r $a $u $i" =~ ^[0-9]+\ [0-9]+\ [0-9]+\ [01]$ ]] || nov "The comparison of ${tag} is incomplete."
  id_only=$((id_only+i)); shown=$(( shown+r < 5 ? shown+r : 5 ))
  tot_raw=$((tot_raw+r)); tot_acc=$((tot_acc+a)); tot_un=$((tot_un+u)); pair_notes+="${tag}: raw ${r}, accepted ${a}, unaccounted ${u}; "
  files_lines+="$(basename "$o") - ${tag} - $(ws_sha256 "$b") - $([[ "$u" -eq 0 ]] && echo '1 (MATCHES)' || echo "0 (DOESN'T MATCH)")"$'\n'
done

# A copied commitTime is unverified, and a far-future value would beat every OTA update. It must at least fall
# between the built commit and this run. A malformed one already counts: our app.manifest holds a real number.
copied="versionCode"; [[ -z "$NET" ]] || copied+=" and the dev-server IPv4 (${dev_ip})"
if [[ -n "$ct_num" ]]; then
  copied="commitTime, ${copied}"; ct_s=$((ct_num/1000))
  if (( ct_s >= commit_ts && ct_s <= $(date +%s) )); then ct_note="commitTime ${ct_num} is $(( (ct_s-commit_ts)/60 )) min after the built commit"
  else ct_note="commitTime ${ct_num} is NOT between the built commit (${commit_ts}) and this run, which counts as one difference"; tot_raw=$((tot_raw+1)); tot_un=$((tot_un+1)); fi
elif [[ -n "$ct_bad" ]]; then
  [[ "$tot_un" -gt 0 ]] || nov "The official commitTime is malformed (${ct_bad}), yet no difference was found."
  ct_note="The official commitTime is malformed (${ct_bad}). It was not copied, so assets/app.manifest differs, which counts"
else ct_note="The official APK has no commitTime"; fi
case "$pick" in
  commit) pick_note="The commit was given with --commit; commitTime did not choose it" ;;
  time) pick_note="The choice of the commit rests on that same value" ;;
  oldest) pick_note="Every commit declaring ${vname} is newer than that, so the oldest was built" ;;
  *) pick_note="So only the version number in app.json chose the commit" ;;
esac
ws_info "${ct_note}. ${pick_note}."
tag_note="Tags at the built commit: ${tags:-none}. Newest tag in the repository: ${newest_tag:-none}."
id_note=""
if [[ "$tot_un" -eq 1 && "$id_only" -eq 1 ]]; then
  id_note="The only counted difference is expo-updates' random id in assets/app.manifest; upstream can fix it: ${ISSUE_URL}"$'\n'
elif grep -q '^Files /tmp/o/assets/app\.manifest ' "${CMP}"/diff_*.txt 2>/dev/null; then
  id_note="assets/app.manifest differs. expo-updates writes a new random id into it in every build; upstream can fix that: ${ISSUE_URL}"$'\n'
fi
if [[ "$tot_un" -eq 0 ]]; then verdict="reproducible"; rc=0; head_line="BUILDS MATCH BINARIES"
else verdict="not_reproducible"; rc=1; head_line="BUILDS DO NOT MATCH BINARIES"; fi
totals="Totals: raw ${tot_raw}, accepted ${tot_acc}, unaccounted ${tot_un}"

ws_section "Result"
ws_write_yaml "$verdict" "${APP_ID} ${vname} (versionCode ${vcode}; ${MODE}) built from ${commit} (${rev_source}).
${tag_note}
EAS-like build with gradle ${TASK}. Copied from the official APK, so a match proves nothing about them: ${copied}. Update channel from eas.json profile ${PROFILE}; .env from the public .env.template.
${ct_note}. ${pick_note}; the comparison of the dex files and the JS bundle is what can confirm it.
Official ${main} SHA-256 ${app_hash}, signer ${signer}.
${pair_notes%; }.
${totals}.
${id_note}The APK is a WebView shell: the wallet UI runs from https://app.shapeshift.com and is not covered by this build. The shell stores mnemonics for that page, and an over-the-air update could replace the shell's JS without changing the APK." "${YAML_HASHES[@]}"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
${files_lines}${totals}

Revision, tag (and its signature):
Built: ${commit} (${rev_source})
${tag_note}
Tag signature: $([[ -n "$tags" ]] && echo "see the tags" || echo "not applicable (no tag)")
Commit signature (GitHub's API): ${commit_sig:-unknown}"
echo
echo "Hash legend: appHash = SHA-256 of the official ${main} (publish this one). Hashes in the Diff lines: our unsigned files (evidence only)."
echo "Committed build tool: .yarn/releases/yarn-3.2.3.cjs is the published Yarn 3.2.3 (sha256 ${BERRY_SHA256})."
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Full lists of differences: ${CMP}/diff_*.txt"
echo "Workspace: ${WS}"
exit "$rc"
