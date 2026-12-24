#!/usr/bin/env bash
# cupcake-v0.1.1_build.sh - Cupcake (Cake Labs) Android reproducible build verification
# Version:          v0.1.1
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-24
# Organization:     WalletScrutiny.com
# App ID:           com.cakewallet.cupcake
# Project:          https://github.com/cake-tech/cupcake
# License: MIT. Changelog: ~/work/ws-notes/script-notes/android/com.cakewallet.cupcake/changelog.md
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit; you are responsible for lawful use.
# Steps: upstream builds the release APKs on a developer's Mac, so this container uses the same folders and
#   the tool versions read from the official 1.2.1 APK: Go 1.26.0, Rust 1.99.1, Flutter 3.41.9, NDK 29
#   (NDK 28.2 for the MWEB and Rive libraries) and JDK 21. In order: image; metadata of the official APK;
#   MWEB libraries from the commit named inside the official libmweb.so; then the v<version> tag: monero_c
#   from source, pub get, ffigen, make prepare_dev, flutter build apk --release --split-per-abi.
#   Only the arm64-v8a split APK is supported. The source is not patched; our APK has upstream's debug key.
#   Every file that differs counts, except official-only signature files. A file whose cause is not known is
#   named as such in the YAML and in the results block. A tool failure gives no verdict (#1036).
#   Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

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

APP_ID="com.cakewallet.cupcake"
REPO_URL="https://github.com/cake-tech/cupcake"
ABI="arm64-v8a"
HOME_IN="/Users/warhit"                             # the developer's folders, as named in the official libraries
SRC_ROOT="${HOME_IN}/Downloads/projects/cup_cake"
KNOWN_VERSION="1.2.1"                               # the tool versions below were read from this release
KNOWN_SHA256="0bc9d89f4a921c7d329cda83c4969b7ef9059f8dc28e6f007c8aeeac9a03b537"
NDK_MAIN="29.0.14206865"; NDK_OLD="28.2.13676358"
APT_SNAPSHOT="20261223T000000Z"                     # snapshot.ubuntu.com: same apt packages on every run
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"   # ws-buildlock 0.5.0
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"

phase()   { printf '\n== %s ==\n  %s\n' "$*" "$(date)"; }
section() { printf -- '\n-- %s --\n' "$*"; }
sha256of() { sha256sum "$1" | awk '{print $1}'; }
nov() { ws_no_verdict "$1"; }   # says nothing about the source: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML
ftbfs() { ws_error "$1"; ws_write_yaml ftbfs "$1"; exit 1; }

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --binary <arm64-v8a apk | dir with it> | --version <version>
 --binary, --apk  The official arm64-v8a split APK from GitHub, or a directory holding only that APK.
 --version        Without --binary: download this version's arm64-v8a APK from GitHub.
                  With --binary: accepted; the version is read from the APK.
 --arch           Only arm64-v8a is supported; anything else exits 2. --type: accepted, not used.
Exit codes: 0 = reproducible, 1 = differences, ftbfs or no verdict, 2 = invalid parameters.
USAGE
}

version_arg=""; binary_arg=""; arch_arg=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)      ws_require_value "$1" "${2:-}"; version_arg="${2#v}"; shift 2 ;;
    --apk|--binary) ws_require_value "$1" "${2:-}"; binary_arg="$2"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; arch_arg="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; ws_info "$1 $2 accepted, not used"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9][0-9A-Za-z._-]*$ ]] || inv "Invalid --version '${version_arg}'"
case "$arch_arg" in
  ""|arm64-v8a|arm64_v8a|arm64|aarch64) ;;
  *) inv "--arch '${arch_arg}': only ${ABI} is supported" ;;
esac
[[ -n "$binary_arg" || -n "$version_arg" ]] || { usage; inv "--binary or --version is required"; }

OFFICIAL=""
if [[ -n "$binary_arg" ]]; then
  [[ -e "$binary_arg" ]] || inv "--binary not found: ${binary_arg}"
  binary_arg="$(readlink -f "$binary_arg")"
  if [[ -d "$binary_arg" ]]; then
    n_apk="$(find "$binary_arg" -maxdepth 1 -type f -name '*.apk' | wc -l)"
    [[ "$n_apk" -eq 1 ]] || inv "--binary directory holds ${n_apk} APKs, expected exactly one (the ${ABI} split)"
    OFFICIAL="$(find "$binary_arg" -maxdepth 1 -type f -name '*.apk')"
  else OFFICIAL="$binary_arg"; fi
fi
is_zip() { [[ "$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')" == 504b0304 ]]; }
[[ -z "$OFFICIAL" ]] || is_zip "$OFFICIAL" || inv "--binary is not an APK (no ZIP header): ${OFFICIAL}"

ws_results_init   # one run per folder; a stale YAML is removed here, after --help
ws_engine
MEM_ARGS=(); [[ -z "${MEM_LIMIT:-}" ]] || MEM_ARGS=(--memory="$MEM_LIMIT")
# Every container is named and tracked, so the exit trap stops it if the run ends early.
CN="cupcake-${WS_RUN_ID}"
for c in meta build lock cmp; do ws_track_container "${CN}-${c}"; done
# shellcheck disable=SC2046
crun() { local n="${CN}-$1"; shift; ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME="${CHOME:-/tmp/h}" "${MEM_ARGS[@]}" "$@"; }
# Long steps run in the background, so a stop ends them at once: bash defers a trap while a foreground
# command runs. bg LOG COMMAND...: output also goes to LOG; returns the command's exit code.
BG=""
bg() { local rc=0 log="$1"; shift
  { "$@" 2>&1 | tee "$log" || exit "${PIPESTATUS[0]}"; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k; for k in $(ps -o pid= --ppid "$1" 2>/dev/null); do kill_tree "$k"; done; kill "$1" 2>/dev/null; return 0; }
ws_cleanup_hook() { [[ -z "$BG" ]] || kill_tree "$BG"; return 0; }

ws_workspace cupcake "${version_arg:-provided}"
WS="$WS_WORKDIR"
IMG="localhost/ws-cupcake:${WS_RUN_ID}"; ws_track_image "$IMG"
CTX="${WS}/ctx"; META="${WS}/metadata"; BLD="${WS}/built"; CMP="${WS}/comparison"
mkdir -p "$CTX" "$META" "$BLD" "$CMP" "${WS}/src" "${WS}/gradle-home" "${WS}/official" || nov "Cannot populate workspace ${WS}."

declare -a YAML_HASHES=()
if [[ -z "$OFFICIAL" ]]; then
  section "Downloading the official APK"
  OFFICIAL="${WS}/official/Cupcake_v${version_arg}-${ABI}.apk"; want=""
  if [[ "$version_arg" == "$KNOWN_VERSION" ]]; then want="$KNOWN_SHA256"; else ws_warn "No known sha256 for ${version_arg}; the download is not checked against one"; fi
  ws_fetch "${REPO_URL}/releases/download/v${version_arg}/Cupcake_v${version_arg}-${ABI}.apk" "$OFFICIAL" "$want"
  is_zip "$OFFICIAL" || nov "The downloaded file is not an APK."
  YAML_HASHES=("$(sha256of "$OFFICIAL")")
fi
oname="$(basename "$OFFICIAL")"; app_hash="$(sha256of "$OFFICIAL")"

cat <<EOF

==============================================================
  CUPCAKE (CAKE LABS) - ANDROID VERIFICATION
==============================================================
 App ID:    ${APP_ID}
 Repo:      ${REPO_URL}
 Official:  ${OFFICIAL}
 SHA-256:   ${app_hash}
 Runtime:   ${WS_ENGINE} ($(ws_ctr --version 2>&1 | head -1))
EOF

phase "SETUP: BUILD CONTAINER IMAGE"
# Folders as on the developer's Mac. Files in the image belong to the caller, because the build runs as the
# caller and writes below the home folder. The base image has no CA certificates, so apt's first download is
# not checked by TLS; apt still checks the archive's GPG signature and every package hash.
cat > "${CTX}/Dockerfile" <<'DOCKERFILE_END'
FROM docker.io/library/ubuntu@sha256:b70dd3c4c01054b2d52f59986b17a9b070612a0a8eee1bc8a8dde885bd120e18
ARG WS_UID WS_GID APT_SNAPSHOT NDK_MAIN NDK_OLD
RUN export DEBIAN_FRONTEND=noninteractive A="-o Acquire::https::Verify-Peer=false -o Acquire::Check-Valid-Until=false" \
  && sed -i -E "s#^URIs: .*#URIs: https://snapshot.ubuntu.com/ubuntu/${APT_SNAPSHOT}/#" /etc/apt/sources.list.d/ubuntu.sources \
  && [ "$(grep -c "^URIs: https://snapshot" /etc/apt/sources.list.d/ubuntu.sources)" = 2 ] && apt-get $A update \
  && apt-get $A install -y --no-install-recommends openjdk-17-jdk-headless git curl wget ca-certificates unzip zip xz-utils file \
    build-essential pkg-config python3 jq cmake ninja-build autoconf automake libtool patch libclang-dev && rm -rf /var/lib/apt/lists/*
# Java takes the home folder from /etc/passwd, so the caller's uid gets an entry there.
RUN sed -i "/^[^:]*:[^:]*:${WS_UID}:/d" /etc/passwd && echo "warhit:x:${WS_UID}:${WS_GID}:warhit:/Users/warhit:/bin/bash" >> /etc/passwd \
  && mkdir -p /Users/warhit /opt/homebrew /tmp/h && chown "${WS_UID}:${WS_GID}" /Users/warhit /opt/homebrew /tmp/h
USER ${WS_UID}:${WS_GID}
ENV HOME=/Users/warhit
RUN mkdir -p /Users/warhit/Downloads/projects/cup_cake /Users/warhit/.gradle /Users/warhit/.android /opt/homebrew/Cellar/go/1.26.0 && cd /tmp \
  && curl -fsSLo go.tgz https://go.dev/dl/go1.26.0.linux-amd64.tar.gz \
  && echo "aac1b08a0fb0c4e0a7c1555beb7b59180b05dfc5a3d62e40e9de90cd42f88235  go.tgz" | sha256sum -c - \
  && tar -xzf go.tgz && mv go /opt/homebrew/Cellar/go/1.26.0/libexec && rm go.tgz
RUN cd /tmp && curl -fsSLo jdk.tgz "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jdk_x64_linux_hotspot_21.0.13.1_2.tar.gz" \
  && echo "bb8a93f9ae6e7a693b2b721e85dbeff26ae1a77447985a8d7afcdd9c7cf6222e  jdk.tgz" | sha256sum -c - \
  && mkdir -p /Users/warhit/jdk21 && tar -xzf jdk.tgz -C /Users/warhit/jdk21 --strip-components=1 && rm jdk.tgz
ENV GOROOT=/opt/homebrew/Cellar/go/1.26.0/libexec GOPATH=/Users/warhit/go RUSTUP_HOME=/Users/warhit/.rustup CARGO_HOME=/Users/warhit/.cargo
# cargokit runs `rustup run stable`, so 1.99.1 also answers to that name.
RUN cd /tmp && curl -fsSLo rustup-init https://static.rust-lang.org/rustup/archive/1.29.4/x86_64-unknown-linux-gnu/rustup-init \
  && echo "dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13  rustup-init" | sha256sum -c - \
  && chmod +x rustup-init && ./rustup-init -y --no-modify-path --profile minimal --default-toolchain 1.99.1 && rm rustup-init \
  && $CARGO_HOME/bin/rustup target add --toolchain 1.99.1 aarch64-linux-android armv7-linux-androideabi x86_64-linux-android \
  && ln -s 1.99.1-x86_64-unknown-linux-gnu $RUSTUP_HOME/toolchains/stable-x86_64-unknown-linux-gnu
ENV ANDROID_HOME=/Users/warhit/Library/Android/sdk ANDROID_SDK_ROOT=/Users/warhit/Library/Android/sdk
RUN mkdir -p $ANDROID_HOME/cmdline-tools && cd $ANDROID_HOME/cmdline-tools \
  && curl -fsSLo t.zip https://dl.google.com/android/repository/commandlinetools-linux-8092744_latest.zip \
  && echo "d71f75333d79c9c6ef5c39d3456c6c58c613de30e6a751ea0dbd433e8f8b9cbf  t.zip" | sha256sum -c - \
  && unzip -q t.zip && mv cmdline-tools latest && rm t.zip && (yes | latest/bin/sdkmanager --licenses >/dev/null || true) \
  && latest/bin/sdkmanager "platform-tools" "platforms;android-36" "build-tools;35.0.0" "ndk;${NDK_MAIN}" "ndk;${NDK_OLD}" >/dev/null
RUN mkdir -p /Users/warhit/fvm/versions && cd /tmp \
  && curl -fsSLo f.txz https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.41.9-stable.tar.xz \
  && echo "cf2631dde02570733921a530f47a96abe896b5e334682d2743c29530ea88bb2e  f.txz" | sha256sum -c - \
  && tar -xJf f.txz -C /Users/warhit/fvm/versions && mv /Users/warhit/fvm/versions/flutter /Users/warhit/fvm/versions/3.41.9 && rm f.txz \
  && git config --global --add safe.directory '*'
ENV PATH=/Users/warhit/fvm/versions/3.41.9/bin:/Users/warhit/.cargo/bin:/opt/homebrew/Cellar/go/1.26.0/libexec/bin:/Users/warhit/go/bin:$PATH
RUN flutter config --no-analytics >/dev/null && flutter precache --android >/dev/null && flutter --version
DOCKERFILE_END
bg "${WS}/image.log" ws_ctr build --build-arg "WS_UID=$(id -u)" --build-arg "WS_GID=$(id -g)" --build-arg "APT_SNAPSHOT=${APT_SNAPSHOT}" \
  --build-arg "NDK_MAIN=${NDK_MAIN}" --build-arg "NDK_OLD=${NDK_OLD}" -t "$IMG" -f "${CTX}/Dockerfile" "$CTX" \
  || nov "Container image build failed (network, apt snapshot or a pinned download; see image.log); nothing was built."
ws_ok "Image built: ${IMG}"

phase "PHASE 0: OFFICIAL APK METADATA"
cat > "${CTX}/meta.sh" <<'META_END'
#!/bin/bash
set -uo pipefail
BT="$ANDROID_HOME/build-tools/35.0.0"; A=/official.apk
die() { echo "[META] $1"; exit 7; }
i="$("$BT/aapt2" dump badging "$A" 2>/dev/null)" || die "aapt2 failed"
p="$(grep '^package:' <<<"$i")" || die "no package line"
g() { sed -n "s/.* $1='\([^']*\)'.*/\1/p" <<<"$p"; }
pkg="$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<<"$p")"
abis="$(sed -n "s/^native-code: //p" <<<"$i" | tr -d "'" | tr ' ' ',')"
sv="$("$BT/apksigner" verify --verbose --print-certs "$A" 2>/dev/null)" || die "apksigner does not verify the official APK"
signer="$(awk '/Signer #1 certificate SHA-256/{print $NF; exit}' <<<"$sv")"
# The Go linker writes the commit it built from into libmweb.so.
rev=""
if unzip -p "$A" lib/arm64-v8a/libmweb.so > /tmp/mweb.so 2>/dev/null && [[ -s /tmp/mweb.so ]]; then
  m="$(go version -m /tmp/mweb.so)" || die "go version -m failed on libmweb.so"
  rev="$(sed -n 's/.*vcs\.revision=\([0-9a-f]\{40\}\)$/\1/p' <<<"$m")"
fi
echo "${pkg}|$(g versionName)|$(g versionCode)|${abis}|${signer}|${rev}" > /m/apk.txt
echo "[META] ${pkg} $(g versionName) ($(g versionCode)), native code ${abis:-none}"
echo "[META] signer ${signer:-?}; libmweb.so built from commit ${rev:-unknown}"
META_END
crun meta -v "${OFFICIAL}:/official.apk:ro" -v "${META}:/m" -v "${CTX}/meta.sh:/meta.sh:ro" "$IMG" bash /meta.sh \
  || nov "Could not read the metadata of ${oname}."
IFS='|' read -r pkg vname vcode abis signer mweb_rev < "${META}/apk.txt" || nov "No metadata for ${oname}."
[[ "$pkg" == "$APP_ID" ]] || inv "${oname} is '${pkg}', not ${APP_ID}"
[[ "$abis" == "$ABI" ]] || inv "${oname} carries '${abis:-no native code}'; only the ${ABI} split APK is supported"
[[ "$vname" =~ ^[0-9][0-9A-Za-z._-]*$ && "$vcode" =~ ^[0-9]+$ && "$signer" =~ ^[0-9a-f]{64}$ ]] || nov "Could not read version or signer from ${oname}."
[[ -z "$version_arg" || "$version_arg" == "$vname" ]] || ws_warn "--version ${version_arg} ignored: ${oname} says ${vname}"
ver_note=""
if [[ "$vname" == "$KNOWN_VERSION" ]]; then
  [[ "$app_hash" == "$KNOWN_SHA256" ]] || ws_warn "${oname} is not the APK GitHub offers for ${vname} (sha256 ${KNOWN_SHA256})"
else
  ver_note="The tool versions were read from the ${KNOWN_VERSION} APK and not checked for ${vname}."; ws_warn "$ver_note"
fi
ws_ok "${APP_ID} ${vname} (versionCode ${vcode})"

phase "PHASE 1: BUILD FROM SOURCE (${vname})"
cat > "${CTX}/build.sh" <<'BUILD_END'
#!/bin/bash
# exit 4 = no such revision, 5 = network, 6 = killed, 7 = a step before the app build (all no verdict);
# exit 3 = the app build failed: the host calls it ftbfs only for a compiler or resource error.
set -uo pipefail
umask 022
V="$1"; REPO="$2"; SRC="$3"; MWEB="$4"; NDK_MAIN="$5"; NDK_OLD="$6"
NETRE='Could not resolve|[Ff]ailed host lookup|unable to access .http|requested URL returned error|early EOF|RPC failed|SocketException|ClientException|socket error|curl: \([0-9]+\)|dial tcp|i/o timeout|TLS handshake timeout|spurious network error|failed to download|UnknownHostException|Temporary failure in name resolution|[Cc]onnection (timed out|reset|refused)|Read timed out|Could not (GET|HEAD) .https?://'
KILLRE='[Nn]o space left on device|Disk quota exceeded|Cannot allocate memory|insufficient memory for the Java|java\.lang\.OutOfMemoryError|daemon disappeared unexpectedly|Killed signal terminated program|unable to execute command: Killed|signal: 9|exit value 137|(^|[ :])Killed$'
r7() { echo "FATAL: step failed: $1 (not a verdict on the app source)"; exit 7; }
step() { local rc=(); NAME="$1"; echo "=== $1 === $(date)"; shift; "$@" 2>&1 | tee /out/step.log; rc=("${PIPESTATUS[@]}")
  cat /out/step.log >> /out/build.log && (( rc[1] == 0 )) || { echo "FATAL: the log cannot be written (disk full?)"; exit 6; }
  return "${rc[0]}"; }
why() { # network and killed steps leave here; anything else returns
  (( $1 > 128 )) && { echo "FATAL: '$NAME' killed by signal $(($1-128)) (memory?)"; exit 6; }
  grep -qE "$KILLRE" /out/step.log && { echo "FATAL: '$NAME' killed, out of memory or disk"; exit 6; }
  grep -qE "$NETRE" /out/step.log && { echo "FATAL: '$NAME' failed on the network"; exit 5; }; return 0; }
run() { local rc=0; step "$@" || rc=$?; (( rc == 0 )) && return 0; why "$rc"; r7 "$NAME"; }
one_lib() { [[ -s "$1" ]] || r7 "$NAME left no $1"; sha256sum "$1" | sed 's/^/  /'; }

run "git clone" git clone -q "$REPO" "$SRC"
cd "$SRC" || r7 "no checkout"
git config --global advice.detachedHead false
TAG="v${V}"; c="$(git rev-parse -q --verify "refs/tags/${TAG}^{commit}")" || { echo "FATAL: no tag ${TAG} in ${REPO}"; exit 4; }
# The Flutter version is part of the source (.fvmrc); another one needs another image.
FV="$(git show "${c}:.fvmrc" 2>/dev/null | jq -r '.flutter // empty' 2>/dev/null)"
[[ "$FV" == 3.41.9 ]] || r7 "${TAG} asks for Flutter ${FV:-(no .fvmrc)}, this script builds with 3.41.9: the script needs an update"
[[ -n "$MWEB" ]] || { MWEB="$c"; echo "  WARNING: the official libmweb.so names no commit; using ${TAG}"; }
git rev-parse -q --verify "${MWEB}^{commit}" >/dev/null || git fetch -q origin "$MWEB" 2>/dev/null
git rev-parse -q --verify "${MWEB}^{commit}" >/dev/null || { echo "FATAL: commit ${MWEB} (from the official libmweb.so) is not in ${REPO}"; exit 4; }
# GitHub signs its merge commits with its web-flow key; this checks against that key only.
sig="$(python3 - "$c" <<'PY'
import base64, re, subprocess, sys, urllib.request
raw = subprocess.run(['git', 'cat-file', 'commit', sys.argv[1]], capture_output=True, check=True).stdout
m = re.search(rb'^gpgsig (.*\n(?: .*\n)*)', raw, re.M)
if not m: print('unsigned'); sys.exit()
try:
    key = urllib.request.urlopen('https://github.com/web-flow.gpg', timeout=30).read().decode()
    bins = b''.join(base64.b64decode(''.join(l for l in b.splitlines() if ':' not in l and not l.startswith('=')))
                    for b in re.findall(r'KEY BLOCK-----\r?\n(.*?)-----END', key, re.S))
except Exception as e: print(f'signed, not checked ({type(e).__name__} on the key)'); sys.exit()
open('/tmp/k.gpg', 'wb').write(bins); open('/tmp/c.sig', 'wb').write(m.group(1).replace(b'\n ', b'\n'))
open('/tmp/c.txt', 'wb').write(raw[:m.start()] + raw[m.end():])
r = subprocess.run(['gpgv', '--keyring', '/tmp/k.gpg', '/tmp/c.sig', '/tmp/c.txt'], capture_output=True, text=True)
g = re.search(r'Good signature from "[^"]*"|BAD signature|No public key', r.stderr)
print(g.group(0) if g else 'signed, not checked (gpgv gave no result)')
PY
)" || sig="not checked"
{ echo "COMMIT=${c}"; echo "TAG=${TAG}"; echo "TAG_TYPE=$(git cat-file -t "refs/tags/${TAG}")"; echo "SIG=${sig}"
  echo "MWEB=${MWEB}"; echo "MWEB_TAG=$(git tag --points-at "$MWEB" | paste -sd' ' -)"; } > /out/src.env
git log -1 --format='  app: %H %ci %s' "$c"; git log -1 --format='  MWEB: %H %ci %s' "$MWEB"; echo "  commit signature: ${sig}"

# 1. MWEB. The last upstream step (ffigen) fails at v1.2.0, because a repository it needs is gone; the libraries
#    are finished by then. That failure is accepted only if all three name the wanted commit.
git checkout -q -f "$MWEB" || r7 "checkout of ${MWEB}"
run "make init (MWEB commit)" make init
export ANDROID_NDK_VERSION="$NDK_OLD"
rc=0; step "make mwebd_android" make mwebd_android || rc=$?
J=external/cake_wallet/cw_mweb/android/src/main/jniLibs
for a in arm64-v8a armeabi-v7a x86_64; do
  [[ -s "$J/$a/libmweb.so" ]] || { why "$rc"; r7 "$NAME left no $J/$a/libmweb.so"; }
  [[ "$(go version -m "$J/$a/libmweb.so" | sed -n 's/.*vcs\.revision=//p')" == "$MWEB" ]] || r7 "$a/libmweb.so does not name commit ${MWEB}"
  one_lib "$J/$a/libmweb.so"; done
(( rc == 0 )) || echo "  NOTE: make mwebd_android ended with exit ${rc} after the libraries were built (ffigen; it runs again below)"

# 2. The app's own revision.
git checkout -q -f "$c" || r7 "checkout of ${c}"
run "make init (${TAG})" make init
export ANDROID_NDK_VERSION="$NDK_MAIN"
grep -q "^version: ${V}+" pubspec.yaml || echo "  WARNING: pubspec.yaml says $(grep '^version:' pubspec.yaml)"
git submodule status --recursive | sed 's/^/  /'
MT="$(sed -n 's/^MONERO_C_TAG=//p' .env)"; [[ "$MT" =~ ^[0-9A-Za-z._-]+$ ]] || r7 "no MONERO_C_TAG in .env"; echo "MONERO=${MT}" >> /out/src.env
git config --global user.email "builds@cakewallet.com"; git config --global user.name "cakewallet CI"
L=android/app/src/main/jniLibs/arm64-v8a
run "monero_c ${MT} from source" ./build_moneroc.sh --coin monero --tag "$MT" --triplet aarch64-linux-android --location "$L"
one_lib "$L/libmonero_wallet2_api_c.so"
export JAVA_HOME="$HOME/jdk21"
# Rive's Gradle script takes its NDK version from this property.
echo "rive.ndk.version=${NDK_OLD}" > "$GRADLE_USER_HOME/gradle.properties" || r7 gradle.properties
run "flutter config" flutter config --jdk-dir "$JAVA_HOME"
run "flutter pub get" flutter pub get
ff() { (cd external/cake_wallet/cw_mweb && dart run ffigen --config ffigen_config.yaml); }
run "ffigen (MWEB bindings)" ff
one_lib external/cake_wallet/cw_mweb/lib/generated_bindings.g.dart
run "make prepare_dev" make prepare_dev
git status --short | head -40 | sed 's/^/  git status: /'

# 3. The app. Only this step can give ftbfs.
rc=0; step "flutter build apk --release --split-per-abi" flutter build apk --release --split-per-abi || rc=$?
(( rc == 0 )) || { why "$rc"; echo "FATAL: the app build failed"; exit 3; }
echo "  cargokit says 'Precompiled binaries are disabled' $(grep -c 'Precompiled binaries are disabled' /out/build.log) time(s)"
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk /out/ || r7 "no app-arm64-v8a-release.apk"
sha256sum /out/app-arm64-v8a-release.apk | sed 's/^/  /'
echo "=== build complete $(date) ==="

# 4. The list of downloaded packages, made here because the Dart and Rust downloads end with this container.
if [[ -s /bl/ws-buildlock.sh ]]; then
  timeout 1800 bash /bl/ws-buildlock.sh --out /bl --gradle-home "$GRADLE_USER_HOME" --pub-cache "$HOME/.pub-cache" --cargo-home "$CARGO_HOME" \
    --src "$SRC" --app-id com.cakewallet.cupcake --version "$V" --platform android --commit "$c" > /bl/build-lock.log 2>&1
  echo "$?" > /bl/rc
fi
exit 0
BUILD_END
section "Fetching ws-buildlock (verdict unaffected)"
BUILD_LOCK_FILE=""; BL_DIR="${WS}/build-lock"; mkdir -p "$BL_DIR"
if ! crun lock -v "${BL_DIR}:/bl" "$IMG" curl -fsSL --max-time 60 -o /bl/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   || [[ "$(sha256of "${BL_DIR}/ws-buildlock.sh")" != "$BUILDLOCK_SHA256" ]]; then
  rm -f "${BL_DIR}/ws-buildlock.sh"; ws_warn "No ws-buildlock.sh with the expected sha256: this run makes no build-lock.json"
fi
ws_info "Container build (estimate: 3 to 4 hours, about 2 of them for monero_c)"
BRC=0
CHOME="$HOME_IN" bg "${BLD}/container.log" crun build -e "GRADLE_USER_HOME=${HOME_IN}/.gradle" -e "ANDROID_USER_HOME=${HOME_IN}/.android" \
  -v "${WS}/src:${SRC_ROOT}" -v "${WS}/gradle-home:${HOME_IN}/.gradle" -v "${BLD}:/out" -v "${BL_DIR}:/bl" -v "${CTX}/build.sh:/build.sh:ro" \
  "$IMG" bash /build.sh "$vname" "$REPO_URL" "$SRC_ROOT" "$mweb_rev" "$NDK_MAIN" "$NDK_OLD" || BRC=$?
if [[ $BRC -ne 0 ]]; then
  see="see built/container.log"
  case $BRC in
    4) nov "No source revision for ${vname} (${see}); nothing was built." ;;
    5) nov "A download failed on the network (${see}); not a verdict on the source." ;;
    6) nov "A build step was killed or ran out of memory/disk (raise MEM_LIMIT or free space; ${see}); not a verdict on the source." ;;
    7) nov "A step before the app build failed (see FATAL in built/container.log)." ;;
    3) ;;
    *) nov "Build container failed outside the build (exit ${BRC}: runtime); not a verdict on the source." ;;
  esac
  kind="$(ws_gradle_failure_kind "${BLD}/step.log")"
  [[ "$kind" == source ]] || nov "The app build failed (${kind}): no compiler or resource error, so not a verdict on the source (see built/step.log)."
  ftbfs "The app build failed with a compiler or resource error (see built/step.log). Official ${oname} SHA-256 ${app_hash}."
fi
envv() { sed -n "s/^$1=//p" "${BLD}/src.env"; }
commit="$(envv COMMIT)"; tag="$(envv TAG)"; tag_type="$(envv TAG_TYPE)"; commit_sig="$(envv SIG)"
mweb_built="$(envv MWEB)"; mweb_tag="$(envv MWEB_TAG)"; monero_tag="$(envv MONERO)"
OURS="${BLD}/app-arm64-v8a-release.apk"
[[ -s "$OURS" && "$commit" =~ ^[0-9a-f]{40}$ ]] || nov "The build exited 0 but left no APK or commit record."

section "Build record (ws-buildlock, verdict unaffected)"
bln() { grep -o "\"ecosystem\": *\"$1\"" "${BL_DIR}/build-lock.json" 2>/dev/null | wc -l || true; }
bl_rc="$(cat "${BL_DIR}/rc" 2>/dev/null || echo none)"
if [[ "$bl_rc" == 0 && "$(bln gradle)" -gt 0 && "$(bln pub)" -gt 0 && "$(bln cargo)" -gt 0 ]]; then BUILD_LOCK_FILE="${BL_DIR}/build-lock.json"
  ws_ok "build-lock.json: ${BUILD_LOCK_FILE} ($(bln gradle) Gradle, $(bln pub) Dart, $(bln cargo) Rust entries, sha256 $(sha256of "$BUILD_LOCK_FILE"))"
else ws_warn "No usable build-lock.json (exit ${bl_rc}; $(bln gradle) Gradle, $(bln pub) Dart, $(bln cargo) Rust entries; see ${BL_DIR}/build-lock.log)"; fi

phase "PHASE 2: COMPARISON"
# Every entry is compared byte by byte. Only official-only root signature files are accepted; every other
# difference counts. The checks below only say what is known about a counted file.
cat > "${CTX}/compare.py" <<'CMP_END'
import collections, hashlib, os, re, struct, subprocess, sys, zipfile, zlib
B = os.environ['ANDROID_HOME'] + '/ndk/' + os.environ['NDK_MAIN'] + '/toolchains/llvm/prebuilt/linux-x86_64/bin/'
SIGN = re.compile(r'META-INF/([^/ ]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)')
LABELS = {'.note.gnu.build-id', '.note.go.buildid', '.comment'}
MOVED = {'.text', 'text_env', '.rodata', '.rela.dyn'}  # code, texts and the addresses of texts


def fatal(msg):  # a failed tool never reads as "no difference" nor as one: no summary, no verdict
    print('FATAL:', msg); sys.exit(3)


def tool(*a):
    r = subprocess.run([B + a[0], *a[1:]], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors='replace')
    if r.returncode or not r.stdout: fatal(f'{a[0]} failed on {a[-1]}: {r.stderr[:200]}')
    return r.stdout


def sections(path, data):
    d = {}
    for l in tool('llvm-readelf', '-SW', path).splitlines():
        m = re.match(r'\s*\[\s*\d+\]\s+(\.?\w\S*)\s+(\S+)\s+([0-9a-f]+)\s+([0-9a-f]+)\s+([0-9a-f]+)', l)
        if m and m.group(2) != 'NULL':
            v, o, n = (int(m.group(i), 16) for i in (3, 4, 5))
            d[m.group(1)] = (n, b'' if m.group(2) == 'NOBITS' else data[o:o + n], v)
    return d or fatal('no sections in ' + path)


def stripped(p):  # the whole file as llvm-objcopy writes it without the label sections
    r = subprocess.run([B + 'llvm-objcopy', *[x for s in sorted(LABELS) for x in ('-R', s)], p, p + '.s'], stderr=subprocess.PIPE, text=True, errors='replace')
    if r.returncode: fatal(f'llvm-objcopy failed on {p}: {r.stderr[:200]}')
    return open(p + '.s', 'rb').read()


def mask(l):  # addresses move when a string moves: only instructions that carry an address are masked
    l = re.sub(r'<[^>]*>', 'S', l)
    return re.sub(r'#-?\d+', '#N', re.sub(r'0x[0-9a-f]+', 'N', l)) if re.match(r'(adrp?|add|ldr\w*|str\w*|bl?|cbn?z|tbn?z|b\.\w+)\b', l) else l


def blocks(path):  # code between two exported names -> count of (name, masked instructions)
    c, cur, h = collections.Counter(), None, None
    # line by line: the whole text of a large library needs gigabytes
    r = subprocess.Popen([B + 'llvm-objdump', '-d', '--no-show-raw-insn', '--no-leading-addr', path], stdout=subprocess.PIPE, text=True, errors='replace')
    for l in r.stdout:
        l = l.strip(); m = re.match(r'[0-9a-f]* ?<(.+)>:$', l)
        if m:
            if cur: c[cur, h.hexdigest()] += 1
            cur, h = re.sub(r'17h[0-9a-f]{16}E', 'E', m.group(1)), hashlib.sha1()
        elif l and cur: h.update(mask(l).encode() + b'\n')
    if cur: c[cur, h.hexdigest()] += 1
    if r.wait(): fatal(f'llvm-objdump failed on {path}')
    return c or fatal('no code found in ' + path)


def moved(a, b, h, k):
    """Commit hash h became k, so some texts sit elsewhere. Every other change in code and relocations must be an
    address that leads to the same text in both files. Returns how many, or None if anything else changed."""
    def same(t, u):  # an empty text looks the same everywhere, so there the text before it must match too
        r = []
        for (n, d, v), j in ((a['.rodata'], t), (b['.rodata'], u)):
            e = d.find(b'\0', j - v) if 0 <= j - v < n else -1
            if e < 0: return False
            r.append((d[j - v:e], d[d.rfind(b'\0', 0, j - v) + 1:e]))
        (t, x), (u, y) = r
        return t.replace(h, k) == u and (t != b'' or x.replace(h, k) == y)

    def page(w, pc): return (pc & ~4095) + ((((w >> 5 & 0x7ffff) << 2 | w >> 29 & 3) ^ 1 << 20) - (1 << 20) << 12)
    n = 0
    for s in ('.text', 'text_env'):
        if s not in a: continue
        (z, x, v), (z2, y, v2) = a[s], b[s]
        if z != z2 or z % 4 or v != v2: return None
        x, y = (struct.unpack(f'<{z // 4}I', i) for i in (x, y)); ok = set()
        for i in (i for i in range(len(x)) if x[i] != y[i]):
            if i in ok: continue
            # adrp xN, page; at most one instruction between; add xD, xN, offset
            pair = next(((j, m) for j in range(max(0, i - 2), i + 1) for m in range(j + 1, min(j + 3, len(x))) if i in (j, m)
                         and x[j] & 0x9f000000 == 0x90000000 and x[m] & 0xffc003e0 == 0x91000000 | (x[j] & 31) << 5), None)
            if not pair: return None
            j, m = pair
            if (x[j] ^ y[j]) & 0x9f00001f or (x[m] ^ y[m]) & ~0x3ffc00: return None
            if not same(*(page(c[j], v + 4 * j) + (c[m] >> 10 & 4095) for c in (x, y))): return None
            ok |= {j, m}; n += 1
    x, y = a['.rela.dyn'][1], b['.rela.dyn'][1]
    if len(x) != len(y) or len(x) % 24: return None
    for i in range(0, len(x), 24):
        if x[i:i + 24] == y[i:i + 24]: continue
        if x[i:i + 16] != y[i:i + 16] or not same(*(struct.unpack_from('<q', c, i + 16)[0] for c in (x, y))): return None
        n += 1
    return n


def strings(b):
    return collections.Counter(re.findall(rb'[\x20-\x7e]{6,}', b))


def library(name, x, y):
    """(cause known?, what the checks found)"""
    for p, d in (('/tmp/x.so', x), ('/tmp/y.so', y)): open(p, 'wb').write(d)
    a, b = sections('/tmp/x.so', x), sections('/tmp/y.so', y)
    diff = {k for k in a.keys() | b.keys() if a.get(k, ())[:2] != b.get(k, ())[:2]}
    if a.keys() == b.keys() and diff and diff <= LABELS and stripped('/tmp/x.so') == stripped('/tmp/y.so'):
        return True, 'only build IDs and the compiler label differ (' + ', '.join(sorted(diff)) + '); without them the two files are identical'
    size = f'size {len(x)} official, {len(y)} ours'
    if name.endswith('/libapp.so'):  # Dart code has no exported names to split it at
        return False, size + '; differing sections: ' + ', '.join(sorted(diff))
    if a.keys() == b.keys() and diff <= LABELS | MOVED and '.rela.dyn' in a and x[64:64 + 56 * x[56]] == y[64:64 + 56 * y[56]]:  # program headers
        s, t = strings(a['.rodata'][1]), strings(b['.rodata'][1]); s, t = s - t, t - s
        hx = re.compile(rb'(?<![0-9a-z])[0-9a-f]{7,40}(?![0-9a-z])')
        u, v = {h for i in s for h in hx.findall(i)}, {h for i in t for h in hx.findall(i)}
        if len(u) == len(v) == 1 and collections.Counter(hx.sub(b'H', i) for i in s.elements()) == collections.Counter(hx.sub(b'H', i) for i in t.elements()):
            u, v = u.pop(), v.pop(); n = moved(a, b, u, v)
            if n is not None:
                s, t = (collections.Counter(i.replace(u, v) for i in e['.rodata'][1].split(b'\0')) for e in (a, b))
                return True, (f'the only different text of 6 or more characters is a commit hash made during the build ({u.decode()} official, {v.decode()} ours); '
                              f'it moves other texts, and all {n} changed addresses in code and relocations lead to the same text. Not checked: other data in .rodata '
                              f'({(s - t).total()} pieces between zero bytes differ), addresses that did not change, section headers, padding')
    p, q = blocks('/tmp/x.so'), blocks('/tmp/y.so'); same = sum((p & q).values())
    code = f'{same} of {sum(p.values())} code blocks match with addresses masked'
    return False, f'{size}; {code}'


def judge(name, x, y):
    if name.endswith('.so'): return library(name, x, y)
    if name.endswith('.Z') and len(x) == len(y) and x[:2] == y[:2] == b'\x1f\x8b':
        try: same = zlib.decompress(x, 31) == zlib.decompress(y, 31)
        except zlib.error: same = False
        if same and x[:9] == y[:9] and x[10:] == y[10:]:
            return True, f'same content; only the gzip byte for the operating system differs ({x[9]} official, {y[9]} ours; 19 is macOS, 3 is Unix)'
    return False, f'size {len(x)} official, {len(y)} ours'


def main():
    za, zb = zipfile.ZipFile('/official.apk'), zipfile.ZipFile('/built.apk')
    na, nb = za.namelist(), zb.namelist()
    if not na or not nb: fatal('an APK has no entries')
    if len(set(na)) != len(na) or len(set(nb)) != len(nb): fatal('an APK has duplicate entries')
    raw, acc, known, unknown = [], 0, [], []
    for n in sorted(set(na) | set(nb)):
        if n not in nb:
            raw.append('Only in official: ' + n)
            if SIGN.fullmatch(n): acc += 1; print('  accepted, official-only signature file:', n)
            else: unknown.append((n, 'only in the official APK'))
        elif n not in na: raw.append('Only in ours: ' + n); unknown.append((n, 'only in our APK'))
        else:
            x, y = za.read(n), zb.read(n)
            if x == y: continue
            raw.append('Differs: ' + n); print('  checking', n, flush=True)
            ok, why = judge(n, x, y); (known if ok else unknown).append((n, why))
    for f, rows in (('known', known), ('unknown', unknown)):
        open(f'/out/{f}.txt', 'w').write(''.join(f'{n}|{w}\n' for n, w in rows))
    open('/out/diff.txt', 'w').write(''.join(l + '\n' for l in raw))
    un = len(known) + len(unknown); total = len(set(na) | set(nb))
    open('/out/summary.txt', 'w').write(f'TOTALS {len(raw)} {acc} {un} {len(known)} {len(unknown)} {total}\n')
    print(f'  {total} files, raw {len(raw)}, accepted {acc}, unaccounted {un}')


try: main()
except SystemExit: raise
except BaseException as e: fatal(f'{type(e).__name__}: {e}')
CMP_END
bg "${CMP}/comparison.log" crun cmp -v "${OFFICIAL}:/official.apk:ro" -v "${OURS}:/built.apk:ro" -v "${CMP}:/out" \
  -v "${CTX}/compare.py:/compare.py:ro" -e "NDK_MAIN=${NDK_MAIN}" "$IMG" python3 /compare.py \
  || nov "Comparison failed (tooling, see comparison/comparison.log)."
read -r t_word n_raw n_acc n_un n_known n_unknown n_all < "${CMP}/summary.txt" 2>/dev/null && [[ "$t_word" == TOTALS ]] || nov "The comparison left no summary."
[[ $((n_acc + n_un)) -eq $n_raw && $((n_known + n_unknown)) -eq $n_un && "$n_all" -gt 0 ]] || nov "The comparison totals do not add up."

section "RESULT"
rel_ws="${WS#"$(pwd -P)"/}"; unknown=""; known=""
if [[ "$n_unknown" -gt 0 ]]; then
  unknown="Cause not known yet (${n_unknown}): $(cut -d'|' -f1 "${CMP}/unknown.txt" | paste -sd, - | sed 's/,/, /g'). These files differ and we don't know why yet.
$(sed 's/^\([^|]*\)|/- \1: /' "${CMP}/unknown.txt")"
fi
if [[ "$n_known" -gt 0 ]]; then
  known="Cause known, still counted (${n_known}):
$(sed 's/^\([^|]*\)|/- \1: /' "${CMP}/known.txt")"
fi
cat <<EOF
 Files in the APKs:    ${n_all}
 Raw differences:      ${n_raw}
 Accepted (earned):    ${n_acc}
 UNACCOUNTED:          ${n_un}   <- the verdict is judged on this alone
 Diff list:            ${rel_ws}/comparison/diff.txt
 Build logs:           ${rel_ws}/image.log, built/build.log, built/container.log
EOF
[[ -z "$known" ]] || printf '%s\n' "$known"
[[ -z "$unknown" ]] || printf '%s\n' "$unknown"
if [[ "$n_un" -eq 0 ]]; then verdict="reproducible"; rc=0; head_line="BUILDS MATCH BINARIES"; m="1 (MATCHES)"
else verdict="not_reproducible"; rc=1; head_line="BUILDS DO NOT MATCH BINARIES"; m="0 (DOESN'T MATCH)"; fi
mweb_note="MWEB libraries from ${mweb_built}${mweb_tag:+ (${mweb_tag})}, the commit named in the official libmweb.so"
[[ -n "$mweb_rev" ]] || mweb_note="MWEB libraries from ${mweb_built}; the official libmweb.so names no commit"
notes="${APP_ID} ${vname} (versionCode ${vcode}, ${ABI}) built from ${commit} (tag ${tag}); ${mweb_note}; monero_c ${monero_tag} from source.
Upstream built this APK on a Mac. We used Linux with the same folders and the tool versions read from the ${KNOWN_VERSION} APK.${ver_note:+ ${ver_note}}
Official ${oname} SHA-256 ${app_hash}, signer ${signer}.
Totals: ${n_all} files, raw ${n_raw}, accepted ${n_acc}, unaccounted ${n_un}."
[[ -z "$unknown" ]] || notes+=$'\n'"$unknown"
[[ -z "$known" ]] || notes+=$'\n'"$known"
ws_write_yaml "$verdict" "$notes" "${YAML_HASHES[@]}"
echo ""
sig_line="$([[ "$tag_type" == commit ]] && echo 'lightweight tag (no signature possible)' || echo "${tag_type:-?} object")"
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
${oname} - ${ABI} - $(sha256of "$OURS") - ${m}
Totals: ${n_all} files, raw ${n_raw}, accepted ${n_acc}, unaccounted ${n_un}
${unknown}
${known}

Revision, tag (and its signature):
Built: ${commit}
Tag ${tag}: ${sig_line} -> ${commit}
Commit signature: ${commit_sig:-unknown} (checked against GitHub's web-flow key only)
${mweb_note}"
echo ""
echo "Hash legend: appHash = SHA-256 of the official ${oname} exactly as supplied (publish this one)."
echo "Diff-line hash: our APK, signed with upstream's public debug key (evidence only)."
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Workspace: ${WS}"
exit "$rc"
