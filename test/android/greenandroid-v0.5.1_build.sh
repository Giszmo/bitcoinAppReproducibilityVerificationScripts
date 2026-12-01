#!/usr/bin/env bash
# greenandroid-v0.5.1_build.sh - Blockstream Green (com.greenaddress.greenbits_android_wallet) Android reproducible build verification
# Version:       v0.5.1
# Organization:  WalletScrutiny.com
# Last modified by: Claude Code for Danny
# Last modified on: 2026-12-01
# Project:       https://github.com/Blockstream/green_android
# Changelog:     ~/work/ws-notes/script-notes/android/com.greenaddress.greenbits_android_wallet/changelog.md
# DISCLAIMER: for reproducible build verification and legitimate security research only, as-is,
# without warranty. Review it before running it. CPU, RAM and disk heavy (GDK builds take hours).
# SUMMARY: Phase 1 builds GDK (the tag in gdk/fetch_android_binaries.sh) with GDK's
# docker/android/Dockerfile for armeabi-v7a and arm64-v8a and compares it with the official GDK
# tarball. Phase 2 builds the app at release_<version> with upstream contrib/Dockerfile on that GDK
# (assembleProductionGoogleRelease) and compares the APK with the official single APK (GitHub
# release or Google Play; the kind is read from the file: signer, signing block, SourceStamp,
# GOOGPLAY entries). From 5.8.0 the release build compiles in a Greenlight certificate and key
# (GREENLIGHT_CERT/GREENLIGHT_KEY); they are copied from the official APK's dex into the build,
# passed by name and never printed. F-Droid APKs: use greenfdroid_build.sh.
# Library ws-rb-core (#1023); build-lock.json from the Gradle cache (#1000) never changes the verdict.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_NAME="greenandroid-v0.5.1_build.sh"
SCRIPT_VERSION="v0.5.1"
SCRIPT_SHA256="$(sha256sum "$(readlink -f "$0")" 2>/dev/null | awk '{print $1}')"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "${SCRIPT_NAME} ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

set -euo pipefail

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

readonly APP_ID="com.greenaddress.greenbits_android_wallet"
readonly REPO_URL="https://github.com/Blockstream/green_android.git"
readonly GDK_REPO_URL="https://github.com/Blockstream/gdk.git"
readonly RELEASES="https://github.com/Blockstream/green_android/releases/download"
readonly WS_CONTAINER="docker.io/walletscrutiny/android:5@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
readonly BLOCKSTREAM_SIGNER="32f9cc00b13fbeace51e2fb51df482044e42ad34a9bd912f179fedb16a42970e"  # Play + GitHub releases
readonly FDROID_SIGNER="376ef6f4b01bb8c54d941b471280485c70c27d108f7eaaa3a2233b7d70b50a59"      # f-droid.org
readonly PLAY_STAMP_CERT="3257d599a49d2c961a471ca9843f59d341a405884583fc087df4237b733bbd6d"    # Google Play SourceStamp signer
readonly FLAVOR="productionGoogle"
readonly TASK="assembleProductionGoogleRelease"
readonly DEB_SNAP="20260901T000000Z"  # bullseye(-security) apt pool for GDK's image (LTS ended)
# Gradle's wrapper checksum list (gradle/actions), pinned; newer Gradle: services.gradle.org per-version checksum.
readonly WRAPPER_LIST="https://raw.githubusercontent.com/gradle/actions/399f0d30eada823574cf687cf8871154d0fc66e5/sources/src/wrapper-validation/wrapper-checksums.json"
readonly C11_GAP="Blockstream's LWK and Greenlight SDK (glsdk) Maven artifacts are not rebuilt from source"
readonly BUILDLOCK_REV="6eb3c49f860de9b6fbe152cb0c71dd9a4413a979"
readonly BUILDLOCK_SHA256="fc1d41a45cd1fb455edab9478078c827937761c85966272f4487930f718f8812"
GDK_IMG="localhost/ws-green-gdk:${WS_RUN_ID}"
APP_IMG="localhost/ws-green-app:${WS_RUN_ID}"
export DOCKER_BUILDKIT=1

VERSION="" APK_IN="" ARCH="" TYPE="" HASHES=()
OFF_DIR="" OFF_NAME="" APP="" GDK="" COMMIT="" TAG_TYPE="" GDK_TAG="" GDK_VERDICT="unknown"
PKG="" VNAME="" VCODE="" SIGNER="" STAMP_HEX="" SIG_TEXT="" APP_HASH="" ARTIFACT_KIND="unknown" KIND_WHY=""
STAMP_ENTRY=false STAMP_BLOCK=false STAMP_DIGEST_MATCH=false GOOGPLAY=0 FROSTING=""
GL_NOTE="" WRAPPERS="" SKIPS=0 BUILT_APK="" BUILD_LOCK_FILE="" MANIFEST_PLAY_ONLY=false MANIFEST_LINES=0 RES_LINES=0
ACCEPTED=() UNACCEPTED=()

usage() {
  cat <<EOF
${SCRIPT_NAME} ${SCRIPT_VERSION} - Blockstream Green (${APP_ID}) reproducible build verification

Usage:
  ${SCRIPT_NAME} --binary <apk | folder with one .apk> [--version V] [--arch A] [--type T]
  ${SCRIPT_NAME} --version V      (downloads the GitHub release APK, checked against SHA256SUMS.asc)

Options:
  --binary, --apk P   official APK (GitHub release or Google Play), or a folder holding exactly one
  --version V         app version (e.g. 5.8.0); must match the APK when both are given
  --arch A            label only (Green ships one universal APK); default universal
  --type T            accepted for the build server; Green has one artifact type (apk)
  --script-version    print name and version
  --help              this help
Env: WS_ENGINE=docker|podman, WS_KEEP=1 keeps this run's images and containers.
Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input; 130 stopped.
EOF
}

ws_refuse_root
ws_install_traps

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)        ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; VERSION="${VERSION#release_}"; shift 2 ;;
    --binary|--apk)   ws_require_value "$1" "${2:-}"; APK_IN="$2"; shift 2 ;;
    --arch)           ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --type)           ws_require_value "$1" "${2:-}"; TYPE="$2"; shift 2 ;;
    --cleanup)        ws_info "--cleanup: the workspace is kept (ABS deletes its build directory itself)."; shift ;;
    --script-version) echo "${SCRIPT_NAME} ${SCRIPT_VERSION}"; exit 0 ;;
    -h|--help)        usage; exit 0 ;;
    *)                ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

[[ -n "$APK_IN" || -n "$VERSION" ]] || { usage; ws_invalid "give --binary <official APK>, or --version to download the GitHub release APK"; }
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9][0-9A-Za-z._-]*$ ]] || ws_invalid "unsafe --version: ${VERSION}"
ARCH="${ARCH:-universal}"
[[ "$ARCH" =~ ^[A-Za-z0-9._-]+$ ]] || ws_invalid "unsafe --arch: ${ARCH}"
case "${TYPE:-apk}" in apk|universal) ;; *) ws_warn "--type '${TYPE}' ignored: Green ships one APK." ;; esac
if [[ -n "$APK_IN" ]]; then
  [[ -e "$APK_IN" ]] || ws_invalid "--binary not found: ${APK_IN}"
  if [[ -d "$APK_IN" ]]; then
    mapfile -t _apks < <(find "$APK_IN" -maxdepth 1 -type f -name '*.apk' 2>/dev/null | sort || true)
    [[ ${#_apks[@]} -eq 1 ]] || ws_invalid "--binary folder must hold exactly one .apk (found ${#_apks[@]}); Green ships a single APK"
    APK_IN="${_apks[0]}"
  fi
  [[ -f "$APK_IN" ]] || ws_invalid "--binary is not a file: ${APK_IN}"
  APK_IN="$(readlink -f "$APK_IN")"
fi

ws_engine
WS_CHOWN_IMAGE="$WS_CONTAINER"  # hand-back image; never tracked, so never removed
ws_results_init

# ---- Helpers --------------------------------------------------------------------
# APK Signing Block pairs of an APK, on the host with coreutils only: "<id hex> <value length> <value offset>".
sigblock_ids() {
  local f="$1" tl eocd cd blk pos len
  tl="$(tail -c 65557 "$f" | wc -c)"
  eocd="$(tail -c 65557 "$f" | LC_ALL=C grep -obUa "$(printf 'PK\005\006')" | tail -n1 | cut -d: -f1)" || true
  [[ -n "${eocd}" ]] || return 0
  local size n=0; size="$(stat -c %s "$f")"
  eocd=$(( size - tl + eocd ))
  cd="$(od -An -tu4 -j $((eocd + 16)) -N 4 "$f" | tr -d ' ')"
  [[ "$cd" =~ ^[0-9]+$ ]] && (( cd >= 32 && cd <= eocd )) || ws_no_verdict "APK signing block: bad central directory offset"
  [[ "$(dd if="$f" bs=1 skip=$((cd - 16)) count=16 2>/dev/null)" == "APK Sig Block 42" ]] || return 0
  blk="$(od -An -tu8 -j $((cd - 24)) -N 8 "$f" | tr -d ' ')"
  [[ "$blk" =~ ^[0-9]+$ ]] && (( blk >= 32 && blk <= cd )) || ws_no_verdict "APK signing block: bad block size"
  pos=$((cd - blk))
  while (( pos < cd - 24 )); do
    len="$(od -An -tu8 -j ${pos} -N 8 "$f" | tr -d ' ')"
    [[ "$len" =~ ^[0-9]+$ ]] && (( len >= 4 && pos + 8 + len <= cd - 24 && ++n <= 64 )) || ws_no_verdict "APK signing block: malformed pair at offset ${pos}"
    printf '%s %s %s\n' "$(od -An -tx4 -j $((pos + 8)) -N 4 "$f" | tr -d ' ')" "$((len - 4))" "$((pos + 12))"
    pos=$((pos + 8 + len))
  done
}
# Does a DER certificate inside the SourceStamp block of $1 hash to $2? (apksigner cannot verify stamps.)
stamp_cert_matches() {
  local f="$1" want="$2" len off hex i l
  read -r _ len off < <(sigblock_ids "$f" | grep -E '^(6dff800d|2b09189e) ') || return 1
  hex="$(od -An -tx1 -v -j "${off}" -N "${len}" "$f" | tr -d ' \n')"
  for ((i = 0; i < ${#hex} - 8; i += 2)); do
    [[ "${hex:i:4}" == 3082 ]] || continue
    l=$(( 16#${hex:i+4:4} + 4 ))
    [[ "$(dd if="$f" bs=1 skip=$((off + i / 2)) count=${l} 2>/dev/null | sha256sum | cut -c1-64)" == "${want}" ]] && return 0
  done
  return 1
}
# Qualify short base-image names (podman refuses them without unqualified-search registries).
qualify_from() {
  sed -i -E 's#^(FROM[[:space:]]+(--platform=[^[:space:]]+[[:space:]]+)?)([a-z0-9_-]+(/[a-z0-9._-]+)?[:@])#\1docker.io/\3#' "$1"
}
# bullseye(-security) left the live mirrors after LTS (apt 404): pin that apt script to a snapshot.
snap_deps() {
  local t; t="$(mktemp -p "$(dirname "$1")")"
  { head -n1 "$1"; printf '%s\n' "sed -i -E 's#https?://(deb|security)\\.debian\\.org/(debian(-security)?)#http://snapshot.debian.org/archive/\\2/${DEB_SNAP}#' /etc/apt/sources.list" "echo 'Acquire::Check-Valid-Until \"false\";' > /etc/apt/apt.conf.d/99ws-snapshot"; tail -n +2 "$1"; } > "$t" && cat "$t" > "$1" && rm -f "$t"
  ws_info "apt sources pinned to snapshot.debian.org ${DEB_SNAP}: ${1##*/}"
}
wsc() { ws_ctr run --rm -v "${WS_WORKDIR}:/w" -w /w "$WS_CONTAINER" sh -c "$@"; }
# cfetch URL PATH [SHA256]: download (wget) inside the container into <workspace>/PATH; a mismatch is no verdict.
cfetch() {
  wsc 'wget -q --tries=3 --timeout=120 -O "/w/$2.part" "$1" && mv -f "/w/$2.part" "/w/$2"' sh "$1" "$2" \
    || ws_no_verdict "download failed: $1"
  [[ -z "${3:-}" || "$(ws_sha256 "${WS_WORKDIR}/$2")" == "$3" ]] || ws_no_verdict "sha256 mismatch for $1 (expected $3)"
}

# ---- Official APK ----------------------------------------------------------------
fetch_official() {
  local name="BlockstreamGreen-v${VERSION}-${FLAVOR}-release.apk" want
  ws_section "DOWNLOAD (GitHub release release_${VERSION})"
  cfetch "${RELEASES}/release_${VERSION}/SHA256SUMS.asc" official/SHA256SUMS.asc
  want="$(awk -v n="$name" '$2 == n || $2 == "./" n {print $1; exit}' "${OFF_DIR}/SHA256SUMS.asc")"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "SHA256SUMS.asc of release_${VERSION} lists no ${name}"
  cfetch "${RELEASES}/release_${VERSION}/${name}" "official/${name}" "$want"
  ws_ok "${name} matches SHA256SUMS.asc (${want}); its PGP signature is not checked."
  OFF_NAME="$name"
}

inspect_official() {
  local d="$1" n="$2" out ids
  out="$(ws_ctr run --rm -v "${d}:/apk:ro" "$WS_CONTAINER" sh -c '
    f="/apk/$1"
    if apktool d -f -s -o /tmp/dec "$f" >/dev/null 2>&1; then
      printf "pkg=%s\n" "$(grep -o "package=\"[^\"]*\"" /tmp/dec/AndroidManifest.xml | head -1 | cut -d\" -f2)"
      tr -d "\047" < /tmp/dec/apktool.yml | sed -n "s/^ *versionCode: *\([0-9]*\) *$/vcode=\1/p; s/^ *versionName: *\(.*\)$/vname=\1/p"
    fi
    if apksigner verify --print-certs "$f" > /tmp/v 2>&1; then echo "verify=ok"; else echo "verify=FAIL"; fi
    grep -m1 "Signer #1 certificate SHA-256" /tmp/v || true
    zipinfo -1 "$f" | grep -E "^(stamp-cert-sha256|META-INF/GOOGPLAY\.[^/]*)$" || true
    printf "stamphex=%s\n" "$(unzip -p "$f" stamp-cert-sha256 2>/dev/null | od -An -tx1 -v | tr -d " \n")"
  ' sh "$n")" || ws_no_verdict "could not read the official APK (container exit $?)"
  PKG="$(sed -n 's/^pkg=//p' <<< "$out" | head -1)"
  VNAME="$(sed -n 's/^vname=//p' <<< "$out" | head -1)"
  VCODE="$(sed -n 's/^vcode=//p' <<< "$out" | head -1)"
  SIGNER="$(sed -n 's/.*Signer #1 certificate SHA-256 digest: *//p' <<< "$out" | tr -d ': ' | tr 'A-F' 'a-f')"
  grep -qx 'stamp-cert-sha256' <<< "$out" && STAMP_ENTRY=true
  GOOGPLAY="$(grep -c '^META-INF/GOOGPLAY' <<< "$out" || true)"
  STAMP_HEX="$(sed -n 's/^stamphex=//p' <<< "$out")"
  [[ "$PKG" == "$APP_ID" ]] || ws_invalid "APK package '${PKG:-unreadable}' is not ${APP_ID}"
  grep -qx 'verify=ok' <<< "$out" || ws_invalid "the official APK fails apksigner verify: not a validly signed release"
  ids="$(sigblock_ids "${d}/${n}")"
  FROSTING="$(awk '$1 == "2146444e" {print $2}' <<< "$ids")"
  grep -qE '^(6dff800d|2b09189e) ' <<< "$ids" && STAMP_BLOCK=true
  local play=false
  [[ -n "$FROSTING" || "$GOOGPLAY" -gt 0 || "$STAMP_ENTRY" == true || "$STAMP_BLOCK" == true ]] && play=true
  if [[ "$SIGNER" == "$FDROID_SIGNER" ]]; then
    ws_invalid "This is the F-Droid build (F-Droid signer); verify it with greenfdroid_build.sh"
  elif [[ "$SIGNER" != "$BLOCKSTREAM_SIGNER" ]]; then
    ws_invalid "signer '${SIGNER:-none}' is not Blockstream's (${BLOCKSTREAM_SIGNER}): not an official Green release"
  elif [[ "$play" == true ]]; then ARTIFACT_KIND="google-play"; KIND_WHY="Blockstream signer with Play material"
  else ARTIFACT_KIND="github-release"; KIND_WHY="Blockstream signer, no Play material"; fi
  ws_info "Package ${PKG}, versionName ${VNAME:-?}, versionCode ${VCODE:-?}, signer ${SIGNER:-none}"
  ws_info "Artifact kind: ${ARTIFACT_KIND} (${KIND_WHY}; frosting block: ${FROSTING:-absent}, SourceStamp block: ${STAMP_BLOCK}, stamp-cert-sha256: ${STAMP_ENTRY}, GOOGPLAY entries: ${GOOGPLAY})"
}

# ---- Phase 1: GDK ----------------------------------------------------------------
build_gdk() {
  local f="${APP}/gdk/fetch_android_binaries.sh" sha a
  [[ -f "$f" ]] || ws_no_verdict "release_${VERSION} has no gdk/fetch_android_binaries.sh; this script does not know how its GDK is built"
  GDK_TAG="$(sed -n 's/^TAGNAME="\([^"]*\)".*/\1/p' "$f" | head -1)"
  sha="$(sed -n 's/^SHA256="\([0-9a-f]\{64\}\)".*/\1/p' "$f" | head -1)"
  [[ "$GDK_TAG" =~ ^[A-Za-z0-9._-]+$ && -n "$sha" ]] || ws_no_verdict "could not read TAGNAME and SHA256 from gdk/fetch_android_binaries.sh"
  ws_section "PHASE 1: GDK ${GDK_TAG} FROM SOURCE"
  ws_git_checkout "$WS_CONTAINER" "$GDK_REPO_URL" "$GDK_TAG" "$GDK"
  mkdir -p "${GDK}/downloads"  # the Dockerfile COPYs it
  qualify_from "${GDK}/docker/android/Dockerfile"
  ! grep -q '^FROM .*debian:bullseye' "${GDK}/docker/android/Dockerfile" || [[ ! -f "${GDK}/docker/android/install_deps.sh" ]] \
    || snap_deps "${GDK}/docker/android/install_deps.sh"
  ws_info "Building the GDK image (openssl, boost, tor, libwally, Rust for 4 ABIs; slow)..."
  ws_track_image "$GDK_IMG"
  ws_ctr build -t "$GDK_IMG" -f "${GDK}/docker/android/Dockerfile" "$GDK" \
    || ws_no_verdict "GDK image build failed (network, apt or registry?); see the output above"
  for a in armeabi-v7a arm64-v8a; do
    ws_info "Building GDK for ${a}..."
    mkdir -p "${WS_WORKDIR}/gdk_built/${a}"
    ws_ctr run --rm -v "${GDK}:/root/gdk" -v "${WS_WORKDIR}/gdk_built/${a}:/output" "$GDK_IMG" \
      bash -c "./tools/build.sh --ndk ${a} --buildtype release --no-deps-rebuild --external-deps-dir /prebuild/android-${a} --install /output" || ws_no_verdict "GDK build for ${a} failed; no verdict on the app"
  done
  ws_info "Official GDK tarball ${GDK_TAG} (sha256 from gdk/fetch_android_binaries.sh)..."
  mkdir -p "${WS_WORKDIR}/gdk_official"
  cfetch "https://github.com/Blockstream/gdk/releases/download/${GDK_TAG}/gdk-${GDK_TAG}.tar.gz" gdk_official/gdk.tar.gz "$sha"
  wsc 'cd /w/gdk_official && tar xzf gdk.tar.gz && rm gdk.tar.gz'
  # One line per file: IDENTICAL|DIFFERS|MISSING <path> official=<sha256|MISSING> built=<sha256|MISSING>. A read error stops (no verdict).
  wsc '
    set -e
    o="/w/gdk_official/gdk-$1" b=/w/gdk_built
    [ -d "$o" ] || exit 4
    h() { if [ -e "$1" ] || [ -L "$1" ]; then x="$(sha256sum "$1")" || exit 4; echo "${x%% *}"; else echo MISSING; fi; }
    one() { ho="$(h "$1")" || exit 4; hb="$(h "$2")" || exit 4; if [ "$ho" = MISSING ] || [ "$hb" = MISSING ]; then s=MISSING; elif [ "$ho" = "$hb" ]; then s=IDENTICAL; else s=DIFFERS; fi; echo "$s $3 official=$ho built=$hb"; }
    for a in armeabi-v7a arm64-v8a; do
      : > /tmp/l
      [ ! -d "$o/lib/$a" ] || (cd "$o/lib/$a" && find . \( -type f -o -type l \)) >> /tmp/l || exit 4
      [ ! -d "$b/$a/lib/$a" ] || (cd "$b/$a/lib/$a" && find . \( -type f -o -type l \)) >> /tmp/l || exit 4
      [ -s /tmp/l ] || echo "./(no files)" > /tmp/l
      sort -u /tmp/l > /tmp/ls
      while read -r q; do one "$o/lib/$a/$q" "$b/$a/lib/$a/$q" "lib/$a/${q#./}"; done < /tmp/ls
    done
    for j in share/java/com/blockstream/green_gdk/GDK.java share/java/com/blockstream/libwally/Wally.java; do one "$o/$j" "$b/arm64-v8a/$j" "$j"; done
  ' sh "$GDK_TAG" > "${WS_WORKDIR}/diff_gdk_binaries.txt" || ws_no_verdict "GDK comparison could not read the official or built tree (container exit $?)"
  grep -q . "${WS_WORKDIR}/diff_gdk_binaries.txt" || ws_no_verdict "GDK comparison report is empty"
  if ! grep -qv '^IDENTICAL ' "${WS_WORKDIR}/diff_gdk_binaries.txt"; then
    GDK_VERDICT="reproducible"
  else
    GDK_VERDICT="not_reproducible"
  fi
  ws_info "GDK files, sha256 official vs from source (${WS_WORKDIR}/diff_gdk_binaries.txt):"
  sed 's/^/  /' "${WS_WORKDIR}/diff_gdk_binaries.txt"
  ws_info "GDK binary verdict: ${GDK_VERDICT}"
  ws_info "Placing the from-source GDK into the app tree..."
  wsc '
    for a in armeabi-v7a arm64-v8a; do mkdir -p "/w/app/gdk/src/main/jniLibs/$a" && cp /w/gdk_built/$a/lib/$a/*.so "/w/app/gdk/src/main/jniLibs/$a/" || exit 1; done
    j=/w/gdk_built/arm64-v8a/share/java/com/blockstream d=/w/app/gdk/src/main/java/com/blockstream
    mkdir -p "$d/green_gdk" "$d/libwally" && cp "$j/green_gdk/GDK.java" "$d/green_gdk/" && cp "$j/libwally/Wally.java" "$d/libwally/"'
}

# C11: committed build tools. Every gradle-wrapper.jar (the build runs gradle/wrapper's; the image build runs
# contrib's) must be a known Gradle wrapper before any of them runs: Gradle's pinned list, else the
# services.gradle.org checksum of the version its gradle-wrapper.properties names. Unknown or unchecked: no verdict.
check_wrappers() {
  local out p h v
  out="$(wsc '
    set -e
    find /w/app -name gradle-wrapper.jar -not -path "*/.git/*" > /tmp/j0 || exit 4
    sort /tmp/j0 > /tmp/j
    [ -s /tmp/j ] || exit 0
    wget -q --tries=3 --timeout=60 -O /tmp/wc.json "$1" || exit 5
    while read -r j; do
      x="$(sha256sum "$j")" || exit 4; h="${x%% *}"
      v="$(grep -B1 "\"checksum\": *\"$h\"" /tmp/wc.json | sed -n "s/.*\"version\": *\"\([^\"]*\)\".*/\1/p" | head -n1)"
      if [ -z "$v" ]; then
        d="$(sed -n "s#^distributionUrl=.*/gradle-\([0-9][0-9A-Za-z.-]*\)-\(bin\|all\)\.zip.*#\1#p" "$(dirname "$j")/gradle-wrapper.properties" 2>/dev/null | head -n1)"
        if [ -n "$d" ] && w="$(wget -q --tries=3 --timeout=60 -O - "https://services.gradle.org/distributions/gradle-$d-wrapper.jar.sha256")"; then
          [ "$(printf %s "$w" | tr -d " \n")" != "$h" ] || v="$d"
        elif [ -n "$d" ]; then exit 5; fi
      fi
      if [ -n "$v" ]; then v="gradle-$v"; else v=UNKNOWN; fi
      echo "${j#/w/app/} $h $v"
    done < /tmp/j' sh "$WRAPPER_LIST")" \
    || ws_no_verdict "gradle-wrapper.jar could not be checked (exit $?: 5 = checksum list unreachable); not running it"
  WRAPPERS="$(sed '/^$/d' <<< "$out")"
  # Every wrapper script that runs (gradlew: the build; contrib/gradlew: the image build) needs its checked jar.
  for p in gradlew contrib/gradlew; do
    [[ ! -e "${APP}/${p}" ]] || grep -q "^${p%gradlew}gradle/wrapper/gradle-wrapper.jar [0-9a-f]\{64\} gradle-" <<< "$WRAPPERS" \
      || ws_no_verdict "${p} exists but its gradle/wrapper/gradle-wrapper.jar was not verified; not running it"
  done
  while read -r p h v; do
    [[ -n "$p" ]] || continue
    [[ "$v" != UNKNOWN ]] || ws_no_verdict "${p} (sha256 ${h}) is not a known Gradle wrapper; not running it"
    ws_ok "${p}: ${v} wrapper (${h})"
  done <<< "$WRAPPERS"
  WRAPPERS="${WRAPPERS:-none committed}"
}

# ---- Phase 2: app ----------------------------------------------------------------
# 5.8.0+: the release build compiles GREENLIGHT_CERT/GREENLIGHT_KEY (base64 PEM) into BuildConfig;
# copy exactly one of each from the official dex. This script never prints them (the Gradle log is upstream's).
greenlight_from_apk() {
  GREENLIGHT_CERT="" GREENLIGHT_KEY=""
  local out nc nk r=0
  grep -rq --include='*.kts' 'GREENLIGHT_CERT' "$APP" || r=$?
  [[ "$r" -le 1 ]] || ws_no_verdict "could not search the build files for GREENLIGHT_CERT (grep exit ${r})"
  if [[ "$r" -eq 1 ]]; then GL_NOTE="no Greenlight credentials in this release's build files"; return 0; fi
  out="$(ws_ctr run --rm -v "${OFF_DIR}:/apk:ro" "$WS_CONTAINER" sh -c '
    set -e
    unzip -Z1 "/apk/$1" > /tmp/z
    grep "^classes[0-9]*\.dex$" /tmp/z > /tmp/dx
    : > /tmp/s
    while read -r d; do
      unzip -p "/apk/$1" "$d" > /tmp/d
      grep -a -o "LS0tLS1CRUdJTi[A-Za-z0-9+/=]*" /tmp/d >> /tmp/s || [ $? -eq 1 ]
    done < /tmp/dx
    sort -u /tmp/s | while read -r s; do
      h="$(printf %s "$s" | base64 -d 2>/dev/null | head -n1 | tr -d "\r")"
      case "$h" in "-----BEGIN CERTIFICATE-----") echo "CERT $s" ;; "-----BEGIN "*"PRIVATE KEY-----") echo "KEY $s" ;; esac
    done' sh "$OFF_NAME")" || ws_no_verdict "could not read the official dex for the Greenlight values (scan failed)"
  nc="$(grep -c '^CERT ' <<< "$out" || true)"; nk="$(grep -c '^KEY ' <<< "$out" || true)"
  if [[ "$nc" -eq 1 && "$nk" -eq 1 ]]; then
    GREENLIGHT_CERT="$(sed -n 's/^CERT //p' <<< "$out")"; GREENLIGHT_KEY="$(sed -n 's/^KEY //p' <<< "$out")"
    GL_NOTE="Greenlight certificate (${#GREENLIGHT_CERT} chars) and key (${#GREENLIGHT_KEY} chars) copied from the official APK's dex into GREENLIGHT_CERT/GREENLIGHT_KEY"
  else
    # Upstream CI fails without both, so a release holding neither is not an expected case.
    ws_no_verdict "official dex holds ${nc} Greenlight certificate(s) and ${nk} key(s); this release's build expects one each"
  fi
  ws_info "Greenlight: ${GL_NOTE}."
}

build_app() {
  ws_section "PHASE 2: APP IMAGE (upstream contrib/Dockerfile)"
  qualify_from "${APP}/contrib/Dockerfile"
  [[ ! -f "${APP}/contrib/bullseye_deps.sh" ]] || snap_deps "${APP}/contrib/bullseye_deps.sh"
  ws_track_image "$APP_IMG"
  ws_ctr build -t "$APP_IMG" -f "${APP}/contrib/Dockerfile" "${APP}/contrib" \
    || ws_no_verdict "App image build failed (network, apt or registry?); see the output above"
  greenlight_from_apk
  ws_section "PHASE 2: BUILD ${TASK} (Gradle home in the workspace)"
  mkdir -p "${WS_WORKDIR}/gradle-home"
  local n="ws-green-${WS_RUN_ID}-build" log="${WS_WORKDIR}/build.log" rcf="${WS_WORKDIR}/build.rc" rc kind apks
  ws_track_container "$n"
  export GREENLIGHT_CERT GREENLIGHT_KEY
  { ws_ctr run --rm --name "$n" --entrypoint /bin/bash -v "${APP}:/ga" -v "${WS_WORKDIR}/gradle-home:/gh" \
      -e GRADLE_USER_HOME=/gh -e GREENLIGHT_CERT -e GREENLIGHT_KEY "$APP_IMG" -c '
      set -euo pipefail
      cd /ga
      [ ! -f /root/.gradle/gradle.properties ] || cp /root/.gradle/gradle.properties /gh/gradle.properties
      if grep -qs "task(\"useBlockstreamKeys\")" build.gradle.kts; then ./gradlew --no-daemon useBlockstreamKeys; fi
      ./gradlew --no-daemon -x test "$1"' bash "$TASK" 2>&1 && rc=0 || rc=$?
    echo "$rc" > "$rcf"; } < /dev/null | tee "$log" || ws_no_verdict "the build log could not be written: ${log}"
  unset GREENLIGHT_CERT GREENLIGHT_KEY
  rc="$(cat "$rcf" 2>/dev/null || echo 90)"
  if [[ "$rc" -ne 0 ]]; then
    [[ "$rc" -eq 1 ]] || ws_no_verdict "Build container exited ${rc} (runtime, kill or memory). Log: ${log}"
    kind="$(ws_gradle_failure_kind "$log")"
    [[ "$kind" == source ]] || ws_no_verdict "Build stopped (exit ${rc}, ${kind}); not a source error. Log: ${log}"
    ws_error "Gradle reports a source error at release_${VERSION} (exit ${rc})."
    ws_write_yaml ftbfs "Green ${VERSION}: ${TASK} failed at release_${VERSION} (${COMMIT}) with a compiler or resource error; log: build.log in the workspace." "${HASHES[@]}"
    signatures
    ws_results_block "$APP_ID" "$SIGNER" "${VNAME:-$VERSION}" "${VCODE:-N/A}" ftbfs "$APP_HASH" "$COMMIT" \
      "$(grep -m5 -E '^e: |error:|AAPT: error' "$log" | cut -c1-300 | sed 's/LS0tLS1[A-Za-z0-9+/=]*/[redacted]/g' || true)"$'\n\n'"${SIG_TEXT}"
    exit 1
  fi
  local found
  found="$(find "${APP}/androidApp/build/outputs/apk/${FLAVOR}/release" -maxdepth 1 -name '*.apk')" \
    || ws_no_verdict "could not list androidApp/build/outputs/apk/${FLAVOR}/release"
  mapfile -t apks < <(sed '/^$/d' <<< "$found")
  [[ ${#apks[@]} -eq 1 ]] || ws_no_verdict "Expected one APK in androidApp/build/outputs/apk/${FLAVOR}/release, found ${#apks[@]}"
  BUILT_APK="${apks[0]}"
  ws_ok "Built APK: ${BUILT_APK}"
  SKIPS="$(grep -cw 'SKIP' "$log" || true)"  # F3: upstream steps that skip themselves (Gradle's SKIPPED not counted)
  ws_info "Build log lines with the word SKIP: ${SKIPS}"
}

build_lock() {
  ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
  local rc=0 n=0 s="${WS_WORKDIR}/bl-staging/build-lock.json"
  local links
  bl() { ws_ctr run --rm -e HOME=/tmp -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/w/app \
    -v "${WS_WORKDIR}:/w" -w /w --entrypoint "$1" "$APP_IMG" "${@:2}"; }
  if bl curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
     && [[ "$(ws_sha256 "${WS_WORKDIR}/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then
    # Staged first: ABS uploads any build-lock/build-lock.json in its build dir.
    bl bash /w/ws-buildlock.sh --out /w/bl-staging --gradle-home /w/gradle-home --src /w/app \
      --app-id "$APP_ID" --version "$VERSION" --platform android --commit "$COMMIT" > "${WS_WORKDIR}/build-lock.log" 2>&1 || rc=$?
    n="$(grep -o '"ecosystem": *"gradle"' "$s" 2>/dev/null | wc -l || true)"
    links="$(find "${WS_WORKDIR}/bl-staging" -type l -print -quit 2>/dev/null)" || links="find failed"
    if [[ "$rc" -eq 0 && "${n:-0}" -gt 0 && -f "$s" && ! -L "$s" && -z "$links" ]] \
       && mv -T "${WS_WORKDIR}/bl-staging" "${WS_WORKDIR}/build-lock"; then
      BUILD_LOCK_FILE="${WS_WORKDIR}/build-lock/build-lock.json"
      ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (${n} Gradle artifacts, sha256 $(ws_sha256 "$BUILD_LOCK_FILE"))"
    else
      ws_warn "No usable build-lock.json (exit ${rc}, ${n:-0} Gradle artifacts; see ${WS_WORKDIR}/build-lock.log)."
    fi
  else
    ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."
  fi
  rm -rf -- "${WS_WORKDIR}/bl-staging" "${WS_WORKDIR}/ws-buildlock.sh" 2>/dev/null || ws_warn "Could not remove the build-lock staging files; left in the workspace."
}

# ---- Compare ---------------------------------------------------------------------
compare() {
  ws_section "COMPARE (official ${ARTIFACT_KIND} APK vs rebuilt)"
  local b="${BUILT_APK#"${WS_WORKDIR}"/}" o="official/${OFF_NAME}" line md
  # Every step must finish; diff exit 0/1 only (2 = trouble). Anything else: no verdict.
  wsc '
    set -e
    rm -rf cmp; mkdir cmp; cd cmp
    for x in "official:$1" "built:$2"; do unzip -qq "/w/${x#*:}" -d "${x%%:*}" || exit 3; done
    r=0; diff -qr official built > files.diff || r=$?; [ "$r" -le 1 ] || exit 4
    apktool d -f --no-src -o official-dec "/w/$1" >/dev/null 2>&1 || exit 5
    apktool d -f --no-src -o built-dec "/w/$2" >/dev/null 2>&1 || exit 5
    for d in official-dec built-dec; do [ -f "$d/AndroidManifest.xml" ] && [ -d "$d/res" ] || exit 6; done
    r=0; diff -u official-dec/AndroidManifest.xml built-dec/AndroidManifest.xml > manifest.diff || r=$?; [ "$r" -le 1 ] || exit 4
    r=0; diff -r official-dec/res built-dec/res > res_decoded.diff || r=$?; [ "$r" -le 1 ] || exit 4
    if [ -f built/stamp-cert-sha256 ]; then echo present > stamp_built; else echo absent > stamp_built; fi
  ' sh "$o" "$b" || ws_no_verdict "APK comparison did not complete (exit $?: 3 unzip, 4 diff, 5 apktool, 6 decoded output missing)"
  md="$(grep -E '^[+-]' "${WS_WORKDIR}/cmp/manifest.diff" | grep -vE '^(\+\+\+|---)' || true)"
  MANIFEST_LINES="$(grep -c . <<< "$md" || true)"
  # Play-only: the official manifest holds exactly one Play derived.apk.id meta-data, as a direct child of
  # <application> (same indent as its first <activity>), the built one none, and with that line removed both are identical.
  local om="${WS_WORKDIR}/cmp/official-dec/AndroidManifest.xml" bm="${WS_WORKDIR}/cmp/built-dec/AndroidManifest.xml"
  local re='^([[:space:]]*)<meta-data android:name="com\.android\.vending\.derived\.apk\.id" android:value="[0-9]+"/>$' ml ai
  if [[ "$MANIFEST_LINES" -gt 0 && "$(grep -cE "$re" "$om" || true)" -eq 1 && "$(grep -cE "$re" "$bm" || true)" -eq 0 ]]; then
    ml="$(grep -E "$re" "$om")"; ai="$(grep -m1 -E '^[[:space:]]*<activity( |>)' "$om" || true)"
    if [[ -n "$ai" && "${ml%%<*}" == "${ai%%<*}" ]] && grep -vE "$re" "$om" | cmp -s - "$bm"; then MANIFEST_PLAY_ONLY=true; fi
  fi
  RES_LINES="$(wc -l < "${WS_WORKDIR}/cmp/res_decoded.diff" | tr -d ' ')"
  if [[ "$STAMP_ENTRY" == true && "$STAMP_HEX" == "$PLAY_STAMP_CERT" && "$STAMP_BLOCK" == true ]] \
     && stamp_cert_matches "${OFF_DIR}/${OFF_NAME}" "$STAMP_HEX"; then STAMP_DIGEST_MATCH=true; fi  # digest match, not a cryptographic stamp check
  # Root META-INF signing files only, official side only (meta-inf-filter-scope.md).
  local sign='([^/]*\.(SF|RSA|DSA|EC)|MANIFEST\.MF)'
  # C11: a from-source GDK that differs from the official tarball counts, whatever the APK shows.
  [[ "$GDK_VERDICT" == reproducible ]] || UNACCEPTED+=("GDK ${GDK_TAG}: from-source binaries differ from the official tarball (${WS_WORKDIR}/diff_gdk_binaries.txt)")
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if [[ "$line" =~ ^Only\ in\ official/META-INF:\ ${sign}$ && ( "$line" != *GOOGPLAY.* || "$ARTIFACT_KIND" == google-play ) ]]; then ACCEPTED+=("$line (signing file; local build unsigned)")
    elif [[ "$line" == "Files official/resources.arsc and built/resources.arsc differ" && "$RES_LINES" -eq 0 ]]; then
      ACCEPTED+=("$line (decoded res/ identical)")
    elif [[ "$line" == "Files official/AndroidManifest.xml and built/AndroidManifest.xml differ" && "$ARTIFACT_KIND" == google-play && "$MANIFEST_PLAY_ONLY" == true ]]; then
      ACCEPTED+=("$line (decoded: only Play's com.android.vending.derived.apk.id meta-data removed, ${MANIFEST_LINES} line(s))")
    elif [[ "$line" == "Only in official: stamp-cert-sha256" && "$ARTIFACT_KIND" == google-play && "$STAMP_DIGEST_MATCH" == true ]]; then
      ACCEPTED+=("$line (Google Play SourceStamp; its certificate digest matches Play's stamp signer)")
    else UNACCEPTED+=("$line"); fi
  done < "${WS_WORKDIR}/cmp/files.diff"
  printf '%s\n' "${UNACCEPTED[@]}" | sed '/^$/d' > "${WS_WORKDIR}/diff_apk_unaccepted.txt"
  ws_info "files.diff: $(grep -c . "${WS_WORKDIR}/cmp/files.diff" || true) line(s); accepted ${#ACCEPTED[@]}, counted ${#UNACCEPTED[@]}"
  ws_info "Decoded AndroidManifest.xml diff lines: ${MANIFEST_LINES}; decoded res/ diff lines: ${RES_LINES}; SourceStamp certificate digest match: ${STAMP_DIGEST_MATCH} (built: $(cat "${WS_WORKDIR}/cmp/stamp_built"))"
  ws_diff_preview "${WS_WORKDIR}/diff_apk_unaccepted.txt"
}

signatures() {
  local out t c
  out="$(ws_ctr run --rm -e HOME=/tmp -v "${APP}:/ga:ro" -w /ga "$WS_CONTAINER" sh -c '
    git config --global --add safe.directory /ga
    echo "== tag"; git tag -v "$1" 2>&1 || true
    echo "== commit"; git verify-commit HEAD 2>&1 || true' sh "release_${VERSION}" 2>&1)" || true
  sig_status() {
    if grep -q 'Good signature' <<< "$1"; then echo "good signature ($(grep -oE 'key [0-9A-F]{16,}' <<< "$1" | head -1 || true))"
    elif grep -qE "Can't check signature|No public key|cannot run gpg|gpg failed" <<< "$1"; then echo "signed, not checked (no key or gpg in the container)"
    else echo "no signature"; fi
  }
  t="$(sed -n '/^== tag/,/^== commit/p' <<< "$out")"; c="$(sed -n '/^== commit/,$p' <<< "$out")"
  SIG_TEXT="Tag: release_${VERSION} (${TAG_TYPE})"
  [[ "$TAG_TYPE" != annotated ]] || SIG_TEXT+=$'\n'"Tag signature: $(sig_status "$t")"
  SIG_TEXT+=$'\n'"Commit ${COMMIT} signature: $(sig_status "$c")"
}

# ---- Main ------------------------------------------------------------------------
if [[ -n "$APK_IN" ]]; then
  IN_HASH="$(ws_sha256 "$APK_IN")"
  inspect_official "$(dirname "$APK_IN")" "$(basename "$APK_IN")"
  [[ -n "$VNAME" || -n "$VERSION" ]] || ws_invalid "could not read versionName from the APK; pass --version"
  [[ -z "$VERSION" || -z "$VNAME" || "$VERSION" == "$VNAME" ]] || ws_invalid "--version ${VERSION} does not match the APK's versionName ${VNAME}"
  VERSION="${VERSION:-$VNAME}"
  [[ "$VERSION" =~ ^[0-9][0-9A-Za-z._-]*$ ]] || ws_invalid "unsafe versionName in the APK: ${VERSION}"
  ws_workspace greenandroid "$VERSION" "$ARCH"
  OFF_DIR="${WS_WORKDIR}/official"; mkdir -p "$OFF_DIR"
  OFF_NAME="official.apk"; cp -- "$APK_IN" "${OFF_DIR}/${OFF_NAME}"
  [[ "$(ws_sha256 "${OFF_DIR}/${OFF_NAME}")" == "$IN_HASH" ]] || ws_no_verdict "the --binary file changed while it was read or copied"
else
  ws_workspace greenandroid "$VERSION" "$ARCH"
  OFF_DIR="${WS_WORKDIR}/official"; mkdir -p "$OFF_DIR"
  fetch_official
  inspect_official "$OFF_DIR" "$OFF_NAME"
  [[ -z "$VNAME" || "$VNAME" == "$VERSION" ]] || ws_no_verdict "downloaded APK has versionName ${VNAME}, not ${VERSION}"
fi
APP_HASH="$(ws_sha256 "${OFF_DIR}/${OFF_NAME}")"
[[ -n "$APK_IN" ]] || HASHES=("$APP_HASH")
ws_info "Official APK sha256 (appHash): ${APP_HASH}"
APP="${WS_WORKDIR}/app" GDK="${WS_WORKDIR}/gdk"

ws_section "SOURCE release_${VERSION}"
ws_git_checkout "$WS_CONTAINER" "$REPO_URL" "release_${VERSION}" "$APP"
COMMIT="$WS_COMMIT" TAG_TYPE="$WS_TAG_TYPE"
check_wrappers
build_gdk
build_app
build_lock
compare
signatures

BUILT_HASH="$(ws_sha256 "$BUILT_APK")"
if [[ ${#UNACCEPTED[@]} -eq 0 ]]; then VERDICT="reproducible"; EXIT=0; else VERDICT="not_reproducible"; EXIT=1; fi
acc="$(printf '  - %s\n' "${ACCEPTED[@]}" | sed '/^  - $/d')"
NOTES="Rebuilt ${APP_ID} ${VERSION} (${FLAVOR}) from release_${VERSION} (${COMMIT}) with upstream contrib/Dockerfile and GDK ${GDK_TAG} compiled from source.
Official artifact kind: ${ARTIFACT_KIND} (${KIND_WHY}). Official ${APP_HASH}; built ${BUILT_HASH}.
GDK binaries vs the official GDK tarball: ${GDK_VERDICT}. Greenlight: ${GL_NOTE}.
gradle-wrapper.jar: ${WRAPPERS//$'\n'/; }. Build log lines with SKIP: ${SKIPS}.
Not covered (C11): ${C11_GAP}.
GDK: image rebuilt from docker/android/Dockerfile (not CI's pinned image), CI's build.sh flags (deps from source in /prebuild).
Build differs from upstream CI: image rebuilt from contrib/Dockerfile (not CI's published image), unsigned, --no-daemon, -x test, CI unset, Gradle home in the workspace.
Differences counted: ${#UNACCEPTED[@]}. Accepted (${#ACCEPTED[@]}):
${acc:-  - none}"
ws_write_yaml "$VERDICT" "$NOTES" "${HASHES[@]}"

DIFF_TEXT="$(head -n 5 "${WS_WORKDIR}/diff_apk_unaccepted.txt")"
n="$(grep -c . "${WS_WORKDIR}/diff_apk_unaccepted.txt" || true)"
[[ "$n" -le 5 ]] || DIFF_TEXT+=$'\n'"... (${n} counted differences; full list: ${WS_WORKDIR}/diff_apk_unaccepted.txt)"
[[ "$n" -gt 0 ]] || DIFF_TEXT="(no counted differences; ${#ACCEPTED[@]} accepted, listed below)"
DIFF_TEXT+=$'\n\n'"${SIG_TEXT}"
echo
ws_results_block "$APP_ID" "${SIGNER:-none}" "${VNAME:-$VERSION}" "${VCODE:-N/A}" "$VERDICT" "$APP_HASH" "$COMMIT" "$DIFF_TEXT"
echo
echo "Hashes: publish appHash (the official APK as given/downloaded); builtHash is our rebuild, for comparison only."
echo "builtHash:        ${BUILT_HASH}"
echo "artifactKind:     ${ARTIFACT_KIND} (${KIND_WHY})"
echo "gdkTag:           ${GDK_TAG}"
echo "gdkBinaryVerdict: ${GDK_VERDICT} (full diff: ${WS_WORKDIR}/diff_gdk_binaries.txt)"
echo "greenlight:       ${GL_NOTE}"
echo "gradleWrappers:   ${WRAPPERS//$'\n'/$'\n'                  }"
echo "skipLines:        ${SKIPS} (build log lines with the word SKIP)"
echo "notCovered:       ${C11_GAP}"
echo "accepted:         ${#ACCEPTED[@]} difference(s)"
for x in "${ACCEPTED[@]:0:5}"; do echo "  $x"; done
echo "workspace:        ${WS_WORKDIR}"
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
exit "$EXIT"
