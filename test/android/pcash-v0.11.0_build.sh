#!/usr/bin/env bash
# P.CASH Terminal reproducible build verification, every channel
# Version:          v0.11.0
# Organization:     WalletScrutiny.com
# Last modified by: Carol (Buzz), Claude Code for Danny
# Last modified on: 2027-01-01
# App ID:           cash.p.terminal
# Project:          https://github.com/piratecash/pcash-wallet
#
# One script for every P.CASH artifact; the kind is read from CONTENTS, never the file name:
#   Play split set (dir)            -> master, :app:bundleRelease + bundletool, per split
#   p.cash.apk with Firebase        -> master (tag -google), :app:assembleRelease
#   p.cash.apk without Firebase     -> f-droid (tag -fdroid), :app:assembleRelease -Pfdroid=true
#   lone base.apk or config split   -> exit 2, no YAML
# Steps: download + GPG-verify p.cash.apk (no --binary), read metadata and lineage, build in a pinned
# container, compare (only EARNED exclusions). Rationale: script-notes/android/cash.p.terminal/changelog.md
# Library ws-rb-core (#1023). Fresh Gradle cache per run; build-lock/build-lock.json (#1000) never changes the verdict.
# piratecash's ready-made libraries are listed with sha256, not rebuilt (#1034).
#
# For technical analysis only; no warranty of any kind. Users are responsible for lawful use.
# Exit codes: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 wrong input or no library; 130 stopped.

SCRIPT_VERSION="v0.11.0"

SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_NAME="$(basename -- "$SCRIPT_PATH")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "${SCRIPT_NAME} $SCRIPT_VERSION sha256:${SCRIPT_SHA256}"

# No -e: diff, cmp and grep -c return 1 on legitimate results; failures are handled where they happen.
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
# A1: no host curl, every download runs in a digest-pinned container.
CURL_IMG="docker.io/curlimages/curl@sha256:935d9100e9ba842cdb060de42472c7ca90cfe9a7c96e4dacb55e79e560b3ff40"
ws_dl() {  # ws_dl URL OUT: 0 when downloaded
  local e; local -a c
  for e in podman docker; do
    [[ -z "${WS_ENGINE:-}" || "$WS_ENGINE" == "$e" ]] && command -v "$e" >/dev/null 2>&1 || continue
    c=("$e"); [[ "$e" != podman ]] || c+=(--cgroup-manager=cgroupfs)
    "${c[@]}" run --rm --entrypoint curl "$CURL_IMG" -fsSL --retry 3 --retry-max-time 120 --max-time 600 "$1" < /dev/null > "$2" && return 0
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

APP_ID="cash.p.terminal"
REPO_URL="https://github.com/piratecash/pcash-wallet"
GPG_FPR="8A47C2ABED2839E671B50620A6F0CB1BB25FFE99"
BUILDLOCK_REV="7bbfddeced309af0ceef550c7b7254df2ad19bec"   # ws-buildlock 0.5.3
BUILDLOCK_SHA256="8e5e50a4aea6d1b2db3399528151b92cb5573c9abdbe41fcd079dfb9759cedfd"

banner() { printf '\n== %s ==\n  %s\n' "$*" "$(date)"; }
section() { printf -- '\n-- %s --\n' "$*"; }
abort() { ws_no_verdict "$1"; }      # says nothing about the source: exit 1, no YAML

ws_refuse_root
trap ws_on_exit EXIT
trap 'exit 130' INT TERM

version_arg=""; binary_arg=""; arch_arg=""; type_arg=""; rev_arg="${WS_GIT_REVISION:-}"

require_arg() { ws_require_value "$1" "${2:-}"; }

usage() {
  cat <<USAGE
Usage: ${SCRIPT_NAME} [--binary <path>] [--version <v>] [--type google|fdroid] [--arch <a>] [--git-revision <sha>]
 --binary        Play split directory, or one p.cash.apk; kind read from contents. Omitted:
                 download + GPG-verify p.cash.apk of release v<version>-<type> (Play: supply it).
 --version/--type  Without --binary: release (default latest) and google|fdroid (default fdroid).
 --git-revision  Commit to build. Default: the APK's version-control-info.textproto, then the
                 release tag, then (Play) the oldest master commit with its versionName+versionCode.
 --arch          Checked against the artifact's ABIs; mismatch exits 2.
 WS_DEVICE_SDK env: Play device API level (36). GITHUB_TOKEN env: optional.

Exit codes: 0 reproducible, 1 not reproducible/ftbfs/no verdict (no YAML), 2 wrong input (no YAML).
USAGE
}

while [[ $# -gt 0 ]]; do
  case $1 in
    --version)      require_arg --version "${2:-}"; version_arg="$2"; shift 2 ;;
    --binary|--apk) require_arg "$1"      "${2:-}"; binary_arg="$2";  shift 2 ;;
    --arch)         require_arg --arch    "${2:-}"; arch_arg="$2";    shift 2 ;;
    --type)         require_arg --type    "${2:-}"; type_arg="$2";    shift 2 ;;
    --git-revision) require_arg --git-revision "${2:-}"; rev_arg="$2"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

NEED_DOWNLOAD=0; DL_CHANNEL=""
if [[ -z "$binary_arg" ]]; then
  NEED_DOWNLOAD=1
  case "$type_arg" in
    ""|fdroid) DL_CHANNEL=fdroid ;;
    google)    DL_CHANNEL=google ;;
    *) ws_invalid "--type '${type_arg}' without --binary: use google or fdroid. Play splits cannot be downloaded." ;;
  esac
  [[ -z "$version_arg" || "$version_arg" =~ ^[0-9][0-9A-Za-z.]*$ ]] || ws_invalid "--version '${version_arg}' is not a version number"
else
  [[ -e "$binary_arg" ]] || ws_invalid "--binary path does not exist: ${binary_arg}"
  [[ -f "$binary_arg" || -d "$binary_arg" ]] || ws_invalid "--binary is neither a file nor a directory: ${binary_arg}"
  binary_arg="$(realpath "$binary_arg")"
  [[ -n "$type_arg$version_arg" ]] && ws_info "--type/--version logged only; the artifact decides"
fi
[[ -z "$rev_arg" || "$rev_arg" =~ ^[0-9a-fA-F]{7,40}$ ]] || \
  ws_invalid "--git-revision must be 7-40 hex characters (got: '${rev_arg}')"
want_abi=""
case "$arch_arg" in
  "") ;;
  arm64-v8a|arm64_v8a|arm64|aarch64) want_abi=arm64-v8a ;;
  armeabi-v7a|armeabi_v7a|armv7|arm) want_abi=armeabi-v7a ;;
  x86_64|x86-64|amd64) want_abi=x86_64 ;;
  x86|i686) want_abi=x86 ;;
  *) ws_invalid "--arch '${arch_arg}' is not an Android ABI" ;;
esac

ws_results_init
ws_engine
MEM_LIMIT="${MEM_LIMIT:-24g}"
MEM_ARGS=()
[[ -n "$MEM_LIMIT" ]] && MEM_ARGS=(--memory="$MEM_LIMIT")
# shellcheck disable=SC2046
crun() { ws_ctr run --rm $(ws_user_flags) -e HOME=/tmp "${MEM_ARGS[@]}" "$@"; }

IMG="localhost/ws-pcash:${WS_RUN_ID}"
ws_workspace pcash "${version_arg:-provided}"
workspace="$WS_WORKDIR"
META_DIR="${workspace}/metadata"
BUILD_DIR="${workspace}/source-build"
CMP_DIR="${workspace}/comparison"
OFFICIAL_DIR="${workspace}/official"
DL_DIR="${workspace}/download"
GRADLE_DIR="${workspace}/gradle-home"   # fresh, empty Gradle cache for this run only (#1000)
LOCK_DIR="${workspace}/build-lock"
img_ctx=""
mkdir -p "$META_DIR" "$BUILD_DIR" "$CMP_DIR" "$OFFICIAL_DIR" "$DL_DIR" "$GRADLE_DIR" "$LOCK_DIR" || abort "Could not create workspace folders"
ws_cleanup_hook() { [[ -z "$img_ctx" ]] || rm -rf "$img_ctx"; }

banner "P.CASH TERMINAL WALLET - REPRODUCIBLE BUILD VERIFICATION"
cat <<EOF
 App ID:    ${APP_ID}
 Repo:      ${REPO_URL}
 Binary:    ${binary_arg:-<download v${version_arg:-latest}-${DL_CHANNEL} from GitHub Releases>}
 Runtime:   ${WS_ENGINE} ($(ws_ctr --version 2>&1 | head -1))
 Workspace: ${workspace}
EOF

banner "SETUP: BUILD CONTAINER IMAGE"
img_ctx="$(mktemp -d -p "$workspace")"

cat > "${img_ctx}/Dockerfile" <<'DOCKERFILE_END'
FROM docker.io/library/ubuntu:24.04@sha256:a08e551cb33850e4740772b38217fc1796a66da2506d312abe51acda354ff061
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    openjdk-21-jdk-headless git unzip zip curl ca-certificates binutils python3 gnupg && \
  rm -rf /var/lib/apt/lists/*
ENV JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
ENV ANDROID_HOME=/opt/android-sdk
ENV ANDROID_SDK_ROOT=/opt/android-sdk
ENV PATH="${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools:${JAVA_HOME}/bin:${PATH}"
RUN mkdir -p ${ANDROID_HOME}/cmdline-tools && cd ${ANDROID_HOME}/cmdline-tools && \
  curl -fsSL --retry 3 -o c.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip && \
  echo "2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258  c.zip" | sha256sum -c - && \
  unzip -q c.zip && rm c.zip && mv cmdline-tools latest
RUN yes | sdkmanager --licenses >/dev/null && \
  sdkmanager "platforms;android-36" "platforms;android-37.0" "platforms;android-37.1" "build-tools;36.0.0" "platform-tools" >/dev/null
RUN cd /opt && curl -fsSL --retry 3 -o bundletool.jar https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar && \
  echo "a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29  bundletool.jar" | sha256sum -c - && \
  curl -fsSL --retry 3 -o apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar && \
  echo "dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423  apktool.jar" | sha256sum -c - && \
  chmod 0644 bundletool.jar apktool.jar
RUN mkdir -p /tmp/afw /build && chmod 0777 /tmp /tmp/afw /build
WORKDIR /build
DOCKERFILE_END

section "Building image ${IMG}"
ws_track_image "$IMG"
ws_ctr build -t "$IMG" -f "${img_ctx}/Dockerfile" "$img_ctx" || \
  abort "Container image build failed (see above; mirror or network)."
ws_ok "Image built: ${IMG}"

if [[ "$NEED_DOWNLOAD" -eq 1 ]]; then
  banner "PHASE A: DOWNLOAD AND AUTHENTICATE p.cash.apk"
  cat > "${img_ctx}/fetch.sh" <<'FETCH_END'
#!/bin/bash
set -uo pipefail
cd /output || exit 1
get() { curl -fsSL --retry 3 --retry-all-errors --connect-timeout 30 "$@"; }
H=(); [[ -n "${GITHUB_TOKEN:-}" ]] && H=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
if [[ -z "$VER" ]]; then
  VER="$(get "${H[@]}" https://api.github.com/repos/piratecash/pcash-wallet/releases/latest \
    | sed -n 's/.*"tag_name": *"v\([^"-]*\)-[a-z]*".*/\1/p' | head -1)"
fi
[[ -n "$VER" ]] || { echo "FATAL: could not resolve the latest release"; exit 1; }
tag="v${VER}-${CH}"; echo "Release tag: ${tag}"
for f in p.cash.apk p.cash.apk.asc p.cash.apk.sha256 p.cash.apk.sha256.asc; do
  echo "  fetching ${f}"
  get -o "$f" "${REPO}/releases/download/${tag}/${f}" \
    || { echo "FATAL: cannot download ${f} of ${tag}"; exit 1; }
done
get -o pubkey.asc "https://raw.githubusercontent.com/piratecash/pcash-wallet/${tag}/security/piratecash-release-public-key.asc" \
  || { echo "FATAL: cannot fetch the release public key"; exit 1; }
export GNUPGHOME=/tmp/gnupg; mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
gpg --batch --import pubkey.asc 2>&1 | sed 's/^/  /'
ok=0
for s in p.cash.apk p.cash.apk.sha256; do
  echo "=== gpg --verify ${s}.asc (want VALIDSIG by ${FPR}) ==="
  st="$(gpg --batch --status-fd 1 --verify "${s}.asc" "$s" 2>&1)"; printf '%s\n' "$st" | grep -v '^\[GNUPG'
  grep -qE "^\[GNUPG:\] VALIDSIG .*${FPR}" <<<"$st" && echo "  OK: valid signature by ${FPR}" || { echo "  BAD: ${s}"; ok=1; }
done
sha256sum -c p.cash.apk.sha256 || ok=1
[[ $ok -eq 0 ]] || { echo "FATAL: p.cash.apk of ${tag} failed authentication"; exit 1; }
echo "Authenticated: ${tag} p.cash.apk, key ${FPR}"
FETCH_END
  crun -e "REPO=${REPO_URL}" -e "VER=${version_arg}" -e "CH=${DL_CHANNEL}" -e "FPR=${GPG_FPR}" -e GITHUB_TOKEN \
    --volume "${DL_DIR}:/output" --volume "${img_ctx}/fetch.sh:/fetch.sh:ro" "$IMG" bash /fetch.sh || \
    abort "Could not download or authenticate the official p.cash.apk (key ${GPG_FPR})."
  binary_arg="${DL_DIR}/p.cash.apk"
  ws_ok "Official p.cash.apk downloaded and GPG-verified"
fi

banner "PHASE 0: CLASSIFY INPUT, OFFICIAL METADATA"

cat > "${img_ctx}/meta.sh" <<'META_END'
#!/bin/bash
set -uo pipefail
BT="${ANDROID_HOME}/build-tools/36.0.0"; AAPT2="$BT/aapt2"; APKSIGNER="$BT/apksigner"
out() { printf '%s\n' "$2" > "/output/$1.txt"; }
if [[ -d /in ]]; then F=(); for f in /in/*; do [[ -f "$f" ]] && F+=("$f"); done; else F=(/in); fi
nb=0; ns=0; bad=""; ids=""; base=""
for f in "${F[@]}"; do
  i="$("$AAPT2" dump badging "$f" 2>/dev/null)"
  p="$(grep '^package:' <<<"$i")" || { bad="${bad} $(basename "$f")"; continue; }
  ids="${ids}$(sed "s/^package: name='\([^']*\)' versionCode='\([^']*\)'.*/\1 \2/" <<<"$p")"$'\n'
  s="$(sed -n "s/.*split='\([^']*\)'.*/\1/p" <<<"$p" | head -1)"
  if [[ -z "$s" ]]; then nb=$((nb + 1)); base="$f"; else ns=$((ns + 1)); cp "$f" "/stage/split_${s}.apk"; fi
done
nid="$(sort -u <<<"$ids" | grep -c .)"
req=0; x=""
[[ -n "$base" ]] && x="$("$AAPT2" dump xmltree --file AndroidManifest.xml "$base" 2>/dev/null)"
grep -qE 'vending\.splits\.required|isSplitRequired|requiredSplitTypes' <<<"$x" && req=1
if [[ -n "$bad" ]]; then k="notapk:${bad}"
elif [[ "${#F[@]}" -eq 0 ]]; then k="empty"
elif [[ "$nid" -ne 1 ]]; then k="mixed"
elif [[ "$nb" -gt 1 ]]; then k="multibase"
elif [[ "$nb" -eq 0 ]]; then k="lonesplit"
elif [[ "$ns" -gt 0 ]]; then k="play"
elif [[ "$req" -eq 1 ]]; then k="lonebase"
else k="apk"; fi
echo "[META] input: ${#F[@]} file(s), ${nb} base, ${ns} split(s), requires splits: ${req} -> ${k}"
out kind "$k"
[[ "$k" == play || "$k" == apk ]] || { rm -f /stage/*; exit 0; }
if [[ "$k" == play ]]; then A=/stage/base.apk; else A=/stage/p.cash.apk; fi
cp "$base" "$A"

info="$("$AAPT2" dump badging $A 2>/dev/null)"
pkg="$(grep '^package:' <<<"$info" | sed "s/^package: name='\([^']*\)'.*/\1/")"
vname="$(grep '^package:' <<<"$info" | sed "s/.*versionName='\([^']*\)'.*/\1/")"
vcode="$(grep '^package:' <<<"$info" | sed "s/.*versionCode='\([^']*\)'.*/\1/")"
signer="$("$APKSIGNER" verify --print-certs $A 2>/dev/null | awk '/Signer #1 certificate SHA-256/ {print $NF; exit}')"
rev="$(unzip -p $A META-INF/version-control-info.textproto 2>/dev/null \
  | sed -n 's/.*revision: *"\([0-9a-f]\{40\}\)".*/\1/p' | head -1)"
agp="$(unzip -p $A META-INF/com/android/build/gradle/app-metadata.properties 2>/dev/null \
  | sed -n 's/^androidGradlePluginVersion=//p' | head -1)"

rm -rf /tmp/dex && mkdir -p /tmp/dex
unzip -q -o $A 'classes*.dex' -d /tmp/dex 2>/dev/null
: > /tmp/ds.txt
compgen -G "/tmp/dex/classes*.dex" > /dev/null && strings -a /tmp/dex/classes*.dex > /tmp/ds.txt 2>/dev/null
gh=""; [[ -n "$rev" ]] && gh="$(grep -m1 -xE "${rev:0:10}(-dirty)?(-fdroid)?" /tmp/ds.txt)"
gitbr="$(grep -xE 'f-droid|master' /tmp/ds.txt | sort -u | paste -sd, -)"

GPAT='firebase|crashlytics|com/google/android/gms'
fb=0; bp=0; sigs=""; abis=""
for f in /stage/*.apk; do
  L="$(unzip -l "$f" 2>/dev/null)"; n="$(basename "$f")"
  grep -qiE "$GPAT" <<<"$L" && { fb=1; sigs="${sigs}zipnames:${n} "; }
  grep -qiE 'lib/[^/]+/lib(crashlytics|gms|google)' <<<"$L" && { fb=1; sigs="${sigs}nativelib:${n} "; }
  grep -q 'assets/dexopt/baseline.prof' <<<"$L" && bp=1
  abis="${abis}$(sed -n 's|.* lib/\([^/]*\)/.*|\1|p' <<<"$L")"$'\n'
done
abis="$(grep . <<<"$abis" | sort -u | paste -sd, -)"
grep -qE 'com\.google\.firebase' /tmp/ds.txt && { fb=1; sigs="${sigs}dexstrings:$(basename $A) "; }
rm -rf /tmp/dres
if java -jar /opt/apktool.jar d -f --no-src --no-debug-info --frame-path /tmp/afw -o /tmp/dres $A >/dev/null 2>&1; then
  grep -rqiE 'common_google_signin|com\.google\.android\.gms' /tmp/dres/res 2>/dev/null && { fb=1; sigs="${sigs}resources.arsc:$(basename $A) "; }
else
  sigs="${sigs}resources.arsc:DECODE-FAILED "
fi

for kv in "pkg_name:${pkg:-unknown}" "version_name:${vname:-unknown}" "version_code:${vcode:-unknown}" \
  "signer:${signer:-unknown}" "vcs_revision:${rev}" "agp:${agp}" "gh:${gh}" "git_branch:${gitbr}" \
  "has_firebase:${fb}" "has_baseline_profile:${bp}" "google_signals:${sigs:-none}" "abis:${abis}"; do
  out "${kv%%:*}" "${kv#*:}"
done
echo "[META] ${pkg} ${vname}/${vcode}, vcs revision ${rev:-<none>}, AGP ${agp:-?}"
META_END

crun --volume "${binary_arg}:/in:ro" --volume "${OFFICIAL_DIR}:/stage" --volume "${META_DIR}:/output" \
  --volume "${img_ctx}/meta.sh:/meta.sh:ro" "$IMG" bash /meta.sh || \
  abort "Input classification / metadata extraction failed (aapt2/apksigner)."

meta() { cat "${META_DIR}/$1.txt" 2>/dev/null || echo "${2:-}"; }
KIND="$(meta kind unknown)"
case "$KIND" in
  play|apk) ;;
  lonebase)  ws_invalid "--binary is a Play base.apk without the config splits its manifest requires. Pass the whole split set as one directory." ;;
  lonesplit) ws_invalid "--binary holds config split(s) without their base APK. Pass the whole split set as one directory." ;;
  multibase) ws_invalid "--binary holds more than one base APK." ;;
  mixed)     ws_invalid "--binary holds APKs of different packages or versionCodes." ;;
  empty)     ws_invalid "--binary directory is empty." ;;
  notapk:*)  ws_invalid "--binary holds non-APK file(s):${KIND#notapk:}" ;;
  *)         abort "Input classification gave no result." ;;
esac
pkg_id="$(meta pkg_name unknown)"
wallet_version="$(meta version_name unknown)"
version_code="$(meta version_code unknown)"
signer="$(meta signer unknown)"
vcs_revision="$(meta vcs_revision)"
official_agp="$(meta agp)"
git_hash="$(meta gh)"
git_branch="$(meta git_branch)"
has_firebase="$(meta has_firebase 0)"
has_baseline="$(meta has_baseline_profile 0)"
google_signals="$(meta google_signals none)"
declare -a OFFICIAL_APKS=()
while IFS= read -r f; do OFFICIAL_APKS+=("$f"); done < <(find "$OFFICIAL_DIR" -maxdepth 1 -name '*.apk' | sort)
if [[ "$KIND" == play ]]; then apk_file="${OFFICIAL_DIR}/base.apk"; else apk_file="${OFFICIAL_DIR}/p.cash.apk"; fi
app_hash="$(ws_sha256 "$apk_file")"
HASHES=(); [[ "$NEED_DOWNLOAD" -eq 0 ]] || HASHES=("$app_hash")   # YAML hashes: --version runs only

[[ "$pkg_id" == "$APP_ID" ]] || ws_invalid "APK package name mismatch: expected ${APP_ID}, got ${pkg_id}"
ws_ok "Package name verified: ${pkg_id}"
if [[ -n "$want_abi" ]]; then
  [[ ",$(meta abis)," == *",${want_abi},"* ]] || ws_invalid "--arch ${want_abi}: the official artifact carries '$(meta abis)'"
  ws_ok "--arch ${want_abi} is in the official artifact"
fi
[[ -n "$wallet_version" && "$wallet_version" != "unknown" ]] || ws_invalid "Could not read versionName from the APK"
ws_ok "Version: $wallet_version (versionCode $version_code)"
[[ -n "$version_arg" && "$version_arg" != "$wallet_version" ]] && \
  ws_warn "--version was '${version_arg}' but the APK reports '$wallet_version'; using the binary's value"

section "Input kind and lineage"
GRADLE_FLAGS=""; FLAG_WHY=""
if [[ "$KIND" == play ]]; then
  [[ "$has_firebase" == "1" ]] || ws_invalid "Play split set without any Google/Firebase signal: not the master build Play ships. Check provenance."
  LINEAGE="master"; CHANNEL="google-play (split set, ${#OFFICIAL_APKS[@]} APKs)"; TAG="v${wallet_version}-google"
  TASK=":app:bundleRelease"
elif [[ "$has_firebase" == "1" ]]; then
  LINEAGE="master"; CHANNEL="github p.cash.apk (-google)"; TAG="v${wallet_version}-google"
  TASK=":app:assembleRelease"
else
  LINEAGE="f-droid"; CHANNEL="github/f-droid p.cash.apk (-fdroid)"; TAG="v${wallet_version}-fdroid"
  TASK=":app:assembleRelease"; GRADLE_FLAGS="-Pfdroid=true"; FLAG_WHY="F-Droid recipe (gradleProps fdroid=true)"
fi
if [[ "$KIND" == apk && "$LINEAGE" == master && "$has_baseline" == "0" ]]; then
  GRADLE_FLAGS="-Pfdroid=true"; FLAG_WHY="official APK has no assets/dexopt/baseline.prof"
fi
case "$git_hash" in
  *-dirty)  ws_warn "GIT_HASH ends in -dirty: the vendor built from uncommitted changes." ;;
  *-fdroid) [[ "$LINEAGE" == master ]] && ws_warn "GIT_HASH ends in -fdroid (branch f-droid), but Firebase is present." ;;
  ?*)       [[ "$LINEAGE" == f-droid ]] && ws_warn "GIT_HASH lacks -fdroid, but Firebase is absent." ;;
esac
cat <<EOF
 Input:     ${KIND} -> ${CHANNEL}, lineage/branch ${LINEAGE}
 Firebase:  ${has_firebase} (${google_signals})   baseline.prof: ${has_baseline}
 GIT_HASH:  ${git_hash:-<not in dex>} (for the recorded revision)   GIT_BRANCH literals: ${git_branch:-<none>}
 Gradle:    ./gradlew clean ${TASK} ${GRADLE_FLAGS}${FLAG_WHY:+  (${FLAG_WHY})}
EOF

if [[ -n "$rev_arg" ]]; then
  build_rev="$rev_arg"; rev_source="--git-revision"
elif [[ -n "$vcs_revision" ]]; then
  build_rev="$vcs_revision"; rev_source="META-INF/version-control-info.textproto in $(basename "$apk_file")"
elif [[ "$KIND" == apk ]]; then
  build_rev=""; rev_source="release tag ${TAG}"
else
  build_rev=""; rev_source="oldest master commit declaring versionName $wallet_version + versionCode $version_code"
fi
echo "  Revision: ${build_rev:-<resolved in container>}   source: ${rev_source}"
[[ -n "$vcs_revision" && -z "$git_hash" ]] && \
  ws_warn "No GIT_HASH literal for ${vcs_revision:0:10} in the official dex; expect classes.dex to differ by that string."

banner "PHASE 1: BUILD FROM SOURCE"

cat > "${img_ctx}/build.sh" <<'BUILD_END'
#!/bin/bash
set -uo pipefail
unset FIREBASE_DEV_KEYSTORE_PATH FIREBASE_DEV_STORE_PASSWORD FIREBASE_DEV_KEY_ALIAS FIREBASE_DEV_KEY_PASSWORD BUILD_NUMBER
export GRADLE_USER_HOME=/gradle-home
[[ -z "$(ls -A "$GRADLE_USER_HOME")" ]] || { echo "FATAL: the Gradle cache is not empty"; exit 8; }

echo "=== Clone ${REPO_URL} === $(date)"
SRC=/build/pcash-wallet-android
for i in 1 2 3; do rm -rf "$SRC"; git clone "$REPO_URL" "$SRC" && break; sleep $((i * 10)); done
[[ -d "$SRC/.git" ]] || { echo "FATAL: clone failed"; exit 5; }
cd "$SRC"
git config --global --add safe.directory "$SRC"

gradle_ver() { git show "$1:app/build.gradle" 2>/dev/null | grep -m1 "$2" | sed "s/.*$2 *\"\{0,1\}\([^\" ]*\).*/\1/"; }
tag_commit="$(git rev-parse -q --verify "refs/tags/${TAG}^{commit}")"

GIT_REF="${WS_GIT_REVISION:-}"; n=1
if [[ -z "$GIT_REF" && "$MODE" == apk ]]; then
  GIT_REF="$tag_commit"
  [[ -n "$GIT_REF" ]] || { echo "FATAL: release tag ${TAG} does not exist in ${REPO_URL}."; exit 4; }
fi
if [[ -n "$GIT_REF" ]]; then
  git rev-parse -q --verify "${GIT_REF}^{commit}" >/dev/null || git fetch -q origin "$GIT_REF" 2>/dev/null
  if ! GIT_REF="$(git rev-parse -q --verify "${GIT_REF}^{commit}")"; then
    echo "FATAL: revision ${WS_GIT_REVISION} is not in the public repository ${REPO_URL}."
    exit 4
  fi
  echo "=== Pinned revision ${GIT_REF} ==="
  git merge-base --is-ancestor "$GIT_REF" "origin/${BRANCH}" && echo "  reachable from origin/${BRANCH}" \
    || echo "  note: not reachable from origin/${BRANCH} (f-droid is force-rebased; tags are the stable refs)"
  vn="$(gradle_ver "$GIT_REF" versionName)"; vc="$(gradle_ver "$GIT_REF" versionCode)"
  [[ "$vn" == "$WANT_VNAME" && "$vc" == "$WANT_VCODE" ]] \
    || echo "  WARNING: it declares versionName ${vn:-?} / versionCode ${vc:-?}, the artifact is ${WANT_VNAME}/${WANT_VCODE}"
else
  echo "=== Pinning master revision for ${WANT_VNAME} / versionCode ${WANT_VCODE} ==="
  : > /output/mc.txt
  for c in $(git rev-list --first-parent origin/master); do
    if [[ "$(gradle_ver "$c" versionName)" == "$WANT_VNAME" && "$(gradle_ver "$c" versionCode)" == "$WANT_VCODE" ]]; then
      echo "$c" >> /output/mc.txt
    elif [[ -s /output/mc.txt ]]; then
      break
    fi
  done
  n=$(wc -l < /output/mc.txt)
  echo "Candidate commits: ${n}"
  while read -r c; do echo "  ${c:0:10}  $(git log -1 --format=%s "$c" | cut -c1-60)"; done < /output/mc.txt
  [[ "$n" -eq 0 ]] && { echo "FATAL: no master commit declares versionName ${WANT_VNAME} with versionCode ${WANT_VCODE}."; exit 4; }
  GIT_REF="$(tail -1 /output/mc.txt)"
fi
printf '%s\n' "$n" > /output/candidate-count.txt

git checkout -B "$BRANCH" "$GIT_REF" || { echo "FATAL: could not check out ${GIT_REF}"; exit 2; }
echo "=== Revision under build ==="
git log -1 --pretty=format:'%H %ci %s' ; echo
git rev-parse HEAD > /output/commit.txt
git rev-parse --short=10 HEAD > /output/expected_git_hash.txt
agp="$(sed -n 's/^\(gradle\|androidGradlePlugin\) = "\([^"]*\)".*/\2/p' gradle/libs.versions.toml 2>/dev/null | head -1)"
printf '%s\n' "$agp" > /output/agp.txt
echo "AGP at this revision: ${agp:-?}"

t="${TAG}: absent"
if [[ -n "$tag_commit" ]]; then
  ty="$(git cat-file -t "refs/tags/${TAG}")"
  t="${TAG}: $([[ $ty == tag ]] && echo annotated || echo lightweight) -> ${tag_commit:0:10} ($([[ $tag_commit == $(git rev-parse HEAD) ]] && echo = || echo NOT) built commit)"
  [[ "$ty" == tag ]] && { git tag -v "$TAG" >/output/tag-verify.txt 2>&1 && t="$t, signature verified" || t="$t, signature unverified (no key)"; }
fi
echo "$t" > /output/tag.txt; echo "Tag: $t"

if ! git diff-index --quiet HEAD --; then
  echo "FATAL: working tree is dirty immediately after checkout; refusing to build"
  git status --porcelain | head -20
  exit 2
fi

# The committed wrapper jar against Gradle's published checksum (C11): this script's pin, else Gradle's site.
WJ="$(sha256sum gradle/wrapper/gradle-wrapper.jar | cut -d' ' -f1)"
WV="$(sed -n 's/^distributionUrl=.*gradle-\([0-9][0-9.]*\)-.*/\1/p' gradle/wrapper/gradle-wrapper.properties)"
WP=b3a875ddc1f044746e1b1a55f645584505f4a10438c1afea9f15e92a7c42ec13   # Gradle 9.3.1
[[ "$WJ" == "$WP" ]] || WP="$(curl -fsSL --retry 3 "https://services.gradle.org/distributions/gradle-${WV}-wrapper.jar.sha256")"
[[ -n "$WJ" && "$WJ" == "$WP" ]] || { echo "FATAL: gradle-wrapper.jar ${WJ:-missing} is not the one Gradle published for ${WV:-?} (${WP:-no answer})"; exit 9; }
echo "gradle-wrapper.jar ${WJ}: as published by Gradle"
git ls-files | grep -E '\.(aar|jar|so|a|dll|dylib|klib)$' | grep -vx gradle/wrapper/gradle-wrapper.jar | xargs -rd '\n' sha256sum > /output/committed-binaries.txt

echo "=== Toolchain ==="; java -version 2>&1; ./gradlew --version 2>&1 | sed -n '1,12p'
echo "=== Gradle: ./gradlew clean ${TASK} ${GFLAGS} === $(date)"
./gradlew --no-daemon --max-workers=2 clean "$TASK" $GFLAGS > /output/gradle-build.log 2>&1
rc=$?
tail -60 /output/gradle-build.log
if [[ $rc -ne 0 ]]; then
  (( rc >= 128 )) && { echo "FATAL: gradle killed by signal $((rc - 128))"; exit 6; }
  echo "FATAL: gradle build failed (exit ${rc})"; exit 3
fi
mkdir -p /output/built

if [[ "$MODE" == apk ]]; then
  out="app/build/outputs/apk/release/p.cash.apk"
  [[ -f "$out" ]] || { echo "FATAL: ${out} not found"; find app/build/outputs -name '*.apk' | head; exit 3; }
  cp "$out" /output/built/p.cash.apk
else
  echo "=== Split the AAB with bundletool === $(date)"
  aab="$(find app/build/outputs/bundle -name '*.aab' | head -1)"
  [[ -n "$aab" ]] || { echo "FATAL: no .aab produced under app/build/outputs/bundle"; exit 3; }
  AAPT2="$(find "$ANDROID_HOME/build-tools" -name aapt2 | sort | tail -1)"
  ABIS=(); DEN=""
  for f in /official/*.apk; do
    c="$(basename "$f")"; c="${c#*config.}"; c="${c%.apk}"
    case "$c" in
      arm64_v8a|armeabi_v7a|x86_64|x86) ABIS+=("${c//_/-}") ;;
      ldpi) DEN=120 ;; mdpi) DEN=160 ;; tvdpi) DEN=213 ;; hdpi) DEN=240 ;;
      xhdpi) DEN=320 ;; xxhdpi) DEN=480 ;; xxxhdpi) DEN=640 ;;
    esac
  done
  [[ ${#ABIS[@]} -eq 0 ]] && ABIS=("arm64-v8a")
  [[ -z "$DEN" ]] && DEN=480
  if [[ -n "${WS_DEVICE_SDK:-}" ]]; then SDK="$WS_DEVICE_SDK"; SDK_SRC="supplied via WS_DEVICE_SDK"
  else SDK=36; SDK_SRC="DEFAULT GUESS -- pass WS_DEVICE_SDK=\$(adb shell getprop ro.build.version.sdk)"; fi
  echo "=== device sdkVersion: ${SDK} (${SDK_SRC}) ==="
  ABIJSON="$(printf '"%s",' "${ABIS[@]}")"; ABIJSON="[${ABIJSON%,}]"
  printf '{"supportedAbis":%s,"supportedLocales":["en"],"screenDensity":%s,"sdkVersion":%s}\n' \
    "$ABIJSON" "$DEN" "$SDK" > /output/device-spec.json
  cat /output/device-spec.json
  java -jar /opt/bundletool.jar build-apks --bundle="$aab" --output=/output/built.apks \
    --device-spec=/output/device-spec.json --aapt2="$AAPT2" --overwrite || { echo "FATAL: bundletool build-apks failed"; exit 7; }
  mkdir -p /output/bt
  unzip -q -o /output/built.apks 'splits/*.apk' -d /output/bt && cp /output/bt/splits/*.apk /output/built/ \
    || { echo "FATAL: could not extract bundletool's splits"; exit 7; }
fi
echo "=== built APKs ==="; sha256sum /output/built/*.apk

# C11: every ready-made piratecash library Gradle downloaded: name, version, file, sha256.
find "$GRADLE_USER_HOME/caches/modules-2/files-2.1" -path '*/com.github.piratecash*' \( -name '*.aar' -o -name '*.jar' \) ! -name '*-sources.jar' \
  | sort | while IFS= read -r f; do IFS=/ read -r g a v _ n <<<"${f#*/files-2.1/}"
    printf '%s\t%s\t%s\t%s\n' "$g:$a" "$v" "$n" "$(sha256sum "$f" | cut -d' ' -f1)"; done > /output/developer-libraries.tsv
echo "piratecash libraries: $(wc -l < /output/developer-libraries.tsv), committed binaries besides the wrapper: $(wc -l < /output/committed-binaries.txt)"
if [[ -f /bl/ws-buildlock.sh ]]; then
  echo "=== Build record: ws-buildlock (verdict unaffected) ==="
  if echo "${BL_SHA}  /bl/ws-buildlock.sh" | sha256sum -c --quiet -; then
    bash /bl/ws-buildlock.sh --out /lock --gradle-home "$GRADLE_USER_HOME" --src "$SRC" --app-id "$APP_ID" \
      --version "$WANT_VNAME" --platform android --commit "$(git rev-parse HEAD)" > /output/build-lock.log 2>&1
    echo "ws-buildlock exit $?"; grep -F '[WARN]' /output/build-lock.log
  else echo "ws-buildlock.sh altered after its check: skipped"; fi
fi
echo "=== Build complete $(date) ==="
BUILD_END

MODE=play; [[ "$KIND" == apk ]] && MODE=apk
BL_ARGS=()
if ws_dl "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" "${img_ctx}/ws-buildlock.sh" \
   && [[ "$(ws_sha256 "${img_ctx}/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then
  BL_ARGS=(--volume "${img_ctx}/ws-buildlock.sh:/bl/ws-buildlock.sh:ro")
else ws_warn "build-lock skipped: no ws-buildlock.sh with sha256 ${BUILDLOCK_SHA256}."; fi
section "Source build (30-90 min cold) - $(date)"
crun -e "WS_DEVICE_SDK=${WS_DEVICE_SDK:-}" -e "WS_GIT_REVISION=${build_rev}" -e "REPO_URL=${REPO_URL}" \
  -e "MODE=${MODE}" -e "BRANCH=${LINEAGE}" -e "TAG=${TAG}" -e "TASK=${TASK}" -e "GFLAGS=${GRADLE_FLAGS}" \
  -e "WANT_VNAME=${wallet_version}" -e "WANT_VCODE=${version_code}" -e "APP_ID=${APP_ID}" -e "BL_SHA=${BUILDLOCK_SHA256}" \
  --volume "$OFFICIAL_DIR:/official:ro" --volume "${BUILD_DIR}:/output" "${BL_ARGS[@]}" \
  --volume "${GRADLE_DIR}:/gradle-home" --volume "${LOCK_DIR}:/lock" \
  --volume "${img_ctx}/build.sh:/build/build.sh:ro" \
  "$IMG" bash /build/build.sh 2>&1 | tee "${BUILD_DIR}/container-build.log"
BUILD_RC=${PIPESTATUS[0]}

if [[ $BUILD_RC -ne 0 ]]; then
  # 3 = gradle failed: ftbfs only on a compiler or resource diagnostic (#1036), else no verdict.
  OFF="Official $(basename "$apk_file") SHA-256: ${app_hash}."
  case $BUILD_RC in
    3) kind="$(ws_gradle_failure_kind "${BUILD_DIR}/gradle-build.log")"
       [[ "$kind" == source ]] || abort "Gradle failed (${kind}), not on a source diagnostic. Log: ${BUILD_DIR}/gradle-build.log."
       ws_error "Source build failed. Log: ${BUILD_DIR}/gradle-build.log"
       ws_write_yaml ftbfs "Source build failed for ${APP_ID} $wallet_version, ${CHANNEL}: $(grep -m1 -E '^e: |error:|AAPT: error' "${BUILD_DIR}/gradle-build.log" | cut -c1-200). $OFF" "${HASHES[@]}"
       exit 1 ;;
    4) abort "No published source revision found (${rev_source}${build_rev:+: $build_rev}); nothing built. A finding, not a build result $OFF" ;;
    5) abort "Clone or a download failed on the network." ;;
    6) abort "Build killed or out of memory/disk (raise MEM_LIMIT or free space)." ;;
    9) abort "The committed gradle-wrapper.jar could not be confirmed against Gradle's published checksum." ;;
    *) abort "Build container failed outside the build (exit ${BUILD_RC}: checkout, tooling, runtime or stop)." ;;
  esac
fi
ws_ok "Source build finished"
BUILD_LOCK_FILE=""; BL="${LOCK_DIR}/build-lock.json"
bl_n="$(grep -c '"ecosystem": *"gradle"' "$BL" 2>/dev/null)"
if [[ "${bl_n:-0}" -gt 0 ]]; then BUILD_LOCK_FILE="$BL"
  ws_ok "build-lock.json: ${BL} (${bl_n} Gradle artifacts, sha256 $(ws_sha256 "$BL"))"
else ws_warn "No usable build-lock.json (see ${BUILD_DIR}/build-lock.log)."; fi

candidate_count="$(cat "${BUILD_DIR}/candidate-count.txt" 2>/dev/null || echo 1)"
built_ref="$(cut -c1-10 "${BUILD_DIR}/commit.txt" 2>/dev/null)"
built_agp="$(cat "${BUILD_DIR}/agp.txt" 2>/dev/null)"
tag_info="$(cat "${BUILD_DIR}/tag.txt" 2>/dev/null || echo 'not recorded')"
[[ "${candidate_count:-1}" -gt 1 ]] && \
  ws_warn "AMBIGUOUS: ${candidate_count} commits declare $wallet_version/$version_code; built the oldest (${built_ref})"
if [[ -n "$official_agp" && -n "$built_agp" ]]; then
  [[ "$official_agp" == "$built_agp" ]] && ws_ok "AGP cross-check: both use AGP ${built_agp}" \
    || ws_warn "AGP cross-check MISMATCH: official artifact built with AGP ${official_agp}, revision declares ${built_agp}"
fi
built_hash_expect="$(cat "${BUILD_DIR}/expected_git_hash.txt" 2>/dev/null)"
if [[ -n "$git_hash" && -n "$built_hash_expect" ]]; then
  [[ "${git_hash%%-*}" == "$built_hash_expect" ]] && ws_ok "Revision cross-check: official GIT_HASH matches the built commit (${built_hash_expect})" \
    || ws_warn "Revision cross-check MISMATCH: binary reports '${git_hash}', built commit is '${built_hash_expect}'"
fi

banner "PHASE 2: COMPARISON (per APK / per split)"

cat > "${img_ctx}/compare.sh" <<'CMP_END'
#!/bin/bash
set -uo pipefail
APKTOOL="java -jar /opt/apktool.jar"
BT="${ANDROID_HOME}/build-tools/36.0.0"
AAPT2="$BT/aapt2"
APKSIGNER="$BT/apksigner"

cfg_of() {
  local s
  s="$("$AAPT2" dump badging "$1" 2>/dev/null | sed -n "s/.*split='\([^']*\)'.*/\1/p" | head -1)"
  s="${s#config.}"
  printf '%s' "${s:-base}"
}

# Crashlytics mapping_file_id: a random ID per build since v0.60.1-google (mappingFileUploadEnabled).
# Accepted ONLY as the sole decoded difference (Danny, 2026-10-12): one file, one line, 32 hex each side.
cat > /tmp/mf.py <<'PYEOF'
import sys, os, re, filecmp
K = 'com.google.firebase.crashlytics.mapping_file_id'
R = re.compile(r'\s*<string name="' + re.escape(K) + r'">([0-9a-f]{32})</string>\s*')
def die(m): print("mapping_file_id: REFUSED: " + m); sys.exit(1)
o, b = sys.argv[1], sys.argv[2]
def files(r): return {os.path.relpath(os.path.join(d, f), r) for d, _, fs in os.walk(r) for f in fs}
fo, fb = files(o), files(b)
if fo != fb: die("file sets differ")
dif = [p for p in sorted(fo) if not filecmp.cmp(os.path.join(o, p), os.path.join(b, p), shallow=False)]
if dif != ['values/strings.xml']: die("differing files: %s" % dif[:3])
lo, lb = (open(os.path.join(r, dif[0]), encoding='utf-8').read().split('\n') for r in (o, b))
if len(lo) != len(lb): die("line counts differ")
d = [i for i in range(len(lo)) if lo[i] != lb[i]]
if len(d) != 1: die("%d lines differ" % len(d))
mo, mb = R.fullmatch(lo[d[0]]), R.fullmatch(lb[d[0]])
if not (mo and mb): die("the differing line is not mapping_file_id")
if sum(K in x for x in lo) != 1 or sum(K in x for x in lb) != 1: die("key not unique")
print("sole decoded difference is mapping_file_id %s vs %s" % (mo[1], mb[1]))
PYEOF

# diff -rq reports a one-sided directory as one line; expand it so every file is judged by name.
expand_dirs() { local l r d p; while IFS= read -r l; do
  if [[ "$l" =~ ^Only\ in\ (/tmp/[ob])(/[^:]*)?:\ (.*)$ ]]; then
    r="${BASH_REMATCH[1]}"; d="${BASH_REMATCH[2]#/}"; p="${d:+$d/}${BASH_REMATCH[3]}"
    if [[ -d "$r/$p" ]]; then (cd "$r" && find "$p" -type f | sort | sed "s|^|Only in $r: |")
    else printf 'Only in %s: %s\n' "$r" "$p"; fi
    continue; fi
  printf '%s\n' "$l"; done; }

# SourceStamp: EARNED, never filename-excluded. Play injects it post-build.
stamp_ok() {
  local o="$1" n sz
  n=$(unzip -l "$o" 2>/dev/null | awk '{print $NF}' | grep -cx 'stamp-cert-sha256')
  [[ "$n" -eq 1 ]] || { echo "      stamp: ${n} root entries, expected 1"; return 1; }
  [[ -e /tmp/b/stamp-cert-sha256 ]] && { echo "      stamp: present in BUILT too"; return 1; }
  sz=$(stat -c%s /tmp/o/stamp-cert-sha256 2>/dev/null || echo -1)
  [[ "$sz" -eq 32 ]] || { echo "      stamp: ${sz} bytes, expected 32"; return 1; }
  "$APKSIGNER" verify --verbose --print-certs "$o" > /tmp/sv.txt 2>/dev/null
  grep -q 'Verified for SourceStamp: true' /tmp/sv.txt || { echo "      stamp: apksigner SourceStamp not verified"; return 1; }
  echo "      stamp: 1 root entry, off-only, 32 bytes, apksigner SourceStamp OK"
}

manifest_ok() {
  local o="$1" b="$2" c="$3" d left bad n m
  "$AAPT2" dump xmltree --file AndroidManifest.xml "$o" > /tmp/mo.txt 2>/dev/null || return 1
  "$AAPT2" dump xmltree --file AndroidManifest.xml "$b" > /tmp/mb.txt 2>/dev/null || return 1
  d="$(diff /tmp/mo.txt /tmp/mb.txt)"
  printf '%s\n' "$d" > "/out/diff_manifest_${c}.txt"
  grep -q '^>' <<<"$d" && { echo "      manifest: BUILT-only lines present"; return 1; }
  left="$(grep '^<' <<<"$d" | sed 's/^< *//')"
  bad="$(grep -vE '^E: meta-data|^A: [^ ]*android:name\(0x[0-9a-f]+\)="com\.android\.(stamp\.source|stamp\.type|vending\.derived\.apk\.id)"|^A: [^ ]*android:value\(0x[0-9a-f]+\)="(https://play\.google\.com/store|STAMP_TYPE_DISTRIBUTION_APK)"|^A: [^ ]*android:value\(0x[0-9a-f]+\)=[0-9]+$' <<<"$left")"
  if [[ -n "$(tr -d '[:space:]' <<<"$bad")" ]]; then
    echo "      manifest: unexpected off-only line(s), see diff_manifest_${c}.txt"
    return 1
  fi
  n=$(grep -c '^E: meta-data' <<<"$left")
  m=$(grep -c 'android:name(0x[0-9a-f]*)="com\.android\.' <<<"$left")
  [[ "$n" -ge 1 && "$n" -eq "$m" ]] || { echo "      manifest: $n block(s) vs $m Play name(s)"; return 1; }
  echo "      manifest: $n off-only Play meta-data, none built-only"
}

ARSC_CLASS=""
arsc_ok() {
  local o="$1" b="$2" c="$3" rd
  rm -rf /tmp/do /tmp/db
  for x in "o $o" "b $b"; do
    $APKTOOL d -f --no-src --no-debug-info --frame-path /tmp/afw -o "/tmp/d${x%% *}" "${x#* }" >/dev/null 2>&1 || { echo "      arsc: DECODE FAILED (${x%% *})"; return 1; }
  done
  [[ -d /tmp/do/res && -d /tmp/db/res ]] || { echo "      arsc: no res/ after decode"; return 1; }
  rd="$(diff -r /tmp/do/res /tmp/db/res 2>/dev/null)"; (( $? < 2 )) || { echo "      arsc: diff failed"; return 1; }
  printf '%s\n' "$rd" > "/out/diff_resources_decoded_${c}.txt"
  if [[ -z "$(tr -d '[:space:]' <<<"$rd")" ]]; then
    ARSC_CLASS="decoded-identical"; echo "      arsc: decoded res/ tree IDENTICAL (binary packing artifact)"
    return 0
  fi
  if python3 /tmp/mf.py /tmp/do/res /tmp/db/res > /tmp/mf.txt 2>&1; then
    sed 's/^/      arsc: /' /tmp/mf.txt
    ARSC_CLASS="mapping-file-id"; echo "$c" >> /out/mapping_id.txt
    return 0
  fi
  sed 's/^/      arsc: /' /tmp/mf.txt
  echo "      arsc: other decoded changes (Crashlytics build_ids order is never accepted), see diff_resources_decoded_${c}.txt"
  return 1
}

declare -A OFF BLT
for f in /official/*.apk; do OFF["$(cfg_of "$f")"]="$f"; done
for f in /built/*.apk;    do BLT["$(cfg_of "$f")"]="$f"; done

RAW=0; SIGN=0; STAMP=0; MANI=0; ARSC=0; UNACC=0; MISSING=0; shown=0
: > /out/summary.txt; : > /out/mapping_id.txt

for cfg in $(printf '%s\n' "${!OFF[@]}" "${!BLT[@]}" | sort -u); do
  printf '\n======== %s ========\n' "$cfg"
  o="${OFF[$cfg]:-}"; b="${BLT[$cfg]:-}"
  if [[ -z "$o" || -z "$b" ]]; then
    echo "  UNMATCHED  official=$([[ -n $o ]] && echo yes || echo NO)  built=$([[ -n $b ]] && echo yes || echo NO)"
    echo "${cfg} UNMATCHED 0 0 0 0 0" >> /out/summary.txt
    MISSING=$((MISSING + 1)); continue
  fi
  echo "  official: $(basename "$o")  sha256 $(sha256sum "$o" | cut -d' ' -f1)"
  echo "  built:    $(basename "$b")  sha256 $(sha256sum "$b" | cut -d' ' -f1)"
  rm -rf /tmp/o /tmp/b; mkdir -p /tmp/o /tmp/b
  # A failed unzip or diff must never read as "no differences" (exit 3 -> no verdict).
  unzip -q -o "$o" -d /tmp/o; r1=$?; unzip -q -o "$b" -d /tmp/b; r2=$?
  (( r1 < 2 && r2 < 2 )) && [[ -n "$(find /tmp/o -type f -print -quit)" && -n "$(find /tmp/b -type f -print -quit)" ]] \
    || { echo "FATAL: unzip failed (${cfg}: ${r1}/${r2})"; exit 3; }
  echo "  entries: $(find /tmp/o -type f | wc -l) official, $(find /tmp/b -type f | wc -l) built"

  while IFS= read -r so; do r="${so#/tmp/o/}"
    if [[ ! -f "/tmp/b/$r" ]]; then st=MISSING-IN-BUILT; elif cmp -s "$so" "/tmp/b/$r"; then st=MATCH; else st=DIFFER; fi
    echo "  native $st $r"
  done < <(find /tmp/o -name '*.so' -type f | sort)

  raw="$(diff -rq /tmp/o /tmp/b)"; rc=$?; (( rc < 2 )) || { echo "FATAL: diff failed (${cfg}: rc ${rc})"; exit 3; }
  raw="$(expand_dirs <<<"$raw")" || { echo "FATAL: expand_dirs failed (${cfg})"; exit 3; }
  printf '%s\n' "$raw" > "/out/diff-unzipped-${cfg}.txt"
  n=$(grep -vc '^$' <<<"$raw")
  echo "  raw diffs: ${n}   (full list: diff-unzipped-${cfg}.txt)"
  if (( n > 0 && shown < 5 )); then head -$((5 - shown)) <<<"$raw" | sed 's/^/    /'; shown=$((shown + n)); fi

  # D5: signature files at META-INF's root, official side only. Others must be these exact root files.
  c_sign=$(grep -cE '^Only in /tmp/o: META-INF/([^/ ]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$' <<<"$raw")
  c_stamp=$(grep -cx 'Only in /tmp/o: stamp-cert-sha256' <<<"$raw")
  c_mani=$(grep -cx 'Files /tmp/o/AndroidManifest\.xml and /tmp/b/AndroidManifest\.xml differ' <<<"$raw")
  c_arsc=$(grep -cx 'Files /tmp/o/resources\.arsc and /tmp/b/resources\.arsc differ' <<<"$raw")
  a_sign=0; a_stamp=0; a_mani=0; a_arsc=0
  [[ "$c_sign" -gt 0 ]] && { a_sign=$c_sign
    echo "      signing: ${c_sign} official-only root META-INF signature file(s)"; }
  if [[ "$c_stamp" -gt 0 ]]; then
    if stamp_ok "$o"; then a_stamp=$c_stamp; else echo "      stamp: NOT EARNED -> material"; fi
  fi
  if [[ "$c_mani" -gt 0 ]]; then
    if manifest_ok "$o" "$b" "$cfg"; then a_mani=$c_mani; else echo "      manifest: NOT EARNED -> material"; fi
  fi
  if [[ "$c_arsc" -gt 0 ]]; then
    ARSC_CLASS=""
    if arsc_ok "$o" "$b" "$cfg"; then a_arsc=$c_arsc; echo "      arsc class: ${ARSC_CLASS}"
    else echo "      arsc: NOT EARNED -> material"; fi
  fi
  grep -q 'baseline\.prof' <<<"$raw" && \
    echo "      baseline.prof: NEVER auto-accepted (FDROID.md: non-deterministic) -> material"

  acc=$((a_sign + a_stamp + a_mani + a_arsc))
  un=$((n - acc))
  echo "  result: raw ${n}, accepted ${acc} (signing ${a_sign}, stamp ${a_stamp}, manifest ${a_mani}, arsc ${a_arsc}), unaccounted ${un}"
  echo "${cfg} ${n} ${a_sign} ${a_stamp} ${a_mani} ${a_arsc} ${un}" >> /out/summary.txt
  RAW=$((RAW + n)); SIGN=$((SIGN + a_sign)); STAMP=$((STAMP + a_stamp))
  MANI=$((MANI + a_mani)); ARSC=$((ARSC + a_arsc)); UNACC=$((UNACC + un))
done

echo "TOTALS ${RAW} ${SIGN} ${STAMP} ${MANI} ${ARSC} ${UNACC} ${MISSING}" >> /out/summary.txt
CMP_END

crun --volume "$OFFICIAL_DIR:/official:ro" --volume "${BUILD_DIR}/built:/built:ro" --volume "${CMP_DIR}:/out" \
  --volume "${img_ctx}/compare.sh:/compare.sh:ro" "$IMG" bash /compare.sh 2>&1 | tee "${CMP_DIR}/comparison.log"
CMP_RC=${PIPESTATUS[0]}

if [[ $CMP_RC -ne 0 ]] || ! grep -q '^TOTALS' "${CMP_DIR}/summary.txt" 2>/dev/null; then
  ws_info "Comparison log: ${CMP_DIR}/comparison.log"
  abort "Comparison stage failed (exit ${CMP_RC}); the build worked, so no ftbfs."
fi

read -r _ raw_total t_sign t_stamp t_mani t_arsc t_unacc t_missing < <(grep '^TOTALS' "${CMP_DIR}/summary.txt")
raw_total="${raw_total:-1}"; t_sign="${t_sign:-0}"; t_stamp="${t_stamp:-0}"
t_mani="${t_mani:-0}"; t_arsc="${t_arsc:-0}"; t_unacc="${t_unacc:-1}"; t_missing="${t_missing:-1}"
t_acc=$((t_sign + t_stamp + t_mani + t_arsc))
t_mfid="$(grep -c . "${CMP_DIR}/mapping_id.txt" 2>/dev/null)"; t_mfid="${t_mfid:-0}"

section "RESULT"
cat <<EOF
 ${#OFFICIAL_APKS[@]} official APK(s): ${raw_total} raw differences, ${t_acc} earned (sign ${t_sign}, stamp ${t_stamp}, manifest ${t_mani}, arsc ${t_arsc}; mapping_file_id on ${t_mfid})
 UNACCOUNTED: ${t_unacc}, unmatched: ${t_missing}   <- the verdict is judged on these alone
 Full diffs: ${CMP_DIR}/   Gradle log: ${BUILD_DIR}/gradle-build.log
 Upstream fidelity: CI, GITHUB_ACTIONS unset; 'SKIP' lines in gradle log: $(grep -c SKIP "${BUILD_DIR}/gradle-build.log" 2>/dev/null)
 Per APK (cfg raw sign stamp manifest arsc unaccounted):
$(sed 's/^/   /' "${CMP_DIR}/summary.txt")
EOF

if [[ "$t_missing" -gt 0 ]]; then
  ws_warn "Verdict: not_reproducible -- ${t_missing} APK(s) present on only one side"
  VERDICT="not_reproducible"; EXIT_CODE=1
elif [[ "$t_unacc" -eq 0 ]]; then
  ws_ok "Verdict: reproducible -- zero unaccounted differences"
  VERDICT="reproducible"; EXIT_CODE=0
else
  ws_warn "Verdict: not_reproducible -- ${t_unacc} unaccounted difference(s)"
  VERDICT="not_reproducible"; EXIT_CODE=1
fi
LIBS="${BUILD_DIR}/developer-libraries.tsv"; n_libs="$(grep -c . "$LIBS" 2>/dev/null)"; n_libs="${n_libs:-0}"
committed="$(paste -sd' ' "${BUILD_DIR}/committed-binaries.txt" 2>/dev/null)"
if [[ "$KIND" == play ]]; then SIGNER_NOTE="Play App Signing's key, not the developer key"
else SIGNER_NOTE="the key that signed this APK"; fi

echo
ws_results_block "$APP_ID" "$signer" "$wallet_version" "$version_code" "$VERDICT" "$app_hash" \
  "$(cat "${BUILD_DIR}/commit.txt" 2>/dev/null || echo unknown)" \
  "${raw_total} raw, ${t_acc} accepted, ${t_unacc} unaccounted, ${t_missing} unmatched
tag:             ${tag_info}"
cat <<EOF

channel:         ${CHANNEL}
lineage:         ${LINEAGE} (signals: $google_signals)
sourceRef:       ${built_ref:-unknown} (branch ${LINEAGE}), from ${rev_source}
candidateCommits: ${candidate_count:-1}
gitHashInBinary: ${git_hash:-none}
agpVersion:      official ${official_agp:-?}, built revision ${built_agp:-?}
gradle:          ${TASK} ${GRADLE_FLAGS}${FLAG_WHY:+ (${FLAG_WHY})}
devLibraries:    ${n_libs} ready-made piratecash files from JitPack, not rebuilt yet: ${LIBS}
committedBins:   gradle-wrapper.jar (as published by Gradle)${committed:+; ${committed}}

 Publish appHash: $(basename "$apk_file") as supplied/downloaded. Built hashes (comparison log)
 are never the official hash. signer is ${SIGNER_NOTE}.
 build-lock.json (attach as output file): ${BUILD_LOCK_FILE:-none}
EOF

ws_write_yaml "${VERDICT}" "${CHANNEL}, ${LINEAGE} lineage detected from contents ($google_signals). Revision ${built_ref:-unknown} from ${rev_source}; tag ${tag_info}. Built ${TASK} ${GRADLE_FLAGS}${FLAG_WHY:+ (${FLAG_WHY})}. ${raw_total} raw difference(s), ${t_acc} earned exclusions: signing ${t_sign}, SourceStamp ${t_stamp}, Play manifest meta-data ${t_mani}, resources.arsc ${t_arsc} (only if decoded res/ is identical or differs only by the random Crashlytics mapping_file_id, Danny 2026-10-12; that ID on ${t_mfid} APK(s)). ${t_unacc} unaccounted, ${t_missing} unmatched. Official $(basename "$apk_file") SHA-256 ${app_hash}. Committed binaries: gradle-wrapper.jar (as published by Gradle)${committed:+; ${committed}}.
Ready-made libraries by piratecash, downloaded from JitPack, not rebuilt yet (${n_libs} files: name, version, sha256). They include the code for seeds, keys and signing, and do not change the verdict:
$(awk -F'\t' '{sub(/^com\.github\.piratecash\.?/, "", $1); sub(/^:/, "", $1); print "- " $1 " " $2 " " $4}' "$LIBS" 2>/dev/null)" "${HASHES[@]}"
exit "${EXIT_CODE}"
