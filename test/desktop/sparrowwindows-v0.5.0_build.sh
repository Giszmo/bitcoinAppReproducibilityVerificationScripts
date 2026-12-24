#!/bin/bash
# sparrowwindows_build.sh - Sparrow Wallet Windows (MSI/ZIP) Reproducible Build Verifier
# Version: v0.5.0
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-11-26
# Project: https://github.com/sparrowwallet/sparrow
# Disclaimer: for reproducible-build verification and research only. No warranty; users assume all risk and are responsible for legal compliance; the developers assume no liability for misuse.
# Steps: build Sparrow with the pinned JDK in a throw-away Windows Server 2022 VM (dockur/windows, KVM) at
# D:\a\sparrow\sparrow, compare the MSI/ZIP with the signed release (every set-aside printed), write
# COMPARISON_RESULTS.yaml next to this script. Needs /dev/kvm, golden image, VM key (GitLab #984).
# Shared steps (engine pick, workspace, traps, YAML, results block) come from the WalletScrutiny library
# ws-rb-core, pinned by sha256 below (GitLab #1023). Offline: WS_LIB_FILE=/path/to/ws-rb-core-1.1.0.sh.
# Linux (tarball/deb/rpm): sparrowdesktop_build.sh. Design notes: script-notes/desktop/sparrow/changelog.md
# Exit codes: 0 = reproducible, 1 = not_reproducible, ftbfs or a failure with no verdict, 2 = invalid parameters or library unavailable, 130 = stopped.
set -euo pipefail

SCRIPT_VERSION="v0.5.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1)" || true
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "$(basename "$SCRIPT_PATH") ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
echo ""

WS_ENGINE="${WS_ENGINE:-${DOCKER_CMD:-}}"   # DOCKER_CMD kept as the old name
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

APP_ID="sparrow"
RESOLVED_COMMIT="unknown"
HELPER_IMAGE="localhost/sparrow-win-helper:0.4"
DOCKUR_IMAGE="docker.io/dockurr/windows@sha256:16fd7c39a3e48bb946d29c59dc6015942e5b900a1fa5d7e5552053bfc48ee2ea"
WIN_DIR="${WIN_DIR:-/var/lib/walletscrutiny-windows}"
VM_NAME=""
VM_PORT=""
BUILD_PID=""
SSH_NAME=""
OFFICIAL_SHA=""

# The fingerprint is the trust anchor.
SPARROW_KEY_FPR="D4D0D3202FC06849A257B38DE94618334C674B40"
SPARROW_KEY_URL="https://keybase.io/craigraw/pgp_keys.asc"
SPARROW_RELEASE_BASE="https://github.com/sparrowwallet/sparrow/releases/download"

# Upstream's JDK for 2.5.7: Temurin 25.0.5.1+2 (Adoptium API and the release .sha256.txt agree on the zip),
# installed per run; golden image untouched. JDK_UPSTREAM is the java-version string
# .github/workflows/package.yaml gives setup-java for it: a tag that asks for another, or whose value
# cannot be read, gets no verdict.
JDK_VERSION="25.0.5.1+2"
JDK_ZIP="OpenJDK25U-jdk_x64_windows_hotspot_25.0.5.1_2.zip"
JDK_ZIP_SHA256="849d380ab0a64d9098e7d3a2de28beb73841c3b255c8284f019ccd8748c5eb5b"
JDK_UPSTREAM="25.0.5+100000002.0.LTS"

APP_VERSION=""
APP_ARCH=""
APP_TYPE=""
WORK_DIR=""
BINARY_PATH=""
SKIP_SIG_VERIFY=false
BINARY_SOURCE="operator-supplied"
SIG_STATUS="not checked"
OFFICIAL_FILE=""
BUILT_FILE=""

is_windows_arch() {
  case "${1:-}" in
    x86_64-windows|win-x64|win64|windows) return 0 ;;
    *) return 1 ;;
  esac
}
build_helper() {
  ws_info "Building helper container..."
  ws_ctr build -t "${HELPER_IMAGE}" - << 'HEOF'
FROM docker.io/library/debian:bookworm-slim
RUN apt-get update -qq \
&& apt-get install -y --no-install-recommends curl ca-certificates gnupg unzip p7zip-full python3-minimal openssh-client \
&& rm -rf /var/lib/apt/lists/*
HEOF
}
helper_c() {
  ws_ctr run --rm -v "${WORK_DIR}:/work" -w /work \
    --entrypoint "$1" "${HELPER_IMAGE}" "${@:2}"
}
# Downloads run in the helper (host needs only the engine, KVM and the VM files).
helper_get() {
  helper_c curl -fsSL --retry 3 --max-time 1800 -o "/work/official/$2" "$1" < /dev/null \
    || ws_no_verdict "download failed: $1"
}
fetch_release_asset() { helper_get "${SPARROW_RELEASE_BASE}/${APP_VERSION}/$1" "$1"; }

# The fetched key is not trusted: VALIDSIG must carry SPARROW_KEY_FPR. Ephemeral keyring in WORK_DIR.
verify_official_signature() {
  local art="$1"
  if [[ "$SKIP_SIG_VERIFY" == true ]]; then
    SIG_STATUS="SKIPPED (--no-verify-signature)"
    ws_warn "Signature verification skipped."
    return 0
  fi

  local man="sparrow-${APP_VERSION}-manifest.txt" od="${WORK_DIR}/official" f
  ws_info "Verifying ${art} against the signed manifest..."
  for f in "$man" "${man}.asc"; do
    [[ -f "${od}/${f}" ]] || fetch_release_asset "$f"
  done
  helper_get "$SPARROW_KEY_URL" signing-key.asc

  helper_c bash -c "
    export GNUPGHOME=/work/gnupg
    mkdir -p \"\$GNUPGHOME\" && chmod 700 \"\$GNUPGHOME\"
    gpg --batch --no-tty -q --import /work/official/signing-key.asc
    gpg --batch --no-tty --status-fd 1 --verify \
      '/work/official/${man}.asc' '/work/official/${man}'
  " > "${WORK_DIR}/logs/gpg-verify.txt" 2>&1 || true

  if ! grep -q "VALIDSIG ${SPARROW_KEY_FPR}" "${WORK_DIR}/logs/gpg-verify.txt"; then
    SIG_STATUS="FAILED (manifest not signed by pinned key)"
    sed -n '1,20p' "${WORK_DIR}/logs/gpg-verify.txt" >&2
    ws_no_verdict "Manifest signature check FAILED for ${man}"
  fi
  ws_info "  manifest signed by pin ${SPARROW_KEY_FPR}"

  local want got
  want=$(awk -v n="*${art}" '$2 == n {print $1; exit}' "${od}/${man}")
  [[ -n "$want" ]] || { SIG_STATUS="FAILED (${art} absent from manifest)"
    ws_no_verdict "${art} has no entry in ${man}"; }
  got=$(ws_sha256 "${od}/${art}")
  if [[ "$want" != "$got" ]]; then
    SIG_STATUS="FAILED (sha256 vs signed manifest)"
    ws_no_verdict "${art} sha256 ${got} != manifest ${want}"
  fi
  SIG_STATUS="VERIFIED (pinned key; sha256 matches)"
  ws_info "  sha256 matches manifest entry"
}

# Every file goes to $4; the terminal shows at most 5 differences.
compare_extracted() {
  local listing="$1" oroot="$2" broot="$3" out="$4" rel oh bh
  CMP_TOTAL=$(wc -l < "$listing" | tr -d ' '); CMP_OK=0; CMP_BAD=0
  while IFS= read -r rel; do
    rel="${rel#./}"; oh="(missing)"; bh="(missing)"
    [[ ! -f "${oroot}/${rel}" ]] || oh=$(ws_sha256 "${oroot}/${rel}")
    [[ ! -f "${broot}/${rel}" ]] || bh=$(ws_sha256 "${broot}/${rel}")
    if [[ "$oh" == "$bh" ]]; then CMP_OK=$((CMP_OK + 1)); echo "MATCH  ${rel} ${oh}"
    else CMP_BAD=$((CMP_BAD + 1)); echo "DIFFER ${rel} official ${oh} built ${bh}"; fi
  done < "$listing" > "$out"
  grep -m5 '^DIFFER' "$out" | sed 's/^/  /' || true
  [[ "$CMP_BAD" -le 5 ]] || echo "  ... and $((CMP_BAD - 5)) more difference(s)"
  echo "  Every file: ${out}"
}

# Normalized MSI comparator: five allowlisted classes, each removal printed by name; malformed input = error.
write_comparator() {
  cat > "${WORK_DIR}/msicmp.py" << 'MSICMP_END'
#!/usr/bin/env python3
"""Compare two MSIs: streams, decoded tables, OLE container. Exit 0 same, 1 differ, 2 error."""
import sys, os, struct, re
from collections import Counter

NORM, DIFF = [], []
def norm(m): NORM.append(m)
def diff(m): DIFF.append(m)
class Bad(Exception):
  """Malformed input; never a verdict."""

def rd(d, n):
  p = os.path.join(d, n)
  if not os.path.exists(p): return None
  with open(p, 'rb') as f: return f.read()

# -- cabinet
def cab_normalized(b, who):
  """Cabinet copy with only per-file date/time zeroed."""
  if len(b) < 36 or b[:4] != b'MSCF':
    raise Bad(f'{who}: not a cabinet')
  (_, r1, cbCab, r2, coffFiles, r3, vmin, vmaj,
  cFolders, cFiles, flags, setID, iCab) = struct.unpack_from('<4sIIIIIBBHHHHH', b, 0)
  if flags & 0x0004:
    raise Bad(f'{who}: cabinet reserve fields (flags=0x{flags:04x}) unsupported')
  if flags & 0x0003:
    raise Bad(f'{who}: multi-cabinet set (flags=0x{flags:04x}) unsupported')
  if cbCab != len(b):
    raise Bad(f'{who}: header size {cbCab} != actual {len(b)}')
  if coffFiles >= len(b):
    raise Bad(f'{who}: coffFiles {coffFiles} out of bounds')
  out = bytearray(b)
  o, names = coffFiles, []
  for i in range(cFiles):
    if o + 16 > len(b):
      raise Bad(f'{who}: CFFILE {i} truncated')
    z = b.find(b'\0', o + 16)
    if z < 0:
      raise Bad(f'{who}: CFFILE {i} name unterminated')
    names.append(b[o+16:z])
    # CFFILE: cbFile(4) uoffFolderStart(4) iFolder(2) date(2) time(2) attribs(2)
    out[o+10:o+14] = b'\0\0\0\0'      # date and time only; attribs left intact
    o = z + 1
  return bytes(out), cFiles, names

def compare_cabinet(x, y):
  nx, cx, names_x = cab_normalized(x, 'official cabinet')
  ny, cy, names_y = cab_normalized(y, 'built cabinet')
  if cx != cy:
    diff(f'cabinet file count differs: {cx} vs {cy}'); return
  if names_x != names_y:
    diff('cabinet entry names or their order differ'); return
  if nx == ny:
    norm(f'cabinet per-file date/time fields ({cx} entries); all other cabinet bytes identical')
  else:
    n = sum(1 for a, b in zip(nx, ny) if a != b) + abs(len(nx) - len(ny))
    diff(f'cabinet differs in {n} byte(s) beyond the per-file date/time fields')

# -- summary information
PID_REVNUMBER, PID_CREATE_DTM, PID_LASTSAVE_DTM = 9, 12, 13
VT_LPSTR, VT_FILETIME = 30, 64

def summary_normalized(b, who):
  """Copy with only the PackageCode GUID and two FILETIME payloads zeroed."""
  if len(b) < 48: raise Bad(f'{who}: summary stream too short')
  bo, fmt, osv, clsid, nsets = struct.unpack_from('<HHI16sI', b, 0)
  if bo != 0xFFFE: raise Bad(f'{who}: bad property-set byte order 0x{bo:04x}')
  if nsets != 1:
    raise Bad(f'{who}: {nsets} property sets; exactly one supported')
  if 28 + 20 > len(b): raise Bad(f'{who}: section table out of bounds')
  fmtid, off = struct.unpack_from('<16sI', b, 28)
  if off + 8 > len(b): raise Bad(f'{who}: section offset out of bounds')
  cb, cprop = struct.unpack_from('<II', b, off)
  if cb < 8 or off + cb > len(b): raise Bad(f'{who}: section length out of bounds')
  out, blanked, seen = bytearray(b), [], set()
  for i in range(cprop):
    po = off + 8 + i * 8
    if po + 8 > off + cb: raise Bad(f'{who}: property index {i} out of bounds')
    pid, poff = struct.unpack_from('<II', b, po)
    if pid in seen: raise Bad(f'{who}: duplicate property id {pid}')
    seen.add(pid)
    a = off + poff
    if a + 4 > off + cb: raise Bad(f'{who}: property {pid} value out of bounds')
    vt = struct.unpack_from('<I', b, a)[0]
    if pid == PID_REVNUMBER:
      if vt != VT_LPSTR: raise Bad(f'{who}: PID_REVNUMBER type {vt}, expected VT_LPSTR')
      n = struct.unpack_from('<I', b, a + 4)[0]
      if a + 8 + n > off + cb: raise Bad(f'{who}: PackageCode string out of bounds')
      m = re.search(rb'\{[0-9A-Fa-f\-]{36}\}', b[a + 8:a + 8 + n])
      if not m: raise Bad(f'{who}: PID_REVNUMBER holds no GUID')
      s = a + 8 + m.start()
      out[s:s + 38] = b'\0' * 38
      blanked.append(('PackageCode (PID_REVNUMBER)', m.group().decode()))
    elif pid in (PID_CREATE_DTM, PID_LASTSAVE_DTM):
      if vt != VT_FILETIME: raise Bad(f'{who}: property {pid} type {vt}, expected VT_FILETIME')
      if a + 12 > off + cb: raise Bad(f'{who}: FILETIME {pid} out of bounds')
      out[a + 4:a + 12] = b'\0' * 8      # exactly the 8-byte FILETIME payload
      blanked.append((f'summary timestamp property {pid}', None))
  return bytes(out), blanked

def compare_summary(x, y):
  nx, bx = summary_normalized(x, 'official summary')
  ny, by = summary_normalized(y, 'built summary')
  if [k for k, _ in bx] != [k for k, _ in by]:
    diff('summary-information: different set of normalizable properties'); return
  if nx == ny:
    for (label, val), (_, val2) in zip(bx, by):
      norm(f'{label} {val} vs {val2}' if val else label)
  else:
    n = sum(1 for a, b in zip(nx, ny) if a != b) + abs(len(nx) - len(ny))
    diff(f'summary-information differs in {n} byte(s) outside the PackageCode GUID '
      f'and the two FILETIME payloads')

# -- string pool
def pool(d, who):
  sp, sd = rd(d, '!_StringPool'), rd(d, '!_StringData')
  if sp is None or sd is None: raise Bad(f'{who}: string pool or data stream missing')
  if len(sp) % 4: raise Bad(f'{who}: string pool length {len(sp)} not a multiple of 4')
  hdr = struct.unpack_from('<I', sp, 0)[0]
  width = 3 if hdr & 0x80000000 else 2
  codepage = hdr & 0x7FFFFFFF
  strings, refs, o, i, n = [b''], [0], 0, 1, len(sp) // 4
  while i < n:
    z, r = struct.unpack_from('<HH', sp, i * 4)
    if z == 0 and r:
      i += 1
      if i >= n: raise Bad(f'{who}: truncated long-string entry')
      z2, r2 = struct.unpack_from('<HH', sp, i * 4); z, r = z2 | (r << 16), r2
    if o + z > len(sd): raise Bad(f'{who}: string {i} runs past the string data')
    strings.append(sd[o:o + z]); refs.append(r); o += z; i += 1
  if o != len(sd):
    raise Bad(f'{who}: {len(sd) - o} unreferenced byte(s) at the end of the string data')
  return strings, refs, width, codepage

def compare_pools(a, b, raw_differs):
  """Multiset of (string, own refcount); summing per string would hide redistribution."""
  sa, ra, wa, ca = a; sb, rb, wb, cb = b
  bad = False
  if ca != cb: diff(f'string pool codepage differs: {ca} vs {cb}'); bad = True
  if wa != wb: diff(f'string reference width differs: {wa} vs {wb}'); bad = True
  if len(sa) != len(sb):
    diff(f'string pool entry count differs: {len(sa)-1} vs {len(sb)-1}'); bad = True
  ea, eb = Counter(zip(sa[1:], ra[1:])), Counter(zip(sb[1:], rb[1:]))
  if ea != eb:
    d = (ea - eb) + (eb - ea)
    diff(f'string pool entries/refcounts differ in {sum(d.values())}, e.g. {sorted(d)[:3]!r}')
    bad = True
  if not bad and raw_differs:
    norm('string pool storage order (same entries, same individual reference counts)')

# -- tables
def catalog(d, p, who):
  """!_Tables: one string reference per table name."""
  raw, w = rd(d, '!_Tables'), p[2]
  if raw is None or len(raw) % w: raise Bad(f'{who}: !_Tables missing or malformed')
  ids = [int.from_bytes(raw[i:i + w], 'little') for i in range(0, len(raw), w)]
  if not all(0 < i < len(p[0]) for i in ids): raise Bad(f'{who}: !_Tables string out of range')
  return [p[0][i] for i in ids]

def schema(d, strings, who):
  raw = rd(d, '!_Columns')
  if raw is None: raise Bad(f'{who}: !_Columns missing')
  if len(raw) % 8: raise Bad(f'{who}: !_Columns length {len(raw)} not a multiple of 8')
  n = len(raw) // 8
  g = lambda c, i: struct.unpack_from('<H', raw, c * n * 2 + i * 2)[0]
  sc = {}
  for i in range(n):
    ti, ni = g(0, i), g(2, i)
    if ti >= len(strings) or ni >= len(strings):
      raise Bad(f'{who}: !_Columns row {i} references a string out of range')
    tn = strings[ti]
    # the table name becomes a filesystem path; require a strict ASCII identifier
    if not tn or not re.fullmatch(rb'[A-Za-z0-9_.]+', tn):
      raise Bad(f'{who}: table identifier {tn!r} not a strict ASCII identifier')
    sc.setdefault(tn, []).append((g(1, i) - 0x8000, strings[ni], g(3, i) - 0x8000))
  for t in sc: sc[t].sort()
  return sc

def decode(d, tname, cols, strings, width, who):
  """tname is the table's name as a str; the stream is '!' + that name."""
  raw = rd(d, '!' + tname)
  if raw is None: return None
  w = [width if c[2] & 0x800 else (2 if (c[2] & 0xff) == 2 else 4) for c in cols]
  rs = sum(w)
  if rs == 0: raise Bad(f'{who}: table {tname!r} has zero row size')
  if len(raw) % rs:
    raise Bad(f'{who}: table {tname!r} length {len(raw)} not a multiple of row size {rs}')
  m, base, colvals = len(raw) // rs, 0, []
  for c, x in zip(cols, w):
    vals = []
    for k in range(m):
      o = base + k * x
      q = (struct.unpack_from('<H', raw, o)[0] if x == 2 else
        (raw[o] | raw[o+1] << 8 | raw[o+2] << 16) if x == 3 else
        struct.unpack_from('<I', raw, o)[0])
      if q == 0: vals.append(None)
      elif c[2] & 0x800:
        if q >= len(strings): raise Bad(f'{who}: {tname!r} string index {q} out of range')
        vals.append(strings[q])          # raw bytes, never decoded
      else: vals.append(q - 0x8000 if x == 2 else q ^ 0x80000000)
    colvals.append(vals); base += m * x
  return [tuple(colvals[c][k] for c in range(len(cols))) for k in range(m)]

# -- container
FREE = 0xFFFFFFFF

# CFBF v4 pads the header to a whole sector: sector 0 starts at ss, not 512.
def _hdr(ss): return max(ss, 512)

def _fat(b, ss):
  per, nf, h = ss // 4, struct.unpack_from('<I', b, 44)[0], _hdr(ss)
  d = list(struct.unpack_from('<109I', b, 76))
  s, n = struct.unpack_from('<I', b, 68)[0], struct.unpack_from('<I', b, 72)[0]
  for _ in range(n):
    if s >= 0xFFFFFFFA: break
    o = h + s * ss
    d += list(struct.unpack_from('<%dI' % (per - 1), b, o))
    s = struct.unpack_from('<I', b, o + ss - 4)[0]
  f = []
  for x in d[:nf]:
    if x < 0xFFFFFFFA: f += list(struct.unpack_from('<%dI' % per, b, h + x * ss))
  return f

def ole_map(path, who):
  """(total, ss, nsec, tail, non-empty free, dated dir entries, partial): what extraction hides."""
  b = open(path, 'rb').read()
  if b[:8] != b'\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1': raise Bad(f'{who}: not a compound file')
  ss = 1 << struct.unpack_from('<H', b, 30)[0]
  if ss not in (512, 4096): raise Bad(f'{who}: unsupported sector size {ss}')
  h, f = _hdr(ss), _fat(b, ss)
  nsec, tail = divmod(len(b) - h, ss)
  # jpackage's MSI ends mid-sector (signtool pads); an end-of-chain partial sector is stream content.
  part = 0
  if tail and nsec < len(f) and f[nsec] == 0xFFFFFFFE:
    nsec, tail, part = nsec + 1, 0, tail
  nzfree = sum(1 for i in range(min(nsec, len(f)))
        if f[i] == FREE and any(b[h + i * ss:h + (i + 1) * ss]))
  dt, seen, s = 0, set(), struct.unpack_from('<I', b, 48)[0]
  while s < 0xFFFFFFFA:
    if s in seen or s >= len(f): raise Bad(f'{who}: bad directory chain')
    seen.add(s)
    for k in range(ss // 128):
      o = h + s * ss + k * 128
      if 4 <= struct.unpack_from('<H', b, o + 64)[0] <= 64 and b[o + 66] == 2 \
       and b[o + 100:o + 116] != b'\0' * 16: dt += 1
    s = f[s]
  return len(b), ss, nsec, tail, nzfree, dt, part

def compare_container(pa, pb):
  """Hiding places: past the final sector, unallocated sectors, dated directory entries."""
  ma, mb = ole_map(pa, 'official'), ole_map(pb, 'built')
  print('CONTAINER')
  for w, m in (('official', ma), ('built', mb)):
    print(f'  {w}: {m[0]} B = {_hdr(m[1])} hdr + {m[2]} x {m[1]} sectors + {m[3]} tail; '
       f'{m[4]} non-empty free sector(s); {m[5]} dated directory entries'
       + (f'; final sector partial ({m[6]} B written)' if m[6] else ''))
  if ma[1] != mb[1]: diff(f'sector size differs: {ma[1]} vs {mb[1]}')
  if ma[3] or mb[3]: diff(f'bytes past the final sector: official {ma[3]}, built {mb[3]}')
  if ma[4] or mb[4]: diff(f'unallocated sectors carry data: official {ma[4]}, built {mb[4]}')
  if ma[5] or mb[5]: diff(f'directory entries carry timestamps: official {ma[5]}, built {mb[5]}')
  pad = (mb[1] - mb[6]) % mb[1] - (ma[1] - ma[6]) % ma[1]
  print(f'  size difference {ma[0] - mb[0]} B = {ma[0] - mb[0] - pad} B in whole sectors '
     f'(the publisher signature) + {pad} B final-sector padding')

# -- main
def run(A, B):
  fa, fb = set(os.listdir(A)), set(os.listdir(B))
  for f in sorted(fa ^ fb):
    if f == '[5]DigitalSignature':
      norm('Authenticode signature stream present on one side only')
    else:
      diff(f'stream present on one side only: {f}')

  pa, pb = pool(A, 'official'), pool(B, 'built')
  pool_raw_differs = (rd(A, '!_StringPool') != rd(B, '!_StringPool')
            or rd(A, '!_StringData') != rd(B, '!_StringData'))
  compare_pools(pa, pb, pool_raw_differs)
  sa, sb = schema(A, pa[0], 'official'), schema(B, pb[0], 'built')
  if set(sa) != set(sb):
    diff(f'table set differs: {sorted(set(sa) ^ set(sb))!r}')
  for t in sorted(set(sa) & set(sb)):
    if sa[t] != sb[t]:
      diff(f'schema differs for table {t.decode("ascii", "replace")}')
  ca, cb = catalog(A, pa, 'official'), catalog(B, pb, 'built')
  if Counter(ca) != Counter(cb): diff(f'table catalog (!_Tables) differs: {sorted(set(ca) ^ set(cb))!r}')
  elif ca != cb: norm('row storage order in table _Tables')
  for who, c, s in (('official', ca, sa), ('built', cb, sb)):
    if set(c) != set(s): diff(f'{who}: !_Tables and !_Columns list different tables')

  # every ! stream must be explicitly accounted for; nothing is skipped by pattern
  accounted = {'!_StringPool', '!_StringData', '!_Columns', '!_Tables'}
  for t in sorted(set(sa) & set(sb)):
    name = t.decode('ascii', 'replace')
    accounted.add('!' + name)
    ra = decode(A, name, sa[t], pa[0], pa[2], 'official')
    rb = decode(B, name, sb[t], pb[0], pb[2], 'built')
    if (ra is None) != (rb is None):
      diff(f'table {name} present on one side only'); continue
    if ra is None: continue
    if Counter(ra) != Counter(rb):
      keyed = ''
      if len(ra) == len(rb) and sa[t]:
        ka = {r[0]: r for r in ra}; kb = {r[0]: r for r in rb}
        if len(ka) == len(ra) and set(ka) == set(kb):
          c = Counter()
          for k in ka:
            for i, cn in enumerate(sa[t]):
              if ka[k][i] != kb[k][i]: c[cn[1].decode('ascii', 'replace')] += 1
          if c: keyed = ' in ' + ', '.join(f'{k}({v})' for k, v in c.items())
      diff(f'TABLE {name} rows differ{keyed}')
    elif ra != rb:
      norm(f'row storage order in table {name}')

  for f in sorted(fa & fb):
    if f in accounted: continue
    x, y = rd(A, f), rd(B, f)
    if x == y: continue
    if f == '[5]SummaryInformation': compare_summary(x, y)
    elif f == 'Data.cab': compare_cabinet(x, y)
    elif f.startswith('!'): diff(f'undecoded database stream differs: {f}')
    else: diff(f'stream differs: {f}')

  unseen = sorted(f for f in (fa & fb) if f.startswith('!') and f not in accounted)
  if unseen: diff(f'database streams not covered by the schema: {unseen}')

if __name__ == '__main__':
  if len(sys.argv) not in (3, 5):
    print('usage: msicmp.py <official-extract> <built-extract> [official.msi built.msi]', file=sys.stderr)
    sys.exit(2)
  try:
    run(sys.argv[1], sys.argv[2])
    if len(sys.argv) == 5: compare_container(sys.argv[3], sys.argv[4])
  except Bad as e:
    print(f'COMPARATOR ERROR: {e}', file=sys.stderr); sys.exit(2)
  except Exception as e:
    print(f'COMPARATOR ERROR: {type(e).__name__}: {e}', file=sys.stderr); sys.exit(2)
  print('NORMALIZED AWAY (allowlist: Authenticode signature, PackageCode, build')
  print('timestamps, table row order, string-pool storage order).')
  for m in NORM: print('  ~ ' + m)
  if not NORM: print('  (nothing)')
  print('DIFFERENCES:' if DIFF else 'DIFFERENCES: none')
  for m in DIFF: print('  ! ' + m)
  print()
  print('SCOPE: named streams, decoded tables, and the container map above. Container')
  print('metadata sectors (header, FAT/DIFAT, directory) are structural, derived from')
  print('the layout rather than authored, and are not compared byte-for-byte.')
  sys.exit(1 if DIFF else 0)
MSICMP_END
}

# True when the engine runs rootless (container UID 0 = invoking user); asks the engine, not its name.
is_rootless() {
  local r=""
  case "$WS_ENGINE" in
    podman) r="$(ws_ctr info --format '{{.Host.Security.Rootless}}' 2>/dev/null || true)" ;;
    docker) if ws_ctr info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless
        then r="true"; else r="false"; fi ;;
  esac
  [[ "$r" == "true" ]]
}

# SSH into the VM via the helper container (host network, 127.0.0.1-only port; this run's 0600 key).
vm_ssh() {
  ws_ctr run --rm -i ${VM_SSH_NAME:+--name "$VM_SSH_NAME"} --network host -v "${WORK_DIR}/vm/key:/key:ro" --entrypoint ssh \
    "${HELPER_IMAGE}" -i /key -p "$VM_PORT" -o BatchMode=yes -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    Docker@127.0.0.1 "$@"
}

# Missing KVM, golden image or key: environment problem, no verdict.
check_vm_prereqs() {
  local g="${WIN_DIR}/golden-2022" f ends
  [[ -r /dev/kvm && -w /dev/kvm ]] || ws_no_verdict "/dev/kvm is not usable by $(id -un) (kvm group?)"
  for f in storage/data.qcow2 storage/windows.boot storage2/data2.qcow2; do
    [[ -r "${g}/${f}" ]] || ws_no_verdict "Golden image file missing: ${g}/${f} (see GitLab #984)"
  done
  [[ -r "${WIN_DIR}/vm-key/ws-windows-vm" ]] || ws_no_verdict "VM key not readable: ${WIN_DIR}/vm-key/ws-windows-vm"
  ends=$(sed -n 's/.*evaluation ends ~\([0-9-]*\).*/\1/p' "${g}/GOLDEN-INFO.txt" 2>/dev/null | head -1)
  [[ -z "$ends" || ! "$(date -u +%F)" > "$ends" ]] || ws_no_verdict "Golden image evaluation ended ${ends}; rebuild it"
  ws_info "Golden image: ${g} (evaluation ends ${ends:-unknown})"
}

# Throw-away VM: qcow2 overlays in the workspace over the read-only golden disks (same mount paths).
start_vm() {
  local g="${WIN_DIR}/golden-2022" vm="${WORK_DIR}/vm" i u=() x=()
  mkdir -p "${vm}/storage" "${vm}/storage2"
  install -m 600 "${WIN_DIR}/vm-key/ws-windows-vm" "${vm}/key"
  cp "${g}"/storage/windows.* "${vm}/storage/" && chmod u+w "${vm}"/storage/windows.*
  is_rootless || u=(--user "$(id -u):$(id -g)")
  [[ "$WS_ENGINE" != podman ]] || x=(--group-add keep-groups)
  local mounts=(-v "${g}/storage:/golden:ro" -v "${g}/storage2:/golden2:ro")
  ws_ctr run --rm "${u[@]}" "${mounts[@]}" -v "${vm}:/w" --entrypoint sh "$DOCKUR_IMAGE" -c \
    'qemu-img create -q -f qcow2 -b /golden/data.qcow2 -F qcow2 /w/storage/data.qcow2 &&
    qemu-img create -q -f qcow2 -b /golden2/data2.qcow2 -F qcow2 /w/storage2/data2.qcow2' \
    || ws_no_verdict "Could not create the per-run VM disks"

  VM_NAME="ws-sparrow-${WS_RUN_ID}"
  ws_ctr run -d --name "$VM_NAME" "${x[@]}" "${mounts[@]}" \
    -e VERSION=2022 -e RAM_SIZE=8G -e CPU_CORES=4 -e DISK_SIZE=64G -e DISK2_SIZE=32G -e DISK_FMT=qcow2 \
    -v "${vm}/storage:/storage" -v "${vm}/storage2:/storage2" -p 127.0.0.1::22 \
    --device /dev/kvm --device /dev/net/tun --cap-add NET_ADMIN "$DOCKUR_IMAGE" >/dev/null \
    || ws_no_verdict "Could not start the Windows VM container"
  VM_PORT=$(ws_ctr port "$VM_NAME" 22/tcp | head -1 | sed 's/.*://')
  [[ "$VM_PORT" =~ ^[0-9]+$ ]] || ws_no_verdict "No SSH port published for ${VM_NAME}"
  ws_info "VM ${VM_NAME} booting; SSH on 127.0.0.1:${VM_PORT}"
  for i in $(seq 1 60); do
    if vm_ssh 'type C:\OEM\done.txt' 2>/dev/null | grep -q done; then
      ws_info "Windows ready (attempt ${i})"; return 0
    fi
    ws_ctr ps -q --filter "name=${VM_NAME}" | grep -q . || ws_no_verdict "The VM container exited during boot"
    sleep 10
  done
  ws_no_verdict "Windows VM did not answer over SSH within 10 minutes"
}

# Release workflow in D:\a\sparrow\sparrow: clone, pinned JDK, Gradle from services.gradle.org, jpackage,
# packageZipDistribution. NO-VERDICT lines, a stop with no Gradle BUILD FAILED, or a Gradle failure that is
# not a compiler/resource diagnostic (ws_gradle_failure_kind): no verdict, no YAML.
build_in_vm() {
  local log="${WORK_DIR}/logs/vm-build.log" c kind
  ws_info "Building Sparrow ${APP_VERSION} inside the VM (log: logs/vm-build.log)..."
  SSH_NAME="ws-sparrow-ssh-${WS_RUN_ID}"; ws_track_container "$SSH_NAME"
  local jdk_url="https://github.com/adoptium/temurin25-binaries/releases/download/jdk-${JDK_VERSION/+/%2B}/${JDK_ZIP}"
  # In the background so INT/TERM run the trap now (it removes the VM); the log, not the ERR trap, judges it.
  { sed -e "s/@VER@/${APP_VERSION}/g" -e "s|@JDKURL@|${jdk_url}|" -e "s/@JDKSHA@/${JDK_ZIP_SHA256}/" \
    -e "s/@JDKVER@/${JDK_VERSION}/g" -e "s/@JDKUP@/${JDK_UPSTREAM}/g" << 'PSEOF' | VM_SSH_NAME="$SSH_NAME" vm_ssh 'powershell -NoProfile -Command -' 2>&1 | tee "$log" || true; } &
$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'
cmd /c "mkdir D:\a\sparrow 2>nul & git clone -q --depth 1 --branch @VER@ --recurse-submodules --shallow-submodules https://github.com/sparrowwallet/sparrow D:\a\sparrow\sparrow 2>&1"
if ($LASTEXITCODE) { 'NO-VERDICT: clone failed'; exit 1 }
Set-Location D:\a\sparrow\sparrow
'COMMIT=' + (git rev-parse HEAD)
$up=[regex]::Match((Get-Content .github\workflows\package.yaml -Raw),"java-version:\s*'([^']+)'").Groups[1].Value
'Upstream workflow JDK: ' + $up + '; this script: @JDKVER@'
if (-not $up) { 'NO-VERDICT: JDK_UNREAD: no java-version in .github/workflows/package.yaml'; exit 1 }
if ($up -cne '@JDKUP@') { 'NO-VERDICT: JDK_MISMATCH: upstream @VER@ asks setup-java for ' + $up + ', this script pins @JDKUP@'; exit 1 }
New-Item -ItemType Directory -Force C:\dl,C:\jdk | Out-Null
curl.exe -sSfL -o C:\dl\jdk.zip '@JDKURL@'
if ($LASTEXITCODE) { 'NO-VERDICT: JDK download failed'; exit 1 }
if ((Get-FileHash C:\dl\jdk.zip -Algorithm SHA256).Hash -ne '@JDKSHA@'.ToUpper()) { 'NO-VERDICT: JDK zip sha256 mismatch'; exit 1 }
'JDK zip sha256 OK'
Expand-Archive C:\dl\jdk.zip C:\jdk -Force
$env:JAVA_HOME='C:\jdk\jdk-@JDKVER@'; $env:Path=$env:JAVA_HOME + '\bin;' + $env:Path
$jv=(cmd /c "java -version 2>&1" | Select-Object -First 1)
'JDK: ' + $jv
if ($jv -notmatch ('"' + [regex]::Escape('@JDKVER@'.Split('+')[0]) + '"')) { 'NO-VERDICT: java on PATH is not @JDKVER@'; exit 1 }
$props='gradle/wrapper/gradle-wrapper.properties'
$c=Get-Content $props -Raw
$v=[regex]::Match($c,'gradle-(\d+\.\d+(?:\.\d+)?)-bin').Groups[1].Value
$c=[regex]::Replace($c,'distributionUrl=.*',"distributionUrl=https\://services.gradle.org/distributions/gradle-$v-bin.zip")
Set-Content $props $c -NoNewline
Write-Host "Patched to gradle-$v-bin.zip"
cmd /c "gradlew.bat -v 2>&1 && gradlew.bat --no-daemon jpackage 2>&1 && gradlew.bat --no-daemon packageZipDistribution 2>&1"
if ($LASTEXITCODE) { throw 'build failed' }
Get-ChildItem build\jpackage\*.msi,build\jpackage\*.zip | ForEach-Object { 'HASH ' + (Get-FileHash $_ -Algorithm SHA256).Hash.ToLower() + ' ' + $_.Name }
'BUILD-OK'

PSEOF
  BUILD_PID=$!
  wait "$BUILD_PID" || true
  BUILD_PID=""
  tr -d '\r' < "$log" > "${log}.tmp" && mv "${log}.tmp" "$log"
  ! grep -q '^NO-VERDICT' "$log" || ws_no_verdict "$(grep -m1 '^NO-VERDICT' "$log")"
  c=$(sed -n 's/^COMMIT=//p' "$log" | head -1)
  [[ ! "$c" =~ ^[0-9a-f]{40}$ ]] || RESOLVED_COMMIT="$c"
  if grep -q 'BUILD FAILED' "$log" || ! grep -qx 'BUILD-OK' "$log"; then
    grep -q 'BUILD FAILED' "$log" || ws_no_verdict "Stopped before a verdict (no Gradle BUILD FAILED); see logs/vm-build.log"
    kind="$(ws_gradle_failure_kind "$log")"
    [[ "$kind" == source ]] || ws_no_verdict "Gradle failed inside the VM (${kind}), not on a compiler or resource error; see logs/vm-build.log"
    ftbfs_die "Gradle build failed inside the VM on a compiler or resource error; see logs/vm-build.log"
  fi
}

# Copies one artifact out of the VM; a hash mismatch is a tool error.
fetch_from_vm() {
  local name="$1" dest="$2" want got ps
  want=$(awk -v n="$name" '$1 == "HASH" && $3 == n {print $2}' "${WORK_DIR}/logs/vm-build.log")
  ps=$(printf '$s=[IO.File]::OpenRead(%sD:\\a\\sparrow\\sparrow\\build\\jpackage\\%s%s); $o=[Console]::OpenStandardOutput(); $s.CopyTo($o); $o.Flush()' "'" "$name" "'")
  vm_ssh "powershell -NoProfile -Command $ps" > "$dest" || ws_no_verdict "Could not copy ${name} out of the VM"
  got=$(ws_sha256 "$dest")
  [[ -n "$want" && "$got" == "$want" ]] || ws_no_verdict "${name} copied out of the VM is corrupt (${got} vs ${want:-none})"
  ws_info "${name} copied out of the VM; sha256 matches Windows' own hash"
}

# Run first by ws_on_exit: stop the build, remove the VM, hand the workspace back, delete the per-run
# disks and key copy.
# The disks stay if the VM may still be running on them.
ws_cleanup_hook() {
  local i vm_gone=1 ids rc
  [[ -z "$SSH_NAME" ]] || ws_ctr rm -f "$SSH_NAME" >/dev/null 2>&1 || true
  if [[ -n "$BUILD_PID" ]]; then
    kill "$BUILD_PID" 2>/dev/null || true
    for i in $(seq 1 15); do kill -0 "$BUILD_PID" 2>/dev/null || break; sleep 1; done
    kill -0 "$BUILD_PID" 2>/dev/null || wait "$BUILD_PID" 2>/dev/null || true
  fi
  # Only a successful, empty listing proves the VM is gone; a failed query keeps the disks.
  if [[ -n "$VM_NAME" ]]; then
    ws_ctr rm -f "$VM_NAME" >/dev/null 2>&1 || true
    rc=0; ids="$(ws_ctr ps -aq --filter "name=^${VM_NAME}\$" 2>/dev/null)" || rc=$?
    [[ "$rc" == 0 && -z "$ids" ]] || vm_gone=0
  fi
  [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] || return 0
  ws_hand_back
  if [[ "$vm_gone" == 1 ]]; then rm -rf "${WORK_DIR}/vm" 2>/dev/null || ws_warn "Could not delete ${WORK_DIR}/vm"
  else ws_warn "Container ${VM_NAME} not removed; kept ${WORK_DIR}/vm. Remove both by hand."; fi
}

# ftbfs keeps the verified official hash (YAML hashes + appHash) so ABS can file it.
ftbfs_die() {
  ws_error "$1"
  [[ "$OFFICIAL_SHA" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "No verified official hash for the ftbfs result"
  ws_write_yaml ftbfs "$1 Tag ${APP_VERSION}, commit ${RESOLVED_COMMIT}." "$OFFICIAL_SHA"
  ws_results_block "$APP_ID" N/A "$APP_VERSION" N/A ftbfs "${OFFICIAL_SHA:-N/A}" "$RESOLVED_COMMIT" \
    "Sparrow-${APP_VERSION}.${APP_TYPE} - ${APP_ARCH} - not built (ftbfs)"$'\n'"manifest signature: ${SIG_STATUS}"
  exit "$WS_EXIT_FAIL"
}

build_and_verify_windows() {
  ws_workspace sparrowwindows "$APP_VERSION" "$APP_TYPE"
  WORK_DIR="$WS_WORKDIR"
  local log_dir="${WORK_DIR}/logs" official_dir="${WORK_DIR}/official" built_dir="${WORK_DIR}/built"
  mkdir -p "$log_dir" "$official_dir" "$built_dir"
  cd "$WORK_DIR"

  echo "======================================================"
  echo "Sparrow Desktop v${APP_VERSION} — Windows ${APP_TYPE^^} Verification"
  echo "======================================================"
  echo ""

  ws_ctr image inspect "${HELPER_IMAGE}" >/dev/null 2>&1 || build_helper
  # Use the image ID from here on: another run re-tagging the name can't swap it mid-run.
  HELPER_IMAGE="$(ws_ctr image inspect --format '{{.Id}}' "$HELPER_IMAGE")" || ws_no_verdict "Helper image not found"
  WS_CHOWN_IMAGE="$HELPER_IMAGE"
  write_comparator

  local oname="Sparrow-${APP_VERSION}.${APP_TYPE}"
  local otgt="${official_dir}/${oname}"
  if [[ -n "$BINARY_PATH" ]]; then
    ws_info "Using provided ${APP_TYPE^^}: $(basename "$BINARY_PATH")"
    cp "$BINARY_PATH" "$otgt"
  else
    ws_info "Downloading ${oname}..."
    fetch_release_asset "$oname"
    BINARY_SOURCE="downloaded from sparrowwallet/sparrow releases"
    ws_info "Downloaded $(ws_sha256 "$otgt")"
  fi
  verify_official_signature "$oname"
  OFFICIAL_SHA="$(ws_sha256 "$otgt")"

  ws_info "JDK: Temurin ${JDK_VERSION}, downloaded into the VM and sha256-checked (${JDK_ZIP_SHA256})"
  start_vm
  build_in_vm
  local built_type_dir="${built_dir}/${APP_TYPE}"
  mkdir -p "$built_type_dir"
  fetch_from_vm "$oname" "${built_type_dir}/${oname}"
  ws_ctr rm -f "$VM_NAME" >/dev/null 2>&1 && VM_NAME=""
  BUILT_FILE="${built_type_dir}/${oname}"
  OFFICIAL_FILE="$otgt"

  echo ""
  local msi_match=0 whole_match=0 ozs bzs
  ozs=$(ws_sha256 "$otgt")
  bzs=$(ws_sha256 "$BUILT_FILE")
  ws_info "${APP_TYPE^^} official SHA256: ${ozs}"
  ws_info "${APP_TYPE^^} built    SHA256: ${bzs}"
  [[ "$ozs" != "$bzs" ]] || whole_match=1

  if [[ "$APP_TYPE" == "zip" ]]; then
    ws_section "ZIP Comparison"
    local official_zip_extract="${WORK_DIR}/official-zip-extracted"
    local built_zip_extract="${WORK_DIR}/built-zip-extracted"
    mkdir -p "$official_zip_extract" "$built_zip_extract"
    helper_c unzip -q "official/${oname}" -d official-zip-extracted || ws_no_verdict "Could not unzip the official ZIP"
    helper_c unzip -q "built/zip/${oname}" -d built-zip-extracted || ws_no_verdict "Could not unzip the built ZIP"

    local zip_union="${WORK_DIR}/zip-union-files.txt"
    { (cd "$official_zip_extract" && find . -type f); (cd "$built_zip_extract" && find . -type f); } \
      | sort -u > "$zip_union"
    ws_info "$(wc -l < "$zip_union" | tr -d ' ') files to verify (union of both extractions)"
    echo ""
    compare_extracted "$zip_union" "$official_zip_extract" "$built_zip_extract" "${log_dir}/zip-comparison.txt"
    rm -f "$zip_union"
    ws_info "ZIP: ${CMP_OK}/${CMP_TOTAL} files verified"
    if [[ "$CMP_BAD" -eq 0 ]]; then ws_info "ZIP: ALL FILES MATCH"
    else ws_info "ZIP: MISMATCH — ${CMP_BAD} difference(s)"; fi

  elif [[ "$whole_match" -eq 1 ]]; then
    ws_section "MSI Comparison"
    msi_match=1
    ws_info "MSI: SHA256 MATCH - installers are byte-identical"
  else
    ws_section "MSI Comparison"
    ws_info "MSI: SHA256 differs; running normalized full-database comparison"
    local bn; bn=$(basename "$BUILT_FILE")
    ws_ctr run --rm -v "${WORK_DIR}:/work" "${HELPER_IMAGE}" bash -c "
      7z x -tCompound /work/official/${oname} -o/work/ex-official -y >/dev/null 2>&1 &&
      7z x -tCompound /work/built/msi/${bn} -o/work/ex-built -y >/dev/null 2>&1" \
      || ws_no_verdict "MSI extraction failed"
    [[ -n "$(ls -A "${WORK_DIR}/ex-official" 2>/dev/null)" && -n "$(ls -A "${WORK_DIR}/ex-built" 2>/dev/null)" ]] \
      || ws_no_verdict "MSI extraction produced no streams"

    echo ""
    local cmp_rc=0
    ws_ctr run --rm -v "${WORK_DIR}:/work" "${HELPER_IMAGE}" \
      python3 /work/msicmp.py /work/ex-official /work/ex-built \
       "/work/official/${oname}" "/work/built/msi/${bn}" \
      > "${log_dir}/msi-compare.txt" 2>&1 || cmp_rc=$?
    # At most 5 difference lines on the terminal; full output in logs/msi-compare.txt.
    awk -v logfile="${log_dir}/msi-compare.txt" '
      /^  ! / { d++; if (d > 5) next }
      { print }
      END { if (d > 5) printf "    ... and %d more difference line(s); full output: %s\n", d - 5, logfile }
    ' "${log_dir}/msi-compare.txt"
    echo ""
    if [[ "$cmp_rc" -eq 0 ]]; then
      msi_match=1
      ws_info "MSI: no differences beyond the allowlist in streams, tables or container."
    elif [[ "$cmp_rc" -eq 1 ]]; then
      ws_info "MSI: DIFFERENCES REMAIN after normalization (listed above)."
    else
      ws_no_verdict "MSI comparator failed (exit ${cmp_rc}); tool error"
    fi
  fi

  echo ""
  local verdict note
  if [[ "$whole_match" -eq 1 ]]; then
    verdict="reproducible"
    note="The two ${APP_TYPE^^} files are byte-identical."
  elif [[ "$APP_TYPE" == "msi" && "$msi_match" -eq 1 ]]; then
    verdict="reproducible"
    note="No differences beyond the allowlist (Authenticode signature, PackageCode, build timestamps, table row order, string-pool order); streams, tables, cabinet and container all accounted for. Not byte-identical: ours is unsigned."
  elif [[ "$APP_TYPE" == "msi" ]]; then
    verdict="not_reproducible"
    note="Differences remained after normalizing the allowlisted classes; listed in the recording."
  else
    verdict="not_reproducible"
    note="ZIP archives are not byte-identical; Sparrow disables file timestamps here, so byte equality is expected."
  fi
  ws_write_yaml "$verdict" "${note}
Built in a Windows Server 2022 VM (dockurr/windows ${DOCKUR_IMAGE##*@}) at D:\\a\\sparrow\\sparrow: tag ${APP_VERSION}, commit ${RESOLVED_COMMIT}, Temurin ${JDK_VERSION} (zip sha256 ${JDK_ZIP_SHA256}), gradlew jpackage + packageZipDistribution. Official ${oname}: ${BINARY_SOURCE}; manifest signature ${SIG_STATUS}.
artifact_identical=$([[ "$whole_match" -eq 1 ]] && echo true || echo false)" "$ozs"

  display_results "$oname" "$ozs" "$bzs"
}

display_results() {
  local oname="$1" ozs="$2" bzs="$3" verdict d m="0 (DOESN'T MATCH)"
  echo ""
  echo "======================================================"
  echo "RESULTS"
  echo "======================================================"
  cat "$WS_RESULTS_FILE"
  echo ""
  verdict="$(awk '/^verdict:/{print $2}' "$WS_RESULTS_FILE")"
  [[ "$ozs" != "$bzs" ]] || m="1 (MATCHES)"
  d="${oname} - ${APP_ARCH} - built ${bzs} - ${m}"$'\n\n'
  d+="Revision, tag (and its signature):"$'\n'"tag:            ${APP_VERSION}"$'\n'"commit:         ${RESOLVED_COMMIT}"$'\n\n'
  d+="Signature Summary:"$'\n'"official artifact: ${BINARY_SOURCE}"$'\n'"manifest signature: ${SIG_STATUS}"$'\n'
  d+="pinned key: ${SPARROW_KEY_FPR} (Craig Raw)"$'\n'"[WARNING] Tag and commit signatures not checked by this script"
  ws_results_block "$APP_ID" N/A "$APP_VERSION" N/A "$verdict" "$ozs" "$RESOLVED_COMMIT" "$d"
  echo "appHash = SHA-256 of the official ${APP_TYPE^^} as downloaded (or given with --binary); publish this one."
  echo "libHash = SHA-256 of the shared library this run loaded; never publish it as the app's hash."
  [[ "$APP_TYPE" != "msi" || "$ozs" == "$bzs" ]] || echo "Full MSI comparison: ${WORK_DIR}/logs/msi-compare.txt"
  local ex_official="${WORK_DIR}/official-zip-extracted" ex_built="${WORK_DIR}/built-zip-extracted"
  [[ "$APP_TYPE" != "msi" ]] || { ex_official="${WORK_DIR}/ex-official"; ex_built="${WORK_DIR}/ex-built"; }
  echo ""
  echo "Run a full"
  if [[ -d "$ex_official" && -d "$ex_built" ]]; then
    echo "diff --recursive $ex_official $ex_built"
    echo "meld $ex_official $ex_built"
    echo "or"
  fi
  echo "diffoscope \"$OFFICIAL_FILE\" \"$BUILT_FILE\""
  echo "for more details."
  echo "YAML: $WS_RESULTS_FILE"
  echo ""
  if [[ "$verdict" == "reproducible" ]]; then
    echo "✅ VERDICT: REPRODUCIBLE"
    exit "$WS_EXIT_OK"
  fi
  echo "❌ VERDICT: NOT REPRODUCIBLE"
  exit "$WS_EXIT_FAIL"
}

show_help() {
  cat << EOF
Usage: $(basename "$0") --version VERSION --arch x86_64-windows --type msi|zip [--binary FILE]
  --binary FILE      official installer; if omitted it is downloaded and --type is required.
                     Always checked against the signed release manifest first.
  --windows-dir DIR  golden image and VM key (default /var/lib/walletscrutiny-windows)
  --no-verify-signature  skip the manifest signature check (the YAML records it)
  Ignored: --apk --quiet --keep-container --no-cache. Unknown parameters warn and are ignored.
  The YAML goes next to this script; the per-run workspace goes in the current directory.
EOF
}

parse_arguments() {
  [[ $# -gt 0 ]] || { show_help; exit "$WS_EXIT_INVALID"; }
  while [[ $# -gt 0 ]]; do
    case $1 in
      --version) ws_require_value "$1" "${2:-}"; APP_VERSION="$2"; shift 2 ;;
      --arch)    ws_require_value "$1" "${2:-}"; APP_ARCH="$2"; shift 2 ;;
      --type)    ws_require_value "$1" "${2:-}"; APP_TYPE="$2"; shift 2 ;;
      --binary)  ws_require_value "$1" "${2:-}"; BINARY_PATH="$2"; shift 2 ;;
      --windows-dir) ws_require_value "$1" "${2:-}"; WIN_DIR="$2"; shift 2 ;;
      --apk)
        if [[ $# -ge 2 && "${2:-}" != --* ]]; then shift 2; else shift; fi ;;
      --no-verify-signature) SKIP_SIG_VERIFY=true; shift ;;
      --keep-container|--quiet|--no-cache) shift ;;
      -h|--help) show_help; exit "$WS_EXIT_OK" ;;
      *) ws_unknown_arg "$@"; shift "$WS_SHIFT" ;;
    esac
  done

  WIN_DIR="$(realpath -m -- "$WIN_DIR")"
  [[ -n "$APP_VERSION" ]] || ws_invalid "Missing required parameter: --version"
  [[ "$APP_VERSION" =~ ^[0-9A-Za-z._-]+$ ]] || ws_invalid "Invalid --version '$APP_VERSION'"
  [[ -n "$APP_ARCH" ]] || ws_invalid "Missing required parameter: --arch"
  is_windows_arch "$APP_ARCH" || ws_invalid "--arch '$APP_ARCH' is not a Windows arch; Linux types are handled by sparrowdesktop_build.sh"
  # Without --binary, --type must be explicit.
  if [[ -z "$BINARY_PATH" ]]; then
    case "$APP_TYPE" in
      msi|zip) ;;
      "") ws_invalid "--type msi|zip is required when --binary is not given" ;;
      *) ws_invalid "Invalid --type '$APP_TYPE' (must be msi or zip)" ;;
    esac
    return 0
  fi

  [[ -f "$BINARY_PATH" ]] || ws_invalid "--binary is not a file: $BINARY_PATH"
  BINARY_PATH="$(realpath -m -- "$BINARY_PATH")"
  local bname; bname=$(basename "$BINARY_PATH")
  if [[ -z "$APP_TYPE" ]]; then
    case "$bname" in
      *.msi) APP_TYPE="msi" ;;
      *.zip) APP_TYPE="zip" ;;
      *) ws_invalid "--binary '$bname' must be .msi or .zip" ;;
    esac
  else
    case "$APP_TYPE" in
      msi) [[ "$bname" == *.msi ]] || ws_invalid "--type msi but --binary '$bname' is not .msi" ;;
      zip) [[ "$bname" == *.zip ]] || ws_invalid "--type zip but --binary '$bname' is not .zip" ;;
      *) ws_invalid "Invalid --type '$APP_TYPE' (must be msi or zip)" ;;
    esac
  fi
}

main() {
  echo "======================================================"
  echo "Sparrow Windows (MSI/ZIP) Reproducible Build Verifier ${SCRIPT_VERSION}"
  echo "======================================================"
  echo ""
  ws_refuse_root
  ws_install_traps
  parse_arguments "$@"
  ws_results_init
  ws_engine
  check_vm_prereqs
  build_and_verify_windows
}

main "$@"
