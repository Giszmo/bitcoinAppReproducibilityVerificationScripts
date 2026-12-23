#!/usr/bin/env bash
#
# keycardshell-v0.3.0_build.sh - reproducible-build check of Keycard Shell firmware
# Version: v0.3.0
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny
# Last modified on: 2026-12-23
# Project: https://github.com/keycard-tech/keycard-shell
# App ID: keycard-shell
#
# Verifies Keycard Shell firmware (shellos-YYYYMMDD-X.Y.Z.bin) AND bootloader
# (shellos-bootloader-YYYYMMDD-X.Y.Z.bin, published from v1.4.0) and, where the
# release publishes it, the Bitcoin-only firmware (shellos-[experimental-]YYYYMMDD-X.Y.Z-btc-only.bin,
# from v1.5.2; target shellos-btc.elf) against the official GitHub release binaries. Hardware: STM32H573VITX, Cortex-M33.
# Build system: CMake + Ninja + ARM GNU Toolchain 15.2.rel1.
#
# Steps: take or download both official binaries, build the release tag inside a
# container, compare, write COMPARISON_RESULTS.yaml beside this script (one left by an
# earlier run is removed first). Only a compiler or linker error in the cmake build, or a
# published variant the tag does not build, writes ftbfs. A download, tool, host or library
# failure, or a downloaded file that fails upstream's published checksum, gives no verdict.
# Shared steps come from ws-rb-core (#1023), pinned by commit and sha256.
# Firmware (both variants): firmware-hash.py skips bytes 588-651 (64-byte ECDSA signature), so
# binaries signed with different keys hash identically; dd cross-check.
# Bootloader (unsigned): bytes 588-651 hold the firmware verification key. Our
# ELF is personalised with the official file's key bytes and must then equal
# the official bootloader byte for byte. Every published binary must match for "reproducible".
#
# Upstream Python tools are inlined for transparency (v1.3.0's, except two pathlib patches
# for Python 3.10, marked PATCH below; v1.4.0 is the same, and v1.5.3 and v1.5.4 differ only
# in keycardsign.py and in unused parts of common.py, none of which this build runs):
#   tools/download-toolchain.sh  -> toolchain download below
#   tools/common.py, firmware-hash.py, firmware-sign.py, keycardsign.py,
#   bootloader-perso.py          -> ${WORK_DIR}/tools/ (COPY into container)
#
# Usage:
#   keycardshell-v0.3.0_build.sh --version 1.5.2
#   keycardshell-v0.3.0_build.sh --binary /path/to/shellos-YYYYMMDD-X.Y.Z.bin
#   keycardshell-v0.3.0_build.sh --binary /path/to/shellos-bootloader-YYYYMMDD-X.Y.Z.bin
#   keycardshell-v0.3.0_build.sh --binary /path/to/shellos-experimental-YYYYMMDD-X.Y.Z-btc-only.bin
#   (--binary may also be a directory; the binaries not supplied are downloaded)
#
# Host requirements: Bash, curl, sha256sum, tar with xz, and Podman or Docker. Run as a normal user.
# Each run uses its own workspace in the caller's directory and hands ownership back.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict (then no YAML); 2 invalid
# input, root or library unavailable (no YAML); 130 stopped (no YAML).
#
# Disclaimer: provided as-is, without warranty. A reproducible result is not a
# security audit; it only shows the official binary matches the public source.

set -eEo pipefail

SCRIPT_VERSION="v0.3.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "${SCRIPT_PATH}" 2>/dev/null | cut -d' ' -f1)" || true
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "$(basename "${SCRIPT_PATH}") ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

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

ws_install_traps
# Before the library hands files back: make everything of ours deletable for ABS.
ws_cleanup_hook() { [[ -z "${WS_WORKDIR}" ]] || chmod -R u+rwX "${WS_WORKDIR}" 2>/dev/null; }
ws_refuse_root

# Pinned build inputs (2026-10-14)
APT_SNAPSHOT="20261014T000000Z"
UV_VERSION="0.13.1"
PY_EXCLUDE_NEWER="2026-10-14T00:00:00Z"   # earliest cutoff; a newer release tag moves it to its commit date
TOOLCHAIN_SHA256="597893282ac8c6ab1a4073977f2362990184599643b4c5ee34870a8215783a16"

VERSION=""
ARCH="arm"
TYPE="firmware"
BINARY=""

# ── arguments ────────────────────────────────────────────────────────────────

usage() {
    sed -n '/^# Usage:/,/^# Host requirements/p' "${SCRIPT_PATH}" | sed '$d; s/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)       ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
        --arch)          ws_require_value "$1" "${2:-}"; ARCH="$2";    shift 2 ;;
        --type)          ws_require_value "$1" "${2:-}"; TYPE="$2";    shift 2 ;;
        --binary|--apk)  ws_require_value "$1" "${2:-}"; BINARY="$2";  shift 2 ;;
        --help|-h)       usage; exit 0 ;;
        *)               ws_unknown_arg "$1" "${2:-}"; shift "${WS_SHIFT}" ;;
    esac
done

[[ -n "${VERSION}" || -n "${BINARY}" ]] || ws_invalid "Provide --version <X.Y.Z> or --binary <path>."

# --binary: the main firmware (shellos-YYYYMMDD-X.Y.Z.bin), the bootloader
# (shellos-bootloader-YYYYMMDD-X.Y.Z.bin), the Bitcoin-only firmware
# (shellos-experimental-YYYYMMDD-X.Y.Z-btc-only.bin in v1.5.2, shellos-YYYYMMDD-X.Y.Z-btc-only.bin
# from v1.5.3; upstream CI names it shellos-btc-*),
# or a directory holding any of them. Whatever is not supplied is downloaded from the
# release. appHash is the supplied file (firmware, else bootloader, else Bitcoin-only).
FW_BIN=""
BL_BIN=""
BTC_BIN=""
pick_one() {  # dir pattern label [exclude] → PICKED
    local found not=()
    [[ -n "${4:-}" ]] && not=(! -name "$4")
    mapfile -t found < <(find "$1" -maxdepth 1 -type f -name "$2" "${not[@]}" | sort)
    [[ ${#found[@]} -le 1 ]] || ws_invalid "More than one $3 in $1."
    PICKED="${found[0]:-}"
}
if [[ -n "${BINARY}" ]]; then
    [[ -e "${BINARY}" ]] || ws_invalid "Binary not found: ${BINARY}"
    BINARY="$(readlink -f "${BINARY}")"   # container mounts need an absolute path
    if [[ -d "${BINARY}" ]]; then
        pick_one "${BINARY}" 'shellos-[0-9]*.bin' firmware '*btc*';   FW_BIN="${PICKED}"
        pick_one "${BINARY}" 'shellos-bootloader-*.bin' bootloader;   BL_BIN="${PICKED}"
        pick_one "${BINARY}" 'shellos-*btc*.bin' "Bitcoin-only firmware"; BTC_BIN="${PICKED}"
        [[ -n "${FW_BIN}${BL_BIN}${BTC_BIN}" ]] || ws_invalid "No shellos-*.bin in ${BINARY}."
    elif [[ -f "${BINARY}" ]]; then
        case "$(basename "${BINARY}")" in
            *bootloader*) BL_BIN="${BINARY}" ;;
            *btc*)        BTC_BIN="${BINARY}" ;;
            *)            FW_BIN="${BINARY}" ;;
        esac
    else
        ws_invalid "Not a file or directory: ${BINARY}"
    fi
    APP_BIN="${FW_BIN:-${BL_BIN:-${BTC_BIN}}}"
    BIN_VERSION="$(basename "${APP_BIN}" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
    if [[ -z "${VERSION}" ]]; then
        VERSION="${BIN_VERSION}"
        [[ -n "${VERSION}" ]] || ws_invalid "Cannot derive version from binary name."
        ws_info "Derived version from binary: ${VERSION}"
    elif [[ -n "${BIN_VERSION}" && "${BIN_VERSION}" != "${VERSION}" ]]; then
        ws_invalid "--version ${VERSION} does not match binary name version ${BIN_VERSION}."
    fi
fi

[[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "Invalid version format: ${VERSION}"

# ── results lock, container engine, per-run workspace ───────────────────────

ws_results_init
ws_engine
ws_workspace keycardshell "${VERSION}"
WORK_DIR="${WS_WORKDIR}"
mkdir -- "${WORK_DIR}/tools"
IMAGE_TAG="keycardshell-build-${VERSION}-${WS_RUN_ID}"
RUN_NAME="keycardshell-run-${VERSION}-${WS_RUN_ID}"
ws_info "Version:  ${VERSION}"

# ── official binaries (firmware + bootloader + Bitcoin-only) ─────────────────

mkdir -- "${WORK_DIR}/official"
BL_PUBLISHED=true
BTC_PUBLISHED=true
SUMS=""   # upstream's shellos-vX.Y.Z-sha256.txt, published from v1.4.0
if [[ -z "${FW_BIN}" || -z "${BL_BIN}" || -z "${BTC_BIN}" ]]; then
    ws_info "Fetching release info for v${VERSION} from GitHub..."
    ws_fetch "https://api.github.com/repos/keycard-tech/keycard-shell/releases/tags/v${VERSION}" "${WORK_DIR}/release.json"
    asset_url() {
        grep -oE "\"browser_download_url\": *\"[^\"]*/$1\"" "${WORK_DIR}/release.json" \
            | sed -E 's/.*"(https:[^"]+)"$/\1/' | head -1 || true
    }
    if [[ -z "${FW_BIN}" ]]; then
        # Exact name: from v1.5.3 the Bitcoin-only file is shellos-YYYYMMDD-X.Y.Z-btc-only.bin.
        URL="$(asset_url "shellos-[0-9]{8}-${VERSION//./[.]}[.]bin")"
        [[ -n "${URL}" ]] || ws_no_verdict "No shellos-YYYYMMDD-${VERSION}.bin asset in release v${VERSION}"
        FW_BIN="${WORK_DIR}/official/$(basename "${URL}")"
        ws_info "Downloading $(basename "${URL}")..."
        ws_fetch "${URL}" "${FW_BIN}"
    fi
    if [[ -z "${BL_BIN}" ]]; then
        URL="$(asset_url "shellos-bootloader-[0-9]{8}-[^\"/]*\\.bin")"
        if [[ -n "${URL}" ]]; then
            BL_BIN="${WORK_DIR}/official/$(basename "${URL}")"
            ws_info "Downloading $(basename "${URL}")..."
            ws_fetch "${URL}" "${BL_BIN}"
        else
            BL_PUBLISHED=false
            ws_warn "Release v${VERSION} publishes no bootloader binary."
        fi
    fi
    if [[ -z "${BTC_BIN}" ]]; then
        URL="$(asset_url "shellos-[^\"/]*btc[^\"/]*\\.bin")"
        if [[ -n "${URL}" ]]; then
            BTC_BIN="${WORK_DIR}/official/$(basename "${URL}")"
            ws_info "Downloading $(basename "${URL}")..."
            ws_fetch "${URL}" "${BTC_BIN}"
        else
            BTC_PUBLISHED=false
            ws_warn "Release v${VERSION} publishes no Bitcoin-only firmware."
        fi
    fi
    URL="$(asset_url "shellos-v${VERSION//./[.]}-sha256[.]txt")"
    if [[ -n "${URL}" ]]; then
        SUMS="${WORK_DIR}/official/$(basename "${URL}")"
        ws_fetch "${URL}" "${SUMS}"
    else
        ws_warn "Release v${VERSION} publishes no checksum file."
    fi
fi
APP_BIN="${APP_BIN:-${FW_BIN}}"
ws_info "Official firmware:   ${FW_BIN}"
${BL_PUBLISHED} && ws_info "Official bootloader: ${BL_BIN}"
${BTC_PUBLISHED} && ws_info "Official Bitcoin-only firmware: ${BTC_BIN}"
HASHES=("$(ws_sha256 "${FW_BIN}")")   # official files, for the YAML
${BL_PUBLISHED} && HASHES+=("$(ws_sha256 "${BL_BIN}")")
${BTC_PUBLISHED} && HASHES+=("$(ws_sha256 "${BTC_BIN}")")

# ── inline upstream Python tools ─────────────────────────────────────────────
#
# These files are copied from upstream v1.3.0 (commit 961382b):
# https://github.com/keycard-tech/keycard-shell/tree/v1.3.0/tools/
#
# They are written to ${WORK_DIR}/tools/ and COPYed into the container
# (overwriting the repo's own copies) so the reviewer can audit exactly
# what code runs without inspecting the upstream repository separately.
# NOTE: firmware-sign.py and bootloader-perso.py are patched for Python 3.10
# compatibility: pathlib.Path.unlink(str) → pathlib.Path(str).unlink().
# All other logic is verbatim from upstream v1.3.0.

# tools/common.py — shared constants and helpers used by all Python tools
cat > "${WORK_DIR}/tools/common.py" <<'PYEOF'
import subprocess
import hashlib
import os
from secp256k1Crypto import PrivateKey

# Path to arm-none-eabi-objcopy, set via CMake environment variable
OBJCOPY = os.environ.get("OBJCOPY", "arm-none-eabi-objcopy")

PAGE_SIZE = 8192
WORD_SIZE = 16

BANK_PAGE_COUNT = 128
BANK_SIZE = BANK_PAGE_COUNT * PAGE_SIZE
FLASH_SIZE = BANK_SIZE * 2

FW_PAGE_COUNT = 76
BL_PAGE_COUNT = 4
FW_SIZE = PAGE_SIZE * FW_PAGE_COUNT
BL_SIZE = PAGE_SIZE * BL_PAGE_COUNT
FW_IV_SIZE = 588
SIG_SIZE = 64

FW1_OFFSET = BL_SIZE
FW2_OFFSET = BANK_SIZE + FW1_OFFSET

FS_OFFSET = FW1_OFFSET + FW_SIZE

def sign(sign_key, m):
    key = PrivateKey(bytes(bytearray.fromhex(sign_key)), raw=True)
    sig = key.ecdsa_sign(m, raw=True)
    return key.ecdsa_serialize_compact(sig)

def elf_to_bin(elf_path, out_path):
    subprocess.run([OBJCOPY, "-O", "binary", "--gap-fill=255", elf_path, out_path], check=True)

def replace_elf_section(elf_path, section_name, section_content):
    subprocess.run([OBJCOPY, "--update-section", f'.{section_name}={section_content}', elf_path, elf_path], check=True)

def hash_firmware(fw):
    h = hashlib.sha256()
    h.update(fw[:FW_IV_SIZE])
    h.update(fw[FW_IV_SIZE+SIG_SIZE:])
    return h.digest()

def hash_db(db):
    h = hashlib.sha256()
    h.update(db[:-64])
    return h.digest()
PYEOF

# tools/firmware-hash.py — computes the reproducibility hash
# Pads the binary to 622592 bytes (76 pages x 8192), hashes bytes 0-587
# then bytes 652-end, skipping the 64-byte ECDSA signature at bytes 588-651.
cat > "${WORK_DIR}/tools/firmware-hash.py" <<'PYEOF'
import argparse

from common import *

def main():
    parser = argparse.ArgumentParser(description='Output the SHA256 hash of the firmware')
    parser.add_argument('-b', '--binary', help="the firmware bin file")
    args = parser.parse_args()

    fw = bytearray(b'\xff') * FW_SIZE

    with open(args.binary, 'rb') as f:
        f.readinto(fw)
        hash = hash_firmware(fw)
        print(hash.hex())

if __name__ == "__main__":
    main()
PYEOF

# tools/firmware-sign.py — called by CMake post-build (CMakeLists.txt lines 333, 352)
# Signs shellos.elf with a throwaway test key and converts to shellos.bin.
# Production firmware uses an HSM key; the hash comparison skips the signature
# region so the key content does not affect the reproducibility verdict.
# PATCH (Python 3.10): line 29: pathlib.Path(tmp_bin).unlink() instead of
# pathlib.Path.unlink(tmp_bin) — tmp_bin is a str, not a Path object.
cat > "${WORK_DIR}/tools/firmware-sign.py" <<'PYEOF'
# This tool is for development only, not to be used for releases

import argparse
import tempfile
import pathlib

from common import *
from keycardsign import *

def main():
    parser = argparse.ArgumentParser(description='Sign the firmware and convert ELF to bin')
    parser.add_argument('-s', '--secret-key', help="the secret key file")
    parser.add_argument('-k', '--keycard', help="sign with Keycard", action='store_true')
    parser.add_argument('-e', '--elf', help="the firmware ELF file")
    parser.add_argument('-o', '--output', help="the output binary file")
    args = parser.parse_args()

    if not args.keycard:
        with open(args.secret_key) as f:
            sign_key = f.read()

    fw = bytearray(b'\xff') * FW_SIZE
    tmp_bin = tempfile.mktemp()
    elf_to_bin(args.elf, tmp_bin)

    with open(tmp_bin, 'rb') as f:
        fw_size = f.readinto(fw)

    pathlib.Path(tmp_bin).unlink()

    m = hash_firmware(fw)
    if args.keycard:
        signature = keycard_sign("m/43'/60'/1581'/35'/0", m)
    else:
        signature = sign(sign_key, m)

    with tempfile.NamedTemporaryFile('wb', delete=False) as f:
        f.write(signature)
        f.write(fw[FW_IV_SIZE+SIG_SIZE:FW_IV_SIZE+SIG_SIZE+4])
        f.close()
        replace_elf_section(args.elf, "header", f.name)
        pathlib.Path(f.name).unlink()

    elf_to_bin(args.elf, args.output)

    if (fw_size % 16) != 0:
        with open(args.output, 'ab') as f:
            f.seek(0, 2)
            f.write(bytearray(b'\xff') * (16 - (fw_size % 16)))

if __name__ == "__main__":
    main()
PYEOF

# tools/keycardsign.py — imported by firmware-sign.py for hardware Keycard signing.
# Our build uses --secret-key (throwaway key pair), so keycard_sign() is never called.
cat > "${WORK_DIR}/tools/keycardsign.py" <<'PYEOF'
def get_pin():
    try:
        import tkinter.simpledialog
    except ImportError:
        raise "Tkinter enabled version of Python required"
    return tkinter.simpledialog.askstring("Keycard PIN", "Enter PIN:", show='*')

def keycard_sign(path, digest):
    try:
        from keycard.keycard import KeyCard
    except ImportError:
        raise "Please install the Keycard module"

    with KeyCard() as card:
        card.select()
        pairing_index, pairing_key = card.pair("KeycardDefaultPairing")
        card.open_secure_channel(pairing_index, pairing_key)

        pin = get_pin()

        while not card.verify_pin(pin):
            pin = get_pin()

        try:
            sig = card.sign_with_path(digest, path)
            return sig.signature
        finally:
            card.unpair(pairing_index)
PYEOF

# tools/bootloader-perso.py — called by CMake post-build (CMakeLists.txt line 300)
# Personalises the bootloader ELF with the public key. The bootloader binary is
# built by cmake --build; the script re-runs it with the official key bytes
# to compare the bootloader byte for byte.
# PATCH (Python 3.10): line 23: pathlib.Path(f.name).unlink() instead of
# pathlib.Path.unlink(f.name) — f.name is a str, not a Path object.
cat > "${WORK_DIR}/tools/bootloader-perso.py" <<'PYEOF'
# This tool is for development only, not to be used for releases

import argparse
import tempfile
import pathlib

from common import *

def main():
    parser = argparse.ArgumentParser(description='Replace the bootloader public key and convert ELF to bin')
    parser.add_argument('-p', '--public-key', help="the public key file")
    parser.add_argument('-e', '--elf', help="the bootloader ELF file")
    parser.add_argument('-o', '--output', help="the output binary file")
    args = parser.parse_args()

    with open(args.public_key) as f:
        pub_key = bytearray.fromhex(f.read())

    with tempfile.NamedTemporaryFile('wb', delete=False) as f:
        f.write(pub_key)
        f.close()
        replace_elf_section(args.elf, "header", f.name)
        pathlib.Path(f.name).unlink()

    elf_to_bin(args.elf, args.output)

if __name__ == "__main__":
    main()
PYEOF

# ── Dockerfile ───────────────────────────────────────────────────────────────

cat > "${WORK_DIR}/Dockerfile" <<'DOCKERFILE_EOF'
# ubuntu:22.04 pinned by digest (index digest, 2026-10-14)
FROM docker.io/library/ubuntu:22.04@sha256:5ec03bb3441e8b0bf3b4f9cd4629a1ae763010dc3035bb8da3ae6cf026486401

ARG VERSION
ARG APT_SNAPSHOT
ARG UV_VERSION
ARG PY_EXCLUDE_NEWER

ENV DEBIAN_FRONTEND=noninteractive

# ca-certificates comes first from the image's default archive (apt still checks
# the archive signature), then every source switches to the fixed Ubuntu snapshot.
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && sed -i -E "s#https?://(archive|security)\.ubuntu\.com/ubuntu/?#https://snapshot.ubuntu.com/ubuntu/${APT_SNAPSHOT}/#" /etc/apt/sources.list \
    && rm -rf /var/lib/apt/lists/*

RUN apt-get update && apt-get install -y --no-install-recommends \
        cmake \
        ninja-build \
        libpcsclite-dev \
        gcc \
        swig \
        curl \
        wget \
        ca-certificates \
        python3 \
        python3-dev \
        python3-pip \
        xz-utils \
        git \
    && rm -rf /var/lib/apt/lists/*

# Install uv (Python package manager used by keycard-shell's pyproject.toml)
RUN pip3 install --quiet "uv==${UV_VERSION}"

WORKDIR /build

# Clone keycard-shell at the requested version tag
RUN git clone --depth 1 --branch "v${VERSION}" \
        https://github.com/keycard-tech/keycard-shell.git /build/keycard-shell

WORKDIR /build/keycard-shell

# Install Python dependencies declared in pyproject.toml. Upstream ships no
# uv.lock, so resolution (here and in every later "uv run") is limited to
# packages published before the tag's commit date, or PY_EXCLUDE_NEWER if that is later.
RUN mkdir -p /etc/uv \
    && TAG_DATE="$(TZ=UTC git log -1 --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=%cd)" \
    && CUTOFF="$(printf '%s\n' "${TAG_DATE}" "${PY_EXCLUDE_NEWER}" | LC_ALL=C sort | tail -n 1)" \
    && echo "exclude-newer = \"${CUTOFF}\"" > /etc/uv/uv.toml \
    && cat /etc/uv/uv.toml
RUN uv venv && uv sync

# Overwrite the repo's Python tools with our inlined copies (from build context)
COPY tools/ /build/keycard-shell/tools/

# Generate a throwaway signing key pair (same method as CI)
# The 64-byte ECDSA signature at bytes 588-651 is skipped by firmware-hash.py,
# so the key content does not affect the reproducibility verdict.
RUN mkdir -p /build/keycard-shell/deployment \
    && openssl rand -hex 32 > /build/keycard-shell/deployment/fw-test-key.txt \
    && openssl rand -hex 64 > /build/keycard-shell/deployment/bootloader-pubkey.txt
# Toolchain is mounted from host at runtime to avoid a ~500 MB image layer.
# cmake configure + build run via docker run -v, not during image build.
DOCKERFILE_EOF

# ── download ARM GNU Toolchain to host (avoids 500 MB container layer) ────────
# Logic inlined from tools/download-toolchain.sh (upstream v1.3.0):
#   TOOLCHAIN_VERSION=15.2.rel1
#   filename=arm-gnu-toolchain-15.2.rel1-x86_64-arm-none-eabi.tar.xz
#   url=https://developer.arm.com/-/media/Files/downloads/gnu/15.2.rel1/binrel/${filename}
#       (redirects to armkeil.blob.core.windows.net)

TOOLCHAIN_ARCHIVE="${WORK_DIR}/toolchain.tar.xz"
TOOLCHAIN_EXTRACTED="arm-gnu-toolchain-15.2.rel1-x86_64-arm-none-eabi"
TOOLCHAIN_HOST="${WORK_DIR}/toolchain/arm-gnu-toolchain-15.2.rel1"

ws_info "Downloading ARM GNU Toolchain 15.2.rel1 (~148 MB)..."
# sha256 published by Arm next to the archive (.sha256asc)
ws_fetch "https://developer.arm.com/-/media/Files/downloads/gnu/15.2.rel1/binrel/arm-gnu-toolchain-15.2.rel1-x86_64-arm-none-eabi.tar.xz" \
    "${TOOLCHAIN_ARCHIVE}" "${TOOLCHAIN_SHA256}"
mkdir -p "${WORK_DIR}/toolchain"
tar -xf "${TOOLCHAIN_ARCHIVE}" -C "${WORK_DIR}/toolchain" \
    || ws_no_verdict "Toolchain extraction failed"
mv "${WORK_DIR}/toolchain/${TOOLCHAIN_EXTRACTED}" "${TOOLCHAIN_HOST}" \
    || ws_no_verdict "Toolchain move failed"
rm -f "${TOOLCHAIN_ARCHIVE}"

# ── build environment image (no toolchain layer) ─────────────────────────────

ws_info "Building container image ${IMAGE_TAG}..."
ws_track_image "${IMAGE_TAG}"
ws_ctr build \
    --build-arg VERSION="${VERSION}" \
    --build-arg APT_SNAPSHOT="${APT_SNAPSHOT}" \
    --build-arg UV_VERSION="${UV_VERSION}" \
    --build-arg PY_EXCLUDE_NEWER="${PY_EXCLUDE_NEWER}" \
    -t "${IMAGE_TAG}" \
    -f "${WORK_DIR}/Dockerfile" \
    "${WORK_DIR}" 2>&1 | tee "${WORK_DIR}/build.log" \
    || ws_no_verdict "Container build (clone, apt, uv) failed — see ${WORK_DIR}/build.log"

# Resolve to image ID so subsequent run calls never trigger a registry lookup
IMAGE_ID="$(ws_ctr images -q "${IMAGE_TAG}" 2>/dev/null | head -1)"
[[ -n "${IMAGE_ID}" ]] || ws_no_verdict "Image not found after build"
ws_info "Image ID: ${IMAGE_ID}"

# ── cmake configure + build (toolchain mounted from host) ────────────────────

mkdir -p "${WORK_DIR}/build-output"
# The default target builds every variant; shellos-btc.bin exists from v1.5.2. A release
# that publishes a Bitcoin-only binary the tag cannot build is a failed source build.
BUILT_FILES="build/shellos.bin build/shellos-bootloader.bin build/shellos-bootloader.elf deployment/bootloader-pubkey.txt"
${BTC_PUBLISHED} && BUILT_FILES="${BUILT_FILES} build/shellos-btc.bin"
ws_info "Running cmake configure + build (toolchain mounted, no network, ~5 min)..."
# Only a compiler or linker error, or a published variant the tag does not build, says
# something about the source. Any other failure (runtime, kill, disk, tool) is no verdict.
cmake_failed() {
    local infra='No space left on device|Disk quota exceeded|Cannot allocate memory|(^|[[:space:]])Killed([[:space:]]|$)'
    local src='\.(c|h|s|S):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|multiple definition of|region .* overflowed by|cannot stat .build/shellos'
    local log="${WORK_DIR}/cmake.log" hit
    if ! grep -qE "${infra}" "${log}" && hit="$(grep -m1 -E "${src}" "${log}")"; then
        ws_error "cmake build failed: ${hit:0:200}"
        ws_write_yaml ftbfs "cmake build of tag v${VERSION} failed: ${hit:0:200}" "${HASHES[@]}"
        exit "${WS_EXIT_FAIL}"
    fi
    ws_no_verdict "cmake build failed without a compiler or linker error, see ${log}"
}
ws_track_container "${RUN_NAME}"
ws_ctr run --rm --name "${RUN_NAME}" --network none \
    -v "${TOOLCHAIN_HOST}:/build/keycard-shell/toolchain/arm-gnu-toolchain-15.2.rel1:ro" \
    -v "${WORK_DIR}/build-output:/output:rw" \
    "${IMAGE_ID}" \
    sh -c "cd /build/keycard-shell && cmake --preset release && cmake --build --preset release && cp ${BUILT_FILES} /output/" \
    2>&1 | tee "${WORK_DIR}/cmake.log" \
    || cmake_failed

# ── gather metadata ───────────────────────────────────────────────────────────

ws_info "Getting commit hash..."
COMMIT="$(ws_ctr run --rm "${IMAGE_ID}" \
    sh -c "git -C /build/keycard-shell rev-parse HEAD")" || ws_no_verdict "could not read the commit"
PY_CUTOFF="$(ws_ctr run --rm "${IMAGE_ID}" cut -d'"' -f2 /etc/uv/uv.toml)" || ws_no_verdict "could not read the Python package cutoff"

APP_HASH="$(ws_sha256 "${APP_BIN}")"
RELEASE_DATE="$(basename "${APP_BIN}" | grep -oE '[0-9]{8}' | head -1 || true)"
FW_NAME="$(basename "${FW_BIN}")"
OUT="${WORK_DIR}/build-output"

# Two byte ranges of a file (before / after the 64 bytes at 588-651).
chunks() {
    ws_ctr run --rm -v "$1:/f.bin:ro" "${IMAGE_ID}" sh -c "
        dd if=/f.bin bs=1 count=588 2>/dev/null | sha256sum | cut -d' ' -f1
        dd if=/f.bin bs=1 skip=652  2>/dev/null | sha256sum | cut -d' ' -f1"
}
# A file downloaded from the release must have the checksum upstream publishes for it; if
# not, the file is bad and there is no verdict. A --binary file is compared as supplied.
check_published() {  # official-file name-regex hash
    [[ -n "${SUMS}" && "$1" == "${WORK_DIR}/official/"* ]] || return 0
    local want
    want="$(grep -m1 -E "^[0-9a-f]{64}  $2\$" "${SUMS}" | cut -c1-64 || true)"
    if [[ -z "${want}" ]]; then
        ws_warn "${SUMS##*/} lists no checksum for ${1##*/}"
    elif [[ "${want}" == "$3" ]]; then
        ws_info "${1##*/}: matches upstream's published checksum ${want}"
    else
        ws_no_verdict "${1##*/} fails upstream's published checksum: expected ${want}, got $3"
    fi
}
# On a mismatch only: differing bytes as "offset official built" (offset from 0, bytes in
# octal), without the 64 bytes at 588-651 when $4 is "skip". Goes to a file; evidence only.
DIFF_FILE="${WORK_DIR}/diff_full.txt"
add_diff() {  # name official built [skip]
    {
        echo "# $1: official $(stat -c %s "$2") bytes, built $(stat -c %s "$3") bytes"
        ws_ctr run --rm -v "$2:/o.bin:ro" -v "$3:/b.bin:ro" "${IMAGE_ID}" sh -c \
            "cmp -l /o.bin /b.bin | awk -v s='${4:-}' '{o=\$1-1} s==\"\"||o<588||o>651 {print o,\$2,\$3}'"
    } >> "${DIFF_FILE}" 2>&1 || ws_no_verdict "could not write the diff for $1"
}
mark() { [[ "$1" == "$2" ]] && echo "1 (MATCHES)" || echo "0 (DOESN'T MATCH)"; }

# ── firmware, method 1: firmware-hash.py (Keycard's own tool) ────────────────

ws_info "Firmware method 1: firmware-hash.py on built and official binaries..."
fw_hash() {
    ws_ctr run --rm -v "$1:/f.bin:ro" "${IMAGE_ID}" \
        sh -c "cd /build/keycard-shell && uv run python tools/firmware-hash.py -b /f.bin"
}
BUILT_HASH="$(fw_hash "${OUT}/shellos.bin")"   || ws_no_verdict "firmware-hash.py failed on built firmware"
OFFICIAL_HASH="$(fw_hash "${FW_BIN}")"         || ws_no_verdict "firmware-hash.py failed on official firmware"

check_published "${FW_BIN}" "shellos-[0-9]{8}-${VERSION//./[.]}[.]bin" "${OFFICIAL_HASH}"

# ── firmware, method 2: dd over the same byte ranges ─────────────────────────

ws_info "Firmware method 2: dd chunks..."
DD_FW_BUILT="$(chunks "${OUT}/shellos.bin")" || ws_no_verdict "dd failed on built firmware"
DD_FW_OFFICIAL="$(chunks "${FW_BIN}")"       || ws_no_verdict "dd failed on official firmware"

FW_PASS=false
[[ "${BUILT_HASH}" == "${OFFICIAL_HASH}" && "${DD_FW_BUILT}" == "${DD_FW_OFFICIAL}" ]] && FW_PASS=true
${FW_PASS} || add_diff "${FW_NAME}" "${FW_BIN}" "${OUT}/shellos.bin" skip

# ── Bitcoin-only firmware: same two methods as the main firmware ─────────────
# Signed like the main firmware (production key in the release, throwaway key in our
# build), so the same 64 signature bytes at 588-651 are skipped.

BTC_PASS=true
BTC_LINES=()
if ${BTC_PUBLISHED}; then
    BTC_NAME="$(basename "${BTC_BIN}")"
    ws_info "Bitcoin-only firmware: firmware-hash.py and dd chunks..."
    BTC_BUILT_HASH="$(fw_hash "${OUT}/shellos-btc.bin")" || ws_no_verdict "firmware-hash.py failed on built Bitcoin-only firmware"
    BTC_OFFICIAL_HASH="$(fw_hash "${BTC_BIN}")"          || ws_no_verdict "firmware-hash.py failed on official Bitcoin-only firmware"
    DD_BTC_BUILT="$(chunks "${OUT}/shellos-btc.bin")"    || ws_no_verdict "dd failed on built Bitcoin-only firmware"
    DD_BTC_OFFICIAL="$(chunks "${BTC_BIN}")"             || ws_no_verdict "dd failed on official Bitcoin-only firmware"
    [[ "${BTC_BUILT_HASH}" == "${BTC_OFFICIAL_HASH}" && "${DD_BTC_BUILT}" == "${DD_BTC_OFFICIAL}" ]] || BTC_PASS=false
    check_published "${BTC_BIN}" "shellos-btc-[0-9]{8}-${VERSION//./[.]}[.]bin" "${BTC_OFFICIAL_HASH}"
    ${BTC_PASS} || add_diff "${BTC_NAME}" "${BTC_BIN}" "${OUT}/shellos-btc.bin" skip
    BTC_LINES=(
        "${BTC_NAME} - firmware-hash.py (skips signature bytes 588-651) - ${BTC_BUILT_HASH} - $(mark "${BTC_BUILT_HASH}" "${BTC_OFFICIAL_HASH}")"
        "${BTC_NAME} - dd bytes 0-587 (before signature) - $(head -1 <<< "${DD_BTC_BUILT}") - $(mark "$(head -1 <<< "${DD_BTC_BUILT}")" "$(head -1 <<< "${DD_BTC_OFFICIAL}")")"
        "${BTC_NAME} - dd bytes 652-end (after signature) - $(tail -1 <<< "${DD_BTC_BUILT}") - $(mark "$(tail -1 <<< "${DD_BTC_BUILT}")" "$(tail -1 <<< "${DD_BTC_OFFICIAL}")")"
    )
fi

# ── bootloader: rebuild with the official key bytes, compare whole files ─────
# The bootloader is unsigned; bytes 588-651 hold the 64-byte firmware
# verification key that bootloader-perso.py writes from deployment/
# bootloader-pubkey.txt. Upstream's release workflow fills that file with random bytes
# (openssl rand -hex 64, read at v1.4.0 to v1.5.4), so the published key is not the production key and differs per
# release. Our build used its own random bytes, so we copy the official
# file's 64 bytes into a key file, personalise our own bootloader ELF with it,
# and require the result to equal the official file byte for byte.

BL_PASS=true
BL_LINES=()
if ${BL_PUBLISHED}; then
    BL_NAME="$(basename "${BL_BIN}")"
    OUR_KEY="$(tr -d ' \n' < "${OUT}/bootloader-pubkey.txt")"
    [[ "$(od -An -v -tx1 -j588 -N64 "${OUT}/shellos-bootloader.bin" | tr -d ' \n')" == "${OUR_KEY}" ]] \
        || ws_no_verdict "Built bootloader key is not at bytes 588-651; layout changed"
    od -An -v -tx1 -j588 -N64 "${BL_BIN}" | tr -d ' \n' > "${OUT}/official-bootloader-key.txt"
    ws_info "Bootloader: personalising our ELF with the official key bytes..."
    ws_ctr run --rm \
        -v "${TOOLCHAIN_HOST}:/build/keycard-shell/toolchain/arm-gnu-toolchain-15.2.rel1:ro" \
        -v "${OUT}:/output:rw" "${IMAGE_ID}" sh -c "
        cd /build/keycard-shell && cp /output/shellos-bootloader.elf /tmp/bl.elf &&
        OBJCOPY=/build/keycard-shell/toolchain/arm-gnu-toolchain-15.2.rel1/bin/arm-none-eabi-objcopy \
        uv run python tools/bootloader-perso.py -p /output/official-bootloader-key.txt \
            -e /tmp/bl.elf -o /output/shellos-bootloader-official-key.bin" \
        2>&1 | tee -a "${WORK_DIR}/build.log" || ws_no_verdict "bootloader-perso.py failed"
    BL_OFFICIAL_SHA="$(ws_sha256 "${BL_BIN}")"
    check_published "${BL_BIN}" "shellos-bootloader-[0-9]{8}-${VERSION//./[.]}[.]bin" "${BL_OFFICIAL_SHA}"
    BL_REBUILT_SHA="$(ws_sha256 "${OUT}/shellos-bootloader-official-key.bin")"
    DD_BL_BUILT="$(chunks "${OUT}/shellos-bootloader.bin")" || ws_no_verdict "dd failed on built bootloader"
    DD_BL_OFFICIAL="$(chunks "${BL_BIN}")"                  || ws_no_verdict "dd failed on official bootloader"
    [[ "${BL_REBUILT_SHA}" == "${BL_OFFICIAL_SHA}" && "${DD_BL_BUILT}" == "${DD_BL_OFFICIAL}" ]] || BL_PASS=false
    ${BL_PASS} || add_diff "${BL_NAME} (built file has the official key bytes)" "${BL_BIN}" "${OUT}/shellos-bootloader-official-key.bin"
    BL_LINES=(
        "${BL_NAME} - whole file, our build + official key bytes 588-651 - ${BL_REBUILT_SHA} - $(mark "${BL_REBUILT_SHA}" "${BL_OFFICIAL_SHA}")"
        "${BL_NAME} - our build, dd bytes 0-587 - $(head -1 <<< "${DD_BL_BUILT}") - $(mark "$(head -1 <<< "${DD_BL_BUILT}")" "$(head -1 <<< "${DD_BL_OFFICIAL}")")"
        "${BL_NAME} - our build, dd bytes 652-end - $(tail -1 <<< "${DD_BL_BUILT}") - $(mark "$(tail -1 <<< "${DD_BL_BUILT}")" "$(tail -1 <<< "${DD_BL_OFFICIAL}")")"
    )
fi

# ── results block ─────────────────────────────────────────────────────────────

if ${FW_PASS} && ${BL_PASS} && ${BTC_PASS}; then VERDICT="reproducible"; else VERDICT="not_reproducible"; fi

FW_LINES=(
    "${FW_NAME} - firmware-hash.py (skips signature bytes 588-651) - ${BUILT_HASH} - $(mark "${BUILT_HASH}" "${OFFICIAL_HASH}")"
    "${FW_NAME} - dd bytes 0-587 (before signature) - $(head -1 <<< "${DD_FW_BUILT}") - $(mark "$(head -1 <<< "${DD_FW_BUILT}")" "$(head -1 <<< "${DD_FW_OFFICIAL}")")"
    "${FW_NAME} - dd bytes 652-end (after signature) - $(tail -1 <<< "${DD_FW_BUILT}") - $(mark "$(tail -1 <<< "${DD_FW_BUILT}")" "$(tail -1 <<< "${DD_FW_OFFICIAL}")")"
)
ALL_LINES=("${FW_LINES[@]}" "${BL_LINES[@]}" "${BTC_LINES[@]}")
MATCHES=0
for line in "${ALL_LINES[@]}"; do [[ "${line}" == *"1 (MATCHES)" ]] && MATCHES=$((MATCHES + 1)); done

DIFF_TEXT="$(
    printf '%s\n' "${ALL_LINES[@]}"
    ${BL_PUBLISHED} || echo "Bootloader: not published for v${VERSION}."
    ${BTC_PUBLISHED} || echo "Bitcoin-only firmware: not published for v${VERSION}."
    echo ""
    echo "SUMMARY"
    echo "total: ${#ALL_LINES[@]}"
    echo "matches: ${MATCHES}"
    echo "mismatches: $(( ${#ALL_LINES[@]} - MATCHES ))"
    echo ""
    echo "Tag: v${VERSION} (commit ${COMMIT}); tag signature not checked (verify with: git verify-tag v${VERSION})"
)"
ws_results_block keycard-shell N/A "${VERSION}" "${RELEASE_DATE}" "${VERDICT}" "${APP_HASH}" "${COMMIT}" "${DIFF_TEXT}"
[[ ! -s "${DIFF_FILE}" ]] || ws_diff_preview "${DIFF_FILE}"
echo "Publish appHash (the official file as downloaded); the hashes below are for reference."
echo "Official firmware sha256:   $(ws_sha256 "${FW_BIN}")"
${BL_PUBLISHED} && echo "Official bootloader sha256: ${BL_OFFICIAL_SHA}"
${BL_PUBLISHED} && echo "Official bootloader key bytes 588-651: $(cat "${OUT}/official-bootloader-key.txt")"
${BTC_PUBLISHED} && echo "Official Bitcoin-only firmware sha256: $(ws_sha256 "${BTC_BIN}")"
echo "Python packages: published before ${PY_CUTOFF}"
echo "Evidence: ${WORK_DIR}"

# ── COMPARISON_RESULTS.yaml ───────────────────────────────────────────────────

NOTES="Firmware: Keycard's firmware-hash.py over bytes 0-587 and 652-end of the padded
622592-byte image; bytes 588-651 (64-byte ECDSA signature) excluded, because the release
is signed with the production key and our build with a throwaway key. Cross-checked with dd.
Bootloader: unsigned. Bytes 588-651 hold the firmware verification key; our build is
personalised with the official file's 64 key bytes and must then equal the official
bootloader byte for byte (also dd-checked outside those bytes). Upstream's release workflow
(read at v1.4.0 to v1.5.4) fills the key with random bytes, so the published bootloader does not hold the production key.
Not checked: the firmware signatures, and those 64 key bytes.
Bitcoin-only firmware (when published): target shellos-btc.elf of the same build, compared
like the main firmware.
The Python tools are upstream's from v1.3.0; firmware-sign.py and bootloader-perso.py carry
a Python 3.10 pathlib patch."
${BL_PUBLISHED} || NOTES="${NOTES}
Release v${VERSION} publishes no bootloader binary; it was not compared."
${BTC_PUBLISHED} || NOTES="${NOTES}
Release v${VERSION} publishes no Bitcoin-only firmware; it was not compared."

if [[ "${VERDICT}" == reproducible ]]; then
    ws_write_yaml reproducible "${NOTES}" "${HASHES[@]}"
    exit "${WS_EXIT_OK}"
fi
ws_write_yaml not_reproducible "Firmware match: ${FW_PASS}; bootloader match: ${BL_PASS}; Bitcoin-only firmware match: ${BTC_PASS}.
${NOTES}" "${HASHES[@]}"
exit "${WS_EXIT_FAIL}"
