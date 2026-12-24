#!/usr/bin/env bash
# muun-v0.4.0_build.sh - Muun Wallet (io.muun.apollo) Android reproducible build verification
# Version:          v0.4.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-02
# Organization:     WalletScrutiny.com
# App ID:           io.muun.apollo
# Project:          https://github.com/muun/apollo
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit.
# Steps: read the official Google Play APK (Muun ships one APK per ABI, only on Play), clone the release
#   tag, check its committed build tools (C11), build the tag's own android/Dockerfile up to its `build`
#   stage (as upstream's build-release.yml, plus the small patches below), copy out the APK for the
#   official's ABI, record build-lock.json from the image's Gradle cache (#1000; never changes the verdict),
#   unzip both APKs and compare every file. Root META-INF signing files present only in the official APK are
#   excluded by name; a differing resources.arsc is decoded with apktool (ws-notes resources.arsc policy).
# Dockerfile patches, each applied only when its target text is present, each reported:
#   1 FROM images without a registry get docker.io/library/ (podman needs it; same digest)
#   2 librs_build: "$TARGETS" replaced by the value of the Dockerfile's own ARG TARGETS (carried since v0.2;
#     same value as upstream's, so it changes nothing when the ARG reaches the child stage)
#   3 only on the Debian 11 openjdk:17-jdk-slim base (tags up to 55.x): apt skips the expired
#     bullseye-security Valid-Until and installs from the frozen bullseye main archive
#   4 sdkmanager no longer has the legacy "tools" package: install platform-tools only
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault:
#   network, registry, runtime, a failing step outside Gradle, or a Gradle failure that is not a specific
#   compiler or resource error. ftbfs only when Gradle reports its failure and ws_gradle_failure_kind (on the
#   log without BuildKit's step prefixes) calls it a source error.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="muun-v0.4.0_build.sh"
SCRIPT_VERSION="v0.4.0"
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

APP_ID="io.muun.apollo"
REPO_URL="https://github.com/muun/apollo.git"
# Probe, clone and compare image (aapt/apksigner in build-tools 29.0.3, apktool, git, unzip, diff), pinned.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
BUILDLOCK_REV="6eb3c49f860de9b6fbe152cb0c71dd9a4413a979"
BUILDLOCK_SHA256="fc1d41a45cd1fb455edab9478078c827937761c85966272f4487930f718f8812"
# Validates build-lock.json before it is offered for upload (same pin as electrumandroid-v2.5.0).
PY_IMG="docker.io/library/python:3.12-slim@sha256:423ed6ab25b1921a477529254bfeeabf5855151dc2c3141699a1bfc852199fbf"
read -r -d '' BL_CHECK <<'EOF' || true
import json, re, sys
p, app, ver, commit = sys.argv[1:5]
try:
    j = json.load(open(p))
except Exception as e:
    sys.exit(f"invalid JSON: {e}")
if not isinstance(j, dict):
    sys.exit("not a JSON object")
want = {"tool": "ws-buildlock", "appId": app, "appVersion": ver, "platform": "android", "commit": commit}
bad = [k for k, v in want.items() if j.get(k) != v]
a = j.get("artifacts")
n = sum(1 for x in a if isinstance(x, dict) and x.get("ecosystem") == "gradle"
        and isinstance(x.get("sha256"), str) and re.fullmatch(r"[0-9a-f]{64}", x["sha256"])) if isinstance(a, list) else 0
if bad or n == 0:
    sys.exit(f"fields not matching: {','.join(bad) or 'none'}; Gradle artifacts with sha256: {n}")
print(n)
EOF
# C11: Gradle's wrapper checksum list (gradle/actions), pinned by commit and sha256.
WRAPPER_LIST="https://raw.githubusercontent.com/gradle/actions/399f0d30eada823574cf687cf8871154d0fc66e5/sources/src/wrapper-validation/wrapper-checksums.json"
WRAPPER_LIST_SHA256="c5deb57f25df459bdd954a08338c685caf08b05b302afcd1fefd21c77c70f927"
# C11: committed linters/checkstyle jar = checkstyle's GitHub release jar (9.2.1 checked 2026-12-02).
declare -A CHECKSTYLE_SHA256=([9.2.1]=12a66dfc4afd034da081385717ccb9c028d481313c9873c12ecf7f5cdb09daf6)
C11_GAP="Muun's own JitPack forks (com.github.muun:bitcoinj, com.github.muun:glide-transformations, com.github.muun.barcodescanner:zxing, com.github.muun.sqldelight:gradle-plugin) are not rebuilt from source"

VERSION="" ARCH="" BINARY="" TAG="" COMMIT="" SIGNER="" VNAME="" VCODE="" APP_HASH="" ABIS="" COMMIT_SIG=""
W="" BG_PID="" IMG="" BUILT_HASH="" BUILD_LOCK_FILE="" PATCHES="" NOT_NEEDED="" TOOLS=""

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} --binary <apk|dir> [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  the official Google Play APK (Muun ships one APK per ABI, only on Google Play),
                   or a directory holding exactly one such APK
  --version        release version; must match the APK's versionName (read from the APK when omitted)
  --arch           ABI; must match the APK's native code (read from the APK when omitted)
  --type           accepted for ABS compatibility; unused
  --help
Exit codes: 0 reproducible, 1 not_reproducible/ftbfs/no verdict, 2 invalid parameters
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$BINARY" ]] || inv "--binary is required: Muun publishes its APK only on Google Play, so there is nothing to download."
[[ -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|x86) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9A-Za-z._-]+$ ]] || inv "Unsafe version string: ${VERSION}"
BINARY="$(realpath "$BINARY")"
if [[ -d "$BINARY" ]]; then
  mapfile -t apks < <(find "$BINARY" -maxdepth 1 -type f -name '*.apk' | sort)
  [[ "${#apks[@]}" -eq 1 ]] || inv "${BINARY} holds ${#apks[@]} APK files; Muun ships one APK: pass it, or a folder with only it."
  BINARY="${apks[0]}"
fi

ws_results_init
ws_engine
command -v curl >/dev/null || nov "curl is required on the host (fetches checksum lists and ws-buildlock.sh)"
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
[[ "$WS_ENGINE" != docker ]] || export DOCKER_BUILDKIT=1

# Long steps run in the background in their own process group (set -m), stdin /dev/null, so a stop
# (INT/TERM) reaches the traps at once and the exit hook stops the step and everything it started
# (engine client, tee) before the library removes containers and images (Electrum v2.5.0 pattern).
bg_wait() {
  local rc=0
  set -m; ( trap - ERR; set +e; "$@" ) < /dev/null & BG_PID=$!; set +m
  wait "$BG_PID" || rc=$?
  BG_PID=""
  return "$rc"
}
ws_cleanup_hook() {
  local p="$BG_PID" i
  [[ -n "$p" ]] || return 0
  kill -TERM -- "-$p" 2>/dev/null || true
  for i in $(seq 1 30); do kill -0 -- "-$p" 2>/dev/null || break; sleep 1; done
  kill -KILL -- "-$p" 2>/dev/null || true
  wait "$p" 2>/dev/null || true
  BG_PID=""
}
# logged LOG CMD...: output to the terminal and LOG; CMD's exit code, or 90 if LOG was not written.
logged() { local l="$1"; shift; "$@" 2>&1 | tee "$l"; local s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 ]] || return 90; return "${s[0]}"; }
# wsi NAME ARGS...: named run in the WS image, as the caller, workspace at /w (removed at exit).
wsi() {
  local n="muun-${WS_RUN_ID}-$1"; shift
  ws_track_container "$n"
  # shellcheck disable=SC2046
  ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "$WS_IMG" -c "$@"
}

ws_section "OFFICIAL APK"
read -r -d '' PROBE_SH <<'EOF' || true
A=/opt/android-sdk/build-tools/29.0.3
b="$($A/aapt dump badging "$1" 2>/dev/null)"
g() { printf '%s\n' "$b" | head -n1 | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
n="$(printf '%s\n' "$b" | sed -n "s/^native-code: //p" | tr -d "'")"
s="$($A/apksigner verify --print-certs "$1" 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
echo "$(g name)|$(g versionName)|$(g versionCode)|${n}|${s}|$(sha256sum "$1" | cut -d' ' -f1)"
EOF
d="$(dirname "$BINARY")"
probe="$(ws_ctr run --rm -v "${d}:/a:ro" --entrypoint sh "$WS_IMG" -c "$PROBE_SH" sh "/a/$(basename "$BINARY")" | tail -n1)" \
  || nov "Could not run the APK probe container (${WS_IMG})."
IFS='|' read -r pkg VNAME VCODE ABIS SIGNER APP_HASH <<< "$probe"
[[ -n "$pkg" ]] || nov "Could not read the manifest of $(basename "$BINARY")."
[[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: $(basename "$BINARY") is ${pkg}, expected ${APP_ID}."
[[ "$VNAME" =~ ^[0-9A-Za-z._-]+$ ]] || nov "Could not read a usable versionName from the APK ('${VNAME}')."
[[ -z "$VERSION" || "$VERSION" == "$VNAME" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$VNAME"
read -r -a abi_list <<< "$ABIS"
if [[ "${#abi_list[@]}" -eq 1 ]]; then
  [[ -z "$ARCH" || "$ARCH" == "${abi_list[0]}" ]] || inv "--arch ${ARCH} does not match the APK's native code (${abi_list[0]})."
  ARCH="${abi_list[0]}"
else
  inv "The APK's native code is '${ABIS:-none}', not one ABI: is this the Play APK of one device?"
fi
ws_ok "${APP_ID} ${VNAME} (${VCODE}), ${ARCH}, sha256 ${APP_HASH}"
ws_info "Signer #1: ${SIGNER:-none}"

ws_workspace muun "$VERSION"
W="$WS_WORKDIR"
BL_DIR="${W}/build-lock"
mkdir -p "${W}/official" "${W}/built" "${W}/tools"
cp "$BINARY" "${W}/official/official.apk"

ws_section "SOURCE"
rc=0
tags="$(ws_ctr run --rm -e HOME=/tmp --entrypoint git "$WS_IMG" ls-remote --tags --exit-code "$REPO_URL" \
  "refs/tags/v${VERSION}" "refs/tags/${VERSION}")" || rc=$?
[[ "$rc" -ne 2 ]] || nov "No git tag v${VERSION} or ${VERSION} in ${REPO_URL}: no source to build."
[[ "$rc" -eq 0 ]] || nov "git ls-remote failed (rc ${rc}); network problem?"
if grep -q "refs/tags/v${VERSION}\$" <<< "$tags"; then TAG="v${VERSION}"
elif grep -q "refs/tags/${VERSION}\$" <<< "$tags"; then TAG="${VERSION}"
else nov "Could not parse the tag from git ls-remote."; fi
ws_git_checkout "$WS_IMG" "$REPO_URL" "$TAG" "${W}/src"
COMMIT="$WS_COMMIT"
COMMIT_SIG="$(wsi sig 'git -C /w/src log -1 --format=%G? HEAD' 2>/dev/null | tail -n1 || true)"
case "$COMMIT_SIG" in
  N) COMMIT_SIG="unsigned" ;; E) COMMIT_SIG="signed, key not available, not verified" ;;
  G|U) COMMIT_SIG="good signature" ;; ?) COMMIT_SIG="signature status ${COMMIT_SIG}" ;; *) COMMIT_SIG="not checked" ;;
esac
DF="${W}/src/android/Dockerfile"
[[ -f "$DF" ]] || nov "Tag ${TAG} has no android/Dockerfile."
ws_ok "Tag ${TAG} (${WS_TAG_TYPE}), commit ${COMMIT}; commit ${COMMIT_SIG}"

ws_section "COMMITTED BUILD TOOLS (C11)"
# Every gradle-wrapper.jar must be a known Gradle wrapper before ./gradlew runs: Gradle's pinned list,
# else services.gradle.org's checksum for the version its gradle-wrapper.properties names.
ws_fetch "$WRAPPER_LIST" "${W}/tools/wrapper-checksums.json" "$WRAPPER_LIST_SHA256"
while IFS= read -r j; do
  h="$(ws_sha256 "$j")"
  v="$(grep -B1 "\"checksum\": *\"$h\"" "${W}/tools/wrapper-checksums.json" | sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' | head -n1 || true)"
  if [[ -z "$v" ]]; then
    dv="$(sed -n 's#^distributionUrl=.*/gradle-\([0-9][0-9A-Za-z.-]*\)-\(bin\|all\)\.zip.*#\1#p' "$(dirname "$j")/gradle-wrapper.properties" 2>/dev/null | head -n1 || true)"
    [[ -n "$dv" ]] || nov "${j#"${W}/src/"} (sha256 ${h}) is not in Gradle's list and names no Gradle version; not running it."
    ws_fetch "https://services.gradle.org/distributions/gradle-${dv}-wrapper.jar.sha256" "${W}/tools/wrapper-${dv}.sha256"
    [[ "$(tr -d ' \n' < "${W}/tools/wrapper-${dv}.sha256")" == "$h" ]] || nov "${j#"${W}/src/"} (sha256 ${h}) is not a known Gradle wrapper; not running it."
    v="$dv"
  fi
  TOOLS+="${TOOLS:+; }${j#"${W}/src/"} = Gradle ${v} wrapper (${h})"
  ws_ok "${j#"${W}/src/"}: Gradle ${v} wrapper (${h})"
done < <(find "${W}/src" -name gradle-wrapper.jar -not -path '*/.git/*' | sort)
grep -q 'gradle-wrapper.jar = ' <<< "$TOOLS" || nov "No gradle/wrapper/gradle-wrapper.jar found at ${TAG}; the Dockerfile runs ./gradlew."
while IFS= read -r j; do
  v="$(basename "$j")"; v="${v#checkstyle-}"; v="${v%-all.jar}"; h="$(ws_sha256 "$j")"
  want="${CHECKSTYLE_SHA256[$v]:-}"
  if [[ -z "$want" ]]; then
    ws_fetch "https://github.com/checkstyle/checkstyle/releases/download/checkstyle-${v}/checkstyle-${v}-all.jar" "${W}/tools/checkstyle.jar"
    want="$(ws_sha256 "${W}/tools/checkstyle.jar")"
  fi
  [[ "$h" == "$want" ]] || nov "${j#"${W}/src/"} (sha256 ${h}) differs from checkstyle ${v}'s release jar (${want})."
  TOOLS+="; ${j#"${W}/src/"} = checkstyle ${v} release jar (${h})"
  ws_ok "${j#"${W}/src/"}: checkstyle ${v} release jar (${h})"
done < <(find "${W}/src/linters" -name 'checkstyle-*-all.jar' 2>/dev/null | sort)
others="$(find "${W}/src" -not -path '*/.git/*' -type f \( -name '*.jar' -o -name '*.aar' -o -name '*.so' -o -name '*.a' -o -name '*.dex' -o -name '*.apk' \) \
  ! -name gradle-wrapper.jar ! -name 'checkstyle-*-all.jar' | sed "s#^${W}/src/##" | sort || true)"
[[ -z "$others" ]] || ws_warn "Other committed binaries, not checked: ${others//$'\n'/, }"
ws_warn "C11 gap: ${C11_GAP}."

ws_section "DOCKERFILE PATCHES"
DFW="${W}/Dockerfile.ws"
dpatch() {  # ID, fixed text that must be present, sed expression
  if grep -qF -- "$2" "$DFW"; then sed -i -E -e "$3" "$DFW"; PATCHES+="${PATCHES:+, }$1"
  else NOT_NEEDED+="${NOT_NEEDED:+, }$1"; fi
}
sed -E 's#^(FROM( --platform=[^ ]+)? )([a-z0-9][a-z0-9._-]*)([:@][^ /]*)( .*)?$#\1docker.io/library/\3\4\5#' "$DF" > "$DFW"
if cmp -s "$DF" "$DFW"; then NOT_NEEDED+="1"; else PATCHES+="1"; fi
if grep -E '^FROM ' "$DFW" | sed -E 's/^FROM( --platform=[^ ]+)? ([^ ]+).*/\2/' | grep '[:@]' | grep -vqE '^[a-z0-9.-]+\.[a-z]+(:[0-9]+)?/'; then
  nov "The tag's Dockerfile has a FROM image this script cannot qualify with a registry."
fi
T="$(sed -n 's/^ARG TARGETS="\([^"]*\)"$/\1/p' "$DFW" | head -n1 || true)"
[[ -z "$T" || "$T" =~ ^[a-z0-9_\ -]+$ ]] || nov "Unexpected ARG TARGETS value in the tag's Dockerfile: ${T}"
if [[ -n "$T" ]]; then dpatch 2 'TARGETS="$TARGETS"' "s|TARGETS=\"\\\$TARGETS\"|TARGETS=\"${T}\"|"; else NOT_NEEDED+="${NOT_NEEDED:+, }2"; fi
if grep -qE '^FROM .*openjdk:17-jdk-slim' "$DFW"; then
  dpatch 3a 'RUN apt-get update \' 's|^RUN apt-get update \\$|RUN apt-get update -o Acquire::Check-Valid-Until=false \\|'
  dpatch 3b 'apt-get install --yes --no-install-recommends \' \
    's|apt-get install --yes --no-install-recommends \\$|apt-get install --yes --no-install-recommends -t bullseye \\|'
else
  NOT_NEEDED+="${NOT_NEEDED:+, }3 (base is not Debian 11)"
fi
dpatch 4 'RUN sdkmanager "tools" "platform-tools"' 's|^RUN sdkmanager "tools" "platform-tools"$|RUN sdkmanager "platform-tools"|'
grep -qE '^FROM .* AS build$' "$DFW" || nov "The tag's Dockerfile has no 'build' stage."
ws_info "Applied: ${PATCHES:-none}. Not needed (text not present): ${NOT_NEEDED:-none}."
diff "$DF" "$DFW" | grep '^>' | sed 's/^> /  /' || true

ws_section "BUILD (the tag's android/Dockerfile, stage 'build')"
IMG="localhost/ws-muun-build:${WS_RUN_ID}"
ws_track_image "$IMG"
# Podman --layers=false keeps no per-step or per-stage images (checked with podman 4.9); docker: BuildKit, no cache.
bargs=(--no-cache); [[ "$WS_ENGINE" != podman ]] || bargs=(--layers=false)
ws_info "Expect 30-90 minutes: Android SDK, NDK, Go, Rust toolchains, then Gradle."
rc=0
bg_wait logged "${W}/build.log" "${CTR[@]}" build "${bargs[@]}" -f "$DFW" --target build -t "$IMG" --ulimit nofile=65536:65536 "${W}/src" || rc=$?
if [[ "$rc" -ne 0 ]]; then
  # 90: log not written; 125+: engine error, not run, killed or stopped. Else ftbfs only when Gradle itself
  # failed with a compiler or resource error; any other step (apt, sdkmanager, rustup, Go) = no verdict.
  [[ "$rc" -ne 90 && "$rc" -lt 125 ]] || nov "Build exited ${rc} (log not written, engine error, killed or stopped); no verdict. Log: ${W}/build.log"
  sed -E 's/^#[0-9]+ [0-9]+\.[0-9]+ //' "${W}/build.log" > "${W}/build-gradle-view.log"   # drop BuildKit's step prefixes
  grep -qE '^FAILURE: Build failed with an exception|^BUILD FAILED in ' "${W}/build-gradle-view.log" \
    || nov "Build failed (exit ${rc}) outside Gradle; no verdict. Log: ${W}/build.log"
  kind="$(ws_gradle_failure_kind "${W}/build-gradle-view.log")"
  [[ "$kind" == source ]] || nov "Gradle failed (exit ${rc}, ${kind}); not a source error, no verdict. Log: ${W}/build.log"
  ws_error "Gradle reports a source error at ${TAG} (exit ${rc})."
  echo ""
  ws_results_block "$APP_ID" "${SIGNER:-N/A}" "$VNAME" "${VCODE:-N/A}" ftbfs "$APP_HASH" "$COMMIT" "(no build to compare: Gradle source error at ${TAG}; log ${W}/build.log)"
  ws_write_yaml ftbfs "Muun ${VERSION} (${ARCH}): the tag's android/Dockerfile failed at tag ${TAG}, commit ${COMMIT}, with a Gradle compiler or resource error."
  exit 1
fi
ws_ok "Image ${IMG} built (per-run, removed at exit)."
OUT_CTR="muun-${WS_RUN_ID}-out"
ws_track_container "$OUT_CTR"
ws_ctr create --name "$OUT_CTR" "$IMG" true > /dev/null || nov "Could not create a container from ${IMG}."
ws_ctr cp "${OUT_CTR}:/src/android/apolloui/build/outputs/apk/prod/release/." "${W}/built/" || nov "Could not copy the APKs out of ${IMG}."
ws_ctr rm -f "$OUT_CTR" > /dev/null 2>&1 || true
BUILT="${W}/built/apolloui-prod-${ARCH}-release-unsigned.apk"
[[ -f "$BUILT" ]] || nov "The build left no ${BUILT#"${W}/"} (found: $(cd "${W}/built" && ls -- *.apk 2>/dev/null | tr '\n' ' '))."
BUILT_HASH="$(ws_sha256 "$BUILT")"
ws_ok "Built: ${BUILT#"${W}/"} (${BUILT_HASH})"

ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
BL_SH="${W}/tools/ws-buildlock.sh" BL_STAGE="${W}/bl-staging" bl_rc=0 bl_n=0
mkdir -p "$BL_STAGE"
if curl -fsSL --max-time 60 -o "$BL_SH" "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" < /dev/null \
   && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]]; then
  n="muun-${WS_RUN_ID}-lock"; ws_track_container "$n"
  bg_wait logged "${W}/build-lock.log" ws_ctr run --rm --name "$n" -v "${W}/src:/src-git:ro" -v "${BL_STAGE}:/build-lock" \
    -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/src-git \
    -v "${BL_SH}:/ws-buildlock.sh:ro" --entrypoint bash "$IMG" -c 'exec bash /ws-buildlock.sh --out /build-lock \
    --gradle-home "${GRADLE_USER_HOME:-/root/.gradle}" --src /src-git --app-id "$1" --version "$2" --platform android --commit "$3"' \
    sh "$APP_ID" "$VERSION" "$COMMIT" > /dev/null || bl_rc=$?
  # Staged first, promoted only when valid: ABS uploads any build-lock/build-lock.json in its build dir.
  # The helper can exit 0 after a failed write, so the file is parsed as JSON and its identity checked.
  blf="${BL_STAGE}/build-lock.json" bl_chk=""
  links="$(find "$BL_STAGE" -type l -print -quit 2>/dev/null)" || links="find failed"
  if [[ "$bl_rc" -eq 0 && -f "$blf" && ! -L "$blf" && -z "$links" ]] && ! grep -q 'nothing recorded' "${W}/build-lock.log"; then
    n="muun-${WS_RUN_ID}-lockcheck"; ws_track_container "$n"
    # stdout = the count only; the engine's pull progress and the check's message go to a log.
    bl_n="$(ws_ctr run --rm --name "$n" -v "${BL_STAGE}:/b:ro" "$PY_IMG" python3 -I -c "$BL_CHECK" \
      /b/build-lock.json "$APP_ID" "$VERSION" "$COMMIT" 2> "${W}/build-lock-check.log")" || bl_rc=97
    [[ "$bl_rc" -eq 0 ]] || bl_chk="$(tail -n1 "${W}/build-lock-check.log" 2>/dev/null || true)"
  fi
  if [[ "$bl_rc" -eq 0 && "$bl_n" =~ ^[1-9][0-9]*$ ]] && mv -T "$BL_STAGE" "$BL_DIR"; then
    BUILD_LOCK_FILE="${BL_DIR}/build-lock.json"
    ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (${bl_n} Gradle artifacts, sha256 $(ws_sha256 "$BUILD_LOCK_FILE"))"
  else
    ws_warn "No usable build-lock.json (exit ${bl_rc}${bl_chk:+, check: ${bl_chk//$'\n'/ }}; see ${W}/build-lock.log)."
  fi
else
  ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."
fi
rm -rf -- "$BL_STAGE" 2>/dev/null || ws_warn "Could not remove ${BL_STAGE}."

ws_section "COMPARE"
cp "$BUILT" "${W}/built/built.apk"
wsi unzip 'mkdir -p official-unzipped built-unzipped && unzip -qq official/official.apk -d official-unzipped && unzip -qq built/built.apk -d built-unzipped' \
  || nov "Could not unzip the APKs."
DIFF_FILE="${W}/diff_full.txt"
wsi diff 'diff -qr official-unzipped built-unzipped > diff_full.txt; [ $? -le 1 ]' || nov "diff failed."
# Root META-INF signing files only, by name (meta-inf-filter-scope.md): never META-INF/ as a whole.
SIG='[^/]+\.(SF|RSA|DSA|EC)'
grep -vE "^Only in official-unzipped/META-INF: (${SIG}|MANIFEST\.MF)\$" \
  "$DIFF_FILE" > "${W}/diff_counted.txt" || true
COUNTED="$(grep -c '' "${W}/diff_counted.txt" || true)"
ARSC_NOTE=""
if grep -q 'resources\.arsc' "${W}/diff_counted.txt"; then
  ws_info "resources.arsc differs: decoding both APKs with apktool (resources only)..."
  wsi arsc 'apktool d -f --no-src --no-debug-info --frame-path /tmp/fw official/official.apk -o official-decoded >/dev/null 2>&1 &&
    apktool d -f --no-src --no-debug-info --frame-path /tmp/fw built/built.apk -o built-decoded >/dev/null 2>&1' || nov "apktool could not decode the APKs."
  wsi arscdiff 'diff -r official-decoded/res built-decoded/res > diff_resources_decoded.txt; [ $? -le 1 ]' || nov "diff of decoded resources failed."
  others="$(grep -vc 'resources\.arsc' "${W}/diff_counted.txt" || true)"
  changes="$(grep -E '^[<>]' "${W}/diff_resources_decoded.txt" | grep -v 'com.google.firebase.crashlytics.mapping_file_id' || true)"
  # Accepted only if res/ is identical, or every change is a Crashlytics mapping_file_id line and no file
  # exists on one side only or differs as binary.
  extra="$(grep -cE '^(Only in |Binary files )' "${W}/diff_resources_decoded.txt" || true)"
  if [[ ! -s "${W}/diff_resources_decoded.txt" ]] || { [[ "${extra:-0}" -eq 0 ]] && grep -qE '^[<>]' "${W}/diff_resources_decoded.txt" && [[ -z "$changes" ]]; }; then
    why="decoded res/ identical"
    [[ ! -s "${W}/diff_resources_decoded.txt" ]] || why="decoded res/ differs only in com.google.firebase.crashlytics.mapping_file_id"
    if [[ "$others" -eq 0 ]]; then
      COUNTED=0; ARSC_NOTE="resources.arsc: binary differs, ${why}: accepted (resources.arsc policy)."
    else
      ARSC_NOTE="resources.arsc: binary differs, ${why}; ${others} other difference(s) remain."
    fi
  else
    ARSC_NOTE="resources.arsc: decoded content differs ($(grep -c '' "${W}/diff_resources_decoded.txt") lines; ${W}/diff_resources_decoded.txt)."
  fi
  ws_info "$ARSC_NOTE"
fi

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} differing file(s), META-INF signing files excluded)"; fi
RAW="$(grep -c '' "$DIFF_FILE" || true)"
d="Differences: ${RAW} (diff -qr); counted: ${COUNTED} (official-only root META-INF signing files excluded)"$'\n'
[[ ! -s "$DIFF_FILE" ]] || d+="$(head -n5 "$DIFF_FILE")"$'\n'
d+="Full diff: ${DIFF_FILE}"$'\n'
[[ -z "$ARSC_NOTE" ]] || d+="${ARSC_NOTE}"$'\n'
d+=$'\n'"Revision, tag (and its signature):"$'\n'"Tag ${TAG} (${WS_TAG_TYPE}) at commit ${COMMIT}; commit ${COMMIT_SIG}."
echo ""
ws_results_block "$APP_ID" "${SIGNER:-N/A}" "$VNAME" "${VCODE:-N/A}" "$verdict" "$APP_HASH" "$COMMIT" "$d"
echo ""
echo "appHash is the official APK as provided (publish this one); built ${BUILT_HASH} ($(basename "$BUILT"))."
echo "Dockerfile patches applied: ${PATCHES:-none}; not needed: ${NOT_NEEDED:-none}."
echo "Committed build tools (C11): ${TOOLS}."
echo "C11 gap: ${C11_GAP}."
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Workspace: ${W}"
ws_write_yaml "$verdict" "Muun ${VERSION} (${ARCH}, Google Play APK) vs tag ${TAG}, commit ${COMMIT}.
Build: the tag's android/Dockerfile, stage build; script patches applied: ${PATCHES:-none}.
Compared: every file of both unzipped APKs (diff -qr); root META-INF signing files excluded by name. Differing files: ${COUNTED}.${ARSC_NOTE:+
${ARSC_NOTE}}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
