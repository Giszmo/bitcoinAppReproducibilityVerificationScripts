#!/usr/bin/env bash
# frostsnap-v0.1.0_build.sh - Frostsnap Frontier firmware (frostsnap) reproducible build verification
# Version:          v0.1.0
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-14
# Organization:     WalletScrutiny.com
# App ID:           frostsnap
# Project:          https://github.com/frostsnap/frostsnap
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit. It never touches a device.
# Usage: frostsnap-v0.1.0_build.sh --version VERSION [--binary PATH] [--arch frontier] [--type bin]
# Steps:
#   1. Resolve the release tag (refs/tags/vVERSION, then refs/tags/VERSION); clone it in a container.
#   2. Official firmware.bin (--binary, or downloaded from the release). It must match the release's
#      CHECKSUMS, and CHECKSUMS.asc must be a good signature by the Frostsnap release key (fingerprint
#      pinned below). Otherwise no verdict.
#   3. The official file's secure boot signature is checked with frostsnap_factory/bootloader/prod/
#      secure-boot-pubkey.pem at the tag (RSA-PSS, openssl). A failed check gives no verdict (ABS C13).
#   4. Upstream's build, unchanged: device/deterministic-build.sh in nixos/nix (pinned by digest), after
#      installing espflash the way the tag's justfile does (cargo install, outside the build's CARGO_HOME).
#   5. Our firmware.bin is assembled from our frontier.bin: 0xFF padding to the next 4,096-byte sector,
#      then the signature sector computed from our image and the repo key (magic, digest, key, Montgomery
#      R and M', CRC32, padding). The 384 signature bytes are the only bytes that need Frostsnap's private
#      key; they are set aside (taken from the official file, offset and length printed) per ABS C13.
#   6. Verdict: every byte of firmware.bin, compared. Any difference is not_reproducible.
#   7. ws-buildlock (#1000) records the build: build-lock/build-lock.json in the workspace.
# Known gap: build-lock.json lists the workspace Cargo.lock (also crates the firmware does not use). It
#   misses the Nix toolchain (flake.lock inputs, RISC-V GCC), espflash and its dependencies.
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault:
#   network, mirror, registry, runtime, host, toolchain, a bad official file, a failed signature check, or
#   a build failure without a Rust, compiler or linker diagnostic (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input, root or no library; 130 stopped.

SCRIPT_NAME="frostsnap-v0.1.0_build.sh"
SCRIPT_VERSION="v0.1.0"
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


APP_ID="frostsnap"
REPO="https://github.com/frostsnap/frostsnap.git"
RELEASES="https://github.com/frostsnap/frostsnap/releases/download"
# nix, git, curl and bash (nixos/nix:2.28.3 on 2026-12-14). Every other tool comes from the nixpkgs that the
# tag's flake.lock pins.
NIX_IMAGE="docker.io/nixos/nix@sha256:e623d73af9cac82d1b50784c83e0cf2a4b83bfd2cfe8d5b67809a2fc94e043ac"
# Frostsnap release key, published at REL_KEY_URL (primary key fingerprint).
REL_KEY_URL="https://frostsnap.com/pgp.txt"
REL_KEY_FPR="F19CCCCD876B6E57FB712206A9D5981F42B0EA50"
# Secure boot key in the tagged source; the official signature must verify with it (ABS C13).
PROD_PEM="frostsnap_factory/bootloader/prod/secure-boot-pubkey.pem"
FW_OUT="target/riscv32imc-unknown-none-elf/release/frontier.bin"
# scripts/rb/ws-buildlock.sh 0.4.0 (#1000), by commit and sha256.
BUILDLOCK_REV=0a995d9fa779ac6083b30a5269a689643d6b26b2
BUILDLOCK_SHA=9212174e1260ab554640148c9de3db732f26ab550a7357ec805d146428f07b97

usage() {
  cat <<'USAGE'
frostsnap-v0.1.0_build.sh - verify the Frostsnap Frontier firmware.bin of a release

  --version   Required. Frostsnap release, e.g. 0.4.2 (the firmware itself may report an older version)
  --binary    Optional. The official firmware.bin, or a directory holding it.
              Without it the file is downloaded from the GitHub release
  --arch      Accepted for ABS compatibility; the only device is frontier
  --type      Accepted for ABS compatibility; the only type is bin

Example: frostsnap-v0.1.0_build.sh --version 0.4.2
USAGE
}

# ---- Arguments ----------------------------------------------------------------
VERSION="" BINARY="" TYPE="" ARCH=""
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
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 0.4.2)"
[[ -z "$ARCH" || "${ARCH,,}" == frontier ]] || { usage; ws_invalid "--arch must be frontier (got '${ARCH}')"; }
[[ -z "$TYPE" || "${TYPE,,}" == bin ]] || ws_warn "--type '$TYPE' is ignored: Frostsnap publishes one type, bin"
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || ws_invalid "--binary not found: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
  if [[ -d "$BINARY" ]]; then
    [[ -f "${BINARY}/firmware.bin" ]] || ws_invalid "no firmware.bin in directory ${BINARY}"
    BINARY="${BINARY}/firmware.bin"
  fi
fi

ws_install_traps
ws_results_init
ws_engine
ws_workspace "$APP_ID" "$VERSION"
W="$WS_WORKDIR"
OFF="${W}/official/firmware.bin" OURS="${W}/built/firmware.bin"
DIFF_FILE="${W}/diff_full.txt"
RUN_TAG="$(ws_sanitize "${VERSION}-${WS_RUN_ID}")"
mkdir "${W}/official" "${W}/built" "${W}/tmp"
: > "$DIFF_FILE"

# ---- Nix container ----------------------------------------------------------------
# One container for the whole run, so the Nix store it fills is shared by every step and removed with it.
# Rootless podman maps its root to the caller; under docker the library hands the files back at exit.
ws_section "Nix container"
ws_ctr pull "$NIX_IMAGE" > /dev/null || ws_no_verdict "could not pull $NIX_IMAGE"
WS_CHOWN_IMAGE="$NIX_IMAGE"   # public image, kept; only this run's container is removed
CTR="ws-frostsnap-${RUN_TAG}"
ws_track_container "$CTR"
ws_ctr run -d --name "$CTR" -v "$W:/w" -w /w -e HOME=/root -e GIT_TERMINAL_PROMPT=0 \
  --entrypoint sleep "$NIX_IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $CTR"
echo "$NIX_IMAGE as $CTR"
# in_ctr SCRIPT ARGS...: bash in the container.
in_ctr() { local s="$1"; shift; ws_ctr exec "$CTR" bash -c "$s" bash "$@" < /dev/null; }
# Upstream builds in a plain Nix install; the container has no sandbox to offer, so Nix runs without one.
in_ctr 'mkdir -p /etc/nix && printf "experimental-features = nix-command flakes\nsandbox = false\nfilter-syscalls = false\nmax-jobs = 4\n" > /etc/nix/nix.conf' \
  || ws_no_verdict "could not configure Nix in $CTR"

# fetch URL FILE: 0 ok; 1 the server says it does not exist (404); anything else ends with no verdict.
fetch() {
  local out rc=0
  out="$(in_ctr 'code="$(curl -sSL --retry 3 --max-time 1800 -o "$2.part" -w "%{http_code}" "$1")" || { rm -f "$2.part"; exit 20; }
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
rc=0
REF="$(in_ctr 'r="$(git ls-remote --tags "$1")" || exit 10  # no awk in this image
  for t in "v$2" "$2"; do
    o="" c=""
    while read -r h n; do
      [ "$n" != "refs/tags/$t" ] || o="$h"
      [ "$n" != "refs/tags/$t^{}" ] || c="$h"
    done <<< "$r"
    [ -n "$o" ] || continue
    echo "$t ${c:-$o} $o"; exit 0
  done
  exit 11' "$REPO" "$VERSION")" || rc=$?
case "$rc" in
  0) ;;
  11) ws_invalid "no tag v${VERSION} or ${VERSION} in ${REPO}" ;;
  *) ws_no_verdict "could not list the tags of ${REPO} (exit $rc)" ;;
esac
read -r TAG COMMIT TAG_OBJ <<< "$REF"
rc=0
SRC_INFO="$(in_ctr '
  git init -q src && cd src && git remote add origin "$1" || exit 10
  git fetch -q --depth 1 origin "refs/tags/$2:refs/tags/$2" || exit 10
  git -c advice.detachedHead=false checkout -q "refs/tags/$2" || exit 10
  if git cat-file commit HEAD | grep -q "^gpgsig"; then cs=signed; else cs=unsigned; fi
  if [ "$(git cat-file -t "refs/tags/$2")" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then ts=signed; else ts=unsigned; fi
  echo "$(git rev-parse HEAD) $cs $ts"' "$REPO" "$TAG")" || rc=$?
[[ "$rc" == 0 ]] || ws_no_verdict "could not fetch ${REPO} at ${TAG} (exit $rc)"
read -r HEAD_COMMIT COMMIT_SIG TAG_SIG <<< "$SRC_INFO"
[[ "$HEAD_COMMIT" == "$COMMIT" ]] || ws_no_verdict "fetched ${TAG} is ${HEAD_COMMIT}, ls-remote said ${COMMIT}"
TAG_TYPE=lightweight; [[ "$TAG_OBJ" == "$COMMIT" ]] || TAG_TYPE=annotated
FW_VERSION="$(tr -d ' ()\n' < "${W}/src/device/firmware_version.rs" 2>/dev/null | grep -oE '[0-9]+,[0-9]+,[0-9]+$' | tr , . || true)"
echo "${TAG} (${TAG_TYPE} tag) = ${COMMIT}; firmware reports version ${FW_VERSION:-unknown}"
for f in device/deterministic-build.sh flake.lock justfile "$PROD_PEM"; do
  [[ -f "${W}/src/$f" ]] || ws_no_verdict "${TAG} has no $f: upstream's recipe changed, this script does not know it"
done

# Tools from the nixpkgs revision the flake pins: no other image, nothing unpinned.
NPK="$(in_ctr 'nix eval --raw --impure --expr "let n = (builtins.fromJSON (builtins.readFile /w/src/flake.lock)).nodes.nixpkgs.locked; in if n.type == \"github\" then \"github:\${n.owner}/\${n.repo}/\${n.rev}\" else \"\""')" \
  || ws_no_verdict "could not read the nixpkgs pin from flake.lock"
[[ "$NPK" =~ ^github:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/[0-9a-f]{40}$ ]] || ws_no_verdict "flake.lock pins nixpkgs in a form this script does not know: '${NPK}'"
echo "nixpkgs: $NPK"
in_ctr 'nix build --no-link "$1#gnupg" "$1#openssl" "$1#python3" "$1#gawk" "$1#gnused"' "$NPK" \
  || ws_no_verdict "could not fetch gnupg, openssl and python3 from $NPK"
# nixtools SCRIPT ARGS...: bash with those tools on the PATH.
nixtools() { local s="$1"; shift; in_ctr 'n="$1"; s="$2"; shift 2; nix shell "$n#gnupg" "$n#openssl" "$n#python3" "$n#gawk" "$n#gnused" --command bash -c "$s" bash "$@"' "$NPK" "$s" "$@"; }

# ---- Official release -------------------------------------------------------------
ws_section "Official release"
fetch "${RELEASES}/${TAG}/CHECKSUMS" official/CHECKSUMS || ws_invalid "release ${TAG} publishes no CHECKSUMS"
fetch "${RELEASES}/${TAG}/CHECKSUMS.asc" official/CHECKSUMS.asc || ws_no_verdict "release ${TAG} publishes no CHECKSUMS.asc"
fetch "$REL_KEY_URL" official/release-key.asc || ws_no_verdict "no release key at $REL_KEY_URL"
rc=0
nixtools 'export GNUPGHOME=/w/gnupg; mkdir -m 700 /w/gnupg || exit 10
  gpg -q --import /w/official/release-key.asc 2> /dev/null || exit 30
  gpg --with-colons --fingerprint | grep -q "^fpr:*$1:" || exit 30
  st="$(gpg --status-fd 1 --verify /w/official/CHECKSUMS.asc /w/official/CHECKSUMS 2> /dev/null)"
  printf "%s\n" "$st" | grep -qE "^\[GNUPG:\] VALIDSIG .* $1\$" || exit 31
  ! printf "%s\n" "$st" | grep -qE "^\[GNUPG:\] (REVKEYSIG|KEYREVOKED)" || exit 32' \
  "$REL_KEY_FPR" || rc=$?
case "$rc" in
  0) ;;
  30) ws_no_verdict "${REL_KEY_URL} is not the pinned key ${REL_KEY_FPR}" ;;
  31) ws_no_verdict "CHECKSUMS.asc is not a good signature by ${REL_KEY_FPR}" ;;
  32) ws_no_verdict "the release key ${REL_KEY_FPR} is revoked" ;;
  *) ws_no_verdict "could not check CHECKSUMS.asc (exit $rc)" ;;
esac
REL_SIG="CHECKSUMS.asc: good signature by ${REL_KEY_FPR}"
echo "$REL_SIG"
WANT="$(awk '{f=$2; sub(/^\*/, "", f)} f == "firmware.bin" {print $1}' "${W}/official/CHECKSUMS")"
[[ "$WANT" =~ ^[0-9a-f]{64}$ ]] || ws_invalid "the signed CHECKSUMS lists no firmware.bin: release ${VERSION} has no firmware"
if [[ -n "$BINARY" ]]; then
  cp -- "$BINARY" "$OFF"
  echo "Using the given file: $BINARY"
else
  echo "Downloading ${RELEASES}/${TAG}/firmware.bin"
  fetch "${RELEASES}/${TAG}/firmware.bin" official/firmware.bin || ws_no_verdict "the signed CHECKSUMS lists firmware.bin, but the release has no such file"
fi
OFF_SHA="$(ws_sha256 "$OFF")"
if [[ "$OFF_SHA" != "$WANT" ]]; then
  OTHER="$(awk -v h="$OFF_SHA" '$1 == h {f=$2; sub(/^\*/, "", f); print f}' "${W}/official/CHECKSUMS")"
  [[ -z "$OTHER" ]] || ws_invalid "the given file is ${OTHER}, not firmware.bin"
  ws_no_verdict "firmware.bin is ${OFF_SHA}, but the signed CHECKSUMS says ${WANT}"
fi
echo "Official firmware.bin: ${OFF_SHA} (matches the signed CHECKSUMS)"

# ---- Secure boot signature (ABS C13) ------------------------------------------------
ws_section "Secure boot signature"
cat > "${W}/sector.py" <<'PY'
import hashlib, re, subprocess, sys, zlib
S, KB = 4096, 384           # sector size; RSA-3072 key and signature bytes
MAGIC = bytes([0xE7, 0x02, 0x00, 0x00])
SIG = (812, 1196)           # signature field inside the block: the only bytes that need the private key
FIELDS = [(0, 4, "magic"), (4, 36, "image digest"), (36, 420, "key modulus"), (420, 424, "key exponent"),
          (424, 808, "Montgomery R"), (808, 812, "Montgomery M'"), (812, 1196, "signature"), (1196, 1200, "CRC32"),
          (1200, 1216, "zero padding"), (1216, S, "0xFF padding")]
def read(p):
    with open(p, "rb") as f: return f.read()
def ossl(*a):
    return subprocess.run(["openssl", *a], capture_output=True, text=True, check=True).stdout
def key_fields(pem):
    # modulus, exponent, R = (2^3072)^2 mod n, M' = -n^-1 mod 2^32, little-endian, as the bootloader reads them
    n = int(ossl("rsa", "-pubin", "-in", pem, "-noout", "-modulus").strip().split("=", 1)[1], 16)
    e = int(re.search(r"Exponent: (\d+)", ossl("rsa", "-pubin", "-in", pem, "-noout", "-text")).group(1))
    if n.bit_length() != KB * 8: sys.exit("key is not RSA-3072")
    r, mp = pow(2, KB * 16, n), (-pow(n, -1, 1 << 32)) % (1 << 32)
    return n.to_bytes(KB, "little") + e.to_bytes(4, "little") + r.to_bytes(KB, "little") + mp.to_bytes(4, "little")
def split(img):
    if len(img) < 2 * S or len(img) % S: return None
    body, blk = img[:-S], img[-S:]
    return (body, blk) if blk[:4] == MAGIC else None
def zeroed(img):
    o = len(img) - S
    return hashlib.sha256(img[:o + SIG[0]] + bytes(KB) + img[o + SIG[1]:]).hexdigest()

cmd = sys.argv[1]
if cmd == "check":            # check OFFICIAL PEM TMPDIR: is the official file signed with the repo key?
    img, pem, t = read(sys.argv[2]), sys.argv[3], sys.argv[4]
    p = split(img)
    if not p: print("format=bad"); sys.exit(3)
    body, blk = p
    dig = hashlib.sha256(body).digest()
    print("format=ok")
    print("sig_offset=%d" % (len(body) + SIG[0]))
    print("digest_field=%s" % ("matches" if blk[4:36] == dig else "differs"))
    print("crc=%s" % ("ok" if int.from_bytes(blk[1196:1200], "little") == zlib.crc32(blk[:1196]) else "bad"))
    print("embedded_key=%s" % ("repo" if blk[36:812] == key_fields(pem) else "other"))
    print("key_digest=%s" % hashlib.sha256(blk[36:812]).hexdigest())
    print("zeroed=%s" % zeroed(img))
    with open(t + "/digest.bin", "wb") as f: f.write(dig)
    with open(t + "/sig.bin", "wb") as f: f.write(blk[SIG[0]:SIG[1]][::-1])
    rc = subprocess.run(["openssl", "pkeyutl", "-verify", "-pubin", "-inkey", pem, "-in", t + "/digest.bin",
                         "-sigfile", t + "/sig.bin", "-pkeyopt", "rsa_padding_mode:pss", "-pkeyopt",
                         "rsa_pss_saltlen:32", "-pkeyopt", "digest:sha256"], capture_output=True).returncode
    print("signature=%s" % ("ok" if rc == 0 else "bad"))
    # As upstream's verify_firmware: digest, CRC and key fields must hold too, and the key must be the repo's.
    ok = rc == 0 and blk[4:36] == dig and blk[36:812] == key_fields(pem) and \
        int.from_bytes(blk[1196:1200], "little") == zlib.crc32(blk[:1196])
    sys.exit(0 if ok else 4)
elif cmd == "assemble":       # assemble BUILT OFFICIAL PEM OUT: our firmware.bin, signature set aside
    built, off, pem, out = read(sys.argv[2]), read(sys.argv[3]), sys.argv[4], sys.argv[5]
    body = built + b"\xff" * (-len(built) % S)
    blk = bytearray(b"\xff" * S)
    blk[:1216] = bytes(1216)
    blk[0:4], blk[4:36], blk[36:812] = MAGIC, hashlib.sha256(body).digest(), key_fields(pem)
    blk[SIG[0]:SIG[1]] = off[-S + SIG[0]:-S + SIG[1]]   # the 384 set-aside bytes, the only ones taken from the official file
    blk[1196:1200] = zlib.crc32(bytes(blk[:1196])).to_bytes(4, "little")
    with open(out, "wb") as f: f.write(body + bytes(blk))
    print("zeroed=%s" % zeroed(body + bytes(blk)))
elif cmd == "diff":           # diff OFFICIAL OURS BUILT_LEN: differing byte ranges, named by region
    a, b, bl = read(sys.argv[2]), read(sys.argv[3]), int(sys.argv[4])
    so = len(b) - S
    def region(i):
        if i < bl: return "firmware image"
        if i < so: return "padding before the signature sector"
        for s, e, n in FIELDS:
            if i < so + e: return "signature sector: " + n
        return "past the end"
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
CHECK="$(nixtools 'python3 /w/sector.py check /w/official/firmware.bin "/w/src/$1" /w/tmp' "$PROD_PEM")" || rc=$?
echo "$CHECK"
kv() { sed -n "s/^$1=//p" <<< "$CHECK"; }
case "$rc" in
  0) ;;
  3) ws_no_verdict "firmware.bin does not end in a secure boot signature sector (4,096-byte aligned, magic e7020000)" ;;
  4) ws_no_verdict "the official signature sector does not verify with ${PROD_PEM} at ${TAG} (signature, digest, CRC or key): a person has to look at this file first (C13)" ;;
  *) ws_no_verdict "could not check the signature (exit $rc)" ;;
esac
SIG_OFF="$(kv sig_offset)" KEY_DIGEST="$(kv key_digest)" OFF_ZEROED="$(kv zeroed)"
[[ "$SIG_OFF" =~ ^[0-9]+$ && "$KEY_DIGEST" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "could not read the signature check's output"
SB_STATUS="RSA-PSS signature verified with ${PROD_PEM} at ${TAG} (key digest ${KEY_DIGEST}); embedded key: $(kv embedded_key)"
ws_ok "$SB_STATUS"

# ---- Build --------------------------------------------------------------------
EF_LINE="$(grep -m1 -E 'cargo install .*espflash@[0-9]' "${W}/src/justfile" || true)"
EF_VER="$(grep -oE 'espflash@[0-9][0-9.]*' <<< "$EF_LINE" | cut -d@ -f2 || true)"
[[ -n "$EF_VER" ]] || ws_no_verdict "the justfile at ${TAG} no longer installs espflash with cargo install; this script does not know the recipe"
EF_LOCKED=""; [[ "$EF_LINE" != *--locked* ]] || EF_LOCKED=--locked
RC=0 BG_PID="" TAIL_PID=""
ENGINE=("$WS_ENGINE")
[[ "$WS_ENGINE" != podman ]] || ENGINE+=(--cgroup-manager=cgroupfs)
# Called first by the library's EXIT trap, so a stop ends a running build at once.
ws_cleanup_hook() { local p; for p in "$BG_PID" "$TAIL_PID"; do [[ -z "$p" ]] || kill -TERM "$p" 2>/dev/null || true; done; }
# logged LOG SCRIPT ARGS...: bash in the container, in the background, to LOG and shown live; exit code in RC.
logged() {
  local log="$1"
  shift
  RC=0
  : > "$log" || ws_no_verdict "could not write the log $log"
  "${ENGINE[@]}" exec "$CTR" bash -c "$1" bash "${@:2}" > "$log" 2>&1 < /dev/null & BG_PID=$!
  tail -n +1 -f --pid="$BG_PID" "$log" & TAIL_PID=$!
  wait "$BG_PID" || RC=$?
  wait "$TAIL_PID" 2>/dev/null || true
  BG_PID="" TAIL_PID=""
}
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only cargo's "could not compile" or a C compiler or
# linker diagnostic is the source's fault, and only when nothing in the log points at the network, the toolchain,
# disk or memory. A bare "error:" line is not enough: just and nix print those for their own failures.
failure_kind() {
  local hit
  hit="$(grep -m1 -E 'unable to download|[Cc]ould not resolve|[Cc]ouldn.t resolve|Temporary failure|[Cc]onnection (refused|reset|timed out)|[Oo]peration timed out|Network is unreachable|failed to download|spurious network error|error sending request|failed to get .* as a dependency|failed to fetch|unable to access|early EOF|HTTP error [45]|status code [45]|curl error|error: builder for .* failed|No space left|[Cc]annot allocate memory|Killed|signal: 9' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -m1 -E 'could not compile `|^error: linking with `|\.(c|h|S):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|region .* overflowed' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}

ws_section "Toolchain and espflash ${EF_VER} ${EF_LOCKED} (first run: RISC-V GCC from source, about 25 minutes)"
# As the justfile's install-cargo-bins: cargo install, in its own CARGO_HOME, without the build's RUSTFLAGS.
# espflash needs pkg-config and libudev, from the same nixpkgs.
logged "${W}/toolchain.log" 'set -e
  udev="$(nix build --no-link --print-out-paths "$1#udev.dev" | head -n1)"
  for o in $(nix build --no-link --print-out-paths "$1#pkg-config"); do [ -x "$o/bin/pkg-config" ] && pc="$o"; done
  [ -n "${pc:-}" ] && [ -n "$udev" ]
  cd /w/src
  nix develop --command bash -c "unset CARGO_BUILD_RUSTFLAGS; CARGO_HOME=/root/.cargo PATH=$pc/bin:\$PATH PKG_CONFIG_PATH=$udev/lib/pkgconfig cargo install $2 espflash@$3"
  /root/.cargo/bin/espflash --version' "$NPK" "$EF_LOCKED" "$EF_VER"
[[ "$RC" == 0 ]] || ws_no_verdict "the toolchain or espflash ${EF_VER} failed (exit ${RC}); neither is Frostsnap's firmware. See ${W}/toolchain.log"

ws_section "Firmware (upstream's device/deterministic-build.sh)"
logged "${W}/build.log" 'cd /w/src/device && PATH=/root/.cargo/bin:$PATH ./deterministic-build.sh && cp "/var/tmp/frostsnap/$1" /w/built/frontier.bin' "$FW_OUT"
echo "SKIP lines in the build log: $(grep -c SKIP "${W}/build.log" || true)"
VERDICT="" FTBFS_KIND=""
if [[ "$RC" != 0 ]]; then
  [[ "$RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${RC}) during the build"
  FTBFS_KIND="$(failure_kind "${W}/build.log")"
  [[ "$FTBFS_KIND" == source:* ]] || ws_no_verdict "the build failed, not shown to be the source's fault (${FTBFS_KIND}). See ${W}/build.log"
  ws_error "the build failed: ${FTBFS_KIND}"
  VERDICT=ftbfs
else
  [[ -s "${W}/built/frontier.bin" ]] || ws_no_verdict "the build ended without frontier.bin. See ${W}/build.log"
fi

# ---- Compare ------------------------------------------------------------------
IMG_SHA="N/A" OURS_SHA="N/A" OURS_ZEROED="N/A" IMG_LEN=0
if [[ -z "$VERDICT" ]]; then
  ws_section "Compare"
  IMG_SHA="$(ws_sha256 "${W}/built/frontier.bin")" IMG_LEN="$(wc -c < "${W}/built/frontier.bin")"
  OUT="$(nixtools 'python3 /w/sector.py assemble /w/built/frontier.bin /w/official/firmware.bin "/w/src/$1" /w/built/firmware.bin' "$PROD_PEM")" \
    || ws_no_verdict "could not assemble firmware.bin from frontier.bin"
  OURS_ZEROED="$(sed -n 's/^zeroed=//p' <<< "$OUT")" OURS_SHA="$(ws_sha256 "$OURS")"
  echo "frontier.bin: ${IMG_LEN} B, then 0xFF to the sector boundary, then the signature sector from our image and the repo key."
  echo "Set aside (needs Frostsnap's private key, ABS C13): 384 bytes at offset ${SIG_OFF}-$((SIG_OFF + 383)) of firmware.bin, the RSA-PSS signature."
  cmp_rc=0
  cmp -s "$OFF" "$OURS" || cmp_rc=$?
  case "$cmp_rc" in
    0) VERDICT=reproducible; ws_ok "firmware.bin matches byte for byte outside the 384 set-aside bytes" ;;
    1) VERDICT=not_reproducible; ws_warn "firmware.bin differs"
       nixtools 'python3 /w/sector.py diff /w/official/firmware.bin /w/built/firmware.bin "$1"' "$IMG_LEN" >> "$DIFF_FILE" \
         || ws_warn "could not list the differing ranges" ;;
    *) ws_no_verdict "could not compare the files (cmp exit ${cmp_rc})" ;;
  esac
fi

# ---- build-lock (#1000) ------------------------------------------------------------
if [[ "$VERDICT" != ftbfs ]]; then
  ws_section "build-lock"
  nixtools 'bash /w/ws-buildlock.sh --out /w/build-lock --src /w/src --app-id "$1" --version "$2" --platform hardware --commit "$3"' \
    "$APP_ID" "$VERSION" "$COMMIT" || ws_warn "ws-buildlock.sh failed; no build-lock.json"
  [[ ! -f "${W}/build-lock/build-lock.json" ]] || echo "Upload with the verification: ${W}/build-lock/build-lock.json"
fi

# ---- Verdict -------------------------------------------------------------------
case "$VERDICT" in
  reproducible) DIFF_TEXT="(none: firmware.bin is identical outside the 384 signature bytes at offset ${SIG_OFF})" ;;
  ftbfs) DIFF_TEXT="Build failed: ${FTBFS_KIND}" ;;
  *) DIFF_TEXT="$(ws_diff_preview "$DIFF_FILE")" ;;
esac
NOTES="Frostsnap ${VERSION} Frontier firmware.bin (the firmware reports ${FW_VERSION:-an unknown version}): ${TAG} (${COMMIT}, ${TAG_TYPE} tag) built with upstream's device/deterministic-build.sh in nixos/nix, espflash ${EF_VER} ${EF_LOCKED} as the justfile installs it.
Official file matches the release's CHECKSUMS; ${REL_SIG}.
Secure boot signature verified, not reproduced: 384 bytes at offset ${SIG_OFF} need Frostsnap's private key and are set aside (ABS C13). It verifies with ${PROD_PEM} at ${TAG}, which shows the file is consistent with the source, not who Frostsnap is.
Padding and every other byte of the signature sector were computed from our build and that key.
build-lock.json lists the workspace Cargo.lock; it misses the Nix toolchain (flake.lock, RISC-V GCC) and espflash (#1000)."
if [[ "$VERDICT" == ftbfs ]]; then NOTES+=$'\n'"Build failed: ${FTBFS_KIND}"
else NOTES+=$'\n'"Compared: every byte of firmware.bin but those 384. Official ${OFF_SHA}, ours ${OURS_SHA}."; fi

ws_section "File hashes (sha256)"
echo "official      ${OFF_SHA}  firmware.bin"
echo "ours          ${OURS_SHA}  firmware.bin (our build, signature bytes set aside from the official file)"
echo "official -sig ${OFF_ZEROED}  firmware.bin, the 384 signature bytes zeroed"
echo "ours -sig     ${OURS_ZEROED}  ours, the 384 signature bytes zeroed"
echo "built image   ${IMG_SHA}  frontier.bin (${IMG_LEN} B)"

echo
ws_results_block "$APP_ID" "$KEY_DIGEST" "$VERSION" "N/A" "$VERDICT" "$OFF_SHA" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "Source:      tag ${TAG}, ${TAG_TYPE}; tag object ${TAG_SIG}; commit ${COMMIT_SIG}; not checked against a key"
echo "Release:     ${REL_SIG}"
echo "Secure boot: ${SB_STATUS}"
echo "----- Hashes -----"
echo "appHash is the sha256 of firmware.bin as published and listed in the signed CHECKSUMS: use this one."
echo "signer is the secure boot key digest (sha256 of the sector's key fields), as the device's eFuse holds it."
echo "The two -sig hashes match exactly when every byte outside the set-aside 384 matches."
ws_write_yaml "$VERDICT" "$NOTES" "$OFF_SHA"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
