#!/usr/bin/env bash
# thunderhub-v0.2.0_build.sh - ThunderHub (Docker image apotdevin/thunderhub) reproducible build verification
# Version:          v0.2.0
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-30
# Organization:     WalletScrutiny.com
# App ID:           thunderhub.lnd
# Project:          https://github.com/apotdevin/thunderhub
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. Review before
#   running. This is not a security audit. Nothing from the official image is ever run.
# Usage: thunderhub-v0.2.0_build.sh --version VERSION [--type standard|base] [--arch x86_64-linux] [--binary IMAGE.tar]
# Steps:
#   1. Official image apotdevin/thunderhub:VERSION (type base: base-VERSION) from Docker Hub: index, linux/amd64
#      manifest, config and build record (made by upstream's BuildKit, not signed), each checked against its sha256.
#   2. Tag vVERSION from GitHub. The build record must name the same commit. Otherwise no verdict.
#   3. Upstream's own build (docker-release.yml, job docker) for linux/amd64: its Dockerfile, unchanged, in BuildKit;
#      type base with BASE_PATH=/thub, as upstream. The Node base image is pinned by the digest in the build record.
#      If upstream's build steps are not the ones this script knows, only a match counts: any other result ends with
#      no verdict.
#   4. Verdict: our linux/amd64 image digest against the official one. Any difference is not_reproducible.
#   5. For the report only: every file of both images, in parts: node_modules, server, web client, other files, base
#      image. Nothing in it can change the verdict.
#   6. build-lock.json (#1000): the npm packages the build installed. It never changes the verdict.
# --binary: an image archive (docker save, podman save, OCI). It must hold exactly the official linux/amd64 image,
#   or there is no verdict; its layers are then used instead of a download.
# BuildKit runs in a --privileged container: it starts containers itself. Under rootless podman that is no more than
#   the caller may do; under docker it is root on this host, as with docker's own buildx container builder.
# Not covered: the arm64 image; LND, the separate node that holds the keys and the coins.
# Not rebuilt, as upstream: npm packages, among them ready-made native programs (named in the report), and Node.
# Library ws-rb-core (#1023). No verdict (no YAML, exit 1) for anything that is not the source's fault: network,
#   registry, runtime, host, a wrong --binary, or a build failure without a Vite error (#1036).
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input, root or no library; 130 stopped.

SCRIPT_NAME="thunderhub-v0.2.0_build.sh"
SCRIPT_VERSION="v0.2.0"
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

APP_ID="thunderhub.lnd"
REPO="https://github.com/apotdevin/thunderhub.git"
HUB="apotdevin/thunderhub"
ARCH="x86_64-linux"
# python:3.12-bookworm, linux/amd64 (Python 3.12.16, 2026-12-04): python3, git, curl, coreutils.
IMAGE="docker.io/library/python@sha256:1e779b7cd34cfa31225685e16e8a09af62eebdc4901ad95e9858c4764338b596"
# moby/buildkit, linux/amd64. The build record names only the Dockerfile frontend (1.27.0 for 0.19.1), which patch
# releases of BuildKit share. v0.33.1 is from the log of upstream's release job, kept 90 days: read it for each new
# release. For a frontend not listed here the newest one is used, and only a match counts.
buildkit_for() {
  case "$1" in
    1.27.0) BUILDKIT_VERSION="v0.33.1" FRONTEND="1.27.0" BUILDKIT="98cc6a3fc46220d00f8224ae483f3274fc874e9be8d7dd1e2e2c5481209228b5" ;;
    *) BUILDKIT_VERSION="v0.35.2" FRONTEND="1.29.0" BUILDKIT="8733a13224e377fe2559853a728b8fe73f07aa810a159bfd8120b0e83750c483" ;;
  esac
  BUILDKIT="docker.io/moby/buildkit@sha256:${BUILDKIT}"
}
# sha256 of upstream's build steps in 0.19.1: docker-release.yml up to its jobs, and its whole job "docker". Of the
# GitHub actions only the major version counts.
RECIPE_SHA256="753a19a5780ed436d7ce0107986b381f9e9f095f78f5d1214805c4f39c341ec7"
# ws-buildlock 0.5.1
BUILDLOCK_REV="b4baf123149b996da37f6228051dee5725e77f7d"
BUILDLOCK_SHA256="b6fd96c054761bece504948c85a2a51c05e29188dfcbc4765b01185ce436b21d"

usage() {
  cat <<'USAGE'
thunderhub-v0.2.0_build.sh - verify the ThunderHub Docker image (linux/amd64)

  --version   Required. Release, e.g. 0.19.1 (git tag v0.19.1, image apotdevin/thunderhub:0.19.1)
  --type      Optional. standard (the default) or base (image base-VERSION, built for the address path /thub)
  --arch      Optional. x86_64-linux, the only one and the default
  --binary    Optional. Archive of the official image (docker save, podman save or OCI).
              Without it the image is downloaded from Docker Hub

Example: thunderhub-v0.2.0_build.sh --version 0.19.1 --arch x86_64-linux --type standard
USAGE
}

# ---- Arguments ----------------------------------------------------------------
VERSION="" BINARY="" TYPE="" ARCH_ARG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) ws_require_value "$1" "${2:-}"; VERSION="$2";  shift 2 ;;
    --binary)  ws_require_value "$1" "${2:-}"; BINARY="$2";   shift 2 ;;
    --type)    ws_require_value "$1" "${2:-}"; TYPE="$2";     shift 2 ;;
    --arch)    ws_require_value "$1" "${2:-}"; ARCH_ARG="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done

ws_refuse_root
[[ -n "$VERSION" ]] || { usage; ws_invalid "--version is required"; }
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?(-[A-Za-z0-9.]+)?$ ]] || ws_invalid "invalid --version '$VERSION' (expected e.g. 0.19.1)"
TAG="v${VERSION}"
[[ -z "$ARCH_ARG" || "$ARCH_ARG" == "$ARCH" ]] || ws_invalid "--arch must be ${ARCH} (got '${ARCH_ARG}'); the arm64 image is not tested"
case "${TYPE:=standard}" in
  standard) IMAGE_TAG="$VERSION" WANT_ARGS="" BUILD_ARGS=() ;;
  base) IMAGE_TAG="base-${VERSION}" WANT_ARGS="build-arg:BASE_PATH=/thub" BUILD_ARGS=(--opt "build-arg:BASE_PATH=/thub") ;;
  *) ws_invalid "--type must be standard or base (got '${TYPE}')" ;;
esac
if [[ -n "$BINARY" ]]; then
  [[ -f "$BINARY" ]] || ws_invalid "--binary is not a file: $BINARY"
  BINARY="$(readlink -f "$BINARY")"
fi
[[ "$(uname -m)" == x86_64 ]] || ws_no_verdict "this host is $(uname -m); upstream builds on Linux x86_64"

ws_install_traps
ws_results_init
ws_engine
ws_workspace "$APP_ID" "$VERSION" "$TYPE"
W="$WS_WORKDIR"
H="${W}/src"
DIFF_FILE="${W}/diff_full.txt"
RUN_TAG="$(ws_sanitize "${VERSION}-${TYPE}-${WS_RUN_ID}")"
mkdir "${W}/official" "${W}/built" "${W}/src" "${W}/temp" "${W}/build-lock"
: > "$DIFF_FILE"

# ---- Python helper (runs in the tools container) --------------------------------------
# img.py COMMAND: exit 20 network or registry, 21 not found, 22 a check failed (reason on stdout).
cat > "${W}/temp/img.py" <<'PY'
import collections, gzip, hashlib, json, os, re, sys, tarfile, time, urllib.error, urllib.request
O, B = "/w/official/", "/w/built/"
IDX = "application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json"
MAN = "application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json"
def die(code, why): print(why); sys.exit(code)
def sha(b): return "sha256:" + hashlib.sha256(b).hexdigest()
def load(f): return json.load(open(f))
def http(url, headers, use):   # headers: a function, so that every try can have a fresh token
    for n in range(4):
        r = urllib.request.Request(url)
        for k, v in headers().items(): r.add_unredirected_header(k, v)   # no token to the storage host
        try:
            with urllib.request.urlopen(r, timeout=120) as f: return use(f)
        except urllib.error.HTTPError as e:
            if e.code == 404: die(21, "not found: " + url)
            why = "HTTP %d" % e.code
        except (OSError, EOFError) as e: why = repr(e)
        time.sleep(3 * n + 1)
    die(20, "download failed (%s): %s" % (why, url))
class Registry:   # Docker Hub; its tokens last 5 minutes, so an older one is replaced
    def __init__(self, repo): self.repo, self.token, self.until = repo, "", 0
    def head(self):
        if time.time() > self.until:
            u = "https://auth.docker.io/token?service=registry.docker.io&scope=repository:%s:pull" % self.repo
            self.token = json.loads(http(u, dict, lambda f: f.read()))["token"]; self.until = time.time() + 200
        return {"Authorization": "Bearer " + self.token, "Accept": IDX + ", " + MAN}
    def get(self, kind, ref, use=lambda f: f.read()):
        b = http("https://registry-1.docker.io/v2/%s/%s/%s" % (self.repo, kind, ref), self.head, use)
        if ref.startswith("sha256:") and isinstance(b, bytes) and sha(b) != ref: die(20, "wrong sha256 from the registry: " + ref)
        return b
def save(name, b): open(O + name, "wb").write(b); return json.loads(b)
def amd64(idx):
    m = [m["digest"] for m in idx.get("manifests", []) if (m["platform"].get("os"), m["platform"].get("architecture")) == ("linux", "amd64")]
    if len(m) != 1: die(22, "%d linux/amd64 images in the index, not one" % len(m))
    return m[0]

# official REPO TAG: index, amd64 manifest, config, build record. Prints the facts bash needs.
def official(repo, tag):
    r = Registry(repo); b = r.get("manifests", tag); idx = save("index.json", b); a = amd64(idx)
    m = save("manifest.json", r.get("manifests", a)); c = save("config.json", r.get("blobs", m["config"]["digest"]))
    if len(m["layers"]) != len(c["rootfs"]["diff_ids"]): die(22, "manifest and config name different numbers of layers")
    att = [x["digest"] for x in idx["manifests"] if (x.get("annotations") or {}).get("vnd.docker.reference.digest") == a]
    if len(att) != 1: die(22, "the official image has no build record: the base images it was built on are unknown")
    p = [l for l in json.loads(r.get("manifests", att[0]))["layers"] if "slsa.dev/provenance" in (l.get("annotations") or {}).get("in-toto.io/predicate-type", "")]
    if len(p) != 1: die(22, "the official image has no build record: the base images it was built on are unknown")
    rec = save("build-record.json", r.get("blobs", p[0]["digest"]))
    if not any("sha256:" + s["digest"].get("sha256", "") == a for s in rec["subject"]): die(22, "the build record is about another image")
    d = rec["predicate"].get("buildDefinition")
    if not d: die(22, "the build record has a format this script does not know")
    q = d["externalParameters"]["request"]; q = [q, (q.get("root") or {}).get("request") or {}]
    args = {k: v for x in q for k, v in (x.get("args") or {}).items()}
    print("INDEX=%s\nAMD64=%s\nCONFIG=%s" % (sha(b), a, m["config"]["digest"]))
    print("REVISION=%s\nREC_FRONTEND=%s" % (args.get("vcs:revision", "none"), d["internalParameters"].get("dockerfileVersion", "unknown")))
    print("REC_ARGS=%s" % ",".join("%s=%s" % (k, " ".join(str(v).split())) for k, v in sorted(args.items()) if not k.startswith("vcs:")))

# bases: the images of the Dockerfile's FROM lines with the digests in the build record; the last one is the base.
def bases():
    deps = {}
    for x in load(O + "build-record.json")["predicate"]["buildDefinition"].get("resolvedDependencies", []):
        m = re.match(r"pkg:docker/([^@?]+)@([^?]+)", x["uri"])
        if m: deps["%s:%s" % m.groups()] = x["digest"]["sha256"]
    stages, used, last = {}, [], ""
    for l in open("/w/src/Dockerfile"):
        m = re.match(r"\s*FROM\s+(?:--platform=\S+\s+)?(\S+)(?:\s+AS\s+(\S+))?\s*$", l, re.I)
        if not m: continue
        last = stages.get(m[1].lower(), m[1])
        if m[1].lower() not in stages and m[1] not in used: used.append(m[1])
        if m[2]: stages[m[2].lower()] = last
    if not used or set(used) != set(deps): die(22, "the Dockerfile uses %s, the build record names %s" % (sorted(used), sorted(deps)))
    for u in used: print(u, deps[u], "final" if u == last else "builder")

# layers [ARCHIVE]: the official layers, unpacked to official/N.tar and checked against the config.
def unzip(src, dst):   # copies src to dst, unpacked if gzip; returns the sha256 before and after
    raw, out = hashlib.sha256(), hashlib.sha256()
    class T:
        def read(self, n=-1): b = src.read(n); raw.update(b); return b
    t = T(); first = t.read(2); gz = first == b"\x1f\x8b"
    class P:
        def read(self, n=-1):
            nonlocal first
            if first: b, first = first, b""; return b
            return t.read(n)
    f = gzip.GzipFile(fileobj=P()) if gz else P()
    with open(dst, "wb") as o:
        while True:
            b = f.read(1 << 20)
            if not b: break
            out.update(b); o.write(b)
    while t.read(1 << 20): pass
    return "sha256:" + raw.hexdigest(), "sha256:" + out.hexdigest()
def layers(archive=None):
    m, c = load(O + "manifest.json"), load(O + "config.json"); want = c["rootfs"]["diff_ids"]
    if archive:
        found, cfg = {}, False
        try:
            with tarfile.open(archive) as t:
                for x in t:
                    if not x.isreg(): continue
                    raw, out = unzip(t.extractfile(x), O + "part"); cfg = cfg or raw == m["config"]["digest"]
                    if out in want: os.replace(O + "part", O + out[7:]); found[out] = 1
        except (tarfile.TarError, OSError, EOFError) as e: die(22, "it cannot be read as an image archive: %s" % e)
        if not cfg: die(22, "it does not hold the image " + m["config"]["digest"])
        if set(found) != set(want): die(22, "%d of %d layers are missing or altered" % (len(set(want) - set(found)), len(set(want))))
    else:
        r = Registry(sys.argv[2])
        for l, d in zip(m["layers"], want):
            raw, out = r.get("blobs", l["digest"], lambda f: unzip(f, O + "part"))
            if (raw, out) != (l["digest"], d): die(20, "wrong sha256 from the registry: layer " + l["digest"])
            os.replace(O + "part", O + d[7:])
    for i, d in enumerate(want): os.path.exists(O + "%d.tar" % i) or os.link(O + d[7:], O + "%d.tar" % i)
    for d in set(want): os.unlink(O + d[7:])
    if os.path.exists(O + "part"): os.unlink(O + "part")
    print("%d layers, each with the sha256 in the official config" % len(want))

# base IMAGE DIGEST: are the first layers of the official image those of that image on Docker Hub? Prints how many.
def base(image, digest):
    repo = image.rsplit(":", 1)[0]
    if "." in repo.split("/")[0]: die(22, "%s is not on Docker Hub" % image)
    r = Registry(repo if "/" in repo else "library/" + repo)
    ls = [l["digest"] for l in json.loads(r.get("manifests", amd64(json.loads(r.get("manifests", "sha256:" + digest)))))["layers"]]
    off = [l["digest"] for l in load(O + "manifest.json")["layers"]]
    print(len(ls), "yes" if off[:len(ls)] == ls else "no")

# ours: checks the image BuildKit wrote and unpacks its layers to built/N.tar. MISSING: see HALVES.
HALVES = {"app/dist/main.js": "server", "app/src/client/dist/index.html": "web client"}
def ours():
    with tarfile.open(B + "image.tar") as t:
        def blob(d):
            b = t.extractfile("blobs/sha256/" + d[7:]).read()
            if sha(b) != d: die(22, "damaged blob in our image: " + d)
            return b
        a = amd64(json.loads(t.extractfile("index.json").read())); mb = blob(a); m = json.loads(mb); cb = blob(m["config"]["digest"])
        open(B + "manifest.json", "wb").write(mb); open(B + "config.json", "wb").write(cb)
        for i, (l, d) in enumerate(zip(m["layers"], json.loads(cb)["rootfs"]["diff_ids"], strict=True)):
            if unzip(t.extractfile("blobs/sha256/" + l["digest"][7:]), B + "%d.tar" % i) != (l["digest"], d): die(22, "damaged layer in our image: " + l["digest"])
    names = set()
    for i in range(len(m["layers"])):
        with tarfile.open(B + "%d.tar" % i) as t: names.update(t.getnames())
    print("OURS=%s\nOURS_CONFIG=%s\nMISSING=%s" % (a, m["config"]["digest"], ", ".join(v for k, v in HALVES.items() if k not in names)))

# compare NBASE: every file of both images, by part. Evidence only.
PARTS = ["node_modules", "server (dist)", "web client (src/client/dist)", "other files in /app", "base image", "other steps"]
STEPS = {"/app/node_modules/": PARTS[0], "/app/dist/": PARTS[1], "/app/src/client/dist/": PARTS[2], "/app/package.json": PARTS[3], "/app/drizzle/": PARTS[3]}
class Image:
    def __init__(self, d, nbase):
        self.m, self.c = load(d + "manifest.json"), load(d + "config.json")
        self.files = {p: {} for p in PARTS}; self.layers = {p: [] for p in PARTS}; self.native = {}; self.pk = {}
        steps = [h.get("created_by", "") for h in self.c["history"] if not h.get("empty_layer")]
        for i, (l, diff, by) in enumerate(zip(self.m["layers"], self.c["rootfs"]["diff_ids"], steps, strict=True)):
            if i < nbase: p = "base image"
            elif by.startswith("WORKDIR"): p = PARTS[3]
            elif by.startswith("COPY ") and by.split()[1] in STEPS: p = STEPS[by.split()[1]]
            else: p = "other steps"
            self.layers[p].append((l["digest"], diff))
            tar = d + "%d.tar" % i
            with tarfile.open(tar) as t:
                for x in t:
                    h = ""
                    if x.isreg():
                        s = t.extractfile(x).read(); h = hashlib.sha256(s).hexdigest()
                        if p == PARTS[0] and s[:4] in (b"\x7fELF", b"\0asm"): self.native[x.name] = h
                        if x.name == "app/node_modules/.package-lock.json": self.pk = {k: v.get("version", "?") for k, v in json.loads(s)["packages"].items()}
                    xa = sorted((k, v) for k, v in x.pax_headers.items() if k.startswith("SCHILY.xattr."))
                    self.files[p][x.name] = dict(what=(x.type, x.linkname, h), meta=("%o" % x.mode, x.uid, x.gid, xa), time=x.mtime, sha=h)
def compare(nbase):
    a, b = Image(O, int(nbase)), Image(B, int(nbase)); full, summary = [], []
    for p in PARTS:
        x, y = a.files[p], b.files[p]
        if not x and not y: continue
        n, times = collections.Counter(), []
        for f in sorted(set(x) | set(y)):
            u, v = x.get(f), y.get(f)
            if not u or not v: n["only in " + ("the official image" if u else "ours")] += 1; full.append("[%s] only in %s: %s" % (p, "the official image" if u else "ours", f)); continue
            if u["what"] != v["what"]:
                n["other content"] += 1
                full.append("[%s] content: %s (official %s, ours %s)" % (p, f, u["sha"] or u["what"][1], v["sha"] or v["what"][1]))
            elif u["meta"] != v["meta"]: n["other mode or owner"] += 1; full.append("[%s] mode, owner, attributes: %s (official %s, ours %s)" % (p, f, u["meta"], v["meta"]))
            elif u["time"] != v["time"]: n["only another file time"] += 1; times.append("[%s] file time only: %s" % (p, f))
            else: n["identical"] += 1
        full += times
        la, lb = a.layers[p], b.layers[p]
        if la == lb: s = "layer%s identical" % ("s" if len(la) > 1 else "")
        elif [z[1] for z in la] == [z[1] for z in lb]: s = "layers with the same content but packed differently (that is our builder, not the source)"
        else: s = "%d of %d layers differ" % (sum(z not in lb for z in la), len(la))
        order = ["identical", "only another file time", "other content", "other mode or owner", "only in the official image", "only in ours"]
        summary.append("%s: %s. Files and folders: %s." % (p, s, ", ".join("%d %s" % (n[k], k) for k in order if n[k])))
    pk = ["%s official %s, ours %s" % (k, a.pk.get(k, "none"), b.pk.get(k, "none")) for k in sorted(set(a.pk) | set(b.pk)) if a.pk.get(k) != b.pk.get(k)]
    summary.append("npm packages in the image: " + ("the same %d in both, by version." % len(a.pk) if not pk else "%d of %d differ: %s." % (len(pk), len(a.pk), "; ".join(pk[:8]) + ("; more in the full list" if len(pk) > 8 else ""))))
    def plain(c):
        c = json.loads(json.dumps(c)); c.pop("created", None); c["rootfs"].pop("diff_ids")
        for h in c["history"]: h.pop("created", None)
        return c
    u, v = plain(a.c), plain(b.c); k = sorted(k for k in set(u) | set(v) if u.get(k) != v.get(k))
    summary.append("Image settings and build steps: " + ("the same, except the build times." if not k else "different in %s." % ", ".join(k)))
    full = ["[packages] " + x for x in pk] + ["[settings] %s: official %s, ours %s" % (x, json.dumps(u.get(x)), json.dumps(v.get(x))) for x in k] + full
    real = [x for x in full if "] file time only: " not in x]
    open("/w/diff_full.txt", "w").write("".join(x + "\n" for x in real + [x for x in full if "] file time only: " in x]))
    open("/w/summary.txt", "w").write("".join(x + "\n" for x in summary))
    pkg = lambda f: re.match(r"((?:@[^/]+/)?[^/]+)", f.rsplit("node_modules/", 1)[1])[1]
    by = {}
    for f in b.native: by.setdefault(pkg(f), []).append(a.native.get(f) == b.native[f])
    open("/w/parts.txt", "w").write("%d native programs in node_modules (ELF or WebAssembly files), %d of them the same in the official image: %s.\n" % (
        len(b.native), sum(map(sum, by.values())), ", ".join("%s (%d)" % (k, len(v)) for k, v in sorted(by.items())) or "none"))
globals()[sys.argv[1]](*(sys.argv[3:] if sys.argv[1] == "layers" else sys.argv[2:]))
PY

# ---- Containers -----------------------------------------------------------------
# "tools" fetches and compares (the workspace is /w). "build" runs BuildKit; it sees only the source (read-only) and
# built/. BuildKit keeps its data in an anonymous volume, which goes away only with `rm -v`: see ws_cleanup_hook.
ws_section "Containers"
pull() { ws_ctr pull --platform linux/amd64 "$1" > /dev/null || ws_no_verdict "could not pull $1"; }
pull "$IMAGE"
WS_CHOWN_IMAGE="$IMAGE"
TOOLS="ws-thunderhub-${RUN_TAG}-tools" CTR="ws-thunderhub-${RUN_TAG}-build"
RC=0 BG_PID="" TAIL_PID=""
# Called first by the library's EXIT trap, so a stop ends a running build at once.
ws_cleanup_hook() {
  local p
  for p in "$BG_PID" "$TAIL_PID"; do [[ -z "$p" ]] || kill -TERM "$p" 2>/dev/null || true; done
  ws_ctr rm -f -v "$CTR" &> /dev/null || true
}
ws_track_container "$TOOLS"
ws_track_container "$CTR"
ws_ctr run -d --name "$TOOLS" --stop-signal KILL --platform linux/amd64 -v "$W:/w" -w /w -e HOME=/w -e GIT_TERMINAL_PROMPT=0 \
  ${BINARY:+-v "$BINARY:/given.tar:ro"} --entrypoint sleep "$IMAGE" infinity > /dev/null || ws_no_verdict "could not start the container $TOOLS"
echo "$IMAGE as $TOOLS"
# in_tools / in_ctr SCRIPT ARGS...: a shell in the tools or the build container.
in_tools() { local s="$1"; shift; ws_ctr exec "$TOOLS" bash -c "$s" bash "$@" < /dev/null; }
in_ctr() { local s="$1"; shift; ws_ctr exec "$CTR" sh -c "$s" sh "$@" < /dev/null; }
# img WHAT COMMAND ARGS...: img.py; its output in OUT. Not found is invalid input, any other failure is no verdict.
img() {
  local what="$1" rc=0
  shift
  OUT="$(in_tools 'python3 temp/img.py "$@"' "$@")" || rc=$?
  case "$rc" in
    0) ;;
    21) ws_invalid "${what}: ${OUT}" ;;
    20|22) ws_no_verdict "${what}: ${OUT}" ;;
    *) ws_no_verdict "${what}: unexpected failure (exit ${rc})" ;;
  esac
}
fact() { sed -n "s/^$1=//p" <<< "$OUT"; }
in_tools 'git config --system safe.directory "*" && git --version && python3 --version' || ws_no_verdict "could not set up git in $TOOLS"

# ---- Official image ---------------------------------------------------------------
ws_section "Official image"
img "official image ${HUB}:${IMAGE_TAG}" official "$HUB" "$IMAGE_TAG"
INDEX="$(fact INDEX)" AMD64="$(fact AMD64)" CONFIG="$(fact CONFIG)" REVISION="$(fact REVISION)" REC_FRONTEND="$(fact REC_FRONTEND)" REC_ARGS="$(fact REC_ARGS)"
for i in "$INDEX" "$AMD64" "$CONFIG"; do [[ "$i" =~ ^sha256:[0-9a-f]{64}$ ]] || ws_no_verdict "the registry gave no sha256 digest ('${i}')"; done
echo "docker.io/${HUB}:${IMAGE_TAG}"
echo "linux/amd64:   ${AMD64}  <- compared"
echo "all platforms: ${INDEX}  (index; not compared)"
echo "Build record:  commit ${REVISION}, Dockerfile frontend ${REC_FRONTEND} (made by upstream's BuildKit, not signed)"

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
[[ "$REVISION" == "$COMMIT" ]] || ws_no_verdict "the official image was built from ${REVISION}, but ${TAG} is ${COMMIT}: a person must look at this first"

# ---- Upstream's recipe -------------------------------------------------------------
ws_section "Upstream's recipe"
WF="${H}/.github/workflows/docker-release.yml"
for f in "$WF" "${H}/Dockerfile"; do
  [[ -f "$f" ]] || ws_no_verdict "${TAG} has no ${f#"$H"/}: upstream built this release another way, this script does not know it"
done
RECIPE_NEW=""   # set when upstream builds in a way this script does not know: then only a match counts
got="$(awk '/^jobs:/ {j = 1} !j {print; next} /^  [^ ]/ {p = /^  docker:$/} p' "$WF" | sed -E 's/(uses: [^@ ]+@v[0-9]+)[.0-9]*$/\1/' | sha256sum | cut -d' ' -f1)"
[[ "$got" == "$RECIPE_SHA256" ]] || RECIPE_NEW="upstream's build steps at ${TAG} are not the ones of 0.19.1"
[[ "$REC_ARGS" == "$WANT_ARGS" ]] || RECIPE_NEW="${RECIPE_NEW:+$RECIPE_NEW; }the build record names other build settings (${REC_ARGS:-none}) than type ${TYPE} has (${WANT_ARGS:-none})"
buildkit_for "$REC_FRONTEND"
[[ "$REC_FRONTEND" == "$FRONTEND" ]] || RECIPE_NEW="${RECIPE_NEW:+$RECIPE_NEW; }upstream's BuildKit had Dockerfile frontend ${REC_FRONTEND}, ours has ${FRONTEND}"
! grep -qiE '^# *syntax *=' "${H}/Dockerfile" || RECIPE_NEW="${RECIPE_NEW:+$RECIPE_NEW; }the Dockerfile names its own frontend"
[[ -z "$RECIPE_NEW" ]] || ws_warn "${RECIPE_NEW}: only a match will count; anything else ends with no verdict"
img "base images" bases
CONTEXTS=() BASE="" BASE_DIGEST="" BASES=""
while read -r name digest role; do
  CONTEXTS+=(--opt "context:${name}=docker-image://${name%:*}@sha256:${digest}")
  BASES+="${BASES:+, }${name}@sha256:${digest}"
  echo "${role}: ${name}, pinned to sha256:${digest} (from the build record)"
  [[ "$role" != final ]] || BASE="$name" BASE_DIGEST="$digest"
done <<< "$OUT"
img "base image ${BASE}" base "$BASE" "$BASE_DIGEST"
read -r NBASE BASE_OK <<< "$OUT"
if [[ "$BASE_OK" == yes ]]; then BASE_TEXT="the first ${NBASE} layers of the official image are those of ${BASE} on Docker Hub, by sha256"
else BASE_TEXT="the first layers of the official image are NOT those of ${BASE} on Docker Hub"; ws_warn "$BASE_TEXT"; fi
echo "Base image: ${BASE_TEXT}"

ws_section "Official layers"
if [[ -n "$BINARY" ]]; then
  echo "Using the given file: $BINARY"
  img "the given file is not the official linux/amd64 image of ${IMAGE_TAG}" layers "$HUB" /given.tar
else
  img "official layers" layers "$HUB"
fi
echo "$OUT"

# ---- Build --------------------------------------------------------------------
ENGINE=("$WS_ENGINE")
[[ "$WS_ENGINE" != podman ]] || ENGINE+=(--cgroup-manager=cgroupfs)
# logged LOG SCRIPT ARGS...: sh in the build container, in the background, to LOG and shown live; exit code in RC.
logged() {
  local log="$1"
  shift
  RC=0
  : > "$log" || ws_no_verdict "could not write the log $log"
  "${ENGINE[@]}" exec "$CTR" sh -c "$1" sh "${@:2}" > "$log" 2>&1 < /dev/null & BG_PID=$!
  tail -n +1 -f --pid="$BG_PID" "$log" & TAIL_PID=$!
  wait "$BG_PID" || RC=$?
  wait "$TAIL_PID" 2>/dev/null || true
  BG_PID="" TAIL_PID=""
}
# failure_kind LOG: "infra: line", "source: line" or "unknown". Only a Vite error is the source's fault, and only when
# nothing in the log points at the network, a registry, a package, disk, memory or file handles. Vite reports running
# out of file handles as "failed to resolve import", so every import it cannot resolve counts as infra too. A
# TypeScript error in the server never gives ftbfs: nest still writes dist/main.js, so the image is built and compared.
failure_kind() {
  local hit
  hit="$(grep -m1 -E '[Cc]ould not resolve (host|")|Temporary failure|no such host|[Cc]onnection (refused|reset|timed out|aborted)|dial tcp|i/o timeout|TLS handshake|Network is unreachable|unexpected (EOF|status)|[Ff]ailed to (resolve|copy|do request)|E(AI_AGAIN|CONN[A-Z]+|NOTFOUND|TIMEDOUT|INTEGRITY|MFILE|NFILE|NOMEM|NOSPC)\b|npm (error|ERR!) (network|code E[0-9]+)|ERROR: unable to select packages|temporary error \(try again|No space left|[Cc]annot allocate memory|heap out of memory|Killed|exit code: 137|signal 9|SIGKILL|operation not permitted' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "infra: ${hit:0:160}"; return 0; fi
  hit="$(grep -m1 -E 'error during build:' "$1" || true)"
  if [[ -n "$hit" ]]; then echo "source: ${hit:0:160}"; return 0; fi
  echo unknown
}
# failed WHAT: ftbfs, or no verdict and the end of the run.
failed() {
  FTBFS_KIND="$(failure_kind "${W}/build.log")"
  [[ "$FTBFS_KIND" == source:* ]] || ws_no_verdict "$1, not shown to be the source's fault (${FTBFS_KIND}). See ${W}/build.log"
  [[ -z "$RECIPE_NEW" ]] || ws_no_verdict "$1 (${FTBFS_KIND}), but ${RECIPE_NEW}: check that first. See ${W}/build.log"
  ws_error "$1: ${FTBFS_KIND}"
  VERDICT=ftbfs
}

ws_section "BuildKit ${BUILDKIT_VERSION}"
pull "$BUILDKIT"
[[ "$WS_ENGINE" != docker ]] || ws_warn "docker: BuildKit's container is privileged, so the build has root rights on this host"
# With podman's default of 1024 open files Vite fails with a false import error.
NOFILE="$(ulimit -Hn)"
[[ "$NOFILE" != unlimited && "$NOFILE" -lt 65536 ]] || NOFILE=65536
ws_ctr run -d --name "$CTR" --stop-signal KILL --platform linux/amd64 --privileged --ulimit "nofile=${NOFILE}:${NOFILE}" -v "$H:/checkout:ro" -v "$W/built:/out" \
  "$BUILDKIT" --oci-worker-gc=false > /dev/null || ws_no_verdict "could not start BuildKit in a privileged container ($CTR)"
in_ctr 'n=0; until buildctl debug workers > /dev/null 2>&1; do n=$((n + 1)); [ "$n" -lt 60 ] || exit 1; sleep 1; done; buildctl --version' \
  || { ws_ctr logs "$CTR" 2>&1 | tail -n 5; ws_no_verdict "BuildKit does not answer; this host may not allow it in a container"; }
# A copy with the file modes of GitHub's runner: a default ACL on the workspace (as on ABS) makes files 664.
in_ctr 'umask 022 && cp -r /checkout /src' || ws_no_verdict "could not copy the source into $CTR"

ws_section "Image (upstream's Dockerfile, linux/amd64, type ${TYPE})"
logged "${W}/build.log" 'exec buildctl build --progress=plain --frontend dockerfile.v0 --local context=/src --local dockerfile=/src \
  --opt platform=linux/amd64 --output type=oci,dest=/out/image.tar "$@"' "${BUILD_ARGS[@]}" "${CONTEXTS[@]}"
VERDICT="" FTBFS_KIND="" OURS="N/A" OURS_CONFIG=""
if [[ "$RC" != 0 ]]; then
  [[ "$RC" -lt 125 ]] || ws_no_verdict "container engine failure (exit ${RC}) during the build"
  failed "the build failed"
else
  img "our image" ours
  OURS="$(fact OURS)" OURS_CONFIG="$(fact OURS_CONFIG)" MISSING="$(fact MISSING)"
  # Upstream builds both halves with "a & b & wait", which hides the failure of one.
  [[ -z "$MISSING" ]] || failed "the build left out: ${MISSING}"
fi

# ---- build-lock.json (#1000; never changes the verdict) ------------------------------
# The list npm wrote in upstream's stage "deps", before "npm prune". Read with one more stage on a copy of the
# Dockerfile, after the image is done; BuildKit still has every step, so nothing is built again.
ws_section "Build record (ws-buildlock)"
BUILD_LOCK=""
if in_ctr '{ cat /src/Dockerfile; printf "\nFROM scratch AS ws-lock\nCOPY --from=deps /app/package-lock.json /app/node_modules/.package-lock.json /\n"; } > /tmp/Dockerfile &&
    buildctl build --progress=plain --frontend dockerfile.v0 --local context=/src --local dockerfile=/tmp --opt platform=linux/amd64 \
    --opt target=ws-lock --output type=local,dest=/out/lock "$@"' "${CONTEXTS[@]}" > "${W}/build-lock.log" 2>&1 &&
  in_tools 'mkdir -p temp/lock/node_modules && cp built/lock/package-lock.json temp/lock/ && cp built/lock/.package-lock.json temp/lock/node_modules/ &&
    curl -fsSL --max-time 60 -o temp/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/$1/scripts/rb/ws-buildlock.sh" &&
    echo "$2  temp/ws-buildlock.sh" | sha256sum -c --quiet - &&
    bash temp/ws-buildlock.sh --out build-lock --src temp/lock --app-id "$3" --version "$4" --platform linux --commit "$5"' \
    "$BUILDLOCK_REV" "$BUILDLOCK_SHA256" "$APP_ID" "$VERSION" "$COMMIT" >> "${W}/build-lock.log" 2>&1; then
  N="$(in_tools 'python3 -c "import json; print(len(json.load(open(\"build-lock/build-lock.json\"))[\"artifacts\"]))"' 2>/dev/null || echo 0)"
  [[ "$N" == 0 ]] || BUILD_LOCK="${W}/build-lock/build-lock.json"
fi
if [[ -n "$BUILD_LOCK" ]]; then LOCK_TEXT="build-lock.json: ${N} npm packages installed by the build, sha256 $(ws_sha256 "$BUILD_LOCK")"; ws_ok "$LOCK_TEXT"
else LOCK_TEXT="build-lock.json: none in this run"; ws_warn "${LOCK_TEXT}; see ${W}/build-lock.log. The verdict is unaffected"; fi

# ---- Compare ------------------------------------------------------------------
if [[ -z "$VERDICT" ]]; then
  ws_section "Compare"
  [[ "$OURS" =~ ^sha256:[0-9a-f]{64}$ ]] || ws_no_verdict "our image has no sha256 digest ('${OURS}')"
  if [[ "$OURS" == "$AMD64" ]]; then VERDICT=reproducible; ws_ok "the image digest is identical"
  else VERDICT=not_reproducible; ws_warn "the image digest differs"; fi
  img "file comparison" compare "$NBASE"
  cat "${W}/summary.txt"
  cat "${W}/parts.txt"
  if [[ "$VERDICT" == not_reproducible ]]; then
    # The config holds the sha256 of every unpacked layer: with the same config only the packing can differ.
    [[ "$OURS_CONFIG" != "$CONFIG" ]] || ws_no_verdict "every file, time and setting is identical, only the packing of the layers differs: that is our BuildKit, not the source"
    [[ -z "$RECIPE_NEW" ]] || ws_no_verdict "the image differs (${OURS}, official ${AMD64}), but ${RECIPE_NEW}: check that first. Differences: ${DIFF_FILE}"
  fi
fi

# ---- Verdict -------------------------------------------------------------------
case "$VERDICT" in
  reproducible) DIFF_TEXT="(none: the linux/amd64 image digest is identical)" ;;
  ftbfs) DIFF_TEXT="Build failed: ${FTBFS_KIND}" ;;
  *) DIFF_TEXT="The linux/amd64 image digest differs."$'\n'"$(ws_diff_preview "$DIFF_FILE")" ;;
esac
NOTES="ThunderHub ${VERSION}, type ${TYPE}, Docker image ${HUB}:${IMAGE_TAG}, linux/amd64 only: ${TAG} (${COMMIT}, ${TAG_TYPE} tag), upstream's Dockerfile unchanged, built with BuildKit ${BUILDKIT_VERSION}.
Base image pinned by the digest in upstream's build record (not signed): ${BASES}. Checked: ${BASE_TEXT}."
if [[ "$VERDICT" == ftbfs ]]; then NOTES+=$'\n'"Build failed: ${FTBFS_KIND}"
else
  NOTES+=$'\n'"Compared: the image digest. Official ${AMD64}, ours ${OURS}.
File by file, for information only:
$(cat "${W}/summary.txt")
Taken ready-made and not rebuilt: Node and all npm packages, among them $(cat "${W}/parts.txt")"
  [[ -z "$RECIPE_NEW" ]] || NOTES+=$'\n'"${RECIPE_NEW}; the image digest is identical all the same."
fi
NOTES+=$'\n'"${LOCK_TEXT}.
Not covered: the arm64 image; LND, the separate node that holds the keys and the coins. Digest of all platforms together, not compared: ${INDEX}."

ws_section "Image digests"
echo "official  ${AMD64}"
echo "ours      ${OURS}"

echo
ws_results_block "$APP_ID" "N/A" "$VERSION" "N/A" "$VERDICT" "${AMD64#sha256:}" "$COMMIT" "$DIFF_TEXT"
echo
echo "----- Signatures -----"
echo "Source: tag ${TAG}, ${TAG_TYPE}; tag object ${TAG_SIG}; commit ${COMMIT_SIG}; not checked against a key"
echo "Image:  no signature looked for; the build record is not signed"
echo "----- Hashes -----"
echo "appHash is the digest of the official linux/amd64 image: use this one."
echo "Not to be published as the app's hash: ${INDEX} (all platforms), ${CONFIG} (config, shown by docker as the image ID)"
[[ -z "$BUILD_LOCK" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK}"
ws_write_yaml "$VERDICT" "$NOTES" "${AMD64#sha256:}"
[[ "$VERDICT" == reproducible ]] || exit "$WS_EXIT_FAIL"
