#!/usr/bin/env bash
# glow-v0.1.0_build.sh - reproducible-build check of Glow (Android)
# Version:          v0.1.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-31
# Project:          https://github.com/breez/glow-app
# App ID:           technology.breez.glow
# License: MIT. Changelog: script-notes/android/technology.breez.glow/changelog.md
#
# Glow is a web wallet (glow-web) in an Android shell, plus the Breez Spark SDK as a Rust library. The developer
# builds it on GitHub's Ubuntu runner. This script takes one of three official files:
#   - the Google Play splits of one phone (a directory with base.apk and split_config.*.apk)
#   - the universal APK from the GitHub release. Google Play makes and signs that one too
#   - app-release.aab from the GitHub release, which is what the developer's build itself gives
# It clones the release tag, reads the tool versions from it, runs the developer's CI steps at the same paths,
# makes APKs with bundletool, compares file by file, and writes COMPARISON_RESULTS.yaml beside itself.
#
# API key: the build needs the developer's Breez API key. It is read from the official app, without network, and
# never printed: logs are masked, and the key in a log or report means no verdict. A match proves nothing about
# it. built/ holds it like the official app does: do not upload that folder.
# Not rebuilt: the wallet SDK of the web part and other ready-made parts that touch keys. The notes name them.
# Google Play's automatic protection (PairIP) is code Google adds after the build. It counts as a difference.
# Accepted only with evidence: signature files, Google Play's stamp and its manifest entries, and a resources.arsc
# that decodes to the same resources. In the app bundle only signature files.
# A network, memory or tool failure gives no verdict; ftbfs needs a compiler error in the source.
# Disk: about 15 GB. Provided as-is, for reproducible-build verification only; not a security audit.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.1.0"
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

APP_ID="technology.breez.glow"
REPO_URL="https://github.com/breez/glow-app"; SDK_URL="https://github.com/breez/spark-sdk"
# The runner's paths: the Rust library holds them, and a search path that leads to .rustup.
RUN_HOME="/home/runner"; SRC_PATH="${RUN_HOME}/work/glow-app/glow-app"; SDK_DIR="/usr/local/lib/android/sdk"
PLAY_CERT="7af976f7e832dd5fadcdad9a407d08a42128f275edf4e3ba3bb3cafe73cd8993"     # also in the developer's ci.yml
UPLOAD_CERT="5dc1fc0535a94a1856a914439841ca1cc25bdb96131d58aad1a2809522bc3977"   # signs app-release.aab
# major version sha256; the tag names the major. Another one gives no verdict.
NODE_TABLE="22 22.24.0 d97f6cf3dcda8aac8401ffc168b0e6b6debb387a10816752e40e4bc88de33fa2
24 24.24.0 e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17"
HAVE="21 25.x"   # Java and protoc in our image
WRAPPER_SHA256="33ad4583fd7ee156f533778736fa1b4940bd83b433934d1cc4e9f608e99a6a89"   # Gradle's own for 7.1 to 7.3.3, in the SDK
BUNDLETOOL_VERSION="1.18.3"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUILDLOCK_REV="010ccd795bc19e2d7dfedd09e06b8f7dd6706e41"      # ws-buildlock 0.5.1
BUILDLOCK_SHA256="b6fd96c054761bece504948c85a2a51c05e29188dfcbc4765b01185ce436b21d"
# Ready-made parts that touch keys, seeds or signatures; named in the notes.
KEY_NPM="@breeztech/breez-sdk-spark bip39 @scure/bip32 @scure/base @noble/curves @noble/hashes crypto-browserify"
KEY_MAVEN="net.java.dev.jna:jna androidx.credentials:credentials androidx.credentials:credentials-play-services-auth androidx.biometric:biometric androidx.security:security-crypto com.google.android.gms:play-services-auth com.google.android.gms:play-services-auth-blockstore com.google.crypto.tink:tink-android com.google.android.gms:play-services-fido"

nov() { ws_no_verdict "$1"; }; inv() { ws_invalid "$1"; }   # exit 1 and 2, no YAML

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") [--binary <file or directory>] [--version <x.y.z>] [--arch <abi>]
 --binary, --apk  Directory with the Google Play splits of one phone (base.apk + split_config.*.apk),
                  or the universal APK, or app-release.aab. Without it, --version fetches the GitHub APK
 --arch           An Android ABI; must be in the official file. --type: accepted, not used
Environment: WS_DEVICE_SDK (API level of the phone the splits came from, default 36),
MEM_LIMIT (container memory; default 24g with docker, none with podman).
USAGE
}

ws_refuse_root
ws_install_traps

version_arg=""; binary_arg=""; arch_arg=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)      ws_require_value "$1" "${2:-}"; version_arg="${2#v}"; shift 2 ;;
    --apk|--binary) ws_require_value "$1" "${2:-}"; binary_arg="$2"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; arch_arg="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; ws_info "$1 $2 accepted, not used"; shift 2 ;;
    -h|--help)      trap - EXIT; usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
version_arg="${version_arg#release-}"
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 1.6.0)"
[[ -n "$binary_arg$version_arg" ]] || { usage; inv "Pass --binary, or --version to fetch the APK of a GitHub release"; }
SDK="${WS_DEVICE_SDK:-36}"; [[ "$SDK" =~ ^[0-9]+$ ]] || inv "WS_DEVICE_SDK must be a number, not '${SDK}'"
[[ "$WS_CALLER_DIR" != *[:$'\n']* ]] || inv "The current folder's path must not contain a colon or a newline"
want_abi=""
case "$arch_arg" in
  ""|universal) ;; arm64*|aarch64) want_abi=arm64-v8a ;; armeabi*|armv7*|arm) want_abi=armeabi-v7a ;;
  x86*) want_abi="${arch_arg/-/_}" ;; *) inv "--arch '${arch_arg}' is not an Android ABI" ;;
esac

declare -a INPUTS=(); KIND=single
if [[ -n "$binary_arg" ]]; then
  [[ -e "$binary_arg" ]] || inv "--binary not found: ${binary_arg}"
  binary_arg="$(readlink -f "$binary_arg")"
  if [[ -d "$binary_arg" ]]; then
    shopt -s nullglob; all=("$binary_arg"/*.apk "$binary_arg"/*.aab); cfgs=("$binary_arg"/split_config.*.apk); shopt -u nullglob
    if [[ ${#cfgs[@]} -gt 0 ]]; then
      [[ -f "${binary_arg}/base.apk" && ${#all[@]} -eq $((${#cfgs[@]} + 1)) ]] || inv "The directory must hold base.apk, split_config.*.apk and no other APK"
      KIND=splits; INPUTS=("${binary_arg}/base.apk" "${cfgs[@]}")
    else
      [[ ${#all[@]} -eq 1 ]] || inv "The directory must hold base.apk with its splits, or exactly one APK or AAB"
      INPUTS=("${all[0]}")
    fi
  else INPUTS=("$binary_arg"); fi
fi

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine

CN="glow-${WS_RUN_ID}"
for c in meta clone key blget build render cmp check; do ws_track_container "${CN}-${c}"; done
MEM_ARGS=(); [[ "$WS_ENGINE" == podman ]] || MEM_LIMIT="${MEM_LIMIT-24g}"
[[ -z "${MEM_LIMIT:-}" ]] || MEM_ARGS=(--memory="$MEM_LIMIT")
# shellcheck disable=SC2046
crun() { local n="${CN}-$1"; shift; ws_ctr run --rm --name "$n" $(ws_user_flags) -e "HOME=${RUN_HOME}" -e "JAVA_TOOL_OPTIONS=-Duser.home=${RUN_HOME}" "${MEM_ARGS[@]}" "${CONST[@]}" -v "${CTX}:/ctx:ro" "$@"; }
CONST=(); for c in REPO_URL SDK_URL APP_ID SRC_PATH HAVE WRAPPER_SHA256 BUILDLOCK_SHA256 KEY_NPM KEY_MAVEN; do CONST+=(-e "$c=${!c}"); done
# bg LOG COMMAND...: in the background, since bash defers a stop while a foreground command runs.
BG=""; WS=""
bg() { local rc=0 log="$1"; shift
  { "$@" 2>&1 | tee "$log" || exit "${PIPESTATUS[0]}"; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k; for k in $(ps -o pid= --ppid "$1" 2>/dev/null); do kill_tree "$k"; done; kill "$1" 2>/dev/null; return 0; }
# The key and the build caches go on every exit.
drop_private() {
  local c; [[ -d "$WS" ]] || return 0
  for c in key build cmp check; do ws_ctr rm -f "${CN}-${c}" &>/dev/null || true; done
  chmod -R u+w "${WS}/cache" 2>/dev/null || true
  rm -rf -- "${WS}/private" "${WS}/cache" 2>/dev/null || { ws_hand_back; rm -rf -- "${WS}/private" "${WS}/cache"; }
  [[ ! -e "${WS}/private" && ! -e "${WS}/cache" ]] || ws_warn "Delete ${WS}/private and ${WS}/cache by hand"
}
ws_cleanup_hook() { [[ -z "$BG" ]] || kill_tree "$BG"; drop_private; }

ws_workspace glow "${version_arg:-file}"
WS="$WS_WORKDIR"; META="${WS}/metadata"; BLD="${WS}/built"; CMP="${WS}/comparison"; CTX="${WS}/ctx"; DL="${WS}/official"
BL_DIR="${WS}/build-lock"; PRIV="${WS}/private"; CACHE="${WS}/cache"
IMG0="localhost/ws-glow-base:${WS_RUN_ID}"; IMG="localhost/ws-glow:${WS_RUN_ID}"; ws_track_image "$IMG0"; ws_track_image "$IMG"
mkdir "$META" "$BLD" "$CMP" "$CTX" "$DL" "$BL_DIR" "$CACHE" "$CACHE"/{gradle,registry,git} && mkdir -m 0700 "$PRIV" || nov "Cannot populate workspace ${WS}"
free_gb="$(df -Pk "$WS" 2>/dev/null | awk 'NR==2 {print int($4/1048576)}' || true)"
[[ "${free_gb:-99}" -ge 40 ]] || ws_warn "Only ${free_gb} GB free; the build needs about 40"
declare -a OFFICIAL=()
if [[ -z "$binary_arg" ]]; then
  ws_section "Official APK of GitHub release ${version_arg}"
  u="${REPO_URL}/releases/download/release-${version_arg}"; n="glow-${version_arg}.apk"
  ws_fetch "${u}/SHA256SUMS" "${META}/SHA256SUMS"
  sum="$(awk -v n="$n" '$2 == n || $2 == "*" n {print $1}' "${META}/SHA256SUMS")"
  [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || nov "The release's SHA256SUMS has no ${n}."
  ws_fetch "${u}/${n}" "${DL}/${n}" "$sum"
  OFFICIAL=("${DL}/${n}")
fi
for f in "${INPUTS[@]}"; do
  n="$(basename "$f" | tr -c 'A-Za-z0-9._\n-' '_')"
  cp -- "$f" "${DL}/${n}" || nov "Cannot copy ${f}"
  OFFICIAL+=("${DL}/${n}")
done

ws_section "Image for reading and comparing"
# As on the runner. The second stage gets the versions the tag asks for.
cat > "${CTX}/Dockerfile" <<DOCKERFILE_END
FROM docker.io/library/ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS base
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl ca-certificates xz-utils python3 \\
    build-essential pkg-config libssl-dev
RUN cd /tmp && curl -fsSL -o jdk.tar.gz https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jdk_x64_linux_hotspot_21.0.13.1_2.tar.gz \\
  && echo "bb8a93f9ae6e7a693b2b721e85dbeff26ae1a77447985a8d7afcdd9c7cf6222e  jdk.tar.gz" | sha256sum -c - \\
  && mkdir -p /opt/jdk && tar -xzf jdk.tar.gz -C /opt/jdk --strip-components=1 && rm jdk.tar.gz
ENV JAVA_HOME=/opt/jdk ANDROID_HOME=${SDK_DIR} ANDROID_SDK_ROOT=${SDK_DIR} \\
    PATH=/opt/jdk/bin:${SDK_DIR}/cmdline-tools/latest/bin:${SDK_DIR}/platform-tools:\$PATH
RUN mkdir -p \$ANDROID_HOME/cmdline-tools && cd \$ANDROID_HOME/cmdline-tools \\
  && curl -fsSL -o ct.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip \\
  && echo "2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258  ct.zip" | sha256sum -c - \\
  && unzip -q ct.zip && mv cmdline-tools latest && rm ct.zip
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "build-tools;36.0.0" >/dev/null
RUN cd /opt && curl -fsSL -o apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar \\
  && echo "${APKTOOL_SHA256}  apktool.jar" | sha256sum -c - \\
  && curl -fsSL -o bundletool.jar https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar \\
  && echo "${BUNDLETOOL_SHA256}  bundletool.jar" | sha256sum -c -
RUN mkdir -p ${RUN_HOME} /tmp/afw && chmod 0777 ${RUN_HOME} /tmp/afw
WORKDIR ${RUN_HOME}

FROM base AS build
ARG NDK NODE NODE_SHA RUST CARGO_NDK
RUN sdkmanager "ndk;\${NDK}" "build-tools;34.0.0" "platform-tools" >/dev/null && chmod -R a+rwX \$ANDROID_HOME
RUN cd /tmp && curl -fsSL -o n.tar.xz https://nodejs.org/dist/v\${NODE}/node-v\${NODE}-linux-x64.tar.xz \\
  && echo "\${NODE_SHA}  n.tar.xz" | sha256sum -c - && mkdir /opt/node && tar -xJf n.tar.xz -C /opt/node --strip-components=1 \\
  && curl -fsSL -o p.zip https://github.com/protocolbuffers/protobuf/releases/download/v25.9/protoc-25.9-linux-x86_64.zip \\
  && echo "88f2d0c78a1072c4f84c59e9f9785b74849953e882a573188bc2d0518915b03e  p.zip" | sha256sum -c - \\
  && unzip -q p.zip -d /opt/protoc && chmod -R a+rX /opt/protoc && rm n.tar.xz p.zip
ENV RUSTUP_HOME=${RUN_HOME}/.rustup CARGO_HOME=${RUN_HOME}/.cargo ANDROID_NDK_HOME=${SDK_DIR}/ndk/\${NDK}
ENV PATH=${RUN_HOME}/.cargo/bin:/opt/cargo-ndk/bin:/opt/node/bin:/opt/protoc/bin:\$PATH
# cargo-ndk gets its own cache, so build-lock.json leaves it out.
RUN cd /tmp && curl -fsSL -o rustup-init https://static.rust-lang.org/rustup/archive/1.29.4/x86_64-unknown-linux-gnu/rustup-init \\
  && echo "dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13  rustup-init" | sha256sum -c - && chmod +x rustup-init \\
  && ./rustup-init -y --no-modify-path --profile minimal --default-toolchain "\${RUST}" -c rustfmt -c clippy \\
    -t aarch64-linux-android -t armv7-linux-androideabi -t i686-linux-android -t x86_64-linux-android \\
  && CARGO_HOME=/tmp/ch cargo install cargo-ndk --version "\${CARGO_NDK}" --locked --root /opt/cargo-ndk \\
  && rm -rf /tmp/ch rustup-init && mkdir -p ${RUN_HOME}/.cargo/registry ${RUN_HOME}/.cargo/git ${RUN_HOME}/.gradle \\
  && chmod -R a+rwX ${RUN_HOME}
DOCKERFILE_END
bg "${CTX}/image-base.log" ws_ctr build --target base -t "$IMG0" -f "${CTX}/Dockerfile" "$CTX" \
  || nov "The image could not be built (see ctx/image-base.log)."

ws_section "Official file"
cat > "${CTX}/meta.sh" <<'META_END'
#!/bin/bash
set -uo pipefail
BT="$ANDROID_HOME/build-tools/36.0.0"
bad() { echo "[ERROR] $1" >&2; exit 2; }
fail() { echo "[ERROR] $1" >&2; exit 1; }
: > /m/apks.txt; : > /m/pairip.txt   # file|kind|package|version|versionCode|split|ABIs|signer
for A in /official/*; do
  n="${A##*/}"; rc=0; split=""
  [ -r "$A" ] || fail "$n cannot be read"
  unzip -Z1 "$A" 2>/dev/null > /tmp/l || rc=$?
  [ "$rc" -le 1 ] || bad "$n is not an APK or AAB"
  if grep -qx BundleConfig.pb /tmp/l && grep -qx base/manifest/AndroidManifest.xml /tmp/l; then
    kind=aab; g() { java -jar /opt/bundletool.jar dump manifest --bundle="$A" --xpath="/manifest/@$1" 2>/tmp/e; }
    pkg="$(g package)"; vn="$(g android:versionName)"; vc="$(g android:versionCode)"
    [ -n "$pkg" ] || fail "bundletool cannot read the manifest of $n: $(head -c 300 /tmp/e)"
    jarsigner -verify "$A" > /tmp/s 2>/dev/null; grep -q '^jar verified' /tmp/s && ! grep -q 'unsigned entries' /tmp/s || bad "$n is not fully signed, or its signature does not verify"
    signer="$(keytool -printcert -jarfile "$A" 2>/dev/null | sed -n 's/^.*SHA256: //p' | tr -d ':' | tr A-F a-f | sort -u | paste -sd, -)"
  elif grep -qx AndroidManifest.xml /tmp/l; then
    kind=apk; i="$("$BT/aapt2" dump badging "$A" 2>/tmp/e)"; p="$(grep '^package:' <<< "$i")"
    [ -n "$p" ] || fail "aapt2 cannot read the manifest of $n: $(head -c 300 /tmp/e)"
    g() { sed -n "s/.* $1='\([^']*\)'.*/\1/p" <<< "$p"; }
    pkg="$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<< "$p")"; vn="$(g versionName)"; vc="$(g versionCode)"; split="$(g split)"
    if ! "$BT/apksigner" verify --print-certs "$A" > /tmp/s 2>&1; then
      grep -q 'DOES NOT VERIFY' /tmp/s && bad "the signature of $n does not verify"
      fail "apksigner failed on $n: $(head -c 300 /tmp/s)"
    fi
    signer="$(sed -nE 's/^Signer( #[0-9]+| \(minSdkVersion=[^)]*\)) certificate SHA-256 digest: //p' /tmp/s | sort -u | paste -sd, -)"
  else bad "$n is not an APK or AAB"; fi
  [ -n "$signer" ] || fail "no signer found in $n"
  abis="$(sed -nE 's#^(base/)?lib/([^/]+)/.*#\2#p' /tmp/l | sort -u | paste -sd, -)"
  # grep -q would stop unzip, and pipefail makes that "not found".
  if grep -q '/libpairipcore\.so$' /tmp/l || unzip -p "$A" '*classes*.dex' 2>/dev/null | grep -aF 'Lcom/pairip/' >/dev/null; then echo "$n" >> /m/pairip.txt; fi
  echo "$n|$kind|$pkg|$vn|$vc|$split|$abis|$signer" >> /m/apks.txt
  echo "  $(tail -1 /m/apks.txt)"
done
META_END
rc=0; bg "${META}/meta.log" crun meta --network none -v "${DL}:/official:ro" -v "${META}:/m" "$IMG0" bash /ctx/meta.sh || rc=$?
[[ $rc -ne 2 ]] || inv "Not a file for this script (see the error above)"
[[ $rc -eq 0 && "$(wc -l < "${META}/apks.txt")" -eq ${#OFFICIAL[@]} ]] || nov "Could not read the official file (exit ${rc})."
main="$(basename "${OFFICIAL[0]}")"
IFS='|' read -r _ fkind _ vname vcode main_split abis signer < <(awk -F'|' -v f="$main" '$1 == f' "${META}/apks.txt")
[[ "$(cut -d'|' -f3 "${META}/apks.txt" | sort -u)" == "$APP_ID" ]] || inv "Not every official file is ${APP_ID}"
[[ -z "$main_split" ]] || inv "${main} is the split '${main_split}'; pass the directory with all splits"
[[ "$vname" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$vcode" =~ ^[0-9]+$ ]] || nov "Unexpected versionName or versionCode in ${main}: '${vname}' ('${vcode}')."
[[ "$(cut -d'|' -f2,5,8 "${META}/apks.txt" | sort -u | wc -l)" -eq 1 ]] || inv "The supplied files mix kinds, version codes or signers"
[[ -z "$version_arg" || "$version_arg" == "$vname" ]] || inv "--version ${version_arg} disagrees with ${main} (${vname})"
if [[ "$KIND" == single ]]; then
  KIND=universal; [[ "$fkind" != aab ]] || KIND=aab
  [[ -n "$abis" ]] || inv "${main} has no native library, so it is part of a split set; pass the directory with all splits"
fi
all_abis="$(cut -d'|' -f7 "${META}/apks.txt" | tr ',' '\n' | sort -u | grep . | paste -sd, - || true)"
[[ -z "$want_abi" || ",${all_abis}," == *",${want_abi},"* ]] || inv "--arch ${want_abi}: the official file has only ${all_abis:-no native library}"
known="$PLAY_CERT"; cert="Google Play signing"
case "$KIND" in splits) what="Google Play splits" ;; universal) what="universal APK" ;; *) what="app bundle"; known="$UPLOAD_CERT"; cert="upload" ;; esac
sign_note="the developer's known ${cert} certificate"
[[ "$signer" == "$known" ]] || { sign_note="NOT the developer's known ${cert} certificate"; ws_warn "Signer ${signer} is ${sign_note}"; }
pairip="$(paste -sd' ' "${META}/pairip.txt")"
[[ -z "$pairip" ]] || ws_warn "Google Play's automatic protection (PairIP) is in ${pairip}: code Google adds after the build, a difference"
# The developer's formula ends with the number of the CI run.
IFS=. read -r a b c <<< "$vname"; run_no=$((vcode - 10#$a*10000000 - 10#$b*100000 - 10#$c*1000))
[[ "$run_no" -ge 1 ]] || ws_warn "versionCode ${vcode} does not follow the developer's formula for ${vname}"
app_hash="$(ws_sha256 "${OFFICIAL[0]}")"
ws_ok "${APP_ID} ${vname} (${vcode}), ${what}, ${main} sha256 ${app_hash}"

if [[ "$KIND" == splits ]]; then
  ABIS=(); DEN=""; LOCS=()
  for f in "${OFFICIAL[@]}"; do
    c="$(basename "$f" .apk)"; c="${c#split_config.}"; d=""
    case "$c" in
      base) ;;
      arm64_v8a) ABIS+=(arm64-v8a) ;; armeabi_v7a) ABIS+=(armeabi-v7a) ;;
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
fi

ws_section "Source: ${REPO_URL}, tag release-${vname}"
# Exit 4: no such tag. 5: the script does not fit this release.
cat > "${CTX}/clone.sh" <<'CLONE_END'
#!/bin/bash
set -uo pipefail
V="$1"; T="release-$V"
die() { echo "FATAL: $2"; exit "$1"; }
unfit() { die 5 "$1"; }
git clone -q "$REPO_URL" /out/src && cd /out/src || die 1 "clone failed"
git rev-parse -q --verify "refs/tags/$T^{commit}" >/dev/null || die 4 "the repository has no tag $T"
git checkout -q "refs/tags/$T" && git submodule update -q --init --recursive || die 1 "checkout of $T failed"
pin() { grep -vE '^[[:space:]]*(#|$)' "$1" 2>/dev/null | head -n 1 | tr -d '[:space:]'; }
S="$(pin .spark-sdk-ref)"; [[ "$S" =~ ^[0-9a-f]{40}$ ]] || unfit "no SDK commit in .spark-sdk-ref"
# With all tags: the SDK writes "git describe" into the library.
git clone -q "$SDK_URL" /out/sdk || die 1 "clone of the SDK failed"
git -C /out/sdk cat-file -e "$S^{commit}" 2>/dev/null || git -C /out/sdk fetch -q origin "$S" || die 1 "SDK commit $S could not be fetched"
git -C /out/sdk checkout -q "$S" || die 1 "checkout of the SDK failed"

A=.github/actions/setup-glow-app/action.yml; C=.github/workflows/ci.yml
one() { local v; v="$(sed -nE "s/$1/\\1/p" "$2" | sort -u)"; [[ -n "$v" && "$v" != *$'\n'* ]] || unfit "$2 does not name one version of $3"; echo "$v"; }
need() { echo "$1"; exit 5; }
NODE="$(one "^ *node-version: *['\"]?([0-9]+)(\.x)?['\"]? *$" $A Node)" || need "$NODE"
JAVA="$(one "^ *java-version: *['\"]?([0-9]+)['\"]? *$" $C Java)" || need "$JAVA"
PROTOC="$(one "^ *version: *'([0-9]+\.x)' *$" $A protoc)" || need "$PROTOC"
CNDK="$(one '^.*cargo binstall -y cargo-ndk@([0-9.]+) *$' $A cargo-ndk)" || need "$CNDK"
RUST="$(one '^channel *= *"([0-9]+\.[0-9]+(\.[0-9]+)?)" *$' /out/sdk/rust-toolchain.toml Rust)" || need "$RUST"
NDK="$(pin .android-ndk-version)"; [[ "$NDK" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || unfit "no NDK version in .android-ndk-version"
[[ "$JAVA $PROTOC" == "$HAVE" ]] || unfit "the source wants Java $JAVA and protoc $PROTOC, not $HAVE"
grep -q "\"version\": \"$V\"" package.json || unfit "package.json is not version $V"
for t in sdk-android web; do grep -q "^$t:" Makefile || unfit "the Makefile has no target $t"; done
for c in 'run: make web' 'run: npm ci' 'run: npx cap sync android' 'cd android && ./gradlew :app:bundleRelease --no-daemon' 'make sdk-android ;;'; do
  grep -qE -- " $c\$" $A $C || unfit "the developer's CI no longer has '$c'"
done
# Every Gradle wrapper that runs must be a file Gradle published.
for d in android /out/sdk/crates/breez-sdk/bindings/langs/android; do
  w="$d/gradle/wrapper"; h="$(sha256sum "$w/gradle-wrapper.jar" | cut -c1-64)"
  g="$(sed -nE 's#^distributionUrl=https\\?://services\.gradle\.org/distributions/gradle-([0-9.]+)-(all|bin)\.zip.*#\1#p' "$w/gradle-wrapper.properties")"
  [[ -n "$g" ]] || unfit "$w names no official Gradle"
  p="$(curl -fsSL --retry 3 --max-time 60 "https://services.gradle.org/distributions/gradle-$g-wrapper.jar.sha256")" || die 1 "Gradle's checksum could not be fetched"
  [[ "$h" == "${p:0:64}" || "$h" == "$WRAPPER_SHA256" ]] || unfit "$w/gradle-wrapper.jar is not a published file"
  echo "  Gradle $g, wrapper jar as published by Gradle"
done
: > /out/committed-libs.txt
for r in . glow-web; do git -C "$r" ls-files | grep -E '\.(aar|so|a|jar|dex|wasm|node|tgz)$' | grep -v 'gradle-wrapper\.jar$' | sed "s#^#$r/#" >> /out/committed-libs.txt; done
# Signatures are reported, not checked: no key is pinned here.
tt=lightweight; ts="not applicable (lightweight tag)"; cs="not signed"
if [[ "$(git cat-file -t "refs/tags/$T")" == tag ]]; then
  tt=annotated; ts="not signed"; ! grep -q -- '-----BEGIN' <<< "$(git cat-file -p "refs/tags/$T")" || ts="signed, not checked"
fi
! grep -q '^gpgsig' <<< "$(git cat-file commit HEAD)" || cs="signed, not checked"
printf '%s\n' "COMMIT=$(git rev-parse HEAD)" "WEB=$(git -C glow-web rev-parse HEAD)" "SPARK=$S" \
  "SPARKTAG=$(git -C /out/sdk describe --tags --always --abbrev=7)" "TAGTYPE=$tt" "TAGSIG=$ts" "SIG=$cs" \
  "NODE=$NODE" "RUST=$RUST" "NDK=$NDK" "CNDK=$CNDK" | tee /out/src.env
CLONE_END
rc=0
bg "${BLD}/clone.log" crun clone -e GIT_TERMINAL_PROMPT=0 \
  -v "${BLD}:/out" "$IMG0" bash /ctx/clone.sh "$vname" || rc=$?
case $rc in
  0) ;;
  4) nov "No release tag for ${vname}." ;;
  5) nov "This script does not fit this release (see FATAL above)." ;;
  *) nov "The source could not be fetched (exit ${rc}; see built/clone.log)." ;;
esac
envv() { sed -n "s/^$1=//p" "${BLD}/src.env"; }
commit="$(envv COMMIT)"; web="$(envv WEB)"; spark="$(envv SPARK)"; spark_tag="$(envv SPARKTAG)"
[[ "$commit$web$spark" =~ ^[0-9a-f]{120}$ ]] || nov "The checkout reported no commit."
read -r _ node_v node_sha < <(awk -v m="$(envv NODE)" '$1 == m' <<< "$NODE_TABLE") || nov "This script has no Node $(envv NODE), which the source wants."

ws_section "Breez API key, read from the official app"
cat > "${CTX}/key.py" <<'KEY_END'
# Saves the one Breez API key in the official web files. Prints counts only.
import glob, os, re, sys, zipfile
os.umask(0o077); found, files = set(), 0
Q = r"""([`"'])([A-Za-z0-9+/=_-]{40,})\1"""
for a in glob.glob("/official/*"):
    z = zipfile.ZipFile(a)
    for n in z.namelist():
        if not re.search(r"(^|/)assets/public/.*\.(js|mjs|html)$", n): continue
        t = z.read(n).decode("utf8", "replace")
        hits = {m[2] for m in re.finditer(r"\b(?:breezApiKey|apiKey)\s*[:=]\s*" + Q, t)}
        # A Breez key is a base64 certificate: MII.
        hits |= {m[2] for m in re.finditer(Q, t) if m[2].startswith("MII")}
        files += bool(hits); found |= hits
print(f"  {len(found)} different key(s) in {files} web file(s)")
if len(found) != 1: sys.exit(7)
open("/private/key", "w").write(found.pop())
KEY_END
cat > "${CTX}/mask.py" <<'MASK_END'
# filter: mask stdin. check PATH...: exit 9 if a part of the key is in a file.
import os, sys
from urllib.parse import quote
k = open("/private/key").read(); forms = [f.encode() for f in {k, quote(k, safe="")}]
if sys.argv[1] == "filter":
    for line in sys.stdin.buffer:
        for f in forms: line = line.replace(f, b"[API key hidden]")
        sys.stdout.buffer.write(line); sys.stdout.buffer.flush()
else:
    hits = seen = 0; parts = [k[i:i + 40].encode() for i in range(len(k) - 39)]
    for top in sys.argv[2:]:
        for d, _, fs in os.walk(top) if os.path.isdir(top) else [(os.path.dirname(top), [], [os.path.basename(top)])]:
            for f in fs:
                data = open(os.path.join(d, f), "rb").read(); seen += 1
                if any(p in data for p in parts): hits += 1; print(f"  LEAK: {os.path.join(d, f)}")
    print(f"  {seen} files checked, {hits} hits"); sys.exit(9 if hits or not seen else 0)
MASK_END
# The reader's error text is dropped, as it could quote the app.
rc=0; bg "${META}/key.log" crun key --network none -v "${DL}:/official:ro" -v "${PRIV}:/private" \
  "$IMG0" bash -c 'python3 /ctx/key.py 2>/dev/null' || rc=$?
[[ $rc -ne 7 ]] || nov "The official app does not hold exactly one API key."
[[ $rc -eq 0 && -s "${PRIV}/key" ]] || nov "The key reader failed (exit ${rc})."

ws_section "Build image: Node ${node_v}, Rust $(envv RUST), NDK $(envv NDK)"
bg "${CTX}/image.log" ws_ctr build --target build --build-arg "NDK=$(envv NDK)" --build-arg "NODE=${node_v}" \
  --build-arg "NODE_SHA=${node_sha}" --build-arg "RUST=$(envv RUST)" --build-arg "CARGO_NDK=$(envv CNDK)" \
  -t "$IMG" -f "${CTX}/Dockerfile" "$CTX" || nov "The build image could not be built (see ctx/image.log)."

cat > "${CTX}/parts.py" <<'PARTS_END'
# native-libs.txt: name|ready-made or built here|source|sha256
import hashlib, json, os, re, sys, zipfile
aab, src, gradle = sys.argv[1:4]; g = gradle + "/caches/modules-2/files-2.1"
sha = lambda b: hashlib.sha256(b).hexdigest()
origin, wasm = {}, {}
for d, _, fs in os.walk(g):
    for f in fs:
        p = os.path.join(d, f)
        if f.endswith((".aar", ".jar")) and zipfile.is_zipfile(p):
            for n in zipfile.ZipFile(p).namelist():
                m = re.search(r"(?:^|/)(arm64-v8a|armeabi-v7a|x86_64|x86)/([^/]+\.so)$", n)
                if m: origin.setdefault(f"{m[1]}/{m[2]}", (":".join(os.path.relpath(d, g).split("/")[:3]), sha(open(p, "rb").read())))
for d, _, fs in os.walk(src + "/glow-web/node_modules"):
    for f in fs:
        if f.endswith(".wasm"):
            p = os.path.join(d, f); wasm.setdefault(sha(open(p, "rb").read()), os.path.relpath(p, src + "/glow-web/node_modules"))
z = zipfile.ZipFile(aab); rows = []; dep = z.read("BUNDLE-METADATA/com.android.tools.build.libraries/dependencies.pb")
for e in sorted(z.namelist()):
    if e.startswith("base/lib/"):
        k = e[9:]
        if k in origin: rows.append(f"{k}|ready-made|{origin[k][0]}|{origin[k][1]}")
        elif k.endswith("/libc++_shared.so"): rows.append(f"{k}|ready-made|Android NDK|-")
        else: rows.append(f"{k}|built here|-|-")
    elif e.endswith(".wasm"):
        h = sha(z.read(e)); rows.append(f"{e.split('/')[-1]}|" + (f"ready-made|npm {wasm[h]}|{h}" if h in wasm else f"origin unknown|-|{h}"))
open("/out/native-libs.txt", "w").write("\n".join(rows) + "\n")
lock = json.load(open(src + "/glow-web/package-lock.json"))["packages"]; out = []
open("/out/sdk.txt", "w").write("".join(f"{k[13:]} {p['version']}, source {p.get('resolved')}" for k, p in lock.items() if k.endswith("/breez-sdk-spark"))
    + "".join(", {0} sha256 {3}".format(*r.split("|")) for r in rows if "spark_wasm" in r))
for n in os.environ["KEY_NPM"].split():
    # "file:" is a package committed in glow-web; its version means little.
    v = sorted({(p["version"] + (f" ({p['resolved'][5:]} in glow-web)" if p.get("resolved", "").startswith("file:") else ""), p.get("integrity", "-"))
        for k, p in lock.items() if k.endswith("node_modules/" + n) and "version" in p})
    out += [f"npm {n} {a}|{b}" for a, b in v] or [f"npm {n}: not used|-"]
for n in os.environ["KEY_MAVEN"].split():
    q, a = n.encode().split(b":"); m = re.search(rb"\n.%b\x12.%b\*.([\w.+-]+)" % (q, a), dep, re.S)
    out += [f"Maven {n} {m[1].decode()}|-" if m else f"Maven {n}: not used|-"]
open("/out/key-parts.txt", "w").write("\n".join(out) + "\n")
sys.exit(0 if any(r.split("|")[1] == "built here" for r in rows) else 1)
PARTS_END
cat > "${CTX}/build.sh" <<'BUILD_END'
#!/bin/bash
set -uo pipefail
umask 022
export VERSION_NAME="$1" VERSION_CODE="$2" CI=true
die() { echo "FATAL: $2"; exit "$1"; }
git config --global --add safe.directory '*'
mkdir -p "${SRC_PATH%/*}" && cp -a /out/src "$SRC_PATH" && cp -a /out/sdk "$SRC_PATH/.spark-sdk-checkout" && cd "$SRC_PATH" || die 1 "copy failed"
export SPARK_SDK_DIR="$SRC_PATH/.spark-sdk-checkout"
ln -s "$SPARK_SDK_DIR" ../spark-sdk || die 1 "no link to the SDK"
# run CODE COMMAND...: masked log; CODE is the exit status when the command fails.
run() { local code="$1"; shift; echo "=== $* === $(date -u)"
  "$@" 2>&1 | python3 /ctx/mask.py filter > /out/step.log; local st=("${PIPESTATUS[@]}")
  cat /out/step.log >> /out/build.log; [[ "${st[1]}" -eq 0 ]] || die 1 "the masking filter failed"
  [[ "${st[0]}" -eq 0 ]] || { tail -40 /out/step.log; mv /out/step.log /out/fail.log; die "$code" "step failed (${st[0]}): $*"; }; }
# The CI steps, in order.
run 3 timeout 3h make sdk-android
VITE_BREEZ_API_KEY="$(cat /private/key)" || die 1 "no key"; export VITE_BREEZ_API_KEY
run 6 make web
unset VITE_BREEZ_API_KEY
run 6 npm ci
run 6 npx cap sync android
cd android || exit 1
run 3 timeout 1h ./gradlew :app:bundleRelease --no-daemon
cd ..
cp android/app/build/outputs/bundle/release/app-release.aab /out/app-release.aab || die 1 "Gradle left no bundle"
python3 /ctx/parts.py /out/app-release.aab "$SRC_PATH" "$HOME/.gradle" || die 1 "the list of ready-made parts failed"
BL=/lock/ws-buildlock.sh
if [[ -f $BL ]] && echo "${BUILDLOCK_SHA256}  $BL" | sha256sum -c --quiet -; then
  timeout 1800 bash "$BL" --out /lock --gradle-home "$HOME/.gradle" --cargo-home "$HOME/.cargo" --src "$SRC_PATH" --app-id "$APP_ID" \
    --version "$VERSION_NAME" --platform android --commit "$(git rev-parse HEAD)" > /lock/build-lock.log 2>&1 || echo "ws-buildlock failed"
fi
exit 0
BUILD_END
ws_section "Build ${vname}: the developer's CI steps"
crun blget -v "${BL_DIR}:/bl" "$IMG" curl -fsSL --max-time 60 -o /bl/ws-buildlock.sh \
  "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
  || ws_warn "no ws-buildlock"
rc=0
bg "${BLD}/container.log" crun build \
  -v "${BLD}:/out" -v "${BL_DIR}:/lock" -v "${PRIV}:/private:ro" -v "${CACHE}/gradle:${RUN_HOME}/.gradle" \
  -v "${CACHE}/registry:${RUN_HOME}/.cargo/registry" -v "${CACHE}/git:${RUN_HOME}/.cargo/git" \
  "$IMG" bash -o pipefail -c 'timeout 5h bash /ctx/build.sh "$@" 2>&1 | python3 /ctx/mask.py filter' _ "$vname" "$vcode" || rc=$?
revs="Tag release-${vname} ($(envv TAGTYPE)) = ${commit}; glow-web ${web}; Spark SDK ${spark} (${spark_tag})"
revision_block="Revision, tag (and its signature):
Built: ${commit} (tag release-${vname}, $(envv TAGTYPE))
glow-web: ${web}
Spark SDK: ${spark} (${spark_tag})
Tag signature: $(envv TAGSIG)
Commit signature: $(envv SIG)"
check_key() {   # no report leaves with the key in it
  ws_section "Check for the API key in logs and reports"
  rm -f -- "${BLD}/step.log"
  bg "${META}/check.log" crun check --network none -v "${WS}:/w:ro" -v "${PRIV}:/private:ro" "$IMG0" bash -c \
    'shopt -s nullglob; python3 /ctx/mask.py check /w/metadata /w/comparison /w/build-lock /w/ctx /w/built/*.log /w/built/*.txt /w/built/*.json /w/built/src.env 2>/dev/null' \
    || nov "The API key is in a file named above, or the check failed. Share nothing from it."
  drop_private
}
if [[ $rc -eq 3 ]]; then
  why="$(ws_gradle_failure_kind "${BLD}/fail.log")"
  [[ "$why" != unknown ]] || ! grep -qE '^error\[E[0-9]{4}\]' "${BLD}/fail.log" || why=source
  [[ "$why" == source ]] || nov "The build failed (${why}; see built/fail.log)."
  notes="${APP_ID} ${vname} (versionCode ${vcode}): the source does not compile with the developer's tool versions and commands.
${revs}.
$(grep -m3 -E '^e: |error: |^error\[E|AAPT: error' "${BLD}/fail.log" | cut -c1-200 || true)"
  printf '%s\n' "$notes" > "${META}/notes.txt"; check_key
  ws_section "Result"; ws_write_yaml ftbfs "$notes"; echo
  ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" ftbfs "$app_hash" "$commit" "NOT COMPARED: THE SOURCE DOES NOT COMPILE

${revision_block}"
  exit 1
fi
[[ $rc -eq 0 ]] || nov "The build stopped (exit ${rc}; see built/container.log)."
ws_info "SKIP lines in the build log: $(grep -cE '\bSKIP(PED)?\b' "${BLD}/build.log" || true)"
BUILD_LOCK_FILE="${BL_DIR}/build-lock.json"
for e in gradle npm cargo; do
  n="$(grep -o "\"ecosystem\": *\"$e\"" "$BUILD_LOCK_FILE" 2>/dev/null | wc -l || true)"; ws_info "build-lock.json: ${n} ${e}"
  [[ "$n" -gt 0 ]] || { ws_warn "No complete build-lock.json (see ${BL_DIR}); the verdict is unaffected"; BUILD_LOCK_FILE=""; break; }
done

declare -a PAIRS=()   # "official-path|built-path"
if [[ "$KIND" == aab ]]; then PAIRS=("${OFFICIAL[0]}|${BLD}/app-release.aab")
else
  ws_section "Our APKs (bundletool ${BUNDLETOOL_VERSION})"
  bg "${BLD}/bundletool.log" crun render --network none -v "${DL}:/official:ro" -v "${BLD}:/out" "$IMG0" bash -c 'set -e; mkdir /out/rendered
    A="$ANDROID_HOME/build-tools/36.0.0/aapt2"; how=(--mode=universal); [[ "$1" != splits ]] || how=(--device-spec=/out/device-spec.json)
    java -jar /opt/bundletool.jar build-apks --bundle=/out/app-release.aab --output=/out/rendered/built.apks "${how[@]}" --aapt2="$A" --overwrite
    cd /out/rendered; unzip -q -o built.apks "*.apk"
    if [[ "$1" != splits ]]; then for o in /official/*; do echo "$(basename "$o")|universal|rendered/universal.apk"; done > /out/pairs.txt; [[ -s universal.apk ]]; exit; fi
    cfg() { p=$("$A" dump badging "$1" 2>/dev/null | grep "^package:") || exit 1; s=$(sed -n "s/.* split=.\([^\x27]*\).*/\1/p" <<< "$p"); echo "${s#config.}"; }
    for o in /official/base.apk /official/split_config.*.apk; do co=$(cfg "$o"); m=""
      for b in splits/*.apk; do cb=$(cfg "$b"); [[ "$cb" != "$co" ]] || { m="$b"; break; }; done
      echo "$(basename "$o")|${co:-base}|${m:+rendered/$m}"; done > /out/pairs.txt' _ "$KIND" \
    || nov "No APKs from our bundle (see built/bundletool.log)."
  while IFS='|' read -r o c b; do
    [[ -n "$b" ]] || ws_warn "Our bundle gives no split '${c}': a difference"
    PAIRS+=("${DL}/${o}|${b:+${BLD}/${b}}")
  done < "${BLD}/pairs.txt"
fi
[[ ${#PAIRS[@]} -eq ${#OFFICIAL[@]} && ${#PAIRS[@]} -gt 0 ]] || nov "Only ${#PAIRS[@]} of ${#OFFICIAL[@]} official files paired."

ws_section "Comparison"
cat > "${CTX}/compare.sh" <<'CMP_END'
#!/bin/bash
set -uo pipefail
o=/official.apk; b=/built.apk; tag="$1"; preview="$2"; out=/out
BT="$ANDROID_HOME/build-tools/36.0.0"; AAPT2="$BT/aapt2"; APKTOOL="java -jar /opt/apktool.jar"
rm -rf /tmp/o /tmp/b; mkdir -p /tmp/o /tmp/b
# Without a summary there is no verdict.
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
  how="$(awk -F'|' -v k="${rel##*lib/}" '$1==k {print $2 ($3=="-" ? "" : " " $3)}' /libs.txt)"
  echo "$rel|${how:-not in our bundle}|official $(stat -c%s "$so") B|ours $(stat -c%s "/tmp/b/$rel" 2>/dev/null || echo 0) B" >> "$out/native_${tag}.txt"
done < <(find /tmp/o -name '*.so' -type f ! -path '*/BUNDLE-METADATA/*' | sort)
c() { grep -cE "$1" <<<"$raw"; }
echo "  native libs ${nsm}/${nso} identical (others: native_${tag}.txt); differing: $(c '\.dex( |$)') dex, $(c 'assets/public/') of $(grep -c 'assets/public/' /tmp/lo) web files"
a_sign=$(c '^Only in /tmp/o: META-INF/([^/ ]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$'); c_stamp=$(c '^Only in /tmp/o: stamp-cert-sha256$')
c_mani=$(c '^Files /tmp/o/AndroidManifest\.xml '); c_arsc=$(c '^Files /tmp/o/resources\.arsc '); a_stamp=0; a_mani=0; a_arsc=0
[[ $a_sign -gt 0 ]] && echo "      signing: ${a_sign} official-only root META-INF signature file(s)"
if [[ $c_stamp -gt 0 ]]; then
  if [[ ! -e /tmp/b/stamp-cert-sha256 && "$(stat -c%s /tmp/o/stamp-cert-sha256 2>/dev/null)" == "32" ]] && grep -q 'Verified for SourceStamp: true' <<<"$("$BT/apksigner" verify --verbose "$o" 2>/dev/null)"; then
    a_stamp=$c_stamp; echo "      stamp: official-only stamp-cert-sha256, apksigner SourceStamp OK"
  else echo "      stamp: NOT EARNED -> material"; fi
fi
if [[ $c_mani -gt 0 ]]; then
  "$AAPT2" dump xmltree --file AndroidManifest.xml "$o" > /tmp/mo.txt 2>/dev/null && "$AAPT2" dump xmltree --file AndroidManifest.xml "$b" > /tmp/mb.txt 2>/dev/null \
    && [[ -s /tmp/mo.txt && -s /tmp/mb.txt ]] || { echo "      manifest: NOT EARNED (aapt2 dump failed) -> material"; : > /tmp/mo.txt; echo x > /tmp/mb.txt; }
  d="$(diff /tmp/mo.txt /tmp/mb.txt)"; printf '%s\n' "$d" | python3 /ctx/mask.py filter > "$out/diff_manifest_${tag}.txt"
  left="$(printf '%s\n' "$d" | grep '^<' | sed 's/^< *//')"
  # Each name must be followed by its value. diff may shift the "E:" lines, so those are counted.
  bad="$(printf '%s\n' "$left" | awk '
    /^E: meta-data/ { e++; next }
    !w && /android:name\(0x[0-9a-f]+\)="com\.android\.stamp\.source"/ { w="src"; n++; next }
    !w && /android:name\(0x[0-9a-f]+\)="com\.android\.stamp\.type"/ { w="typ"; n++; next }
    !w && /android:name\(0x[0-9a-f]+\)="com\.android\.vending\.derived\.apk\.id"/ { w="id"; n++; next }
    w=="src" && /android:value\(0x[0-9a-f]+\)="https:\/\/play\.google\.com\/store"/ { w=""; next }
    w=="typ" && /android:value\(0x[0-9a-f]+\)="STAMP_TYPE_(DISTRIBUTION|STANDALONE)_APK"/ { w=""; next }
    w=="id" && /android:value\(0x[0-9a-f]+\)=[0-9]+$/ { w=""; next }
    NF { print }
    END { if (w != "" || e != n) print "unpaired meta-data" }')"
  if grep -q '^>' <<< "$d" || [[ -z "$(printf '%s' "$left" | tr -d '[:space:]')" || -n "$(printf '%s' "$bad" | tr -d '[:space:]')" ]]; then
    echo "      manifest: NOT EARNED -> material (diff_manifest_${tag}.txt)"
  else a_mani=$c_mani; echo "      manifest: only Google Play's meta-data added"; fi
fi
if [[ $c_arsc -gt 0 ]]; then
  if rm -rf /tmp/do /tmp/db && $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/do "$o" >/dev/null 2>&1 \
     && $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/db "$b" >/dev/null 2>&1 && [[ -d /tmp/do/res && -d /tmp/db/res ]]; then
    rd="$(diff -r /tmp/do/res /tmp/db/res)"; rdrc=$?; printf '%s\n' "$rd" | python3 /ctx/mask.py filter > "$out/diff_resources_decoded_${tag}.txt"
    if (( rdrc == 0 )); then a_arsc=$c_arsc; echo "      arsc: apktool-decoded res/ IDENTICAL"
    elif (( rdrc > 1 )); then echo "      arsc: NOT EARNED (decoded diff failed, rc $rdrc) -> material"
    else echo "      arsc: decoded res/ differs -> material (diff_resources_decoded_${tag}.txt)"; fi
  else echo "      arsc: NOT EARNED (apktool decode failed) -> material"; fi
fi
acc=$((a_sign+a_stamp+a_mani+a_arsc)); un=$((n-acc)); (( un >= 0 )) || { echo "FATAL: accepted ${acc} > raw ${n}"; exit 3; }
echo "TOTALS ${n} ${acc} ${un}" > "$out/summary_${tag}.txt"
echo "  raw ${n}, accepted ${acc}, unaccounted ${un}  (full list: diff_${tag}.txt)"
printf '%s\n' "$raw" | grep -v '^$' | head -n "$preview" | cut -c1-200 | sed 's/^/    /'
CMP_END

tot_raw=0; tot_acc=0; tot_un=0; pair_notes=""; files_lines=""; shown=0
for p in "${PAIRS[@]}"; do
  o="${p%%|*}"; b="${p#*|}"; tag="$(basename "${o%.*}")"
  echo; echo "-- $(basename "$o") <-> ${b:+$(basename "$b")} --"
  if [[ -z "$b" ]]; then
    tot_un=$((tot_un+1)); tot_raw=$((tot_raw+1)); pair_notes+="${tag}: no built counterpart (1 unaccounted); "
    files_lines+="$(basename "$o") - ${tag} - none - 0 (DOESN'T MATCH)"$'\n'; continue
  fi
  bg "${CMP}/${tag}.log" crun cmp --network none -v "${o}:/official.apk:ro" -v "${b}:/built.apk:ro" -v "${CMP}:/out" \
    -v "${PRIV}:/private:ro" -v "${BLD}/native-libs.txt:/libs.txt:ro" \
    "$IMG0" bash -c 'bash /ctx/compare.sh "$@" 2>&1 | python3 /ctx/mask.py filter' _ "$tag" "$((5-shown))" || true   # the summary decides
  ! grep -qE 'NOT EARNED \([a-z0-9 ]+ failed' "${CMP}/${tag}.log" || nov "A tool failed (see comparison/${tag}.log)."
  read -r _ r a u 2>/dev/null < "${CMP}/summary_${tag}.txt" || nov "The comparison did not finish (see comparison/${tag}.log)."
  [[ "$r $a $u" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || nov "The comparison of ${tag} is incomplete."
  shown=$(( shown+r < 5 ? shown+r : 5 ))
  tot_raw=$((tot_raw+r)); tot_acc=$((tot_acc+a)); tot_un=$((tot_un+u)); pair_notes+="${tag}: raw ${r}, accepted ${a}, unaccounted ${u}; "
  files_lines+="$(basename "$o") - ${tag} - $(ws_sha256 "$b") - $([[ "$u" -eq 0 ]] && echo '1 (MATCHES)' || echo "0 (DOESN'T MATCH)")"$'\n'
done

libs_of() { cat "${CMP}"/native_*.txt 2>/dev/null | awk -F'|' -v p="$1" 'index($2, p) == 1 {sub(/^.*lib\//, "", $1); printf "%s%s", s, $1; s = ", "} END {if (!s) printf "none"}'; }
ready="$(awk -F'|' '$2 != "built here" {sub(/^.*\//, "", $1); k = $1 " (" $3 ")"; if (!s[k]++) {printf "%s%s", c, k; c = ", "}}' "${BLD}/native-libs.txt")"
if [[ "$tot_un" -eq 0 ]]; then verdict="reproducible"; rc=0; head_line="BUILDS MATCH BINARIES"
else verdict="not_reproducible"; rc=1; head_line="BUILDS DO NOT MATCH BINARIES"; fi
totals="Totals: raw ${tot_raw}, accepted ${tot_acc}, unaccounted ${tot_un}"
sdk="The web part's wallet SDK holds the keys, is ready-made and was not rebuilt by us: $(cat "${BLD}/sdk.txt")."
notes="${APP_ID} ${vname} (versionCode ${vcode}; ${what}), built with the developer's CI steps, tool versions and paths.
${sdk}
${revs}.
Official ${main} SHA-256 ${app_hash}, signer ${signer}: ${sign_note}.
Read from the official app, so a match proves nothing about them: the Breez API key and the versionCode.
${pair_notes%; }.
${totals}.
${pairip:+Google Play's automatic protection (PairIP) is in ${pairip}. Google adds that code after the developer's build; it counts as a difference.
}Differing native libraries built from source here: $(libs_of built). Differing ready-made ones: $(libs_of ready). Missing in ours: $(libs_of not).
Ready-made native and WebAssembly files, not rebuilt: ${ready:-none}.
Ready-made packages that touch keys, not rebuilt: $(sed 's/|.*//' "${BLD}/key-parts.txt" | grep -v ': not used$' | paste -sd';' | sed 's/;/; /g').
Libraries committed in the source: $(paste -sd';' "${BLD}/committed-libs.txt" | sed 's/^$/none/')."
printf '%s\n' "$notes" > "${META}/notes.txt"
check_key

ws_section "Result"
ws_write_yaml "$verdict" "$notes"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
${files_lines}${totals}

${sdk}

${revision_block}"
echo
echo "Hash legend: appHash = SHA-256 of the official ${main} (publish this one). Hashes in the Diff lines: our unsigned files."
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Do not upload ${BLD}: our files hold the API key."
echo "All differences: ${CMP}/diff_*.txt"
exit "$rc"
