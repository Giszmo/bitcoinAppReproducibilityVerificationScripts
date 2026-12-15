#!/usr/bin/env bash
# bitbox02-v3.17.0_build.sh - BitBox02 firmware (bitBox2) reproducible build verification
# Version:          v3.17.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-15
# Organization:     WalletScrutiny.com
# App ID:           bitBox2
# Project:          https://github.com/BitBoxSwiss/bitbox02-firmware
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit. It never touches a device.
# Usage: bitbox02-v3.17.0_build.sh --version VERSION [--type btc-only|multi] [--binary PATH] [--arch ARCH]
# Steps:
#   1. Resolve the release tag (refs/tags/firmware/vVERSION; for btc-only also the old
#      firmware-btc-only/vVERSION) and clone it with its submodules in a container.
#   2. Official firmware-bitbox02-{btconly,multi}.vVERSION.signed.bin (--binary, or downloaded from the
#      release). Its 4-byte edition magic must be this --type's BitBox02 edition.
#   3. Signatures (ABS C13), as the tag's src/bootloader/bootloader.c checks them: 2 of 3 root signatures
#      (P-256, root keys from that file) over the signing keys, and 2 of 3 firmware signatures by those
#      signing keys over the firmware hash. A failed check gives no verdict: a person looks first.
#   4. Upstream's build, as releases/README.md says: the tag's Dockerfile (FROM written as
#      docker.io/library/ubuntu:22.04; Go's download fixed to amd64; bindgen --locked for 9.15.0), then
#      `make firmware EDITION=...` (9.28.0 and later) or `make firmware[-btc]` in it, from a clean tree.
#   5. Our signed file is the edition magic, then the official file's 584-byte signature block, then our
#      build. That block is set aside (offsets printed): 384 bytes of signatures need BitBox's private keys;
#      the other 200 (signing keys and their version, the monotonic firmware version) come from BitBox's
#      signing step, not from the source, and step 3 checked them with the root keys.
#   6. Verdict: every byte of the signed file, compared. Any difference is not_reproducible.
#   7. ws-buildlock (#1000) records the build: build-lock/build-lock.json in the workspace.
# Known gaps: the Dockerfile's apt packages and toolchain downloads are not pinned by hash (upstream's). A stop
#   during the image build can leave podman's build container behind (podman 4.9 keeps it on a signal).
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault:
#   network, registry, runtime, host, the build image, a bad official file, a failed signature check, or a
#   build failure without a compiler or linker diagnostic (#1036). ftbfs only for such a diagnostic.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input, root or no library; 130 stopped.

SCRIPT_NAME="bitbox02-v3.17.0_build.sh"
SCRIPT_VERSION="v3.17.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "${SCRIPT_NAME} ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

set -euo pipefail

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


APP_ID="bitBox2"
REPO="https://github.com/BitBoxSwiss/bitbox02-firmware"
RELEASES="${REPO}/releases/download"
# bash, git, curl (buildpack-deps:bookworm-scm on 2026-12-10).
TOOLS_IMAGE="docker.io/library/buildpack-deps@sha256:c1074fbc2283024832adb97a9dab3f7717bbbb49e606cd00ccbfcdcb4ca92c8d"
# scripts/rb/ws-buildlock.sh 0.4.0 (#1000), by commit and sha256.
BUILDLOCK_REV=0a995d9fa779ac6083b30a5269a689643d6b26b2
BUILDLOCK_SHA=9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97

usage() {
  cat <<'USAGE'
bitbox02-v3.17.0_build.sh - verify a BitBox02 signed firmware release

  --version   Required. Firmware version, e.g. 9.30.0
  --type      btc-only (default) or multi. Aliases: btc, btconly, bitcoin-only
  --binary    Optional. The official firmware-bitbox02-{btconly,multi}.vVERSION.signed.bin, or a directory
              holding it. Without it the file is downloaded from the GitHub release
  --arch      Accepted for ABS compatibility; the firmware is built as linux/amd64 for the device's ARM chip

Example: bitbox02-v3.17.0_build.sh --version 9.30.0 --type multi
USAGE
}

# ---- Arguments ----------------------------------------------------------------
VERSION="" BINARY="" TYPE="btc-only" ARCH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
    --binary)  ws_require_value "$1" "${2:-}"; BINARY="$2";  shift 2 ;;
    --type)    ws_require_value "$1" "${2:-}"; TYPE="$2";    shift 2 ;;
    --arch)    ws_require_value "$1" "${2:-}"; ARCH="$2";    shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

ws_refuse_root
[[ -n "$VERSION" ]] || { usage; ws_invalid "--version is required"; }
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 9.30.0)"
case "${TYPE,,}" in
  btc|btc-only|btconly|bitcoin-only|bitcoinonly) TYPE=btc-only PID=2 MAGIC=11233b0b FILE="firmware-bitbox02-btconly.v${VERSION}.signed.bin" ;;
  multi|multicoin) TYPE=multi PID=1 MAGIC=653f362b FILE="firmware-bitbox02-multi.v${VERSION}.signed.bin" ;;
  *) usage; ws_invalid "--type must be btc-only or multi (got '${TYPE}')" ;;
esac
[[ -z "$ARCH" ]] || echo "--arch ${ARCH}: ignored, the firmware is built as linux/amd64 for the device's ARM chip"
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || ws_invalid "--binary not found: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
  if [[ -d "$BINARY" ]]; then
    [[ -f "${BINARY}/${FILE}" ]] || ws_invalid "no ${FILE} in directory ${BINARY}"
    BINARY="${BINARY}/${FILE}"
  fi
fi
IFS=. read -r V_MAJ V_MIN _ <<< "$VERSION"
if (( 10#$V_MAJ > 9 || (10#$V_MAJ == 9 && 10#$V_MIN >= 28) )); then
  # releases/README.md, "Releases from v9.28.0 onwards"
  MAKE_ARGS=(firmware "EDITION=${TYPE}")
  OUT_REL="build-bitbox02-cmake-relwithdebinfo/bin/firmware$([[ "$TYPE" == multi ]] || echo -btc).bin"
elif [[ "$TYPE" == multi ]]; then
  MAKE_ARGS=(firmware) OUT_REL="build/bin/firmware.bin"
else
  MAKE_ARGS=(firmware-btc) OUT_REL="build/bin/firmware-btc.bin"
fi

ws_install_traps
ws_results_init
ws_engine
ws_workspace bitbox02 "$VERSION" "$TYPE"
W="$WS_WORKDIR"
OFF="${W}/official/${FILE}" OURS="${W}/built/${FILE}"
DIFF_FILE="${W}/diff_full.txt"
RUN_TAG="$(ws_sanitize "${VERSION}-${TYPE}-${WS_RUN_ID}")"
mkdir "${W}/official" "${W}/built"
: > "$DIFF_FILE"

# ---- Tools container -------------------------------------------------------------
# git and curl run here, so the host needs only the container engine.
ws_section "Tools container"
ws_ctr pull "$TOOLS_IMAGE" > /dev/null || ws_no_verdict "could not pull $TOOLS_IMAGE"
WS_CHOWN_IMAGE="$TOOLS_IMAGE"   # public image, kept; only this run's containers and image are removed
TCTR="ws-bitbox02-tools-${RUN_TAG}"
ws_track_container "$TCTR"
ws_ctr run -d --name "$TCTR" -v "$W:/w" -w /w -e HOME=/root -e GIT_TERMINAL_PROMPT=0 \
  --entrypoint sleep "$TOOLS_IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $TCTR"
tools() { local s="$1"; shift; ws_ctr exec "$TCTR" bash -c "$s" bash "$@" < /dev/null; }

# fetch URL FILE: 0 ok; 1 the server says it does not exist (404); anything else ends with no verdict.
fetch() {
  local out rc=0
  out="$(tools 'code="$(curl -sSL --retry 3 --max-time 1800 -o "$2.part" -w "%{http_code}" "$1")" || { rm -f "$2.part"; exit 20; }
    case "$code" in
      200) mv "$2.part" "$2" ;;
      404) rm -f "$2.part"; exit 21 ;;
      *) rm -f "$2.part"; echo "$code"; exit 22 ;;
    esac' "$1" "$2")" || rc=$?
  case "$rc" in
    0) return 0 ;;
    21) return 1 ;;
    *) ws_no_verdict "download failed (${rc}${out:+, HTTP $out}): $1" ;;
  esac
}

# Fetched now, so a network failure ends the run before the long build.
fetch "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" ws-buildlock.sh \
  || ws_no_verdict "ws-buildlock.sh ${BUILDLOCK_REV} not found on GitLab"
[[ "$(ws_sha256 "${W}/ws-buildlock.sh")" == "$BUILDLOCK_SHA" ]] || ws_no_verdict "ws-buildlock.sh ${BUILDLOCK_REV} is not sha256 ${BUILDLOCK_SHA}"

# ---- Source -------------------------------------------------------------------
ws_section "Source"
TAGS="firmware/v${VERSION}"
[[ "$TYPE" == multi ]] || TAGS+=" firmware-btc-only/v${VERSION}"
rc=0
REF="$(tools 'r="$(git ls-remote --tags "$1")" || exit 10
  for t in $2; do
    o="$(awk -v n="refs/tags/$t" "\$2 == n {print \$1}" <<< "$r")"
    c="$(awk -v n="refs/tags/$t^{}" "\$2 == n {print \$1}" <<< "$r")"
    [ -n "$o" ] || continue
    echo "$t ${c:-$o} $o"; exit 0
  done
  exit 11' "$REPO" "$TAGS")" || rc=$?
case "$rc" in
  0) ;;
  11) ws_invalid "no tag ${TAGS// / or } in ${REPO}" ;;
  *) ws_no_verdict "could not list the tags of ${REPO} (exit $rc)" ;;
esac
read -r TAG COMMIT TAG_OBJ <<< "$REF"
echo "Cloning ${TAG} with its submodules"
rc=0
SRC_INFO="$(tools 'git clone -q --branch "$2" --recurse-submodules "$1" src || exit 10
  cd src
  if git cat-file commit HEAD | grep -q "^gpgsig"; then cs=signed; else cs=unsigned; fi
  if [ "$(git cat-file -t "refs/tags/$2")" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then ts=signed; else ts=unsigned; fi
  echo "$(git rev-parse HEAD) $cs $ts"' "$REPO" "$TAG")" || rc=$?
[[ "$rc" == 0 ]] || ws_no_verdict "could not clone ${REPO} at ${TAG} with its submodules (exit $rc)"
read -r HEAD_COMMIT COMMIT_SIG TAG_SIG <<< "$SRC_INFO"
[[ "$HEAD_COMMIT" == "$COMMIT" ]] || ws_no_verdict "cloned ${TAG} is ${HEAD_COMMIT}, ls-remote said ${COMMIT}"
TAG_TYPE=lightweight; [[ "$TAG_OBJ" == "$COMMIT" ]] || TAG_TYPE=annotated
echo "${TAG} (${TAG_TYPE} tag) = ${COMMIT}"
for f in Dockerfile Makefile src/bootloader/bootloader.c; do
  [[ -f "${W}/src/$f" ]] || ws_no_verdict "${TAG} has no $f: upstream's recipe changed, this script does not know it"
done
# Committed prebuilt libraries (ABS C11): third-party vendor blobs, listed with their hashes.
PREBUILT="$(tools 'cd src && git ls-files -z --recurse-submodules -- "*.a" "*.o" "*.so" "*.lib" | xargs -0 -r sha256sum')" || ws_no_verdict "could not list the committed libraries"

# ---- Official release -------------------------------------------------------------
ws_section "Official release"
if [[ -n "$BINARY" ]]; then
  cp -- "$BINARY" "$OFF"
  echo "Using the given file: $BINARY"
else
  echo "Downloading ${RELEASES}/${TAG//\//%2F}/${FILE}"
  fetch "${RELEASES}/${TAG//\//%2F}/${FILE}" "official/${FILE}" || ws_invalid "release ${TAG} has no ${FILE}"
fi
OFF_SHA="$(ws_sha256 "$OFF")"
echo "Official ${FILE}: ${OFF_SHA}"

# ---- Signatures (ABS C13) -------------------------------------------------------------
ws_section "Signatures"
cat > "${W}/bb02sig.py" <<'PY'
import hashlib, re, struct, sys
# Signed file: 4 magic, then 584 bytes of signature data, then the firmware (releases/describe_signed_firmware.py).
MAGIC_LEN, SIGDATA_LEN, MAX_FW = 4, 584, 884736
REGIONS = [(0, 4, "edition magic"), (4, 8, "signing keys version"), (8, 200, "signing keys"),
           (200, 392, "root signatures"), (392, 396, "monotonic firmware version"), (396, 588, "firmware signatures")]
EDITIONS = {"653f362b": (1, "BitBox02 Multi"), "11233b0b": (2, "BitBox02 Bitcoin-only"),
            "5b648ceb": (3, "BitBox02 Nova Multi"), "48714774": (4, "BitBox02 Nova Bitcoin-only")}
# NIST P-256, as the bootloader's pukcc_ecdsa_verify(..., curve_p256), which hashes the message once more.
P = 0xffffffff00000001000000000000000000000000ffffffffffffffffffffffff
A, B = P - 3, 0x5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b
N = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551
G = (0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296,
     0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5)
def add(p, q):
    if p is None: return q
    if q is None: return p
    if p[0] == q[0] and (p[1] + q[1]) % P == 0: return None
    if p == q: l = 3 * p[0] * p[0] + A; l = l * pow(2 * p[1], -1, P) % P
    else: l = (q[1] - p[1]) * pow(q[0] - p[0], -1, P) % P
    x = (l * l - p[0] - q[0]) % P
    return x, (l * (p[0] - x) - p[1]) % P
def mul(k, p):
    r = None
    while k:
        if k & 1: r = add(r, p)
        p, k = add(p, p), k >> 1
    return r
def verify(pub, sig, msg):
    x, y = int.from_bytes(pub[:32], "big"), int.from_bytes(pub[32:], "big")
    if (y * y - x * x * x - A * x - B) % P: return False
    r, s = int.from_bytes(sig[:32], "big"), int.from_bytes(sig[32:], "big")
    if not (0 < r < N and 0 < s < N): return False
    e, w = int.from_bytes(hashlib.sha256(msg).digest(), "big"), pow(s, -1, N)
    q = add(mul(e * w % N, G), mul(r * w % N, (x, y)))
    return q is not None and q[0] % N == r
def m_of_3(keys, sigs, msg):
    # As the bootloader: an all-zero slot is skipped, any other bad signature fails, 2 valid are needed.
    valid = 0
    for i in range(3):
        s = sigs[i * 64:(i + 1) * 64]
        if s == bytes(64): continue
        if not verify(keys[i], s, msg): return -1
        valid += 1
    return valid
def root_keys(src, pid):
    # One table for all products, or one per product under #if/#elif PRODUCT_BITBOX_*.
    want = {1: "MULTI", 2: "BTCONLY"}[pid]
    found = {}
    for m in re.finditer(r"(?:#(?:if|elif)\s+PRODUCT_BITBOX_(\w+)\s*==\s*1\s*\n)?(?:// clang-format off\s*\n)?"
                         r"static const uint8_t _root_pubkeys\[BOOT_NUM_ROOT_SIGNING_KEYS\]\[BOOT_PUBKEY_LEN\]\s*=\s*\{(.*?)\n\};", src, re.S):
        hx = re.findall(r"0x([0-9a-fA-F]{2})", m.group(2))
        if len(hx) != 192: sys.exit(6)
        found[m.group(1) or "ALL"] = [bytes(int(h, 16) for h in hx[i * 64:(i + 1) * 64]) for i in range(3)]
    k = found.get(want) or found.get("ALL")
    if not k: sys.exit(6)
    return k
def read(p):
    with open(p, "rb") as f: return f.read()

cmd = sys.argv[1]
if cmd == "check":            # check SIGNED BOOTLOADER_C PID
    d, src, pid = read(sys.argv[2]), read(sys.argv[3]).decode(), int(sys.argv[4])
    if len(d) <= MAGIC_LEN + SIGDATA_LEN or len(d) - MAGIC_LEN - SIGDATA_LEN > MAX_FW: sys.exit(3)
    magic = d[:4].hex()
    if magic not in EDITIONS: sys.exit(3)
    print("edition=%s (magic %s)" % (EDITIONS[magic][1], magic))
    if EDITIONS[magic][0] != pid: sys.exit(5)
    sd, fw = d[4:588], d[588:]
    skv, sk, rsig, fv, fsig = sd[0:4], sd[4:196], sd[196:388], sd[388:392], sd[392:584]
    mono = struct.unpack("<I", fv)[0]
    pad = fw + b"\xff" * (MAX_FW - len(fw))
    # Firmware hash, the one the device shows: cutoffs as in releases/README.md and describe_signed_firmware.py.
    if mono >= 57: fh, scheme = hashlib.sha256(b"\x01" + struct.pack("<H", pid) + fv + pad).digest(), "sha256(0x01|product_id|version|padded firmware), version >= 57"
    elif mono >= 51: fh, scheme = hashlib.sha256(struct.pack("<H", pid) + fv + pad).digest(), "sha256(product_id|version|padded firmware), version 51-56"
    else: fh, scheme = hashlib.sha256(hashlib.sha256(fv + pad).digest()).digest(), "sha256d(version|padded firmware), version <= 50"
    # Signing keys hash as the tag's _hash_signing_keys computes it.
    body = re.search(r"_hash_signing_keys\(const boot_data_t\* data, uint8_t\* hash_out\)\s*\{(.*?)\n\}", src, re.S)
    if not body: sys.exit(6)
    if "_hash_product_id" in body.group(1): kh, kscheme = hashlib.sha256(struct.pack("<H", pid) + skv + sk).digest(), "sha256(product_id|version|keys)"
    elif "_double_hash" in body.group(1): kh, kscheme = hashlib.sha256(hashlib.sha256(skv + sk).digest()).digest(), "sha256d(version|keys)"
    else: sys.exit(6)
    roots = root_keys(src, pid)
    rv = m_of_3(roots, rsig, kh)
    fv_ok = m_of_3([sk[i * 64:(i + 1) * 64] for i in range(3)], fsig, fh)
    print("monotonic=%d" % mono)
    print("signing_keys_version=%d" % struct.unpack("<I", skv)[0])
    print("signing_keys_digest=%s" % hashlib.sha256(skv + sk).hexdigest())
    print("root_keys_digest=%s" % hashlib.sha256(b"".join(roots)).hexdigest())
    print("root_signatures=%d valid of 3, keys hash %s" % (rv, kscheme) if rv >= 0 else "root_signatures=bad")
    print("firmware_signatures=%d valid of 3" % fv_ok if fv_ok >= 0 else "firmware_signatures=bad")
    print("device_hash=%s" % fh.hex())
    print("device_hash_scheme=%s" % scheme)
    print("unsigned_sha256=%s" % hashlib.sha256(fw).hexdigest())
    sys.exit(0 if rv >= 2 and fv_ok >= 2 else 4)
elif cmd == "assemble":       # assemble SIGNED BUILT MAGIC OUT: magic, the official signature data, our firmware
    d, built = read(sys.argv[2]), read(sys.argv[3])
    with open(sys.argv[5], "wb") as f: f.write(bytes.fromhex(sys.argv[4]) + d[4:588] + built)
elif cmd == "diff":           # diff OFFICIAL OURS: differing byte ranges, named by region
    a, b = read(sys.argv[2]), read(sys.argv[3])
    def region(i):
        for s, e, n in REGIONS:
            if i < e: return n
        return "firmware"
    if len(a) != len(b): print("size: official %d B, ours %d B" % (len(a), len(b)))
    i, n = 0, min(len(a), len(b))
    while i < n:
        if a[i] == b[i]: i += 1; continue
        j, r = i, region(i)
        while j < n and a[j] != b[j] and region(j) == r: j += 1
        print("offset %d-%d (%d B): %s" % (i, j - 1, j - i, r))
        i = j
PY
rc=0
CHECK="$(tools 'python3 /w/bb02sig.py check "/w/official/$1" /w/src/src/bootloader/bootloader.c "$2"' "$FILE" "$PID")" || rc=$?
echo "$CHECK"
kv() { sed -n "s/^$1=//p" <<< "$CHECK"; }
case "$rc" in
  0) ;;
  3) ws_no_verdict "${FILE} is not a BitBox signed firmware file (unknown edition magic or size)" ;;
  5) ws_invalid "${FILE} is $(kv edition), not the ${TYPE} BitBox02 edition (magic ${MAGIC})" ;;
  4) ws_no_verdict "the signatures of ${FILE} do not verify with the root keys in src/bootloader/bootloader.c at ${TAG}: a person has to look at this file first (C13)" ;;
  6) ws_no_verdict "src/bootloader/bootloader.c at ${TAG} has root keys or a signing-key hash this script does not know" ;;
  *) ws_no_verdict "could not check the signatures (exit $rc)" ;;
esac
MONO="$(kv monotonic)" SIGNER="$(kv root_keys_digest)" DEVICE_HASH="$(kv device_hash)" UNSIGNED_SHA="$(kv unsigned_sha256)"
[[ "$MONO" =~ ^[0-9]+$ && "$SIGNER" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "could not read the signature check's output"
SIG_STATUS="root: $(kv root_signatures); firmware: $(kv firmware_signatures); root keys from src/bootloader/bootloader.c at ${TAG}"
ws_ok "$SIG_STATUS"

# ---- Build image (upstream's Dockerfile) --------------------------------------------
RC=0 BG_PID="" TAIL_PID=""
ENGINE=("$WS_ENGINE")
[[ "$WS_ENGINE" != podman ]] || ENGINE+=(--cgroup-manager=cgroupfs)
# Called first by the library's EXIT trap, so a stop ends a running build at once.
ws_cleanup_hook() { local p; for p in "$BG_PID" "$TAIL_PID"; do [[ -z "$p" ]] || kill -TERM "$p" 2>/dev/null || true; done; }
# logged LOG ENGINE-ARGS...: the engine itself in the background (so a stop reaches it), to LOG and shown live;
# exit code in RC.
logged() {
  local log="$1"
  shift
  RC=0
  : > "$log" || ws_no_verdict "could not write the log $log"
  "${ENGINE[@]}" "$@" > "$log" 2>&1 < /dev/null & BG_PID=$!
  tail -n +1 -f --pid="$BG_PID" "$log" & TAIL_PID=$!
  wait "$BG_PID" || RC=$?
  wait "$TAIL_PID" 2>/dev/null || true
  BG_PID="" TAIL_PID=""
}

ws_section "Build image (the tag's Dockerfile)"
cp "${W}/src/Dockerfile" "${W}/Dockerfile.orig"
tools 'cd src
  sed -i "s|^FROM ubuntu:22.04|FROM docker.io/library/ubuntu:22.04|" Dockerfile
  sed -i "s|go1.19.3.linux-\${TARGETARCH}|go1.19.3.linux-amd64|g" Dockerfile
  [ "$1" != firmware/v9.15.0 ] || sed -i "s|cargo install bindgen-cli --version 0.65.1\$|cargo install bindgen-cli --version 0.65.1 --locked|" Dockerfile' "$TAG" \
  || ws_no_verdict "could not prepare the Dockerfile"
echo "Dockerfile changes (printed; the original is restored before the build):"
diff "${W}/Dockerfile.orig" "${W}/src/Dockerfile" || true
IMAGE="localhost/ws-bitbox02-${RUN_TAG}"
ws_track_image "$IMAGE"
LAYERS=(); [[ "$WS_ENGINE" != podman ]] || LAYERS=(--layers=false)   # no intermediate images left behind
logged "${W}/image.log" build --pull --no-cache --force-rm "${LAYERS[@]}" --platform linux/amd64 -t "$IMAGE" -f "${W}/src/Dockerfile" "${W}/src"
cp "${W}/Dockerfile.orig" "${W}/src/Dockerfile"
[[ "$RC" == 0 ]] || ws_no_verdict "the build image failed (exit ${RC}); it builds no BitBox code (toolchains, apt, downloads). See ${W}/image.log"

BCTR="ws-bitbox02-build-${RUN_TAG}"
ws_track_container "$BCTR"
ws_ctr run -d --name "$BCTR" --platform linux/amd64 -v "${W}/src:/bb02" -v "$W:/w" -w /bb02 \
  --entrypoint sleep "$IMAGE" infinity > /dev/null || ws_no_verdict "could not start the build container $BCTR"
in_build() { local s="$1"; shift; ws_ctr exec "$BCTR" bash -c "$s" bash "$@" < /dev/null; }


# ---- Build --------------------------------------------------------------------
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only a compiler, rustc or linker diagnostic
# is the source's fault, and only when nothing in the log points at the network, disk or memory.
failure_kind() {
  local hit
  hit="$(grep -m1 -E '[Cc]ould not resolve|[Cc]ouldn.t resolve|Temporary failure|[Cc]onnection (refused|reset|timed out)|[Oo]peration timed out|Network is unreachable|failed to download|spurious network error|error sending request|failed to fetch|unable to access|early EOF|No space left|[Cc]annot allocate memory|Killed|signal: 9' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -m1 -E 'could not compile `|^error\[E[0-9]+\]|^error: linking with `|\.(c|h|S):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|region .* overflowed' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}

ws_section "Firmware: make ${MAKE_ARGS[*]}"
DIRTY="$(in_build 'git config --global --add safe.directory "*" && git status --porcelain')" || ws_no_verdict "could not read git status in the build container"
[[ -z "$DIRTY" ]] || ws_no_verdict "the source tree is not clean before the build (the version string would say dirty): ${DIRTY:0:200}"
logged "${W}/build.log" exec "$BCTR" bash -c 'make "$@" && cp "/bb02/$0" /w/built/firmware.bin' "$OUT_REL" "${MAKE_ARGS[@]}"
echo "SKIP lines in the build log: $(grep -c SKIP "${W}/build.log" || true)"
VERDICT="" FTBFS_KIND=""
if [[ "$RC" != 0 ]]; then
  [[ "$RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${RC}) during the build"
  FTBFS_KIND="$(failure_kind "${W}/build.log")"
  [[ "$FTBFS_KIND" == source:* ]] || ws_no_verdict "the build failed, not shown to be the source's fault (${FTBFS_KIND}). See ${W}/build.log"
  ws_error "the build failed: ${FTBFS_KIND}"
  VERDICT=ftbfs
else
  [[ -s "${W}/built/firmware.bin" ]] || ws_no_verdict "the build ended without ${OUT_REL}. See ${W}/build.log"
fi

# ---- Compare ------------------------------------------------------------------
BUILT_SHA="N/A" OURS_SHA="N/A"
if [[ -z "$VERDICT" ]]; then
  ws_section "Compare"
  BUILT_SHA="$(ws_sha256 "${W}/built/firmware.bin")"
  tools 'python3 /w/bb02sig.py assemble "/w/official/$1" /w/built/firmware.bin "$2" "/w/built/$1"' "$FILE" "$MAGIC" \
    || ws_no_verdict "could not assemble our signed file"
  OURS_SHA="$(ws_sha256 "$OURS")"
  echo "Ours: edition magic ${MAGIC} (offset 0-3, compared), then the official signature data, then our ${OUT_REL##*/}."
  echo "Set aside, from the official file (ABS C13): offset 4-587, 584 bytes. Need BitBox's private keys: root signatures"
  echo "  200-391 and firmware signatures 396-587 (384 bytes). From BitBox's signing step, checked above with the root keys:"
  echo "  signing keys version 4-7, signing keys 8-199, monotonic firmware version 392-395 (200 bytes)."
  cmp_rc=0
  cmp -s "$OFF" "$OURS" || cmp_rc=$?
  case "$cmp_rc" in
    0) VERDICT=reproducible; ws_ok "${FILE} matches byte for byte outside the 584 set-aside bytes" ;;
    1) VERDICT=not_reproducible; ws_warn "${FILE} differs"
       tools 'python3 /w/bb02sig.py diff "/w/official/$1" "/w/built/$1"' "$FILE" >> "$DIFF_FILE" \
         || ws_warn "could not list the differing ranges" ;;
    *) ws_no_verdict "could not compare the files (cmp exit ${cmp_rc})" ;;
  esac
fi

# ---- build-lock (#1000) ------------------------------------------------------------
if [[ "$VERDICT" != ftbfs ]]; then
  ws_section "build-lock"
  tools 'bash ws-buildlock.sh --out build-lock --src src --app-id "$1" --version "$2" --platform hardware --commit "$3"' \
    "$APP_ID" "$VERSION" "$COMMIT" || ws_warn "ws-buildlock.sh failed; no build-lock.json"
  [[ ! -f "${W}/build-lock/build-lock.json" ]] || echo "Upload with the verification: ${W}/build-lock/build-lock.json"
fi

# ---- Verdict -------------------------------------------------------------------
case "$VERDICT" in
  reproducible) DIFF_TEXT="(none: ${FILE} is identical outside the 584 set-aside bytes at offset 4-587)" ;;
  ftbfs) DIFF_TEXT="Build failed: ${FTBFS_KIND}" ;;
  *) DIFF_TEXT="$(ws_diff_preview "$DIFF_FILE")" ;;
esac
NOTES="BitBox02 ${TYPE} ${VERSION} (monotonic version ${MONO}): ${TAG} (${COMMIT}, ${TAG_TYPE} tag) built with make ${MAKE_ARGS[*]} in the tag's Dockerfile image.
Signatures verified, not reproduced (ABS C13): $(kv root_signatures); firmware $(kv firmware_signatures); root keys from src/bootloader/bootloader.c at ${TAG}.
Set aside: offset 4-587 of ${FILE}, 584 bytes: 384 bytes of signatures that need BitBox's private keys, and 200 bytes from BitBox's signing step (signing keys, their version, the monotonic version) that those signatures cover.
Device firmware hash: ${DEVICE_HASH}."
if [[ "$VERDICT" == ftbfs ]]; then NOTES+=$'\n'"Build failed: ${FTBFS_KIND}"
else NOTES+=$'\n'"Compared: every byte of ${FILE} but those 584. Official ${OFF_SHA}, ours ${OURS_SHA}."; fi

ws_section "File hashes (sha256)"
echo "official      ${OFF_SHA}  ${FILE}"
echo "ours          ${OURS_SHA}  ${FILE} (our build, signature data set aside from the official file)"
echo "official -sig ${UNSIGNED_SHA}  the official file minus its first 588 bytes"
echo "built         ${BUILT_SHA}  ${OUT_REL}"
echo "device hash   ${DEVICE_HASH}  shown by the device at boot ($(kv device_hash_scheme))"
echo "Committed prebuilt libraries (third-party vendor blobs, not rebuilt; ABS C11):"
echo "${PREBUILT:-  (none)}"

echo
ws_results_block "$APP_ID" "$SIGNER" "$VERSION" "$MONO" "$VERDICT" "$OFF_SHA" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "Source:   tag ${TAG}, ${TAG_TYPE}; tag object ${TAG_SIG}; commit ${COMMIT_SIG}; not checked against a key"
echo "Firmware: ${SIG_STATUS}"
echo "----- Hashes -----"
echo "appHash is the sha256 of ${FILE} as published on the release: use this one."
echo "signer is the sha256 of the 3 root public keys in the tag's bootloader that the signatures verify with."
echo "apkVersionCode is the monotonic firmware version from the signed file."
echo "built is our unsigned firmware; it equals 'official -sig' exactly when the verdict is reproducible."
ws_write_yaml "$VERDICT" "$NOTES" "$OFF_SHA"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
