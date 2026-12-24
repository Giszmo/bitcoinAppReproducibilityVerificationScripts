#!/usr/bin/env bash
# peachandroid-v0.3.3_build.sh - Peach Bitcoin (Android) reproducible build verification
# Version:          v0.3.3
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-03
# Organization:     WalletScrutiny.com
# App ID:           com.peachbitcoin.peach.mainnet
# Project:          https://github.com/Peach2Peach/peach-app
# Disclaimer: as-is, no warranty; review before running. Not a security audit.
# Steps: two channels. (1) GitHub release APK (app-prod-universal-release.apk or app-prod-<abi>-release.apk):
#   --binary <apk>, or --version alone downloads it from the newest GitHub release of that versionName
#   (--version V-CODE: that build) and checks GitHub's sha256 and the release's sha256 manifest. (2) Google Play
#   splits: --binary <dir> with base.apk + split_config.*.apk. Source: the one tag v<name>(<code>) whose code is
#   the APK's versionCode; names are reused and can be wrong (v0.60.0(404) holds 0.69.0-404). Build as upstream's
#   devUtils/build|bundleAndroidMainnet.sh: npm ci, NODE_ENV=production gradlew assembleProdRelease (APK) or
#   bundleProdRelease (AAB), versionCode set from the APK (upstream sets it locally; git holds an old one), at the
#   checkout and Gradle paths recorded in the official native libs. Splits are rendered from our AAB with
#   bundletool. Compare every entry; exclude only official-only root signing files, Play SourceStamp, Play
#   manifest meta-data and decoded-identical resources, each with printed evidence; never upstream-fixable build
#   ids (Crashlytics mapping_file_id counts). Crashlytics uploads are off; upstream's extra "react-native bundle"
#   into src/main/assets and "gradlew clean" are not run.
#   Private input: .env.production (not in git). Defaults: the endpoints seen in the 0.69.0 (409) bundle;
#   --dotenv FILE replaces them.
#   Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict; network, mirror, tool or
#   download failures and killed steps give no verdict and no YAML (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_NAME="peachandroid-v0.3.3_build.sh"
SCRIPT_VERSION="v0.3.3"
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


APP_ID="com.peachbitcoin.peach.mainnet"
REPO_URL="https://github.com/Peach2Peach/peach-app"
API_URL="https://api.github.com/repos/Peach2Peach/peach-app/releases?per_page=100"
DEF_SRC="/Users/alexbrou/Code/peach2peach/peach-app" DEF_GRADLE="/Users/alexbrou/.gradle"
BASE_IMG="docker.io/library/node:20.20.2-bookworm@sha256:8f693eaa7e0a8e71560c9a82b55fd54c2ae920a2ba5d2cde28bac7d1c01c9ba5"
BUNDLETOOL_VERSION="1.18.3" BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUILDLOCK_REV="6eb3c49f860de9b6fbe152cb0c71dd9a4413a979"
BUILDLOCK_SHA256="fc1d41a45cd1fb455edab9478078c827937761c85966272f4487930f718f8812"
# Checks build-lock.json; prints the Gradle artifact count.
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
# Picks the newest release of VERSION (or build CODE) with ASSET and a sha256 manifest.
read -r -d '' REL_PICK <<'PY' || true
import json, re, sys
rels, ver, code, asset = json.load(open(sys.argv[1])), sys.argv[2], sys.argv[3], sys.argv[4]
hits = []
for r in rels:
    a = {x["name"]: x for x in r.get("assets", [])}
    ms = [(m, n) for n in a for m in [re.fullmatch(r"manifest-peach-%s-(\d+)\.txt" % re.escape(ver), n)] if m]
    if len(ms) == 1 and not r.get("draft") and code in ("", ms[0][0][1]) and asset in a:
        hits.append((int(ms[0][0][1]), r["tag_name"], a[asset], a[ms[0][1]]))
if not hits: sys.exit(1)
c, t, x, m = max(hits, key=lambda h: h[0])
print(c, t, (x.get("digest") or "").removeprefix("sha256:"), x["browser_download_url"], m["browser_download_url"])
PY
# .env.production is not in git; endpoints as in the 0.69.0 (409) bundle (--dotenv replaces them).
ENV_DEFAULT='NETWORK=bitcoin
DEV=false
API_URL=https://api.peachbitcoin.com
GROUPHUG_URL=https://grouphug.peachbitcoin.com
BLOCKEXPLORER=https://electrum.peachbitcoin.com
ESPLORA_URL=https://electrum.peachbitcoin.com
ESPLORA_URL_2=https://electrum2.peachbitcoin.com
NODE_TYPE=Esplora'

VERSION="" WANT_CODE="" BINARY="" ARCH="" REV_ARG="" DOTENV="" W="" BG_PID="" HASHES=() BUILD_LOCK_FILE=""
VNAME="" VCODE="" SIGNER="" APP_HASH="" COMMIT="" REV_SOURCE="" TAG_INFO="" MODE="" DL_NOTE="" DL_CODE=""

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>[-<code>]] [--arch <abi>] [--type <t>] [--commit <sha>] [--dotenv <file>]
  --binary, --apk  a GitHub release APK, or a directory of Play splits (base.apk + split_config.*.apk)
  --version        versionName, read from the APK when omitted; alone: downloads the GitHub release APK of the
                   newest build of it (or of build <code>): arm64-v8a APK with --arch arm64-v8a, else universal
  --arch           optional; must be an ABI of the APK or of the split set
  --type           accepted, unused
  --commit         build this commit (7-40 hex) instead of the tag of the APK's versionCode
  --dotenv         .env.production to use instead of the script's defaults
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
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9][0-9A-Za-z._-]*$ ]] || inv "Unsafe version string: ${VERSION}"
if [[ "$VERSION" =~ ^([0-9][0-9.]*)-([0-9]+)$ ]]; then VERSION="${BASH_REMATCH[1]}" WANT_CODE="${BASH_REMATCH[2]}"; fi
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
      [[ ${#OFFICIAL[@]} -gt 1 ]] || { BINARY="${BINARY}/base.apk"; OFFICIAL=(); }   # base.apk alone (Zapstore): one APK
    else
      mapfile -t apks < <(find "$BINARY" -maxdepth 1 -type f -name '*.apk')
      [[ "${#apks[@]}" -eq 1 ]] || inv "--binary directory needs base.apk + split_config.*.apk, or exactly one APK."
      BINARY="${apks[0]}"
    fi
  fi
  if [[ -f "$BINARY" ]]; then [[ "$BINARY" == *.apk ]] || inv "--binary file must be an .apk: ${BINARY}"; OFFICIAL=("$(basename "$BINARY")"); fi
  [[ ${#OFFICIAL[@]} -gt 0 ]] || inv "--binary is neither an APK nor a directory: ${BINARY}"
fi
MODE=apk; [[ ${#OFFICIAL[@]} -le 1 ]] || MODE=splits
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|x86) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
[[ -z "$REV_ARG" || "$REV_ARG" =~ ^[0-9a-fA-F]{7,40}$ ]] || inv "--commit must be 7-40 hex characters (got: '${REV_ARG}')."
if [[ -n "$DOTENV" ]]; then [[ -f "$DOTENV" ]] || inv "--dotenv file not found: ${DOTENV}"; DOTENV="$(realpath "$DOTENV")"; fi

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
MEM_ARGS=(); if [[ "$WS_ENGINE" == docker ]]; then MEM_LIMIT="${MEM_LIMIT-40g}"; [[ -z "$MEM_LIMIT" ]] || MEM_ARGS=(--memory="$MEM_LIMIT"); MEM_ARGS+=(--ulimit nofile=65536:65536); fi
IMG="localhost/ws-peach:${WS_RUN_ID}"
ws_workspace peach "${VERSION:-apk}"
W="$WS_WORKDIR"
mkdir -p "${W}/ctx" "${W}/official" "${W}/src" "${W}/gradle-home" "${W}/out" "${W}/cmp" "${W}/bl-staging" || nov "Cannot populate ${W}."
for c in api dl meta build render pair lock-get lock lock-check compare; do ws_track_container "peach-${WS_RUN_ID}-${c}"; done
if [[ -n "$DOTENV" ]]; then cp "$DOTENV" "${W}/ctx/dotenv"; else printf '%s\n' "$ENV_DEFAULT" > "${W}/ctx/dotenv"; fi || nov "Cannot write ${W}/ctx/dotenv."

# Background + wait: a signal acts at once; the exit hook reaps it.
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
ws_cleanup_hook() { [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true; }
# bx STAGE [run options] -- CMD...: a named container in the build image, as the caller.
bx() {
  local n="peach-${WS_RUN_ID}-$1"; local -a o=(); shift
  while [[ $# -gt 0 && "$1" != -- ]]; do o+=("$1"); shift; done; shift
  # shellcheck disable=SC2046
  ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/tmp/h -w /tmp/h "${o[@]}" "$IMG" "$@"
}
# bxlog STAGE LOG [run options] -- CMD...: bx in the background, to the terminal and LOG; 90 if LOG unwritten.
bxlog() {
  local s="$1" l="$2" rc=0; shift 2
  bg_wait bash -c 'l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" bx "$s" "$@" || rc=$?
  return $rc
}
export -f bx ws_ctr ws_user_flags; export IMG WS_RUN_ID

ws_section "BUILD IMAGE (node 20.20.2-bookworm by digest; Temurin 17; upstream's SDK, NDK and CMake pins)"
# Node 20 = the CI matrix (engines: >=20). Temurin 17 for Gradle 9.0 and RN 0.82. SDK 36, build-tools 36.0.0,
# NDK 27.1.12297006 = android/build.gradle; CMake 3.22.1 = RN's default. SDK writable for AGP.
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
RUN mkdir -p /tmp/h /tmp/afw && chmod 0777 /tmp/h /tmp/afw
EOF
ws_track_image "$IMG"
bargs=(-f "${W}/ctx/Dockerfile" -t "$IMG"); [[ "$WS_ENGINE" != podman ]] || bargs=(--format docker "${bargs[@]}")
bg_wait "${CTR[@]}" build "${bargs[@]}" "${W}/ctx" || nov "Build image failed (network, apt, mirror or registry?); see the output above."
ws_ok "Image ${IMG} built (per-run, removed at exit)."

if [[ -z "$BINARY" ]]; then
  asset=app-prod-universal-release.apk; [[ "$ARCH" != arm64-v8a ]] || asset=app-prod-arm64-v8a-release.apk
  ws_section "OFFICIAL APK (GitHub release of ${VERSION}${WANT_CODE:+ build ${WANT_CODE}}, ${asset})"
  # GITHUB_TOKEN is passed by name only; it goes into a private wgetrc in the container (printf is a
  # builtin), never on a command line; no redirects, so it reaches api.github.com only.
  bx api -e GITHUB_TOKEN -- sh -c 'umask 077; c="$(mktemp)" || exit 9
    if [ -n "${GITHUB_TOKEN:-}" ]; then printf "header = Authorization: Bearer %s\n" "$GITHUB_TOKEN" > "$c" || exit 9; fi
    wget --config="$c" --max-redirect=0 -q -O - --tries=3 --timeout=60 "$1"; r=$?; rm -f "$c"; exit $r' \
    sh "$API_URL" > "${W}/out/releases.json" || nov "GitHub API request for the releases failed (network or rate limit)."
  read -r code tag want url murl <<< "$(bx api -v "${W}/out:/o:ro" -- python3 -I -c "$REL_PICK" /o/releases.json "$VERSION" "$WANT_CODE" "$asset" || true)"
  [[ "$code" =~ ^[0-9]+$ && "$want" =~ ^[0-9a-f]{64}$ && "$url" == https://github.com/* && "$murl" == https://github.com/* ]] \
    || nov "No GitHub release of ${VERSION}${WANT_CODE:+ build ${WANT_CODE}} with ${asset}, a published sha256 and a manifest."
  ws_info "Release ${tag}: ${asset} (published sha256 ${want})..."
  bx dl -v "${W}:/w" -- sh -c 'wget -q -O "/w/official/$1" --tries=3 --timeout=600 "$2" && wget -q -O /w/out/manifest.txt --tries=3 --timeout=60 "$3"' \
    sh "$asset" "$url" "$murl" || nov "Download of ${asset} or its manifest failed."
  got="$(ws_sha256 "${W}/official/${asset}")"
  [[ "$got" == "$want" ]] || { rm -f "${W}/official/${asset}"; nov "sha256 mismatch for ${asset}: expected ${want}, got ${got}."; }
  grep -qxE "${got}  (\*)?${asset}" "${W}/out/manifest.txt" || nov "${asset} (${got}) is not in the release's ${murl##*/}."
  OFFICIAL=("$asset"); HASHES=("$got"); DL_CODE="$code"
  DL_NOTE="Downloaded from release ${tag}; sha256 matches GitHub's digest and ${murl##*/} (its .sig not checked)."
elif [[ "$MODE" == splits ]]; then
  for f in "${OFFICIAL[@]}"; do cp "${BINARY}/${f}" "${W}/official/" || nov "Cannot copy ${f}."; done
else
  cp "$BINARY" "${W}/official/" || nov "Cannot copy ${BINARY}."
fi
MAIN="${OFFICIAL[0]}"
APP_HASH="$(ws_sha256 "${W}/official/${MAIN}")"

ws_section "OFFICIAL APK METADATA (and the build paths recorded in it)"
cat > "${W}/ctx/meta.sh" <<'EOF'
BT="$ANDROID_HOME/build-tools/36.0.0" O=/w/out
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
  # Build paths in the native libs: checkout root (cut at the first node_modules), Gradle home.
  for so in $(unzip -Z1 "$A" 'lib/*.so' 2>/dev/null); do unzip -p "$A" "$so" | strings; done > /tmp/s.txt 2>/dev/null
  r="$(grep -oE '(/[A-Za-z0-9._-]+)+/node_modules/' /tmp/s.txt | grep -v '/\.gradle/' | sed 's|/node_modules/.*||' | sort | uniq -c | sort -rn | awk 'NR==1{print $2}')"
  [[ -z "$r" ]] || echo "src_root=${r}" >> $O/inputs.txt
  gh="$(grep -oE '/[A-Za-z0-9._/-]+/\.gradle/caches/' /tmp/s.txt | sort | uniq -c | sort -rn | awk 'NR==1{print $2}')"
  [[ -z "$gh" ]] || echo "gradle_home=${gh%/caches/}" >> $O/inputs.txt
done
exit 0
EOF
bx meta -v "${W}:/w" -- bash /w/ctx/meta.sh "${OFFICIAL[@]}" || nov "APK metadata read failed (aapt2 or apksigner verify); see the output above."
IFS='|' read -r _ pkg VNAME VCODE main_split MAIN_ABIS MIN_SDK SIGNER <<< "$(grep "^${MAIN}|" "${W}/out/apks.txt" | head -1 || true)"
[[ -n "$pkg" && "$(grep -c . "${W}/out/apks.txt" || true)" -eq ${#OFFICIAL[@]} ]] || nov "Could not read the manifest of every official APK."
[[ "$(awk -F'|' -v a="$APP_ID" '$2 != a' "${W}/out/apks.txt" | wc -l)" -eq 0 ]] || inv "Not every official APK is ${APP_ID} (see [META] lines)."
[[ -z "$main_split" ]] || inv "${MAIN} is config split '${main_split}', not a base or release APK."
[[ "$SIGNER" =~ ^[0-9a-f]{64}$ ]] || nov "No verified signer for ${MAIN}."
[[ -n "$VNAME" && "$VNAME" =~ ^[0-9][0-9A-Za-z._-]*$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read a usable versionName/versionCode (${VNAME}/${VCODE})."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
[[ -z "$WANT_CODE" || "$WANT_CODE" == "$VCODE" ]] || inv "--version build ${WANT_CODE} does not match the APK's versionCode ${VCODE}."
[[ -z "$DL_CODE" || "$DL_CODE" == "$VCODE" ]] || nov "The release's manifest names build ${DL_CODE}, its APK says ${VCODE}."
VERSION="$VNAME"
ALL_ABIS="$(cut -d'|' -f6 "${W}/out/apks.txt" | tr ',' '\n' | grep . | sort -u | paste -sd' ' - || true)"
[[ -z "$ARCH" || " ${ALL_ABIS} " == *" ${ARCH} "* ]] || inv "--arch ${ARCH} is not among the official ABIs (${ALL_ABIS:-none})."
inp() { sed -n "s/^$1=//p" "${W}/out/inputs.txt" | grep -v '^$' | head -1 || true; }
SRC_ROOT="$(inp src_root)" GRADLE_HOME="$(inp gradle_home)"
# A recovered path is a mount target: it must not shadow the image's directories.
SYS_RE='^/(bin|boot|dev|etc|lib|lib32|lib64|opt|proc|run|sbin|sys|tmp|usr|var|w)(/|$)|/\.\.?(/|$)'
[[ "$SRC_ROOT" =~ ^/[A-Za-z0-9._/-]+$ && ! "$SRC_ROOT" =~ $SYS_RE ]] || { ws_warn "No usable checkout path in the official libs ('${SRC_ROOT}'); using ${DEF_SRC}"; SRC_ROOT="$DEF_SRC"; }
[[ "$GRADLE_HOME" =~ ^/[A-Za-z0-9._/-]+$ && ! "$GRADLE_HOME" =~ $SYS_RE ]] || { ws_warn "No usable Gradle home in the official libs ('${GRADLE_HOME}'); using ${DEF_GRADLE}"; GRADLE_HOME="$DEF_GRADLE"; }
ws_ok "${APP_ID} ${VNAME} (versionCode ${VCODE}; ${MODE}, ${#OFFICIAL[@]} file(s)), signer ${SIGNER}, sha256 ${APP_HASH}"
ws_info "Build paths: checkout ${SRC_ROOT}, Gradle home ${GRADLE_HOME}"
ABIS=() DEN="" LOCS=() TASK=bundleProdRelease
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
else
  # GitHub releases: per-ABI APK or universal (all four), as upstream's splits.abi builds them.
  [[ -n "$MAIN_ABIS" ]] || inv "${MAIN} has no native code: not a GitHub release APK (a Play base.apk needs its splits)."
  TASK=assembleProdRelease BUILT="out/apk/app-prod-universal-release.apk"
  [[ "$MAIN_ABIS" == *,* ]] || BUILT="out/apk/app-prod-${MAIN_ABIS}-release.apk"
fi
if [[ -n "$REV_ARG" ]]; then REV_SOURCE="--commit ${REV_ARG}"; else REV_SOURCE="tag of build ${VCODE}"; fi

# Exit codes: 10 clone or submodule, 11 revision missing, 12 checkout, 13 npm ci, 15 gradle,
# 16 no Gradle checksum list (network), 17 no output, 18 local setup step, 19 .env key missing.
cat > "${W}/ctx/build.sh" <<'EOF'
set -uo pipefail
umask 022
git config --global --add safe.directory '*'
# package-lock has Peach's public git dependencies as git+ssh: fetch them over https.
git config --global url.https://github.com/.insteadOf ssh://git@github.com/
git config --global --add url.https://github.com/.insteadOf git@github.com:
echo "=== Clone ${REPO_URL} === $(date)"
git clone -q --filter=blob:none "$REPO_URL" "$SRC" || exit 10
cd "$SRC" || exit 10
# versionName is reused and tag names can be wrong: match the versionCode in v<name>(<code>).
t="$(git tag -l | grep -E "^v[0-9][0-9.]*-?\(${VCODE}\)$" || true)"; n="$(grep -c . <<< "$t" || true)"
if [[ -n "$REV" ]]; then
  c="$(git rev-parse -q --verify "${REV}^{commit}")" || { git fetch -q origin "$REV" 2>/dev/null; c="$(git rev-parse -q --verify "${REV}^{commit}")"; }
  [[ -n "$c" ]] || { echo "Revision ${REV} is not in ${REPO_URL}."; exit 11; }
else
  [[ "$n" -eq 1 ]] || { echo "Tags for build ${VCODE}: ${n} (${t//$'\n'/ })"; exit 11; }
  c="$(git rev-parse "refs/tags/${t}^{commit}")" || exit 11
fi
git checkout -q "$c" || exit 12
git submodule update -q --init --recursive || exit 10
git rev-parse HEAD > /w/out/commit.txt
if [[ "$n" -eq 1 ]]; then
  ty="$(git cat-file -t "refs/tags/$t")"; tc="$(git rev-parse "$t^{commit}")"; tn="${t#v}"; tn="${tn%%[-(]*}"
  sg=unsigned; git cat-file -p "refs/tags/$t" 2>/dev/null | grep -q 'BEGIN \(PGP\|SSH\) SIGNATURE' && sg="signature present, not verified"
  echo "Tag $t: $([[ $ty == tag ]] && echo annotated, || echo lightweight, commit) ${sg}, commit ${tc:0:10}$([[ "$tc" == "$c" ]] && echo ', the built commit' || echo ', NOT the built commit')$([[ "$tn" == "$VNAME" ]] || echo "; its name says ${tn}, the APK ${VNAME}")" > /w/out/tag.txt
else echo "Tags for build ${VCODE}: ${n}" > /w/out/tag.txt; fi
echo "=== Revision under build: $(git log -1 --format='%H %ci %s' | cut -c1-120)"
gv="$(sed -n 's/^ *versionName "\(.*\)"/\1/p' android/app/build.gradle | head -1)"
[[ "$gv" == "$VNAME" ]] || echo "WARNING: build.gradle declares versionName ${gv}, the APK is ${VNAME}"
# versionCode is not in git: upstream raises it locally before a release.
sed -i -E "s/^( *versionCode )[0-9]+ *$/\1${VCODE}/" android/app/build.gradle
grep -qE "^ *versionCode ${VCODE}$" android/app/build.gradle || exit 18
# C11: a committed build tool, checked against Gradle's published checksums.
wv="$(sed -n 's/^distributionUrl=.*gradle-\([0-9][0-9.]*\)-\(bin\|all\)\.zip$/\1/p' android/gradle/wrapper/gradle-wrapper.properties)"
got="$(sha256sum android/gradle/wrapper/gradle-wrapper.jar | cut -d' ' -f1)"
[[ "$got" =~ ^[0-9a-f]{64}$ ]] || exit 18
curl -fsSL --retry 3 --max-time 120 -o /tmp/gv.json https://services.gradle.org/versions/all || exit 16
m="$(python3 -I - "$got" <<'PY'
import json, sys
w = [(v["version"], v["wrapperChecksum"]) for v in json.load(open("/tmp/gv.json")) if v.get("wrapperChecksum") and not v.get("snapshot")]
if len(w) < 100: sys.exit(1)
print(" ".join(a for a, h in w if h == sys.argv[1]))
PY
)" || exit 16
if [[ -n "$m" ]]; then m="is the published wrapper jar of Gradle ${m}"; else m="MISMATCH: no Gradle release publishes this checksum"; fi
echo "gradle-wrapper.jar sha256 ${got} ${m} (gradle-wrapper.properties: ${wv:-unknown})" | tee /w/out/wrapper.txt
cp /w/ctx/dotenv .env.production || exit 18
echo "  .env.production keys: $(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' .env.production | paste -sd' ' -)"
# A missing key fails the bundle (allowUndefined: false): bad input, not the source.
python3 -I - <<'PY' || exit 19
import pathlib, re, sys
need = set()
for p in pathlib.Path("src").rglob("*.ts*"):
    for m in re.finditer(r'import\s*\{([^}]*)\}\s*from\s*["\']@env["\']', p.read_text(errors="ignore")):
        need |= {x.strip() for x in m[1].split(",") if x.strip()}
miss = sorted(need - {l.split("=", 1)[0].strip() for l in open(".env.production") if "=" in l})
if miss: sys.exit("  .env.production lacks: " + " ".join(miss))
PY
echo "=== Toolchain: node $(node --version), npm $(npm --version), $(java -version 2>&1 | head -1)"
step() { local n="$1" l="$2"; shift 2; echo "=== $* === $(date)"; "$@" > "$l" 2>&1 || { echo "step exit $?" >> "$l"; tail -n 40 "$l"; exit "$n"; }; tail -n 2 "$l"; }
step 13 /w/out/npm-ci.log npm ci
# C11 inventory: binaries committed or in Peach2Peach's own npm git dependencies (Android).
{ git ls-files -z -- '*.so' '*.a' '*.aar' '*.jar' '*.wasm' | grep -zv '^android/gradle/wrapper/gradle-wrapper\.jar$' | xargs -0 -r sha256sum
  python3 -I -c 'import json; [print(k) for k, v in json.load(open("package-lock.json"))["packages"].items() if "github.com/Peach2Peach/" in v.get("resolved", "")]' \
    | while IFS= read -r d; do [[ ! -d "$d" ]] || find "$d" -type f \( -name '*.so' -o -name '*.a' -o -name '*.aar' -o -name '*.jar' -o -name '*.wasm' \) ! -path '*/ios/*'; done \
    | sort | tr '\n' '\0' | xargs -0 -r sha256sum; } > /w/out/c11.txt || exit 18
printf 'sdk.dir=%s\n' "$ANDROID_HOME" > android/local.properties
# Throwaway release key via upstream's MYAPP_RELEASE_* properties; Crashlytics uploads off.
keytool -genkeypair -keystore /tmp/h/ws.keystore -storetype PKCS12 -alias ws -storepass wsverify -keypass wsverify \
  -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=WalletScrutiny" >/dev/null 2>&1 || exit 18
echo 'gradle.beforeProject { p -> p.tasks.configureEach { t -> if (t.name.startsWith("uploadCrashlytics")) t.enabled = false } }' > /tmp/h/init.gradle
cd android || exit 18
# Upstream's 2 GB heap runs out when packaging on many cores; the task then hangs.
export NODE_ENV=production JAVA_TOOL_OPTIONS=-Djava.util.concurrent.ForkJoinPool.common.parallelism=8
step 15 /w/out/gradle-build.log ./gradlew --no-daemon -I /tmp/h/init.gradle "$TASK" -Dorg.gradle.jvmargs=-Xmx4g -PMYAPP_RELEASE_STORE_FILE=/tmp/h/ws.keystore \
  -PMYAPP_RELEASE_STORE_PASSWORD=wsverify -PMYAPP_RELEASE_KEY_ALIAS=ws -PMYAPP_RELEASE_KEY_PASSWORD=wsverify
if [[ "$TASK" == bundleProdRelease ]]; then cp app/build/outputs/bundle/prodRelease/app-prod-release.aab /w/out/app-release.aab || exit 17
else mkdir -p /w/out/apk && cp app/build/outputs/apk/prod/release/app-prod-*-release.apk /w/out/apk/ || exit 17; fi
find /w/out -maxdepth 2 \( -name '*.aab' -o -name '*.apk' \) -exec sha256sum {} + | sed 's/^/  /'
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
  [[ ! -f "${W}/out/app-release.aab" ]] || echo "  built AAB (evidence only): $(ws_sha256 "${W}/out/app-release.aab")"
  [[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
ftbfs() {
  ws_error "$1"
  results ftbfs "(no build to compare: $1)"
  ws_write_yaml ftbfs "${APP_ID} ${VNAME} (versionCode ${VCODE}) at ${COMMIT:-unknown} (${REV_SOURCE}): $1 Official ${MAIN} SHA-256 ${APP_HASH}." "${HASHES[@]}"
  exit 1
}
# ftbfs only on a specific diagnostic; network, killed, unknown: no verdict.
NET_RE='^step exit (12[6-9]|1[3-9][0-9]|2[0-9][0-9])|^Killed|SIGKILL|exit (code|value) 137|heap out of memory|ETIMEDOUT|ECONNRESET|ECONNREFUSED|EAI_AGAIN|ENOTFOUND|ENETUNREACH|EHOSTUNREACH|socket hang up|getaddrinfo|RequestError:|Request failed with status|([Ss]tatus|[Rr]esponse) [Cc]ode:? [45][0-9][0-9]|fetch failed|HTTP(/[0-9.]+)?( error)? [45][0-9][0-9]|Could not resolve host|unable to access|Could not read from remote|Connection (timed out|reset|refused)|TLS (connection|handshake)|ENOSPC|ENOMEM|No space left|EMFILE|is not defined in \.env'
fail_kind() {
  local hit
  hit="$(grep -m1 -E "$NET_RE" "$1" 2>/dev/null || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"
  elif [[ "$2" == npm ]] && grep -qE 'EUSAGE|in sync\. Please update your lock file|Missing: .* from lock file|Invalid: lock file|Failed to apply patch' "$1" 2>/dev/null; then echo source
  elif [[ "$2" == gradle ]]; then
    local k; k="$(ws_gradle_failure_kind "$1")"
    if [[ "$k" == unknown ]] && grep -qE 'Unable to resolve module|SyntaxError: /[^ ]+\.(jsx?|tsx?|json): ' "$1" 2>/dev/null; then echo source; else echo "$k"; fi
  else echo unknown; fi
}

ws_section "BUILD (clone, npm ci, NODE_ENV=production gradlew ${TASK})"
rc=0
bxlog build "${W}/build.log" "${MEM_ARGS[@]}" -e "GRADLE_USER_HOME=${GRADLE_HOME}" -e "TASK=${TASK}" \
  -e "REPO_URL=${REPO_URL}" -e "SRC=${SRC_ROOT}" -e "VNAME=${VNAME}" -e "VCODE=${VCODE}" -e "REV=${REV_ARG}" \
  -v "${W}:/w" -v "${W}/src:${SRC_ROOT}" -v "${W}/gradle-home:${GRADLE_HOME}" -- bash /w/ctx/build.sh || rc=$?
COMMIT="$(cat "${W}/out/commit.txt" 2>/dev/null || true)"
TAG_INFO="$(cat "${W}/out/tag.txt" 2>/dev/null || true)"
L="${W}/out"
case "$rc" in
  0) ;;
  10) nov "git clone of ${REPO_URL} or its submodule failed (network?)." ;;
  11) [[ -z "$REV_ARG" ]] || inv "--commit ${REV_ARG} is not a commit in ${REPO_URL}."
      nov "No single tag v<name>(${VCODE}) in ${REPO_URL}: the APK cannot be matched to published source. Nothing was built." ;;
  12) nov "Checkout of ${COMMIT:-the revision} failed." ;;
  13) k="$(fail_kind "$L/npm-ci.log" npm)"; [[ "$k" == source ]] || nov "npm ci failed (${k}); no verdict. Log: $L/npm-ci.log"
      ftbfs "npm ci failed: package-lock.json does not match package.json, or an upstream patch does not apply." ;;
  15) k="$(fail_kind "$L/gradle-build.log" gradle)"; [[ "$k" == source ]] || nov "gradlew ${TASK} failed (${k}); no verdict. Log: $L/gradle-build.log"
      ftbfs "gradlew ${TASK} failed with a compiler, resource or bundler error." ;;
  16) nov "Could not read Gradle's published gradle-wrapper.jar checksums (network?)." ;;
  17) nov "The build succeeded but its APK/AAB output is missing." ;;
  19) inv ".env.production lacks keys the source imports from @env (see above); fix --dotenv." ;;
  18) nov "A local setup step (versionCode, .env.production, C11 inventory, keytool) failed." ;;
  *) nov "Build container exited ${rc} (not run, killed or log not written); no verdict. Log: ${W}/build.log" ;;
esac
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the built commit."
WRAP="$(cat "${W}/out/wrapper.txt" 2>/dev/null || true)"
[[ -n "$WRAP" ]] || nov "No gradle-wrapper.jar check result."
[[ -f "${W}/out/c11.txt" ]] || nov "No C11 inventory written."
C11_N="$(grep -c . "${W}/out/c11.txt" || true)"
if [[ "$C11_N" -eq 0 ]]; then C11_NOTE="Prebuilt .so/.a/.aar/.jar/.wasm committed or from Peach2Peach's own packages: none."
else C11_NOTE="Prebuilt binaries committed or from Peach2Peach's own packages, NOT rebuilt (C11 rollout): $(awk '{printf "%s %s; ", $2, $1}' "${W}/out/c11.txt")"; fi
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
  PAIRS=("${MAIN}|${BUILT}")
  [[ -f "${W}/${BUILT}" ]] || nov "The build produced no ${BUILT##*/} for the official ${MAIN_ABIS} APK."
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
    cfg() { i=$("$BT/aapt2" dump badging "$1" 2>/dev/null) && p=$(grep "^package: name=.com\.peachbitcoin\.peach\.mainnet. " <<< "$i") || return 1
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
# unzip exit 1 is a warning; above that is no verdict.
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
ENV_NOTE="script defaults (endpoints seen in the 0.69.0 (409) bundle)"; [[ -z "$DOTENV" ]] || ENV_NOTE="supplied via --dotenv"
d="$([[ "$verdict" == reproducible ]] && echo 'BUILDS MATCH BINARIES' || echo 'BUILDS DO NOT MATCH BINARIES')"$'\n'"${FILES}"
d+="${TOT}"$'\n'"${WRAP}"$'\n'"${C11_NOTE}"
results "$verdict" "$d"
ws_write_yaml "$verdict" "${APP_ID} ${VNAME} (versionCode ${VCODE}; ${MODE}), official ${MAIN} SHA-256 ${APP_HASH}, signer ${SIGNER}.${DL_NOTE:+ ${DL_NOTE}}
Built from ${COMMIT} (${REV_SOURCE}). ${TAG_INFO}
Upstream steps: versionCode ${VCODE} set in build.gradle, npm ci, NODE_ENV=production gradlew ${TASK}; Crashlytics upload tasks disabled; upstream's separate react-native bundle and gradlew clean not run.
Private input: .env.production (not in git) from ${ENV_NOTE}. Build paths read from the official APK: ${SRC_ROOT}, ${GRADLE_HOME}.
${PAIR_NOTES}${TOT}.
${WRAP}. ${C11_NOTE}" "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
