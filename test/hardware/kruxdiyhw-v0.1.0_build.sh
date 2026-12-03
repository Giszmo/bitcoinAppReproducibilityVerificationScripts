#!/usr/bin/env bash
# kruxdiyhw-v0.1.0_build.sh - Krux (kruxdiyhw) K210 firmware reproducible build verification
# Version:          v0.1.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-03
# Organization:     WalletScrutiny.com
# App ID:           kruxdiyhw
# Project:          https://github.com/selfcustody/krux
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit. It never touches a hardware device.
# Usage: kruxdiyhw-v0.1.0_build.sh --version VERSION [--type DEVICE|all] [--binary PATH] [--arch ARCH]
# Steps: download the official krux-vVERSION.zip (or use --binary), check it against the release's published
#   checksum and the project's signature (key pinned below), clone the release tag with its submodules, build
#   the tag's own Dockerfile once per device, copy out firmware.bin and kboot.kfpkg as upstream's `krux build`
#   does, and compare them byte for byte with the files in the zip. With --type all every device in the zip is
#   built, and every other file in the zip must be accounted for:
#     firmware.bin.sig  signature, checked with the pinned project key (cannot be rebuilt)
#     ktool-*           flashing tools for a computer, developer prebuilts: must equal the checksum pinned in
#                       the tag's own `krux` script; not rebuilt from source
#     CHANGELOG.md      text, compared with the tag's file; reported, never counted
#     anything else     counted as a difference
#   The zip archive itself (entry order, dates, modes) is not rebuilt.
# Dockerfile: two mechanical changes, both printed. FROM images without a registry get docker.io/library/
#   (podman needs it; same digest). The file is split before its build-software stage, so the toolchain
#   stage (build-base) is built once per run and every device starts from exactly that image.
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault:
#   network, registry, runtime, host, the toolchain stage, or a device build without a compiler or linker
#   diagnostic (#1036). ftbfs only for such a diagnostic in a device build.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_NAME="kruxdiyhw-v0.1.0_build.sh"
SCRIPT_VERSION="v0.1.0"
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

APP_ID="kruxdiyhw"
REPO="https://github.com/selfcustody/krux.git"
RELEASES="https://github.com/selfcustody/krux/releases/download"
# git, curl, unzip, openssl. The same digest Krux 26.11.0's Dockerfile builds on, so nothing extra is pulled.
TOOLS_IMAGE="docker.io/library/gcc@sha256:112aacdc53e949b9d2ccefb9ed64930a7fda5e10e007430f244be27e0263220b"
# Krux release signing key (selfcustody.pem at v26.11.0).
KRUX_PUBKEY="MDYwEAYHKoZIzj0CAQYFK4EEAAoDIgADM56IMVfkWJHmHKnfTNO7iV7zLUdbjnk1WeoQo2dmaJs="
OUT_DIR=/src/firmware/Kboot/build   # where the image leaves firmware.bin and kboot.kfpkg
# Committed libraries of the Kendryte SDK, not rebuilt (C11).
SDK_LIBS=firmware/MaixPy/components/kendryte_sdk/libs

usage() {
  cat <<'USAGE'
kruxdiyhw-v0.1.0_build.sh - verify Krux firmware for Kendryte K210 devices

  --version   Required. Krux release, e.g. 26.11.0
  --type      Device to verify: m5stickv, amigo, dock, yahboom, cube, wonder_mv, tzt, embed_fire,
              wonder_k (maixpy_ prefix allowed), or all (default): every device in the official zip
  --binary    Optional. The official krux-vVERSION.zip, or a firmware.bin / kboot.kfpkg from it, or a
              directory holding the zip or such files. Loose files must be part of the published zip,
              which is then downloaded to identify their device. Without it the zip is downloaded
  --arch      Accepted for ABS compatibility; all devices are Kendryte K210 (riscv64)

Example: kruxdiyhw-v0.1.0_build.sh --version 26.11.0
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
# Published assets are labelled like "26.08.0 - m5stickv": the part after the version is a device hint.
HINT=""
if [[ "$VERSION" == *" - "* ]]; then HINT="${VERSION#* - }"; VERSION="${VERSION%% - *}"; fi
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 26.11.0)"
[[ -n "$TYPE" || ! "$HINT" =~ ^[A-Za-z0-9_]+$ ]] || TYPE="$HINT"
TYPE="${TYPE,,}"; TYPE="${TYPE#maixpy_}"
[[ -n "$TYPE" ]] || TYPE=all
[[ "$TYPE" =~ ^[a-z0-9_]+$ ]] || ws_invalid "invalid --type '$TYPE'"
[[ -z "$ARCH" ]] || ws_info "--arch '$ARCH' is ignored: every Krux device is a Kendryte K210"
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || ws_invalid "--binary not found: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
fi

ws_install_traps
ws_results_init
ws_engine
ws_workspace "$APP_ID" "$VERSION" "$TYPE"
W="$WS_WORKDIR"
TAG="v${VERSION}" REL="krux-v${VERSION}"
ZIP="${W}/${REL}.zip" OFF="${W}/official" BUILT="${W}/built" SRC="${W}/src"
DIFF_FILE="${W}/diff_full.txt"
mkdir "$OFF" "$BUILT"
: > "$DIFF_FILE"

# ---- Tools container ----------------------------------------------------------
# tools SCRIPT ARGS...: sh in the tools image with the workspace at /w. Files end up owned by the caller:
# rootless podman maps the container's root to the caller; docker runs as the caller's uid.
TOOLS_FLAGS=(--rm -e HOME=/tmp -v "$W:/w" -w /w --entrypoint sh)
[[ "$WS_ENGINE" == podman ]] || TOOLS_FLAGS+=(--user "$(id -u):$(id -g)")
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

# ---- Official release ---------------------------------------------------------
ws_section "Official release"
LOOSE=()
BIN_ZIP=""
if [[ -f "$BINARY" ]]; then
  if [[ "$(head -c2 "$BINARY")" == PK && "$BINARY" != *.kfpkg && "$(wc -c < "$BINARY")" -gt 10000000 ]]; then
    BIN_ZIP="$BINARY"
  else
    LOOSE=("$BINARY")
  fi
elif [[ -d "$BINARY" ]]; then
  while IFS= read -r f; do
    if [[ "$(head -c2 "$f")" == PK && "$f" != *.kfpkg && "$(wc -c < "$f")" -gt 10000000 ]]; then BIN_ZIP="$f"
    else LOOSE+=("$f"); fi
  done < <(find "$BINARY" -maxdepth 1 -type f -size +100k | sort)
  [[ -n "$BIN_ZIP" || ${#LOOSE[@]} -gt 0 ]] || ws_invalid "no firmware files in directory $BINARY"
  [[ -z "$BIN_ZIP" ]] || LOOSE=()
fi
if [[ -n "$BIN_ZIP" ]]; then
  cp "$BIN_ZIP" "$ZIP"
  echo "Using provided zip: $BIN_ZIP"
else
  echo "Downloading ${RELEASES}/${TAG}/${REL}.zip"
  fetch "${RELEASES}/${TAG}/${REL}.zip" "${REL}.zip" || ws_invalid "release ${TAG} has no ${REL}.zip on GitHub"
fi
ZIP_SHA="$(ws_sha256 "$ZIP")"
echo "Official zip sha256: $ZIP_SHA"

# Published checksum and signature: SHA256SUMS + SHA256SUMS.sig since 26.09.0, before that
# <zip>.sha256.txt + <zip>.sig.
SUMS="" SIGNED="" SIG=""
if fetch "${RELEASES}/${TAG}/SHA256SUMS" SHA256SUMS; then
  SUMS=SHA256SUMS SIGNED=SHA256SUMS SIG=SHA256SUMS.sig
elif fetch "${RELEASES}/${TAG}/${REL}.zip.sha256.txt" "${REL}.zip.sha256.txt"; then
  SUMS="${REL}.zip.sha256.txt" SIGNED="${REL}.zip" SIG="${REL}.zip.sig"
fi
CHECKSUM_STATUS="none published"
if [[ -n "$SUMS" ]]; then
  WANT="$(grep -m1 -F "${REL}.zip" "${W}/${SUMS}" | awk '{print $1}' || true)"
  [[ -n "$WANT" ]] || WANT="$(awk 'NR==1{print $1}' "${W}/${SUMS}")"
  [[ "$WANT" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "no sha256 for ${REL}.zip in the published ${SUMS}"
  [[ "$WANT" == "$ZIP_SHA" ]] || ws_no_verdict "${REL}.zip is ${ZIP_SHA}, but the published ${SUMS} says ${WANT}"
  CHECKSUM_STATUS="matches the published ${SUMS}"
fi
{ echo "-----BEGIN PUBLIC KEY-----"; fold -w64 <<< "$KRUX_PUBKEY"; echo "-----END PUBLIC KEY-----"; } > "${W}/krux_pubkey.pem"
SIG_STATUS="no signature published"
if [[ -n "$SIG" ]] && fetch "${RELEASES}/${TAG}/${SIG}" "$SIG"; then
  if tools 'openssl dgst -sha256 -verify krux_pubkey.pem -signature "$1" "$2" > /dev/null 2>&1' "$SIG" "$SIGNED"; then
    SIG_STATUS="${SIG}: good signature by the Krux key over ${SIGNED}"
  else
    ws_no_verdict "${SIG} is not a valid signature by the pinned Krux key over ${SIGNED}"
  fi
fi
echo "Checksum:  $CHECKSUM_STATUS"
echo "Signature: $SIG_STATUS"

tools 'unzip -q "$1" -d official' "${REL}.zip" || ws_no_verdict "could not unpack the official zip"
[[ -d "${OFF}/${REL}" ]] || ws_no_verdict "the official zip has no ${REL}/ folder"
ZIP_DEVICES=()
for d in "${OFF}/${REL}"/maixpy_*/; do
  [[ -f "${d}firmware.bin" && -f "${d}kboot.kfpkg" ]] || ws_no_verdict "no firmware.bin and kboot.kfpkg in $d"
  ZIP_DEVICES+=("$(basename "$d")")
done
[[ ${#ZIP_DEVICES[@]} -gt 0 ]] || ws_no_verdict "no maixpy_* device folder in the official zip"
echo "Devices in the zip: ${ZIP_DEVICES[*]}"

# ---- Devices to build ---------------------------------------------------------
DEVICES=()
if [[ ${#LOOSE[@]} -gt 0 ]]; then
  for f in "${LOOSE[@]}"; do
    s="$(ws_sha256 "$f")" hit=""
    for d in "${ZIP_DEVICES[@]}"; do
      for n in firmware.bin kboot.kfpkg; do
        [[ "$(ws_sha256 "${OFF}/${REL}/${d}/${n}")" != "$s" ]] || hit="$d $n"
      done
    done
    [[ -n "$hit" ]] || ws_no_verdict "${f##*/} (${s}) is not a firmware file of the published ${REL}.zip"
    echo "${f##*/} is ${hit}"
    [[ " ${DEVICES[*]} " == *" ${hit%% *} "* ]] || DEVICES+=("${hit%% *}")
  done
  if [[ "$TYPE" != all && "${DEVICES[*]}" != "maixpy_${TYPE}" ]]; then
    ws_invalid "--type ${TYPE}, but the given files are for: ${DEVICES[*]}"
  fi
elif [[ "$TYPE" == all ]]; then
  DEVICES=("${ZIP_DEVICES[@]}")
else
  [[ " ${ZIP_DEVICES[*]} " == *" maixpy_${TYPE} "* ]] || ws_invalid "--type ${TYPE}: not in ${REL}.zip (${ZIP_DEVICES[*]})"
  DEVICES=("maixpy_${TYPE}")
fi
WHOLE_ZIP=0
[[ ${#LOOSE[@]} -gt 0 || "$TYPE" != all ]] || WHOLE_ZIP=1
if [[ ${#LOOSE[@]} -gt 0 ]]; then
  APP_HASH="$(ws_sha256 "${LOOSE[0]}")"
  APP_HASH_OF="the given file ${LOOSE[0]##*/}"
  YAML_HASHES=()
  for f in "${LOOSE[@]}"; do YAML_HASHES+=("$(ws_sha256 "$f")"); done
else
  YAML_HASHES=("$ZIP_SHA")
  APP_HASH="$ZIP_SHA"
  APP_HASH_OF="${REL}.zip"
fi

# ---- Source -------------------------------------------------------------------
ws_section "Source"
rc=0
SRC_INFO="$(tools '
  git ls-remote --exit-code --tags "$1" "refs/tags/$2" > /dev/null; r=$?
  [ "$r" != 2 ] || exit 11
  [ "$r" = 0 ] || exit 10
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$2" "$1" src || exit 10
  cd src
  git submodule --quiet update --init --recursive --depth 1 ||
    git submodule --quiet update --init --recursive || exit 12
  printf "%s %s " "$(git rev-parse HEAD)" "$(git cat-file -t "refs/tags/$2")"
  if git cat-file commit HEAD | grep -q "^gpgsig"; then echo signed; else echo unsigned; fi
' "$REPO" "$TAG")" || rc=$?
case "$rc" in
  0) ;;
  11) ws_invalid "tag ${TAG} not found in ${REPO}" ;;
  12) ws_no_verdict "could not fetch the submodules of ${TAG}" ;;
  *) ws_no_verdict "could not clone ${REPO} at ${TAG} (exit $rc)" ;;
esac
read -r COMMIT TAG_OBJ COMMIT_SIG <<< "$SRC_INFO"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || ws_no_verdict "could not read the commit of ${TAG}"
case "$TAG_OBJ" in tag) TAG_TYPE=annotated ;; *) TAG_TYPE=lightweight ;; esac
echo "${TAG} (${TAG_TYPE} tag) = ${COMMIT}"
tools 'cd src && git submodule status' | sed 's/^/submodule/'

# Upstream's `krux build` writes pyproject.toml's version into src/krux/metadata.py before it builds.
PYVER="$(sed -n 's/^version *= *"\([^"]*\)".*/\1/p' "${SRC}/pyproject.toml" | head -n1)"
[[ "$PYVER" == "$VERSION" ]] || ws_no_verdict "pyproject.toml at ${TAG} says version '${PYVER}', not ${VERSION}"
sed -i -- 's/VERSION = ".*"/VERSION = "'"$PYVER"'"/g' "${SRC}/src/krux/metadata.py"
tools 'cd src && git diff --stat -- src/krux/metadata.py'
KEY_SRC="$(grep -v -- '-----' "${SRC}/selfcustody.pem" 2>/dev/null | tr -d '\r\n' || true)"
[[ "$KEY_SRC" == "$KRUX_PUBKEY" ]] || ws_warn "selfcustody.pem at ${TAG} is not the key pinned in this script"

# ---- Dockerfile ---------------------------------------------------------------
ws_section "Dockerfile"
grep -qE '^FROM [^ ]+ AS build-base$' "${SRC}/Dockerfile" && grep -qE '^FROM build-base AS ' "${SRC}/Dockerfile" \
  || ws_no_verdict "the Dockerfile at ${TAG} no longer has the build-base stage this script splits at"
RUN_TAG="$(ws_sanitize "${VERSION}-${WS_RUN_ID}")"
BASE_IMG="localhost/ws-krux-base:${RUN_TAG}"
awk '/^FROM build-base AS /{exit} {print}' "${SRC}/Dockerfile" \
  | sed -E 's#^FROM ([a-z0-9][a-z0-9._-]*)([:@ ])#FROM docker.io/library/\1\2#' > "${W}/Dockerfile.base"
awk '/^FROM build-base AS /{f=1} f{print}' "${SRC}/Dockerfile" \
  | sed -E "s#^FROM build-base AS #FROM ${BASE_IMG} AS #" > "${W}/Dockerfile.device"
cat "${W}/Dockerfile.base" "${W}/Dockerfile.device" | diff "${SRC}/Dockerfile" - || true

# ---- Builds -------------------------------------------------------------------
# Upstream sets no limit; a very high nofile limit makes some build tools crawl.
NOFILE="$(ulimit -Hn)"
[[ "$NOFILE" =~ ^[0-9]+$ && "$NOFILE" -lt 65536 ]] || NOFILE=65536
BUILD_RC=0
# run_build LOG ARGS...: engine build, live and to LOG; its exit code goes to BUILD_RC.
run_build() {
  local log="$1" st
  shift
  BUILD_RC=0
  ws_ctr build --ulimit "nofile=${NOFILE}:${NOFILE}" "$@" < /dev/null 2>&1 | tee "$log" || {
    st=("${PIPESTATUS[@]}")
    BUILD_RC="${st[0]}"
    [[ "${st[1]}" == 0 ]] || ws_no_verdict "could not write the build log $log"
  }
}
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only a compiler or linker diagnostic is the
# source's fault, and only when nothing in the log points at the network, the disk or memory.
failure_kind() {
  local hit
  hit="$(grep -m1 -E 'Could not resolve|Temporary failure|[Cc]onnection (refused|reset|timed out)|[Rr]ead ?timed ?out|Network is unreachable|unable to access|early EOF|RPC failed|Failed to fetch|HTTP [Ee]rror [45]|status code[: ]+[45][0-9][0-9]|ERROR [45][0-9][0-9]|SSLError|NewConnectionError|ConnectionError|No matching distribution|Could not find a version|toomanyrequests|rate limit|No space left|[Cc]annot allocate memory|Killed|signal terminated program' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -m1 -E '\.(c|cc|cpp|h|hpp|S):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|region .* overflowed|SyntaxError:' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}

ws_section "Toolchain stage (build-base), about 30-60 minutes"
ws_track_image "$BASE_IMG"; WS_CHOWN_IMAGE="$TOOLS_IMAGE"
mkdir "${W}/empty"
run_build "${W}/build_base.log" --no-cache -f "${W}/Dockerfile.base" -t "$BASE_IMG" "${W}/empty"
[[ "$BUILD_RC" == 0 ]] || ws_no_verdict "the toolchain stage failed (exit ${BUILD_RC}); it holds no Krux code. See ${W}/build_base.log"

declare -A FW_OFF=() FW_BLT=() KF_OFF=() KF_BLT=() DEV_FTBFS=()
MATCHED=0 DIFFERENT=0 FTBFS=()
for dev in "${DEVICES[@]}"; do
  ws_section "Device ${dev}"
  img="localhost/ws-krux-${dev}:${RUN_TAG}" ctr="ws-krux-${dev}-${RUN_TAG}"
  ws_track_image "$img"; ws_track_container "$ctr"
  run_build "${W}/build_${dev}.log" --no-cache --build-arg "DEVICE=${dev}" -f "${W}/Dockerfile.device" -t "$img" "$SRC"
  if [[ "$BUILD_RC" != 0 ]]; then
    [[ "$BUILD_RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${BUILD_RC}) while building ${dev}"
    kind="$(failure_kind "${W}/build_${dev}.log")"
    [[ "$kind" == source:* ]] || ws_no_verdict "build of ${dev} failed, not shown to be the source's fault (${kind}). See ${W}/build_${dev}.log"
    ws_error "build of ${dev} failed: ${kind}"
    FTBFS+=("$dev"); DEV_FTBFS[$dev]="$kind"
    continue
  fi
  mkdir "${BUILT}/${dev}"
  ws_ctr create --name "$ctr" "$img" > /dev/null || ws_no_verdict "could not create a container from ${img}"
  for n in firmware.bin kboot.kfpkg; do
    ws_ctr cp "${ctr}:${OUT_DIR}/${n}" "${BUILT}/${dev}/${n}" || ws_no_verdict "no ${n} in the ${dev} image"
  done
  ws_ctr rm -f "$ctr" > /dev/null || true
  ws_ctr rmi -f "$img" > /dev/null || true   # frees the space before the next device
  o="${OFF}/${REL}/${dev}" b="${BUILT}/${dev}"
  FW_OFF[$dev]="$(ws_sha256 "$o/firmware.bin")"; FW_BLT[$dev]="$(ws_sha256 "$b/firmware.bin")"
  KF_OFF[$dev]="$(ws_sha256 "$o/kboot.kfpkg")";  KF_BLT[$dev]="$(ws_sha256 "$b/kboot.kfpkg")"
  for n in firmware.bin kboot.kfpkg; do
    if cmp -s "$o/$n" "$b/$n"; then
      MATCHED=$((MATCHED + 1)); ws_ok "${dev}/${n} matches"
    else
      DIFFERENT=$((DIFFERENT + 1))
      cmp -l "$o/$n" "$b/$n" > "${W}/diff_${dev}_${n}.txt" 2>&1 || true
      echo "${dev}/${n} differs (official $(wc -c < "$o/$n") B, built $(wc -c < "$b/$n") B, $(wc -l < "${W}/diff_${dev}_${n}.txt") byte lines)" >> "$DIFF_FILE"
      ws_warn "${dev}/${n} differs"
    fi
  done
done

# ---- Other files in the zip ----------------------------------------------------
ws_section "Device signatures and other files in the zip"
EXTRA=0 SIG_GOOD=0 SIG_BAD=0 KTOOL_OK=0 DOC_NOTE=""
while IFS= read -r f; do
  case "$f" in
    maixpy_*/firmware.bin|maixpy_*/kboot.kfpkg) continue ;;
    maixpy_*/firmware.bin.sig)
      if tools 'openssl dgst -sha256 -verify krux_pubkey.pem -signature "$1" "$2" > /dev/null 2>&1' \
          "official/${REL}/${f}" "official/${REL}/${f%.sig}"; then SIG_GOOD=$((SIG_GOOD + 1))
      else SIG_BAD=$((SIG_BAD + 1)); ws_warn "bad signature: $f"; fi ;;
    ktool-*)
      want="$(grep -oE "[0-9a-f]{64}  ${f//./\\.}\"" "${SRC}/krux" | awk '{print $1}' | head -n1 || true)"
      got="$(ws_sha256 "${OFF}/${REL}/${f}")"
      if [[ -n "$want" && "$want" == "$got" ]]; then KTOOL_OK=$((KTOOL_OK + 1)); echo "$f $got = checksum pinned in the tag's krux script"
      else EXTRA=$((EXTRA + 1)); echo "$f is $got, the tag's krux script pins ${want:-nothing}" >> "$DIFF_FILE"; fi ;;
    CHANGELOG.md)
      if cmp -s "${OFF}/${REL}/${f}" "${SRC}/${f}"; then DOC_NOTE="identical to the tag's"
      elif head -c "$(wc -c < "${OFF}/${REL}/${f}")" "${SRC}/${f}" | cmp -s - "${OFF}/${REL}/${f}"; then DOC_NOTE="the first part of the tag's file"
      else DOC_NOTE="differs from the tag's (text, not counted)"; fi ;;
    *) EXTRA=$((EXTRA + 1)); echo "$f: not produced by the build" >> "$DIFF_FILE" ;;
  esac
done < <(cd "${OFF}/${REL}" && find . -type f | sed 's#^\./##' | sort)
while IFS= read -r f; do
  EXTRA=$((EXTRA + 1)); echo "${f}: outside ${REL}/" >> "$DIFF_FILE"
done < <(cd "$OFF" && find . -mindepth 1 -maxdepth 1 ! -name "$REL")
echo "firmware.bin.sig: ${SIG_GOOD} good, ${SIG_BAD} bad. CHANGELOG.md: ${DOC_NOTE:-none}. Unaccounted: ${EXTRA}"
# Files of the zip outside the chosen devices say nothing about a single-device run.
[[ "$WHOLE_ZIP" == 1 ]] || EXTRA=0

# ---- Verdict -------------------------------------------------------------------
SCOPE="${#DEVICES[@]} device(s): ${DEVICES[*]}"
if [[ ${#FTBFS[@]} -gt 0 ]]; then
  VERDICT=ftbfs
  DIFF_TEXT="Build failed: ${FTBFS[*]}"
elif [[ "$DIFFERENT" == 0 && "$EXTRA" == 0 ]]; then
  VERDICT=reproducible
  DIFF_TEXT="(no differing files: ${MATCHED} of ${MATCHED} rebuilt files match)"
else
  VERDICT=not_reproducible
  DIFF_TEXT="$(ws_diff_preview "$DIFF_FILE")"
  [[ "$WHOLE_ZIP" == 1 ]] || DIFF_TEXT="$(grep '^maixpy_' "$DIFF_FILE" | head -n 5)"
fi
NOTES="Krux ${VERSION} built from ${COMMIT} (tag ${TAG}, ${TAG_TYPE}) with the tag's own Dockerfile. Compared: firmware.bin and kboot.kfpkg, ${SCOPE}.
Rebuilt files matching: ${MATCHED}; differing: ${DIFFERENT}; other unaccounted files in the zip: ${EXTRA}.
Official ${REL}.zip ${ZIP_SHA}: ${CHECKSUM_STATUS}; ${SIG_STATUS}.
Not rebuilt: ktool-* computer flashing tools (checksum pinned in the tag: ${KTOOL_OK} match), committed library lib_sipeed_kpu.a and Kboot config.bin, the zip archive itself."
if [[ ${#FTBFS[@]} -gt 0 ]]; then
  for d in "${FTBFS[@]}"; do NOTES+=$'\n'"${d}: ${DEV_FTBFS[$d]}"; done
fi

ws_section "File hashes (sha256)"
for d in "${DEVICES[@]}"; do
  [[ -n "${FW_BLT[$d]:-}" ]] || { echo "${d}: build failed"; continue; }
  echo "${d}"
  echo "  firmware.bin  official ${FW_OFF[$d]}"
  echo "                built    ${FW_BLT[$d]}"
  echo "  kboot.kfpkg   official ${KF_OFF[$d]}"
  echo "                built    ${KF_BLT[$d]}"
done

ws_section "Committed or prebuilt files, not rebuilt (C11)"
for f in "${SDK_LIBS}/lib_sipeed_kpu.a" "${SDK_LIBS}/lib_sipeed_kpu_v4.a" "${SDK_LIBS}/libnncase.a" "${SDK_LIBS}/lib_mic.a" firmware/Kboot/build/config.bin; do
  [[ ! -f "${SRC}/$f" ]] || echo "$(ws_sha256 "${SRC}/$f")  $f"
done
echo "At v26.11.0 the device configurations select lib_sipeed_kpu.a only; config.bin goes into kboot.kfpkg."

echo
ws_results_block "$APP_ID" "N/A" "$VERSION" "N/A" "$VERDICT" "$APP_HASH" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "Tag:          ${TAG}, ${TAG_TYPE}; commit ${COMMIT_SIG} (signature not checked against a key)"
echo "Release:      ${SIG_STATUS}"
echo "Device files: ${SIG_GOOD} firmware.bin.sig good, ${SIG_BAD} bad (pinned Krux key)"
echo "----- Hashes -----"
echo "appHash is the sha256 of ${APP_HASH_OF}, as published: use this one. The hashes per device above are the"
echo "files inside ${REL}.zip and our builds of them."
ws_write_yaml "$VERDICT" "$NOTES" "${YAML_HASHES[@]}"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
