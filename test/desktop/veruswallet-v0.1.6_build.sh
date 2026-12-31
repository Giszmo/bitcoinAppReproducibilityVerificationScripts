#!/bin/bash
#
# veruswallet_build.sh - Verus Desktop (Linux AppImage) Reproducible Build Verifier
# Version: v0.1.6
# Last modified by: Danny Garcia, Carol (Buzz), Claude Code
# Last modified on: 2026-12-31
# Organization: WalletScrutiny.com
# Project: https://github.com/VerusCoin/Verus-Desktop
# LICENSE: MIT License
#
# TECHNICAL DISCLAIMER: provided for reproducible build verification only, without warranty of
# security, functionality or fitness for any purpose. Users assume all risks of running it.
# LEGAL DISCLAIMER: an independent verification tool, not affiliated with or endorsed by Verus.
# All trademarks belong to their respective owners.
#
# Method: ABS C12 (one standard for every developer, modelled on specterdesktop v0.3.2). One --type
#   per run, each with its own verdict, YAML and cast:
#     appimage (default)  the Desktop app. Built as upstream builds it: GUI, built-in plugins and
#                         Electron with the Node and yarn lockfiles the tag pins, around the OFFICIAL
#                         daemon releases (fetched, checked by pinned sha256, unpacked into
#                         assets/bin/linux64). Verdict: the official AppImage against ours, byte for
#                         byte. The unpacked runtime and SquashFS entries are evidence only.
#     verusd              VerusCoin's Verus-CLI-Linux release, rebuilt in VerusCoin's own builder
#                         image (steps from their 1.2.17-6 CI), git core.abbrev 7, then strip --strip-debug (that
#                         image's strip): verusd, verus, README, fetch scripts. Built in /verus, NOT a neutral
#                         folder: the official programs name that folder, and a difference that is only the build
#                         folder counts as reproducible (Luis, 2026-12-19). The output and the YAML notes say so.
#                         If all files match, a second build in the neutral /build shows what the folder changes:
#                         evidence only, never the verdict. It adds one full compile (about 12 minutes).
#     komodod             Komodo's linux tarball, rebuilt with zcutil/build.sh in ubuntu:20.04 at
#                         a neutral path (/komodo), then plain strip: komodod, komodo-cli, komodo-tx, wallet-utility.
#     pirated             Pirate's x86_64 CLI zip, rebuilt with upstream's ubuntu20.04-linux.Dockerfile
#                         (base pinned, test steps left out): pirated, pirate-cli, pirate-tor (Tor),
#                         pirate-i2pd (i2pd), pirate-networking.
#   A daemon verdict: every file of the official release that has a source is rebuilt and must be
#   identical, byte for byte. Files with no source (VerusID signatures, komodo.conf) are listed,
#   never counted as verified. The archive itself is not compared: it stores dates and owners.
#   Any difference, also one upstream could fix (file dates, mkfs time), is not_reproducible.
#
# Shared steps come from ws-rb-core 1.1.0, pinned by sha256. Usage: --help.
#

set -euo pipefail

SCRIPT_VERSION="v0.1.6"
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




APP_ID="veruswallet"
GH_REPO="VerusCoin/Verus-Desktop"
BASE_IMAGE="docker.io/library/debian@sha256:6f519a81440354a85eb592c5f32109ab80605f6b892455983a6f618bf87fabe9"   # bullseye
DEB_SNAP="20260825T000000Z"   # snapshot.debian.org as of the image's date: bullseye has left the live mirrors
VERUS_IMAGE="docker.io/asherd/verus-builders@sha256:f06e3f6e809f450143d4a00861a3abc0629b2d3fd3d6df8f000c5c3f688e3b1d"  # verus-debian-10
FOCAL_IMAGE="docker.io/library/ubuntu@sha256:8feb4d8ca5354def3d8fce243717141ce31e2c428701f6682bd2fafe15388214"   # 20.04
UBU_SNAP="20260825T000000Z"   # snapshot.ubuntu.com for the Komodo image: holds gcc-9 9.4.0-1ubuntu1~20.04.2, as the official komodod says
YARN_VERSION="1.22.22"
BUILDLOCK_REV="010ccd795bc19e2d7dfedd09e06b8f7dd6706e41"   # ws-buildlock 0.5.1
BUILDLOCK_SHA256="b6fd96c054761bece504948c85a2a51c05e29188dfcbc4765b01185ce436b21d"
APP_DIR="/verus-desktop"   # neutral: upstream publishes no build path
VERUS_DIR="/verus"   # upstream's folder, read from the official verusd; allowed for verusd only (Luis, 2026-12-19) and always reported
NEUTRAL_DIR="/build"   # second verusd build, evidence only; as long as /verus, so nothing in the files moves
KMD_DIR="/komodo"   # neutral: never the path read from the official komodod (upstream-fixable leak; diffs stay unaccounted)
APP_VERSION="" APP_ARCH="x86_64-linux-gnu" APP_TYPE="appimage" BINARY_PATH=""
JOBS="${WS_JOBS:-$(nproc 2>/dev/null || echo 4)}"
PHASE_TIMES="" PHASE_T0=$SECONDS
phase_done() { PHASE_TIMES+="${1}: $(( (SECONDS - PHASE_T0) / 60 )) min"$'\n'; PHASE_T0=$SECONDS; }

# What each Desktop release bundles. The daemon versions come from the official AppImage of that
# release: each daemon there is byte-identical to the named upstream release, whose asset is pinned here.
set_pins() {
    case "$1" in
        1.3.0)
            DESKTOP_REF="v1.3.0" DESKTOP_COMMIT="ca489e86c3d02d87f25e85e2726dcf34f8c2d062"
            VERUS_REF="v1.3.0" VERUS_COMMIT="b77518fcf5595a8af148f16035f0dbe7b27e845e"
            VERUS_REL="https://github.com/VerusCoin/VerusCoin/releases/download/v1.3.0/Verus-CLI-Linux-v1.3.0-x86_64.tgz"
            VERUS_REL_SHA="d701089cb0751ef502075fb88deb396769e44be42d39838fba17bc1f715dfff3"
            KMD_REF="v0.9.2-3" KMD_COMMIT="c425e8d9eec85a6783b61777d64f732a75011fd4"
            KMD_REL="https://github.com/GLEECBTC/komodo-daemon/releases/download/v0.9.2-3/komodo-0.9.2-3-linux.tar.gz"
            KMD_REL_SHA="b9996620d206dc8f35c57175ebf6cf11547a1140db4696b0b3af2a0aa8086dde"
            ARRR_REF="v6.0.14-b14db80" ARRR_COMMIT="b14db80bfc1a819b958e36d1e0127e94c395d445" ARRR_SUFFIX="b14db80"
            ARRR_REL="https://github.com/PirateNetwork/pirate/releases/download/v6.0.14-b14db80/pirate-cli-x86_64-linux-v6.0.14-b14db80.zip"
            ARRR_REL_SHA="d3e674042144e5d4e7e0370c3f7a4cd52ed110a398ec8496ef32c5e4d29473d3"
            ;;
        1.3.0-1)   # only verusd moved; Komodo and Pirate files are byte-identical to the 1.3.0 pins
            set_pins 1.3.0
            DESKTOP_REF="v1.3.0-1" DESKTOP_COMMIT="9d9bbd0c86a9e43856738c369ca12657ba245fb9"
            VERUS_REF="v1.3.0-1" VERUS_COMMIT="8c6b11a0fb6a7b14836ec194d8e19f63f273de6d"
            VERUS_REL="https://github.com/VerusCoin/VerusCoin/releases/download/v1.3.0-1/Verus-CLI-Linux-v1.3.0-1-x86_64.tgz"
            VERUS_REL_SHA="8dd1d50641f4e011720509bc56310edbd1b6a4fdbbb91fd30771565c35b03379"
            ;;
        1.3.0-3)   # only verusd moved again; there is no 1.3.0-2 pin
            set_pins 1.3.0
            DESKTOP_REF="v1.3.0-3" DESKTOP_COMMIT="fa23555a4e00dcf1cf9d0ecf52fd06610e1b501a"
            VERUS_REF="v1.3.0-3" VERUS_COMMIT="09f8bfa13d9ecc22133b29537c576e8c30af8a18"
            VERUS_REL="https://github.com/VerusCoin/VerusCoin/releases/download/v1.3.0-3/Verus-CLI-Linux-v1.3.0-3-x86_64.tgz"
            VERUS_REL_SHA="be2545c1174869d935e4a9f6f08c328f148db48959e44506216dcd4477bd87e3"
            ;;
        1.3.0-4)   # only verusd moved again; Komodo and Pirate files are byte-identical to the 1.3.0-3 app's
            set_pins 1.3.0
            DESKTOP_REF="v1.3.0-4" DESKTOP_COMMIT="54d5e227234f5906243ae342fbe4e531d3e8c303"
            VERUS_REF="v1.3.0-4" VERUS_COMMIT="f2a46339e93b99e85cc94d3dc156523cafe1837f"
            VERUS_REL="https://github.com/VerusCoin/VerusCoin/releases/download/v1.3.0-4/Verus-CLI-Linux-v1.3.0-4-x86_64.tgz"
            VERUS_REL_SHA="039f3c8dd9177eb4dd163045be4435e0cafb900456b1f94e3921269bbeef4349"
            ;;
        *) ws_invalid "Verus Desktop ${1} is not pinned in this script (known: 1.3.0, 1.3.0-1, 1.3.0-3, 1.3.0-4); its daemon versions must be read from that release first" ;;
    esac
}
VERUS_REPO="https://github.com/VerusCoin/VerusCoin.git"
KMD_REPO="https://github.com/GLEECBTC/komodo-daemon.git"   # was KomodoPlatform/komodo
ARRR_REPO="https://github.com/PirateNetwork/pirate.git"
NOSRC_RE='\.signature\.txt$|^komodo\.conf$'   # release files with no source: listed, never verified

show_help() {
    cat << 'EOF2'
veruswallet_build.sh - Verus Desktop (Linux x86_64) reproducible build verification, ABS C12

Usage: veruswallet_build.sh --version VERSION [--type appimage|verusd|komodod|pirated] [--binary FILE|DIR] [--arch x86_64-linux-gnu]

  --version  Verus Desktop version, e.g. 1.3.0-4 (required); it fixes the daemon versions too
  --type     appimage (default): Verus-Desktop-Linux-vX.Y.Z-x86_64.tgz, AppImage inside
             verusd:  the Verus-CLI-Linux-v*-x86_64.tgz release the app bundles; built in upstream's
                      folder /verus, then again in /build to show what the folder changes
             komodod: the komodo-*-linux.tar.gz release the app bundles
             pirated: the pirate-cli-x86_64-linux-v*.zip release the app bundles (Tor, i2pd included)
  --binary   the official file for --type (or a folder holding it); without it, it is downloaded
             from GitHub. Daemon releases must match the sha256 pinned here.
  --arch     x86_64-linux-gnu (only)

One --type per run, each with its own verdict. Needs podman or docker. With 10 jobs, 1.3.0-3 took
about 5 minutes for the app and 28 for verusd (it compiles twice; 14 GB of disk); WS_JOBS sets
the jobs. The report ends with the disk space used. Writes COMPARISON_RESULTS.yaml next to the
script; the workspace is a new folder in the current directory.
Exit: 0 reproducible, 1 not reproducible/ftbfs/no verdict, 2 bad parameters.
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
    [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9]+)?$ ]] || ws_invalid "Invalid --version '${APP_VERSION}' (expected e.g. 1.3.0 or 1.3.0-1)"
    case "$APP_ARCH" in
        x86_64-linux-gnu|x86_64-linux|x86_64|amd64|linux-x86_64) APP_ARCH="x86_64-linux-gnu" ;;
        *) ws_invalid "Unsupported --arch '${APP_ARCH}'; only x86_64-linux-gnu is implemented" ;;
    esac
    case "$APP_TYPE" in
        appimage|AppImage|tarball|tgz) APP_TYPE="appimage" ;;
        verusd|verus) APP_TYPE="verusd" ;;
        komodod|komodo) APP_TYPE="komodod" ;;
        pirated|pirate) APP_TYPE="pirated" ;;
        *) ws_invalid "Unsupported --type '${APP_TYPE}' (appimage, verusd, komodod or pirated)" ;;
    esac
    set_pins "$APP_VERSION"
    case "$APP_TYPE" in
        appimage) ASSET="Verus-Desktop-Linux-v${APP_VERSION}-x86_64.tgz" ;;
        verusd) ASSET="$(basename "$VERUS_REL")" ;;
        komodod) ASSET="$(basename "$KMD_REL")" ;;
        pirated) ASSET="$(basename "$ARRR_REL")" ;;
    esac
    if [[ -n "$BINARY_PATH" ]]; then
        [[ -e "$BINARY_PATH" ]] || ws_invalid "--binary ${BINARY_PATH} does not exist"
        BINARY_PATH="$(readlink -f "$BINARY_PATH")"
        if [[ -d "$BINARY_PATH" ]]; then
            [[ -f "$BINARY_PATH/$ASSET" ]] || ws_invalid "no ${ASSET} in ${BINARY_PATH}"
            BINARY_PATH="$BINARY_PATH/$ASSET"
        fi
    fi
}

die_build() {   # STEP LOG: ftbfs only for a compiler, linker or bundler error, with no sign of a network, host or resource problem
    # curl: (3) is left out: VerusCoin's dependency fetch prints it for every package, also in good builds.
    local hit
    hit="$(grep -m1 -E 'curl: \(([0-24-9]|[0-9]{2,})\)|Could not resolve|Temporary failure|Connection (timed out|refused|reset)|Failed to fetch|Unable to connect|No space left|Disk quota exceeded|Cannot allocate memory|virtual memory exhausted|out of memory|(^|[^A-Za-z])Killed([^A-Za-z]|$)|signal terminated program|signal: 9|internal compiler error|ETIMEDOUT|ECONNRESET|EAI_AGAIN|ENOTFOUND|socket hang up|Error: getaddrinfo|503 Service|502 Bad Gateway|429 Too Many|toomanyrequests' "$2" 2>/dev/null || true)"
    [[ -z "$hit" ]] || ws_no_verdict "$1 failed, not shown to be the source's fault: ${hit:0:200}. See $2"
    FAIL_LINE="$(grep -m1 -E '\.(c|cc|cpp|cxx|h|hpp|inc|ipp|s|S):[0-9]+(:[0-9]+)?: ([Ff]atal )?[Ee]rror:|undefined reference to|multiple definition of|error\[E[0-9]{4}\]|error TS[0-9]+|Failed to compile|SyntaxError: ' "$2" 2>/dev/null | cut -c1-200 || true)"
    [[ -n "$FAIL_LINE" ]] || ws_no_verdict "$1 failed without a compiler, linker or bundler error. See $2"
    FAIL_STEP="$1"
    VERDICT=ftbfs
}

# tools SCRIPT ARGS...: shell in the tools image, workspace at /w.
tools() { local s="$1"; shift; ws_ctr run --rm -e HOME=/tmp -v "$W:/w" -w /w --entrypoint sh "$TOOLS_IMG" -c "$s" sh "$@" < /dev/null; }
# readelf: where the SquashFS of the AppImage $1 starts (end of the runtime's section headers).
OFF_SH='off="$(readelf -h "$1" | awk "/Start of section headers/ {o = \$5} /Size of section headers/ {s = \$5} /Number of section headers/ {n = \$5} END {print o + s * n}")"'
# One line per entry: type, mode, path, link target or sha256. Times and owners are left out.
MANIFEST_SH='cd "$1" && find . -mindepth 1 \( -type l -printf "l %m %p -> %l\n" \) -o \( -type d -printf "d %m %p\n" \) -o \( -type f -printf "f %m %p\n" \) -o -printf "? %m %p\n" | LC_ALL=C sort
  find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum | sed "s/^/h /"'

# official FILE URL [SHA256]: the official release file into $W/official, from --binary or the URL.
# A pinned sha256 that does not match is no verdict.
official() {
    local f="$W/official/$1"
    if [[ -n "$BINARY_PATH" && "$1" == "$ASSET" ]]; then
        cp "$BINARY_PATH" "$f"
        echo "Using provided file: $BINARY_PATH"
        [[ -z "${3:-}" || "$(ws_sha256 "$f")" == "$3" ]] || ws_no_verdict "$BINARY_PATH is not the pinned $1 (sha256 $3)"
    else
        ws_fetch "$2" "$f" "${3:-}"
        echo "Downloaded $1"
    fi
    echo "  sha256 $(ws_sha256 "$f")"
}

# release NAME: official daemon release NAME, checked by its pinned sha256, unpacked into $W/rel/NAME
# with the file list the release has. Verus: its inner tar.gz must be the one its signature.txt names.
release() {
    local n="$1" u s f h
    case "$n" in
        verusd) u="$VERUS_REL" s="$VERUS_REL_SHA" ;;
        komodod) u="$KMD_REL" s="$KMD_REL_SHA" ;;
        pirated) u="$ARRR_REL" s="$ARRR_REL_SHA" ;;
    esac
    f="$(basename "$u")"
    official "$f" "$u" "$s"
    mkdir -p "$W/rel/$n" "$W/rel/x-$n"
    case "$n" in
        verusd)
            tools 'tar --no-same-owner -xzf "/w/official/$1" -C /w/rel/x-verusd' "$f" || ws_no_verdict "could not unpack $f"
            local in="${f%.tgz}.tar.gz"
            [[ -f "$W/rel/x-verusd/$in" ]] || ws_no_verdict "$f holds no $in"
            h="$(grep -o '"hash": *"[0-9a-f]\{64\}"' "$W/rel/x-verusd/$in.signature.txt" 2>/dev/null | grep -o '[0-9a-f]\{64\}' || true)"
            [[ "$h" == "$(ws_sha256 "$W/rel/x-verusd/$in")" ]] || ws_no_verdict "$in is not the file its signature.txt names (${h:-no hash})"
            tools 'tar --no-same-owner -xzf "/w/rel/x-verusd/$1" -C /w/rel/x-verusd && cp -p /w/rel/x-verusd/verus-cli/* /w/rel/verusd/' "$in" \
                || ws_no_verdict "could not unpack $in" ;;
        komodod)
            tools 'tar --no-same-owner -xzf "/w/official/$1" -C /w/rel/komodod' "$f" || ws_no_verdict "could not unpack $f" ;;
        pirated)
            tools 'unzip -q "/w/official/$1" -d /w/rel/x-pirated && cp -p /w/rel/x-pirated/*/* /w/rel/pirated/' "$f" \
                || ws_no_verdict "could not unpack $f" ;;
    esac
    [[ -n "$(ls -A "$W/rel/$n")" ]] || ws_no_verdict "$f unpacked to nothing"
}

# compare_files OFFICIAL OURS: every file of the official release, byte for byte against ours.
# Sets CMP_TABLE, CMP_DIFF (differs or missing), CMP_MATCH, CMP_NOSRC.
compare_files() {
    local f o b
    CMP_TABLE="" CMP_DIFF=0 CMP_MATCH=0 CMP_NOSRC=""
    while IFS= read -r f; do
        o="$(ws_sha256 "$1/$f")"
        if [[ "$f" =~ $NOSRC_RE ]]; then
            CMP_TABLE+="no source  $f $o"$'\n'; CMP_NOSRC+="$f "
        elif [[ ! -f "$2/$f" ]]; then
            CMP_TABLE+="MISSING    $f official ${o}, not built"$'\n'; CMP_DIFF=$((CMP_DIFF + 1))
        elif b="$(ws_sha256 "$2/$f")" && [[ "$o" == "$b" ]]; then
            CMP_TABLE+="match      $f $o"$'\n'; CMP_MATCH=$((CMP_MATCH + 1))
        else
            CMP_TABLE+="DIFFERS    $f official ${o} ours ${b}"$'\n'; CMP_DIFF=$((CMP_DIFF + 1))
        fi
    done < <(cd "$1" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
    printf '%s' "$CMP_TABLE" > "$W/out/compare.txt"
    printf '%s' "$CMP_TABLE"
}

main() {
    ws_refuse_root
    parse_args "$@"
    ws_install_traps
    ws_results_init
    ws_engine
    ws_workspace "$APP_ID" "$APP_VERSION" "$APP_TYPE"
    W="$WS_WORKDIR"
    local tag; tag="$(ws_sanitize "$WS_RUN_ID")"
    TOOLS_IMG="localhost/ws-veruswallet-tools:${tag}" KMD_IMG="localhost/ws-veruswallet-kmd:${tag}"
    VERDICT="" FAIL_STEP="" FAIL_LINE="" DIFF_TEXT="" COMMIT="" REF="" SIG_NOTE="" EXTRA="" FOLDER_NOTE=""
    BUILT_HASH="N/A" OFF_BIN_HASH="N/A" CMP_TABLE="" CMP_DIFF=0 CMP_MATCH=0 CMP_NOSRC=""
    mkdir -p "$W/out" "$W/src" "$W/official" "$W/rel" "$W/ours"
    echo "Type: ${APP_TYPE}. Jobs: ${JOBS}"
    BFLAGS=(--no-cache)
    [[ "$WS_ENGINE" == docker ]] || BFLAGS+=(--force-rm --layers=false)

    # ---- Tools image: also the app build image (Debian 11, as the shipped native addon's GCC says) ----
    ws_section "Images"
    mkdir "$W/img-tools"
    cat > "$W/img-tools/Dockerfile" <<EOD
FROM ${BASE_IMAGE}
RUN rm -f /etc/apt/sources.list.d/* && for s in "debian ${DEB_SNAP} bullseye" "debian ${DEB_SNAP} bullseye-updates" \
    "debian-security ${DEB_SNAP} bullseye-security"; do set -- \$s; echo "deb http://snapshot.debian.org/archive/\$1/\$2 \$3 main"; done > /etc/apt/sources.list
RUN apt-get -o Acquire::Check-Valid-Until=false update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -yqq --no-install-recommends \
    build-essential python3 git ca-certificates curl squashfs-tools binutils file unzip xz-utils && rm -rf /var/lib/apt/lists/*
EOD
    ws_track_image "$TOOLS_IMG"
    ws_ctr build "${BFLAGS[@]}" -t "$TOOLS_IMG" "$W/img-tools" < /dev/null > "$W/out/image-tools.log" 2>&1 \
        || ws_no_verdict "could not build the tools image. See $W/out/image-tools.log"
    case "$APP_TYPE" in
        verusd) ws_ctr pull "$VERUS_IMAGE" > /dev/null || ws_no_verdict "could not pull $VERUS_IMAGE" ;;
        komodod)
            # Komodo's own CI package list, on Ubuntu 20.04 (the official komodod says GCC 9.4.0-1ubuntu1~20.04.2).
            mkdir "$W/img-kmd"
            cat > "$W/img-kmd/Dockerfile" <<EOD
FROM ${FOCAL_IMAGE}
# ca-certificates only (for https to the snapshot; never in the build output), then every package from the dated snapshot.
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -yqq --no-install-recommends ca-certificates \
    && for p in focal focal-updates focal-security; do echo "deb https://snapshot.ubuntu.com/ubuntu/${UBU_SNAP} \$p main restricted universe"; done > /etc/apt/sources.list \
    && rm -rf /var/lib/apt/lists/*
RUN apt-get -o Acquire::Check-Valid-Until=false update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -yqq build-essential pkg-config libc6-dev m4 \
    g++-multilib autoconf libtool libncurses-dev unzip wget bsdmainutils automake curl libcurl4-gnutls-dev cmake \
    libsodium-dev git python3 python3-zmq zlib1g-dev ca-certificates && rm -rf /var/lib/apt/lists/*
EOD
            ws_track_image "$KMD_IMG"
            ws_ctr build "${BFLAGS[@]}" -t "$KMD_IMG" "$W/img-kmd" < /dev/null > "$W/out/image-kmd.log" 2>&1 \
                || ws_no_verdict "could not build the Komodo build image. See $W/out/image-kmd.log" ;;
    esac
    phase_done "images"

    # ---- Official file, then the source of what this type rebuilds ----
    ws_section "Official release"
    local r want
    case "$APP_TYPE" in
        appimage)
            official "$ASSET" "https://github.com/${GH_REPO}/releases/download/v${APP_VERSION}/${ASSET}"
            r="https://github.com/${GH_REPO}.git" REF="$DESKTOP_REF" want="$DESKTOP_COMMIT" ;;
        verusd) release verusd; r="$VERUS_REPO" REF="$VERUS_REF" want="$VERUS_COMMIT" ;;
        komodod) release komodod; r="$KMD_REPO" REF="$KMD_REF" want="$KMD_COMMIT" ;;
        pirated) release pirated; r="$ARRR_REPO" REF="$ARRR_REF" want="$ARRR_COMMIT" ;;
    esac
    APP_HASH="$(ws_sha256 "$W/official/$ASSET")"
    phase_done "official release"
    ws_section "Source"
    ws_git_checkout "$TOOLS_IMG" "$r" "$REF" "$W/src/$APP_TYPE"
    [[ "$WS_COMMIT" == "$want" ]] || ws_no_verdict "tag ${REF} of ${r} is now ${WS_COMMIT}, not the pinned ${want}"
    COMMIT="$WS_COMMIT" TAG_TYPE="$WS_TAG_TYPE"
    S="$W/src/$APP_TYPE"
    phase_done "source"

    case "$APP_TYPE" in
        appimage) run_appimage ;;
        verusd) run_verusd ;;
        komodod) run_komodod ;;
        pirated) run_pirated ;;
    esac

    # ---- build-lock.json (GitLab #1000): lockfiles of the checkout; never changes the verdict ----
    BL_NOTE="not made"
    if [[ "$VERDICT" != ftbfs ]]; then
        ws_section "Build record (ws-buildlock; verdict unaffected)"
        if tools 'curl -fsSL --max-time 60 -o /w/out/ws-buildlock.sh "$1"' \
            "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
            && [[ "$(ws_sha256 "$W/out/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then
            # --platform as the verification form has it: desktop verifications are linux, windows or macos.
            if tools 'export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0="*"
                bash /w/out/ws-buildlock.sh --out /w/bl-staging --src "/w/src/$4" --app-id "$1" --version "$2" --platform linux --commit "$3"' \
                "$APP_ID" "$APP_VERSION" "$COMMIT" "$APP_TYPE" > "$W/out/build-lock.log" 2>&1 \
                && grep -q "\"commit\":\"${COMMIT}\"" "$W/bl-staging/build-lock.json" 2>/dev/null; then
                local n; n="$(tools 'python3 -c "import json, sys; d = json.load(open(sys.argv[1])); print(len(d.get(\"lockfiles\") or []), len(d.get(\"artifacts\") or []))" "$1"' /w/bl-staging/build-lock.json 2>/dev/null || true)"
                mv -T "$W/bl-staging" "$W/build-lock"
                BL_NOTE="build-lock/build-lock.json, sha256 $(ws_sha256 "$W/build-lock/build-lock.json"), lockfiles: ${n% *}, artifacts: ${n#* }"
                # An empty record is kept: the verification form asks for the file (Danny, 2026-12-25).
                [[ "$n" != "0 0" ]] || BL_NOTE+=$'\n'"  It is empty because ${REF} has no lockfile that ws-buildlock reads. That does not mean there are no dependencies."
                ws_ok "$BL_NOTE"
            else ws_warn "No usable build-lock.json; see $W/out/build-lock.log"; fi
        else ws_warn "build-lock skipped: no ws-buildlock.sh with sha256 ${BUILDLOCK_SHA256}"; fi
    fi
    report
}

# ---- appimage: the app around the official daemons; verdict = the AppImage, byte for byte ----
run_appimage() {
    local ai="Verus-Desktop-v${APP_VERSION}-x86_64.AppImage" n o f
    tools 'tar --no-same-owner -xzf "/w/official/$1" -C /w/official' "$ASSET" || ws_no_verdict "could not unpack $ASSET"
    [[ -f "$W/official/$ai" ]] || ws_no_verdict "${ai} not found in ${ASSET}"
    OFF_BIN_HASH="$(ws_sha256 "$W/official/$ai")"
    SIG_NOTE="no ${ai}.signature.txt next to it"
    if [[ -f "$W/official/${ai}.signature.txt" ]]; then
        local sh; sh="$(grep -o '"hash": *"[0-9a-f]\{64\}"' "$W/official/${ai}.signature.txt" | grep -o '[0-9a-f]\{64\}' || true)"
        [[ "$sh" == "$OFF_BIN_HASH" ]] || ws_no_verdict "${ai} is ${OFF_BIN_HASH}, but its signature.txt names ${sh:-no hash}"
        SIG_NOTE="signature.txt (signer $(grep -o '"signer": *"[^"]*"' "$W/official/${ai}.signature.txt" | cut -d'"' -f4)) names this AppImage's sha256; the VerusID signature itself is not checked"
    fi
    echo "Official AppImage: ${OFF_BIN_HASH}; ${SIG_NOTE}"
    tools "$OFF_SH"'
        head -c "$off" "$1" > /w/out/runtime-official.bin && unsquashfs -no-xattrs -q -n -o "$off" -d /w/cmp-official "$1" > /dev/null' \
        "/w/official/$ai" || ws_no_verdict "could not unpack the official AppImage"
    local OFF_L="$W/cmp-official/resources/app/assets/bin/linux64"
    [[ -d "$OFF_L" ]] || ws_no_verdict "the official AppImage has no resources/app/assets/bin/linux64"

    # Official daemon releases, pinned, into assets/bin/linux64. Content and file modes come only from
    # the releases, never from the official AppImage under test; a mode the packaging changes shows in the diff.
    ws_section "Official daemons for assets/bin/linux64"
    for n in verusd komodod pirated; do release "$n"; done
    local L="$W/linux64"
    mkdir -p "$L"
    for n in verusd komodod pirated; do cp -a "$W/rel/$n" "$L/$n"; done
    (cd "$OFF_L" && find . -type f | LC_ALL=C sort) > "$W/out/bin-official.txt"
    (cd "$L" && find . -type f | LC_ALL=C sort) > "$W/out/bin-releases.txt"
    if diff "$W/out/bin-official.txt" "$W/out/bin-releases.txt" > "$W/out/bin-lists.diff"; then
        EXTRA="the official AppImage's linux64 holds exactly the files of the three releases"
    else
        EXTRA="the official AppImage's linux64 and the three releases list different files (out/bin-lists.diff)"
    fi
    echo "$EXTRA"
    phase_done "daemon releases"

    ws_section "Build the app (Desktop ${DESKTOP_REF})"
    cat > "$W/out/app-build.sh" <<EOD
set -euo pipefail
export HOME=/tmp/home && mkdir -p "\$HOME"
cd "${APP_DIR}"
echo "=== STAGE node"; . scripts/useBuildNode.sh
npm install -g --prefix /tmp/yarn "yarn@${YARN_VERSION}" > /dev/null && export PATH="/tmp/yarn/bin:\$PATH"
echo "node \$(node --version), yarn \$(yarn --version), gcc \$(gcc -dumpfullversion)"
echo "=== STAGE gui"
( cd gui/Verus-Desktop-GUI/react && yarn install --frozen-lockfile --non-interactive \\
  && NODE_OPTIONS=--openssl-legacy-provider yarn run build && rm -rf node_modules )
echo "=== STAGE plugins"; bash scripts/buildBuiltinPlugins.sh
echo "=== STAGE app"; yarn install --frozen-lockfile --non-interactive
# Native addons compiled at install use Node 22's headers (C++17). The official secp256k1 addon.node is the
# C++20 build against the app's Electron headers (tested 2026-12-07: byte for byte), so each one is rebuilt
# for the Electron version the lockfile pins, the runtime that loads it.
echo "=== STAGE native"
EV="\$(node -p 'require("./node_modules/electron/package.json").version')"
GYP="\$(dirname "\$(dirname "\$(command -v node)")")/lib/node_modules/npm/node_modules/node-gyp/bin/node-gyp.js"
find node_modules -path '*/build/Release/*.node' ! -path '*/obj.target/*' | sed 's|/build/Release/[^/]*\$||' | LC_ALL=C sort -u | while IFS= read -r d; do
  echo "rebuild \$d for Electron \$EV"
  ( cd "\$d" && node "\$GYP" rebuild --target="\$EV" --dist-url=https://artifacts.electronjs.org/headers/dist )
  sha256sum "\$d"/build/Release/*.node
done
rm -rf assets/bin/linux64 && mkdir -p assets/bin && cp -a /linux64 assets/bin/linux64
echo "=== STAGE package"; yarn run dist
ls -l dist
EOD
    if ! ws_ctr run --rm --user 0:0 -v "$S:${APP_DIR}" -v "$L:/linux64:ro" -v "$W/out/app-build.sh:/app-build.sh:ro" \
        --entrypoint bash "$TOOLS_IMG" /app-build.sh < /dev/null > "$W/out/build-app.log" 2>&1; then
        die_build "app build ($(grep '^=== STAGE ' "$W/out/build-app.log" | tail -1 | cut -c11-))" "$W/out/build-app.log"
        phase_done "app"
        return
    fi
    phase_done "app"

    ws_section "Compare the AppImages"
    [[ -f "$S/dist/$ai" ]] || ws_no_verdict "electron-builder made no dist/${ai} ($(ls "$S/dist" 2>/dev/null | tr '\n' ' '))"
    cp "$S/dist/$ai" "$W/ours/$ai"
    BUILT_HASH="$(ws_sha256 "$W/ours/$ai")"
    echo "AppImage: official ${OFF_BIN_HASH}, ours ${BUILT_HASH}"
    if [[ "$BUILT_HASH" == "$OFF_BIN_HASH" ]]; then
        VERDICT=reproducible DIFF_TEXT="(none: our AppImage is the official file, byte for byte)"
        phase_done "compare"
        return
    fi
    # Evidence only, never the verdict: what differs inside.
    VERDICT=not_reproducible
    tools "$OFF_SH"'
        head -c "$off" "$1" > /w/out/runtime-built.bin && unsquashfs -no-xattrs -q -n -o "$off" -d /w/cmp-built "$1" > /dev/null' \
        "/w/ours/$ai" || ws_no_verdict "could not unpack our AppImage"
    RUNTIME_SAME=no
    [[ "$(ws_sha256 "$W/out/runtime-official.bin")" != "$(ws_sha256 "$W/out/runtime-built.bin")" ]] || RUNTIME_SAME=yes
    for o in official built; do
        tools "$MANIFEST_SH" "/w/cmp-$o" > "$W/out/manifest-$o.txt" || ws_no_verdict "could not list the $o AppImage"
    done
    { [[ "$RUNTIME_SAME" == yes ]] || echo "runtime: the ELF runtime before the SquashFS differs"
      diff "$W/out/manifest-official.txt" "$W/out/manifest-built.txt" | grep '^[<>]' || true; } > "$W/out/diff-manifest.txt"
    N_DIFF="$(grep -c '^[<>]' "$W/out/diff-manifest.txt" || true)"
    for o in "official/$ai" "ours/$ai"; do
        tools "$OFF_SH"'; echo "$1 (SquashFS at $off): $(unsquashfs -s -o "$off" "$1" | grep -E "Creation|Compression|Block size|inodes" | tr "\n" ";")"' \
            "/w/$o" >> "$W/out/superblocks.txt" 2>/dev/null || true
    done
    if [[ "$RUNTIME_SAME" == yes && "$N_DIFF" == 0 ]]; then
        echo "runtime and every unpacked entry match; only SquashFS metadata (times) differs" >> "$W/out/diff-manifest.txt"
        cat "$W/out/superblocks.txt" >> "$W/out/diff-manifest.txt" 2>/dev/null || true
    fi
    DIFF_TEXT="$(ws_diff_preview "$W/out/diff-manifest.txt")"
    EXTRA+=$'\n'"Evidence: runtime bytes equal: ${RUNTIME_SAME}; unpacked entries differing (type, mode, link, sha256): ${N_DIFF}"
    phase_done "compare"
}

# ---- verusd: steps of VerusCoin's 1.2.17-6 CI (build:linux) in their builder image, in upstream's folder ----
# The version string takes a 7-digit commit (core.abbrev 7); the release has no debug sections (strip --strip-debug).
# verus_build SRC DIR LOG: the only build command for verusd. Both builds run it; only DIR differs.
verus_build() {
    ws_ctr run --rm --user 0:0 -e HOME=/root -v "$1:$2" -w "$2" --entrypoint bash \
        "$VERUS_IMAGE" -c "git config --global core.abbrev 7 && git config --global --add safe.directory $2 && zcutil/build.sh -j${JOBS}" \
        < /dev/null > "$3" 2>&1
}
verus_strip() {   # SRC OUT LOG
    ws_ctr run --rm --user 0:0 -v "$1:/v" -v "$2:/o" -w /v/src --entrypoint bash "$VERUS_IMAGE" -c '
        for b in verusd verus; do strip --strip-debug -o /o/$b $b || exit 1; done' < /dev/null > "$3" 2>&1
}
run_verusd() {
    local O="$W/ours/verus-cli" n
    n="$( { grep -a -o -F "${VERUS_DIR}/" "$W/rel/verusd/verusd" || true; } | wc -l)"
    FOLDER_NOTE="Build folder: ${VERUS_DIR}, upstream's own, not a neutral one. The official verusd names ${VERUS_DIR}/ ${n// /} times, and WalletScrutiny counts a difference that is only the build folder as reproducible."
    ws_section "Build verusd (VerusCoin ${VERUS_REF}) in ${VERUS_DIR}"
    echo "$FOLDER_NOTE"
    cp -a "$S" "$W/src-neutral" || ws_no_verdict "could not copy the source"   # untouched copy for the second build
    if ! verus_build "$S" "$VERUS_DIR" "$W/out/build-verus.log"; then
        die_build "verusd build" "$W/out/build-verus.log"; phase_done "verusd"; return
    fi
    mkdir -p "$O"
    verus_strip "$S" "$O" "$W/out/strip-verus.log" || ws_no_verdict "could not strip verusd/verus. See $W/out/strip-verus.log"
    phase_done "verusd"
    cp "$S/doc/man/verus-cli/linux/README.txt" "$O/README.txt"
    cp "$S/zcutil/fetch-params.sh" "$O/fetch-params"
    cp "$S/vcutil/fetch-bootstrap.sh" "$O/fetch-bootstrap"
    daemon_verdict verusd "$O"
    verus_neutral
}

# folder_diff.py OFFICIAL OURS OFFICIAL_DIR OUR_DIR: what differs between two programs whose build folders have
# names of the same length. Counts a folder name only where both files have theirs at the same place.
# Last line: "identical", "folder only" or "other differences".
FOLDER_DIFF_PY='import re, sys
a, b = (open(f, "rb").read() for f in sys.argv[1:3])
d, n = (x.encode() + b"/" for x in sys.argv[3:5])
if a == b: print("identical to the official file, also in the neutral folder"); print("identical"); sys.exit()
if len(a) != len(b): print("size differs: official %d, neutral build %d bytes" % (len(a), len(b))); print("other differences"); sys.exit()
c, total = bytearray(b), sum(x != y for x, y in zip(a, b))
at = [m.start() for m in re.finditer(re.escape(n), b) if a[m.start():m.start() + len(d)] == d]
for p in at: c[p:p + len(d)] = d
note = b"\x04\0\0\0\x14\0\0\0\x03\0\0\0GNU\0"
p, build_id = a.find(note), False
if p >= 0 and p == b.find(note):
    p += len(note); build_id = a[p:p + 20] != c[p:p + 20]; c[p:p + 20] = a[p:p + 20]
rest = [i for i in range(len(a)) if a[i] != c[i]] if a != c else []
print("%d bytes differ: the folder name in %d places%s; other bytes: %d%s" % (total, len(at),
      ", and the build ID (the linker\x27s checksum of the program)" if build_id else "", len(rest), " (first at offset %d)" % rest[0] if rest else ""))
print("other differences" if rest else "folder only")'

# The same build in a neutral folder, after the verdict and never part of it: if it fails, the note says so.
verus_neutral() {
    local O="$W/ours-neutral" b out t="" only=same
    if [[ "$VERDICT" != reproducible ]]; then
        FOLDER_NOTE+=$'\n'"Neutral-folder comparison: not run, because the build in ${VERUS_DIR} already differs from the release."
        return
    fi
    ws_section "Second verusd build, in the neutral folder ${NEUTRAL_DIR} (evidence only)"
    mkdir -p "$O"
    printf '%s\n' "$FOLDER_DIFF_PY" > "$W/out/folder_diff.py"
    if verus_build "$W/src-neutral" "$NEUTRAL_DIR" "$W/out/build-verus-neutral.log" \
        && verus_strip "$W/src-neutral" "$O" "$W/out/strip-verus-neutral.log"; then
        for b in verusd verus; do
            out="$(tools 'python3 /w/out/folder_diff.py "/w/rel/verusd/$1" "/w/ours-neutral/$1" "$2" "$3"' "$b" "$VERUS_DIR" "$NEUTRAL_DIR")" \
                || { only=unknown; t+=$'\n'"  ${b}: could not be compared"; continue; }
            case "${out##*$'\n'}:${only}" in
                *:unknown|identical:*|"folder only:no") ;;
                "folder only:"*) only=yes ;;
                *) only=no ;;
            esac
            t+=$'\n'"  ${b}: ${out%$'\n'*}. This build's sha256: $(ws_sha256 "$O/$b")"
        done
        FOLDER_NOTE+=$'\n'"Neutral-folder comparison: built again from the same source, image and commands in ${NEUTRAL_DIR} (a name as long as ${VERUS_DIR}, so nothing in the files moves). Against the official files:${t}"
        case "$only" in
            same) FOLDER_NOTE+=$'\n'"The build folder changes nothing in these files." ;;
            yes) FOLDER_NOTE+=$'\n'"The build folder is the only cause of these differences." ;;
            no) FOLDER_NOTE+=$'\n'"Other bytes change along with the folder name; the build in ${VERUS_DIR} still matches the release." ;;
        esac
    else
        FOLDER_NOTE+=$'\n'"Neutral-folder comparison: not available, the second build did not finish (out/build-verus-neutral.log). The verdict does not depend on it."
    fi
    printf '%s\n' "$FOLDER_NOTE" > "$W/out/folder.txt"
    echo "Result: under Build folder, below."
    phase_done "verusd, neutral folder"
}

# ---- komodod: zcutil/build.sh at a neutral path, then plain strip (the release recipe is not published) ----
run_komodod() {
    ws_section "Build komodod (Komodo ${KMD_REF})"
    if ! ws_ctr run --rm --user 0:0 -e HOME=/root -v "$S:${KMD_DIR}" -w "$KMD_DIR" --entrypoint bash \
        "$KMD_IMG" -c "zcutil/build.sh -j${JOBS}" < /dev/null > "$W/out/build-komodo.log" 2>&1; then
        die_build "komodod build" "$W/out/build-komodo.log"; phase_done "komodod"; return
    fi
    local O="$W/ours/komodo"
    mkdir -p "$O"
    ws_ctr run --rm --user 0:0 -v "$S:/k" -v "$O:/o" -w /k/src --entrypoint bash "$KMD_IMG" -c '
        for b in komodod komodo-cli komodo-tx wallet-utility; do strip -o /o/$b $b || exit 1; done' \
        < /dev/null > "$W/out/strip-komodo.log" 2>&1 || ws_no_verdict "could not strip the Komodo binaries. See $W/out/strip-komodo.log"
    phase_done "komodod"
    cp "$S/zcutil/fetch-params.sh" "$S/zcutil/fetch-params-alt.sh" "$O/"
    daemon_verdict komodod "$O"
}

# ---- pirated: upstream's Dockerfile; base pinned by digest, the test steps (params, gtest) left out ----
run_pirated() {
    ws_section "Build pirated (Pirate ${ARRR_REF}; also Tor and i2pd)"
    sed -e "s|^FROM ubuntu:20.04 AS builder|FROM ${FOCAL_IMAGE} AS builder|" \
        -e '/^RUN \.\/zcutil\/fetch-params\.sh/d' -e '/^RUN \.\/src\/pirate-gtest/d' \
        "$S/zcutil/docker/ubuntu20.04-linux.Dockerfile" > "$W/out/pirate.Dockerfile"
    grep -q "^FROM ${FOCAL_IMAGE} AS builder" "$W/out/pirate.Dockerfile" \
        || ws_no_verdict "upstream's Pirate Dockerfile no longer starts FROM ubuntu:20.04 AS builder"
    diff "$S/zcutil/docker/ubuntu20.04-linux.Dockerfile" "$W/out/pirate.Dockerfile" > "$W/out/pirate.Dockerfile.diff" || true
    mkdir -p "$W/out/pirate"
    if ! ws_ctr build "${BFLAGS[@]}" --build-arg "APP_VERSION_SUFFIX=${ARRR_SUFFIX}" --target=binaries \
        --output "type=local,dest=$W/out/pirate" -f "$W/out/pirate.Dockerfile" "$S" \
        < /dev/null > "$W/out/build-pirate.log" 2>&1; then
        die_build "pirated build" "$W/out/build-pirate.log"; phase_done "pirated"; return
    fi
    phase_done "pirated"
    local z
    z="$W/out/pirate/pirate-cli-x86_64-linux-v$(cat "$W/out/pirate/VERSION" 2>/dev/null).zip"
    [[ -f "$z" ]] || ws_no_verdict "the Pirate build left no CLI zip ($(ls "$W/out/pirate" | tr '\n' ' '))"
    tools 'mkdir -p /w/ours/pirate && unzip -q -o "$1" -d /w/ours/x-pirate && cp -p /w/ours/x-pirate/*/* /w/ours/pirate/' \
        "out/pirate/$(basename "$z")" || ws_no_verdict "could not unpack $z"
    EXTRA="Our CLI zip $(basename "$z") sha256 $(ws_sha256 "$z") (official ${APP_HASH}; zips hold dates, evidence only)"
    daemon_verdict pirated "$W/ours/pirate"
}

# daemon_verdict NAME OURS: every file of the official release with a source must be ours, byte for byte.
daemon_verdict() {
    ws_section "Compare with the official ${1} release"
    compare_files "$W/rel/$1" "$2"
    if [[ "$CMP_DIFF" == 0 && "$CMP_MATCH" -gt 0 ]]; then
        VERDICT=reproducible DIFF_TEXT="(none: all ${CMP_MATCH} files with a source are identical; not rebuilt, no source: ${CMP_NOSRC:-none})"
    else
        VERDICT=not_reproducible
        grep -E '^(DIFFERS|MISSING)' "$W/out/compare.txt" > "$W/out/diff-files.txt" || true
        DIFF_TEXT="$(ws_diff_preview "$W/out/diff-files.txt")"
    fi
    phase_done "compare"
}

report() {
    local notes what taken
    [[ "$VERDICT" != ftbfs ]] || DIFF_TEXT="${FAIL_STEP} failed: ${FAIL_LINE:-see the log}"
    case "$APP_TYPE" in
        appimage) what="Verus Desktop ${APP_VERSION} AppImage (${DESKTOP_REF}, ${COMMIT}), built around the official daemon releases
(verusd ${VERUS_REF}, komodod ${KMD_REF}, pirated ${ARRR_REF}; each pinned by sha256). Their own verdicts: --type verusd, komodod, pirated.
Official AppImage ${OFF_BIN_HASH}; ${SIG_NOTE}.
Verdict: the official AppImage against ours, byte for byte (ours: ${BUILT_HASH}). Unpacked diffs are evidence only." ;;
        verusd) what="verusd/verus ${VERUS_REF} (${COMMIT}), bundled by Verus Desktop ${APP_VERSION}: ${ASSET} rebuilt in VerusCoin's builder image." ;;
        komodod) what="komodod ${KMD_REF} (${COMMIT}), bundled by Verus Desktop ${APP_VERSION}: ${ASSET} rebuilt with zcutil/build.sh on Ubuntu 20.04." ;;
        pirated) what="pirated/Tor/i2pd ${ARRR_REF} (${COMMIT}), bundled by Verus Desktop ${APP_VERSION}: ${ASSET} rebuilt with upstream's Dockerfile." ;;
    esac
    [[ "$APP_TYPE" == appimage ]] || what+="
Verdict: every file of the release with a source, byte for byte: ${CMP_MATCH} match, ${CMP_DIFF} differ or missing. No source, not verified: ${CMP_NOSRC:-none}."
    # Said openly in every run: what no public recipe names, so we read it from the official files.
    case "$APP_TYPE" in
        appimage) taken="Debian 11 (the native addon names its GCC 10.2.1-6), Electron's headers for that addon (Node's give another file) and which daemon releases the app bundles. No content or file mode is copied from the official AppImage." ;;
        verusd) taken="the build folder ${VERUS_DIR}, the 7-character commit in the version (core.abbrev 7) and strip --strip-debug." ;;
        komodod) taken="Ubuntu 20.04 (komodod names its GCC 9.4.0-1ubuntu1~20.04.2) and the plain strip." ;;
        pirated) taken="the version suffix ${ARRR_SUFFIX}, from the release's file name." ;;
    esac
    taken="Read from the official files, because no public recipe names it: ${taken}"
    notes="${what}"$'\n'"${taken}"
    [[ -z "$FOLDER_NOTE" ]] || notes+=$'\n'"${FOLDER_NOTE}"
    [[ -z "$EXTRA" ]] || notes+=$'\n'"${EXTRA}"
    [[ "$VERDICT" != ftbfs ]] || notes+=$'\n'"${DIFF_TEXT}"
    echo
    ws_results_block "$APP_ID" "N/A" "$APP_VERSION" "N/A" "$VERDICT" "$APP_HASH" "$COMMIT" "$DIFF_TEXT"
    echo
    echo "----- Hashes -----"
    echo "Type: ${APP_TYPE}. appHash is the sha256 of ${ASSET} as published: use this one."
    [[ "$APP_TYPE" != appimage ]] || echo "AppImage: official ${OFF_BIN_HASH}, ours (never publish) ${BUILT_HASH}"
    if [[ -n "$CMP_TABLE" ]]; then echo "----- Files: official release against ours -----"; printf '%s' "$CMP_TABLE"; fi
    if [[ -n "$FOLDER_NOTE" ]]; then echo "----- Build folder -----"; printf '%s\n' "$FOLDER_NOTE"; fi
    [[ -z "$EXTRA" ]] || printf '%s\n' "$EXTRA"
    echo "----- Source and images -----"
    echo "${REF} ${COMMIT} (${TAG_TYPE:-n/a}); tag and commit signatures: not checked against a key."
    case "$APP_TYPE" in
        appimage) echo "Image: ${BASE_IMAGE} (Debian 11, apt snapshot ${DEB_SNAP})" ;;
        verusd) echo "Image: ${VERUS_IMAGE}" ;;
        *) echo "Image: ${FOCAL_IMAGE}" ;;
    esac
    echo "$taken"
    echo "Build record: ${BL_NOTE}"
    echo "----- Phase times -----"
    printf '%s' "$PHASE_TIMES"
    echo "Workspace size: $(du -sh "$W" 2>/dev/null | cut -f1 || true)"
    echo "Logs and lists: $W/out"
    ws_write_yaml "$VERDICT" "$notes" "$APP_HASH"
    [[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
    exit "$WS_EXIT_OK"
}

main "$@"
