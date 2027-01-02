#!/usr/bin/env bash
#
# trezorOne-v0.1.16_build.sh - reproducible-build check of Trezor One (T1B1) firmware
# Version: v0.1.16
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny
# Last modified on: 2027-01-02
# Project: https://github.com/trezor/trezor-firmware
# App ID: trezorOne
#
# One run checks one of the two firmware files of a release:
#   --type universal   trezor-t1b1-X.Y.Z.bin
#   --type btc-only    trezor-t1b1-X.Y.Z-bitcoinonly.bin
#
# Steps:
#  1. Take the --binary file, or download it from data.trezor.io. Its fingerprint must be the
#     one in Trezor's releases.json, else no verdict.
#  2. Clone the tag legacy/vX.Y.Z. Prove both signatures of the official file with the public
#     keys in that source, and the code with the hashes in the signed header.
#  3. Prepare the environment online: Nix, the toolchain of upstream's shell.nix, and the
#     Python packages of upstream's uv.lock.
#  4. Compile the firmware offline with upstream's legacy/script/cibuild. Compare every byte.
#  5. The firmware carries a ready-made bootloader (legacy/firmware/bootloader.dat). Check it
#     against bl_check.txt, rebuild it from source and compare every byte:
#      - from its own release tag legacy/blA.B.C with that tag's setup (Nix 2.4, poetry);
#      - without such a tag, from the firmware release that bl_check.txt names for it ("1.12.2
#        shipped with fw 1.15.0"), with that release's own environment, prepared as in step 3, but
#        only if legacy/bootloader/version.h there has the same version. The results say so.
#
# Set aside (195 bytes, copied from the official file, proven by the signature check):
#   bytes 544-607 and 608-671 signatures 1 and 2; 672-735 signature 3, unused, all zero;
#   736-738 the three key numbers.
# A signature or code hash that does not verify gives no verdict.
#
# Usage:
#   trezorOne-v0.1.16_build.sh --version 1.15.0 [--type universal|btc-only] [--arch arm]
#   trezorOne-v0.1.16_build.sh --binary FILE [--version 1.15.0] [--type universal|btc-only]
#   (--binary: the firmware file, or a directory holding it. Without --type the edition is
#   read from the file; a download is then the universal one. Versions: 1.14.0 and newer.)
#
# Host requirements: Bash, curl, sha256sum, and Podman or Docker. Run as a normal user.
# GITHUB_TOKEN, when set, is used for GitHub's API in step 3; it is never needed.
# Each run uses its own new workspace in the caller's directory and hands ownership back.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict (then no YAML); 2 invalid
# input, root or library unavailable (no YAML); 130 stopped (no YAML).
#
# Disclaimer: provided as-is, without warranty. A reproducible result is not a
# security audit; it only shows the official binary matches the public source.

set -eEo pipefail

SCRIPT_VERSION="v0.1.16"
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

REPO="https://github.com/trezor/trezor-firmware"
RELEASES="https://data.trezor.io/firmware/t1b1/releases.json"

ALPINE_IMAGE="docker.io/library/alpine:3.15.0@sha256:21a3deaa0d32a8057914f36584b5288d2e5ecc984380bc0118285c70fa8c9300"
PY_IMAGE="docker.io/library/python@sha256:848ba4413eb897e225159b8fc1b02094576cbae4aa73fc13142608ae2c8c0e32"   # 3.12.12-alpine3.22
GIT_IMAGE="docker.io/alpine/git@sha256:062a01ad7a0eb17cff382bc5e26086b4d710e56dfdfdf001109a49b6d9bd378c"        # v2.47.2
WS_CHOWN_IMAGE="${GIT_IMAGE}"

APP_ID="trezorOne"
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
[[ "${ARCH,,}" == arm ]] || ws_warn "--arch ${ARCH}: the Trezor One has only arm; continuing with arm."
case "${TYPE}" in
    ''|universal|btc-only) ;;
    multi|standard) TYPE=universal ;;
    bitcoin-only|bitcoinonly) TYPE=btc-only ;;
    *) ws_warn "Unknown --type '${TYPE}' ignored (known: universal, btc-only)."; TYPE="" ;;
esac
VERSION="${VERSION#v}"
[[ -n "${TYPE}" || -n "${BINARY}" ]] || TYPE=universal

# This script proves and builds what upstream has had since 1.14.0: two signatures, uv.lock.
check_version() {
    [[ "${VERSION}" =~ ^([0-9]{1,4})\.([0-9]{1,4})\.([0-9]{1,4})$ ]] || ws_invalid "Invalid version format: ${VERSION}"
    (( 10#${BASH_REMATCH[1]} * 10000 + 10#${BASH_REMATCH[2]} >= 10014 )) \
        || ws_invalid "This script supports firmware 1.14.0 and newer; for ${VERSION} use trezorOne v0.1.14."
}
[[ -z "${VERSION}" ]] || check_version
file_name() { [[ "$1" == btc-only ]] && echo "trezor-t1b1-${VERSION}-bitcoinonly.bin" || echo "trezor-t1b1-${VERSION}.bin"; }

if [[ -n "${BINARY}" ]]; then
    [[ -e "${BINARY}" ]] || ws_invalid "Binary not found: ${BINARY}"
    BINARY="$(readlink -f "${BINARY}")"
    if [[ -d "${BINARY}" ]]; then
        PICKED=()
        for f in "${BINARY}"/trezor-t1b1-*.bin; do
            [[ -f "${f}" ]] || continue
            [[ "${f}" == *-bitcoinonly.bin ]] && t=btc-only || t=universal
            [[ -z "${TYPE}" || "${t}" == "${TYPE}" ]] || continue
            [[ -z "${VERSION}" || "${f##*/}" == "$(file_name "${t}")" ]] || continue
            PICKED+=("${f}")
        done
        [[ ${#PICKED[@]} -gt 0 ]] || ws_invalid "No matching trezor-t1b1-X.Y.Z.bin or trezor-t1b1-X.Y.Z-bitcoinonly.bin in ${BINARY}."
        [[ ${#PICKED[@]} -eq 1 ]] || ws_invalid "More than one Trezor One firmware file in ${BINARY}; add --version and --type."
        BINARY="${PICKED[0]}"
    fi
    [[ -f "${BINARY}" ]] || ws_invalid "Not a file or directory: ${BINARY}"
fi

# ── results lock, container engine, per-run workspace ───────────────────────

ws_results_init
ws_engine
ws_workspace trezorone "${VERSION:-from-file}" "${TYPE:-from-file}"
W="${WS_WORKDIR}"
mkdir -- "${W}/official" "${W}/ctx" "${W}/blctx" "${W}/built" "${W}/bootloader"
ENV_TAG="localhost/trezorone-env:${WS_RUN_ID}"
BL_ENV_TAG="localhost/trezorone-blenv:${WS_RUN_ID}"
FW_RUN="trezorone-firmware-${WS_RUN_ID}"
BL_RUN="trezorone-bootloader-${WS_RUN_ID}"

# ── fwcheck.py: everything that reads firmware bytes, in the Python container ─

cat > "${W}/fwcheck.py" <<'PYEOF'
# Standard library only. Exit 0 = done, 3 = not a Trezor One firmware file or version not listed,
# 4 = anything else that is wrong with the data. Results go to key=value files the script reads.
import hashlib, json, re, sys

def H(b): return hashlib.sha256(b).digest()
def sha(b): return H(b).hex()
def die(code, msg): print("[fwcheck] " + msg); sys.exit(code)
def read(p):
    with open(p, "rb") as f: return f.read()
def put(path, **kv):
    if any(c in str(v) for v in kv.values() for c in "\r\n"): die(4, "a line break in a value from the file or the release list")
    with open(path, "w") as f:
        for k, v in kv.items(): f.write(f"{k}={v}\n")

# Header: image_header in legacy/memory.h of the source, 1024 bytes, little-endian.
HDR, HASHES, SIGS, NUMS, END = 1024, 32, 544, 736, 739   # bytes SIGS..END-1 are set aside

def info(b):
    if len(b) <= HDR: die(3, "the file is too short")
    if b[:4] != b"TRZF": die(3, "no TRZF marker at the start of the file: " + ascii(b[:4]))
    if b[24:28] != b"T1B1": die(3, "the header names another device than T1B1: " + ascii(b[24:28]))
    n = int.from_bytes(b[12:16], "little")
    if n != len(b) - HDR: die(3, f"the header says {n} bytes of code, the file holds {len(b) - HDR}")
    return ".".join(str(x) for x in b[16:19])

def fingerprint(b): return H(b[:SIGS] + bytes(END - SIGS) + b[END:HDR])

def inspect(path, out):
    b = read(path)
    put(out, version=info(b), size=len(b), sha=sha(b), fingerprint=fingerprint(b).hex())

def release(path, version, out):
    """Address and fingerprint of both firmware files, and the bootloader version they carry."""
    data = json.loads(read(path))
    for r in data if isinstance(data, list) else data.get("firmware", []):
        if ".".join(str(x) for x in r["version"]) != version: continue
        kv = {"bootloader": ".".join(str(x) for x in r.get("bootloader_version") or [])}
        for key, end in (("universal", ""), ("btc-only", "_bitcoinonly")):
            u = (r.get("url" + end) or "").strip().lstrip("/")
            if u and not u.startswith("https://"): u = "https://data.trezor.io/" + u.removeprefix("data/")
            kv[key + "_url"], kv[key + "_fp"] = u, (r.get("fingerprint" + end) or "").strip().lower()
        put(out, **kv); return
    die(3, f"version {version} is not in Trezor's releases.json")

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
    R = add(mul(int.from_bytes(digest, "big") * w % N, G), mul(r * w % N, key))
    return bool(R) and R[0] % N == r

def prove(path, src, out):
    """C13: two signatures by two different keys of the tagged source and every code hash, as
    the bootloader checks them (signatures_ok with pubkey_v3, check_firmware_hashes)."""
    b = read(path); info(b)
    c = read(src + "/legacy/fw_signatures.c").decode()
    prod = re.search(r"^#else  // DEBUG_T1_SIGNATURES is now 0$(.*?)^#endif", c, re.S | re.M)
    m = prod and re.search(r"pubkey_v3\[PUBKEYS_V3\] = \{(.*?)\};", prod[1], re.S)
    keys = [bytes.fromhex(k.replace("\\x", "")) for k in re.findall(r'"((?:\\x[0-9a-f]{2}){33})"', m[1])] if m else []
    if len(keys) != 3 or len(set(keys)) != 3: die(4, "fw_signatures.c does not have the expected three production keys")
    points = []
    for i, k in enumerate(keys, 1):
        x = int.from_bytes(k[1:], "big"); y = pow(x**3 + 7, (q + 1) // 4, q)
        if k[0] not in (2, 3) or (y * y - x**3 - 7) % q: die(4, f"key {i} in fw_signatures.c is not a valid public key")
        points.append((x, y if y % 2 == k[0] % 2 else q - y))
    n1, n2, n3 = b[NUMS:END]
    if n1 == n2 or not (1 <= n1 <= 3 and 1 <= n2 <= 3): die(4, f"key numbers {n1} and {n2}: not two different keys from the source")
    if n3 or any(b[SIGS + 128:NUMS]): die(4, "the unused third signature is not empty")
    d = H(H(b"\x18Bitcoin Signed Message:\n\x20" + fingerprint(b)))
    for i, at in ((n1, SIGS), (n2, SIGS + 64)):
        if not ec_ok(d, b[at:at + 64], points[i - 1]): die(4, f"the signature at byte {at} does not verify with key {i} from the source")
    if len(b) > 16 * 65536: die(4, "the file is longer than its 16 code hashes cover")
    for i in range(16):                     # the first piece shares its 64 KiB with the header
        part, want = b[max(HDR, i * 65536):(i + 1) * 65536], b[HASHES + 32 * i:HASHES + 32 * i + 32]
        if want != (H(part.ljust(65536 - (0 if i else HDR), b"\xff")) if part else bytes(32)): die(4, f"code hash {i + 1} in the signed header does not fit the code")
    put(out, keys=f"{n1} and {n2}")

def differ(o, b, path):
    """Counts every differing byte, lists the first 1,000 places."""
    shown, count, i, m = [], 0, 0, min(len(o), len(b))
    while i < m:
        if o[i:i + 4096] == b[i:i + 4096]: i += 4096; continue
        if o[i] == b[i]: i += 1; continue
        j = i
        while j < m and o[j] != b[j]: j += 1
        count += j - i; t = "..." if j - i > 16 else ""; k = min(j, i + 16)
        if len(shown) < 1000: shown.append(f"offset {i}, {j - i} bytes: official {o[i:k].hex()}{t} built {b[i:k].hex()}{t}\n")
        i = j
    if len(o) != len(b): shown.append(f"size: official {len(o)} bytes, built {len(b)} bytes\n")
    with open(path, "w") as x: x.writelines(shown)
    return count + abs(len(o) - len(b))

def compare(path, built, dest, out, diff):
    """Our firmware with the official signature bytes, against the whole official file."""
    o, u = read(path), read(built)
    if len(u) <= HDR: die(4, "our firmware file is too short")
    b = u[:SIGS] + o[SIGS:END] + u[END:]
    with open(dest, "wb") as x: x.write(b)
    put(out, match=int(o == b), sha=sha(b), unsigned=sha(u), fingerprint=fingerprint(u).hex(), diff_bytes=differ(o, b, diff))

def bootdat(path, src, version, out):
    """The committed bootloader.dat: is it the listed one, and is it in the official file?"""
    fw, dat = src + "/legacy/firmware/", read(src + "/legacy/firmware/bootloader.dat")
    dd = sha(H(dat))
    lines = [l for l in read(fw + "bl_check.txt").decode().splitlines() if l.split()[1:2] == [version] and l[0] != "#"]
    listed = [l.split()[0].lower() for l in lines]
    shipped = re.search(r"\bshipped with fw (\d+\.\d+\.\d+)\s*$", lines[0]) if lines else None
    in_c = "".join(re.findall(r"\\x([0-9a-f]{2})", read(fw + "bl_check.c").decode().lower()))
    put(out, sha=sha(dat), dd=dd, listed=listed[0] if listed else "", ok=int(dd in listed[:1]), in_c=int(dd in in_c), offset=read(path).find(dat),
        size=len(dat), release=shipped[1] if shipped else "")

def bootcmp(src, built, out, diff):
    o, u = read(src + "/legacy/firmware/bootloader.dat"), read(built)
    n = differ(o, u, diff)
    with open(diff) as f: first = f.readline().strip()
    put(out, match=int(o == u), sha=sha(u), dd=sha(H(u)), diff_bytes=n, first=first)

try: {f.__name__: f for f in (inspect, release, prove, compare, bootdat, bootcmp)}[sys.argv[1]](*sys.argv[2:])
except Exception as e: die(4, f"{sys.argv[1]}: {type(e).__name__}: {ascii(str(e))[:200]}")
PYEOF

# fwcheck COMMAND ARGS...: no network, runs as the caller. Paths are relative to the workspace.
fwcheck() {
    # shellcheck disable=SC2046
    ws_ctr run --rm $(ws_user_flags) --network none -e PYTHONDONTWRITEBYTECODE=1 -v "${W}:/w" -w /w \
        "${PY_IMAGE}" python3 /w/fwcheck.py "$@"
}
val() { sed -n "s/^$2=//p" "${W}/$1"; }   # FILE KEY
ws_ctr pull -q "${PY_IMAGE}" >/dev/null || ws_no_verdict "could not pull ${PY_IMAGE}"

# inspect_file PATH: a wrong --binary file is invalid input, a wrong download is no verdict
inspect_file() {
    local rc=0 wrong=ws_no_verdict
    [[ -z "${BINARY}" ]] || wrong=ws_invalid
    fwcheck inspect "$1" fw.txt || rc=$?
    case "${rc}" in
        0) ;;
        3) "${wrong}" "not a Trezor One firmware file: ${BINARY:-${URL}}" ;;
        *) ws_no_verdict "could not read ${BINARY:-${URL}}" ;;
    esac
    [[ -z "${VERSION}" || "$(val fw.txt version)" == "${VERSION}" ]] \
        || "${wrong}" "the file holds version $(val fw.txt version), not ${VERSION}"
}

# ── official file ────────────────────────────────────────────────────────────

OFFICIAL="official/firmware.bin"
if [[ -n "${BINARY}" ]]; then
    cp -- "${BINARY}" "${W}/${OFFICIAL}" || ws_no_verdict "could not copy ${BINARY}"
    inspect_file "${OFFICIAL}"
    VERSION="$(val fw.txt version)"
    check_version
fi
TAG="legacy/v${VERSION}"

ws_fetch "${RELEASES}" "${W}/releases.json"
rc=0; fwcheck release releases.json "${VERSION}" release.txt || rc=$?
case "${rc}" in
    0) ;;
    3) ws_invalid "version ${VERSION} is not listed in Trezor's releases.json" ;;
    *) ws_no_verdict "could not read Trezor's releases.json" ;;
esac
BL_VERSION="$(val release.txt bootloader)"
[[ "${BL_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_no_verdict "releases.json names no bootloader version for ${VERSION}"

if [[ -n "${BINARY}" ]]; then
    ORIGIN="given with --binary"
    if [[ -z "${TYPE}" ]]; then    # the edition is the one whose fingerprint the file has
        for t in universal btc-only; do [[ "$(val release.txt "${t}_fp")" != "$(val fw.txt fingerprint)" ]] || TYPE="${t}"; done
        [[ -n "${TYPE}" ]] || ws_no_verdict "${BINARY} has neither fingerprint that releases.json lists for ${VERSION}"
    fi
else
    ORIGIN="from data.trezor.io"
    URL="$(val release.txt "${TYPE}_url")"
    [[ "${URL}" == https://* ]] || ws_no_verdict "releases.json lists no ${TYPE} file for ${VERSION}"
    ws_info "Downloading ${URL}"
    ws_fetch "${URL}" "${W}/${OFFICIAL}"
    inspect_file "${OFFICIAL}"
fi
NAME="$(file_name "${TYPE}")"
[[ "${TYPE}" == btc-only ]] && BITCOIN_ONLY=1 || BITCOIN_ONLY=0
APP_HASH="$(val fw.txt sha)" FP="$(val fw.txt fingerprint)" LISTED="$(val release.txt "${TYPE}_fp")"
[[ "${LISTED}" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "releases.json lists no fingerprint for ${NAME}"
[[ -z "${BINARY}" || "${FP}" != "$(val release.txt "$([[ "${TYPE}" == btc-only ]] && echo universal || echo btc-only)_fp")" ]] \
    || ws_invalid "${BINARY} is the other edition, not ${TYPE}"
[[ "${FP}" == "${LISTED}" ]] \
    || ws_no_verdict "fingerprint ${FP} of ${BINARY:-${NAME}} is not the one releases.json lists for ${NAME} (${LISTED})"
ws_info "Official file: ${NAME} (${TYPE}; ${ORIGIN}), sha256 ${APP_HASH}"
ws_info "Its fingerprint ${FP} is the one in releases.json"
HASHES=("${APP_HASH}")

# ── source, and proof of the official signatures (C13) ───────────────────────

ws_info "Cloning ${REPO} at ${TAG} with its submodules (about 2.5 GB)..."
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
ws_ok "Both official signatures verify with public keys ${SIGNERS} of the source's legacy/fw_signatures.c; the code fits the signed header"

# check_nix FOLDER VERSION: nix_env below installs Nix 2.31.4
check_nix() {
    grep -qF 'NIX_VERSION=${NIX_VERSION:-2.31.4}' "$1/build-docker.sh" || [[ "$2" == 1.14.[01] ]] \
        || ws_no_verdict "upstream's build-docker.sh at legacy/v$2 names another Nix version; this script needs an update"
}
check_nix "${SRC}" "${VERSION}"

# Ready-made binaries in the folders this firmware is built from (C11).
mapfile -t FOLDERS < <(cd "${SRC}" && { echo legacy; for l in legacy/vendor/*; do [[ ! -L "$l" ]] || realpath -m --relative-to=. "$l"; done; } | sort -u)
PREBUILT="$(cd "${SRC}" && find "${FOLDERS[@]}" -name .git -prune -o -type f \
    \( -name '*.a' -o -name '*.lib' -o -name '*.so' -o -name '*.o' -o -name '*.hex' -o -name '*.bin' -o -name '*.elf' -o -name '*.dat' -o -name '*.jar' \) \
    -exec sha256sum {} + | sort -u -k2)" || ws_no_verdict "could not list the prebuilt binaries"

# ── the bootloader inside the firmware: which one, and which source ───────────

fwcheck bootdat "${OFFICIAL}" ctx/src "${BL_VERSION}" bldat.txt || ws_no_verdict "could not check the committed bootloader.dat"
BL_TAG="legacy/bl${BL_VERSION}" BL_RELEASE="$(val bldat.txt release)"
BL_RELEASE="${BL_RELEASE:-${VERSION}}"    # bl_check.txt names no release: the one being checked
# The clone holds every tag of the repository. An empty value: there is no such tag.
# shellcheck disable=SC2046
ws_ctr run --rm $(ws_user_flags) --network none -e HOME=/tmp -v "${SRC}:/s:ro" -w /s --entrypoint sh "${GIT_IMAGE}" -c '
    git rev-parse HEAD >/dev/null || exit 1
    commit() { ! git show-ref --verify --quiet "refs/tags/$1" || git rev-parse "refs/tags/$1^{commit}"; }
    t="$(commit "$1")" && r="$(commit "$2")" || exit 1
    echo "tag=$t"; echo "release=$r"
    [ -z "$r" ] || v="$(git show "$r:legacy/bootloader/version.h")" || exit 1
    echo "$v" | sed -n "s/^#define \(VERSION_[A-Z]*\) \([0-9]*\)[[:space:]]*$/\1=\2/p"' \
    sh "${BL_TAG}" "legacy/v${BL_RELEASE}" > "${W}/bltags.txt" || ws_no_verdict "could not look up the tags of bootloader ${BL_VERSION}"
BL_COMMIT="$(val bltags.txt tag)" BL_RELEASE_COMMIT="$(val bltags.txt release)"
BL_SOURCE_VERSION="$(val bltags.txt VERSION_MAJOR).$(val bltags.txt VERSION_MINOR).$(val bltags.txt VERSION_PATCH)"
if [[ -n "${BL_COMMIT}" ]]; then
    BL_MODE=tag BL_FROM="${BL_TAG}"
    BL_ORIGIN="Bootloader ${BL_VERSION} was built from its release tag ${BL_TAG} (commit ${BL_COMMIT})."
elif [[ -n "${BL_RELEASE_COMMIT}" && "${BL_SOURCE_VERSION}" == "${BL_VERSION}" ]]; then
    BL_MODE=release BL_FROM="legacy/v${BL_RELEASE}, no tag ${BL_TAG}" BL_COMMIT="${BL_RELEASE_COMMIT}"
    WHY="instead"
    [[ "${BL_RELEASE}" == "${VERSION}" ]] || WHY="instead, the release bl_check.txt names for it"
    BL_ORIGIN="There is no tag ${BL_TAG}. Bootloader ${BL_VERSION} was built from the firmware tag legacy/v${BL_RELEASE} ${WHY} (commit ${BL_COMMIT}); legacy/bootloader/version.h there says ${BL_SOURCE_VERSION}."
else
    # Upstream wrote it in a way this script can't read: that says nothing about the source.
    [[ -z "${BL_RELEASE_COMMIT}" || "${BL_SOURCE_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
        || ws_no_verdict "no version found in legacy/bootloader/version.h at legacy/v${BL_RELEASE}; this script needs an update"
    [[ -z "$(val bldat.txt listed)" || -n "$(val bldat.txt release)" ]] \
        || ws_no_verdict "bl_check.txt lists bootloader ${BL_VERSION}, but this script finds no firmware release named there; it needs an update"
    BL_MODE=none BL_FROM="not rebuilt, no tag ${BL_TAG}"
    WHY=", and legacy/bootloader/version.h at legacy/v${BL_RELEASE} says ${BL_SOURCE_VERSION}"
    [[ -n "${BL_RELEASE_COMMIT}" ]] || WHY=" and no tag legacy/v${BL_RELEASE}, the release bl_check.txt names for it"
    BL_ORIGIN="Bootloader ${BL_VERSION} was not rebuilt: there is no tag ${BL_TAG}${WHY}."
fi
ws_info "${BL_ORIGIN//was built/will be built}"

# ── build environment: every download happens here, so a failure is no verdict ─

# Nix fetches four archives of upstream's flake.lock through GitHub's API: without a token 60
# requests per hour and address. The engine takes GITHUB_TOKEN from our environment by its name.
# It is only in memory (/run/secrets, /dev/shm) during that one step, never in a layer or a log.
# A token GitHub refuses is left out. Docker can do this only with BuildKit.
TOKEN_ARGS=() TOKEN_MOUNT="" TOKEN_USE=""
if [[ -n "${GITHUB_TOKEN:-}" ]] && { [[ "${WS_ENGINE}" == podman ]] || docker buildx version >/dev/null 2>&1; }; then
    export GITHUB_TOKEN DOCKER_BUILDKIT=1
    TOKEN_ARGS=(--secret id=github,type=env,src=GITHUB_TOKEN)
    TOKEN_MOUNT='--mount=type=secret,id=github,mode=0444 '
    TOKEN_USE='{ printf "machine api.github.com login x-access-token password %s\n" "$(cat /run/secrets/github)" > /dev/shm/netrc \
 && curl -fs --max-time 30 --netrc-file /dev/shm/netrc -o /dev/null https://api.github.com/rate_limit \
 && export NIX_CONFIG="netrc-file = /dev/shm/netrc" && echo "GITHUB_TOKEN is used for the GitHub API" \
 || echo "GITHUB_TOKEN does not work, going on without it"; } && '
fi

# nix_env IMAGE FOLDER LOG: toolchain and Python packages of the firmware source in FOLDER/src
nix_env() {
    cat > "${W}/$2/Dockerfile" <<DOCKERFILE_EOF
FROM ${ALPINE_IMAGE}
RUN apk add --no-cache bash curl xz git shadow ca-certificates coreutils findutils grep gzip tar util-linux

# A single-user Nix install needs no privileges when /nix exists and belongs to that user.
RUN adduser -D -s /bin/bash builder && mkdir -m 0755 /nix && chown builder /nix
USER builder
ENV HOME=/home/builder USER=builder
WORKDIR /home/builder

# Nix 2.31.4, the version in upstream's build-docker.sh
RUN curl -fsSL --retry 3 -o install-nix https://releases.nixos.org/nix/nix-2.31.4/install && sh install-nix --no-daemon
ENV PATH=/home/builder/.nix-profile/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# nix-shell takes its own bash from <nixpkgs>. The toolchain comes from the source's shell.nix.
RUN . /home/builder/.nix-profile/etc/profile.d/nix.sh && \\
    nix-channel --add https://github.com/NixOS/nixpkgs/archive/a07d4ce6bee67d7c838a8a5796e75dff9caa21ef.tar.gz nixpkgs && \\
    nix-channel --update nixpkgs

COPY --chown=builder:builder src /home/builder/trezor-firmware
WORKDIR /home/builder/trezor-firmware
RUN ${TOKEN_MOUNT}. /home/builder/.nix-profile/etc/profile.d/nix.sh && ${TOKEN_USE}nix-shell --run "uv sync --locked"
DOCKERFILE_EOF
    ws_track_image "$1"
    ws_ctr build --no-cache "${TOKEN_ARGS[@]}" -t "$1" -f "${W}/$2/Dockerfile" "${W}/$2" 2>&1 | tee "${W}/$3" \
        || ws_no_verdict "the build environment could not be prepared, see ${W}/$3"
}

ws_info "Preparing the build environment (Nix toolchain and Python packages)..."
nix_env "${ENV_TAG}" ctx env.log

# A bootloader that first came with an earlier release: that release's source and environment.
BL_IMAGE="${ENV_TAG}"
if [[ "${BL_MODE}" == release && "${BL_RELEASE}" != "${VERSION}" ]]; then
    ws_info "Cloning ${REPO} at legacy/v${BL_RELEASE} for the bootloader..."
    FW_COMMIT="${WS_COMMIT}" FW_TAG_TYPE="${WS_TAG_TYPE}"
    ws_git_checkout "${GIT_IMAGE}" "${REPO}" "legacy/v${BL_RELEASE}" "${W}/blctx/src"
    [[ "${WS_COMMIT}" == "${BL_COMMIT}" ]] || ws_no_verdict "the tag legacy/v${BL_RELEASE} moved during this run"
    WS_COMMIT="${FW_COMMIT}" WS_TAG_TYPE="${FW_TAG_TYPE}"
    check_nix "${W}/blctx/src" "${BL_RELEASE}"
    ws_info "Preparing the environment of legacy/v${BL_RELEASE}..."
    BL_IMAGE="${BL_ENV_TAG}"
    nix_env "${BL_IMAGE}" blctx blenv.log
fi

# The setup of bootloader release tags: that tag's ci/Dockerfile (Nix 2.4, root, sandbox off).
if [[ "${BL_MODE}" == tag ]]; then
    cat > "${W}/blctx/Dockerfile" <<DOCKERFILE_EOF
FROM ${ALPINE_IMAGE}
RUN apk add --no-cache --update openssl bash git python3 && echo hosts: files dns > /etc/nsswitch.conf
RUN wget -q https://releases.nixos.org/nix/nix-2.4/nix-2.4-x86_64-linux.tar.xz && tar xf nix-2.4-x86_64-linux.tar.xz \\
 && addgroup -g 30000 -S nixbld \\
 && for i in \$(seq 1 30); do adduser -S -D -h /var/empty -g "Nix build user \$i" -u \$((30000 + i)) -G nixbld nixbld\$i; done \\
 && mkdir -m 0755 /etc/nix && echo 'sandbox = false' > /etc/nix/nix.conf \\
 && mkdir -m 0755 /nix && USER=root sh nix-2.4-x86_64-linux/install && rm -r /nix-2.4-x86_64-linux*
ENV USER=root PATH=/nix/var/nix/profiles/default/bin:/bin:/sbin:/usr/bin:/usr/sbin \\
    NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt GIT_SSL_CAINFO=/etc/ssl/certs/ca-certificates.crt
RUN git clone -q --depth 1 --branch "${BL_TAG}" ${REPO}.git /src \\
 && git -C /src submodule update -q --init --recursive && test "\$(git -C /src rev-parse HEAD)" = "${BL_COMMIT}"
WORKDIR /src/legacy
RUN nix-shell /src/ci/shell.nix --run "poetry install"
DOCKERFILE_EOF
    ws_info "Preparing the environment of ${BL_TAG}..."
    ws_track_image "${BL_ENV_TAG}"
    ws_ctr build --no-cache -t "${BL_ENV_TAG}" -f "${W}/blctx/Dockerfile" "${W}/blctx" 2>&1 | tee "${W}/blenv.log" \
        || ws_no_verdict "the bootloader environment could not be prepared, see ${W}/blenv.log"
fi

# ── compile ─────────────────────────────────────────────────────────────────

# compile_failed WHAT LOG: only a compiler, assembler or linker error says something about the
# source. Any other failure (network, disk, memory, kill, tool, missing output) is no verdict.
compile_failed() {
    local infra='No space left on device|Disk quota exceeded|Cannot allocate memory|out of memory|(^|[[:space:]])Killed([[:space:]]|$)|signal: [0-9]+|internal compiler error|Input/output error|Too many open files|Could not resolve host|ould not resolve|unable to download|[Ff]ailed to (download|fetch)|[Nn]etwork is unreachable|No such file or directory'
    local src='\.(c|h|s|S|cpp|hpp|inc|ld):[0-9]+(:[0-9]+)?: ([Ff]atal )?[Ee]rror:|undefined reference to|multiple definition of|region .* overflowed by'
    local log="${W}/$2" hit
    if ! grep -qE "${infra}" "${log}" && hit="$(grep -m1 -E "${src}" "${log}")"; then
        ws_error "$1 failed to build: ${hit:0:200}"
        ws_write_yaml ftbfs "Trezor One ${VERSION} (${TYPE}): $1 failed to build: ${hit:0:200}" "${HASHES[@]}"
        exit "${WS_EXIT_FAIL}"
    fi
    ws_no_verdict "$1: the build failed without a clear compiler or linker error, see ${log}"
}

# nix_build IMAGE NAME BITCOIN_ONLY COMMANDS: in an environment made by nix_env, no network
nix_build() {
    ws_ctr run --name "$2" --network none -e BITCOIN_ONLY="$3" -e PRODUCTION=1 -e UV_OFFLINE=1 -e UV_NO_SYNC=1 -e WS_CMD="$4" "$1" bash -c '
        . /home/builder/.nix-profile/etc/profile.d/nix.sh
        mkdir /home/builder/out
        exec nix-shell --run "set -e; cd legacy; git clean -dfx -e .venv; $WS_CMD"' 2>&1
}
# Here and not in nix_build: that runs in a pipe, where the library's list would be lost.
ws_track_container "${FW_RUN}"
ws_track_container "${BL_RUN}"
BL_MAKE="make -C vendor/libopencm3 lib/stm32/f2 && make && make -C bootloader"   # first three steps of cibuild

ws_info "Compiling the ${TYPE} firmware, no network..."
# The toolchain lines are only for the report; a gap there must not stop a finished build.
nix_build "${ENV_TAG}" "${FW_RUN}" "${BITCOIN_ONLY}" 'uv run script/cibuild
    cp firmware/trezor.bin /home/builder/out/firmware.bin
    { arm-none-eabi-gcc --version | head -n 1
      for l in libc.a libgcc.a libnosys.a; do sha256sum "$(arm-none-eabi-gcc -mcpu=cortex-m3 -mthumb -msoft-float -print-file-name=$l)"; done; } > /home/builder/out/toolchain.txt || true' \
    | tee "${W}/compile.log" || compile_failed "the firmware at ${TAG}" compile.log
ws_ctr cp "${FW_RUN}:/home/builder/out/." "${W}/built/" || ws_no_verdict "could not copy our firmware out of the container"
[[ -s "${W}/built/firmware.bin" ]] || ws_no_verdict "the build left no firmware file"

case "${BL_MODE}" in
    release)
        ws_info "Compiling bootloader ${BL_VERSION} from legacy/v${BL_RELEASE}, BITCOIN_ONLY=0, no network..."
        nix_build "${BL_IMAGE}" "${BL_RUN}" 0 "uv run sh -c '${BL_MAKE}'; cp bootloader/bootloader.bin /home/builder/out/" \
            | tee "${W}/bootloader.log" || compile_failed "bootloader ${BL_VERSION} at legacy/v${BL_RELEASE}" bootloader.log
        BL_OUT=/home/builder/out/bootloader.bin ;;
    tag)
        ws_info "Compiling bootloader ${BL_VERSION} from ${BL_TAG}..."
        ws_ctr run --name "${BL_RUN}" -e BITCOIN_ONLY=0 -e PRODUCTION=1 "${BL_ENV_TAG}" \
            nix-shell /src/ci/shell.nix --run "poetry run sh -c '${BL_MAKE}'" 2>&1 \
            | tee "${W}/bootloader.log" || compile_failed "bootloader ${BL_VERSION} at ${BL_TAG}" bootloader.log
        BL_OUT=/src/legacy/bootloader/bootloader.bin ;;
esac
if [[ "${BL_MODE}" != none ]]; then
    ws_ctr cp "${BL_RUN}:${BL_OUT}" "${W}/bootloader/rebuilt.bin" || ws_no_verdict "could not copy our bootloader out of the container"
    [[ -s "${W}/bootloader/rebuilt.bin" ]] || ws_no_verdict "the build left no bootloader file"
fi

# ── compare ──────────────────────────────────────────────────────────────────

fwcheck compare "${OFFICIAL}" built/firmware.bin built/built-with-official-signatures.bin cmp.txt diff_firmware.txt \
    || ws_no_verdict "our firmware could not be compared with the official file"
if [[ "${BL_MODE}" != none ]]; then
    fwcheck bootcmp ctx/src bootloader/rebuilt.bin blcmp.txt diff_bootloader.txt \
        || ws_no_verdict "our bootloader could not be compared with bootloader.dat"
else
    : > "${W}/blcmp.txt"
fi

MATCH="$(val cmp.txt match)" BL_LISTED="$(val bldat.txt ok)" BL_MATCH="$(val blcmp.txt match)"
BL_MATCH="${BL_MATCH:-0}" BL_DAT="$(val bldat.txt sha)" BL_OURS="$(val blcmp.txt sha)"
if [[ "${MATCH}" == 1 ]]; then
    REASON="The firmware file matches: every byte is the same, apart from the signatures and key numbers, which are proven with the public keys in the source."
else
    REASON="The firmware file does not match (differing bytes: $(val cmp.txt diff_bytes))."
fi
if [[ "${BL_LISTED}" == 1 ]]; then
    BL_LIST_NOTE="The bootloader in the firmware (bootloader.dat) is the one bl_check.txt lists for ${BL_VERSION}."
    [[ "$(val bldat.txt in_c)" == 1 ]] || BL_LIST_NOTE+=" bl_check.c does not hold its hash."
else
    BL_LIST_NOTE="bootloader.dat is not the bootloader bl_check.txt lists for ${BL_VERSION} (double sha256 $(val bldat.txt dd), listed: $(val bldat.txt listed | grep . || echo none))."
fi
if [[ "${BL_MODE}" == none ]]; then
    BL_NOTE="The bootloader in the firmware could not be checked against source."
elif [[ "${BL_MATCH}" == 1 ]]; then
    BL_NOTE="Our bootloader is the same as bootloader.dat, byte for byte."
else
    BL_NOTE="Our bootloader (sha256 ${BL_OURS}) differs from bootloader.dat (sha256 ${BL_DAT}) in $(val blcmp.txt diff_bytes) bytes. First difference: $(val blcmp.txt first)."
fi
[[ "$((MATCH + BL_LISTED + BL_MATCH))" == 3 ]] && VERDICT=reproducible || VERDICT=not_reproducible

mark() { [[ "$1" == 1 ]] && echo "1 (MATCHES)" || echo "0 (DOESN'T MATCH)"; }
MATCHES=$((MATCH + BL_LISTED + BL_MATCH))
ASIDE="195 bytes: 544-607 and 608-671 (two signatures, 64 bytes each), 672-735 (third signature, 64 bytes, unused, all zero), 736-738 (three key numbers)"
EMBEDDED="$(val bldat.txt offset)"
[[ "${EMBEDDED}" == -1 ]] && EMBEDDED="bootloader.dat was not found inside the official file" \
    || EMBEDDED="bootloader.dat ($(val bldat.txt size) bytes) is inside the official file at byte ${EMBEDDED}"

DIFF_TEXT="$(
    echo "BUILDS MATCH BINARIES"
    echo "${NAME} - arm-t1b1-${TYPE} - $(val cmp.txt sha) - $(mark "${MATCH}")"
    echo "bootloader.dat (bl_check.txt ${BL_VERSION}) - arm-t1b1 - ${BL_DAT} - $(mark "${BL_LISTED}")"
    echo "bootloader.bin (${BL_FROM}) - arm-t1b1 - ${BL_OURS:-N/A} - $(mark "${BL_MATCH}")"
    echo ""
    echo "SUMMARY"
    echo "total: 3"
    echo "matches: ${MATCHES}"
    echo "mismatches: $((3 - MATCHES))"
    echo ""
    echo "${REASON}"
    echo "${BL_ORIGIN}"
    echo "${BL_NOTE}"
    echo "${BL_LIST_NOTE}"
    echo ""
    echo "Set aside, ${ASIDE}"
    echo "Firmware signatures: both valid (public keys ${SIGNERS} in legacy/fw_signatures.c)"
    echo "Tag: ${TAG} (${WS_TAG_TYPE}), commit ${WS_COMMIT}; ${SIGS}"
)"
ws_results_block "${APP_ID}" N/A "${VERSION}" N/A "${VERDICT}" "${APP_HASH}" "${WS_COMMIT}" "${DIFF_TEXT}"
[[ "${MATCH}" == 1 ]] || { echo "Firmware, official against built:"; ws_diff_preview "${W}/diff_firmware.txt"; }
[[ "${BL_MATCH}" == 1 || "${BL_MODE}" == none ]] || { echo "Bootloader, bootloader.dat (official) against built:"; ws_diff_preview "${W}/diff_bootloader.txt"; }

echo "Publish appHash (the official file as verified); the hashes below are for reference."
echo "Verified file: ${NAME} (${TYPE}; ${ORIGIN}); its fingerprint is the one in releases.json."
echo "Our firmware + official signatures sha256: $(val cmp.txt sha)"
echo "Our firmware, unsigned, sha256:            $(val cmp.txt unsigned)"
echo "Firmware fingerprint, official:            ${FP}"
echo "Firmware fingerprint, ours:                $(val cmp.txt fingerprint)"
echo "bootloader.dat sha256:                     ${BL_DAT}"
echo "bootloader.dat double sha256:              $(val bldat.txt dd)"
echo "bl_check.txt entry for ${BL_VERSION}:             $(val bldat.txt listed | grep . || echo none)"
echo "Our bootloader sha256:                     ${BL_OURS:-not built}"
echo "Our bootloader double sha256:              $(val blcmp.txt dd | grep . || echo not built)"
echo "${EMBEDDED}."
echo "Compiler and its ready-made libraries (the firmware is linked with these):"
cat "${W}/built/toolchain.txt" 2>/dev/null || echo "not available"
echo "Prebuilt binaries in the source folders of this firmware:"
echo "${PREBUILT:-none}"
echo "Evidence: ${W}"

# ── COMPARISON_RESULTS.yaml ───────────────────────────────────────────────────

NOTES="${REASON}
${BL_ORIGIN}
${BL_NOTE}
${BL_LIST_NOTE}
Verified file: ${NAME} (${TYPE}; ${ORIGIN}). Its fingerprint is the one in Trezor's releases.json.
Built from ${TAG} (commit ${WS_COMMIT}) with upstream's shell.nix, uv.lock and legacy/script/cibuild, compiled offline.
Compared: every byte of the file. Copied from the official file, ${ASIDE}. Both signatures verify with public keys ${SIGNERS} in the source."
ws_write_yaml "${VERDICT}" "${NOTES}" "${HASHES[@]}"
[[ "${VERDICT}" == reproducible ]] || exit "${WS_EXIT_FAIL}"
exit "${WS_EXIT_OK}"
