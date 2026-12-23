#!/usr/bin/env bash
# ==============================================================================
# electrumdesktop-v0.16.0_build.sh - Electrum Desktop reproducible build verification
# ==============================================================================
# Version:          v0.16.0
# Organization:     WalletScrutiny.com
# Last modified by: Carol (Claude Opus 5.5) for Danny Garcia
# Last modified on: 2026-12-16
# App ID:           electrum
# Project:          https://github.com/spesmilo/electrum
# MIT License. Provided as-is, without warranty, for reproducible-build verification and
# security research only; you assume all risk and responsibility for its use.
# Usage: electrumdesktop-v0.16.0_build.sh --version VERSION [--arch win64|x86_64-linux-gnu]
#          [--type setup|portable|standalone|appimage|tarball] [--binary FILE|DIR]
# Steps:
#   1. Official file(s) from download.electrum.org (or --binary), fetched FIRST: a release
#      that is tagged but not uploaded yet ends here in seconds, with no verdict.
#   2. Tag VERSION cloned inside a container (submodules: the build inits them, as upstream).
#   3. Upstream's own recipe at that tag, as its build.sh runs it with ELECBUILD_COMMIT set
#      (UID 1000, fresh clone): the tag's Dockerfile (FROM written as docker.io/library/...,
#      nothing else changed), then make_win.sh, make_appimage.sh or make_sdist.sh in it.
#      AppImage: type2-runtime built first from source, as make_type2_runtime.sh does
#      (pinned commit, upstream's reproducible-build patch, its Alpine image).
#   4. win64: the official .exe has its Authenticode signature removed with osslsigncode,
#      as upstream's unsign.sh does (installed from the tag's Debian snapshot).
#   5. Verdict: every requested file, whole file, byte for byte. Any difference is
#      not_reproducible; the AppImage runtime/squashfs split is evidence only.
# No verdict (no YAML, exit 1) for anything that is not the source's fault: a release file
#   that is not there, network or mirror failures, the build images, the runtime, a stop,
#   or a build failure without a compiler diagnostic (#1036). ftbfs only for such a
#   diagnostic, or when the type2-runtime's pinned Alpine packages no longer exist.
# build-lock.json (#1000): N/A, ws-buildlock 0.4.0 reads no pip requirements.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input, root or no
#   library; 130 stopped.
# Notes and history: script-notes/desktop/electrum/changelog.md
# ==============================================================================

SCRIPT_VERSION="v0.16.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1)" || true
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "electrumdesktop-v0.16.0_build.sh ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

set -euo pipefail

# ---- WalletScrutiny library (GitLab #1023), pinned by sha256 ------------------
# Goes in each build script right after its self-hash line, before anything else.
# Source: WS_LIB_FILE (offline, must match), else the cache, else GitLab by
# commit. Nothing else. A wrong hash is rejected whichever source sent it.
# No matching copy, or a different version inside: no verdict, no YAML, exit 2.
# First, before anything can fail: no earlier verdict may survive this run. A run
# that holds this folder's lock is still writing its own; that one stays, and the
# library refuses this run when it takes the lock.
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
    # Cache in XDG_CACHE_HOME or HOME; with neither, or no way to create it, a
    # temporary folder for this run only. Every copy is hash-checked either way.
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
  # 1.1.0 and later mount this file into the build container (WS_LIB_PATH)
  # and remove a temporary folder on exit; for 1.0.0 it goes now.
  WS_LIB_PATH="$f" WS_LIB_TMP="$t"
  . "$f"
  [ -z "$t" ] || [ -n "${WS_LIB_MOUNT:-}" ] || rm -rf -- "$t"
  [ "${WS_LIB_LOADED_VERSION:-}" = "$WS_LIB_VERSION" ] || { echo "[FAIL] $f holds ${WS_LIB_LOADED_VERSION:-no version}, not $WS_LIB_VERSION: no verdict" >&2; exit 2; }
  echo "Library: $WS_LIB $WS_LIB_VERSION sha256: $WS_LIB_SHA256"
}
ws_lib_load

APP_ID="electrum"
REPO="https://github.com/spesmilo/electrum.git"
DL="https://download.electrum.org"
# bash, git, curl (buildpack-deps:bookworm-scm on 2026-12-10).
TOOLS_IMAGE="docker.io/library/buildpack-deps@sha256:c1074fbc2283024832adb97a9dab3f7717bbbb49e606cd00ccbfcdcb4ca92c8d"

usage() {
  cat <<'USAGE'
electrumdesktop-v0.16.0_build.sh - verify an Electrum desktop release

  --version   Required. Electrum version, e.g. 4.8.4
  --arch      win64 (default; aliases win, windows) or x86_64-linux-gnu (alias linux)
  --type      win64: setup, portable or standalone (all three if omitted; one build makes them all)
              x86_64-linux-gnu: appimage or tarball (required; aliases tar, targz)
  --binary    Optional. The official file, or a directory holding it (all three for win64 with
              no --type). Without it the files are downloaded from download.electrum.org

Needs podman or docker, network access and about 15 GB of disk (win64). Writes
COMPARISON_RESULTS.yaml next to the script; the workspace is a new folder in the current directory.
Example: electrumdesktop-v0.16.0_build.sh --version 4.8.4 --arch x86_64-linux-gnu --type appimage
USAGE
}

# ---- Arguments ----------------------------------------------------------------
VERSION="" ARCH="win64" TYPE="" BINARY=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
    --arch)    ws_require_value "$1" "${2:-}"; ARCH="$2";    shift 2 ;;
    --type)    ws_require_value "$1" "${2:-}"; TYPE="$2";    shift 2 ;;
    --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

ws_refuse_root
[[ -n "$VERSION" ]] || { usage; ws_invalid "--version is required"; }
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 4.8.4)"
case "${ARCH,,}" in
  win|windows|win64) ARCH=win64 ;;
  linux|x86_64-linux-gnu) ARCH=x86_64-linux-gnu ;;
  *) ws_invalid "unsupported --arch '$ARCH' (win64 or x86_64-linux-gnu)" ;;
esac
TYPE="${TYPE,,}"
case "$TYPE" in tar|targz) TYPE=tarball ;; esac
# The source tarball is lowercase from 4.9.0 on (upstream 689239ef, make_sdist.sh FINAL_DISTNAME).
IFS=. read -r V_MAJ V_MIN _ <<< "$VERSION"
TAR="Electrum-${VERSION}.tar.gz"; (( 10#$V_MAJ > 4 || (10#$V_MAJ == 4 && 10#$V_MIN >= 9) )) && TAR="electrum-${VERSION}.tar.gz"
declare -A NAME_OF=([setup]="electrum-${VERSION}-setup.exe" [portable]="electrum-${VERSION}-portable.exe"
  [standalone]="electrum-${VERSION}.exe" [appimage]="electrum-${VERSION}-x86_64.AppImage" [tarball]="$TAR")
if [[ "$ARCH" == win64 ]]; then
  case "$TYPE" in setup|portable|standalone) FILES=("${NAME_OF[$TYPE]}") ;;
    "") FILES=("${NAME_OF[setup]}" "${NAME_OF[portable]}" "${NAME_OF[standalone]}") ;;
    *) ws_invalid "--type for win64 must be setup, portable or standalone (got '$TYPE')" ;; esac
  # A single file given with no --type: its name says which one it is.
  if [[ -z "$TYPE" && -f "$BINARY" ]]; then
    case "$BINARY" in *-setup.exe) TYPE=setup ;; *-portable.exe) TYPE=portable ;; *.exe) TYPE=standalone ;;
      *) ws_invalid "--binary $BINARY is no .exe; give --type" ;; esac
    FILES=("${NAME_OF[$TYPE]}")
  fi
else
  case "$TYPE" in appimage|tarball) FILES=("${NAME_OF[$TYPE]}") ;;
    *) ws_invalid "--type for x86_64-linux-gnu must be appimage or tarball (got '${TYPE:-none}')" ;; esac
fi
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || ws_invalid "--binary not found: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
  if [[ -d "$BINARY" ]]; then
    for f in "${FILES[@]}"; do [[ -f "$BINARY/$f" ]] || ws_invalid "no $f in directory $BINARY"; done
  fi
fi

ws_install_traps
ws_results_init
ws_engine
ws_workspace electrum "$VERSION" "${ARCH}-${TYPE:-all}"
W="$WS_WORKDIR"
RUN_TAG="$(ws_sanitize "${VERSION}-${ARCH}-${TYPE:-all}-${WS_RUN_ID}")"
mkdir "$W/official" "$W/built" "$W/stripped"
echo "Electrum ${VERSION}, ${ARCH}, ${TYPE:-setup+portable+standalone}: ${FILES[*]}"

# ---- Tools container ------------------------------------------------------------
# git and curl run here, so the host needs only the container engine.
ws_section "Tools container"
ws_ctr pull "$TOOLS_IMAGE" > /dev/null || ws_no_verdict "could not pull $TOOLS_IMAGE"
WS_CHOWN_IMAGE="$TOOLS_IMAGE"   # public image, kept; only this run's containers and images are removed
TU=(); [[ "$WS_ENGINE" != docker ]] || TU=(--user "$(id -u):$(id -g)")
TCTR="ws-electrum-tools-${RUN_TAG}"
ws_track_container "$TCTR"
ws_ctr run -d --name "$TCTR" "${TU[@]}" -v "$W:/w" -w /w -e HOME=/tmp -e GIT_TERMINAL_PROMPT=0 \
  --entrypoint sleep "$TOOLS_IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $TCTR"
tools() { local s="$1"; shift; ws_ctr exec "$TCTR" bash -c "$s" bash "$@" < /dev/null; }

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

# ---- Official release (first: a missing file must not cost a build) ---------------
ws_section "Official release"
declare -A OFF_SHA=()
for f in "${FILES[@]}"; do
  if [[ -n "$BINARY" ]]; then
    if [[ -d "$BINARY" ]]; then cp -- "$BINARY/$f" "$W/official/$f"; else cp -- "$BINARY" "$W/official/$f"; fi
    echo "Using the given file for $f"
  else
    echo "Downloading ${DL}/${VERSION}/${f}"
    fetch "${DL}/${VERSION}/${f}" "official/${f}" \
      || ws_no_verdict "${DL}/${VERSION}/${f} does not exist (404): Electrum ${VERSION} is not released (yet), or not as ${f}"
  fi
  OFF_SHA[$f]="$(ws_sha256 "$W/official/$f")"
  echo "Official ${f}: ${OFF_SHA[$f]}"
done

# ---- Source -------------------------------------------------------------------
ws_section "Source"
rc=0
REF="$(tools 'r="$(git ls-remote --tags "$1")" || exit 10
  o="$(awk -v n="refs/tags/$2" "\$2 == n {print \$1}" <<< "$r")"
  c="$(awk -v n="refs/tags/$2^{}" "\$2 == n {print \$1}" <<< "$r")"
  [ -n "$o" ] || exit 11
  echo "${c:-$o} $o"' "$REPO" "$VERSION")" || rc=$?
case "$rc" in
  0) ;;
  11) ws_invalid "no tag ${VERSION} in ${REPO}" ;;
  *) ws_no_verdict "could not list the tags of ${REPO} (exit $rc)" ;;
esac
read -r COMMIT TAG_OBJ <<< "$REF"
rc=0
SRC_INFO="$(tools 'git clone -q --branch "$2" "$1" src || exit 10
  cd src
  if git cat-file commit HEAD | grep -q "^gpgsig"; then cs=signed; else cs=unsigned; fi
  if [ "$(git cat-file -t "refs/tags/$2")" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then ts=signed; else ts=unsigned; fi
  echo "$(git rev-parse HEAD) $cs $ts"' "$REPO" "$VERSION")" || rc=$?
[[ "$rc" == 0 ]] || ws_no_verdict "could not clone ${REPO} at ${VERSION} (exit $rc)"
read -r HEAD_COMMIT COMMIT_SIG TAG_SIG <<< "$SRC_INFO"
[[ "$HEAD_COMMIT" == "$COMMIT" ]] || ws_no_verdict "cloned ${VERSION} is ${HEAD_COMMIT}, ls-remote said ${COMMIT}"
TAG_TYPE=lightweight; [[ "$TAG_OBJ" == "$COMMIT" ]] || TAG_TYPE=annotated
echo "${VERSION} (${TAG_TYPE} tag) = ${COMMIT}"
SRC="$W/src"
case "$ARCH/$TYPE" in
  win64/*) CTX=contrib/build-wine MAKE=make_win.sh MNT=/opt/wine64/drive_c/electrum OUT=contrib/build-wine/dist ;;
  */appimage) CTX=contrib/build-linux/appimage MAKE=make_appimage.sh MNT=/opt/electrum OUT=dist ;;
  */tarball) CTX=contrib/build-linux/sdist MAKE=make_sdist.sh MNT=/opt/electrum OUT=dist ;;
esac
for f in "$CTX/Dockerfile" "$CTX/$MAKE"; do
  [[ -f "$SRC/$f" ]] || ws_no_verdict "${VERSION} has no $f: upstream's recipe changed, this script does not know it"
done
[[ "$TYPE" != tarball ]] || grep -q "FINAL_DISTNAME=\"${TAR%"$VERSION.tar.gz"}\$VERSION.tar.gz\"" "$SRC/$CTX/$MAKE" \
  || ws_no_verdict "${CTX}/${MAKE} at ${VERSION} does not name its tarball ${TAR}: upstream's recipe changed"
# Prebuilt files that end up in the app (ABS C11/C12): named here and in the notes, not rebuilt.
# None is committed in the repo or comes from Electrum's own developers.
PREBUILT="$(tools 'cd src
  git ls-files -z -- "*.so" "*.a" "*.dll" "*.exe" "*.dylib" "*.jar" "*.aar" "*.whl" | xargs -0 -r sha256sum | sed "s/^/committed: /"
  d=contrib/deterministic-build
  [ "$1" = x86_64-linux-gnu/tarball ] && exit 0
  case "$1" in win64/*) m=contrib/build-wine/build-electrum-git.sh ;; *) m=contrib/build-linux/appimage/make_appimage.sh ;; esac
  for n in $(grep -ohE -- "--only-binary [^ ]+" "$m" | cut -d" " -f2 | tr , "\n" | sort -u); do
    grep -hiE "^$n==[^ ]+" $d/requirements.txt $d/requirements-binaries.txt $d/requirements-hw.txt | grep -oE "^[^ ]+" | head -1 | sed "s/^/PyPI wheel: /"
  done
  case "$1" in win64/*) p="$(grep -m1 -oE "^PYTHON_VERSION=[0-9.]+" contrib/build-wine/prepare-wine.sh)"; echo "python.org CPython ${p#*=} Windows installer (msi)" ;;
    *) echo "Debian packages from the pinned snapshot (shared libraries copied into the AppImage)" ;; esac' "$ARCH/$TYPE")" \
  || ws_no_verdict "could not list the prebuilt files"
echo "Prebuilt, not rebuilt:"; echo "${PREBUILT:-  (none)}"

# ---- Build helpers -----------------------------------------------------------------
RC=0 BG_PID="" TAIL_PID=""
ENGINE=("$WS_ENGINE")
[[ "$WS_ENGINE" != podman ]] || ENGINE+=(--cgroup-manager=cgroupfs)
LAYERS=(); [[ "$WS_ENGINE" != podman ]] || LAYERS=(--layers=false)   # no intermediate images left behind
# Called first by the library's EXIT trap, so a stop ends a running build at once.
ws_cleanup_hook() { local p; for p in "$BG_PID" "$TAIL_PID"; do [[ -z "$p" ]] || kill -TERM "$p" 2>/dev/null || true; done; }
# logged LOG ENGINE-ARGS...: the engine itself in the background (so a stop reaches it), to LOG and
# shown live; exit code in RC.
logged() {
  local log="$1"
  shift
  RC=0
  : > "$log" || ws_no_verdict "could not write the log $log"
  "${ENGINE[@]}" "$@" > "$log" 2>&1 < /dev/null & BG_PID=$!
  tail -n +1 -f --pid="$BG_PID" "$log" & TAIL_PID=$!
  wait "$BG_PID" || RC=$?
  wait "$TAIL_PID" 2>/dev/null || true
  BG_PID="" TAIL_PID=""
}
# image NAME CONTEXT LOG [BUILD-ARGS...]: build CONTEXT/Dockerfile with only its FROM lines fully
# qualified (the copy, never the checkout, is changed). Exit code in RC.
image() {
  local n="$1" c="$2" l="$3" df="$W/Dockerfile.$1"
  shift 3
  sed -E 's#^FROM ([a-z0-9._-]+)([:@])#FROM docker.io/library/\1\2#' "$c/Dockerfile" > "$df"
  echo "Dockerfile changes:"; diff "$c/Dockerfile" "$df" || true
  ws_track_image "localhost/ws-electrum-$n-${RUN_TAG}"
  logged "$l" build --pull --no-cache --force-rm "${LAYERS[@]}" --platform linux/amd64 "$@" \
    -t "localhost/ws-electrum-$n-${RUN_TAG}" -f "$df" "$c"
}
# own_1000 DIR: the build runs as the image's user 1000, as upstream's fresh-clone build does.
own_1000() {
  if [[ "$WS_ENGINE" == podman ]]; then ws_ctr unshare chown -R 1000:1000 "$1"
  else ws_ctr run --rm --user 0:0 -v "$1:/d" --entrypoint chown "$TOOLS_IMAGE" -R 1000:1000 /d; fi \
    || ws_no_verdict "could not hand $1 to the build user"
}
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only a compiler, linker or NSIS
# diagnostic is the source's fault, and only when nothing in the log points at the network,
# a download, disk or memory.
failure_kind() {
  local hit
  hit="$(grep -m1 -E '[Cc]ould not resolve|[Cc]ouldn.t resolve|unable to resolve|Temporary failure|[Cc]onnection (refused|reset|timed out)|[Oo]peration timed out|Network is unreachable|Read timed out|Max retries exceeded|[Cc]ould not fetch URL|ERROR [45][0-9][0-9]|HTTP error|failed to download|unable to access|early EOF|temporary error|network error|DNS lookup|DO NOT MATCH THE HASHES|unexpected hash|No space left|[Cc]annot allocate memory|Killed|signal: 9' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -m1 -E '\.(c|h|cc|cpp|S):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|collect2: error|Error in script' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}
VERDICT="" FTBFS_KIND=""
# build_failed LOG WHAT: ftbfs for a source diagnostic, else no verdict.
build_failed() {
  [[ "$RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${RC}) during $2"
  FTBFS_KIND="$(failure_kind "$1")"
  [[ "$FTBFS_KIND" == source:* ]] || ws_no_verdict "$2 failed, not shown to be the source's fault (${FTBFS_KIND}). See $1"
  ws_error "$2 failed: ${FTBFS_KIND}"
  VERDICT=ftbfs
}

# ---- AppImage runtime (make_type2_runtime.sh, from source) ---------------------------
RT_NOTE="" RT_SHA=""
if [[ "$TYPE" == appimage ]]; then
  ws_section "type2-runtime (make_type2_runtime.sh at ${VERSION})"
  RT_COMMIT="$(sed -n 's/^TYPE2_RUNTIME_COMMIT="\([0-9a-f]\{40\}\)".*/\1/p' "$SRC/$CTX/make_type2_runtime.sh" 2>/dev/null | head -1)"
  [[ -n "$RT_COMMIT" ]] || ws_no_verdict "no TYPE2_RUNTIME_COMMIT in $CTX/make_type2_runtime.sh at ${VERSION}"
  RT_PATCH="$CTX/patches/type2-runtime-reproducible-build.patch"
  [[ -f "$SRC/$RT_PATCH" ]] || ws_no_verdict "${VERSION} has no ${RT_PATCH}; this script builds the runtime only the patched way"
  tools 'git clone -q https://github.com/AppImage/type2-runtime.git rt && cd rt && git -c advice.detachedHead=false checkout -q "$1" && git apply "/w/src/$2"' \
    "$RT_COMMIT" "$RT_PATCH" || ws_no_verdict "could not clone type2-runtime at ${RT_COMMIT} and apply ${RT_PATCH}"
  echo "type2-runtime ${RT_COMMIT}, patched with ${RT_PATCH}"
  # The image is built from the repo root, as create-build-container.sh does.
  cp "$W/rt/scripts/docker/Dockerfile" "$W/rt/Dockerfile"
  # libfuse's install step creates /dev/fuse if it is missing, which a rootless build may not do:
  # podman gets the host's device, so the step finds it. Nothing in the runtime depends on it.
  FUSE=(); [[ "$WS_ENGINE" != podman || ! -e /dev/fuse ]] || FUSE=(--device /dev/fuse)
  image rt "$W/rt" "$W/runtime-image.log" "${FUSE[@]}"
  if [[ "$RC" != 0 ]]; then
    FTBFS_KIND="$(failure_kind "$W/runtime-image.log")"
    # ftbfs only when Alpine's own index, fetched without any warning, offers a newer version
    # than a pin ("breaks: world[pkg=version]"). A mirror that did not answer properly shows
    # "(no such package)" or a WARNING instead: no verdict.
    GONE="$(grep -o 'breaks: world\[[^]]*\]' "$W/runtime-image.log" | sed 's/.*\[//; s/\]//' | sort -u | tr '\n' ' ' || true)"
    [[ "$FTBFS_KIND" == unknown && -n "$GONE" ]] && ! grep -q '^WARNING: \|(no such package)' "$W/runtime-image.log" \
      || ws_no_verdict "the type2-runtime image failed (${FTBFS_KIND}). See $W/runtime-image.log"
    # Alpine has no snapshot service: a pinned package that is gone stays gone.
    FTBFS_KIND="source: the type2-runtime's pinned Alpine packages no longer exist (${GONE% })"
    ws_error "$FTBFS_KIND"
    VERDICT=ftbfs
  else
    own_1000 "$W/rt"
    mkdir "$W/rt-out"; own_1000 "$W/rt-out"
    ws_track_container "ws-electrum-rtb-${RUN_TAG}"
    logged "$W/runtime-build.log" run --rm --name "ws-electrum-rtb-${RUN_TAG}" -u 1000:1000 --platform linux/amd64 \
      -w /ws -v "$W/rt:/ws" -v "$W/rt-out:/ws/out" -e ARCH=x86_64 "localhost/ws-electrum-rt-${RUN_TAG}" bash scripts/build-runtime.sh
    ws_hand_back
    if [[ "$RC" != 0 ]]; then build_failed "$W/runtime-build.log" "the type2-runtime build"
    else
      [[ -s "$W/rt-out/runtime-x86_64" ]] || ws_no_verdict "the type2-runtime build left no runtime-x86_64"
      mkdir -p "$SRC/$CTX/.cache/appimage/type2-runtime"
      cp "$W/rt-out/runtime-x86_64" "$SRC/$CTX/.cache/appimage/type2-runtime/runtime-x86_64"
      RT_SHA="$(ws_sha256 "$W/rt-out/runtime-x86_64")"
      ws_ok "type2-runtime built from source: ${RT_SHA}"
    fi
  fi
fi

# ---- Build (upstream's Dockerfile and make script) ---------------------------------
if [[ -z "$VERDICT" ]]; then
  ws_section "Build image (${CTX}/Dockerfile at ${VERSION})"
  image build "$SRC/$CTX" "$W/image.log"
  [[ "$RC" == 0 ]] || ws_no_verdict "the build image failed (exit ${RC}); it builds no Electrum code (base image, apt, wine). See $W/image.log"
  IMAGE="localhost/ws-electrum-build-${RUN_TAG}"
  ws_section "Build: ${MAKE}"
  DIRTY="$(tools 'cd src && s="$(git status --porcelain --ignore-submodules=dirty)" || exit 1; grep -v "^?? contrib/build-linux/appimage/.cache/" <<< "$s" || true')" \
    || ws_no_verdict "could not read git status of the checkout"
  [[ -z "$DIRTY" ]] || ws_no_verdict "the source tree is not clean before the build: ${DIRTY:0:200}"
  own_1000 "$SRC"
  ws_track_container "ws-electrum-b-${RUN_TAG}"
  logged "$W/build.log" run --rm --name "ws-electrum-b-${RUN_TAG}" --platform linux/amd64 -v "$SRC:$MNT" \
    -w "$MNT/$CTX" "$IMAGE" "./$MAKE"
  ws_hand_back
  echo "SKIP lines in the build log: $(grep -c SKIP "$W/build.log" || true)"
  if [[ "$RC" != 0 ]]; then build_failed "$W/build.log" "$MAKE"
  else
    for f in "${FILES[@]}"; do
      [[ -s "$SRC/$OUT/$f" ]] || ws_no_verdict "$MAKE ended without $OUT/$f. See $W/build.log"
      cp "$SRC/$OUT/$f" "$W/built/$f"
    done
  fi
fi

# ---- Signatures (win64): remove them as upstream's unsign.sh does --------------------
if [[ -z "$VERDICT" && "$ARCH" == win64 ]]; then
  ws_section "Authenticode signatures removed (osslsigncode, as unsign.sh)"
  ws_track_container "ws-electrum-sig-${RUN_TAG}"
  logged "$W/unsign.log" run --rm --name "ws-electrum-sig-${RUN_TAG}" --user 0:0 -v "$W:/w" --entrypoint bash "$IMAGE" -c '
    set -e
    apt-get update -q -o Dir::Etc::sourceparts=- && apt-get install -qy --no-install-recommends --allow-downgrades osslsigncode
    for f in "$@"; do osslsigncode remove-signature -in "/w/official/$f" -out "/w/stripped/$f"; done
    chown -R "$(stat -c %u:%g /w)" /w/stripped' bash "${FILES[@]}"
  ws_hand_back
  [[ "$RC" == 0 ]] || ws_no_verdict "could not remove the signatures (osslsigncode from the snapshot). See $W/unsign.log"
else
  for f in "${FILES[@]}"; do cp "$W/official/$f" "$W/stripped/$f"; done
fi

# ---- Compare ------------------------------------------------------------------
declare -A OURS_SHA=() CMP_SHA=() MATCH=()
DIFF_FILES=()
if [[ -z "$VERDICT" ]]; then
  ws_section "Compare"
  VERDICT=reproducible
  for f in "${FILES[@]}"; do
    OURS_SHA[$f]="$(ws_sha256 "$W/built/$f")" CMP_SHA[$f]="$(ws_sha256 "$W/stripped/$f")"
    cmp_rc=0
    cmp -s "$W/stripped/$f" "$W/built/$f" || cmp_rc=$?
    case "$cmp_rc" in
      0) MATCH[$f]=1; ws_ok "$f matches byte for byte" ;;
      1) MATCH[$f]=0 VERDICT=not_reproducible; ws_warn "$f differs"
         d="$W/diff_${f}.txt"
         { echo "$f: official $(stat -c %s "$W/stripped/$f") B, ours $(stat -c %s "$W/built/$f") B; differing bytes (offset, official, ours, octal):"
           cmp -l "$W/stripped/$f" "$W/built/$f" 2>&1 | head -n 200000 || true; } > "$d"
         DIFF_FILES+=("$d") ;;
      *) ws_no_verdict "could not compare $f (cmp exit ${cmp_rc})" ;;
    esac
  done
fi

# ---- AppImage components (evidence only; the verdict is the whole file) ---------------
if [[ "$TYPE" == appimage && "$VERDICT" != ftbfs ]]; then
  ws_section "AppImage components: runtime | squashfs (evidence only)"
  cat > "$W/appimage_parts.py" <<'PY'
import hashlib, struct, sys
def rd(p):
    with open(p, "rb") as f: return f.read()
def sfs_offset(d):
    # End of the ELF's PT_LOAD segments, then the first squashfs magic from there; the file never runs.
    phoff, = struct.unpack_from("<Q", d, 0x20); esz, n = struct.unpack_from("<HH", d, 0x36)
    end = max([struct.unpack_from("<Q", d, phoff + i * esz + 8)[0] + struct.unpack_from("<Q", d, phoff + i * esz + 32)[0]
               for i in range(n) if struct.unpack_from("<I", d, phoff + i * esz)[0] == 1] or [4096])
    return d.find(b"hsqs", end)
def digest(d):
    shoff, = struct.unpack_from("<Q", d, 0x28); esz, n, si = struct.unpack_from("<HHH", d, 0x3A)
    st, = struct.unpack_from("<Q", d, shoff + si * esz + 0x18)
    for i in range(n):
        o = shoff + i * esz; no, = struct.unpack_from("<I", d, o)
        if d[st + no:d.index(b"\0", st + no)] == b".digest_md5": return struct.unpack_from("<QQ", d, o + 0x18)
    return None
h = lambda b: hashlib.sha256(b).hexdigest()
off, ours, rt = rd(sys.argv[1]), rd(sys.argv[2]), rd(sys.argv[3])
a, b = sfs_offset(off), sfs_offset(ours)
if a < 0 or b < 0: print("squashfs=not found"); sys.exit(0)
print("offsets=official %d, ours %d" % (a, b))
print("runtime_official=%s" % h(off[:a])); print("runtime_ours=%s" % h(ours[:b]))
print("squashfs_official=%s" % h(off[a:])); print("squashfs_ours=%s" % h(ours[b:]))
print("squashfs=" + ("identical" if off[a:] == ours[b:] else "differs"))
# The runtime built in step 1 against the official one, with appimagetool's 16-byte .digest_md5 masked.
p, s = digest(rt) or (0, 0), digest(off[:a]) or (0, 0)
if len(rt) != a or p != s: print("runtime_masked=not comparable (size or .digest_md5 position differs)"); sys.exit(0)
m1, m2 = bytearray(rt), bytearray(off[:a]); m1[p[0]:p[0] + p[1]] = m2[s[0]:s[0] + s[1]] = bytes(p[1])
print("runtime_masked=" + ("identical apart from .digest_md5" if m1 == m2 else "differs beyond .digest_md5"))
PY
  PARTS="$(ws_ctr run --rm --user 0:0 -v "$W:/w:ro" --entrypoint python3 "$IMAGE" /w/appimage_parts.py \
    "/w/official/${FILES[0]}" "/w/built/${FILES[0]}" /w/rt-out/runtime-x86_64 2>&1)" || PARTS="component comparison failed"
  echo "$PARTS"
  RT_NOTE="AppImage runtime built from source (type2-runtime ${RT_COMMIT}, ${RT_SHA})."
  grep -q '^squashfs=' <<< "$PARTS" && RT_NOTE+=" Evidence only: runtime $(sed -n 's/^runtime_masked=//p' <<< "$PARTS"); squashfs $(sed -n 's/^squashfs=//p' <<< "$PARTS")."
fi

# ---- Verdict -------------------------------------------------------------------
ws_section "File hashes (sha256)"
HASHES=() LINES=""
for f in "${FILES[@]}"; do
  HASHES+=("${OFF_SHA[$f]}")
  echo "official  ${OFF_SHA[$f]}  $f (as published: appHash)"
  [[ "$ARCH" != win64 ]] || echo "unsigned  ${CMP_SHA[$f]:-N/A}  $f (official, signature removed)"
  echo "ours      ${OURS_SHA[$f]:-N/A}  $f (our build)"
  [[ -z "${MATCH[$f]:-}" ]] || LINES+="$f - ${ARCH} - ${OURS_SHA[$f]} - ${MATCH[$f]} ($([[ "${MATCH[$f]}" == 1 ]] && echo MATCHES || echo DIFFERS))"$'\n'
done
[[ -z "$RT_SHA" ]] || echo "runtime   ${RT_SHA}  type2-runtime ${RT_COMMIT} (our build)"
case "$VERDICT" in
  reproducible) DIFF_TEXT="BUILDS MATCH BINARIES"$'\n'"${LINES%$'\n'}" ;;
  ftbfs) DIFF_TEXT="Build failed: ${FTBFS_KIND}" ;;
  not_reproducible) DIFF_TEXT="BUILDS DO NOT MATCH BINARIES"$'\n'"${LINES%$'\n'}"
    for d in "${DIFF_FILES[@]}"; do DIFF_TEXT+=$'\n'"$(ws_diff_preview "$d")"; done ;;
  *) ws_no_verdict "nothing was compared" ;;
esac
NOTES="Electrum ${VERSION} ${ARCH} ${TYPE:-setup, portable, standalone}: tag ${VERSION} (${COMMIT}, ${TAG_TYPE}) built with upstream's ${CTX}/Dockerfile and ${MAKE}, UID 1000, as its build.sh does for a fresh clone."
[[ "$ARCH" != win64 ]] || NOTES+=$'\n'"Official .exe compared with its Authenticode signature removed by osslsigncode, as upstream's unsign.sh does; appHash is the file as published."
[[ -z "$RT_NOTE" ]] || NOTES+=$'\n'"$RT_NOTE"
if [[ "$VERDICT" == ftbfs ]]; then NOTES+=$'\n'"Build failed: ${FTBFS_KIND}"
else NOTES+=$'\n'"Compared: every byte of ${FILES[*]}. Any difference counts."; fi
[[ -z "$PREBUILT" ]] || NOTES+=$'\n'"Prebuilt, not rebuilt (third-party, pinned by hash upstream): $(tr '\n' ';' <<< "$PREBUILT" | sed 's/;$//; s/;/; /g')"

echo
ws_results_block "$APP_ID" "N/A" "$VERSION" "N/A" "$VERDICT" "${OFF_SHA[${FILES[0]}]}" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "Source: tag ${VERSION}, ${TAG_TYPE}; tag object ${TAG_SIG}; commit ${COMMIT_SIG}; not checked against a key"
echo "----- Hashes -----"
echo "appHash is the sha256 of ${FILES[0]} as published on download.electrum.org: use this one."
[[ "${#FILES[@]}" == 1 ]] || echo "hashes: in COMPARISON_RESULTS.yaml lists all ${#FILES[@]} official files."
[[ "$ARCH" != win64 ]] || echo "'unsigned' is the official file minus its Authenticode signature; it equals 'ours' exactly when it matches."
ws_write_yaml "$VERDICT" "$NOTES" "${HASHES[@]}"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
