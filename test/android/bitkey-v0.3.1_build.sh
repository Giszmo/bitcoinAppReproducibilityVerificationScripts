#!/usr/bin/env bash
# bitkey-v0.3.1_build.sh - Bitkey (world.bitkey.app) Android reproducible build verification
# Version:          v0.3.1
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2027-01-02
# Organization:     WalletScrutiny.com
# App ID:           world.bitkey.app
# Project:          https://github.com/proto-at-block/bitkey
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit.
# Two channels, one script:
#   play    --binary = the Google Play split set (folder, .apks, .zip or .tar[.gz] with base.apk and
#           split_config.*.apk): builds the tag's AAB (bundleCustomer), makes splits with bundletool for
#           the official set's device profile, compares split by split.
#   github  --binary = the GitHub release APK (Bitkey-app-<v>.apk, "Emergency Access"), or no --binary and
#           --version: the script downloads it, checked against the release's .sha256 file. Builds
#           assembleEmergency and compares the two APKs.
# Build: the tag's app/verifiable-build/android/Dockerfile, stage build, with the build variables the
#   official APK carries (reproducible-build-variables.json, checked against the GitHub release file), and
#   Gradle as in upstream's common/docker-commands (R8 deterministic, AAB re-zipped without r8.json).
#   Kept from earlier versions: CARGO_BUILD_JOBS=4, Gradle/Kotlin heap limits, Bugsnag upload off.
# Dockerfile patches, each reported: 1 FROM images get docker.io/library/ (podman; same image); 2 only for
#   old tags with a bare `RUN apt update`: apt reads an Ubuntu snapshot (commit date + 1 day).
# Compared: every file of every APK pair, unzipped. Accepted, each listed: root META-INF signing files and
#   stamp-cert-sha256 present only in the official APK; resources.arsc when the apktool-decoded res/
#   trees are equal (Bitkey's README: Play sets a reserved byte); AndroidManifest.xml when it matches after removing Play's
#   labels (derived.apk.id, stamp.source, stamp.type, requiredSplitTypes, splitTypes; ours: isSplitRequired).
#   Everything else counts.
# C11: the libraries the repo brings ready-made (app/rust/*/libs/android/*.so, Git LFS, and the bdk-android
#   AAR) are listed with name, version, source and sha256, in the notes and in out/ready-made-libraries.json.
#   They are not rebuilt and never change the verdict. Closed libraries that our own build puts in are named too.
# Library ws-rb-core (#1023), build-lock.json (#1000, with the Rust packages; never changes the verdict).
#   No verdict (no YAML, exit 1) for a missing tag, network, registry, runtime, image build or any Gradle failure that is not a specific
#   compiler or resource error (ws_gradle_failure_kind); that one alone is ftbfs.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library.

SCRIPT_NAME="bitkey-v0.3.1_build.sh"
SCRIPT_VERSION="v0.3.1"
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

APP_ID="world.bitkey.app"
REPO_URL="https://github.com/proto-at-block/bitkey.git"
REL_URL="https://github.com/proto-at-block/bitkey/releases/download"
# Probe, clone and unpack image (aapt/apksigner in build-tools 29.0.3, git, unzip, tar), pinned.
WS_IMG="docker.io/walletscrutiny/android@sha256:eabd60543f19831feef6db22e9a1ada0ef469eef723119f1c96bd836198614c3"
# Clone image: git with git-lfs (the tag keeps libbdk.so, libactionproof.so and four videos in Git LFS), pinned.
GIT_IMG="docker.io/alpine/git@sha256:062a01ad7a0eb17cff382bc5e26086b4d710e56dfdfdf001109a49b6d9bd378c"
# 1.18.3, not upstream's 1.15.6: Play serves the minSdk-32 variant (minSdkVersion in every split, iw/in in
# the language list); 1.15.6 cannot make it.
BUNDLETOOL_URL="https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar"
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
# ws-buildlock 0.5.3 (#1000).
BUILDLOCK_REV="7bbfddeced309af0ceef550c7b7254df2ad19bec"
BUILDLOCK_SHA256="8e5e50a4aea6d1b2db3399528151b92cb5573c9abdbe41fcd079dfb9759cedfd"
# sha256 of the sorted sha256 list of the 8 committed Rust libraries of 2026.19.0, which WalletScrutiny rebuilt on a Mac.
MAC_SET="df3b2214291bfbd014230e22981def5d25e4f0ff27a39e016c7f36d569b64b6e"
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
c = sum(1 for x in a if isinstance(x, dict) and x.get("ecosystem") == "cargo" and (x.get("sha256") or x.get("resolved")))
print(n, c)
EOF

VERSION="" ARCH="" BINARY="" MODE="" TAG="" COMMIT="" COMMIT_SIG="" SIGNER="" VNAME="" VCODE="" TSDK="" MSDK="" APP_HASH=""
W="" BG_PID="" IMG="" PATCHES="" NOT_NEEDED="" BV_NOTE="" BUILD_LOCK_FILE="" CLOSED="" BT="" HASHES=()

nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [--binary <dir|apks|zip|tar|apk>] [--version <v>] [--arch <abi>] [--type <t>]
  --binary, --apk  the Google Play split set (folder, .apks, .zip, .tar, .tar.gz), or the GitHub release
                   APK Bitkey-app-<v>.apk (one APK file, or a folder holding only it)
  --version        release version, e.g. 2026.19.0; required without --binary (then the GitHub APK
                   is downloaded); must match the APK's versionName otherwise
  --arch           ABI; must be in the official files (read from them when omitted)
  --type           accepted for ABS compatibility; unused
  --help
Exit codes: 0 reproducible, 1 not_reproducible/ftbfs/no verdict, 2 invalid parameters
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --version)      ws_require_value "$1" "${2:-}"; VERSION="${2#app/}"; VERSION="${VERSION%% (*}"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

case "$ARCH" in ""|arm64-v8a|armeabi-v7a|x86_64|x86) ;; *) inv "Unsupported --arch: ${ARCH}" ;; esac
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "Unexpected version string: ${VERSION} (want e.g. 2026.19.0)"
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || inv "--binary not found: ${BINARY}"
  BINARY="$(realpath "$BINARY")"
else
  [[ -n "$VERSION" ]] || inv "Give --binary (Play split set or GitHub APK), or --version to download the GitHub APK."
fi

ws_results_init
ws_engine
command -v curl >/dev/null || nov "curl is required on the host (fetches the library pins, bundletool and ws-buildlock.sh)"
CTR=(docker); [[ "$WS_ENGINE" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
[[ "$WS_ENGINE" != docker ]] || export DOCKER_BUILDKIT=1

# Long steps run in the background in their own process group, so a stop reaches the traps at once and
# the exit hook stops the step and all it started before the library removes containers and images.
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
logged() { local l="$1"; shift; "$@" 2>&1 | tee "$l"; local ps=("${PIPESTATUS[@]}"); [[ ${ps[1]} == 0 ]] || return 90; return "${ps[0]}"; }
# run IMAGE NAME ARGS...: named run as the caller, workspace at /w (removed at exit).
run() {
  local i="$1" n="bitkey-${WS_RUN_ID}-$2"; shift 2
  ws_track_container "$n"
  # shellcheck disable=SC2046
  ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint "${RUN_SH:-bash}" "$i" -c "$@"
}

ws_workspace bitkey "${VERSION:-auto}"
W="$WS_WORKDIR"
mkdir -p "${W}/official/source" "${W}/built/apks" "${W}/tools" "${W}/out" "${W}/in"

ws_section "OFFICIAL FILES"
if [[ -z "$BINARY" ]]; then
  MODE=github
  a="Bitkey-app-${VERSION}.apk"
  ws_fetch "${REL_URL}/app/${VERSION}/${a}.sha256" "${W}/tools/${a}.sha256"
  want="$(awk 'NR==1{print $1}' "${W}/tools/${a}.sha256")"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "${a}.sha256 on the GitHub release holds no sha256."
  ws_fetch "${REL_URL}/app/${VERSION}/${a}" "${W}/official/source/app.apk" "$want"
  ws_ok "Downloaded ${a} from the app/${VERSION} GitHub release; sha256 matches its .sha256 file."
  HASHES=("$want")
else
  if [[ -d "$BINARY" ]]; then cp -- "$BINARY"/*.apk "${W}/in/" 2>/dev/null || inv "${BINARY} holds no .apk files."
  else cp -- "$BINARY" "${W}/in/input"; fi
  # A file is an APK (AndroidManifest.xml at its root), a zip of APKs, or a tar of APKs.
  kind="$(run "$WS_IMG" unpack 'cd in; if [ -f input ]; then
    if unzip -Z1 input 2>/dev/null | grep -qx AndroidManifest.xml; then mv input app.apk; echo file
    elif unzip -Z1 input 2>/dev/null | grep -q "\.apk$"; then mkdir x && unzip -qq input -d x && find x -name "*.apk" -exec mv {} . \; && rm -rf x input && echo set
    elif tar -tf input 2>/dev/null | grep -q "\.apk$"; then mkdir x && tar -xf input -C x && find x -name "*.apk" -exec mv {} . \; && rm -rf x input && echo set
    else echo none; fi
  else echo set; fi' | tail -n1)" || nov "Could not unpack --binary in ${WS_IMG}."
  [[ "$kind" != none ]] || inv "--binary is not an APK, a zip of APKs or a tar of APKs."
  mapfile -t apks < <(cd "${W}/in" && ls -- *.apk 2>/dev/null)
  if [[ " ${apks[*]} " == *" split_config."* ]]; then
    MODE=play
    [[ -f "${W}/in/base.apk" ]] || inv "The split set has no base.apk (found: ${apks[*]})."
    for a in "${apks[@]}"; do
      [[ "$a" == base.apk || "$a" == split_config.*.apk ]] || inv "Unexpected file in the split set: ${a}"
      mv "${W}/in/${a}" "${W}/official/source/"
    done
  elif [[ "${#apks[@]}" -eq 1 ]]; then
    MODE=github; mv "${W}/in/${apks[0]}" "${W}/official/source/app.apk"
  else
    inv "--binary holds ${#apks[@]} APKs and no split_config.*.apk: give the Play split set or the one GitHub APK."
  fi
fi
read -r -d '' PROBE_SH <<'EOF' || true
A=/opt/android-sdk/build-tools/29.0.3
for f in "$@"; do
  b="$($A/aapt dump badging "$f" 2>/dev/null)"
  g() { printf '%s\n' "$b" | head -n1 | sed -n "s/.* $1='\([^']*\)'.*/\1/p"; }
  n="$(printf '%s\n' "$b" | sed -n "s/^native-code: //p" | tr -d "'")"
  t="$(printf '%s\n' "$b" | sed -n "s/^targetSdkVersion:'\([0-9]*\)'.*/\1/p")"
  m="$(printf '%s\n' "$b" | sed -n "s/^sdkVersion:'\([0-9]*\)'.*/\1/p")"
  s="$($A/apksigner verify --print-certs "$f" 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
  echo "$(g name)|$(g versionName)|$(g versionCode)|${n}|${t}|${m}|${s}|$(sha256sum "$f" | cut -d' ' -f1)|${f##*/}"
done
EOF
MAIN=app.apk; [[ "$MODE" == github ]] || MAIN=base.apk
mapfile -t offs < <(cd "${W}/official/source" && printf 'official/source/%s\n' *.apk)
probe="$(run "$WS_IMG" probe "$PROBE_SH" sh "${offs[@]}")" \
  || nov "Could not run the APK probe container (${WS_IMG})."
SPLITS=""
while IFS='|' read -r pkg vn vc abis tsdk msdk sg h f; do
  [[ -n "$f" ]] || continue
  [[ "$pkg" == "$APP_ID" ]] || inv "Package mismatch: ${f} is '${pkg}', expected ${APP_ID}."
  SPLITS+="${f} ${h}"$'\n'
  [[ "$f" == "$MAIN" ]] || continue
  VNAME="$vn" VCODE="$vc" TSDK="$tsdk" MSDK="$msdk" SIGNER="$sg" APP_HASH="$h" NATIVE="$abis"
done <<< "$probe"
[[ -n "$APP_HASH" ]] || nov "Could not read ${MAIN}'s manifest."
v="${VNAME%% (*}"
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || nov "Could not read a usable versionName from ${MAIN} ('${VNAME}')."
[[ -z "$VERSION" || "$VERSION" == "$v" ]] || inv "--version ${VERSION} does not match the APK (${VNAME})."
VERSION="$v"
if [[ "$MODE" == play ]]; then
  ABIS="$(cd "${W}/official/source" && ls split_config.*.apk | sed -n 's/^split_config\.\(arm64_v8a\|armeabi_v7a\|x86_64\|x86\)\.apk$/\1/p' | tr _ - | tr '\n' ' ')"
else
  ABIS="$NATIVE"
fi
read -r -a abi_list <<< "$ABIS"
[[ "${#abi_list[@]}" -ge 1 ]] || inv "No ABI in the official files (native code: '${ABIS}'); a lone base.apk is not a split set."
if [[ -n "$ARCH" ]]; then
  [[ " ${ABIS} " == *" ${ARCH} "* ]] || inv "--arch ${ARCH} is not in the official files (${ABIS% })."
elif [[ "$MODE" == play ]]; then
  [[ "${#abi_list[@]}" -eq 1 ]] || inv "The split set has several ABI splits (${ABIS}); one device's set has one."
  ARCH="${abi_list[0]}"
else
  ARCH="${ABIS% }"
fi
ws_ok "${APP_ID} ${VNAME} (${VCODE}), ${MODE}, ${MAIN} sha256 ${APP_HASH}"
ws_info "Signer #1: ${SIGNER:-none}; ABIs: ${ARCH}"
[[ "$MODE" == github ]] || sed 's/^/  /' <<< "${SPLITS%$'\n'}"

ws_section "SOURCE"
TAG="app/${VERSION}"
rc=0
RUN_SH="sh" run "$GIT_IMG" ls "git ls-remote --tags --exit-code '${REPO_URL}' 'refs/tags/${TAG}' > /dev/null" || rc=$?
[[ "$rc" -ne 2 ]] || nov "No git tag ${TAG} in ${REPO_URL}: no source to build."
[[ "$rc" -eq 0 ]] || nov "git ls-remote failed (rc ${rc}); network problem?"
# Shallow clone at the tag plus the two firmware submodules the app build reads (not the other 16).
out="$(RUN_SH="sh" run "$GIT_IMG" clone "git -c advice.detachedHead=false clone --quiet --depth 1 --branch '${TAG}' '${REPO_URL}' src && cd src \
  && git submodule update --quiet --init --depth 1 firmware/third-party/nanopb firmware/third-party/memfault-firmware-sdk \
  && echo \"\$(git rev-parse HEAD) \$(git cat-file -t 'refs/tags/${TAG}') \$(git cat-file -p 'refs/tags/${TAG}' | grep -c '^-----BEGIN .*SIGNATURE-----') \$(git log -1 --format=%G?%ct HEAD)\"" | tail -n1)" \
  || nov "git clone of ${TAG} or its submodules failed."
read -r COMMIT ttype tsig sigts <<< "$out"
lfsp="$(find "${W}/src/app" -type f -size -1024c -exec grep -lx 'version https://git-lfs.github.com/spec/v1' {} + 2>/dev/null | head -n1)" || true
[[ -z "$lfsp" ]] || nov "Git LFS files were not fetched (still a pointer: ${lfsp#"${W}/src/"}); a build would pack the pointers."
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || nov "Could not read the commit of ${TAG}."
case "$ttype" in tag) ttype="annotated, $([[ "$tsig" == 0 ]] && echo unsigned || echo "signed, signature not verified")" ;; commit) ttype=lightweight ;; *) ttype="type ${ttype}" ;; esac
case "${sigts:0:1}" in
  N) COMMIT_SIG="commit unsigned" ;; E) COMMIT_SIG="commit signed, key not available, not verified" ;;
  G|U) COMMIT_SIG="commit signature good" ;; *) COMMIT_SIG="commit signature status ${sigts:0:1}" ;;
esac
CTS="${sigts:1}"
DF="${W}/src/app/verifiable-build/android/Dockerfile"
[[ -f "$DF" ]] || nov "Tag ${TAG} has no app/verifiable-build/android/Dockerfile."
BT="$(sed -n 's/^ENV ANDROID_BUILD_TOOLS_VERSION="\([^"]*\)".*/\1/p' "$DF" | head -n1)"
[[ "$BT" =~ ^[0-9.]+$ ]] || nov "Could not read ANDROID_BUILD_TOOLS_VERSION from the tag's Dockerfile."
ws_ok "Tag ${TAG} (${ttype}) at ${COMMIT}; ${COMMIT_SIG}"

ws_section "READY-MADE LIBRARIES IN THE REPOSITORY (C11: listed, not rebuilt, no effect on the verdict)"
# crate_version DIR: the version in DIR/Cargo.toml, or the workspace's when the crate inherits it.
crate_version() {
  local v
  v="$(sed -n '/^\[package\]/,/^\[/s/^version *= *"\([^"]*\)".*/\1/p' "$1/Cargo.toml" 2>/dev/null | head -n1)"
  [[ -n "$v" ]] || v="$(sed -n '/^\[workspace\.package\]/,/^\[/s/^version *= *"\([^"]*\)".*/\1/p' "${W}/src/app/rust/Cargo.toml" 2>/dev/null | head -n1)"
  echo "${v:-unknown}"
}
# One line each: path|name|version|source|sha256. Hashed before the build.
RML="${W}/tools/ready-made.txt"; : > "$RML"
while IFS= read -r f; do
  p="${f#"${W}/src/"}" h="$(ws_sha256 "$f")"
  case "$p" in
    *.aar) v="$(basename "$(dirname "$f")")"; echo "${p}|bdk-android|${v}|org.bitcoindevkit:bdk-android:${v} (Maven), committed in the repository|${h}" ;;
    *) c="${p#app/rust/}"; c="${c%%/*}"; echo "${p}|${f##*/}|$(crate_version "${W}/src/app/rust/${c}")|committed in the repository (Git LFS); Rust source in app/rust/${c}|${h}" ;;
  esac >> "$RML"
done < <({ find "${W}/src/app/rust" -path '*/libs/android/*' -name '*.so'; find "${W}/src/app/third_party/maven/org/bitcoindevkit" -name '*.aar' 2>/dev/null; } | sort)
! grep -q '|$' "$RML" || nov "Could not hash the ready-made libraries in the source."
# Gradle can take the AAR only if a build file asks for it.
AAR_USE="in the source only: no build file of the app uses it"
if grep -rqE 'android\.bdk\.legacy|bitcoindevkit:bdk-android' "${W}/src/app" --include='*.kts' --include='*.gradle' --include='*.kt'; then AAR_USE="named in the app's build files"; fi
while IFS='|' read -r p n v src h; do ws_info "${p} ${v} ${h}"; done < "$RML"
ws_info "$(grep -c '\.so|' "$RML" || true) Rust libraries; bdk-android AAR: $(grep -q '|bdk-android|' "$RML" && echo "$AAR_USE" || echo none)"
MAC="WalletScrutiny rebuilt the 8 committed Rust libraries of 2026.19.0 byte for byte on an Apple-silicon Mac in December 2026 (Bob). That took extra steps: the developer's folder path, Rust's rust-src, a different Cargo folder per library and older dependency versions than the tag's lock file. This run did not repeat it."
if [[ "$(grep '\.so|' "$RML" | sed 's/.*|//' | LC_ALL=C sort | sha256sum | cut -d' ' -f1)" == "$MAC_SET" ]]; then MAC+=" These are the same 8 files."
else MAC+=" The files in this tag are not all the same, so that says nothing about the changed ones."; fi
others="$(find "${W}/src/app" -not -path '*/trailblaze-tests/*' -not -path '*/libs/android/*' -not -path '*/libs/ios/*' -not -path '*/libs/macos/*' -not -path '*/libs/linux/*' -not -path '*/bitcoindevkit/*' -type f \( -name '*.jar' -o -name '*.aar' -o -name '*.so' \) | sed "s#^${W}/src/##" | sort | tr '\n' ' ')"
[[ -z "$others" ]] || ws_warn "Other committed jar/aar/so files, not in this list: ${others}"

ws_section "BUILD VARIABLES"
bv="${W}/reproducible-build-variables.json" bvsrc="the official ${MAIN}"
run "$WS_IMG" bv "unzip -p 'official/source/${MAIN}' reproducible-build-variables.json > reproducible-build-variables.json" || true
flavor=customer; [[ "$MODE" == play ]] || flavor=emergency
g="${W}/tools/build-variables-${flavor}.json" gn="build-variables-${flavor}-${VERSION}.json"
if curl -fsSL --max-time 120 -o "$g" "${REL_URL}/app/${VERSION}/${gn}" < /dev/null; then
  if [[ ! -s "$bv" ]]; then cp "$g" "$bv"; bvsrc="${gn} of the GitHub release"; BV_NOTE="${MAIN} carries none"
  elif [[ "$(tr -d ' \n\r\t' < "$bv")" == "$(tr -d ' \n\r\t' < "$g")" ]]; then BV_NOTE="equal to ${gn} of the GitHub release"
  else BV_NOTE="DIFFERS from ${gn} of the GitHub release"; fi
else
  BV_NOTE="no ${gn} on the GitHub release to check against"
fi
[[ -s "$bv" ]] || nov "No build variables: ${MAIN} carries no reproducible-build-variables.json and ${gn} could not be downloaded."
ws_info "Build variables from ${bvsrc} ($(ws_sha256 "$bv")): ${BV_NOTE}."
EAH="$(sed -n 's/.*"emergencyApkHash"[[:space:]]*:[[:space:]]*"\([0-9a-f]\{64\}\)".*/\1/p' "$bv" | head -n1)"
[[ -z "$EAH" ]] || ws_info "The build variables name the GitHub APK's sha256: ${EAH}"

ws_section "DOCKERFILE PATCHES"
DFW="${W}/Dockerfile.ws"
sed -E 's#^(FROM( --platform=[^ ]+)? )([a-z0-9][a-z0-9._-]*)([:@][^ /]*)( .*)?$#\1docker.io/library/\3\4\5#' "$DF" > "$DFW"
if cmp -s "$DF" "$DFW"; then NOT_NEEDED+="1"; else PATCHES+="1"; fi
if grep -E '^FROM ' "$DFW" | sed -E 's/^FROM( --platform=[^ ]+)? ([^ ]+).*/\2/' | grep '[:@]' | grep -vqE '^[a-z0-9.-]+\.[a-z]+(:[0-9]+)?/'; then
  nov "The tag's Dockerfile has a FROM image this script cannot qualify with a registry."
fi
if grep -qx 'RUN apt update' "$DFW"; then
  [[ "$CTS" =~ ^[0-9]+$ ]] || nov "Could not read the release commit date for the apt snapshot."
  snap="$(date -u -d "@$((CTS + 86400))" +%Y%m%dT000000Z)" base="https://snapshot.ubuntu.com/ubuntu/${snap}"
  awk -v b="$base" '/^RUN apt update$/ {
    print "RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -f /etc/apt/sources.list \\"
    for (i = split("jammy jammy-updates jammy-security", s, " "); i > 0; i--)
      print " && echo '\''deb [check-valid-until=no] " b " " s[i] " main restricted universe multiverse'\'' >> /etc/apt/sources.list" (i > 1 ? " \\" : "")
    }
    { gsub(/curl=7\.81\.0-1ubuntu1\.[0-9]+/, "curl"); gsub(/git=1:2\.34\.1-1ubuntu1\.[0-9]+/, "git")
      gsub(/unzip=6\.0-26ubuntu3\.[0-9]+/, "unzip"); gsub(/zip=3\.0-12build2/, "zip"); print }' "$DFW" > "${DFW}.2" && mv "${DFW}.2" "$DFW"
  PATCHES+="${PATCHES:+, }2 (old tag: Ubuntu snapshot ${snap}, utility pins git/curl/unzip/zip relaxed)"
else
  NOT_NEEDED+="${NOT_NEEDED:+, }2 (the tag pins its own apt snapshot)"
fi
grep -qE '^FROM .* AS build$' "$DFW" || nov "The tag's Dockerfile has no 'build' stage."
ws_info "Applied: ${PATCHES:-none}. Not needed: ${NOT_NEEDED:-none}."
diff "$DF" "$DFW" | grep '^>' | sed 's/^> /  /' || true

ws_section "BUILD IMAGE (the tag's Dockerfile, stage build)"
IMG="localhost/ws-bitkey-build:${WS_RUN_ID}"
ws_track_image "$IMG"
bargs=(--no-cache); [[ "$WS_ENGINE" != podman ]] || bargs=(--layers=false)
rc=0
bg_wait logged "${W}/image.log" "${CTR[@]}" build --platform=linux/amd64 "${bargs[@]}" -f "$DFW" --target build \
  --build-arg "REPRODUCIBLE_BUILD_VARIABLES=$(tr -d '\n' < "$bv")" -t "$IMG" "${W}/src" || rc=$?
# The image steps are apt, sdkmanager and file copies: a failure there says nothing about the app's source.
[[ "$rc" -eq 0 ]] || nov "The image build failed (exit ${rc}); no Gradle ran, no verdict. Log: ${W}/image.log"
ws_ok "Image ${IMG} built (per-run, removed at exit)."

ws_section "GRADLE (${MODE}: $([[ "$MODE" == play ]] && echo bundleCustomer || echo assembleEmergency))"
BL_SH="${W}/tools/ws-buildlock.sh" bl=0
curl -fsSL --max-time 60 -o "$BL_SH" "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" < /dev/null \
  && [[ "$(ws_sha256 "$BL_SH")" == "$BUILDLOCK_SHA256" ]] && bl=1 || ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."
read -r -d '' GR_SH <<'EOF' || true
set -eo pipefail
echo "$WS_LIB_SHA256  /ws-rb/ws-rb-core.sh" | sha256sum -c --quiet - || exit 91
. /ws-rb/ws-rb-core.sh
cd /build; source bin/activate-hermit; cd app
export UPLOAD_BUGSNAG_MAPPING=false SCCACHE_DISABLE=1 CARGO_BUILD_JOBS=4
export GRADLE_OPTS="-Xmx8g -XX:MaxMetaspaceSize=512m" KOTLIN_DAEMON_JVM_OPTIONS="-Xmx4g -XX:MaxMetaspaceSize=512m"
unset RUSTC_WRAPPER RUSTC_WORKSPACE_WRAPPER
o=/build/app/android/app/_build/outputs
if [ "$1" = play ]; then
  ws_run_gradle /out/gradle.log :android:app:bundleCustomer --no-build-cache --stacktrace -Dcom.android.tools.r8.deterministicdebugging=true
  # As upstream's buildAabUsingDockerContainer: drop r8.json, fixed times, re-zip.
  mkdir /tmp/aab; cd /tmp/aab; unzip -q "$o/bundle/customer/app-customer.aab"
  rm -f BUNDLE-METADATA/com.android.tools/r8.json; find . -exec touch -t 202505221555 {} +
  zip -rq -D -X -9 -A --compression-method deflate /out/app-customer.aab *
else
  ws_run_gradle /out/gradle.log :android:app:assembleEmergency --no-build-cache --stacktrace -Dcom.android.tools.r8.deterministicdebugging=true
  mkdir -p /out/apk; find "$o/apk/emergency" -name '*.apk' -exec cp {} /out/apk/ \;
fi
if [ "$2" = 1 ]; then
  # Gradle runs Cargo from Hermit, which keeps its downloads in the .hermit folder.
  ch=()
  for d in "${CARGO_HOME:-}" /build/.hermit/rust /build/app/.hermit/rust "$HOME/.cargo"; do
    d="$(readlink -f -- "$d" 2>/dev/null)" && { [ -d "$d/registry" ] || [ -d "$d/git" ]; } || continue
    case " ${ch[*]} " in *" $d "*) ;; *) ch+=(--cargo-home "$d") ;; esac
  done
  bash /bl.sh --out /out/bl --gradle-home "${GRADLE_USER_HOME:-$HOME/.gradle}" "${ch[@]}" --src /src-git \
    --app-id "$3" --version "$4" --platform android --commit "$5" > /out/build-lock.log 2>&1 || echo "ws-buildlock exit $?" >> /out/build-lock.log
fi
EOF
gargs=(); ws_lib_mount gargs; mkdir -p "${W}/out/bl"
[[ "$bl" != 1 ]] || gargs+=(-v "${BL_SH}:/bl.sh:ro")
n="bitkey-${WS_RUN_ID}-gradle"; ws_track_container "$n"
rc=0
bg_wait ws_ctr run --rm --name "$n" --platform=linux/amd64 "${gargs[@]}" -v "${W}/out:/out" -v "${W}/src:/src-git:ro" \
  -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/src-git \
  --entrypoint bash "$IMG" -c "$GR_SH" sh "$MODE" "$bl" "$APP_ID" "$VNAME" "$COMMIT" || rc=$?
if [[ "$rc" -ne 0 ]]; then
  # 91 library altered, 90 log not written, 125+ engine error, killed or stopped: no verdict. Else ftbfs
  # only when Gradle wrote its log, did not succeed, and ws_gradle_failure_kind calls it a source error.
  [[ "$rc" -ne 91 && "$rc" -ne 90 && "$rc" -lt 125 ]] || nov "Build container exited ${rc} (library check, log, engine, killed or stopped); no verdict."
  [[ -s "${W}/out/gradle.log" && ! -e "${W}/out/gradle.log.ok" ]] || nov "Build failed (exit ${rc}) outside Gradle; no verdict."
  kind="$(ws_gradle_failure_kind "${W}/out/gradle.log")"
  [[ "$kind" == source ]] || nov "Gradle failed (exit ${rc}, ${kind}); not a source error, no verdict. Log: ${W}/out/gradle.log"
  ws_error "Gradle reports a source error at ${TAG} (exit ${rc})."
  ws_results_block "$APP_ID" "${SIGNER:-N/A}" "$VNAME" "${VCODE:-N/A}" ftbfs "$APP_HASH" "$COMMIT" "(no build to compare: Gradle source error at ${TAG}; log ${W}/out/gradle.log)"
  ws_write_yaml ftbfs "Bitkey ${VNAME} (${MODE}): Gradle failed at tag ${TAG}, commit ${COMMIT}, with a compiler or resource error." "${HASHES[@]}"
  exit 1
fi
ws_ok "Gradle succeeded."

ws_section "BUILD RECORD (ws-buildlock 0.5.3, verdict unaffected)"
# Staged first, promoted only when valid: ABS uploads any build-lock/build-lock.json in its build dir.
blf="${W}/out/bl/build-lock.json" bl_n=0 bl_c=0 bl_rc=1
if [[ "$bl" == 1 && -f "$blf" && ! -L "$blf" ]] && ! grep -q 'nothing recorded' "${W}/out/build-lock.log" \
  && [[ -z "$(find "${W}/out/bl" -type l -print -quit 2>/dev/null)" ]]; then
  ws_track_container "bitkey-${WS_RUN_ID}-blcheck"
  bl_n="$(ws_ctr run --rm --name "bitkey-${WS_RUN_ID}-blcheck" -v "${W}/out/bl:/b:ro" "$PY_IMG" python3 -I -c "$BL_CHECK" \
    /b/build-lock.json "$APP_ID" "$VNAME" "$COMMIT" 2> "${W}/build-lock-check.log")" && bl_rc=0
fi
[[ "$bl_rc" -ne 0 ]] || read -r bl_n bl_c <<< "$bl_n"
if [[ "$bl_rc" -eq 0 && "$bl_n" =~ ^[1-9][0-9]*$ ]] && mv -T "${W}/out/bl" "${W}/build-lock"; then
  BUILD_LOCK_FILE="${W}/build-lock/build-lock.json"
  ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (${bl_n} Gradle artifacts, ${bl_c} Rust packages, sha256 $(ws_sha256 "$BUILD_LOCK_FILE"))"
  [[ "$bl_c" =~ ^[1-9][0-9]*$ ]] || ws_warn "build-lock.json lists no Rust packages, but the build downloads some."
  grep '^\[WARN\]' "${W}/out/build-lock.log" | head -n 5 || true
else
  ws_warn "No usable build-lock.json (see ${W}/out/build-lock.log, ${W}/build-lock-check.log)."
fi

ws_section "BUILT APKS"
if [[ "$MODE" == play ]]; then
  [[ -s "${W}/out/app-customer.aab" ]] || nov "Gradle left no app-customer.aab."
  ws_fetch "$BUNDLETOOL_URL" "${W}/tools/bundletool.jar" "$BUNDLETOOL_SHA256"
  # Device profile of the official set: its ABI, density and language splits; sdkVersion = base.apk's
  # minSdkVersion, which Play sets to the variant's floor (24, 29 or 32), so bundletool renders that variant.
  dens=480 locs=""
  for f in "${W}"/official/source/split_config.*.apk; do
    s="${f##*/split_config.}"; s="${s%.apk}"
    case "$s" in
      arm64_v8a|armeabi_v7a|x86_64|x86) ;;
      xxxhdpi) dens=640 ;; xxhdpi) dens=480 ;; xhdpi) dens=320 ;; hdpi) dens=240 ;; mdpi) dens=160 ;; ldpi) dens=120 ;; tvdpi) dens=213 ;;
      *) locs+="${locs:+, }\"${s//_/-}\"" ;;
    esac
  done
  printf '{"supportedAbis": ["%s"], "screenDensity": %s, "sdkVersion": %s, "supportedLocales": [%s]}\n' \
    "$ARCH" "$dens" "${MSDK:-${TSDK:-35}}" "${locs:-\"en\"}" > "${W}/device-spec.json"
  ws_info "device-spec.json: $(cat "${W}/device-spec.json")"
  run "$IMG" bundletool 'java -jar tools/bundletool.jar build-apks --bundle=out/app-customer.aab --output=built/b.apks \
    --device-spec=device-spec.json --mode=default && mkdir built/x && unzip -qq built/b.apks -d built/x \
    && find built/x -name "*.apk" -exec mv {} built/apks/ \;' || nov "bundletool could not make the splits."
else
  mapfile -t b < <(find "${W}/out/apk" -name '*.apk')
  [[ "${#b[@]}" -eq 1 ]] || nov "Gradle left ${#b[@]} emergency APKs, expected 1."
  cp "${b[0]}" "${W}/built/apks/app.apk"
fi
ls -l "${W}/built/apks" | tail -n +2

ws_section "COMPARE"
read -r -d '' CMP_SH <<'EOF' || true
set -o pipefail
A="/opt/android-sdk/build-tools/$1/aapt2"
nm() { case "$1" in base.apk|base-master.apk) echo base ;; base-*.apk) n="${1#base-}"; echo "${n%.apk}" ;;
  split_config.*.apk) n="${1#split_config.}"; echo "${n%.apk}" ;; *) echo app ;; esac; }
# Manifest minus line numbers, Play's labels (meta-data blocks, split-type attributes) and bundletool's isSplitRequired.
MF='function fl(){ if (ib && b !~ /com\.android\.(vending\.derived\.apk\.id|stamp\.(source|type))/) print b; ib=0; b="" }
{ sub(/ \(line=[0-9]+\)/, "") }
ib && /^ *A: / { b = b "\n" $0; next }
{ fl() }
/^ *E: meta-data/ { b = $0; ib = 1; next }
/:(requiredSplitTypes|splitTypes|isSplitRequired)\(/ { next }
{ print }
END { fl() }'
mkdir -p cmp u/o u/b; : > cmp/counted.txt; : > cmp/accepted.txt
for f in official/source/*.apk; do cp "$f" "u/o/$(nm "${f##*/}").apk"; done
for f in built/apks/*.apk; do cp "$f" "u/b/$(nm "${f##*/}").apk"; done
for f in u/o/*.apk u/b/*.apk; do unzip -qq -o "$f" -d "${f%.apk}"; [ $? -le 1 ] || exit 3; done
for n in $( (ls u/o; ls u/b) | sed -n 's/\.apk$//p' | sort -u); do
  [ -f "u/o/$n.apk" ] || { echo "$n: split only in our build" >> cmp/counted.txt; continue; }
  [ -f "u/b/$n.apk" ] || { echo "$n: split only in the official set" >> cmp/counted.txt; continue; }
  diff -qr "u/o/$n" "u/b/$n" > "cmp/diff-$n.txt"; [ $? -le 1 ] || exit 4
  while IFS= read -r l; do
    case "$l" in
      "Only in u/o/$n/META-INF: "*)
        case "${l##*: }" in *.SF|*.RSA|*.DSA|*.EC|MANIFEST.MF) echo "$n: META-INF/${l##*: } (official signing file)" >> cmp/accepted.txt; continue ;; esac ;;
      "Only in u/o/$n: stamp-cert-sha256") echo "$n: stamp-cert-sha256 (Play source stamp)" >> cmp/accepted.txt; continue ;;
      "Files u/o/$n/resources.arsc and "*) echo "$n" >> cmp/arsc-todo.txt; continue ;;
      "Files u/o/$n/AndroidManifest.xml and "*)
        for s in o b; do "$A" dump xmltree "u/$s/$n.apk" --file AndroidManifest.xml | awk "$MF" > "cmp/mf-$s-$n.txt" || exit 5; done
        diff "cmp/mf-o-$n.txt" "cmp/mf-b-$n.txt" > "cmp/mf-$n.diff" \
          && { echo "$n: AndroidManifest.xml equal after removing Play's labels and isSplitRequired" >> cmp/accepted.txt; continue; } ;;
    esac
    echo "$n: $l" >> cmp/counted.txt
  done < "cmp/diff-$n.txt"
done
EOF
run "$IMG" compare "$CMP_SH" sh "$BT" "$MODE" || nov "The comparison step failed (exit $?)."
# D6: a resources.arsc that differs is decoded with apktool (WS image); equal res/ trees = accepted.
if [[ -s "${W}/cmp/arsc-todo.txt" ]]; then
  run "$WS_IMG" apktool 'while read -r n; do
    for s in o b; do apktool d -f -s -q "u/$s/$n.apk" -o "dec/$s-$n" > /dev/null 2>&1 || exit 6; done
    diff -r "dec/o-$n/res" "dec/b-$n/res" > "cmp/arsc-$n.txt"; r=$?; [ $r -le 1 ] || exit 7
    if [ $r -eq 0 ]; then echo "$n: resources.arsc bytes differ; apktool-decoded res/ trees are equal" >> cmp/accepted.txt
    else echo "$n: resources.arsc: $(grep -c "^[<>]" "cmp/arsc-$n.txt") decoded lines differ (cmp/arsc-$n.txt)" >> cmp/counted.txt; fi
  done < cmp/arsc-todo.txt' || nov "apktool could not decode resources.arsc (exit $?)."
fi
COUNTED="$(grep -c '' "${W}/cmp/counted.txt" || true)"
ACCEPTED="$(grep -c '' "${W}/cmp/accepted.txt" || true)"
ws_info "Accepted (${ACCEPTED}):"; sed 's/^/  /' "${W}/cmp/accepted.txt"
ws_info "Counted (${COUNTED}):"; ws_diff_preview "${W}/cmp/counted.txt"
# C11: where each ready-made library is in the official files, and the list a program can read. Information only.
RMJ="${W}/out/ready-made-libraries.json" LIBS="" sep=""
rm -rf -- "$RMJ"; echo "[" > "$RMJ"
while IFS='|' read -r p n v src h; do
  a="$(basename "$(dirname "$p")")" use="not in the official files compared here"
  if [[ "$n" == bdk-android ]]; then use="$AAR_USE"
  else
    for d in "${W}"/u/o/*/lib/"$a"; do
      [[ -f "$d/$n" ]] || continue
      if [[ "$(ws_sha256 "$d/$n")" == "$h" ]]; then use="in the official app, unchanged"; else use="in the official app, but another file"; fi
    done
    n="${a}/${n}"
  fi
  LIBS+="${LIBS:+$'\n'}${n} ${v}: sha256 ${h}; ${use}"
  printf '%s {"name": "%s", "version": "%s", "source": "%s", "path": "%s", "sha256": "%s", "use": "%s"}' "$sep" "$n" "$v" "$src" "$p" "$h" "$use" >> "$RMJ"; sep=$',\n'
done < "$RML"
printf '\n]\n' >> "$RMJ"
ws_info "Ready-made libraries:"; sed 's/^/  /' <<< "${LIBS:-none}"
# Closed libraries our build puts in: Google's NAME.properties in the APK's root. Left out: the open-source ones (Apache 2.0).
for f in "${W}"/u/b/{app,base}/*.properties; do
  [[ -f "$f" ]] || continue
  n="$(sed -n 's/^client=\([A-Za-z0-9._-]*\).*/\1/p' "$f" | head -n1)" v="$(sed -n 's/^version=\([A-Za-z0-9._-]*\).*/\1/p' "$f" | head -n1)"
  case "$n" in ''|firebase-annotations|firebase-components|firebase-datatransport|firebase-encoders*|transport-*) ;; *) CLOSED+="${CLOSED:+, }${n} ${v}" ;; esac
done
ws_info "Closed libraries from Google that our build puts in too: ${CLOSED:-none}"

ws_section "RESULT"
if [[ "$COUNTED" -eq 0 ]]; then verdict=reproducible; ws_ok "VERDICT: REPRODUCIBLE"
else verdict=not_reproducible; ws_warn "VERDICT: NOT REPRODUCIBLE (${COUNTED} counted difference(s))"; fi
d="Counted differences: ${COUNTED}; accepted: ${ACCEPTED} (listed below)."$'\n'
[[ ! -s "${W}/cmp/counted.txt" ]] || d+="$(head -n5 "${W}/cmp/counted.txt")"$'\n'
d+="Full lists: ${W}/cmp/counted.txt, ${W}/cmp/accepted.txt"$'\n'
d+=$'\n'"Revision, tag (and its signature):"$'\n'"Tag ${TAG} (${ttype}) at commit ${COMMIT}; ${COMMIT_SIG}."
echo ""
ws_results_block "$APP_ID" "${SIGNER:-N/A}" "$VNAME" "${VCODE:-N/A}" "$verdict" "$APP_HASH" "$COMMIT" "$d"
echo ""
if [[ "$MODE" == play ]]; then echo "appHash is the official base.apk. Every official split (sha256):"; sed 's/^/  /' <<< "${SPLITS%$'\n'}"
else echo "appHash is the official GitHub APK Bitkey-app-${VERSION}.apk."; fi
echo "Accepted:"; sed 's/^/  /' "${W}/cmp/accepted.txt"
echo "Build variables: from ${bvsrc}; ${BV_NOTE}."
echo "Dockerfile patches applied: ${PATCHES:-none}; not needed: ${NOT_NEEDED:-none}."
[[ -z "$EAH" ]] || echo "Build variables name the GitHub (emergency) APK sha256: ${EAH}"
echo "Ready-made libraries in the repository (C11; listed, not rebuilt, no effect on the verdict):"; sed 's/^/  /' <<< "${LIBS:-none}"
echo "The same list for programs (attach as output file): ${RMJ}"
echo "$MAC"
echo "Closed libraries from Google that our build puts in too (information, no effect on the verdict): ${CLOSED:-none}."
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Workspace: ${W}"
ws_write_yaml "$verdict" "Bitkey ${VNAME} (${MODE}, ${ARCH}) vs tag ${TAG}, commit ${COMMIT}.
Build: the tag's verifiable-build Dockerfile, $([[ "$MODE" == play ]] && echo "bundleCustomer, bundletool splits for the official set's device profile" || echo assembleEmergency); patches: ${PATCHES:-none}. Build variables from ${bvsrc}; ${BV_NOTE}.
Compared: every file of every APK pair. Counted differences: ${COUNTED}. Accepted: ${ACCEPTED} (signing files, Play stamp and labels, resources.arsc equal when decoded by apktool).
Ready-made libraries in the repository (listed, not rebuilt, no effect on the verdict):
${LIBS:-none}
${MAC}
Closed libraries from Google that our build puts in too (information, no effect on the verdict): ${CLOSED:-none}." "${HASHES[@]}"
[[ "$verdict" == reproducible ]] && exit 0
exit 1
