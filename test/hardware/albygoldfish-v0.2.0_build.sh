#!/usr/bin/env bash
# albygoldfish-v0.2.0_build.sh - Alby Goldfish firmware (albygoldfish) reproducible build verification
# Version:          v0.2.0
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-25
# Organization:     WalletScrutiny.com
# App ID:           albygoldfish
# Project:          https://github.com/getAlby/goldfish
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit. It never touches a device.
# Usage: albygoldfish-v0.2.0_build.sh --version VERSION [--binary PATH] [--arch rp2350] [--type firmware]
# Steps:
#   1. Resolve tag vVERSION and fetch it with its .git, so version.py writes the tag into the firmware.
#   2. Official firmware.uf2 (--binary, or downloaded from the release). It must match the release's
#      SHA256SUMS (unsigned; the GitHub build attestation is not checked). Otherwise no verdict.
#   3. The build image and folder, by whether the tag has firmware/Dockerfile:
#      yes (0.6.0 and later): the image its FROM line names, source in /build, as firmware/reproducible.py does.
#        Accepted only if it is the official Python image pinned by sha256; otherwise no verdict. If the rest
#        of the Dockerfile, reproducible.py or release.yml's docker lines are not the 0.6.0 ones, only a match
#        counts: any other result ends with no verdict, because this script may be missing a new step.
#      no (0.5.2 and earlier): python:3.12, source where GitHub's runner checks it out, as release.yml did.
#   4. Upstream's steps: PlatformIO from .github/requirements/platformio.txt with --require-hashes; every
#      archive in firmware/toolchain.sha256 downloaded, checked and put in PlatformIO's download cache;
#      `pio run`; every package fetched by URL must be in toolchain.sha256; the firmware must show the tag.
#   5. Verdict: every byte of firmware.uf2, compared. Any difference is not_reproducible. No signature,
#      nothing set aside.
#   6. Report only, never the verdict: the link is redone with a link map, and every prebuilt file that
#      gives bytes to the firmware (libpico.a, libc, libgcc, ...) is listed with its sha256.
# No build-lock.json: ws-buildlock 0.5.0 (#1000) reads no PlatformIO packages, and on this checkout it would
#   record only Dove's companion/src-tauri/Cargo.lock, which is not the firmware's. The packages PlatformIO
#   installed (platform, Arduino core, pico-sdk, libwally, LVGL, toolchain, scons) are listed in
#   platformio-packages.txt in the workspace instead.
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault:
#   network, mirror, registry, runtime, host, a bad official file, an archive that fails toolchain.sha256,
#   or a build failure without a compiler, linker or heap-budget error (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input, root or no library; 130 stopped.

SCRIPT_NAME="albygoldfish-v0.2.0_build.sh"
SCRIPT_VERSION="v0.2.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "${SCRIPT_NAME} ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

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


APP_ID="albygoldfish"
REPO="https://github.com/getAlby/goldfish.git"
RELEASES="https://github.com/getAlby/goldfish/releases/download"
# python:3.12-bookworm, linux/amd64 (Python 3.12.16, 2026-12-04): python3, git, curl, coreutils. Fetches and
# compares in every run, and builds the releases that have no firmware/Dockerfile.
TOOLS_IMAGE="docker.io/library/python@sha256:1e779b7cd34cfa31225685e16e8a09af62eebdc4901ad95e9858c4764338b596"
# sha256 of 0.6.0's Dockerfile (without FROM, comments and empty lines), reproducible.py and release.yml's docker lines.
RECIPE_SHA256="b3de241074abff2abfebd0c2e9588e3fc3da38f35cc85ea0e0b93c54cc9a02b1"
PIO_ENV="rp2350_touch_lcd_2"

usage() {
  cat <<'USAGE'
albygoldfish-v0.2.0_build.sh - verify the Alby Goldfish firmware.uf2 of a release

  --version   Required. Goldfish release, e.g. 0.6.0 (tag v0.6.0)
  --binary    Optional. The official firmware.uf2, or a directory holding it.
              Without it the file is downloaded from the GitHub release
  --arch      Accepted for ABS compatibility; the only arch is rp2350
  --type      Accepted for ABS compatibility; the only type is firmware

Example: albygoldfish-v0.2.0_build.sh --version 0.6.0
USAGE
}

# ---- Arguments ----------------------------------------------------------------
VERSION="" BINARY="" TYPE="" ARCH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
    --binary)  ws_require_value "$1" "${2:-}"; BINARY="$2";  shift 2 ;;
    --type)    ws_require_value "$1" "${2:-}"; TYPE="$2";    shift 2 ;;
    --arch)    ws_require_value "$1" "${2:-}"; ARCH="$2";    shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

ws_refuse_root
[[ -n "$VERSION" ]] || { usage; ws_invalid "--version is required"; }
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 0.6.0)"
TAG="v${VERSION}"
[[ -z "$ARCH" || "${ARCH,,}" == rp2350 ]] || { usage; ws_invalid "--arch must be rp2350 (got '${ARCH}')"; }
[[ -z "$TYPE" || "${TYPE,,}" == firmware ]] || ws_warn "--type '$TYPE' is ignored: Goldfish publishes one type, firmware"
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || ws_invalid "--binary not found: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
  if [[ -d "$BINARY" ]]; then
    [[ -f "${BINARY}/firmware.uf2" ]] || ws_invalid "no firmware.uf2 in directory ${BINARY}"
    BINARY="${BINARY}/firmware.uf2"
  fi
fi
# toolchain.sha256 pins the Linux x86_64 archives only.
[[ "$(uname -m)" == x86_64 ]] || ws_no_verdict "this host is $(uname -m); Goldfish pins its toolchain for Linux x86_64 only"

ws_install_traps
ws_results_init
ws_engine
ws_workspace "$APP_ID" "$VERSION"
W="$WS_WORKDIR"
OFF="${W}/official/firmware.uf2" OURS="${W}/built/firmware.uf2"
DIFF_FILE="${W}/diff_full.txt"
RUN_TAG="$(ws_sanitize "${VERSION}-${WS_RUN_ID}")"
mkdir "${W}/official" "${W}/built" "${W}/home" "${W}/src"
H="${W}/src"   # the checkout; the build container sees it at $SRC
: > "$DIFF_FILE"

# ---- Containers -----------------------------------------------------------------
# Two containers: "tools" fetches and compares (the workspace is its HOME, /w), "build" builds (its HOME is
# home/ in the workspace). Rootless podman maps their root to the caller; under docker the library hands the
# files back at exit. The images are public and kept; only this run's containers are removed. `sleep` ignores
# TERM, so --stop-signal KILL: otherwise podman waits 10 s for each.
ws_section "Tools container"
ws_ctr pull --platform linux/amd64 "$TOOLS_IMAGE" > /dev/null || ws_no_verdict "could not pull $TOOLS_IMAGE"
WS_CHOWN_IMAGE="$TOOLS_IMAGE"
TOOLS="ws-albygoldfish-${RUN_TAG}-tools" CTR="ws-albygoldfish-${RUN_TAG}-build"
ws_track_container "$TOOLS"
ws_track_container "$CTR"
ws_ctr run -d --name "$TOOLS" --stop-signal KILL -v "$W:/w" -w /w -e HOME=/w -e GIT_TERMINAL_PROMPT=0 \
  --entrypoint sleep "$TOOLS_IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $TOOLS"
echo "$TOOLS_IMAGE as $TOOLS"
# in_tools / in_ctr SCRIPT ARGS...: bash in the tools or the build container.
in_tools() { local s="$1"; shift; ws_ctr exec "$TOOLS" bash -c "$s" bash "$@" < /dev/null; }
in_ctr() { local s="$1"; shift; ws_ctr exec "$CTR" bash -c "$s" bash "$@" < /dev/null; }
# git must trust the checkout whoever owns it.
in_tools 'git config --system safe.directory "*" && git --version' || ws_no_verdict "could not set up git in $TOOLS"

# fetch URL FILE: 0 ok; 1 the server says it does not exist (404); anything else ends with no verdict.
fetch() {
  local out rc=0
  out="$(in_tools 'code="$(curl -sSL --retry 3 --max-time 1800 -o "$2.part" -w "%{http_code}" "$1")" || { rm -f "$2.part"; exit 20; }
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

# ---- Source -------------------------------------------------------------------
ws_section "Source"
rc=0
REF="$(in_tools 'r="$(git ls-remote --tags "$1")" || exit 10
  o="" c=""
  while read -r h n; do
    [ "$n" != "refs/tags/$2" ] || o="$h"
    [ "$n" != "refs/tags/$2^{}" ] || c="$h"
  done <<< "$r"
  [ -n "$o" ] || exit 11
  echo "${c:-$o} $o"' "$REPO" "$TAG")" || rc=$?
case "$rc" in
  0) ;;
  11) ws_invalid "no tag ${TAG} in ${REPO}" ;;
  *) ws_no_verdict "could not list the tags of ${REPO} (exit $rc)" ;;
esac
read -r COMMIT TAG_OBJ <<< "$REF"
rc=0
SRC_INFO="$(in_tools '
  cd /w/src && git init -q && git remote add origin "$1" || exit 10
  git fetch -q --depth 1 origin "refs/tags/$2:refs/tags/$2" || exit 10
  git -c advice.detachedHead=false checkout -q "refs/tags/$2" || exit 10
  if git cat-file commit HEAD | grep -q "^gpgsig"; then cs=signed; else cs=unsigned; fi
  if [ "$(git cat-file -t "refs/tags/$2")" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then ts=signed; else ts=unsigned; fi
  echo "$(git rev-parse HEAD) $cs $ts $(git status --porcelain --untracked-files=no | wc -l)"' "$REPO" "$TAG")" || rc=$?
[[ "$rc" == 0 ]] || ws_no_verdict "could not fetch ${REPO} at ${TAG} (exit $rc)"
read -r HEAD_COMMIT COMMIT_SIG TAG_SIG DIRTY <<< "$SRC_INFO"
[[ "$HEAD_COMMIT" == "$COMMIT" ]] || ws_no_verdict "fetched ${TAG} is ${HEAD_COMMIT}, ls-remote said ${COMMIT}"
[[ "$DIRTY" == 0 ]] || ws_no_verdict "the checkout of ${TAG} is not clean; version.py would mark the firmware with +"
TAG_TYPE=lightweight; [[ "$TAG_OBJ" == "$COMMIT" ]] || TAG_TYPE=annotated
echo "${TAG} (${TAG_TYPE} tag) = ${COMMIT}, clean tree, .git kept"
for f in .github/workflows/release.yml .github/requirements/platformio.txt firmware/platformio.ini firmware/toolchain.sha256 firmware/version.py; do
  [[ -f "${H}/$f" ]] || ws_no_verdict "${TAG} has no $f: upstream's recipe changed, this script does not know it"
done

# ---- Build image ----------------------------------------------------------------
ws_section "Build image"
RECIPE_NEW=""   # set when the recipe is not one this script knows: then only a match counts
if [[ -f "${H}/firmware/Dockerfile" ]]; then
  DF="${H}/firmware/Dockerfile"
  [[ -f "${H}/firmware/reproducible.py" ]] || ws_no_verdict "${TAG} has firmware/Dockerfile but no firmware/reproducible.py: this script does not know the recipe"
  # Danny's condition: one FROM line, the official Python image, pinned by sha256. It is pulled by that digest
  # from docker.io/library/python, so a digest that is not the official image's cannot be pulled.
  FROM="$(grep -iE '^[[:space:]]*FROM([[:space:]]|$)' "$DF" || true)"
  [[ "$FROM" =~ ^FROM\ (--platform=linux/amd64\ )?((docker\.io/)?(library/)?python(:[A-Za-z0-9._-]+)?@(sha256:[0-9a-f]{64}))$ ]] \
    || ws_no_verdict "firmware/Dockerfile at ${TAG} must have one FROM line with the official Python image pinned by sha256; it has: ${FROM:-no FROM line}"
  IMAGE_NAMED="${BASH_REMATCH[2]}" IMAGE="docker.io/library/python@${BASH_REMATCH[6]}"
  IMAGE_WHY="official Python image, from the FROM line of Alby's firmware/Dockerfile"
  RECIPE="Alby's firmware/Dockerfile and reproducible.py do"
  R=/root SRC=/build PIO=/opt/pio
  got="$({ grep -vE '^[[:space:]]*(#|$)|^FROM ' "$DF"; cat "${H}/firmware/reproducible.py"
    grep -E '^[[:space:]]*docker ' "${H}/.github/workflows/release.yml" || true; } | sha256sum | cut -d' ' -f1)"
  [[ "$got" == "$RECIPE_SHA256" ]] || RECIPE_NEW="firmware/Dockerfile, reproducible.py or the docker lines in release.yml are not the 0.6.0 ones"
  [[ -z "$RECIPE_NEW" ]] || ws_warn "${RECIPE_NEW}: only a match will count; anything else ends with no verdict"
else
  grep -q 'pio run$' "${H}/.github/workflows/release.yml" && grep -q 'toolchain.sha256' "${H}/.github/workflows/release.yml" \
    || ws_no_verdict "${TAG} has no firmware/Dockerfile, and its release.yml does not run pio run after a toolchain.sha256 step; this script does not know the recipe"
  IMAGE="$TOOLS_IMAGE" IMAGE_NAMED="python:3.12@${TOOLS_IMAGE#*@}"
  IMAGE_WHY="official Python image, chosen by this script: ${TAG} has no firmware/Dockerfile"
  RECIPE="upstream's release.yml does"
  R=/home/runner SRC=/home/runner/work/goldfish/goldfish PIO=/home/runner/pio
fi
FWD="$SRC/firmware"
echo "Image:  ${IMAGE_NAMED}"
echo "        (${IMAGE_WHY})"
echo "Pulled: ${IMAGE}"
echo "Source: ${SRC}"

# ---- Official release -------------------------------------------------------------
ws_section "Official release"
fetch "${RELEASES}/${TAG}/SHA256SUMS" official/SHA256SUMS || ws_invalid "release ${TAG} publishes no SHA256SUMS"
WANT="$(awk '{f=$2; sub(/^\*/, "", f)} f == "firmware.uf2" {print $1}' "${W}/official/SHA256SUMS")"
[[ "$WANT" =~ ^[0-9a-f]{64}$ ]] || ws_invalid "SHA256SUMS of ${TAG} lists no firmware.uf2"
if [[ -n "$BINARY" ]]; then
  cp -- "$BINARY" "$OFF"
  echo "Using the given file: $BINARY"
else
  echo "Downloading ${RELEASES}/${TAG}/firmware.uf2"
  fetch "${RELEASES}/${TAG}/firmware.uf2" official/firmware.uf2 || ws_no_verdict "SHA256SUMS lists firmware.uf2, but the release has no such file"
fi
OFF_SHA="$(ws_sha256 "$OFF")" OFF_LEN="$(wc -c < "$OFF")"
[[ "$OFF_SHA" == "$WANT" ]] || ws_no_verdict "firmware.uf2 is ${OFF_SHA}, but the release's SHA256SUMS says ${WANT}"
REL_SIG="SHA256SUMS lists firmware.uf2 as ${WANT}; SHA256SUMS is not signed, and the build attestation is not checked"
echo "Official firmware.uf2: ${OFF_SHA}, ${OFF_LEN} B (matches SHA256SUMS)"

# ---- Build --------------------------------------------------------------------
ws_section "Build container"
ws_ctr pull --platform linux/amd64 "$IMAGE" > /dev/null || ws_no_verdict "could not pull $IMAGE"
ws_ctr run -d --name "$CTR" --stop-signal KILL --platform linux/amd64 -v "$W/home:$R" -v "$H:$SRC" -w "$SRC" \
  -e HOME="$R" -e GIT_TERMINAL_PROMPT=0 -e PLATFORMIO_SETTING_ENABLE_TELEMETRY=no -e PLATFORMIO_SETTING_CHECK_PLATFORMIO_INTERVAL=0 \
  --entrypoint sleep "$IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $CTR"
# As the Dockerfile: the slim image has no git; version.py and PlatformIO need it. Not pinned, as upstream.
in_ctr 'command -v git > /dev/null || for i in 1 2 3; do
    apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends git && break
    sleep 5
  done > /tmp/apt.log 2>&1
  command -v git > /dev/null || { tail -n 5 /tmp/apt.log; exit 1; }
  git config --system safe.directory "*" && python3 --version && git --version' || ws_no_verdict "could not set up git in $CTR"
PY_RUNS="$(in_ctr 'python3 --version')" || ws_no_verdict "could not run python3 in $CTR"   # the tag text in FROM proves nothing

RC=0 BG_PID="" TAIL_PID=""
ENGINE=("$WS_ENGINE")
[[ "$WS_ENGINE" != podman ]] || ENGINE+=(--cgroup-manager=cgroupfs)
# Called first by the library's EXIT trap, so a stop ends a running build at once.
ws_cleanup_hook() { local p; for p in "$BG_PID" "$TAIL_PID"; do [[ -z "$p" ]] || kill -TERM "$p" 2>/dev/null || true; done; }
# logged LOG SCRIPT ARGS...: bash in the container, in the background, to LOG and shown live; exit code in RC.
logged() {
  local log="$1"
  shift
  RC=0
  : > "$log" || ws_no_verdict "could not write the log $log"
  "${ENGINE[@]}" exec "$CTR" bash -c "$1" bash "${@:2}" > "$log" 2>&1 < /dev/null & BG_PID=$!
  tail -n +1 -f --pid="$BG_PID" "$log" & TAIL_PID=$!
  wait "$BG_PID" || RC=$?
  wait "$TAIL_PID" 2>/dev/null || true
  BG_PID="" TAIL_PID=""
}
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only a compiler or linker error, or the heap
# budget check, is the source's fault, and only when nothing in the log points at the network, a package
# install, disk or memory. A bare "Error:" line is not enough: PlatformIO prints those for its own failures.
failure_kind() {
  local hit
  hit="$(grep -m1 -E '[Cc]ould not resolve|[Cc]ouldn.t resolve|Temporary failure|Name or service not known|[Cc]onnection (refused|reset|timed out|aborted)|ConnectionError|[Oo]peration timed out|Network is unreachable|Max retries exceeded|Failed to establish|ReadTimeout|HTTPClientError|Could not install|PackageException|VCSBaseException|UnknownPackageError|unable to access|early EOF|HTTP error [45]|status code [45]|curl error|Errno|No space left|[Cc]annot allocate memory|Killed|signal 9' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -m1 -E '\.(c|cc|cpp|h|hpp|S|s):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|multiple definition of|region .* overflowed|^Error: static data leaves' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}

ws_section "PlatformIO, from .github/requirements/platformio.txt (--require-hashes)"
logged "${W}/pip.log" 'python3 -m venv "$2" && "$2/bin/pip" install --disable-pip-version-check --no-cache-dir --require-hashes -r "$1/.github/requirements/platformio.txt" && "$2/bin/pio" --version' "$SRC" "$PIO"
[[ "$RC" == 0 ]] || ws_no_verdict "installing PlatformIO failed (exit ${RC}); that is not Goldfish's firmware. See ${W}/pip.log"

ws_section "Archives in firmware/toolchain.sha256, into PlatformIO's download cache"
# As upstream: PlatformIO checks no hash for URL packages, so each one is fetched and checked here and
# put where PlatformIO looks first (its download cache, named by the sha1 of the URL).
CACHE=home/.platformio/.cache/downloads
in_tools 'mkdir -p "$1"' "$CACHE" || ws_no_verdict "could not create the download cache"
N_ARCH=0
while read -r sum url; do
  [[ -n "$sum" && "$sum" != \#* ]] || continue
  [[ "$sum" =~ ^[0-9a-f]{64}$ && "$url" == https://* ]] || ws_no_verdict "toolchain.sha256 has a line this script does not understand: ${sum} ${url}"
  key="$(printf %s "$url" | sha1sum | cut -c1-40)"
  fetch "$url" "$CACHE/$key" || ws_no_verdict "toolchain.sha256 names ${url}, which no longer exists"
  got="$(ws_sha256 "${W}/${CACHE}/$key")"
  [[ "$got" == "$sum" ]] || ws_no_verdict "${url} is ${got}, toolchain.sha256 says ${sum}: bad mirror or changed archive"
  echo "ok ${sum}  ${url##*/}"
  N_ARCH=$((N_ARCH + 1))
done < "${H}/firmware/toolchain.sha256"
[[ "$N_ARCH" -gt 0 ]] || ws_no_verdict "toolchain.sha256 lists no archive"

ws_section "Firmware (pio run, as upstream; -v prints the commands, for the link map)"
logged "${W}/build.log" 'cd "$1" && PATH="$2/bin:$PATH" pio run -v -e "$3"' "$FWD" "$PIO" "$PIO_ENV"
echo "SKIP lines in the build log: $(grep -c SKIP "${W}/build.log" || true)"
VERDICT="" FTBFS_KIND=""
if [[ "$RC" != 0 ]]; then
  [[ "$RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${RC}) during the build"
  FTBFS_KIND="$(failure_kind "${W}/build.log")"
  [[ "$FTBFS_KIND" == source:* ]] || ws_no_verdict "the build failed, not shown to be the source's fault (${FTBFS_KIND}). See ${W}/build.log"
  [[ -z "$RECIPE_NEW" ]] || ws_no_verdict "the build failed (${FTBFS_KIND}), but ${RECIPE_NEW}: check the new recipe first. See ${W}/build.log"
  ws_error "the build failed: ${FTBFS_KIND}"
  VERDICT=ftbfs
else
  BUILT="${H}/firmware/.pio/build/${PIO_ENV}"
  [[ -s "${BUILT}/firmware.uf2" ]] || ws_no_verdict "the build ended without firmware.uf2. See ${W}/build.log"
  cp -- "${BUILT}/firmware.uf2" "$OURS"
  # Upstream's two checks after the build. Every package fetched by URL must be one checked above; the
  # list of all packages stands in for build-lock.json, which ws-buildlock cannot make (#1000).
  rc=0
  in_ctr 'cd "$1" && python3 - "$HOME/.platformio/packages" .pio/libdeps > "$HOME/platformio-packages.txt" <<"PY"
import glob, json, os, subprocess, sys
listed = {l.split()[1] for l in open("toolchain.sha256") if l.strip() and not l.startswith("#")}
bad = 0
for f in sorted(glob.glob(sys.argv[1] + "/*/.piopm") + glob.glob(sys.argv[2] + "/*/*/.piopm")):
    m = json.load(open(f)); uri = (m.get("spec") or {}).get("uri") or ""
    print("%-40s %-28s %s" % (m.get("name"), m.get("version"), uri or "registry: " + str((m.get("spec") or {}).get("owner")) + "/" + str((m.get("spec") or {}).get("name"))))
    if uri.startswith("http") and ".git" not in uri and uri not in listed:
        print("NOT IN toolchain.sha256: " + uri); bad = 1
# Packages PlatformIO cloned with git keep .git and get no .piopm: the platform, the Arduino core, libwally.
for g in sorted(glob.glob(os.path.dirname(sys.argv[1]) + "/platforms/*/.git") + glob.glob(sys.argv[1] + "/*/.git") + glob.glob(sys.argv[2] + "/*/*/.git")):
    d = os.path.dirname(g)
    def git(*a): return subprocess.run(("git", "-C", d) + a, capture_output=True, text=True).stdout.strip()
    print("%-40s %-28s git %s %s" % (os.path.basename(d), "", git("config", "remote.origin.url"), git("rev-parse", "HEAD")))
    for l in git("submodule", "status", "--recursive").splitlines():
        q = l.split(); print("  submodule %-36s %s" % (q[1], q[0].lstrip("+-U")))
sys.exit(3 if bad else 0)
PY' "$FWD" || rc=$?
  mv -f "${W}/home/platformio-packages.txt" "${W}/platformio-packages.txt" 2>/dev/null && cat "${W}/platformio-packages.txt" || true
  case "$rc" in
    0) ;;
    3) ws_no_verdict "PlatformIO fetched a URL package that toolchain.sha256 does not pin (see above); upstream's build would have refused it" ;;
    *) ws_no_verdict "could not list the PlatformIO packages (exit $rc)" ;;
  esac
  SHOWN="$(sed -n 's/#define FW_VERSION "\(.*\)"/\1/p' "${H}/firmware/include/version.h" 2>/dev/null || true)"
  [[ "$SHOWN" == "$TAG" ]] || ws_no_verdict "the firmware shows '${SHOWN}', expected '${TAG}' (git could not read the tag or the tree): not the release's build"
  ws_ok "the firmware shows ${SHOWN}; every URL package is in toolchain.sha256"
fi

# ---- Compare ------------------------------------------------------------------
OURS_SHA="N/A" OURS_LEN=0
if [[ -z "$VERDICT" ]]; then
  ws_section "Compare"
  OURS_SHA="$(ws_sha256 "$OURS")" OURS_LEN="$(wc -c < "$OURS")"
  cmp_rc=0
  cmp -s "$OFF" "$OURS" || cmp_rc=$?
  case "$cmp_rc" in
    0) VERDICT=reproducible; ws_ok "firmware.uf2 matches byte for byte" ;;
    1) VERDICT=not_reproducible; ws_warn "firmware.uf2 differs"
       # Differing bytes by UF2 block: 512-byte blocks, 32-byte header, payload at the flash address in bytes 12-15.
       in_tools 'python3 - "$HOME/official/firmware.uf2" "$HOME/built/firmware.uf2" <<"PY"
import struct, sys
a, b = open(sys.argv[1], "rb").read(), open(sys.argv[2], "rb").read()
if len(a) != len(b): print("size: official %d B, ours %d B" % (len(a), len(b)))
def where(x, i):   # (block, area), and the flash address of a payload byte
    k, o = divmod(i, 512); blk = x[k * 512:k * 512 + 512]
    if len(blk) < 32: return (k, "past the end"), None
    addr, size = struct.unpack_from("<II", blk, 12)
    if 32 <= o < 32 + size: return (k, "payload"), addr + o - 32
    return (k, "header" if o < 32 else "block padding or end magic"), None
i, n = 0, min(len(a), len(b))
while i < n:
    if a[i] == b[i]: i += 1; continue
    j, (w, at) = i, where(b, i)
    while j < n and a[j] != b[j] and where(b, j)[0] == w: j += 1
    print("offset %d-%d (%d B): block %d, %s%s" % (i, j - 1, j - i, w[0], w[1], "" if at is None else ", flash from 0x%08x" % at))
    i = j
PY' >> "$DIFF_FILE" || ws_warn "could not list the differing ranges"
       [[ -z "$RECIPE_NEW" ]] || ws_no_verdict "firmware.uf2 differs (${OURS_SHA}, official ${OFF_SHA}), but ${RECIPE_NEW}: check the new recipe first. Differences: ${DIFF_FILE}" ;;
    *) ws_no_verdict "could not compare the files (cmp exit ${cmp_rc})" ;;
  esac
fi

# ---- Prebuilt parts (report only) ------------------------------------------------
# The link is run once more, by hand, with a link map; the verdict build above is left as upstream runs it.
# Which prebuilt files count under Luis's rule is open: listed, never folded into the verdict.
MAP_OK=0
if [[ -n "$OURS_SHA" && "$OURS_SHA" != N/A ]]; then
  ws_section "Prebuilt parts in the firmware (link map; report only)"
  LINK="$(grep -m1 -E " -o \.pio/build/${PIO_ENV}/firmware\.elf " "${W}/build.log" || true)"
  if [[ -z "$LINK" || "$LINK" == *@/tmp/* ]]; then
    ws_warn "no usable link command in the build log; no link map"
  else
    printf '%s\n' "${LINK/ -o .pio\/build\/${PIO_ENV}\/firmware.elf / -o .pio/build/${PIO_ENV}/map.elf -Wl,-Map=.pio/build/${PIO_ENV}/firmware.map }" > "${W}/home/link-map.sh"
    rc=0
    in_ctr 'cd "$1" && export PATH="$HOME/.platformio/packages/toolchain-rp2040-earlephilhower/bin:$PATH" && bash "$HOME/link-map.sh" && cp ".pio/build/$2/firmware.map" "$HOME/firmware.map" && cmp -s ".pio/build/$2/map.elf" ".pio/build/$2/firmware.elf" && arm-none-eabi-readelf -S -W ".pio/build/$2/firmware.elf" > "$HOME/sections.txt"' "$FWD" "$PIO_ENV" || rc=$?
    if [[ "$rc" == 0 ]]; then
      echo "Relinked with -Wl,-Map: the ELF is identical to the build's firmware.elf. Map: ${W}/home/firmware.map"
      in_ctr 'cd "$1" && python3 - "$HOME/firmware.map" "$HOME/.platformio/packages/" "$HOME/sections.txt" > "$HOME/prebuilt.txt" <<"PY"
import collections, hashlib, os, re, sys
lines = open(sys.argv[1]).read().splitlines()
pk = sys.argv[2]
# Output sections from readelf -S: allocated PROGBITS are bytes in the image; allocated NOBITS (.bss, heap,
# stack) only reserve RAM and are counted apart; the rest (debug, comments) is not in the firmware.
kind = {}
for l in open(sys.argv[3]):
    t = l.split("]", 1)[1].split() if l.lstrip().startswith("[") and "]" in l else []
    if len(t) == 10 and "A" in t[6]: kind[t[0]] = "img" if t[1] != "NOBITS" else "ram"
if not kind: sys.exit("no allocated sections in the readelf output")
start = next(i for i, l in enumerate(lines) if l.startswith("Linker script and memory map"))
kept, ram, members, loaded = collections.Counter(), collections.Counter(), collections.defaultdict(set), []
out = ""
rx = re.compile(r"^\s+(\S+\s+)?0x[0-9a-f]+\s+0x([0-9a-f]+)\s+(\S+)$")
for l in lines[start:]:
    if l.startswith("LOAD "): loaded.append(os.path.normpath(l[5:].strip())); continue
    if l and not l[0].isspace(): out = l.split()[0]; continue
    m = rx.match(l)
    if not m or out not in kind: continue
    size, path = int(m.group(2), 16), m.group(3)
    a = re.match(r"^(.*?)\((.*)\)$", path)
    f = os.path.normpath(a.group(1) if a else path)
    if not size: continue
    if kind[out] == "ram": ram[f] += size; continue
    kept[f] += size; a and members[f].add(a.group(2))
def name(f): return f.replace(pk, "packages/")
seen = set()
for f in loaded + sorted(kept) + sorted(ram):
    if f in seen or f.startswith(".pio/") or not os.path.isfile(f): continue
    seen.add(f)
    h = hashlib.sha256(open(f, "rb").read()).hexdigest()
    what = "%8d B in the image, %3d members" % (kept[f], len(members[f])) if kept[f] else "      nothing in the image"
    print("%s, %6d B RAM reserved  %s  %s" % (what, ram[f], h, name(f)))
PY' "$FWD" && cat "${W}/home/prebuilt.txt" && MAP_OK=1 || ws_warn "could not read the link map"
    else
      ws_warn "relinking with a map failed or gave another ELF (exit $rc); no link map"
    fi
  fi
  echo "Generated data in the source, not rebuilt here: firmware/src/app/word_model.h (handwriting model, int8 weights) $(ws_sha256 "${H}/firmware/src/app/word_model.h")"
fi

# ---- Verdict -------------------------------------------------------------------
case "$VERDICT" in
  reproducible) DIFF_TEXT="(none: firmware.uf2 is identical)" ;;
  ftbfs) DIFF_TEXT="Build failed: ${FTBFS_KIND}" ;;
  *) DIFF_TEXT="$(ws_diff_preview "$DIFF_FILE")" ;;
esac
NOTES="Alby Goldfish ${VERSION} firmware.uf2: ${TAG} (${COMMIT}, ${TAG_TYPE} tag) built in ${SRC} as ${RECIPE}: PlatformIO from the hash-pinned requirements, every archive checked against firmware/toolchain.sha256, then pio run.
Build image: ${IMAGE_NAMED} (${IMAGE_WHY}). It runs ${PY_RUNS}.
Official file matches the release's SHA256SUMS (not signed; the GitHub build attestation is not checked).
No signature in the firmware and no secure boot: nothing set aside.
No build-lock.json: ws-buildlock reads no PlatformIO packages (#1000)."
[[ "$VERDICT" == ftbfs ]] || NOTES+=$'\n'"The PlatformIO packages the build installed are listed in the log."
[[ -z "$RECIPE_NEW" ]] || NOTES+=$'\n'"${RECIPE_NEW}; the result matches byte for byte all the same."
[[ "$MAP_OK" != 1 ]] || NOTES+=$'\n'"Prebuilt files that give bytes to the firmware (e.g. the Arduino core's libpico.a, the toolchain's libc and libgcc) are listed in the log with their sha256, from a link map; they are not rebuilt here."
if [[ "$VERDICT" == ftbfs ]]; then NOTES+=$'\n'"Build failed: ${FTBFS_KIND}"
else NOTES+=$'\n'"Compared: every byte of firmware.uf2. Official ${OFF_SHA}, ours ${OURS_SHA}."; fi

ws_section "File hashes (sha256)"
echo "official  ${OFF_SHA}  firmware.uf2 (${OFF_LEN} B)"
echo "ours      ${OURS_SHA}  firmware.uf2 (${OURS_LEN} B)"

echo
ws_results_block "$APP_ID" "N/A" "$VERSION" "N/A" "$VERDICT" "$OFF_SHA" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Build image -----"
echo "${IMAGE_NAMED} (${IMAGE_WHY}); it runs ${PY_RUNS}"
echo "----- Signatures -----"
echo "Source:   tag ${TAG}, ${TAG_TYPE}; tag object ${TAG_SIG}; commit ${COMMIT_SIG}; not checked against a key"
echo "Release:  ${REL_SIG}"
echo "Firmware: none; the RP2350 boots any UF2 (no secure boot)"
echo "----- Hashes -----"
echo "appHash is the sha256 of firmware.uf2 as published and listed in SHA256SUMS: use this one."
ws_write_yaml "$VERDICT" "$NOTES" "$OFF_SHA"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
