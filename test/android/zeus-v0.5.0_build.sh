#!/usr/bin/env bash
# zeus-v0.5.0_build.sh - ZEUS (app.zeusln.zeus) Android reproducible build verification
# Version:          v0.5.0
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-23
# Organization:     WalletScrutiny.com
# App ID:           app.zeusln.zeus
# Project:          https://github.com/ZeusLN/zeus
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
# Steps: read the official APK (GitHub release APK: arm64-v8a, armeabi-v7a, x86_64 or universal; or
#   the single APK Google Play delivers); clone tag v<versionName> in a container and check its
#   versionName and versionCode; build it with upstream's own build.sh; compare every ZIP entry;
#   write results. Library ws-rb-core (#1023); build-lock.json (#1000, #1045).
#   build.sh never runs on the host: a container runs it with a stand-in "docker" that records the
#   one docker call it makes; this script checks that call and makes it, adding only a user, a
#   container name, HOME and the React Native dev-server address the official APK carries.
#   At exit the run's source tree and Gradle cache are removed; WS_KEEP=1 keeps them.
# Changelog: script-notes/android/app.zeusln.zeus/changelog.md
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="zeus-v0.5.0_build.sh"
SCRIPT_VERSION="v0.5.0"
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

APP_ID="app.zeusln.zeus"
REPO_URL="https://github.com/ZeusLN/zeus.git"
API_URL="https://api.github.com/repos/ZeusLN/zeus/releases/tags"
# Probe image (aapt/apksigner in build-tools 29.0.3), pinned by digest.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# Tools image (git, python3, JDK 17, aapt2): react-native-android 21.1, the image build.sh pins since
# 13.2.4. The build itself runs in whatever digest the tag's build.sh pins.
BUILDER_REPO="reactnativecommunity/react-native-android"
TOOLS_IMG="docker.io/${BUILDER_REPO}@sha256:d4b8ea0773d62096261cf0ed356004fe2c8292f5e5cdb260d11da953c8c84374"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
# ws-buildlock 0.4.0: Gradle rows, npm rows from yarn.lock (#1045).
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"
PLATFORM="linux/amd64"
# Known signers, only named in the notes: the one ZEUS publishes in its GitHub release notes, and
# the Google Play one of the earlier verified releases.
ZEUS_CERT="2af8e20ac9445767cbd44ed84dbbfc33c6c98248897c4f843c42c2765c4ad3ba"
PLAY_CERT="cbcc8ccfbf89c002b5fed484a59f5f2a6f5c8ad30a1934f36af2c9fcdec6b359"
SRC_DIR="/olympus/zeus"   # where build.sh mounts the checkout
VERSION_RE='^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)[0-9]+)?$'
# build.gradle's ABI splits: versionCode * 1000 + digit; the universal APK keeps versionCode.
declare -A ABI_OF=([1]=armeabi-v7a [3]=arm64-v8a [4]=x86_64)

VERSION="" BINARY="" ARCH="" W="" TAG="" COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH="" SRC="" GH_NOTE=""
DEV_IP="" IP_NOTE="" BG_PID="" BUILD_LOCK_FILE="" COUNTED=0 OFF_HASH="" BUILT_HASH="" HASHES=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <apk|dir>] [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  one APK: a GitHub release APK (arm64-v8a, armeabi-v7a, x86_64, universal) or
                   the single APK Google Play delivers; or a directory holding exactly that APK.
                   Split sets are not supported: ZEUS is one APK on Google Play
  --version        release version; read from the APK when omitted. Without --binary the GitHub
                   asset zeus-v<version>-<arch>.apk is downloaded and checked against GitHub's sha256
  --arch           arm64-v8a | armeabi-v7a | x86_64 | universal (default without --binary);
                   checked against the APK
  --type           accepted for ABS compatibility; unused
  --help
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
[[ -z "$VERSION" || "$VERSION" =~ $VERSION_RE ]] || inv "Unsupported version string: ${VERSION}"
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|universal) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
if [[ -d "$BINARY" ]]; then
  mapfile -t given < <(find "$(realpath "$BINARY")" -maxdepth 1 -type f ! -name '.*' | sort)
  [[ "${#given[@]}" -gt 0 ]] || inv "${BINARY} holds no files."
  [[ "${#given[@]}" -eq 1 ]] || inv "${BINARY} holds ${#given[@]} files. ZEUS is one APK on GitHub and on Google Play; this script does not rebuild split sets. No verdict."
  BINARY="${given[0]}"
elif [[ -n "$BINARY" ]]; then BINARY="$(realpath "$BINARY")"; fi

ws_results_init
ws_engine
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
WS_CHOWN_IMAGE="$WS_IMG"

fetch() {  # fetch URL OUT [SHA256]: no verdict on failure or mismatch
  local got
  ws_dl "$1" "$2.part.$$" || { rm -f "$2.part.$$"; nov "download failed: $1"; }
  mv -f "$2.part.$$" "$2"
  [[ -z "${3:-}" ]] || { got="$(ws_sha256 "$2")"; [[ "$got" == "$3" ]] || { rm -f "$2"; nov "sha256 mismatch for $1: expected $3, got $got"; }; }
}
bg_wait() { local rc=0; "$@" & BG_PID=$!; wait "$BG_PID" || rc=$?; BG_PID=""; return $rc; }
# At exit (WS_KEEP=1 keeps all): removes this run's containers and src/ (checkout, node_modules, Gradle cache).
ws_cleanup_hook() {
  local x
  [[ -z "$BG_PID" ]] || { kill "$BG_PID"; wait "$BG_PID"; } 2>/dev/null || true
  [[ -n "$W" && "$W" == "${WS_WORKDIR:-}" && "${WS_KEEP:-0}" != 1 ]] || return 0
  for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
  src_rm || { ws_hand_back; src_rm; } || ws_warn "Could not remove ${W}/src."
}
src_rm() { chmod -R u+w -- "${W}/src" 2>/dev/null; rm -rf -- "${W}/src" 2>/dev/null; }
# logged LOG CMD...: output to the terminal and LOG; the command's exit code, or 90 if LOG was not written.
logged() {
  local l="$1" rc=0; shift
  bg_wait bash -c 'trap "" TTOU; l="$1"; shift; "$@" < /dev/null 2>&1 | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || exit 90; exit "${s[0]}"' \
    _ "$l" "$@" || rc=$?
  return $rc
}
ctr() {  # ctr STAGE LOG ARGS...: a named container (removed at exit) through logged
  local n="zeus-${WS_RUN_ID}-$1" l="$2"; shift 2
  ws_track_container "$n"
  logged "$l" "${CTR[@]}" run --rm --name "$n" --platform "$PLATFORM" "$@"
}
# failure_kind LOG: ws_gradle_failure_kind, plus network errors of Yarn, curl and Gradle
# (infrastructure) and TypeScript/Babel/Metro errors (source).
failure_kind() {
  local k; k="$(ws_gradle_failure_kind "$1")"
  if [[ "$k" == unknown ]]; then
    if grep -qE 'ETIMEDOUT|ECONNRESET|ENOTFOUND|EAI_AGAIN|getaddrinfo|socket hang up|E5[0-9][0-9] |curl: \([0-9]+\)|could not resolve plugin artifact|fetch failed|Gradle build daemon disappeared' "$1" 2>/dev/null; then k="infra: network or memory error"
    elif grep -qE 'SyntaxError: |Unable to resolve module|error TS[0-9]+:' "$1" 2>/dev/null; then k=source; fi
  fi
  echo "$k"
}

read -r -d '' PROBE_SH <<'EOF' || true
A=/opt/android-sdk/build-tools/29.0.3
b="$($A/aapt dump badging "$1" 2>/dev/null)"; p="$(printf '%s\n' "$b" | sed -n 1p)"
g() { printf '%s\n' "$p" | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$p" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
abi="$(printf '%s\n' "$b" | sed -n 's/^native-code: //p' | tr -d "'" | tr ' ' ',')"
play=""; $A/aapt list "$1" 2>/dev/null | grep -x stamp-cert-sha256 >/dev/null && play=play
$A/aapt dump xmltree "$1" AndroidManifest.xml 2>/dev/null | grep -F '"com.android.vending.derived.apk.id"' >/dev/null && play=play
s="$($A/apksigner verify --print-certs "$1" 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
echo "${n}|$(g versionName)|$(g versionCode)|$(g split)|${abi}|${play}|${s}"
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
  ARCH="${ARCH:-universal}"
  ws_workspace zeus "$VERSION" "github-$ARCH"; W="$WS_WORKDIR"; mkdir -p "${W}/official"
  fetch "${API_URL}/v${VERSION}" "${W}/release.json"
  a="zeus-v${VERSION}-${ARCH}.apk"; want="$(gh_digest "${W}/release.json" "$a")"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "Release v${VERSION} publishes no (single) sha256 for ${a}."
  ws_info "Downloading ${a} (published sha256 ${want})..."
  fetch "https://github.com/ZeusLN/zeus/releases/download/v${VERSION}/${a}" "${W}/official/${a}" "$want"
  BINARY="${W}/official/${a}" HASHES=("$want")
fi

# The APK by content, before any build (D2, D3).
f="${BINARY##*/}"
pl="$(probe "$BINARY")" || { WS_NO_VERDICT=1; exit 1; }  # nov in the subshell said why
IFS='|' read -r pkg VNAME VCODE sp abi play SIGNER <<< "$pl"
[[ -n "$pkg" ]] || inv "${f} is not an APK (no manifest)."
[[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f} is ${pkg}, expected ${APP_ID}."
[[ -z "$sp" ]] || inv "${f} is a config split (${sp}). ZEUS is one APK on GitHub and on Google Play; this script does not rebuild split sets. No verdict."
[[ -n "$abi" ]] || inv "${f} holds no native code: the base of a split set? This script does not rebuild split sets. No verdict."
[[ "$VNAME" =~ $VERSION_RE && "$VCODE" =~ ^[0-9]+$ ]] || nov "Could not read a supported versionName/versionCode from ${f} (${VNAME:-none}, ${VCODE:-none})."
[[ "$SIGNER" =~ ^[0-9a-f]{64}$ ]] || inv "apksigner does not accept the signature of ${f}: not an official APK as published. No verdict."
APK_VCODE="$VCODE"
if [[ "$VCODE" -ge 1000 ]]; then
  d=$((VCODE % 1000)) VCODE=$((VCODE / 1000)); gabi="${ABI_OF[$d]:-}"
  [[ -n "$gabi" && "$abi" == "$gabi" ]] || inv "versionCode ${APK_VCODE} with native code for ${abi} is not an ABI split build.gradle makes."
else
  gabi=universal
  [[ "$abi" == *arm64-v8a* && "$abi" == *armeabi-v7a* && "$abi" == *x86_64* ]] || inv "${f} is versionCode ${VCODE} but holds native code for ${abi}: not the universal APK."
fi
[[ -z "$ARCH" || "$ARCH" == "$gabi" ]] || inv "--arch ${ARCH} but the given APK is ${gabi}."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
ARCH="$gabi" VERSION="$VNAME" APP_HASH="$(ws_sha256 "$BINARY")"
[[ -n "$W" ]] || { ws_workspace zeus "$VERSION" "$([[ -n "$play" ]] && echo play || echo github)-$ARCH"; W="$WS_WORKDIR"; }
mkdir -p "${W}/official" "${W}/built" "${W}/cmp" "${W}/tools" "${W}/build-lock"
[[ "$BINARY" -ef "${W}/official/${f}" ]] || cp "$BINARY" "${W}/official/${f}"
if [[ -n "$play" ]]; then SRC="Google Play APK (${ARCH})"
elif [[ "${#HASHES[@]}" -gt 0 ]]; then SRC="GitHub release APK (${ARCH})"
else
  # C12: the given file against GitHub's published sha256 of the matching release asset.
  a="zeus-v${VERSION}-${ARCH}.apk" want="" SRC="APK of unconfirmed origin (${ARCH})"
  GH_NOTE="Not checked against GitHub: no published sha256 for ${a} could be read."
  ws_dl "${API_URL}/v${VERSION}" "${W}/release.json" 2>/dev/null && want="$(gh_digest "${W}/release.json" "$a")"
  if [[ "$want" == "$APP_HASH" ]]; then SRC="GitHub release APK (${ARCH})" GH_NOTE="It has the sha256 GitHub publishes for ${a}."
  elif [[ "$want" =~ ^[0-9a-f]{64}$ ]]; then GH_NOTE="It does NOT have the sha256 GitHub publishes for ${a} (${want})."; fi
  ws_info "Given APK: ${GH_NOTE}"
fi
case "$SIGNER" in
  "$ZEUS_CERT") SIGNER_NOTE="the certificate ZEUS publishes for its GitHub APKs" ;;
  "$PLAY_CERT") SIGNER_NOTE="the Google Play certificate of the earlier verified releases" ;;
  *) SIGNER_NOTE="an UNKNOWN certificate (GitHub: ${ZEUS_CERT}, Google Play: ${PLAY_CERT})" ;;
esac
ws_info "Official: ${SRC}, ${VNAME} (${APK_VCODE}), signer ${SIGNER}, ${SIGNER_NOTE}"
fetch "$APKTOOL_URL" "${W}/tools/apktool.jar" "$APKTOOL_SHA256"

ws_section "DEV-SERVER ADDRESS (read from the official APK)"
# React Native's Gradle plugin writes the build machine's IPv4 into string/react_native_dev_server_ip
# unless the property reactNativeDevServerIp is set: build with the official value.
# shellcheck disable=SC2046
ws_ctr run --rm --platform "$PLATFORM" $(ws_user_flags) -v "${W}/official:/a:ro" --entrypoint sh "$TOOLS_IMG" -c \
  'for a in "$ANDROID_HOME"/build-tools/*/aapt2; do :; done; "$a" dump resources "/a/$1"' sh "$f" > "${W}/official-res.txt" \
  || nov "aapt2 could not read the resources of ${f}."
DEV_IP="$(awk '$1 == "resource" {f = ($3 == "string/react_native_dev_server_ip")} f && /^ +\(\) "/ && !d {sub(/^ +\(\) "/, ""); sub(/"$/, ""); print; d = 1}' "${W}/official-res.txt")"
IP_ENV=()
if [[ "$DEV_IP" =~ ^[0-9A-Za-z.:-]+$ ]]; then
  IP_ENV=(-e "ORG_GRADLE_PROJECT_reactNativeDevServerIp=${DEV_IP}")
  IP_NOTE="react_native_dev_server_ip set to the official APK's value (${DEV_IP}), else it is the build machine's address."; ws_info "$IP_NOTE"
elif [[ -z "$DEV_IP" ]]; then ws_info "The official APK carries none (13.2.6 has none); nothing to set."
else ws_warn "Unusable react_native_dev_server_ip in the official APK (${DEV_IP}); not set for the build."; fi

ws_section "SOURCE (clone in a container; tag v${VERSION})"
TAG="v${VERSION}" rc=0
# shellcheck disable=SC2046
ctr clone "${W}/clone.log" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$TOOLS_IMG" -c '
  set -u; t="v$1"
  git clone --quiet --filter=blob:none --no-checkout "$3" src || exit 10
  cd src
  git rev-parse -q --verify "refs/tags/$t^{commit}" >/dev/null || exit 20
  git -c advice.detachedHead=false checkout -q "refs/tags/$t" || exit 10
  g=android/app/build.gradle
  grep -qE "^ +versionCode $2\$" "$g" && grep -qF " versionName \"$1\"" "$g" || exit 22
  git rev-parse HEAD > ../commit.txt
  sed -n "s/^distributionUrl=.*gradle-\([0-9.]*\)-\(bin\|all\)\.zip$/\1/p" android/gradle/wrapper/gradle-wrapper.properties > ../gradle-version.txt
  sha256sum android/gradle/wrapper/gradle-wrapper.jar | cut -d" " -f1 > ../wrapper-sha.txt
  k="$(git cat-file -t "refs/tags/$t")"
  { echo "Tag $t: $([ "$k" = commit ] && echo "lightweight, no signature" || echo annotated), commit $(git rev-parse HEAD)."
    [ "$k" != tag ] || git tag -v "$t" 2>&1 | tail -n2 || true
    git verify-commit HEAD >/dev/null 2>&1 && echo "Commit signature: valid." || echo "Commit signature: not verified (no trusted key in the container)."
  } > ../tag.txt
' sh "$VERSION" "$VCODE" "$REPO_URL" || rc=$?
case "$rc" in
  0) ;;
  20) nov "Upstream has no tag ${TAG}." ;;
  22) nov "android/app/build.gradle at ${TAG} is not versionName ${VERSION}, versionCode ${VCODE}." ;;
  *) nov "Clone failed (exit ${rc}; see ${W}/clone.log)." ;;
esac
COMMIT="$(cat "${W}/commit.txt" 2>/dev/null || true)"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the commit of ${TAG}."
ws_ok "${TAG} is commit ${COMMIT}."
# C11: the committed gradle-wrapper.jar is a build tool: it must be the one Gradle publishes.
gv="$(cat "${W}/gradle-version.txt")"; [[ "$gv" =~ ^[0-9.]+$ ]] || nov "Could not read the Gradle version from gradle-wrapper.properties."
fetch "https://services.gradle.org/distributions/gradle-${gv}-wrapper.jar.sha256" "${W}/wrapper.sha256"
[[ "$(tr -d ' \n' < "${W}/wrapper.sha256")" == "$(cat "${W}/wrapper-sha.txt")" ]] \
  || nov "gradle-wrapper.jar ($(cat "${W}/wrapper-sha.txt")) is not the wrapper Gradle publishes for ${gv}: not running it."
WRAP="gradle-wrapper.jar from git has the sha256 Gradle publishes for ${gv}"; ws_ok "${WRAP}."

ws_section "BUILD COMMAND (from upstream's build.sh)"
# build.sh runs offline in a container, with a "docker" that only records its arguments.
cat > "${W}/tools/docker" <<'EOF'
#!/bin/sh
[ ! -e /rec/argv ] || { echo "build.sh calls docker more than once" >&2; exit 97; }
printf '%s\0' "$@" > /rec/argv
EOF
chmod 0755 "${W}/tools/docker"; mkdir -p "${W}/rec"; rc=0
# shellcheck disable=SC2046
ctr command "${W}/rec/build-sh.log" $(ws_user_flags) --network none -e HOME=/tmp -e PATH=/rec-bin:/usr/bin:/bin -v "${W}/src:${SRC_DIR}:ro" \
  -v "${W}/tools:/rec-bin:ro" -v "${W}/rec:/rec" -w "$SRC_DIR" --entrypoint bash "$TOOLS_IMG" build.sh --no-tty || rc=$?
[[ "$rc" -eq 0 && -s "${W}/rec/argv" ]] || nov "Could not read the docker call of build.sh (exit ${rc}; see ${W}/rec/build-sh.log)."
mapfile -d '' -t A < "${W}/rec/argv"
[[ "${A[0]}" == run ]] || nov "build.sh calls 'docker ${A[0]}', not 'docker run': this script needs an update."
BENV=() BCMD=() BIMG="" GRADLE_REL="" i=1
while [[ "$i" -lt "${#A[@]}" ]]; do
  v="${A[$((i + 1))]:-}"
  case "${A[$i]}" in
    --rm) i=$((i + 1)) ;;
    --name) i=$((i + 2)) ;;   # one fixed name upstream; ours is unique
    -e) [[ "$v" == *=* ]] || nov "build.sh passes the host's ${v} to docker: this script needs an update."
        [[ "$v" != GRADLE_USER_HOME="${SRC_DIR}"/* ]] || GRADLE_REL="${v#*="${SRC_DIR}"/}"
        BENV+=(-e "$v"); i=$((i + 2)) ;;
    -v) [[ "$v" == "${SRC_DIR}:${SRC_DIR}" ]] || nov "build.sh mounts ${v}: this script needs an update."; i=$((i + 2)) ;;
    -*) nov "build.sh passes docker ${A[$i]}: this script needs an update." ;;
    *) BIMG="${A[$i]}" BCMD=("${A[@]:$((i + 1))}"); break ;;
  esac
done
[[ "${BIMG#docker.io/}" =~ ^${BUILDER_REPO}(:[A-Za-z0-9._-]+)?@sha256:[0-9a-f]{64}$ && "${#BCMD[@]}" -gt 0 ]] || nov "build.sh uses image '${BIMG}', not ${BUILDER_REPO} by digest: this script needs an update."
BIMG="docker.io/${BUILDER_REPO}@${BIMG##*@}"   # full name, or podman asks or fails
ws_ok "Build image: ${BIMG}"
ws_info "Environment: ${BENV[*]}"

ws_section "BUILD (upstream's command: yarn install --frozen-lockfile, ./gradlew app:assembleRelease)"
rc=0
# shellcheck disable=SC2046
ctr build "${W}/build.log" $(ws_user_flags) -e HOME=/tmp -e ANDROID_SDK_HOME=/tmp -e ANDROID_PREFS_ROOT=/tmp \
  "${IP_ENV[@]}" "${BENV[@]}" -v "${W}/src:${SRC_DIR}" "$BIMG" "${BCMD[@]}" || rc=$?
ftbfs_note=""
if [[ "$rc" -ne 0 ]]; then
  # ftbfs only when Gradle itself failed (exit 1, BUILD FAILED) on a source error. A failed yarn install
  # or library download ends in exit 127 (build.sh then looks for ./gradlew in the wrong folder).
  kind="$(failure_kind "${W}/build.log")"
  [[ "$rc" -eq 1 && "$kind" == source ]] && grep '^BUILD FAILED' "${W}/build.log" >/dev/null \
    || nov "Build failed (exit ${rc}, ${kind}); not a source error in the Gradle step. Log: ${W}/build.log"
  ws_error "The build reports a source error at ${COMMIT}."
  ftbfs_note="ZEUS ${VERSION} (${SRC}): upstream's build.sh failed at ${TAG}, commit ${COMMIT}, with a compiler or bundler error. Log: build.log"
fi

results() {
  local d=""
  if [[ "$1" == ftbfs ]]; then d="(no build to compare: $2)"$'\n'
  else
    d+="${f}: ${COUNTED} differing entr(ies)"$'\n'
    if [[ "$COUNTED" -gt 0 ]]; then
      d+=$'\n'"Differing entries (first 5 of ${COUNTED}; full list: ${W}/cmp/counted.txt):"$'\n'
      d+="$(head -n5 "${W}/cmp/counted.txt" | sed 's/^/  /')"$'\n'
    fi
    [[ ! -s "${W}/cmp/accepted.txt" ]] || d+=$'\n'"Accepted differences, excluded from the verdict:"$'\n'"$(sed 's/^/  /' "${W}/cmp/accepted.txt")"$'\n'
  fi
  d+=$'\n'"Revision, tag (and its signature):"$'\n'"$(cat "${W}/tag.txt")"
  echo ""
  ws_results_block "$APP_ID" "$SIGNER" "$VNAME" "$APK_VCODE" "$1" "$APP_HASH" "$COMMIT" "$d"
  echo ""
  echo "appHash is the ${SRC} as provided (publish this one); the hashes below are labelled."
  [[ -z "$BUILT_HASH" ]] || { echo "  official ${f}: ${OFF_HASH}"; echo "  built zeus-${ARCH}.apk (unsigned): ${BUILT_HASH}"; }
  [[ ! -s "${W}/cmp/prebuilt.txt" ]] || { echo "Prebuilt libraries fetch-libraries.sh downloaded, not rebuilt here (C11):"; sed 's/^/  /' "${W}/cmp/prebuilt.txt"; }
  [[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${W}"
}
if [[ -n "$ftbfs_note" ]]; then
  results ftbfs "source error at ${COMMIT}"
  ws_write_yaml ftbfs "$ftbfs_note" "${HASHES[@]}"
  exit 1
fi
apk="${W}/src/android/app/build/outputs/apk/release/zeus-${ARCH}.apk"
[[ -s "$apk" ]] || nov "build.sh exited 0 but left no zeus-${ARCH}.apk."
cp "$apk" "${W}/built/zeus-${ARCH}.apk"

ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
BL_SH="${W}/tools/ws-buildlock.sh"; BL="${W}/build-lock/build-lock.json"; bl_rc=0
if [[ -z "$GRADLE_REL" || ! -d "${W}/src/${GRADLE_REL}" ]]; then ws_warn "build-lock skipped: no Gradle cache inside the checkout."
elif ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "$BL_SH" \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  # shellcheck disable=SC2046
  ctr lock "${W}/build-lock.log" $(ws_user_flags) -e HOME=/tmp -v "${W}/build-lock:/build-lock" -v "${BL_SH}:/ws-buildlock.sh:ro" \
    -v "${W}/src/${GRADLE_REL}:/g:ro" -v "${W}/src:/src:ro" --entrypoint bash "$TOOLS_IMG" /ws-buildlock.sh --out /build-lock --gradle-home /g \
    --src /src --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" > /dev/null || bl_rc=$?
  if [[ "$bl_rc" -eq 0 && -s "$BL" ]] && grep -q '"ecosystem": *"gradle"' "$BL" && grep -q '"ecosystem": *"npm"' "$BL"; then
    BUILD_LOCK_FILE="$BL"; ws_ok "build-lock.json (gradle and npm rows): ${BL} (sha256 $(ws_sha256 "$BL"))"
  else ws_warn "No usable build-lock.json with gradle and npm rows (exit ${bl_rc}; see ${W}/build-lock.log)."; fi
else ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."; fi

ws_section "COMPARE"
cat > "${W}/tools/cmp.py" <<'EOF'
import collections, hashlib, os, re, subprocess, sys, xml.etree.ElementTree as ET, zipfile
off, bui = sys.argv[1:3]
NAME = '{http://schemas.android.com/apk/res/android}name'
VALUE = '{http://schemas.android.com/apk/res/android}value'
SIG = re.compile(r'META-INF/(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC))')
def sha(b): return hashlib.sha256(b).hexdigest()
def fsha(p):
    with open(p, 'rb') as f: return sha(f.read())
def entries(apk):  # {name: content}, and the names stored more than once
    z = zipfile.ZipFile(apk); l = [i for i in z.infolist() if not i.is_dir()]
    return {i.filename: z.read(i) for i in l}, [k for k, n in collections.Counter(i.filename for i in l).items() if n > 1]
def decode(apk, d):  # an apktool failure ends the run with no verdict
    if not os.path.isdir(d):
        subprocess.run(['java', '-jar', 'tools/apktool.jar', 'd', '-f', '--no-src', '-o', d, apk], check=True, stdout=subprocess.DEVNULL)
    return d
def res_tree(d):
    return {os.path.relpath(os.path.join(r, f), d): fsha(os.path.join(r, f)) for r, _, fs in os.walk(d + '/res') for f in fs}
def manifest(d, strip):  # canonical XML, and how many Play labels were removed (official side only)
    root, n = ET.parse(d + '/AndroidManifest.xml').getroot(), 0
    for parent in (list(root.iter()) if strip else []):
        for c in list(parent):
            if c.tag == 'meta-data' and c.get(NAME) == 'com.android.vending.derived.apk.id' and (c.get(VALUE) or '').isdigit():
                parent.remove(c); n += 1
    return ET.canonicalize(ET.tostring(root, encoding='unicode'), strip_text=True), n
def moved(d):  # apktool takes uses-sdk and the version out of the manifest, into apktool.yml
    return re.findall(r'^(?:sdkInfo|versionInfo):\n(?:  .*\n)+', open(d + '/apktool.yml').read(), re.M)
def play_label_only():
    do, db = decode(off, 'cmp/dec/official'), decode(bui, 'cmp/dec/built')
    (mo, n), (mb, _) = manifest(do, True), manifest(db, False)
    return n > 0 and mo == mb and moved(do) == moved(db) and res_tree(do) == res_tree(db)
os.makedirs('cmp/dec', exist_ok=True)
(a, da), (b, db) = entries(off), entries(bui)
cnt, acc = [], []
for k in sorted(set(da) | set(db)): cnt.append(f'{k} stored more than once in {"the official" if k in da else "the built"} APK')
for k in sorted(set(a) | set(b)):
    if k in a and k in b and a[k] == b[k]: continue
    if k not in b and SIG.fullmatch(k): acc.append(f'{k} (signature file, official only)'); continue
    if k == 'stamp-cert-sha256' and k not in b and len(a[k]) == 32: acc.append(f'{k} (Google Play SourceStamp, 32 bytes, official only)'); continue
    if k == 'AndroidManifest.xml' and k in a and k in b and play_label_only():
        acc.append(f'{k} (only Google Play\'s com.android.vending.derived.apk.id; decoded res/ identical)'); continue
    if k == 'resources.arsc' and k in a and k in b:  # shown decoded, always counted
        decode(off, 'cmp/dec/official'); decode(bui, 'cmp/dec/built')
    cnt.append(k + (' only in official' if k not in b else ' only in built' if k not in a else ' differs'))
open('cmp/counted.txt', 'w').write(''.join(x + '\n' for x in cnt))
open('cmp/accepted.txt', 'w').write(''.join(x + '\n' for x in acc))
# C11: the prebuilt archives fetch-libraries.sh put in the tree, and the official APK's native
# libraries that no CMake target of this build links.
linked, ninja, pre = set(), re.compile(r'^build ([^ :]+\.so): \w*SHARED_LIBRARY_LINKER', re.M), []
for r, ds, fs in os.walk('src'):
    ds[:] = sorted(x for x in ds if x not in ('.git', '.gradle-cache') and (r, x) != ('src', 'ios'))
    if 'build.ninja' in fs and '.cxx' in r.split('/'):
        linked |= {os.path.basename(m) for m in ninja.findall(open(r + '/build.ninja', errors='replace').read())}
    if r.startswith('src/android/') and not {'build', '.cxx'} & set(r.split('/')):
        for x in sorted(fs):
            if x.endswith(('.aar', '.zip', '.jar', '.so')) and x != 'gradle-wrapper.jar':
                p = os.path.join(r, x)
                so = sorted({os.path.basename(m) for m in zipfile.ZipFile(p).namelist() if m.endswith('.so')}) if not x.endswith('.so') else []
                pre.append(f'{p[4:]} sha256 {fsha(p)}' + (f' ({", ".join(so)})' if so else ''))
open('cmp/prebuilt.txt', 'w').write(''.join(x + '\n' for x in pre))
so = {os.path.basename(k) for k in a if k.startswith('lib/') and k.endswith('.so')}
open('cmp/not-linked.txt', 'w').write(''.join(x + '\n' for x in sorted(so - linked)))
print(f'RESULT|{len(cnt)}|{fsha(off)}|{fsha(bui)}')
EOF
rc=0
# shellcheck disable=SC2046
ctr cmp "${W}/cmp/cmp.log" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint python3 "$TOOLS_IMG" \
  tools/cmp.py "official/${f}" "built/zeus-${ARCH}.apk" || rc=$?
IFS='|' read -r x COUNTED OFF_HASH BUILT_HASH < <(tail -n1 "${W}/cmp/cmp.log") || true
[[ "$rc" -eq 0 && "$x" == RESULT && "$COUNTED" =~ ^[0-9]+$ && "$OFF_HASH" == "$APP_HASH" ]] || nov "Comparison failed (exit ${rc}; see ${W}/cmp/cmp.log)."
ws_diff_preview "${W}/cmp/counted.txt"
# D6: resources that differ are shown decoded (apktool), line by line.
if grep -E '^(resources\.arsc|AndroidManifest\.xml) differs$' "${W}/cmp/counted.txt" >/dev/null; then
  for x in apktool.yml res AndroidManifest.xml; do diff -r -I '^apkFileName:' "${W}/cmp/dec/official/$x" "${W}/cmp/dec/built/$x" || true; done > "${W}/cmp/res-diff.txt"
  ws_diff_preview "${W}/cmp/res-diff.txt"
fi
PREBUILT="$(cut -d' ' -f1,4- "${W}/cmp/prebuilt.txt" | paste -sd';' - | sed 's/;/; /g')" NOT_LINKED="$(paste -sd' ' "${W}/cmp/not-linked.txt")"
LIB_VERSIONS="$(tr -d ' \n' < "${W}/src/fetch-libraries-versions.json" 2>/dev/null | grep -oE '"[a-z-]+":\{"version":"[^"]+"' | sed -E 's/^"([^"]+)":\{"version":"([^"]+)"/\1 \2/' | paste -sd',' - | sed 's/,/, /g' || true)"

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing entries)"; fi
results "$verdict"
ws_write_yaml "$verdict" "ZEUS ${VERSION} (${APK_VCODE}) ${SRC} vs tag ${TAG}, commit ${COMMIT}.${GH_NOTE:+ ${GH_NOTE}} Signer ${SIGNER}: ${SIGNER_NOTE}.
Build: the docker call of upstream's build.sh, in the image it pins (${BIMG##*@}), run as a normal user with HOME=/tmp.${IP_NOTE:+ ${IP_NOTE}}
Compared: the uncompressed content of every ZIP entry, byte for byte (not ZIP order, compression, timestamps or the APK signing block). Differing entries: ${COUNTED}$([[ "$COUNTED" -eq 0 ]] || echo " ($(head -n5 "${W}/cmp/counted.txt" | paste -sd';' -))"). Accepted: $([[ -s "${W}/cmp/accepted.txt" ]] && paste -sd';' "${W}/cmp/accepted.txt" || echo none).
Prebuilt libraries, checked by sha256 by upstream's fetch-libraries.sh and not rebuilt here (C11): ${LIB_VERSIONS:-versions not read}; files: ${PREBUILT:-none found}. LND, LDK Node and Cashu restore come from ZEUS's own GitHub releases, cdk from Maven Central. ${WRAP}.
Native libraries in the official APK that no CMake target of this build links: ${NOT_LINKED:-none}." "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
