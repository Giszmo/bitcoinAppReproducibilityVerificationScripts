#!/usr/bin/env bash
#
# keystone3pro-v0.3.0_build.sh - reproducible-build check of Keystone 3 Pro firmware
# Version: v0.3.0
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny
# Last modified on: 2026-12-24
# Project: https://github.com/KeystoneHQ/keystone3-firmware
# App ID: keystone3.pro
#
# Verifies the official keystone3.bin of one variant: multi (web3), btc-only or cypherpunk.
# That file is a header with Keystone's signature plus a compressed flash image. The image
# holds the main firmware and, in some releases, a bootloader block and an end sector.
#
# Steps:
#  1. Take the --binary file, or download keystone3.bin from keyst.one. Check it against the
#     sha256 values in the text of the GitHub release, when there are any for this variant.
#  2. Check the sizes and both sha256 values in its header, decompress it, and split the
#     image: main firmware, bootloader block, end sector. Other bytes are named as unknown.
#     The block is searched in every version, with or without its "mh1903bootupdate" marker.
#  3. Clone the tag twice. Build upstream's Dockerfile and fetch the Rust crates online.
#  4. Compile both clones offline: python3 build.py -e production [-t btc_only|cypherpunk].
#  5. Compare every byte of the image with our build/mh1903.bin and build/mh1903_full.bin.
#
# Verdict: the source has no code for the bootloader block, so nobody can rebuild it. A device
# with another bootloader version installs it. A file with the block is therefore
# not_reproducible (Luis's rule of 2026-12-15); the report says if the main firmware matches.
# Set aside: the header with Keystone's signature, and the compression. The signature is not
# verified, because no public key for it was found in the source.
#
# Usage:
#   keystone3pro-v0.3.0_build.sh --version 4.0.6 [--type multi|btc-only|cypherpunk] [--arch arm]
#   keystone3pro-v0.3.0_build.sh --binary /path/to/keystone3.bin   (or a directory with it;
#       the version and variant are read from the file, --version and --type must agree)
#   --jobs N     parallel compile jobs (default: all cores)
#   --no-cache   build the container images without cache
#   KEYSTONE_SOURCE_IP: address of this host to download from; empty for the default route
#
# Host requirements: Bash, curl, sha256sum, and Podman or Docker. Run as a normal user.
# Each run uses its own new workspace in the caller's directory and hands ownership back.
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

REPO="https://github.com/KeystoneHQ/keystone3-firmware"
API="https://api.github.com/repos/KeystoneHQ/keystone3-firmware/releases/tags"
FILES="https://keyst.one/contents/KeystoneFirmwareG3"
# keyst.one blocks the build server's main address (walletScrutinyCom issue 1032), so the
# download uses this one when the host has it.
SOURCE_IP="${KEYSTONE_SOURCE_IP-66.29.128.153}"

# Pinned images. The build image itself is upstream's Dockerfile from the tag, as it is.
PY_IMAGE="docker.io/library/python@sha256:848ba4413eb897e225159b8fc1b02094576cbae4aa73fc13142608ae2c8c0e32"   # 3.12.12-alpine3.22
GIT_IMAGE="docker.io/alpine/git@sha256:062a01ad7a0eb17cff382bc5e26086b4d710e56dfdfdf001109a49b6d9bd378c"        # v2.47.2
WS_CHOWN_IMAGE="${GIT_IMAGE}"

VERSION=""
ARCH="arm"
TYPE=""     # multi, btc-only or cypherpunk; empty until something says which
BINARY=""
JOBS=""
CACHE=()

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
        --jobs)          ws_require_value "$1" "${2:-}"; JOBS="$2";    shift 2 ;;
        --no-cache)      CACHE=(--no-cache); shift ;;
        --help|-h)       usage; exit 0 ;;
        *)               ws_unknown_arg "$1" "${2:-}"; shift "${WS_SHIFT}" ;;
    esac
done

[[ -n "${VERSION}" || -n "${BINARY}" ]] || ws_invalid "Provide --version <X.Y.Z> or --binary <path>."
[[ "${ARCH,,}" == arm ]] || ws_warn "--arch ${ARCH}: the Keystone 3 Pro has only arm; continuing with arm."
case "${TYPE,,}" in
    "") ;;
    multi|multicoin|web3)                                    TYPE="multi" ;;
    btc|btc-only|btc_only|bitcoin|bitcoin-only|bitcoin_only) TYPE="btc-only" ;;
    cypherpunk)                                              TYPE="cypherpunk" ;;
    *) ws_invalid "Unknown --type '${TYPE}'. Use multi, btc-only or cypherpunk." ;;
esac
VERSION="${VERSION#v}"
[[ -z "${VERSION}" || "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "Invalid version format: ${VERSION}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
[[ "${JOBS}" =~ ^[1-9][0-9]*$ ]] || ws_invalid "Invalid --jobs '${JOBS}'."
if [[ -n "${BINARY}" ]]; then
    [[ -e "${BINARY}" ]] || ws_invalid "Binary not found: ${BINARY}"
    BINARY="$(readlink -f "${BINARY}")"
    [[ ! -d "${BINARY}" ]] || BINARY="${BINARY}/keystone3.bin"
    [[ -f "${BINARY}" ]] || ws_invalid "Not a file: ${BINARY}"
fi

# ── results lock, container engine, per-run workspace ───────────────────────

ws_results_init
ws_engine
ws_workspace keystone3pro "${VERSION:-from-file}" "${TYPE}"
W="${WS_WORKDIR}"
mkdir -- "${W}/official" "${W}/bin"
BASE_TAG="localhost/keystone3pro-base:${WS_RUN_ID}"
IMAGE_TAG="localhost/keystone3pro-env:${WS_RUN_ID}"

# ── fwcheck.py: everything that reads firmware bytes, in the Python container ─

cat > "${W}/fwcheck.py" <<'PYEOF'
# Standard library only. Exit 0 = done, 3 = not a Keystone 3 file, 4 = anything else that is
# wrong with the data. Results go to key=value files the script reads.
import hashlib, json, re, struct, sys

def sha(b): return hashlib.sha256(b).hexdigest()
def die(code, msg): print("[fwcheck] " + msg); sys.exit(code)
def read(p):
    with open(p, "rb") as f: return f.read()
def put(path, **kv):
    if any(c in str(v) for v in kv.values() for c in "\r\n"): die(4, "a line break in a value")
    with open(path, "w") as f:
        for k, v in kv.items(): f.write(f"{k}={v}\n")

HEAD = struct.Struct(">8sII32s32sIII")   # mark, sizes, sha256 values, encoding, chunk, encryption
S, CHUNK, LIMIT = 4096, 16384, 64 << 20  # flash sector, compression chunk, largest file
BOOT, APPEND, SIG = b"mh1903bootupdate", b"mh1903append", 0x134

def chunk(s, p):
    """One QuickLZ level-3 chunk at p: (plain bytes, next p). The header hashes prove the result."""
    f = s[p]; w = 4 if f & 2 else 1; h = 1 + 2 * w
    size, n = int.from_bytes(s[p + 1:p + 1 + w], "little"), int.from_bytes(s[p + 1 + w:p + h], "little")
    if f & 0xfc != 0x4c or not h < size <= len(s) - p or not 0 < n <= CHUNK: die(4, "damaged compression chunk")
    i, end = p + h, p + size
    if not f & 1: return s[i:end], end
    o, ctl = bytearray(), 1
    while len(o) < n:
        if i >= end: die(4, "damaged compression chunk")
        if ctl == 1: ctl = int.from_bytes(s[i:i + 4], "little"); i += 4
        m = ctl & 1; ctl >>= 1
        if not m: o += s[i:i + 1]; i += 1; continue
        v = int.from_bytes(s[i:i + 4], "little")
        if not v & 3:       k, back, run = 1, (v & 0xff) >> 2, 3
        elif not v & 2:     k, back, run = 2, (v & 0xffff) >> 2, 3
        elif not v & 1:     k, back, run = 2, (v & 0xffff) >> 6, (v >> 2 & 15) + 3
        elif v & 127 != 3:  k, back, run = 3, (v & 0xffffff) >> 7, (v >> 2 & 31) + 2
        else:               k, back, run = 4, v >> 15, (v >> 7 & 255) + 3
        if not 0 < back <= len(o): die(4, "damaged compression chunk")
        i += k
        for _ in range(run): o.append(o[-back])
    return o, end

def unpack(b):
    """keystone3.bin: header length | header | signature in hex | zero byte | chunks."""
    if len(b) < 4 + HEAD.size or b[4:12] != b"~fwdata!": die(3, "not a Keystone 3 firmware file (no ~fwdata! header)")
    hlen = struct.unpack_from("<I", b)[0]; start = 4 + hlen + 1
    _, csize, size, csha, isha, enc, unit, crypt = HEAD.unpack_from(b, 4)
    if hlen < HEAD.size or start >= len(b) or b[start - 1]: die(4, "damaged file: header length")
    if (enc, unit, crypt) != (1, CHUNK, 0): die(4, "encoding, chunk size or encryption not known to this script")
    if len(b) - start != csize or not 0 < size <= LIMIT: die(4, "damaged file: the sizes do not match its header")
    if hashlib.sha256(b[start:]).digest() != csha: die(4, "damaged file: compressed data does not match its header")
    o, p = bytearray(), start
    while p < len(b) and len(o) <= size: d, p = chunk(b, p); o += d
    if len(o) != size or hashlib.sha256(o).digest() != isha: die(4, "damaged file: decompressed image does not match its header")
    sig = b[4 + HEAD.size:start - 1]
    kind = "hex characters" if re.fullmatch(rb"[0-9a-fA-F]+", sig) else "bytes"
    return bytes(o), f"{len(sig)} {kind} at offset {4 + HEAD.size}"

def block(d, p):
    """Bootloader block at p: (length in the image, bootloader), or None. Its own sha256 proves it."""
    q = p + 16 if d[p:p + 16] == BOOT else p      # 2.0.0's tools write it without the marker
    n = int.from_bytes(d[q:q + 4], "big")
    if not SIG < n <= 4 << 20: return None
    e = p + S + n - SIG
    boot = d[q + 36:q + 36 + SIG] + d[p + S:e]
    if len(boot) != n or hashlib.sha256(boot).digest() != d[q + 4:q + 36]: return None
    if set(d[q + 36 + SIG:p + S]) - {255}: return None
    full = (e // S + 1) * S                       # always at least one byte of padding
    if full <= len(d) and set(d[e:full]) == {255}: e = full
    return e - p, boot

def split(d):
    """Every byte of the image as (kind, from, to, bootloader)."""
    end = next((p + S for p in range(0, len(d), S) if d[p:p + 12] == APPEND and set(d[p + 12:p + S]) == {255}), 0)
    if not end:                                   # older layout: ends at the block or the image end
        end = next((p for p in range(S, len(d), S) if block(d, p)), len(d))
    out, p = [("main", 0, end, None)], end
    while p < len(d):
        b = block(d, p)
        if b: out.append(("block", p, p + b[0], b[1])); p += b[0]
        elif len(d) - p == S and set(d[p + 2:]) == {255}: out.append(("end", p, len(d), None)); break
        else:
            q = next((x for x in range(p + S - p % S, len(d), S) if block(d, x)), len(d))
            if len(d) - q == 0 and len(d) - S > p and set(d[-S + 2:]) == {255} and d[-S:-S + 2] != b"\xff\xff": q = len(d) - S
            out.append(("block" if d[p:p + 16] == BOOT else "unknown", p, q, None)); p = q
    return out

def inspect(path, image, out):
    b = read(path)
    if len(b) > LIMIT: die(3, "not a Keystone 3 firmware file (too large)")
    d, sig = unpack(b)
    with open(image, "wb") as f: f.write(d)
    parts = split(d); main = d[:parts[0][2]]
    vers = {tuple(map(int, m)) for m in re.findall(rb"Firmware v(\d+)\.(\d+)\.(\d+)", main)}
    vers = {"%d.%d.%d" % (a - 10 if a >= 12 else a, x, y) for a, x, y in vers}   # 12 = 2, as in version.h
    kind = {m for m in re.findall(rb"%d\.%d\.%d-([BC])", main)}
    put(out, sha=sha(b), size=len(b), image_sha=sha(d), image_size=len(d), main_sha=sha(main), main_size=len(main),
        version=vers.pop() if len(vers) == 1 else "", signature=sig, blocks=sum(k == "block" for k, *_ in parts),
        type={(): "multi", (b"B",): "btc-only", (b"C",): "cypherpunk"}.get(tuple(kind), ""))
    with open(out + ".blocks", "w") as f:
        for k, s, e, boot in parts:
            if k != "block": continue
            f.write(f"offset {s} ({s:#x}), length {e - s}, sha256 {sha(d[s:e])}\n")
            if boot is None: f.write("damaged: its marker is there, but its own length or sha256 is wrong\n"); continue
            v = re.search(rb"Boot v\d+\.\d+\.\d+", boot)
            f.write(f"bootloader inside it: {v[0].decode() if v else 'no version text found'}, {len(boot)} bytes, sha256 {sha(boot)}\n")

def release(path, tag, kind, fw, out):
    """Look for this file in the checksum lists of the GitHub release text."""
    r = read(fw).decode(); mine = lambda k: re.search(rf"^{k}=(.*)$", r, re.M)[1]
    sec = label = None; got = []
    for line in (json.loads(read(path)).get("body") or "").splitlines():
        low = line.lower()
        if "sha-256 checksum" in low: sec, label = "source" if "source" in low else "file", None
        for word, name in (("web3", "multi"), ("btc only", "btc-only"), ("cypherpunk", "cypherpunk")):
            if word in low: label = name
        got += [(sec, label, h.lower()) for h in re.findall(r"\b[0-9a-fA-F]{64}\b", line)]
    files = [(l, h) for s, l, h in got if s == "file"]
    if mine("sha") in [h for _, h in files]: note = f"its sha256 is listed in the text of GitHub release {tag}"
    elif [h for l, h in files if (l or "multi") == kind]: die(4, f"GitHub release {tag} lists other sha256 values for {kind}: this is not the file Keystone published")
    else: note = f"not checked: GitHub release {tag} lists no sha256 for {kind}"
    main = "yes" if ("source", mine("main_sha")) in [(s, h) for s, _, h in got] else "no"
    put(out, note=note, main_listed=main)

def differ(x, y, path):
    """Count differing bytes of ours (y) against x; list the first 1000 places."""
    count, places = abs(len(x) - len(y)), 0
    with open(path, "w") as f:
        for p in range(0, min(len(x), len(y)), S):
            a, b = x[p:p + S], y[p:p + S]
            if a == b: continue
            n = min(len(a), len(b)); i = 0
            while i < n:
                if a[i] == b[i]: i += 1; continue
                j = i
                while j < n and a[j] != b[j]: j += 1
                count += j - i; places += 1
                if places <= 1000:
                    t = "..." if j - i > 16 else ""
                    f.write(f"offset {p + i}, {j - i} bytes: official {a[i:min(j, i + 16)].hex()}{t} built {b[i:min(j, i + 16)].hex()}{t}\n")
                i = j
        if places > 1000: f.write(f"{places - 1000} more places\n")
        if len(x) != len(y): f.write(f"size: official {len(x)} bytes, built {len(y)} bytes\n")
    return count

def built(folder):
    main = read(folder + "/build/mh1903.bin")
    try: full = read(folder + "/build/mh1903_full.bin")
    except FileNotFoundError: return main, b""
    if full[:len(main)] != main: die(4, "our mh1903_full.bin does not start with mh1903.bin")
    return main, full[len(main):]

def compare(image, a, b, out, diff):
    """Every byte of the official image against ours. Two builds that differ prove nothing."""
    d = read(image); (am, at), (bm, bt) = built(a), built(b)
    ab = (am, at) == (bm, bt); parts = split(d); res = []
    for k, s, e, _ in parts:
        same = {"main": d[s:e] == am, "end": d[s:e] == at}.get(k, False) and ab
        name = {"main": "main firmware", "end": "end sector", "block": "bootloader block, not in the source", "unknown": "unknown data"}[k]
        res.append((k, name, s, e - 1, sha(d[s:e]), int(same)))
    with open(out + ".parts", "w") as f:
        for r in res: f.write("|".join(map(str, r[1:])) + "\n")
    main = res[0][5]; rest = all(r[5] for r in res if r[0] != "block")
    n = 0 if main else differ(d[:parts[0][2]], am, diff)
    put(out, ab=int(ab), main=main, rest=int(rest), match=int(all(r[5] for r in res)), a_sha=sha(am), b_sha=sha(bm),
        a_size=len(am), diff_bytes=n, a_same=int(d[:parts[0][2]] == am), b_same=int(d[:parts[0][2]] == bm))

{"inspect": inspect, "release": release, "compare": compare}[sys.argv[1]](*sys.argv[2:])
PYEOF

# fwcheck COMMAND ARGS...: no network, runs as the caller. Paths are relative to the workspace.
fwcheck() {
    # shellcheck disable=SC2046
    ws_ctr run --rm $(ws_user_flags) --network none -e PYTHONDONTWRITEBYTECODE=1 -v "${W}:/w" -w /w \
        "${PY_IMAGE}" python3 /w/fwcheck.py "$@"
}
val() { sed -n "s/^$2=//p" "${W}/$1"; }   # FILE KEY
ws_ctr pull -q "${PY_IMAGE}" >/dev/null || ws_no_verdict "could not pull ${PY_IMAGE}"

# get URL OUT [CURL OPTIONS]: sets HTTP to the status, for the caller to judge. A failed
# transfer is no verdict. GITHUB_TOKEN is optional and goes to GitHub only, on stdin.
get() {
    local url="$1" out="$2" rc=0
    shift 2
    local -a c=(curl -sSL --retry 3 --connect-timeout 30 --max-time 1800 -w '%{http_code}' -o "${out}" "$@")
    if [[ -n "${GITHUB_TOKEN:-}" && "${url}" == https://api.github.com/* ]]; then
        HTTP="$("${c[@]}" -H @- "${url}" <<< "Authorization: Bearer ${GITHUB_TOKEN}")" || rc=$?
    else
        HTTP="$("${c[@]}" "${url}" < /dev/null)" || rc=$?
    fi
    [[ "${rc}" == 0 ]] || ws_no_verdict "download failed (curl exit ${rc}): ${url}"
}

# ── official file ────────────────────────────────────────────────────────────

WRONG=ws_no_verdict   # a wrong --binary file is invalid input, a wrong download is no verdict
if [[ -n "${BINARY}" ]]; then
    WRONG=ws_invalid ORIGIN="given with --binary"
    cp -- "${BINARY}" "${W}/official/keystone3.bin" || ws_no_verdict "could not copy ${BINARY}"
else
    TYPE="${TYPE:-multi}"
    case "${TYPE}" in multi) DIR=web3 ;; btc-only) DIR=btc_only ;; *) DIR="${TYPE}" ;; esac
    ORIGIN="${FILES}/v${VERSION}/${DIR}/keystone3.bin"
    BIND=()
    if command -v ip >/dev/null 2>&1; then ADDRS="$(ip -o addr show 2>/dev/null || true)"
    else ADDRS="$(hostname -I 2>/dev/null || true)"; fi
    if [[ -n "${SOURCE_IP}" && " ${ADDRS//[\/$'\n']/ } " == *" ${SOURCE_IP} "* ]]; then BIND=(--interface "${SOURCE_IP}"); fi
    ws_info "Downloading ${ORIGIN} (${BIND[*]:-default route})"
    get "${ORIGIN}" "${W}/official/keystone3.bin" "${BIND[@]}"
    case "${HTTP}" in
        200) ;;
        404|410) ws_no_verdict "keyst.one has no ${TYPE} file for ${VERSION} (HTTP ${HTTP}). The variants are released separately; --binary takes a local file" ;;
        *) ws_no_verdict "download failed (HTTP ${HTTP}): ${ORIGIN}" ;;
    esac
fi

rc=0
fwcheck inspect official/keystone3.bin official/image.bin fw.txt || rc=$?
case "${rc}" in
    0) ;;
    3) "${WRONG}" "this is not a Keystone 3 firmware file (${ORIGIN})" ;;
    *) ws_no_verdict "could not read the official file (${ORIGIN})" ;;
esac
FILE_VERSION="$(val fw.txt version)" FILE_TYPE="$(val fw.txt type)"
[[ -n "${VERSION}" || -n "${FILE_VERSION}" ]] || ws_invalid "the file does not say its version; add --version"
VERSION="${VERSION:-${FILE_VERSION}}" TYPE="${TYPE:-${FILE_TYPE:-multi}}"
[[ "${FILE_VERSION:-${VERSION}}" == "${VERSION}" ]] || "${WRONG}" "the file holds version ${FILE_VERSION}, not ${VERSION}"
[[ "${FILE_TYPE:-${TYPE}}" == "${TYPE}" ]] || "${WRONG}" "the file is the ${FILE_TYPE} variant, not ${TYPE}"
[[ -n "${FILE_VERSION}" && -n "${FILE_TYPE}" ]] || ws_warn "The file does not say its version or variant; taken as ${VERSION}, ${TYPE}."

get "${API}/${VERSION}" "${W}/release.json"
case "${HTTP}" in
    200) fwcheck release release.json "${VERSION}" "${TYPE}" fw.txt release.txt || ws_no_verdict "the official file could not be checked against GitHub release ${VERSION}" ;;
    404) echo "note=not checked: there is no GitHub release ${VERSION}" > "${W}/release.txt" ;;
    *)   ws_no_verdict "could not read GitHub release ${VERSION} (HTTP ${HTTP})" ;;
esac
APP_HASH="$(val fw.txt sha)" BLOCKS="$(val fw.txt blocks)" GITHUB_NOTE="$(val release.txt note)"
ws_info "Keystone 3 Pro ${VERSION}, ${TYPE}: $(val fw.txt size) bytes, sha256 ${APP_HASH}; ${GITHUB_NOTE}"
if [[ "${BLOCKS}" -gt 0 ]]; then
    ws_warn "The file contains a bootloader block:"
    cat "${W}/fw.txt.blocks"
else
    ws_info "The file contains no bootloader block."
fi

# ── source, twice ────────────────────────────────────────────────────────────

# As ws_git_checkout, but without the submodule keystone3-firmware-release: it is private.
clone() {
    local out rc=0
    ws_info "Cloning ${REPO} at ${VERSION} into $1..."
    # shellcheck disable=SC2046
    out="$(ws_ctr run --rm $(ws_user_flags) -e HOME=/tmp -v "${W}:/w" -w /w --entrypoint sh "${GIT_IMAGE}" -c '
        git clone --quiet "$1" "$2" || exit 10
        cd "$2" || exit 13
        git rev-parse --verify --quiet "refs/tags/$3^{commit}" >/dev/null || exit 11
        git -c advice.detachedHead=false checkout --quiet "refs/tags/$3" || exit 13
        git -c submodule.keystone3-firmware-release.update=none submodule --quiet update --init --recursive >&2 || exit 12
        t=none; ! git cat-file tag "$3" 2>/dev/null | grep -q "BEGIN .*SIGNATURE" || t=present
        c=none; ! git cat-file commit HEAD | grep -q "^gpgsig" || c=present
        echo "$(git rev-parse HEAD) $(git cat-file -t "refs/tags/$3") $t $c"' sh "${REPO}" "$1" "${VERSION}")" || rc=$?
    case "${rc}" in
        0) ;;
        11) ws_invalid "tag '${VERSION}' not found in ${REPO}" ;;
        *) ws_no_verdict "could not clone ${REPO} at ${VERSION} with its submodules (exit ${rc})" ;;
    esac
    read -r WS_COMMIT TAG_TYPE TAG_SIG COMMIT_SIG <<< "${out##*$'\n'}"
    [[ "${WS_COMMIT}" =~ ^[0-9a-f]{40}$ ]] || ws_no_verdict "could not read the commit of ${VERSION}"
}
clone a
COMMIT_A="${WS_COMMIT}"
clone b
[[ "${WS_COMMIT}" == "${COMMIT_A}" ]] || ws_no_verdict "tag ${VERSION} moved between the two clones: ${COMMIT_A}, ${WS_COMMIT}"
[[ "${TAG_TYPE}" == tag ]] && TAG_TYPE=annotated || TAG_TYPE=lightweight
SRC_NOTE="Tag: ${VERSION} (${TAG_TYPE}), commit ${WS_COMMIT}; tag signature: ${TAG_SIG}; commit signature: ${COMMIT_SIG}"
[[ "${TAG_SIG}${COMMIT_SIG}" == nonenone ]] || SRC_NOTE="${SRC_NOTE} (not verified: no key pinned)"
ws_info "${SRC_NOTE}"

INSTALLS="This tag's source has no code that installs it, but it is part of the official file."
if grep -rqs "UpdateBootFromFlash" "${W}/a/src"; then
    INSTALLS="This tag's source has the code that installs it on the device (UpdateBootFromFlash)."
fi
# Prebuilt libraries committed in the source and linked into the firmware (C11).
PREBUILT="$(cd "${W}/a" && find external src -type f \( -name '*.a' -o -name '*.lib' -o -name '*.so' \) -exec sha256sum {} + | sort -k2)" \
    || ws_no_verdict "could not list the prebuilt libraries"

# ── build environment: every download happens here, so a failure is no verdict ─

cat > "${W}/env.Dockerfile" <<DOCKERFILE_EOF
FROM ${BASE_TAG}
COPY rust /opt/ws/rust
RUN cd /opt/ws/rust && { [ -f Cargo.lock ] || cd rust_c; } && cargo fetch && cp Cargo.lock /opt/ws/Cargo.lock
WORKDIR /keystone3-firmware
DOCKERFILE_EOF
# build.py calls make -j without a limit; this puts --jobs there and changes nothing else.
cat > "${W}/bin/make" <<'SHIM_EOF'
#!/bin/sh
j=""
for a in "$@"; do shift; if [ "$a" = "-j" ]; then j="-j${WS_JOBS:-1}"; else set -- "$@" "$a"; fi; done
exec /usr/bin/make $j "$@"
SHIM_EOF
chmod +x "${W}/bin/make"

ws_track_image "${IMAGE_TAG}"
ws_track_image "${BASE_TAG}"
ws_info "Building upstream's Dockerfile from the tag (sha256 $(ws_sha256 "${W}/a/Dockerfile"))..."
ws_ctr build "${CACHE[@]}" -t "${BASE_TAG}" -f "${W}/a/Dockerfile" "${W}/a" 2>&1 | tee "${W}/env.log" \
    || ws_no_verdict "upstream's build image could not be built, see ${W}/env.log"
ws_info "Fetching the Rust crates..."
ws_ctr build "${CACHE[@]}" -t "${IMAGE_TAG}" -f "${W}/env.Dockerfile" "${W}/a" 2>&1 | tee -a "${W}/env.log" \
    || ws_no_verdict "the Rust crates could not be fetched, see ${W}/env.log"

# ── compile twice, without network ───────────────────────────────────────────

# Only a compiler, assembler or linker error says something about the source. Any other
# failure (network, disk, memory, kill, tool, missing output) is no verdict.
compile_failed() {
    local infra='No space left on device|Disk quota exceeded|[Cc]annot allocate memory|out of memory|(^|[[:space:]])Killed([[:space:]]|$)|signal: 9|Could not resolve host|failed to download|unable to download|--offline|offline mode'
    local src='\.(c|h|s|S|cpp|hpp|inc):[0-9]+(:[0-9]+)?: [Ee]rror:|^error\[E[0-9]{4}\]|undefined reference to|multiple definition of|region .* overflowed by'
    local log="$1" hit
    if ! grep -qE -e "${infra}" "${log}" && hit="$(grep -m1 -E "${src}" "${log}")"; then
        ws_error "build failed: ${hit:0:200}"
        ws_write_yaml ftbfs "Build of ${REPO} ${VERSION} (${TYPE}) failed: ${hit:0:200}" "${APP_HASH}"
        exit "${WS_EXIT_FAIL}"
    fi
    ws_no_verdict "the build failed without a compiler or linker error, see ${log}"
}
case "${TYPE}" in multi) VARIANT="" ;; btc-only) VARIANT="-t btc_only" ;; *) VARIANT="-t ${TYPE}" ;; esac
COMMAND="python3 build.py -e production${VARIANT:+ ${VARIANT}}"
compile() {
    local name="keystone3pro-build-$1-${WS_RUN_ID}"
    ws_info "Build $1 of ${TYPE}, no network, ${JOBS} jobs: ${COMMAND}"
    ws_track_container "${name}"
    # cargo may have updated Cargo.lock while fetching, as upstream's online build would.
    ws_ctr run --rm --name "${name}" --network none -e CARGO_NET_OFFLINE=true -e CARGO_BUILD_JOBS="${JOBS}" \
        -e WS_JOBS="${JOBS}" -v "${W}/$1:/keystone3-firmware" -v "${W}/bin:/opt/wsbin:ro" "${IMAGE_TAG}" bash -c '
        set -e
        export PATH="/opt/wsbin:${PATH}"
        cd /keystone3-firmware
        lock=rust/Cargo.lock; [ -f "$lock" ] || lock=rust/rust_c/Cargo.lock
        cmp -s /opt/ws/Cargo.lock "$lock" || { echo "WS: cargo fetch changed $lock"; cp /opt/ws/Cargo.lock "$lock"; }
        '"${COMMAND}" 2>&1 | tee "${W}/compile-$1.log" \
        || compile_failed "${W}/compile-$1.log"
    [[ -f "${W}/$1/build/mh1903.bin" ]] || ws_no_verdict "build $1 left no build/mh1903.bin"
}
compile a
compile b
LOCK_NOTE="$(sed -n 's/^WS: //p' "${W}/compile-a.log")"

# ── compare ──────────────────────────────────────────────────────────────────

fwcheck compare official/image.bin a b cmp.txt diff_full.txt || ws_no_verdict "our builds could not be compared with the official file"

VERDICT=not_reproducible
[[ "$(val cmp.txt match)" != 1 ]] || VERDICT=reproducible
if [[ "$(val cmp.txt main)" == 1 ]]; then REASON="The main firmware matches."
elif [[ "$(val cmp.txt ab)" != 1 ]]; then REASON="Our two builds differ from each other, so the main firmware does not count as matching."
else REASON="The main firmware does not match: $(val cmp.txt diff_bytes) bytes differ."; fi
if [[ "${BLOCKS}" -gt 0 && "$(val cmp.txt rest)" == 1 ]]; then
    REASON="${REASON} Only the bootloader block cannot be rebuilt, and that alone makes this file not_reproducible."
elif [[ "${BLOCKS}" -gt 0 ]]; then
    REASON="${REASON} The file also contains a bootloader block that cannot be rebuilt."
elif [[ "${VERDICT}" == reproducible ]]; then
    REASON="${REASON} The file contains no bootloader block."
fi
if [[ "$(val cmp.txt main)" == 1 && "$(val cmp.txt rest)" != 1 ]]; then
    REASON="${REASON} Other parts of the image do not match, see the list."
fi

mark() { [[ "$1" == 1 ]] && echo "1 (MATCHES)" || echo "0 (DOESN'T MATCH)"; }
LINES=() MATCHES=0
while IFS='|' read -r name from to hash same; do
    LINES+=("${name}, bytes ${from}-${to} - ${hash} - $(mark "${same}")")
    MATCHES=$((MATCHES + same))
done < "${W}/cmp.txt.parts"

DIFF_TEXT="$(
    echo "Official image (decompressed from keystone3.bin) against our build:"
    printf '%s\n' "${LINES[@]}"
    echo ""
    echo "SUMMARY"
    echo "total: ${#LINES[@]}"
    echo "matches: ${MATCHES}"
    echo "mismatches: $(( ${#LINES[@]} - MATCHES ))"
    echo ""
    echo "${REASON}"
    if [[ "${BLOCKS}" -gt 0 ]]; then
        echo ""
        echo "BOOTLOADER BLOCK, counted as a difference:"
        cat "${W}/fw.txt.blocks"
        echo "${INSTALLS}"
    fi
    echo ""
    echo "Set aside: Keystone's signature in the file header, $(val fw.txt signature) (not verified: no public key found in the source)"
    echo "${SRC_NOTE}"
)"
ws_results_block keystone3.pro N/A "${VERSION}" N/A "${VERDICT}" "${APP_HASH}" "${WS_COMMIT}" "${DIFF_TEXT}"
ws_diff_preview "${W}/diff_full.txt"

echo "Publish appHash (keystone3.bin as verified); the hashes below are for reference."
echo "Official file: ${ORIGIN}"
echo "GitHub: ${GITHUB_NOTE}"
echo "Official main firmware sha256: $(val fw.txt main_sha) ($(val fw.txt main_size) bytes; in the release text: $(val release.txt main_listed))"
echo "Our mh1903.bin, build a:       $(val cmp.txt a_sha) (same as official: $(mark "$(val cmp.txt a_same)"))"
echo "Our mh1903.bin, build b:       $(val cmp.txt b_sha) (same as official: $(mark "$(val cmp.txt b_same)"))"
[[ -z "${LOCK_NOTE}" ]] || echo "Note: ${LOCK_NOTE}, so some crate versions are not the ones in the tag."
echo "Prebuilt libraries committed in the source, without their own source:"
echo "${PREBUILT:-none}"
echo "Evidence: ${W}"

# ── COMPARISON_RESULTS.yaml ───────────────────────────────────────────────────

NOTES="${REASON}
Verified file: keystone3.bin, ${VERSION} ${TYPE} (${ORIGIN}).
GitHub: ${GITHUB_NOTE}."
if [[ "${BLOCKS}" -gt 0 ]]; then
    NOTES="${NOTES}
Bootloader block, counted as a difference:
$(cat "${W}/fw.txt.blocks")
${INSTALLS}"
fi
NOTES="${NOTES}
Built twice from tag ${VERSION} (commit ${WS_COMMIT}) in upstream's Dockerfile with ${COMMAND}, compiled offline.
Compared: every byte of the decompressed image. Set aside: the header with Keystone's signature (not verified), and the compression."
[[ -z "${LOCK_NOTE}" ]] || NOTES="${NOTES}
Note: ${LOCK_NOTE}, so some crate versions are not the ones in the tag."
if [[ -n "${PREBUILT}" ]]; then
    NOTES="${NOTES}
Closed library committed in the source (sha256, path):
${PREBUILT}"
fi
ws_write_yaml "${VERDICT}" "${NOTES}" "${APP_HASH}"
[[ "${VERDICT}" == reproducible ]] || exit "${WS_EXIT_FAIL}"
exit "${WS_EXIT_OK}"
