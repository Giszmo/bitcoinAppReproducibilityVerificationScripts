#!/usr/bin/env bash
# lnbitshww-v0.1.1_build.sh - LNbits hardware wallet (Bowser Wallet, arcbtc.lnbits.hww) reproducible build verification
# Version:          v0.1.1
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2027-01-01
# Organization:     WalletScrutiny.com
# App ID:           arcbtc.lnbits.hww
# Project:          https://github.com/lnbits/hardware-wallet
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit. It never touches a device.
# Usage: lnbitshww-v0.1.1_build.sh --version VERSION --arch BOARD [--binary PATH] [--type bin]
# Steps:
#   1. Resolve tag vVERSION and fetch it. The version in wallet/wallet.ino must be VERSION, as upstream's CI checks.
#   2. Official Bowser-Wallet-vVERSION-BOARD.bin (--binary, or downloaded from the release). The SHA-256 at its
#      end must be right and must be the one in the release's ESP_IMAGE_SHA256.txt (unsigned). Otherwise no verdict.
#   3. Upstream's steps from .github/workflows/deploy-webapp.yml, in the paths of GitHub's runner, because those
#      paths end up in the firmware: the Arduino CLI named there (version and sha256), Espressif's package index,
#      tools/build_firmware.sh BOARD, tools/package_firmware.py. If these steps or Espressif's packages are not
#      the ones this script knows, only a match counts: any other result ends with no verdict.
#   4. Compare every byte of the .bin. Any difference is not_reproducible. No signature, nothing set aside.
#   5. The .zip of the release holds what the web installer flashes: the same .bin, bootloader, partition table and
#      boot_app0. Each is compared with ours. If the .bin matches but one of them differs: no verdict.
#   6. Closed code: Espressif publishes some libraries only ready-made, with no source. The link map of our build
#      shows which of them are in the firmware. They are named in the notes; a match is reproducible (CLOSED_LIB_RULE).
# Not rebuilt here, as upstream: Espressif's ready-made libraries, those with public source included, and the
#   bootloader. arduino-cli checks the sha256 of every package against Espressif's index.
# No build-lock.json: ws-buildlock (#1000) reads no Arduino packages. esp-packages.txt in the workspace lists
#   the packages of the Arduino core with version, sha256 and URL instead.
# Disk: up to 15 GB while it runs (the C6 board installs the libraries of all chips); freed at the end.
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault:
#   network, registry, runtime, host, a bad official file, or a build failure without a compiler, linker or
#   size error (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input, root or no library; 130 stopped.

SCRIPT_NAME="lnbitshww-v0.1.1_build.sh"
SCRIPT_VERSION="v0.1.1"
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


# ---- The switch -----------------------------------------------------------------
# The verdict when the .bin matches byte for byte and closed Espressif code (libcoexist) is inside:
#   ""  not decided: everything is reported, no verdict, no YAML
#   A   reproducible, with the closed libraries named: our build links the same public file (compliance table C13)
#   B   not_reproducible, with the closed libraries named: nobody outside Espressif can rebuild them
# A since 2027-01-01 (Luis Miguel): closed libraries of the chip maker are listed and don't change the verdict.
CLOSED_LIB_RULE="A"

APP_ID="arcbtc.lnbits.hww"
REPO="https://github.com/lnbits/hardware-wallet.git"
RELEASES="https://github.com/lnbits/hardware-wallet/releases/download"
BOARDS="lilygo_tdisplay esp32_2432s028r esp32_3248s035c waveshare_esp32_c6_lcd_1_3"
# python:3.12-bookworm, linux/amd64 (Python 3.12.16, 2026-12-04): python3, git, curl, readelf, coreutils.
IMAGE="docker.io/library/python@sha256:1e779b7cd34cfa31225685e16e8a09af62eebdc4901ad95e9858c4764338b596"
# sha256 of upstream's build steps in 0.8.2 and 0.8.3: the three tools scripts, the workflow up to the firmware upload, and its release job.
RECIPE_SHA256="3ea1383197bace87691489bf360410c1bab173fdeca319900f13f66bbb1defac"
# sha256 of esp-packages.txt for the Arduino cores this script knows.
declare -A PACKAGES_SHA256=(
  [2.0.17]="a135b28799f288cbbc0f3967f7b8a3a0084bfe7e1b56a434c439b16947af70f7"
  [3.3.11]="416c5ea3e5aa994d0a901792994de626230442ed6843b1859e6618a16c146222"
)
# esptool 4.5.1 (core 2.0.17) is Python source and needs pyserial; upstream's README says to install it.
PYSERIAL="pyserial==3.5 --hash=sha256:c4451db6ba391ca6ca299fb3ec7bae67a5c55dde170964c7a14ceefec02f2cf0"

usage() {
  cat <<'USAGE'
lnbitshww-v0.1.1_build.sh - verify the LNbits hardware wallet (Bowser Wallet) firmware of one board

  --version   Required. Release, e.g. 0.8.3 (tag v0.8.3)
  --arch      Required. The board, as in the name of the release file:
                lilygo_tdisplay              LilyGO T-Display
                esp32_2432s028r              ESP32-2432S028R (2.8 inch touch)
                esp32_3248s035c              ESP32-3248S035C (3.5 inch touch)
                waveshare_esp32_c6_lcd_1_3   Waveshare ESP32-C6-LCD-1.3
  --binary    Optional. The official Bowser-Wallet-vVERSION-BOARD.bin, or a directory holding it.
              Without it the file is downloaded from the GitHub release
  --type      Accepted for ABS compatibility; the only type is bin

Example: lnbitshww-v0.1.1_build.sh --version 0.8.3 --arch lilygo_tdisplay
USAGE
}

# ---- Arguments ----------------------------------------------------------------
VERSION="" BINARY="" TYPE="" BOARD=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
    --binary)  ws_require_value "$1" "${2:-}"; BINARY="$2";  shift 2 ;;
    --type)    ws_require_value "$1" "${2:-}"; TYPE="$2";    shift 2 ;;
    --arch)    ws_require_value "$1" "${2:-}"; BOARD="$2";   shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

ws_refuse_root
[[ -n "$VERSION" ]] || { usage; ws_invalid "--version is required"; }
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 0.8.3)"
TAG="v${VERSION}"
[[ -n "$BOARD" ]] || { usage; ws_invalid "--arch is required: one of ${BOARDS}"; }
BOARD="${BOARD,,}"
[[ "$BOARD" != *" "* && " $BOARDS " == *" $BOARD "* ]] || { usage; ws_invalid "--arch must be one of ${BOARDS} (got '${BOARD}')"; }
[[ -z "$TYPE" || "${TYPE,,}" == bin ]] || ws_warn "--type '$TYPE' is ignored: the only type is bin"
NAME="Bowser-Wallet-${TAG}-${BOARD}"
if [[ -n "$BINARY" ]]; then
  [[ -e "$BINARY" ]] || ws_invalid "--binary not found: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
  if [[ -d "$BINARY" ]]; then
    [[ -f "${BINARY}/${NAME}.bin" ]] || ws_invalid "no ${NAME}.bin in directory ${BINARY}"
    BINARY="${BINARY}/${NAME}.bin"
  fi
fi
[[ "$(uname -m)" == x86_64 ]] || ws_no_verdict "this host is $(uname -m); upstream builds on Linux x86_64"
case "$CLOSED_LIB_RULE" in ""|A|B) ;; *) ws_no_verdict "CLOSED_LIB_RULE must be empty, A or B, not '${CLOSED_LIB_RULE}'" ;; esac

ws_install_traps
ws_results_init
ws_engine
ws_workspace "$APP_ID" "$VERSION" "$BOARD"
W="$WS_WORKDIR"
OFF="${W}/official/${NAME}.bin" OURS="${W}/built/${NAME}.bin"
DIFF_FILE="${W}/diff_full.txt"
RUN_TAG="$(ws_sanitize "${VERSION}-${WS_RUN_ID}")"
mkdir "${W}/official" "${W}/official/zip" "${W}/built" "${W}/src" "${W}/temp"
H="${W}/src"   # the checkout; the build container sees it at $SRC
: > "$DIFF_FILE"

# ---- Python helpers (run in the containers) -----------------------------------------
# image.py FILE: checks an ESP32 application image and prints the SHA-256 at its end.
cat > "${W}/temp/image.py" <<'PY'
import hashlib, sys
b = open(sys.argv[1], "rb").read()
if len(b) < 56 or b[0] != 0xE9: sys.exit("not an ESP32 application image")
if b[23] != 1: sys.exit("the image has no SHA-256 at its end")
if hashlib.sha256(b[:-32]).digest() != b[-32:]: sys.exit("the SHA-256 at the end of the image is wrong: damaged file")
print(b[-32:].hex())
PY
# diff.py OFFICIAL OURS: the differing ranges, by part of the image. Ranges less than 16 bytes apart are one.
cat > "${W}/temp/diff.py" <<'PY'
import struct, sys
a, b = (open(f, "rb").read() for f in sys.argv[1:3])
def parts(x):   # (start, end, name, load address or None)
    p, o = [(0, 24, "image header", None)], 24
    for i in range(x[1]):
        if o + 8 > len(x): break
        addr, size = struct.unpack_from("<II", x, o)
        p.append((o, o + 8, "header of segment %d" % i, None))
        if i == 0:   # esp_app_desc_t: the sha256 of the ELF is at 144
            p.append((o + 152, o + 184, "sha256 of the ELF file (any change in the ELF, debug data included)", None))
        p.append((o + 8, o + 8 + size, "segment %d" % i, addr)); o += 8 + size
    return p + [(o, len(x) - 32, "padding and checksum", None), (len(x) - 32, len(x), "SHA-256 of the image", None)]
pa, pb = parts(a), parts(b)
def where(i):
    for s, e, n, addr in pb:
        if s <= i < e: return n, None if addr is None else addr + i - s
    return "past the end", None
if len(a) != len(b): print("size: official %d B, ours %d B" % (len(a), len(b)))
for n in range(max(a[1], b[1])):
    sa, sb = (["0x%08x, %d B" % (s[3], s[1] - s[0]) for s in p if s[2] == "segment %d" % n] or ["none"] for p in (pa, pb))
    if sa != sb: print("segment %d (load address, size): official %s, ours %s" % (n, sa[0], sb[0]))
i, n = 0, min(len(a), len(b))
while i < n:
    if a[i] == b[i]: i += 1; continue
    w, at = where(i); j = last = i
    while j < n and j - last < 16 and where(j)[0] == w:
        if a[j] != b[j]: last = j
        j += 1
    print("offset %d-%d (%d B): %s%s" % (i, last, last + 1 - i, w, "" if at is None else ", from 0x%08x" % at))
    i = last + 1
PY
# packages.py CORE: every package of the Arduino core for this host, from the index arduino-cli uses.
cat > "${W}/temp/packages.py" <<'PY'
import json, os, sys
v = sys.argv[1]
esp = [p for p in json.load(open(os.path.expanduser("~/.arduino15/package_esp32_index.json")))["packages"] if p["name"] == "esp32"][0]
core = [p for p in esp["platforms"] if p["version"] == v][0]
out = ["core %s %s %s" % (v, core["checksum"], core["url"])]
for d in core["toolsDependencies"]:
    if d["packager"] != "esp32":
        out.append("%s:%s %s (from Arduino's own index)" % (d["packager"], d["name"], d["version"])); continue
    s = [s for t in esp["tools"] if (t["name"], t["version"]) == (d["name"], d["version"]) for s in t["systems"] if s["host"] in ("x86_64-pc-linux-gnu", "x86_64-linux-gnu")]
    if len(s) != 1: sys.exit("%s %s: %d packages for Linux x86_64" % (d["name"], d["version"], len(s)))
    out.append("%s %s %s %s" % (d["name"], d["version"], s[0]["checksum"], s[0]["url"]))
print("\n".join(sorted(out)))
PY
# libs.py MAP SECTIONS: every ready-made file in the firmware, by the link map and `readelf -S -W` of our ELF.
# CLOSED: published by Espressif only as a binary (repos esp-coex-lib, esp-phy-lib, esp32-wifi-lib, the Bluetooth
# libs, esp-zboss-lib and others). Made from the libraries in the cores 2.0.17 and 3.3.11.
cat > "${W}/temp/libs.py" <<'PY'
import collections, hashlib, os, re, sys
CLOSED = re.compile(r"^lib(coexist|phy|rtc|btbb|bttestmode|rftest|rfate|pp|net80211|core|mesh|espnow|smartconfig|wapi"
    r"|btdm_app|btdm_app_flash|ble_app|ble_mesh|cat_face_detect|human_face_detect|color_detect|mfn|dl|zboss_.*|esp_zb_api.*|openthread_br)\.a$")
pk = os.path.expanduser("~/.arduino15/packages/esp32/")
kind = {}   # allocated sections: with data = bytes in the image, NOBITS = RAM only
for l in open(sys.argv[2]):
    t = l.split("]", 1)[1].split() if l.lstrip().startswith("[") and "]" in l else []
    if len(t) == 10 and "A" in t[6]: kind[t[0]] = "img" if t[1] != "NOBITS" else "ram"
if not kind: sys.exit("no allocated sections in the readelf output")
lines = open(sys.argv[1], errors="replace").read().splitlines()
at = [i for i, l in enumerate(lines) if l.startswith("Linker script and memory map")]
if not at: sys.exit("no memory map in the link map")
img, ram, members, out = collections.Counter(), collections.Counter(), collections.defaultdict(set), ""
rx = re.compile(r"^\s+(\S+\s+)?0x[0-9a-f]+\s+0x([0-9a-f]+)\s+(/.+)$")
for l in lines[at[0]:]:
    if l and not l[0].isspace(): out = l.split()[0]; continue
    m = rx.match(l)
    if not m or out not in kind or not int(m.group(2), 16): continue
    a = re.match(r"^(.*?)\(([^()]*)\)$", m.group(3))
    f = os.path.normpath(a.group(1) if a else m.group(3))
    (img if kind[out] == "img" else ram)[f] += int(m.group(2), 16)
    if a: members[f].add(a.group(2))
mine = sum(n for f, n in img.items() if not f.startswith(pk))
if not mine: sys.exit("the link map names no file of this build")
print("built here   %8d B in the image" % mine)
for f in sorted(set(img) | set(ram)):
    if not f.startswith(pk): continue
    n = os.path.basename(f)
    g = "CLOSED" if CLOSED.match(n) else "ready-made"
    print("%-10s  %8d B in the image, %6d B RAM, %3d members  %s  %s" % (g, img[f], ram[f], len(members[f]), hashlib.sha256(open(f, "rb").read()).hexdigest(), f[len(pk):]))
PY

# ---- Containers -----------------------------------------------------------------
# Two containers from one image: "tools" fetches and compares (the workspace is /w), "build" builds. HOME of the
# build container is inside it, so the toolchains go away with it; it sees only the source and temp/. Rootless
# podman maps their root to the caller; under docker the library hands the files back at exit. The image is
# public and kept; only this run's containers are removed. `sleep` ignores TERM, so --stop-signal KILL.
R=/home/runner SRC=/home/runner/work/hardware-wallet/hardware-wallet TMP_CI=/home/runner/work/_temp
ws_section "Containers"
ws_ctr pull --platform linux/amd64 "$IMAGE" > /dev/null || ws_no_verdict "could not pull $IMAGE"
WS_CHOWN_IMAGE="$IMAGE"
TOOLS="ws-lnbitshww-${RUN_TAG}-tools" CTR="ws-lnbitshww-${RUN_TAG}-build"
ws_track_container "$TOOLS"
ws_track_container "$CTR"
ws_ctr run -d --name "$TOOLS" --stop-signal KILL --platform linux/amd64 -v "$W:/w" -w /w -e HOME=/w -e GIT_TERMINAL_PROMPT=0 \
  --entrypoint sleep "$IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $TOOLS"
ws_ctr run -d --name "$CTR" --stop-signal KILL --platform linux/amd64 -v "$H:$SRC" -v "$W/temp:$TMP_CI" -w "$SRC" \
  -e HOME="$R" -e RUNNER_TEMP="$TMP_CI" -e GIT_TERMINAL_PROMPT=0 \
  --entrypoint sleep "$IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $CTR"
echo "$IMAGE as $TOOLS and $CTR"
# in_tools / in_ctr SCRIPT ARGS...: bash in the tools or the build container.
in_tools() { local s="$1"; shift; ws_ctr exec "$TOOLS" bash -c "$s" bash "$@" < /dev/null; }
in_ctr() { local s="$1"; shift; ws_ctr exec "$CTR" bash -c "$s" bash "$@" < /dev/null; }
# git must trust the checkout whoever owns it.
in_tools 'git config --system safe.directory "*" && git --version && python3 --version' || ws_no_verdict "could not set up git in $TOOLS"

# fetch URL FILE: 0 ok; 1 the server says it does not exist (404); anything else ends with no verdict.
fetch() {
  local out rc=0
  out="$(in_tools 'code="$(curl -sSL --retry 3 --max-time 1800 -o "$2.part" -w "%{http_code}" "$1")" || { rm -f "$2.part"; exit 20; }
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

# ---- Source -------------------------------------------------------------------
ws_section "Source"
rc=0
REF="$(in_tools 'r="$(git ls-remote --tags "$1")" || exit 10
  o="" c=""
  while read -r h n; do
    [ "$n" != "refs/tags/$2" ] || o="$h"
    [ "$n" != "refs/tags/$2^{}" ] || c="$h"
  done <<< "$r"
  [ -n "$o" ] || exit 11
  echo "${c:-$o} $o"' "$REPO" "$TAG")" || rc=$?
case "$rc" in
  0) ;;
  11) ws_invalid "no tag ${TAG} in ${REPO}" ;;
  *) ws_no_verdict "could not list the tags of ${REPO} (exit $rc)" ;;
esac
read -r COMMIT TAG_OBJ <<< "$REF"
rc=0
SRC_INFO="$(in_tools '
  cd /w/src && git init -q && git remote add origin "$1" || exit 10
  git fetch -q --depth 1 origin "refs/tags/$2:refs/tags/$2" || exit 10
  git -c advice.detachedHead=false checkout -q "refs/tags/$2" || exit 10
  if git cat-file commit HEAD | grep -q "^gpgsig"; then cs=signed; else cs=unsigned; fi
  if [ "$(git cat-file -t "refs/tags/$2")" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then ts=signed; else ts=unsigned; fi
  echo "$(git rev-parse HEAD) $cs $ts $(git status --porcelain --untracked-files=no | wc -l)"' "$REPO" "$TAG")" || rc=$?
[[ "$rc" == 0 ]] || ws_no_verdict "could not fetch ${REPO} at ${TAG} (exit $rc)"
read -r HEAD_COMMIT COMMIT_SIG TAG_SIG DIRTY <<< "$SRC_INFO"
[[ "$HEAD_COMMIT" == "$COMMIT" ]] || ws_no_verdict "fetched ${TAG} is ${HEAD_COMMIT}, ls-remote said ${COMMIT}"
[[ "$DIRTY" == 0 ]] || ws_no_verdict "the checkout of ${TAG} is not clean"
TAG_TYPE=lightweight; [[ "$TAG_OBJ" == "$COMMIT" ]] || TAG_TYPE=annotated
echo "${TAG} (${TAG_TYPE} tag) = ${COMMIT}, clean tree"
WF="${H}/.github/workflows/deploy-webapp.yml" BF="${H}/tools/build_firmware.sh"
for f in "$WF" "$BF" "${H}/tools/package_firmware.py" "${H}/tools/esp_image_hash.py" "${H}/wallet/wallet.ino"; do
  [[ -f "$f" ]] || ws_no_verdict "${TAG} has no ${f#"$H"/}: upstream built this release another way, this script does not know it"
done
SHOWN="$(sed -n 's/^#define BOWSER_FIRMWARE_VERSION "\([^"]*\)"$/\1/p' "${H}/wallet/wallet.ino")"
[[ "$SHOWN" == "$VERSION" ]] || ws_no_verdict "wallet/wallet.ino at ${TAG} says version '${SHOWN}'; upstream's CI would have refused the tag"

# ---- Upstream's recipe -------------------------------------------------------------
ws_section "Upstream's recipe"
RECIPE_NEW=""   # set when the recipe or the packages are not ones this script knows: then only a match counts
got="$({ cat "$BF" "${H}/tools/package_firmware.py" "${H}/tools/esp_image_hash.py"
  awk '/^      - name: Upload source-built firmware artifact$/{exit} {print}' "$WF"
  awk '/^  [^ ]/{p = /^  release:$/} p' "$WF"; } | sha256sum | cut -d' ' -f1)"
if [[ "$got" != "$RECIPE_SHA256" ]]; then
  RECIPE_NEW="upstream's build steps at ${TAG} are not the ones of 0.8.2 and 0.8.3"
  ws_warn "${RECIPE_NEW}: only a match will count; anything else ends with no verdict"
fi
CLI_URL="$(grep -oE 'https://github\.com/arduino/arduino-cli/releases/download/v[0-9.]+/arduino-cli_[0-9.]+_Linux_64bit\.tar\.gz' "$WF" | sort -u || true)"
CLI_SHA="$(sed -nE 's/^ *echo "([0-9a-f]{64})  \$\{cli_archive\}" \| sha256sum --check --strict$/\1/p' "$WF")"
[[ "$CLI_URL" == https://* && "$CLI_URL" != *$'\n'* && "$CLI_SHA" =~ ^[0-9a-f]{64}$ ]] \
  || ws_no_verdict "the workflow at ${TAG} does not name one Arduino CLI archive with its sha256: this script does not know the recipe"
CORE="$(awk -v b="  ${BOARD})" '$0 == b {p = 1} p && /^ *core_version="/ {split($0, a, "\""); print a[2]; exit} p && /;;/ {exit}' "$BF")"
[[ "$CORE" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ws_no_verdict "tools/build_firmware.sh at ${TAG} names no Arduino core version for ${BOARD}"
echo "Arduino CLI:  ${CLI_URL##*/} (sha256 ${CLI_SHA}, both from the workflow at ${TAG})"
echo "Arduino core: esp32:esp32@${CORE}, from tools/build_firmware.sh"
echo "Source:       ${SRC}, HOME=${R}, as on GitHub's runner"

# ---- Official release -------------------------------------------------------------
ws_section "Official release"
if [[ -n "$BINARY" ]]; then
  cp -- "$BINARY" "$OFF"
  echo "Using the given file: $BINARY"
else
  echo "Downloading ${RELEASES}/${TAG}/${NAME}.bin"
  fetch "${RELEASES}/${TAG}/${NAME}.bin" "official/${NAME}.bin" || ws_invalid "release ${TAG} has no ${NAME}.bin"
fi
fetch "${RELEASES}/${TAG}/${NAME}-ESP_IMAGE_SHA256.txt" official/ESP_IMAGE_SHA256.txt \
  || ws_no_verdict "release ${TAG} has no ${NAME}-ESP_IMAGE_SHA256.txt to check the official file against"
WANT="$(tr -d ' \r\n' < "${W}/official/ESP_IMAGE_SHA256.txt")"
OFF_IMG="$(in_tools 'python3 temp/image.py "$1" 2>&1' "official/${NAME}.bin")" || ws_no_verdict "official ${NAME}.bin: ${OFF_IMG:-could not be checked}"
[[ "$OFF_IMG" == "$WANT" ]] || ws_no_verdict "${NAME}.bin ends with the SHA-256 ${OFF_IMG}, but the release's ESP_IMAGE_SHA256.txt says ${WANT}: not this release's file for ${BOARD}"
OFF_SHA="$(ws_sha256 "$OFF")" OFF_LEN="$(wc -c < "$OFF")"
echo "Official ${NAME}.bin: ${OFF_SHA}, ${OFF_LEN} B"
echo "SHA-256 at its end, as the device shows it: ${OFF_IMG} (right, and the same as in ESP_IMAGE_SHA256.txt)"
ZIP=0
if fetch "${RELEASES}/${TAG}/${NAME}.zip" "official/${NAME}.zip"; then
  in_tools 'python3 -c "import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$1" official/zip' "official/${NAME}.zip" \
    || ws_no_verdict "could not unpack ${NAME}.zip"
  ZIP=1
else
  ws_warn "release ${TAG} has no ${NAME}.zip; bootloader and partition table are not compared"
fi

# ---- Build --------------------------------------------------------------------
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
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only a compiler, linker or size error is the
# source's fault, and only when nothing in the log points at the network, a package, disk or memory.
failure_kind() {
  local hit
  hit="$(grep -m1 -E '[Cc]ould not resolve|Temporary failure|no such host|[Cc]onnection (refused|reset|timed out|aborted)|dial tcp|i/o timeout|TLS handshake|Network is unreachable|Server responded with|Error (downloading|initializing instance|installing)|[Cc]hecksum|unexpected EOF|ModuleNotFoundError|No space left|[Cc]annot allocate memory|virtual memory exhausted|internal compiler error|Killed|signal 9' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -m1 -E '\.(c|cc|cpp|h|hpp|ino|S|s):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|multiple definition of|region .* overflowed|Sketch too big|section exceeds available space' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}
P='export PATH="$RUNNER_TEMP/arduino-cli:$PATH"; '   # as the workflow's GITHUB_PATH

ws_section "Arduino CLI and pyserial"
fetch "$CLI_URL" temp/arduino-cli.tar.gz || ws_no_verdict "the Arduino CLI archive no longer exists: ${CLI_URL}"
got="$(ws_sha256 "${W}/temp/arduino-cli.tar.gz")"
[[ "$got" == "$CLI_SHA" ]] || ws_no_verdict "${CLI_URL} is ${got}, the workflow says ${CLI_SHA}: bad mirror or changed archive"
in_ctr "$P"'mkdir -p "$RUNNER_TEMP/arduino-cli" && tar -xzf "$RUNNER_TEMP/arduino-cli.tar.gz" -C "$RUNNER_TEMP/arduino-cli" && arduino-cli version' \
  || ws_no_verdict "could not run the Arduino CLI"
in_ctr 'echo "$1" > /tmp/req.txt && pip install --quiet --root-user-action=ignore --disable-pip-version-check --no-cache-dir --require-hashes --only-binary :all: -r /tmp/req.txt && python3 -c "import serial; print(\"pyserial\", serial.VERSION)"' "$PYSERIAL" \
  || ws_no_verdict "could not install pyserial"

ws_section "Espressif's package index"
logged "${W}/index.log" "$P"'arduino-cli config init && arduino-cli config add board_manager.additional_urls https://espressif.github.io/arduino-esp32/package_esp32_index.json && arduino-cli core update-index'
[[ "$RC" == 0 ]] || ws_no_verdict "could not get the package index (exit ${RC}). See ${W}/index.log"
in_ctr 'python3 "$RUNNER_TEMP/packages.py" "$1" > "$RUNNER_TEMP/esp-packages.txt"' "$CORE" || ws_no_verdict "could not read the packages of core ${CORE} from Espressif's index"
mv -f "${W}/temp/esp-packages.txt" "${W}/esp-packages.txt"
cat "${W}/esp-packages.txt"
PACKAGES_SHA="$(ws_sha256 "${W}/esp-packages.txt")" CORE_KNOWN=1
if [[ "$PACKAGES_SHA" != "${PACKAGES_SHA256[$CORE]:-}" ]]; then
  CORE_KNOWN=0
  RECIPE_NEW="${RECIPE_NEW:+$RECIPE_NEW; }Espressif's packages for core ${CORE} are not the ones this script knows"
  ws_warn "Espressif's packages for core ${CORE} are not the ones this script knows (${PACKAGES_SHA}): only a match will count"
fi

ws_section "Arduino core ${CORE} (arduino-cli checks each package's sha256)"
logged "${W}/core.log" "$P"'arduino-cli core install "esp32:esp32@$1" && arduino-cli core list' "$CORE"
[[ "$RC" == 0 ]] || ws_no_verdict "installing the Arduino core failed (exit ${RC}); that is not the wallet's source. See ${W}/core.log"

ws_section "Firmware (tools/build_firmware.sh ${BOARD}, as upstream)"
logged "${W}/build.log" "$P"'tools/build_firmware.sh "$1" "firmware-build/$1"' "$BOARD"
echo "SKIP lines in the build log: $(grep -c SKIP "${W}/build.log" || true)"
VERDICT="" FTBFS_KIND="" WHY=""
if [[ "$RC" != 0 ]]; then
  [[ "$RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${RC}) during the build"
  FTBFS_KIND="$(failure_kind "${W}/build.log")"
  [[ "$FTBFS_KIND" == source:* ]] || ws_no_verdict "the build failed, not shown to be the source's fault (${FTBFS_KIND}). See ${W}/build.log"
  [[ -z "$RECIPE_NEW" ]] || ws_no_verdict "the build failed (${FTBFS_KIND}), but ${RECIPE_NEW}: check that first. See ${W}/build.log"
  ws_error "the build failed: ${FTBFS_KIND}"
  VERDICT=ftbfs
else
  # Upstream takes boot_app0.bin from the core for the 2.0.17 boards, from the build folder for the C6.
  BOOT_APP0="${R}/.arduino15/packages/esp32/hardware/esp32/${CORE}/tools/partitions/boot_app0.bin"
  [[ "$BOARD" != waveshare_esp32_c6_* ]] || BOOT_APP0="firmware-build/${BOARD}/boot_app0.bin"
  PKG="built-firmware/${TAG}/${BOARD}"
  in_ctr 'python3 tools/package_firmware.py "$1" "$2" "firmware-build/$1" "$3" --boot-app0 "$4"' "$BOARD" "$VERSION" "$PKG" "$BOOT_APP0" \
    || ws_no_verdict "tools/package_firmware.py failed after a finished build"
  cp -- "${H}/${PKG}/wallet.ino.bin" "$OURS" || ws_no_verdict "no wallet.ino.bin after a finished build"
fi

# ---- Compare ------------------------------------------------------------------
OURS_SHA="N/A" OURS_LEN=0 PARTS="" PARTS_BAD="" CLOSED="" LIBS_OK=0
if [[ -z "$VERDICT" ]]; then
  ws_section "Compare"
  OURS_SHA="$(ws_sha256 "$OURS")" OURS_LEN="$(wc -c < "$OURS")"
  cmp_rc=0
  cmp -s "$OFF" "$OURS" || cmp_rc=$?
  case "$cmp_rc" in
    0) VERDICT=reproducible; ws_ok "${NAME}.bin matches byte for byte" ;;
    1) VERDICT=not_reproducible; WHY="${NAME}.bin differs"; ws_warn "$WHY"
       in_tools 'python3 temp/diff.py "$1" "$2"' "official/${NAME}.bin" "built/${NAME}.bin" > "$DIFF_FILE" || ws_warn "could not list the differing ranges" ;;
    *) ws_no_verdict "could not compare the files (cmp exit ${cmp_rc})" ;;
  esac

  # The files in the .zip. The .zip itself always differs: it holds the file dates of upstream's build.
  if [[ "$ZIP" == 1 ]]; then
    echo "Files in the official ${NAME}.zip, against ours:"
    while IFS= read -r f; do
      a="${W}/official/zip/$f" b="${H}/${PKG}/$f" s=differs
      [[ -f "$a" ]] || s="only in ours"
      [[ -f "$b" ]] || s="only in the official .zip"
      if [[ -f "$a" && -f "$b" ]] && cmp -s "$a" "$b"; then s=identical; fi
      printf '  %-26s official %s  ours %s  %s\n' "$s" "$(ws_sha256 "$a")" "$(ws_sha256 "$b")" "$f"
      PARTS+="${PARTS:+, }${f} ${s}"
      [[ "$s" == identical || "$f" == wallet.ino.bin ]] || PARTS_BAD+="${PARTS_BAD:+, }${f} (${s})"
    done < <({ ls "${W}/official/zip"; ls "${H}/${PKG}"; } | sort -u)
    cmp -s "${W}/official/zip/wallet.ino.bin" "$OFF" || { PARTS_BAD+="${PARTS_BAD:+, }wallet.ino.bin (not the released .bin)"; ws_warn "the wallet.ino.bin in the .zip is not the released .bin"; }
    [[ -z "$PARTS_BAD" ]] || ws_warn "files in the .zip for the web installer are not ours: ${PARTS_BAD}"
  fi

  # ---- Ready-made parts ----
  ws_section "Ready-made files in the firmware (link map of our build)"
  B="firmware-build/${BOARD}"
  if in_ctr 'readelf -S -W "$1/wallet.ino.elf" > "$RUNNER_TEMP/sections.txt" && python3 "$RUNNER_TEMP/libs.py" "$1/wallet.ino.map" "$RUNNER_TEMP/sections.txt" > "$RUNNER_TEMP/ready-made.txt"' "$B"; then
    mv -f "${W}/temp/ready-made.txt" "${W}/ready-made.txt" && LIBS_OK=1
    cat "${W}/ready-made.txt"
    CLOSED="$(awk '$1 == "CLOSED" {n = split($NF, p, "/"); printf "%s%s (%s B in the image, sha256 %s)", s, p[n], $2, $(NF - 1); s = ", "}' "${W}/ready-made.txt")"
    echo "Closed Espressif code, by name: ${CLOSED:-none found}"
    [[ "$CORE_KNOWN" == 1 ]] || ws_warn "the list of closed libraries was not made for these packages; it may miss one"
  else
    ws_warn "could not read the link map: closed libraries unknown"
  fi

  if [[ "$VERDICT" == not_reproducible ]]; then
    [[ -z "$RECIPE_NEW" ]] || ws_no_verdict "${NAME}.bin differs (${OURS_SHA}, official ${OFF_SHA}), but ${RECIPE_NEW}: check that first. Differences: ${DIFF_FILE}"
  else
    [[ -z "$PARTS_BAD" ]] || ws_no_verdict "${NAME}.bin matches, but the .zip for the web installer does not: ${PARTS_BAD}. A person must look at this first"
    [[ "$LIBS_OK" == 1 ]] || ws_no_verdict "${NAME}.bin matches, but it is unknown which closed libraries are inside"
    if [[ -n "$CLOSED" ]]; then
      case "$CLOSED_LIB_RULE" in
        A) ;;
        B) VERDICT=not_reproducible WHY="${NAME}.bin is identical, but holds code that nobody outside Espressif can rebuild: ${CLOSED}" ;;
        *) ws_no_verdict "${NAME}.bin matches byte for byte (${OFF_SHA}) and holds closed Espressif code: ${CLOSED}. How that counts is not decided (CLOSED_LIB_RULE)" ;;
      esac
    elif [[ "$CORE_KNOWN" == 0 ]]; then
      ws_no_verdict "${NAME}.bin matches byte for byte (${OFF_SHA}), but the list of closed libraries was not made for these packages: check ${W}/ready-made.txt first"
    fi
  fi
fi

# ---- Verdict -------------------------------------------------------------------
case "$VERDICT" in
  reproducible) DIFF_TEXT="(none: ${NAME}.bin is identical)" ;;
  ftbfs) DIFF_TEXT="Build failed: ${FTBFS_KIND}" ;;
  *) DIFF_TEXT="${WHY}"$'\n'"$(ws_diff_preview "$DIFF_FILE")" ;;
esac
NOTES="LNbits hardware wallet (Bowser Wallet) ${VERSION} for ${BOARD}: ${TAG} (${COMMIT}, ${TAG_TYPE} tag) built in ${SRC} as upstream's workflow does: ${CLI_URL##*/}, Arduino core esp32 ${CORE}, tools/build_firmware.sh, tools/package_firmware.py.
Build image: ${IMAGE} (official Python image, chosen by this script; upstream uses GitHub's Ubuntu runner).
Official file: the SHA-256 at its end is right and is the one in the release's ESP_IMAGE_SHA256.txt (not signed)."
if [[ "$VERDICT" == ftbfs ]]; then NOTES+=$'\n'"Build failed: ${FTBFS_KIND}"
else
  NOTES+=$'\n'"Compared: every byte of ${NAME}.bin, nothing set aside. Official ${OFF_SHA}, ours ${OURS_SHA}."
  [[ -z "$WHY" ]] || NOTES+=$'\n'"Why not reproducible: ${WHY}."
  [[ -z "$PARTS" ]] || NOTES+=$'\n'"Files in the .zip for the web installer: ${PARTS}. The bootloader is Espressif's ready-made one."
  if [[ "$LIBS_OK" != 1 ]]; then NOTES+=$'\n'"Closed libraries: unknown, the link map could not be read."
  else NOTES+=$'\n'"Closed Espressif libraries in the firmware (binary only, no public source): ${CLOSED:-none found}. Our build links the same public files, checked by sha256. The other ready-made Espressif and toolchain libraries have public source; they are listed in the log and not rebuilt here."
    [[ "$CORE_KNOWN" == 1 ]] || NOTES+=" The list of closed libraries was not made for these packages; it may miss one."; fi
fi
[[ -z "$RECIPE_NEW" ]] || NOTES+=$'\n'"${RECIPE_NEW}; the .bin matches byte for byte all the same."
NOTES+=$'\n'"No build-lock.json: ws-buildlock reads no Arduino packages (#1000); the core's packages are listed in the log."

ws_section "File hashes (sha256)"
echo "official  ${OFF_SHA}  ${NAME}.bin (${OFF_LEN} B)"
echo "ours      ${OURS_SHA}  ${NAME}.bin (${OURS_LEN} B)"

echo
ws_results_block "$APP_ID" "N/A" "$VERSION" "N/A" "$VERDICT" "$OFF_SHA" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "Source:   tag ${TAG}, ${TAG_TYPE}; tag object ${TAG_SIG}; commit ${COMMIT_SIG}; not checked against a key"
echo "Release:  ESP_IMAGE_SHA256.txt is not signed"
echo "Firmware: only the plain SHA-256 at the end of the .bin; no signature, nothing set aside"
echo "----- Hashes -----"
echo "appHash is the sha256 of ${NAME}.bin as published: use this one."
echo "The device and the web installer show another one, the SHA-256 at the end of the file: ${OFF_IMG}"
ws_write_yaml "$VERDICT" "$NOTES" "$OFF_SHA"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
