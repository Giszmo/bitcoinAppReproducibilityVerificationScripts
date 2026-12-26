#!/usr/bin/env bash
# nunchukandroid-v0.6.0_build.sh - reproducible-build check of Nunchuk Android
# Version:          v0.6.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-25
# Project:          https://github.com/nunchuk-io/nunchuk-android
# App ID:           io.nunchuk.android
# License: MIT. Changelog: script-notes/android/io.nunchuk.android/changelog.md
#
# Steps: read the official file(s), or with --version only download the universal APK from the GitHub release;
# clone the release tag; build upstream's own reproducible-builds/Dockerfile from that checkout; run upstream's
# documented build (sources sorted with disorderfs); render the APKs with bundletool; compare file by file;
# write COMPARISON_RESULTS.yaml beside this script. Only this script and its library run on the host.
#
# Three kinds of official file, told apart by their manifest, never by their name:
#   split      Google Play splits (one, or a directory with the base APK): bundletool, device spec from the splits
#   universal  one APK for all devices, made by Google Play: bundletool --mode=universal
#   fat        a normal APK from Gradle: assembleProductionRelease.
#              NO REAL RUN YET: upstream publishes no such file, so this path is only tested with stand-ins.
#
# The device spec takes its Android version from the official base APK (minSdkVersion). bundletool makes one set
# of splits per range of Android versions, and only the set the phone got can match.
# The source tree is not changed before the build: upstream derives the Crashlytics mapping ID from the commit,
# but only in a clean checkout (2.9.6 and later). Gradle options are given on the command line instead.
#
# Accepted differences, each checked on the decoded files; every other difference counts:
#   - signature files in the root META-INF and stamp-cert-sha256 that only the official file has;
#   - res/xml/splits0.xml that only the official file has;
#   - AndroidManifest.xml: same decoded text, or only meta-data that Google Play adds; same SDK and app versions;
#   - resources.arsc: same decoded res/, or only the Crashlytics mapping ID differs.
# The prebuilt native library comes from Nunchuk itself (JitPack). It is listed with its sha256, not rebuilt (#1034).
# Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict. A network, download or tool
# failure gives no verdict (#1036); ftbfs needs a compiler or resource error in the Gradle log.
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. This is not a
# security audit. Use only where authorized and lawful.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.6.0"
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

APP_ID="io.nunchuk.android"
REPO_URL="https://github.com/nunchuk-io/nunchuk-android.git"
RELEASES="https://github.com/nunchuk-io/nunchuk-android/releases/download"
KNOWN_SIGNER="79b1cd71de5f19c6236d4e3ef134b5b691cf051a138944bda01b640b3e9b1d42"   # Google Play and GitHub files
TOOLS_IMG="docker.io/walletscrutiny/android:5@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.2/apktool_3.0.2.jar"
APKTOOL_SHA256="eee4669a704a14e0623407e6701b0b91887e61e1e4049cb7a82833e14ae8b5fd"
WRAPPER_LIST="https://raw.githubusercontent.com/gradle/actions/399f0d30eada823574cf687cf8871154d0fc66e5/sources/src/wrapper-validation/wrapper-checksums.json"
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"      # ws-buildlock 0.5.0
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"

nov() { ws_no_verdict "$1"; }   # says nothing about the source: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --binary <apk | directory> [options]
       $(basename "$SCRIPT_PATH") --version <v> [options]
 --binary, --apk  Official APK, one Google Play split, or a directory with the splits of one phone.
 --version        e.g. 2.9.8. With --binary: must agree with the APK. Alone: download the universal APK from
                  the GitHub release (GITHUB_TOKEN is used if set, then without it).
 --arch           ABI, if no file names one (default arm64-v8a). Must agree with the official files.
 --type           Accepted, not used: the kind of file is read from its manifest.
 --tag            Another git tag than android.<version>.
 --revision       Build this commit (40 hex digits, on a branch or tag). Alias: --revision-override.
 --cleanup        Remove the workspace at the end.
 --script-version, --help
A normal (fat) APK is supported, but that path has no real run yet.
Exit codes: 0 = reproducible, 1 = differences, ftbfs or no verdict, 2 = invalid parameters.
USAGE
}

ws_refuse_root
ws_install_traps

version_arg=""; binary_arg=""; arch_arg=""; tag_arg=""; rev_arg=""; cleanup=0
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)      ws_require_value "$1" "${2:-}"; version_arg="${2#v}"; shift 2 ;;
    --apk|--binary) ws_require_value "$1" "${2:-}"; binary_arg="$2"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; arch_arg="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; ws_info "$1 $2 accepted, not used"; shift 2 ;;
    --tag)          ws_require_value "$1" "${2:-}"; tag_arg="$2"; shift 2 ;;
    --revision|--revision-override) ws_require_value "$1" "${2:-}"; rev_arg="${2,,}"; shift 2 ;;
    --cleanup)      cleanup=1; shift ;;
    --script-version) trap - EXIT; exit 0 ;;   # the first line already names it
    -h|--help)      trap - EXIT; usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9][0-9A-Za-z._+-]*$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 2.9.8)"
[[ -z "$arch_arg" || "$arch_arg" =~ ^(arm64-v8a|armeabi-v7a|x86_64|x86)$ ]] || inv "Unknown --arch '${arch_arg}' (arm64-v8a, armeabi-v7a, x86_64 or x86)"
[[ -z "$tag_arg" || "$tag_arg" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]] || inv "Invalid --tag '${tag_arg}'"
[[ -z "$rev_arg" || "$rev_arg" =~ ^[0-9a-f]{40}$ ]] || inv "--revision needs all 40 hex digits of the commit"
[[ -z "$tag_arg" || -z "$rev_arg" ]] || inv "Use --tag or --revision, not both"
[[ -n "$binary_arg" || -n "$version_arg" ]] || { usage; inv "--binary or --version is required"; }
if [[ -n "$binary_arg" ]]; then
  [[ -f "$binary_arg" || -d "$binary_arg" ]] || inv "--binary not found: ${binary_arg}"
  binary_arg="$(readlink -f "$binary_arg")"
fi
[[ "$WS_CALLER_DIR" != *[:$'\n']* ]] || inv "The current folder's path must not contain a colon or a newline"

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine
[[ -c /dev/fuse ]] || nov "/dev/fuse is missing; upstream's build needs it for disorderfs."

# Every container is named and tracked, so the exit trap stops it if the run ends early.
CN="nunchuk-${WS_RUN_ID}"
for c in meta builtmeta tags sig wrapper dl build render cmp blget lock; do ws_track_container "${CN}-${c}"; done
# shellcheck disable=SC2046
crun() { local n="${CN}-$1"; shift; ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/tmp "$@"; }
# Long steps run in the background, so a stop ends them at once: bash defers a trap while a foreground
# command runs. bg LOG COMMAND...: output also goes to LOG; returns the command's exit code.
BG=""
bg() { local rc=0 log="$1"; shift
  { "$@" 2>&1 | tee "$log" || exit "${PIPESTATUS[0]}"; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k; for k in $(ps -o pid= --ppid "$1" 2>/dev/null); do kill_tree "$k"; done; kill "$1" 2>/dev/null; return 0; }
ws_cleanup_hook() { [[ -z "$BG" ]] || kill_tree "$BG"; return 0; }

ws_workspace nunchuk "${version_arg:-provided}"
WS="$WS_WORKDIR"
BUILD_IMG="localhost/ws-nunchuk-build:${WS_RUN_ID}"; ws_track_image "$BUILD_IMG"
mkdir -p "${WS}/ctx" "${WS}/official" "${WS}/download" "${WS}/build" "${WS}/gradle-home" "${WS}/output" "${WS}/rendered" \
  "${WS}/comparison" "${WS}/build-lock" || nov "Cannot populate workspace ${WS}"

# ---- Programs that run inside the containers --------------------------------------
# meta.sh DIR official|built: one line per APK in DIR:
# file|package|split|versionCode|versionName|minSdk|ABIs|kind|signer|sha256. Exit 2: not a file for this script.
cat > "${WS}/ctx/meta.sh" <<'SH'
set -uo pipefail
A="$(ls -d /opt/android-sdk/build-tools/*/aapt | tail -n1)"; [ -x "$A" ] || { echo "[ERROR] aapt not found" >&2; exit 1; }
bad() { echo "[ERROR] $1" >&2; exit 2; }
fail() { echo "[ERROR] $1" >&2; exit 1; }
attr() { sed -n "/^ *A: $1[(=]/{s/.*=\"\([^\"]*\)\".*/\1/p; s/.*=(type 0x10)0x\([0-9a-fA-F]*\).*/0x\1/p; q}" /tmp/x; }
num() { [ -z "$1" ] || echo "$(($1))"; }
for f in "$1"/*.apk; do
  n="${f##*/}"
  unzip -Z1 "$f" > /tmp/l 2>/dev/null; rc=$?
  [ "$rc" -le 1 ] || { [ -r "$f" ] || fail "$n cannot be read"; bad "$n is not an APK (not a ZIP file)"; }
  grep -qx AndroidManifest.xml /tmp/l || bad "$n is not an APK (no AndroidManifest.xml)"
  "$A" dump xmltree "$f" AndroidManifest.xml > /tmp/x 2>/tmp/e || fail "aapt cannot read the manifest of $n: $(head -c 300 /tmp/e)"
  kind=fat
  if grep -q 'com\.android\.dynamic\.apk\.fused\.modules' /tmp/x; then kind=universal
  elif grep -qE '^ *A: split="|requiredSplitTypes|isSplitRequired|com\.android\.vending\.splits' /tmp/x; then kind=split; fi
  signer=""
  if [ "$2" = official ]; then
    # 32: this apksigner (build-tools 29) refuses a key rotation that covers newer Android versions.
    if ! apksigner verify --print-certs --max-sdk-version 32 "$f" > /tmp/s 2>&1; then
      if grep -q 'DOES NOT VERIFY' /tmp/s && ! grep -q 'SDK versions' /tmp/s; then bad "the signature of $n does not verify: $(head -c 300 /tmp/s)"; fi
      fail "apksigner failed on $n: $(head -c 300 /tmp/s)"
    fi
    signer="$(sed -n 's/^Signer #[0-9]* certificate SHA-256 digest: \([0-9a-f]\{64\}\)$/\1/p' /tmp/s | sort -u | paste -sd,)"
    [ -n "$signer" ] || fail "apksigner names no signer for $n"
  fi
  sha="$(sha256sum "$f")" || fail "cannot hash $n"
  abis="$(sed -n 's#^lib/\([^/]*\)/.*#\1#p' /tmp/l | sort -u | paste -sd,)"
  echo "$n|$(attr package)|$(attr split)|$(num "$(attr android:versionCode)")|$(attr android:versionName)|$(num "$(attr android:minSdkVersion)")|$abis|$kind|$signer|${sha%% *}"
done
SH

# build.sh TASK: upstream's documented build (reproducible-builds/README.md). Exit 81: disorderfs; 82: Gradle.
cat > "${WS}/ctx/build.sh" <<'SH'
set -uo pipefail
mkdir -p /app && disorderfs --sort-dirents=yes --reverse-dirents=no /app-src /app && mountpoint -q /app || exit 81
cd /app || exit 81
if t="$(git -c safe.directory=/app status --porcelain --untracked-files=normal)" && [ -z "$t" ]; then echo "[INFO] Source tree: clean"
else echo "[WARN] Source tree: not clean, so the Crashlytics mapping ID will be random: ${t:0:300}"; fi
./gradlew clean ":nunchuk-app:$1" --no-daemon --no-parallel --stacktrace || exit 82
# Keep only what build-lock.json reads.
cd /root/.gradle || exit 83
find . -mindepth 1 -maxdepth 1 ! -name caches -exec rm -rf {} +
find caches -mindepth 1 -maxdepth 1 ! -name modules-2 -exec rm -rf {} +
exit 0
SH

# gh_fetch.sh URL FILE: with the token from stdin first, then without it (a stale token makes GitHub refuse
# even public files). Prints both HTTP statuses, never the token. Exit 4: the file does not exist.
cat > "${WS}/ctx/gh_fetch.sh" <<'SH'
set -uo pipefail
url="$1" dest="$2" s1="" token=""
IFS= read -r token || true
get() { local rc=0 s; s="$(curl -sSL --connect-timeout 30 --max-time 1800 -o "$dest.part" -w '%{http_code}' "$@" "$url")" || rc=$?
  STATUS="HTTP ${s:-000}"; [ "$rc" = 0 ] || STATUS="$STATUS, curl exit $rc"
  [ "$rc" = 0 ] && [ "$s" = 200 ] && [ -s "$dest.part" ] && mv -f "$dest.part" "$dest"; }
if [ -n "$token" ]; then
  if get -H @- <<< "Authorization: Bearer $token"; then echo "fetched with the token ($STATUS)"; exit 0; fi
  s1="with the token $STATUS, then "
fi
if get < /dev/null; then echo "fetched ${s1}without a token ($STATUS)"; exit 0; fi
rm -f "$dest.part"; echo "not fetched: ${s1}without a token $STATUS"
[ "$STATUS" != "HTTP 404" ] || exit 4
exit 1
SH

# wrapper.sh LIST_URL: a committed gradle-wrapper.jar must be one that Gradle published, before it runs.
cat > "${WS}/ctx/wrapper.sh" <<'SH'
set -uo pipefail
j=/src/gradle/wrapper/gradle-wrapper.jar
[ -f "$j" ] && [ -f /src/gradlew ] || { echo "[ERROR] gradlew or its gradle-wrapper.jar is missing" >&2; exit 1; }
h="$(sha256sum "$j")" || exit 1; h="${h%% *}"
curl -fsSL --retry 3 --max-time 120 -o /tmp/wc.json "$1" || { echo "[ERROR] Gradle's checksum list is unreachable" >&2; exit 1; }
v="$(grep -B1 "\"checksum\": *\"$h\"" /tmp/wc.json | sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' | head -n1)"
d="$(sed -n 's#^distributionUrl=.*/gradle-\([0-9][0-9A-Za-z.-]*\)-\(bin\|all\)\.zip.*#\1#p' /src/gradle/wrapper/gradle-wrapper.properties | head -n1)"
if [ -z "$v" ] && [ -n "$d" ]; then
  w="$(curl -fsSL --retry 3 --max-time 120 "https://services.gradle.org/distributions/gradle-$d-wrapper.jar.sha256")" || { echo "[ERROR] services.gradle.org is unreachable" >&2; exit 1; }
  [ "$(printf %s "$w" | tr -d ' \n')" != "$h" ] || v="$d"
fi
[ -n "$v" ] || { echo "[ERROR] gradle-wrapper.jar ($h) is not a wrapper Gradle published" >&2; exit 1; }
echo "gradle-wrapper.jar ${h} is the one Gradle published for ${v}; it runs Gradle ${d:-unknown}"
SH

# compare.sh LABEL OFFICIAL BUILT: writes raw.txt, accepted.txt, remaining.txt. Any exit but 0: a tool failed.
cat > "${WS}/ctx/compare.sh" <<'SH'
set -Eeuo pipefail
trap 'echo "[ERROR] compare.sh failed at line $LINENO" >&2' ERR
export LC_ALL=C
mkdir "/w/comparison/$1"; cd "/w/comparison/$1"
decide() { local rc=0; diff "$@" || rc=$?; [ "$rc" -le 1 ] || { echo "[ERROR] diff failed" >&2; exit 1; }; return "$rc"; }
for s in official built; do
  f="$2"; [ "$s" = official ] || f="$3"
  mkdir "$s"
  unzip -Z1 "$f" | grep -v '/$' | sort > "$s.names"
  [ -z "$(uniq -d "$s.names")" ] || { echo "[ERROR] duplicate names in the $s APK" >&2; exit 1; }
  rc=0; unzip -qq -o "$f" -d "$s" || rc=$?; [ "$rc" -le 1 ] || { echo "[ERROR] unzip failed ($rc)" >&2; exit 1; }
  [ -z "$(find "$s" ! -type f ! -type d -print -quit)" ] || { echo "[ERROR] the $s APK holds a link or special file" >&2; exit 1; }
  (cd "$s" && find . -type f -printf '%P\0' | sort -z | xargs -0 -r sha256sum) > "$s.sha256"
  [ "$(wc -l < "$s.names")" = "$(wc -l < "$s.sha256")" ] || { echo "[ERROR] the $s APK was not unpacked completely" >&2; exit 1; }
done
awk '{ h = $1; p = substr($0, 67) }
  FILENAME == ARGV[1] { a[p] = h; next }
  { b[p] = 1; if (!(p in a)) print p "\tOnly in our build: " p; else if (a[p] != h) print p "\tDiffers: " p }
  END { for (p in a) if (!(p in b)) print p "\tOnly in official: " p }' official.sha256 built.sha256 | sort | cut -f2- > raw.txt
: > accepted.txt; : > remaining.txt
if grep -qE '^Differs: (AndroidManifest\.xml|resources\.arsc)$' raw.txt; then
  for s in official built; do
    f="$2"; [ "$s" = official ] || f="$3"
    java -jar /tmp/apktool.jar d -f --no-src --no-debug-info -p /tmp/framework -o "$s-decoded" "$f" > "$s-apktool.log" 2>&1 \
      || { echo "[ERROR] apktool failed on the $s APK (see $s-apktool.log)" >&2; exit 1; }
    # The decoded manifest leaves these out; apktool writes them to apktool.yml.
    awk '/^[^ ]/ { on = /^(sdkInfo|versionInfo):/ } on' "$s-decoded/apktool.yml" > "$s.versions"
    grep -q minSdkVersion "$s.versions" || { echo "[ERROR] no minSdkVersion in apktool.yml" >&2; exit 1; }
  done
fi
manifest() {
  local m=AndroidManifest.xml
  decide official.versions built.versions > diff_versions.txt || { why="SDK or app version differs (diff_versions.txt)"; return 1; }
  if decide "official-decoded/$m" "built-decoded/$m" > diff_manifest_decoded.txt; then why="same decoded text"; return 0; fi
  awk -v role=official -f /w/ctx/manifest_norm.awk "official-decoded/$m" > official-manifest.norm || exit 1
  awk -v role=built -f /w/ctx/manifest_norm.awk "official-decoded/$m" "built-decoded/$m" > built-manifest.norm || exit 1
  [ -s official-manifest.norm ] && [ -s built-manifest.norm ] || { echo "[ERROR] manifest normalization failed" >&2; exit 1; }
  if decide official-manifest.norm built-manifest.norm > diff_manifest_remaining.txt; then why="only meta-data that Google Play adds"; return 0; fi
  why="more than Google Play's meta-data (diff_manifest_remaining.txt)"; return 1
}
resources() {
  local id='^[<>] +<string name="com\.google\.firebase\.crashlytics\.mapping_file_id">[0-9a-f]{32}</string>$'
  [ -d official-decoded/res ] && [ -d built-decoded/res ] || { why="no decoded res/ folder on one side"; return 1; }
  if decide -r official-decoded/res built-decoded/res > diff_resources_decoded.txt; then why="same decoded res/"; return 0; fi
  local rc=0
  grep -vE "$id"'|^diff -r |^[0-9]+(,[0-9]+)?c[0-9]+(,[0-9]+)?$|^---$' diff_resources_decoded.txt > diff_resources_remaining.txt || rc=$?
  case "$rc" in
    0) why="decoded res/ differs (diff_resources_remaining.txt)"; return 1 ;;
    1) why="only the Crashlytics mapping ID differs"; return 0 ;;
    *) echo "[ERROR] grep failed" >&2; exit 1 ;;
  esac
}
while IFS= read -r line; do
  why=""; ok=1
  case "$line" in
    "Only in official: stamp-cert-sha256") why="Google Play source stamp" ;;
    "Only in official: res/xml/splits0.xml") why="Google Play split table" ;;
    "Differs: AndroidManifest.xml") manifest || ok=0 ;;
    "Differs: resources.arsc") resources || ok=0 ;;
    *) if [[ "$line" =~ ^Only\ in\ official:\ META-INF/([^/]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)$ ]]; then why="signature file"; else ok=0; fi ;;
  esac
  if [ "$ok" = 1 ]; then echo "$line [$why]" >> accepted.txt; else echo "$line${why:+ [$why]}" >> remaining.txt; fi
done < raw.txt
[ "$(wc -l < raw.txt)" = "$(cat accepted.txt remaining.txt | wc -l)" ] || { echo "[ERROR] not every difference was judged" >&2; exit 1; }
SH
cat > "${WS}/ctx/manifest_norm.awk" <<'AWK'
function accepted_play_metadata(name) {
  return name == "com.android.stamp.source" ||
         name == "com.android.stamp.type" ||
         name == "com.android.vending.derived.apk.id" ||
         name == "com.android.vending.splits" ||
         name == "com.android.dynamic.apk.fused.modules"
}
function meta_name(line,   nm) {
  if (line !~ /^[[:space:]]*<meta-data[[:space:]]/) return ""
  if (line !~ /android:name="/) return ""
  nm = line; sub(/^.*android:name="/, "", nm); sub(/".*$/, "", nm); return nm
}
role == "built" && NR == FNR {
  nm = meta_name($0)
  if (nm != "" && accepted_play_metadata(nm)) avail[$0]++
  next
}
{ raw[++n] = $0 }
END {
  m = 0
  for (k = 1; k <= n; k++) {
    line = raw[k]; nm = meta_name(line)
    if (nm != "" && accepted_play_metadata(nm)) {
      if (role == "official") continue
      else if (avail[line] > 0) { avail[line]--; continue }
    }
    L[++m] = line
  }
  i = 1
  while (i <= m) {
    cur = L[i]; nxt = (i < m) ? L[i+1] : ""
    if (cur ~ /^[[:space:]]*<[A-Za-z][A-Za-z0-9_.:-]*/ && cur ~ />[[:space:]]*$/ && cur !~ /\/>[[:space:]]*$/ && cur !~ /^[[:space:]]*<\//) {
      tag = cur; sub(/^[[:space:]]*</, "", tag); sub(/[[:space:]>].*/, "", tag)
      if (nxt ~ ("^[[:space:]]*</" tag ">[[:space:]]*$")) {
        c = cur; sub(/>[[:space:]]*$/, "/>", c); print c; i += 2; continue
      }
    }
    print cur; i++
  }
}
AWK

# ---- Official file(s) ----------------------------------------------------------------
# read_official FILE...: copies the files into the workspace and reads each manifest and signature.
declare -a O_FILE=() O_NAME=() O_SPLIT=() O_SHA=() YAML_HASHES=()
KIND="" vname="" vcode="" min_sdk="" signer="" official_abis="" app_hash=""
read_official() {
  local n=0 f rc=0 file pkg split code name sdk abis kind sig sha bases=0 first=""
  for f in "$@"; do
    cp -- "$f" "${WS}/official/$(printf %03d "$n").apk" || nov "Cannot copy ${f}"
    O_NAME+=("$(basename "$f" | tr -c 'A-Za-z0-9._ \n-' '_')"); n=$((n+1))
  done
  crun meta --network none -v "${WS}:/w" "$TOOLS_IMG" bash /w/ctx/meta.sh /w/official official > "${WS}/official/meta.txt" || rc=$?
  [[ $rc -ne 2 ]] || inv "The supplied file can't be verified by this script (see the error above)"
  [[ $rc -eq 0 ]] || nov "Could not read the official file (exit ${rc})."
  [[ "$(wc -l < "${WS}/official/meta.txt")" -eq "$n" ]] || nov "Incomplete metadata for the official files."
  while IFS='|' read -r file pkg split code name sdk abis kind sig sha; do
    f="${O_NAME[$((10#${file%.apk}))]}"
    [[ "$pkg" == "$APP_ID" ]] || inv "Wrong app in ${f}: '${pkg}', expected ${APP_ID}"
    [[ "$code" =~ ^[0-9]+$ && "$sdk" =~ ^[0-9]+$ && "$sha" =~ ^[0-9a-f]{64}$ ]] || nov "Unreadable manifest values in ${f}."
    [[ -z "$split" || "$split" =~ ^[A-Za-z0-9_.]+$ ]] || inv "Unexpected split name in ${f}"
    [[ -z "$name" || "$name" =~ ^[0-9][0-9A-Za-z._+-]*$ ]] || inv "Unexpected version name in ${f}"
    [[ -z "$vcode" || "$vcode|$signer" == "$code|$sig" ]] || inv "The supplied files mix versions or signers"
    [[ " ${O_SPLIT[*]-} " != *" ${split:-base} "* ]] || inv "Two of the supplied files are the same split (${split:-base})"
    vcode="$code"; signer="$sig"
    [[ -z "$abis" ]] || official_abis="${official_abis:+${official_abis},}${abis}"
    O_FILE+=("$file"); O_SPLIT+=("${split:-base}"); O_SHA+=("$sha")
    [[ -n "$first" ]] || { first="$sha"; KIND="$kind"; min_sdk="$sdk"; }
    if [[ -z "$split" ]]; then bases=$((bases+1)); vname="$name"; KIND="$kind"; min_sdk="$sdk"; app_hash="$sha"; fi
    ws_info "Official ${f}: ${split:-base}, versionCode ${code}, Android API ${sdk}+, sha256 ${sha}"
  done < "${WS}/official/meta.txt"
  app_hash="${app_hash:-$first}"
  if [[ "$n" -gt 1 ]]; then
    [[ "$bases" -eq 1 ]] || inv "A directory must hold the base APK of its splits"
    [[ "$KIND" == split ]] || inv "A directory must hold Google Play splits, but its base APK is a ${KIND} APK; pass that file alone"
  fi
  vname="${vname:-$version_arg}"
  [[ -n "$vname" ]] || inv "This split names no version; add the base APK, or --version"
  [[ -z "$version_arg" || "$version_arg" == "$vname" ]] || inv "--version ${version_arg} disagrees with the official file (${vname})"
  [[ -z "$arch_arg" || -z "$official_abis" || ",${official_abis}," == *",${arch_arg},"* ]] \
    || inv "--arch ${arch_arg} does not match the official file (${official_abis})"
  [[ "$signer" == "$KNOWN_SIGNER" ]] || ws_warn "Signer ${signer} is not the one of the known Google Play and GitHub files."
  ws_info "Nunchuk ${vname} (${vcode}), kind of file: ${KIND}"
  [[ "$KIND" != fat ]] || ws_warn "Normal (fat) APK: this path of the script has no real run yet. Check the result by hand."
}

ws_section "Tools image"
bg "${WS}/tools-image.log" ws_ctr pull --platform linux/amd64 "$TOOLS_IMG" || nov "Could not pull the tools image (see tools-image.log)."

if [[ -n "$binary_arg" ]]; then
  ws_section "Official file"
  if [[ -d "$binary_arg" ]]; then
    shopt -s nullglob; inputs=("$binary_arg"/*.apk); shopt -u nullglob
    [[ ${#inputs[@]} -gt 0 ]] || inv "No .apk files in ${binary_arg}"
  else inputs=("$binary_arg"); fi
  read_official "${inputs[@]}"
else vname="$version_arg"; fi

# ---- Source --------------------------------------------------------------------------
ref="${rev_arg:-$tag_arg}"
ws_section "Source for ${vname}"
if [[ -z "$ref" ]]; then
  crun tags -e GIT_TERMINAL_PROMPT=0 "$TOOLS_IMG" git ls-remote --tags "$REPO_URL" > "${WS}/build/tags.txt" || nov "Could not read the tags of ${REPO_URL}."
  for c in "android.${vname}" "v${vname}" "$vname"; do
    if awk -v t="refs/tags/$c" '$2 == t { f = 1 } END { exit !f }' "${WS}/build/tags.txt"; then ref="$c"; break; fi
  done
  [[ -n "$ref" ]] || nov "No git tag for ${vname} (tried android.${vname}, v${vname}, ${vname}). If the source is there without a tag, use --revision."
fi
SRC="${WS}/source"
ws_git_checkout "$TOOLS_IMG" "$REPO_URL" "$ref" "$SRC"
commit="$WS_COMMIT"
# Signatures are named, not checked: no key of the developers is pinned here.
sig_line="$(crun sig --network none -v "${SRC}:/src:ro" "$TOOLS_IMG" sh -c '
  cd /src || exit 1
  c="$(git cat-file commit HEAD)" || exit 1
  t="$(git cat-file tag "refs/tags/$1" 2>/dev/null || true)"
  case "$t" in "") t="";; *"BEGIN "*" SIGNATURE"*) t="tag signature present, ";; *) t="tag not signed, ";; esac
  case "$c" in *"
gpgsig "*) c="commit signature present";; *) c="commit not signed";; esac
  echo "$t$c (signatures not checked: no pinned key)"' sh "$ref")" || nov "Could not read the tag's record."
src_line="${ref} (${WS_TAG_TYPE}): ${sig_line}"
ws_info "$src_line"

# ---- Build image ---------------------------------------------------------------------
ws_section "Build image (upstream's reproducible-builds/Dockerfile)"
UPD="${SRC}/reproducible-builds/Dockerfile"
[[ -f "$UPD" ]] || nov "This version has no reproducible-builds/Dockerfile."
bases="$(grep -iE '^[[:space:]]*FROM[[:space:]]' "$UPD" || true)"
[[ "$bases" =~ ^FROM\ (docker\.io/)?(library/)?debian:[a-z0-9.-]+(@sha256:[0-9a-f]{64})?$ ]] \
  || nov "Upstream's Dockerfile does not start from one official Debian image: ${bases:-no FROM line}"
ws_info "Dockerfile sha256 $(ws_sha256 "$UPD"), ${bases}"
{ cat "$UPD"
  cat <<EOF

# Added by $(basename "$SCRIPT_PATH"): pinned tools for the comparison, outside upstream's folders.
RUN set -e; \\
  curl -fsSL --retry 3 -o /tmp/bundletool.jar "${BUNDLETOOL_URL}"; \\
  echo "${BUNDLETOOL_SHA256}  /tmp/bundletool.jar" | sha256sum -c -; \\
  curl -fsSL --retry 3 -o /tmp/apktool.jar "${APKTOOL_URL}"; \\
  echo "${APKTOOL_SHA256}  /tmp/apktool.jar" | sha256sum -c -; \\
  chmod 644 /tmp/bundletool.jar /tmp/apktool.jar
EOF
} > "${WS}/ctx/Dockerfile"
PODMAN_ARGS=(); [[ "$WS_ENGINE" != podman ]] || PODMAN_ARGS=(--layers=false)
bg "${WS}/build/image.log" ws_ctr build --platform linux/amd64 --no-cache "${PODMAN_ARGS[@]}" -t "$BUILD_IMG" \
  -f "${WS}/ctx/Dockerfile" "${SRC}/reproducible-builds" \
  || nov "The build image could not be built (network, apt, Android SDK or a pinned download; see build/image.log)."
wrapper_line="$(crun wrapper -v "${SRC}:/src:ro" -v "${WS}/ctx:/ctx:ro" "$BUILD_IMG" bash /ctx/wrapper.sh "$WRAPPER_LIST")" \
  || nov "gradle-wrapper.jar could not be checked (see the error above); not running it."
ws_ok "$wrapper_line"

# ---- Official universal APK, for --version alone ---------------------------------------
fetch_note=""
if [[ -z "$binary_arg" ]]; then
  ws_section "Official universal APK from GitHub"
  dl() { local rc=0
    fetch_note="$(crun dl -i -v "${WS}/ctx:/ctx:ro" -v "${WS}/download:/dl" "$BUILD_IMG" bash /ctx/gh_fetch.sh "$1" "/dl/$2" <<< "${GITHUB_TOKEN:-}")" || rc=$?
    ws_info "${2}: ${fetch_note:-no answer (exit ${rc})}"; return "$rc"; }
  apk="${vname}.apk"; rc=0
  dl "${RELEASES}/android.${vname}/${apk}" "$apk" || rc=$?
  [[ $rc -ne 4 ]] || inv "The GitHub release android.${vname} has no ${apk}; supply the official file with --binary"
  [[ $rc -eq 0 ]] || nov "Could not download the official APK (${fetch_note})."
  apk_note="Official APK ${fetch_note}"; rc=0
  dl "${RELEASES}/android.${vname}/SHA256SUMS" SHA256SUMS || rc=$?
  case "$rc" in
    0) want="$(awk -v f="$apk" '{ n = $2; sub(/^\*/, "", n); if (n == f) print tolower($1) }' "${WS}/download/SHA256SUMS")"
       [[ "$want" == "$(ws_sha256 "${WS}/download/${apk}")" ]] || nov "The downloaded ${apk} does not match the release's SHA256SUMS (${want:-not listed})."
       fetch_note="${apk_note}; it matches the release's SHA256SUMS" ;;
    4) fetch_note="${apk_note}; the release has no SHA256SUMS" ;;
    *) nov "Could not download SHA256SUMS (${fetch_note})." ;;
  esac
  ws_info "$fetch_note"
  read_official "${WS}/download/${apk}"
  [[ "$signer" == "$KNOWN_SIGNER" ]] || nov "The downloaded APK has an unknown signer (${signer})."
  YAML_HASHES=("$app_hash")
fi

# ---- Build ---------------------------------------------------------------------------
if [[ "$KIND" == fat ]]; then task="assembleProductionRelease"; out_dir="apk/production/release"; ext=apk
else task="bundleProductionRelease"; out_dir="bundle/productionRelease"; ext=aab; fi
build_line="./gradlew clean :nunchuk-app:${task}"
ws_section "Build: ${build_line} (20 to 40 minutes)"
# Upstream's flags for disorderfs. Under rootless Podman the capability stays inside the caller's user namespace.
BLOG="${WS}/build/gradle.log"; rc=0
bg "$BLOG" ws_ctr run --rm --name "${CN}-build" --platform linux/amd64 --device /dev/fuse --cap-add SYS_ADMIN \
  --security-opt apparmor=unconfined -v "${SRC}:/app-src" -v "${WS}/ctx:/ctx:ro" -v "${WS}/gradle-home:/root/.gradle" \
  "$BUILD_IMG" bash /ctx/build.sh "$task" || rc=$?
case "$rc" in
  0) ;;
  81) nov "disorderfs could not sort the source folder; upstream's build needs it." ;;
  82) kind="$(ws_gradle_failure_kind "$BLOG")"
      [[ "$kind" == source ]] || nov "Gradle failed (${kind}): no compiler or resource error, so not a verdict on the source (see build/gradle.log)."
      ws_error "Gradle failed with a compiler or resource error (see build/gradle.log)."
      ws_write_yaml ftbfs "${APP_ID} ${vname} at ${commit} does not build with ${build_line}: compiler or resource error. Official file SHA-256 ${app_hash}." "${YAML_HASHES[@]}"
      ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" ftbfs "$app_hash" "$commit" "No build to compare: compiler or resource error."
      exit 1 ;;
  *) nov "The build container stopped (exit ${rc}; see build/gradle.log)." ;;
esac
ws_hand_back
mapfile -t made < <({ find "${SRC}/nunchuk-app/build/outputs/${out_dir}" -type f -name "*.${ext}" 2>/dev/null || true; } | sort)
[[ ${#made[@]} -eq 1 ]] || nov "Expected one .${ext} in nunchuk-app/build/outputs/${out_dir}, found ${#made[@]}."
cp "${made[0]}" "${WS}/output/built.${ext}" || nov "Cannot copy the build's output."
ws_ok "Built $(basename "${made[0]}"), sha256 $(ws_sha256 "${WS}/output/built.${ext}")"
skipped="$(grep -c ' SKIPPED$' "$BLOG" || true)"
ws_info "Skipped Gradle tasks in the log: ${skipped}"
id_note=""
if grep -q 'Crashlytics: keeping a random mapping ID' "$BLOG"; then id_note="The build kept a random Crashlytics mapping ID."; ws_warn "$id_note"; fi

ws_section "Build record (verdict unaffected)"
BL_DIR="${WS}/build-lock"; BUILD_LOCK_FILE=""; n_lock=0; bl_rc=none
if crun blget -v "${BL_DIR}:/bl" "$BUILD_IMG" curl -fsSL --max-time 60 -o /bl/ws-buildlock.sh \
     "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   && [[ "$(ws_sha256 "${BL_DIR}/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then
  bl_rc=0
  crun lock --network none -v "${BL_DIR}:/bl" -v "${WS}/gradle-home:/gradle-home:ro" -v "${SRC}:/source:ro" "$TOOLS_IMG" \
    timeout 1800 bash /bl/ws-buildlock.sh --out /bl --gradle-home /gradle-home --src /source --app-id "$APP_ID" \
    --version "$vname" --platform android --commit "$commit" > "${BL_DIR}/build-lock.log" 2>&1 || bl_rc=$?
  n_lock="$(grep -o '"ecosystem": *"gradle"' "${BL_DIR}/build-lock.json" 2>/dev/null | wc -l || true)"
fi
if [[ "$bl_rc" == 0 && "$n_lock" -gt 0 ]]; then
  BUILD_LOCK_FILE="${BL_DIR}/build-lock.json"
  ws_ok "build-lock.json: ${n_lock} Gradle entries, sha256 $(ws_sha256 "$BUILD_LOCK_FILE")"
else ws_warn "No usable build-lock.json (exit ${bl_rc}, ${n_lock} Gradle entries; see ${BL_DIR})"; fi
own_libs="$(cd "${WS}/gradle-home/caches/modules-2/files-2.1" 2>/dev/null && find . -path './com.github.nunchuk-io*' -type f \( -name '*.jar' -o -name '*.aar' \) \
  | sort | while IFS=/ read -r _ g a v s f; do echo "${g}:${a}:${v} SHA-256 $(ws_sha256 "$g/$a/$v/$s/$f")"; done)" || true
own_note="Prebuilt library from Nunchuk itself, not rebuilt (#1034): ${own_libs:-none found in the Gradle cache}"
ws_info "$own_note"

# ---- APKs from our build -----------------------------------------------------------------
ws_section "Our APKs"
if [[ "$KIND" == fat ]]; then cp "${WS}/output/built.apk" "${WS}/rendered/full.apk" || nov "Cannot copy the built APK."
else
  abis=() density="" locales=() mode=universal
  if [[ "$KIND" == split ]]; then
    mode=default
    for s in "${O_SPLIT[@]}"; do
      d=""
      case "${s#config.}" in
        base) ;;
        arm64_v8a) abis+=("arm64-v8a") ;; armeabi_v7a) abis+=("armeabi-v7a") ;; x86_64|x86) abis+=("${s#config.}") ;;
        ldpi) d=120 ;; mdpi) d=160 ;; tvdpi) d=213 ;; hdpi) d=240 ;; xhdpi) d=320 ;; xxhdpi) d=480 ;; xxxhdpi) d=640 ;;
        [a-z][a-z]|[a-z][a-z][a-z]) locales+=("${s#config.}") ;;
        *) nov "The official split '${s}' is of a kind this script does not know." ;;
      esac
      [[ -z "$d" || -z "$density" ]] || inv "The splits are for two screen densities; pass the splits of one phone"
      density="${d:-$density}"
    done
    [[ ${#abis[@]} -gt 0 ]] || abis=("${arch_arg:-arm64-v8a}")
    [[ ${#locales[@]} -gt 0 ]] || locales=(en)
    json() { local s; s="$(printf '"%s",' "$@")"; echo "[${s%,}]"; }
    printf '{"supportedAbis": %s, "supportedLocales": %s, "screenDensity": %s, "sdkVersion": %s}\n' \
      "$(json "${abis[@]}")" "$(json "${locales[@]}")" "${density:-480}" "$min_sdk" > "${WS}/rendered/device-spec.json"
    ws_info "Device spec: $(cat "${WS}/rendered/device-spec.json")"
  fi
  bg "${WS}/rendered/bundletool.log" crun render --network none -v "${WS}:/w" "$BUILD_IMG" bash -c '
    set -euo pipefail
    cd /w/rendered
    a=(); [ "$1" != default ] || a=(--device-spec=device-spec.json)
    java -jar /tmp/bundletool.jar build-apks --bundle=/w/output/built.aab --output=built.apks --mode="$1" "${a[@]}"
    mkdir raw; unzip -qq built.apks -d raw
    if [ "$1" = universal ]; then mv raw/universal.apk full.apk; exit 0; fi
    for f in raw/splits/base-*.apk; do n="${f##*/base-}"; [ "$n" != master.apk ] || n=base.apk; mv "$f" "$n"; done' sh "$mode" \
    || nov "bundletool could not make APKs from our bundle (see rendered/bundletool.log)."
fi
crun builtmeta --network none -v "${WS}:/w" "$TOOLS_IMG" bash /w/ctx/meta.sh /w/rendered built > "${WS}/rendered/meta.txt" || nov "Could not read our APKs."
while IFS='|' read -r f pkg split code _; do
  [[ "$pkg" == "$APP_ID" ]] || nov "Our ${f} is the app '${pkg}', not ${APP_ID}: ${ref} is not the source of this file."
  [[ "$code" == "$vcode" ]] || nov "Version codes differ: the official file has ${vcode}, our ${f} has ${code:-none}. We probably built the wrong commit (${ref}, ${commit}), so there is no result."
done < "${WS}/rendered/meta.txt"

# ---- Comparison ----------------------------------------------------------------------------
ws_section "Comparison"
verdict=reproducible; block="" summary="" all_accepted=""
for i in "${!O_FILE[@]}"; do
  s="${O_SPLIT[$i]}"
  if [[ "$KIND" == split ]]; then built="${s#config.}.apk"; label="$s"; else built=full.apk; label="$KIND"; fi
  [[ -f "${WS}/rendered/${built}" ]] || nov "Our build has no counterpart for the official split '${s}'."
  bg "${WS}/comparison/${label}.log" crun cmp --network none -v "${WS}:/w" "$BUILD_IMG" \
    bash /w/ctx/compare.sh "$label" "/w/official/${O_FILE[$i]}" "/w/rendered/${built}" \
    || nov "The comparison of ${label} did not finish (a tool failed; see comparison/${label}.log)."
  D="${WS}/comparison/${label}"
  n_raw="$(wc -l < "${D}/raw.txt")"; n_acc="$(wc -l < "${D}/accepted.txt")"; n_rem="$(wc -l < "${D}/remaining.txt")"
  [[ "$n_raw" -eq $((n_acc + n_rem)) ]] || nov "The comparison of ${label} is incomplete."
  match="1 (MATCHES)"; [[ "$n_rem" -eq 0 ]] || { match="0 (DOES NOT MATCH)"; verdict=not_reproducible; }
  total="$(wc -l < "${D}/official.names") files, ${n_raw} differences, ${n_acc} accepted, ${n_rem} remaining"
  block+="${O_NAME[$i]} (${label}) - ${O_SHA[$i]} - ${match}"$'\n'"  our APK: $(ws_sha256 "${WS}/rendered/${built}")"$'\n'"  ${total}"$'\n'
  [[ "$n_rem" -eq 0 ]] || block+="$(head -n 5 "${D}/remaining.txt" | sed 's/^/  /')"$'\n'
  [[ "$n_rem" -le 5 ]] || block+="  ... and $((n_rem - 5)) more in comparison/${label}/remaining.txt"$'\n'
  summary+="${label} SHA-256 ${O_SHA[$i]}: ${total}."$'\n'
  [[ "$n_acc" -eq 0 ]] || all_accepted+="$(sed "s#^#${label}: #" "${D}/accepted.txt")"$'\n'
  ws_info "${label}: ${total}"
done
extra=""
if [[ "$KIND" == split ]]; then
  for f in "${WS}"/rendered/*.apk; do
    f="$(basename "$f" .apk)"; s="config.${f}"; [[ "$f" != base ]] || s=base
    [[ " ${O_SPLIT[*]} " == *" ${s} "* ]] || extra+="${extra:+, }${s}"
  done
  if [[ -n "$extra" ]]; then extra="Not compared, because no official file was supplied: ${extra}."; ws_warn "$extra"; fi
fi
case "$verdict" in
  reproducible)     rc=0; head_line="BUILDS MATCH BINARIES" ;;
  *)                rc=1; head_line="BUILDS DO NOT MATCH BINARIES" ;;
esac
case "$KIND" in
  split)     kind_line="Google Play splits against the splits bundletool 1.18.3 makes from our bundle for Android API ${min_sdk}." ;;
  universal) kind_line="Universal APK against the one bundletool 1.18.3 makes from our bundle." ;;
  *)         kind_line="Normal APK against Gradle's own APK. This path of the script had no real run before v0.6.0 was written." ;;
esac
notes="${APP_ID} ${vname} (versionCode ${vcode}) built from ${commit} (${ref}) in upstream's own build image, sources sorted with disorderfs: ${build_line}.
${kind_line}
${summary%$'\n'}"
[[ -z "$all_accepted" ]] || notes+=$'\n'"Accepted differences:"$'\n'"${all_accepted%$'\n'}"
for s in "$extra" "$id_note" "$fetch_note" "$own_note"; do [[ -z "$s" ]] || notes+=$'\n'"$s"; done
ws_write_yaml "$verdict" "$notes" "${YAML_HASHES[@]}"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
${block}
Accepted differences:
${all_accepted:-none}

Revision, tag (and its signature):
Built: ${commit}
${src_line}"
echo
echo "Hash legend: appHash = SHA-256 of the official file exactly as supplied (publish this one; with splits, the base APK)."
echo "Our APK hashes: our unsigned files (evidence only)."
echo "$own_note"
echo "$wrapper_line"
if [[ "$cleanup" == 1 ]]; then
  ws_hand_back
  rm -rf -- "$WS" || ws_warn "Could not remove ${WS}"
  echo "Workspace removed (--cleanup), and build-lock.json with it."
else
  [[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Full lists of differences: ${WS}/comparison"
  echo "Workspace: ${WS}"
fi
exit "$rc"
