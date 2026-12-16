#!/bin/bash
#
# nunchukdesktop_build.sh - Nunchuk Desktop (Linux AppImage) Reproducible Build Verifier
# Version: v0.2.3
# Last modified by: Danny Garcia, Carol (Buzz), Claude Code
# Last modified on: 2026-12-16
# Organization: WalletScrutiny.com
# Project: https://github.com/nunchuk-io/nunchuk-desktop
# LICENSE: MIT License
#
# TECHNICAL DISCLAIMER: provided for reproducible build verification only, without warranty of
# security, functionality or fitness for any purpose. Users assume all risks of running it.
# LEGAL DISCLAIMER: an independent verification tool, not affiliated with or endorsed by Nunchuk.
# All trademarks belong to their respective owners.
#
# Steps: 1. official AppImage (--binary, or the GitHub release), checked against the SHA256SUMS
# signed by the pinned release key; 2. clone the tag in a container, HEAD checked against the tag;
# 3. build upstream's reproducible-builds/Dockerfile.linux (2.9.1+) and run its build_linux.sh in
# it. The recipe pins its own base image, apt snapshot, toolchain and HWI download. Changed only
# where it can no longer build as written: live security-pool URLs move to the same path in its
# apt snapshot, and on podman < 5 each ADD --checksum becomes a COPY of the same checked bytes;
# 4. compare the whole AppImage byte for byte. The unpacked-tree diff is evidence only.
# For 2.6.6 and 2.9.0 (ZIP releases) use v0.1.16.
#
# Shared steps come from ws-rb-core 1.1.0, pinned by sha256. Usage: --help.
#

set -euo pipefail

SCRIPT_VERSION="v0.2.3"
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

APP_ID="nunchuk"
APP_NAME="Nunchuk Desktop"
GH_REPO="nunchuk-io/nunchuk-desktop"
MIN_VERSION="2.9.1"

APP_VERSION=""
APP_ARCH="x86_64-linux-gnu"
APP_TYPE="appimage"
BINARY_PATH=""
# Image build command: `podman build` (buildah) or `docker buildx build --load`. Both set TARGETARCH
# from --platform and support ADD --checksum, which upstream's Dockerfile needs; legacy `docker build` does not.
BUILD_CMD=()
# Digest-pinned git image: clones and resolves the tag inside a container.
GIT_IMAGE="${GIT_IMAGE:-docker.io/alpine/git@sha256:6f8eae2205a85c51106a9650e574a37fb1d5e4f645e5f6ea57cb57b9462cd4cf}"
WORK_DIR=""
IMAGE_NAME=""
# --user for tool containers under rootful engines (rootless: container root is the caller).
TOOLS_USER=()
ROOTLESS=false
# apt repeats this line millions of times while snapshot.ubuntu.com fails; dropped from the log.
APT_NOISE="Tried to start delayed item"
# A host problem, not a failed build: a build_linux.sh log with one of these is no verdict.
NET_ERR='No space left on device|Cannot allocate memory|[Oo]ut of memory|signal: killed|Killed signal terminated|terminated with signal 9|compiler error: Killed|virtual memory exhausted|exit (code|status):? 137|Temporary failure|Could not resolve|Connection (timed out|refused|reset)|Network is unreachable|No route to host|Failed to fetch|Unable to connect|TLS handshake|i/o timeout|error pulling image|initializing source|manifest unknown|curl: \([0-9]+\)|wget: (bad address|server returned error|download timed out|can.t connect)|invalid response status [0-9]{3}|no such host|dial tcp|failed to do request|ConnectionError|ReadTimeout|MaxRetryError|ArchiveDownloadError|(^|[[:space:]])[45][0-9]{2}[[:space:]]+(Not Found|Forbidden|Too Many Requests|Service Unavailable|Bad Gateway|Gateway Time-?out|Internal Server Error)'
ADD_CHECKSUM_FALLBACK=false
ADD_REWRITES=""
SNAPSHOT_REWRITES=""
DIFF_FILE=""
DIFF_COUNT=""
HWI_NOTE="The bundled hwi is upstream's prebuilt HWI download (pinned by sha256 in hwi.lock.env), not rebuilt from source and not verified separately here."

# Pins read from upstream's recipe at the tag; reported, never overridden.
UPSTREAM_DOCKERFILE_SHA256=""
PIN_BASE_IMAGE=""
PIN_UBUNTU_SNAPSHOT=""
PIN_HWI_VERSION=""
PIN_HWI_COMMIT=""
PIN_HWI_SHA256=""
PIN_HWI_SOURCE=""
BUNDLED_HWI_SHA256=""

# Pinned release-key fingerprint: a good signature from any other key is not a pass.
NUNCHUK_RELEASE_KEY_FPR="8C8ECD3F660CA53CD878792A6E38A462ED2EF525"
SIG_MANIFEST_STATUS="[WARNING] Manifest signature not checked"
SIG_DIGEST_STATUS="[WARNING] Digest not checked against a signed manifest"
SIG_KEY_USED=""
SIG_TAG_TYPE="unknown"
RESOLVED_COMMIT="unknown"
SIG_TAG_STATUS="[WARNING] Tag signature not checked by this script"
SIG_WARNINGS=""
PROVENANCE_FATAL=""
SIG_NOTE=""

# The released AppImage is both the distributed file and the compared payload.
OFFICIAL_ARTIFACT_NAME=""
OFFICIAL_ARTIFACT_SHA256=""
BUILT_ARTIFACT_SHA256=""

# The source itself failed to build: ftbfs. Everything else is ws_no_verdict (no YAML).
die_build() { ws_error "$1"; ws_write_yaml ftbfs "$1. $(comparison_context_note)"; exit "$WS_EXIT_FAIL"; }

# build_linux.sh failed: no verdict if its log shows a host problem, else ftbfs.
build_failed() {
    local log="$1" what="$2" hits
    hits="$(grep -cE "$NET_ERR" "$log" 2>/dev/null || true)"
    if [[ "${hits:-0}" -gt 0 ]]; then
        ws_warn "Network or host errors in ${log##*/}:"; grep -E "$NET_ERR" "$log" | tail -n 3 || true
        ws_no_verdict "${what}: ${hits} network or host error lines in ${log##*/} (a download or the host failed, not the source build)"
    fi
    die_build "$what"
}

# Run a tool from the pinned git image (BusyBox wget/cmp/od, GnuPG) against WORK_DIR at /w.
tools_c() {
    local tool="$1"; shift
    ws_ctr run --rm "${TOOLS_USER[@]}" -e GITHUB_TOKEN -v "${WORK_DIR}:/w" -w /w \
        --entrypoint "$tool" "$GIT_IMAGE" "$@"
}

# --no-autostart: the image has no gpg-agent, and without it --import exits 2 on a fresh homedir.
gpg_c() { tools_c gpg --homedir /w/gnupg --no-autostart "$@"; }

# Download into WORK_DIR. GitHub hosts: token first, then anonymous (an expired ABS token makes
# GitHub answer 404). Any other host never sees the token.
gh_wget() {
    local rel="${1#"${WORK_DIR}"/}" url="$2"
    case "$url" in
        https://github.com/*|https://raw.githubusercontent.com/*|https://api.github.com/*) ;;
        *) GITHUB_TOKEN="" tools_c wget -q -O "$rel" "$url" 2>/dev/null; return ;;
    esac
    # shellcheck disable=SC2016
    tools_c sh -c 'if [ -n "${GITHUB_TOKEN:-}" ]; then
            wget -q --header="Authorization: token ${GITHUB_TOKEN}" -O "$1" "$2" 2>/dev/null && exit 0
            echo "[WARN] Token download failed, retrying anonymously: $2"
        fi
        wget -q -O "$1" "$2" 2>/dev/null' sh "$rel" "$url"
}

comparison_context_note() {
    printf '%s' "Built with upstream reproducible-builds/Dockerfile.linux (sha256 ${UPSTREAM_DOCKERFILE_SHA256:-N/A}, ${ADD_REWRITES:+ADD->COPY rewrite below, otherwise }${SNAPSHOT_REWRITES:+security pool URLs moved to the snapshot below, otherwise }unmodified) and build_linux.sh at tag ${APP_VERSION}, commit ${RESOLVED_COMMIT}. Upstream pins: base ${PIN_BASE_IMAGE:-N/A}, apt snapshot ${PIN_UBUNTU_SNAPSHOT:-N/A}, prebuilt HWI ${PIN_HWI_VERSION:-N/A} (source commit ${PIN_HWI_COMMIT:-N/A}, archive sha256 ${PIN_HWI_SHA256:-N/A})${BUNDLED_HWI_SHA256:+, bundled hwi sha256 ${BUNDLED_HWI_SHA256}}.${ADD_REWRITES:+ Builder lacks ADD --checksum, so these ADDs became COPY of the same checksum-verified bytes: ${ADD_REWRITES}.}${SNAPSHOT_REWRITES:+ Upstream fetches these from the live security.ubuntu.com pool, which drops superseded versions; fetched from the same pool path in its apt snapshot instead: ${SNAPSHOT_REWRITES}.} ${HWI_NOTE}${SIG_NOTE}"
}

# Engine from ws-rb-core; the image builder must support TARGETARCH and ADD --checksum.
detect_builder() {
    ws_engine
    if [[ "$WS_ENGINE" == podman ]]; then
        BUILD_CMD=(ws_ctr build --format docker)
    else
        ws_ctr buildx version >/dev/null 2>&1 \
            || ws_no_verdict "docker found but buildx is missing; upstream's Dockerfile needs BuildKit (TARGETARCH, ADD --checksum). Install docker-buildx or podman."
        BUILD_CMD=(ws_ctr buildx build --load)
    fi
    if is_rootless; then ROOTLESS=true; else TOOLS_USER=(--user "$(id -u):$(id -g)"); fi
    WS_CHOWN_IMAGE="$GIT_IMAGE"
    ws_info "Image builds with: ${WS_ENGINE} ${BUILD_CMD[*]:1}"
}

parse_args() {
    if [[ $# -eq 0 ]]; then
        echo "Usage: $0 --version VERSION [--binary FILE|DIR] [--arch ARCH] [--type TYPE]"
        echo "Run $0 --help for details"
        exit "$WS_EXIT_INVALID"
    fi
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --version) ws_require_value "$1" "${2:-}"; APP_VERSION="$2"; shift 2 ;;
            --binary)  ws_require_value "$1" "${2:-}"; BINARY_PATH="$2"; shift 2 ;;
            --arch)    ws_require_value "$1" "${2:-}"; APP_ARCH="$2"; shift 2 ;;
            --type)    ws_require_value "$1" "${2:-}"; APP_TYPE="$2"; shift 2 ;;
            --apk)
                # Android alias accepted for ABS compatibility; not applicable here
                if [[ $# -ge 2 && "${2:-}" != --* ]]; then shift 2; else shift; fi
                ws_warn "--apk is not applicable for desktop builds (ignored)" ;;
            --help) show_help; exit 0 ;;
            *) ws_unknown_arg "$@"; shift "$WS_SHIFT" ;;
        esac
    done
    [[ -n "$APP_VERSION" ]] || ws_invalid "--version is required"
    # Same tag shape upstream's build_linux.sh accepts.
    [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z]+)*$ ]] \
        || ws_invalid "Invalid --version '${APP_VERSION}' (expected e.g. 2.9.1, no v prefix)"
    [[ "$APP_ARCH" == "x86_64-linux-gnu" ]] \
        || ws_invalid "Unsupported --arch '${APP_ARCH}'; only x86_64-linux-gnu is implemented"
    [[ "$APP_TYPE" == "appimage" ]] \
        || ws_invalid "Unsupported --type '${APP_TYPE}'; only appimage is implemented"
    # 2.9.1 is the first release with a pinned recipe and a bare AppImage asset.
    [[ "$(printf '%s\n' "$MIN_VERSION" "$APP_VERSION" | sort -V | head -1)" == "$MIN_VERSION" ]] \
        || ws_invalid "Version ${APP_VERSION} predates ${MIN_VERSION}; use nunchukdesktop-v0.1.16_build.sh for 2.6.6 and 2.9.0"
    if [[ -n "$BINARY_PATH" ]]; then
        [[ -e "$BINARY_PATH" ]] || ws_invalid "--binary path does not exist: $BINARY_PATH"
        BINARY_PATH="$(realpath "$BINARY_PATH")"
        # A folder (ABS passes one for a file set) must hold exactly one AppImage.
        if [[ -d "$BINARY_PATH" ]]; then
            local m=()
            shopt -s nullglob; m=("$BINARY_PATH"/*.AppImage); shopt -u nullglob
            [[ ${#m[@]} -eq 1 ]] || ws_invalid "--binary directory needs exactly one *.AppImage file (found ${#m[@]})"
            BINARY_PATH="${m[0]}"
        fi
        # Type 2 AppImage: ELF, with "AI" 0x02 at offset 8.
        [[ "$(head -c 11 "$BINARY_PATH" | od -An -tx1 | tr -d ' \n')" == 7f454c46????????414902 ]] \
            || ws_invalid "--binary is not a type 2 AppImage: $BINARY_PATH"
    fi
}

show_help() {
    cat << 'EOF'
nunchukdesktop_build.sh - Nunchuk Desktop Reproducible Build Verification

USAGE:
  nunchukdesktop_build.sh --version VERSION [OPTIONS]

REQUIRED:
  --version VERSION    App version without v prefix, 2.9.1 or later (e.g. 2.9.1)

OPTIONAL:
  --binary FILE|DIR    Official release AppImage, or a folder holding it (skip the download)
  --arch ARCH          x86_64-linux-gnu (default, only supported value)
  --type TYPE          appimage (default, only supported value)

OPTIONAL ENVIRONMENT:
  GITHUB_TOKEN          Used for GitHub downloads, to avoid rate limiting
  SNAPSHOT_WAIT_MIN     Minutes to wait for snapshot.ubuntu.com before giving up (default 120)

REQUIREMENTS:
  podman, or docker with buildx; nothing else (tools run in containers).
  Run as a normal user, not root.

EXAMPLES:
  nunchukdesktop_build.sh --version 2.9.1
  nunchukdesktop_build.sh --version 2.9.1 --binary ~/Downloads/nunchuk-linux-v2.9.1-x86_64.AppImage

EXIT CODES:
  0    Identical (rebuilt AppImage byte-for-byte equal to the released AppImage)
  1    Differences found, the source failed to build, or a failure with no verdict
       (container engine, network, mirrors, a file that fails its signed checksum)
  2    Invalid parameters, or ws-rb-core could not be loaded
  130  Interrupted (no verdict)
  A YAML is written only for a verdict: reproducible, not_reproducible, or ftbfs when the
  source itself fails to build.

OUTPUT:
  COMPARISON_RESULTS.yaml  (in same directory as this script)
  $WORK_DIR/built.AppImage  (the rebuilt artifact)

For 2.6.6 and 2.9.0 (released as ZIPs) use nunchukdesktop-v0.1.16_build.sh.
EOF
}

# Run first by ws_on_exit: drop this run's images, hand the workspace back.
ws_cleanup_hook() {
    [[ -z "$IMAGE_NAME" ]] || ws_ctr rmi "$IMAGE_NAME" "${IMAGE_NAME}-preflight" > /dev/null 2>&1 || true
    [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] || return 0
    hand_back
    chmod -R u+rwX "$WORK_DIR" > /dev/null 2>&1 || true
}

add_sig_warning() {
    SIG_WARNINGS="${SIG_WARNINGS}
- $1"
}

# A provenance check that could not be performed. Never fatal.
sig_skip() {
    SIG_MANIFEST_STATUS="[WARNING] $1"
    SIG_NOTE=" Warning: the official file was not checked against upstream's signed SHA256SUMS ($1)."
    add_sig_warning "$2"
    ws_warn "$1 (verdict unaffected)"
}

# Verify the SHA256SUMS signature, then cross-check our digest against it.
verify_official_signature() {
    local sums_url="https://github.com/${GH_REPO}/releases/download/${APP_VERSION}/SHA256SUMS"
    local sums="${WORK_DIR}/SHA256SUMS"
    local asc="${WORK_DIR}/SHA256SUMS.asc"

    echo ""
    ws_info "Verifying release manifest signature (gpg in a container)..."

    if ! gh_wget "$sums" "$sums_url"; then
        sig_skip "SHA256SUMS could not be fetched for ${APP_VERSION} (download failed, or not published)" \
                 "No SHA256SUMS could be fetched for ${APP_VERSION}: the official file was not checked against upstream's signed checksum."
        return 0
    fi
    if ! gh_wget "$asc" "${sums_url}.asc"; then
        sig_skip "SHA256SUMS.asc could not be fetched for ${APP_VERSION} (download failed, or not published)" \
                 "SHA256SUMS was fetched but SHA256SUMS.asc was not; its signature was not checked."
        check_digest_against_manifest "$sums" "unsigned"
        return 0
    fi

    # Throwaway keyring: a locally trusted key must not silently make this pass.
    local gnupg_home="${WORK_DIR}/gnupg"
    mkdir -p "$gnupg_home"; chmod 700 "$gnupg_home"

    # Plain HTTPS from keyserver.ubuntu.com (no dirmngr; keys.openpgp.org strips user IDs).
    local imported=false fprs=""
    local keyfile="${WORK_DIR}/release-key.asc"
    local src="https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x${NUNCHUK_RELEASE_KEY_FPR}"
    if tools_c wget -q -T 60 -O release-key.asc "$src" 2>/dev/null \
            && grep -q "BEGIN PGP PUBLIC KEY BLOCK" "$keyfile" 2>/dev/null \
            && gpg_c --batch --quiet --import /w/release-key.asc >/dev/null 2>&1 \
            && fprs="$(gpg_c --batch --with-colons --fingerprint 2>/dev/null)" \
            && grep -q "^fpr:::::::::${NUNCHUK_RELEASE_KEY_FPR}:" <<<"$fprs"; then
        imported=true
        ws_ok "Release key ${NUNCHUK_RELEASE_KEY_FPR} imported"
    fi
    if [[ "$imported" != true ]]; then
        sig_skip "Release key ${NUNCHUK_RELEASE_KEY_FPR} could not be retrieved" \
                 "The pinned release key could not be fetched (offline or blocked); signature not verified."
        check_digest_against_manifest "$sums" "unverified"
        return 0
    fi

    # Clearsigned through 2.6.6, detached from 2.9.0: decide by the armor header, not by trying
    # --decrypt first (on a detached .asc it verifies the neighbouring file and still says GOODSIG).
    local gpg_out="" gpg_rc=0 sig_form="detached"
    local verified_manifest="${WORK_DIR}/SHA256SUMS.verified"

    if grep -q "^-----BEGIN PGP SIGNED MESSAGE-----" "$asc"; then
        sig_form="clearsigned"
        gpg_out="$(gpg_c --batch --yes --status-fd 1 --output /w/SHA256SUMS.verified \
                      --decrypt /w/SHA256SUMS.asc 2>/dev/null)" || gpg_rc=$?
    else
        gpg_out="$(gpg_c --batch --status-fd 1 \
                      --verify /w/SHA256SUMS.asc /w/SHA256SUMS 2>/dev/null)" || gpg_rc=$?
        cp "$sums" "$verified_manifest" 2>/dev/null || true
    fi

    # Require VALIDSIG on the pinned key (signing subkey or primary).
    local sig_key="" pri_key="" vline
    vline="$(grep -m1 "^\[GNUPG:\] VALIDSIG " <<<"$gpg_out" || true)"
    if [[ -n "$vline" ]]; then
        sig_key="$(awk '{print $3}' <<<"$vline")"
        pri_key="$(awk '{print $NF}' <<<"$vline")"
    fi

    if [[ $gpg_rc -eq 0 ]] && grep -q "^\[GNUPG:\] GOODSIG " <<<"$gpg_out" \
            && { [[ "$sig_key" == "$NUNCHUK_RELEASE_KEY_FPR" ]] || [[ "$pri_key" == "$NUNCHUK_RELEASE_KEY_FPR" ]]; }; then
        SIG_MANIFEST_STATUS="[OK] Good ${sig_form} signature on SHA256SUMS from pinned key ${NUNCHUK_RELEASE_KEY_FPR}"
        if [[ -n "$sig_key" && "$sig_key" != "$NUNCHUK_RELEASE_KEY_FPR" ]]; then
            SIG_KEY_USED="Manifest signed with: subkey ${sig_key} of pinned primary ${NUNCHUK_RELEASE_KEY_FPR}"
        else
            SIG_KEY_USED="Manifest signed with: ${NUNCHUK_RELEASE_KEY_FPR}"
        fi
        ws_ok "Good ${sig_form} signature on SHA256SUMS from the pinned release key"
        check_digest_against_manifest "$verified_manifest" "signed"
    elif grep -q "^\[GNUPG:\] GOODSIG " <<<"$gpg_out"; then
        SIG_MANIFEST_STATUS="[WARNING] SHA256SUMS signed by ${sig_key:-an unexpected key}, not the pinned ${NUNCHUK_RELEASE_KEY_FPR}"
        SIG_KEY_USED="Manifest signed with: ${sig_key:-unknown}"
        add_sig_warning "The manifest is signed by a key other than the pinned fingerprint. Treat the key as rotated or the artifact as suspect until upstream confirms which."
        ws_warn "Manifest signed by an unexpected key: ${sig_key:-unknown}"
        check_digest_against_manifest "$verified_manifest" "unverified"
    elif grep -q "^\[GNUPG:\] ERRSIG " <<<"$gpg_out"; then
        # Signer not in the throwaway keyring: ERRSIG has the key id in field 3, fingerprint last.
        local eline unk
        eline="$(grep -m1 "^\[GNUPG:\] ERRSIG " <<<"$gpg_out")"
        unk="$(awk '{print $NF}' <<<"$eline")"
        [[ "$unk" =~ ^[0-9A-Fa-f]{40}$ ]] || unk="$(awk '{print $3}' <<<"$eline")"
        SIG_MANIFEST_STATUS="[WARNING] SHA256SUMS ${sig_form} signature is from unknown key ${unk}, not the pinned ${NUNCHUK_RELEASE_KEY_FPR}"
        SIG_KEY_USED="Manifest signed with: ${unk} (not in keyring; signature could not be verified)"
        add_sig_warning "The manifest is signed by key ${unk}, which is not the pinned release key and could not be fetched. Treat the key as rotated or the artifact as suspect until upstream publishes the new key."
        ws_warn "SHA256SUMS signed by unknown key ${unk}; the pinned key did not sign it"
        check_digest_against_manifest "$sums" "unverified"
    else
        SIG_MANIFEST_STATUS="[WARNING] No valid signature on SHA256SUMS"
        add_sig_warning "gpg reported no valid signature over the release manifest."
        ws_warn "No valid signature on SHA256SUMS"
        check_digest_against_manifest "$sums" "unverified"
    fi

    # Any clearsigned run, whoever signed: flag a split between unsigned asset and signed payload.
    if [[ "$sig_form" == "clearsigned" && -s "$verified_manifest" ]] \
            && [[ "$(ws_sha256 "$sums")" != "$(ws_sha256 "$verified_manifest")" ]]; then
        add_sig_warning "The unsigned SHA256SUMS asset does not match the signed payload in SHA256SUMS.asc; the signed payload was used."
        ws_warn "SHA256SUMS differs from the signed payload inside SHA256SUMS.asc"
    fi
}

# Exact filename match in the manifest; sets globals (no subshell). A digest that differs from
# its published entry, signed or not, is no verdict (B5).
check_digest_against_manifest() {
    local sums="$1" manifest_state="$2"
    # The release name, not the given file's: ABS saves --binary under a hash name.
    local want="${OFFICIAL_ARTIFACT_SHA256:-}" name; name="$(artifact_stem).AppImage"

    if [[ -z "$want" || -z "$name" || ! -r "$sums" ]]; then
        SIG_DIGEST_STATUS="[WARNING] No readable manifest, or no measured digest, to compare"
        return 0
    fi
    local matches count listed
    matches="$(awk -v n="$name" '$2 == n || $2 == "*" n {print $1}' "$sums" 2>/dev/null || true)"
    count="$(printf '%s\n' "$matches" | grep -c . || true)"

    if [[ "${count:-0}" -eq 0 ]]; then
        add_sig_warning "The manifest does not list ${name}; its digest was not cross-checked."
        SIG_DIGEST_STATUS="[WARNING] ${name} is not listed in the manifest"
        [[ "$manifest_state" != "signed" ]] || PROVENANCE_FATAL="the signed manifest does not list ${name}"
        return 0
    fi
    if [[ "${count:-0}" -gt 1 ]]; then
        add_sig_warning "The manifest lists ${name} ${count} times; ambiguous, treat as unverified."
        SIG_DIGEST_STATUS="[WARNING] The manifest lists ${name} more than once"
        [[ "$manifest_state" != "signed" ]] || PROVENANCE_FATAL="the signed manifest lists ${name} ${count} times"
        return 0
    fi
    listed="$(printf '%s\n' "$matches" | head -1)"
    if [[ ! "$listed" =~ ^[0-9a-fA-F]{64}$ ]]; then
        add_sig_warning "The manifest entry for ${name} is not a sha256 digest."
        SIG_DIGEST_STATUS="[WARNING] Malformed manifest entry for ${name}"
        return 0
    fi

    if [[ "${listed,,}" == "${want,,}" ]]; then
        case "$manifest_state" in
            signed)   SIG_DIGEST_STATUS="[OK] Measured digest of ${name} matches the signed manifest" ;;
            unsigned) SIG_DIGEST_STATUS="[INFO] Measured digest of ${name} matches the manifest, but it is unsigned" ;;
            *)        SIG_DIGEST_STATUS="[INFO] Measured digest of ${name} matches the manifest, signature unverified" ;;
        esac
    else
        SIG_DIGEST_STATUS="[WARNING] Measured digest of ${name} does NOT match the manifest entry"
        PROVENANCE_FATAL="measured digest of ${name} does not match its ${manifest_state} SHA256SUMS entry ${listed}"
    fi
}

# Run git inside a container against WORK_DIR mounted at /w.
git_c() {
    # safe.directory: the checkout may belong to another uid.
    ws_ctr run --rm -v "${WORK_DIR}:/w" -w /w "$GIT_IMAGE" \
        -c safe.directory='*' "$@"
}

# Rootless docker: container root is the caller, so map back to 0:0 there (as podman unshare does).
hand_back() {
    [[ "$WS_ENGINE" != docker || "$ROOTLESS" != true ]] \
        || ws_ctr run --rm -v "${WORK_DIR}:/w" --entrypoint chown "$GIT_IMAGE" -R 0:0 /w > /dev/null 2>&1 || true
    ws_hand_back
}

# True when the engine runs rootless (container UID 0 = caller).
is_rootless() {
    local r=""
    case "$WS_ENGINE" in
        podman) r="$(ws_ctr info --format '{{.Host.Security.Rootless}}' 2>/dev/null || true)" ;;
        docker) ws_ctr info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless && r=true ;;
    esac
    [[ "$r" == "true" ]]
}

# /project must appear as the caller's UID, as under rootful Docker.
set_build_owner() {
    ws_ctr run --rm -v "${1}:/w" --entrypoint chown "$GIT_IMAGE" \
        -R "$(id -u):$(id -g)" /w > /dev/null 2>&1 \
        || ws_no_verdict "Could not set build ownership on ${1}; the build would not match upstream's"
}

# Tag commit and type (annotated/lightweight) from one ls-remote, before anything is downloaded.
# Unreachable: no verdict. Reachable but no such tag: invalid --version.
resolve_commit() {
    local out n
    out="$(git_c ls-remote "https://github.com/${GH_REPO}.git" \
              "refs/tags/${APP_VERSION}^{}" "refs/tags/${APP_VERSION}" 2>/dev/null)" \
        || ws_no_verdict "Could not reach github.com/${GH_REPO} to resolve tag ${APP_VERSION}"
    n="$(printf '%s\n' "$out" | grep -c . || true)"
    [[ "${n:-0}" -gt 0 ]] || ws_invalid "No tag ${APP_VERSION} in ${GH_REPO}"
    RESOLVED_COMMIT="$(printf '%s\n' "$out" | awk 'END{print $1}')"
    [[ "$RESOLVED_COMMIT" =~ ^[0-9a-f]{40}$ ]] || ws_no_verdict "Could not read the commit of tag ${APP_VERSION}"
    if [[ "$n" -ge 2 ]]; then SIG_TAG_TYPE="annotated"; else SIG_TAG_TYPE="lightweight"; fi
    ws_ok "Tag ${APP_VERSION} = commit ${RESOLVED_COMMIT} (${SIG_TAG_TYPE})"
}

# Release and build-output name from 2.9.1: nunchuk-linux-v<V>-x86_64(.AppImage).
artifact_stem() {
    printf 'nunchuk-linux-v%s-x86_64' "$APP_VERSION"
}

prepare_official() {
    # Official AppImage: --binary or GitHub download. appHash = this file, as distributed.
    local official="${WORK_DIR}/official.AppImage"

    if [[ -n "$BINARY_PATH" ]]; then
        OFFICIAL_ARTIFACT_NAME="$(basename "$BINARY_PATH")"
        ws_info "Using provided binary: ${OFFICIAL_ARTIFACT_NAME}"
        cp "$BINARY_PATH" "$official"
    else
        OFFICIAL_ARTIFACT_NAME="$(artifact_stem).AppImage"
        local dl_url="https://github.com/${GH_REPO}/releases/download/${APP_VERSION}/${OFFICIAL_ARTIFACT_NAME}"
        ws_info "Downloading official release: $dl_url"
        gh_wget "$official" "$dl_url" || ws_no_verdict "Failed to download: $dl_url"
    fi
    OFFICIAL_ARTIFACT_SHA256="$(ws_sha256 "$official")"
    ws_ok "Official artifact: ${OFFICIAL_ARTIFACT_NAME} ($(stat -c%s "$official") bytes)"
    ws_ok "  sha256: ${OFFICIAL_ARTIFACT_SHA256}"
}

# The pins upstream's recipe declares, read for the report (the build uses them as-is).
read_upstream_pins() {
    local rb="$1/reproducible-builds" lock
    PIN_BASE_IMAGE="$(sed -nE 's/^ARG UBUNTU_IMAGE=([^[:space:]]+).*/\1/p' "${rb}/Dockerfile.linux" | head -1)"
    PIN_UBUNTU_SNAPSHOT="$(sed -nE 's/^ARG UBUNTU_SNAPSHOT=([^[:space:]]+).*/\1/p' "${rb}/Dockerfile.linux" | head -1)"
    lock="${rb}/hwi.lock.env"
    if [[ -f "$lock" ]]; then
        PIN_HWI_VERSION="$(sed -nE 's/^HWI_VERSION=([^[:space:]]+).*/\1/p' "$lock" | head -1)"
        PIN_HWI_COMMIT="$(sed -nE 's/^HWI_COMMIT=([0-9a-f]{40}).*/\1/p' "$lock" | head -1)"
        PIN_HWI_SHA256="$(sed -nE 's/^HWI_LINUX_X86_64_SHA256=([0-9a-f]{64}).*/\1/p' "$lock" | head -1)"
    fi
    # Who publishes the prebuilt hwi: the release repository upstream downloads it from.
    PIN_HWI_SOURCE="$(grep -ohE 'github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/releases' "${rb}/download_hwi.sh" 2>/dev/null | head -1 | sed 's|/releases$||' || true)"
    if [[ -n "$PIN_HWI_SOURCE" ]]; then
        HWI_NOTE="The bundled hwi is a prebuilt download from ${PIN_HWI_SOURCE} release ${PIN_HWI_VERSION:-?}"
        [[ "${PIN_HWI_SOURCE,,}" == "github.com/bitcoin-core/hwi" ]] || HWI_NOTE+=", not from bitcoin-core/HWI"
        HWI_NOTE+=" (pinned by sha256 in hwi.lock.env), not rebuilt from source and not verified separately here."
    fi
    [[ "$PIN_BASE_IMAGE" == *@sha256:* ]] \
        || ws_warn "Upstream base image is not digest-pinned: ${PIN_BASE_IMAGE:-not found}"
    [[ "$PIN_UBUNTU_SNAPSHOT" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] \
        || ws_warn "Upstream apt snapshot not found or malformed: ${PIN_UBUNTU_SNAPSHOT:-not found}"
    [[ -n "$PIN_HWI_SHA256" ]] \
        || ws_warn "Upstream HWI pin (hwi.lock.env) not found"
    ws_info "Upstream pins: base ${PIN_BASE_IMAGE:-?}"
    ws_info "               apt snapshot ${PIN_UBUNTU_SNAPSHOT:-?}"
    ws_info "               HWI ${PIN_HWI_VERSION:-?} prebuilt from ${PIN_HWI_SOURCE:-?}, archive sha256 ${PIN_HWI_SHA256:-?} (source commit ${PIN_HWI_COMMIT:-?})"
}

# Probe one Dockerfile on this builder; true if it builds.
probe_builder() {
    local d="${WORK_DIR}/preflight"
    mkdir -p "$d"
    printf '%s\n' "$@" > "${d}/Dockerfile"
    "${BUILD_CMD[@]}" --platform linux/amd64 -t "${IMAGE_NAME}-preflight" "$d" >> "${d}/build.log" 2>&1 || return 1
    ws_ctr rmi "${IMAGE_NAME}-preflight" > /dev/null 2>&1 || true
}

# Upstream's Dockerfile needs TARGETARCH (fatal without) and ADD --checksum (podman < 5 lacks it:
# then each such ADD becomes a COPY of the same bytes, fetched and checked against that checksum first).
preflight_builder() {
    local sum
    sum="$(ws_sha256 "${WORK_DIR}/src/README.md")"
    probe_builder "FROM ${GIT_IMAGE}" "ARG TARGETARCH" 'RUN test "$TARGETARCH" = amd64' \
        || ws_no_verdict "This builder ($(ws_ctr --version)) does not set TARGETARCH, which upstream's Dockerfile needs (see ${WORK_DIR}/preflight/build.log)"
    if probe_builder "FROM ${GIT_IMAGE}" \
            "ADD --checksum=sha256:${sum} https://raw.githubusercontent.com/${GH_REPO}/${RESOLVED_COMMIT}/README.md /readme"; then
        ws_ok "Builder supports TARGETARCH and ADD --checksum ($(ws_ctr --version))"
    else
        ADD_CHECKSUM_FALLBACK=true
        ws_warn "Builder ($(ws_ctr --version)) lacks ADD --checksum: checksum-verified COPY fallback"
    fi
}

# Copy of the Dockerfile with each ADD --checksum=sha256:H URL DEST replaced by COPY of a file we
# fetched and checked against H. ${VAR} in URLs comes from the Dockerfile's own ARG defaults.
rewrite_add_checksum() {
    local df="$1" out="$2" ctx="$3" line block="" h url dest var val rel n=0
    : > "$out"
    mkdir -p "${ctx}/ws-add-checksum"
    while IFS= read -r line || [[ -n "$line" ]]; do
        # Only ADD --checksum blocks are joined and rewritten; every other line is copied as is.
        if [[ -z "$block" && ! "$line" =~ ^ADD[[:space:]]+--checksum= ]]; then
            printf '%s\n' "$line" >> "$out"; continue
        fi
        block="${block}${block:+ }${line%\\}"
        [[ "$line" == *\\ ]] && continue
        read -r -a parts <<<"$block"; block=""
        [[ ${#parts[@]} -eq 4 && "${parts[1]}" =~ ^--checksum=sha256:([0-9a-f]{64})$ && "${parts[2]}" == https://* ]] \
            || ws_no_verdict "This script cannot rewrite this ADD --checksum form for a builder without it: ${parts[*]}"
        h="${BASH_REMATCH[1]}"; url="${parts[2]}"; dest="${parts[3]}"
        while [[ "$url" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)\} ]]; do
            var="${BASH_REMATCH[1]}"
            val="$(sed -nE "s/^ARG ${var}=([^[:space:]]+).*/\1/p" "$df" | head -1)"
            [[ -n "$val" ]] || ws_no_verdict "ADD --checksum URL uses \${${var}} with no ARG default; cannot rewrite it"
            url="${url//\$\{${var}\}/${val}}"
        done
        rel="ws-add-checksum/${h}"
        gh_wget "${ctx}/${rel}" "$url" || ws_no_verdict "Could not fetch ${url} for the ADD --checksum fallback"
        [[ "$(ws_sha256 "${ctx}/${rel}")" == "$h" ]] || ws_no_verdict "${url} did not serve the bytes upstream pinned (sha256 ${h})"
        printf 'COPY %s %s\n' "$rel" "$dest" >> "$out"
        ADD_REWRITES="${ADD_REWRITES}${ADD_REWRITES:+; }${url} (sha256 ${h})"
        n=$((n + 1))
    done < "$df"
    ws_ok "ADD --checksum fallback: ${n} line(s) now COPY checksum-verified bytes"
}

# Upstream ADDs some .debs from the live security.ubuntu.com pool, which deletes superseded versions
# (2.9.6's ca-certificates 404s since). The same pool path in upstream's pinned snapshot keeps them.
pin_security_pool_urls() {
    local df="$1" out="$2" live="https://security.ubuntu.com/ubuntu/pool/" url
    grep -q "$live" "$df" || return 1
    if [[ -z "$PIN_UBUNTU_SNAPSHOT" ]]; then
        ws_warn "Dockerfile uses ${live} but pins no apt snapshot; built as upstream wrote it"
        return 1
    fi
    local snap="https://snapshot.ubuntu.com/ubuntu/${PIN_UBUNTU_SNAPSHOT}/pool/"
    sed "s#${live}#${snap}#g" "$df" > "$out"
    while read -r url; do
        SNAPSHOT_REWRITES="${SNAPSHOT_REWRITES}${SNAPSHOT_REWRITES:+; }${url}"
    done < <(grep -o "${snap}[^[:space:]]*" "$out" | sort -u)
    ws_warn "Upstream fetches from the live security pool; using snapshot ${PIN_UBUNTU_SNAPSHOT} instead: ${SNAPSHOT_REWRITES}"
}

# snapshot.ubuntu.com has outages: wait for upstream's pinned snapshot before the long build
# (every 5 min, up to SNAPSHOT_WAIT_MIN minutes, default 120) instead of failing mid-build.
wait_for_snapshot() {
    [[ -n "$PIN_UBUNTU_SNAPSHOT" ]] || return 0
    local url="https://snapshot.ubuntu.com/ubuntu/${PIN_UBUNTU_SNAPSHOT}/dists/noble/Release"
    local limit=$(( ${SNAPSHOT_WAIT_MIN:-120} * 60 )) waited=0
    until tools_c wget -q -T 30 --spider "$url" 2>/dev/null; do
        [[ "$waited" -lt "$limit" ]] \
            || ws_no_verdict "snapshot.ubuntu.com did not serve ${PIN_UBUNTU_SNAPSHOT} for ${SNAPSHOT_WAIT_MIN:-120} min (mirror outage, not a build result)"
        ws_warn "snapshot.ubuntu.com not serving ${PIN_UBUNTU_SNAPSHOT} yet; retry in 5 min (${waited}s of ${limit}s waited)"
        sleep 300; waited=$((waited + 300))
    done
    ws_ok "snapshot.ubuntu.com serves ${PIN_UBUNTU_SNAPSHOT}"
}

run_build() {
    # Upstream's README: build Dockerfile.linux from the checkout, run it with the source at /project.
    local src="${WORK_DIR}/src"
    ws_info "Cloning ${GH_REPO} at tag ${APP_VERSION} (in a container)..."
    git_c clone --depth=1 --shallow-submodules --recurse-submodules \
            --branch "${APP_VERSION}" "https://github.com/${GH_REPO}.git" /w/src \
        || ws_no_verdict "Could not clone ${GH_REPO} at tag ${APP_VERSION}"
    # Checkout HEAD must equal the remote tag commit; fails closed.
    local head; head="$(git_c -C /w/src rev-parse HEAD | tr -dc '0-9a-f')" || head=""
    [[ "$head" =~ ^[0-9a-f]{40}$ ]] || ws_no_verdict "Could not read HEAD from the checkout"
    [[ "$head" == "$RESOLVED_COMMIT" ]] \
        || ws_no_verdict "Checkout HEAD ${head} does not match tag ${APP_VERSION} commit ${RESOLVED_COMMIT}"
    ws_ok "Checkout HEAD matches tag ${APP_VERSION}: ${head}"

    local dockerfile="${src}/reproducible-builds/Dockerfile.linux"
    [[ -f "$dockerfile" ]] || ws_no_verdict "No reproducible-builds/Dockerfile.linux at tag ${APP_VERSION}; this script builds only with it"
    UPSTREAM_DOCKERFILE_SHA256="$(ws_sha256 "$dockerfile")"
    ws_info "Upstream Dockerfile.linux sha256: ${UPSTREAM_DOCKERFILE_SHA256}"
    read_upstream_pins "$src"

    IMAGE_NAME="nunchuk-verifier-${APP_VERSION}-${WS_RUN_ID}"
    preflight_builder
    wait_for_snapshot
    local build_df="$dockerfile"
    if pin_security_pool_urls "$dockerfile" "${WORK_DIR}/Dockerfile.linux.snapshot-pool"; then
        build_df="${WORK_DIR}/Dockerfile.linux.snapshot-pool"
    fi
    if [[ "$ADD_CHECKSUM_FALLBACK" == true ]]; then
        rewrite_add_checksum "$build_df" "${WORK_DIR}/Dockerfile.linux.copy-fallback" "$src"
        build_df="${WORK_DIR}/Dockerfile.linux.copy-fallback"
    fi
    ws_info "Building upstream image -- 20-40 min on first run..."
    local attempt rc image_built=false build_log="${WORK_DIR}/image-build.log"
    for attempt in 1 2 3; do
        # Completed layers are cached, so a retry resumes at the failed step. The ERR trap
        # fires even under set +e, so it is off while the exit code is read.
        set +e; trap - ERR
        "${BUILD_CMD[@]}" --platform linux/amd64 -t "$IMAGE_NAME" -f "$build_df" "$src" 2>&1 \
            | awk -v f="$APT_NOISE" 'index($0, f) {n++; next} {print; fflush()}
                  END {if (n) printf "[filtered %d lines: %s]\n", n, f}' \
            | tee -a "$build_log"
        rc="${PIPESTATUS[0]}"
        set -e; trap ws_on_err ERR
        if [[ "$rc" -eq 0 ]]; then image_built=true; break; fi
        ws_warn "Image build attempt ${attempt}/3 failed (snapshot.ubuntu.com and the Qt mirrors fail transiently)"
        [[ "$attempt" -eq 3 ]] || sleep 60
    done
    # The image is upstream's toolchain and downloads, not the app's source: its failure is never a verdict.
    [[ "$image_built" == true ]] || ws_no_verdict "Container image build failed after 3 attempts (log: ${build_log}); the app's source was not built yet"

    rm -rf "${src}/ws-add-checksum"
    # Ownership set after the image build, which reads the context as the host user.
    ws_info "Setting build ownership so /project matches upstream's rootful-Docker semantics..."
    # Opened first: under rootless podman the caller cannot create files in the workspace until hand_back.
    local run_log="${WORK_DIR}/build-linux.log" l
    exec 8> "$run_log"
    set_build_owner "${WORK_DIR}"

    ws_info "Running upstream build_linux.sh inside the container..."
    set +e; trap - ERR
    ws_ctr run --platform linux/amd64 --rm \
        -e TAG="${APP_VERSION}" -v "${src}:/project" -w /project \
        "$IMAGE_NAME" bash ./reproducible-builds/build_linux.sh < /dev/null 2>&1 \
        | while IFS= read -r l; do printf '%s\n' "$l"; printf '%s\n' "$l" >&8; done
    rc="${PIPESTATUS[0]}"
    set -e; trap ws_on_err ERR
    exec 8>&-
    hand_back
    [[ "$rc" -ne 137 && "$rc" -ne 143 ]] || ws_no_verdict "The build container was killed (exit ${rc}): host problem, not a build result"
    [[ "$rc" -eq 0 ]] || build_failed "$run_log" "Containerized upstream build failed (exit ${rc})"

    local out; out="${src}/$(artifact_stem)/$(artifact_stem).AppImage"
    [[ -f "$out" ]] || die_build "Upstream build produced no AppImage at ${out}"
    cp "$out" "${WORK_DIR}/built.AppImage"
    BUNDLED_HWI_SHA256="$(ws_sha256 "${src}/$(artifact_stem)/Appdir/usr/bin/hwi")"
    [[ "$BUNDLED_HWI_SHA256" != "N/A" ]] || BUNDLED_HWI_SHA256=""

    BUILT_ARTIFACT_SHA256="$(ws_sha256 "${WORK_DIR}/built.AppImage")"
    ws_ok "Built artifact: $(artifact_stem).AppImage ($(stat -c%s "${WORK_DIR}/built.AppImage") bytes)"
    ws_ok "  sha256: ${BUILT_ARTIFACT_SHA256}"
    ws_ctr rmi "$IMAGE_NAME" > /dev/null 2>&1 || true
    IMAGE_NAME=""
}

# Unpack both AppImages (squashfs after the ELF runtime) and diff the trees. Evidence only:
# the verdict stays the byte comparison. squashfs-tools/diffutils come from the image's Alpine repo.
diff_appimages() {
    DIFF_FILE="${WORK_DIR}/diff_full.txt"
    # shellcheck disable=SC2016
    ws_ctr run --rm -v "${WORK_DIR}:/w" -w /w --entrypoint sh "$GIT_IMAGE" -c 'set -e
        apk add --no-cache -q squashfs-tools diffutils > /dev/null
        for n in official built; do
            f="$n.AppImage"
            o=$(( $(od -An -tu8 -j40 -N8 "$f") + $(od -An -tu2 -j58 -N2 "$f") * $(od -An -tu2 -j60 -N2 "$f") ))
            [ "$(tail -c +$((o + 1)) "$f" | head -c 4)" = hsqs ] || { echo "no squashfs at offset $o in $f" >&2; exit 3; }
            rm -rf "$n-extract"
            unsquashfs -q -n -no-xattrs -o "$o" -d "$n-extract" "$f" > /dev/null
        done
        diff -r --no-dereference official-extract built-extract > diff_full.txt || [ $? -eq 1 ]' \
        || { DIFF_FILE=""; return 1; }
    DIFF_COUNT="$(grep -cE '^(Binary files|Only in|diff |Symbolic links|File )' "$DIFF_FILE" || true)"
}

compare_artifacts() {
    # Verdict = the whole AppImage byte for byte; nothing else can pass.
    local hashes=()
    [[ -n "$BINARY_PATH" ]] || hashes=("$OFFICIAL_ARTIFACT_SHA256")
    ws_section "ARTIFACT COMPARISON (whole AppImage, byte for byte)"
    echo "Official: ${OFFICIAL_ARTIFACT_NAME}"
    echo "  ${OFFICIAL_ARTIFACT_SHA256}"
    echo "Rebuilt:  $(artifact_stem).AppImage"
    echo "  ${BUILT_ARTIFACT_SHA256}"
    echo ""

    if [[ "$OFFICIAL_ARTIFACT_SHA256" == "$BUILT_ARTIFACT_SHA256" ]]; then
        ws_ok "Distributed artifact is byte-for-byte IDENTICAL"
        ws_write_yaml "reproducible" \
            "Rebuilt AppImage is byte-for-byte identical to the released AppImage (${OFFICIAL_ARTIFACT_SHA256}). $(comparison_context_note)" "${hashes[@]}"
        return 0
    fi

    local ndiff files_note="the unpacked trees could not be diffed"
    # Counted inside the container: one line per differing byte is too much to stream out.
    # shellcheck disable=SC2016
    ndiff="$(tools_c sh -c 'cmp -l official.AppImage built.AppImage 2>/dev/null | wc -l' || true)"
    ndiff="${ndiff//[^0-9]/}"
    ws_warn "NOT REPRODUCIBLE: official ${OFFICIAL_ARTIFACT_SHA256} vs rebuilt ${BUILT_ARTIFACT_SHA256} (${ndiff} differing bytes over the common length)"
    ws_info "Unpacking both AppImages to diff their contents..."
    if diff_appimages; then
        files_note="${DIFF_COUNT} differing entries in the unpacked AppImages (full list: diff_full.txt in the workspace)"
        ws_warn "${DIFF_COUNT} differing entries; full diff: ${DIFF_FILE}"
    else
        ws_warn "Could not unpack/diff the AppImages; the byte comparison still decides the verdict"
    fi
    ws_write_yaml "not_reproducible" \
        "Rebuilt AppImage differs from the released AppImage: official ${OFFICIAL_ARTIFACT_SHA256}, rebuilt ${BUILT_ARTIFACT_SHA256}, ${ndiff} differing bytes over the common length; ${files_note}. $(comparison_context_note)" "${hashes[@]}"
    return 1
}

# Results block (verification-result-summary-format.md); verdict also in COMPARISON_RESULTS.yaml.
emit_verification_summary() {
    local verdict d
    verdict="$(awk '/^verdict:/{print $2}' "${WS_RESULTS_FILE}" 2>/dev/null)"
    echo ""
    echo "HASH LEGEND"
    echo "  appHash       sha256 of ${OFFICIAL_ARTIFACT_NAME:-the official artifact} as distributed."
    echo "                THIS is the hash to publish (sha256sum of the downloaded file)."
    echo "  builtAppHash  sha256 of our rebuilt AppImage (under Diff); equality with appHash is the verdict."
    echo "  scriptHash    sha256 of this script; libHash of the ws-rb-core library it loaded."
    echo ""
    if [[ "$OFFICIAL_ARTIFACT_SHA256" == "$BUILT_ARTIFACT_SHA256" ]]; then
        d="(none: rebuilt AppImage is byte-for-byte identical to the released AppImage)"
    else
        d="Differing entries: ${DIFF_COUNT:-not diffed}"
        [[ ! -s "$DIFF_FILE" ]] || d+=$'\n'"$(head -n 5 "$DIFF_FILE")"
        [[ -z "$DIFF_FILE" ]] || d+=$'\n'"Full diff: ${DIFF_FILE}"
    fi
    d+=$'\n'"officialFile:   ${OFFICIAL_ARTIFACT_NAME:-N/A}"$'\n'"builtAppHash:   ${BUILT_ARTIFACT_SHA256:-N/A}"
    d+=$'\n\n'"Upstream pins (from the recipe at the tag):"$'\n'"Dockerfile.linux: ${UPSTREAM_DOCKERFILE_SHA256:-N/A}"
    [[ -z "$ADD_REWRITES" ]] || d+=$'\n'"ADD->COPY:      ${ADD_REWRITES}"
    [[ -z "$SNAPSHOT_REWRITES" ]] || d+=$'\n'"Pool->snapshot: ${SNAPSHOT_REWRITES}"
    d+=$'\n'"base image:     ${PIN_BASE_IMAGE:-N/A}"$'\n'"apt snapshot:   ${PIN_UBUNTU_SNAPSHOT:-N/A}"
    d+=$'\n'"HWI:            ${PIN_HWI_VERSION:-N/A} prebuilt from ${PIN_HWI_SOURCE:-N/A}, not rebuilt; archive sha256 ${PIN_HWI_SHA256:-N/A}, bundled hwi sha256 ${BUNDLED_HWI_SHA256:-N/A}"
    d+=$'\n\n'"Revision, tag (and its signature):"$'\n'"tag:            ${APP_VERSION}"$'\n'"commit:         ${RESOLVED_COMMIT}"
    d+=$'\n\n'"Signature Summary:"$'\n'"Tag type: ${SIG_TAG_TYPE}"$'\n'"${SIG_MANIFEST_STATUS}"$'\n'"${SIG_DIGEST_STATUS}"
    d+=$'\n'"${SIG_TAG_STATUS}"$'\n'"[WARNING] Commit signature not checked by this script"
    d+=$'\n\n'"Keys used:"$'\n'"${SIG_KEY_USED:-None established}"$'\n\n'"Warnings:${SIG_WARNINGS:-}"
    ws_results_block "$APP_ID" N/A "$APP_VERSION" N/A "$verdict" "${OFFICIAL_ARTIFACT_SHA256:-N/A}" "$RESOLVED_COMMIT" "$d"
    echo ""
    echo "Limitations:"
    echo "- ${HWI_NOTE}"
    echo "- Qt (aqt from download.qt.io) is checked by upstream's own qt-*.sha256 list; apt packages by the"
    echo "  snapshot's signed indexes. No build-lock.json: ws-buildlock reads none of these downloads (B10 N/A)."
}

main() {
    echo ""
    echo "======================================================"
    echo "${APP_NAME} Reproducible Build Verifier ${SCRIPT_VERSION}"
    echo "======================================================"
    echo ""
    ws_refuse_root
    ws_install_traps
    parse_args "$@"
    ws_results_init
    detect_builder
    ws_workspace nunchuk "$APP_VERSION" "${APP_ARCH}_${APP_TYPE}"
    WORK_DIR="$WS_WORKDIR"

    ws_info "Version: ${APP_VERSION}"
    ws_info "Arch:    ${APP_ARCH}"
    ws_info "Type:    ${APP_TYPE}"
    [[ -z "$BINARY_PATH" ]] || ws_info "Binary:  ${BINARY_PATH}"
    echo ""

    resolve_commit
    prepare_official
    verify_official_signature
    [[ -z "$PROVENANCE_FATAL" ]] \
        || ws_no_verdict "PROVENANCE FAILURE: ${PROVENANCE_FATAL}. The artifact compared is not the file upstream published."

    local verdict_exit=0
    run_build
    compare_artifacts || verdict_exit=$?

    emit_verification_summary

    echo ""
    echo "======================================================"
    echo "RESULTS (machine-readable verdict in COMPARISON_RESULTS.yaml)"
    echo "======================================================"
    cat "${WS_RESULTS_FILE}"
    echo ""
    echo "Work directory: ${WORK_DIR}"
    echo "Rebuilt artifact: ${WORK_DIR}/built.AppImage"
    echo "======================================================"
    echo ""

    exit "$verdict_exit"
}

main "$@"
