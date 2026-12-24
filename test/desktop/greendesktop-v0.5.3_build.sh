#!/usr/bin/env bash
# greendesktop-v0.5.3_build.sh - Blockstream Green Desktop (green_qt) reproducible build verification
# Version:          v0.5.3
# Last modified by: Claude Fable 5.2 for Danny Garcia
# Last modified on: 2026-12-04
# Organization:     WalletScrutiny.com
# App ID:           blockstreamgreen
# Project:          https://github.com/Blockstream/green_qt
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit.
# Steps: get the official Blockstream-x86_64.AppImage (download or --binary); verify SHA256SUMS.asc with
#   Blockstream's key (fingerprint below) and the AppImage's hash in it; clone the tag; build upstream's
#   ci/linux-x86_64 image recipe (GDK, LWK, GLSDK and the rest from source); build the app with
#   upstream's tools/ci/build.sh; package with upstream's tools/appimage.sh; compare.
# Verdict: reproducible only if our AppImage is the official file byte for byte (same sha256). If not, every
#   difference is listed: files, symlinks, modes and types of the unpacked trees; per SquashFS entry the stored
#   mode, owner, time (to the minute) and link target; the runtime stub without its MD5 field. The rules below
#   say which lines can decide; the stub line never does. If the files differ and no line does, that decides
#   only when no tool was substituted. The official AppImage is never run: our runtime file and unsquashfs
#   read it, with no network.
# Changes to upstream's recipe, all mechanical: base image pinned by digest; Qt from the open Qt repository
#   (aqtinstall, its own dependency selection) instead of the JWT-gated online installer, version and modules
#   read from upstream's Dockerfile, qtshadertools named explicitly; an extension package with its own build
#   number (qtwebengine, 3.7.0) comes from its own repository folder, published sha1 checked. Ubuntu packages
#   come from snapshot.ubuntu.com as of the author date of the commit that last changed LINUX_IMAGE (upstream's
#   CI image digest) in ci/linux-x86_64.yml.
# GREENLIGHT_DEVELOPER_CERT/KEY and COUNTLY_APP_KEY_PROD are CI variables from 3.7.0 on. Their values are public
#   in upstream's release_3.6.1 tree (commit and sha256 pinned). Each is used only if the official executable
#   holds that same value (nothing is read out of it); otherwise a fixed placeholder of the same length. The
#   sentry DSN (a public client address) is read from the official executable. The source is cloned under
#   umask 0000, as GitLab's runner does, into /builds/blockstream/green/green_qt: GitLab's default folder for
#   upstream's project path, which the official macOS crashpad_handler shows; the debug sections hold it.
# AppImage tools: upstream's pinned download script runs first; a stale pin (upstream pins rolling
#   "continuous" assets) falls back to today's asset. Each tool is listed as matching or SUBSTITUTED. With a
#   SUBSTITUTED tool the verdict never rests on what the tool may have changed: it needs a differing .text or
#   .rodata section between the official file and our file from before packaging, or a stored value of an
#   entry created after the only substituted tool, linuxdeploy, had finished (a wrapper lists the entries
#   present then). Otherwise no verdict. Stored values of Qt entries never decide.
# Build IDs: a file that differs from the official one only inside its Build ID never decides: the ID is the
#   linker's hash over its whole output, including parts that are not shipped (debug sections with the build
#   folder, local symbol names). liblwk.so: one crate in it (age) compiles to one of two outputs by chance and
#   only the ID shows it, so upstream's lwk step is repeated, unchanged, until the ID is the official file's
#   (at most 10 times).
# With placeholders the executable never counts. Qt files found on one side only never count: they may come
#   from the Qt installer used here.
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything not shown to be the app source's
#   fault: network, registry, runtime, host, dependency image, signature or checksum failure, packaging (#1036).
#   ftbfs only when the app's own compile step failed with compiler diagnostics, all of them in files of the
#   source tree, and no placeholder was used; a link, Qt or system header error may come from the image.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_NAME="greendesktop-v0.5.3_build.sh"
SCRIPT_VERSION="v0.5.3"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"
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

APP_ID="blockstreamgreen"
REPO="https://github.com/Blockstream/green_qt.git"
RELEASES="https://github.com/Blockstream/green_qt/releases/download"
APPIMAGE="Blockstream-x86_64.AppImage"
# ubuntu:jammy, linux/amd64 manifest of 2026-11-14 (upstream: FROM ubuntu:jammy).
BASE_IMAGE="docker.io/library/ubuntu@sha256:b682e31336cc8e0a73ed91ab32b7a95e32591c5ff09994490a20accf9b3600f9"
# Blockstream's release-signing key (GreenAddress Team), full fingerprint.
KEY_FPR="04BEBF2E35A2AF2FFDF1FA5DE7F054AA2E76E792"
# AppImage runtime stub; appimagetool fetches it unchecked unless given --runtime-file. Asset of 2026-12-03.
RUNTIME_URL="https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-x86_64"
RUNTIME_SHA256="617aa77314d57c8b8e4fae9c3f0b35af7b30d5529cb69e98f64f92510ed98a46"

# Public values in upstream's release_3.6.1 tree; only their sha256 is kept here.
PUB_COMMIT="7e52ad81ffa4672a33eac605ef9956fa2dd97ba5"
PUB_CERT_SHA256="92ba6ddcd7b42601a78a41c86768935a51e0724f0d15f76d668de28a0fc420fa"
PUB_KEY_SHA256="68be92d715a04116953b7b74136a296c5462bcaf6d27ab9cf17c090cc583f7d5"
PUB_COUNTLY_SHA256="bf2d2d6f2f30e0dc902bf1cd0503885c47bbfdac28b38155fece16d97c45172d"
PUB_COUNTLY_DEV_SHA256="a256bacba815e1ac490ef2c4a981a75929359355e6e881baff61ce32ef2d65dc"

# Upstream's $CI_PROJECT_DIR; the app is built there.
CO="/builds/blockstream/green/green_qt"

usage() {
  cat <<'USAGE'
greendesktop-v0.5.3_build.sh - verify the Blockstream Green Desktop Linux AppImage

  --version   Required. App version, e.g. 3.7.0 (source tag release_VERSION)
  --binary    Optional. The official Blockstream-x86_64.AppImage, or a directory holding it.
              Without it the AppImage is downloaded
  --arch      x86_64-linux-gnu (default, the only one)
  --type      appimage (default, the only one)

Example: greendesktop-v0.5.3_build.sh --version 3.7.0
USAGE
}

# ---- Arguments ----
VERSION="" BINARY="" TYPE="" ARCH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    --type)    ws_require_value "$1" "${2:-}"; TYPE="$2"; shift 2 ;;
    --arch)    ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
    --help) usage; exit 0 ;;
    *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

ws_refuse_root
[[ -n "$VERSION" ]] || { usage; ws_invalid "--version is required"; }
VERSION="${VERSION#v}"; VERSION="${VERSION#release_}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9]+)?$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 3.7.0)"
[[ "${ARCH:=x86_64-linux-gnu}" == x86_64-linux-gnu ]] || ws_invalid "unsupported --arch '$ARCH' (only x86_64-linux-gnu)"
[[ "${TYPE:=appimage}" == appimage ]] || ws_invalid "unsupported --type '$TYPE' (only appimage)"
if [[ -n "$BINARY" ]]; then
  if [[ -d "$BINARY" ]]; then
    [[ -f "$BINARY/$APPIMAGE" ]] || ws_invalid "no $APPIMAGE in directory $BINARY"
    BINARY="$BINARY/$APPIMAGE"
  fi
  [[ -f "$BINARY" ]] || ws_invalid "--binary not found: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
fi

ws_install_traps
ws_results_init
ws_engine
ws_workspace greendesktop "$VERSION"
W="$WS_WORKDIR" SRC="${WS_WORKDIR}/src" OUT="${WS_WORKDIR}/out" TAG="release_${VERSION}"
mkdir "$OUT"
RUN_TAG="$(ws_sanitize "${VERSION}-${WS_RUN_ID}")"
TOOLS_IMG="localhost/ws-greendesktop-tools:${RUN_TAG}" BUILD_IMG="localhost/ws-greendesktop:${RUN_TAG}"
BUILD_CTR="ws-greendesktop-${RUN_TAG}"
# Stage images of a failed build carry this run's label; they are removed at the end.
ws_cleanup_hook() {
  local i
  [[ "$WS_KEEP" != 1 ]] || return 0
  ws_ctr rm -f "$BUILD_CTR" &>/dev/null || true
  for i in $(ws_ctr images -aq --filter "label=ws_run=${RUN_TAG}" 2>/dev/null | sort -u); do
    ws_ctr rmi -f "$i" &>/dev/null || true
  done
}

# ---- Tools image ----
ws_section "Tools image"
ws_ctr pull "$BASE_IMAGE" > /dev/null || ws_no_verdict "could not pull $BASE_IMAGE"
WS_CHOWN_IMAGE="$BASE_IMAGE"   # public image, kept
BUILD_FLAGS=(--no-cache)
[[ "$WS_ENGINE" == docker ]] || BUILD_FLAGS+=(--force-rm --layers=false)
mkdir "$W/tools"
cat > "$W/tools/Dockerfile" <<EOF
FROM ${BASE_IMAGE}
LABEL ws_run=${RUN_TAG}
RUN apt-get update -qq && apt-get install -yqq --no-install-recommends git ca-certificates curl gnupg binutils squashfs-tools && rm -rf /var/lib/apt/lists/*
RUN mkdir -m 755 /key && cd /key && curl -fsSL --retry 3 -o key.asc 'https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x${KEY_FPR}' && chmod 644 key.asc
EOF
ws_track_image "$TOOLS_IMG"; WS_CHOWN_IMAGE="$BASE_IMAGE"
ws_ctr build "${BUILD_FLAGS[@]}" -t "$TOOLS_IMG" "$W/tools" < /dev/null > "$W/build_tools.log" 2>&1 \
  || ws_no_verdict "could not build the tools image (git, curl, gpg, readelf, unsquashfs, signing key). See $W/build_tools.log"
TOOLS_FLAGS=(--rm -e HOME=/tmp -e GIT_TERMINAL_PROMPT=0 -v "$W:/w" -w /w --entrypoint sh)
[[ "$WS_ENGINE" == podman ]] || TOOLS_FLAGS+=(--user "$(id -u):$(id -g)")
tools() { local s="$1"; shift; ws_ctr run "${TOOLS_FLAGS[@]}" "$TOOLS_IMG" -c "$s" sh "$@" < /dev/null; }
# peek SCRIPT FILE: reads an AppImage in out/, no network, read-only mount. $off: where its SquashFS starts.
PEEK_FLAGS=(--rm --network none -e HOME=/tmp -v "$OUT:/o:ro" -w /tmp --entrypoint sh)
[[ "$WS_ENGINE" == podman ]] || PEEK_FLAGS+=(--user "$(id -u):$(id -g)")
OFF_SH='f="/o/$1"; off="$(readelf -h "$f" | awk "/Start of section headers/ {o = \$5} /Size of section headers/ {s = \$5} /Number of section headers/ {n = \$5} END {print o + s * n}")"
'
peek() { local s="$1"; shift; ws_ctr run "${PEEK_FLAGS[@]}" "$TOOLS_IMG" -c "$OFF_SH$s" sh "$@" < /dev/null; }
# Per entry: mode, owner, time, path, link target (sizes: see the file comparison); then the stub.
LIST_SH='unsquashfs -UTC -lln -o "$off" "$f" | sed -E "s/^([^ ]+ +[^ ]+) +[0-9]+ /\1 /"
  set -- $(readelf -SW "$f" | sed -n "s/^ *\[ *[0-9]*\] \.digest_md5 *PROGBITS *[0-9a-f]* *\([0-9a-f]*\) \([0-9a-f]*\) .*/\1 \2/p")
  lo=$((0x${1:-0})) n=$((0x${2:-0}))
  echo "runtime stub, $off bytes, without its MD5 field: $({ head -c "$lo" "$f"; tail -c +$((lo + n + 1)) "$f" | head -c $((off - lo - n)); } | sha256sum | cut -c1-64)"'

# fetch URL FILE: 0 ok; 1 the server says it does not exist (404); anything else ends with no verdict.
fetch() {
  local out rc=0
  out="$(tools 'code="$(curl -sSL --retry 3 --max-time 1800 -o "$2.part" -w "%{http_code}" "$1")" || { rm -f "$2.part"; exit 20; }
    case "$code" in
      200) mv "$2.part" "$2" ;;
      404) rm -f "$2.part"; exit 21 ;;
      *) rm -f "$2.part"; echo "$code"; exit 22 ;;
    esac' "$1" "$2")" || rc=$?
  case "$rc" in
    0) return 0 ;;
    21) return 1 ;;
    *) ws_no_verdict "download failed (${rc}${out:+, HTTP $out}): $1" ;;
  esac
}

# ---- Official release ----
ws_section "Official release"
OFFICIAL="$OUT/official-${APPIMAGE}"
if [[ -n "$BINARY" ]]; then
  cp "$BINARY" "$OFFICIAL"
  echo "Using provided file: $BINARY"
else
  fetch "${RELEASES}/${TAG}/${APPIMAGE}" "out/official-${APPIMAGE}" || ws_invalid "release ${TAG} has no ${APPIMAGE} on GitHub"
  echo "Downloaded ${RELEASES}/${TAG}/${APPIMAGE}"
fi
APP_HASH="$(ws_sha256 "$OFFICIAL")"
echo "Official sha256: $APP_HASH"
fetch "${RELEASES}/${TAG}/SHA256SUMS.asc" SHA256SUMS.asc || ws_no_verdict "release ${TAG} publishes no SHA256SUMS.asc"
# The hash list is read from the verified clear text only, never from the .asc.
tools 'export GNUPGHOME=/tmp/gh; mkdir -m 700 "$GNUPGHOME" && gpg --batch -q --import /key/key.asc || exit 10
  gpg --batch --status-fd 1 --output SHA256SUMS.verified --decrypt SHA256SUMS.asc > gpg_status.txt 2>/dev/null' \
  || ws_no_verdict "SHA256SUMS.asc could not be verified with Blockstream's key"
grep -q '^\[GNUPG:\] GOODSIG ' "$W/gpg_status.txt" && grep -qE "^\[GNUPG:\] VALIDSIG .* ${KEY_FPR}\$" "$W/gpg_status.txt" \
  || ws_no_verdict "SHA256SUMS.asc has no good signature by ${KEY_FPR}"
WANT="$(awk -v n="$APPIMAGE" '{f=$2; sub(/^\*/, "", f); sub(/^\.\//, "", f)} f == n {print $1}' "$W/SHA256SUMS.verified")"
[[ "$WANT" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "no single sha256 for ${APPIMAGE} in the signed SHA256SUMS"
[[ "$WANT" == "$APP_HASH" ]] || ws_no_verdict "${APPIMAGE} is ${APP_HASH}, but the signed SHA256SUMS says ${WANT}"
SIG_STATUS="SHA256SUMS.asc: good signature by ${KEY_FPR}; it lists this ${APPIMAGE}"
echo "$SIG_STATUS"

# ---- Source ----
ws_section "Source"
rc=0
SRC_INFO="$(tools '
  git ls-remote --exit-code --tags "$1" "refs/tags/$2" > /dev/null; r=$?
  [ "$r" != 2 ] || exit 11
  [ "$r" = 0 ] || exit 10
  git -c advice.detachedHead=false clone --quiet --branch "$2" "$1" src || exit 10
  cd src || exit 10
  t="$(git cat-file -t "refs/tags/$2")"
  printf "%s %s " "$(git rev-parse HEAD)" "$t"
  if git cat-file commit HEAD | grep -q "^gpgsig"; then printf "signed "; else printf "unsigned "; fi
  if [ "$t" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then echo signed; else echo unsigned; fi
' "$REPO" "$TAG")" || rc=$?
case "$rc" in
  0) ;;
  11) ws_invalid "tag ${TAG} not found in ${REPO}" ;;
  *) ws_no_verdict "could not clone ${REPO} at ${TAG} (exit $rc)" ;;
esac
read -r COMMIT TAG_OBJ COMMIT_SIG TAG_SIG <<< "$SRC_INFO"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || ws_no_verdict "could not read the commit of ${TAG}"
case "$TAG_OBJ" in tag) TAG_TYPE=annotated ;; *) TAG_TYPE=lightweight ;; esac
echo "${TAG} (${TAG_TYPE} tag) = ${COMMIT}"
# Ubuntu packages as of the commit that last changed upstream's CI image digest (author date).
SNAP="$(tools 'cd src && TZ=UTC git log -1 --date=format-local:%Y%m%dT%H%M%SZ --format=%ad -G"LINUX_IMAGE:" -- ci/linux-x86_64.yml')" || SNAP=""
[[ "$SNAP" =~ ^20[0-9]{6}T[0-9]{6}Z$ ]] || ws_no_verdict "no commit in ${TAG} sets LINUX_IMAGE in ci/linux-x86_64.yml"
echo "Ubuntu packages: snapshot.ubuntu.com/ubuntu/${SNAP}"

cat > "$W/install_qt.sh" <<'QT_EOF'
#!/bin/bash
# Installs the Qt that upstream's Dockerfile names, from the open Qt repository.
set -euo pipefail
F=/upstream.Dockerfile
id="$(grep -oE 'qt\.qt6\.[0-9]+\.linux_gcc_64' "$F" | head -n1 | cut -d. -f3)"
[[ "$id" =~ ^6[0-9]{3}$ ]] || { echo "[WS] no usable qt.qt6.NNNN.linux_gcc_64 id in upstream's Dockerfile: '$id'"; exit 1; }
v="${id:0:1}.${id:1:2}.${id:3:1}"
# Four digits are read as 6.MM.P; upstream's own PATH line must agree.
grep -q "/qt/${v}/gcc_64/bin" "$F" || { echo "[WS] upstream's PATH does not use Qt $v (id $id)"; exit 1; }
modules=() ext=()
while IFS= read -r m; do modules+=("$m"); done < <(grep -oE "qt\.qt6\.${id}\.addons\.[a-z0-9]+" "$F" | sed 's/.*\.addons\.//' | awk '!s[$0]++')
while IFS= read -r e; do ext+=("$e"); done < <(grep -oE "extensions\.[a-z0-9]+\.${id}(\.[0-9]+)?\.linux_gcc_64" "$F" | awk '!s[$0]++')
n="$(grep -cE '^ +(qt|extensions)\.[a-z0-9.]+' "$F")"
[[ "$n" == $((1 + ${#modules[@]} + ${#ext[@]})) ]] || { echo "[WS] $n packages in upstream's Qt list, only $((1 + ${#modules[@]} + ${#ext[@]})) understood"; exit 1; }
modules+=(qtshadertools)
for e in ${ext[@]+"${ext[@]}"}; do
  IFS=. read -r _ name _ build _ <<< "$e"
  [[ "$build" =~ ^[0-9]+$ ]] || modules+=("$name")
done
echo "[WS] Qt $v, modules: ${modules[*]}, extensions: ${ext[*]:-none}"
python3 -m venv /aqt-venv
/aqt-venv/bin/pip install --no-cache-dir aqtinstall==3.3.0
/aqt-venv/bin/aqt install-qt linux desktop "$v" linux_gcc_64 --outputdir /qt -m "${modules[@]}"
for e in ${ext[@]+"${ext[@]}"}; do
  IFS=. read -r _ name _ build _ <<< "$e"
  [[ "$build" =~ ^[0-9]+$ ]] || continue
  # The files the online installer takes for this id: Updates.xml names them, each with a .sha1.
  u="https://download.qt.io/online/qtsdkrepository/linux_x64/extensions/${name}/${id}/${build}/x86_64"
  curl -fsSL --retry 3 -o /tmp/Updates.xml "$u/Updates.xml"
  /aqt-venv/bin/python - "$e" "/qt/$v/gcc_64" "@TargetDir@/$v/gcc_64" > /tmp/ext.txt <<'PY'
import sys, xml.etree.ElementTree as E
want, dest, target = sys.argv[1:]
p = [x for x in E.parse("/tmp/Updates.xml").getroot().iter("PackageUpdate") if x.findtext("Name") == want]
if len(p) != 1: sys.exit("[WS] %d packages named %s in Updates.xml" % (len(p), want))
for a in p[0].findtext("DownloadableArchives").split(","):
    a = a.strip()
    t = [o for o in p[0].iter("Operation") if [c.text for c in o.iter("Argument")] == [target, a]]
    if len(t) != 1: sys.exit("[WS] no extract step into %s for %s" % (target, a))
    print(p[0].findtext("Version") + a)
PY
  while IFS= read -r a; do
    curl -fsSL --retry 3 -o /tmp/ext.7z "$u/$e/$a"
    want="$(curl -fsSL --retry 3 "$u/$e/$a.sha1" | grep -oE '[0-9a-f]{40}' | head -n1)"
    got="$(sha1sum /tmp/ext.7z | cut -d' ' -f1)"
    [[ -n "$want" && "$want" == "$got" ]] || { echo "[WS] sha1 of $a is $got, published $want"; exit 1; }
    echo "[WS] $a sha256 $(sha256sum /tmp/ext.7z | cut -d' ' -f1), sha1 as published" | tee -a /qt-extensions.txt
    /aqt-venv/bin/python -m py7zr x /tmp/ext.7z "/qt/$v/gcc_64" > /dev/null
    rm /tmp/ext.7z
  done < /tmp/ext.txt
done
touch /qt-extensions.txt
echo "$v" > /qt-version.txt
echo "${modules[*]} ${ext[*]:-}" > /qt-modules.txt
QT_EOF
cat > "$W/Dockerfile.tools" <<'TOOLS_EOF'
RUN ./download-appimage-binaries.sh || ( \
      echo "[WS] WARNING: upstream's AppImage downloader failed (stale pin or network); using today's assets" && \
      rm -f linuxdeploy-x86_64.AppImage linuxdeploy-plugin-qt-x86_64.AppImage appimagetool-x86_64.AppImage && \
      curl -fsSL -o linuxdeploy-x86_64.AppImage https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-x86_64.AppImage && \
      curl -fsSL -o linuxdeploy-plugin-qt-x86_64.AppImage https://github.com/linuxdeploy/linuxdeploy-plugin-qt/releases/download/continuous/linuxdeploy-plugin-qt-x86_64.AppImage && \
      curl -fsSL -o appimagetool-x86_64.AppImage https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage && \
      chmod +x linuxdeploy-x86_64.AppImage linuxdeploy-plugin-qt-x86_64.AppImage appimagetool-x86_64.AppImage && \
      true \
    ) && \
    sha256sum linuxdeploy-x86_64.AppImage linuxdeploy-plugin-qt-x86_64.AppImage appimagetool-x86_64.AppImage | tee /appimage-tools-used.txt && \
    export APPIMAGE_EXTRACT_AND_RUN=1 && : > /appimage-tools-report.txt && \
    for t in linuxdeploy-x86_64.AppImage linuxdeploy-plugin-qt-x86_64.AppImage appimagetool-x86_64.AppImage; do \
      pinned="$(grep -oE "[0-9a-f]{64}  ${t}" download-appimage-binaries.sh | cut -c1-64 | head -n1)"; \
      used="$(sha256sum "${t}" | cut -c1-64)"; \
      if [ "${pinned}" = "${used}" ]; then state="matches pin"; else state="SUBSTITUTED"; touch /appimage-tools-pins-stale; fi; \
      ver="$( { "./${t}" --version; "./${t}" --plugin-version; } 2>&1 | grep -m1 -E "git (commit|version)" | tr -d '\r' || true)"; \
      echo "${t}: ${state}; pinned ${pinned:-none}; used ${used}; ${ver:-version line unavailable}" >> /appimage-tools-report.txt; \
    done && cat /appimage-tools-report.txt
# Runtime stub, checked here; a wrapper at the path tools/appimage.sh calls hands it to appimagetool.
# linuxdeploy's wrapper runs the same file from the same folder, then lists the AppDir's entries.
ARG APPIMAGE_RUNTIME_URL
ARG APPIMAGE_RUNTIME_SHA256
RUN curl -fsSL -o /appimage-runtime-x86_64 "${APPIMAGE_RUNTIME_URL}" && \
    used="$(sha256sum /appimage-runtime-x86_64 | cut -c1-64)" && \
    if [ "${used}" = "${APPIMAGE_RUNTIME_SHA256}" ]; then state="matches pin"; else state="SUBSTITUTED (pin stale, current asset used)"; touch /appimage-runtime-pin-stale; fi && \
    echo "runtime-x86_64: ${state}; pinned ${APPIMAGE_RUNTIME_SHA256}; used ${used}" | tee -a /appimage-tools-report.txt && \
    mv /appimagetool-x86_64.AppImage /appimagetool-real-x86_64.AppImage && \
    printf '%s\n' '#!/bin/sh' 'exec env TARGET_APPIMAGE=/appimagetool-real-x86_64.AppImage /appimagetool-real-x86_64.AppImage --runtime-file /appimage-runtime-x86_64 "$@"' > /appimagetool-x86_64.AppImage && \
    mv /linuxdeploy-x86_64.AppImage /linuxdeploy-real-x86_64.AppImage && \
    printf '%s\n' '#!/bin/sh' 'cp /linuxdeploy-real-x86_64.AppImage ws-ld.AppImage && env TARGET_APPIMAGE=ws-ld.AppImage ./ws-ld.AppImage "$@"; r=$?' 'find . -path "./*.AppDir*" > /tmp/ws-after-linuxdeploy; exit $r' > /linuxdeploy-x86_64.AppImage && \
    chmod +x /appimagetool-x86_64.AppImage /linuxdeploy-x86_64.AppImage /appimage-runtime-x86_64
TOOLS_EOF
# Upstream's lwk step, repeated unchanged until liblwk.so's Build ID is the official file's.
cat > "$W/Dockerfile.lwk" <<'LWK_EOF'
ARG WS_LWK_ID
RUN . /root/.cargo/env && n=0 && \
    while n=$((n + 1)); tools/buildlwk.sh || exit 1; \
      id="$(readelf -n "$PREFIX/lib/liblwk.so" | grep -oE 'Build ID: [0-9a-f]+' | head -n1 | cut -d' ' -f3)"; \
      echo "[WS] liblwk.so, build $n: Build ID ${id:-none}, official ${WS_LWK_ID:-unknown}"; \
      [ -n "$WS_LWK_ID" ] && [ -n "$id" ] && [ "$id" != "$WS_LWK_ID" ] && [ "$n" -lt 10 ]; do :; done && \
    echo "$n" > /depends/ws-lwk-builds
LWK_EOF
# Base stage; the CA file is needed before ca-certificates is there.
cat > "$W/Dockerfile.base" <<EOF
FROM ${BASE_IMAGE} AS base0
LABEL ws_run=${RUN_TAG}
COPY --from=${TOOLS_IMG} /etc/ssl/certs/ca-certificates.crt /ws-ca.crt
RUN sed -i -E 's#http://(archive|security)\.ubuntu\.com/ubuntu/?#https://snapshot.ubuntu.com/ubuntu/${SNAP}#' /etc/apt/sources.list && ! grep -E '^deb .*(archive|security)\.ubuntu\.com' /etc/apt/sources.list && grep -q '^deb https://snapshot' /etc/apt/sources.list && printf '%s\n' 'Acquire::https::CaInfo "/ws-ca.crt";' 'Acquire::Retries "20";' 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99ws-snapshot
EOF
cat > "$W/inner_build.sh" <<'INNER_EOF'
#!/bin/bash
# Runs in the build image, no network. Writes /out/STAGE (the running step) and, at the end, /out/RESULT.
set -euo pipefail
OUT=/out
APPIMAGE_NAME="Blockstream-x86_64.AppImage"
stage() { echo "$1" > "$OUT/STAGE"; echo "[BUILD] $1"; }
cd "$OUT"

stage "official file"
rm -rf official-extracted squashfs-root
# Our runtime file unpacks both; the official file is not run.
unpack() { TARGET_APPIMAGE="$OUT/$1" /appimage-runtime-x86_64 --appimage-extract >/dev/null; }
unpack "official-${APPIMAGE_NAME}"
export APPIMAGE_EXTRACT_AND_RUN=1
mv squashfs-root official-extracted
bin_path="official-extracted/usr/bin/blockstream"
[ -f "${bin_path}" ] || bin_path="$(find official-extracted -name blockstream -type f | head -1 || true)"
# The sentry DSN is one folded constant in the executable (3.5.0+).
SENTRY_DSN="$(strings "${bin_path}" | grep -oE 'https://[0-9a-zA-Z]+@sentry\.blockstream\.io/[0-9A-Za-z._-]+' | sort -u || true)"
[ "$(printf '%s' "$SENTRY_DSN" | grep -c .)" = 1 ] || { echo "[BUILD] FAIL: no single sentry DSN in the official executable"; exit 1; }
SENTRY_KEY="${SENTRY_DSN#https://}"; SENTRY_KEY="${SENTRY_KEY%%@*}"
SENTRY_PROJECT="${SENTRY_DSN##*/}"
export SENTRY_KEY SENTRY_PROJECT

stage "checkout"
# --no-hardlinks: a plain local clone fails on overlayfs. CO is upstream's folder.
mkdir -p "${CO%/*}"
git config --global --add safe.directory '*'
# umask 0000: GitLab's runner clones so, which leaves 0666 on files linuxdeploy copies with their modes.
(umask 0000; git clone --quiet --no-hardlinks /green_qt "$CO"; cd "$CO"
 git -c advice.detachedHead=false checkout --quiet "${EXPECTED_COMMIT}")
cd "$CO"
[ "$(git rev-parse HEAD)" = "${EXPECTED_COMMIT}" ]
# As upstream's job: Qt by its versioned path first, then the dependency prefix.
export PATH="/qt/$(cat /qt-version.txt)/gcc_64/bin:${PREFIX}/bin:${PATH}" CMAKE_PREFIX_PATH="${PREFIX}:${CMAKE_PREFIX_PATH:-}"

# CI variables (3.7.0+): the public release_3.6.1 value if the official executable holds it, else a placeholder
# (hex of a hash chain, so Qt's resource compiler stores it uncompressed, like the real value).
PLACEHOLDERS="" PUBLIC=""
app="${OUT}/${bin_path}"
public_value() { # NAME: prints the value from PUB_COMMIT, checked against its pinned sha256
  local v="" want=""
  case "$1" in
    GREENLIGHT_DEVELOPER_CERT) want="$PUB_CERT_SHA256"; v="$(git show "${PUB_COMMIT}:assets/greenlight/greenlight_device_cert.txt")" ;;
    GREENLIGHT_DEVELOPER_KEY) want="$PUB_KEY_SHA256"; v="$(git show "${PUB_COMMIT}:assets/greenlight/greenlight_device_key.txt")" ;;
    COUNTLY_APP_KEY_PROD) want="$PUB_COUNTLY_SHA256"; v="$(git show "${PUB_COMMIT}:src/analytics.cpp" | grep -oP 'COUNTLY_APP_KEY_REL\[\] = "\K[0-9a-f]{40}')" ;;
    COUNTLY_APP_KEY_DEV) want="$PUB_COUNTLY_DEV_SHA256"; v="$(git show "${PUB_COMMIT}:src/analytics.cpp" | grep -oP 'COUNTLY_APP_KEY_DEV\[\] = "\K[0-9a-f]{40}')" ;;
  esac
  [ "$(printf %s "$v" | sha256sum | cut -c1-64)" = "$want" ] && printf %s "$v"
}
held() { # NAME VALUE: does the official executable hold it? (The compiler stores the Countly key as 16+16+8.)
  case "$1" in
    COUNTLY_APP_KEY_DEV) true ;;   # not compiled into a production build, so never in the list below
    COUNTLY_APP_KEY_PROD) grep -qaF -- "${2:0:16}" "$app" && grep -qaF -- "${2:16:16}" "$app" && grep -qaF -- "${2:32}" "$app" ;;
    *) grep -qaF -- "$2" "$app" ;;
  esac
}
for x in GREENLIGHT_DEVELOPER_CERT:3808 GREENLIGHT_DEVELOPER_KEY:328 COUNTLY_APP_KEY_PROD:40 COUNTLY_APP_KEY_DEV:40; do
  n="${x%%:*}" len="${x##*:}"
  grep -q "$n" CMakePresets.json || continue
  v=""
  if git merge-base --is-ancestor "$PUB_COMMIT" HEAD 2>/dev/null; then
    v="$(public_value "$n")" || { echo "[BUILD] FAIL: $n in ${PUB_COMMIT} is not the pinned value"; exit 1; }
  fi
  if [ -n "$v" ] && held "$n" "$v"; then [ "$n" = COUNTLY_APP_KEY_DEV ] || PUBLIC="${PUBLIC}$n "
  else
    v="" i=0
    while [ "${#v}" -lt "$len" ]; do v="${v}$(printf 'WalletScrutiny placeholder %s %s' "$n" "$i" | sha256sum | cut -c1-64)"; i=$((i + 1)); done
    v="${v:0:$len}"; PLACEHOLDERS="${PLACEHOLDERS}$n "
  fi
  export "$n=$v"
done
echo "[BUILD] CI values from the public release_3.6.1 tree: ${PUBLIC:-none}; placeholders: ${PLACEHOLDERS:-none}"
# Any other variable the ci preset reads is an unknown input.
unknown="$(sed -n '/"name": "ci",/,/^    }/p' CMakePresets.json | grep -oE '\$env\{[A-Z_0-9]+\}' | sort -u | grep -vE '\{(GREEN_ENV|GREEN_BUILD_ID|CI_COMMIT_BRANCH|SENTRY_KEY|SENTRY_PROJECT|COUNTLY_APP_KEY_DEV|COUNTLY_APP_KEY_PROD|GREENLIGHT_DEVELOPER_CERT|GREENLIGHT_DEVELOPER_KEY)\}' | tr '\n' ' ' || true)"
[ -z "$unknown" ] || { echo "[BUILD] FAIL: unknown build inputs in the ci preset: $unknown"; exit 1; }

# As upstream CI: tracked files get the release commit's time, then tools/ci/build.sh (GREEN_ENV=Production
# for a release_* ref), then tools/appimage.sh. Upstream's ccache settings are copied, its cache is not. No ctest.
SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)"
export SOURCE_DATE_EPOCH
git ls-files -z | xargs -0 touch -d "@${SOURCE_DATE_EPOCH}"
echo "[BUILD] SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH}"
export CI_COMMIT_REF_NAME="release_${GREEN_VERSION}" CI_COMMIT_BRANCH=""
if grep -q 'CMAKE_CXX_COMPILER_LAUNCHER: ccache' ci/linux-x86_64.yml; then
  export CMAKE_CXX_COMPILER_LAUNCHER=ccache CCACHE_DIR="$CO/.ccache" CCACHE_BASEDIR="$CO" CCACHE_NOHASHDIR=1 CCACHE_MAXSIZE=2G
fi
echo "${PLACEHOLDERS:-none}" > "$OUT/PLACEHOLDERS"
stage "app build"
tools/ci/build.sh
[ -f build/blockstream ]
stage "packaging"
mv build/blockstream .
mkdir -p "${OUT}/pre-packaging"
cp -p blockstream "${OUT}/pre-packaging/blockstream"
tools/appimage.sh --plugin-qt "$CO"
sed 's|^\./[^/]*|squashfs-root|' /tmp/ws-after-linuxdeploy > "$OUT/after-linuxdeploy.txt" || true
cp "${APPIMAGE_NAME}" "${OUT}/built-${APPIMAGE_NAME}"

# Unstripped from-source files.
cp -pL "$PREFIX/bin/crashpad_handler" "$PREFIX/lib/liblwk.so" "$PREFIX/lib/libglsdk.so" "$OUT/pre-packaging/" 2>/dev/null || true
(cd "$OUT/pre-packaging" && sha256sum -- * > SHA256SUMS)

stage "comparison"
cd "${OUT}"
rm -rf built-extracted squashfs-root
unpack "built-${APPIMAGE_NAME}"
mv squashfs-root built-extracted
d=0
LC_ALL=C diff -rq --no-dereference official-extracted built-extracted > diff-payload.txt 2> diff-errors.txt || d=$?
[ "$d" -le 1 ] && [ ! -s diff-errors.txt ] || { echo "[BUILD] FAIL: diff exit $d"; cat diff-errors.txt; exit 1; }
(cd official-extracted && find . -printf '%M %y %p -> %l\n' | LC_ALL=C sort) > meta-official.txt
(cd built-extracted && find . -printf '%M %y %p -> %l\n' | LC_ALL=C sort) > meta-built.txt
[ "$(wc -l < meta-official.txt)" -gt 50 ] && [ "$(wc -l < meta-built.txt)" -gt 50 ] || { echo "[BUILD] FAIL: an unpacked AppImage is nearly empty"; exit 1; }
d=0
diff meta-official.txt meta-built.txt > diff-metadata.txt || d=$?
[ "$d" -le 1 ] || { echo "[BUILD] FAIL: diff exit $d"; exit 1; }
grep -E '^[<>]' diff-metadata.txt > diff-metadata-lines.txt || true
# Differing regular files and their differing bytes.
grep -oP '^Files \Kofficial-extracted/.*(?= and built-extracted/)' diff-payload.txt > differing.txt || true
while IFS= read -r f; do
  g="built-extracted/${f#official-extracted/}"
  echo "${f#official-extracted/}: $(stat -c %s "$f") B / $(stat -c %s "$g") B, $( (cmp -l "$f" "$g" 2>/dev/null || true) | wc -l) differing bytes"
done < differing.txt > diff-details.txt
# Files that differ only inside their Build ID: same size, same note place, no differing byte outside the
# ID itself (the note is a 16-byte header, then the ID).
note_at() { readelf -SW "$1" 2>/dev/null | sed -n 's/^ *\[ *[0-9]*\] \.note\.gnu\.build-id  *NOTE  *[0-9a-f]*  *\([0-9a-f]*\) \([0-9a-f]*\) .*/\1 \2/p' | head -n1; }
id_only() {
  local r; r="$(note_at "$1")"
  [ -n "$r" ] && [ "$r" = "$(note_at "$2")" ] && [ "$(stat -c %s "$1")" = "$(stat -c %s "$2")" ] || return 1
  (cmp -l "$1" "$2" 2>/dev/null || true) | head -n "$((0x${r#* } + 1))" | awk -v lo="$((0x${r% *}))" -v n="$((0x${r#* }))" '$1 <= lo + 16 || $1 > lo + n { bad = 1 } END { exit bad || NR == 0 || NR > n }'
}
: > build-id-only.txt
while IFS= read -r f; do
  ! id_only "$f" "built-extracted/${f#official-extracted/}" || echo "${f#official-extracted/}" >> build-id-only.txt
done < differing.txt
# Official files against our files from before packaging, so no packaging tool touched our side. The packaged
# copy must hold the same section, or the file we name is not its source. An unreadable section is no evidence.
: > source-evidence.txt
while IFS=' ' read -r f ours; do
  grep -qxF "official-extracted/$f" differing.txt || continue
  for sec in .text .rodata; do
    rm -f /tmp/official.sec /tmp/ours.sec /tmp/built.sec
    d=2
    if objcopy -O binary --only-section="$sec" "official-extracted/$f" /tmp/official.sec 2>/dev/null &&
       objcopy -O binary --only-section="$sec" "$ours" /tmp/ours.sec 2>/dev/null &&
       objcopy -O binary --only-section="$sec" "built-extracted/$f" /tmp/built.sec 2>/dev/null &&
       [ -s /tmp/official.sec ] && [ -s /tmp/ours.sec ] && cmp -s /tmp/ours.sec /tmp/built.sec; then
      d=0; cmp -s /tmp/official.sec /tmp/ours.sec || d=$?
    fi
    [ "$d" != 1 ] || echo "$f $sec" >> source-evidence.txt
  done
done < <(
  echo "usr/bin/blockstream $OUT/pre-packaging/blockstream"
  echo "usr/bin/crashpad_handler $PREFIX/bin/crashpad_handler"
  (cd official-extracted/usr/bin && find . -maxdepth 1 -type f -name 'libcurl.so*' -printf "usr/bin/%f $PREFIX/lib/%f\n")
  echo "usr/lib/liblwk.so $PREFIX/lib/liblwk.so"
  echo "usr/lib/libglsdk.so $PREFIX/lib/libglsdk.so"
)
cp /appimage-tools-report.txt /qt-version.txt /qt-modules.txt /qt-extensions.txt .
cp /depends/ws-lwk-builds lwk-builds.txt 2>/dev/null || echo 0 > lwk-builds.txt
dpkg-query -W -f '${binary:Package} ${Version}\n' | sort > build-image-packages.txt
pins=upstream
[ ! -f /appimage-tools-pins-stale ] || pins=stale-fallback
[ ! -f /appimage-runtime-pin-stale ] || pins="${pins}+runtime-stale"
{ echo "PINS ${pins}"; echo "PLACEHOLDERS ${PLACEHOLDERS:-none}"; echo "PUBLIC ${PUBLIC:-none}"; echo "DONE"; } > RESULT
stage "done"
INNER_EOF

# ---- Build image ----
ws_section "Build image (upstream's ci/linux-x86_64 recipe), about 30-90 minutes"
# Upstream's own Dockerfile with four replacements: base image (and package source), Qt installer block, AppImage
# tools line, lwk step (repeated; older recipes have none). The first three must be found exactly once; the
# difference from upstream's file is printed.
UP="$SRC/ci/linux-x86_64/Dockerfile" DF="$W/Dockerfile"
for a in '^FROM ubuntu:jammy AS base0$' '^RUN curl -L -O https://download\.qt\.io/.*qt-online-installer' '^ENV PATH="/qt/[0-9.]+/gcc_64/bin/:\$PATH"$' '^RUN \./download-appimage-binaries\.sh$'; do
  [[ "$(grep -cE "$a" "$UP" || true)" == 1 ]] || ws_no_verdict "upstream's ci/linux-x86_64/Dockerfile changed: no single line matching $a"
done
LWK_RE='^RUN \. /root/\.cargo/env && tools/buildlwk\.sh$'
n="$(grep -cE "$LWK_RE" "$UP" || true)"
[[ "$n" -le 1 && "$(grep -c 'buildlwk\.sh *$' "$UP" || true)" == "$n" ]] || ws_no_verdict "upstream's ci/linux-x86_64/Dockerfile changed: its lwk step is not the known line"
# The official liblwk.so's Build ID.
LWK_ID="$(peek 'unsquashfs -q -n -o "$off" -d x "$f" usr/lib/liblwk.so > /dev/null 2>&1
  readelf -n x/usr/lib/liblwk.so 2>/dev/null | grep -oE "Build ID: [0-9a-f]+" | head -n1 | cut -d" " -f3' "official-$APPIMAGE" 2> /dev/null || true)"
[[ "$LWK_ID" =~ ^[0-9a-f]{40}$ ]] || LWK_ID=""
echo "Official liblwk.so Build ID: ${LWK_ID:-none}"
# Nothing but the known Qt installer lines may be in the replaced block.
extra="$(sed -n '/^RUN curl -L -O https:\/\/download\.qt\.io\//,/^ENV PATH="\/qt\//p' "$UP" | grep -vE '^RUN (curl -L -O https://download\.qt\.io/[^ ]+|chmod \+x qt-online-installer-linux-x64-online\.run|\./qt-online-installer-linux-x64-online\.run \\)$|^(ARG QT_INSTALLER_JWT_TOKEN|ENV QT_INSTALLER_JWT_TOKEN=\$\{QT_INSTALLER_JWT_TOKEN\})$|^ +(--root /qt|--accept-licenses --default-answer --confirm-command --accept-obligations|install) \\$|^ +(qt\.qt6|extensions)\.[a-z0-9._]+( \\)?$|^ENV PATH="/qt/' || true)"
[[ -z "$extra" ]] || ws_no_verdict "unknown lines in upstream's Qt block: ${extra:0:200}"
tools 'awk -v base=Dockerfile.base -v qt="$(base64 -w0 install_qt.sh)" -v up="$(base64 -w0 "$1")" -v tools=Dockerfile.tools -v lwk=Dockerfile.lwk '"'"'
  /^FROM ubuntu:jammy AS base0$/ { while ((getline l < base) > 0) print l; next }
  /^RUN curl -L -O https:\/\/download\.qt\.io\/.*qt-online-installer/ { skip = 1
    print "RUN echo " up " | base64 -d > /upstream.Dockerfile && echo " qt " | base64 -d > /install_qt.sh && bash /install_qt.sh" }
  /^ENV PATH="\/qt\// { skip = 0 }
  skip { next }
  /^RUN \.\/download-appimage-binaries\.sh$/ { while ((getline l < tools) > 0) print l; next }
  /^RUN \. \/root\/\.cargo\/env && tools\/buildlwk\.sh$/ { while ((getline l < lwk) > 0) print l; next }
  { print }'"'"' "$1" > Dockerfile || exit 1
  diff "$1" Dockerfile | cut -c1-160' src/ci/linux-x86_64/Dockerfile \
  || ws_no_verdict "could not derive the Dockerfile"
ws_track_image "$BUILD_IMG"; ws_track_container "$BUILD_CTR"; WS_CHOWN_IMAGE="$BASE_IMAGE"
st=(0 0)
ws_ctr build "${BUILD_FLAGS[@]}" \
  --build-arg "APPIMAGE_RUNTIME_URL=${RUNTIME_URL}" --build-arg "APPIMAGE_RUNTIME_SHA256=${RUNTIME_SHA256}" \
  --build-arg "WS_LWK_ID=${LWK_ID}" \
  -f "$DF" -t "$BUILD_IMG" "$SRC" < /dev/null 2>&1 | tee "$W/build_image.log" || st=("${PIPESTATUS[@]}")
[[ "${st[1]}" == 0 ]] || ws_no_verdict "could not write $W/build_image.log"
[[ "${st[0]}" == 0 ]] || ws_no_verdict "the build image failed (exit ${st[0]}); it holds the toolchain and dependencies, not the app. See $W/build_image.log"

# ---- App build, packaging, comparison ----
ws_section "App build"
st=(0 0)
ws_ctr run --rm --name "$BUILD_CTR" --network none -v "$OUT:/out" -v "$SRC:/green_qt:ro" \
  -v "$W/inner_build.sh:/inner_build.sh:ro" -e "GREEN_VERSION=${VERSION}" -e "EXPECTED_COMMIT=${COMMIT}" -e "CO=${CO}" \
  -e "PUB_COMMIT=${PUB_COMMIT}" -e "PUB_CERT_SHA256=${PUB_CERT_SHA256}" -e "PUB_KEY_SHA256=${PUB_KEY_SHA256}" \
  -e "PUB_COUNTLY_SHA256=${PUB_COUNTLY_SHA256}" -e "PUB_COUNTLY_DEV_SHA256=${PUB_COUNTLY_DEV_SHA256}" \
  "$BUILD_IMG" bash -l /inner_build.sh < /dev/null 2>&1 | tee "$W/build_app.log" || st=("${PIPESTATUS[@]}")
[[ "${st[1]}" == 0 ]] || ws_no_verdict "could not write $W/build_app.log"
STAGE="$(cat "$OUT/STAGE" 2>/dev/null || true)"
VERDICT="" DIFF_TEXT=""
if [[ "${st[0]}" != 0 ]]; then
  [[ "${st[0]}" -lt 125 && "$STAGE" == "app build" ]] \
    || ws_no_verdict "failed in step '${STAGE:-start}' (exit ${st[0]}), not shown to be the source's fault. See $W/build_app.log"
  hit="$(grep -m1 -E 'fatal error: .*No such file or directory|No space left|[Cc]annot allocate memory|virtual memory exhausted|Killed|signal terminated program|internal compiler error' "$W/build_app.log" || true)"
  [[ -z "$hit" ]] || ws_no_verdict "app build failed, but not shown to be the source's fault: ${hit:0:160}"
  # Compiler diagnostics must all be in files of the source tree (the build runs in $CO/build), no /../.
  grep -E '^[^ ]+(:[0-9]+)+: (fatal )?error:' "$W/build_app.log" > "$W/diagnostics.txt" || true
  hit="$(grep -m1 -vE "^(${CO}|\.\.)/(app|modules|src|tests)/[^ :]+\.(c|cc|cpp|cxx|h|hpp)(:[0-9]+)+: " "$W/diagnostics.txt" || true)"
  [[ -n "$hit" ]] || hit="$(grep -m1 -E '^[^ :]*/\.\./' "$W/diagnostics.txt" || true)"
  [[ -z "$hit" ]] || ws_no_verdict "app build failed, but not only in the source tree: ${hit:0:160}"
  hit="$(head -n1 "$W/diagnostics.txt")"
  [[ -n "$hit" ]] || ws_no_verdict "app build failed without a compiler diagnostic in a source file. See $W/build_app.log"
  grep -qx none "$OUT/PLACEHOLDERS" 2>/dev/null || ws_no_verdict "app build failed, but with placeholder inputs: ${hit:0:160}"
  VERDICT=ftbfs DIFF_TEXT="App build failed: ${hit:0:200}"
else
  grep -qx DONE "$OUT/RESULT" 2>/dev/null || ws_no_verdict "the build container ended without a result"
  PINS="$(sed -n 's/^PINS //p' "$OUT/RESULT")" PLACEHOLDERS="$(sed -n 's/^PLACEHOLDERS //p' "$OUT/RESULT")" PUBLIC="$(sed -n 's/^PUBLIC //p' "$OUT/RESULT")"
  BUILT_HASH="$(ws_sha256 "$OUT/built-${APPIMAGE}")"
  for s in official built; do
    peek "$LIST_SH" "$s-$APPIMAGE" > "$OUT/list-$s.txt" && [[ "$(wc -l < "$OUT/list-$s.txt")" -gt 50 ]] \
      || ws_no_verdict "could not list the SquashFS of the $s AppImage"
  done
  diff "$OUT/list-official.txt" "$OUT/list-built.txt" | grep '^[<>]' > "$OUT/diff-archive.txt" || true
  N_FILES="$(wc -l < "$OUT/diff-payload.txt")" N_META="$(wc -l < "$OUT/diff-metadata-lines.txt")" N_ARCH="$(wc -l < "$OUT/diff-archive.txt")"
  cat "$OUT/diff-payload.txt" "$OUT/diff-metadata-lines.txt" "$OUT/diff-archive.txt" > "$W/diff_full.txt"
  EVIDENCE="$(tr '\n' ';' < "$OUT/source-evidence.txt")"
  LWK_N="$(cat "$OUT/lwk-builds.txt")" ID_ONLY="$(tr '\n' ' ' < "$OUT/build-id-only.txt" | sed 's/ $//')"
  LWK_NOTE="no lwk step ran in upstream's recipe"
  if [[ "$LWK_N" =~ ^[1-9][0-9]*$ ]]; then
    LWK_NOTE="upstream's lwk step ran ${LWK_N} time(s); it is repeated, at most 10 times, until liblwk.so's Build ID is the official ${LWK_ID:-(not read)}, which varies between runs"
  fi
  # What may decide: section evidence only if a packaging tool was substituted; never a file that differs
  # only inside its Build ID, a Qt file on one side only, or the executable of a placeholder build.
  if [[ "$PINS" == *stale-fallback* ]]; then cp "$OUT/source-evidence.txt" "$W/independent.txt"
  else cat "$OUT/diff-payload.txt" "$OUT/diff-metadata-lines.txt" > "$W/independent.txt"; fi
  awk 'function path(l) { l = substr(l, 16); sub(/ -> .*$/, "", l); return l }
    NR == FNR { if (/^[<>] /) n[path($0)]++; next }
    /^Only in (official|built)-extracted\/usr\/(plugins|qml|libexec|resources|translations)[^:]*: / { next }
    /^Only in (official|built)-extracted\/usr: (plugins|qml|libexec|resources|translations)$/ { next }
    /^Only in (official|built)-extracted\/usr\/lib: libQt6/ { next }
    /^[<>] / && path($0) ~ /^\.\/usr\/((plugins|qml|libexec|resources|translations)(\/|$)|lib\/libQt6)/ && n[path($0)] == 1 { next }
    { print }' "$W/independent.txt" "$W/independent.txt" > "$W/independent.tmp"
  F="$OUT/build-id-only.txt" awk 'BEGIN { f = ENVIRON["F"]; while ((getline l < f) > 0) k["Files official-extracted/" l " and built-extracted/" l " differ"] }
    !($0 in k)' "$W/independent.tmp" > "$W/independent.txt"
  if [[ "$PLACEHOLDERS" != none ]]; then
    grep -vE '^usr/bin/blockstream (\.text|\.rodata)$|^Files official-extracted/usr/bin/blockstream and |^[<>] .{10} f \./usr/bin/blockstream -> $' "$W/independent.txt" > "$W/independent.tmp" || true
    mv "$W/independent.tmp" "$W/independent.txt"
  fi
  # Stored modes, owners and times (entries on both sides, not Qt's): all if no tool was substituted; if
  # only linuxdeploy was, those of entries that did not exist when it had finished.
  STORED=none R="$OUT/appimage-tools-report.txt"
  if [[ "$PINS" == upstream ]]; then STORED=all
  elif [[ "$(grep -c SUBSTITUTED "$R")" == 1 && -s "$OUT/after-linuxdeploy.txt" ]] && grep -q '^linuxdeploy-x86_64.AppImage: SUBSTITUTED' "$R"; then
    STORED="entries created after linuxdeploy had finished"
  fi
  [[ "$STORED" == none ]] || awk -v m="$STORED" 'function p(l) { sub(/^. [^ ]+ [^ ]+ [^ ]+ [^ ]+ /, "", l); sub(/ -> .*$/, "", l); return l }
    k == 1 { old[$0]; next }
    k == 2 { n[p($0)]++; next }
    n[p($0)] == 2 && (m == "all" || !(p($0) in old)) && p($0) !~ /^squashfs-root\/usr\/((plugins|qml|libexec|resources|translations)(\/|$)|lib\/lib(Qt6|av|sw|icu))/' \
    k=1 "$OUT/after-linuxdeploy.txt" k=2 "$OUT/diff-archive.txt" k=3 "$OUT/diff-archive.txt" >> "$W/independent.txt"
  SAME=no
  if [[ "$BUILT_HASH" == "$APP_HASH" ]]; then
    SAME=yes VERDICT=reproducible DIFF_TEXT="(none: our AppImage is the official file, byte for byte)"
  else
    if [[ "$N_FILES$N_META$N_ARCH" == 000 ]]; then
      echo "The AppImage files differ, but no listed line does (SquashFS layout, or a time below one minute)" > "$W/diff_full.txt"
      [[ "$PINS" != upstream ]] || cp "$W/diff_full.txt" "$W/independent.txt"
    fi
    [[ -s "$W/independent.txt" ]] \
      || ws_no_verdict "no difference is independent of substituted packaging tools (${PINS}), placeholder inputs (${PLACEHOLDERS}), the Qt installer and Build IDs (${ID_ONLY:-none}). See $W/diff_full.txt"
    # Same lines as diff_full.txt, the deciding ones first.
    awk 'NR == FNR { if (/^usr\//) k["Files official-extracted/" $1 " and built-extracted/" $1 " differ"]; else k[$0]; next }
      ($0 in k) { print; next } { rest[++m] = $0 } END { for (i = 1; i <= m; i++) print rest[i] }' \
      "$W/independent.txt" "$W/diff_full.txt" > "$W/diff_preview.txt"
    VERDICT=not_reproducible DIFF_TEXT="$(ws_diff_preview "$W/diff_preview.txt")"
  fi
fi

NOTES="Blockstream Green Desktop ${VERSION} built from ${COMMIT} (${TAG}, ${TAG_TYPE}) with upstream's ci/linux-x86_64 recipe, tools/ci/build.sh and tools/appimage.sh.
Official ${APPIMAGE}: ${SIG_STATUS}."
if [[ "$VERDICT" == ftbfs ]]; then
  NOTES+=$'\n'"${DIFF_TEXT}"
else
  NOTES+="
Our AppImage is the official file byte for byte: ${SAME}. Difference lines, all listed: ${N_FILES} payload, ${N_META} metadata, ${N_ARCH} stored (per SquashFS entry: mode, owner, time to the minute, link target; runtime stub).
Stored values that can decide: ${STORED}.
Qt $(cat "$OUT/qt-version.txt") from the open Qt repository. AppImage tools: ${PINS}.
Sections differing between official files and ours before packaging: ${EVIDENCE:-none}
Files differing only inside their Build ID (never decides; the ID also covers parts that are not shipped): ${ID_ONLY:-none}
App built in ${CO}. liblwk.so: ${LWK_NOTE}.
Ubuntu packages as of ${SNAP}. CI values taken from the public release_3.6.1 tree and held by the official executable: ${PUBLIC}
CI values replaced by placeholders: ${PLACEHOLDERS}"
  [[ "$PLACEHOLDERS" == none ]] || NOTES+="
This run lacked those inputs of upstream's; the executable compared is a placeholder build and does not count.
Differences independent of placeholders, substituted tools, the Qt installer and Build IDs: $(wc -l < "$W/independent.txt")."
  echo "Differences that decide: $(wc -l < "$W/independent.txt") ($W/independent.txt); per file: $OUT/diff-details.txt"
  echo "Sections differing between official files and ours before packaging: ${EVIDENCE:-none}"
  echo "Files differing only inside their Build ID (never decides): ${ID_ONLY:-none}"
  echo "Stored values that can decide: ${STORED}; lists: $OUT/list-*.txt"
  ws_section "Build inputs"
  echo "Qt $(cat "$OUT/qt-version.txt"): $(cat "$OUT/qt-modules.txt")"
  cat "$OUT/qt-extensions.txt"
  echo "AppImage tools: ${PINS}"
  sed 's/^/  /' "$OUT/appimage-tools-report.txt"
  echo "Ubuntu packages: snapshot ${SNAP}"
  echo "App built in ${CO}; liblwk.so: ${LWK_NOTE}"
  echo "CI values from the public release_3.6.1 tree: ${PUBLIC}; placeholders: ${PLACEHOLDERS}"
  echo "Image packages: out/build-image-packages.txt; unstripped files: out/pre-packaging"
fi

echo
ws_results_block "$APP_ID" "N/A" "$VERSION" "N/A" "$VERDICT" "$APP_HASH" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "Tag:     ${TAG}, ${TAG_TYPE}; tag object ${TAG_SIG}; commit ${COMMIT_SIG}; neither checked against a key"
echo "Release: ${SIG_STATUS}"
echo "----- Hashes -----"
echo "appHash is the sha256 of the official ${APPIMAGE}, as published: use this one."
[[ "$VERDICT" == ftbfs ]] || echo "builtHash (our AppImage, never publish): ${BUILT_HASH}; equal to appHash: ${SAME}"
ws_write_yaml "$VERDICT" "$NOTES" "$APP_HASH"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
