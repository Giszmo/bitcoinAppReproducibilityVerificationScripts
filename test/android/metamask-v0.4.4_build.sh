#!/usr/bin/env bash
# metamask-v0.4.4_build.sh - MetaMask (Android) reproducible build verification
# Version:          v0.4.4
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-03
# Organization:     WalletScrutiny.com
# App ID:           io.metamask
# Project:          https://github.com/MetaMask/metamask-mobile
# Disclaimer: as-is, no warranty; review before running. Not a security audit.
# Steps: two channels. (1) GitHub release APK (MetaMask's own key; since 8.17.0, none from 8.10.1 to 8.16.x):
#   --binary <apk>, or --version alone downloads it and checks the release's published sha256. (2) Google Play
#   splits: --binary <dir> with base.apk + split_config.*.apk. Source: tag v<versionName>. Build as upstream CI
#   (build.yml, main-prod): set-build-version, yarn install --immutable, yarn setup:github-ci --no-build-ios,
#   gradle.properties.release, yarn build:android:main:prod, at the paths recorded in the official native libs.
#   Splits are rendered from our AAB with bundletool. Compare every entry; exclude only official-only root
#   signing files, Play SourceStamp, Play manifest meta-data and decoded-identical resources, each with printed
#   evidence; never upstream-fixable build ids.
#   Private inputs no outside build has: ~45 secrets in the JS bundle (--dotenv FILE supplies them) and the
#   TapAndPay SDK from the private MetaMask/tap-and-pay-sdk repository; without it react-native.config.js leaves
#   the wallet module out. Public values (Firebase, Braze, Branch, Expo id, paths) are read from the APK.
#   Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict; network, mirror or download
#   failures give no verdict and no YAML (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_NAME="metamask-v0.4.4_build.sh"
SCRIPT_VERSION="v0.4.4"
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

APP_ID="io.metamask"
REPO_URL="https://github.com/MetaMask/metamask-mobile"
API_URL="https://api.github.com/repos/MetaMask/metamask-mobile/releases/tags"
DEF_SRC="/home/runner/_work/metamask-mobile/metamask-mobile" DEF_GRADLE="/home/runner/_work/.gradle"
BASE_IMG="docker.io/library/node:24.16.0-bookworm@sha256:40ad9f3064e67d6860b4bc3fe1880b2953934fd6320ada990e45fe0efa6badd7"
BUNDLETOOL_VERSION="1.18.3" BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUILDLOCK_REV="6eb3c49f860de9b6fbe152cb0c71dd9a4413a979"
BUILDLOCK_SHA256="fc1d41a45cd1fb455edab9478078c827937761c85966272f4487930f718f8812"
# Validates build-lock.json; prints the Gradle artifact count.
read -r -d '' BL_CHECK <<'EOF' || true
import json, re, sys
p, app, ver, commit = sys.argv[1:5]
j = json.load(open(p))
want = {"tool": "ws-buildlock", "appId": app, "appVersion": ver, "platform": "android", "commit": commit}
bad = [k for k, v in want.items() if j.get(k) != v]
n = sum(1 for x in j["artifacts"] if x.get("ecosystem") == "gradle" and re.fullmatch(r"[0-9a-f]{64}", x.get("sha256", "")))
if bad or n == 0: sys.exit(f"fields not matching: {bad}; Gradle artifacts: {n}")
print(n)
EOF

VERSION="" BINARY="" ARCH="" REV_ARG="" DOTENV="" W="" BG_PID="" HASHES=() BUILD_LOCK_FILE=""
VNAME="" VCODE="" SIGNER="" APP_HASH="" COMMIT="" REV_SOURCE="" TAG_INFO="" MODE=""

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>] [--commit <sha>] [--dotenv <file>]
  --binary, --apk  the GitHub release APK, or a directory of Play splits (base.apk + split_config.*.apk)
  --version        release version, read from the APK when omitted; alone: downloads the GitHub release APK
  --arch           optional; must be an ABI of the APK or of the split set
  --type           accepted, unused
  --commit         build this commit (7-40 hex) instead of tag v<version>
  --dotenv         KEY=value lines for upstream's private production secrets
Env: GITHUB_TOKEN (optional, API only); MEM_LIMIT (docker only, default 40g); WS_DEVICE_SDK (default minSdk).
Exit codes: 0 reproducible, 1 not_reproducible/ftbfs/no verdict, 2 invalid parameters
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    --commit)       ws_require_value "$1" "${2:-}"; REV_ARG="$2"; shift 2 ;;
    --dotenv)       ws_require_value "$1" "${2:-}"; DOTENV="$2"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
OFFICIAL=()   # basenames under ${W}/official; the first is the main APK
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
  BINARY="$(realpath "$BINARY")"
  if [[ -d "$BINARY" ]]; then
    n_other="$(find "$BINARY" -maxdepth 1 -type f -name '*.apk' ! -name base.apk ! -name 'split_config.*.apk' | wc -l)"
    if [[ -f "${BINARY}/base.apk" ]]; then
      [[ "$n_other" -eq 0 ]] || inv "Split directory holds APKs other than base.apk and split_config.*.apk."
      OFFICIAL=(base.apk); while IFS= read -r f; do OFFICIAL+=("$(basename "$f")"); done \
        < <(find "$BINARY" -maxdepth 1 -type f -name 'split_config.*.apk' | sort)
    else
      mapfile -t apks < <(find "$BINARY" -maxdepth 1 -type f -name '*.apk')
      [[ "${#apks[@]}" -eq 1 ]] || inv "--binary directory needs base.apk (+ split_config.*.apk) or exactly one APK."
      BINARY="${apks[0]}"
    fi
    [[ ${#OFFICIAL[@]} -ne 1 ]] || { BINARY="${BINARY}/base.apk"; OFFICIAL=(); }   # base.apk alone: one APK
  fi
  if [[ -f "$BINARY" ]]; then [[ "$BINARY" == *.apk ]] || inv "--binary file must be an .apk: ${BINARY}"; OFFICIAL=("$(basename "$BINARY")"); fi
  [[ ${#OFFICIAL[@]} -gt 0 ]] || inv "--binary is neither an APK nor a directory: ${BINARY}"
fi
MODE=apk; [[ ${#OFFICIAL[@]} -le 1 ]] || MODE=splits
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|x86) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9][0-9A-Za-z._-]*$ ]] || inv "Unsafe version string: ${VERSION}"
[[ -z "$REV_ARG" || "$REV_ARG" =~ ^[0-9a-fA-F]{7,40}$ ]] || inv "--commit must be 7-40 hex characters (got: '${REV_ARG}')."
if [[ -n "$DOTENV" ]]; then [[ -f "$DOTENV" ]] || inv "--dotenv file not found: ${DOTENV}"; DOTENV="$(realpath "$DOTENV")"; fi

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
MEM_ARGS=(); if [[ "$WS_ENGINE" == docker ]]; then MEM_LIMIT="${MEM_LIMIT-40g}"; [[ -z "$MEM_LIMIT" ]] || MEM_ARGS=(--memory="$MEM_LIMIT"); fi
IMG="localhost/ws-metamask:${WS_RUN_ID}"
ws_workspace metamask "${VERSION:-apk}"
W="$WS_WORKDIR"
mkdir -p "${W}/ctx" "${W}/official" "${W}/src" "${W}/gradle-home" "${W}/out" "${W}/cmp" "${W}/bl-staging" || nov "Cannot populate ${W}."
for c in api dl meta build render pair lock-get lock lock-check compare; do ws_track_container "metamask-${WS_RUN_ID}-${c}"; done

# Background + wait: a signal acts at once; the exit hook reaps it.
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
ws_cleanup_hook() { [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true; }
# bx STAGE [run options] -- CMD...: a named container in the build image, as the caller.
bx() {
  local n="metamask-${WS_RUN_ID}-$1"; local -a o=(); shift
  while [[ $# -gt 0 && "$1" != -- ]]; do o+=("$1"); shift; done; shift
  # shellcheck disable=SC2046
  ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/tmp/h "${o[@]}" "$IMG" "$@"
}
# bxlog STAGE LOG [run options] -- CMD...: bx in the background, to the terminal and LOG; 90 if LOG unwritten.
bxlog() {
  local s="$1" l="$2" rc=0; shift 2
  bg_wait bash -c 'l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" bx "$s" "$@" || rc=$?
  return $rc
}
export -f bx ws_ctr ws_user_flags; export IMG WS_RUN_ID

ws_section "BUILD IMAGE (node 24.16.0-bookworm by digest; upstream's JDK, SDK, NDK and CMake pins)"
# Node 24.16.0 = .nvmrc; yarn from the repo. Temurin 17 = setup-java. SDK 36, build-tools 36.0.0,
# NDK 27.1.12297006 = android/build.gradle; CMake 3.22.1 = CMAKE_VERSION. SDK writable for AGP.
cat > "${W}/ctx/Dockerfile" <<EOF
FROM ${BASE_IMG}
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl wget ca-certificates binutils file python3 build-essential \\
  && rm -rf /var/lib/apt/lists/*
RUN cd /tmp && curl -fsSL -o jdk.tar.gz "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.19%2B10/OpenJDK17U-jdk_x64_linux_hotspot_17.0.19_10.tar.gz" \\
  && echo "d8afc263758141a66e0e3aafc321e783f7016696f4eaea067d340a269037d331  jdk.tar.gz" | sha256sum -c - \\
  && mkdir -p /opt/jdk17 && tar -xzf jdk.tar.gz -C /opt/jdk17 --strip-components=1 && rm jdk.tar.gz
ENV JAVA_HOME=/opt/jdk17 ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk
ENV PATH=/opt/jdk17/bin:/opt/android-sdk/cmdline-tools/latest/bin:/opt/android-sdk/platform-tools:\$PATH
RUN mkdir -p \$ANDROID_HOME/cmdline-tools && cd \$ANDROID_HOME/cmdline-tools \\
  && curl -fsSL -o ct.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip \\
  && echo "2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258  ct.zip" | sha256sum -c - \\
  && unzip -q ct.zip && rm ct.zip && mv cmdline-tools latest
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platforms;android-36" "build-tools;36.0.0" \\
    "platform-tools" "ndk;27.1.12297006" "cmake;3.22.1" >/dev/null && chmod -R a+rwX \$ANDROID_HOME
RUN cd /opt && curl -fsSL -o apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar \\
  && echo "${APKTOOL_SHA256}  apktool.jar" | sha256sum -c - \\
  && curl -fsSL -o bundletool.jar https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar \\
  && echo "${BUNDLETOOL_SHA256}  bundletool.jar" | sha256sum -c - && chmod 0644 apktool.jar bundletool.jar
RUN corepack enable && mkdir -p /tmp/h /tmp/afw && chmod 0777 /tmp/h /tmp/afw
EOF
ws_track_image "$IMG"
bargs=(-f "${W}/ctx/Dockerfile" -t "$IMG"); [[ "$WS_ENGINE" != podman ]] || bargs=(--format docker "${bargs[@]}")
bg_wait "${CTR[@]}" build "${bargs[@]}" "${W}/ctx" || nov "Build image failed (network, apt, mirror or registry?); see the output above."
ws_ok "Image ${IMG} built (per-run, removed at exit)."

if [[ -z "$BINARY" ]]; then
  ws_section "OFFICIAL APK (GitHub release v${VERSION})"
  # GITHUB_TOKEN is passed by name only; it goes into a private wgetrc in the container (printf is a
  # builtin), never on a command line; no redirects, so it reaches api.github.com only.
  bx api -e GITHUB_TOKEN -- sh -c 'umask 077; c="$(mktemp)" || exit 9
    if [ -n "${GITHUB_TOKEN:-}" ]; then printf "header = Authorization: Bearer %s\n" "$GITHUB_TOKEN" > "$c" || exit 9; fi
    wget --config="$c" --max-redirect=0 -q -O - --tries=3 --timeout=60 "$1"; r=$?; rm -f "$c"; exit $r' \
    sh "${API_URL}/v${VERSION}" > "${W}/release.json" || nov "GitHub API request for release v${VERSION} failed (network, rate limit or no such release)."
  line="$(tr -d '\n' < "${W}/release.json" | sed 's/"url": *"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\//\n/g' \
    | grep -E "\"name\": *\"metamask-[a-z-]*${VERSION//./\\.}-[0-9]+\.apk\"" || true)"
  [[ "$(printf '%s\n' "$line" | grep -c . || true)" -eq 1 ]] || nov "Release v${VERSION} has no single metamask-*-${VERSION}-<code>.apk asset."
  asset="$(printf '%s\n' "$line" | grep -oE '"name": *"[^"]+"' | head -n1 | sed 's/.*"\([^"]*\)"$/\1/' || true)"
  want="$(printf '%s\n' "$line" | grep -oE '"digest": *"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' | head -n1 || true)"
  url="$(printf '%s\n' "$line" | grep -oE '"browser_download_url": *"https://github\.com/[^"]+"' | sed 's/.*"\(https:[^"]*\)"$/\1/' | head -n1 || true)"
  [[ -n "$want" && -n "$url" ]] || nov "Asset ${asset} has no published sha256 or download URL."
  ws_info "Downloading ${asset} (published sha256 ${want})..."
  bx dl -v "${W}/official:/o" -- wget -q -O "/o/${asset}" --tries=3 --timeout=600 "$url" || nov "Download of ${asset} failed."
  got="$(ws_sha256 "${W}/official/${asset}")"
  [[ "$got" == "$want" ]] || { rm -f "${W}/official/${asset}"; nov "sha256 mismatch for ${asset}: expected ${want}, got ${got}."; }
  OFFICIAL=("$asset"); HASHES=("$got")
elif [[ "$MODE" == splits ]]; then
  for f in "${OFFICIAL[@]}"; do cp "${BINARY}/${f}" "${W}/official/" || nov "Cannot copy ${f}."; done
else
  cp "$BINARY" "${W}/official/" || nov "Cannot copy ${BINARY}."
fi
MAIN="${OFFICIAL[0]}"
APP_HASH="$(ws_sha256 "${W}/official/${MAIN}")"

ws_section "OFFICIAL APK METADATA (and the release inputs that are public inside it)"
cat > "${W}/ctx/meta.sh" <<'EOF'
BT="$ANDROID_HOME/build-tools/36.0.0" O=/w/out
res() { "$BT/aapt2" dump resources "$1" 2>/dev/null | grep -A1 "string/$2\b" | sed -n 's/.*"\(.*\)".*/\1/p' | head -1; }
mval() { grep -A2 "\"$2\"" "$1" | sed -n 's/.*android:value([^)]*)="\([^"]*\)".*/\1/p' | head -1; }
: > $O/apks.txt; : > $O/inputs.txt
for A in "$@"; do A="/w/official/$A"
  i="$("$BT/aapt2" dump badging "$A" 2>/dev/null)"; p="$(printf '%s\n' "$i" | grep '^package:')"
  g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
  pkg="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
  abis="$(printf '%s\n' "$i" | sed -n "s/^native-code: //p" | tr -d "'" | tr ' ' ',')"
  minsdk="$(printf '%s\n' "$i" | sed -n "s/^\(minSdkVersion\|sdkVersion\):'\([0-9]*\)'.*/\2/p" | head -1)"
  sv="$("$BT/apksigner" verify --verbose --print-certs "$A" 2>/dev/null)"
  signer="$(printf '%s\n' "$sv" | awk '/Signer #1 certificate SHA-256/{print $NF; exit}')"
  echo "$(basename "$A")|${pkg}|$(g versionName)|$(g versionCode)|$(g split)|${abis}|${minsdk}|${signer}" >> $O/apks.txt
  echo "[META] $(basename "$A"): ${pkg} $(g versionName) ($(g versionCode)) split '$(g split)' abis ${abis:-none} minSdk ${minsdk} signer ${signer:-?}"
  if [[ -z "$(g split)" ]]; then
    for k in google_app_id gcm_defaultSenderId default_web_client_id firebase_database_url google_api_key google_crash_reporting_api_key google_storage_bucket project_id com_braze_api_key com_braze_custom_endpoint; do
      echo "${k}=$(res "$A" "$k")" >> $O/inputs.txt; done
    "$BT/aapt2" dump xmltree --file AndroidManifest.xml "$A" > /tmp/mf.txt 2>/dev/null || exit 5
    echo "branch_live=$(mval /tmp/mf.txt io.branch.sdk.BranchKey)" >> $O/inputs.txt
    echo "branch_test=$(mval /tmp/mf.txt io.branch.sdk.BranchKey.test)" >> $O/inputs.txt
    echo "expo_project_id=$(mval /tmp/mf.txt expo.modules.updates.EXPO_UPDATE_URL | sed -n 's|.*u\.expo\.dev/||p')" >> $O/inputs.txt
  fi
  # Build paths baked into native libs: checkout root (cut at the first node_modules) and Gradle home.
  for so in $(unzip -Z1 "$A" 'lib/*.so' 2>/dev/null); do unzip -p "$A" "$so" | strings; done > /tmp/s.txt 2>/dev/null
  r="$(grep -oE '(/[A-Za-z0-9._-]+)+/node_modules/' /tmp/s.txt | grep -v '/\.gradle/' | sed 's|/node_modules/.*||' | sort | uniq -c | sort -rn | awk 'NR==1{print $2}')"
  [[ -z "$r" ]] || echo "src_root=${r}" >> $O/inputs.txt
  gh="$(grep -oE '^/[^ ]+/\.gradle/caches/' /tmp/s.txt | head -1)"
  [[ -z "$gh" ]] || echo "gradle_home=${gh%/caches/}" >> $O/inputs.txt
done
exit 0
EOF
bx meta -v "${W}:/w" -- bash /w/ctx/meta.sh "${OFFICIAL[@]}" || nov "APK metadata read failed (aapt2 or apksigner verify); see the output above."
IFS='|' read -r _ pkg VNAME VCODE main_split _ MIN_SDK SIGNER <<< "$(grep "^${MAIN}|" "${W}/out/apks.txt" | head -1 || true)"
[[ -n "$pkg" && "$(grep -c . "${W}/out/apks.txt" || true)" -eq ${#OFFICIAL[@]} ]] || nov "Could not read the manifest of every official APK."
[[ "$(awk -F'|' -v a="$APP_ID" '$2 != a' "${W}/out/apks.txt" | wc -l)" -eq 0 ]] || inv "Not every official APK is ${APP_ID} (see [META] lines)."
[[ -z "$main_split" ]] || inv "${MAIN} is config split '${main_split}', not a base or universal APK."
[[ "$SIGNER" =~ ^[0-9a-f]{64}$ ]] || nov "No verified signer for ${MAIN}."
[[ -n "$VNAME" && "$VNAME" =~ ^[0-9][0-9A-Za-z._-]*$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read a usable versionName/versionCode (${VNAME}/${VCODE})."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$VNAME"
ALL_ABIS="$(cut -d'|' -f6 "${W}/out/apks.txt" | tr ',' '\n' | grep . | sort -u | paste -sd' ' - || true)"
[[ -z "$ARCH" || " ${ALL_ABIS} " == *" ${ARCH} "* ]] || inv "--arch ${ARCH} is not among the official ABIs (${ALL_ABIS:-none})."
inp() { sed -n "s/^$1=//p" "${W}/out/inputs.txt" | grep -v '^$' | head -1 || true; }
SRC_ROOT="$(inp src_root)" GRADLE_HOME="$(inp gradle_home)"
# A recovered path is a mount target: it must not shadow the image's directories.
SYS_RE='^/(bin|boot|dev|etc|lib|lib32|lib64|opt|proc|run|sbin|sys|tmp|usr|var|w)(/|$)'
[[ "$SRC_ROOT" =~ ^/[A-Za-z0-9._/-]+$ && ! "$SRC_ROOT" =~ $SYS_RE ]] || { ws_warn "No usable checkout path in the official libs ('${SRC_ROOT}'); using ${DEF_SRC}"; SRC_ROOT="$DEF_SRC"; }
[[ "$GRADLE_HOME" =~ ^/[A-Za-z0-9._/-]+$ && ! "$GRADLE_HOME" =~ $SYS_RE ]] || { ws_warn "No usable Gradle home in the official libs ('${GRADLE_HOME}'); using ${DEF_GRADLE}"; GRADLE_HOME="$DEF_GRADLE"; }
ws_ok "${APP_ID} ${VNAME} (versionCode ${VCODE}; ${MODE}, ${#OFFICIAL[@]} file(s)), signer ${SIGNER}, sha256 ${APP_HASH}"
ws_info "Build paths: checkout ${SRC_ROOT}, Gradle home ${GRADLE_HOME}; inputs read: $(grep -E '=.+' "${W}/out/inputs.txt" | cut -d= -f1 | paste -sd' ' - || true)"
ABIS=() DEN="" LOCS=()
if [[ "$MODE" == splits ]]; then
  # Same release as base.apk (versionName is empty on config splits); file name = split id, so no duplicates.
  [[ "$(awk -F'|' -v n="$VNAME" -v c="$VCODE" -v s="$SIGNER" '($3 != "" && $3 != n) || $4 != c || $8 != s || $1 != ($5 == "" ? "base" : "split_" $5) ".apk"' "${W}/out/apks.txt" | wc -l)" -eq 0 ]] \
    || inv "Splits differ from base.apk (version, signer) or from their file names; see [META]."
  for f in "${OFFICIAL[@]:1}"; do c="${f%.apk}"; c="${c#split_config.}"
    case "$c" in
      arm64_v8a) ABIS+=(arm64-v8a) ;; armeabi_v7a) ABIS+=(armeabi-v7a) ;; x86_64|x86) ABIS+=("$c") ;;
      ldpi) DEN=120;; mdpi) DEN=160;; tvdpi) DEN=213;; hdpi) DEN=240;; xhdpi) DEN=320;; xxhdpi) DEN=480;; xxxhdpi) DEN=640;;
      [a-z][a-z]|[a-z][a-z][a-z]) LOCS+=("$c") ;;
      *) ws_warn "Unknown config split '${c}'; it stays unmatched" ;;
    esac
  done
  [[ ${#ABIS[@]} -gt 0 ]] || inv "The split set has no ABI split (split_config.<abi>.apk)."
  [[ -z "$ARCH" || " ${ABIS[*]} " == *" ${ARCH} "* ]] || inv "--arch ${ARCH} does not match the split set's ABI split(s): ${ABIS[*]}."
  DEN="${DEN:-480}"; [[ ${#LOCS[@]} -gt 0 ]] || LOCS=(en)
  SDK="${WS_DEVICE_SDK:-$MIN_SDK}"
  [[ "$SDK" =~ ^[0-9]+$ ]] || inv "No device API level (base.apk minSdkVersion '${MIN_SDK}'); set WS_DEVICE_SDK."
fi
if [[ -n "$REV_ARG" ]]; then REV_SOURCE="--commit ${REV_ARG}"; else REV_SOURCE="tag v${VNAME}"; fi

# Exit codes: 10 clone, 11 revision missing, 12 checkout, 13 yarn install, 14 setup:github-ci,
# 15 yarn build (Gradle), 16 no Gradle checksum list (network), 17 no output, 18 local setup step.
cat > "${W}/ctx/build.sh" <<'EOF'
set -uo pipefail
umask 022
inp() { sed -n "s/^$1=//p" /w/out/inputs.txt | head -1; }
git config --global --add safe.directory '*'
echo "=== Clone ${REPO_URL} === $(date)"
git clone -q --filter=blob:none "$REPO_URL" "$SRC" || exit 10
cd "$SRC" || exit 10
if [[ -n "$REV" ]]; then
  c="$(git rev-parse -q --verify "${REV}^{commit}")" || { git fetch -q origin "$REV" 2>/dev/null; c="$(git rev-parse -q --verify "${REV}^{commit}")"; }
  [[ -n "$c" ]] || { echo "Revision ${REV} is not in ${REPO_URL}."; exit 11; }
else c="$(git rev-parse -q --verify "refs/tags/v${VNAME}^{commit}")" || { echo "No tag v${VNAME} in ${REPO_URL}."; exit 11; }; fi
git checkout -q "$c" || exit 12
git rev-parse HEAD > /w/out/commit.txt
t="v${VNAME}"
if git rev-parse -q --verify "refs/tags/$t" >/dev/null; then
  ty="$(git cat-file -t "refs/tags/$t")"; tc="$(git rev-parse "$t^{commit}")"
  sg=unsigned; git cat-file -p "refs/tags/$t" 2>/dev/null | grep -q 'BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE' && sg="signature present, not verified"
  echo "Tag $t: $([[ $ty == tag ]] && echo annotated || echo lightweight), ${sg}, commit ${tc:0:10} (its signature not checked)$([[ "$tc" == "$c" ]] && echo ', the built commit' || echo ', NOT the built commit')" > /w/out/tag.txt
else echo "No tag $t in the repository" > /w/out/tag.txt; fi
echo "=== Revision under build: $(git log -1 --format='%H %ci %s' | cut -c1-120)"
gv="$(sed -n 's/^ *versionName "\(.*\)"/\1/p' android/app/build.gradle | head -1)"
[[ "$gv" == "$VNAME" ]] || echo "WARNING: build.gradle declares versionName ${gv}, the APK is ${VNAME}"
# C11: a committed build tool. The jar may come from another Gradle release than distributionUrl names
# (8.12.0: 4.10.3's jar, 8.14.3), so any published wrapper checksum is accepted.
wv="$(sed -n 's/^distributionUrl=.*gradle-\([0-9][0-9.]*\)-\(bin\|all\)\.zip$/\1/p' android/gradle/wrapper/gradle-wrapper.properties)"
got="$(sha256sum android/gradle/wrapper/gradle-wrapper.jar | cut -d' ' -f1)"
[[ "$got" =~ ^[0-9a-f]{64}$ ]] || exit 18
curl -fsSL --retry 3 --max-time 120 -o /tmp/gv.json https://services.gradle.org/versions/all || exit 16
m="$(python3 - "$got" <<'PY'
import json, sys
w = [(v["version"], v["wrapperChecksum"]) for v in json.load(open("/tmp/gv.json")) if v.get("wrapperChecksum") and not v.get("snapshot")]
if len(w) < 100: sys.exit(1)
print(" ".join(a for a, h in w if h == sys.argv[1]))
PY
)" || exit 16
if [[ -n "$m" ]]; then m="is the published wrapper jar of Gradle ${m}"; else m="MISMATCH: no Gradle release publishes this checksum"; fi
echo "gradle-wrapper.jar sha256 ${got} ${m} (gradle-wrapper.properties: ${wv:-unknown})" | tee /w/out/wrapper.txt
# versionCode is not in git: CI applies the build number (build.yml "Apply build number").
if ! ./scripts/set-build-version.sh "$VCODE" > /w/out/setver.log 2>&1; then
  echo "  set-build-version.sh refused ($(tail -1 /w/out/setver.log)); applying its build.gradle sed only"
  sed -i -E "s/(\s*versionCode )[0-9]+/\1${VCODE}/" android/app/build.gradle
fi
export COREPACK_ENABLE_DOWNLOAD_PROMPT=0 CI=true
echo "=== Toolchain: node $(node --version), $(java -version 2>&1 | head -1), yarn $(yarn --version 2>/dev/null)"
step() { local n="$1" l="$2"; shift 2; echo "=== $* === $(date)"; "$@" > "$l" 2>&1 || { echo "step exit $?" >> "$l"; tail -n 40 "$l"; exit "$n"; }; tail -n 2 "$l"; }
step 13 /w/out/yarn-install.log yarn install --immutable
export BUILD_CONFIG_NAME=main-prod METAMASK_BUILD_TYPE=main METAMASK_ENVIRONMENT=production
step 14 /w/out/setup.log yarn setup:github-ci --no-build-ios
# C11 inventory, part 1 (before the build): MetaMask's own npm packages and its Git fork.
find node_modules -type f \( -name '*.so' -o -name '*.a' -o -name '*.aar' -o -name '*.jar' -o -name '*.wasm' \) > /tmp/bins.txt || exit 18
grep -P 'node_modules/(@metamask/[^/]+|react-native-aes-crypto-forked)/(?!.*node_modules/)' /tmp/bins.txt | sort | tr '\n' '\0' \
  | xargs -0 -r sha256sum > /w/out/c11.txt
# Secrets: scripts/build.sh sources .js.env after builds.yml when GITHUB_ACTIONS is unset.
: > .js.env
if [[ -f /dotenv ]]; then sed -nE 's/^(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*=)/export \2/p' /dotenv >> .js.env; echo "  .js.env += --dotenv ($(grep -c . .js.env) keys)"
else echo "  WARNING: no --dotenv: upstream's private production secrets are absent (inlined into the JS bundle)"; fi
addenv() { [[ -n "$2" ]] && ! grep -q "^export $1=" .js.env && printf 'export %s=%q\n' "$1" "$2" >> .js.env; }
addenv MM_BRAZE_API_KEY_ANDROID "$(inp com_braze_api_key)"; addenv MM_BRAZE_SDK_ENDPOINT "$(inp com_braze_custom_endpoint)"
addenv MM_BRANCH_KEY_LIVE "$(inp branch_live)"; addenv MM_BRANCH_KEY_TEST "$(inp branch_test)"
addenv EXPO_PROJECT_ID "$(inp expo_project_id)"
# Settings inlines GIT_BRANCH; CI passes the source ref. Default: the built commit.
addenv GIT_BRANCH "$(git rev-parse HEAD)"
echo "  .js.env keys: $(sed -n 's/^export \([A-Za-z0-9_]*\)=.*/\1/p' .js.env | paste -sd' ' -)"
# google-services.json (a secret) rebuilt from the official APK's resources.
python3 - <<'PY' || exit 18
import json
v = dict(l.rstrip('\n').split('=', 1) for l in open('/w/out/inputs.txt') if '=' in l)
if not v.get('google_app_id'): print("  WARNING: no google_app_id in the official APK; stub google-services.json"); v['google_app_id'] = '1:0:android:0'
c = {"client_info": {"mobilesdk_app_id": v['google_app_id'], "android_client_info": {"package_name": "io.metamask"}},
     "oauth_client": ([{"client_id": v['default_web_client_id'], "client_type": 3}] if v.get('default_web_client_id') else []),
     "api_key": [{"current_key": v.get('google_api_key') or v.get('google_crash_reporting_api_key') or 'x'}],
     "services": {"appinvite_service": {"other_platform_oauth_client": []}}}
pi = {"project_number": v.get('gcm_defaultSenderId') or '0', "project_id": v.get('project_id') or 'x'}
if v.get('google_storage_bucket'): pi["storage_bucket"] = v['google_storage_bucket']
if v.get('firebase_database_url'): pi["firebase_url"] = v['firebase_database_url']
json.dump({"project_info": pi, "client": [c], "configuration_version": "1"}, open('/tmp/gs.json', 'w'), indent=2)
PY
GOOGLE_SERVICES_B64_ANDROID="$(base64 -w0 /tmp/gs.json)"; export GOOGLE_SERVICES_B64_ANDROID
cp android/gradle.properties.release android/gradle.properties || exit 18
printf 'sdk.dir=%s\n' "$ANDROID_HOME" > android/local.properties
export ANDROID_USER_HOME="${HOME}/.android" CMAKE_VERSION=3.22.1 NODE_OPTIONS=--max-old-space-size=8192 METRO_MAX_WORKERS=2
mkdir -p "$ANDROID_USER_HOME" android/keystores
# Sentry uploads stay off (build.sh default); production only needs some alphanumeric token.
export SENTRY_DISABLE_AUTO_UPLOAD=true MM_SENTRY_AUTH_TOKEN=wsverifydummy
# Throwaway release key through upstream's own signingConfigs env vars.
export BITRISEIO_ANDROID_KEYSTORE_PASSWORD=wsverify BITRISEIO_ANDROID_KEYSTORE_ALIAS=ws BITRISEIO_ANDROID_KEYSTORE_PRIVATE_KEY_PASSWORD=wsverify
keytool -genkeypair -keystore android/keystores/release.keystore -storetype PKCS12 -alias ws -storepass wsverify -keypass wsverify \
  -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=WalletScrutiny" >/dev/null 2>&1 || exit 18
step 15 /w/out/gradle-build.log yarn build:android:main:prod
# C11 inventory, part 2: MetaMask's own Maven groups in this run's Gradle cache.
[[ -d "$GRADLE_USER_HOME/caches/modules-2/files-2.1" ]] || { echo "No Gradle module cache in $GRADLE_USER_HOME"; exit 18; }
find "$GRADLE_USER_HOME/caches/modules-2/files-2.1" -type f \( -name '*.aar' -o -name '*.jar' \) -ipath '*/files-2.1/*metamask*' \
  -exec sha256sum {} + >> /w/out/c11.txt || exit 18
cp android/app/build/outputs/bundle/prodRelease/app-prod-release.aab /w/out/app-release.aab || exit 17
cp android/app/build/outputs/apk/prod/release/app-prod-release.apk /w/out/app-release.apk || exit 17
sha256sum /w/out/app-release.* | sed 's/^/  /'
echo "=== build complete $(date) ==="
EOF

results() {
  local d="$2"
  d+=$'\n\n'"Revision: ${COMMIT:-unknown} (${REV_SOURCE})"$'\n'"${TAG_INFO:-Tag: not read}"
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-unknown}" "${VNAME:-$VERSION}" "${VCODE:-unknown}" "$1" "${APP_HASH:-unknown}" "${COMMIT:-unknown}" "$d"
  echo ""
  echo "Hash legend: appHash = SHA-256 of ${MAIN} as supplied or downloaded (publish this one)."
  [[ "$MODE" != splits ]] || echo "  other official splits: $(cd "${W}/official" && sha256sum "${OFFICIAL[@]:1}" | awk '{printf "%s %s; ", $2, $1}')"
  [[ ! -f "${W}/out/app-release.apk" ]] || echo "  built universal APK (evidence only): $(ws_sha256 "${W}/out/app-release.apk")"
  [[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
ftbfs() {
  ws_error "$1"
  results ftbfs "(no build to compare: $1)"
  ws_write_yaml ftbfs "${APP_ID} ${VNAME} (versionCode ${VCODE}) at ${COMMIT:-unknown} (${REV_SOURCE}): $1 Official ${MAIN} SHA-256 ${APP_HASH}." "${HASHES[@]}"
  exit 1
}
# ftbfs only on a specific diagnostic; network and unknown are no verdict.
NET_RE='^step exit (12[6-9]|1[3-9][0-9]|2[0-9][0-9])|^Killed|SIGKILL|exit (code|value) 137|heap out of memory|ETIMEDOUT|ECONNRESET|ECONNREFUSED|EAI_AGAIN|ENOTFOUND|ENETUNREACH|EHOSTUNREACH|socket hang up|getaddrinfo|RequestError:|Request failed with status|([Ss]tatus|[Rr]esponse) [Cc]ode:? [45][0-9][0-9]|fetch failed|HTTP(/[0-9.]+)?( error)? [45][0-9][0-9]|Could not resolve host|Connection (timed out|reset|refused)|TLS (connection|handshake)|ENOSPC|ENOMEM|No space left'
fail_kind() {
  local hit
  hit="$(grep -m1 -E "$NET_RE" "$1" 2>/dev/null || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"
  elif [[ "$2" == yarn ]] && grep -qE 'YN0028|lockfile would have been modified' "$1" 2>/dev/null; then echo source
  elif [[ "$2" == setup ]] && grep -qE 'Failed to apply patch' "$1" 2>/dev/null; then echo source
  elif [[ "$2" == gradle ]]; then
    local k; k="$(ws_gradle_failure_kind "$1")"
    if [[ "$k" == unknown ]] && grep -qE 'Unable to resolve module|SyntaxError: /[^ ]+\.(jsx?|tsx?|json): ' "$1" 2>/dev/null; then echo source; else echo "$k"; fi
  else echo unknown; fi
}

ws_section "BUILD (clone, yarn install, setup:github-ci, build:android:main:prod; 60-120 min)"
DOT_ARGS=(); [[ -z "$DOTENV" ]] || DOT_ARGS=(-v "${DOTENV}:/dotenv:ro")
rc=0
bxlog build "${W}/build.log" "${MEM_ARGS[@]}" "${DOT_ARGS[@]}" -e "GRADLE_USER_HOME=${GRADLE_HOME}" \
  -e "REPO_URL=${REPO_URL}" -e "SRC=${SRC_ROOT}" -e "VNAME=${VNAME}" -e "VCODE=${VCODE}" -e "REV=${REV_ARG}" \
  -v "${W}:/w" -v "${W}/src:${SRC_ROOT}" -v "${W}/gradle-home:${GRADLE_HOME}" -- bash /w/ctx/build.sh || rc=$?
COMMIT="$(cat "${W}/out/commit.txt" 2>/dev/null || true)"
TAG_INFO="$(cat "${W}/out/tag.txt" 2>/dev/null || true)"
L="${W}/out"
case "$rc" in
  0) ;;
  10) nov "git clone of ${REPO_URL} failed (network?)." ;;
  11) [[ -z "$REV_ARG" ]] || inv "--commit ${REV_ARG} is not a commit in ${REPO_URL}."
      nov "No tag v${VNAME} in ${REPO_URL}: the APK cannot be matched to published source. Nothing was built." ;;
  12) nov "Checkout of ${COMMIT:-the revision} failed." ;;
  13) k="$(fail_kind "$L/yarn-install.log" yarn)"; [[ "$k" == source ]] || nov "yarn install failed (${k}); no verdict. Log: $L/yarn-install.log"
      ftbfs "yarn install --immutable failed: yarn.lock does not match package.json." ;;
  14) k="$(fail_kind "$L/setup.log" setup)"; [[ "$k" == source ]] || nov "yarn setup:github-ci failed (${k}); no verdict. Log: $L/setup.log"
      ftbfs "yarn setup:github-ci failed: an upstream patch does not apply." ;;
  15) k="$(fail_kind "$L/gradle-build.log" gradle)"; [[ "$k" == source ]] || nov "yarn build:android:main:prod failed (${k}); no verdict. Log: $L/gradle-build.log"
      ftbfs "yarn build:android:main:prod failed with a compiler, resource or bundler error." ;;
  16) nov "Could not read Gradle's published gradle-wrapper.jar checksums (network?)." ;;
  17) nov "The build succeeded but app-prod-release.apk/.aab is missing." ;;
  18) nov "A local setup step (google-services.json, gradle.properties, keytool) failed." ;;
  *) nov "Build container exited ${rc} (not run, killed or log not written); no verdict. Log: ${W}/build.log" ;;
esac
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the built commit."
WRAP="$(cat "${W}/out/wrapper.txt" 2>/dev/null || true)"
[[ -n "$WRAP" ]] || nov "No gradle-wrapper.jar check result."
[[ -f "${W}/out/c11.txt" ]] || nov "No C11 inventory written."
C11_N="$(grep -c . "${W}/out/c11.txt" || true)"
if [[ "$C11_N" -eq 0 ]]; then C11_NOTE="Prebuilt .so/.a/.aar/.jar/.wasm from MetaMask's npm packages, Git fork or Maven groups: none."
else C11_NOTE="Prebuilt binaries from MetaMask packages (build tools included), NOT rebuilt (C11 rollout): $(awk '{printf "%s %s; ", $2, $1}' "${W}/out/c11.txt")"; fi
ws_ok "Built from ${COMMIT}. ${TAG_INFO}"; echo "$WRAP"; echo "$C11_NOTE"

ws_section "BUILD RECORD (ws-buildlock from this run's fresh Gradle cache; verdict unaffected)"
bl_rc=0
if bx lock-get -v "${W}:/w" -- curl -fsSL --max-time 60 -o /w/ctx/ws-buildlock.sh \
     "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   && [[ "$(ws_sha256 "${W}/ctx/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then
  bx lock -v "${W}:/w" -- bash /w/ctx/ws-buildlock.sh --out /w/bl-staging --gradle-home /w/gradle-home --src /w/src \
    --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" > "${W}/build-lock.log" 2>&1 || bl_rc=$?
  # ABS uploads any build-lock/build-lock.json: staged, parsed and checked first, then moved there.
  bl_n=0; blf="${W}/bl-staging/build-lock.json"
  if [[ "$bl_rc" -eq 0 && -f "$blf" && ! -L "$blf" ]]; then
    bl_n="$(bx lock-check -v "${W}/bl-staging:/b:ro" -- python3 -I -c "$BL_CHECK" /b/build-lock.json "$APP_ID" "$VERSION" "$COMMIT" 2>> "${W}/build-lock.log")" || bl_rc=97
  fi
  if [[ "$bl_rc" -eq 0 && "$bl_n" =~ ^[1-9][0-9]*$ ]] && mv -T "${W}/bl-staging" "${W}/build-lock"; then BUILD_LOCK_FILE="${W}/build-lock/build-lock.json"
    ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (${bl_n} Gradle artifacts, sha256 $(ws_sha256 "$BUILD_LOCK_FILE"))"
  else ws_warn "No usable build-lock.json (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

PAIRS=()   # "official-basename|built-path-under-/w"
if [[ "$MODE" == apk ]]; then
  PAIRS=("${MAIN}|out/app-release.apk")
else
  ws_section "RENDER SPLITS (bundletool ${BUNDLETOOL_VERSION}, device spec from the official split names)"
  abij="$(printf '"%s",' "${ABIS[@]}")" locj="$(printf '"%s",' "${LOCS[@]}")"
  printf '{"supportedAbis":[%s],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "${abij%,}" "${locj%,}" "$DEN" "$SDK" > "${W}/out/device-spec.json"
  ws_info "device-spec: $(cat "${W}/out/device-spec.json")"
  bx render -v "${W}:/w" -- bash -c 'set -e; rm -rf /w/out/rendered; mkdir -p /w/out/rendered
    java -jar /opt/bundletool.jar build-apks --bundle=/w/out/app-release.aab --output=/w/out/rendered/built.apks \
      --device-spec=/w/out/device-spec.json --aapt2=$ANDROID_HOME/build-tools/36.0.0/aapt2 --overwrite
    cd /w/out/rendered && unzip -q -o built.apks "splits/*.apk" && ls splits/' || nov "bundletool rendering failed; see the output above."
  bx pair -v "${W}:/w" -- bash -c 'BT=$ANDROID_HOME/build-tools/36.0.0
    cfg() { i=$("$BT/aapt2" dump badging "$1" 2>/dev/null) && p=$(grep "^package: name=.io\.metamask. " <<< "$i") || return 1
      s=$(sed -n "s/.*split=.\([^\x27]*\).*/\1/p" <<< "$p"); echo "${s#config.}"; }
    for o in "$@"; do co=$(cfg "/w/official/$o") || exit 4; m=""
      for b in /w/out/rendered/splits/*.apk; do cb=$(cfg "$b") || exit 4; [[ "$cb" == "$co" ]] && { m="out/rendered/splits/$(basename "$b")"; break; }; done
      echo "$o|$m"; done' _ "${OFFICIAL[@]}" > "${W}/out/pairs.txt" || nov "Pairing official and rendered splits failed."
  mapfile -t PAIRS < "${W}/out/pairs.txt"
fi
[[ ${#PAIRS[@]} -eq ${#OFFICIAL[@]} && ${#PAIRS[@]} -gt 0 ]] || nov "Only ${#PAIRS[@]} of ${#OFFICIAL[@]} official APK(s) paired."

ws_section "COMPARE (every entry; a difference is excluded only with printed evidence)"
cat > "${W}/ctx/compare.sh" <<'EOF'
set -uo pipefail
o="/w/official/$1"; b="/w/$2"; tag="$3"; C=/w/cmp
BT="$ANDROID_HOME/build-tools/36.0.0"; AAPT2="$BT/aapt2"; APKTOOL="java -jar /opt/apktool.jar"
rm -rf /tmp/o /tmp/b; mkdir -p /tmp/o /tmp/b
# unzip exit 1 is a warning only; anything above is no verdict.
unzip -q -o "$o" -d /tmp/o; [[ $? -le 1 ]] || exit 3
unzip -q -o "$b" -d /tmp/b; [[ $? -le 1 ]] || exit 3
chmod -R u+rwX /tmp/o /tmp/b || exit 3
echo "  official: $(sha256sum "$o" | cut -c1-64)  ($(find /tmp/o -type f | wc -l) entries)"
echo "  built:    $(sha256sum "$b" | cut -c1-64)  ($(find /tmp/b -type f | wc -l) entries)"
# diff -rq reports a one-sided directory as one line; expand it.
expand_dirs() { while IFS= read -r l; do
  if [[ "$l" =~ ^Only\ in\ (/tmp/[ob])(/[^:]*)?:\ (.*)$ ]]; then
    r="${BASH_REMATCH[1]}"; d="${BASH_REMATCH[2]#/}"; p="${d:+$d/}${BASH_REMATCH[3]}"
    if [[ -d "$r/$p" ]]; then (cd "$r" && find "$p" -type f | sort | sed "s|^|Only in $r: |"); else printf 'Only in %s: %s\n' "$r" "$p"; fi
    continue; fi
  printf '%s\n' "$l"; done; }
raw="$(diff -rq /tmp/o /tmp/b 2>/tmp/differr)"; r=$?
[[ $r -le 1 && ! -s /tmp/differr ]] || { echo "  diff failed (exit $r)"; exit 3; }
D="$C/diff_${tag}.txt"; expand_dirs <<<"$raw" | grep -v '^$' > "$D"
n=$(grep -c . "$D")
nso=0 nsm=0; : > "$C/native_${tag}.txt"
while IFS= read -r so; do rel="${so#/tmp/o/}"; nso=$((nso+1))
  if [[ -f "/tmp/b/$rel" ]] && cmp -s "$so" "/tmp/b/$rel"; then nsm=$((nsm+1)); continue; fi
  for s in o b; do f="/tmp/$s/$rel"; [[ -f "$f" ]] || { echo "$rel [$s] MISSING" >> "$C/native_${tag}.txt"; continue; }
    cc="$(readelf -p .comment "$f" 2>/dev/null | grep -oE 'clang version [0-9.]+' | head -1)"
    echo "$rel [$s] $(stat -c%s "$f") B; ${cc:-no .comment}" >> "$C/native_${tag}.txt"; done
done < <(find /tmp/o -name '*.so' -type f | sort)
dx="$(cd /tmp/o && ls classes*.dex 2>/dev/null | while read -r f; do cmp -s "$f" "/tmp/b/$f" || printf '%s ' "$f"; done)"
js=""; [[ -f /tmp/o/assets/index.android.bundle ]] && js="$(cmp -s /tmp/o/assets/index.android.bundle /tmp/b/assets/index.android.bundle && echo identical || echo DIFFERS)"
echo "  native libs ${nsm}/${nso} identical (native_${tag}.txt); dex differing: ${dx:-none}; JS bundle: ${js:-none here}"
# Signing: excluded only when official-only, root META-INF/, *.SF/*.RSA/*.DSA/*.EC or MANIFEST.MF.
SIGN_OK='^Only in /tmp/o: META-INF/([^ /]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$'
P_STAMP='^Only in /tmp/o: stamp-cert-sha256$'
P_MANI='^Files /tmp/o/AndroidManifest\.xml and /tmp/b/AndroidManifest\.xml differ$'
P_ARSC='^Files /tmp/o/resources\.arsc and /tmp/b/resources\.arsc differ$'
c_sign=$(grep -cE "$SIGN_OK" "$D") c_stamp=$(grep -cE "$P_STAMP" "$D") c_mani=$(grep -cE "$P_MANI" "$D") c_arsc=$(grep -cE "$P_ARSC" "$D")
a_sign=$c_sign a_stamp=0 a_mani=0 a_arsc=0 tf=0   # tf: counted, unresolved (a tool failed)
[[ $c_sign -eq 0 ]] || echo "      signing: ${c_sign} official-only root META-INF entries excluded"
if [[ $c_stamp -gt 0 ]]; then
  sv="$("$BT/apksigner" verify --verbose "$o" 2>/dev/null)"
  if ! grep -qxE 'Verified for SourceStamp: (true|false)' <<< "$sv"; then tf=$((tf + c_stamp)); echo "      stamp: apksigner failed, counted"
  elif [[ "$(stat -c%s /tmp/o/stamp-cert-sha256)" == 32 ]] && grep -qx 'Verified for SourceStamp: true' <<< "$sv"; then
    a_stamp=$c_stamp; echo "      stamp: official-only 32-byte stamp-cert-sha256, apksigner SourceStamp OK (Play injects it)"
  else echo "      stamp: not earned, counted"; fi
fi
if [[ $c_mani -gt 0 ]]; then
  if "$AAPT2" dump xmltree --file AndroidManifest.xml "$o" > /tmp/mo.txt 2>/dev/null && "$AAPT2" dump xmltree --file AndroidManifest.xml "$b" > /tmp/mb.txt 2>/dev/null; then
    diff /tmp/mo.txt /tmp/mb.txt > "$C/diff_manifest_${tag}.txt"
    # Earned only if the official side minus whole Play nodes (exact name, checked value) is the built manifest.
    python3 -I - <<'PY'
import re, sys
P = {"com.android.stamp.source": r'="https://play\.google\.com/store"', "com.android.stamp.type": r'="STAMP_TYPE_DISTRIBUTION_APK"', "com.android.vending.derived.apk.id": r'=\d+'}
o, b = ([re.sub(r"^(\s*[EN]: .*) \(line=\d+\)$", r"\1", l) for l in open(f"/tmp/m{x}.txt").read().splitlines()] for x in "ob")
ind = lambda l: len(l) - len(l.lstrip())
A = r'\s*A: (?:http://schemas\.android\.com/apk/res/)?android:%s\(0x[0-9a-f]+\)'
keep, i, n = [], 0, 0
while i < len(o):
    j = i + 1
    while j < len(o) and ind(o[j]) > ind(o[i]): j += 1
    k = o[i+1:j]
    if o[i].strip() == "E: meta-data" and len(k) == 2:
        m = re.match(A % "name" + '="([^"]*)"', k[0])
        if m and m[1] in P and re.fullmatch(A % "value" + P[m[1]] + r'( \(Raw: "[^"]*"\))?', k[1]):
            n += 1; i = j; continue
    keep.append(o[i]); i += 1
sys.exit(0 if n and keep == b else 10)
PY
    case $? in
      0) a_mani=$c_mani; echo "      manifest: only official-only Play distribution meta-data" ;;
      10) echo "      manifest: not earned, counted (diff_manifest_${tag}.txt)" ;;
      *) tf=$((tf + c_mani)); echo "      manifest: check failed, counted" ;;
    esac
  else tf=$((tf + c_mani)); echo "      manifest: aapt2 dump failed, counted"; fi
fi
if [[ $c_arsc -gt 0 ]]; then
  if $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/do "$o" >/dev/null 2>&1 \
     && $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/db "$b" >/dev/null 2>&1 && [[ -d /tmp/do/res && -d /tmp/db/res ]]; then
    diff -r /tmp/do/res /tmp/db/res > "$C/diff_resources_decoded_${tag}.txt" 2>&1; rdrc=$?
    # Any decoded difference counts, build ids included (upstream can pin them).
    if (( rdrc > 1 )); then tf=$((tf + c_arsc)); echo "      arsc: diff failed, counted"
    elif (( rdrc == 0 )); then a_arsc=$c_arsc; echo "      arsc: apktool-decoded res/ identical (binary packing only)"
    else echo "      arsc: decoded res/ differs, counted (diff_resources_decoded_${tag}.txt)"; fi
  else tf=$((tf + c_arsc)); echo "      arsc: apktool decode failed, counted"; fi
fi
grep -q 'baseline\.prof' "$D" && echo "      baseline.prof: never accepted (embeds dex checksums), counted"
grep -q 'sentry-debug-meta\.properties' "$D" && echo "      sentry-debug-meta.properties: random ProguardUuid per build, upstream can pin it: counted"
acc=$((a_sign + a_stamp + a_mani + a_arsc)); un=$((n - acc))
[[ $un -ge 0 ]] || exit 3
re="$SIGN_OK"; [[ $a_stamp -eq 0 ]] || re+="|$P_STAMP"; [[ $a_mani -eq 0 ]] || re+="|$P_MANI"; [[ $a_arsc -eq 0 ]] || re+="|$P_ARSC"
grep -vE "$re" "$D" | sed "s|^|${tag}: |" > "$C/counted_${tag}.txt"
echo "TOTALS ${n} ${acc} ${un} ${tf}" > "$C/summary_${tag}.txt"
echo "  raw ${n}, accepted ${acc}, unaccounted ${un}"
EOF
RAW=0 ACC=0 UN=0 TF=0 PAIR_NOTES="" FILES=""
: > "${W}/cmp/counted.txt"; : > "${W}/cmp/raw.txt"
for p in "${PAIRS[@]}"; do
  of="${p%%|*}" bf="${p#*|}" t="${of%.apk}"
  echo; echo "-- ${of} <-> ${bf:-<no counterpart>}"
  if [[ -z "$bf" ]]; then
    RAW=$((RAW+1)) UN=$((UN+1)) TF=$((TF+1)) PAIR_NOTES+="${t}: no built counterpart; "
    echo "${t}: no built counterpart" | tee -a "${W}/cmp/raw.txt" >> "${W}/cmp/counted.txt"; FILES+="${of} - none - UNRESOLVED"$'\n'; continue
  fi
  rc=0; bxlog compare "${W}/cmp/comparison_${t}.log" -v "${W}:/w" -- bash /w/ctx/compare.sh "$of" "$bf" "$t" || rc=$?
  read -r _ r a u f < "${W}/cmp/summary_${t}.txt" 2>/dev/null || true
  [[ "$rc" -eq 0 && "${r:-}" =~ ^[0-9]+$ && "$a" =~ ^[0-9]+$ && "$u" =~ ^[0-9]+$ && "$f" =~ ^[0-9]+$ ]] || nov "Comparison of ${of} failed (exit ${rc}); see ${W}/cmp/comparison_${t}.log."
  [[ "$u" -eq "$(grep -c . "${W}/cmp/counted_${t}.txt" || true)" ]] || nov "Counted entries for ${of} disagree with its totals."
  cat "${W}/cmp/counted_${t}.txt" >> "${W}/cmp/counted.txt"; cat "${W}/cmp/diff_${t}.txt" >> "${W}/cmp/raw.txt"
  RAW=$((RAW+r)) ACC=$((ACC+a)) UN=$((UN+u)) TF=$((TF+f)) PAIR_NOTES+="${t}: raw ${r}, accepted ${a}, unaccounted ${u}; "
  FILES+="${of} - $(ws_sha256 "${W}/${bf}") - $([[ "$u" -eq 0 ]] && echo MATCHES || { [[ "$u" -gt "$f" ]] && echo "DOESN'T MATCH" || echo UNRESOLVED; })"$'\n'
done

ws_section "RESULT"
if [[ -s "${W}/cmp/counted.txt" ]]; then ws_diff_preview "${W}/cmp/counted.txt"; echo "Accepted ones included: ${W}/cmp/raw.txt"; else ws_diff_preview "${W}/cmp/raw.txt"; fi
# Unresolved (a tool failed, or no rendered counterpart) cannot decide the verdict alone (#1036).
[[ "$TF" -eq 0 || "$UN" -gt "$TF" || "$WRAP" == *MISMATCH* ]] || nov "${TF} unresolved and nothing else differs."
TOT="Totals: raw ${RAW}, accepted ${ACC}, unaccounted ${UN} (${TF} of them unresolved)"
if [[ "$WRAP" == *MISMATCH* ]]; then verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (gradle-wrapper.jar matches no published Gradle checksum)"
elif [[ "$UN" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE (every difference earned a class with printed evidence)"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${UN} unaccounted)"; fi
DOT_NOTE="absent"; [[ -z "$DOTENV" ]] || DOT_NOTE="supplied via --dotenv"
d="$([[ "$verdict" == reproducible ]] && echo 'BUILDS MATCH BINARIES' || echo 'BUILDS DO NOT MATCH BINARIES')"$'\n'"${FILES}"
d+="${TOT}"$'\n'"${WRAP}"$'\n'"${C11_NOTE}"
results "$verdict" "$d"
ws_write_yaml "$verdict" "${APP_ID} ${VNAME} (versionCode ${VCODE}; ${MODE}), official ${MAIN} SHA-256 ${APP_HASH}, signer ${SIGNER}.
Built from ${COMMIT} (${REV_SOURCE}). ${TAG_INFO}
Upstream CI steps: set-build-version ${VCODE}, yarn install --immutable, setup:github-ci, build:android:main:prod.
Private inputs: production secrets ${DOT_NOTE}; the TapAndPay SDK (private MetaMask/tap-and-pay-sdk) is absent. Firebase, Braze, Branch, Expo id and build paths read from the official APK.
${PAIR_NOTES}${TOT}.
${WRAP}. ${C11_NOTE}" "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
