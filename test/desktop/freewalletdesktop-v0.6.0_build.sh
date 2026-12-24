#!/bin/bash
#
# freewalletdesktop_build.sh - FreeWallet Desktop (Linux x64 tarball) Reproducible Build Verifier
# Version: v0.6.0
# Last modified by: Danny Garcia, Carol (Buzz), Claude Code
# Last modified on: 2026-12-14
# Organization: WalletScrutiny.com
# Project: https://github.com/jdogresorg/freewallet-desktop
# LICENSE: MIT License
#
# TECHNICAL DISCLAIMER: provided for reproducible build verification only, without warranty of
# security, functionality or fitness for any purpose. Users assume all risks of running it.
# LEGAL DISCLAIMER: an independent verification tool, not affiliated with or endorsed by FreeWallet.
# All trademarks belong to their respective owners.
#
# Steps (ABS C12):
#   1. Official FreeWallet.linux64.tgz from the GitHub release (or --binary), checked against the
#      release's checksums.txt. A file that does not match it gives no verdict.
#   2. Tag v<version> cloned inside a container (2.1.0: commit pinned).
#   3. Built with upstream's own release/build.mjs, unchanged, for linux-x64 only, with the NW.js
#      version upstream's release/README.md names (2.1.0: 0.121.0). build.mjs installs the app's
#      dependencies with npm ci from the committed package-lock.json, checks the NW.js runtime
#      against nwjs.io's SHASUMS256.txt and the nwjs-ffmpeg-prebuilt library against the sha256 it
#      pins, and packs FreeWallet.linux64.tgz with tar. Node: upstream names none. The official 2.1.0
#      tarball holds an empty node_modules/@exodus folder, which npm 10 leaves and npm 11 does not
#      (tested 2026-12-14), so: node 22.23.5 (npm 10.9.9), the newest Node 22 before the tag.
#   4. C11: js/bitcoinjs6.min.js, a bundle committed in the repo, rebuilt with upstream's own
#      vendor-src/build.cjs --verify from its lockfile. A bundle that differs is not_reproducible.
#   5. Verdict: the official tarball against ours, byte for byte. Unpacked files, modes and the
#      archive's own metadata (owners, dates, order) are evidence only. Nothing is taken from the
#      official file; a difference upstream could fix (dates, owners) still counts.
#   6. build-lock.json (ws-buildlock 0.4.0, platform linux); never changes the verdict.
#   Releases before 2.1.0 were built another way (no build.mjs, no lockfile) and are refused,
#   with no verdict: use freewalletdesktop-v0.5.6 for those.
#
# Shared steps come from ws-rb-core 1.1.0, pinned by sha256. Usage: --help.
#

set -euo pipefail

SCRIPT_VERSION="v0.6.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1)" || true
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
printf '%s %s sha256:%s\n' "$(basename "$SCRIPT_PATH")" "$SCRIPT_VERSION" "$SCRIPT_SHA256"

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

APP_ID="freewallet"
GH_REPO="jdogresorg/freewallet-desktop"
# node 22.23.5 (trixie, npm 10.9.9), pinned by index digest. Also has git, tar, unzip.
NODE_IMAGE="docker.io/library/node@sha256:7c1d7ed634ec5ae8e3f90c04dce4711ea396b275cbb47f6ed235354dc0d84062"
NODE_NAME="node 22.23.5 (npm 10.9.9)"
BUILDLOCK_REV="0a995d9fa779ac6083b30a5269a689643d6b26b2"   # ws-buildlock 0.4.0: reads npm's node_modules/.package-lock.json
BUILDLOCK_SHA256="9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97"
APP_DIR="/freewallet"   # neutral: upstream publishes no build path, and build.mjs writes none into the tarball
MIN_VERSION="2.1.0"     # the first release with release/build.mjs and a committed package-lock.json
ASSET="FreeWallet.linux64.tgz"
APP_VERSION="" APP_ARCH="x86_64-linux-gnu" APP_TYPE="tarball" BINARY_PATH=""
PHASE_TIMES="" PHASE_T0=$SECONDS
phase_done() { PHASE_TIMES+="${1}: $(( (SECONDS - PHASE_T0) / 60 )) min"$'\n'; PHASE_T0=$SECONDS; }

# Known releases: tag commit and NW.js version. Newer ones take the NW.js version from the tag's
# release/README.md and are not commit-pinned.
set_pins() {
    PIN_COMMIT="" PIN_NW=""
    case "$1" in
        2.1.0) PIN_COMMIT="1c6a28902e873fd730099f21a5f94885d4419e1c" PIN_NW="0.121.0" ;;
    esac
}

show_help() {
    cat << 'EOF2'
freewalletdesktop_build.sh - FreeWallet Desktop (Linux x64) reproducible build verification

Usage: freewalletdesktop_build.sh --version VERSION [--binary FILE|DIR] [--arch x86_64-linux-gnu] [--type tarball]

  --version  FreeWallet version, e.g. 2.1.0 (required; 2.1.0 or newer)
  --binary   the official FreeWallet.linux64.tgz, or a folder holding it; without it, it is
             downloaded from the GitHub release. Either way it must match the release's checksums.txt.
  --arch     x86_64-linux-gnu (only; aliases x86_64-linux, linux64, linux-x64)
  --type     tarball (only)

Builds with upstream's release/build.mjs and the committed package-lock.json, for linux-x64 only.
Needs podman or docker, about 3 GB of disk and network access (GitHub, npm, dl.nwjs.io).
Writes COMPARISON_RESULTS.yaml next to the script; the workspace is a new folder in the current
directory. Releases before 2.1.0 are refused with no verdict (use freewalletdesktop-v0.5.6).
Exit: 0 reproducible, 1 not reproducible/ftbfs/no verdict, 2 bad parameters or refused version.
EOF2
}

parse_args() {
    [[ $# -gt 0 ]] || { show_help; exit "$WS_EXIT_INVALID"; }
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --version) ws_require_value "$1" "${2:-}"; APP_VERSION="${2#v}"; shift 2 ;;
            --binary)  ws_require_value "$1" "${2:-}"; BINARY_PATH="$2"; shift 2 ;;
            --arch)    ws_require_value "$1" "${2:-}"; APP_ARCH="$2"; shift 2 ;;
            --type)    ws_require_value "$1" "${2:-}"; APP_TYPE="$2"; shift 2 ;;
            --help|-h) show_help; exit 0 ;;
            *) ws_unknown_arg "$@"; shift "$WS_SHIFT" ;;
        esac
    done
    [[ -n "$APP_VERSION" ]] || ws_invalid "--version is required"
    [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "Invalid --version '${APP_VERSION}' (expected e.g. 2.1.0)"
    if [[ "$(printf '%s\n' "$MIN_VERSION" "$APP_VERSION" | sort -V | head -1)" != "$MIN_VERSION" ]]; then
        ws_invalid "FreeWallet ${APP_VERSION} is refused, no verdict: releases before ${MIN_VERSION} have no release/build.mjs and no committed package-lock.json, and were built another way. Use freewalletdesktop-v0.5.6 for them."
    fi
    case "$APP_ARCH" in
        x86_64-linux-gnu|x86_64-linux|x86_64|amd64|linux64|linux-x64) APP_ARCH="x86_64-linux-gnu" ;;
        *) ws_invalid "Unsupported --arch '${APP_ARCH}'; only x86_64-linux-gnu is implemented" ;;
    esac
    case "$APP_TYPE" in
        tarball|tgz) APP_TYPE="tarball" ;;
        *) ws_invalid "Unsupported --type '${APP_TYPE}' (tarball only)" ;;
    esac
    if [[ -n "$BINARY_PATH" ]]; then
        [[ -e "$BINARY_PATH" ]] || ws_invalid "--binary ${BINARY_PATH} does not exist"
        BINARY_PATH="$(readlink -f "$BINARY_PATH")"
        if [[ -d "$BINARY_PATH" ]]; then
            [[ -f "$BINARY_PATH/$ASSET" ]] || ws_invalid "no ${ASSET} in ${BINARY_PATH}"
            BINARY_PATH="$BINARY_PATH/$ASSET"
        fi
    fi
    set_pins "$APP_VERSION"
}

# die_build STEP LOG [EXIT]: ftbfs only when nothing points at the network, a download, the host or resources.
# An engine or runtime failure (125-127), or a kill (137 and up), is never the source's fault.
die_build() {
    local hit
    [[ "${3:-1}" -lt 125 ]] || ws_no_verdict "$1: container exit ${3}, an engine failure or a kill. See $2"
    hit="$(grep -m1 -E 'curl: \([0-9]+\)|Could not resolve|Temporary failure|Connection (timed out|refused|reset)|Unable to connect|[Nn]o space left|ENOSPC|terminated|Premature close|other side closed|EPROTO|CERT_|UNABLE_TO_|ERR_TLS|Cannot allocate memory|JavaScript heap out of memory|Killed|ETIMEDOUT|ECONNRESET|ECONNREFUSED|EAI_AGAIN|ENOTFOUND|UND_ERR|ERR_SOCKET|socket hang up|getaddrinfo|fetch failed|download failed with HTTP|SHA-256 mismatch|EINTEGRITY|npm (ERR!|error) (code )?E[45][0-9][0-9]|npm (ERR!|error) network|503 Service|502 Bad Gateway|429 Too Many|toomanyrequests' "$2" 2>/dev/null || true)"
    [[ -z "$hit" ]] || ws_no_verdict "$1 failed, not shown to be the source's fault: ${hit:0:200}. See $2"
    FAIL_STEP="$1"
    FAIL_LINE="$(grep -E '(^|[^a-z])(error|Error|ERROR)[: ]|^Build failed' "$2" 2>/dev/null | head -1 | cut -c1-200 || true)"
    VERDICT=ftbfs
}

# node SCRIPT ARGS...: shell in the node image as its root (rootless podman: the caller), workspace at /w.
node_sh() { local s="$1"; shift; ws_ctr run --rm --user 0:0 -e HOME=/tmp -v "$W:/w" -w /w --entrypoint sh "$NODE_IMAGE" -c "$s" sh "$@" < /dev/null; }
# One line per entry: type, mode, path, link target or sha256. Times and owners are left out.
MANIFEST_SH='cd "$1" && find . -mindepth 1 \( -type l -printf "l %m %p -> %l\n" \) -o \( -type d -printf "d %m %p\n" \) -o \( -type f -printf "f %m %p\n" \) -o -printf "? %m %p\n" | LC_ALL=C sort
  find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum | sed "s/^/h /"'

main() {
    ws_refuse_root
    parse_args "$@"
    ws_install_traps
    ws_results_init
    ws_engine
    ws_workspace "$APP_ID" "$APP_VERSION" "$APP_TYPE"
    W="$WS_WORKDIR"
    WS_CHOWN_IMAGE="$NODE_IMAGE"   # docker hand-back only; the pulled image is shared, never removed
    VERDICT="" FAIL_STEP="" FAIL_LINE="" DIFF_TEXT="" COMMIT="" TAG_TYPE="" NW_VER="" EXTRA=""
    BUILT_HASH="N/A" TEXT_DIFF="" C11_NOTE="not run" C11_FAIL=0 BL_NOTE="not made" CHECKSUM_NOTE=""
    mkdir -p "$W/out" "$W/src" "$W/official" "$W/build" "$W/ours"

    ws_section "Image"
    ws_ctr pull "$NODE_IMAGE" > "$W/out/pull.log" 2>&1 || ws_no_verdict "could not pull $NODE_IMAGE. See $W/out/pull.log"
    node_sh 'for t in git tar unzip curl; do command -v $t > /dev/null || { echo "no $t" >&2; exit 1; }; done
        echo "node $(node --version), npm $(npm --version), $(tar --version | head -1)"' \
        || ws_no_verdict "the node image lacks a tool this script or build.mjs needs"
    phase_done "image"

    # ---- Official file, checked against the release's checksums.txt ----
    ws_section "Official release"
    local rel="https://github.com/${GH_REPO}/releases/download/v${APP_VERSION}"
    if [[ -n "$BINARY_PATH" ]]; then
        cp "$BINARY_PATH" "$W/official/$ASSET"
        echo "Using provided file: $BINARY_PATH"
    else
        ws_fetch "$rel/$ASSET" "$W/official/$ASSET"
        echo "Downloaded $ASSET"
    fi
    APP_HASH="$(ws_sha256 "$W/official/$ASSET")"
    ws_fetch "$rel/checksums.txt" "$W/official/checksums.txt"
    local want
    want="$(awk -v n="$ASSET" '$2 == n || $2 == "*" n {print $1; exit}' "$W/official/checksums.txt")"
    [[ -n "$want" ]] || ws_no_verdict "the release's checksums.txt lists no ${ASSET}"
    [[ "$want" == "$APP_HASH" ]] || ws_no_verdict "${ASSET} is ${APP_HASH}, but the release's checksums.txt says ${want}"
    CHECKSUM_NOTE="matches the release's checksums.txt (sha256 list, unsigned)"
    ws_ok "${ASSET} ${APP_HASH}: ${CHECKSUM_NOTE}"
    phase_done "official release"

    ws_section "Source"
    ws_git_checkout "$NODE_IMAGE" "https://github.com/${GH_REPO}.git" "v${APP_VERSION}" "$W/src/freewallet"
    COMMIT="$WS_COMMIT" TAG_TYPE="$WS_TAG_TYPE"
    [[ -z "$PIN_COMMIT" || "$COMMIT" == "$PIN_COMMIT" ]] || ws_no_verdict "tag v${APP_VERSION} is now ${COMMIT}, not the pinned ${PIN_COMMIT}"
    S="$W/src/freewallet"
    [[ -f "$S/release/build.mjs" && -f "$S/package-lock.json" ]] \
        || ws_no_verdict "tag v${APP_VERSION} has no release/build.mjs or no package-lock.json: this script does not know how it was built"
    NW_VER="$(grep -o -- '--nw [0-9][0-9.]*' "$S/release/README.md" 2>/dev/null | head -1 | cut -d' ' -f2 || true)"
    [[ -n "$NW_VER" ]] || ws_no_verdict "release/README.md at v${APP_VERSION} names no --nw version"
    [[ -z "$PIN_NW" || "$NW_VER" == "$PIN_NW" ]] || ws_no_verdict "release/README.md names NW.js ${NW_VER}, not the pinned ${PIN_NW}"
    echo "NW.js ${NW_VER} (release/README.md)"
    phase_done "source"

    run_build
    if [[ "$VERDICT" != ftbfs ]]; then
        run_c11
        compare
    fi

    # ---- build-lock.json (GitLab #1000); never changes the verdict ----
    # npm ci ran in build.mjs's own install folder; its node_modules (and .package-lock.json) is
    # mounted read-only where the checkout's would be, so ws-buildlock finds it.
    if [[ "$VERDICT" != ftbfs ]]; then
        ws_section "Build record (ws-buildlock; verdict unaffected)"
        mkdir -p "$S/node_modules"
        if node_sh 'curl -fsSL --max-time 60 -o /w/out/ws-buildlock.sh "$1"' \
            "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
            && [[ "$(ws_sha256 "$W/out/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]] \
            && ws_ctr run --rm --user 0:0 -e HOME=/tmp -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*' -v "$W:/w" -v "$W/build/npm-install/node_modules:/w/src/freewallet/node_modules:ro" \
                -w /w --entrypoint bash "$NODE_IMAGE" /w/out/ws-buildlock.sh --out /w/bl-staging --src /w/src/freewallet \
                --app-id "$APP_ID" --version "$APP_VERSION" --platform linux --commit "$COMMIT" < /dev/null > "$W/out/build-lock.log" 2>&1 \
            && grep -q "\"commit\":\"${COMMIT}\"" "$W/bl-staging/build-lock.json" 2>/dev/null; then
            mv -T "$W/bl-staging" "$W/build-lock"
            BL_NOTE="build-lock/build-lock.json, sha256 $(ws_sha256 "$W/build-lock/build-lock.json"), npm rows: $(grep -o '"ecosystem":"npm"' "$W/build-lock/build-lock.json" | wc -l || true)"
            ws_ok "$BL_NOTE"
        else ws_warn "No usable build-lock.json; see $W/out/build-lock.log"; fi
    fi
    report
}

# ---- Upstream's release/build.mjs, unchanged, linux-x64 only ----
run_build() {
    ws_section "Build (release/build.mjs, NW.js ${NW_VER}, linux-x64)"
    cat > "$W/out/app-build.sh" <<EOD
set -eu
export HOME=/tmp/home && mkdir -p "\$HOME"
echo "node \$(node --version), npm \$(npm --version)"
cd "${APP_DIR}"
node release/build.mjs --app-dir "${APP_DIR}" --out /build --nw "${NW_VER}" --platforms linux-x64
EOD
    local rc=0
    ws_ctr run --rm --user 0:0 -v "$S:${APP_DIR}" -v "$W/build:/build" -v "$W/out/app-build.sh:/app-build.sh:ro" \
        --entrypoint sh "$NODE_IMAGE" /app-build.sh < /dev/null 2>&1 | tee "$W/out/build-app.log" || rc="${PIPESTATUS[0]}"
    if [[ "$rc" != 0 ]]; then
        die_build "release/build.mjs" "$W/out/build-app.log" "$rc"
        phase_done "build"
        return
    fi
    [[ -f "$W/build/FreeWallet/linux-x64/$ASSET" ]] || ws_no_verdict "build.mjs succeeded but made no FreeWallet/linux-x64/${ASSET}"
    cp "$W/build/FreeWallet/linux-x64/$ASSET" "$W/ours/$ASSET"
    BUILT_HASH="$(ws_sha256 "$W/ours/$ASSET")"
    phase_done "build"
}

# ---- C11: js/bitcoinjs6.min.js is committed; upstream's own recipe rebuilds and compares it ----
run_c11() {
    ws_section "C11: rebuild js/bitcoinjs6.min.js (vendor-src/build.cjs --verify)"
    if [[ ! -f "$S/vendor-src/build.cjs" ]]; then
        C11_NOTE="no vendor-src/build.cjs at this tag: js/bitcoinjs6.min.js not rebuilt"
        ws_warn "$C11_NOTE"
        return
    fi
    # On a copy: its npm ci must not leave browserify and terser in the checkout ws-buildlock reads.
    local rc=0
    mkdir -p "$W/c11/js"
    cp -a "$S/vendor-src" "$W/c11/vendor-src"
    cp -a "$S/js/bitcoinjs6.min.js" "$W/c11/js/"
    ws_ctr run --rm --user 0:0 -e HOME=/tmp -v "$W/c11:/c11" -w /c11/vendor-src --entrypoint sh "$NODE_IMAGE" \
        -c 'npm ci && node build.cjs --verify' < /dev/null > "$W/out/c11-bitcoinjs6.log" 2>&1 || rc=$?
    local line; line="$(grep -E '^(MATCH|MISMATCH) ' "$W/out/c11-bitcoinjs6.log" | tail -1 || true)"
    echo "${line:-no MATCH/MISMATCH line}"
    if [[ "$rc" == 0 && "$line" == MATCH* ]]; then
        C11_NOTE="js/bitcoinjs6.min.js rebuilt by vendor-src/build.cjs: identical to the committed file (${line#* js/bitcoinjs6.min.js })"
    elif [[ "$line" == MISMATCH* ]]; then
        C11_NOTE="js/bitcoinjs6.min.js rebuilt by vendor-src/build.cjs DIFFERS from the committed file (${line#* js/bitcoinjs6.min.js })"
        C11_FAIL=1
    else
        # Network, engine and resource failures: no verdict. Anything else: the bundle could not be rebuilt.
        die_build "vendor-src/build.cjs (js/bitcoinjs6.min.js)" "$W/out/c11-bitcoinjs6.log" "$rc"
        VERDICT="" C11_FAIL=1
        C11_NOTE="js/bitcoinjs6.min.js could NOT be rebuilt by vendor-src/build.cjs (${FAIL_LINE:-exit ${rc}}); see out/c11-bitcoinjs6.log"
    fi
    ws_info "$C11_NOTE"
    phase_done "c11"
}

# ---- Verdict: the tarball, byte for byte. Everything below it is evidence. ----
compare() {
    ws_section "Compare the tarballs"
    echo "Official ${APP_HASH}"
    echo "Ours     ${BUILT_HASH}"
    if [[ "$BUILT_HASH" == "$APP_HASH" ]]; then
        if [[ "$C11_FAIL" == 1 ]]; then
            VERDICT=not_reproducible DIFF_TEXT="Tarballs identical, but C11: ${C11_NOTE}"
        else
            VERDICT=reproducible DIFF_TEXT="(none: our ${ASSET} is the official file, byte for byte)"
        fi
        phase_done "compare"
        return
    fi
    VERDICT=not_reproducible
    local o
    for o in official ours; do
        mkdir -p "$W/cmp-$o"
        node_sh 'tar --no-same-owner -xzf "$1" -C "$2" && tar -tvzf "$1" --numeric-owner --full-time > "$3"' \
            "/w/$o/$ASSET" "/w/cmp-$o" "/w/out/tar-$o.txt" 2> "$W/out/tar-$o.err" || ws_no_verdict "could not unpack the $o tarball. See $W/out/tar-$o.err"
        node_sh "$MANIFEST_SH" "/w/cmp-$o" > "$W/out/manifest-$o.txt" || ws_no_verdict "could not list the $o tarball"
    done
    diff "$W/out/manifest-official.txt" "$W/out/manifest-ours.txt" | grep '^[<>]' > "$W/out/diff-manifest.txt" || true
    N_DIFF="$(grep -c '^[<>]' "$W/out/diff-manifest.txt" || true)"
    N_HASH="$(grep -c '^[<>] h ' "$W/out/diff-manifest.txt" || true)"
    # Archive metadata, evidence only: owners, dates and entry order as each tarball stores them.
    local own_o own_b dates order
    own_o="$(awk '{print $2}' "$W/out/tar-official.txt" | sort -u | tr '\n' ' ')"
    own_b="$(awk '{print $2}' "$W/out/tar-ours.txt" | sort -u | tr '\n' ' ')"
    dates="official $(awk '{print $4}' "$W/out/tar-official.txt" | sort -u | tr '\n' ' ')/ ours $(awk '{print $4}' "$W/out/tar-ours.txt" | sort -u | tr '\n' ' ')"
    order=same
    cmp -s <(awk '{print $NF}' "$W/out/tar-official.txt") <(awk '{print $NF}' "$W/out/tar-ours.txt") || order=different
    {
        echo "archive: owners official ${own_o}/ ours ${own_b}"
        echo "archive: dates ${dates}"
        echo "archive: entry order ${order}; entries official $(wc -l < "$W/out/tar-official.txt"), ours $(wc -l < "$W/out/tar-ours.txt")"
        cat "$W/out/diff-manifest.txt"
    } > "$W/out/diff-all.txt"
    if [[ "$N_DIFF" == 0 ]]; then
        EXTRA="Evidence: every unpacked entry matches (type, mode, link, sha256); only the archive differs (owners, dates, order or compression)."
    else
        EXTRA="Evidence: ${N_DIFF} manifest lines differ (type, mode, link or sha256), ${N_HASH} of them file contents. List: out/diff-manifest.txt"
    fi
    EXTRA+=$'\n'"Archive: owners official ${own_o}vs ours ${own_b}; entry order ${order}."
    [[ "$C11_FAIL" != 1 ]] || EXTRA+=$'\n'"C11: ${C11_NOTE}"
    DIFF_TEXT="$(ws_diff_preview "$W/out/diff-all.txt")"
    text_diffs || ws_warn "could not write every text diff (evidence only); see $W/out/textdiff"
    phase_done "compare"
}

# Evidence only, never the verdict: for each differing file in both trees that is text and at most
# 64 KB, diff -u into out/textdiff/; up to 10 changed lines for the report. The official file is
# untrusted: control characters are escaped (cat -v) before anything is printed.
text_diffs() {
    local f n=0 d
    mkdir -p "$W/out/textdiff"
    while IFS= read -r f; do
        [[ -f "$W/cmp-official/$f" && -f "$W/cmp-ours/$f" ]] || continue
        [[ "$(stat -c %s "$W/cmp-official/$f")" -le 65536 && "$(stat -c %s "$W/cmp-ours/$f")" -le 65536 ]] || continue
        grep -Iq . "$W/cmp-official/$f" && grep -Iq . "$W/cmp-ours/$f" || continue
        n=$((n + 1)) d="$W/out/textdiff/$(printf '%s' "$f" | tr -c 'A-Za-z0-9._-' '_').diff"
        diff -u --label "official/$f" --label "ours/$f" "$W/cmp-official/$f" "$W/cmp-ours/$f" > "$d" || [[ $? == 1 ]] || return 1
        TEXT_DIFF+="${f} (full diff: ${d}):"$'\n'"$(grep -E '^[-+]' "$d" | grep -vE '^(---|\+\+\+) ' | head -n 10)"$'\n'
    done < <(sed -n 's/^[<>] h [0-9a-f]\{64\}  \.\///p' "$W/out/diff-manifest.txt" | LC_ALL=C sort -u)
    # About 10 changed lines in all; every file's full diff stays in out/textdiff.
    [[ "$(printf '%s' "$TEXT_DIFF" | wc -l)" -le 12 ]] || TEXT_DIFF="$(printf '%s' "$TEXT_DIFF" | head -n 12)"$'\n'"(more: $W/out/textdiff)"
    TEXT_DIFF="$(printf '%s' "$TEXT_DIFF" | cat -v)"
    [[ "$n" -gt 0 ]] || TEXT_DIFF="(no differing text file of 64 KB or less)"
}

report() {
    local notes
    [[ "$VERDICT" != ftbfs ]] || DIFF_TEXT="${FAIL_STEP} failed: ${FAIL_LINE:-see the log}"
    notes="FreeWallet Desktop ${APP_VERSION} ${ASSET}, tag v${APP_VERSION} (${COMMIT}), built with upstream's release/build.mjs (NW.js ${NW_VER}, linux-x64) and npm ci from the committed package-lock.json, in ${NODE_NAME}, digest-pinned (upstream names no Node version; npm 10 matches the official node_modules).
Official ${APP_HASH}; ${CHECKSUM_NOTE}.
Verdict: the official tarball against ours, byte for byte (ours: ${BUILT_HASH}). Unpacked files and archive metadata are evidence only.
C11: ${C11_NOTE}."
    [[ -z "$EXTRA" ]] || notes+=$'\n'"${EXTRA}"
    [[ "$VERDICT" != ftbfs ]] || notes+=$'\n'"${DIFF_TEXT}"
    echo
    ws_results_block "$APP_ID" "N/A" "$APP_VERSION" "N/A" "$VERDICT" "$APP_HASH" "$COMMIT" "$DIFF_TEXT"
    echo
    echo "----- Hashes -----"
    echo "appHash is the sha256 of ${ASSET} as published: use this one."
    echo "Ours (never publish): ${BUILT_HASH}"
    echo "C11: ${C11_NOTE}"
    [[ -z "$EXTRA" ]] || printf '%s\n' "$EXTRA"
    if [[ -n "$TEXT_DIFF" ]]; then echo "----- Changed text files (evidence; control characters escaped) -----"; printf '%s\n' "$TEXT_DIFF"; fi
    echo "----- Source and image -----"
    echo "v${APP_VERSION} ${COMMIT} (${TAG_TYPE:-n/a}); tag and commit signatures: not checked against a key."
    echo "Image: ${NODE_IMAGE} (${NODE_NAME})"
    echo "Build record: ${BL_NOTE}"
    echo "----- Phase times -----"
    printf '%s' "$PHASE_TIMES"
    echo "Logs and lists: $W/out"
    ws_write_yaml "$VERDICT" "$notes" "$APP_HASH"
    [[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
    exit "$WS_EXIT_OK"
}

main "$@"
