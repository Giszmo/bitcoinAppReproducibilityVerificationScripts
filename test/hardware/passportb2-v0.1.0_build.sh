#!/usr/bin/env bash
#
# passportb2-v0.1.0_build.sh - reproducible-build check of Foundation Passport Core firmware
# Version: v0.1.0
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny
# Last modified on: 2027-01-01
# Project: https://github.com/Foundation-Devices/passport2
# App ID: passportb2
#
# One run checks one of the two firmware files of a release:
#   --type color   vX.Y.Z-passport.bin            Passport Core, color screen
#   --type mono    vX.Y.Z-founders-passport.bin   Founder's Edition, black and white screen
#
# Steps:
#  1. Take the --binary file, or download it from the GitHub release. Its sha256 must be the
#     one GitHub lists, else no verdict. Read the screen type and version from its header.
#  2. Clone the tag. Prove both signatures with the public keys in that source.
#  3. Prepare the environment online with upstream's own Dockerfile. Only its base image is
#     replaced: the same Ubuntu 24.04, pinned by digest. Download the Rust packages.
#  4. Compile offline with the two commands of upstream's "just build-firmware".
#  5. Make the 2048-byte header ourselves, put it in front of our firmware, compare every byte.
#
# Set aside (140 bytes, copied from the official file, all proven by the signature check):
#   bytes 4-7 signing time; 34-37 and 102-105 key numbers; 38-101 and 106-169 signatures.
# The date text in the header (bytes 8-21) is made by us from the signing time. The signer's
# time zone is unknown, so any date that was "today" somewhere at that time is accepted.
# A signature that does not verify gives no verdict.
#
# Our firmware is also compared with the build hash Foundation publishes: sha256 of the file
# without its first 2048 bytes.
#
# Usage:
#   passportb2-v0.1.0_build.sh --version 2.4.0 --type color|mono [--arch arm]
#   passportb2-v0.1.0_build.sh --binary /path/to/v2.4.0-passport.bin
#   (--binary: the firmware file, or a directory holding it)
#
# Host requirements: Bash, curl, sha256sum, and Podman or Docker. Run as a normal user.
# Each run uses its own new workspace in the caller's directory and hands ownership back.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict (then no YAML); 2 invalid
# input, root or library unavailable (no YAML); 130 stopped (no YAML).
#
# Disclaimer: provided as-is, without warranty. A reproducible result is not a
# security audit; it only shows the official binary matches the public source.

set -eEo pipefail

SCRIPT_VERSION="v0.1.0"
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

REPO="https://github.com/Foundation-Devices/passport2"
API="https://api.github.com/repos/Foundation-Devices/passport2/releases/tags"

# Upstream's Dockerfile says "FROM ubuntu:24.04". If a later tag names another base image or
# other build commands, this script needs an update: no verdict.
BASE_FROM="FROM ubuntu:24.04"
BASE_IMAGE="docker.io/library/ubuntu@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09"   # 24.04
MAKE_MPY="make -C mpy-cross PROG=mpy-cross-docker BUILD=build-docker"

PY_IMAGE="docker.io/library/python@sha256:848ba4413eb897e225159b8fc1b02094576cbae4aa73fc13142608ae2c8c0e32"   # 3.12.12-alpine3.22
GIT_IMAGE="docker.io/alpine/git@sha256:062a01ad7a0eb17cff382bc5e26086b4d710e56dfdfdf001109a49b6d9bd378c"        # v2.47.2
WS_CHOWN_IMAGE="${GIT_IMAGE}"

BUILDLOCK_VERSION="0.5.2"
BUILDLOCK_REV="a9a1d2d517f2ad0b4de1d1b93bc626d460b0735c"
BUILDLOCK_SHA256="fe9e739e3ad485baea3610c347f5879d3e3a497450203316f52102614ede3c97"

APP_ID="passportb2"
VERSION=""
ARCH="arm"
TYPE=""
BINARY=""

# ── arguments ────────────────────────────────────────────────────────────────

usage() {
    sed -n '/^# Usage:/,/^# Host requirements/p' "${SCRIPT_PATH}" | sed '$d; s/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)       ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
        --arch)          ws_require_value "$1" "${2:-}"; ARCH="$2";    shift 2 ;;
        --type)          ws_require_value "$1" "${2:-}"; TYPE="${2,,}"; shift 2 ;;
        --binary|--apk)  ws_require_value "$1" "${2:-}"; BINARY="$2";  shift 2 ;;
        --help|-h)       usage; exit 0 ;;
        *)               ws_unknown_arg "$1" "${2:-}"; shift "${WS_SHIFT}" ;;
    esac
done

[[ -n "${VERSION}" || -n "${BINARY}" ]] || ws_invalid "Provide --version <X.Y.Z> or --binary <path>."
[[ -n "${TYPE}" || -n "${BINARY}" ]] || ws_invalid "Provide --type color or --type mono: each has its own firmware file."
[[ "${ARCH,,}" == arm ]] || ws_warn "--arch ${ARCH}: Passport has only arm; continuing with arm."
case "${TYPE}" in ''|color|mono) ;; *) ws_invalid "Unknown --type '${TYPE}'. Use color or mono." ;; esac
VERSION="${VERSION#v}"

file_name() { [[ "$1" == mono ]] && echo "v${VERSION}-founders-passport.bin" || echo "v${VERSION}-passport.bin"; }

if [[ -n "${BINARY}" ]]; then
    [[ -e "${BINARY}" ]] || ws_invalid "Binary not found: ${BINARY}"
    BINARY="$(readlink -f "${BINARY}")"
    if [[ -d "${BINARY}" ]]; then
        PICKED=()
        for f in "${BINARY}"/v*-passport.bin; do
            [[ -f "${f}" ]] || continue
            [[ "${f}" == *-founders-passport.bin ]] && t=mono || t=color
            [[ -z "${TYPE}" || "${t}" == "${TYPE}" ]] || continue
            [[ -z "${VERSION}" || "${f##*/}" == "$(file_name "${t}")" ]] || continue
            PICKED+=("${f}")
        done
        [[ ${#PICKED[@]} -gt 0 ]] || ws_invalid "No matching vX.Y.Z-passport.bin or vX.Y.Z-founders-passport.bin in ${BINARY}."
        [[ ${#PICKED[@]} -eq 1 ]] || ws_invalid "More than one Passport firmware file in ${BINARY}; add --version and --type."
        BINARY="${PICKED[0]}"
    fi
    [[ -f "${BINARY}" ]] || ws_invalid "Not a file or directory: ${BINARY}"
fi
[[ -z "${VERSION}" || "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "Invalid version format: ${VERSION}"

# ── results lock, container engine, per-run workspace ───────────────────────

ws_results_init
ws_engine
ws_workspace passportb2 "${VERSION:-from-file}" "${TYPE:-from-file}"
W="${WS_WORKDIR}"
mkdir -- "${W}/official" "${W}/ctx" "${W}/built" "${W}/build-lock"
IMAGE_TAG="localhost/passportb2-env:${WS_RUN_ID}"
RUN_NAME="passportb2-build-${WS_RUN_ID}"

# ── fwcheck.py: everything that reads firmware bytes, in the Python container ─

cat > "${W}/fwcheck.py" <<'PYEOF'
# Standard library only. Exit 0 = done, 3 = not a signed Passport firmware file, 4 = anything
# else that is wrong with the data. Results go to key=value files the script reads.
import collections, hashlib, json, re, struct, sys, time

def sha(b): return hashlib.sha256(b).hexdigest()
def die(code, msg): print("[fwcheck] " + msg); sys.exit(code)
def read(p):
    with open(p, "rb") as f: return f.read()
def put(path, **kv):
    if any(c in str(v) for v in kv.values() for c in "\r\n"): die(4, "a line break in a value from the file or the release list")
    with open(path, "w") as f:
        for k, v in kv.items(): f.write(f"{k}={v}\n")

# Header: ports/stm32/boards/Passport/include/fwheader.h in the source. Little-endian, packed.
HDR = 2048
MAGIC = {"mono": 0x50415353, "color": 0x53534150}
TIME, DATE, NUM1, SIG1, NUM2, SIG2, USED = 4, 8, 34, 38, 102, 106, 170
ASIDE = ((TIME, 4, "signing time"), (NUM1, 4, "key number 1"), (SIG1, 64, "signature 1"), (NUM2, 4, "key number 2"), (SIG2, 64, "signature 2"))

def dates(ts):
    """The date text as cosign.c writes it, UTC first, then for every other time zone."""
    out = []
    for h in [0, *range(-12, 15)]:
        d = time.strftime("%b %d, %Y", time.gmtime(ts + 3600 * h)).encode().ljust(14, b"\0")
        if d not in out: out.append(d)
    return out

def info(b):
    if len(b) <= HDR: die(3, "the file is too short")
    magic, ts, date, ver, n = struct.unpack("<II14s8sI", b[:NUM1])
    kind = [k for k, v in MAGIC.items() if v == magic]
    if not kind: die(3, f"unknown marker 0x{magic:08x} at the start of the file")
    if n != len(b) - HDR: die(3, f"the header says {n} bytes of firmware, the file holds {len(b) - HDR}")
    ver = ver.rstrip(b"\0").decode("ascii", "replace")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", ver): die(3, "no X.Y.Z version in the header: " + ascii(ver))
    return kind[0], ts, date, ver, n

# ECDSA on secp256k1
q = 2**256 - 2**32 - 977; N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
G = (0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798, 0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8)
def add(P, Q):
    if not P or not Q: return P or Q
    if P[0] == Q[0]:
        if (P[1] + Q[1]) % q == 0: return None
        l = 3 * P[0] * P[0] * pow(2 * P[1], -1, q) % q
    else: l = (Q[1] - P[1]) * pow(Q[0] - P[0], -1, q) % q
    x = (l * l - P[0] - Q[0]) % q
    return (x, (l * (P[0] - x) - P[1]) % q)
def mul(n, P):
    R = None
    while n:
        if n & 1: R = add(R, P)
        P = add(P, P); n >>= 1
    return R
def ec_ok(digest, sig, key):
    r, s = int.from_bytes(sig[:32], "big"), int.from_bytes(sig[32:], "big")
    if not (0 < r < N and 0 < s < N): return False
    w = pow(s, -1, N)
    R = add(mul(int.from_bytes(digest, "big") * w % N, G), mul(r * w % N, (int.from_bytes(key[:32], "big"), int.from_bytes(key[32:], "big"))))
    return bool(R) and R[0] % N == r

def release(path, version, out):
    """Address and GitHub digest of both firmware files and of their published build hashes."""
    assets, kv = json.loads(read(path)).get("assets", []), {}
    for key, name in (("color", ""), ("mono", "-founders")):
        for part, end in (("", "-passport.bin"), ("_hash", "-build-hash")):
            for a in assets:
                if a.get("name") == f"v{version}{name}{end}":
                    kv.update({key + part + "_url": a["browser_download_url"], key + part + "_sha": (a.get("digest") or "").removeprefix("sha256:")})
    put(out, **kv)

def inspect(path, out):
    b = read(path)
    kind, ts, date, ver, n = info(b)
    put(out, type=kind, version=ver, time=ts, utc=time.strftime("%Y-%m-%d", time.gmtime(ts)), size=len(b), sha=sha(b), payload=sha(b[HDR:]))

def prove(path, src, out):
    """C13: two signatures by two different keys from the tagged source, as bootloader/verify.c checks them."""
    b = read(path)
    board = src + "/ports/stm32/boards/Passport/"
    kind, *_, n = info(b)
    c = read(board + "include/firmware-keys.h").decode()
    m = re.search(r"approved_pubkeys\[FW_MAX_PUB_KEYS\]\[FW_PUBLIC_KEY_SIZE\] = \{(.*?)\n\};", c, re.S)
    if not m: die(4, "firmware-keys.h does not have the expected layout")
    keys = [bytes(int(x, 16) for x in re.findall(r"0x([0-9A-Fa-f]{2})\b", k)) for k in re.findall(r"\{([^{}]*)\}", m[1])]
    t = re.search(r"#define FW_MAX_PUB_KEYS (\d+)", c)
    if not t or len(keys) != int(t[1]): die(4, "could not read all keys from firmware-keys.h")
    for i, k in enumerate(keys):
        x, y = int.from_bytes(k[:32], "big"), int.from_bytes(k[32:], "big")
        if len(k) != 64 or (y * y - x**3 - 7) % q: die(4, f"key {i} in firmware-keys.h is not a valid public key")
    d = hashlib.sha256(hashlib.sha256(b[:NUM1] + b[HDR:]).digest()).digest()
    nums = [struct.unpack("<I", b[at:at + 4])[0] for at in (NUM1, NUM2)]
    if nums[0] == nums[1] or max(nums) >= len(keys): die(4, f"key numbers {nums[0]} and {nums[1]}: not two different keys from the source")
    for i, at in zip(nums, (SIG1, SIG2)):
        if not ec_ok(d, b[at:at + 64], keys[i]): die(4, f"the signature at byte {at} does not verify with key {i} from the source")
    # where the device stores the file: header address from the source, start address from the firmware itself
    a = re.search(r"SCREEN_MODE\), %s\).*?BL_FW_HDR_BASE := (0x[0-9A-Fa-f]+)" % kind.upper(), read(board + "bootloader/constants.mk").decode(), re.S)
    if not a: die(4, "constants.mk does not have the expected layout")
    base, reset = int(a[1], 16), struct.unpack("<I", b[HDR + 4:HDR + 8])[0]
    if not base + HDR <= reset < base + len(b): die(4, f"the firmware starts at 0x{reset:08x}, outside its own place in flash")
    put(out, keys=f"{nums[0]} and {nums[1]}", flash=f"0x{base:08x}-0x{base + len(b) - 1:08x}", before=f"0x08000000-0x{base - 1:08x}")

def compare(path, built, dest, out, diff):
    """Our firmware behind a header made here, against the whole official file."""
    o, u = read(path), read(built)
    kind, ts, date, ver, _ = info(o)
    ok = dates(ts)
    h = bytearray(HDR)                      # everything not written below stays zero
    h[:NUM1] = struct.pack("<II14s8sI", MAGIC[kind], 0, date if date in ok else ok[0], ver.encode(), len(u))
    for at, n, _ in ASIDE: h[at:at + n] = o[at:at + n]
    b = bytes(h) + u
    with open(dest, "wb") as x: x.write(b)
    shown, count, i, m = [], 0, 0, min(len(o), len(b))
    while i < m:                            # counts every differing byte, lists the first 1,000 places
        if o[i:i + 4096] == b[i:i + 4096]: i += 4096; continue
        if o[i] == b[i]: i += 1; continue
        j = i
        while j < m and o[j] != b[j]: j += 1
        count += j - i; t = "..." if j - i > 16 else ""; k = min(j, i + 16)
        if len(shown) < 1000: shown.append(f"offset {i}, {j - i} bytes: official {o[i:k].hex()}{t} built {b[i:k].hex()}{t}\n")
        i = j
    if len(o) != len(b): shown.append(f"size: official {len(o)} bytes, built {len(b)} bytes\n")
    with open(diff, "w") as x: x.writelines(shown)
    put(out, match=int(o == b), sha=sha(b), payload=sha(u), payload_match=int(u == o[HDR:]), header_match=int(o[:HDR] == b[:HDR]),
        header=sha(b[:HDR]), size=len(u), diff_bytes=count + abs(len(o) - len(b)), date=date.rstrip(b"\0").decode("latin-1").encode("unicode_escape").decode())

def libs(path, out):
    """From the linker's map: which members of which library archives went into the firmware."""
    t = read(path).decode("utf-8", "replace").split("Archive member included", 1)
    if len(t) != 2: die(4, "the linker map has no list of archive members")
    got = collections.defaultdict(collections.Counter)
    for a, m in re.findall(r"^(\S+\.a)\(([^)\n]+)\)", re.split(r"\n(?:Discarded input|Memory Configuration|Allocating common)", t[1])[0], re.M):
        got[a][re.sub(r"-[0-9a-f]{16}\..*", "", m)] += 1
    with open(out, "w") as f:
        for a, c in sorted(got.items()): f.write(f"{a}: " + ", ".join(m + (f" (x{n})" if n > 1 else "") for m, n in sorted(c.items())) + "\n")

{"inspect": inspect, "release": release, "prove": prove, "compare": compare, "libs": libs}[sys.argv[1]](*sys.argv[2:])
PYEOF

# fwcheck COMMAND ARGS...: no network, runs as the caller. Paths are relative to the workspace.
fwcheck() {
    # shellcheck disable=SC2046
    ws_ctr run --rm $(ws_user_flags) --network none -e PYTHONDONTWRITEBYTECODE=1 -v "${W}:/w" -w /w \
        "${PY_IMAGE}" python3 /w/fwcheck.py "$@"
}
val() { sed -n "s/^$2=//p" "${W}/$1"; }   # FILE KEY
ws_ctr pull -q "${PY_IMAGE}" >/dev/null || ws_no_verdict "could not pull ${PY_IMAGE}"

# inspect_file PATH: reads type and version; a wrong --binary file is invalid input, a wrong download is no verdict
inspect_file() {
    local rc=0 wrong=ws_no_verdict
    [[ -z "${BINARY}" ]] || wrong=ws_invalid
    fwcheck inspect "$1" fw.txt || rc=$?
    case "${rc}" in
        0) ;;
        3) "${wrong}" "not a signed Passport firmware file: ${BINARY:-${1##*/}}" ;;
        *) ws_no_verdict "could not read ${BINARY:-${1##*/}}" ;;
    esac
    [[ -z "${TYPE}" || "$(val fw.txt type)" == "${TYPE}" ]] \
        || "${wrong}" "the file is for the $(val fw.txt type) screen, not ${TYPE}"
    [[ -z "${VERSION}" || "$(val fw.txt version)" == "${VERSION}" ]] \
        || "${wrong}" "the file holds version $(val fw.txt version), not ${VERSION}"
}

# ── official file ────────────────────────────────────────────────────────────

OFFICIAL="official/firmware.bin"
if [[ -n "${BINARY}" ]]; then
    cp -- "${BINARY}" "${W}/${OFFICIAL}" || ws_no_verdict "could not copy ${BINARY}"
    inspect_file "${OFFICIAL}"
    TYPE="$(val fw.txt type)" VERSION="$(val fw.txt version)"
fi
TAG="v${VERSION}"
NAME="$(file_name "${TYPE}")"
[[ "${TYPE}" == mono ]] && MODEL="Founder's Edition, black and white screen" || MODEL="Passport Core, color screen"

ws_fetch "${API}/${TAG}" "${W}/release.json"
fwcheck release release.json "${VERSION}" release.txt || ws_no_verdict "could not read the release list"
URL="$(val release.txt "${TYPE}_url")" LISTED="$(val release.txt "${TYPE}_sha")"
[[ "${URL}" == https://* ]] || ws_no_verdict "release ${TAG} lists no ${NAME}"
if [[ -n "${BINARY}" ]]; then
    ORIGIN="given with --binary"
else
    ORIGIN="from GitHub release ${TAG}"
    ws_info "Downloading ${URL}"
    ws_fetch "${URL}" "${W}/${OFFICIAL}"
    inspect_file "${OFFICIAL}"
fi

APP_HASH="$(val fw.txt sha)"
if [[ -z "${LISTED}" ]]; then
    GITHUB_NOTE="not checked: GitHub lists no digest for this file"
    ws_warn "GitHub lists no digest for ${NAME}; the file is checked by its signatures only."
elif [[ "${LISTED}" == "${APP_HASH}" ]]; then
    GITHUB_NOTE="its sha256 is the one GitHub lists for release ${TAG}"
else
    ws_no_verdict "${BINARY:-${NAME}} (sha256 ${APP_HASH}) is not the ${NAME} of GitHub release ${TAG} (${LISTED})"
fi
ws_info "Official file: ${NAME} (${MODEL}; ${ORIGIN})"
ws_info "sha256 ${APP_HASH}; ${GITHUB_NOTE}"
HASHES=("${APP_HASH}")

# The build hash Foundation publishes for this file: a text file in the release.
PUBLISHED="" URL="$(val release.txt "${TYPE}_hash_url")"
if [[ "${URL}" == https://* ]]; then
    ws_fetch "${URL}" "${W}/official/build-hash" "$(val release.txt "${TYPE}_hash_sha")"
    PUBLISHED="$(head -c 200 "${W}/official/build-hash" | tr -d '\0' | grep -oE '[0-9a-f]{64}' | head -1 || true)"
fi

# ── source, and proof of the official signatures (C13) ───────────────────────

ws_info "Cloning ${REPO} at ${TAG}..."
ws_git_checkout "${GIT_IMAGE}" "${REPO}" "${TAG}" "${W}/ctx/src"
SRC="${W}/ctx/src"
# Says only whether a signature is there: no key is pinned to check it with.
# shellcheck disable=SC2046
SIGS="$(ws_ctr run --rm $(ws_user_flags) --network none -e HOME=/tmp -v "${SRC}:/s:ro" -w /s --entrypoint sh "${GIT_IMAGE}" -c '
    t=none; ! git cat-file tag "$1" 2>/dev/null | grep -q "BEGIN .*SIGNATURE" || t=present
    c=none; ! git cat-file commit HEAD | grep -q "^gpgsig" || c=present
    echo "tag signature: $t; commit signature: $c (not verified: no key pinned)"' sh "${TAG}")" \
    || ws_no_verdict "could not read the tag and commit signatures"

fwcheck prove "${OFFICIAL}" ctx/src proof.txt \
    || ws_no_verdict "the official file's signatures could not be proven with the keys in the source"
SIGNERS="$(val proof.txt keys)"
ws_ok "Both official signatures verify with public keys ${SIGNERS} of the source's firmware-keys.h"

[[ "$(grep -iE '^[[:space:]]*FROM[[:space:]]' "${SRC}/Dockerfile" || true)" == "${BASE_FROM}" ]] \
    || ws_no_verdict "upstream's Dockerfile at ${TAG} names another base image; this script needs an update"
{ grep -qF "${MAKE_MPY}" "${SRC}/Justfile" && grep -qF 'just ports/stm32/build "' "${SRC}/Justfile" \
    && grep -qF 'MPY_CROSS="/workspace/mpy-cross/mpy-cross-docker"' "${SRC}/Justfile"; } \
    || ws_no_verdict "upstream's Justfile at ${TAG} has other build commands; this script needs an update"

# Prebuilt binaries anywhere in the source (C11).
PREBUILT="$(cd "${SRC}" && find . -name .git -prune -o -type f \
    \( -name '*.a' -o -name '*.lib' -o -name '*.so' -o -name '*.o' -o -name '*.hex' -o -name '*.bin' -o -name '*.elf' -o -name '*.mpy' -o -name '*.dfu' -o -name '*.jar' \) \
    -exec sha256sum {} + | sort -k2)" || ws_no_verdict "could not list the prebuilt binaries"

# ── build environment: every download happens here, so a failure is no verdict ─

curl -fsSL --retry 3 --max-time 60 -o "${W}/build-lock/ws-buildlock.sh" \
    "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" </dev/null 2>/dev/null || true
BUILDLOCK=1
if [[ "$(ws_sha256 "${W}/build-lock/ws-buildlock.sh" 2>/dev/null || true)" != "${BUILDLOCK_SHA256}" ]]; then
    BUILDLOCK="" && rm -f "${W}/build-lock/ws-buildlock.sh"
    ws_warn "ws-buildlock ${BUILDLOCK_VERSION} is not available: this run writes no build-lock.json."
fi

# Upstream's Dockerfile, then the source and its Rust packages. The packages of the two tools
# that the Dockerfile installs go first, so that only the firmware's own ones are recorded.
{
    sed "s|^${BASE_FROM}\$|FROM ${BASE_IMAGE}|" "${SRC}/Dockerfile"
    cat <<'DOCKERFILE_EOF'

COPY src /workspace
WORKDIR /workspace
RUN rm -rf /cargo/registry && cargo fetch --locked --manifest-path extmod/foundation-rust/Cargo.toml
DOCKERFILE_EOF
} > "${W}/ctx/Dockerfile"

ws_info "Preparing the build environment with upstream's Dockerfile..."
ws_track_image "${IMAGE_TAG}"
ws_ctr build -t "${IMAGE_TAG}" -f "${W}/ctx/Dockerfile" "${W}/ctx" 2>&1 | tee "${W}/env.log" \
    || ws_no_verdict "the build environment could not be prepared, see ${W}/env.log"

if [[ -n "${BUILDLOCK}" ]]; then
    # shellcheck disable=SC2046
    ws_ctr run --rm $(ws_user_flags) --network none -e HOME=/tmp -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e 'GIT_CONFIG_VALUE_0=*' \
        -v "${W}/build-lock:/bl" "${IMAGE_TAG}" bash /bl/ws-buildlock.sh --out /bl --src /workspace --cargo-home /cargo \
        --app-id "${APP_ID}" --version "${VERSION}" --platform hardware --commit "${WS_COMMIT}" 2>&1 | tee "${W}/build-lock.log" \
        || { ws_warn "ws-buildlock failed: this run has no build-lock.json."; rm -f "${W}/build-lock/build-lock.json"; }
fi

# ── compile, without network ─────────────────────────────────────────────────

# Only a compiler (C, Rust or MicroPython), assembler or linker error says something about the
# source. Any other failure (network, disk, memory, kill, tool, missing header or output) is no verdict.
compile_failed() {
    local infra='No space left on device|Disk quota exceeded|Cannot allocate memory|out of memory|(^|[[:space:]])Killed([[:space:]]|$)|signal: [0-9]+|internal compiler error|Input/output error|Too many open files|Could not resolve host|failed to download|unable to download|No such file or directory'
    local src='\.(c|h|s|S|cpp|hpp|inc|ld):[0-9]+(:[0-9]+)?: ([Ff]atal )?[Ee]rror:|^error\[E[0-9]+\]: |undefined reference to|multiple definition of|region .* overflowed by|^(Syntax|Indentation|ViperType)Error: '
    local log="${W}/compile.log" hit
    if ! grep -qE "${infra}" "${log}" && hit="$(grep -m1 -E "${src}" "${log}")"; then
        ws_error "build failed: ${hit:0:200}"
        ws_write_yaml ftbfs "Build of ${REPO} ${TAG}, ${TYPE} screen, failed: ${hit:0:200}" "${HASHES[@]}"
        exit "${WS_EXIT_FAIL}"
    fi
    ws_no_verdict "the build failed without a clear compiler or linker error, see ${log}"
}
ws_info "Compiling the ${TYPE} firmware, no network..."
ws_track_container "${RUN_NAME}"
ws_ctr run --name "${RUN_NAME}" --network none -e MPY_CROSS=/workspace/mpy-cross/mpy-cross-docker -e CARGO_NET_OFFLINE=true \
    -e WS_TYPE="${TYPE}" -e WS_MAKE_MPY="${MAKE_MPY}" "${IMAGE_TAG}" bash -c '
    set -e
    # "just build-firmware <screen>" of upstream: these two commands, in this order
    $WS_MAKE_MPY
    just ports/stm32/build "$WS_TYPE"
    mkdir /out
    cp "ports/stm32/build-Passport/firmware-${WS_TYPE^^}.bin" /out/firmware.bin
    cp ports/stm32/build-Passport/firmware.map /out/
    # only for the report; a gap here must not stop a finished build
    { g=$(arm-none-eabi-gcc -mthumb -mcpu=cortex-m7 -mfpu=fpv5-d16 -mfloat-abi=hard -print-libgcc-file-name)
      dpkg-query -W -f "\${Package} \${Version}\n" gcc-arm-none-eabi binutils-arm-none-eabi
      rustc --version; sha256sum "$g"; sha256sum /rustup/toolchains/*/lib/rustlib/thumbv7em-none-eabihf/lib/lib{core,compiler_builtins}-*.rlib; } > /out/toolchain.txt || true
    # compiled files that Rust packages bring along (the compile step unpacks the packages it uses)
    (cd /cargo/registry/src && find . -type f \( -name "*.a" -o -name "*.o" -o -name "*.so" -o -name "*.lib" -o -name "*.rlib" \) -exec sha256sum {} + | sort -k2) > /out/crate-binaries.txt || true
    ls -l /out' 2>&1 | tee "${W}/compile.log" \
    || compile_failed
ws_ctr cp "${RUN_NAME}:/out/." "${W}/built/" || ws_no_verdict "could not copy our build out of the container"
[[ -s "${W}/built/firmware.bin" ]] || ws_no_verdict "the build left no firmware file"

# ── compare ──────────────────────────────────────────────────────────────────

fwcheck compare "${OFFICIAL}" built/firmware.bin built/built-with-official-signatures.bin cmp.txt diff_full.txt \
    || ws_no_verdict "our build could not be compared with the official file"
fwcheck libs built/firmware.map built/libraries.txt || ws_warn "could not read the linked libraries from the linker map"

OURS="$(val cmp.txt payload)" MATCH="$(val cmp.txt match)"
if [[ "${MATCH}" == 1 ]]; then
    VERDICT=reproducible
    REASON="The firmware file matches: every byte is the same, apart from the signatures, key numbers and signing time, which are proven with the public keys in the source."
else
    VERDICT=not_reproducible
    REASON="The firmware file does not match (differing bytes: $(val cmp.txt diff_bytes))."
fi
if [[ -z "${PUBLISHED}" ]]; then
    PUB_NOTE="Foundation's published build hash: none found in the release"
elif [[ "${PUBLISHED}" == "${OURS}" ]]; then
    PUB_NOTE="Foundation's published build hash ${PUBLISHED}: our firmware has the same hash"
elif [[ "${PUBLISHED}" == "$(val fw.txt payload)" ]]; then
    PUB_NOTE="Foundation's published build hash ${PUBLISHED}: belongs to the official file, our firmware has another hash"
else
    PUB_NOTE="Foundation's published build hash ${PUBLISHED}: does not belong to the official file"
    ws_warn "${PUB_NOTE}"
fi

mark() { [[ "$1" == 1 ]] && echo "1 (MATCHES)" || echo "0 (DOESN'T MATCH)"; }
MATCHES=$((MATCH + $(val cmp.txt header_match) + $(val cmp.txt payload_match)))
ASIDE="bytes 38-101 and 106-169 (the two signatures), 34-37 and 102-105 (their key numbers), 4-7 (signing time)"
CONTENT="The file holds one firmware image for flash $(val proof.txt flash). The bootloader's flash $(val proof.txt before) is not part of it."

DIFF_TEXT="$(
    echo "${NAME}, all $(val fw.txt size) bytes - $(val cmp.txt sha) - $(mark "${MATCH}")"
    echo "header, bytes 0-2047 - $(val cmp.txt header) - $(mark "$(val cmp.txt header_match)")"
    echo "firmware, bytes 2048-end - ${OURS} - $(mark "$(val cmp.txt payload_match)")"
    echo ""
    echo "SUMMARY"
    echo "total: 3"
    echo "matches: ${MATCHES}"
    echo "mismatches: $((3 - MATCHES))"
    echo ""
    echo "${REASON}"
    echo "${PUB_NOTE}"
    echo "${CONTENT}"
    echo ""
    echo "Set aside: ${ASIDE}"
    echo "Date in the header: $(val cmp.txt date), made by us from the signing time ($(val fw.txt utc) UTC)"
    echo "Firmware signatures: both valid (public keys ${SIGNERS} in firmware-keys.h)"
    echo "Tag: ${TAG} (${WS_TAG_TYPE}), commit ${WS_COMMIT}; ${SIGS}"
)"
ws_results_block "${APP_ID}" N/A "${VERSION}" N/A "${VERDICT}" "${APP_HASH}" "${WS_COMMIT}" "${DIFF_TEXT}"
ws_diff_preview "${W}/diff_full.txt"

echo "Publish appHash (the official file as verified); the hashes below are for reference."
echo "Verified file: ${NAME} (${MODEL}; ${ORIGIN}). GitHub: ${GITHUB_NOTE}"
echo "Our build + official signatures sha256:    $(val cmp.txt sha)"
echo "Our build, unsigned, sha256 (build hash):  ${OURS}"
echo "Official file without its header, sha256:  $(val fw.txt payload)"
echo "Build tools and their ready-made libraries:"
cat "${W}/built/toolchain.txt"
echo "Library archives linked into our firmware, from the linker map (libfoundation.a is upstream's Rust code, built here):"
cat "${W}/built/libraries.txt" 2>/dev/null || echo "not available"
echo "Compiled files inside the Rust packages (the firmware can only use those for thumbv7em-none-eabihf):"
if [[ -s "${W}/built/crate-binaries.txt" ]]; then cat "${W}/built/crate-binaries.txt"; else echo "none found"; fi
echo "Prebuilt binaries found anywhere in the source:"
echo "${PREBUILT:-none}"
[[ ! -f "${W}/build-lock/build-lock.json" ]] || echo "build-lock.json: ${W}/build-lock/build-lock.json sha256 $(ws_sha256 "${W}/build-lock/build-lock.json")"
echo "Evidence: ${W}"

# ── COMPARISON_RESULTS.yaml ───────────────────────────────────────────────────

NOTES="${REASON}
Verified file: ${NAME} (${MODEL}; ${ORIGIN}). GitHub: ${GITHUB_NOTE}.
Built from ${TAG} (commit ${WS_COMMIT}) with upstream's Dockerfile and build commands, compiled offline.
Compared: every byte of the file. Copied from the official file: ${ASIDE}. Both signatures verify with public keys ${SIGNERS} in the source.
${PUB_NOTE}.
${CONTENT}"
ws_write_yaml "${VERDICT}" "${NOTES}" "${HASHES[@]}"
[[ "${VERDICT}" == reproducible ]] || exit "${WS_EXIT_FAIL}"
exit "${WS_EXIT_OK}"
