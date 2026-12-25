#!/usr/bin/env bash
#
# onekeyclassic1s-v0.2.0_build.sh - reproducible-build check of OneKey Classic 1S firmware
# Version: v0.2.0
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny
# Last modified on: 2026-12-24
# Project: https://github.com/OneKeyHQ/firmware-classic1s
# App ID: onekey.classic.1s
#
# Verifies the OneKey Classic 1S firmware, universal edition (tag vX.Y.Z) or Bitcoin-only
# edition (tag vX.Y.Z-btc). The official file is the combined one the OneKey app installs,
# exactly two parts: the main firmware, then one encrypted part for the thd89 secure element.
#
# Steps:
#  1. Take the --binary file, or download the file OneKey's update feed serves for this
#     version (GitHub release if the feed does not list it). It must be one of the files in
#     the GitHub release, by sha256; else no verdict.
#  2. Split it into its two parts; no byte may be left over. Clone the tag and prove the
#     official signatures with the keys in that source.
#  3. Prepare the environment online: upstream's shell.nix, poetry.lock, legacy/script/setup.
#  4. Compile offline as upstream's CI does (.github/workflows/build-classic1s.yml):
#     legacy/script/cibuild with PRODUCTION=1. No signing key is used.
#  5. Copy the official signatures into our build and compare every byte of the main firmware.
#     The main firmware carries a bootloader, taken from a file in the source. cibuild also
#     compiles that bootloader; compare it with the bytes in the official file.
#
# Set aside, because only OneKey can make them: header bytes 544-803, four signatures (64
# bytes each) and their key numbers (4 bytes). A signature that does not verify gives no
# verdict.
# The thd89 part is not in the source, so nobody can rebuild it. The device installs it from
# the combined file, so that file is not_reproducible even when the main firmware and the
# bootloader match (SE_CODE_RULE below). The report says both, and names the part.
#
# Usage:
#   onekeyclassic1s-v0.2.0_build.sh --version 3.21.0 [--type universal|btc-only] [--arch arm]
#   onekeyclassic1s-v0.2.0_build.sh --version 3.21.0-btc        (Bitcoin-only edition)
#   onekeyclassic1s-v0.2.0_build.sh --binary /path/to/classic1s.X.Y.Z-Stable-....bin
#   (--binary: the combined file, the main .signed.bin, or a directory holding them)
#
# Host requirements: Bash, curl, sha256sum, and Podman or Docker. Run as a normal user.
# Each run uses its own new workspace in the caller's directory and hands ownership back.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict (then no YAML); 2 invalid
# input, root or library unavailable (no YAML); 130 stopped (no YAML).
#
# Disclaimer: provided as-is, without warranty. A reproducible result is not a
# security audit; it only shows the official binary matches the public source.

set -eEo pipefail

SCRIPT_VERSION="v0.2.0"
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

# thd89 secure-element code in the combined file (C13). Luis's rule of 2026-12-15: a file is
# not reproducible if it loads a binary onto the wallet that cannot be reproduced. Used here,
# as for the OneKey Pro, until he answers for thd89 itself (Danny, 2026-12-24).
#   counts    code our build does not make counts as a difference: not_reproducible
#   excluded  named in the report as not verified, no effect on the verdict
SE_CODE_RULE="counts"

REPO="https://github.com/OneKeyHQ/firmware-classic1s"
API="https://api.github.com/repos/OneKeyHQ/firmware-classic1s/releases/tags"
FEED="https://data.onekey.so/config.json"   # what the OneKey app reads

# Pinned images. nix 2.23.3 is the version upstream's CI installs; nixpkgs, Rust and the ARM
# compiler are pinned by upstream's own shell.nix.
NIX_IMAGE="docker.io/nixos/nix@sha256:5a2a7ee72e88528ff9422f16a8a0be580d8c173928369a20e8a6ba77a55cd95d"                  # 2.23.3
PY_IMAGE="docker.io/library/python@sha256:848ba4413eb897e225159b8fc1b02094576cbae4aa73fc13142608ae2c8c0e32"   # 3.12.12-alpine3.22
GIT_IMAGE="docker.io/alpine/git@sha256:062a01ad7a0eb17cff382bc5e26086b4d710e56dfdfdf001109a49b6d9bd378c"        # v2.47.2
WS_CHOWN_IMAGE="${GIT_IMAGE}"

VERSION=""
ARCH="arm"
TYPE=""
BINARY=""
EDITION=""   # universal or btc-only; empty until something says which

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

[[ -n "${VERSION}" || -n "${BINARY}" ]] || ws_invalid "Provide --version <X.Y.Z[-btc]> or --binary <path>."
[[ "${ARCH,,}" == arm ]] || ws_warn "--arch ${ARCH}: the OneKey Classic 1S has only arm; continuing with arm."

case "${TYPE,,}" in
    "") ;;
    universal|standard|stable|multi|full)   EDITION="universal" ;;
    btc-only|bitcoin-only|bitcoinonly|btc)  EDITION="btc-only" ;;
    *) ws_invalid "Unknown --type '${TYPE}'. Use universal or btc-only." ;;
esac
VERSION="${VERSION#v}"
if [[ "${VERSION}" == *-btc ]]; then
    [[ "${EDITION}" != universal ]] || ws_invalid "--version ${VERSION} is Bitcoin-only, but --type is ${TYPE}."
    EDITION="btc-only"
    VERSION="${VERSION%-btc}"
fi

if [[ -n "${BINARY}" ]]; then
    [[ -e "${BINARY}" ]] || ws_invalid "Binary not found: ${BINARY}"
    BINARY="$(readlink -f "${BINARY}")"
    if [[ -d "${BINARY}" ]]; then
        # One edition: the one asked for, else universal, else Bitcoin-only. The combined
        # file (its name has "thd89") goes before the main firmware alone.
        PICKED=()
        for e in ${EDITION:-universal btc-only}; do
            COMBINED=() MAIN=()
            for f in "${BINARY}"/classic1s.*-Stable*.bin; do
                n="${f##*/}"
                [[ -f "${f}" ]] || continue
                [[ -z "${VERSION}" || "${n}" == "classic1s.${VERSION}-"* ]] || continue
                if [[ "${n}" == *-Stable-btc-* ]]; then [[ "${e}" == btc-only ]] || continue
                else [[ "${e}" == universal ]] || continue; fi
                if [[ "${n}" == *thd89* ]]; then COMBINED+=("${f}"); else MAIN+=("${f}"); fi
            done
            PICKED=("${COMBINED[@]}")
            [[ ${#PICKED[@]} -gt 0 ]] || PICKED=("${MAIN[@]}")
            [[ ${#PICKED[@]} -eq 0 ]] || break
        done
        [[ ${#PICKED[@]} -gt 0 ]] || ws_invalid "No matching classic1s.X.Y.Z-Stable-*.bin in ${BINARY}."
        [[ ${#PICKED[@]} -eq 1 ]] || ws_invalid "More than one matching firmware file in ${BINARY}."
        BINARY="${PICKED[0]}"
    fi
    [[ -f "${BINARY}" ]] || ws_invalid "Not a file or directory: ${BINARY}"
    if [[ -z "${VERSION}" ]]; then
        VERSION="$(basename "${BINARY}" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
        [[ -n "${VERSION}" ]] || ws_invalid "Cannot derive the version from the file name; add --version."
        ws_info "Version from the file name: ${VERSION}"
    fi
fi
[[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "Invalid version format: ${VERSION}"

# ── results lock, container engine, per-run workspace ───────────────────────

ws_results_init
ws_engine
ws_workspace onekeyclassic1s "${VERSION}" "${EDITION}"
W="${WS_WORKDIR}"
mkdir -- "${W}/official" "${W}/ctx" "${W}/built"
IMAGE_TAG="localhost/onekeyclassic1s-env-${VERSION}:${WS_RUN_ID}"
RUN_NAME="onekeyclassic1s-build-${VERSION}-${WS_RUN_ID}"

# ── fwcheck.py: everything that reads firmware bytes, in the Python container ─

cat > "${W}/fwcheck.py" <<'PYEOF'
# Standard library only. Exit 0 = done, 3 = not a OneKey Classic 1S firmware file, 4 = anything
# else that is wrong with the data. Results go to key=value files the script reads.
import hashlib, json, re, struct, sys

def sha(b): return hashlib.sha256(b).hexdigest()
def die(code, msg): print("[fwcheck] " + msg); sys.exit(code)
def read(p):
    with open(p, "rb") as f: return f.read()
def put(path, **kv):
    if any(c in str(v) for v in kv.values() for c in "\r\n"): die(4, "a line break in a value from the release list or the update feed")
    with open(path, "w") as f:
        for k, v in kv.items(): f.write(f"{k}={v}\n")

IMG = 1024                # header size, main firmware and thd89 part
SIG, SIGEND = 544, 804    # four signatures and four key numbers, set aside
BLOCK = 256 * 1024        # code hash block; the first one is shorter by the header
BOOT = 64 * 1024          # room for the bootloader inside the main firmware

class Fw:
    """TRZF header | code | TF89 secure-element part. Offsets: legacy/fw_signatures.h"""
    def __init__(s, b):
        if len(b) < 4096 or b[:4] != b"TRZF" or b[24:28] != b"C2B2":
            die(3, "not a OneKey Classic 1S firmware file (no TRZF header for model C2B2)")
        s.b, s.end = b, IMG + struct.unpack_from("<I", b, 12)[0]
        if s.end > len(b): die(3, "the code length in the header does not fit the file")
        s.version = "%d.%d.%d" % tuple(b[955:958])
        s.edition = {0: "universal", 1: "btc-only"}.get(struct.unpack_from("<I", b, 947)[0], "unknown")
        s.parts, p = [], s.end          # (offset, length, version, address, sha256)
        while p < len(b):
            h = b[p:p + IMG]
            n = IMG + struct.unpack_from("<I", h, 12)[0] if len(h) == IMG and h[:4] == b"TF89" else 0
            if not n or p + n > len(b): die(4, f"unknown data after the main firmware, at offset {p}")
            s.parts.append((p, n, "%d.%d.%d" % tuple(h[16:19]), "0x%02x" % h[28], sha(b[p:p + n])))
            p += n
        if s.parts and [x[3] for x in s.parts] != ["0x10"]:
            die(4, "not the one expected thd89 part (0x10): " + ", ".join(x[3] for x in s.parts))

# ECDSA on secp256k1
q = 2**256 - 2**32 - 977; N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
def point(x, odd):
    y = pow(x**3 + 7, (q + 1) // 4, q)
    if x >= q or (y * y - x**3 - 7) % q: raise ValueError("not a point")
    return (x, y if y % 2 == odd else q - y)
G = point(0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798, 0)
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
    R = add(mul(int.from_bytes(digest, "big") * w % N, G), mul(r * w % N, point(int.from_bytes(key[1:], "big"), key[0] & 1)))
    return bool(R) and R[0] % N == r

def inspect(path, out):
    f = Fw(read(path))
    put(out, version=f.version, edition=f.edition, sha=sha(f.b), main_sha=sha(f.b[:f.end]), main_size=f.end, parts=len(f.parts))
    with open(out + ".parts", "w") as o:
        for p in f.parts: o.write("offset %d, %d bytes, thd89 version %s, address %s, sha256 %s\n" % p)

def release(path, version, edition, out, feed=None):
    """The release's combined and main files, and the update feed's entry."""
    assets = [a for a in json.loads(read(path)).get("assets", []) if a.get("name", "").endswith(".bin")]
    dig = lambda a: (a.get("digest") or "").removeprefix("sha256:")
    btc = edition == "btc-only"
    pre = f"classic1s.{version}-Stable-" + ("btc-" if btc else "")
    fw = [a for a in assets if a["name"].startswith(pre) and (btc or "-Stable-btc-" not in a["name"])]
    kv = {"published": " ".join(dig(a) for a in assets if dig(a))}
    for key, hits in (("comb", [a for a in fw if "thd89" in a["name"]]), ("main", [a for a in fw if "thd89" not in a["name"]])):
        if len(hits) > 1: die(4, f"release lists more than one {key} file: " + ", ".join(a["name"] for a in hits))
        if hits: kv.update({key + "_name": hits[0]["name"], key + "_url": hits[0]["browser_download_url"]})
    if feed:
        for k, entries in json.loads(read(feed))["classic1s"].items():
            if not re.fullmatch(r"firmware(-btc)?(-v\d+)?", k) or ("-btc" in k) != btc: continue
            for e in entries if isinstance(entries, list) else []:
                if ".".join(map(str, e.get("version") or [])) == version and e.get("url"):
                    if kv.get("feed_url", e["url"]) != e["url"]: die(4, "the update feed lists two files for this version")
                    kv["feed_url"] = e["url"]
    put(out, **kv)

def prove(path, src, out):
    """C13: all four signatures must verify with keys from the tagged source, as the bootloader checks them."""
    f = Fw(read(path))
    c = read(src + "/legacy/fw_signatures.c").decode()
    if "#if DEBUG_T1_SIGNATURES" not in c or "#else" not in c: die(4, "fw_signatures.c does not have the expected layout")
    c = c.split("#if DEBUG_T1_SIGNATURES", 1)[1].split("#else", 1)[1].split("#endif", 1)[0]
    keys = [bytes.fromhex(k.replace("\\x", "")) for k in re.findall(r'"((?:\\x[0-9a-fA-F]{2}){33})"', c)]
    if len(keys) != 7: die(4, "could not read OneKey's 7 production keys from fw_signatures.c")
    who = list(f.b[800:804])
    if len(set(who)) != 4 or min(who) < 1 or max(who) > 7: die(4, f"the header does not name 4 different keys: {who}")
    h = f.b[:SIG] + bytes(SIGEND - SIG) + f.b[SIGEND:IMG]
    d = hashlib.sha256(b"\x18Bitcoin Signed Message:\n\x20" + hashlib.sha256(h).digest()).digest()
    d = hashlib.sha256(d).digest()
    for i, k in enumerate(who):
        if not ec_ok(d, f.b[SIG + 64 * i:SIG + 64 * i + 64], keys[k - 1]):
            die(4, f"firmware signature {i + 1} does not verify with OneKey's key {k} from the source")
    p, i = IMG, 0
    while i < 16:                       # the signatures cover these hashes, they cover the code
        e = BLOCK * (i + 1)
        want = hashlib.sha256(f.b[p:min(e, f.end)].ljust(e - p, b"\xff")).digest() if p < f.end else bytes(32)
        if f.b[32 + 32 * i:64 + 32 * i] != want: die(4, f"code block {i + 1} does not match its hash in the signed header")
        p, i = e, i + 1
    if p < f.end: die(4, "the code is longer than its 16 hashes")
    put(out, keys="4 of 7, keys " + "+".join(map(str, who)))

def compare(path, built, boot, src, dest, out, diff):
    """Our build plus only the set-aside official bytes, against the whole main firmware."""
    f, b, bl = Fw(read(path)), bytearray(read(built)), read(boot)
    o = f.b[:f.end]
    if len(b) < 4096 or b[:4] != b"TRZF": die(4, "our build is not laid out like the official file")
    if any(b[SIG:SIGEND]): die(4, "our unsigned build already has bytes where the signatures go")
    if not 4096 < len(bl.rstrip(b"\0")) <= BOOT: die(4, "our bootloader has an unexpected size")
    raw = sha(b)
    b[SIG:SIGEND] = o[SIG:SIGEND]
    with open(dest, "wb") as x: x.write(b)
    n, shown = {}, []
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
        n[name] = c + abs(len(o) - len(b))
    differ("main firmware", o, bytes(b), 0)
    # bl_data.py fills the bootloader up with zeros. Where it sits: by our own copy, else by the source's file
    bl = bl.ljust(BOOT, b"\0")
    at = o.find(bl)
    if at < 0: at = o.find(read(src + "/legacy/firmware/bootloader.dat").ljust(BOOT, b"\0"))
    if at < 0: n["bootloader"] = BOOT; shown.append("bootloader: neither ours nor the file in the source is in the official firmware\n")
    else: differ("bootloader", o[at:at + BOOT], bl, at)
    with open(out + ".areas", "w") as x:
        for name, s, e in (("header with code hashes", 0, IMG), ("code", IMG, max(len(o), len(b)))):
            x.write(f"{name}, bytes {s}-{e - 1}|{sha(b[s:e])}|{int(b[s:e] == o[s:e])}\n")
        where = f"bytes {at}-{at + BOOT - 1}" if at >= 0 else "not found in the official file"
        x.write(f"bootloader inside the code, compiled on its own, {where}|{sha(bl)}|{int(not n['bootloader'])}\n")
    if shown:
        with open(diff, "w") as x: x.writelines(shown)
    put(out, match=int(o == b), sha=sha(b), raw=raw, diff_bytes=n["main firmware"], boot=int(not n["bootloader"]),
        boot_diff=n["bootloader"], code_official=sha(o[IMG:]), code_built=sha(b[IMG:]))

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

# ── official file ────────────────────────────────────────────────────────────

inspect() {   # OFFICIAL is set; a wrong --binary file is invalid input, a wrong download is no verdict
    local rc=0 wrong=ws_no_verdict
    [[ -z "${BINARY}" ]] || wrong=ws_invalid
    fwcheck inspect "official/${OFFICIAL}" fw.txt || rc=$?
    case "${rc}" in
        0) ;;
        3) "${wrong}" "${OFFICIAL} is not a OneKey Classic 1S firmware file" ;;
        *) ws_no_verdict "could not read ${OFFICIAL}" ;;
    esac
    [[ "$(val fw.txt version)" == "${VERSION}" ]] \
        || "${wrong}" "${OFFICIAL} holds version $(val fw.txt version), not ${VERSION}"
    EDITION="${EDITION:-$(val fw.txt edition)}"
    [[ "$(val fw.txt edition)" == "${EDITION}" ]] \
        || "${wrong}" "${OFFICIAL} is the $(val fw.txt edition) edition, not ${EDITION}"
}

if [[ -n "${BINARY}" ]]; then
    OFFICIAL="$(basename "${BINARY}")"
    cp -- "${BINARY}" "${W}/official/${OFFICIAL}" || ws_no_verdict "could not copy ${BINARY}"
    ORIGIN="given with --binary"
    inspect
fi
EDITION="${EDITION:-universal}"
TAG="v${VERSION}" LABEL="${VERSION}" NAME_BTC="" BUILD_ENV=(-e PRODUCTION=1)
[[ "${EDITION}" == universal ]] || { TAG="v${VERSION}-btc" LABEL="${VERSION}-btc" NAME_BTC="btc-"; BUILD_ENV+=(-e BITCOIN_ONLY=1); }
ws_info "OneKey Classic 1S ${VERSION}, ${EDITION} edition, tag ${TAG}"

ws_fetch "${API}/${TAG}" "${W}/release.json"
if [[ -n "${BINARY}" ]]; then
    fwcheck release release.json "${VERSION}" "${EDITION}" release.txt || ws_no_verdict "could not read the release list"
else
    ws_fetch "${FEED}" "${W}/feed.json"
    fwcheck release release.json "${VERSION}" "${EDITION}" release.txt feed.json || ws_no_verdict "could not read the release list or the update feed"
    URL="$(val release.txt feed_url)"
    if [[ -n "${URL}" ]]; then
        ORIGIN="the file OneKey's update feed serves to the OneKey app"
    elif URL="$(val release.txt comb_url)"; [[ -n "${URL}" ]]; then
        ORIGIN="GitHub release ${TAG}, combined file; the update feed does not list this version"
    elif URL="$(val release.txt main_url)"; [[ -n "${URL}" ]]; then
        ORIGIN="GitHub release ${TAG}, main firmware only; the release has no combined file and the update feed does not list this version"
    else
        ws_no_verdict "release ${TAG} lists no ${EDITION} firmware file"
    fi
    [[ "${URL}" == https://* ]] || ws_no_verdict "not an https address: ${URL}"
    OFFICIAL="$(basename "${URL}")"
    ws_info "Downloading ${URL}"
    ws_fetch "${URL}" "${W}/official/${OFFICIAL}"
    inspect
fi

APP_HASH="$(val fw.txt sha)" MAIN_HASH="$(val fw.txt main_sha)" PARTS="$(val fw.txt parts)"
PUBLISHED=" $(val release.txt published) "   # sha256 digests GitHub lists for this release
GITHUB_NOTE="its sha256 is the one GitHub lists for release ${TAG}"
if [[ "${PUBLISHED}" == "  " ]]; then
    GITHUB_NOTE="not checked: GitHub lists no digests for release ${TAG}"
    ws_warn "GitHub lists no digests for release ${TAG}; the file is checked by its signatures only."
elif [[ "${PUBLISHED}" != *" ${APP_HASH} "* ]]; then
    ws_no_verdict "${OFFICIAL} (sha256 ${APP_HASH}) is not one of the files in GitHub release ${TAG}"
fi
ws_info "Official file: ${OFFICIAL} (${ORIGIN})"
ws_info "sha256 ${APP_HASH}; ${GITHUB_NOTE}"
HASHES=("${APP_HASH}")
# With "counts" the verdict is about the combined file only, not about the main firmware in it.
[[ "${MAIN_HASH}" == "${APP_HASH}" || "${SE_CODE_RULE}" == counts ]] || HASHES+=("${MAIN_HASH}")

# ── source, and proof of the official signatures (C13) ───────────────────────

ws_info "Cloning ${REPO} at ${TAG} with all submodules..."
ws_git_checkout "${GIT_IMAGE}" "${REPO}" "${TAG}" "${W}/ctx/src"
SRC="${W}/ctx/src"
# Says only whether a signature is there: OneKey publishes no key to check it with.
# shellcheck disable=SC2046
SIGS="$(ws_ctr run --rm $(ws_user_flags) --network none -e HOME=/tmp -v "${SRC}:/s:ro" -w /s --entrypoint sh "${GIT_IMAGE}" -c '
    t=none; ! git cat-file tag "$1" 2>/dev/null | grep -q "BEGIN .*SIGNATURE" || t=present
    c=none; ! git cat-file commit HEAD | grep -q "^gpgsig" || c=present
    echo "tag signature: $t; commit signature: $c (not verified: no key pinned)"' sh "${TAG}")" \
    || ws_no_verdict "could not read the tag and commit signatures"

fwcheck prove "official/${OFFICIAL}" ctx/src proof.txt \
    || ws_no_verdict "the official file's signatures could not be proven with the keys in the source"
ws_ok "Official firmware signatures verify: $(val proof.txt keys)"

# Prebuilt libraries in the parts of the source this firmware is built from (C11).
PREBUILT="$(cd "${SRC}" && find legacy common crypto storage vendor -path vendor/micropython -prune -o -type f \
    \( -name '*.a' -o -name '*.lib' -o -name '*.so' -o -name '*.o' \) -exec sha256sum {} + | sort -k2)" \
    || ws_no_verdict "could not list the prebuilt libraries"

# ── build environment: every download happens here, so a failure is no verdict ─

cat > "${W}/ctx/Dockerfile" <<DOCKERFILE_EOF
FROM ${NIX_IMAGE}
COPY src /src
WORKDIR /src
RUN nix-shell --run "poetry install"
RUN nix-shell --run "poetry run ./legacy/script/setup"
DOCKERFILE_EOF

ws_info "Preparing the build environment (Nix, Poetry)..."
ws_track_image "${IMAGE_TAG}"
ws_ctr build -t "${IMAGE_TAG}" -f "${W}/ctx/Dockerfile" "${W}/ctx" 2>&1 | tee "${W}/env.log" \
    || ws_no_verdict "the build environment could not be prepared, see ${W}/env.log"

# ── compile, without network ─────────────────────────────────────────────────

# Only a compiler, assembler or linker error says something about the source. Any other
# failure (network, disk, memory, kill, tool, missing output) is no verdict.
compile_failed() {
    local infra='No space left on device|Disk quota exceeded|Cannot allocate memory|out of memory|(^|[[:space:]])Killed([[:space:]]|$)|signal: 9|Could not resolve host|failed to download|unable to download'
    local src='\.(c|h|s|S|cpp|hpp|inc):[0-9]+(:[0-9]+)?: ([Ff]atal )?[Ee]rror:|undefined reference to|multiple definition of|region .* overflowed by'
    local log="${W}/compile.log" hit
    if ! grep -qE "${infra}" "${log}" && hit="$(grep -m1 -E "${src}" "${log}")"; then
        ws_error "build failed: ${hit:0:200}"
        ws_write_yaml ftbfs "Build of ${REPO} ${TAG} (${EDITION} edition) failed: ${hit:0:200}" "${HASHES[@]}"
        exit "${WS_EXIT_FAIL}"
    fi
    ws_no_verdict "the build failed without a compiler or linker error, see ${log}"
}
ws_info "Compiling the ${EDITION} edition, no network..."
ws_track_container "${RUN_NAME}"
ws_ctr run --name "${RUN_NAME}" --network none "${BUILD_ENV[@]}" "${IMAGE_TAG}" sh -c '
    set -e
    # everything is in the image already
    nix-shell --option substitute false --run "poetry run ./legacy/script/cibuild"
    set -- legacy/firmware/classic1s.'"${VERSION}"'-Stable-'"${NAME_BTC}"'*'"${WS_COMMIT:0:7}"'.bin
    [ "$#" = 1 ] && [ -f "$1" ] || { echo "WS: the build did not name its file by this version and commit"; exit 1; }
    set -- "$1" legacy/bootloader/classic1s_bootloader*'"${WS_COMMIT:0:7}"'.bin
    [ "$#" = 2 ] && [ -f "$2" ] || { echo "WS: the build did not name its bootloader by this commit"; exit 1; }
    mkdir /out
    cp "$1" /out/built.bin
    cp "$2" /out/bootloader.bin' 2>&1 | tee "${W}/compile.log" \
    || compile_failed
ws_ctr cp "${RUN_NAME}:/out/." "${W}/built/" || ws_no_verdict "could not copy our build out of the container"

# ── compare ──────────────────────────────────────────────────────────────────

fwcheck compare "official/${OFFICIAL}" built/built.bin built/bootloader.bin ctx/src built/built-with-official-signatures.bin cmp.txt diff_full.txt \
    || ws_no_verdict "our build could not be compared with the official file"

MAIN_OK="$(val cmp.txt match)" BOOT_OK="$(val cmp.txt boot)"
VERDICT=not_reproducible
[[ "${MAIN_OK}${BOOT_OK}" != 11 ]] || VERDICT=reproducible
if [[ "${MAIN_OK}${BOOT_OK}" == 11 ]]; then
    REASON="The main firmware and the bootloader inside it match."
else
    REASON="The main firmware matches."
    [[ "${MAIN_OK}" == 1 ]] || REASON="The main firmware does not match (differing bytes: $(val cmp.txt diff_bytes))."
    if [[ "${BOOT_OK}" == 1 ]]; then REASON="${REASON} The bootloader inside it matches."
    else REASON="${REASON} The bootloader inside it does not match the one compiled from the source (differing bytes: $(val cmp.txt boot_diff))."; fi
fi
SE_NOTE=""
if [[ "${PARTS}" -gt 0 ]]; then
    case "${SE_CODE_RULE}" in
        excluded) SE_NOTE="no effect on the verdict" ;;
        counts)   SE_NOTE="counted as a difference"
                  if [[ "${VERDICT}" == reproducible ]]; then
                      REASON="${REASON} Only the thd89 part cannot be rebuilt, and that alone makes this file not_reproducible."
                  else REASON="${REASON} The thd89 part cannot be rebuilt either."; fi
                  VERDICT=not_reproducible ;;
        *)        ws_no_verdict "unknown SE_CODE_RULE '${SE_CODE_RULE}'" ;;
    esac
fi

mark() { [[ "$1" == 1 ]] && echo "1 (MATCHES)" || echo "0 (DOESN'T MATCH)"; }
LINES=("main firmware, all $(val fw.txt main_size) bytes - $(val cmp.txt sha) - $(mark "${MAIN_OK}")")
MATCHES="${MAIN_OK}"
while IFS='|' read -r name hash same; do
    LINES+=("${name} - ${hash} - $(mark "${same}")")
    MATCHES=$((MATCHES + same))
done < "${W}/cmp.txt.areas"
if [[ "${SE_CODE_RULE}" == counts && "${PARTS}" -gt 0 ]]; then
    while IFS= read -r part; do
        LINES+=("thd89 part, ${part%%,*}, not in our build, no public source - $(mark 0)")
    done < "${W}/fw.txt.parts"
fi

DIFF_TEXT="$(
    echo "Our build + official signature bytes 544-803, against the official file:"
    printf '%s\n' "${LINES[@]}"
    echo ""
    echo "SUMMARY"
    echo "total: ${#LINES[@]}"
    echo "matches: ${MATCHES}"
    echo "mismatches: $(( ${#LINES[@]} - MATCHES ))"
    echo ""
    echo "${REASON}"
    echo ""
    echo "Set aside: four signatures (64 bytes each) at offset 544, their key numbers (4 bytes) at offset 800"
    if [[ "${PARTS}" -gt 0 ]]; then
        echo "NOT VERIFIED (encrypted thd89 secure-element code, no public source), ${SE_NOTE}:"
        cat "${W}/fw.txt.parts"
    fi
    echo ""
    echo "Firmware signatures: valid ($(val proof.txt keys))"
    echo "Tag: ${TAG} (${WS_TAG_TYPE}), commit ${WS_COMMIT}; ${SIGS}"
)"
ws_results_block onekey.classic.1s N/A "${LABEL}" N/A "${VERDICT}" "${APP_HASH}" "${WS_COMMIT}" "${DIFF_TEXT}"
ws_diff_preview "${W}/diff_full.txt"

if [[ "${PARTS}" -gt 0 ]]; then
    FILE_NOTE="Verified file: ${OFFICIAL} (${ORIGIN}). It is a combined file and splits exactly into two parts: main firmware and one thd89 part. The device installs both, as read in the 3.21.0 bootloader source."
else
    FILE_NOTE="Verified file: ${OFFICIAL} (${ORIGIN}). It holds only the main firmware."
    [[ -z "$(val release.txt comb_name)" ]] || FILE_NOTE="${FILE_NOTE} The release also has the combined file $(val release.txt comb_name), which adds thd89 code."
fi
CODE="$(val cmp.txt code_official)"
echo "Publish appHash (the official file as verified); the hashes below are for reference."
echo "${FILE_NOTE}"
echo "GitHub: ${GITHUB_NOTE}"
echo "Official main firmware sha256:            ${MAIN_HASH}"
echo "Our build + official signatures sha256:   $(val cmp.txt sha)"
echo "Our build, unsigned, sha256:              $(val cmp.txt raw)"
echo "Code after the header, official sha256:   ${CODE} (the device shows ${CODE:0:7})"
echo "Code after the header, our build sha256:  $(val cmp.txt code_built)"
echo "Prebuilt libraries in the source this firmware is built from:"
echo "${PREBUILT:-none}"
echo "Evidence: ${W}"

# ── COMPARISON_RESULTS.yaml ───────────────────────────────────────────────────

NOTES="${REASON}
${FILE_NOTE}
GitHub: ${GITHUB_NOTE}.
Built from ${TAG} (${EDITION} edition, commit ${WS_COMMIT}) as in upstream's CI, compiled offline.
Compared: every byte of the main firmware, our build plus the official header bytes 544-803 (four signatures and their key numbers), which only OneKey can make. The signatures verify with the production keys in the source. The bootloader inside the firmware was also compiled from the source and compared."
if [[ "${PARTS}" -gt 0 ]]; then
    NOTES="${NOTES}
NOT VERIFIED, ${SE_NOTE}: encrypted code for the thd89 secure element, which has no public source.
$(cat "${W}/fw.txt.parts")"
fi
if [[ -n "${PREBUILT}" ]]; then
    NOTES="${NOTES}
Prebuilt library files in the source (sha256, path):
${PREBUILT}"
fi
ws_write_yaml "${VERDICT}" "${NOTES}" "${HASHES[@]}"
[[ "${VERDICT}" == reproducible ]] || exit "${WS_EXIT_FAIL}"
exit "${WS_EXIT_OK}"
