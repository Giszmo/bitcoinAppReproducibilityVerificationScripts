#!/usr/bin/env bash
# adamantandroid-v0.1.0_build.sh - ADAMANT Messenger (Android) reproducible build verification
# Version:          v0.1.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-04
# Organization:     WalletScrutiny.com
# App ID:           im.adamant.adamantmessengerpwa
# Project:          https://github.com/Adamant-im/adamant-im
# Disclaimer: as-is, no warranty; review before running. Not a security audit.
# Not the desktop script (adamant-v0.2.1_build.sh, AppImage); this one is Android only.
# Steps: two channels. (1) GitHub release APK (ADAMANT.Messenger-<v>-signed.apk): --binary <apk>, or --version
#   alone downloads it from release v<v> and checks GitHub's sha256. (2) Google Play splits: --binary <dir> with
#   base.apk + split_config.*.apk. Source: tag v<versionName> (versionCode is computed from package.json by
#   upstream's build.gradle). Build as upstream's .github/workflows/capacitor-android.yml: Node 24 + the npm of
#   "packageManager", npm ci, schema:generate, android:prebuild (vue-tsc + vite), cap sync, then gradlew
#   assembleRelease (APK) or bundleRelease (AAB), JDK 21, at CI's checkout path, with BUILD_BRANCH and BUILD_AUTHOR
#   read from the build stamp in the official JS (upstream's buildInfoPlugin); its commit is checked against ours. Its buildDate is the CI build time, which upstream
#   can fix: never copied, it stays a counted difference; a check names it when it is the only one. Not signed: signing adds only
#   official-side META-INF files. Splits are rendered from our AAB with bundletool. Compare every entry; exclude
#   only official-only root signing files, Play SourceStamp, Play manifest meta-data and decoded-identical
#   resources, each with printed evidence. The app has no native code: --arch is checked, never needed.
#   Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict; network, mirror, tool or
#   download failures and killed steps give no verdict and no YAML (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_NAME="adamantandroid-v0.1.0_build.sh"
SCRIPT_VERSION="v0.1.0"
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


APP_ID="im.adamant.adamantmessengerpwa"
REPO_URL="https://github.com/Adamant-im/adamant-im"
API_URL="https://api.github.com/repos/Adamant-im/adamant-im/releases/tags"
# Upstream CI paths (ubuntu-latest runner): checkout and Gradle home.
SRC_ROOT="/home/runner/work/adamant-im/adamant-im" GRADLE_HOME="/home/runner/.gradle"
# Node 24.19.0 = the desktop script's pin for the same CI (.nvmrc: v24).
BASE_IMG="docker.io/library/node:24.19.0-bookworm@sha256:107ceb6ad85808049dccef12414bf17b08eceb299eaf755c0339dc5fc8958d6b"
BUNDLETOOL_VERSION="1.18.3" BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUILDLOCK_REV="6eb3c49f860de9b6fbe152cb0c71dd9a4413a979"
BUILDLOCK_SHA256="fc1d41a45cd1fb455edab9478078c827937761c85966272f4487930f718f8812"
BT_VER="35.0.0"   # AGP 8.13's default build-tools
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

# Is the build time the only difference? Official JS with the official buildDate swapped for ours must equal the
# built JS; index.html and the service worker must match once the JS name (and index.html's revision) is swapped.
read -r -d '' STAMP_CHECK <<'EOF' || true
import re, sys, zipfile
o, b, counted = zipfile.ZipFile(sys.argv[1]), zipfile.ZipFile(sys.argv[2]), open(sys.argv[3]).read().splitlines()
js = lambda z: [n for n in z.namelist() if re.fullmatch(r"assets/public/assets/index-[A-Za-z0-9_-]+\.js", n)]
S = rb"(,buildDate:`)(\d{4}-\d\d-\d\d \d\d:\d\d)(`)"
oj, bj = js(o), js(b)
if len(oj) != 1 or len(bj) != 1: sys.exit(1)
ox, bx = o.read(oj[0]), b.read(bj[0])
od, bd = re.findall(S, ox), re.findall(S, bx)
if len(od) != 1 or len(bd) != 1 or od[0][1] == bd[0][1]: sys.exit(1)
if re.sub(S, lambda m: m[1] + bd[0][1] + m[3], ox) != bx: sys.exit(1)
on, bn = (x.rsplit("/", 1)[1].encode() for x in (oj[0], bj[0]))
for f in ("index.html", "service-worker.js"):
    f = "assets/public/" + f
    x, y = o.read(f).replace(on, bn), b.read(f)
    if f.endswith(".js"): x, y = (re.sub(rb'(url:"index\.html",revision:")[0-9a-f]{32}"', rb'\1"', v) for v in (x, y))
    if x != y: sys.exit(1)
ok = re.compile(r"[^:]+: (Only in /tmp/[ob]: assets/public/assets/index-[A-Za-z0-9_-]+\.js|Files /tmp/o/assets/public/(index\.html|service-worker\.js) and /tmp/b/\S+ differ)$")
if not counted or not all(ok.match(l) for l in counted): sys.exit(1)
print(f"Only difference: the build time in the JS build stamp ({oj[0]}: official {od[0][1].decode()}, this build {bd[0][1].decode()}), "
      f"which also renames that file and changes index.html and service-worker.js, which reference it. Everything else, "
      f"Android side included, is identical. Upstream can fix it: buildInfoPlugin uses the current time unless BUILD_DATE is set "
      f"(e.g. from the commit time or SOURCE_DATE_EPOCH).")
EOF

VERSION="" BINARY="" ARCH="" REV_ARG="" W="" BG_PID="" HASHES=() BUILD_LOCK_FILE=""
VNAME="" VCODE="" SIGNER="" APP_HASH="" COMMIT="" REV_SOURCE="" TAG_INFO="" MODE="" DL_NOTE=""

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>] [--commit <sha>]
  --binary, --apk  the GitHub release APK, or a directory of Play splits (base.apk + split_config.*.apk)
  --version        versionName, read from the APK when omitted; alone: downloads the GitHub release APK
  --arch           optional; the app has no native code, so any ABI is accepted unless the APK has native code
  --type           accepted, unused
  --commit         build this commit (7-40 hex) instead of tag v<versionName>
Env: MEM_LIMIT (docker only, default 24g); WS_DEVICE_SDK (default minSdk). GITHUB_TOKEN (optional, API only).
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
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" || -n "$VERSION" ]] || inv "--binary or --version is required."
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "--version must be X.Y.Z (got: ${VERSION})."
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
      [[ ${#OFFICIAL[@]} -gt 1 ]] || { BINARY="${BINARY}/base.apk"; OFFICIAL=(); }   # base.apk alone: one APK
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

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
MEM_ARGS=(); if [[ "$WS_ENGINE" == docker ]]; then MEM_LIMIT="${MEM_LIMIT-24g}"; [[ -z "$MEM_LIMIT" ]] || MEM_ARGS=(--memory="$MEM_LIMIT"); MEM_ARGS+=(--ulimit nofile=65536:65536); fi
IMG="localhost/ws-adamant:${WS_RUN_ID}"
ws_workspace adamantandroid "${VERSION:-apk}"
W="$WS_WORKDIR"
mkdir -p "${W}/ctx" "${W}/official" "${W}/src" "${W}/gradle-home" "${W}/out" "${W}/cmp" "${W}/bl-staging" || nov "Cannot populate ${W}."
for c in api dl meta build render pair lock-get lock lock-check compare stamp; do ws_track_container "adamant-${WS_RUN_ID}-${c}"; done

# Background + wait: a signal acts at once; the exit hook reaps it.
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
ws_cleanup_hook() { [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true; }
# bx STAGE [run options] -- CMD...: a named container in the build image, as the caller.
bx() {
  local n="adamant-${WS_RUN_ID}-$1"; local -a o=(); shift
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

ws_section "BUILD IMAGE (node 24.19.0-bookworm by digest; Temurin 21; SDK 36, build-tools ${BT_VER})"
# Upstream CI: JDK 21, android-actions/setup-android; compileSdk 36 (android/variables.gradle). SDK writable for AGP.
cat > "${W}/ctx/Dockerfile" <<EOF
FROM ${BASE_IMG}
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends git unzip zip curl wget ca-certificates file python3 \\
  && rm -rf /var/lib/apt/lists/*
RUN cd /tmp && curl -fsSL -o jdk.tar.gz "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.9%2B10/OpenJDK21U-jdk_x64_linux_hotspot_21.0.9_10.tar.gz" \\
  && echo "810d3773df7e0d6c4394e4e244b264c8b30e0b05a0acf542d065fd78a6b65c2f  jdk.tar.gz" | sha256sum -c - \\
  && mkdir -p /opt/jdk21 && tar -xzf jdk.tar.gz -C /opt/jdk21 --strip-components=1 && rm jdk.tar.gz
ENV JAVA_HOME=/opt/jdk21 ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk
ENV PATH=/opt/jdk21/bin:/opt/android-sdk/cmdline-tools/latest/bin:/opt/android-sdk/platform-tools:\$PATH
RUN mkdir -p \$ANDROID_HOME/cmdline-tools && cd \$ANDROID_HOME/cmdline-tools \\
  && curl -fsSL -o ct.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip \\
  && echo "2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258  ct.zip" | sha256sum -c - \\
  && unzip -q ct.zip && rm ct.zip && mv cmdline-tools latest
RUN yes | sdkmanager --licenses >/dev/null && sdkmanager "platforms;android-36" "build-tools;${BT_VER}" "platform-tools" >/dev/null \\
  && chmod -R a+rwX \$ANDROID_HOME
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
  asset="ADAMANT.Messenger-${VERSION}-signed.apk"
  ws_section "OFFICIAL APK (GitHub release v${VERSION}, ${asset})"
  # GITHUB_TOKEN is passed by name only, into a private wgetrc in the container; no redirects, so only api.github.com sees it.
  api_get() { bx "$1" -e GITHUB_TOKEN -- sh -c 'umask 077; c="$(mktemp)" || exit 9
    if [ -n "${GITHUB_TOKEN:-}" ]; then printf "header = Authorization: Bearer %s\n" "$GITHUB_TOKEN" > "$c" || exit 9; fi
    wget --config="$c" --max-redirect=0 -q -O - --tries=3 --timeout=60 "$1"; r=$?; rm -f "$c"; exit $r' sh "${API_URL}/v${VERSION}" > "${W}/out/release.json"; }
  if ! api_get api; then
    [[ -n "${GITHUB_TOKEN:-}" ]] || nov "GitHub API request for release v${VERSION} failed (network, rate limit or no such release)."
    # An expired or rejected token must not cost the verdict when the public API answers without it.
    ws_warn "GitHub API request with GITHUB_TOKEN failed (expired or rejected token?); retrying without the token."
    GITHUB_TOKEN="" api_get api-notoken || nov "GitHub API request for release v${VERSION} failed with and without GITHUB_TOKEN (network, rate limit or no such release)."
    ws_warn "GITHUB_TOKEN was not usable; the release was read without it. Check or unset GITHUB_TOKEN."
  fi
  read -r want url <<< "$(bx api -v "${W}/out:/o:ro" -- python3 -I -c '
import json, sys
r = json.load(open("/o/release.json")); a = {x["name"]: x for x in r.get("assets", [])}.get(sys.argv[1])
if r.get("draft") or not a: sys.exit(1)
print((a.get("digest") or "").removeprefix("sha256:"), a["browser_download_url"])' "$asset" || true)"
  [[ "$want" =~ ^[0-9a-f]{64}$ && "$url" == https://github.com/* ]] || nov "Release v${VERSION} has no ${asset} with a published sha256."
  ws_info "${asset} (published sha256 ${want})..."
  bx dl -v "${W}:/w" -- wget -q -O "/w/official/${asset}" --tries=3 --timeout=600 "$url" || nov "Download of ${asset} failed."
  got="$(ws_sha256 "${W}/official/${asset}")"
  [[ "$got" == "$want" ]] || { rm -f "${W}/official/${asset}"; nov "sha256 mismatch for ${asset}: expected ${want}, got ${got}."; }
  OFFICIAL=("$asset"); HASHES=("$got")
  DL_NOTE="Downloaded from GitHub release v${VERSION}; sha256 matches GitHub's digest."
elif [[ "$MODE" == splits ]]; then
  for f in "${OFFICIAL[@]}"; do cp "${BINARY}/${f}" "${W}/official/" || nov "Cannot copy ${f}."; done
else
  cp "$BINARY" "${W}/official/" || nov "Cannot copy ${BINARY}."
fi
MAIN="${OFFICIAL[0]}"
APP_HASH="$(ws_sha256 "${W}/official/${MAIN}")"

ws_section "OFFICIAL APK METADATA"
cat > "${W}/ctx/meta.sh" <<'EOF'
BT="$ANDROID_HOME/build-tools/$BT_VER" O=/w/out
: > $O/apks.txt
for A in "$@"; do A="/w/official/$A"
  i="$("$BT/aapt2" dump badging "$A" 2>/dev/null)"; p="$(printf '%s\n' "$i" | grep '^package:')"
  g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
  pkg="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
  abis="$(printf '%s\n' "$i" | sed -n "s/^native-code: //p" | tr -d "'" | tr ' ' ',')"
  minsdk="$(printf '%s\n' "$i" | sed -n "s/^\(minSdkVersion\|sdkVersion\):'\([0-9]*\)'.*/\2/p" | head -1)"
  # A Play base.apk declares that it needs its splits.
  req="$("$BT/aapt2" dump xmltree --file AndroidManifest.xml "$A" 2>/dev/null | grep -cE 'isSplitRequired|com\.android\.vending\.splits\.required')"
  sv="$("$BT/apksigner" verify --verbose --print-certs "$A" 2>/dev/null)"
  signer="$(printf '%s\n' "$sv" | awk '/Signer #1 certificate SHA-256/{print $NF; exit}')"
  echo "$(basename "$A")|${pkg}|$(g versionName)|$(g versionCode)|$(g split)|${abis}|${minsdk}|${signer}|${req}" >> $O/apks.txt
  echo "[META] $(basename "$A"): ${pkg} $(g versionName) ($(g versionCode)) split '$(g split)' abis ${abis:-none} minSdk ${minsdk} signer ${signer:-?}"
done
# Build stamp of upstream's buildInfoPlugin in the main APK's JS: {version:`V`,branch:`B`,...,buildDate:`D`,...}.
for js in $(unzip -Z1 "/w/official/$1" 'assets/public/assets/index-*.js' 2>/dev/null); do unzip -p "/w/official/$1" "$js"; done \
  | grep -oE '\{version:`[^`]*`,branch:`[^`]*`,commit:`[^`]*`,prNumber:[^,]*,author:`[^`]*`,buildDate:`[^`]*`' | sort -u > $O/stamp.txt
exit 0
EOF
bx meta -e BT_VER="$BT_VER" -v "${W}:/w" -- bash /w/ctx/meta.sh "${OFFICIAL[@]}" || nov "APK metadata read failed (aapt2 or apksigner verify); see the output above."
IFS='|' read -r _ pkg VNAME VCODE main_split MAIN_ABIS MIN_SDK SIGNER NEEDS_SPLITS <<< "$(grep "^${MAIN}|" "${W}/out/apks.txt" | head -1 || true)"
[[ -n "$pkg" && "$(grep -c . "${W}/out/apks.txt" || true)" -eq ${#OFFICIAL[@]} ]] || nov "Could not read the manifest of every official APK."
[[ "$(awk -F'|' -v a="$APP_ID" '$2 != a' "${W}/out/apks.txt" | wc -l)" -eq 0 ]] || inv "Not every official APK is ${APP_ID} (see [META] lines)."
[[ -z "$main_split" ]] || inv "${MAIN} is config split '${main_split}', not a base or release APK."
[[ "$SIGNER" =~ ^[0-9a-f]{64}$ ]] || nov "No verified signer for ${MAIN}."
[[ "$VNAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read a usable versionName/versionCode (${VNAME}/${VCODE})."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
[[ "$MODE" == splits || "${NEEDS_SPLITS:-0}" == 0 ]] || inv "${MAIN} is a Play base.apk that requires its splits: pass the folder with base.apk and split_config.*.apk."
VERSION="$VNAME"
# The JS build stamp's branch and author are build inputs (BUILD_BRANCH, BUILD_AUTHOR); its buildDate is the build
# time and is NOT copied; its commit is compared with the built one.
BUILD_BRANCH="" BUILD_AUTHOR="" OFF_DATE="" STAMP_COMMIT="" STAMP_NOTE="no build stamp found in the official JS; built with this run's branch and author"
if [[ "$(grep -c . "${W}/out/stamp.txt" || true)" -eq 1 ]]; then
  st="$(cat "${W}/out/stamp.txt")"
  sv() { sed -n "s/.*,$1:\`\([^\`]*\)\`.*/\1/p" <<< "$st"; }
  b="$(sv branch)" au="$(sv author)" sc="$(sv commit)" dt="$(sv buildDate)"
  if [[ "$st" == "{version:\`${VNAME}\`,"* && "$b" =~ ^[A-Za-z0-9._/-]{1,100}$ && "$au" =~ ^([A-Za-z0-9][A-Za-z0-9-]{0,38}(\[bot\])?)?$ && "$sc" =~ ^[0-9a-f]{7}$ \
        && "$dt" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}$ ]]; then
    BUILD_BRANCH="$b" BUILD_AUTHOR="$au" OFF_DATE="$dt" STAMP_COMMIT="$sc"
    STAMP_NOTE="BUILD_BRANCH=${b} BUILD_AUTHOR=${au:-<empty>} from the official JS build stamp (upstream's buildInfoPlugin); its buildDate '${dt}' not copied; it names commit ${sc}"
  fi
fi
ws_info "${STAMP_NOTE}"
ALL_ABIS="$(cut -d'|' -f6 "${W}/out/apks.txt" | tr ',' '\n' | grep . | sort -u | paste -sd' ' - || true)"
if [[ -n "$ALL_ABIS" ]]; then
  [[ -z "$ARCH" || " ${ALL_ABIS} " == *" ${ARCH} "* ]] || inv "--arch ${ARCH} is not among the official ABIs (${ALL_ABIS})."
else ws_info "No native code in the official APK(s): runs on any ABI${ARCH:+, --arch ${ARCH} accepted}."; fi
ws_ok "${APP_ID} ${VNAME} (versionCode ${VCODE}; ${MODE}, ${#OFFICIAL[@]} file(s)), signer ${SIGNER}, sha256 ${APP_HASH}"
DEN="" LOCS=() ABIS=() TASK=bundleRelease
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
  [[ -z "$ARCH" || ${#ABIS[@]} -eq 0 || " ${ABIS[*]} " == *" ${ARCH} "* ]] || inv "--arch ${ARCH} does not match the split set's ABI split(s): ${ABIS[*]}."
  [[ ${#ABIS[@]} -gt 0 ]] || ABIS=("${ARCH:-arm64-v8a}")
  DEN="${DEN:-480}"; [[ ${#LOCS[@]} -gt 0 ]] || LOCS=(en)
  SDK="${WS_DEVICE_SDK:-$MIN_SDK}"
  [[ "$SDK" =~ ^[0-9]+$ ]] || inv "No device API level (base.apk minSdkVersion '${MIN_SDK}'); set WS_DEVICE_SDK."
else
  TASK=assembleRelease BUILT="out/app-release-unsigned.apk"
fi
if [[ -n "$REV_ARG" ]]; then REV_SOURCE="--commit ${REV_ARG}"; else REV_SOURCE="tag v${VNAME}"; fi

# Exit codes: 10 clone or submodule, 11 revision missing, 12 checkout, 13 npm ci, 14 web build,
# 15 gradle, 16 network (npm via corepack, Gradle checksum list), 17 no output, 18 local setup step.
cat > "${W}/ctx/build.sh" <<'EOF'
set -uo pipefail
umask 022
git config --global --add safe.directory '*'
echo "=== Clone ${REPO_URL} === $(date)"
git clone -q --filter=blob:none "$REPO_URL" "$SRC" || exit 10
cd "$SRC" || exit 10
t="v${VNAME}"
if [[ -n "$REV" ]]; then
  c="$(git rev-parse -q --verify "${REV}^{commit}")" || { git fetch -q origin "$REV" 2>/dev/null; c="$(git rev-parse -q --verify "${REV}^{commit}")"; }
  [[ -n "$c" ]] || { echo "Revision ${REV} is not in ${REPO_URL}."; exit 11; }
else
  c="$(git rev-parse -q --verify "refs/tags/${t}^{commit}")" || { echo "No tag ${t}."; exit 11; }
fi
git checkout -q "$c" || exit 12
git submodule update -q --init --recursive || exit 10
git rev-parse HEAD > /w/out/commit.txt
if git rev-parse -q --verify "refs/tags/$t" >/dev/null; then
  ty="$(git cat-file -t "refs/tags/$t")"; tc="$(git rev-parse "$t^{commit}")"
  sg=lightweight; [[ $ty != tag ]] || { sg="annotated, unsigned"; git cat-file -p "refs/tags/$t" | grep -q 'BEGIN \(PGP\|SSH\) SIGNATURE' && sg="annotated, signature present, not verified"; }
  cs="unsigned"; git cat-file -p "$tc" | grep -q '^gpgsig' && cs="signature present, not verified"
  echo "Tag $t: ${sg}; commit ${tc:0:10} ${cs}$([[ "$tc" == "$c" ]] && echo ', the built commit' || echo ', NOT the built commit')" > /w/out/tag.txt
else echo "Tag $t: not found" > /w/out/tag.txt; fi
echo "=== Revision under build: $(git log -1 --format='%H %ci %s' | cut -c1-120)"
pv="$(node -p 'require("./package.json").version')"
[[ "$pv" == "$VNAME" ]] || echo "WARNING: package.json declares version ${pv}, the APK is ${VNAME}"
# npm of "packageManager" (CI: corepack enable npm), installed without root.
pm="$(node -p 'require("./package.json").packageManager || ""')"
export COREPACK_HOME=/tmp/h/corepack COREPACK_ENABLE_DOWNLOAD_PROMPT=0 PATH="/tmp/h/bin:$PATH"
mkdir -p /tmp/h/bin
case "$pm" in npm@[0-9]*) corepack enable --install-directory /tmp/h/bin npm && corepack prepare "$pm" --activate >/dev/null || exit 16
  [[ "npm@$(npm --version)" == "$pm" ]] || exit 16 ;; esac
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
if [[ -n "$m" ]]; then set -- $m; m="is the published wrapper jar of Gradle ${*:1:3}$([[ $# -le 3 ]] || echo " and $(($# - 3)) more")"; else m="MISMATCH: no Gradle release publishes this checksum"; fi
echo "gradle-wrapper.jar sha256 ${got} ${m} (gradle-wrapper.properties: ${wv:-unknown})" | tee /w/out/wrapper.txt
echo "=== Toolchain: node $(node --version), npm $(npm --version), $(java -version 2>&1 | head -1)"
[[ -n "$BUILD_BRANCH" ]] || unset BUILD_BRANCH; [[ -n "$BUILD_AUTHOR" ]] || unset BUILD_AUTHOR; unset BUILD_DATE
step() { local n="$1" l="$2"; shift 2; echo "=== $* === $(date)"; "$@" > "$l" 2>&1 || { echo "step exit $?" >> "$l"; tail -n 40 "$l"; exit "$n"; }; tail -n 2 "$l"; }
# postinstall runs husky and schema:generate (openapi-generator-cli fetches its jar from Maven Central).
step 13 /w/out/npm-ci.log npm ci
# C11 inventory: binaries committed (submodules included) or in ADAMANT's own npm packages.
{ git ls-files -z --recurse-submodules -- '*.so' '*.a' '*.aar' '*.jar' '*.wasm' | grep -zv '^android/gradle/wrapper/gradle-wrapper\.jar$' | xargs -0 -r sha256sum
  python3 -I -c 'import json; [print(k) for k, v in json.load(open("package-lock.json"))["packages"].items() if k and ("github.com/Adamant-im/" in v.get("resolved", "") or "/adamant" in k.lower())]' \
    | while IFS= read -r d; do [[ ! -d "$d" ]] || find "$d" -type f \( -name '*.so' -o -name '*.a' -o -name '*.aar' -o -name '*.jar' -o -name '*.wasm' \); done \
    | sort | tr '\n' '\0' | xargs -0 -r sha256sum; } > /w/out/c11.txt || exit 18
step 14 /w/out/schema.log npm run schema:generate
step 14 /w/out/prebuild.log npm run android:prebuild
step 14 /w/out/cap-sync.log npx cap sync android
printf 'sdk.dir=%s\n' "$ANDROID_HOME" > android/local.properties
cd android || exit 18
step 15 /w/out/gradle-build.log ./gradlew --no-daemon "$TASK"
if [[ "$TASK" == bundleRelease ]]; then cp app/build/outputs/bundle/release/app-release.aab /w/out/app-release.aab || exit 17
else cp app/build/outputs/apk/release/app-release-unsigned.apk /w/out/ || exit 17; fi
grep -h 'versionCode' app/build/intermediates/merged_manifest*/release/*/AndroidManifest.xml 2>/dev/null | head -1 | sed 's/^ */  merged manifest: /'
find /w/out -maxdepth 1 \( -name '*.aab' -o -name '*.apk' \) -exec sha256sum {} + | sed 's/^/  /'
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
  [[ ! -f "${W}/out/app-release-unsigned.apk" ]] || echo "  built unsigned APK (evidence only): $(ws_sha256 "${W}/out/app-release-unsigned.apk")"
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
NET_RE='^step exit (12[6-9]|1[3-9][0-9]|2[0-9][0-9])|^Killed|SIGKILL|exit (code|value) 137|heap out of memory|ETIMEDOUT|ECONNRESET|ECONNREFUSED|EAI_AGAIN|ENOTFOUND|ENETUNREACH|EHOSTUNREACH|socket hang up|getaddrinfo|RequestError:|Request failed with status|([Ss]tatus|[Rr]esponse) [Cc]ode:? [45][0-9][0-9]|fetch failed|HTTP(/[0-9.]+)?( error)? [45][0-9][0-9]|Could not resolve host|unable to access|Could not read from remote|Connection (timed out|reset|refused)|TLS (connection|handshake)|ENOSPC|ENOMEM|No space left|EMFILE|Unable to download|Download failed'
fail_kind() {
  local hit
  hit="$(grep -m1 -E "$NET_RE" "$1" 2>/dev/null || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"
  elif [[ "$2" == npm ]] && grep -qE 'EUSAGE|in sync\. Please update your lock file|Missing: .* from lock file|Invalid: lock file' "$1" 2>/dev/null; then echo source
  elif [[ "$2" == web ]] && grep -qE 'error TS[0-9]+:|error during build:|RollupError|Could not resolve "|SyntaxError: ' "$1" 2>/dev/null; then echo source
  elif [[ "$2" == gradle ]]; then ws_gradle_failure_kind "$1"
  else echo unknown; fi
}

ws_section "BUILD (clone, npm ci, schema:generate, android:prebuild, cap sync, gradlew ${TASK})"
rc=0
bxlog build "${W}/build.log" "${MEM_ARGS[@]}" -e "GRADLE_USER_HOME=${GRADLE_HOME}" -e "TASK=${TASK}" \
  -e "REPO_URL=${REPO_URL}" -e "SRC=${SRC_ROOT}" -e "VNAME=${VNAME}" -e "REV=${REV_ARG}" -e "BUILD_BRANCH=${BUILD_BRANCH}" -e "BUILD_AUTHOR=${BUILD_AUTHOR}" \
  -v "${W}:/w" -v "${W}/src:${SRC_ROOT}" -v "${W}/gradle-home:${GRADLE_HOME}" -- bash /w/ctx/build.sh || rc=$?
COMMIT="$(cat "${W}/out/commit.txt" 2>/dev/null || true)"
TAG_INFO="$(cat "${W}/out/tag.txt" 2>/dev/null || true)"
L="${W}/out"
web_log() { local f; for f in cap-sync prebuild schema; do [[ ! -f "$L/$f.log" ]] || { echo "$L/$f.log"; return; }; done; }
case "$rc" in
  0) ;;
  10) nov "git clone of ${REPO_URL} or its submodule failed (network?)." ;;
  11) [[ -z "$REV_ARG" ]] || inv "--commit ${REV_ARG} is not a commit in ${REPO_URL}."
      nov "No tag v${VNAME} in ${REPO_URL}: the APK cannot be matched to published source. Nothing was built." ;;
  12) nov "Checkout of ${COMMIT:-the revision} failed." ;;
  13) k="$(fail_kind "$L/npm-ci.log" npm)"; [[ "$k" == source ]] || nov "npm ci failed (${k}); no verdict. Log: $L/npm-ci.log"
      ftbfs "npm ci failed: package-lock.json does not match package.json." ;;
  14) wl="$(web_log)"; k="$(fail_kind "$wl" web)"; [[ "$k" == source ]] || nov "Web build step failed (${k}); no verdict. Log: ${wl}"
      ftbfs "The web build (vue-tsc/vite) failed with a compiler or bundler error; see ${wl}." ;;
  15) k="$(fail_kind "$L/gradle-build.log" gradle)"; [[ "$k" == source ]] || nov "gradlew ${TASK} failed (${k}); no verdict. Log: $L/gradle-build.log"
      ftbfs "gradlew ${TASK} failed with a compiler or resource error." ;;
  16) nov "Could not fetch npm (corepack) or Gradle's published wrapper checksums (network?)." ;;
  17) nov "The build succeeded but its APK/AAB output is missing." ;;
  18) nov "A local setup step (wrapper hash, C11 inventory, local.properties) failed." ;;
  *) nov "Build container exited ${rc} (not run, killed or log not written); no verdict. Log: ${W}/build.log" ;;
esac
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the built commit."
WRAP="$(cat "${W}/out/wrapper.txt" 2>/dev/null || true)"
[[ -n "$WRAP" ]] || nov "No gradle-wrapper.jar check result."
[[ -f "${W}/out/c11.txt" ]] || nov "No C11 inventory written."
C11_N="$(grep -c . "${W}/out/c11.txt" || true)"
if [[ "$C11_N" -eq 0 ]]; then C11_NOTE="Prebuilt .so/.a/.aar/.jar/.wasm committed or from ADAMANT's own packages: none."
else C11_NOTE="Prebuilt binaries committed or from ADAMANT's own packages, NOT rebuilt (C11 rollout): $(awk '{printf "%s %s; ", $2, $1}' "${W}/out/c11.txt")"; fi
COMMIT_NOTE=""
if [[ -n "$STAMP_COMMIT" ]]; then
  if [[ "$COMMIT" == "$STAMP_COMMIT"* ]]; then COMMIT_NOTE="The official build stamp names commit ${STAMP_COMMIT}, the built commit."
  else COMMIT_NOTE="WARNING: the official build stamp names commit ${STAMP_COMMIT}, NOT the built commit ${COMMIT:0:10}: the release was built from other source."; fi
fi
ws_ok "Built from ${COMMIT}. ${TAG_INFO}"; echo "$WRAP"; echo "$C11_NOTE"; [[ -z "$COMMIT_NOTE" ]] || ws_info "$COMMIT_NOTE"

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
  [[ -f "${W}/${BUILT}" ]] || nov "The build produced no ${BUILT##*/}."
else
  ws_section "RENDER SPLITS (bundletool ${BUNDLETOOL_VERSION}, device spec from the official split names)"
  abij="$(printf '"%s",' "${ABIS[@]}")" locj="$(printf '"%s",' "${LOCS[@]}")"
  printf '{"supportedAbis":[%s],"supportedLocales":[%s],"screenDensity":%s,"sdkVersion":%s}\n' "${abij%,}" "${locj%,}" "$DEN" "$SDK" > "${W}/out/device-spec.json"
  ws_info "device-spec: $(cat "${W}/out/device-spec.json")"
  bx render -v "${W}:/w" -- bash -c 'set -e; rm -rf /w/out/rendered; mkdir -p /w/out/rendered
    java -jar /opt/bundletool.jar build-apks --bundle=/w/out/app-release.aab --output=/w/out/rendered/built.apks \
      --device-spec=/w/out/device-spec.json --aapt2=$ANDROID_HOME/build-tools/'"$BT_VER"'/aapt2 --overwrite
    cd /w/out/rendered && unzip -q -o built.apks "splits/*.apk" && ls splits/' || nov "bundletool rendering failed; see the output above."
  bx pair -v "${W}:/w" -- bash -c 'BT=$ANDROID_HOME/build-tools/'"$BT_VER"'
    cfg() { i=$("$BT/aapt2" dump badging "$1" 2>/dev/null) && p=$(grep "^package: name=.im\.adamant\.adamantmessengerpwa. " <<< "$i") || return 1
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
BT="$ANDROID_HOME/build-tools/$BT_VER"; AAPT2="$BT/aapt2"; APKTOOL="java -jar /opt/apktool.jar"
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
dx="$(cd /tmp/o && ls classes*.dex 2>/dev/null | while read -r f; do cmp -s "$f" "/tmp/b/$f" || printf '%s ' "$f"; done)"
web=""; [[ -d /tmp/o/assets/public ]] && web="$(grep -c 'assets/public/' "$D") differing"
echo "  dex differing: ${dx:-none}; web assets (assets/public): ${web:-none here}"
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
  rc=0; bxlog compare "${W}/cmp/comparison_${t}.log" -e BT_VER="$BT_VER" -v "${W}:/w" -- bash /w/ctx/compare.sh "$of" "$bf" "$t" || rc=$?
  read -r _ r a u f < "${W}/cmp/summary_${t}.txt" 2>/dev/null || true
  [[ "$rc" -eq 0 && "${r:-}" =~ ^[0-9]+$ && "$a" =~ ^[0-9]+$ && "$u" =~ ^[0-9]+$ && "$f" =~ ^[0-9]+$ ]] || nov "Comparison of ${of} failed (exit ${rc}); see ${W}/cmp/comparison_${t}.log."
  [[ "$u" -eq "$(grep -c . "${W}/cmp/counted_${t}.txt" || true)" ]] || nov "Counted entries for ${of} disagree with its totals."
  cat "${W}/cmp/counted_${t}.txt" >> "${W}/cmp/counted.txt"; cat "${W}/cmp/diff_${t}.txt" >> "${W}/cmp/raw.txt"
  RAW=$((RAW+r)) ACC=$((ACC+a)) UN=$((UN+u)) TF=$((TF+f)) PAIR_NOTES+="${t}: raw ${r}, accepted ${a}, unaccounted ${u}; "
  FILES+="${of} - $(ws_sha256 "${W}/${bf}") - $([[ "$u" -eq 0 ]] && echo MATCHES || { [[ "$u" -gt "$f" ]] && echo "DOESN'T MATCH" || echo UNRESOLVED; })"$'\n'
done

STAMP_DIFF=""
if [[ "$UN" -gt 0 && "$TF" -eq 0 && -n "$OFF_DATE" ]]; then
  STAMP_DIFF="$(bx stamp -v "${W}:/w:ro" -- python3 -I -c "$STAMP_CHECK" "/w/official/${MAIN}" "/w/${PAIRS[0]#*|}" /w/cmp/counted.txt 2>/dev/null || true)"
fi

ws_section "RESULT"
if [[ -s "${W}/cmp/counted.txt" ]]; then ws_diff_preview "${W}/cmp/counted.txt"; echo "Accepted ones included: ${W}/cmp/raw.txt"; else ws_diff_preview "${W}/cmp/raw.txt"; fi
# Unresolved (a tool failed, or no rendered counterpart) cannot decide the verdict alone (#1036).
[[ "$TF" -eq 0 || "$UN" -gt "$TF" || "$WRAP" == *MISMATCH* ]] || nov "${TF} unresolved and nothing else differs."
TOT="Totals: raw ${RAW}, accepted ${ACC}, unaccounted ${UN} (${TF} of them unresolved)"
if [[ "$WRAP" == *MISMATCH* ]]; then verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (gradle-wrapper.jar matches no published Gradle checksum)"
elif [[ "$UN" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE (every difference earned a class with printed evidence)"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${UN} unaccounted)"; fi
[[ -z "$STAMP_DIFF" ]] || ws_info "$STAMP_DIFF"
d="$([[ "$verdict" == reproducible ]] && echo 'BUILDS MATCH BINARIES' || echo 'BUILDS DO NOT MATCH BINARIES')"$'\n'"${FILES}"
d+="${TOT}"$'\n'"${WRAP}"$'\n'"${C11_NOTE}"; [[ -z "$COMMIT_NOTE" ]] || d+=$'\n'"${COMMIT_NOTE}"; [[ -z "$STAMP_DIFF" ]] || d+=$'\n'"${STAMP_DIFF}"
results "$verdict" "$d"
ws_write_yaml "$verdict" "${APP_ID} ${VNAME} (versionCode ${VCODE}; ${MODE}), official ${MAIN} SHA-256 ${APP_HASH}, signer ${SIGNER}.${DL_NOTE:+ ${DL_NOTE}}
Built from ${COMMIT} (${REV_SOURCE}). ${TAG_INFO}
Upstream steps (capacitor-android.yml): npm ci, schema:generate, android:prebuild, cap sync, gradlew ${TASK}, unsigned; signing files are official-only. Input: ${STAMP_NOTE}.${COMMIT_NOTE:+ ${COMMIT_NOTE}}
${PAIR_NOTES}${TOT}.${STAMP_DIFF:+
${STAMP_DIFF}}
${WRAP}. ${C11_NOTE}" "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
