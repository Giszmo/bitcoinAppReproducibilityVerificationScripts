#!/usr/bin/env bash
# seedsigner-v2.0.0_build.sh - SeedSigner OS (seedsigner) Raspberry Pi image reproducible build verification
# Version:          v2.0.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-10
# Organization:     WalletScrutiny.com
# App ID:           seedsigner
# Project:          https://github.com/SeedSigner/seedsigner (app, releases)
#                   https://github.com/SeedSigner/seedsigner-os (Buildroot image builder)
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit. It never touches a device or an SD card.
# Usage: seedsigner-v2.0.0_build.sh --version VERSION --arch pi0|pi02w|pi2|pi4 [--binary PATH] [--type img]
# Steps:
#   1. Resolve the release tag in both repos explicitly (refs/tags/VERSION, then refs/tags/vVERSION). Never a
#      branch, never the default branch: seedsigner-os's branch 0.8.8 is not its tag 0.8.8.
#   2. Official seedsigner_os.VERSION.BOARD.img (--binary, or downloaded from the release). It must match the
#      release's seedsigner.VERSION.sha256.txt, and that file's .sig must be good by the SeedSigner key
#      (fingerprint pinned below). Otherwise no verdict.
#   3. Clone seedsigner-os at its tag with the buildroot submodule, in a container.
#   4. Upstream's build (docs/building.md): DOCKER_DEFAULT_PLATFORM=linux/amd64,
#      SS_ARGS="--BOARD --app-branch=TAG" docker compose up --build. Done without compose: the tag's
#      Dockerfile is built and run as linux/amd64 with the compose file's mounts and command. One change,
#      printed: FROM debian:12 pinned by digest.
#   5. The app is cloned by upstream's build.sh with --app-branch, as upstream documents. Not
#      --app-commit-id: that clones the default branch and resets it, so version.json is named after
#      that branch, not the release, and the image can never match. `git clone -b` takes a branch over a
#      same-name tag, so: before the build, an app branch named like the tag must point at the tag's
#      commit; after it, version.json in the image overlay must name the release and the tag's commit.
#      Otherwise no verdict.
#   6. Verdict: the whole .img, byte for byte. Boot partition files are hashed and diffed as evidence only.
#   7. ws-buildlock (#1000) records the build: build-lock/build-lock.json in the workspace.
# Known gap: that build-lock.json lists 0 dependencies. ws-buildlock 0.4.0 reads Gradle, npm, pub, cargo and
#   committed binaries; Buildroot uses none of them. Recording Buildroot's packages (`make show-info`) is a
#   ws-buildlock change, not this script's.
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault:
#   network, mirror, registry, runtime, host, a bad official file, or a build failure without a compiler or
#   linker diagnostic (#1036). ftbfs only for such a diagnostic in the Buildroot log.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input, root or no library; 130 stopped.

SCRIPT_NAME="seedsigner-v2.0.0_build.sh"
SCRIPT_VERSION="v2.0.0"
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

APP_ID="seedsigner"
APP_REPO="https://github.com/SeedSigner/seedsigner.git"
OS_REPO="https://github.com/SeedSigner/seedsigner-os.git"
RELEASES="https://github.com/SeedSigner/seedsigner/releases/download"
BOARDS="pi0 pi02w pi2 pi4"
# bash, git, curl, gnupg (buildpack-deps:bookworm-scm on 2026-12-10).
TOOLS_IMAGE="docker.io/library/buildpack-deps@sha256:c1074fbc2283024832adb97a9dab3f7717bbbb49e606cd00ccbfcdcb4ca92c8d"
# Upstream's FROM debian:12, pinned (debian:12 on 2026-12-10). The apt packages it installs are not pinned.
DEBIAN_IMAGE="docker.io/library/debian@sha256:1d04200c2ece1d4d75a2a6f8e11ebce7d86a2ae28b34bb2c9cbb3ee9f4953e75"
# Release signing key, seedsigner_pubkey.gpg in the app repo (primary key fingerprint).
SS_KEY_FPR="46739B74B56AD88F14B0882EC7EF709007260119"
# scripts/rb/ws-buildlock.sh 0.4.0 (#1000), by commit and sha256.
BUILDLOCK_REV=0a995d9fa779ac6083b30a5269a689643d6b26b2
BUILDLOCK_SHA=9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97

usage() {
  cat <<'USAGE'
seedsigner-v2.0.0_build.sh - verify a SeedSigner OS image for one Raspberry Pi board

  --version   Required. SeedSigner release, e.g. 0.8.8
  --arch      Board: pi0 (Pi Zero, Zero W), pi02w (Zero 2 W, Pi 3), pi2, pi4 (Pi 4, Pi 400, CM4).
              Taken from the --binary file name when not given
  --binary    Optional. The official seedsigner_os.VERSION.BOARD.img, or a directory holding it.
              Without it the image is downloaded from the GitHub release
  --type      Accepted for ABS compatibility; the only type is img

Example: seedsigner-v2.0.0_build.sh --version 0.8.8 --arch pi0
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
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 0.8.8)"
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || ws_invalid "--binary not found: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
  if [[ -z "$ARCH" && -f "$BINARY" && "${BINARY##*/}" =~ \.(pi0|pi02w|pi2|pi4)\.img$ ]]; then
    ARCH="${BASH_REMATCH[1]}"
    ws_info "--arch ${ARCH}, from the --binary file name"
  fi
fi
ARCH="${ARCH,,}"
[[ -n "$ARCH" && " $BOARDS " == *" $ARCH "* ]] || { usage; ws_invalid "--arch must be one of: ${BOARDS} (got '${ARCH}')"; }
[[ -z "$TYPE" || "${TYPE,,}" == img ]] || ws_warn "--type '$TYPE' is ignored: SeedSigner publishes one type, img"
IMG="seedsigner_os.${VERSION}.${ARCH}.img"
if [[ -d "$BINARY" ]]; then
  [[ -f "${BINARY}/${IMG}" ]] || ws_invalid "no ${IMG} in directory ${BINARY}"
  BINARY="${BINARY}/${IMG}"
fi

ws_install_traps
ws_results_init
ws_engine
ws_workspace "$APP_ID" "$VERSION"
W="$WS_WORKDIR"
SRC="${W}/src" OFF="${W}/official"
DIFF_FILE="${W}/diff_full.txt"
RUN_TAG="$(ws_sanitize "${VERSION}-${ARCH}-${WS_RUN_ID}")"
mkdir "$OFF" "${W}/empty"
: > "$DIFF_FILE"

# ---- Tools container ----------------------------------------------------------
# tools SCRIPT ARGS...: sh in the tools image with the workspace at /w. Files end up owned by the caller:
# rootless podman maps the container's root to the caller; docker runs as the caller's uid.
CALLER_FLAGS=()
[[ "$WS_ENGINE" == podman ]] || CALLER_FLAGS=(--user "$(id -u):$(id -g)")
TOOLS_FLAGS=(--rm -e HOME=/tmp -e GIT_TERMINAL_PROMPT=0 -v "$W:/w" -w /w "${CALLER_FLAGS[@]}" --entrypoint sh)
tools() { local s="$1"; shift; ws_ctr run "${TOOLS_FLAGS[@]}" "$TOOLS_IMAGE" -c "$s" sh "$@" < /dev/null; }

ws_section "Tools image"
ws_ctr pull "$TOOLS_IMAGE" > /dev/null || ws_no_verdict "could not pull $TOOLS_IMAGE"
WS_CHOWN_IMAGE="$TOOLS_IMAGE"   # public image, kept; only this run's own images are removed
echo "$TOOLS_IMAGE"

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

# Fetched now, so a network failure ends the run before hours of building.
fetch "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" ws-buildlock.sh \
  || ws_no_verdict "ws-buildlock.sh ${BUILDLOCK_REV} not found on GitLab"
[[ "$(ws_sha256 "${W}/ws-buildlock.sh")" == "$BUILDLOCK_SHA" ]] || ws_no_verdict "ws-buildlock.sh ${BUILDLOCK_REV} is not sha256 ${BUILDLOCK_SHA}"

# ---- Release tags ---------------------------------------------------------------
# tag_of REPO: "TAG COMMIT TAGOBJECT BRANCHCOMMIT|none" for refs/tags/VERSION, else refs/tags/vVERSION.
tag_of() {
  local out rc=0
  out="$(tools 'r="$(git ls-remote --tags --heads "$1")" || exit 10
    for t in "$2" "v$2"; do
      o="$(printf "%s\n" "$r" | awk -v x="refs/tags/$t" "\$2 == x {print \$1}")"
      [ -n "$o" ] || continue
      c="$(printf "%s\n" "$r" | awk -v x="refs/tags/$t^{}" "\$2 == x {print \$1}")"
      b="$(printf "%s\n" "$r" | awk -v x="refs/heads/$t" "\$2 == x {print \$1}")"
      echo "$t ${c:-$o} $o ${b:-none}"; exit 0
    done
    exit 11' "$1" "$VERSION")" || rc=$?
  case "$rc" in
    0) echo "$out" ;;
    11) return 1 ;;
    *) ws_no_verdict "could not list the refs of $1 (exit $rc)" ;;
  esac
}
ws_section "Release tags"
APP_REF="$(tag_of "$APP_REPO")" || ws_invalid "no tag ${VERSION} or v${VERSION} in ${APP_REPO}"
read -r APP_TAG APP_COMMIT APP_TAG_OBJ APP_BRANCH <<< "$APP_REF"
OS_REF="$(tag_of "$OS_REPO")" || ws_no_verdict "SeedSigner ${VERSION} is released, but ${OS_REPO} has no tag ${VERSION} or v${VERSION} to build it with"
read -r OS_TAG OS_COMMIT OS_TAG_OBJ OS_BRANCH <<< "$OS_REF"
echo "seedsigner     tag ${APP_TAG} = ${APP_COMMIT}; branch ${APP_TAG}: ${APP_BRANCH}"
echo "seedsigner-os  tag ${OS_TAG} = ${OS_COMMIT}; branch ${OS_TAG}: ${OS_BRANCH} (not used)"
[[ "$APP_BRANCH" == none || "$APP_BRANCH" == "$APP_COMMIT" ]] \
  || ws_no_verdict "the app repo's branch ${APP_TAG} (${APP_BRANCH}) is not its tag ${APP_TAG} (${APP_COMMIT}); upstream's --app-branch=${APP_TAG} would build the branch"

# ---- Official release -------------------------------------------------------------
ws_section "Official release"
SUMS="seedsigner.${VERSION}.sha256.txt"
fetch "${RELEASES}/${APP_TAG}/${SUMS}" "official/${SUMS}" || ws_invalid "release ${APP_TAG} publishes no ${SUMS}"
fetch "${RELEASES}/${APP_TAG}/${SUMS}.sig" "official/${SUMS}.sig" || ws_no_verdict "release ${APP_TAG} publishes no ${SUMS}.sig"
# The key comes from the app repo at the release tag; its fingerprint must be the one pinned above.
rc=0
APP_INFO="$(tools '
  git init -q app && cd app && git remote add origin "$1" || exit 10
  git fetch -q --depth 1 origin "refs/tags/$2:refs/tags/$2" || exit 10
  git -c advice.detachedHead=false checkout -q "refs/tags/$2" || exit 10
  if git cat-file commit HEAD | grep -q "^gpgsig"; then cs=signed; else cs=unsigned; fi
  if [ "$(git cat-file -t "refs/tags/$2")" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then ts=signed; else ts=unsigned; fi
  export GNUPGHOME=/w/gnupg; mkdir -m 700 /w/gnupg || exit 10
  gpg -q --import seedsigner_pubkey.gpg 2> /dev/null || exit 30
  gpg --with-colons --fingerprint | grep -q "^fpr:*$3:" || exit 30
  gpg --status-fd 1 --verify "/w/official/$4.sig" "/w/official/$4" 2> /dev/null | grep -qE "^\[GNUPG:\] VALIDSIG .* $3\$" || exit 31
  echo "$(git rev-parse HEAD) $cs $ts"
' "$APP_REPO" "$APP_TAG" "$SS_KEY_FPR" "$SUMS")" || rc=$?
case "$rc" in
  0) ;;
  30) ws_no_verdict "seedsigner_pubkey.gpg at ${APP_TAG} is not the pinned key ${SS_KEY_FPR}" ;;
  31) ws_no_verdict "${SUMS}.sig is not a good signature by ${SS_KEY_FPR}" ;;
  *) ws_no_verdict "could not fetch ${APP_REPO} at ${APP_TAG} (exit $rc)" ;;
esac
read -r APP_HEAD APP_COMMIT_SIG APP_TAG_SIG <<< "$APP_INFO"
[[ "$APP_HEAD" == "$APP_COMMIT" ]] || ws_no_verdict "fetched ${APP_TAG} is ${APP_HEAD}, ls-remote said ${APP_COMMIT}"
SIG_STATUS="${SUMS}.sig: good signature by ${SS_KEY_FPR}"
echo "$SIG_STATUS"

WANT="$(awk -v n="$IMG" '{f=$2; sub(/^\*/, "", f)} f == n {print $1}' "${OFF}/${SUMS}")"
[[ "$WANT" =~ ^[0-9a-f]{64}$ ]] || ws_invalid "the signed ${SUMS} lists no ${IMG}: no ${ARCH} image in release ${VERSION}"
if [[ -n "$BINARY" ]]; then
  cp -- "$BINARY" "${OFF}/${IMG}"
  echo "Using the given file: $BINARY"
else
  echo "Downloading ${RELEASES}/${APP_TAG}/${IMG}"
  fetch "${RELEASES}/${APP_TAG}/${IMG}" "official/${IMG}" || ws_no_verdict "the signed ${SUMS} lists ${IMG}, but the release has no such file"
fi
OFF_SHA="$(ws_sha256 "${OFF}/${IMG}")"
if [[ "$OFF_SHA" != "$WANT" ]]; then
  OTHER="$(awk -v h="$OFF_SHA" '$1 == h {f=$2; sub(/^\*/, "", f); print f}' "${OFF}/${SUMS}")"
  [[ -z "$OTHER" ]] || ws_invalid "the given file is ${OTHER}, not ${IMG}"
  ws_no_verdict "${IMG} is ${OFF_SHA}, but the signed ${SUMS} says ${WANT}"
fi
echo "Official ${IMG}: ${OFF_SHA} (matches the signed ${SUMS})"

# ---- Source -------------------------------------------------------------------
ws_section "Source: seedsigner-os ${OS_TAG}"
rc=0
OS_INFO="$(tools '
  git init -q src && cd src && git remote add origin "$1" || exit 10
  git fetch -q --depth 1 origin "refs/tags/$2:refs/tags/$2" || exit 10
  git -c advice.detachedHead=false checkout -q "refs/tags/$2" || exit 10
  git submodule --quiet update --init --recursive --depth 1 ||
    git submodule --quiet update --init --recursive || exit 12
  if git cat-file commit HEAD | grep -q "^gpgsig"; then cs=signed; else cs=unsigned; fi
  if [ "$(git cat-file -t "refs/tags/$2")" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then ts=signed; else ts=unsigned; fi
  echo "$(git rev-parse HEAD) $cs $ts"
' "$OS_REPO" "$OS_TAG")" || rc=$?
case "$rc" in
  0) ;;
  12) ws_no_verdict "could not fetch the submodules of seedsigner-os ${OS_TAG}" ;;
  *) ws_no_verdict "could not fetch ${OS_REPO} at ${OS_TAG} (exit $rc)" ;;
esac
read -r OS_HEAD OS_COMMIT_SIG OS_TAG_SIG <<< "$OS_INFO"
[[ "$OS_HEAD" == "$OS_COMMIT" ]] || ws_no_verdict "fetched ${OS_TAG} is ${OS_HEAD}, ls-remote said ${OS_COMMIT}"
tag_kind() { [[ "$1" != "$2" ]] && echo annotated || echo lightweight; }
APP_TAG_TYPE="$(tag_kind "$APP_TAG_OBJ" "$APP_COMMIT")" OS_TAG_TYPE="$(tag_kind "$OS_TAG_OBJ" "$OS_COMMIT")"
echo "seedsigner-os ${OS_TAG} (${OS_TAG_TYPE} tag) = ${OS_COMMIT}"
tools 'cd src && git submodule status' | sed 's/^/submodule/'
[[ -d "${SRC}/opt/${ARCH}" && -f "${SRC}/opt/build.sh" ]] || ws_no_verdict "seedsigner-os ${OS_TAG} has no board config ${ARCH}"

# ---- Dockerfile ---------------------------------------------------------------
ws_section "Dockerfile"
[[ "$(grep -c '^FROM ' "${SRC}/Dockerfile")" == 1 ]] && grep -qxE 'FROM debian:12[[:space:]]*' "${SRC}/Dockerfile" \
  || ws_no_verdict "the Dockerfile at ${OS_TAG} no longer builds FROM debian:12, which this script pins"
sed -E "s#^FROM debian:12[[:space:]]*\$#FROM ${DEBIAN_IMAGE}#" "${SRC}/Dockerfile" > "${W}/Dockerfile.pinned"
diff "${SRC}/Dockerfile" "${W}/Dockerfile.pinned" || true
CTX="${W}/empty"   # upstream's context is the repo; nothing in it is used unless the Dockerfile copies
! grep -qiE '^(COPY|ADD)[[:space:]]' "${SRC}/Dockerfile" || CTX="$SRC"

# ---- Build --------------------------------------------------------------------
# Upstream sets no limit; a very high nofile limit makes some build tools crawl.
NOFILE="$(ulimit -Hn)"
[[ "$NOFILE" =~ ^[0-9]+$ && "$NOFILE" -lt 65536 ]] || NOFILE=65536
RC=0 BG_PID="" TAIL_PID=""
# The engine itself, not ws_ctr: a function sent to the background cannot be stopped as one process.
ENGINE=("$WS_ENGINE")
[[ "$WS_ENGINE" != podman ]] || ENGINE+=(--cgroup-manager=cgroupfs)
# Called first by the library's EXIT trap, so a stop ends a running build at once.
ws_cleanup_hook() { local p; for p in "$BG_PID" "$TAIL_PID"; do [[ -z "$p" ]] || kill -TERM "$p" 2>/dev/null || true; done; }
# logged LOG ARGS...: the engine with ARGS in the background, to LOG and shown live; its exit code in RC.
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
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only a compiler or linker diagnostic is the
# source's fault, and only when nothing in the log points at the network, a mirror, the disk or memory.
failure_kind() {
  local hit
  hit="$(grep -m1 -E 'Could not resolve|Temporary failure|unable to resolve|[Cc]onnection (refused|reset|timed out)|[Rr]ead ?timed ?out|Network is unreachable|unable to access|early EOF|RPC failed|Failed to fetch|HTTP [Ee]rror [45]|ERROR [45][0-9][0-9]|[45][0-9][0-9] Not Found|status code[: ]+[45][0-9][0-9]|has wrong sha256 hash|No hash found for|SSLError|NewConnectionError|ConnectionError|No matching distribution|Could not find a version|THESE PACKAGES DO NOT MATCH THE HASHES|toomanyrequests|rate limit|No space left|[Cc]annot allocate memory|Killed|signal terminated program' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -m1 -E '\.(c|cc|cpp|h|hpp|S):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|region .* overflowed' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}

ws_section "Builder image (upstream Dockerfile, linux/amd64)"
BUILDER="localhost/ws-seedsigner-builder:${RUN_TAG}"
ws_track_image "$BUILDER"; WS_CHOWN_IMAGE="$TOOLS_IMAGE"
logged "${W}/builder.log" build --platform linux/amd64 --no-cache -f "${W}/Dockerfile.pinned" -t "$BUILDER" "$CTX"
[[ "$RC" == 0 ]] || ws_no_verdict "the builder image failed (exit ${RC}); it holds no SeedSigner code. See ${W}/builder.log"

ws_section "SeedSigner OS ${ARCH} (Buildroot, 25 minutes to 2.5 hours, 20-30 GB)"
CTR="ws-seedsigner-${RUN_TAG}"
mkdir -p "${SRC}/images" "${SRC}/.ccache" "${SRC}/.buildroot-ccache" "${SRC}/.buildroot_dl"
ws_track_container "$CTR"
# docker-compose.yml at the tag: these five mounts, the image's entrypoint ./build.sh, SS_ARGS as its arguments.
logged "${W}/build.log" run --rm --name "$CTR" --platform linux/amd64 --ulimit "nofile=${NOFILE}:${NOFILE}" \
  -v "${SRC}/opt:/opt" -v "${SRC}/images:/images" -v "${SRC}/.ccache:/root/.cache/ccache" \
  -v "${SRC}/.buildroot-ccache:/root/.buildroot-ccache" -v "${SRC}/.buildroot_dl:/buildroot_dl" \
  "$BUILDER" "--${ARCH}" "--app-branch=${APP_TAG}"
echo "SKIP lines in the build log: $(grep -c SKIP "${W}/build.log" || true)"
BUILT="${SRC}/images/seedsigner_os.${APP_TAG}.${ARCH}.img"
VERDICT="" FTBFS_KIND=""
if [[ "$RC" != 0 ]]; then
  [[ "$RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${RC}) during the build"
  FTBFS_KIND="$(failure_kind "${W}/build.log")"
  [[ "$FTBFS_KIND" == source:* ]] || ws_no_verdict "the build failed, not shown to be the source's fault (${FTBFS_KIND}). See ${W}/build.log"
  ws_error "the build failed: ${FTBFS_KIND}"
  VERDICT=ftbfs
else
  [[ -f "$BUILT" ]] || ws_no_verdict "the build ended without ${BUILT##*/}. See ${W}/build.log"
fi

# ---- What was built ---------------------------------------------------------------
VJ="${SRC}/opt/rootfs-overlay/opt/src/seedsigner/version.json"
VJ_NAME="$(sed -n 's/.*"name": *"\([^"]*\)".*/\1/p' "$VJ" 2>/dev/null | head -n1 || true)"
VJ_HASH="$(sed -n 's/.*"short_commit_hash": *"\([0-9a-f]*\)".*/\1/p' "$VJ" 2>/dev/null | head -n1 || true)"
if [[ -z "$VERDICT" ]]; then
  ws_section "Built app (version.json)"
  echo "name ${VJ_NAME:-missing}, short_commit_hash ${VJ_HASH:-missing}"
  [[ "$VJ_NAME" == "v${VERSION}" && -n "$VJ_HASH" && "$APP_COMMIT" == "$VJ_HASH"* ]] \
    || ws_no_verdict "the image was not built from ${APP_TAG} at ${APP_COMMIT}: version.json says '${VJ_NAME}' at '${VJ_HASH}'"
fi

# ---- Compare ------------------------------------------------------------------
BUILT_SHA="N/A"
if [[ -z "$VERDICT" ]]; then
  ws_section "Compare"
  BUILT_SHA="$(ws_sha256 "$BUILT")"
  cmp_rc=0
  cmp -s "${OFF}/${IMG}" "$BUILT" || cmp_rc=$?
  case "$cmp_rc" in
    0) VERDICT=reproducible; ws_ok "${IMG} matches byte for byte" ;;
    1) VERDICT=not_reproducible; ws_warn "${IMG} differs" ;;
    *) ws_no_verdict "could not compare the images (cmp exit ${cmp_rc})" ;;
  esac
fi
if [[ "$VERDICT" == not_reproducible ]]; then
  n="$(cmp -l "${OFF}/${IMG}" "$BUILT" 2>/dev/null | awk -v f="${W}/diff_bytes.txt" 'NR <= 10000 {print > f} END {print NR}')" || true
  echo "${IMG}: ${n:-?} bytes differ (official $(wc -c < "${OFF}/${IMG}") B, built $(wc -c < "$BUILT") B); first 10000 in ${W}/diff_bytes.txt" >> "$DIFF_FILE"
  # Evidence only, never the verdict: each partition's sha256, and every file of a FAT partition.
  mkdir "${W}/evidence"
  cp -- "$BUILT" "${W}/evidence/built.img"
  ln -- "${OFF}/${IMG}" "${W}/evidence/official.img" 2>/dev/null || cp -- "${OFF}/${IMG}" "${W}/evidence/official.img"
  ws_ctr run --rm "${CALLER_FLAGS[@]}" -e HOME=/tmp -e MTOOLS_SKIP_CHECK=1 -v "${W}/evidence:/e" -w /e --entrypoint bash "$BUILDER" -c '
    for i in official built; do
      sfdisk -d "$i.img" 2> /dev/null | sed -n "s/^$i\.img\([0-9]*\) : start= *\([0-9]*\), size= *\([0-9]*\), type=\([0-9a-fx]*\).*/\1 \2 \3 \4/p" |
      while read -r p s n t; do
        echo "partition $p type $t sectors $n sha256 $(tail -c +$((s * 512 + 1)) "$i.img" | head -c $((n * 512)) | sha256sum | cut -c1-64)"
        case "$t" in b|c|e|ef) mkdir -p "$i.p$p"; mcopy -s -n -i "$i.img@@$((s * 512))" ::/ "$i.p$p/" 2> /dev/null &&
          (cd "$i.p$p" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum | sed "s/^/p$p /") ;; esac
      done > "$i.txt"
    done' < /dev/null || ws_warn "could not list the partitions (evidence only)"
  rm -f -- "${W}/evidence/built.img" "${W}/evidence/official.img"
  diff "${W}/evidence/official.txt" "${W}/evidence/built.txt" 2> /dev/null | grep '^[<>]' | sed 's/^</official/; s/^>/built   /' >> "$DIFF_FILE" || true
fi

# ---- build-lock (#1000) ------------------------------------------------------------
if [[ "$VERDICT" != ftbfs ]]; then
  ws_section "build-lock"
  tools 'bash ws-buildlock.sh --out build-lock --src src --app-id "$1" --version "$2" --platform hardware --commit "$3"' \
    "$APP_ID" "$VERSION" "$OS_COMMIT" || ws_warn "ws-buildlock.sh failed; no build-lock.json"
  [[ ! -f "${W}/build-lock/build-lock.json" ]] || echo "Upload with the verification: ${W}/build-lock/build-lock.json"
fi

# ---- Verdict -------------------------------------------------------------------
case "$VERDICT" in
  reproducible) DIFF_TEXT="(none: the built ${IMG} is identical byte for byte)" ;;
  ftbfs) DIFF_TEXT="Build failed: ${FTBFS_KIND}" ;;
  *) DIFF_TEXT="$(ws_diff_preview "$DIFF_FILE")" ;;
esac
NOTES="SeedSigner ${VERSION} ${ARCH}: seedsigner-os ${OS_TAG} (${OS_COMMIT}, ${OS_TAG_TYPE} tag) built with upstream's Dockerfile and build.sh --${ARCH} --app-branch=${APP_TAG}, app ${APP_COMMIT} (${APP_TAG_TYPE} tag).
Official file matches the release's ${SUMS}; ${SIG_STATUS}.
Not rebuilt: the Raspberry Pi GPU firmware (closed source, fetched by Buildroot against its pinned hash). Builder apt packages are not pinned.
build-lock.json lists 0 dependencies: ws-buildlock 0.4.0 reads none of Buildroot's sources (#1000)."
if [[ "$VERDICT" == ftbfs ]]; then NOTES+=$'\n'"Build failed: ${FTBFS_KIND}"
else NOTES+=$'\n'"Compared: the whole ${IMG}, byte for byte. Official ${OFF_SHA}, built ${BUILT_SHA}."; fi

ws_section "File hashes (sha256)"
echo "official ${OFF_SHA}  ${IMG}"
echo "built    ${BUILT_SHA}  ${BUILT##*/}"

echo
ws_results_block "$APP_ID" "N/A" "$VERSION" "N/A" "$VERDICT" "$OFF_SHA" "$APP_COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "seedsigner:    tag ${APP_TAG}, ${APP_TAG_TYPE}; tag object ${APP_TAG_SIG}; commit ${APP_COMMIT_SIG}; not checked against a key"
echo "seedsigner-os: tag ${OS_TAG}, ${OS_TAG_TYPE}; tag object ${OS_TAG_SIG}; commit ${OS_COMMIT_SIG}; not checked against a key"
echo "Release:       ${SIG_STATUS}"
echo "----- Hashes -----"
echo "appHash is the sha256 of ${IMG} as published and listed in the signed ${SUMS}: use this one."
echo "built is our image. commit is the app's; seedsigner-os is ${OS_COMMIT}. Partition and file hashes are evidence only."
ws_write_yaml "$VERDICT" "$NOTES" "$OFF_SHA"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
