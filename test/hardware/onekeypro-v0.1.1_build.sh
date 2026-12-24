#!/usr/bin/env bash
#
# onekeypro-v0.1.1_build.sh - reproducible-build check of OneKey Pro firmware
# Version: v0.1.1
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny
# Last modified on: 2026-12-24
# Project: https://github.com/OneKeyHQ/firmware-pro
# App ID: onekey.pro
#
# Verifies the OneKey Pro firmware, standard edition (tag vX.Y.Z) or Bitcoin-only edition
# (tag vX.Y.Z-btc). The official file is the combined one the OneKey app installs, exactly
# three parts: the main-chip firmware, then two encrypted parts for the thd89 secure element.
#
# Steps:
#  1. Take the --binary file, or download the file OneKey's update feed serves for this
#     version (GitHub release if the feed does not list it). It must be one of the files in
#     the GitHub release, by sha256; else no verdict.
#  2. Split it into its three parts; no byte may be left over. Clone the tag and prove the
#     official signatures with the keys in that source.
#  3. Prepare the environment online: upstream's ci/shell.nix, poetry.lock and Cargo.lock.
#  4. Compile offline as upstream's CI does (.github/workflows/build-pro.yml; also OneKey's
#     guide in WalletScrutiny GitLab #786): make -C core build_firmware, PRODUCTION=1, then
#     upstream's headertool.py -h, which fills in the code hashes. No signing key is used.
#  5. Copy the official signature into our build and compare every main-chip byte.
#
# Set aside, because only OneKey can make them: 65 bytes in the image header, the key marker
# (1 byte) and the signature (64 bytes), at offsets 2495-2559 when the vendor header is
# 1,536 bytes. A signature that does not verify gives no verdict.
# The two thd89 parts are not in the source, so nobody can rebuild them. The combined file
# installs them, so it is not_reproducible even when the main-chip firmware matches
# (SE_CODE_RULE below). The report says both, and names the two parts.
#
# Usage:
#   onekeypro-v0.1.1_build.sh --version 4.21.0 [--type standard|bitcoin-only] [--arch arm]
#   onekeypro-v0.1.1_build.sh --version 4.21.0-btc        (Bitcoin-only edition)
#   onekeypro-v0.1.1_build.sh --binary /path/to/pro.X.Y.Z-Stable-....bin
#   (--binary: the combined file, the main-chip .signed.bin, or a directory holding them)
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

# thd89 secure-element code in the combined file (C13). Luis's rule of 2026-12-15: a file is
# not reproducible if it loads a binary onto the wallet that cannot be reproduced. Used here
# until he answers for thd89 itself (Danny, 2026-12-24).
#   counts    code our build does not make counts as a difference: not_reproducible
#   excluded  named in the report as not verified, no effect on the verdict
SE_CODE_RULE="counts"

REPO="https://github.com/OneKeyHQ/firmware-pro"
API="https://api.github.com/repos/OneKeyHQ/firmware-pro/releases/tags"
FEED="https://data.onekey.so/config.json"   # what the OneKey app reads

# Pinned images (2026-12-23). nix 2.23.3 is the version upstream's CI installs; nixpkgs, Rust
# and the ARM compiler are pinned by upstream's own ci/shell.nix.
NIX_IMAGE="docker.io/nixos/nix@sha256:5a2a7ee72e88528ff9422f16a8a0be580d8c173928369a20e8a6ba77a55cd95d"                  # 2.23.3
PY_IMAGE="docker.io/library/python@sha256:848ba4413eb897e225159b8fc1b02094576cbae4aa73fc13142608ae2c8c0e32"   # 3.12.12-alpine3.22
GIT_IMAGE="docker.io/alpine/git@sha256:062a01ad7a0eb17cff382bc5e26086b4d710e56dfdfdf001109a49b6d9bd378c"        # v2.47.2
WS_CHOWN_IMAGE="${GIT_IMAGE}"

VERSION=""
ARCH="arm"
TYPE=""
BINARY=""
EDITION=""   # standard or bitcoin-only; empty until something says which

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
[[ "${ARCH,,}" == arm ]] || ws_warn "--arch ${ARCH}: the OneKey Pro has only arm; continuing with arm."

case "${TYPE,,}" in
    ""|onekeypro|firmware) ;;   # the wallet file's type names no edition
    standard|stable|universal|multi|full)   EDITION="standard" ;;
    bitcoin-only|btc-only|bitcoinonly|btc)  EDITION="bitcoin-only" ;;
    *) ws_invalid "Unknown --type '${TYPE}'. Use standard or bitcoin-only." ;;
esac
VERSION="${VERSION#v}"
if [[ "${VERSION}" == *-btc ]]; then
    [[ "${EDITION}" != standard ]] || ws_invalid "--version ${VERSION} is Bitcoin-only, but --type is ${TYPE}."
    EDITION="bitcoin-only"
    VERSION="${VERSION%-btc}"
fi

if [[ -n "${BINARY}" ]]; then
    [[ -e "${BINARY}" ]] || ws_invalid "Binary not found: ${BINARY}"
    BINARY="$(readlink -f "${BINARY}")"
    if [[ -d "${BINARY}" ]]; then
        # One edition: the one asked for, else standard, else Bitcoin-only. The combined
        # file (its name has the thd89 address 0x10) goes before the main-chip file.
        PICKED=()
        for e in ${EDITION:-standard bitcoin-only}; do
            COMBINED=() MAIN=()
            for f in "${BINARY}"/pro.*-Stable*.bin; do
                n="${f##*/}"
                [[ -f "${f}" && "${n}" != pro.bootloader* ]] || continue
                [[ -z "${VERSION}" || "${n}" == "pro.${VERSION}-"* ]] || continue
                if [[ "${n}" == *-Stable-btc-* ]]; then [[ "${e}" == bitcoin-only ]] || continue
                else [[ "${e}" == standard ]] || continue; fi
                if [[ "${n}" == *_0x10* ]]; then COMBINED+=("${f}"); else MAIN+=("${f}"); fi
            done
            PICKED=("${COMBINED[@]}")
            [[ ${#PICKED[@]} -gt 0 ]] || PICKED=("${MAIN[@]}")
            [[ ${#PICKED[@]} -eq 0 ]] || break
        done
        [[ ${#PICKED[@]} -gt 0 ]] || ws_invalid "No matching pro.X.Y.Z-Stable-*.bin in ${BINARY}."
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
ws_workspace onekeypro "${VERSION}" "${EDITION}"
W="${WS_WORKDIR}"
mkdir -- "${W}/official" "${W}/ctx" "${W}/built"
IMAGE_TAG="localhost/onekeypro-env-${VERSION}:${WS_RUN_ID}"
RUN_NAME="onekeypro-build-${VERSION}-${WS_RUN_ID}"

# ── fwcheck.py: everything that reads firmware bytes, in the Python container ─

cat > "${W}/fwcheck.py" <<'PYEOF'
# Standard library only. Exit 0 = done, 3 = not a OneKey Pro firmware file, 4 = anything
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

IMG, MARK = 1024, 65      # image header size; key marker + signature at its end
BLOCK = 256 * 1024        # code hash block; the first one is shorter by both headers

class Fw:
    """OKTV vendor header | TC2F image header | code | TF89 secure-element parts"""
    def __init__(s, b):
        if len(b) < 4096 or b[:4] != b"OKTV": die(3, "not a OneKey Pro firmware file (no OKTV vendor header)")
        s.b, s.vlen = b, struct.unpack_from("<I", b, 4)[0]
        s.code = s.vlen + IMG
        if not 512 <= s.vlen <= 65536 or len(b) < s.code or b[s.vlen:s.vlen + 4] != b"TC2F":
            die(3, "not a OneKey Pro firmware file (no TC2F image header)")
        s.vh, s.ih = b[:s.vlen], b[s.vlen:s.code]
        hlen, _, clen = struct.unpack_from("<III", s.ih, 4)
        s.end = s.code + clen
        if hlen != IMG or s.end > len(b): die(3, "image header sizes do not fit the file")
        s.version = "%d.%d.%d" % tuple(s.ih[24:27])
        s.edition = {0: "standard", 1: "bitcoin-only"}.get(struct.unpack_from("<I", s.ih, 544)[0], "unknown")
        s.mark = s.code - MARK          # first byte set aside; s.code is the end
        s.block = struct.unpack_from("<I", s.ih, 28)[0] or BLOCK   # 0 means 256 KB, as in upstream's image.c
        s.parts, p = [], s.end          # (offset, length, version, address, sha256)
        while p < len(b):
            h = b[p:p + IMG]
            n = IMG + struct.unpack_from("<I", h, 12)[0] if len(h) == IMG and h[:4] == b"TF89" else 0
            if not n or p + n > len(b): die(4, f"unknown data after the main-chip firmware, at offset {p}")
            s.parts.append((p, n, "%d.%d.%d" % tuple(h[16:19]), "0x%02x" % h[28], sha(b[p:p + n])))
            p += n
        if s.parts and sorted(x[3] for x in s.parts) != ["0x10", "0x13"]:   # releases use either order
            die(4, "the thd89 parts are not the two expected ones (0x10 and 0x13): " + ", ".join(x[3] for x in s.parts))

# ed25519 with OneKey's (Trezor's) cosigning: the signers' public keys are summed
q = 2**255 - 19; L = 2**252 + 27742317777372353535851937790883648493
d = -121665 * pow(121666, q - 2, q) % q; I = pow(2, (q - 1) // 4, q)
def xof(y):
    x2 = (y * y - 1) * pow(d * y * y + 1, q - 2, q) % q; x = pow(x2, (q + 3) // 8, q)
    if (x * x - x2) % q: x = x * I % q
    if (x * x - x2) % q: raise ValueError("not a point")
    return x
def dec(k):
    n = int.from_bytes(k, "little"); y = n & (2**255 - 1); x = xof(y)
    if x & 1 != n >> 255: x = q - x
    return (x, y, 1, x * y % q)
def add(P, Q):
    A = (P[1] - P[0]) * (Q[1] - Q[0]) % q; B = (P[1] + P[0]) * (Q[1] + Q[0]) % q
    C = 2 * P[3] * Q[3] * d % q; D = 2 * P[2] * Q[2] % q
    E, F, G, H = B - A, D - C, D + C, B + A
    return (E * F % q, G * H % q, F * G % q, E * H % q)
def mul(n, P):
    R = (0, 1, 1, 0)
    while n:
        if n & 1: R = add(R, P)
        P = add(P, P); n >>= 1
    return R
def enc(P):
    z = pow(P[2], q - 2, q); x, y = P[0] * z % q, P[1] * z % q
    return (y | (x & 1) << 255).to_bytes(32, "little")
def ed_ok(msg, sig, keys):
    y = 4 * pow(5, q - 2, q) % q; x = xof(y); x = x if x % 2 == 0 else q - x
    P = (0, 1, 1, 0)
    for k in keys: P = add(P, dec(k))
    pk, S = enc(P), int.from_bytes(sig[32:], "little")
    if S >= L: return False
    h = int.from_bytes(hashlib.sha512(sig[:32] + pk + msg).digest(), "little") % L
    A = dec(pk)
    return enc(add(mul(S, (x, y, 1, x * y % q)), mul(h, (q - A[0], A[1], 1, q - A[3])))) == sig[:32]
def signed(h, keys, m):
    """Signers' key numbers (from 1) if header h carries a valid m-of-n signature, else None."""
    mask = h[-MARK]; who = [i for i in range(8) if mask >> i & 1]
    if len(who) != m or m < 1 or who[-1] >= len(keys): return None
    digest = hashlib.blake2s(h[:-MARK] + bytes(MARK)).digest()
    try: ok = ed_ok(digest, h[-64:], [keys[i] for i in who])
    except ValueError: ok = False
    return "+".join(str(i + 1) for i in who) if ok else None

def inspect(path, out):
    f = Fw(read(path))
    put(out, version=f.version, edition=f.edition, sha=sha(f.b), size=len(f.b), main_sha=sha(f.b[:f.end]),
        main_size=f.end, mark=f.mark, last=f.code - 1, parts=len(f.parts))
    with open(out + ".parts", "w") as o:
        for p in f.parts: o.write("offset %d, %d bytes, thd89 version %s, address %s, sha256 %s\n" % p)

def release(path, version, edition, out, feed=None):
    """The release's combined and main-chip files, and the update feed's entry."""
    assets = [a for a in json.loads(read(path)).get("assets", []) if a.get("name", "").endswith(".bin")]
    dig = lambda a: (a.get("digest") or "").removeprefix("sha256:")
    pre = f"pro.{version}-Stable-" + ("btc-" if edition == "bitcoin-only" else "")
    fw = [a for a in assets if a["name"].startswith(pre) and (edition == "bitcoin-only" or "-Stable-btc-" not in a["name"])]
    kv = {"published": " ".join(dig(a) for a in assets if dig(a))}
    for key, hits in (("comb", [a for a in fw if "_0x10" in a["name"]]),
                      ("main", [a for a in fw if "_0x10" not in a["name"] and a["name"].endswith(".signed.bin")])):
        if len(hits) > 1: die(4, f"release lists more than one {key} file: " + ", ".join(a["name"] for a in hits))
        if hits: kv.update({key + "_name": hits[0]["name"], key + "_url": hits[0]["browser_download_url"], key + "_sha": dig(hits[0])})
    if feed:
        for k, entries in json.loads(read(feed))["pro"].items():
            if not re.fullmatch(r"firmware(-btc)?(-v\d+)?", k) or ("-btc" in k) != (edition == "bitcoin-only"): continue
            for e in entries if isinstance(entries, list) else []:
                if ".".join(map(str, e.get("version") or [])) == version and e.get("url"):
                    if kv.get("feed_url", e["url"]) != e["url"]: die(4, "the update feed lists two files for this version")
                    kv.update(feed_url=e["url"], feed_size=e.get("expectedSize") or "")
    put(out, **kv)

def prove(path, src, out):
    """C13: every signature must verify with keys from the tagged source."""
    f = Fw(read(path))
    c = read(src + "/core/embed/fw_keys/fw_keys.c").decode()
    if "#if PRODUCTION" not in c or "#else" not in c: die(4, "fw_keys.c does not have the expected layout")
    c = c.split("#if PRODUCTION")[1].split("#else")[0]
    keys = [bytes.fromhex(k.replace("\\x", "")) for k in re.findall(r'"((?:\\x[0-9a-fA-F]{2}){32})"', c)]
    m, n = (int((re.search(rf"FW_KEY_{x} = (\d+)", c) or [0, 0])[1]) for x in "MN")
    if len(keys) != n or not 1 <= m <= n: die(4, "could not read OneKey's production keys from fw_keys.c")
    vs = signed(f.vh, keys, m)
    if not vs: die(4, "vendor header signature does not verify with OneKey's keys from the source")
    vm, vn = f.vh[14], f.vh[15]
    ks = signed(f.ih, [f.vh[32 + 32 * i:64 + 32 * i] for i in range(vn)], vm)
    if not ks: die(4, "firmware signature does not verify with the keys in the signed vendor header")
    p, i = f.code, 0
    while p < f.end:                    # the signature covers these hashes, they cover the code
        e = min(f.end, p + f.block - (f.code if i == 0 else 0))
        if i > 15 or hashlib.blake2s(f.b[p:e]).digest() != f.ih[32 + 32 * i:64 + 32 * i]:
            die(4, f"code block {i + 1} does not match its hash in the signed header")
        p, i = e, i + 1
    same = f.vh == read(src + "/core/embed/vendorheader/vendorheader_onekey_signed.bin")
    put(out, vendor=f"{m} of {n}, keys {vs}", image=f"{vm} of {vn}, keys {ks}", blocks=i, vendor_same="yes" if same else "no")

def compare(path, built, dest, out, diff):
    """Our build plus only the set-aside official bytes, against the whole main-chip part."""
    f, b = Fw(read(path)), bytearray(read(built))
    o = f.b[:f.end]
    if len(b) < f.code or b[:4] != b"OKTV" or b[f.vlen:f.vlen + 4] != b"TC2F": die(4, "our build is not laid out like the official file")
    if any(b[f.mark:f.code]): die(4, "our unsigned build already has bytes where the signature goes")
    raw = sha(b)
    b[f.mark:f.code] = o[f.mark:f.code]
    with open(dest, "wb") as x: x.write(b)
    areas = [("vendor header", 0, f.vlen), ("image header with code hashes", f.vlen, f.code), ("code", f.code, max(len(o), len(b)))]
    with open(out + ".areas", "w") as x:
        for name, s, e in areas: x.write(f"{name}|{s}|{e - 1}|{sha(b[s:e])}|{int(b[s:e] == o[s:e])}\n")
    runs, i, n = [], 0, min(len(o), len(b))
    if o[:n] != b[:n]:
        while i < n:
            if o[i:i + 4096] == b[i:i + 4096]: i += 4096; continue
            if o[i] == b[i]: i += 1; continue
            j = i
            while j < n and o[j] != b[j]: j += 1
            runs.append((i, j - i)); i = j
    if o != b:
        with open(diff, "w") as x:
            for s, k in runs:
                t = "..." if k > 16 else ""
                x.write(f"offset {s}, {k} bytes: official {o[s:s + min(k, 16)].hex()}{t} built {b[s:s + min(k, 16)].hex()}{t}\n")
            if len(o) != len(b): x.write(f"size: official {len(o)} bytes, built {len(b)} bytes\n")
    put(out, match=int(o == b), sha=sha(b), raw=raw, size=len(b), diff_bytes=sum(k for _, k in runs) + abs(len(o) - len(b)))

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
        3) "${wrong}" "${OFFICIAL} is not a OneKey Pro firmware file" ;;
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
EDITION="${EDITION:-standard}"
TAG="v${VERSION}" LABEL="${VERSION}" BTC=0 NAME_BTC=""
[[ "${EDITION}" == standard ]] || { TAG="v${VERSION}-btc" LABEL="${VERSION}-btc" BTC=1 NAME_BTC="btc-"; }
ws_info "OneKey Pro ${VERSION}, ${EDITION} edition, tag ${TAG}"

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
        ORIGIN="GitHub release ${TAG}, main-chip file; the release has no combined file and the update feed does not list this version"
    else
        ws_no_verdict "release ${TAG} lists no ${EDITION} firmware file"
    fi
    [[ "${URL}" == https://* ]] || ws_no_verdict "not an https address: ${URL}"
    OFFICIAL="$(basename "${URL}")"
    ws_info "Downloading ${URL}"
    ws_fetch "${URL}" "${W}/official/${OFFICIAL}"
    inspect
    SIZE="$(val release.txt feed_size)"
    [[ "${ORIGIN}" == GitHub* || -z "${SIZE}" || "${SIZE}" == "$(val fw.txt size)" ]] \
        || ws_no_verdict "${OFFICIAL} has $(val fw.txt size) bytes, but the update feed says ${SIZE}"
fi

APP_HASH="$(val fw.txt sha)" MAIN_HASH="$(val fw.txt main_sha)" PARTS="$(val fw.txt parts)"
PUBLISHED=" $(val release.txt published) "   # sha256 digests GitHub lists for this release
GITHUB_NOTE="its sha256 is the one GitHub lists for release ${TAG}"
if [[ "${PUBLISHED}" == "  " ]]; then
    GITHUB_NOTE="not checked: GitHub lists no digests for release ${TAG}"
    ws_warn "GitHub lists no digests for release ${TAG}; the file is checked by its signature only."
elif [[ "${PUBLISHED}" != *" ${APP_HASH} "* ]]; then
    ws_no_verdict "${OFFICIAL} (sha256 ${APP_HASH}) is not one of the files in GitHub release ${TAG}"
fi
ws_info "Official file: ${OFFICIAL} (${ORIGIN})"
ws_info "sha256 ${APP_HASH}; ${GITHUB_NOTE}"
HASHES=("${APP_HASH}")
# With "counts" the verdict is about the combined file only, not about its main-chip part.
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
    || ws_no_verdict "the official file's signature could not be proven with the keys in the source"
ws_ok "Official signatures verify: vendor header $(val proof.txt vendor); firmware $(val proof.txt image)"

# Prebuilt libraries committed in the source and linked into the firmware (C11).
PREBUILT="$(cd "${SRC}" && find core -type f \( -name '*.a' -o -name '*.lib' -o -name '*.so' \) -exec sha256sum {} + | sort -k2)" \
    || ws_no_verdict "could not list the prebuilt libraries"

# ── build environment: every download happens here, so a failure is no verdict ─

cat > "${W}/ctx/Dockerfile" <<DOCKERFILE_EOF
FROM ${NIX_IMAGE}
COPY src /src
WORKDIR /src
RUN nix-shell --run "poetry install"
RUN cd core/embed/rust && nix-shell /src/shell.nix --run "cargo fetch --locked && cargo fetch --locked --target thumbv7em-none-eabihf -Z build-std=core"
DOCKERFILE_EOF

ws_info "Preparing the build environment (Nix, Poetry, Cargo)..."
ws_track_image "${IMAGE_TAG}"
ws_ctr build -t "${IMAGE_TAG}" -f "${W}/ctx/Dockerfile" "${W}/ctx" 2>&1 | tee "${W}/env.log" \
    || ws_no_verdict "the build environment could not be prepared, see ${W}/env.log"

# ── compile, without network ─────────────────────────────────────────────────

# Only a compiler, assembler or linker error says something about the source. Any other
# failure (network, disk, memory, kill, tool, missing output) is no verdict.
compile_failed() {
    local infra='No space left on device|Disk quota exceeded|Cannot allocate memory|out of memory|(^|[[:space:]])Killed([[:space:]]|$)|signal: 9|Could not resolve host|failed to download|unable to download'
    local src='\.(c|h|s|S|cpp|hpp|inc):[0-9]+(:[0-9]+)?: [Ee]rror:|^error\[E[0-9]{4}\]|undefined reference to|multiple definition of|region .* overflowed by'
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
ws_ctr run --name "${RUN_NAME}" --network none -e PRODUCTION=1 -e CARGO_NET_OFFLINE=true "${IMAGE_TAG}" sh -c '
    set -e
    n() { nix-shell --option substitute false --run "$1"; }   # everything is in the image already
    n "poetry run make -C core build_firmware BITCOIN_ONLY='"${BTC}"'"
    set -- core/build/firmware/pro.'"${VERSION}"'-Stable-'"${NAME_BTC}"'????-'"${WS_COMMIT:0:7}"'.bin
    [ -f "$1" ] || { echo "WS: the build did not name its file by this version and commit"; exit 1; }
    n "poetry run core/tools/headertool.py -h $1"
    mkdir /out
    cp "$1" /out/built.bin
    cp core/build/firmware/firmware.elf /out/' 2>&1 | tee "${W}/compile.log" \
    || compile_failed
ws_ctr cp "${RUN_NAME}:/out/." "${W}/built/" || ws_no_verdict "could not copy our build out of the container"

# ── compare ──────────────────────────────────────────────────────────────────

fwcheck compare "official/${OFFICIAL}" built/built.bin built/built-with-official-signature.bin cmp.txt diff_full.txt \
    || ws_no_verdict "our build could not be compared with the official file"

VERDICT=not_reproducible
[[ "$(val cmp.txt match)" != 1 ]] || VERDICT=reproducible
SE_NOTE="" REASON=""
if [[ "${PARTS}" -gt 0 ]]; then
    case "${SE_CODE_RULE}" in
        excluded) SE_NOTE="no effect on the verdict" ;;
        counts)   SE_NOTE="counted as a difference"; VERDICT=not_reproducible ;;
        *)        ws_no_verdict "unknown SE_CODE_RULE '${SE_CODE_RULE}'" ;;
    esac
    [[ "${SE_CODE_RULE}" != counts || "$(val cmp.txt match)" != 1 ]] \
        || REASON="The main-chip firmware matches. Only the two thd89 parts cannot be rebuilt, and that alone makes this file not_reproducible."
fi

mark() { [[ "$1" == 1 ]] && echo "1 (MATCHES)" || echo "0 (DOESN'T MATCH)"; }
LINES=("main-chip firmware, all $(val fw.txt main_size) bytes - $(val cmp.txt sha) - $(mark "$(val cmp.txt match)")")
MATCHES="$(val cmp.txt match)"
while IFS='|' read -r name from to hash same; do
    LINES+=("${name}, bytes ${from}-${to} - ${hash} - $(mark "${same}")")
    MATCHES=$((MATCHES + same))
done < "${W}/cmp.txt.areas"
if [[ "${SE_CODE_RULE}" == counts && "${PARTS}" -gt 0 ]]; then
    while IFS= read -r part; do
        LINES+=("thd89 part, ${part%%,*}, not in our build, no public source - $(mark 0)")
    done < "${W}/fw.txt.parts"
fi

DIFF_TEXT="$(
    echo "Our build + official signature bytes $(val fw.txt mark)-$(val fw.txt last), against the official file:"
    printf '%s\n' "${LINES[@]}"
    echo ""
    echo "SUMMARY"
    echo "total: ${#LINES[@]}"
    echo "matches: ${MATCHES}"
    echo "mismatches: $(( ${#LINES[@]} - MATCHES ))"
    [[ -z "${REASON}" ]] || { echo ""; echo "${REASON}"; }
    echo ""
    echo "Set aside: key marker (1 byte) at offset $(val fw.txt mark), signature (64 bytes) at offset $(( $(val fw.txt mark) + 1 ))"
    if [[ "${PARTS}" -gt 0 ]]; then
        echo "NOT VERIFIED (encrypted thd89 secure-element code, no public source), ${SE_NOTE}:"
        cat "${W}/fw.txt.parts"
    fi
    echo ""
    echo "Firmware signature: valid ($(val proof.txt image)); vendor header signature: valid ($(val proof.txt vendor))"
    echo "Tag: ${TAG} (${WS_TAG_TYPE}), commit ${WS_COMMIT}; ${SIGS}"
)"
ws_results_block onekey.pro N/A "${LABEL}" N/A "${VERDICT}" "${APP_HASH}" "${WS_COMMIT}" "${DIFF_TEXT}"
ws_diff_preview "${W}/diff_full.txt"

if [[ "${PARTS}" -gt 0 ]]; then
    FILE_NOTE="Verified file: ${OFFICIAL} (${ORIGIN}). It is the combined file the OneKey app installs and splits exactly into three parts: main-chip firmware and two thd89 parts."
else
    FILE_NOTE="Verified file: ${OFFICIAL} (${ORIGIN}). It holds only the main-chip firmware."
    [[ -z "$(val release.txt comb_name)" ]] || FILE_NOTE="${FILE_NOTE} The OneKey app installs the combined file $(val release.txt comb_name), which adds thd89 code."
fi
echo "Publish appHash (the official file as verified); the hashes below are for reference."
echo "${FILE_NOTE}"
echo "GitHub: ${GITHUB_NOTE}"
echo "Official main-chip firmware sha256:       ${MAIN_HASH}"
echo "Our build + official signature sha256:    $(val cmp.txt sha)"
echo "Our build, unsigned, sha256:              $(val cmp.txt raw)"
echo "Vendor header equals the one in the source: $(val proof.txt vendor_same)"
echo "Prebuilt libraries committed in the source (no public source found for libFpalgorithm.a):"
echo "${PREBUILT:-none}"
echo "Evidence: ${W}"

# ── COMPARISON_RESULTS.yaml ───────────────────────────────────────────────────

NOTES="${FILE_NOTE}
GitHub: ${GITHUB_NOTE}.
Built from ${TAG} (${EDITION} edition, commit ${WS_COMMIT}) as in upstream's CI, compiled offline.
Compared: every byte of the main-chip firmware, our build plus the official bytes $(val fw.txt mark)-$(val fw.txt last) (key marker and signature), which only OneKey can make. That signature verifies with the production keys in the source."
[[ -z "${REASON}" ]] || NOTES="${REASON}
${NOTES}"
if [[ "${PARTS}" -gt 0 ]]; then
    NOTES="${NOTES}
NOT VERIFIED, ${SE_NOTE}: encrypted code for the thd89 secure element, which has no public source.
$(cat "${W}/fw.txt.parts")"
fi
if [[ -n "${PREBUILT}" ]]; then
    NOTES="${NOTES}
Prebuilt library files committed in the source under core/ (sha256, path). libFpalgorithm.a is closed fingerprint code that the firmware links:
${PREBUILT}"
fi
if [[ "$(val cmp.txt match)" != 1 ]]; then
    NOTES="${NOTES}
Main-chip firmware: $(val cmp.txt diff_bytes) bytes differ."
fi
ws_write_yaml "${VERDICT}" "${NOTES}" "${HASHES[@]}"
[[ "${VERDICT}" == reproducible ]] || exit "${WS_EXIT_FAIL}"
exit "${WS_EXIT_OK}"
