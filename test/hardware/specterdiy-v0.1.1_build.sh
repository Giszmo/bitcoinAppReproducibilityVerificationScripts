#!/usr/bin/env bash
#
# specterdiy-v0.1.1_build.sh - reproducible-build check of Specter DIY firmware
# Version: v0.1.1
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny
# Last modified on: 2026-12-26
# Project: https://github.com/cryptoadvance/specter-diy
# App IDs: specterdiy and specter.shield (both devices run the same firmware file)
#
# Verifies the signed upgrade file specter_upgrade_vX.Y.Z.bin, which users copy to the SD
# card. It needs a release from 1.10.5 on; older sources have no reproducible build mode.
#
# Steps:
#  1. Take the --binary file, or download the signed upgrade file from the GitHub release.
#     Its sha256 must be the one GitHub lists, else no verdict.
#  2. Read its sections. It holds the main firmware ("main"), with or without the bootloader
#     ("boot"), then the signatures ("sign"). Any other layout gives no verdict.
#  3. Clone the tag. Prove both signatures with the production keys in that source.
#  4. Prepare the environment online, like upstream's Dockerfile: same base image, ARM compiler
#     and Python packages, all pinned by hash.
#  5. Compile offline with upstream's build_firmware.sh and the production keys, as
#     docs/reproducible-build.md says. Pack the same kind of upgrade file as the official one:
#     with the bootloader only if the official file has it.
#  6. Make the signature section ourselves, copy in the official signatures, compare every byte.
#
# Set aside, because only the key holders can make them: two signatures of 64 bytes each. The
# script prints their offsets. A signature that does not verify gives no verdict.
#
# The release's unsigned upgrade file and its initial firmware (start code, bootloader, main
# firmware) are compared too, with nothing set aside. All three files count: a difference in
# any of them makes the verdict not_reproducible. One that the release lacks is only reported.
#
# Usage:
#   specterdiy-v0.1.1_build.sh --version 1.10.5 [--type firmware] [--arch arm]
#   specterdiy-v0.1.1_build.sh --binary /path/to/specter_upgrade_v1.10.5.bin
#   (--binary: the signed upgrade file, or a directory holding it)
#   --app-id specter.shield   names that page in the results block (default: specterdiy)
#
# Host requirements: Bash, curl, sha256sum, and Podman or Docker. Run as a normal user.
# Each run uses its own new workspace in the caller's directory and hands ownership back.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict (then no YAML); 2 invalid
# input, root or library unavailable (no YAML); 130 stopped (no YAML).
#
# Disclaimer: provided as-is, without warranty. A reproducible result is not a
# security audit; it only shows the official binary matches the public source.

set -eEo pipefail

SCRIPT_VERSION="v0.1.1"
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

REPO="https://github.com/cryptoadvance/specter-diy"
API="https://api.github.com/repos/cryptoadvance/specter-diy/releases/tags"

# Upstream's Dockerfile names this base image and checks the compiler by MD5. We pin the same
# file by sha256. If a later tag names others, this script needs an update: no verdict.
BASE_DIGEST="sha256:b5f024fa682187ef9305a2b5d2c4bb583bef83356259669fc80273bb2222f5ed"   # python 3.9.15
BASE_IMAGE="docker.io/library/python@${BASE_DIGEST}"
GCC_NAME="gcc-arm-none-eabi-9-2020-q2-update"
GCC_URL="https://developer.arm.com/-/media/Files/downloads/gnu-rm/9-2020q2/${GCC_NAME}-x86_64-linux.tar.bz2"
GCC_MD5="2b9eeccc33470f9d3cda26983b9d2dc6"
GCC_SHA256="5adc2ee03904571c2de79d5cfc0f7fe2a5c5f54f44da5b645c17ee57b217f11f"

PY_IMAGE="docker.io/library/python@sha256:848ba4413eb897e225159b8fc1b02094576cbae4aa73fc13142608ae2c8c0e32"   # 3.12.12-alpine3.22
GIT_IMAGE="docker.io/alpine/git@sha256:062a01ad7a0eb17cff382bc5e26086b4d710e56dfdfdf001109a49b6d9bd378c"        # v2.47.2
WS_CHOWN_IMAGE="${GIT_IMAGE}"

VERSION=""
ARCH="arm"
TYPE="firmware"
BINARY=""
APP_ID="specterdiy"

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
        --app-id)        ws_require_value "$1" "${2:-}"; APP_ID="$2";  shift 2 ;;
        --help|-h)       usage; exit 0 ;;
        *)               ws_unknown_arg "$1" "${2:-}"; shift "${WS_SHIFT}" ;;
    esac
done

[[ -n "${VERSION}" || -n "${BINARY}" ]] || ws_invalid "Provide --version <X.Y.Z> or --binary <path>."
[[ "${ARCH,,}" == arm ]] || ws_warn "--arch ${ARCH}: Specter DIY has only arm; continuing with arm."
[[ "${TYPE,,}" == firmware ]] || ws_invalid "Unknown --type '${TYPE}'. Use firmware."
case "${APP_ID}" in
    specterdiy|specter.shield) ;;
    *) ws_invalid "Unknown --app-id '${APP_ID}'. Use specterdiy or specter.shield." ;;
esac
VERSION="${VERSION#v}"

if [[ -n "${BINARY}" ]]; then
    [[ -e "${BINARY}" ]] || ws_invalid "Binary not found: ${BINARY}"
    BINARY="$(readlink -f "${BINARY}")"
    if [[ -d "${BINARY}" ]]; then
        PICKED=()
        for f in "${BINARY}"/specter_upgrade_v*.bin; do
            [[ -f "${f}" ]] || continue
            [[ -z "${VERSION}" || "${f##*/}" == "specter_upgrade_v${VERSION}.bin" ]] || continue
            PICKED+=("${f}")
        done
        [[ ${#PICKED[@]} -gt 0 ]] || ws_invalid "No specter_upgrade_v${VERSION:-X.Y.Z}.bin in ${BINARY}."
        [[ ${#PICKED[@]} -eq 1 ]] || ws_invalid "More than one specter_upgrade_vX.Y.Z.bin in ${BINARY}; add --version."
        BINARY="${PICKED[0]}"
    fi
    [[ -f "${BINARY}" ]] || ws_invalid "Not a file or directory: ${BINARY}"
    if [[ -z "${VERSION}" ]]; then
        VERSION="$(basename "${BINARY}" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+(-rc[0-9]+)?' | head -1 || true)"
        [[ -n "${VERSION}" ]] || ws_invalid "Cannot derive the version from the file name; add --version."
        ws_info "Version from the file name: ${VERSION}"
    fi
fi
[[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-rc[0-9]+)?$ ]] || ws_invalid "Invalid version format: ${VERSION}"
TAG="v${VERSION}"

# ── results lock, container engine, per-run workspace ───────────────────────

ws_results_init
ws_engine
ws_workspace specterdiy "${VERSION}"
W="${WS_WORKDIR}"
mkdir -- "${W}/official" "${W}/ctx" "${W}/built"
IMAGE_TAG="localhost/specterdiy-env-${VERSION}:${WS_RUN_ID}"
RUN_NAME="specterdiy-build-${VERSION}-${WS_RUN_ID}"

# ── fwcheck.py: everything that reads firmware bytes, in the Python container ─

cat > "${W}/fwcheck.py" <<'PYEOF'
# Standard library only. Exit 0 = done, 3 = not a signed Specter DIY upgrade file, 4 = anything
# else that is wrong with the data. Results go to key=value files the script reads.
import hashlib, json, re, struct, sys, zlib

def sha(b): return hashlib.sha256(b).hexdigest()
def die(code, msg): print("[fwcheck] " + msg); sys.exit(code)
def read(p):
    with open(p, "rb") as f: return f.read()
def put(path, **kv):
    if any(c in str(v) for v in kv.values() for c in "\r\n"): die(4, "a line break in a value from the file or the release list")
    with open(path, "w") as f:
        for k, v in kv.items(): f.write(f"{k}={v}\n")

# Section format: bootloader/tools/core/blsection.py and signature.py in the source
HDR, REC = 256, 80                      # section header; signature record: 16 bytes key id, 64 bytes signature
ALGO = b"secp256k1-sha256"
def header(name, ver, payload, attrs):
    h = struct.pack("<II16sIII", 0x54434553, 1, name, ver, len(payload), zlib.crc32(payload)) + attrs.ljust(216, b"\0")
    return h + struct.pack("<I", zlib.crc32(h))

class Sect:
    def __init__(s, b, at):
        h = b[at:at + HDR]
        if len(h) != HDR or h[:8] != struct.pack("<II", 0x54434553, 1): die(3, f"no section header at offset {at}")
        s.at, s.h = at, h
        name, s.ver, n, crc = struct.unpack("<16sIII", h[8:36])
        s.name = name.rstrip(b"\0").decode("ascii", "replace")
        s.p = b[at + HDR:at + HDR + n]
        s.end = at + HDR + n
        if len(s.p) != n or zlib.crc32(s.p) != crc or zlib.crc32(h[:252]) != struct.unpack("<I", h[252:])[0]:
            die(3, f"section at offset {at}: wrong size or checksum")
        s.all = h + s.p

def sections(b, signed):
    out, at = [], 0
    while at < len(b): out.append(Sect(b, at)); at = out[-1].end
    names = [x.name for x in out]
    if signed and (not names or names[-1] != "sign"): die(3, "the file has no signature section at its end")
    if (names[:-1] if signed else names) not in (["main"], ["boot", "main"]): die(4, "unknown section layout: " + ascii(names))
    return out

def vstr(v, sig=False):
    return f"{v // 10**8}.{v // 10**5 % 1000}.{v // 100 % 1000}" + ("" if v % 100 == 99 else ("rc" if sig else "-rc") + str(v % 100))

def message(payload):
    """The text the key holders sign: versions, then bech32 of the hash over the section hashes."""
    A = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"
    d = hashlib.sha256(b"".join(hashlib.sha256(s.all).digest() for s in payload)).digest()
    hrp = "".join({"boot": "b", "main": ""}[s.name] + vstr(s.ver, True) + "-" for s in payload)
    bits = "".join(f"{x:08b}" for x in d + b"\0")
    v = [int(bits[5 * i:5 * i + 5], 2) for i in range((len(d) * 8 + 4) // 5)]
    c = 1
    for x in [ord(x) >> 5 for x in hrp] + [0] + [ord(x) & 31 for x in hrp] + v + [0] * 6:
        t = c >> 25
        c = (c & 0x1ffffff) << 5 ^ x
        for i, g in enumerate((0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3)):
            if t >> i & 1: c ^= g
    return hrp + "1" + "".join(A[x] for x in v + [(c ^ 1) >> 5 * (5 - i) & 31 for i in range(6)])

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
    if not (0 < r < N and 0 < s <= N // 2): return False   # the bootloader's library refuses a high s too
    w = pow(s, -1, N)
    R = add(mul(int.from_bytes(digest, "big") * w % N, G), mul(r * w % N, (int.from_bytes(key[1:33], "big"), int.from_bytes(key[33:], "big"))))
    return bool(R) and R[0] % N == r

def inspect(path, out):
    b = read(path)
    s = sections(b, True)
    if len({x.ver for x in s[:-1] if x.name == "main"}) != 1: die(4, "no single main version")
    put(out, version=vstr(s[-2].ver), boot=int(s[0].name == "boot"), boot_version=vstr(s[0].ver) if s[0].name == "boot" else "",
        layout=" + ".join(x.name for x in s), sha=sha(b), size=len(b))

def release(path, version, out):
    """Name, address and GitHub digest of the release's three files."""
    assets, kv = json.loads(read(path)).get("assets", []), {}
    for key, name in (("signed", f"specter_upgrade_v{version}.bin"), ("unsigned", f"specter_upgrade_unsigned_v{version}.bin"), ("initial", f"initial_firmware_v{version}.bin")):
        for a in assets:
            if a.get("name") == name: kv.update({key + "_url": a["browser_download_url"], key + "_sha": (a.get("digest") or "").removeprefix("sha256:")})
    put(out, **kv)

def prove(path, src, out):
    """C13: exactly two signatures, by two different production keys from the tagged source, as the bootloader checks them."""
    s = sections(read(path), True)
    c = read(src + "/bootloader/keys/production/pubkeys.c").decode()
    m = re.search(r"vendor_pubkey_list\[\] = \{(.*?)BL_PUBKEY_END_OF_LIST.*?maintainer_pubkey_list\[\] = \{(.*?)BL_PUBKEY_END_OF_LIST", c, re.S)
    if not m: die(4, "pubkeys.c does not have the expected layout")
    boot = s[0].name == "boot"          # bootloader.c: with a bootloader only vendor keys count
    keys = {}
    for part in m.groups()[:1 if boot else 2]:
        found = re.findall(r"// ([^\n]+)\n\s*\{\.bytes = \{(.*?)\}\}", part, re.S)
        if not found or len(found) != part.count(".bytes"): die(4, "could not read all keys from pubkeys.c")
        for who, k in found:
            k = bytes(int(x, 16) for x in re.findall(r"0x([0-9A-Fa-f]{2})U", k))
            x, y = int.from_bytes(k[1:33], "big"), int.from_bytes(k[33:], "big")
            if len(k) != 65 or k[0] != 4 or (y * y - x**3 - 7) % q: die(4, f"not a valid public key in pubkeys.c: {who}")
            keys.setdefault(k, who.strip())
    t = re.search(r"\.%s_sig_threshold = (\d+)" % ("bootloader" if boot else "main_fw"), c)
    if not t: die(4, "no signature threshold in pubkeys.c")
    p, msg = s[-1].p, message(s[:-1])
    if len(p) != 2 * REC or int(t[1]) != 2: die(4, f"{len(p) / REC:g} signatures, the source asks for {t[1]}; this script expects 2 and 2")
    d = b"\x18Bitcoin Signed Message:\n" + bytes([len(msg)]) + msg.encode()
    d = hashlib.sha256(hashlib.sha256(d).digest()).digest()
    who, at = [], []
    for i in (0, 1):                    # the key that verifies, whatever key id the file gives
        sig = p[i * REC + 16:(i + 1) * REC]
        hit = [k for k in keys if ec_ok(d, sig, k)]
        if len(hit) != 1 or hit[0] in who: die(4, f"signature {i + 1} does not verify with a (different) production key from the source")
        who.append(hit[0]); at.append(s[-1].at + HDR + i * REC + 16)
    put(out, keys=" and ".join(keys[k] for k in who), hex=" ".join(k.hex() for k in who), message=msg, first=at[0], second=at[1],
        ranges=f"{at[0]}-{at[0] + 63} and {at[1]}-{at[1] + 63}")

def compare(path, built, proof, dest, out, diff, *extra):
    """Our upgrade file, plus a signature section made here, against the whole official file."""
    o, u = read(path), read(built)
    so, su = sections(o, True), sections(u, False)
    pr = dict(l.rstrip("\n").split("=", 1) for l in open(proof))
    # our signature section: key ids from the source's keys; only 2 x 64 bytes come from the official file
    rec = b"".join(hashlib.sha256(bytes.fromhex(k)).digest()[:16] + o[int(a):int(a) + 64] for k, a in zip(pr["hex"].split(), (pr["first"], pr["second"])))
    b = u + header(b"sign", 0, rec, bytes([1, len(ALGO)]) + ALGO) + rec
    with open(dest, "wb") as x: x.write(b)
    lines, shown = [], []
    def differ(name, o, b, base):       # counts every differing byte, lists the first 1,000 places
        i, m, c = 0, min(len(o), len(b)), 0
        while i < m:
            if o[i:i + 4096] == b[i:i + 4096]: i += 4096; continue
            if o[i] == b[i]: i += 1; continue
            j = i
            while j < m and o[j] != b[j]: j += 1
            c += j - i; t = "..." if j - i > 16 else ""; k = min(j, i + 16)
            if len(shown) < 1000: shown.append(f"{name}, offset {base + i}, {j - i} bytes: official {o[i:k].hex()}{t} built {b[i:k].hex()}{t}\n")
            i = j
        if len(o) != len(b): shown.append(f"{name}, size: official {len(o)} bytes, built {len(b)} bytes\n")
        return c + abs(len(o) - len(b))
    total, sb = 0, sections(b, True)
    if [x.name for x in so] != [x.name for x in sb]: die(4, "our file does not have the same sections as the official one")
    label = {"boot": "bootloader", "main": "main firmware", "sign": "signature section"}
    for x, y in zip(so, sb):
        for part, p, r, at in ((" header", x.h, y.h, x.at), ("", x.p, y.p, x.at + HDR)):
            name = label[x.name] + part
            total += differ(name, p, r, at)
            lines.append(f"{name}, bytes {at}-{at + len(p) - 1}|{sha(r)}|{int(p == r)}\n")
    with open(out + ".areas", "w") as x: x.writelines(lines)
    kv = {}
    for name, off, own in zip(extra[::3], extra[1::3], extra[2::3]):   # the release's other files, nothing set aside
        p, r = read(off), read(own)
        kv.update({name + "_official": sha(p), name + "_built": sha(r), name + "_match": int(p == r), name + "_size": len(p), name + "_diff": differ(name + " file", p, r, 0)})
    if shown:
        with open(diff, "w") as x: x.writelines(shown)
    put(out, match=int(o == b), sha=sha(b), raw=sha(u), diff_bytes=total, message=message(su), **kv)

{"inspect": inspect, "release": release, "prove": prove, "compare": compare}[sys.argv[1]](*sys.argv[2:])
PYEOF

# fwcheck COMMAND ARGS...: no network, runs as the caller. Paths are relative to the workspace.
fwcheck() {
    # shellcheck disable=SC2046
    ws_ctr run --rm $(ws_user_flags) --network none -e PYTHONDONTWRITEBYTECODE=1 -v "${W}:/w" -w /w \
        "${PY_IMAGE}" python3 /w/fwcheck.py "$@"
}
val() { sed -n "s/^$2=//p" "${W}/$1"; }   # FILE KEY
ws_ctr pull -q "${PY_IMAGE}" >/dev/null || ws_no_verdict "could not pull ${PY_IMAGE}"

# ── official files ───────────────────────────────────────────────────────────

ws_fetch "${API}/${TAG}" "${W}/release.json"
fwcheck release release.json "${VERSION}" release.txt || ws_no_verdict "could not read the release list"

NAME="specter_upgrade_v${VERSION}.bin"
OFFICIAL="official/${NAME}"
WRONG=ws_no_verdict   # a wrong --binary file is invalid input, a wrong download is no verdict
if [[ -n "${BINARY}" ]]; then
    WRONG=ws_invalid ORIGIN="given with --binary"
    cp -- "${BINARY}" "${W}/${OFFICIAL}" || ws_no_verdict "could not copy ${BINARY}"
else
    ORIGIN="from GitHub release ${TAG}"
    URL="$(val release.txt signed_url)"
    [[ "${URL}" == https://* ]] || ws_no_verdict "release ${TAG} lists no ${NAME}"
    ws_info "Downloading ${URL}"
    ws_fetch "${URL}" "${W}/${OFFICIAL}"
fi
rc=0
fwcheck inspect "${OFFICIAL}" fw.txt || rc=$?
case "${rc}" in
    0) ;;
    3) "${WRONG}" "not a signed Specter DIY upgrade file: ${BINARY:-${NAME}}" ;;
    *) ws_no_verdict "could not read ${BINARY:-${NAME}}" ;;
esac
[[ "$(val fw.txt version)" == "${VERSION}" ]] \
    || "${WRONG}" "the official file holds version $(val fw.txt version), not ${VERSION}"

APP_HASH="$(val fw.txt sha)" LISTED="$(val release.txt signed_sha)"
if [[ -z "${LISTED}" ]]; then
    GITHUB_NOTE="not checked: GitHub lists no digest for this file"
    ws_warn "GitHub lists no digest for ${NAME}; the file is checked by its signatures only."
elif [[ "${LISTED}" == "${APP_HASH}" ]]; then
    GITHUB_NOTE="its sha256 is the one GitHub lists for release ${TAG}"
else
    ws_no_verdict "${BINARY:-${NAME}} (sha256 ${APP_HASH}) is not the ${NAME} of GitHub release ${TAG} (${LISTED})"
fi
ws_info "Official file: ${NAME} (${ORIGIN})"
ws_info "sha256 ${APP_HASH}; ${GITHUB_NOTE}"
HASHES=("${APP_HASH}")

BOOT="$(val fw.txt boot)"
if [[ "${BOOT}" == 1 ]]; then
    KIND="The official upgrade file contains the bootloader ($(val fw.txt boot_version)) and the main firmware, so we built the same kind of file."
else
    KIND="The official upgrade file contains no bootloader, only the main firmware, so we built the same kind of file. Upstream's build_firmware.sh would pack the bootloader into the upgrade file as well, which gives another sha256."
fi
ws_info "Sections: $(val fw.txt layout). ${KIND}"

# The release's other two files, for the extra comparisons.
EXTRA=() MISSING=""
for k in unsigned initial; do
    URL="$(val release.txt "${k}_url")"
    if [[ "${URL}" == https://* ]]; then
        ws_fetch "${URL}" "${W}/official/${k}.bin" "$(val release.txt "${k}_sha")"
        EXTRA+=("${k}" "official/${k}.bin" "built/${k}.bin")
    else
        MISSING="${MISSING} ${k}"
    fi
done

# ── source, and proof of the official signatures (C13) ───────────────────────

ws_info "Cloning ${REPO} at ${TAG} with all submodules..."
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
RANGES="$(val proof.txt ranges)" SIGNERS="$(val proof.txt keys)"
ws_ok "Both official signatures verify with production keys from the source: ${SIGNERS}"

grep -q SPECTER_REPRODUCIBLE_BUILD "${SRC}/build_firmware.sh" \
    || ws_no_verdict "${TAG} has no reproducible build mode in build_firmware.sh (it starts with 1.10.5)"
{ grep -qF "@${BASE_DIGEST}" "${SRC}/Dockerfile" && grep -qF "${GCC_MD5}" "${SRC}/Dockerfile"; } \
    || ws_no_verdict "upstream's Dockerfile at ${TAG} names another base image or compiler; this script needs an update"

# Prebuilt binaries anywhere in the source (C11).
PREBUILT="$(cd "${SRC}" && find . -name .git -prune -o -type f \
    \( -name '*.a' -o -name '*.lib' -o -name '*.so' -o -name '*.o' -o -name '*.hex' -o -name '*.bin' -o -name '*.elf' -o -name '*.mpy' -o -name '*.dfu' \) \
    -exec sha256sum {} + | sort -k2)" || ws_no_verdict "could not list the prebuilt binaries"

# ── build environment: every download happens here, so a failure is no verdict ─

ws_info "Downloading the ARM compiler..."
ws_fetch "${GCC_URL}" "${W}/ctx/gcc.tar.bz2" "${GCC_SHA256}"
cat > "${W}/ctx/Dockerfile" <<DOCKERFILE_EOF
FROM ${BASE_IMAGE}
ENV LANG=C.UTF-8
COPY gcc.tar.bz2 /tmp/gcc.tar.bz2
RUN tar xf /tmp/gcc.tar.bz2 --no-same-owner -C /opt && rm /tmp/gcc.tar.bz2
ENV PATH=/opt/${GCC_NAME}/bin:\$PATH
COPY src/bootloader/tools/requirements.txt .
RUN pip3 install --require-hashes -r requirements.txt
WORKDIR /app
COPY src /app
DOCKERFILE_EOF

ws_info "Preparing the build environment..."
ws_track_image "${IMAGE_TAG}"
ws_ctr build -t "${IMAGE_TAG}" -f "${W}/ctx/Dockerfile" "${W}/ctx" 2>&1 | tee "${W}/env.log" \
    || ws_no_verdict "the build environment could not be prepared, see ${W}/env.log"

# ── compile, without network ─────────────────────────────────────────────────

# Only a compiler (C or MicroPython), assembler or linker error says something about the
# source. Any other failure (network, disk, memory, kill, tool, missing output) is no verdict.
compile_failed() {
    local infra='No space left on device|Disk quota exceeded|Cannot allocate memory|out of memory|(^|[[:space:]])Killed([[:space:]]|$)|signal: 9|Input/output error|Too many open files|Could not resolve host|failed to download|unable to download'
    local src='\.(c|h|s|S|cpp|hpp|inc):[0-9]+(:[0-9]+)?: ([Ff]atal )?[Ee]rror:|undefined reference to|multiple definition of|region .* overflowed by|error compiling [^ ]+\.py: .*(Syntax|Indentation|ViperType)Error'
    local log="${W}/compile.log" hit
    if ! grep -qE "${infra}" "${log}" && hit="$(grep -m1 -E "${src}" "${log}")"; then
        ws_error "build failed: ${hit:0:200}"
        ws_write_yaml ftbfs "Build of ${REPO} ${TAG} failed: ${hit:0:200}" "${HASHES[@]}"
        exit "${WS_EXIT_FAIL}"
    fi
    ws_no_verdict "the build failed without a compiler or linker error, see ${log}"
}
ws_info "Compiling the main firmware and the bootloader, no network..."
ws_track_container "${RUN_NAME}"
ws_ctr run --name "${RUN_NAME}" --network none -e WS_BOOT="${BOOT}" "${IMAGE_TAG}" bash -c '
    set -e
    # docs/reproducible-build.md: production keys, then the build script of upstream
    cp bootloader/keys/production/pubkeys.c bootloader/keys/selfsigned/
    bash ./build_firmware.sh main bootloader
    mkdir /out
    b=bootloader/build/stm32f469disco
    cp bin/specter-diy.hex $b/bootloader/release/bootloader.hex $b/startup/release/startup.hex /out/
    cd /out
    # the commands of "build_firmware.sh assemble", with -b only if the official file has the bootloader
    t=/app/bootloader/tools
    python3 $t/make-initial-firmware.py -s startup.hex -b bootloader.hex -f specter-diy.hex -bin initial.bin
    python3 $t/upgrade-generator.py gen -f specter-diy.hex -b bootloader.hex -p stm32f469disco with-bootloader.bin
    if [ "$WS_BOOT" = 1 ]; then cp with-bootloader.bin unsigned.bin
    else python3 $t/upgrade-generator.py gen -f specter-diy.hex -p stm32f469disco unsigned.bin; fi
    ls -l /out' 2>&1 | tee "${W}/compile.log" \
    || compile_failed
ws_ctr cp "${RUN_NAME}:/out/." "${W}/built/" || ws_no_verdict "could not copy our build out of the container"

# ── compare ──────────────────────────────────────────────────────────────────

fwcheck compare "${OFFICIAL}" built/unsigned.bin proof.txt built/built-with-official-signatures.bin cmp.txt diff_full.txt "${EXTRA[@]}" \
    || ws_no_verdict "our build could not be compared with the official file"

MATCH="$(val cmp.txt match)"
if [[ "${MATCH}" == 1 ]]; then
    VERDICT=reproducible
    REASON="The signed upgrade file matches: every byte is the same, apart from the two signatures that only the key holders can make."
else
    VERDICT=not_reproducible
    REASON="The signed upgrade file does not match (differing bytes: $(val cmp.txt diff_bytes))."
fi

mark() { [[ "$1" == 1 ]] && echo "1 (MATCHES)" || echo "0 (DOESN'T MATCH)"; }
LINES=("${NAME}, all $(val fw.txt size) bytes - $(val cmp.txt sha) - $(mark "${MATCH}")")
MATCHES="${MATCH}"
while IFS='|' read -r name hash same; do
    LINES+=("${name} - ${hash} - $(mark "${same}")")
    MATCHES=$((MATCHES + same))
done < "${W}/cmp.txt.areas"

# The release's other files, compared in full.
OTHERS=() OTHER_BAD="" TOTAL="${#LINES[@]}"
for k in unsigned initial; do
    n="specter_upgrade_unsigned_v${VERSION}.bin"; [[ "${k}" == unsigned ]] || n="initial_firmware_v${VERSION}.bin (start code, bootloader, main firmware)"
    if [[ " ${MISSING} " == *" ${k} "* ]]; then OTHERS+=("${n}: not in the release, not compared"); continue; fi
    same="$(val cmp.txt "${k}_match")"
    l="${n}, all $(val cmp.txt "${k}_size") bytes - $(val cmp.txt "${k}_built") - $(mark "${same}")"
    [[ "${same}" == 1 ]] || { l="${l}, official $(val cmp.txt "${k}_official"), differing bytes: $(val cmp.txt "${k}_diff")"; OTHER_BAD="${OTHER_BAD}, ${n%% *}"; }
    OTHERS+=("${l}")
    TOTAL=$((TOTAL + 1)) MATCHES=$((MATCHES + same))
done
# Every file of the release counts: one that differs makes the verdict not_reproducible.
if [[ "${VERDICT}" == reproducible && -n "${OTHER_BAD}" ]]; then
    VERDICT=not_reproducible
    REASON="The signed upgrade file matches, but not every file of this release does. Not matching: ${OTHER_BAD#, }."
fi

DIFF_TEXT="$(
    echo "Our build + official signature bytes ${RANGES}, against the official file:"
    printf '%s\n' "${LINES[@]}"
    echo ""
    echo "Other files of the release, nothing set aside; a difference here makes the verdict not_reproducible:"
    printf '%s\n' "${OTHERS[@]}"
    echo ""
    echo "SUMMARY"
    echo "total: ${TOTAL}"
    echo "matches: ${MATCHES}"
    echo "mismatches: $((TOTAL - MATCHES))"
    echo ""
    echo "${REASON}"
    echo "${KIND}"
    echo ""
    echo "Set aside: two signatures, 64 bytes each, at bytes ${RANGES}"
    echo "Firmware signatures: both valid (production keys: ${SIGNERS})"
    echo "Tag: ${TAG} (${WS_TAG_TYPE}), commit ${WS_COMMIT}; ${SIGS}"
)"
ws_results_block "${APP_ID}" N/A "${VERSION}" N/A "${VERDICT}" "${APP_HASH}" "${WS_COMMIT}" "${DIFF_TEXT}"
ws_diff_preview "${W}/diff_full.txt"

built() { ws_sha256 "${W}/built/$1"; }
echo "Publish appHash (the official file as verified); the hashes below are for reference."
echo "Verified file: ${NAME} (${ORIGIN}). GitHub: ${GITHUB_NOTE}"
echo "Our build + official signatures sha256:   $(val cmp.txt sha)"
echo "Our build, unsigned, sha256:              $(val cmp.txt raw)"
echo "Our build packed with the bootloader:     $(built with-bootloader.bin) (what upstream's build_firmware.sh makes)"
echo "Message signed in the official file:      $(val proof.txt message)"
echo "Message to sign for our build:            $(val cmp.txt message)"
echo "Our specter-diy.hex sha256:               $(built specter-diy.hex)"
echo "Our bootloader.hex sha256:                $(built bootloader.hex)"
echo "Our startup.hex sha256:                   $(built startup.hex)"
echo "Pages: specterdiy and specter.shield (both devices run this same firmware file)"
echo "Prebuilt binaries found anywhere in the source (in 1.10.5 they belong to other boards or tests, none goes into this firmware):"
echo "${PREBUILT:-none}"
echo "Also linked in: the ARM compiler's own libraries (libc_nano, libm, libnosys, libgcc), prebuilt in the pinned download."
echo "Evidence: ${W}"

# ── COMPARISON_RESULTS.yaml ───────────────────────────────────────────────────

NOTES="${REASON}
${KIND}
Verified file: ${NAME} (${ORIGIN}). GitHub: ${GITHUB_NOTE}.
Built from ${TAG} (commit ${WS_COMMIT}) with upstream's build_firmware.sh and production keys, compiled offline.
The same firmware file belongs to both pages, specterdiy and specter.shield.
Compared: every byte of the signed upgrade file. Only the two signatures (64 bytes each, bytes ${RANGES}) come from the official file. Both verify with production keys in the source: ${SIGNERS}.
Other files of the release, compared in full; a difference here makes the verdict not_reproducible:
$(printf '%s\n' "${OTHERS[@]}")"
ws_write_yaml "${VERDICT}" "${NOTES}" "${HASHES[@]}"
[[ "${VERDICT}" == reproducible ]] || exit "${WS_EXIT_FAIL}"
exit "${WS_EXIT_OK}"
