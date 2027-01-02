#!/usr/bin/env bash
# unstoppablewallet-v0.6.10_build.sh - Unstoppable Wallet (io.horizontalsystems.bankwallet) Android reproducible build verification
# Version:          v0.6.10
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2027-01-02
# Organization:     WalletScrutiny.com
# App ID:           io.horizontalsystems.bankwallet
# Project:          https://github.com/horizontalsystems/unstoppable-wallet-android
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK(s); in a container, clone tag <versionName>, build every Horizontal Systems
#   dependency at the commit the version catalog pins (zodl Zcash SDK fork, Rust, from 0.53.4; an AAR
#   unlike the wallet's pin is not_reproducible) into mavenLocal; no verdict if one still comes from JitPack.
#   Build and compare every ZIP entry: Play split set split by split (bundleBaseRelease + bundletool);
#   GitHub APK (google_play: assembleBaseRelease, github: assembleFdroidRelease); no --binary: both.
#   Trusted, not rebuilt, listed with sha256: the ready-made files committed in the kits (Monero, Zano, Boost,
#   OpenSSL, libsodium, Dash BLS classes). ws-rb-core (#1023), build-lock (#1000).
# Changelog: script-notes/android/io.horizontalsystems.bankwallet/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="unstoppablewallet-v0.6.10_build.sh"
SCRIPT_VERSION="v0.6.10"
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
# A1: downloads run curl in a pinned container; GITHUB_TOKEN on stdin, GitHub only.
CURL_IMG="docker.io/curlimages/curl@sha256:935d9100e9ba842cdb060de42472c7ca90cfe9a7c96e4dacb55e79e560b3ff40"
ws_dl() {  # ws_dl URL OUT: 0 when downloaded
  local e h=""; local -a c
  [[ -n "${GITHUB_TOKEN:-}" && "$1" =~ ^https://(api\.)?github\.com/ ]] && h="Authorization: Bearer ${GITHUB_TOKEN}"
  for e in podman docker; do
    [[ -z "${WS_ENGINE:-}" || "$WS_ENGINE" == "$e" ]] && command -v "$e" >/dev/null 2>&1 || continue
    c=("$e"); [[ "$e" != podman ]] || c+=(--cgroup-manager=cgroupfs)
    printf '%s\n' "$h" | "${c[@]}" run --rm -i --entrypoint curl "$CURL_IMG" -fsSL --retry 3 --max-time 1800 ${h:+-H @-} "$1" > "$2" && return 0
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

APP_ID="io.horizontalsystems.bankwallet"
UPSTREAM_SIGNER="c1899493e440489178b8748851b72cbed50c282aaa8c03ae236a4652f8c4f27b"   # GitHub + Play releases
GHR="https://github.com/horizontalsystems/unstoppable-wallet-android"
API="${GHR/github.com/api.github.com/repos}"
# ws-buildlock 0.5.3 (#1000).
BUILDLOCK_REV="7bbfddeced309af0ceef550c7b7254df2ad19bec"
BUILDLOCK_SHA256="8e5e50a4aea6d1b2db3399528151b92cb5573c9abdbe41fcd079dfb9759cedfd"

VERSION="" BINARY="" ARCH="" MODE="" W="" COMMIT="" SIG="" BLF="" BG_PID="" ZODL="" DEVICE_SDK="${WS_DEVICE_SDK:-36}"
declare -a FLAVORS=() HASHES=()
declare -A LABEL=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }   # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk|--version|--arch|--type|--device-sdk) ws_require_value "$1" "${2:-}"
      case "$1" in --version) VERSION="${2#v}" ;; --arch) ARCH="$2" ;; --device-sdk) DEVICE_SDK="$2" ;; --type) ;; *) BINARY="$2" ;; esac
      shift 2 ;;
    -h|--help) echo "Usage: ${SCRIPT_NAME} [--binary <split-dir|apk>] [--version <v>] [--arch <abi>] [--type <t>] [--device-sdk <api>]"; exit 0 ;;
    *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
[[ -z "$BINARY" || -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || inv "Unsupported version string: ${VERSION}"
[[ "$DEVICE_SDK" =~ ^[0-9]+$ ]] && (( DEVICE_SDK >= 21 && DEVICE_SDK <= 99 )) || inv "Invalid --device-sdk (21-99): ${DEVICE_SDK}"
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|universal) ;; *) inv "Unsupported --arch ${ARCH} (the app ships arm64-v8a and armeabi-v7a)" ;; esac

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
ws_workspace unstoppable "${VERSION:-apk}"; W="$WS_WORKDIR"
mkdir -p "$W"/{official,built,cmp,ctx,gradle,wallet,build-lock}
IMG="localhost/ws-unstoppable:${WS_RUN_ID}"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
# bg_wait CMD...: CMD in its own process group, so a stop ends all of it (image build included).
bg_wait() { local rc=0; set -m; "$@" & BG_PID=$!; set +m; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
# At exit (WS_KEEP=1 keeps all): this run's containers, then the wallet tree and Gradle home (~15 GB).
ws_cleanup_hook() {
  local x
  [[ -z "$BG_PID" ]] || { kill -TERM -- "-$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  big_rm || { ws_hand_back; big_rm; } || ws_warn "Could not remove ${W}/wallet and ${W}/gradle."
}
big_rm() { chmod -R u+w -- "${W}/wallet" "${W}/gradle" 2>/dev/null; rm -rf -- "${W}/wallet" "${W}/gradle" 2>/dev/null; }
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bg_wait bash -c 'trap "" TTOU; l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" || rc=$?
  return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container (removed at exit) through logged
  local n="unstoppable-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" "$@"
}
gh_assets() {  # gh_assets RELEASE_JSON: "<sha256> <name>" per asset with a published digest
  tr -d ' \n' < "$1" | sed 's/{"url":"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | sed -nE 's/.*"name":"([^"]+)".*"digest":"sha256:([0-9a-f]{64})".*/\2 \1/p'
}

ws_section "BUILD IMAGE"
cat > "$W/ctx/Dockerfile" <<'DOCKERFILE_P3'
# ubuntu:24.04 by digest, pinned 2026-10-07
FROM docker.io/library/ubuntu@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55
ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    openjdk-8-jdk-headless openjdk-17-jdk-headless \
    git unzip wget ca-certificates cmake python3 build-essential && \
  rm -rf /var/lib/apt/lists/*

ENV ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk
ENV PATH="${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools:${PATH}"

RUN mkdir -p ${ANDROID_HOME}/cmdline-tools && \
  cd ${ANDROID_HOME}/cmdline-tools && \
  wget -q https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip \
-O t.zip && \
  unzip t.zip && rm t.zip && mv cmdline-tools latest

RUN yes | sdkmanager --licenses && \
  sdkmanager \
    "platforms;android-33" "platforms;android-34" "platforms;android-35" "platforms;android-36" "platforms;android-37.0" \
    "build-tools;30.0.3" "build-tools;34.0.0" "build-tools;35.0.0" "build-tools;36.0.0" \
    "ndk;23.1.7779620" "ndk;25.1.8937393" "ndk;27.0.12077973" "ndk;29.0.14033849" "cmake;3.22.1"

ADD https://github.com/google/bundletool/releases/download/1.17.2/bundletool-all-1.17.2.jar /opt/bundletool.jar
ADD https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar /opt/apktool.jar
RUN echo "2d4ad908faea64047c1cc9cb747e6aa667c6ab192e09607bd16b67246a8cd6ae  /opt/bundletool.jar" | sha256sum -c - && \
  echo "dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423  /opt/apktool.jar" | sha256sum -c -

# rustup for zodl; JitPack paths
ENV CARGO_HOME=/home/jitpack/.cargo RUSTUP_HOME=/home/jitpack/.rustup
RUN cd /tmp && wget -q https://static.rust-lang.org/rustup/archive/1.29.4/x86_64-unknown-linux-gnu/rustup-init && \
  echo "dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13  rustup-init" | sha256sum -c - && \
  chmod +x rustup-init && ./rustup-init -y --no-modify-path --profile minimal --default-toolchain none && rm rustup-init

WORKDIR /build
DOCKERFILE_P3
ba=(); [[ "$WS_ENGINE" != podman ]] || ba=(--layers=false)
ws_track_image "$IMG"
logged "$W/image.log" "${CTR[@]}" build "${ba[@]}" -t "$IMG" "$W/ctx" || nov "Build image failed (network, mirror or registry). Log: $W/image.log"

read -r -d '' PROBE_SH <<'EOF' || true
A=/opt/android-sdk/build-tools/36.0.0
b="$($A/aapt2 dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | head -n1)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^native-code: //p' | tr -d "'" | tr ' ' ',')"
# "Signer #1" or rotated SDK-range labels; SourceStamp excluded.
s="$($A/apksigner verify --verbose --print-certs "$1" 2>/dev/null | sed -nE '/^Signer( #[0-9]+| \(minSdkVersion=[^)]*\)) certificate SHA-256 digest:/{s/.*digest: //;p;}' | sort -u | paste -sd, -)"
u=0; unzip -l "$1" 2>/dev/null | grep -qE ' (res/xml/splits0\.xml|stamp-cert-sha256)$' && u=1
echo "${n}|$(g versionName)|$(g versionCode)|$(g split)|${abi}|${s}|${u}"
EOF
probe() {  # probe APK: pkg|versionName|versionCode|split|ABIs|signer|universal
  local out
  out="$(ws_ctr run --rm -v "$(dirname "$1"):/a:ro" "$IMG" sh -c "$PROBE_SH" sh "/a/${1##*/}")" \
    && out="$(printf '%s\n' "$out" | tail -n1)" && [[ "$out" == *'|'*'|'*'|'*'|'*'|'*'|'* ]] \
    || nov "Could not run the APK probe on ${1##*/}."
  printf '%s\n' "$out"
}

ws_section "OFFICIAL APK(S)"
if [[ -z "$BINARY" ]]; then
  MODE=fat
  fetch "$API/releases/tags/$VERSION" "$W/release.json"
  for fl in base fdroid; do
    a=github; [[ "$fl" == fdroid ]] || a=google_play; a="unstoppable_wallet_${a}_${VERSION}.apk"
    want="$(gh_assets "$W/release.json" | awk -v n="$a" '$2==n{print $1}')"
    [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "Release ${VERSION} publishes no sha256 for ${a}."
    mkdir -p "$W/official/$fl"
    fetch "$GHR/releases/download/$VERSION/$a" "$W/official/$fl/official.apk" "$want"
    FLAVORS+=("$fl") HASHES+=("$want"); LABEL[$fl]="$a (matches GitHub's sha256)"
  done
elif [[ -d "$BINARY" ]]; then
  MODE=splits FLAVORS=(base); mkdir -p "$W/official/base"
  for f in "$BINARY"/*.apk; do
    b="${f##*/}"; [[ "$b" == base.apk || "$b" == split_config.*.apk ]] || inv "Unexpected APK in the split directory: $b"
    cp -- "$f" "$W/official/base/" || nov "Could not copy $f"
  done
  [[ -f "$W/official/base/base.apk" ]] || inv "Split directory without base.apk: $BINARY"
  [[ -n "$(ls "$W/official/base"/split_config.{arm64_v8a,armeabi_v7a,x86_64,x86}.apk 2>/dev/null)" ]] || inv "Split directory has no ABI split; pass the whole device-pulled set"
  [[ -z "$ARCH" ]] || [[ -f "$W/official/base/split_config.${ARCH//-/_}.apk" ]] || inv "--arch $ARCH but the split set has no split_config.${ARCH//-/_}.apk"
  LABEL[base]="Google Play split set ($(ls "$W/official/base" | wc -l) APKs)"
else
  MODE=fat FLAVORS=(x); mkdir -p "$W/official/x"; cp -- "$BINARY" "$W/official/x/official.apk" || nov "Could not copy $BINARY"
fi

LEAD="$W/official/${FLAVORS[0]}/official.apk"; [[ "$MODE" == fat ]] || LEAD="$W/official/base/base.apk"
pl="$(probe "$LEAD")" || exit 1
IFS='|' read -r PKG VNAME VCODE SPLIT ABIS SIGNER UNIV <<< "$pl"
[[ "$PKG" == "$APP_ID" ]] || inv "APK app ID is ${PKG:-unreadable}, not ${APP_ID}"
[[ -n "$SIGNER" ]] || inv "${LEAD##*/}: no valid APK signature"
if [[ "$MODE" == fat ]]; then
  [[ -z "$SPLIT" ]] || inv "Single APK is the config split '${SPLIT}'; pass the whole split directory"
  [[ -n "$ABIS" ]] || inv "Single APK has no native libraries (a lone Play base.apk); pass the whole split directory"
  [[ -z "$ARCH" || "$ARCH" == universal || ",$ABIS," == *",$ARCH,"* ]] || inv "--arch ${ARCH} but the APK holds ${ABIS}"
fi
[[ "$VNAME" =~ ^[0-9.]+$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read versionName/versionCode from ${LEAD##*/}"
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} but the APK is ${VNAME}"
VERSION="$VNAME" APP_HASH="$(ws_sha256 "$LEAD")"
if [[ "${#FLAVORS[@]}" -eq 2 ]]; then
  pl="$(probe "$W/official/fdroid/official.apk")" || exit 1
  IFS='|' read -r p2 v2 c2 _ _ s2 _ <<< "$pl"
  [[ "$p2|$v2|$c2|$s2" == "$PKG|$VNAME|$VCODE|$SIGNER" ]] || nov "The two GitHub APKs differ in app ID, version or signer"
fi
if [[ "${FLAVORS[0]}" == x ]]; then
  ga=""; ws_dl "$API/releases/tags/$VERSION" "$W/release.json" && ga="$(gh_assets "$W/release.json" | awk -v h="$APP_HASH" '$1==h{print $2; exit}')"
  case "$ga" in
    *_google_play_*) fl=base ;;
    *_github_*)      fl=fdroid ;;
    "") [[ "$UNIV" != 1 ]] || inv "Single APK is a bundletool universal APK, not a GitHub release asset; pass the Play split directory"
        [[ "$SIGNER" == "$UPSTREAM_SIGNER" ]] || inv "APK is neither a GitHub release asset nor upstream-signed (signer ${SIGNER}; F-Droid build? use unstoppablefdroid)"
        fl=auto ;;
    *) inv "Unrecognised GitHub release asset (neither google_play nor github): ${ga}" ;;
  esac
  mv "$W/official/x" "$W/official/$fl"; FLAVORS=("$fl")
  LABEL[$fl]="${ga:+$ga (sha256 matches GitHub)}"; LABEL[$fl]="${LABEL[$fl]:-upstream-signed APK, not a GitHub asset; flavor from its DEX}"
fi
ws_ok "${VERSION} (${VCODE}), ${MODE}, signer ${SIGNER}, ABIs ${ABIS:-in splits}: ${FLAVORS[*]}"

ws_section "SOURCE BUILD (tag ${VERSION}; every Horizontal Systems dependency from source; about 2 h)"
sed "s/__WALLET_VERSION__/${VERSION}/g" > "$W/ctx/build.sh" <<'BUILD_SCRIPT_END'
#!/bin/bash
set -euxo pipefail

GH="https://github.com/horizontalsystems"
ORIG_PATH="$PATH"
step() { echo; echo "=== Step $* === $(date)"; }

# C11: Gradle's published wrapper jars in wallet 0.49.0-1.0's repos; others: checked on Gradle's site
WRAPPERS="e996d452d2645e70c01c11143ca2d3742734a28da2bf61f25c82bdc288c9e637 3dc39ad650d40f6c029bd8ff605c6d95865d657dbfdeacdb079db0ddfffedf9f
381dff8aa434499aa93bc25572b049c8c586a67faff2c02f375e4f23e17e49de e55e7e47a79e04c26363805b31e2f40b7a9cc89ea12113be7de750a3b2cede85
d3b261c2820e9e3d8d639ed084900f11f4a86050a8f83342ade7b6bc9b0d2bdd 33ad4583fd7ee156f533778736fa1b4940bd83b433934d1cc4e9f608e99a6a89
81a82aaea5abcc8ff68b3dfcb58b3c3c429378efd98e7433460610fecd7ae45f"
ready_made() (  # ready_made DIR: check its wrapper, list its committed libraries (the app's ABIs): repo, commit, path, sha256
  { set +x; } 2>/dev/null
  cd "$1"; r=$(basename "$(git remote get-url origin)" .git) c=$(git rev-parse HEAD)
  git ls-files --recurse-submodules | awk '/\.(aar|jar|so|a|dll|dylib|klib)$/ && !/\/x86(_64)?\//' | xargs -rd '\n' sha256sum | while read -r h f; do
    if [[ "$f" == *gradle-wrapper.jar ]]; then
      v=$(sed -n 's/^distributionUrl=.*gradle-\([0-9.]*[0-9]\)-.*/\1/p' "${f%jar}properties")
      grep -qF "$h" <<< "$WRAPPERS" || [[ "$h" == "$(wget -qO- "https://services.gradle.org/distributions/gradle-$v-wrapper.jar.sha256")" ]] \
        || { echo "ERROR: $r: $f ($h) is not as Gradle published, or no checksum for $v"; exit 70; }
      echo "$r: $f $h: published by Gradle"
    else printf '%s\t%s\t%s\t%s\n' "$r" "$c" "$f" "$h" >> /output/ready-made-libraries.tsv; fi
  done
)

clone_at_commit() {  # URL COMMIT DIR
  git clone "$1" "$3" || exit 10
  git -C "$3" checkout "$2" || exit 11
  git -C "$3" submodule update --init --recursive || exit 10
  ready_made "$3"
}
# clones REPO:COMMIT...: into /build/deps; no commit: not used
clones() { local d; for d; do [[ -z "${d#*:}" ]] || clone_at_commit "$GH/${d%%:*}.git" "${d#*:}" "/build/deps/${d%%:*}"; done; }

hs_version() {
  local toml="/build/wallet/gradle/libs.versions.toml" ref
  ref=$(grep -E "module\s*=\s*\"com\.github\.horizontalsystems[:.]$1\"" "$toml" \
      | sed -E 's/.*version\.ref\s*=\s*"([^"]+)".*/\1/' | head -1 || true)
  [[ -n "$ref" ]] || return 0
  grep -E "^\s*${ref}\s*=" "$toml" | sed -E 's/.*=\s*"([^"]+)".*/\1/' | head -1 || true
}

# ensure_pub <gradle> <artifactId> <version> [sv]: release publication at <version>; sv = AGP 8 singleVariant
ensure_pub() {
  local g="$1" a="$2" v="$3"
  grep -qF "maven-publish" "$g" || sed -i "/plugins {/a\\    id 'maven-publish'" "$g"
  [[ "${4:-}" == sv ]] && { grep -qF "singleVariant('release')" "$g" || sed -i "/^android {/a\\    publishing { singleVariant('release') }" "$g"; }
  if grep -qF "release(MavenPublication)" "$g"; then
    sed -i "/artifactId = '$a'/{n;s/version = '[^']*'/version = '$v'/;}" "$g"
  else
    printf "\nafterEvaluate {\n publishing {\n  publications {\n   release(MavenPublication) {\n    from components.release\n    groupId = 'com.github.horizontalsystems'\n    artifactId = '%s'\n    version = '%s'\n   }\n  }\n }\n}\n" "$a" "$v" >> "$g"
  fi
  grep -qF "version = '$v'" "$g" || { echo "ERROR: $a publication version not set to $v"; exit 1; }
}

# pubc FILE GROUP VERSION [ARTIFACT]: coordinates after "from components.release"
pubc() { local a=""; [[ -z "${4:-}" ]] || a="\\n artifactId = \\\"$4\\\""; sed -i "s/from components.release/&\\n groupId = \\\"$2\\\"$a\\n version = \\\"$3\\\"/" "$1"; }

pin_hd() { sed -i -E "s/(com\\.github\\.horizontalsystems:hd-wallet-kit-android:)[^\"']+/\\1$HD_WALLET_VER/g" "$1"; }
# local_hd <module gradle>: mavenLocal before JitPack; pin hd-wallet
local_hd() { sed -i '/maven.*jitpack/i\        mavenLocal()' settings.gradle; pin_hd "$1"; }

kit() { step "$1: $2"; cd "/build/deps/$2"; }   # kit STEP REPO
pubm() { ./gradlew ":$1:publishToMavenLocal" --no-daemon; }   # pubm MODULE

require_nonempty() { [[ -n "$2" ]] || { echo "ERROR: Could not derive $1 from wallet dependencies"; exit 1; }; }

create_root_pom() {  # ARTIFACT VERSION MODULE...: pom-only root over the modules
  local g=com.github.horizontalsystems a="$1" v="$2" d m; shift 2
  d="$HOME/.m2/repository/${g//./\/}/$a/$v"; mkdir -p "$d" /tmp/ej/META-INF
  { printf '<?xml version="1.0" encoding="UTF-8"?>\n<project xmlns="http://maven.apache.org/POM/4.0.0">\n<modelVersion>4.0.0</modelVersion>\n<groupId>%s</groupId><artifactId>%s</artifactId><version>%s</version><packaging>pom</packaging>\n<dependencies>\n' "$g" "$a" "$v"
    for m in "$@"; do printf '<dependency><groupId>%s</groupId><artifactId>%s</artifactId><version>%s</version><scope>compile</scope></dependency>\n' "$g.$a" "$m" "$v"; done
    printf '</dependencies>\n</project>\n'; } > "$d/$a-$v.pom"
  echo "Manifest-Version: 1.0" > /tmp/ej/META-INF/MANIFEST.MF
  jar cfm "$d/$a-$v.jar" /tmp/ej/META-INF/MANIFEST.MF -C /tmp/ej META-INF
}

step "1: Clone all repos"

git clone --depth 1 --branch __WALLET_VERSION__ "$GH/unstoppable-wallet-android.git" /build/wallet || exit 10
git config --global safe.directory '*'
ready_made /build/wallet
WS_FLAVOR="${WS_FLAVOR:-base}"
if [[ "$WS_FLAVOR" == auto ]]; then
  key() { sed -nE "s/.*uswapApiKey$1 *= *\"([^\"]+)\".*/\1/p" /build/wallet/app/build.gradle.kts | head -1; }
  kb=$(key Android) kf=$(key Fdroid)
  mkdir -p /tmp/dx && unzip -qo -j /official/*.apk 'classes*.dex' -d /tmp/dx
  hb=0; hf=0
  [[ -n "$kb" ]] && hb=$(cat /tmp/dx/*.dex | grep -ac "$kb" || true)
  [[ -n "$kf" ]] && hf=$(cat /tmp/dx/*.dex | grep -ac "$kf" || true)
  if   (( hb > 0 && hf == 0 )); then WS_FLAVOR=base
  elif (( hf > 0 && hb == 0 )); then WS_FLAVOR=fdroid
  else echo "ERROR: flavor undetermined (DEX hits: base key $hb, fdroid key $hf)"; exit 64; fi
  echo "Flavor by BuildConfig USWAP key literal in the official DEX: $WS_FLAVOR (base $hb, fdroid $hf)"
fi
echo "$WS_FLAVOR" > /output/flavor.txt
grep -qs zano-kit-android /build/wallet/gradle/libs.versions.toml || { echo "ERROR: no zano-kit in gradle/libs.versions.toml (wallet < 0.49.0 is not supported)"; exit 1; }
src_vn=$(sed -nE 's/^\s*versionName = "([^"]+)".*/\1/p' /build/wallet/app/build.gradle.kts | head -1)
src_vc=$(sed -nE 's/^\s*versionCode = ([0-9]+).*/\1/p' /build/wallet/app/build.gradle.kts | head -1)
echo "Tag __WALLET_VERSION__ source: versionName=$src_vn versionCode=$src_vc | official APK: ${WS_VERSION_NAME:-?} / ${WS_VERSION_CODE:-?}"
[[ "$src_vn" == "${WS_VERSION_NAME:-}" && "$src_vc" == "${WS_VERSION_CODE:-}" ]] || { echo "ERROR: tag __WALLET_VERSION__ does not describe the official APK"; exit 65; }

compile_sdk=$(sed -nE 's/^[[:space:]]*compileSdk[[:space:]]*=[[:space:]]*"([0-9]+)".*/\1/p' \
  /build/wallet/gradle/libs.versions.toml | head -1)
require_nonempty "compileSdk" "$compile_sdk"
P=$ANDROID_HOME/platforms/android-$compile_sdk
[[ -d "$P" || -d "$P.0" ]] || { echo "ERROR: compileSdk $compile_sdk is not installed"; exit 1; }

# optional: hd-wallet (else from a kit), thorchain, xrp >= 0.52.0, near >= 0.53.0, zodl >= 0.53.4
for kv in MONERO:monero-kit-android STELLAR:stellar-kit-android TON:ton-kit-android BITCOIN:bitcoin-kit-android \
  ETHEREUM:ethereum-kit-android FEERATE:blockchain-fee-rate-kit-android MARKET:market-kit-android SOLANA:solana-kit-android \
  TRON:tron-kit-android ZANO:zano-kit-android HD_WALLET:hd-wallet-kit-android THORCHAIN:thorchain-kit-android XRP:xrp-android \
  NEAR:near-android-kit ZODL:zodl-android-wallet-sdk:zcash-android-sdk; do
  printf -v "${kv%%:*}_VER" %s "$(hs_version "${kv#*:}")"
done

for k in MONERO STELLAR TON BITCOIN ETHEREUM FEERATE MARKET SOLANA TRON ZANO; do v=${k}_VER; require_nonempty "$v" "${!v}"; done
echo "HS versions from the wallet's version catalog (empty: not used, or hd-wallet from a kit):"; set | grep -E '^[A-Z_]+_VER='

clones ton-kit-android:$TON_VER stellar-kit-android:$STELLAR_VER market-kit-android:$MARKET_VER blockchain-fee-rate-kit-android:$FEERATE_VER solana-kit-android:$SOLANA_VER zano-kit-android:$ZANO_VER
if [[ -n "$ZODL_VER" ]]; then   # recipe: its jitpack.yml
  step "1z: zodl-android-wallet-sdk"
  clone_at_commit "$GH/zodl-android-wallet-sdk.git" "$ZODL_VER" /home/jitpack/build
  cd /home/jitpack/build; cat jitpack.yml
  export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 CARGO_NET_GIT_FETCH_WITH_CLI=true
  export PATH="$CARGO_HOME/bin:$JAVA_HOME/bin:$ORIG_PATH"
  rustup toolchain install; echo rust.pythonCommand=python3 >> local.properties
  ZP=(-PLIBRARY_VERSION="$ZODL_VER" -PIS_SNAPSHOT=false --no-daemon)
  for t in Arm Arm64; do ./gradlew ":backend-lib:cargoBuild$t" "${ZP[@]}"; rm -rf backend-lib/target/*-linux-android*; done
  ./gradlew publishToMavenLocal "${ZP[@]}" -x cargoBuildArm -x cargoBuildArm64 -x cargoBuildX86 -x cargoBuildX86_64
  Z=~/.m2/repository/com/github/horizontalsystems/zodl-android-wallet-sdk; mkdir -p "$Z"
  cp -r ~/.m2/repository/com/zodl/android/* "$Z/"   # JitPack coords
  sed -i 's/com\.zodl\.android/com.github.horizontalsystems.zodl-android-wallet-sdk/g' "$Z"/*/*/*.{pom,module}
  # wallet pins JitPack's .module (we can't match) and AARs (must match: C11, else not_reproducible)
  VM=/build/wallet/gradle/verification-metadata.xml; : > /output/zodl-aar.txt
  [[ ! -f "$VM" ]] || for f in "$Z"/*/*/*.module; do sed -i "/\"${f##*/}\"/{n;s/\"[0-9a-f]\{64\}\"/\"$(sha256sum "$f"|cut -c1-64)\"/}" "$VM"; done
  for f in "$Z"/*/*/*.aar; do
    p=$(grep -A1 "\"${f##*/}\"" "$VM" 2>/dev/null | grep -oE '[0-9a-f]{64}' | head -1 || true); h=$(sha256sum "$f" | cut -c1-64); t=MATCH
    [[ -n "$p" ]] || t=NOPIN; [[ -z "$p" || "$p" == "$h" ]] || t=DIFFER
    echo "$t ${f##*/} pinned ${p:-none} rebuilt $h" | tee -a /output/zodl-aar.txt
  done
  [[ -s /output/zodl-aar.txt ]] || { echo "ERROR: the zodl build published no AAR"; exit 1; }
  ! grep -q '^DIFFER' /output/zodl-aar.txt || exit 67
  cd /; mv /home/jitpack/build /build/deps/zodl-android-wallet-sdk
fi

clone_at_commit "$GH/bitcoin-kit-android.git" "$BITCOIN_VER" /home/jitpack/build
clones ethereum-kit-android:$ETHEREUM_VER tron-kit-android:$TRON_VER monero-kit-android:$MONERO_VER thorchain-kit-android:$THORCHAIN_VER xrp-kit-android:$XRP_VER near-android-kit:$NEAR_VER

for g in /home/jitpack/build/bitcoincore/build.gradle /build/deps/tron-kit-android/tronkit/build.gradle; do
  [[ -z "$HD_WALLET_VER" ]] || break
  HD_WALLET_VER=$(grep -Eo "com\\.github\\.horizontalsystems:hd-wallet-kit-android:[^\"']+" "$g" 2>/dev/null | head -1 | sed -E 's/.*:hd-wallet-kit-android://' || true)
done
require_nonempty "hd-wallet-kit-android version" "$HD_WALLET_VER"
echo "  hd-wallet-kit-android (resolved direct or dependency pin): $HD_WALLET_VER"
clone_at_commit "$GH/hd-wallet-kit-android.git" "$HD_WALLET_VER" /build/deps/hd-wallet-kit-android

step "2: hd-wallet-kit-android (Java 8)"
export JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64
export PATH="$JAVA_HOME/bin:$ORIG_PATH"

cd /build/deps/hd-wallet-kit-android
sed -i "s/version '1.0.0'/version '$HD_WALLET_VER'/" build.gradle
./gradlew install --no-daemon
ls -la ~/.m2/repository/com/github/horizontalsystems/hd-wallet-kit-android/"$HD_WALLET_VER"/

step "3: Switch to JDK 17"
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
export PATH="$JAVA_HOME/bin:$ORIG_PATH"
java -version

kit 4a ton-kit-android
pubc tonkit/build.gradle com.github.horizontalsystems "$TON_VER" ton-kit-android
pubm tonkit

if [[ -n "$THORCHAIN_VER" ]]; then
  kit 4b thorchain-kit-android
  local_hd thorchainkit/build.gradle
  if grep -qF "artifactId = 'thorchain-kit-android'" thorchainkit/build.gradle; then
    sed -i "/artifactId = 'thorchain-kit-android'/{n;s/version = '[^']*'/version = '$THORCHAIN_VER'/;}" thorchainkit/build.gradle
  else pubc thorchainkit/build.gradle com.github.horizontalsystems "$THORCHAIN_VER" thorchain-kit-android; fi
  grep -qE "version = [\"']$THORCHAIN_VER" thorchainkit/build.gradle || { echo "ERROR: thorchain-kit version not set"; exit 1; }
  pubm thorchainkit
fi

kit 4c stellar-kit-android
ensure_pub stellarkit/build.gradle stellar-kit-android "$STELLAR_VER"
pubm stellarkit

kit 4d market-kit-android
sed -i "s/version = '1.0.0'/version = '$MARKET_VER'/" marketkit/build.gradle
pubm marketkit

kit 4e blockchain-fee-rate-kit-android
sed -i "s/artifactId = 'feeratekit'/artifactId = 'blockchain-fee-rate-kit-android'/" feeratekit/build.gradle
sed -i "s/version = '1.0.0'/version = '$FEERATE_VER'/" feeratekit/build.gradle
pubm feeratekit

kit 4f solana-kit-android
sed -i "s/version = '1.0.0'/version = '$SOLANA_VER'/" solanakit/build.gradle
pubm solanakit

kit 4g zano-kit-android
ensure_pub zanokit/build.gradle zano-kit-android "$ZANO_VER" sv   # AGP 8.11.1
pubm zanokit

if [[ -n "$XRP_VER" ]]; then
  kit 4h xrp-kit-android
  local_hd xrpkit/build.gradle
  ensure_pub xrpkit/build.gradle xrp-android "$XRP_VER"
  pubm xrpkit
fi

if [[ -n "$NEAR_VER" ]]; then
  kit 4i near-android-kit
  local_hd nearkit/build.gradle
  ensure_pub nearkit/build.gradle near-android-kit "$NEAR_VER"
  pubm nearkit
fi

# kit_multi DIR ARTIFACT VERSION MODULE...: pin hd-wallet, set coordinates, publish, pom-only root
kit_multi() {
  local a="$2" v="$3" g="com.github.horizontalsystems.$2" m; cd "$1"; shift 3
  sed -i '/maven.*jitpack/i\        mavenLocal()' build.gradle
  for m in "$@"; do
    pin_hd "$m/build.gradle"
    pubc "$m/build.gradle" "$g" "$v"
  done
  ./gradlew publishToMavenLocal --no-daemon
  create_root_pom "$a" "$v" "$@"
}

step "5a: bitcoin-kit-android"
kit_multi /home/jitpack/build bitcoin-kit-android "$BITCOIN_VER" bitcoincore bitcoinkit bitcoincashkit dashkit ecashkit hodler litecoinkit

step "5b: ethereum-kit-android"
# nftkit: gone from ethereum-kit since wallet 1.0
nft=nftkit; [[ -d /build/deps/ethereum-kit-android/nftkit ]] || { nft=""; echo "ethereum-kit has no nftkit: skipped"; }
kit_multi /build/deps/ethereum-kit-android ethereum-kit-android "$ETHEREUM_VER" ethereumkit erc20kit uniswapkit oneinchkit $nft merkleiokit

kit 5c tron-kit-android
local_hd tronkit/build.gradle
pubc tronkit/build.gradle com.github.horizontalsystems "$TRON_VER" tron-kit-android
pubm tronkit

kit 5d monero-kit-android
sed -i '/maven.*jitpack/i\        mavenLocal()' settings.gradle
ensure_pub monerokit/build.gradle monero-kit-android "$MONERO_VER" sv   # AGP 8.11.1, like zano
pubm monerokit

step "6: Build wallet"
cd /build/wallet
sed -i 's/org\.gradle\.jvmargs=.*/org.gradle.jvmargs=-Xmx4096M -Dkotlin.daemon.jvm.options="-Xmx4096M"/' gradle.properties
rm -rf ~/.gradle/caches/
if [[ "${WS_INPUT_MODE:-splits}" == fat ]]; then
  # build_apk.yml: assemble<Flavor>Release, then apksigner.
  for fl in $WS_FLAVOR; do
    ./gradlew ":app:assemble${fl^}Release" --no-daemon --max-workers=2 --info >> /output/wallet-build.log 2>&1
    mkdir -p "/output/built-$fl"; find "app/build/outputs/apk/$fl/release" -name '*.apk' -exec cp -t "/output/built-$fl/" {} +
  done
else
  mkdir -p /output/built-base
  ./gradlew :app:bundleBaseRelease --no-daemon --max-workers=2 --info > /output/wallet-build.log 2>&1
  AAB=$(find app/build/outputs/bundle -name "*.aab" | head -1)
  cp "$AAB" /output/app-base-release.aab
  AAPT2=$(find "$ANDROID_HOME/build-tools" -name aapt2 | sort | tail -1)
  # device-spec from the official split= names.
  DABIS=(); DDEN=""; DLOC=()
  for f in /official/*.apk; do c=$("$AAPT2" dump badging "$f" 2>/dev/null | sed -n "s/.*split='config\.\([^']*\)'.*/\1/p" | head -1)
    case "$c" in
    "") ;; arm64_v8a) DABIS+=(arm64-v8a) ;; armeabi_v7a) DABIS+=(armeabi-v7a) ;; x86_64|x86|armeabi) DABIS+=("$c") ;;
    ldpi) DDEN=120 ;; mdpi) DDEN=160 ;; tvdpi) DDEN=213 ;; hdpi) DDEN=240 ;;
    xhdpi) DDEN=320 ;; xxhdpi) DDEN=480 ;; xxxhdpi) DDEN=640 ;;
    [a-z][a-z]|[a-z][a-z][a-z]) DLOC+=("$c") ;;
    *) echo "WARNING: unknown config split '$c' stays unmatched" ;;
    esac; done
  [[ -z "$DDEN" ]] && DDEN=480; [[ ${#DLOC[@]} -eq 0 ]] && DLOC=(en)
  # sdkVersion = DEVICE API level (not app targetSdk).
  DSDK="${WS_DEVICE_SDK:-34}"
  json() { local j; j=$(printf '"%s",' "$@"); echo "[${j%,}]"; }
  printf '{"supportedAbis":%s,"supportedLocales":%s,"screenDensity":%s,"sdkVersion":%s}\n' \
    "$(json "${DABIS[@]}")" "$(json "${DLOC[@]}")" "$DDEN" "$DSDK" | tee /output/device-spec.json
  java -jar /opt/bundletool.jar build-apks --bundle="$AAB" \
    --output=/output/built.apks --device-spec=/output/device-spec.json \
    --aapt2="$AAPT2" --overwrite
  mkdir -p /output/bt-extract
  unzip -o /output/built.apks 'splits/*.apk' -d /output/bt-extract
  cp /output/bt-extract/splits/*.apk /output/built-base/
fi

step "7: Collect outputs"
mkdir -p /output/patches
find ~/.m2/repository/com/github/horizontalsystems -type f \( -name '*.aar' -o -name '*.jar' \) -exec sha256sum {} + | sed "s#$HOME/.m2/repository/##" | sort -k2 > /output/hs-artifacts.sha256
for dep_dir in /build/deps/*/; do
  dep_name=$(basename "$dep_dir")
  git -C "$dep_dir" diff > "/output/patches/${dep_name}.patch" 2>/dev/null || true
done

git -C /build/wallet rev-parse HEAD > /output/commit.txt
tt=$(git -C /build/wallet cat-file -t __WALLET_VERSION__ 2>/dev/null || echo unknown)
[[ "$tt" == tag ]] && tt="annotated (its signature is not checked)" || tt="lightweight, so it carries no signature"
echo "Tag __WALLET_VERSION__: $tt" > /output/git-tag-verify.txt

echo; echo "=== Source-build output ==="
sha256sum /output/built-*/*.apk

echo; echo "=== Dependency resolution check ==="
WLOG=/output/wallet-build.log
HS_LOCAL=$(grep horizontalsystems "$WLOG" | grep -Ec "\.m2/repository/com/github/horizontalsystems|mavenLocal" || true)
JP_RE="Download(ing|ed from) .*jitpack\\.io/com/github/horizontalsystems"
HS_JITPACK=$(grep -Eci "$JP_RE" "$WLOG" || true)
echo "  HS packages from mavenLocal: $HS_LOCAL (expected >0), from JitPack: $HS_JITPACK (expected 0)"
if [[ "$HS_LOCAL" -eq 0 || "$HS_JITPACK" -gt 0 ]]; then
  grep -Ei "$JP_RE" "$WLOG" | head -5 || true
  echo "ERROR: HS artifacts from JitPack in the wallet build: not a source build"
  exit 66
fi

echo; echo "=== All builds complete at $(date) ==="
BUILD_SCRIPT_END
rc=0
ctr build "$W/build.log" -e WS_DEVICE_SDK="$DEVICE_SDK" -e WS_INPUT_MODE="$MODE" -e WS_FLAVOR="${FLAVORS[*]}" \
  -e WS_VERSION_NAME="$VNAME" -e WS_VERSION_CODE="$VCODE" -v "$W/official/${FLAVORS[0]}:/official:ro" -v "$W/built:/output" \
  -v "$W/gradle:/root/.gradle" -v "$W/wallet:/build/wallet" -v "$W/ctx/build.sh:/b.sh:ro" "$IMG" bash /b.sh || rc=$?
FTBFS=""
case "$rc" in
  0) ;;
  64) inv "Flavor undetermined: no GitHub asset has this APK's sha256, and its DEX holds neither flavor's BuildConfig key" ;;
  65) nov "Tag ${VERSION} has another versionName/versionCode than the official APK" ;;
  66) nov "The wallet build still fetched Horizontal Systems artifacts from JitPack (listed above): not a source build" ;;
  67) ZODL=1 ;;
  70) nov "A gradle-wrapper.jar is not as Gradle published, or its checksum was unreachable (ERROR line above)" ;;
  10|11) nov "A git clone or checkout failed (network, or a ref the version catalog names is gone)" ;;
  *) [[ "$rc" -ne 90 && "$rc" -lt 128 ]] || nov "Build exited ${rc} (log not written, killed or stopped)"
     # Only the failing step's own output decides: good builds print "error:" lines in earlier steps
     # (hd-wallet-kit: javac "unmappable character" in comments).
     awk '/^=== Step /{n=NR} {l[NR]=$0} END{for(i=(n?n:1);i<=NR;i++) print l[i]}' "$W/build.log" 2>/dev/null | grep -v 'unmappable character for encoding' > "$W/failed-step.log" || true
     k="$(ws_gradle_failure_kind "$W/failed-step.log")"
     [[ "$k" != unknown ]] || k="$(ws_gradle_failure_kind "$W/built/wallet-build.log")"
     [[ "$k" == source ]] || nov "Build failed (exit ${rc}, ${k}); not a compiler error in the source. Log: $W/build.log"
     FTBFS="the build failed at tag ${VERSION} with a compiler or resource error (exit ${rc}). Log: build.log, built/wallet-build.log" ;;
esac
COMMIT="$(cat "$W/built/commit.txt" 2>/dev/null || true)" TAG_INFO="$(cat "$W/built/git-tag-verify.txt" 2>/dev/null || true)"
if [[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] && ws_dl "$API/commits/$COMMIT" "$W/commit.json"; then
  SIG="$(tr -d ' \n' < "$W/commit.json" | grep -oE '"verification":\{"verified":(true|false),"reason":"[a-z_]+"' | sed -E 's/.*:(true|false),.*:"(.*)"/\1 (\2)/' || true)"
fi
SIG="GitHub's commit signature check: ${SIG:-not read}"
[[ "${FLAVORS[0]}" != auto ]] || { fl="$(cat "$W/built/flavor.txt")"; mv "$W/official/auto" "$W/official/$fl"; LABEL[$fl]="${LABEL[auto]}"; FLAVORS=("$fl"); }
ZA="$W/built/zodl-aar.txt" ZN=""
[[ ! -s "$ZA" ]] || ZN=" (and the zodl Zcash SDK fork with its Rust backend: $(grep -c '^MATCH' "$ZA" || true) AAR(s) equal the wallet's pins, $(grep -c '^NOPIN' "$ZA" || true) unpinned)"

RM="$W/built/ready-made-libraries.tsv"
TRUST="Trusted, not rebuilt (C11): ready-made files committed in the developer's repositories: $(cut -f1 "$RM" 2>/dev/null | uniq -c | awk '{printf "%s%s %s", s, $2, $1; s = ", "}')"

results() {  # results VERDICT DIFFTEXT
  local fl f
  echo
  ws_results_block "$APP_ID" "$SIGNER" "$VERSION" "$VCODE" "$1" "$APP_HASH" "${COMMIT:-unknown}" "$2"$'\n'"${TAG_INFO}"$'\n'"${SIG}"
  echo
  echo "appHash is the official ${LABEL[${FLAVORS[0]}]%% (*}$([[ "$MODE" == splits ]] && echo ", base.apk") as given (publish this one). Labelled hashes:"
  for fl in "${FLAVORS[@]}"; do
    for f in "$W/official/$fl"/*.apk; do echo "  official ${fl} ${f##*/}: $(ws_sha256 "$f")"; done
    for f in "$W/built/built-$fl"/*.apk; do [[ -f "$f" ]] && echo "  built    ${fl} ${f##*/}: $(ws_sha256 "$f")"; done
  done
  [[ ! -s "$ZA" ]] || { echo "zodl AARs rebuilt from source vs the wallet's pins (C11):"; sed 's/^/  /' "$ZA"; }
  [[ ! -s "$W/built/hs-artifacts.sha256" ]] || printf '%s\n' "Rebuilt HS artifacts with sha256 (C11): ${W}/built/hs-artifacts.sha256" "${TRUST}. List with sha256: ${RM}"
  [[ -z "$BLF" ]] || echo "build-lock.json (attach as output file): ${BLF}"
}
if [[ -n "$ZODL" ]]; then
  d="$(grep '^DIFFER' "$ZA")"
  ws_warn "VERDICT: NOT REPRODUCIBLE (a zodl AAR rebuilt from source differs from the wallet's pin)"
  results not_reproducible "zodl AAR(s) rebuilt from source differ from the wallet's pins; the wallet was not built:"$'\n'"$d"
  ws_write_yaml not_reproducible "Unstoppable ${VERSION} (${VCODE}), ${MODE} input, appHash ${APP_HASH}.
The zodl Zcash SDK fork, rebuilt at the commit the wallet pins, gives other AAR(s) than gradle/verification-metadata.xml pins (C11): ${d//$'\n'/; }. The wallet was not built." "${HASHES[@]}"
  exit 1
fi
if [[ -n "$FTBFS" ]]; then
  ws_error "Unstoppable ${VERSION}: ${FTBFS}"
  results ftbfs "(no build to compare: ${FTBFS})"
  ws_write_yaml ftbfs "Unstoppable ${VERSION} (${VCODE}), ${MODE} input: ${FTBFS}" "${HASHES[@]}"
  exit 1
fi

ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
BL_SH="$W/ctx/ws-buildlock.sh" BL="$W/build-lock/build-lock.json"
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  ctr lock "$W/build-lock.log" -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*' -v "$W/build-lock:/build-lock" -v "$BL_SH:/bl.sh:ro" -v "$W/gradle:/g:ro" -v "$W/wallet:/src:ro" \
    "$IMG" bash /bl.sh --out /build-lock --gradle-home /g --src /src --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" >/dev/null \
    && [[ -s "$BL" ]] && grep -q '"ecosystem": *"gradle"' "$BL" && BLF="$BL" && ws_ok "build-lock.json: ${BL} (sha256 $(ws_sha256 "$BL"))" \
    || ws_warn "No usable build-lock.json with gradle rows (see ${W}/build-lock.log)."
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

ws_section "COMPARE (every ZIP entry)"
cat > "$W/ctx/p5.sh" <<'P5_SPLIT_END'
#!/bin/bash
set -uo pipefail
AAPT2=$(find "$ANDROID_HOME/build-tools" -name aapt2 | sort | tail -1)
APKSIGNER=$(find "$ANDROID_HOME/build-tools" -name apksigner | sort | tail -1)
# One-sided diff entries -> root-relative paths, dirs expanded.
norm() { while IFS= read -r l; do
  if [[ "$l" =~ ^Only\ in\ (/tmp/[ob])(/[^:]*)?:\ (.*)$ ]]; then r="${BASH_REMATCH[1]}"; d="${BASH_REMATCH[2]#/}"; p="${d:+$d/}${BASH_REMATCH[3]}"
  if [[ -d "$r/$p" ]]; then (cd "$r" && find "$p" -type f | sort | sed "s|^|Only in $r: |"); else echo "Only in $r: $p"; fi
  else printf '%s\n' "$l"; fi; done; }
# config identity from split=; base/master has none -> "base"
cfg_of() { local s; s=$("$AAPT2" dump badging "$1" 2>/dev/null | sed -n "s/.*split='\([^']*\)'.*/\1/p" | head -1); s="${s#config.}"; [[ -z "$s" ]] && s="base"; printf '%s' "$s"; }
classify_manifest_diff() {
  local md="$1" cfg="$2" mch mnx
  mch=$(printf '%s\n' "$md" | grep -E '^[+-]' | grep -vE '^(\+\+\+|---)')
  mnx=$(printf '%s\n' "$mch" | grep -vE \
    '^[+-][[:space:]]*<meta-data android:name="(com\.android\.vending\.derived\.apk\.id|com\.android\.stamp\.source|com\.android\.stamp\.type)"[^>]*/>$|^[+-][[:space:]]*<application android:extractNativeLibs="true" android:hasCode="false"(/>|>)$|^[+-][[:space:]]*</application>$' \
    | tr -d '\n\r')
  if [[ -n "$mch" && -z "$mnx" ]]; then
    echo "  AndroidManifest.xml: only Google Play distribution metadata differs (accepted)"
    acc=$((acc + 1))
  else
    echo "  AndroidManifest.xml: decoded XML differs, see diff_manifest_${cfg}.txt"
    printf '%s\n' "$mch" | head -5 | sed 's/^/    /'
  fi
}
declare -A OFF BLT
for f in /official/*.apk; do OFF["$(cfg_of "$f")"]="$f"; done
for f in /built/*.apk;    do BLT["$(cfg_of "$f")"]="$f"; done
APKTOOL="java -jar /opt/apktool.jar"
T=0; M=0; N=0; MISS=0; ACC=0
: > /out/p5-summary.txt
for cfg in $(printf '%s\n' "${!OFF[@]}" "${!BLT[@]}" | sort -u); do
  echo "== config: $cfg"
  o="${OFF[$cfg]:-}"; b="${BLT[$cfg]:-}"
  if [[ -z "$o" || -z "$b" ]]; then
    echo "  MISSING official=$([[ -n $o ]] && echo y || echo N) built=$([[ -n $b ]] && echo y || echo N)"
    echo "$cfg MISSING" >> /out/p5-summary.txt; MISS=$((MISS + 1)); continue
  fi
  rm -rf /tmp/o /tmp/b; mkdir -p /tmp/o /tmp/b
  # A failed unzip or diff must never read as "no differences".
  unzip -q -o "$o" -d /tmp/o; r1=$?; unzip -q -o "$b" -d /tmp/b; r2=$?
  (( r1 == 0 && r2 == 0 )) && [[ -n $(find /tmp/o -type f -print -quit) && -n $(find /tmp/b -type f -print -quit) ]] || { echo "FATAL: unzip failed ($cfg: $r1/$r2)"; exit 3; }
  echo "  files compared: $(find /tmp/o -type f | wc -l) official, $(find /tmp/b -type f | wc -l) built"
  while IFS= read -r so; do
    rel="${so#/tmp/o/}"
    if [[ -f "/tmp/b/$rel" ]]; then
      ho=$(sha256sum "$so" | cut -d' ' -f1); hb=$(sha256sum "/tmp/b/$rel" | cut -d' ' -f1)
      [[ "$ho" == "$hb" ]] && st=MATCH || st=DIFFER
      echo "  native $st $rel"; echo "    official $ho"; echo "    built    $hb"
    else
      echo "  native MISSING-IN-BUILT $rel"
    fi
  done < <(find /tmp/o -name '*.so' -type f | sort)
  draw=$(diff -rq /tmp/o /tmp/b); rc=$?
  (( rc < 2 )) || { echo "FATAL: diff failed ($cfg: rc $rc)"; exit 3; }
  draw=$(norm <<<"$draw") || { echo "FATAL: norm failed ($cfg)"; exit 3; }
  printf '%s\n' "$draw" > "/out/diff-unzipped-${cfg}.txt"
  echo "  raw diff: $(grep -c . <<<"$draw") entries, first 5; all: diff-unzipped-${cfg}.txt"
  grep . <<<"$draw" | head -5 | sed 's/^/    /'
  # SourceStamp: only root, official-only, 32 B, apksigner-verified.
  ss='Only in /tmp/o: stamp-cert-sha256'; cnt="$draw"; st=0
  if grep -qxF "$ss" <<<"$draw" && [[ $(stat -c%s /tmp/o/stamp-cert-sha256) == 32 ]] && grep -q 'Verified for SourceStamp: true' <<<"$("$APKSIGNER" verify --verbose "$o" 2>/dev/null)"; then cnt=$(grep -vxF "$ss" <<<"$draw"); st=1; fi
  # Signing: official-only JAR signature files in root META-INF/.
  n=$(grep -vc '^$' <<<"$cnt"); m=$(grep -Ec '^Only in /tmp/o: META-INF/([^/]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$' <<<"$cnt"); nn=$((n - m))
  acc=0
  if grep -qE '^Files /tmp/o/(resources\.arsc|AndroidManifest\.xml) ' <<<"$cnt"; then
    rm -rf /tmp/do /tmp/db
    dec=1
    $APKTOOL d -f --no-src --no-debug-info "$o" -o /tmp/do >/dev/null 2>&1 || dec=0
    $APKTOOL d -f --no-src --no-debug-info "$b" -o /tmp/db >/dev/null 2>&1 || dec=0
    # A failed decode never reads as identical.
    [[ "$dec" -eq 1 ]] || echo "  apktool decode failed: the differences stay counted"
  else
    dec=0
  fi
  if [[ "$dec" -eq 1 ]] && grep -q '^Files /tmp/o/resources\.arsc ' <<<"$cnt"; then
    if [[ -d /tmp/do/res && -d /tmp/db/res ]]; then
      rd=$(diff -r /tmp/do/res /tmp/db/res); rr=$?
      printf '%s\n' "$rd" > "/out/diff_resources_decoded_${cfg}.txt"
      if (( rr == 0 )); then
        echo "  resources.arsc: decoded res/ identical (accepted, WS #574)"
        acc=$((acc + 1))
      else
        echo "  resources.arsc: decoded res/ differs, see diff_resources_decoded_${cfg}.txt"
        printf '%s\n' "$rd" | head -5 | sed 's/^/    /'
      fi
    else
      echo "  resources.arsc: decoded res/ missing on one side (counted)"
    fi
  fi
  if [[ "$dec" -eq 1 ]] && grep -q '^Files /tmp/o/AndroidManifest\.xml ' <<<"$cnt"; then
    if [[ -f /tmp/do/AndroidManifest.xml && -f /tmp/db/AndroidManifest.xml ]]; then
      md=$(diff -u /tmp/do/AndroidManifest.xml /tmp/db/AndroidManifest.xml); mr=$?
      printf '%s\n' "$md" > "/out/diff_manifest_${cfg}.txt"
      if (( mr > 1 )); then
        echo "  AndroidManifest.xml: decoded diff failed (counted)"
      elif (( mr == 0 )); then
        echo "  AndroidManifest.xml: binary differs, decoded XML identical (counted)"
      else
        classify_manifest_diff "$md" "$cfg"
      fi
    else
      echo "  AndroidManifest.xml: decoded manifest missing on one side (counted)"
    fi
  fi
  echo "  diffs: $n total ($m META-INF, $nn non-META-INF; SourceStamp excluded: $st; $acc acceptable per WS #574)"
  echo "$cfg $n $m $nn $acc" >> /out/p5-summary.txt
  T=$((T + n)); M=$((M + m)); N=$((N + nn)); ACC=$((ACC + acc))
done
echo "TOTALS $T $M $N $MISS $ACC" >> /out/p5-summary.txt
P5_SPLIT_END
T=0 M=0 N=0 MISS=0 ACC=0 D=""
for fl in "${FLAVORS[@]}"; do
  mkdir -p "$W/cmp/$fl"
  [[ -n "$(ls "$W/built/built-$fl"/*.apk 2>/dev/null)" ]] || nov "The ${fl} build exited 0 but left no APK"
  ctr "cmp-$fl" "$W/cmp/$fl/p5.log" -v "$W/official/$fl:/official:ro" -v "$W/built/built-$fl:/built:ro" -v "$W/cmp/$fl:/out" \
    -v "$W/ctx/p5.sh:/p5.sh:ro" "$IMG" bash /p5.sh || nov "APK comparison failed for ${fl} (unzip, diff or apktool)"
  read -r _ t m n miss acc < <(grep '^TOTALS' "$W/cmp/$fl/p5-summary.txt") || nov "No comparison summary for ${fl}"
  T=$((T + t)) M=$((M + m)) N=$((N + n)) MISS=$((MISS + miss)) ACC=$((ACC + acc))
  D+="${LABEL[$fl]%% (*}: ${t} diff(s), ${m} META-INF signing, $((n - acc)) counted, ${miss} unmatched; full list cmp/${fl}/diff-unzipped-*.txt"$'\n'
done
MAT=$((N - ACC))
ws_section "RESULT"
if [[ "$MISS" -eq 0 && "$MAT" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${MAT} counted diff(s), ${MISS} unmatched config(s))"; fi
results "$verdict" "${D%$'\n'}"
how="fat APK(s) vs :app:assemble<Flavor>Release"; [[ "$MODE" == fat ]] || how="Play split set vs :app:bundleBaseRelease + bundletool (device SDK ${DEVICE_SDK})"
ws_write_yaml "$verdict" "Unstoppable ${VERSION} (${VCODE}), tag ${VERSION} = commit ${COMMIT}. ${TAG_INFO}. ${SIG}.
Official: $(for fl in "${FLAVORS[@]}"; do printf '%s; ' "${LABEL[$fl]}"; done)appHash ${APP_HASH}.
Build: ${how}; every Horizontal Systems dependency built from source at the commit the version catalog pins${ZN}; none fetched from JitPack.
Compared every ZIP entry: ${T} diff(s), ${M} META-INF signing files (official only), ${ACC} accepted (WS #574: Play metadata, resources.arsc with identical decoded res/), ${MAT} counted, ${MISS} unmatched config(s).${BLF:+ build-lock.json in the workspace.}
${TRUST}. Not every file is linked into the app:
$(awk -F'\t' '$1 != p {print $1 " at " $2 ":"; p = $1} {print "- " $3 " " $4}' "$RM")" "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
