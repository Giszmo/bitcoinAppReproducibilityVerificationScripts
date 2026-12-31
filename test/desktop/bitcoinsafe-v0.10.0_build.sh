#!/usr/bin/env bash
# bitcoinsafe-v0.10.0_build.sh - Bitcoin Safe (desktop, Linux and Windows) reproducible build verification
# Version:          v0.10.0
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-31
# Organization:     WalletScrutiny.com
# App ID:           bitcoin.safe
# Project:          https://github.com/andreasgriffin/bitcoin-safe
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit. The official file is never run.
# Usage: bitcoinsafe-v0.10.0_build.sh --version VERSION [--arch ARCH] [--type TYPE] [--binary FILE]
#   x86_64-linux: appimage (default), deb, flatpak. x86_64-windows: portable (default), setup.
# Steps:
#   1. Tag VERSION from GitHub, full clone. Upstream's __version__ must be VERSION.
#   2. Official file from the GitHub release (or --binary), and its PGP signature against the developer's key.
#   3. Upstream's own build, tools/build.py with --commit None, unchanged: it starts a container of its own for
#      each target. "docker" in our tools container is a small wrapper: it adds this run's ID to upstream's fixed
#      image and container names, builds every image without cache and lists what Flatpak installed.
#   4. build-lock.json (#1000). It never changes the verdict.
#   5. Verdict: the release file, byte for byte. Windows: the official file without its Authenticode signature,
#      as upstream's own check does. Any difference is not_reproducible.
#   6. For the report only: what differs inside the file. Nothing in it can change the verdict.
# The tools container gets this host's engine socket, because upstream's build starts containers. With podman that is
#   a private API service for this run; rootless, it can do no more than the caller. With rootful docker it is root on
#   this host, as with upstream's own build. The flatpak container is --privileged, as upstream runs it.
# Not pinned by upstream, so a later build can differ: the AppImage runtime (AppImage's rolling release) and, for
#   flatpak, the KDE runtime and the PyQt base from Flathub. Both are recorded; a difference they cause still counts.
# Not rebuilt, as upstream: third-party packages with native code (named in the report), Python for Windows.
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault: network,
#   engine, host, a bad signature, or a build failure without a compiler or installer error (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input, root or no library; 130 stopped.

SCRIPT_NAME="bitcoinsafe-v0.10.0_build.sh"
SCRIPT_VERSION="v0.10.0"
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

APP_ID="bitcoin.safe"
REPO="https://github.com/andreasgriffin/bitcoin-safe.git"
DL="https://github.com/andreasgriffin/bitcoin-safe/releases/download"
# python:3.12-slim (Debian trixie). Its apt packages come from the Debian snapshot named in the image.
IMAGE="docker.io/library/python@sha256:a6e34c598f2467ed0e9a8d349809fcd8b5c603269512df273a0bb1784edc11b1"
# The libraries after squashfs-tools are for upstream's Poetry environment, which imports PyQt6.
PACKAGES="acl binutils build-essential ca-certificates coreutils curl docker.io git gnupg osslsigncode squashfs-tools
  libglib2.0-0 libgl1 libegl1 libfontconfig1 libxkbcommon0 libxkbcommon-x11-0 libxcb1 libxcb-xinerama0 libxcb-randr0
  libxcb-render0 libxcb-shm0 libxcb-shape0 libxcb-sync1 libxcb-xfixes0 libxcb-xkb1 libxcb-icccm4 libxcb-image0
  libxcb-keysyms1 libxcb-cursor0 libxcb-util1 libxcb-render-util0 libx11-xcb1 libdbus-1-3"
# Andreas Griffin, who signs the releases.
KEY="2759AA7148568ECCB03B76301D82124B440F612D"
# ws-buildlock 0.5.2
BUILDLOCK_REV="a9a1d2d517f2ad0b4de1d1b93bc626d460b0735c"
BUILDLOCK_SHA256="fe9e739e3ad485baea3610c347f5879d3e3a497450203316f52102614ede3c97"

usage() {
  cat <<'USAGE'
bitcoinsafe-v0.10.0_build.sh - verify a Bitcoin Safe desktop release

  --version   Release, e.g. 2.5.0. Required, unless --binary has its original name
  --arch      x86_64-linux (default) or x86_64-windows
  --type      x86_64-linux: appimage (default), deb or flatpak. x86_64-windows: portable (default) or setup
  --binary    Optional. The official file. Without it the file is downloaded from the GitHub release
              Version, arch and type that are not given are read from its name

Example: bitcoinsafe-v0.10.0_build.sh --version 2.5.0 --arch x86_64-linux --type flatpak
USAGE
}

# ---- Arguments ----------------------------------------------------------------
VERSION="" BINARY="" TYPE="" ARCH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) ws_require_value "$1" "${2:-}"; VERSION="$2"; shift 2 ;;
    --binary)  ws_require_value "$1" "${2:-}"; BINARY="$2";  shift 2 ;;
    --type)    ws_require_value "$1" "${2:-}"; TYPE="${2,,}"; shift 2 ;;
    --arch)    ws_require_value "$1" "${2:-}"; ARCH="${2,,}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

ws_refuse_root
if [[ -n "$BINARY" ]]; then
  [[ -f "$BINARY" ]] || ws_invalid "--binary is not a file: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
  n="${BINARY##*/}"
  if [[ -z "$VERSION" && "$n" =~ ^Bitcoin-Safe-v?([0-9][0-9a-z.]*)- ]]; then VERSION="${BASH_REMATCH[1]}"; fi
  case "$n" in
    *.AppImage.tar.gz) n="x86_64-linux appimage" ;;
    *.deb) n="x86_64-linux deb" ;;
    *.flatpak) n="x86_64-linux flatpak" ;;
    *portable.exe) n="x86_64-windows portable" ;;
    *setup.exe) n="x86_64-windows setup" ;;
    *) n="" ;;
  esac
  if [[ -n "$n" ]]; then
    : "${ARCH:=${n% *}}"
    [[ -n "$TYPE" || "$ARCH" != "${n% *}" ]] || TYPE="${n#* }"
    [[ "$ARCH $TYPE" == "$n" ]] || ws_invalid "--binary ${BINARY##*/} is ${n/ /, }, not ${ARCH}, ${TYPE:-no type}"
  fi
fi
[[ -n "$VERSION" ]] || { usage; ws_invalid "--version is required"; }
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}((a|b|rc)[0-9]+)?$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 2.5.0)"
# IMG: the middle of upstream's image name. TARGETS: for tools/build.py. The deb is made from the AppImage.
case "${ARCH:=x86_64-linux}/${TYPE}" in
  x86_64-linux/|x86_64-linux/appimage) TYPE=appimage FILE="Bitcoin-Safe-${VERSION}-x86_64.AppImage.tar.gz" OURS_GLOB="*${VERSION}*.AppImage.tar.gz" IMG=appimage TARGETS=(appimage) ;;
  x86_64-linux/deb) FILE="Bitcoin-Safe-${VERSION}-x86_64.deb" OURS_GLOB="*${VERSION}*.deb" IMG=appimage TARGETS=(appimage deb) ;;
  x86_64-linux/flatpak) FILE="Bitcoin-Safe-${VERSION}-x86_64.flatpak" OURS_GLOB="*${VERSION}*.flatpak" IMG=flatpak TARGETS=(flatpak) ;;
  x86_64-windows/|x86_64-windows/portable) TYPE=portable FILE="Bitcoin-Safe-${VERSION}-portable.exe" OURS_GLOB="*${VERSION}*portable.exe" IMG=wine TARGETS=(windows) ;;
  x86_64-windows/setup) FILE="Bitcoin-Safe-${VERSION}-setup.exe" OURS_GLOB="*${VERSION}*setup.exe" IMG=wine TARGETS=(windows) ;;
  x86_64-linux/*) ws_invalid "--type for x86_64-linux must be appimage, deb or flatpak (got '${TYPE}')" ;;
  x86_64-windows/*) ws_invalid "--type for x86_64-windows must be portable or setup (got '${TYPE}')" ;;
  *) ws_invalid "--arch must be x86_64-linux or x86_64-windows (got '${ARCH}')" ;;
esac
[[ "$(uname -m)" == x86_64 ]] || ws_no_verdict "this host is $(uname -m); upstream builds on Linux x86_64"

ws_install_traps
ws_results_init
ws_engine
ws_workspace "$APP_ID" "$VERSION" "${ARCH}-${TYPE}"
W="$WS_WORKDIR"
[[ "$W" =~ ^[A-Za-z0-9/._+@-]+$ ]] || ws_no_verdict "upstream's build cannot handle this folder name: $W"
DIFF_FILE="${W}/diff_full.txt"
mkdir "$W/src" "$W/official" "$W/built" "$W/temp" "$W/build-lock"
chmod 755 "$W"   # the build user in the container must get in
: > "$DIFF_FILE"

# ---- Helpers for the tools container ------------------------------------------------
# The wrapper for upstream's docker calls (step 3 above).
cat > "$W/temp/docker" <<'SH'
#!/bin/bash
a=()
for x in "$@"; do
  # Upstream writes this one into its build log only; it keeps upstream's name.
  [[ "$x" == BITCOINSAFE_DOCKER_IMAGE=* ]] || x="${x//builder-img/builder-img-$WS_RUN_ID}"
  a+=("$x")
done
case "${1:-}" in
  build) a=(build --no-cache --force-rm "${a[@]:1}") ;;
  run) if [[ "$*" == *flatpak-builder-img* && "${a[-1]}" == ./run_in_docker.sh ]]; then
    unset 'a[-1]'
    a+=(bash -c './run_in_docker.sh; rc=$?
      d="${XDG_DATA_HOME:-$HOME/.local/share}/flatpak"
      for l in "$d"/{app,runtime}/*/*/*/active; do
        [ -L "$l" ] || continue
        c="$(readlink "$l")"; r="${l#"$d"/}"
        echo "WS-REF ${r%/active} ${c} $(ostree --repo="$d/repo" show "$c" 2>/dev/null | sed -n "s/^Date: *//p" | cut -c1-10)"
      done
      exit $rc')
  fi ;;
esac
exec /usr/bin/docker "${a[@]}"
SH
# inside.py KIND OFFICIAL OURS: what differs inside the two files, to diff_full.txt, and a summary on stdout.
cat > "$W/temp/inside.py" <<'PY'
import collections, gzip, hashlib, io, os, shutil, stat, struct, subprocess, sys, tarfile
KIND, TMP, facts = sys.argv[1], "temp/unpacked", []
def sha(f):
    h = hashlib.sha256()
    while True:
        b = f.read(1 << 20)
        if not b: return h.hexdigest()
        h.update(b)
def tar(t, pre, out):   # every member: content, then mode and owner, then time
    for x in t:
        h = sha(t.extractfile(x)) if x.isreg() else ""
        out[pre + x.name] = ((x.type.decode(), x.linkname, h), ("%o" % x.mode, x.uid, x.gid, x.uname, x.gname), x.mtime)
def squashfs_offset(f):   # the end of the ELF's loaded segments, then the first squashfs magic; the file is never run
    d = open(f, "rb").read(1 << 24)
    off, = struct.unpack_from("<Q", d, 0x20); size, n = struct.unpack_from("<HH", d, 0x36)
    end = max(sum(struct.unpack_from("<Q", d, off + i * size + k)[0] for k in (8, 32)) for i in range(n) if struct.unpack_from("<I", d, off + i * size)[0] == 1)
    return d.index(b"hsqs", end)
def runtime_sha(b):   # without the payload's MD5, which appimagetool writes into the runtime's .digest_md5 section
    b = bytearray(b); off, = struct.unpack_from("<Q", b, 0x28); size, n, names = struct.unpack_from("<HHH", b, 0x3A)
    base, = struct.unpack_from("<Q", b, off + names * size + 24)
    for i in range(n):
        name, = struct.unpack_from("<I", b, off + i * size); o, z = struct.unpack_from("<QQ", b, off + i * size + 24)
        if b[base + name:base + name + 12] == b".digest_md5\0": b[o:o + z] = bytes(z)
    return hashlib.sha256(b).hexdigest()
def appimage(p, who):
    out = {"(gzip header)": (open(p, "rb").read(10).hex(), "", 0)}; img = TMP + "/" + who + ".AppImage"
    with tarfile.open(p) as t:
        tar(t, "(tar) ", out)
    with tarfile.open(p) as t:
        m = [x for x in t if x.name.endswith(".AppImage")]
        if len(m) != 1: sys.exit("%s: %d AppImages in the archive" % (who, len(m)))
        with open(img, "wb") as o: shutil.copyfileobj(t.extractfile(m[0]), o)
    n = squashfs_offset(img); d = TMP + "/" + who
    with open(img, "rb") as f:
        r = runtime_sha(f.read(n)); s = sha(f)
    out["(AppImage runtime)"] = (r, "", 0); out["(squashfs image)"] = (s, "", 0)
    facts.append("AppImage runtime without its payload checksum, %s: sha256 %s" % (who, r))
    subprocess.run(["unsquashfs", "-q", "-n", "-no-xattrs", "-d", d, "-o", str(n), img], check=True, stdout=subprocess.DEVNULL)
    os.unlink(img)
    for top, ds, fs in os.walk(d):
        for x in ds + fs + ([""] if top == d else []):
            q = os.path.join(top, x) if x else d; st = os.lstat(q); link = os.readlink(q) if os.path.islink(q) else ""
            h = sha(open(q, "rb")) if stat.S_ISREG(st.st_mode) else ""
            out["/" + os.path.relpath(q, d)] = ((stat.S_IFMT(st.st_mode), link, h), "%o" % stat.S_IMODE(st.st_mode), int(st.st_mtime))
    subprocess.run(["chmod", "-R", "u+rwX", d]); shutil.rmtree(d)
    return out
def deb(p, who):
    out = {}
    with open(p, "rb") as f:
        if f.read(8) != b"!<arch>\n": sys.exit(who + ": not a deb")
        while True:
            h = f.read(60)
            if len(h) < 60: break
            n = int(h[48:58]); b = f.read(n + n % 2)[:n]
            out["(member) " + h[:16].decode().strip(" /")] = (hashlib.sha256(b).hexdigest(), h[28:48].decode(), h[16:28].decode().strip())
    for flag, pre in (("--ctrl-tarfile", "(control) "), ("--fsys-tarfile", "")):
        b = subprocess.run(["dpkg-deb", flag, p], check=True, stdout=subprocess.PIPE).stdout
        with tarfile.open(fileobj=io.BytesIO(b)) as t: tar(t, pre, out)
    return out
def flatpak(p, who):   # p: the output of "ostree ls -R -C" and "ostree show --raw", see below
    out = {}
    for l in open(p, errors="replace"):
        if l.startswith("COMMIT "): out["(commit record, in %s)" % os.path.dirname(p)] = (hashlib.sha256(l.encode()).hexdigest(), "", 0); continue
        a = l.rstrip("\n").split(None, 6 if l[0] == "d" else 5)   # a file's checksum covers content, mode and owner
        f, _, link = a[-1].partition(" -> ")
        out[f] = ((a[0][0].strip("-"), a[5] if l[0] == "d" else a[4], link), a[:3], 0)
    return out
if os.path.isdir(TMP): shutil.rmtree(TMP)
os.mkdir(TMP)
a, b = globals()[KIND](sys.argv[2], "official"), globals()[KIND](sys.argv[3], "ours")
shutil.rmtree(TMP)
n, full, times = collections.Counter(), [], []
def show(x): return " ".join(str(y) for y in x if y != "") if isinstance(x, tuple) else str(x)
for f in sorted(set(a) | set(b)):
    u, v = a.get(f), b.get(f)
    if not u or not v: k = "only in the " + ("official file" if u else "built file"); full.append("%s: %s" % (k, f))
    else:
        d = [i for i in range(3) if u[i] != v[i]]
        k = ("other content", "other mode or owner", "only another file time")[d[0]] if d else "identical"
        if d: (times if d == [2] else full).append("%s: %s" % (f, "; ".join("%s official %s, ours %s" % (("content", "mode, owner", "time")[i], show(u[i]), show(v[i])) for i in d)))
    n[k] += 1
with open("temp/diff.txt", "w", errors="replace") as o: o.write("".join(" ".join(x.splitlines()) + "\n" for x in full + times))
print("Entries inside: " + ", ".join("%d %s" % (c, k) for k, c in n.most_common()) + ".")
for x in facts: print(x)
PY
# packages.py KIND: third-party packages with native code that are taken ready-made, and packages from git.
cat > "$W/temp/packages.py" <<'PY'
import sys, tomllib
win, nat, git = sys.argv[1] == "wine", set(), []
for p in tomllib.load(open("src/poetry.lock", "rb"))["package"]:
    if "main" not in p.get("groups", ["main"]): continue
    m = p.get("markers", ""); m = m.get("main", "") if isinstance(m, dict) else m
    if 'sys_platform == "darwin"' in m and " or " not in m: continue   # kept for macOS only
    s = p.get("source", {})
    if s.get("type") == "git": git.append("%s %s" % (p["name"], s["resolved_reference"][:12]))
    f = [x["file"] for x in p.get("files", [])]
    if sys.argv[1] == "flatpak" and p["name"].startswith("pyqt"): continue   # from the PyQt base
    if any(("win_amd64" in x) if win else ("manylinux" in x and "x86_64" in x) for x in f) and not any("none-any" in x for x in f):
        nat.add("%s %s" % (p["name"], p["version"]))
print("NATIVE=%s\nGIT=%s" % (", ".join(sorted(nat)), ", ".join(sorted(git))))
PY

# ---- Tools container ------------------------------------------------------------
ws_section "Tools container"
ws_ctr pull --platform linux/amd64 "$IMAGE" > /dev/null || ws_no_verdict "could not pull $IMAGE"
WS_CHOWN_IMAGE="$IMAGE"   # public image, kept; only this run's containers and images are removed
TOOLS="ws-bitcoinsafe-${WS_RUN_ID}-tools"
BUILDER="bitcoin_safe-${IMG}-builder-img-${WS_RUN_ID}"   # upstream's image, with this run's ID (see the wrapper)
RC=0 BG_PID="" TAIL_PID="" SERVICE_PID="" SOCK_DIR=""
# Called first by the library's EXIT trap, so a stop ends a running build at once.
ws_cleanup_hook() {
  local p
  for p in "$BG_PID" "$TAIL_PID"; do [[ -z "$p" ]] || kill -TERM "$p" 2>/dev/null || true; done
  ws_ctr rm -f "$TOOLS" &> /dev/null || true
  ws_ctr rm -f "${BUILDER}-container" &> /dev/null || true
  if [[ -n "$SERVICE_PID" ]]; then
    kill -TERM "$SERVICE_PID" 2>/dev/null || true
    wait "$SERVICE_PID" 2>/dev/null || true
  fi
  [[ -z "$SOCK_DIR" ]] || rm -rf -- "$SOCK_DIR"
}
ws_track_container "$TOOLS"
ws_track_container "${BUILDER}-container"
ws_track_image "$BUILDER"
if [[ "$WS_ENGINE" == podman ]]; then
  # A private API service for this run. Not in the workspace: a socket path may have 107 characters at most.
  SOCK_DIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/ws-XXXXXXXX" 2>/dev/null || mktemp -d /tmp/ws-XXXXXXXX)" || ws_no_verdict "no folder for the engine socket"
  SOCK="${SOCK_DIR}/s"
  podman --cgroup-manager=cgroupfs system service --time=0 "unix://${SOCK}" &> "$W/engine.log" < /dev/null 9>&- &
  SERVICE_PID=$!
  for ((i = 0; i < 60; i++)); do [[ ! -S "$SOCK" ]] || break; sleep 0.5; done
  [[ -S "$SOCK" ]] || ws_no_verdict "podman's API service did not start; see $W/engine.log"
  # Docker's newer builder cannot run on podman's API.
  OPTS=(--security-opt label=disable -e DOCKER_BUILDKIT=0)
else
  SOCK="${DOCKER_HOST:-$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)}"
  [[ "$SOCK" == unix://* ]] || ws_no_verdict "docker's endpoint '${SOCK}' is not a local socket"
  SOCK="${SOCK#unix://}"
  OPTS=(-e DOCKER_BUILDKIT=1)
fi
# Same path inside and outside: upstream's build hands the path of the checkout to the engine.
ws_ctr run -d --name "$TOOLS" --stop-signal KILL --platform linux/amd64 "${OPTS[@]}" -v "$W:$W" -v "$SOCK:/run/engine.sock" -w "$W" \
  -e DOCKER_HOST=unix:///run/engine.sock -e "WS_RUN_ID=$WS_RUN_ID" -e GIT_TERMINAL_PROMPT=0 -e DEBIAN_FRONTEND=noninteractive \
  ${BINARY:+-v "$BINARY:/given:ro"} --entrypoint sleep "$IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $TOOLS"
echo "$IMAGE as $TOOLS"
ENGINE=("$WS_ENGINE")
[[ "$WS_ENGINE" != podman ]] || ENGINE+=(--cgroup-manager=cgroupfs)
AS=(--user builder -e HOME=/home/builder)
# tools SCRIPT ARGS...: bash in the tools container, as the build user, with umask 022.
tools() { local s="$1"; shift; ws_ctr exec "${AS[@]}" "$TOOLS" bash -c "umask 022; $s" bash "$@" < /dev/null; }
# logged LOG ENGINE-ARGS...: in the background (so a stop reaches it), to LOG and shown live; exit code in RC.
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
echo "Installing git, the docker client and tools from the Debian snapshot (log: setup.log)"
# The build user is 1000, as in upstream's images. A default ACL or setgid on the caller's folder (as on ABS) would give
# files the modes 664 and 775 whatever the umask, and the AppImage's archive stores them: removed from our subfolders.
rc=0
# shellcheck disable=SC2086
ws_ctr exec "$TOOLS" bash -c 'set -e
  sed -i -E "s|^# (http://snapshot\.debian\.org/\S+)$|URIs: \1|; /^URIs: http:\/\/deb\.debian\.org/d" /etc/apt/sources.list.d/debian.sources
  grep -q "^URIs: http://snapshot" /etc/apt/sources.list.d/debian.sources
  apt-get -o Acquire::Check-Valid-Until=false -o Acquire::Retries=5 update -qq
  engine="$1"; shift
  apt-get -o Acquire::Retries=5 install -y -qq "$@"
  useradd -m -u 1000 -s /bin/bash builder
  if [ "$engine" = podman ]; then chgrp builder /run/engine.sock; chmod 660 /run/engine.sock
  else g="$(stat -c %g /run/engine.sock)"; getent group "$g" || groupadd -g "$g" engine; usermod -aG "$g" builder; fi
  install -m 755 temp/docker /usr/local/bin/docker
  setfacl -b -k src official built temp build-lock
  chmod g-s,u=rwx,go=rx src official built temp build-lock
  chown -R builder:builder src official built temp build-lock' bash "$WS_ENGINE" $PACKAGES > "$W/setup.log" 2>&1 < /dev/null || rc=$?
[[ "$rc" == 0 ]] || ws_no_verdict "could not set up the tools container (exit $rc); see $W/setup.log"
tools 'touch temp/f && mkdir temp/d && [ "$(stat -c %a temp/f temp/d | xargs)" = "644 755" ] && rmdir temp/d && rm temp/f' \
  || ws_no_verdict "new files in $W do not get the modes 644 and 755; the archives would differ"
tools 'docker version --format "docker client {{.Client.Version}}, engine {{.Server.Version}}"' || ws_no_verdict "the build user cannot reach the engine through its socket"

# fetch URL FILE: 0 ok; 1 the server says it does not exist (404); anything else ends with no verdict.
fetch() {
  local out rc=0
  out="$(tools 'code="$(curl -sSL --retry 3 --max-time 3600 -o "$2.part" -w "%{http_code}" "$1")" || { rm -f "$2.part"; exit 20; }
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
REF="$(tools 'r="$(git ls-remote --tags "$1")" || exit 10
  for t in "$2" "v$2"; do
    o="$(awk -v n="refs/tags/$t" "\$2 == n {print \$1}" <<< "$r")"
    c="$(awk -v n="refs/tags/$t^{}" "\$2 == n {print \$1}" <<< "$r")"
    [ -z "$o" ] || { echo "$t ${c:-$o} $o"; exit 0; }
  done
  exit 11' "$REPO" "$VERSION")" || rc=$?
case "$rc" in
  0) ;;
  11) ws_invalid "no tag ${VERSION} in ${REPO}" ;;
  *) ws_no_verdict "could not list the tags of ${REPO} (exit $rc)" ;;
esac
read -r TAG COMMIT TAG_OBJ <<< "$REF"
rc=0
# With all tags: upstream's build scripts name the files with "git describe".
SRC_INFO="$(tools 'git -c advice.detachedHead=false clone -q --branch "$2" "$1" src || exit 10
  cd src
  if git cat-file commit HEAD | grep -q "^gpgsig"; then cs=signed; else cs=unsigned; fi
  if [ "$(git cat-file -t "refs/tags/$2")" = tag ] && git cat-file -p "refs/tags/$2" | grep -q "BEGIN PGP SIGNATURE\|BEGIN SSH SIGNATURE"; then ts=signed; else ts=unsigned; fi
  v="$(sed -n "s/^__version__ *= *[\"\x27]\([^\"\x27]*\).*/\1/p" bitcoin_safe/__init__.py)"
  echo "$(git rev-parse HEAD) $cs $ts $(git log -1 --format=%ct HEAD) $(git status --porcelain | wc -l) ${v:-none}"' "$REPO" "$TAG")" || rc=$?
[[ "$rc" == 0 ]] || ws_no_verdict "could not clone ${REPO} at ${TAG} (exit $rc)"
read -r HEAD_COMMIT COMMIT_SIG TAG_SIG EPOCH DIRTY SRC_VERSION <<< "$SRC_INFO"
[[ "$HEAD_COMMIT" == "$COMMIT" ]] || ws_no_verdict "cloned ${TAG} is ${HEAD_COMMIT}, ls-remote said ${COMMIT}"
[[ "$DIRTY" == 0 ]] || ws_no_verdict "the checkout of ${TAG} is not clean"
[[ "$SRC_VERSION" == "$VERSION" ]] || ws_no_verdict "bitcoin_safe/__init__.py at ${TAG} says version '${SRC_VERSION}', not ${VERSION}"
TAG_TYPE=lightweight; [[ "$TAG_OBJ" == "$COMMIT" ]] || TAG_TYPE=annotated
echo "${TAG} (${TAG_TYPE} tag) = ${COMMIT}, clean tree"
case "$IMG" in appimage) CTX=tools/build_linux/appimage ;; flatpak) CTX=tools/build_linux/flathub_flatpak ;; *) CTX=tools/build_wine ;; esac
tools 'cd src && grep -q "bitcoin_safe-$1-builder-img" tools/build.py && [ -f "$2/Dockerfile" ] && [ -x "$2/run_in_docker.sh" ]' "$IMG" "$CTX" \
  || ws_no_verdict "tools/build.py or ${CTX} at ${TAG} is not as this script knows it: upstream's build changed"
PY_INFO="$(tools 'python3 temp/packages.py "$1"' "$IMG")" || ws_no_verdict "could not read poetry.lock at ${TAG}"
NATIVE="$(sed -n 's/^NATIVE=//p' <<< "$PY_INFO")" GIT_PKGS="$(sed -n 's/^GIT=//p' <<< "$PY_INFO")"
# Prebuilt files committed in the repo (ABS C11): none up to 2.4.1.
COMMITTED="$(tools 'cd src && git ls-files -- "*.so" "*.so.*" "*.a" "*.dll" "*.exe" "*.dylib" "*.jar" "*.whl" "*.pyd" "*.AppImage" | paste -sd " "')" \
  || ws_no_verdict "could not list the files of the checkout"
[[ -z "$COMMITTED" ]] || ws_warn "Binary files committed in the repo: ${COMMITTED}"

# ---- Official file ---------------------------------------------------------------
ws_section "Official file"
if [[ -n "$BINARY" ]]; then
  echo "Using the given file: $BINARY"
  ws_ctr exec "$TOOLS" bash -c 'install -o builder -g builder -m 644 /given "official/$1"' bash "$FILE" < /dev/null || ws_no_verdict "could not copy $BINARY"
  SIG="not checked (file given with --binary)"
else
  echo "Downloading ${DL}/${TAG}/${FILE}"
  fetch "${DL}/${TAG}/${FILE}" "official/${FILE}" || ws_no_verdict "${DL}/${TAG}/${FILE} does not exist (404)"
  if ! fetch "${DL}/${TAG}/${FILE}.asc" "official/${FILE}.asc"; then SIG="none published"
  elif ! fetch "https://keys.openpgp.org/vks/v1/by-fingerprint/${KEY}" temp/key.asc; then SIG="not checked (key ${KEY} is not on keys.openpgp.org)"
  else
    rc=0
    OUT="$(tools 'export GNUPGHOME=/home/builder/gpg; mkdir -m 700 "$GNUPGHOME" && gpg --batch -q --import temp/key.asc || exit 20
      gpg --batch --status-fd 1 --verify "official/$1.asc" "official/$1" 2>/dev/null || true' "$FILE")" || rc=$?
    [[ "$rc" == 0 ]] || ws_no_verdict "could not import the signing key (exit $rc)"
    grep -q '^\[GNUPG:\] GOODSIG ' <<< "$OUT" && grep -qE "^\[GNUPG:\] VALIDSIG .*${KEY}" <<< "$OUT" \
      || ws_no_verdict "the PGP signature of ${FILE} is not a good one by ${KEY}: a person must look at this first"
    SIG="good, by ${KEY}"
  fi
fi
OFF_SHA="$(ws_sha256 "$W/official/$FILE")"
[[ "$OFF_SHA" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "could not hash the official file"
echo "Official ${FILE}: ${OFF_SHA}"
echo "PGP signature: ${SIG}"
REFERENCE="official/$FILE" UNSIGNED="" AUTH="N/A (not a Windows file)"
if [[ "$IMG" == wine ]]; then
  rc=0
  OUT="$(tools 'osslsigncode remove-signature -in "official/$1" -out temp/unsigned.exe 2>&1' "$FILE")" || rc=$?
  if [[ "$rc" == 0 && -s "$W/temp/unsigned.exe" ]]; then REFERENCE=temp/unsigned.exe AUTH="present, removed for the comparison; its certificate was not checked"
  elif grep -qiE 'does not have any signature|no signature found' <<< "$OUT"; then AUTH="none"
  else ws_no_verdict "could not remove the Authenticode signature of ${FILE} (exit $rc): ${OUT:0:300}"; fi
  UNSIGNED="$(ws_sha256 "$W/$REFERENCE")"
  echo "Authenticode signature: ${AUTH}"
fi

# ---- Build --------------------------------------------------------------------
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only a compiler, linker or NSIS error is the source's
# fault, and only when nothing in the log points at the network, a download, the engine, disk or memory.
failure_kind() {
  local hit
  hit="$(grep -a -m1 -E '[Cc]ould not resolve|[Cc]ouldn.t resolve|unable to resolve|Temporary failure|[Cc]onnection (refused|reset|timed out|aborted)|[Oo]peration timed out|Network is unreachable|Read timed out|Max retries exceeded|[Cc]ould not fetch URL|ERROR [45][0-9][0-9]|HTTP error|[Ff]ailed to (download|fetch)|[Uu]nable to (connect|access|fetch)|early EOF|[Tt]emporary error|network error|DNS lookup|DO NOT MATCH THE HASHES|unexpected hash|invalid sig|bubblewrap sandboxing is unavailable|exit status 12[5-7]|unable to upgrade to tcp|[Ee]rror response from daemon|exit status 137|No space left|[Cc]annot allocate memory|Killed|signal: 9|MemoryError' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -a -m1 -E '\.(c|h|cc|cpp|S):[0-9]+(:[0-9]+)?: (fatal )?error:|undefined reference to|collect2: error|Error in script' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}
ws_section "Build: tools/build.py --targets ${TARGETS[*]} --commit None"
# The official deb is made without SOURCE_DATE_EPOCH: upstream's converter uses a date of its own.
[[ "$TYPE" != deb ]] || EPOCH=""
START=$SECONDS
logged "$W/build.log" exec "${AS[@]}" "$TOOLS" bash -c 'umask 022; cd src || exit 1
  export PYTHONHASHSEED=22 PYTHONIOENCODING=utf-8 PATH="$HOME/.local/bin:$PATH"
  [ -z "$1" ] || export SOURCE_DATE_EPOCH="$1"
  shift
  p="$(grep -A1 "^name = \"poetry\"$" poetry.lock | sed -n "s/^version = \"\(.*\)\"$/\1/p")"
  [ -n "$p" ] || { echo "no Poetry version in poetry.lock"; exit 1; }
  pip3 install -q --user --disable-pip-version-check "poetry==$p" && poetry --version && poetry install --no-interaction || exit 1
  exec poetry run python tools/build.py --targets "$@" --commit None' bash "$EPOCH" "${TARGETS[@]}"
echo "Build: exit ${RC} after $(((SECONDS - START) / 60)) minutes"
VERDICT="" FTBFS_KIND="" OUR_FILE="" OUR_SHA="N/A"
if [[ "$RC" != 0 ]]; then
  [[ "$RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${RC}) during the build. See $W/build.log"
  # Before this line upstream only prepares its build image: no Bitcoin Safe code is built.
  grep -aq 'Building binary\.\.\.' "$W/build.log" || ws_no_verdict "the build environment failed, before any Bitcoin Safe code was built. See $W/build.log"
  FTBFS_KIND="$(failure_kind "$W/build.log")"
  [[ "$FTBFS_KIND" == source:* ]] || ws_no_verdict "the build failed, not shown to be the source's fault (${FTBFS_KIND}). See $W/build.log"
  ws_error "the build failed: ${FTBFS_KIND}"
  VERDICT=ftbfs
else
  OUR_FILE="$(tools 'shopt -s nullglob; f=(src/dist/$1); [ "${#f[@]}" = 1 ] && [ -s "${f[0]}" ] && cp "${f[0]}" built/ && echo "${f[0]##*/}"' "$OURS_GLOB")" \
    || ws_no_verdict "the build ended without exactly one ${OURS_GLOB} in dist/. See $W/build.log"
  [[ "$OUR_FILE" == "$FILE" ]] || ws_no_verdict "the build named its file ${OUR_FILE}, not ${FILE}: the checkout was not the clean tag. See $W/build.log"
  OUR_SHA="$(ws_sha256 "$W/built/$OUR_FILE")"
  [[ "$OUR_SHA" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "could not hash the built file"
fi
# What Flatpak installed from Flathub: upstream names only the branch, so it is recorded with the exact commits.
REFS=""
if [[ "$IMG" == flatpak ]]; then
  REFS="$(tr -d '\r' < "$W/build.log" | sed -n 's/^WS-REF //p' | sort -u)"
  echo "From Flathub (name, commit, date):"; echo "${REFS:-  none recorded}"
  [[ -n "$REFS" ]] || ws_warn "the commits of the KDE runtime and the PyQt base were not recorded"
fi

# ---- build-lock.json (#1000; never changes the verdict) ------------------------------
ws_section "Build record (ws-buildlock)"
LOCK_TEXT="build-lock.json: none in this run"
if tools 'curl -fsSL --max-time 60 -o temp/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" &&
    echo "$2  temp/ws-buildlock.sh" | sha256sum -c --quiet - &&
    bash temp/ws-buildlock.sh --out build-lock --src src --app-id "$3" --version "$4" --platform "$5" --commit "$6" &&
    grep -q "\"commit\":\"$6\"" build-lock/build-lock.json' \
    "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "${ARCH#x86_64-}" "$COMMIT" > "$W/build-lock.log" 2>&1; then
  N="$(tools 'python3 -c "import json; d = json.load(open(\"build-lock/build-lock.json\")); print(len(d.get(\"lockfiles\") or []) + len(d.get(\"artifacts\") or []))"' || echo 0)"
  LOCK_TEXT="build-lock.json: sha256 $(ws_sha256 "$W/build-lock/build-lock.json")"
  # An empty record is kept: the verification form asks for the file (Danny, 2026-12-25).
  [[ "$N" != 0 ]] || LOCK_TEXT+=". It is empty: ws-buildlock does not read poetry.lock, which holds upstream's pinned packages"
  ws_ok "$LOCK_TEXT"
else ws_warn "${LOCK_TEXT}; see $W/build-lock.log. The verdict is unaffected"; fi

# ---- Compare ------------------------------------------------------------------
INSIDE=""
if [[ -z "$VERDICT" ]]; then
  ws_section "Compare"
  rc=0
  tools 'cmp -s "$1" "built/$2"' "$REFERENCE" "$OUR_FILE" || rc=$?
  case "$rc" in
    0) VERDICT=reproducible; ws_ok "${FILE} matches byte for byte" ;;
    1) VERDICT=not_reproducible; ws_warn "${FILE} differs" ;;
    *) ws_no_verdict "could not compare ${FILE} (exit $rc)" ;;
  esac
  # Evidence only from here: a failure is reported and changes nothing.
  rc=0
  case "$TYPE" in
    appimage|deb) INSIDE="$(tools 'python3 temp/inside.py "$1" "official/$2" "built/$3"' "$TYPE" "$FILE" "$OUR_FILE" 2> "$W/inside.log")" || rc=$? ;;
    flatpak)
      # With flatpak and ostree from upstream's own image. The bundle is imported, never installed or run.
      ws_ctr run --rm --name "${BUILDER}-container" --user root --entrypoint bash -v "$W/official:/in/official:ro" -v "$W/built:/in/ours:ro" -v "$W/temp:/out" "$BUILDER" -c 'set -e
        for s in official ours; do
          ostree init --repo=/tmp/$s --mode=archive
          flatpak build-import-bundle --no-update-summary /tmp/$s /in/$s/*.flatpak > /dev/null
          r="$(ostree refs --repo=/tmp/$s | head -n 1)"
          { ostree ls --repo=/tmp/$s -R -C "$r"; echo "COMMIT $(ostree show --repo=/tmp/$s --raw "$r" | tr "\n" " ")"; } > /out/$s.txt
          chmod 644 /out/$s.txt
        done' &> "$W/inside.log" < /dev/null || rc=$?
      [[ "$rc" != 0 ]] || INSIDE="$(tools 'python3 temp/inside.py flatpak temp/official.txt temp/ours.txt' 2>> "$W/inside.log")" || rc=$? ;;
    *) [[ "$VERDICT" == reproducible ]] || INSIDE="$(tools 'cmp -l "$1" "built/$2" 2>&1 | head -n 200000 > temp/diff.txt
        echo "Size: official without signature $(stat -c %s "$1") bytes, ours $(stat -c %s "built/$2"). Differing bytes: $(cmp -l "$1" "built/$2" 2>/dev/null | wc -l)."' "$REFERENCE" "$OUR_FILE")" || rc=$? ;;
  esac
  [[ "$rc" == 0 ]] || { ws_warn "the comparison of the contents failed (exit $rc); see $W/inside.log. The verdict is unaffected"; INSIDE="The contents were not compared."; }
  [[ -z "$INSIDE" ]] || echo "$INSIDE"
  [[ ! -s "$W/temp/diff.txt" ]] || cat "$W/temp/diff.txt" > "$DIFF_FILE"
fi

# ---- Verdict -------------------------------------------------------------------
case "$VERDICT" in
  reproducible) DIFF_TEXT="(none: ${FILE} is identical${UNSIGNED:+ apart from its Authenticode signature})" ;;
  ftbfs) DIFF_TEXT="Build failed: ${FTBFS_KIND}" ;;
  not_reproducible) DIFF_TEXT="${FILE} differs."$'\n'"$(ws_diff_preview "$DIFF_FILE")" ;;
  *) ws_no_verdict "nothing was compared" ;;
esac
NOTES="Bitcoin Safe ${VERSION}, ${ARCH}, ${TYPE}: tag ${TAG} (${COMMIT}, ${TAG_TYPE}), built with upstream's own tools/build.py --targets ${TARGETS[*]} and its ${CTX}/Dockerfile, unchanged."
if [[ "$VERDICT" == ftbfs ]]; then NOTES+=$'\n'"Build failed: ${FTBFS_KIND}"
else
  NOTES+=$'\n'"Compared: every byte of ${FILE}. Any difference counts."
  [[ -z "$UNSIGNED" ]] || NOTES+=" Authenticode signature: ${AUTH}. appHash is the file as published."
  [[ -z "$INSIDE" ]] || NOTES+=$'\n'"For information only: ${INSIDE}"
fi
NOTES+=$'\n'"PGP signature of the official file: ${SIG}."
case "$IMG" in
  appimage) NOTES+=$'\n'"The AppImage runtime comes from AppImage's rolling release, which upstream does not pin." ;;
  flatpak) NOTES+=$'\n'"From Flathub by branch, which upstream does not pin (name, commit, date): ${REFS:-not recorded}" ;;
esac
NOTES+=$'\n'"Taken ready-made and not rebuilt, as upstream (third-party, pinned by hash in poetry.lock): ${NATIVE:-none}$([[ "$IMG" != wine ]] || echo "; and Python for Windows from python.org").
Python packages from git, at the commits in poetry.lock: ${GIT_PKGS:-none}.
Binary files committed in the repo: ${COMMITTED:-none}.
${LOCK_TEXT}."

ws_section "File hashes (sha256)"
echo "official  ${OFF_SHA}  ${FILE} (as published: appHash)"
[[ -z "$UNSIGNED" ]] || echo "unsigned  ${UNSIGNED}  ${FILE} (official, without its Authenticode signature: compared with ours)"
echo "ours      ${OUR_SHA}  ${OUR_FILE:-no file} (our build)"
echo
ws_results_block "$APP_ID" "N/A" "$VERSION" "N/A" "$VERDICT" "$OFF_SHA" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "Source: tag ${TAG}, ${TAG_TYPE}; tag object ${TAG_SIG}; commit ${COMMIT_SIG}; not checked against a key"
echo "File:   PGP signature ${SIG}"
echo "        Authenticode signature: ${AUTH}"
echo "----- Hashes -----"
echo "appHash is the sha256 of ${FILE} as published on GitHub: use this one."
[[ ! -s "$W/build-lock/build-lock.json" ]] || echo "build-lock.json (attach as output file): $W/build-lock/build-lock.json"
ws_write_yaml "$VERDICT" "$NOTES" "$OFF_SHA"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
