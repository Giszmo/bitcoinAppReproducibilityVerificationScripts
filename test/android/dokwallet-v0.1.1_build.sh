#!/usr/bin/env bash
# dokwallet-v0.1.1_build.sh - reproducible-build check of Dok Wallet (Android)
# Version:          v0.1.1
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2027-01-02
# Project:          https://github.com/KM-opensource-crypto-wallet/mobile_app
# App ID:           com.dok.wallet
# License: MIT. Changelog: script-notes/android/com.dok.wallet/changelog.md
#
# Dok Wallet is a React Native 0.86 app (Hermes, four ABIs), built by the developer on a Mac at Codemagic. The
# Android app is only on Google Play, so --binary takes a directory of splits.
# Steps: clone the source at the tag dokwallet-android-v<version>-build<versionCode> (no such tag: no verdict), read the
# private build values from the official app, build the bundle on Linux with the developer's tool versions and folder
# paths, make splits with bundletool, compare them file by file, write COMPARISON_RESULTS.yaml beside this script.
#
# Private values: the build needs 17 values and a google-services.json that the developer keeps private. They are read
# from the official app, without network, so a match proves nothing about them. Only their names are printed: logs are
# masked, and a value found in a log or report means no verdict. They and the build caches are deleted at the end.
# built/ holds them like the official app does: do not upload that folder.
#
# A difference is accepted only for a named, checked reason: signature files, what Google Play adds to splits, or a
# resources.arsc that decodes to the same resources. Everything else counts, also libraries built on a Mac and the
# build machine's network address (react_native_dev_server_ip), which is not copied.
#
# build-lock.json never changes the verdict. A network, memory or tool failure gives no verdict. So does a failed
# Gradle build: the developer builds on a Mac, so that does not show that the source is broken.
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only; not a security audit.
# Use only where authorized and lawful.
# Exit: 0 reproducible; 1 not reproducible or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.1.1"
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

APP_ID="com.dok.wallet"
REPO_URL="https://github.com/KM-opensource-crypto-wallet/mobile_app"
MAC_HOME="/Users/builder"; SRC_PATH="${MAC_HOME}/clone"   # the developer's paths, as seen inside their native libraries
SDK_DIR="/usr/local/share/android-sdk"
NDK_VERSION="29.0.14206865"; BUILD_TOOLS="36.0.0"; GRADLE_VERSION="9.3.1"; YARN_VERSION="1.22.22"
BUNDLETOOL_VERSION="1.18.3"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
# Committed binaries: the wrapper jar Gradle publishes for 9.0.0 and 9.1.0; wallet-core as Trust Wallet publishes it.
WRAPPER_SHA256="76805e32c009c0cf0dd5d206bddc9fb22ea42e84db904b764f3047de095493f3"
WALLETCORE_SHA256="492dbb8f92791448f8ab0ede711b7f185deba102da6a7173d61a2d61e96bac32"
BUILDLOCK_REV="7bbfddeced309af0ceef550c7b7254df2ad19bec"      # ws-buildlock 0.5.3
BUILDLOCK_SHA256="8e5e50a4aea6d1b2db3399528151b92cb5573c9abdbe41fcd079dfb9759cedfd"
VALUE_NAMES="DOK_WALLET_BASE_URL ATTEST_WORKER_BASE_URL REDUX_KEYCHAIN_NAME REDUX_SHARED_PREFERENCE_NAME REDUX_KEY DOKWALLET_WALLET_CONNECT_ID KIMLWALLET_WALLET_CONNECT_ID DOK_WALLET_GOOGLE_WEB_CLIENT_ID KIML_WALLET_GOOGLE_WEB_CLIENT_ID WALLET_BACKUP_SECRET BREEZ_API_KEY DOK_ANDROID_PLAY_INTEGRITY_PROJECT_NUMBER DOK_WALLET_ONESIGNAL_APP_ID KIML_WALLET_ONESIGNAL_APP_ID DOK_WALLET_SENTRY_DSN KIML_WALLET_SENTRY_DSN SECURE_STORE_KEYCHAIN_NAME"
GOOGLE_NAMES="google_app_id google_api_key gcm_defaultSenderId google_storage_bucket project_id default_web_client_id firebase_database_url"

nov() { ws_no_verdict "$1"; }   # exit 1, no YAML
inv() { ws_invalid "$1"; }      # exit 2, no YAML

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --binary <directory> [options]
 --binary, --apk    Directory with the Google Play splits of one phone (base.apk + split_config.*.apk)
 --version          e.g. 3.47; must agree with the APK
 --commit           Commit of mobile_app, instead of the release tag
 --arch             Must agree with the official splits. --type: accepted, not used
Environment: WS_DEVICE_SDK (Android API level of the phone the splits came from, default 36),
MEM_LIMIT (container memory limit; default 24g with docker, none with podman).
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
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 3.47)"
[[ -z "$commit_arg" || "$commit_arg" =~ ^[0-9a-f]{40}$ ]] || inv "--commit must be 40 hex digits"
[[ -n "$binary_arg" ]] || { usage; inv "--binary is required: the app is only on Google Play, which this script cannot download from"; }
SDK="${WS_DEVICE_SDK:-36}"; [[ "$SDK" =~ ^[0-9]+$ ]] || inv "WS_DEVICE_SDK must be a number, not '${SDK}'"
[[ "$WS_CALLER_DIR" != *[:$'\n']* ]] || inv "The current folder's path must not contain a colon or a newline"

[[ -d "$binary_arg" ]] || inv "--binary must be the directory with base.apk and its splits: ${binary_arg}"
binary_arg="$(readlink -f "$binary_arg")"
[[ -f "${binary_arg}/base.apk" ]] || inv "The --binary directory has no base.apk: ${binary_arg}"
shopt -s nullglob; all=("$binary_arg"/*.apk); cfgs=("$binary_arg"/split_config.*.apk); shopt -u nullglob
[[ ${#cfgs[@]} -gt 0 && ${#all[@]} -eq $((${#cfgs[@]} + 1)) ]] || inv "The directory must hold base.apk and split_config.*.apk, and no other APK"
declare -a INPUTS=("${binary_arg}/base.apk" "${cfgs[@]}")
want_abi=""
if [[ -n "$arch_arg" ]]; then
  case "$arch_arg" in arm64*|aarch64) want_abi=arm64-v8a ;; armeabi*|armv7*|arm) want_abi=armeabi-v7a ;; x86_64|x86-64) want_abi=x86_64 ;; x86) want_abi=x86 ;;
    *) inv "--arch '${arch_arg}' is not an Android ABI" ;; esac
  [[ -f "${binary_arg}/split_config.${want_abi//-/_}.apk" ]] \
    || inv "--arch ${want_abi}: the official split set has no split_config.${want_abi//-/_}.apk"
fi

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine

CN="dokwallet-${WS_RUN_ID}"
for c in meta clone values blget build render cmp check; do ws_track_container "${CN}-${c}"; done
MEM_ARGS=(); [[ "$WS_ENGINE" == podman ]] || MEM_LIMIT="${MEM_LIMIT-24g}"
[[ -z "${MEM_LIMIT:-}" ]] || MEM_ARGS=(--memory="$MEM_LIMIT")
# shellcheck disable=SC2046
crun() { local n="${CN}-$1"; shift; ws_ctr run --rm --name "$n" $(ws_user_flags) -e "HOME=${MAC_HOME}" "${MEM_ARGS[@]}" "${CONST[@]}" "$@"; }
CONST=(); for c in APP_ID REPO_URL SRC_PATH NDK_VERSION BUILD_TOOLS GRADLE_VERSION YARN_VERSION WRAPPER_SHA256 WALLETCORE_SHA256 BUILDLOCK_SHA256 VALUE_NAMES GOOGLE_NAMES; do CONST+=(-e "$c=${!c}"); done
# bg LOG COMMAND...: in the background, since bash defers a stop while a foreground command runs.
BG=""; WS=""
bg() { local rc=0 log="$1"; shift
  { "$@" 2>&1 | tee "$log" || exit "${PIPESTATUS[0]}"; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k; for k in $(ps -o pid= --ppid "$1" 2>/dev/null); do kill_tree "$k"; done; kill "$1" 2>/dev/null; return 0; }
drop_private() {
  local c; [[ -n "$WS" && -d "$WS" ]] || return 0
  for c in values build cmp check; do ws_ctr rm -f "${CN}-${c}" &>/dev/null || true; done
  rm -rf -- "${WS}/private" "${WS}/cache" 2>/dev/null || { ws_hand_back; rm -rf -- "${WS}/private" "${WS}/cache"; }
  [[ ! -e "${WS}/private" && ! -e "${WS}/cache" ]] || ws_warn "Delete ${WS}/private and ${WS}/cache by hand"
}
ws_cleanup_hook() { [[ -z "$BG" ]] || kill_tree "$BG"; drop_private; }

ws_workspace dokwallet "${version_arg:-apk}"
WS="$WS_WORKDIR"; META="${WS}/metadata"; BLD="${WS}/built"; CMP="${WS}/comparison"; CTX="${WS}/ctx"; DL="${WS}/official"
BL_DIR="${WS}/build-lock"; PRIV="${WS}/private"; CACHE="${WS}/cache"
IMG="localhost/ws-dokwallet:${WS_RUN_ID}"; ws_track_image "$IMG"
mkdir "$META" "$BLD" "$CMP" "$CTX" "$DL" "$BL_DIR" "$CACHE" "$CACHE/gradle" "$CACHE/yarn" && mkdir -m 0700 "$PRIV" || nov "Cannot populate workspace ${WS}"
declare -a OFFICIAL=()
for f in "${INPUTS[@]}"; do
  n="$(basename "$f" | tr -c 'A-Za-z0-9._\n-' '_')"
  cp -- "$f" "${DL}/${n}" || nov "Cannot copy ${f}"
  OFFICIAL+=("${DL}/${n}")
done

ws_section "Build container image"
cat > "${CTX}/Dockerfile" <<DOCKERFILE_END
FROM docker.io/library/node:24.24.0-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl ca-certificates binutils
RUN cd /tmp && curl -fsSL -o jdk.tar.gz https://cdn.azul.com/zulu/bin/zulu17.70.113-ca-jdk17.0.21.0.3-linux_x64.tar.gz \\
  && echo "81946095839140100ebff36ff52007676e260bbe482675dbc04772595ed94390  jdk.tar.gz" | sha256sum -c - \\
  && mkdir -p /opt/jdk17 && tar -xzf jdk.tar.gz -C /opt/jdk17 --strip-components=1
ENV JAVA_HOME=/opt/jdk17 ANDROID_HOME=${SDK_DIR} ANDROID_SDK_ROOT=${SDK_DIR}
ENV PATH=/opt/jdk17/bin:${SDK_DIR}/cmdline-tools/latest/bin:${SDK_DIR}/platform-tools:\$PATH
RUN mkdir -p \$ANDROID_HOME/cmdline-tools && cd \$ANDROID_HOME/cmdline-tools \\
  && curl -fsSL -o ct.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip \\
  && echo "2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258  ct.zip" | sha256sum -c - \\
  && unzip -q ct.zip && mv cmdline-tools latest
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platforms;android-36" "build-tools;${BUILD_TOOLS}" \\
    "platform-tools" "ndk;${NDK_VERSION}" "cmake;3.22.1" >/dev/null && chmod -R a+rwX \$ANDROID_HOME
RUN cd /opt && curl -fsSL -o apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar \\
  && echo "${APKTOOL_SHA256}  apktool.jar" | sha256sum -c - \\
  && curl -fsSL -o bundletool.jar https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar \\
  && echo "${BUNDLETOOL_SHA256}  bundletool.jar" | sha256sum -c -
RUN cd /tmp && curl -fsSL -o hd.whl https://files.pythonhosted.org/packages/79/46/4db716ac625ba3cf40c666fb83450c310b7c400e682ecc9b26b02eea0a32/hermes_dec-0.1.8-py3-none-any.whl \\
  && echo "6be7858a11edc3bc27d37abad65c80a36b51683283eed6331cd5c7d3fb399a4c  hd.whl" | sha256sum -c - \\
  && python3 -m zipfile -e hd.whl /opt/hermes-dec
RUN mkdir -p ${MAC_HOME} /tmp/afw && chmod 0777 /Users ${MAC_HOME} /tmp/afw
WORKDIR ${MAC_HOME}
DOCKERFILE_END
bg "${CTX}/image.log" ws_ctr build -t "$IMG" -f "${CTX}/Dockerfile" "$CTX" \
  || nov "No build image (see ctx/image.log)."

ws_section "Official splits"
cat > "${CTX}/meta.sh" <<'META_END'
#!/bin/bash
set -uo pipefail
BT="$ANDROID_HOME/build-tools/36.0.0"
bad() { echo "[ERROR] $1" >&2; exit 2; }
fail() { echo "[ERROR] $1" >&2; exit 1; }
: > /m/apks.txt; echo "  file|package|version|versionCode|split|ABIs|signer"
for A in /official/*.apk; do
  n="${A##*/}"; rc=0
  [ -r "$A" ] || fail "$n cannot be read"
  unzip -Z1 "$A" 2>/dev/null > /tmp/l || rc=$?
  { [ "$rc" -le 1 ] && grep -qx AndroidManifest.xml /tmp/l; } || bad "$n is not an APK"
  i="$("$BT/aapt2" dump badging "$A" 2>/tmp/e)"; p="$(grep '^package:' <<< "$i")"
  [ -n "$p" ] || fail "aapt2 cannot read the manifest of $n: $(head -c 300 /tmp/e)"
  g() { sed -n "s/.* $1='\([^']*\)'.*/\1/p" <<< "$p"; }
  pkg="$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<< "$p")"
  abis="$(sed -n "s/^native-code: //p" <<< "$i" | tr -d "'" | tr ' ' ',')"
  if ! "$BT/apksigner" verify --print-certs "$A" > /tmp/s 2>&1; then
    grep -q 'DOES NOT VERIFY' /tmp/s && bad "the signature of $n does not verify"
    fail "apksigner failed on $n: $(head -c 300 /tmp/s)"
  fi
  signer="$(sed -nE 's/^Signer( #[0-9]+| \(minSdkVersion=[^)]*\)) certificate SHA-256 digest: //p' /tmp/s | sort -u | paste -sd, -)"; [ -n "$signer" ] || fail "apksigner names no signer for $n"
  echo "$n|$pkg|$(g versionName)|$(g versionCode)|$(g split)|$abis|$signer" >> /m/apks.txt
  echo "  $(tail -1 /m/apks.txt)"
done
META_END
rc=0; crun meta --network none -v "${DL}:/official:ro" -v "${META}:/m" -v "${CTX}/meta.sh:/meta.sh:ro" "$IMG" bash /meta.sh || rc=$?
[[ $rc -ne 2 ]] || inv "Not a file for this script (see the error above)"
[[ $rc -eq 0 && "$(wc -l < "${META}/apks.txt")" -eq ${#OFFICIAL[@]} ]] || nov "Could not read the official files (exit ${rc})."
main="$(basename "${OFFICIAL[0]}")"
IFS='|' read -r _ _ vname vcode main_split _ signer < <(awk -F'|' -v f="$main" '$1 == f' "${META}/apks.txt")
[[ -z "$(awk -F'|' -v a="$APP_ID" '$2 != a' "${META}/apks.txt")" ]] || inv "Not every official APK is ${APP_ID}"
[[ -z "$main_split" ]] || inv "${main} is the split '${main_split}'"
[[ "$vname" =~ ^[0-9]+(\.[0-9]+){1,2}$ && "$vcode" =~ ^[0-9]+$ ]] || nov "Unexpected versionName or versionCode in ${main}: '${vname}' ('${vcode}')."
[[ "$(cut -d'|' -f4,7 "${META}/apks.txt" | sort -u | wc -l)" -eq 1 ]] || inv "The supplied files mix version codes or signers"
[[ -z "$version_arg" || "$version_arg" == "$vname" ]] || inv "--version ${version_arg} disagrees with ${main} (${vname})"
app_hash="$(ws_sha256 "${OFFICIAL[0]}")"
ws_ok "${APP_ID} ${vname} (${vcode}), ${main} sha256 ${app_hash}"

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

# 3.46 has no tag; the developer named these commits. Releases are tagged from 3.47 on.
commit="$commit_arg"; networks=""; rev_source="--commit"
if [[ -z "$commit" && "$vname/$vcode" == 3.46/10336 ]]; then
  commit=9523d449e9bc652e377d91d2f4cf6d55f69a3ceb; networks=42274c435c27900ba23af7042b95312a958cda34
  rev_source="named by the developer, ${REPO_URL}/issues/164"
fi
ws_section "Source: ${REPO_URL}"
# Exit 4: no such tag or commit. 5: the script does not fit this release.
cat > "${CTX}/clone.sh" <<'CLONE_END'
#!/bin/bash
set -uo pipefail
T="dokwallet-android-v$1-build$2"; C="$3"; N="$4"
die() { echo "FATAL: $2"; exit "$1"; }
git clone -q "$REPO_URL" /out/src && cd /out/src || die 1 "clone failed"
if [[ -z "$C" ]]; then
  C="$(git rev-parse -q --verify "refs/tags/$T^{commit}")" || { t="$(git tag -l "${T%-*}-*")"; die 4 "no tag $T. Tags of this version: ${t:-none}"; }
  ts="not signed"; ! git cat-file tag "$T" 2>/dev/null | grep -q '^-----BEGIN .*SIGNATURE' || ts="signed, not checked"
  printf 'TAG=%s\nTAGSIG=%s\n' "$T" "$ts" > /out/src.env
fi
git cat-file -e "$C^{commit}" 2>/dev/null || git fetch -q origin "$C" || die 4 "commit $C is not in the repository"
git checkout -q "$C" && git submodule update -q --init --recursive || die 1 "checkout of $C failed"
S=dok-wallet-blockchain-networks; pin="$(git -C "$S" rev-parse HEAD)" || die 1 "no submodule $S"
if [[ -n "$N" && "$N" != "$pin" ]]; then
  git -C "$S" cat-file -e "$N^{commit}" 2>/dev/null || git -C "$S" fetch -q origin "$N" || die 4 "commit $N is not in the submodule's repository"
  git -C "$S" checkout -q "$N" && git -C "$S" diff --quiet "$pin" "$N" || die 5 "submodule commit $N does not hold the files the app records"
fi
# Signatures are reported, not checked: no key is pinned here.
tags="$(git for-each-ref --points-at HEAD --format='%(refname:short) (%(objecttype))' refs/tags | paste -sd' ')"
sig="not signed"; ! git cat-file commit HEAD | grep -q '^gpgsig' || sig="signed, not checked"
printf '%s\n' "COMMIT=$(git rev-parse HEAD)" "NETWORKS=$(git -C "$S" rev-parse HEAD)" "PIN=$pin" "TAGS=$tags" "SIG=$sig" >> /out/src.env
cat /out/src.env
unfit() { die 5 "$1"; }
has() { grep -qF "$2" "android/$1" || unfit "android/$1 has no '$2'"; }
has build.gradle "ndkVersion = \"$NDK_VERSION\""
has build.gradle "buildToolsVersion = \"$BUILD_TOOLS\""
has gradle/wrapper/gradle-wrapper.properties "/gradle-$GRADLE_VERSION-bin.zip"
[[ ! -e .env ]] || unfit "the source has a .env file"
sum() { sha256sum "$1" 2>/dev/null | cut -c1-64; }
[[ "$(sum android/gradle/wrapper/gradle-wrapper.jar)" == "$WRAPPER_SHA256" ]] || unfit "gradle-wrapper.jar is not the published file"
for a in $(git ls-files | grep -E '\.(aar|so|a)$'); do
  h="$(sum "$a")"; [[ "$h" == "$WALLETCORE_SHA256" ]] && k="as Trust Wallet publishes it" || k="ORIGIN NOT CHECKED"
  echo "  committed library $a $h: $k"; echo "$(basename "$a"), sha256 $h ($k)" >> /out/committed-libs.txt
done
CLONE_END
rc=0
bg "${BLD}/clone.log" crun clone -e GIT_TERMINAL_PROMPT=0 \
  -v "${BLD}:/out" -v "${CTX}/clone.sh:/clone.sh:ro" "$IMG" bash /clone.sh "$vname" "$vcode" "$commit" "$networks" || rc=$?
case $rc in
  0) ;;
  4) [[ -z "$commit_arg" ]] || inv "No such commit (see the FATAL line above)"
     nov "No source tag for ${vname} (${vcode}): see the FATAL line above. If the developer names a commit, pass --commit." ;;
  5) nov "This script does not fit this release (see the FATAL line above)." ;;
  *) nov "The source could not be fetched (exit ${rc}; see built/clone.log)." ;;
esac
envv() { sed -n "s/^$1=//p" "${BLD}/src.env"; }
[[ -z "$(envv TAG)" ]] || rev_source="tag $(envv TAG)"
commit="$(envv COMMIT)"; networks="$(envv NETWORKS)"; pin="$(envv PIN)"; tags="$(envv TAGS)"; commit_sig="$(envv SIG)"; tag_sig="$(envv TAGSIG)"
[[ "$commit$networks" =~ ^[0-9a-f]{80}$ ]] || nov "The checkout reported no commit."
pin_note="the commit recorded in the app"; [[ "$networks" == "$pin" ]] || pin_note="same files as the commit recorded in the app, ${pin}"

ws_section "Private build values, read from the official app"
cat > "${CTX}/values.py" <<'VALUES_END'
# stdin: hermes-dec disassembly of the official JS bundle. Finds each value by the code around it; prints names only.
import ast, json, os, re, shlex, sys
LIT = r"""('(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")"""
NAMES, GOOGLE = os.environ["VALUE_NAMES"].split(), os.environ["GOOGLE_NAMES"].split()
PUTS = {"LEGACY_ROOT_KEY": "REDUX_KEY", "LEGACY_KEYCHAIN_SERVICE": "REDUX_KEYCHAIN_NAME",
        "LEGACY_SHARED_PREFERENCES": "REDUX_SHARED_PREFERENCE_NAME", "SECURE_STORE_SERVICE": "SECURE_STORE_KEYCHAIN_NAME"}
PAIRS = [(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", "ONESIGNAL_APP_ID"),
         (r".+\.apps\.googleusercontent\.com", "GOOGLE_WEB_CLIENT_ID"), (r"https://[0-9a-f]+@\S*sentry\S*", "SENTRY_DSN")]
found = {}
def put(name, value): found.setdefault(name, set()).add(value)
def load(line):
    m = re.search(r"<LoadConstString\w*>: <Reg8: (\d+),.*?# String: " + LIT + r" \(\w+\)$", line)
    return (m[1], ast.literal_eval(m[2])) if m else (None, None)
def field(obj, key):
    m = re.search(re.escape(repr(key)) + ": " + LIT, obj)
    return ast.literal_eval(m[1]) if m else None
def function(head, body):
    objs = [(i, l.split("# Object: ", 1)[1]) for i, l in enumerate(body) if "# Object: " in l]
    for i, o in objs:
        for k in ("DOK_WALLET_BASE_URL", "ATTEST_WORKER_BASE_URL"):
            if field(o, k): put(k, field(o, k))
        m = re.fullmatch(r"\{'dokwallet': " + LIT + ", 'kimlwallet': " + LIT + r"\}", o)
        if m:
            a, b = map(ast.literal_eval, m.groups())
            for shape, name in PAIRS:
                if re.fullmatch(shape, a) and re.fullmatch(shape, b): put("DOK_WALLET_" + name, a); put("KIML_WALLET_" + name, b)
        if re.fullmatch(r"\{'id': " + LIT + r", 'metadata': null\}", o):
            nxt = next((p for j, p in objs if j > i), "")
            app = {"Dokwallet": "DOKWALLET", "KIML Wallet": "KIMLWALLET"}.get(field(nxt, "description"))
            if app: put(app + "_WALLET_CONNECT_ID", field(o, "id"))
        if field(o, "accessControl") == "none" and o.count("': ") == 2 and field(o, "service"):
            for l in body:
                v = load(l)[1]
                if v and re.fullmatch(r"\d{9,14}", v): put("DOK_ANDROID_PLAY_INTEGRITY_PROJECT_NUMBER", v)
    for i, l in enumerate(body):
        m = re.search(r"<PutById\w*>: <Reg8: \d+, Reg8: (\d+),.*# String: '(\w+)' \(Identifier\)$", l)
        if not m: continue
        if m[2] in PUTS: name = PUTS[m[2]]
        elif m[2] == "apiKey" and any("'maxDepositClaimFee'" in x for x in body[i + 1:i + 4]): name = "BREEZ_API_KEY"
        else: continue
        # The last write to that register; only a plain string load counts.
        w = next((x for x in reversed(body[:i]) if re.search(r">: <Reg8: %s[,>]" % m[1], x) and not re.search(r"<(Put|Store|Jmp|Define|Ret|Throw)\w*>", x)), "")
        reg, v = load(w)
        if reg == m[1]: put(name, re.sub("^persist:", "", v) if name == "REDUX_KEY" else v)
    if ' "getV2KeyMaterial" ' in head:
        vals = [v for _, v in map(load, body) if v]
        if len(vals) == 2 and "\x00" in vals: put("WALLET_BACKUP_SECRET", next(v for v in vals if v != "\x00"))
head, body = "", []
for line in sys.stdin:
    line = line.rstrip("\n")
    if line.startswith("=> ["): function(head, body); head, body = line, []
    elif line.startswith("==> "): body.append(line)
function(head, body)
res = open(sys.argv[1], errors="replace").read()
for n in GOOGLE:
    for v in re.findall(r"string/%s\n\s+\(\) \"([^\"]+)\"" % n, res): put(n, v)
bad = 0
for n in NAMES + GOOGLE:
    c = len(found.get(n, ()))
    ok = c == 1 and not re.search(r"[\x00-\x1f\x7f]", next(iter(found[n])))
    if not ok: bad += 1; print(f"  NOT FOUND: {n} ({c} candidates)")
if bad: sys.exit(7)
one = {n: next(iter(found[n])) for n in NAMES + GOOGLE}
os.umask(0o077)
with open(sys.argv[2] + "/values.env", "w") as f:
    f.writelines(f"export {n}={shlex.quote(one[n])}\n" for n in NAMES)
with open(sys.argv[2] + "/values.json", "w") as f: json.dump(one, f)
with open(sys.argv[2] + "/google-services.json", "w") as f:
    json.dump({"project_info": {"project_number": one["gcm_defaultSenderId"], "firebase_url": one["firebase_database_url"], "project_id": one["project_id"], "storage_bucket": one["google_storage_bucket"]},
        "client": [{"client_info": {"mobilesdk_app_id": one["google_app_id"], "android_client_info": {"package_name": "com.dok.wallet"}},
        "oauth_client": [{"client_id": one["default_web_client_id"], "client_type": 3}], "api_key": [{"current_key": one["google_api_key"]}],
        "services": {}}], "configuration_version": "1"}, f)
print("  from the JS bundle: " + " ".join(NAMES) + "\n  from the resources: " + " ".join(GOOGLE))
VALUES_END
cat > "${CTX}/mask.py" <<'MASK_END'
# prepare: decide what is masked. filter: mask stdin. check PATH...: exit 9 if a value is in a file.
import json, os, re, subprocess, sys
from urllib.parse import quote
os.umask(0o077); P = "/private/"
if sys.argv[1] == "prepare":
    vals = json.load(open(P + "values.json")); src = b""
    git = ["git", "-c", "safe.directory=*", "-C", "/src"]
    for f in subprocess.run(git + ["ls-files", "-z", "--recurse-submodules"], check=True, capture_output=True).stdout.split(b"\0"):
        p = b"/src/" + f; src += f.lower() + b"\n"
        if f and os.path.isfile(p) and not f.endswith((b".aar", b".png", b".webp")): src += open(p, "rb").read().lower() + b"\n"
    forms, shown = {}, []
    for n, v in vals.items():
        # As is, as in JSON or a URL, and the parts of an address.
        parts = {v, json.dumps(v)[1:-1], quote(v, safe="")} | set(re.split(r"[/@:]+", v))
        parts = {p for p in parts if len(p) >= 8 and p.lower().encode() not in src}
        if v not in parts: shown.append(n)
        for p in parts: forms[p] = n
    json.dump(sorted(forms.items(), key=lambda x: -len(x[0])), open(P + "mask.json", "w"))
    print(f"  masked in every log: {len(vals) - len(shown)} of {len(vals)} values. Short or in the public source: {' '.join(shown)}")
    sys.exit(0)
forms = [(a.encode(), b"[" + n.encode() + b" hidden]") for a, n in json.load(open(P + "mask.json"))]
if sys.argv[1] == "filter":
    for line in sys.stdin.buffer:
        for a, n in forms: line = line.replace(a, n)
        sys.stdout.buffer.write(line); sys.stdout.buffer.flush()
else:
    hits = seen = 0
    for top in sys.argv[2:]:
        for d, _, fs in os.walk(top) if os.path.isdir(top) else [(os.path.dirname(top), [], [os.path.basename(top)])]:
            for f in fs:
                data = open(os.path.join(d, f), "rb").read(); seen += 1
                for a, n in forms:
                    if a in data: hits += 1; print(f"  LEAK: {n.decode()} in {os.path.join(d, f)}")
    print(f"  {seen} files checked, {hits} hits"); sys.exit(9 if hits or not seen else 0)
MASK_END
# No network. The reader's error text is dropped, as it could quote the bundle.
rc=0; bg "${META}/values.log" crun values --network none -v "${DL}:/official:ro" -v "${BLD}/src:/src:ro" -v "${PRIV}:/private" \
  -v "${CTX}/values.py:/values.py:ro" -v "${CTX}/mask.py:/mask.py:ro" "$IMG" bash -c 'umask 077; set -o pipefail; mkdir /tmp/v && cd /tmp/v || exit 1
    unzip -q /official/base.apk assets/index.android.bundle && "$ANDROID_HOME/build-tools/36.0.0/aapt2" dump resources /official/base.apk > res.txt 2>/dev/null || exit 1
    PYTHONPATH=/opt/hermes-dec python3 -m hermes_dec.disassembly.hbc_disassembler assets/index.android.bundle 2>/dev/null \
      | python3 /values.py res.txt /private 2>/dev/null || exit 7
    python3 /mask.py prepare 2>/dev/null' || rc=$?
[[ $rc -ne 7 ]] || nov "Not every private value could be read from the official app (names above, if any)."
[[ $rc -eq 0 && -s "${PRIV}/values.env" && -s "${PRIV}/google-services.json" && -s "${PRIV}/mask.json" ]] || nov "The value reader failed (exit ${rc})."

cat > "${CTX}/libs.py" <<'LIBS_END'
# Where each native library of our bundle comes from: abi/name|ready-made or built here|source|sha256 of that file
import hashlib, os, re, sys, zipfile
aab, src, gradle = sys.argv[1:4]; g = gradle + "/caches/modules-2/files-2.1"
SO = re.compile(r"(?:^|[/.])((?:arm64-v8a|armeabi-v7a|x86_64|x86)/[^/]+\.so)$")
sha = lambda p: hashlib.sha256(open(p, "rb").read()).hexdigest()
origin, static = {}, set()
for top in (g, src + "/node_modules", src + "/android/app/libs"):
    for d, ds, fs in os.walk(top):
        # Gradle's own output is not ready-made.
        ds[:] = [x for x in ds if x not in (".cxx", "ios") and not (x == "build" and os.path.basename(d) in ("android", "app"))]
        for f in fs:
            p = os.path.join(d, f); names = [p] if f.endswith((".so", ".a")) else []
            label = ":".join(os.path.relpath(d, g).split("/")[:3]) if top == g else os.path.relpath(p, src)
            if f.endswith((".aar", ".jar")) and zipfile.is_zipfile(p): names = zipfile.ZipFile(p).namelist()
            for n in names:
                m = SO.search(n)
                if m: origin.setdefault(m[1], (label, p))
                elif n.endswith(".a") and "apple" not in p.lower(): static.add((label, p))
n = [0, 0]; z = zipfile.ZipFile(aab)
for e in sorted(z.namelist()):
    if not e.startswith("base/lib/"): continue
    k = e[9:]
    if k in origin: n[0] += 1; print(f"{k}|ready-made|{origin[k][0]}|{sha(origin[k][1])}")
    elif k.endswith("/libc++_shared.so"): n[0] += 1; print(f"{k}|ready-made|Android NDK|-")
    else: n[1] += 1; print(f"{k}|built here|-|-")
# Google's libraries leave NAME.properties in the app's root folder. The open source ones are left out.
with open("/out/closed-libs.txt", "w") as f:
    for e in sorted(z.namelist()):
        p = dict(re.findall(r"(?m)^(version|client)=(\S+)", z.read(e).decode("utf-8", "replace"))) if re.fullmatch(r"base/root/[^/]+\.properties", e) else {}
        if len(p) == 2 and not re.match("firebase-(annotations|components|encoders)|transport-", p["client"]): f.write(f"{p['client']} {p['version']}\n")
for label, path in sorted(static): print(f"linked in|ready-made|{label}|{sha(path)}")
print(f"  native libraries in our bundle: {n[0]} ready-made, {n[1]} built here", file=sys.stderr)
sys.exit(0 if sum(n) else 1)
LIBS_END
cat > "${CTX}/build.sh" <<'BUILD_END'
#!/bin/bash
set -uo pipefail
umask 022
V="$1"; VCODE="$2"
die() { echo "FATAL: $2"; exit "$1"; }
git config --global --add safe.directory '*'
cp -a /out/src "$SRC_PATH" && cd "$SRC_PATH" || exit 1
run() { local code="$1"; echo "=== $2 === $(date -u)"; shift 2
  "$@" 2>&1 | python3 /mask.py filter > /out/step.log; local st=("${PIPESTATUS[@]}")
  cat /out/step.log >> /out/build.log; [[ "${st[1]}" -eq 0 ]] || die 1 "the masking filter failed"
  [[ "${st[0]}" -eq 0 ]] || { tail -40 /out/step.log; mv /out/step.log /out/fail.log; die "$code" "step failed"; }; }
export CI=true GRADLE_USER_HOME="${HOME}/.gradle" YARN_CACHE_FOLDER=/yarn
[[ "$(yarn --version)" == "$YARN_VERSION" ]] || die 5 "yarn is not ${YARN_VERSION}"
rm -f package-lock.json   # as in codemagic.yaml
run 6 "yarn install --frozen-lockfile" yarn install --frozen-lockfile --non-interactive
echo "sdk.dir=${ANDROID_HOME}" > android/local.properties
echo "org.gradle.jvmargs=-Xmx6g -XX:MaxMetaspaceSize=2g" > "$GRADLE_USER_HOME/gradle.properties"
# With CI set, build.gradle wants both upload keys: a throwaway one.
KS="${HOME}/throwaway.jks"
keytool -genkeypair -keystore "$KS" -storepass throwaway -keypass throwaway -alias throwaway -dname CN=throwaway -keyalg RSA -validity 30 2>/dev/null || die 1 "keytool failed"
for a in DOKWALLET KIMLWALLET; do
  export "CM_${a}_STORE_FILE=$KS" "CM_${a}_STORE_PASSWORD=throwaway" "CM_${a}_KEY_ALIAS=throwaway" "CM_${a}_KEY_PASSWORD=throwaway"
done
mkdir -p android/app/src/dokwallet && cp /private/google-services.json android/app/src/dokwallet/ || die 1 "no google-services.json"
# The values enter the environment only now, after the npm install scripts. A .env file would add more to the app.
set +x; . /private/values.env || die 1 "no values.env"
export NODE_OPTIONS="--max-old-space-size=8192"
cd android || exit 1
run 3 "gradlew bundleDokwalletRelease" timeout 4h ./gradlew bundleDokwalletRelease "-PversionCode=${VCODE}" "-PversionName=${V}" --no-daemon --max-workers=4
for n in $VALUE_NAMES; do unset "$n"; done
AAB=app/build/outputs/bundle/dokwalletRelease/app-dokwallet-release.aab
cp "$AAB" /out/app-release.aab || die 1 "Gradle left no bundle"
python3 /libs.py /out/app-release.aab "$SRC_PATH" "$GRADLE_USER_HOME" > /out/native-libs.txt || die 1 "the library list failed"
BL=/lock/ws-buildlock.sh
if [[ -f $BL ]] && echo "${BUILDLOCK_SHA256}  $BL" | sha256sum -c --quiet -; then
  timeout 1800 bash "$BL" --out /lock --gradle-home "$GRADLE_USER_HOME" --src "$SRC_PATH" --app-id "$APP_ID" \
    --version "$V" --platform android --commit "$(git rev-parse HEAD)" > /lock/build-lock.log 2>&1 || echo "  ws-buildlock failed"
fi
exit 0
BUILD_END
ws_section "Build ${vname}: gradlew bundleDokwalletRelease"
crun blget -v "${BL_DIR}:/bl" "$IMG" curl -fsSL --max-time 60 -o /bl/ws-buildlock.sh \
  "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
  || ws_warn "ws-buildlock could not be fetched"
rc=0
bg "${BLD}/container.log" crun build \
  -v "${BLD}:/out" -v "${BL_DIR}:/lock" -v "${PRIV}:/private:ro" -v "${CACHE}/gradle:${MAC_HOME}/.gradle" -v "${CACHE}/yarn:/yarn" \
  -v "${CTX}/build.sh:/build.sh:ro" -v "${CTX}/mask.py:/mask.py:ro" -v "${CTX}/libs.py:/libs.py:ro" "$IMG" \
  bash -o pipefail -c 'timeout 5h bash /build.sh "$@" 2>&1 | python3 /mask.py filter' _ "$vname" "$vcode" || rc=$?
case $rc in
  0) ;;
  3) nov "Gradle failed ($(ws_gradle_failure_kind "${BLD}/fail.log"); see built/fail.log). On Linux that is no proof against the source." ;;
  5) nov "This script does not fit this release (see built/container.log)." ;;
  *) nov "The build stopped before or after Gradle (exit ${rc}; see built/container.log)." ;;
esac
ws_info "SKIP lines in the build log: $(grep -cE '\bSKIP(PED)?\b' "${BLD}/build.log" || true)"
BUILD_LOCK_FILE="${BL_DIR}/build-lock.json"
for e in gradle npm; do
  n="$(grep -o "\"ecosystem\": *\"$e\"" "$BUILD_LOCK_FILE" 2>/dev/null | wc -l || true)"; ws_info "build-lock.json: ${n} ${e} entries"
  [[ "$n" -gt 0 ]] || { ws_warn "No complete build-lock.json (see ${BL_DIR}); the verdict is unaffected"; BUILD_LOCK_FILE=""; break; }
done

declare -a PAIRS=()   # "official-path|built-path"
ws_section "Our splits (bundletool ${BUNDLETOOL_VERSION})"
bg "${BLD}/bundletool.log" crun render --network none -v "${DL}:/official:ro" -v "${BLD}:/out" "$IMG" bash -c 'set -e; mkdir /out/rendered
  java -jar /opt/bundletool.jar build-apks --bundle=/out/app-release.aab --output=/out/rendered/built.apks \
    --device-spec=/out/device-spec.json --aapt2=$ANDROID_HOME/build-tools/36.0.0/aapt2 --overwrite
  cd /out/rendered && unzip -q -o built.apks "splits/*.apk"
  cfg() { p=$("$ANDROID_HOME/build-tools/36.0.0/aapt2" dump badging "$1" 2>/dev/null | grep "^package:") || exit 1; s=$(sed -n "s/.* split=.\([^\x27]*\).*/\1/p" <<< "$p"); echo "${s#config.}"; }
  for o in /official/base.apk /official/split_config.*.apk; do co=$(cfg "$o"); m=""
    for b in splits/*.apk; do cb=$(cfg "$b"); [[ "$cb" != "$co" ]] || { m="$b"; break; }; done
    echo "$(basename "$o")|${co:-base}|${m:+rendered/$m}"; done > /out/pairs.txt' \
  || nov "No splits from our bundle (see built/bundletool.log)."
while IFS='|' read -r o c b; do
  if [[ -n "$b" ]]; then ws_info "${o} (split '${c}') <-> ${b}"
  else ws_warn "Our bundle gives no split '${c}': a difference"; fi
  PAIRS+=("${DL}/${o}|${b:+${BLD}/${b}}")
done < "${BLD}/pairs.txt"
[[ ${#PAIRS[@]} -eq ${#OFFICIAL[@]} && ${#PAIRS[@]} -gt 0 ]] || nov "Only ${#PAIRS[@]} of ${#OFFICIAL[@]} official APKs paired."

ws_section "Comparison"
# Accepted only with printed evidence; the header names the reasons. All else is material.
cat > "${CTX}/compare.sh" <<'CMP_END'
#!/bin/bash
set -uo pipefail
o=/official.apk; b=/built.apk; tag="$1"; preview="$2"; out=/out
BT="$ANDROID_HOME/build-tools/36.0.0"; AAPT2="$BT/aapt2"; APKTOOL="java -jar /opt/apktool.jar"
rm -rf /tmp/o /tmp/b; mkdir -p /tmp/o /tmp/b
# A failed unzip must never read as "no differences": without a summary there is no verdict.
unzip -q -o "$o" -d /tmp/o; r1=$?; unzip -q -o "$b" -d /tmp/b; r2=$?
(( r1 < 2 && r2 < 2 )) && [[ -n $(find /tmp/o -type f -print -quit) && -n $(find /tmp/b -type f -print -quit) ]] || { echo "FATAL: unzip failed ($tag: $r1/$r2)"; exit 3; }
[[ -z $(find /tmp/o /tmp/b ! -type f ! -type d -print -quit) ]] || { echo "FATAL: odd entry ($tag)"; exit 3; }
echo "  official: $(sha256sum "$o" | cut -c1-64)  ($(find /tmp/o -type f | wc -l) entries)"
echo "  built:    $(sha256sum "$b" | cut -c1-64)  ($(find /tmp/b -type f | wc -l) entries)"
fl() { (cd "$1" && find . -type f | sed 's|^\./||' | LC_ALL=C sort); }; fl /tmp/o > /tmp/lo; fl /tmp/b > /tmp/lb
raw="$(LC_ALL=C comm -23 /tmp/lo /tmp/lb | sed 's|^|Only in /tmp/o: |'; LC_ALL=C comm -13 /tmp/lo /tmp/lb | sed 's|^|Only in /tmp/b: |'
  LC_ALL=C comm -12 /tmp/lo /tmp/lb | while IFS= read -r f; do cmp -s "/tmp/o/$f" "/tmp/b/$f" || echo "Files /tmp/o/$f and /tmp/b/$f differ"; done)"
printf '%s\n' "$raw" > "$out/diff_${tag}.txt"
n=$(printf '%s\n' "$raw" | grep -vc '^$')
: > "$out/native_${tag}.txt"; nso=0; nsm=0
while IFS= read -r so; do
  rel="${so#/tmp/o/}"; nso=$((nso+1))
  if [[ -f "/tmp/b/$rel" ]] && cmp -s "$so" "/tmp/b/$rel"; then nsm=$((nsm+1)); continue; fi
  how="$(awk -F'|' -v k="${rel#lib/}" '$1==k {print $2 ($3=="-" ? "" : " " $3)}' /libs.txt)"
  echo "$rel|${how:-not in our bundle}|official $(stat -c%s "$so") B|ours $(stat -c%s "/tmp/b/$rel" 2>/dev/null || echo 0) B" >> "$out/native_${tag}.txt"
done < <(find /tmp/o -name '*.so' -type f | sort)
dx="$(cd /tmp/o && ls classes*.dex 2>/dev/null | while read -r f; do cmp -s "$f" "/tmp/b/$f" || printf '%s ' "$f"; done)"
js="none in this APK"; J=assets/index.android.bundle
[[ ! -f /tmp/o/$J ]] || { js="same"; cmp -s /tmp/o/$J /tmp/b/$J || js="DIFFERS"; }
echo "  native libs ${nsm}/${nso} identical (others: native_${tag}.txt); dex differing: ${dx:-none}; JS bundle: ${js}"
c() { grep -cE "$1" <<<"$raw"; }
a_sign=$(c '^Only in /tmp/o: META-INF/([^/ ]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$'); c_stamp=$(c '^Only in /tmp/o: stamp-cert-sha256$')
c_mani=$(c '^Files /tmp/o/AndroidManifest\.xml '); c_arsc=$(c '^Files /tmp/o/resources\.arsc '); a_stamp=0; a_mani=0; a_arsc=0
[[ $a_sign -gt 0 ]] && echo "      signing: ${a_sign} official-only root META-INF signature entr(ies)"
if [[ $c_stamp -gt 0 ]]; then
  if [[ ! -e /tmp/b/stamp-cert-sha256 && "$(stat -c%s /tmp/o/stamp-cert-sha256 2>/dev/null)" == "32" ]] && grep -q 'Verified for SourceStamp: true' <<<"$("$BT/apksigner" verify --verbose "$o" 2>/dev/null)"; then
    a_stamp=$c_stamp; echo "      stamp: official-only 32-byte stamp-cert-sha256, apksigner SourceStamp OK (Play injects it)"
  else echo "      stamp: NOT EARNED -> material"; fi
fi
if [[ $c_mani -gt 0 ]]; then
  "$AAPT2" dump xmltree --file AndroidManifest.xml "$o" > /tmp/mo.txt 2>/dev/null && "$AAPT2" dump xmltree --file AndroidManifest.xml "$b" > /tmp/mb.txt 2>/dev/null \
    && [[ -s /tmp/mo.txt && -s /tmp/mb.txt ]] || { echo "      manifest: NOT EARNED (aapt2 dump failed) -> material"; : > /tmp/mo.txt; echo x > /tmp/mb.txt; }
  d="$(diff /tmp/mo.txt /tmp/mb.txt)"; printf '%s\n' "$d" | python3 /mask.py filter > "$out/diff_manifest_${tag}.txt"
  left="$(printf '%s\n' "$d" | grep '^<' | sed 's/^< *//')"
  # Official-only entries, each name followed by its value. diff may shift the "E:" lines, so those are counted.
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
    rd="$(diff -r /tmp/do/res /tmp/db/res)"; rdrc=$?; printf '%s\n' "$rd" | sed -E 's/^([<>]) *<([a-z-]+) ([^>]*[^ >] )?name="([^"]*)".*/\1 \2 \4: [content not shown]/; t
      s/^([<>]).*/\1 [content not shown]/' > "$out/diff_resources_decoded_${tag}.txt"
    if (( rdrc == 0 )); then a_arsc=$c_arsc; echo "      arsc: apktool-decoded res/ IDENTICAL (binary packing artifact)"
    elif (( rdrc > 1 )); then echo "      arsc: NOT EARNED (decoded diff failed, rc $rdrc) -> material"
    else echo "      arsc: decoded res/ differs -> material (diff_resources_decoded_${tag}.txt)"; fi
  else echo "      arsc: NOT EARNED (apktool decode failed) -> material"; fi
fi
acc=$((a_sign+a_stamp+a_mani+a_arsc)); un=$((n-acc)); (( un >= 0 )) || { echo "FATAL: accepted ${acc} exceeds raw ${n} ($tag)"; exit 3; }
echo "TOTALS ${n} ${acc} ${un}" > "$out/summary_${tag}.txt"
echo "  raw ${n}, accepted ${acc}, unaccounted ${un}"
printf '%s\n' "$raw" | grep -v '^$' | head -n "$preview" | cut -c1-200 | sed 's/^/    /'
CMP_END
tot_raw=0; tot_acc=0; tot_un=0; pair_notes=""; files_lines=""; shown=0
for p in "${PAIRS[@]}"; do
  o="${p%%|*}"; b="${p#*|}"; tag="$(basename "$o" .apk)"
  echo; echo "-- $(basename "$o") <-> ${b:+$(basename "$b")} --"
  if [[ -z "$b" ]]; then
    tot_un=$((tot_un+1)); tot_raw=$((tot_raw+1)); pair_notes+="${tag}: no built counterpart (1 unaccounted); "
    files_lines+="$(basename "$o") - ${tag} - none - 0 (DOESN'T MATCH)"$'\n'; continue
  fi
  bg "${CMP}/${tag}.log" crun cmp --network none -v "${o}:/official.apk:ro" -v "${b}:/built.apk:ro" -v "${CMP}:/out" -v "${CTX}/compare.sh:/compare.sh:ro" \
    -v "${CTX}/mask.py:/mask.py:ro" -v "${PRIV}:/private:ro" -v "${BLD}/native-libs.txt:/libs.txt:ro" \
    "$IMG" bash -c 'bash /compare.sh "$@" 2>&1 | python3 /mask.py filter' _ "$tag" "$((5-shown))" || true   # the summary decides
  if grep -qE 'NOT EARNED \((aapt2 dump|apktool decode|decoded diff) failed' "${CMP}/${tag}.log"; then nov "A tool failed (see comparison/${tag}.log)."; fi
  read -r _ r a u 2>/dev/null < "${CMP}/summary_${tag}.txt" || nov "The comparison did not finish (see comparison/${tag}.log)."
  [[ "$r $a $u" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || nov "The comparison of ${tag} is incomplete."
  shown=$(( shown+r < 5 ? shown+r : 5 ))
  tot_raw=$((tot_raw+r)); tot_acc=$((tot_acc+a)); tot_un=$((tot_un+u)); pair_notes+="${tag}: raw ${r}, accepted ${a}, unaccounted ${u}; "
  files_lines+="$(basename "$o") - ${tag} - $(ws_sha256 "$b") - $([[ "$u" -eq 0 ]] && echo '1 (MATCHES)' || echo "0 (DOESN'T MATCH)")"$'\n'
done

libs_of() { cat "${CMP}"/native_*.txt 2>/dev/null | awk -F'|' -v p="$1" 'index($2, p) == 1 {sub(/^lib\//, "", $1); printf "%s%s", s, $1; s = ", "}'; }
lib_built="$(libs_of built)"; lib_ready="$(libs_of ready)"; lib_none="$(libs_of not)"
n_ready="$(awk -F'|' '$2=="ready-made" && !s[$3]++ {n++} END {print n+0}' "${BLD}/native-libs.txt")"
ip_note=""; ! grep -q ' string react_native_dev_server_ip: ' "${CMP}"/diff_resources_decoded_*.txt 2>/dev/null \
  || ip_note="The official app holds the network address of the developer's build machine (react_native_dev_server_ip). Not copied, so it counts as a difference."$'\n'
if [[ "$tot_un" -eq 0 ]]; then verdict="reproducible"; rc=0; head_line="BUILDS MATCH BINARIES"
else verdict="not_reproducible"; rc=1; head_line="BUILDS DO NOT MATCH BINARIES"; fi
totals="Totals: raw ${tot_raw}, accepted ${tot_acc}, unaccounted ${tot_un}"
committed_libs="$(paste -sd';' "${BLD}/committed-libs.txt" 2>/dev/null || true)"; closed_libs="$(paste -sd';' "${BLD}/closed-libs.txt" | sed 's/;/, /g')"
notes="${APP_ID} ${vname} (versionCode ${vcode}; Google Play splits) built from ${commit} (${rev_source}), submodule ${networks} (${pin_note}).
Built on Linux with the developer's tool versions and folder paths; the developer builds on a Mac.
Read from the official app, so a match proves nothing about them: versionCode, versionName, ${VALUE_NAMES// /, }, and for google-services.json ${GOOGLE_NAMES// /, }.
Official ${main} SHA-256 ${app_hash}, signer ${signer}.
${pair_notes%; }.
${totals}.
${ip_note}Differing native libraries built from source here: ${lib_built:-none}. Differing ready-made ones: ${lib_ready:-none}. Missing in ours: ${lib_none:-none}.
Not rebuilt: ${n_ready} ready-made files with native code. Committed in the source: ${committed_libs:-none}.
Closed libraries from Google that our build puts in too (for information, no effect on the verdict): ${closed_libs:-none}."
printf '%s\n' "$notes" > "${META}/notes.txt"

ws_section "Check for private values in logs and reports"
rm -f -- "${BLD}/step.log"
bg "${META}/check.log" crun check --network none -v "${WS}:/w:ro" -v "${PRIV}:/private:ro" -v "${CTX}/mask.py:/mask.py:ro" "$IMG" bash -c \
  'python3 /mask.py check /w/metadata /w/comparison /w/build-lock /w/ctx /w/built/*.log /w/built/*.txt /w/built/*.json /w/built/src.env 2>/dev/null' \
  || nov "A private value is in a file named above, or the check failed. Do not share this workspace."
drop_private

ws_section "Result"
ws_write_yaml "$verdict" "$notes"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
${files_lines}${totals}

Revision, tag (and its signature):
Built: ${commit} (${rev_source})
Submodule: ${networks} (${pin_note})
Tags at the built commit: ${tags:-none}
Tag signature: ${tag_sig:-not applicable (not built from a tag)}
Commit signature: ${commit_sig}"
echo
echo "Hash legend: appHash = SHA-256 of the official ${main} (publish this one). Hashes in the Diff lines: our unsigned files (evidence only)."
echo "Native libraries, source and sha256: ${BLD}/native-libs.txt"
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Do not upload ${BLD}: our APKs hold the private values."
echo "All differences: ${CMP}/diff_*.txt"
exit "$rc"
