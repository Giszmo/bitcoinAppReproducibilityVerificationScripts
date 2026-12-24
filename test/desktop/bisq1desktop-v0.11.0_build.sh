#!/usr/bin/env bash
# ==============================================================================
# bisq1desktop-v0.11.0_build.sh - Bisq 1 Desktop Reproducible Build Verification
# ==============================================================================
# Version:          v0.11.0
# Organization:     WalletScrutiny.com
# Last modified by: Daniel Andrei R. Garcia
# Last modified on: 2026-12-04
# Project:          https://github.com/bisq-network/bisq
# ==============================================================================
# LICENSE: MIT License
#
# TECHNICAL DISCLAIMER:
# This script is provided for technical analysis and reproducible build
# verification purposes only. No warranty is provided regarding security,
# functionality, or fitness for any particular purpose. Users assume all
# risks associated with running this script and analyzing the software.
#
# LEGAL DISCLAIMER:
# This script is designed for legitimate security research and reproducible
# build verification. Users are responsible for ensuring compliance with all
# applicable laws and regulations. The developers assume no liability for any
# misuse or legal consequences arising from use of this script.
#
# Steps (deb/rpm): 1. get the official installer; 2. clone the tag in a container; 3. build the tag's own
# release-builder image; 4. build twice (A, B) in it; 5. compare whole-file sha256 (the verdict) and list
# every differing file (evidence). exe: two builds on a GitHub windows-2025 runner, compared here.
# Shared steps come from ws-rb-core, pinned by sha256 below (GitLab #1023). Offline: WS_LIB_FILE=/path.
# Docker only: upstream's Dockerfile uses `ADD --checksum`, which podman 4.9 (buildah 1.33) rejects.
# Design notes and changelog: ws-notes/script-notes/desktop/bisq1/changelog.md (not in this file)
# ==============================================================================

set -euo pipefail
# Checkout files are packed into the Bisq jars with their on-disk mode. Upstream's release has 0644, an
# Ubuntu host with umask 002 gives 0664 and 5 jars differ for that reason alone (found at 1.10.7). Pin it.
umask 022

SCRIPT_VERSION="v0.11.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1 || true)"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "Script: bisq1desktop-v0.11.0_build.sh ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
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

APP_ID="bisq"
REPO_URL="https://github.com/bisq-network/bisq"
DEFAULT_VERSION="1.10.12"
GIT_IMAGE="docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf"
HELPER_BASE="docker.io/library/debian:bookworm-slim@sha256:12c396bd585df7ec21d5679bb6a83d4878bc4415ce926c9e5ea6426d23c60bdc"

BISQ_VERSION="" BISQ_ARCH="" BISQ_TYPE="" OFFICIAL_BINARY="" BUILT_DIR="" APT_SNAPSHOT=""
NO_CACHE=false
OFFICIAL_HASH="" COMMIT="N/A"

usage() {
    cat << USAGE
Bisq 1 Desktop Reproducible Build Verification Script (${SCRIPT_VERSION})

Usage: $(basename "$0") --version <version> --arch <arch> --type <type> [--binary <file|dir>]
  --version <version>    Bisq version, e.g. 1.10.12 (default ${DEFAULT_VERSION}; derived from a
                         Bisq-64bit-<ver>.<type> file name given to --binary when omitted)
  --arch <arch>          x86_64-linux | x86_64-linux-gnu (deb/rpm) | x86_64-windows (exe)
  --type <type>          deb | rpm | exe
  --binary <file|dir>    Local official installer (file, or dir containing it); --apk is an alias.
  --apt-snapshot <ts>    deb/rpm: UBUNTU_APT_SNAPSHOT for the release-builder image (YYYYMMDDTHHMMSSZ), or
                         'tag' for the tag's own value. Default: the tag's, except 1.10.12 (see below).
  --built <dir>          exe only: dir with the two pre-built EXEs (A and B) instead of triggering CI.
  --no-cache             Build the image without cache.   --keep-container  Keep containers and images.
ENV (exe only, unless --built): GITHUB_TOKEN or GH_TOKEN (dispatch + artifact read).
deb/rpm: two clean builds (A/B) in the tag's own release-builder container (legacy Zulu 11/17 image pre-1.10);
  the verdict is the whole-file sha256, the file comparison is evidence for the human report.
exe: built twice on a GitHub windows-2025 runner; verdict mechanical, diff diagnostic. The installer embeds
  the build year (Year.now()), so verify a 2026 release within 2026.
1.10.12: its apt snapshot (20260501T000000Z) is older than its base image, so its image cannot be built;
  20261111T000000Z is used instead (upstream fix 8f6a2081a5, bisq#7930) and reported as a deviation.
Exit 0 reproducible | 1 differs, ftbfs or no verdict | 2 invalid params. Writes COMPARISON_RESULTS.yaml next to
this script, only for a real verdict. Organization: WalletScrutiny.com
USAGE
}

# ---- A failed build: ftbfs only when the log names the source's own fault, else no verdict ----
# The library decides first (network/disk = infra, compiler error = source). Added here: a failing upstream
# verify*/generate* task. verifyReleaseEnvironment is left out: on the Windows runner it can be our JDK.
failure_kind() {  # log
    local k t
    k="$(ws_gradle_failure_kind "$1")"
    if [[ "$k" == unknown ]]; then
        t="$(grep -aoE "Execution failed for task ':[A-Za-z:]*(verify|generate)[A-Za-z]*'" "$1" 2>/dev/null \
            | grep -v 'verifyReleaseEnvironment' | head -1 || true)"
        [[ -z "$t" ]] || k="source: $t"
    fi
    echo "$k"
}
build_failed() {  # label log
    local k; k="$(failure_kind "$2")"
    case "$k" in
        source*)
            ws_write_yaml ftbfs "$1 failed for ${BISQ_VERSION} (${k}). See $(basename "$2").${DEVIATION:+
$DEVIATION}" "$OFFICIAL_HASH"
            ws_results_block "$APP_ID" N/A "${BISQ_VERSION#v}" N/A ftbfs "$OFFICIAL_HASH" "$COMMIT" "$1 failed: $k"
            exit 1 ;;
        *) ws_no_verdict "$1 failed (${k}); see $2" ;;
    esac
}

# Writes the YAML and the results block, then exits by the verdict.
finish() {  # verdict notes diff-text
    ws_write_yaml "$1" "$2" "$OFFICIAL_HASH"
    ws_results_block "$APP_ID" N/A "${BISQ_VERSION#v}" N/A "$1" "$OFFICIAL_HASH" "$COMMIT" "$3"
    echo "Publish appHash (the official installer as downloaded); other hashes above are evidence."
    if [[ "$1" == reproducible ]]; then exit 0; fi
    exit 1
}

# ---- WINDOWS EXE PATH (isolated from the deb/rpm logic). Compares only, never builds here. ----
GH_REPO="${GH_REPO:-xrviv/WalletScrutinyCom}"
GH_WORKFLOW="bisq1-windows-build.yml"
GH_WORKFLOW_REF="${GH_WORKFLOW_REF:-master}"
GH_HELPER_IMAGE="bisq1-gh-helper:${WS_RUN_ID}"
GH_MOUNT_DIR=""

build_gh_helper() {
    ws_info "Building gh helper container (debian:bookworm-slim + gh CLI + p7zip)..."
    ws_ctr build -t "$GH_HELPER_IMAGE" - <<GHEOF || ws_no_verdict "gh helper image build failed (see output)"
FROM ${HELPER_BASE}
RUN apt-get update -qq \\
 && apt-get install -y --no-install-recommends curl ca-certificates gnupg jq unzip p7zip-full diffutils \\
 && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \\
    | dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg \\
 && chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg \\
 && echo "deb [arch=amd64 signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \\
    > /etc/apt/sources.list.d/github-cli.list \\
 && apt-get update -qq \\
 && apt-get install -y --no-install-recommends gh \\
 && rm -rf /var/lib/apt/lists/*
GHEOF
    ws_track_image "$GH_HELPER_IMAGE"
}

# gh in the helper container: token passed by NAME (-e GITHUB_TOKEN, never in argv or logs); host uid:gid so
# downloads are user-owned; HOME=/work gives gh a writable config dir.
gh_c() {
    ws_ctr run --rm -e GITHUB_TOKEN -e HOME=/work --user "$(id -u):$(id -g)" \
        -v "${GH_MOUNT_DIR}:/work" -w /work "$GH_HELPER_IMAGE" gh "$@"
}

# Trigger bisq1-windows-build.yml, wait, download both EXE artifacts into <artdir>/A and /B.
acquire_built_exes_via_ci() {
    local ver="$1" artdir="$2" request_id run_id="" i label log
    export GITHUB_TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
    [[ -n "$GITHUB_TOKEN" ]] || ws_no_verdict "GITHUB_TOKEN/GH_TOKEN required to dispatch CI + read artifacts; or pass --built <dir>"
    GH_MOUNT_DIR="$artdir"; mkdir -p "$artdir"

    # Unique correlation ID echoed into the workflow run-name so we attach to OUR run exactly. Not a secret.
    request_id="wsreq-${ver}-$(date -u +%Y%m%d%H%M%S)-${RANDOM}${RANDOM}"
    ws_info "Triggering ${GH_WORKFLOW} on ${GH_REPO}@${GH_WORKFLOW_REF} (version=${ver}, request_id=${request_id})..."
    gh_c workflow run "$GH_WORKFLOW" --repo "$GH_REPO" --ref "$GH_WORKFLOW_REF" -f version="$ver" -f request_id="$request_id" \
        || ws_no_verdict "failed to trigger ${GH_WORKFLOW}"

    ws_info "Waiting for the run (correlating by request_id)..."
    for i in $(seq 1 30); do
        sleep 10
        run_id="$(gh_c run list --repo "$GH_REPO" --workflow "$GH_WORKFLOW" --limit 30 --json databaseId,displayTitle \
            --jq "[.[] | select(.displayTitle | contains(\"${request_id}\"))] | .[0].databaseId // empty" 2>/dev/null || true)"
        [[ -z "$run_id" ]] || break
        ws_info "poll ${i}/30..."
    done
    [[ "$run_id" =~ ^[0-9]+$ ]] || ws_no_verdict "workflow run not found after polling"
    ws_info "Run ID ${run_id}; watching to completion (build ~20-30 min)..."
    local ci_ok=true
    gh_c run watch "$run_id" --repo "$GH_REPO" --exit-status || ci_ok=false
    # The full build log goes to the terminal (and the cast) as evidence, and to a file.
    log="${artdir}/gh-run-${run_id}.log"
    ws_info "===== GitHub Actions build log (run ${run_id}) ====="
    gh_c run view "$run_id" --repo "$GH_REPO" --log 2>/dev/null | tee "$log" || ws_warn "could not fetch run log"
    ws_info "===== end GitHub Actions build log ====="
    if [[ "$ci_ok" != true ]]; then
        COMMIT="$(resolve_tag_commit)"
        build_failed "GitHub Actions run ${run_id}" "$log"
    fi
    for label in A B; do
        mkdir -p "${artdir}/${label}"
        gh_c run download "$run_id" --repo "$GH_REPO" --name "bisq1-${ver}-win-exe-${label}" --dir "/work/${label}" \
            || ws_no_verdict "failed to download bisq1-${ver}-win-exe-${label}"
    done
    # Provenance artifact (workflow/runner/JDK+WiX versions, A/B hashes), kept for the human report.
    mkdir -p "${artdir}/provenance"
    gh_c run download "$run_id" --repo "$GH_REPO" --name "bisq1-${ver}-win-provenance" --dir "/work/provenance" 2>/dev/null \
        || ws_warn "provenance artifact not downloaded (non-fatal)"
}

# Commit of the release tag without a clone (exe path): the peeled commit, else the tag ref itself.
resolve_tag_commit() {
    local c r
    for r in "refs/tags/${BISQ_VERSION}^{}" "refs/tags/${BISQ_VERSION}"; do
        c="$(ws_ctr run --rm --entrypoint git "$GIT_IMAGE" ls-remote "$REPO_URL" "$r" 2>/dev/null | cut -f1 || true)"
        [[ -z "$c" ]] || { echo "$c"; return 0; }
    done
    echo N/A
}

# Diagnostic-only extracted diff of two installers -> outfile (VERDICT-NEUTRAL), inside the helper container.
diag_extract_diff() {
    local f1 f2 outfile="$5" wd dstat
    f1="$(realpath "$1")"; f2="$(realpath "$2")"
    wd="$(mktemp -d "${WS_WORKDIR}/diag.XXXXXX")"
    ws_ctr run --rm --user "$(id -u):$(id -g)" -v "$f1":/in/f1:ro -v "$f2":/in/f2:ro -v "$wd":/work -w /work \
        "$GH_HELPER_IMAGE" bash -c '
            mkdir -p e1 e2
            7z x -y -oe1 /in/f1 >/dev/null 2>&1 && 7z x -y -oe2 /in/f2 >/dev/null 2>&1 || { echo extract_failed > meta.txt; exit 0; }
            diff -r e1 e2 > diff.txt 2>&1; echo "$?" > meta.txt' || true
    dstat="$(cat "$wd/meta.txt" 2>/dev/null || echo unavailable)"
    { echo "=== DIAGNOSTIC ONLY (verdict-neutral): diff -r $3 vs $4 (diff status ${dstat}) ==="
      cat "$wd/diff.txt" 2>/dev/null || true; } > "$outfile"
    rm -rf "$wd"
    ws_diff_preview "$outfile"
}

verify_windows_exe() {
    local ver="${BISQ_VERSION#v}" search_dir hA hB verdict notes diff=""
    build_gh_helper
    if [[ -n "$BUILT_DIR" ]]; then
        [[ -d "$BUILT_DIR" ]] || ws_invalid "--built dir not found: $BUILT_DIR"
        ws_info "Offline mode: using pre-downloaded artifacts under --built ${BUILT_DIR}"
        search_dir="$BUILT_DIR"
    else
        search_dir="${WS_WORKDIR}/ci"
        acquire_built_exes_via_ci "$ver" "$search_dir"
    fi
    COMMIT="$(resolve_tag_commit)"

    # The two built EXEs must carry this version's name, and be two different files (not hardlinks).
    mapfile -t built < <(find "$search_dir" -type f -name "$OFFICIAL_PKG_NAME" | sort)
    [[ "${#built[@]}" -eq 2 ]] || ws_no_verdict "need exactly 2 '${OFFICIAL_PKG_NAME}' (found ${#built[@]})"
    [[ "$(stat -c '%d:%i' "${built[0]}")" != "$(stat -c '%d:%i' "${built[1]}")" ]] \
        || ws_no_verdict "the two built EXEs are the same underlying file; A and B must be distinct artifacts"

    hA="$(ws_sha256 "${built[0]}")"; hB="$(ws_sha256 "${built[1]}")"
    printf '%s\n' "official sha256: $OFFICIAL_HASH" "built A sha256:  $hA" "built B sha256:  $hB"
    if [[ "$hA" != "$hB" ]]; then
        verdict=not_reproducible; diff="diff_exe_AvsB.txt"
        notes="Windows EXE NON-DETERMINISTIC: build A != build B from the same source+toolchain (A=$hA B=$hB). See ${diff}."
        diag_extract_diff "${built[0]}" "${built[1]}" build-A build-B "${WS_WORKDIR}/${diff}"
    elif [[ "$hA" != "$OFFICIAL_HASH" ]]; then
        verdict=not_reproducible; diff="diff_exe.txt"
        notes="Windows EXE deterministic (A==B) but differs from official (built=$hA official=$OFFICIAL_HASH). See ${diff}."
        diag_extract_diff "$OFFICIAL" "${built[0]}" official build-A "${WS_WORKDIR}/${diff}"
    else
        verdict=reproducible
        notes="Windows EXE reproducible: A==B==official ($OFFICIAL_HASH)."
    fi
    finish "$verdict" "$notes" "${diff:+whole-file sha256 differs; extracted diff (diagnostic) in ${diff}}"
}

# ---- Main ----
while [[ $# -gt 0 ]]; do
    case "$1" in
        --help|-h) usage; exit 0 ;;
        --version) ws_require_value "$1" "${2:-}"; BISQ_VERSION="$2"; shift 2 ;;
        --arch)    ws_require_value "$1" "${2:-}"; BISQ_ARCH="$2"; shift 2 ;;
        --type)    ws_require_value "$1" "${2:-}"; BISQ_TYPE="$2"; shift 2 ;;
        --binary|--apk) ws_require_value "$1" "${2:-}"; OFFICIAL_BINARY="$2"; shift 2 ;;
        --built)   ws_require_value "$1" "${2:-}"; BUILT_DIR="$(realpath -m "$2")"; shift 2 ;;
        --apt-snapshot) ws_require_value "$1" "${2:-}"; APT_SNAPSHOT="$2"; shift 2 ;;
        --no-cache) NO_CACHE=true; shift ;;
        --keep-container) WS_KEEP=1; shift ;;
        *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
    esac
done

ws_refuse_root
if [[ -z "$BISQ_VERSION" && -n "$OFFICIAL_BINARY" ]]; then
    BISQ_VERSION="$(basename "$OFFICIAL_BINARY" | sed -n 's/^Bisq-64bit-\([0-9][0-9.]*\)\.[a-z]*$/\1/p')"
fi
BISQ_VERSION="v${BISQ_VERSION#v}"; [[ "$BISQ_VERSION" != v ]] || BISQ_VERSION="v${DEFAULT_VERSION}"
[[ "$BISQ_VERSION" =~ ^v[0-9]+(\.[0-9]+)+$ ]] || ws_invalid "Invalid version: ${BISQ_VERSION}"
BISQ_TYPE="${BISQ_TYPE:-deb}"
case "$BISQ_TYPE" in
    deb|rpm) want_arch=x86_64-linux-gnu ;;
    exe)     want_arch=x86_64-windows ;;
    *) ws_invalid "Unsupported type: $BISQ_TYPE (deb|rpm|exe)" ;;
esac
case "${BISQ_ARCH:-$want_arch}" in
    x86_64-linux|x86_64-linux-gnu) BISQ_ARCH=x86_64-linux-gnu ;;
    x86_64-windows|x86_64-win)     BISQ_ARCH=x86_64-windows ;;
    *) ws_invalid "Unsupported architecture: $BISQ_ARCH" ;;
esac
[[ "$BISQ_ARCH" == "$want_arch" ]] || ws_invalid "--type $BISQ_TYPE requires --arch $want_arch (got $BISQ_ARCH)"
[[ -z "$APT_SNAPSHOT" || "$APT_SNAPSHOT" == tag || "$APT_SNAPSHOT" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] \
    || ws_invalid "--apt-snapshot must look like 20261111T000000Z, or be 'tag'"

OFFICIAL_PKG_NAME="Bisq-64bit-${BISQ_VERSION#v}.${BISQ_TYPE}"
if [[ -n "$OFFICIAL_BINARY" ]]; then
    if [[ -d "$OFFICIAL_BINARY" ]]; then
        cand="$OFFICIAL_BINARY/$OFFICIAL_PKG_NAME"
        [[ -f "$cand" ]] || cand="$(find "$OFFICIAL_BINARY" -maxdepth 1 -type f -name "*.${BISQ_TYPE}" | sort | head -1)"
        [[ -n "$cand" && -f "$cand" ]] || ws_invalid "--binary dir has no .${BISQ_TYPE} installer: $OFFICIAL_BINARY"
        OFFICIAL_BINARY="$cand"
    fi
    [[ -f "$OFFICIAL_BINARY" ]] || ws_invalid "--binary file not found: $OFFICIAL_BINARY"
    OFFICIAL_BINARY="$(realpath "$OFFICIAL_BINARY")"
fi

ws_install_traps
ws_results_init
# Docker, not podman: see the header. A run that sets WS_ENGINE itself keeps its choice.
WS_ENGINE="${WS_ENGINE:-docker}"
ws_engine

echo "${WS_C_Y}DISCLAIMER:
Please examine this script yourself prior to running it.
This script is provided as-is without warranty and may contain bugs or
security vulnerabilities. Running this script will execute Docker containers,
download source code, and perform deterministic builds that may consume
significant system resources (CPU, memory, disk space).
Use at your own risk and ensure you understand what the script does before
execution.${WS_C_0}"
sleep 3

ws_workspace bisq1 "$BISQ_VERSION" "${BISQ_ARCH}_${BISQ_TYPE}"
cd "$WS_WORKDIR"
ws_section "Bisq 1 ${BISQ_VERSION} ${BISQ_TYPE} (${BISQ_ARCH})"

# ---- Official installer and its .asc (evidence only, never fatal) ----
OFFICIAL="${WS_WORKDIR}/${OFFICIAL_PKG_NAME}"
REL_URL="${REPO_URL}/releases/download/${BISQ_VERSION}/${OFFICIAL_PKG_NAME}"
if [[ -n "$OFFICIAL_BINARY" ]]; then
    ws_info "Using provided official installer: $OFFICIAL_BINARY"
    cp "$OFFICIAL_BINARY" "$OFFICIAL"
else
    ws_info "Downloading official release: ${OFFICIAL_PKG_NAME}"
    ws_fetch "$REL_URL" "$OFFICIAL"
fi
OFFICIAL_HASH="$(ws_sha256 "$OFFICIAL")"
ws_ok "Official: ${OFFICIAL_PKG_NAME} sha256 ${OFFICIAL_HASH}"
if [[ -n "$OFFICIAL_BINARY" && -f "${OFFICIAL_BINARY}.asc" ]]; then
    cp "${OFFICIAL_BINARY}.asc" "$OFFICIAL.asc"
elif ! curl -fsSL --max-time 120 -o "$OFFICIAL.asc" "${REL_URL}.asc"; then
    rm -f "$OFFICIAL.asc"; ws_warn "No detached signature fetched (evidence only; continuing)"
fi

if [[ "$BISQ_TYPE" == exe ]]; then verify_windows_exe; fi

# ---- Sources: one clone in a container, B is a full copy of A made before anything is built ----
SRC_A="${WS_WORKDIR}/src-a"; SRC_B="${WS_WORKDIR}/src-b"
ws_info "Cloning ${REPO_URL} at ${BISQ_VERSION} with submodules (about 1.8 GB, quiet)..."
ws_git_checkout "$GIT_IMAGE" "$REPO_URL" "$BISQ_VERSION" "$SRC_A"
COMMIT="$WS_COMMIT"
cp -a "$SRC_A" "$SRC_B"

# ---- Toolchain of this tag ----
# Pre-1.10 tags have no docker/release-builder/linux/Dockerfile; detected per tag, no hardcoded cutoff.
UPSTREAM_DOCKERDIR="${SRC_A}/docker/release-builder/linux"
LEGACY_TOOLCHAIN=false NEW_PACKAGING=false DEVIATION=""
IMAGE_NAME="bisq1-builder:${WS_RUN_ID}"
BUILD_ARGS=()
if [[ ! -f "${UPSTREAM_DOCKERDIR}/Dockerfile" ]]; then
    LEGACY_TOOLCHAIN=true
    RECIPE_JDK="Zulu 11/17 (legacy image; no release-builder Dockerfile at this tag)"
else
    # JDK the tag's own recipe pins: Zulu through its base image, Corretto (1.10.12+) through an ADD.
    RECIPE_JDK="$(sed -nE 's#^FROM .*azul/zulu-openjdk:([^@ ]*).*#Zulu \1#p; s#^ADD .*/amazon-corretto-([0-9.]+)-linux.*#Corretto \1#p' "${UPSTREAM_DOCKERDIR}/Dockerfile" | head -1)"
    RECIPE_JDK="${RECIPE_JDK:-unknown}"
    TAG_SNAPSHOT="$(sed -n 's/^ARG UBUNTU_APT_SNAPSHOT=//p' "${UPSTREAM_DOCKERDIR}/Dockerfile" | head -1)"
    # Tags whose own snapshot predates their base image: the image cannot be built as tagged.
    if [[ -z "$APT_SNAPSHOT" && "$BISQ_VERSION" == v1.10.12 ]]; then APT_SNAPSHOT=20261111T000000Z; fi
    if [[ -n "$APT_SNAPSHOT" && "$APT_SNAPSHOT" != tag && -n "$TAG_SNAPSHOT" && "$APT_SNAPSHOT" != "$TAG_SNAPSHOT" ]]; then
        BUILD_ARGS+=(--build-arg "UBUNTU_APT_SNAPSHOT=${APT_SNAPSHOT}")
        DEVIATION="Deviation from the tag: release-builder image built with UBUNTU_APT_SNAPSHOT=${APT_SNAPSHOT} (the tag has ${TAG_SNAPSHOT}). Nothing else was changed."
    fi
fi
# v1.10.4+ packaging (:desktop:deb/:desktop:rpm, output in desktop/build/packaging): detected per tag.
if [[ "$LEGACY_TOOLCHAIN" != true ]] && grep -qs 'DebJpackageTask' "${SRC_A}/build-logic/packaging/src/main/kotlin/bisq/gradle/packaging/PackagingPlugin.kt"; then
    NEW_PACKAGING=true
fi
ws_info "Recipe JDK: ${RECIPE_JDK} | v1.10.4+ packaging: ${NEW_PACKAGING}"
[[ -z "$DEVIATION" ]] || ws_warn "$DEVIATION"

# Wrapper: upstream's checksum file, and the jar against Gradle's published checksum.
if [[ -f "${SRC_A}/gradle/wrapper/gradle-wrapper.sha256" ]]; then
    ( cd "$SRC_A" && sha256sum -c gradle/wrapper/gradle-wrapper.sha256 ) || ws_warn "gradle-wrapper.sha256 check reported issues (note for report)"
fi
GRADLE_V="$(sed -nE 's#^distributionUrl=.*/gradle-([0-9.]+)-(bin|all)\.zip.*#\1#p' "${SRC_A}/gradle/wrapper/gradle-wrapper.properties" | head -1)"
WRAP_PUB="$(curl -fsSL --max-time 60 "https://services.gradle.org/distributions/gradle-${GRADLE_V}-wrapper.jar.sha256" 2>/dev/null || true)"
WRAP_GOT="$(ws_sha256 "${SRC_A}/gradle/wrapper/gradle-wrapper.jar")"
if [[ -z "$WRAP_PUB" ]]; then WRAP_NOTE="gradle-wrapper.jar: Gradle ${GRADLE_V} checksum not fetched, unchecked."
elif [[ "$WRAP_PUB" == "$WRAP_GOT" ]]; then WRAP_NOTE="gradle-wrapper.jar matches Gradle ${GRADLE_V}'s published checksum."
else WRAP_NOTE="gradle-wrapper.jar ${WRAP_GOT} is NOT Gradle ${GRADLE_V}'s published ${WRAP_PUB}."; fi
ws_info "$WRAP_NOTE"

# ---- Build image: upstream's own Dockerfile (>=1.10) or the legacy image (pre-1.10) ----
if [[ "$NO_CACHE" == true ]]; then BUILD_ARGS+=(--no-cache); fi
ws_track_image "$IMAGE_NAME"
if [[ "$LEGACY_TOOLCHAIN" == true ]]; then
    ws_info "Building legacy pre-1.10 image (Ubuntu 22.04 + Zulu 11/17)..."
    ws_ctr build "${BUILD_ARGS[@]}" -t "$IMAGE_NAME" - <<'LEGACYEOF' || ws_no_verdict "legacy image build failed"
FROM docker.io/library/ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq && apt-get install -y --no-install-recommends \
      git wget ca-certificates ca-certificates-java gnupg xz-utils zstd \
      binutils cpio fakeroot dpkg-dev rpm \
 && wget -q https://cdn.azul.com/zulu/bin/zulu-repo_1.0.0-3_all.deb \
 && dpkg -i zulu-repo_1.0.0-3_all.deb \
 && apt-key adv --keyserver hkp://keyserver.ubuntu.com:80 --recv-keys 0xB1998361219BD9C9 \
 && apt-get update -qq && apt-get install -y --no-install-recommends zulu11-jdk zulu17-jdk \
 && rm -rf /var/lib/apt/lists/* zulu-repo_1.0.0-3_all.deb && update-ca-certificates \
 && mkdir -p /usr/lib/jvm/zulu11/lib/security \
 && touch /usr/lib/jvm/zulu11/lib/security/blacklisted.certs
ENV GRADLE_OPTS="-Xmx4g -Dorg.gradle.daemon=false"
LEGACYEOF
else
    ws_info "Building release-builder image from upstream's unmodified Dockerfile ${BUILD_ARGS[*]}..."
    # No source is compiled here, and the snapshot server can be down: a failure is never a verdict.
    if ! ws_ctr build "${BUILD_ARGS[@]}" --pull=false --platform linux/amd64 -t "$IMAGE_NAME" "$UPSTREAM_DOCKERDIR" 2>&1 \
            | tee "${WS_WORKDIR}/build-image.log"; then
        if grep -qE 'unmet dependencies|held broken packages' "${WS_WORKDIR}/build-image.log"; then
            ws_no_verdict "release-builder image: the apt snapshot does not fit the base image; try a newer --apt-snapshot (see build-image.log)"
        fi
        ws_no_verdict "release-builder image build failed (see build-image.log)"
    fi
fi
ws_ok "Image ready: $IMAGE_NAME"

# ---- One clean build inside the image (1.10.4+: only :desktop:${BISQ_TYPE}) ----
gradle_build() {  # srcdir label logfile
    local c="bisq1-build-${2,,}-${WS_RUN_ID}"
    local -a cmd=(./gradlew --no-daemon clean verifyReleaseBuild)
    if [[ "$LEGACY_TOOLCHAIN" == true ]]; then
        # Pre-1.10: two-phase build, JDK 11 compile then JDK 17 jpackage (no single-JDK recipe existed).
        cmd=(bash -c 'export JAVA_HOME=/usr/lib/jvm/zulu11 PATH="/usr/lib/jvm/zulu11/bin:$PATH"
            ./gradlew --no-daemon clean build -x test || exit $?
            export JAVA_HOME=/usr/lib/jvm/zulu17 PATH="/usr/lib/jvm/zulu17/bin:$PATH"
            ./gradlew --no-daemon desktop:generateInstallers --rerun-tasks')
    elif [[ "$NEW_PACKAGING" == true ]]; then cmd+=(":desktop:${BISQ_TYPE}")
    else cmd+=(verifyInstallerEvidenceBundle); fi
    ws_section "Build $2: ${cmd[*]}"
    # shellcheck disable=SC2046
    ws_ctr run $(ws_user_flags) --platform linux/amd64 -v "$1":/workspace -w /workspace --name "$c" \
        "$IMAGE_NAME" "${cmd[@]}" 2>&1 | tee "$3"
}
for L in A B; do
    ws_track_container "bisq1-build-${L,,}-${WS_RUN_ID}"
    if [[ "$L" == A ]]; then SRC="$SRC_A"; else SRC="$SRC_B"; fi
    if ! gradle_build "$SRC" "$L" "${WS_WORKDIR}/build-${L,,}.log"; then
        build_failed "Build $L" "${WS_WORKDIR}/build-${L,,}.log"
    fi
    ws_ok "Build $L complete"
done

# ---- Locate rebuilt installers ----
find_pkg() {  # srcdir. Output moved at v1.10.4 from .../packaging/jpackage/packages to .../packaging.
    local d="$1/desktop/build/packaging" n="bisq-*.x86_64.rpm"
    if [[ "$NEW_PACKAGING" != true ]]; then d="$d/jpackage/packages"; fi
    if [[ "$BISQ_TYPE" == deb ]]; then n="bisq_*_amd64.deb"; fi
    find "$d" -name "$n" 2>/dev/null | sort | head -1 || true
}
A_PKG="$(find_pkg "$SRC_A")"; B_PKG="$(find_pkg "$SRC_B")"
[[ -n "$A_PKG" && -n "$B_PKG" ]] || ws_no_verdict "builds succeeded but a rebuilt .${BISQ_TYPE} was not found"
mkdir -p "${WS_WORKDIR}/artifacts/build-a" "${WS_WORKDIR}/artifacts/build-b"
for L in a b; do
    if [[ "$L" == a ]]; then P="$A_PKG" SRC="$SRC_A"; else P="$B_PKG" SRC="$SRC_B"; fi
    cp -f "$P" "${WS_WORKDIR}/artifacts/build-${L}/"
    for ev in release-evidence.zip release-manifest.tsv SHA256SUMS build-info.json; do
        if [[ -f "${SRC}/build/reports/release/${ev}" ]]; then cp -f "${SRC}/build/reports/release/${ev}" "${WS_WORKDIR}/artifacts/build-${L}/"; fi
    done
done

# ---- Comparison + evidence (in-container: the image has dpkg-deb, rpm, gnupg, git, binutils) ----
cat > "${WS_WORKDIR}/verify-compare.sh" << 'COMPARE'
#!/bin/bash
set -uo pipefail
OUT=/output; OFFICIAL="$OUT/$OFFICIAL_PKG_NAME"; DETAIL="$OUT/comparison-detail.txt"; LIST="$OUT/files-differing.txt"
for f in "$OFFICIAL" /a /b; do [[ -f "$f" ]] || { echo "missing input: $f"; exit 3; }; done
OFF_H=$(sha256sum "$OFFICIAL" | cut -d' ' -f1); A_H=$(sha256sum /a | cut -d' ' -f1); B_H=$(sha256sum /b | cut -d' ' -f1)
[[ "$A_H" == "$B_H" ]] && DET="A==B (deterministic)" || DET="A!=B (NOT deterministic)"
printf '%s\n' "official sha256: $OFF_H" "build A sha256:  $A_H" "build B sha256:  $B_H" "$DET" | tee "$DETAIL"

# Evidence, never a verdict input: the unpacked trees.
O=/tmp/ex/official; B=/tmp/ex/built; mkdir -p "$O" "$B"; : > "$LIST"; AREAS="file comparison unavailable (extraction failed)"
if [[ "$BISQ_TYPE" == deb ]]; then
    dpkg-deb -R "$OFFICIAL" "$O" && dpkg-deb -R /a "$B"; X=$?
else
    ( cd "$O" && rpm2cpio "$OFFICIAL" | cpio -idm --quiet ) && ( cd "$B" && rpm2cpio /a | cpio -idm --quiet ); X=$?
    for p in "$OFFICIAL" /a; do rpm -qp --qf '%{NAME} %{VERSION}-%{RELEASE} BUILDHOST=%{BUILDHOST} BUILDTIME=%{BUILDTIME} RPMVERSION=%{RPMVERSION}\n' "$p"; rpm -qp --requires "$p" | paste -sd' '; done >> "$DETAIL" 2>&1
fi
if [[ "$X" -eq 0 ]]; then
    cd /tmp/ex
    diff -rq --no-dereference official built > "$LIST"
    lst() { ( cd "$1" && find . -printf '%y %M %p -> %l\n' | LC_ALL=C sort ); }
    { echo "--- type/mode/symlink differences ---"; diff <(lst official) <(lst built)
      echo "--- content differences ---"; diff -ru --no-dereference official built; } >> "$DETAIL" 2>&1
    n() { grep -cE "$1" "$LIST"; }
    T=$(wc -l < "$LIST"); APP=$(n 'opt/bisq/lib/app[/ :]'); RT=$(n 'opt/bisq/lib/runtime[/ :]'); CTL=$(n 'official/DEBIAN[/ :]')
    AREAS="Differing files: ${T} of $(find official -type f | wc -l) official files (Bisq app files: ${APP}; bundled Java runtime: ${RT}; package control: ${CTL}; other: $((T-APP-RT-CTL))). Type/mode/symlink differences: $(diff <(lst official) <(lst built) | grep -c '^[<>]')."
fi
echo "$AREAS" | tee -a "$DETAIL"

# Bundled JDK: version and vendor, from the runtime itself (the version alone can match across vendors).
jdk() {
    local r="$1/opt/bisq/lib/runtime" v w
    v=$(sed -n 's/^JAVA_VERSION="\(.*\)"/\1/p' "$r/release" 2>/dev/null)
    w=$(strings -n 6 "$r/lib/server/libjvm.so" 2>/dev/null | grep -m1 -xE 'Azul Systems, Inc\.|Amazon\.com Inc\.|Eclipse Adoptium|Oracle Corporation')
    b=$(strings -n 6 "$r/lib/server/libjvm.so" 2>/dev/null | sed -n 's/.*Server VM .* JRE ([^)]*)\( ([^)]*)\)\{0,1\}, built on.*/\1/p' | head -1)
    echo "${v:-unknown}, ${w:-unknown vendor}${b}"
}
OJ=$(jdk "$O"); BJ=$(jdk "$B")
JN="Bundled JDK: official ${OJ}; rebuilt ${BJ}; the tag's recipe: ${RECIPE_JDK}."
[[ "$OJ" == "$BJ" ]] || JN="$JN They differ (see bisq#7930)."
echo "$JN" | tee -a "$DETAIL"

# Signatures against the keys shipped in desktop/package/ of the tag (evidence only).
export GNUPGHOME=/tmp/gnupg; mkdir -p -m 700 "$GNUPGHOME"; gpg --batch --quiet --import /src/desktop/package/*.asc >/dev/null 2>&1
sig() { sed -nE 's/.*using [A-Z]+ key ([0-9A-F]+).*/\1/p' "$1" | head -1; }
if [[ ! -f "$OFFICIAL.asc" ]]; then S1="no .asc"
elif gpg --batch --verify "$OFFICIAL.asc" "$OFFICIAL" > /tmp/s1 2>&1; then S1="good ($(sig /tmp/s1))"; grep -q 'key has expired' /tmp/s1 && S1="$S1, signing key EXPIRED"
else S1="not verified with the tag's keys"; fi
if git -C /src verify-tag "$BISQ_VERSION" > /tmp/s2 2>&1; then S2="good ($(sig /tmp/s2))"; else S2="not verified with the tag's keys"; fi
cat /tmp/s1 /tmp/s2 >> "$DETAIL" 2>/dev/null
SN="Installer signature: ${S1}. Tag ${BISQ_VERSION} (${TAG_TYPE}) signature: ${S2}."
echo "$SN" | tee -a "$DETAIL"

# Verdict: whole-file sha256 only. reproducible iff A == B == official.
V=not_reproducible; [[ "$A_H" == "$OFF_H" && "$B_H" == "$OFF_H" ]] && V=reproducible
printf '%s\n' "official_sha256=${OFF_H} build_a_sha256=${A_H} build_b_sha256=${B_H}" "${DET}." "$AREAS" "$JN" "$SN" > "$OUT/cmp-notes.txt"
echo "$V" > "$OUT/cmp-verdict.txt"
COMPARE

ws_section "Comparing (A vs B, A vs official)"
CMP="bisq1-cmp-${WS_RUN_ID}"; ws_track_container "$CMP"
# shellcheck disable=SC2046
ws_ctr run $(ws_user_flags) --platform linux/amd64 --name "$CMP" \
    -e BISQ_VERSION="$BISQ_VERSION" -e BISQ_TYPE="$BISQ_TYPE" -e OFFICIAL_PKG_NAME="$OFFICIAL_PKG_NAME" \
    -e RECIPE_JDK="$RECIPE_JDK" -e TAG_TYPE="$WS_TAG_TYPE" \
    -v "${WS_WORKDIR}":/output -v "${SRC_A}":/src:ro -v "${A_PKG}":/a:ro -v "${B_PKG}":/b:ro \
    "$IMAGE_NAME" bash /output/verify-compare.sh 2>&1 | tee "${WS_WORKDIR}/container.log" \
    || ws_no_verdict "comparison failed (see container.log)"
[[ -s "${WS_WORKDIR}/cmp-verdict.txt" ]] || ws_no_verdict "comparison produced no verdict (see container.log)"
VERDICT="$(cat "${WS_WORKDIR}/cmp-verdict.txt")"
ws_diff_preview "${WS_WORKDIR}/files-differing.txt"
ws_info "Full comparison: ${WS_WORKDIR}/comparison-detail.txt | rebuilt packages: ${WS_WORKDIR}/artifacts"

NOTES="Bisq 1 ${BISQ_VERSION} ${BISQ_TYPE}, two clean builds in the tag's release-builder image (${RECIPE_JDK}).
$(cat "${WS_WORKDIR}/cmp-notes.txt")
${WRAP_NOTE}${DEVIATION:+
$DEVIATION}"
echo "$NOTES"
finish "$VERDICT" "$NOTES" "$(sed -n '3p' "${WS_WORKDIR}/cmp-notes.txt")"
