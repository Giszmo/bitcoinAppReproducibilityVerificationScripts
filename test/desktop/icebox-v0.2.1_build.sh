#!/usr/bin/env bash
# icebox-v0.2.1_build.sh - Icebox (Frostsnap desktop wallet) Linux deb, rpm and AppImage verification
# Version:          v0.2.1
# Last modified by: Claude Code for Danny
# Last modified on: 2026-11-30
# Organization:     WalletScrutiny.com
# Project:          https://github.com/amisatoshi/icebox
# Host deps: podman or docker, curl.
# DISCLAIMER: for reproducible build verification and research only, without warranty; users
# assume all risks and are responsible for complying with applicable laws.
#
# SCRIPT SUMMARY:
# - Takes the official Linux package of --type (deb: Icebox_<v>_amd64.deb, rpm:
#   Icebox-<v>-1.x86_64.rpm, appimage: Icebox_<v>_amd64.AppImage; --binary, or the GitHub release checked against
#   the release's SHA256SUMS) and rebuilds it from the tag the way .github/workflows/release.yml
#   does on its ubuntu-22.04 runner: same apt packages (snapshot.ubuntu.com at the time the
#   official release run started), the Rust toolchain from rust-toolchain.toml, the tauri-cli 2.x
#   that `cargo install tauri-cli --version "^2" --locked` resolved at that time, and the runner's
#   paths (/home/runner/.cargo, /home/runner/work/icebox/icebox), which end up in the binary.
# - Verdict: the built package against the official one, byte for byte. On a difference both are
#   unpacked (deb: ar + tar, rpm: rpm2cpio, AppImage: runtime + squashfs) and every entry is
#   compared, as a diagnostic.
# - Library ws-rb-core (GitLab #1023) pinned below (offline: WS_LIB_FILE). The workspace is new per
#   run in the caller's directory and handed back to the caller at exit.
# Supported: --arch x86_64-linux-gnu, --type deb | rpm | appimage. msi, dmg and the APK: not covered.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or library unavailable.
#
# Things to know:
#  1. The release has no PGP signature; SHA256SUMS and GitHub's build provenance attestation
#     come from the same workflow run, so they prove origin, not reproducibility.
#  2. The official binary is not stripped and embeds the runner's CARGO_HOME paths, so the build
#     runs with HOME=/home/runner inside the container (a workspace folder mounted there).
#  3. The release job builds all bundles in one go; here only --type's bundler runs. Tauri patches
#     the bundle type into usr/bin/icebox before each bundle, so the binary differs per type.
#  4. The AppImage copies libraries from the build host (linuxdeploy), and Tauri downloads
#     linuxdeploy's appimage plugin from a floating "continuous" release at build time.

SCRIPT_VERSION="v0.2.1"
SCRIPT_NAME="icebox-v0.2.1_build.sh"
SCRIPT_PATH="$(readlink -f "$0")"
if [[ -f "$SCRIPT_PATH" ]]; then
    SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" | awk '{print $1}')"
else
    SCRIPT_SHA256="N/A"
fi
printf '%s %s sha256:%s\n' "$SCRIPT_NAME" "$SCRIPT_VERSION" "$SCRIPT_SHA256"

set -uo pipefail   # no -e; the library's ERR trap turns any unguarded failure into no verdict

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


APP_ID="icebox"
GH_REPO="amisatoshi/icebox"
REPO_URL="https://github.com/${GH_REPO}"
# release.yml: runs-on ubuntu-22.04 (runner image ubuntu22/20261122.372 for v0.5.0).
UBUNTU_IMAGE="docker.io/library/ubuntu:22.04@sha256:b682e31336cc8e0a73ed91ab32b7a95e32591c5ff09994490a20accf9b3600f9"
# The runner image ships rustup; this is the same installer, pinned.
RUSTUP_VERSION="1.29.3"
RUSTUP_SHA256="b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55"
# Packages from release.yml "Linux build dependencies"; git, python3, curl and ca-certificates
# are on the runner image already and are needed here for the checkout and the resolvers.
# rpm2cpio, cpio and squashfs-tools only unpack packages for the comparison.
APT_PACKAGES="build-essential pkg-config libssl-dev libwebkit2gtk-4.1-dev libxdo-dev libayatana-appindicator3-dev librsvg2-dev patchelf curl wget file git ca-certificates python3 xz-utils rpm2cpio cpio squashfs-tools"

log_info()    { ws_info "$@"; }
log_success() { ws_ok "$@"; }
log_warn()    { ws_warn "$@"; }
log_error()   { ws_error "$@"; }
banner()  { ws_section "$*"; }
section() { echo ""; echo "--- $* ---"; }
nov() { ws_no_verdict "$1"; }   # runtime, network, tool or input-file problem: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML
ftbfs() { ws_error "$1"; ws_write_yaml ftbfs "$2" ${YAML_HASHES[@]+"${YAML_HASHES[@]}"}; exit 1; }   # the source itself does not build

ws_refuse_root
ws_install_traps

version_arg=""; binary_arg=""; arch_arg=""; type_arg=""

usage() {
    cat <<USAGE
Usage: $SCRIPT_NAME [--version <x.y.z>] [--binary <file | directory>] [--arch x86_64-linux-gnu] [--type deb|rpm|appimage]

  --version  Release version without the v prefix (tag v<version>). Read from the package
             when omitted; required when --binary is not given.
  --binary   Official package, or a directory holding exactly one of --type's pattern
             (*_amd64.deb, *.x86_64.rpm, *_amd64.AppImage). If omitted, the release asset
             is downloaded and checked against SHA256SUMS.
  --arch     x86_64-linux-gnu (default; the only one rebuilt here).
  --type     deb (default), rpm or appimage; with --binary and no --type, from the file name.
  Env: BUILD_JOBS=N caps cargo's parallel jobs (does not change the output).
       APT_SNAPSHOT=0 skips snapshot.ubuntu.com; APT_SNAPSHOT_TIMEOUT=S (default 1200) caps it.
USAGE
}
while [[ $# -gt 0 ]]; do
    case $1 in
        --version) ws_require_value --version "${2:-}"; version_arg="$2"; shift 2 ;;
        --binary)  ws_require_value --binary "${2:-}";  binary_arg="$2";  shift 2 ;;
        --arch)    ws_require_value --arch "${2:-}";    arch_arg="$2";    shift 2 ;;
        --type)    ws_require_value --type "${2:-}";    type_arg="$2";    shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
    esac
done
version_arg="${version_arg#v}"
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || inv "--version must be x.y.z (got ${version_arg})"
case "${arch_arg:-x86_64-linux-gnu}" in
    x86_64-linux-gnu|x86_64|amd64) ARCH="x86_64-linux-gnu" ;;
    *) inv "Unsupported --arch '${arch_arg}' (only x86_64-linux-gnu is rebuilt here)" ;;
esac
if [[ -z "$type_arg" && -f "$binary_arg" ]]; then
    case "$binary_arg" in *.rpm) type_arg=rpm ;; *.AppImage) type_arg=appimage ;; esac
fi
case "${type_arg:-deb}" in
    deb) TYPE="deb"; PATTERN='*_amd64.deb'; BUNDLE_DIR="deb" ;;
    rpm) TYPE="rpm"; PATTERN='*.x86_64.rpm'; BUNDLE_DIR="rpm" ;;
    appimage|AppImage) TYPE="appimage"; PATTERN='*_amd64.AppImage'; BUNDLE_DIR="appimage" ;;
    *) inv "Unsupported --type '${type_arg}' (deb, rpm or appimage)" ;;
esac
asset_name() {  # official release file name for version $1
    case "$TYPE" in deb) echo "Icebox_$1_amd64.deb" ;; rpm) echo "Icebox-$1-1.x86_64.rpm" ;; appimage) echo "Icebox_$1_amd64.AppImage" ;; esac
}
[[ -n "$version_arg" || -n "$binary_arg" ]] || inv "pass --version, --binary or both"

ws_results_init
ws_engine
YAML_HASHES=()
JOBS_ENV=()
if [[ -n "${BUILD_JOBS:-}" ]]; then
    [[ "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]] || inv "BUILD_JOBS must be a positive number (got ${BUILD_JOBS})"
    JOBS_ENV=(-e "CARGO_BUILD_JOBS=${BUILD_JOBS}")
fi

banner "PRE-FLIGHT: HOST TOOL CHECK"
printf "  %-12s OK  (%s)\n" "$WS_ENGINE" "$(command -v "$WS_ENGINE")"
command -v curl &>/dev/null || nov "curl not found in PATH"
printf "  %-12s OK  (%s)\n" "curl" "$(command -v curl)"
echo "  Host requirement satisfied."

RUN_TAG="ws-icebox-${WS_RUN_ID}"
IMAGE="localhost/${RUN_TAG}:build"
for c in meta build cmp; do ws_track_container "${RUN_TAG}-${c}"; done
HELPER="localhost/${RUN_TAG}:helper"
ws_track_image "$IMAGE"; ws_track_image "$HELPER"
WS_CHOWN_IMAGE="$UBUNTU_IMAGE"   # docker hand-back uses the pinned base; it is never removed
ws_workspace icebox "${version_arg:-artifact}" "${ARCH}_${TYPE}"
workspace="$WS_WORKDIR"
DL_DIR="${workspace}/official"; ctx="${workspace}/ctx"; HOME_DIR="${workspace}/runner"
BUILD_DIR="${workspace}/built"; CMP_DIR="${workspace}/comparison"; LOG_DIR="${workspace}/logs"
mkdir -p "$DL_DIR" "$ctx" "$HOME_DIR/work/icebox" "$BUILD_DIR" "$CMP_DIR" "$LOG_DIR"

banner "ICEBOX (DESKTOP) REPRODUCIBLE BUILD VERIFICATION"
echo "  Script:    ${SCRIPT_NAME} ${SCRIPT_VERSION}"
echo "  Target:    ${ARCH} ${TYPE}"
echo "  Base:      ${UBUNTU_IMAGE}"
echo "  Runtime:   ${WS_ENGINE} ($(ws_ctr --version 2>&1 | head -1 || true))"
echo "  Workspace: ${workspace}"
echo "  Date:      $(date -u)"

# OFFICIAL ARTIFACT -------------------------------------------------------------
banner "OFFICIAL ARTIFACT"
if [[ -n "$binary_arg" ]]; then
    [[ -e "$binary_arg" ]] || inv "--binary path does not exist: ${binary_arg}"
    binary_arg="$(realpath "$binary_arg")"
    if [[ -d "$binary_arg" ]]; then
        mapfile -t pkgs < <(find "$binary_arg" -maxdepth 1 -type f -name "$PATTERN" | sort)
        [[ ${#pkgs[@]} -eq 1 ]] || inv "--binary directory must hold exactly one ${PATTERN} (found ${#pkgs[@]})"
        binary_arg="${pkgs[0]}"
    fi
    # shellcheck disable=SC2053
    [[ "$(basename "$binary_arg")" == $PATTERN ]] || inv "--binary for --type ${TYPE} must match ${PATTERN}: ${binary_arg}"
    cp "$binary_arg" "${DL_DIR}/official.pkg" || nov "cannot copy ${binary_arg}"
    OFFICIAL_NAME="$(basename "$binary_arg")"
    log_info "Using supplied official file: ${binary_arg}"
else
    OFFICIAL_NAME="$(asset_name "$version_arg")"
    ws_fetch "${REPO_URL}/releases/download/v${version_arg}/SHA256SUMS" "${DL_DIR}/SHA256SUMS"
    want="$(awk -v n="$OFFICIAL_NAME" '$2 == n || $2 == "*" n {print $1}' "${DL_DIR}/SHA256SUMS" | head -1)"
    [[ "$want" =~ ^[0-9a-f]{64}$ ]] || nov "SHA256SUMS of v${version_arg} lists no ${OFFICIAL_NAME}"
    log_info "Downloading ${OFFICIAL_NAME} (SHA256SUMS: ${want})"
    ws_fetch "${REPO_URL}/releases/download/v${version_arg}/${OFFICIAL_NAME}" "${DL_DIR}/official.pkg" "$want"
    log_success "Downloaded and matched SHA256SUMS"
    downloaded=1
fi
app_hash="$(ws_sha256 "${DL_DIR}/official.pkg")"
printf '  %-30s %s  %s bytes\n' "$OFFICIAL_NAME" "$app_hash" "$(stat -c%s "${DL_DIR}/official.pkg")"
[[ -z "${downloaded:-}" ]] || YAML_HASHES=("$app_hash")   # ABS publishes a --version run by this hash

# BUILD IMAGE -------------------------------------------------------------------
# Version and timing from the official package and GitHub, in a small helper image.
banner "PHASE 1: VERSION AND RELEASE-RUN TIME"
printf 'FROM %s\nRUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends python3 binutils >/dev/null\n' \
    "$UBUNTU_IMAGE" > "$ctx/Containerfile.helper"
ws_ctr build -t "$HELPER" -f "$ctx/Containerfile.helper" "$ctx" > "${LOG_DIR}/helper-image.log" 2>&1 \
    || { tail -20 "${LOG_DIR}/helper-image.log"; nov "could not build the helper image (see ${LOG_DIR}/helper-image.log)"; }
if [[ "$TYPE" == deb ]]; then
cat > "$ctx/meta.sh" <<'META'
set -u
cd /w
mkdir -p deb && cd deb && ar x ../official/official.pkg 2>/dev/null || { echo "ERR not an ar archive"; exit 3; }
c="$(ls control.tar.* 2>/dev/null | head -1)"
[ -n "$c" ] || { echo "ERR no control.tar.*"; exit 3; }
{ tar -xOf "$c" ./control 2>/dev/null || tar -xOf "$c" control 2>/dev/null; } | sed -n 's/^Version: */VERSION=/p; s/^Package: */PACKAGE=/p; s/^Architecture: */ARCH=/p'
META
meta="$(ws_ctr run --rm --name "${RUN_TAG}-meta" $(ws_user_flags) -v "${workspace}:/w" --entrypoint bash "$HELPER" /w/ctx/meta.sh)" \
    || nov "cannot read the official .deb's control file (${meta:-no output})"
rm -rf "${workspace}/deb"
pkg_version="$(sed -n 's/^VERSION=//p' <<<"$meta")"; deb_arch="$(sed -n 's/^ARCH=//p' <<<"$meta")"
echo "  Package: $(sed -n 's/^PACKAGE=//p' <<<"$meta")  Version: ${pkg_version}  Architecture: ${deb_arch}"
[[ -n "$deb_arch" ]] || nov "no Package/Version/Architecture in the official .deb's control file"
[[ "$deb_arch" == amd64 ]] || inv "the official .deb is for '${deb_arch}', not amd64"
else
# rpm and AppImage: the version is in Tauri's file name (Icebox-<v>-1.x86_64.rpm, Icebox_<v>_amd64.AppImage).
pkg_version="$(sed -nE 's/^Icebox[-_]([0-9]+\.[0-9]+\.[0-9]+)[-_].*/\1/p' <<<"$OFFICIAL_NAME")"
[[ -n "$pkg_version" || -n "$version_arg" ]] || inv "no version in the file name ${OFFICIAL_NAME}; pass --version"
pkg_version="${pkg_version:-$version_arg}"
echo "  File: ${OFFICIAL_NAME}  Version: ${pkg_version}"
fi
[[ "$pkg_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || nov "unexpected version '${pkg_version}' in the official ${TYPE}"
if [[ -z "$version_arg" ]]; then version_arg="$pkg_version"
elif [[ "$pkg_version" != "$version_arg" ]]; then inv "--version ${version_arg} but the ${TYPE} is version ${pkg_version}"; fi
TAG="v${version_arg}"
if [[ -z "${downloaded:-}" ]]; then
    if curl -fsSL --max-time 60 -o "${DL_DIR}/SHA256SUMS" "${REPO_URL}/releases/download/${TAG}/SHA256SUMS" < /dev/null; then
        if grep -q "^${app_hash} " "${DL_DIR}/SHA256SUMS"; then log_success "Supplied file is listed in the ${TAG} SHA256SUMS"
        else log_warn "Supplied file is NOT listed in the ${TAG} SHA256SUMS; verifying it anyway"; fi
    else log_warn "No SHA256SUMS for ${TAG} could be fetched"; fi
fi

# The release run's start time pins apt (snapshot.ubuntu.com) and tauri-cli (crates.io), the two
# inputs release.yml leaves floating. Without the GitHub API, the tag commit's time is used.
ws_fetch "https://api.github.com/repos/${GH_REPO}/actions/workflows/release.yml/runs?event=push&branch=${TAG}&status=success&per_page=5" "${DL_DIR}/runs.json"
# crates.io refuses requests without a User-Agent, so plain curl here instead of ws_fetch.
curl -fsSL --retry 3 --max-time 120 -A "WalletScrutiny build script ${SCRIPT_NAME} (walletscrutiny.com)" \
    -o "${DL_DIR}/tauri-cli.json" "https://crates.io/api/v1/crates/tauri-cli/versions?per_page=100" < /dev/null \
    || nov "could not read the tauri-cli versions from crates.io"
cat > "$ctx/pick.py" <<'PICK'
import json, re, sys
runs = json.load(open("/w/official/runs.json")).get("workflow_runs", [])
runs = sorted(runs, key=lambda r: r["created_at"])
t = runs[0]["created_at"] if runs else ""
print("RUN_TIME=" + t)
print("RUN_ID=" + (str(runs[0]["id"]) if runs else ""))
print("RUN_SHA=" + (runs[0]["head_sha"] if runs else ""))
best = None
for v in json.load(open("/w/official/tauri-cli.json"))["versions"]:
    n = v["num"]
    if v["yanked"] or not re.fullmatch(r"2\.\d+\.\d+", n) or (t and v["created_at"] >= t):
        continue
    k = tuple(int(x) for x in n.split("."))
    if best is None or k > best[0]:
        best = (k, n)
print("TAURI_CLI=" + (best[1] if best else ""))
PICK
pick="$(ws_ctr run --rm --name "${RUN_TAG}-meta" -v "${workspace}:/w:ro" "$HELPER" python3 /w/ctx/pick.py)" || nov "could not read the release run or the tauri-cli versions"
RUN_TIME="$(sed -n 's/^RUN_TIME=//p' <<<"$pick")"; RUN_ID="$(sed -n 's/^RUN_ID=//p' <<<"$pick")"
RUN_SHA="$(sed -n 's/^RUN_SHA=//p' <<<"$pick")"; TAURI_CLI="$(sed -n 's/^TAURI_CLI=//p' <<<"$pick")"
[[ "$RUN_TIME" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || nov "no successful release.yml run found for ${TAG}"
[[ "$TAURI_CLI" =~ ^2\.[0-9]+\.[0-9]+$ ]] || nov "could not resolve tauri-cli ^2 as of ${RUN_TIME}"
SNAPSHOT="$(sed -E 's/[-:]//g' <<<"$RUN_TIME")"   # 2026-11-28T03:25:11Z -> 20261128T032511Z
echo "  Release run:  ${RUN_ID} started ${RUN_TIME} at ${RUN_SHA}"
echo "  tauri-cli:    ${TAURI_CLI} (newest 2.x on crates.io before the run)"
echo "  apt snapshot: https://snapshot.ubuntu.com/ubuntu/${SNAPSHOT}"
ws_ctr rmi -f "$HELPER" >/dev/null 2>&1 || true

banner "PHASE 2: BUILD IMAGE (ubuntu 22.04, apt as of the release run when the snapshot answers)"
# The snapshot pins apt to the release run. snapshot.ubuntu.com is often slow or answers 503, so
# it gets a time budget (APT_SNAPSHOT_TIMEOUT seconds, default 1200); after that, or with
# APT_SNAPSHOT=0, the live archive is used and the notes say so.
cat > "$ctx/apt.sh" <<'APT'
set -u
export DEBIAN_FRONTEND=noninteractive
A="-o Acquire::Retries=3 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30"
apt-get $A update -qq && apt-get $A install -y -qq --no-install-recommends ca-certificates >/dev/null || exit 100
cp /etc/apt/sources.list /etc/apt/sources.list.archive
use_snapshot() {
  for s in jammy jammy-updates jammy-security; do
    echo "deb https://snapshot.ubuntu.com/ubuntu/$SNAPSHOT $s main restricted universe multiverse"
  done > /etc/apt/sources.list
  for i in 1 2 3 4 5; do
    apt-get $A update -qq > /tmp/u 2>&1; cat /tmp/u
    grep -q '^[EW]: ' /tmp/u || break
    [ "$i" = 5 ] && return 1
    echo "snapshot not ready, retry $i in 30 s"; sleep 30
  done
  apt-get $A install -y -qq $PKGS >/dev/null
}
src=archive
if [ "$USE_SNAPSHOT" = 1 ]; then
  if timeout "$BUDGET" bash -c "$(declare -f use_snapshot); A='$A' SNAPSHOT='$SNAPSHOT' PKGS='$PKGS'; use_snapshot"; then src="snapshot $SNAPSHOT"
  else echo "snapshot.ubuntu.com failed or took over $BUDGET s: using the live archive"
    cp /etc/apt/sources.list.archive /etc/apt/sources.list; rm -rf /var/cache/apt/archives/partial/*; fi
fi
if [ "$src" = archive ]; then
  apt-get $A update -qq && apt-get $A install -y -qq $PKGS >/dev/null || exit 100
fi
echo "$src" > /apt-source.txt
dpkg-query -W -f='${Package} ${Version}\n' > /apt-versions.txt
APT
APT_SNAPSHOT_TIMEOUT="${APT_SNAPSHOT_TIMEOUT:-1200}"
[[ "$APT_SNAPSHOT_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || inv "APT_SNAPSHOT_TIMEOUT must be a positive number of seconds"
case "${APT_SNAPSHOT:-1}" in 0|1) ;; *) inv "APT_SNAPSHOT must be 0 or 1" ;; esac
cat > "$ctx/Containerfile" <<EOF
FROM ${UBUNTU_IMAGE}
COPY apt.sh /apt.sh
RUN SNAPSHOT='${SNAPSHOT}' PKGS='${APT_PACKAGES}' USE_SNAPSHOT='${APT_SNAPSHOT:-1}' BUDGET='${APT_SNAPSHOT_TIMEOUT}' bash /apt.sh
EOF
log_info "Building ${IMAGE}"
ws_ctr build -t "$IMAGE" -f "$ctx/Containerfile" "$ctx" > "${LOG_DIR}/image.log" 2>&1 \
    || { tail -20 "${LOG_DIR}/image.log"; nov "could not build the build image (see ${LOG_DIR}/image.log)"; }
ws_ctr run --rm --name "${RUN_TAG}-meta" "$IMAGE" cat /apt-versions.txt > "${LOG_DIR}/apt-versions.txt" || nov "could not list the image's packages"
APT_SOURCE="$(ws_ctr run --rm --name "${RUN_TAG}-meta" "$IMAGE" cat /apt-source.txt)" || nov "could not read the image's apt source"
if [[ "$APT_SOURCE" == snapshot* ]]; then log_success "apt packages from ${APT_SOURCE}"
else log_warn "apt packages from the live archive, not the release-day snapshot"; fi
grep -E '^(libwebkit2gtk-4\.1-dev|gcc-11|libc6|libssl-dev|patchelf) ' "${LOG_DIR}/apt-versions.txt" | sed 's/^/  /'

# SOURCE -----------------------------------------------------------------------------
banner "PHASE 3: SOURCE"
ws_git_checkout "$IMAGE" "${REPO_URL}.git" "$TAG" "${HOME_DIR}/work/icebox/icebox"
commit="$WS_COMMIT"
if [[ -n "$RUN_SHA" && "$RUN_SHA" != "$commit" ]]; then log_warn "release run ${RUN_ID} built ${RUN_SHA}, the tag is ${commit} now"; fi
toolchain="$(sed -n 's/^channel *= *"\([^"]*\)".*/\1/p' "${HOME_DIR}/work/icebox/icebox/rust-toolchain.toml" 2>/dev/null | head -1)"
[[ "$toolchain" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || nov "no pinned channel in rust-toolchain.toml (got '${toolchain}')"
echo "  Commit:    ${commit} (${WS_TAG_TYPE} tag ${TAG})"
echo "  Toolchain: ${toolchain} (rust-toolchain.toml)"

# BUILD --------------------------------------------------------------------------------
banner "PHASE 4: BUILD (cargo tauri build --bundles ${TYPE} -- --locked)"
echo "  Started: $(date -u)"
ws_fetch "https://static.rust-lang.org/rustup/archive/${RUSTUP_VERSION}/x86_64-unknown-linux-gnu/rustup-init" "${ctx}/rustup-init" "$RUSTUP_SHA256"
chmod +x "${ctx}/rustup-init"
cat > "$ctx/build.sh" <<'BUILD'
set -uo pipefail
export HOME=/home/runner CARGO_HOME=/home/runner/.cargo RUSTUP_HOME=/home/runner/.rustup
export PATH="/home/runner/.cargo/bin:$PATH" CI=true CARGO_TERM_COLOR=never
/ctx/rustup-init -y --no-modify-path --profile minimal --default-toolchain none >/dev/null || exit 20
rustup toolchain install "$TOOLCHAIN" --profile minimal || exit 20
cargo install tauri-cli --version "=$TAURI_CLI" --locked || exit 21
cd /home/runner/work/icebox/icebox || exit 22
rustc -vV
# No FUSE in a container: linuxdeploy and its plugins are AppImages and extract themselves.
export APPIMAGE_EXTRACT_AND_RUN=1
cargo tauri build --bundles "$BUNDLE" -- --locked 2>&1 | tee /logs/tauri-build.log
rc=${PIPESTATUS[0]}
[ "$rc" = 0 ] || exit 30
cp target/release/bundle/"$BUNDLE_DIR"/$PATTERN /built/ || exit 31
BUILD
build_rc=0
ws_ctr run --rm --name "${RUN_TAG}-build" $(ws_user_flags) "${JOBS_ENV[@]}" \
    -e TOOLCHAIN="$toolchain" -e TAURI_CLI="$TAURI_CLI" -e BUNDLE="$TYPE" -e BUNDLE_DIR="$BUNDLE_DIR" -e PATTERN="$PATTERN" \
    -v "${HOME_DIR}:/home/runner" -v "${ctx}:/ctx:ro" -v "${BUILD_DIR}:/built" -v "${LOG_DIR}:/logs" \
    "$IMAGE" bash /ctx/build.sh || build_rc=$?
echo "  Finished: $(date -u) (exit ${build_rc})"
case "$build_rc" in
    0) ;;
    20|21) nov "toolchain or tauri-cli ${TAURI_CLI} install failed (exit ${build_rc})" ;;
    30)
        # Only a compiler diagnostic counts as the source's fault; anything else is no verdict.
        if grep -qE '^error(\[E[0-9]+\])?: |^error: could not compile' "${LOG_DIR}/tauri-build.log" \
           && ! grep -qiE 'failed to (download|fetch|get)|could not resolve host|No space left|Killed|signal: 9|out of memory' "${LOG_DIR}/tauri-build.log"; then
            ftbfs "cargo tauri build failed with a compiler error" "cargo tauri build of ${TAG} (${commit}) failed with a compiler error on ubuntu 22.04, Rust ${toolchain}, tauri-cli ${TAURI_CLI}. See the build log."
        fi
        nov "cargo tauri build failed (see ${LOG_DIR}/tauri-build.log)" ;;
    *) nov "build container failed (exit ${build_rc})" ;;
esac
mapfile -t built < <(find "$BUILD_DIR" -maxdepth 1 -type f -name "$PATTERN")
[[ ${#built[@]} -eq 1 ]] || nov "expected one built ${PATTERN}, found ${#built[@]}"
built_deb="${built[0]}"
built_hash="$(ws_sha256 "$built_deb")"
printf '  %-30s %s  %s bytes\n' "$(basename "$built_deb")" "$built_hash" "$(stat -c%s "$built_deb")"

# COMPARE -----------------------------------------------------------------------------
banner "PHASE 5: COMPARISON"
cat > "$ctx/cmp.sh" <<'CMP'
set -u
T="$1"; shift
cd /w/comparison || exit 3
# AppImage: the type-2 runtime is an ELF; the squashfs starts where its section headers end.
sqoff() { python3 -c 'import struct,sys
d=open(sys.argv[1],"rb").read(64)
sh,=struct.unpack_from("<Q",d,0x28); es,n=struct.unpack_from("<HH",d,0x3a); print(sh+es*n)' "$1"; }
for s in official built; do
  f="$1"; shift
  case "$T" in
    deb)
      mkdir -p "$s/ar" "$s/control" "$s/data"
      (cd "$s/ar" && ar x "$f") || exit 3
      tar -xf "$s"/ar/control.tar.* -C "$s/control" || exit 3
      tar -xpf "$s"/ar/data.tar.* -C "$s/data" || exit 3
      ar t "$f" > "$s/members.txt"
      tar -tvf "$s"/ar/data.tar.* | awk '{ $4=""; $5=""; print }' | sort -k4 > "$s/data-listing.txt"
      tar -tf "$s"/ar/data.tar.* > "$s/data-order.txt"
      sort "$s/control/md5sums" > "$s/md5sums.sorted" ;;
    rpm)
      mkdir -p "$s/data"
      (cd "$s/data" && rpm2cpio "$f" | cpio -idm --quiet --no-absolute-filenames) || exit 3
      rpm2cpio "$f" | cpio -t --quiet > "$s/data-order.txt" || exit 3
      : > "$s/members.txt"; : > "$s/md5sums.sorted" ;;
    appimage)
      mkdir -p "$s"; o="$(sqoff "$f")" || exit 3   # unsquashfs 4.5 refuses an existing -d
      head -c "$o" "$f" > "$s/runtime.bin"
      unsquashfs -q -n -o "$o" -d "$s/data" "$f" > /dev/null || exit 3
      unsquashfs -q -lls -o "$o" "$f" 2>/dev/null | sed -n 's|^.*squashfs-root||p' > "$s/data-order.txt"
      : > "$s/members.txt"; : > "$s/md5sums.sorted" ;;
  esac
  if [ "$T" != deb ]; then
    (cd "$s/data" && find . -mindepth 1 -printf '%y %m %s %P %l\n' | LC_ALL=C sort -k4) > "$s/data-listing.txt"
  fi
  (cd "$s/data" && find . -mindepth 1 ! -type l -printf '%TY-%Tm-%Td %TH:%TM:%.2TS  %P\n' | LC_ALL=C sort -k3) > "$s/data-mtimes.txt"
  (cd "$s" && find data control ar runtime.bin -type f 2>/dev/null | LC_ALL=C sort | tr '\n' '\0' | xargs -0 -r sha256sum) > "$s/files.sha256"
done
diff official/members.txt built/members.txt > members.diff
diff official/data-listing.txt built/data-listing.txt > listing.diff
diff official/data-mtimes.txt built/data-mtimes.txt > mtimes.diff
diff official/files.sha256 built/files.sha256 | grep '^[<>]' > files.diff
echo "MEMBERS=$(grep -c '^[<>]' members.diff)"
echo "LISTING=$(grep -c '^[<>]' listing.diff)"
echo "MTIMES=$(grep -c '^[<>]' mtimes.diff)"
echo "FILES=$(awk '{print $3}' files.diff | sort -u | grep -c .)"
echo "DATA_FILES=$(awk '{print $3}' files.diff | grep '^data/' | sort -u | grep -c .)"
echo "ENTRIES=$(grep -c . official/data-listing.txt)"
echo "ORDER_SAME=$(cmp -s official/data-order.txt built/data-order.txt && echo yes || echo no)"
echo "MD5_SORTED_SAME=$(cmp -s official/md5sums.sorted built/md5sums.sorted && echo yes || echo no)"
[ "$T" != appimage ] || echo "RUNTIME_SAME=$(cmp -s official/runtime.bin built/runtime.bin && echo yes || echo no)"
awk '{print $3}' files.diff | grep '^data/' | sort -u > data-files.diff
b=data/usr/bin/icebox
echo "BIN_OFFICIAL=$(sha256sum official/$b 2>/dev/null | cut -c1-64)"
echo "BIN_BUILT=$(sha256sum built/$b 2>/dev/null | cut -c1-64)"
if [ -f official/$b ] && [ -f built/$b ] && ! cmp -s official/$b built/$b; then
  echo "BIN_BYTES=$(cmp -l official/$b built/$b 2>/dev/null | wc -l)"
  for s in official built; do
    readelf -p .comment $s/$b 2>/dev/null | grep -v '^$' | tail -n +2 > $s/comment.txt
    readelf -SW $s/$b | awk '$1 ~ /^\[/ {print $2, $6}' | sed 's/^\] *//' > $s/sections.txt
    objcopy -O binary --only-section=.text $s/$b $s/text.bin 2>/dev/null || true
  done
  echo "BIN_COMMENT_SAME=$(cmp -s official/comment.txt built/comment.txt && echo yes || echo no)"
  echo "BIN_SECTIONS_SAME=$(cmp -s official/sections.txt built/sections.txt && echo yes || echo no)"
  echo "BIN_TEXT_SAME=$(cmp -s official/text.bin built/text.bin && echo yes || echo no)"
fi
CMP
cmp_out="$(ws_ctr run --rm --name "${RUN_TAG}-cmp" $(ws_user_flags) -v "${workspace}:/w" \
    -v "${DL_DIR}/official.pkg:/in/official.pkg:ro" -v "${built_deb}:/in/built.pkg:ro" \
    "$IMAGE" bash /w/ctx/cmp.sh "$TYPE" /in/official.pkg /in/built.pkg)" || nov "the comparison container failed"
kv() { sed -n "s/^$1=//p" <<<"$cmp_out"; }
n_members="$(kv MEMBERS)"; n_listing="$(kv LISTING)"; n_mtimes="$(kv MTIMES)"; n_files="$(kv FILES)"
bin_off="$(kv BIN_OFFICIAL)"; bin_built="$(kv BIN_BUILT)"
echo "  entries compared:              $(kv ENTRIES)"
[[ "$TYPE" != deb ]] || echo "  ar members differing:          ${n_members}"
[[ "$TYPE" != appimage ]] || echo "  AppImage runtime identical:    $(kv RUNTIME_SAME)"
echo "  data entries (type/mode/size/path) differing: ${n_listing}"
echo "  entry order identical:         $(kv ORDER_SAME)"
echo "  data entries (mtime) differing: ${n_mtimes}"
echo "  files differing:               ${n_files} ($(kv DATA_FILES) of them installed files)"
echo "  usr/bin/icebox official:       ${bin_off:-missing}"
echo "  usr/bin/icebox built:          ${bin_built:-missing}"
if [[ -n "$(kv BIN_BYTES)" ]]; then
    echo "  usr/bin/icebox differing bytes: $(kv BIN_BYTES); .comment same: $(kv BIN_COMMENT_SAME); section layout same: $(kv BIN_SECTIONS_SAME); .text same: $(kv BIN_TEXT_SAME)"
fi
if [[ -s "$CMP_DIR/files.diff" ]]; then
    section "Differing files (first 5; full list: ${CMP_DIR}/files.diff)"
    awk '{print $3}' "$CMP_DIR/files.diff" | sort -u | head -5 | sed 's/^/  /'
fi

if [[ "$built_hash" == "$app_hash" ]]; then
    VERDICT="reproducible"; log_success "Verdict: REPRODUCIBLE (the built ${TYPE} is byte-identical to the official one)"
else
    VERDICT="not_reproducible"; log_error "Verdict: NOT_REPRODUCIBLE (the built ${TYPE} differs from the official one)"
fi
if [[ -n "$bin_off" && "$bin_off" == "$bin_built" ]]; then bin_note="usr/bin/icebox is identical"
else bin_note="usr/bin/icebox differs"; fi
# Diagnostic only (the verdict stays byte-for-byte): tauri-bundler's packers walk the build folder
# unsorted and keep on-disk mtimes, so order and mtimes follow the build host.
meta_only=""
if [[ "$VERDICT" != reproducible && "$n_members" == 0 && "$n_listing" == 0 && "$(kv DATA_FILES)" == 0 && "$(kv MD5_SORTED_SAME)" == yes && "$(kv RUNTIME_SAME)" != no ]]; then
    meta_only="All $(kv ENTRIES) packaged entries match in content, type, mode and size$([[ "$TYPE" != deb ]] || echo ", and owner"); only entry mtimes (${n_mtimes} lines) and packing (entry order the same: $(kv ORDER_SAME)) differ, which tauri-bundler takes from the build host."
    log_warn "$meta_only"
fi

diff_text="$(
    if [[ "$VERDICT" == reproducible ]]; then echo "(none: ${TYPE} identical)"
    else
        awk '{print $3}' "$CMP_DIR/files.diff" | sort -u | head -5
        echo "(${n_files} differing file(s); ${n_mtimes} mtime difference(s); full lists in ${CMP_DIR})"
    fi
    echo ""
    echo "Tag: ${TAG} (${WS_TAG_TYPE}, signature not checked); release run ${RUN_ID} at ${RUN_TIME}"
)"
echo ""
ws_results_block "$APP_ID" "N/A (unsigned; GitHub build provenance attestation)" "$version_arg" "N/A" "$VERDICT" "$app_hash" "$commit" "$diff_text"
echo ""
echo "Hashes: publish appHash (the official ${TYPE} as downloaded); builtHash is our rebuild, for comparison only."
echo "builtHash:       ${built_hash}"
echo "variant:         ${ARCH} ${TYPE}, cargo tauri build --bundles ${TYPE} -- --locked"
echo "environment:     ${UBUNTU_IMAGE}, apt ${APT_SOURCE}, Rust ${toolchain}, tauri-cli ${TAURI_CLI}, ${WS_ENGINE}"
echo "workspace:       ${workspace}"
echo ""
ws_write_yaml "$VERDICT" "Rebuilt ${OFFICIAL_NAME} from tag ${TAG} (${commit}) the way release.yml does on ubuntu-22.04: ubuntu:22.04 with apt from ${APT_SOURCE/#snapshot/snapshot.ubuntu.com} (release run ${RUN_ID} started ${RUN_TIME}), Rust ${toolchain}, tauri-cli ${TAURI_CLI}, cargo tauri build --bundles ${TYPE} -- --locked under /home/runner.
Official ${app_hash}; built ${built_hash}. Verdict is byte-for-byte on the ${TYPE}; ${bin_note}; ${n_files} differing file(s) and ${n_mtimes} mtime difference(s) after unpacking.${meta_only:+
$meta_only}
This run checks the Linux ${TYPE}; the script also covers $(printf '%s ' deb rpm appimage | sed "s/\b${TYPE}\b //") (one run each); msi, dmg and the Android APK are not covered." ${YAML_HASHES[@]+"${YAML_HASHES[@]}"}
[[ "$VERDICT" == "reproducible" ]] && exit 0
exit 1
