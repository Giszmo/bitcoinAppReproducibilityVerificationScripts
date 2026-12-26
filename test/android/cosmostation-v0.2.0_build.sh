#!/usr/bin/env bash
# cosmostation-v0.2.0_build.sh - reproducible-build check of Cosmostation for Android
# Version:          v0.2.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-26
# Project:          https://github.com/cosmostation/cosmostation-android
# App ID:           wannabit.io.cosmostaion
# License: MIT. Changelog: script-notes/android/wannabit.io.cosmostaion/changelog.md
#
# Steps: read the official file(s); clone the release tag; build a pinned image with the Android SDK and Gradle
# versions that this tag asks for; restore the inputs the repository leaves out (see below); run Gradle; compare
# file by file; write COMPARISON_RESULTS.yaml beside this script. Only this script and its library run on the host.
#
# Two kinds of official file, told apart by their manifest, never by their name:
#   apk     one normal APK, made by Gradle: assembleRelease
#   splits  a directory with the Google Play splits of one phone: bundleRelease, then bundletool with a device
#           spec from the splits; the Android version is the minSdkVersion of the official base APK.
#           NO REAL RUN YET: this path is only tested with stand-ins.
#
# INPUTS TAKEN FROM THE OFFICIAL APK, because the repository leaves them out:
#   - two API keys in BuildConfig: WALLETCONNECT_API_KEY and SKIP_API_KEY (into src/local.properties)
#   - the Firebase settings (into src/app/google-services.json)
# So our build has the same values by design, and a match says nothing about them. The values are never printed.
# The release key is left out too: a throw-away key signs our APK, so our signature always differs.
#
# Accepted differences, each checked on the decoded files; every other difference counts:
#   - signature files in the root META-INF that only the official file has;
#   - stamp-cert-sha256 that only the official file has, if apksigner verifies the source stamp;
#   - AndroidManifest.xml: same decoded text, or only Google Play's stamp and derived-APK meta-data; same versions;
#   - resources.arsc: same decoded res/.
# Prebuilt libraries of Cosmostation itself are listed with their sha256, not rebuilt (#1034).
# Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict. A network, download, SDK or tool
# failure gives no verdict (#1036); ftbfs needs a compiler or resource error in the Gradle log.
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. This is not a
# security audit. Use only where authorized and lawful.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.2.0"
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

APP_ID="wannabit.io.cosmostaion"
REPO_URL="https://github.com/cosmostation/cosmostation-android.git"
KNOWN_SIGNER="db188267e056ca1702db87b36a3a6b46555c2e03e6e2565ead2ceb4a927e6077"
TOOLS_IMG="docker.io/walletscrutiny/android:5@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
BASE_IMG="docker.io/library/eclipse-temurin@sha256:b468c3fc688b14450571494f588bd939378e7fd542ed5a73f8efc13f17872a87"   # JDK 21
CMDLINE_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
CMDLINE_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
GRADLE_KNOWN="8.12"   # any other version is checked against the sha256 that gradle.org publishes
GRADLE_KNOWN_SHA256="7a00d51fb93147819aab76024feece20b6b84e420694101f276be952e08bef03"
BUNDLETOOL="1.18.0"   # the version inside Android Gradle plugin 8.10.1
BUNDLETOOL_SHA256="78343764d2e79c8f55710378b04981fcb1e46daebfc3b5dc577778082e6a98fd"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v3.0.2/apktool_3.0.2.jar"
APKTOOL_SHA256="eee4669a704a14e0623407e6701b0b91887e61e1e4049cb7a82833e14ae8b5fd"
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"      # ws-buildlock 0.5.0
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"

nov() { ws_no_verdict "$1"; }   # says nothing about the source: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --binary <apk | directory> [options]
 --binary, --apk    Official APK, or a directory with the Google Play splits of one phone (base APK included).
                    A base.apk beside its split_config.*.apk files stands for that directory.
 --version          e.g. 1.10.52. Must agree with the APK. Not enough alone: upstream offers no download.
 --arch             ABI. Must agree with the official files.
 --type             Accepted, not used: the kind of file is read from its manifest.
 --no-locale-align  Splits only: do not use the old language codes (iw, in, ji) that Google Play uses.
 --cleanup          Remove the workspace at the end.
 --script-version, --help
The Google Play splits path has no real run yet.
Exit codes: 0 = reproducible, 1 = differences, ftbfs or no verdict, 2 = invalid parameters.
USAGE
}

ws_refuse_root
ws_install_traps

version_arg=""; binary_arg=""; arch_arg=""; locale_align=1; cleanup=0
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)      ws_require_value "$1" "${2:-}"; version_arg="${2#v}"; shift 2 ;;
    --apk|--binary) ws_require_value "$1" "${2:-}"; binary_arg="$2"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; arch_arg="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; ws_info "$1 $2 accepted, not used"; shift 2 ;;
    --no-locale-align) locale_align=0; shift ;;
    --cleanup)      cleanup=1; shift ;;
    --script-version) trap - EXIT; exit 0 ;;   # the first line already names it
    -h|--help)      trap - EXIT; usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9][0-9A-Za-z._+-]*$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 1.10.52)"
[[ -z "$arch_arg" || "$arch_arg" =~ ^(arm64-v8a|armeabi-v7a|x86_64|x86)$ ]] || inv "Unknown --arch '${arch_arg}' (arm64-v8a, armeabi-v7a, x86_64 or x86)"
[[ -n "$binary_arg" ]] || { usage; inv "--binary is required: upstream's GitHub releases have no APK to download"; }
[[ -f "$binary_arg" || -d "$binary_arg" ]] || inv "--binary not found: ${binary_arg}"
binary_arg="$(readlink -f "$binary_arg")"
[[ "$WS_CALLER_DIR" != *[:$'\n']* ]] || inv "The current folder's path must not contain a colon or a newline"

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine

# Every container is named and tracked, so the exit trap stops it if the run ends early.
CN="cosmostation-${WS_RUN_ID}"
for c in meta builtmeta tags sig prep build render cmp blget lock; do ws_track_container "${CN}-${c}"; done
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

ws_workspace cosmostation "${version_arg:-provided}"
WS="$WS_WORKDIR"
SRC="${WS}/src"
BUILD_IMG="localhost/ws-cosmostation-build:${WS_RUN_ID}"; ws_track_image "$BUILD_IMG"
mkdir -p "${WS}/ctx" "${WS}/official" "${WS}/build" "${WS}/gradle-home" "${WS}/output" "${WS}/rendered" \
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

# prep.sh APK: puts the inputs that the repository leaves out into the source tree, from the official APK (the base
# APK of splits). Values are never printed. Writes build/inputs.txt (names only) and build/recorded.txt.
cat > "${WS}/ctx/prep.sh" <<'SH'
set -uo pipefail
die() { echo "[ERROR] $1" >&2; exit 1; }
g=/work/src/app/build.gradle d=/tmp/dec
[ -f "$g" ] || die "the tag has no app/build.gradle"
java -jar /opt/apktool.jar d -f --no-debug-info -p /tmp/framework -o "$d" "$1" > /tmp/apktool.log 2>&1 || die "apktool could not decode the official APK: $(tail -n1 /tmp/apktool.log | head -c 200)"
plain() { [[ "$2" =~ ^[A-Za-z0-9._:/@=+~-]*$ ]] || die "$1 in the official APK holds a character this script does not expect"; }

# API keys: the tag reads them from local.properties.
bc="$(find "$d" -path '*/wannabit/io/cosmostaion/BuildConfig.smali' -print -quit)"
: > /work/src/local.properties; keys=""
while IFS='|' read -r prop field; do
  grep -qF "'$prop'" "$g" || continue
  [ -n "$bc" ] || die "the official APK has no BuildConfig class"
  l="$(grep -m1 "^\.field public static final $field:Ljava/lang/String; = \"" "$bc")" || die "$field not found in the official APK"
  l="${l#*= \"}"; l="${l%\"}"; plain "$field" "$l"
  printf '%s=%s\n' "$prop" "$l" >> /work/src/local.properties
  keys="$keys$field$([ -n "$l" ] || echo ' (empty there)'), "
done <<'K'
walletconnect.apiKey.release|WALLETCONNECT_API_KEY
skip.apiKey.release|SKIP_API_KEY
K
new="$(grep -oE "localProperties\[['\"][^]]*\]" "$g" | grep -vE "'(walletconnect|skip)\.apiKey\.release'" | sort -u | paste -sd' ')"
[ -z "$new" ] || die "the tag reads settings from local.properties that this script does not know: ${new:0:200}"

# Firebase: the google-services plugin turns this file into string resources.
v() { sed -n "s/^ *<string name=\"$1\">\([^<]*\)<\/string>\$/\1/p" "$d/res/values/strings.xml" | head -n1; }
[ -s "$d/res/values/strings.xml" ] || die "the official APK has no decoded strings.xml"
declare -A s=()
for n in google_app_id gcm_defaultSenderId project_id google_api_key firebase_database_url google_storage_bucket default_web_client_id; do
  s[$n]="$(v "$n")"; plain "$n" "${s[$n]}"
done
if [ -n "${s[google_app_id]}" ]; then
  for n in gcm_defaultSenderId project_id google_api_key; do [ -n "${s[$n]}" ] || die "$n not found in the official APK"; done
  c="${s[default_web_client_id]}"; oauth=""; [ -z "$c" ] || oauth="{\"client_id\":\"$c\",\"client_type\":3}"
  opt() { [ -z "$2" ] || printf ',"%s":"%s"' "$1" "$2"; }
  cat > /work/src/app/google-services.json <<J || die "cannot write google-services.json"
{"project_info":{"project_number":"${s[gcm_defaultSenderId]}","project_id":"${s[project_id]}"$(opt firebase_url "${s[firebase_database_url]}")$(opt storage_bucket "${s[google_storage_bucket]}")},
"client":[{"client_info":{"mobilesdk_app_id":"${s[google_app_id]}","android_client_info":{"package_name":"wannabit.io.cosmostaion"}},
"oauth_client":[$oauth],"api_key":[{"current_key":"${s[google_api_key]}"}],
"services":{"appinvite_service":{"other_platform_oauth_client":[$oauth]}}}],"configuration_version":"1"}
J
  fb="the Firebase settings (google-services.json)"
else fb="no Firebase settings (the official APK has none)"; fi
echo "${keys}${fb}" > /work/build/inputs.txt

# A throw-away key under the names that the tag's signing config uses.
q() { sed -n "s/^[[:space:]]*$1[[:space:]]*[(]*['\"]\([^'\"]*\)['\"][)]*[[:space:]]*\$/\1/p" "$g" | head -n1; }
sp="$(q storePassword)" kp="$(q keyPassword)" al="$(q keyAlias)" kf="$(q 'storeFile file')"
[ -n "$sp" ] && [ -n "$kp" ] && [ -n "$al" ] && [[ "$kf" =~ ^[A-Za-z0-9._-]+$ ]] || die "the tag's signing config is not in the known form"
[ -e "/work/src/app/$kf" ] || keytool -genkeypair -keystore "/work/src/app/$kf" -storetype JKS -alias "$al" -storepass "$sp" -keypass "$kp" \
  -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=WalletScrutiny throw-away key" > /dev/null 2>&1 || die "keytool failed"

# The commit that Android's Gradle plugin recorded in the official APK, and what changed from there to the tag.
r="$(unzip -p "$1" META-INF/version-control-info.textproto 2>/dev/null | sed -n 's/.*revision: "\([0-9a-f]\{40\}\)".*/\1/p' | head -n1)"
h="$(git -C /work/src rev-parse HEAD)" || die "cannot read the commit"
if [ -z "$r" ]; then echo "none"
elif [ "$r" = "$h" ]; then echo "same"
elif t="$(git -C /work/src diff --numstat "$r" "$h" 2>/dev/null)"; then
  echo "$r; from there to the tag these files change: $(printf '%s\n' "$t" | awk 'NF { n++; if (n <= 5) l = l (l ? ", " : "") $3 " (+" $1 " -" $2 ")" } END { print (n ? l : "none") (n > 5 ? " and " n - 5 " more" : "") }')"
else echo "$r, which is not in the repository"; fi > /work/build/recorded.txt
SH

# build.sh TASK. Exit 82: Gradle failed. The path /work/src is the one v0.1.1 used.
cat > "${WS}/ctx/build.sh" <<'SH'
set -uo pipefail
cd /work/src || exit 81
export GRADLE_USER_HOME=/work/gradle-home
gradle --no-daemon ":app:$1" || exit 82
(cd /opt/android-sdk && ls -d platforms/* build-tools/*) > /work/build/sdk.txt || exit 83
# Keep only what build-lock.json reads.
cd "$GRADLE_USER_HOME" || exit 83
find . -mindepth 1 -maxdepth 1 ! -name caches -exec rm -rf {} +
find caches -mindepth 1 -maxdepth 1 ! -name modules-2 -exec rm -rf {} +
exit 0
SH

# compare.sh LABEL OFFICIAL BUILT: writes raw.txt, accepted.txt, remaining.txt. Any exit but 0: a tool failed.
cat > "${WS}/ctx/compare.sh" <<'SH'
set -Eeuo pipefail
trap 'echo "[ERROR] compare.sh failed at line $LINENO" >&2' ERR
export LC_ALL=C
mkdir "/work/comparison/$1"; cd "/work/comparison/$1"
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
    java -jar /opt/apktool.jar d -f --no-src --no-debug-info -p /tmp/framework -o "$s-decoded" "$f" > "$s-apktool.log" 2>&1 \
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
  awk -v role=official -f /work/ctx/manifest_norm.awk "official-decoded/$m" > official-manifest.norm || exit 1
  awk -v role=built -f /work/ctx/manifest_norm.awk "official-decoded/$m" "built-decoded/$m" > built-manifest.norm || exit 1
  [ -s official-manifest.norm ] && [ -s built-manifest.norm ] || { echo "[ERROR] manifest normalization failed" >&2; exit 1; }
  if decide official-manifest.norm built-manifest.norm > diff_manifest_remaining.txt; then why="only Google Play's stamp and derived-APK meta-data"; return 0; fi
  why="more than Google Play's meta-data (diff_manifest_remaining.txt)"; return 1
}
resources() {
  [ -d official-decoded/res ] && [ -d built-decoded/res ] || { why="no decoded res/ folder on one side"; return 1; }
  if decide -r official-decoded/res built-decoded/res > diff_resources_decoded.txt; then why="same decoded res/"; return 0; fi
  why="decoded res/ differs (diff_resources_decoded.txt)"; return 1
}
stamp() {
  if apksigner verify --verbose --print-certs "$1" > stamp.log 2>&1 && grep -q 'Verified for SourceStamp: true' stamp.log; then why="Google Play source stamp, verified by apksigner"; return 0; fi
  why="source stamp not verified (stamp.log)"; return 1
}
while IFS= read -r line; do
  why=""; ok=1
  case "$line" in
    "Only in official: stamp-cert-sha256") stamp "$2" || ok=0 ;;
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
         name == "com.android.vending.derived.apk.id"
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
declare -a O_FILE=() O_NAME=() O_SPLIT=() O_SHA=()
BASE="" KIND="" vname="" vcode="" min_sdk="" signer="" official_abis="" app_hash=""
read_official() {
  local n=0 f rc=0 file pkg split code name sdk abis kind sig sha bases=0
  for f in "$@"; do
    cp -- "$f" "${WS}/official/$(printf %03d "$n").apk" || nov "Cannot copy ${f}"
    O_NAME+=("$(basename "$f" | tr -c 'A-Za-z0-9._ \n-' '_')"); n=$((n+1))
  done
  crun meta --network none -v "${WS}:/work" "$TOOLS_IMG" bash /work/ctx/meta.sh /work/official official > "${WS}/official/meta.txt" || rc=$?
  [[ $rc -ne 2 ]] || inv "The supplied file can't be verified by this script (see the error above)"
  [[ $rc -eq 0 ]] || nov "Could not read the official file (exit ${rc})."
  [[ "$(wc -l < "${WS}/official/meta.txt")" -eq "$n" ]] || nov "Incomplete metadata for the official files."
  while IFS='|' read -r file pkg split code name sdk abis kind sig sha; do
    f="${O_NAME[$((10#${file%.apk}))]}"
    [[ "$pkg" == "$APP_ID" ]] || inv "Wrong app in ${f}: '${pkg}', expected ${APP_ID}"
    [[ "$code" =~ ^[0-9]+$ && ( -n "$split" || "$sdk" =~ ^[0-9]+$ ) && "$sha" =~ ^[0-9a-f]{64}$ ]] || nov "Unreadable manifest values in ${f}."
    [[ -z "$split" || "$split" =~ ^[A-Za-z0-9_.]+$ ]] || inv "Unexpected split name in ${f}"
    [[ -z "$name" || "$name" =~ ^[0-9][0-9A-Za-z._+-]*$ ]] || inv "Unexpected version name in ${f}"
    [[ -z "$vcode" || "$vcode|$signer" == "$code|$sig" ]] || inv "The supplied files mix versions or signers"
    [[ " ${O_SPLIT[*]-} " != *" ${split:-base} "* ]] || inv "Two of the supplied files are the same split (${split:-base})"
    vcode="$code"; signer="$sig"
    [[ -z "$abis" ]] || official_abis="${official_abis:+${official_abis},}${abis}"
    O_FILE+=("$file"); O_SPLIT+=("${split:-base}"); O_SHA+=("$sha")
    if [[ -z "$split" ]]; then bases=$((bases+1)); vname="$name"; KIND="$kind"; min_sdk="$sdk"; app_hash="$sha"; BASE="$file"; fi
    ws_info "Official ${f}: ${split:-base}, versionCode ${code}${sdk:+, Android API ${sdk}+}, sha256 ${sha}"
  done < "${WS}/official/meta.txt"
  [[ "$bases" -eq 1 ]] || inv "The base APK is missing; pass the directory with all splits of one phone"
  [[ "$KIND" != universal ]] || inv "This is a universal APK made by Google Play, which this script does not support"
  if [[ "$n" -gt 1 ]]; then
    [[ "$KIND" == split ]] || inv "A directory must hold Google Play splits, but its base APK is a normal APK; pass that file alone"
  else
    [[ "$KIND" != split ]] || inv "This base APK needs its splits; pass the directory with all splits of one phone"
  fi
  [[ -n "$vname" ]] || inv "The official APK names no version"
  [[ -z "$version_arg" || "$version_arg" == "$vname" ]] || inv "--version ${version_arg} disagrees with the official file (${vname})"
  [[ -z "$arch_arg" || -z "$official_abis" || ",${official_abis}," == *",${arch_arg},"* ]] \
    || inv "--arch ${arch_arg} does not match the official file (${official_abis})"
  [[ "$signer" == "$KNOWN_SIGNER" ]] || ws_warn "Signer ${signer} is not the one of the known official APKs."
  ws_info "Cosmostation ${vname} (${vcode}), $([[ "$KIND" == split ]] && echo "Google Play splits" || echo "normal APK")"
  [[ "$KIND" != split ]] || ws_warn "Google Play splits: this path of the script has no real run yet. Check the result by hand."
}

ws_section "Tools image"
bg "${WS}/tools-image.log" ws_ctr pull --platform linux/amd64 "$TOOLS_IMG" || nov "Could not pull the tools image (see tools-image.log)."

ws_section "Official file"
if [[ -f "$binary_arg" && "$(basename "$binary_arg")" == base.apk ]] && compgen -G "$(dirname "$binary_arg")/split_config.*.apk" >/dev/null; then
  binary_arg="$(dirname "$binary_arg")"; ws_info "base.apk has splits beside it; using its directory"
fi
if [[ -d "$binary_arg" ]]; then
  shopt -s nullglob; inputs=("$binary_arg"/*.apk); shopt -u nullglob
  [[ ${#inputs[@]} -gt 0 ]] || inv "No .apk files in ${binary_arg}"
else inputs=("$binary_arg"); fi
read_official "${inputs[@]}"

# ---- Source --------------------------------------------------------------------------
ws_section "Source for ${vname}"
crun tags -e GIT_TERMINAL_PROMPT=0 "$TOOLS_IMG" git ls-remote --tags "$REPO_URL" > "${WS}/build/tags.txt" || nov "Could not read the tags of ${REPO_URL}."
ref=""
for c in "v${vname}" "$vname"; do
  if awk -v t="refs/tags/$c" '$2 == t { f = 1 } END { exit !f }' "${WS}/build/tags.txt"; then ref="$c"; break; fi
done
[[ -n "$ref" ]] || nov "No git tag for ${vname} (tried v${vname}, ${vname})."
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
# The tag decides which SDK platforms, build tools and Gradle go in. v0.1.1 had a fixed list, which failed for
# every version on Android SDK 35. The SDK folder is writable, so Gradle can add what this list misses.
ws_section "Build image"
wants() { { grep -rhoE "$1" "$SRC" --include='*.gradle' --include='*.gradle.kts' || true; } | grep -oE "$2" | sort -uV; }
mapfile -t sdks < <(wants '^[[:space:]]*compileSdk(Version)?[ =(]+[0-9]+' '[0-9]+$')
mapfile -t tools < <(wants "^[[:space:]]*buildToolsVersion[ =(]+[\"'][0-9.]+" '[0-9.]+$')
[[ ${#sdks[@]} -gt 0 ]] || ws_warn "No compileSdk number found in the tag's Gradle files; Gradle has to install its platform itself."
gradle_v="$(sed -n 's#^distributionUrl=.*/gradle-\([0-9][0-9A-Za-z.-]*\)-\(bin\|all\)\.zip.*#\1#p' "${SRC}/gradle/wrapper/gradle-wrapper.properties" 2>/dev/null | head -n1)"
[[ -n "$gradle_v" ]] || nov "The tag names no Gradle version in gradle-wrapper.properties."
ws_info "The tag asks for: SDK platforms ${sdks[*]:-unknown}; build tools ${tools[*]:-Gradle plugin default}; Gradle ${gradle_v}"
gradle_sha=""; [[ "$gradle_v" != "$GRADLE_KNOWN" ]] || gradle_sha="$GRADLE_KNOWN_SHA256"
pkgs=(); for s in "${sdks[@]}"; do pkgs+=("platforms;android-${s}"); done
for s in "${tools[@]}"; do [[ "$s" == 35.0.0 ]] || pkgs+=("build-tools;${s}"); done
cat > "${WS}/ctx/Dockerfile" <<EOF
FROM ${BASE_IMG}
RUN apt-get update && apt-get install -y --no-install-recommends git unzip curl ca-certificates && rm -rf /var/lib/apt/lists/*
ENV ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk
ENV PATH=/opt/android-sdk/cmdline-tools/latest/bin:/opt/android-sdk/build-tools/35.0.0:/opt/gradle-${gradle_v}/bin:\$PATH
RUN set -e; mkdir -p /opt/android-sdk/cmdline-tools; cd /opt/android-sdk/cmdline-tools; \\
  curl -fsSL --retry 3 -o /tmp/c.zip "${CMDLINE_URL}"; echo "${CMDLINE_SHA256}  /tmp/c.zip" | sha256sum -c -; \\
  unzip -q /tmp/c.zip; mv cmdline-tools latest; rm /tmp/c.zip; \\
  yes | sdkmanager --licenses >/dev/null; sdkmanager "platform-tools" "build-tools;35.0.0" >/dev/null; \\
  for p in $(printf '"%s" ' "${pkgs[@]}"); do sdkmanager "\$p" >/dev/null || echo "[WARN] \$p not installed; left to Gradle"; done; \\
  chmod -R a+rwX /opt/android-sdk
RUN set -e; cd /opt; u="https://services.gradle.org/distributions/gradle-${gradle_v}-bin.zip"; h="${gradle_sha}"; \\
  [ -n "\$h" ] || h="\$(curl -fsSL --retry 3 "\$u.sha256")"; \\
  curl -fsSL --retry 3 -o g.zip "\$u"; echo "\$h  g.zip" | sha256sum -c -; unzip -q g.zip; rm g.zip; \\
  curl -fsSL --retry 3 -o bundletool.jar "https://github.com/google/bundletool/releases/download/${BUNDLETOOL}/bundletool-all-${BUNDLETOOL}.jar"; \\
  echo "${BUNDLETOOL_SHA256}  bundletool.jar" | sha256sum -c -; \\
  curl -fsSL --retry 3 -o apktool.jar "${APKTOOL_URL}"; echo "${APKTOOL_SHA256}  apktool.jar" | sha256sum -c -; \\
  chmod 644 bundletool.jar apktool.jar
EOF
PODMAN_ARGS=(); [[ "$WS_ENGINE" != podman ]] || PODMAN_ARGS=(--layers=false)
bg "${WS}/build/image.log" ws_ctr build --platform linux/amd64 --no-cache "${PODMAN_ARGS[@]}" -t "$BUILD_IMG" \
  -f "${WS}/ctx/Dockerfile" "${WS}/ctx" \
  || nov "The build image could not be built (network, apt, Android SDK or a pinned download; see build/image.log)."

# ---- Inputs from the official APK ------------------------------------------------------
ws_section "Inputs that the repository leaves out"
crun prep --network none -v "${WS}:/work" "$BUILD_IMG" bash /work/ctx/prep.sh "/work/official/${BASE}" \
  || nov "The left-out inputs could not be restored from the official APK (see the error above)."
inputs_note="Taken from the official APK, because the repository leaves them out: $(cat "${WS}/build/inputs.txt"). Our build has the same values by design, so a match says nothing about them."
ws_warn "$inputs_note"
ws_info "The values are not printed. They are in src/local.properties and src/app/google-services.json in the workspace."
recorded="$(cat "${WS}/build/recorded.txt")"
case "$recorded" in
  same) rec_note="The official APK records the same commit as the one we built." ;;
  none) rec_note="The official file records no commit." ;;
  *)    rec_note="The official APK records another commit than the tag: ${recorded}. META-INF/version-control-info.textproto holds this commit, so it counts as a difference." ;;
esac
ws_info "$rec_note"

# ---- Build ---------------------------------------------------------------------------
if [[ "$KIND" == fat ]]; then task=assembleRelease; out_dir=apk/release; ext=apk
else task=bundleRelease; out_dir=bundle/release; ext=aab; fi
build_line="gradle :app:${task}"
ws_section "Build: ${build_line} (6 to 20 minutes)"
BLOG="${WS}/build/gradle.log"; rc=0
bg "$BLOG" crun build -v "${WS}:/work" "$BUILD_IMG" bash /work/ctx/build.sh "$task" || rc=$?
case "$rc" in
  0) ;;
  82) kind="$(ws_gradle_failure_kind "$BLOG")"
      [[ "$kind" == source ]] || nov "Gradle failed (${kind}): no compiler or resource error, so not a verdict on the source (see build/gradle.log)."
      ws_error "Gradle failed with a compiler or resource error (see build/gradle.log)."
      ws_write_yaml ftbfs "${APP_ID} ${vname} at ${commit} does not build with ${build_line}: compiler or resource error. Official file SHA-256 ${app_hash}.
${inputs_note}"
      ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" ftbfs "$app_hash" "$commit" "No build to compare: compiler or resource error."
      exit 1 ;;
  *) nov "The build container stopped (exit ${rc}; see build/gradle.log)." ;;
esac
mapfile -t made < <({ find "${SRC}/app/build/outputs/${out_dir}" -type f -name "*.${ext}" 2>/dev/null || true; } | sort)
[[ ${#made[@]} -eq 1 ]] || nov "Expected one .${ext} in app/build/outputs/${out_dir}, found ${#made[@]}."
cp "${made[0]}" "${WS}/output/built.${ext}" || nov "Cannot copy the build's output."
ws_ok "Built $(basename "${made[0]}"), sha256 $(ws_sha256 "${WS}/output/built.${ext}")"
ws_info "Skipped Gradle tasks in the log: $(grep -c ' SKIPPED$' "$BLOG" || true)"
sdk_line="JDK 21, Gradle ${gradle_v}, Android SDK: $(paste -sd' ' "${WS}/build/sdk.txt")"
ws_info "$sdk_line"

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
own_libs="$({ cd "${WS}/gradle-home/caches/modules-2/files-2.1" 2>/dev/null && find . -path './com.github.cosmostation*' -type f \( -name '*.jar' -o -name '*.aar' \) \
  | sort | while IFS=/ read -r _ g a v s f; do echo "${g}:${a}:${v} SHA-256 $(ws_sha256 "$g/$a/$v/$s/$f")"; done
  cd "${SRC}/app/libs" 2>/dev/null && for f in *.jar *.aar; do [[ ! -f "$f" ]] || echo "app/libs/${f} (in the repository) SHA-256 $(ws_sha256 "$f")"; done; } | paste -sd';' | sed 's/;/; /g')" || true
own_note="Prebuilt libraries of Cosmostation itself and in its repository, not rebuilt (#1034): ${own_libs:-none found}"
ws_info "$own_note"

# ---- APKs from our build -----------------------------------------------------------------
ws_section "Our APKs"
if [[ "$KIND" == fat ]]; then cp "${WS}/output/built.apk" "${WS}/rendered/full.apk" || nov "Cannot copy the built APK."
else
  abis=() density="" locales=()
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
  jopt=(); [[ "$locale_align" == 0 ]] || jopt=(-Djava.locale.useOldISOCodes=true)   # Google Play names splits with iw, in, ji
  bg "${WS}/rendered/bundletool.log" crun render --network none -v "${WS}:/work" "$BUILD_IMG" bash -c '
    set -euo pipefail
    cd /work/rendered
    java "$@" -jar /opt/bundletool.jar build-apks --bundle=/work/output/built.aab --output=built.apks --device-spec=device-spec.json
    mkdir raw; unzip -qq built.apks -d raw
    for f in raw/splits/base-*.apk; do n="${f##*/base-}"; [ "$n" != master.apk ] || n=base.apk; mv "$f" "$n"; done' sh "${jopt[@]}" \
    || nov "bundletool could not make APKs from our bundle (see rendered/bundletool.log)."
fi
crun builtmeta --network none -v "${WS}:/work" "$TOOLS_IMG" bash /work/ctx/meta.sh /work/rendered built > "${WS}/rendered/meta.txt" || nov "Could not read our APKs."
while IFS='|' read -r f pkg split code _; do
  [[ "$pkg" == "$APP_ID" ]] || nov "Our ${f} is the app '${pkg}', not ${APP_ID}: ${ref} is not the source of this file."
  [[ "$code" == "$vcode" ]] || nov "Version codes differ: the official file has ${vcode}, our ${f} has ${code:-none}. We probably built the wrong commit (${ref}, ${commit}), so there is no result."
done < "${WS}/rendered/meta.txt"

# ---- Comparison ----------------------------------------------------------------------------
ws_section "Comparison"
verdict=reproducible; block="" summary="" all_accepted="" all_remaining="" n_all_rem=0
for i in "${!O_FILE[@]}"; do
  s="${O_SPLIT[$i]}"
  if [[ "$KIND" == split ]]; then built="${s#config.}.apk"; label="$s"; else built=full.apk; label=apk; fi
  [[ -f "${WS}/rendered/${built}" ]] || nov "Our build has no counterpart for the official split '${s}'."
  bg "${WS}/comparison/${label}.log" crun cmp --network none -v "${WS}:/work" "$BUILD_IMG" \
    bash /work/ctx/compare.sh "$label" "/work/official/${O_FILE[$i]}" "/work/rendered/${built}" \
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
  n_all_rem=$((n_all_rem + n_rem))
  [[ "$n_rem" -eq 0 ]] || all_remaining+="$(head -n 5 "${D}/remaining.txt" | sed "s#^#${label}: #")"$'\n'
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
if [[ "$KIND" == split ]]; then
  kind_line="Google Play splits against the splits bundletool ${BUNDLETOOL} makes from our bundle for Android API ${min_sdk}. This path of the script had no real run before v0.2.0 was written."
else kind_line="Normal APK against Gradle's own APK, which a throw-away key signs."; fi
notes="${APP_ID} ${vname} (versionCode ${vcode}) built from ${commit} (${ref}) with ${build_line}. ${sdk_line}.
${kind_line}
${inputs_note}
${rec_note}
${summary%$'\n'}"
[[ "$n_all_rem" -eq 0 ]] || notes+=$'\n'"Remaining differences (first 5 per file):"$'\n'"${all_remaining%$'\n'}"
[[ -z "$all_accepted" ]] || notes+=$'\n'"Accepted differences:"$'\n'"${all_accepted%$'\n'}"
for s in "$extra" "$own_note"; do [[ -z "$s" ]] || notes+=$'\n'"$s"; done
ws_write_yaml "$verdict" "$notes"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
${block}
Accepted differences:
${all_accepted:-none$'\n'}
Revision, tag (and its signature):
Built: ${commit}
${src_line}
${rec_note}"
echo
echo "Hash legend: appHash = SHA-256 of the official file exactly as supplied (publish this one; with splits, the base APK)."
echo "Our APK hashes: our own files, signed with a throw-away key or not signed (evidence only)."
echo "$inputs_note"
echo "$own_note"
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
