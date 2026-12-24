#!/usr/bin/env bash
# schildbach-v0.3.0_build.sh - reproducible-build check of Bitcoin Wallet APKs
# Version:          v0.3.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-24
# Project:          https://gitlab.com/bitcoin-wallet/bitcoin-wallet
# App ID:           de.schildbach.wallet
# License: MIT. Changelog: script-notes/android/de.schildbach.wallet/changelog.md
#
# Steps: read the supplied APK(s), or with --version only download the developer-signed APK that F-Droid
# hosts; name the source by signer; clone the release tag; build the build-stage of the tag's own
# build.Containerfile; compare each supplied APK entry by entry; write COMPARISON_RESULTS.yaml beside this
# script. Everything but this script and the library download runs in containers. No smartphone.
# The tag's Containerfile is used with two changes, saved as build/Containerfile.diff:
# - its cache mounts are removed. They would be shared with earlier runs on this machine; without them every
#   run starts with an empty Gradle cache, and what the build downloaded can be listed afterwards;
# - the base image gets its full name (docker.io/library/debian), because Podman may refuse a short one.
# Upstream (AGP 3.1.4) builds standalone APKs only. Split or universal APKs are refused as invalid input.
# Signature files that only the official APK has are accepted by name (root META-INF only).
# The build is aligned like F-Droid's recipe does (reproducible-apk-tools v0.3.0 zipalign.py --page-size 4
# --pad-like-apksigner --replace) and the official signature copied onto it (apksigcopier); it must verify
# and give the official sha256, which also covers the ZIP metadata.
# META-INF/MANIFEST.MF is accepted only if its main section equals the built manifest and every digest entry
# matches the built entry's bytes. resources.arsc differences need identical decoded res/ trees.
# Every other difference counts. Full evidence stays in the workspace.
# bitcoinj-core comes from the wallet's own developer. It is listed with its sha256, not rebuilt (#1034).
# Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict. A network or tool failure
# gives no verdict (#1036); ftbfs needs a compiler or resource error in the Gradle log.
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. This is not a
# security audit. Use only where authorized and lawful.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.3.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | awk '{print $1}')"; SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "$(basename "$SCRIPT_PATH") $SCRIPT_VERSION sha256:${SCRIPT_SHA256}"

# No -e: the library's ERR trap makes every unguarded failure no verdict.
set -uo pipefail

# ---- WalletScrutiny library (GitLab #1023), pinned by sha256: standard loader ----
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
  WS_LIB_PATH="$f" WS_LIB_TMP="$t"
  . "$f"
  [ -z "$t" ] || [ -n "${WS_LIB_MOUNT:-}" ] || rm -rf -- "$t"
  [ "${WS_LIB_LOADED_VERSION:-}" = "$WS_LIB_VERSION" ] || { echo "[FAIL] $f holds ${WS_LIB_LOADED_VERSION:-no version}, not $WS_LIB_VERSION: no verdict" >&2; exit 2; }
  echo "Library: $WS_LIB $WS_LIB_VERSION sha256: $WS_LIB_SHA256"
}
ws_lib_load

APP_ID="de.schildbach.wallet"
REPO_URL="https://gitlab.com/bitcoin-wallet/bitcoin-wallet.git"
TOOLS_BASE="docker.io/library/debian:trixie-slim@sha256:a29215f6a35e51e22adffa17f89e9d2ef06214e64a2bad10d765c46aea49f11f"
REPRO_APK_COMMIT="dc069dc4cddf6ab5162f3ed3be1bc8a14711273f"   # reproducible-apk-tools v0.3.0
REPRO_APK_ZIPALIGN_SHA256="a47596d10395e099176c7b6624f1392c7f579e888310b0552ae25fe86c2565c9"
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"      # ws-buildlock 0.5.0
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"

nov() { ws_no_verdict "$1"; }   # says nothing about the source: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --binary <apk | directory> [--version <v>]
       $(basename "$SCRIPT_PATH") --version <v>
 --binary, --apk  Official APK, or a directory holding APKs of one version and one signer.
 --version        Upstream style: 11.0, 11.01 ... With --binary: must agree with the APK. Alone: download the
                  developer-signed APK that F-Droid hosts (else F-Droid's own).
 --arch           Checked against the APK's lib/ folders; the wallet ships no native code.
 --type           Accepted, not used: this script builds the Mainnet release.
 --disorderfs     auto (default): sorted directories with rootless Podman and /dev/fuse, as F-Droid builds;
                  on: refuse to run without them; off: unsorted, as upstream's CI.
The APK's source is named by signer: developer 58dcd8a0..., F-Droid bcb4b936...; another signer is reported.
Exit codes: 0 = reproducible, 1 = differences, ftbfs or no verdict, 2 = invalid parameters.
USAGE
}

version_arg=""; binary_arg=""; arch_arg=""; sort_arg="auto"
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)      ws_require_value "$1" "${2:-}"; version_arg="${2#v}"; shift 2 ;;
    --apk|--binary) ws_require_value "$1" "${2:-}"; binary_arg="$2"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; arch_arg="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; ws_info "$1 $2 accepted, not used"; shift 2 ;;
    --disorderfs)   ws_require_value "$1" "${2:-}"; sort_arg="$2"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ "$sort_arg" =~ ^(auto|on|off)$ ]] || inv "--disorderfs must be auto, on or off"
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+\.(0|[0-9]{2})$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 11.0 or 11.03)"
[[ -n "$binary_arg" || -n "$version_arg" ]] || { usage; inv "--binary or --version is required"; }
if [[ -n "$binary_arg" ]]; then
  [[ -f "$binary_arg" || -d "$binary_arg" ]] || inv "--binary not found: ${binary_arg}"
  binary_arg="$(readlink -f "$binary_arg")"
fi
[[ "${binary_arg}${WS_CALLER_DIR}" != *[:$'\n']* ]] || inv "Paths must not contain a colon or a newline"

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine
# disorderfs needs FUSE and SYS_ADMIN in the build. Only under rootless Podman, where that capability stays
# inside the caller's user namespace.
SORT_ARGS=(); sort_note="Directory entries not sorted (as upstream's CI; F-Droid sorts them)."
rootless=""; [[ "$WS_ENGINE" != podman ]] || rootless="$(ws_ctr info --format '{{.Host.Security.Rootless}}')"
if [[ "$sort_arg" != off && "$rootless" == true && -c /dev/fuse ]]; then
  SORT_ARGS=(--device /dev/fuse --cap-add SYS_ADMIN --security-opt apparmor=unconfined)
  sort_note="Directory entries sorted with upstream's disorderfs step."
elif [[ "$sort_arg" == on ]]; then inv "--disorderfs on needs rootless Podman and /dev/fuse"; fi

# Every container is named and tracked, so the exit trap stops it if the run ends early.
CN="schildbach-${WS_RUN_ID}"
for c in fetch meta source export blget lock cmp; do ws_track_container "${CN}-${c}"; done
# shellcheck disable=SC2046
crun() { local n="${CN}-$1"; shift; ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/tmp "$@"; }
# Long steps run in the background, so a stop ends them at once: bash defers a trap while a foreground
# command runs. bg LOG COMMAND...: output also goes to LOG; returns the command's exit code.
BG=""
bg() { local rc=0 log="$1"; shift
  { "$@" 2>&1 | tee "$log" || exit "${PIPESTATUS[0]}"; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k; for k in $(ps -o pid= --ppid "$1" 2>/dev/null); do kill_tree "$k"; done; kill "$1" 2>/dev/null; return 0; }
ws_cleanup_hook() { [[ -z "$BG" ]] || kill_tree "$BG"; return 0; }

ws_workspace schildbach "${version_arg:-provided}"
WS="$WS_WORKDIR"
TOOLS_IMG="localhost/ws-schildbach-tools:${WS_RUN_ID}"; ws_track_image "$TOOLS_IMG"
BUILD_IMG="localhost/ws-schildbach-build:${WS_RUN_ID}"; ws_track_image "$BUILD_IMG"
mkdir -p "${WS}/ctx" "${WS}/official" "${WS}/download" "${WS}/build" "${WS}/output" "${WS}/comparison" "${WS}/build-lock" \
  || nov "Cannot populate workspace ${WS}"

ws_section "Tools image"
cat > "${WS}/ctx/Dockerfile" <<EOF
FROM ${TOOLS_BASE}
RUN apt-get update && apt-get install -y --no-install-recommends \\
    ca-certificates curl git python3 aapt apksigcopier apksigner apktool diffutils unzip && rm -rf /var/lib/apt/lists/*
RUN git clone --quiet --branch v0.3.0 https://github.com/obfusk/reproducible-apk-tools.git /opt/repro-apk \\
    && test "\$(git -C /opt/repro-apk rev-parse HEAD)" = ${REPRO_APK_COMMIT} \\
    && echo "${REPRO_APK_ZIPALIGN_SHA256}  /opt/repro-apk/zipalign.py" | sha256sum -c -
ENV LANG=C.UTF-8
EOF
cat > "${WS}/ctx/worker.py" <<'PY'
import base64, difflib, hashlib, json, pathlib, re, shutil, subprocess, sys, traceback, urllib.error, urllib.request, zipfile
W = pathlib.Path('/work')
APP = 'de.schildbach.wallet'
DEV = '58dcd8a0edf2a590683ba022d22a8dca5659aabf4728741a5c07af738d53db38'
FDROID = 'bcb4b93636bb10c7ddaf61aa9604ff795dfdb05fad4d9412b335682f0b612e32'
SOURCES = {DEV: 'developer-signed (upstream release key; F-Droid hosts it as _58dcd8a.apk)',
           FDROID: 'F-Droid-signed (built and signed by F-Droid)'}
CACHE_MOUNT = re.compile(r'--mount=\S*\btype=cache\b\S*[ \t]*(?:\\\n[ \t]*)?')
SIGNING = re.compile(r'META-INF/[^/]+\.(?:SF|RSA|DSA|EC)')

class Invalid(Exception):
    '''Wrong input: exit 2. Any other exception is a tool, network or host failure: exit 1, no verdict.'''

def run(args, **kw):
    return subprocess.run(args, check=True, text=True, **kw)

def output(args):
    return run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout

def sha(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1024 * 1024), b''): h.update(b)
    return h.hexdigest()

def fetch(version):
    major, minor = version.split('.')
    code = str(int(major) * 10000 + int(minor) * 100)  # 11.0 -> 110000, 11.04 -> 110400
    for name in (f'{APP}_{code}_58dcd8a.apk', f'{APP}_{code}.apk'):
        url, dest = 'https://f-droid.org/repo/' + name, W / 'download' / name
        try:
            with urllib.request.urlopen(url, timeout=120) as r, open(dest, 'wb') as f:
                shutil.copyfileobj(r, f)
                size = r.headers.get('Content-Length')
        except urllib.error.HTTPError as e:
            if e.code != 404: raise
            print('Not there:', url); continue
        if size and dest.stat().st_size != int(size): raise OSError('Incomplete download: ' + url)
        print('Downloaded', url)
        return
    raise Invalid(f'No official APK for {version} found on f-droid.org.')

def package_fields(p):
    line = next((x for x in output(['aapt', 'dump', 'badging', str(p)]).splitlines() if x.startswith('package: ')), '')
    return dict(re.findall(r"(\w+)='([^']*)'", line))

def metadata(p, name):
    try:
        with zipfile.ZipFile(p) as z: names = z.namelist()
    except zipfile.BadZipFile: raise Invalid(f'{name} is not an APK (not a ZIP file).')
    if 'AndroidManifest.xml' not in names: raise Invalid(f'{name} is not an APK (no AndroidManifest.xml).')
    fields = package_fields(p)
    if fields.get('name') != APP: raise Invalid(f'Wrong package in {name}: {fields.get("name")!r}; expected {APP}.')
    if not fields.get('versionCode', '').isdigit(): raise Invalid(f'Missing versionCode in {name}.')
    # Config splits have split=; base splits and universal APKs carry distribution metadata.
    tree = output(['aapt', 'dump', 'xmltree', str(p), 'AndroidManifest.xml'])
    if fields.get('split') or any(x in tree for x in ('com.android.vending.splits',
            'com.android.dynamic.apk.fused.modules', 'isSplitRequired', 'E: uses-split')):
        raise Invalid(f'{name} is a split or universal APK. Upstream (AGP 3.1.4) builds standalone APKs only.')
    ok, text = signature(p)
    if not ok: raise Invalid(f'The signature of {name} does not verify.')
    signers = re.findall(r'^Signer #\d+ certificate SHA-256 digest: ([0-9a-fA-F]{64})$', text, re.M)
    if not signers: raise RuntimeError(f'apksigner names no signer for {name}.')
    signer = ','.join(sorted(x.lower() for x in signers))
    return {'name': name, 'path': str(p), 'version': fields.get('versionName', ''), 'code': fields['versionCode'],
            'abis': sorted({n.split('/')[1] for n in names if n.startswith('lib/') and n.count('/') >= 2}),
            'signer': signer, 'source': SOURCES.get(signer, 'unrecognized signer ' + signer), 'hash': sha(p)}

def signature(p):
    # Only apksigner's own "DOES NOT VERIFY" means a bad signature; a crash is a tool failure.
    r = subprocess.run(['apksigner', 'verify', '--print-certs', str(p)], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode and 'DOES NOT VERIFY' not in r.stdout: raise RuntimeError('apksigner failed: ' + r.stdout[-800:])
    return r.returncode == 0, r.stdout

def prepare(selected, requested, arch):
    src = pathlib.Path('/input')
    paths = [src / selected] if selected else sorted(src.glob('*.apk'))
    if not paths: raise Invalid('The input directory contains no .apk files.')
    items = []
    for n, p in enumerate(paths):
        if not p.is_file() or any(ord(c) < 32 for c in p.name): raise Invalid(f'Not a regular APK file: {p.name!r}')
        dest = W / 'official' / f'{n:04}.apk'  # work on a copy, never on the supplied file
        shutil.copyfile(p, dest)
        items.append(metadata(dest, p.name))
    if len({(x['code'], x['version'], x['signer']) for x in items}) != 1:
        raise Invalid('The supplied APKs mix versions or signers.')
    first = items[0]
    if not re.fullmatch(r'\d+\.(0|\d{2})', first['version']): raise Invalid('Unsupported version name: ' + repr(first['version']))
    if requested and first['version'] != requested:
        raise Invalid(f"--version {requested} disagrees with the APK ({first['version']}).")
    abis = sorted({a for x in items for a in x['abis']})
    if arch and abis and arch not in abis: raise Invalid(f'--arch {arch} does not match the APK ABIs {abis}.')
    (W / 'metadata.json').write_text(json.dumps({**first, 'items': items}, indent=2) + '\n')
    (W / 'metadata.fields').write_text(''.join(first[k] + '\n' for k in ('version', 'code', 'signer', 'hash', 'source')))
    for x in items: print(f"Official {x['name']}: sha256 {x['hash']}, native code: {x['abis'] or 'none'}")
    print('APK source:', first['source'])

def source():
    info = json.loads((W / 'metadata.json').read_text())
    src, tag = W / 'source', 'refs/tags/v' + info['version']
    manifest = (src / 'wallet/AndroidManifest.xml').read_text()
    for key, expected in (('versionName', info['version']), ('versionCode', info['code'])):
        match = re.search(r'android:' + key + r'="([^"]+)"', manifest)
        if not match or match[1] != expected: raise RuntimeError(f'The source has another {key} than the official APK.')
    git = ['git', '-C', str(src)]
    line = 'lightweight tag (no signature possible)'
    if output(git + ['cat-file', '-t', tag]).strip() == 'tag':
        signed = 'BEGIN PGP SIGNATURE' in output(git + ['cat-file', 'tag', tag])
        line = 'annotated tag, ' + ('PGP signature present, not checked (no pinned key)' if signed else 'not signed')
    (W / 'build/tag.txt').write_text(line + '\n')
    # Upstream's recipe, with the two changes named in the script's header and no others.
    recipe = src / 'build.Containerfile'
    old = recipe.read_text()
    new, mounts = CACHE_MOUNT.subn('', old)
    new, bases = re.subn(r'^FROM debian:', 'FROM docker.io/library/debian:', new, flags=re.M)
    if not re.search(r'^FROM docker\.io/library/debian:\S+ AS build-stage$', new, re.M) or 'type=cache' in new:
        raise RuntimeError("The release's build.Containerfile has a form this script does not know.")
    (W / 'build/Containerfile').write_text(new)
    (W / 'build/Containerfile.diff').write_text(''.join(difflib.unified_diff(old.splitlines(True), new.splitlines(True),
        'upstream/build.Containerfile', 'build/Containerfile')))
    print(f"Upstream build.Containerfile sha256 {sha(recipe)}: {mounts} cache mounts removed, {bases} image name completed")

def apk_entries(p):
    with zipfile.ZipFile(p) as z:
        names = [x.filename for x in z.infolist() if not x.is_dir()]
        if len(names) != len(set(names)): raise RuntimeError('Duplicate ZIP entry in ' + str(p))
        return {name: z.read(name) for name in names}

def manifest_sections(data):
    text = data.decode('utf-8').replace('\r\n', '\n')
    sections, current = [], []
    for line in text.split('\n'):
        if line.startswith(' ') and current: current[-1] += line[1:]
        elif line: current.append(line)
        elif current: sections.append(current); current = []
    if current: sections.append(current)
    return [dict(x.split(': ', 1) for x in s) for s in sections]

def v1_manifest_matches(a, b, folder):
    # Official v1 manifest = built main section + one digest per built entry.
    off, built = manifest_sections(a['META-INF/MANIFEST.MF']), manifest_sections(b['META-INF/MANIFEST.MF'])
    report = []
    if len(built) != 1 or not off or off[0] != built[0]:
        report.append('main section differs from the built manifest')
    listed = {}
    for s in off[1:]:
        name = s.get('Name')
        if name is None or name in listed: report.append('malformed or duplicate entry: ' + repr(s)); continue
        listed[name] = s
    expected = {n for n in b if n != 'META-INF/MANIFEST.MF' and not SIGNING.fullmatch(n)}
    for name in sorted(expected - set(listed)): report.append('built entry not in official manifest: ' + name)
    for name in sorted(set(listed) - expected): report.append('official manifest lists unknown entry: ' + name)
    for name in sorted(expected & set(listed)):
        s = listed[name]
        algos = [(k, v) for k, v in s.items() if k in ('SHA-256-Digest', 'SHA1-Digest')]
        if not algos: report.append('no digest for ' + name)
        for k, v in algos:
            h = hashlib.sha256 if k.startswith('SHA-256') else hashlib.sha1
            if base64.b64encode(h(b[name]).digest()).decode() != v: report.append('digest mismatch: ' + name)
    (folder / 'manifest_check.txt').write_text(''.join(x + '\n' for x in report) or
        f'OK: main section identical; {len(listed)} digests match built entries.\n')
    return not report

def tree_hashes(p):
    return {str(x.relative_to(p)): sha(x) for x in sorted(p.rglob('*')) if x.is_file()}

def decoded_resources_match(off, built, folder):  # apktool failing is a tool failure: no verdict
    for label, apk in [('official', off), ('built', built)]:
        dest = folder / (label + '-decoded')
        with open(folder / (label + '-apktool.log'), 'w') as log:
            run(['apktool', 'd', '-f', '--no-src', '--no-debug-info', '--frame-path', '/tmp/apktool-framework',
                 '-o', str(dest), str(apk)], stdout=log, stderr=subprocess.STDOUT)
    left = folder / 'official-decoded/res'
    right = folder / 'built-decoded/res'
    if not left.is_dir() or not right.is_dir(): return False
    with open(folder / 'diff_resources_decoded.txt', 'w') as log:
        proc = subprocess.run(['diff', '-ru', str(left), str(right)], stdout=log, stderr=subprocess.STDOUT)
    if proc.returncode not in (0, 1): raise RuntimeError('Comparing the decoded resources failed.')
    return proc.returncode == 0 and tree_hashes(left) == tree_hashes(right)

def copied_signature(off, built, folder):
    # Align as F-Droid's recipe does, then copy the official signature onto the build: only identical ZIP bytes
    # verify and give the official hash. Returns (hash or None, text). Raises if a tool fails.
    aligned, signed = folder / 'aligned.apk', folder / 'signature-copied.apk'
    pipe = dict(text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    r = subprocess.run(['python3', '/opt/repro-apk/zipalign.py', '--page-size', '4', '--pad-like-apksigner', '--replace',
                        str(built), str(aligned)], **pipe)
    if r.returncode: raise RuntimeError('zipalign.py failed: ' + r.stdout[-800:])
    r = subprocess.run(['apksigcopier', 'copy', str(off), str(aligned), str(signed)], **pipe)
    if r.returncode:
        # apksigcopier refuses when our ZIP is longer than the official one: a real difference.
        if 'offset < central directory offset' in r.stdout: return None, 'the build is longer than the official APK'
        raise RuntimeError('apksigcopier failed: ' + r.stdout[-800:])
    return (sha(signed), 'verifies') if signature(signed)[0] else (sha(signed), 'does not verify')

def compare():
    info = json.loads((W / 'metadata.json').read_text())
    found = [(p, f) for p in sorted((W / 'output/apk').rglob('*.apk')) for f in [package_fields(p)] if f.get('name') == APP]
    if len(found) != 1: raise RuntimeError(f'Expected one built Mainnet APK, found {len(found)}.')
    built, fields = found[0]
    if (fields.get('versionName'), fields.get('versionCode')) != (info['version'], info['code']):
        raise RuntimeError('The built APK has another version than the official APK.')
    b, built_hash = apk_entries(built), sha(built)
    print('Built APK:', built.name, 'sha256', built_hash)
    summary, block, failed = [], [], False
    for n, item in enumerate(info['items']):
        off, folder = pathlib.Path(item['path']), W / 'comparison' / f'{n:04}'
        folder.mkdir()
        a = apk_entries(off)
        raw, remaining, accepted = [], [], []
        for name in sorted(set(a) | set(b)):
            if a.get(name) == b.get(name): continue
            line = ('Only in ours: ' if name not in a else 'Only in official: ' if name not in b else 'Differs: ') + name
            raw.append(line)
            if SIGNING.fullmatch(name) and name not in b: accepted.append(line + ' [official signature file]')
            elif name == 'META-INF/MANIFEST.MF' and name in a and name in b and v1_manifest_matches(a, b, folder):
                accepted.append(line + ' [built main section, all digests match the build]')
            elif name == 'resources.arsc' and name in a and name in b and decoded_resources_match(off, built, folder):
                accepted.append(line + ' [decoded res/ trees identical]')
            else: remaining.append(line)
        try: copied, why = copied_signature(off, built, folder)
        except RuntimeError as e:
            if not remaining: raise   # without a counted file difference this check decides, so no verdict
            copied, why = None, 'not done, a tool failed'
            (folder / 'signature-copy-error.txt').write_text(str(e) + '\n')
        if copied == item['hash'] and why == 'verifies': sig = 'verifies, sha256 = official'
        else:
            sig = why + (f', sha256 {copied}' if copied else '')
            if not why.startswith('not done'):
                raw.append('Official signature on our build: ' + sig)
                remaining.append(raw[-1])
        for name, lines in (('diff_full.txt', raw), ('diff_remaining.txt', remaining), ('accepted.txt', accepted)):
            (folder / name).write_text(''.join(x + '\n' for x in lines))
        failed |= bool(remaining)
        total = f'raw {len(raw)}, accepted {len(accepted)}, unaccounted {len(remaining)}'
        block.append(f"{item['name']} - {built_hash} - {'0 (DOES NOT MATCH)' if remaining else '1 (MATCHES)'}")
        block.append(f'Totals: {len(set(a) | set(b))} files, {total}')
        files = [x for x in remaining if not x.startswith('Official signature')]  # that line follows on its own
        block += files[:5] + ([f'... and {len(files) - 5} more'] if len(files) > 5 else [])
        block.append('Official signature on our build: ' + sig)
        summary.append(f"{item['name']} SHA-256 {item['hash']}: {total}. Official signature on our build: {sig}.")
        print(f"{item['name']}: {total}\nFirst differences (at most five):")
        for x in raw[:5]: print('  ' + x)
        print('Full lists:', str(folder).replace('/work', 'workspace', 1))
    (W / 'comparison/block.txt').write_text('\n'.join(block) + '\n')
    (W / 'comparison/summary.txt').write_text('\n'.join(summary) + '\n')
    (W / 'comparison/verdict.txt').write_text('not_reproducible\n' if failed else 'reproducible\n')

try: {'fetch': fetch, 'prepare': prepare, 'source': source, 'compare': compare}[sys.argv[1]](*sys.argv[2:])
except Invalid as e:
    print('ERROR:', e, file=sys.stderr)
    sys.exit(2)
except Exception as e:
    traceback.print_exc()
    print(f'ERROR: {type(e).__name__}: {e} {getattr(e, "stderr", None) or ""}', file=sys.stderr)
    sys.exit(1)
PY
bg "${WS}/tools-image.log" ws_ctr build --platform linux/amd64 -t "$TOOLS_IMG" -f "${WS}/ctx/Dockerfile" "${WS}/ctx" \
  || nov "Tools image build failed (network, apt or a pinned download; see tools-image.log); nothing was built."

ws_section "Official APK"
declare -a YAML_HASHES=()
if [[ -z "$binary_arg" ]]; then
  rc=0; crun fetch -v "${WS}:/work" "$TOOLS_IMG" python3 /work/ctx/worker.py fetch "$version_arg" || rc=$?
  [[ $rc -ne 2 ]] || inv "F-Droid hosts no APK of version ${version_arg}; supply it with --binary"
  [[ $rc -eq 0 ]] || nov "Could not download the official APK from F-Droid."
  binary_arg="${WS}/download"
fi
if [[ -d "$binary_arg" ]]; then in_dir="$binary_arg"; selected=""; else in_dir="$(dirname "$binary_arg")"; selected="$(basename "$binary_arg")"; fi
rc=0; crun meta --network none -v "${in_dir}:/input:ro" -v "${WS}:/work" "$TOOLS_IMG" \
  python3 /work/ctx/worker.py prepare "$selected" "$version_arg" "$arch_arg" || rc=$?
[[ $rc -ne 2 ]] || inv "The supplied APK set can't be verified by this script (see the error above)"
[[ $rc -eq 0 ]] || nov "Could not read the official APK."
mapfile -t meta < "${WS}/metadata.fields"
[[ ${#meta[@]} -eq 5 ]] || nov "Incomplete metadata for the official APK."
vname="${meta[0]}"; vcode="${meta[1]}"; signer="${meta[2]}"; app_hash="${meta[3]}"; source_name="${meta[4]}"
if [[ "$in_dir" == "${WS}/download" ]]; then
  [[ "$source_name" != unrecognized* ]] || nov "The APK downloaded from F-Droid has an unknown signer (${signer})."
  YAML_HASHES=("$app_hash")
fi

ws_section "Source v${vname}"
ws_git_checkout "$TOOLS_IMG" "$REPO_URL" "v${vname}" "${WS}/source"
commit="$WS_COMMIT"
crun source --network none -v "${WS}:/work" "$TOOLS_IMG" python3 /work/ctx/worker.py source \
  || nov "The release source does not fit this script or the official APK (see the error above)."
tag_line="$(cat "${WS}/build/tag.txt")" || nov "No tag record."

ws_section "Build"
ws_info "$sort_note"
PODMAN_ARGS=(); [[ "$WS_ENGINE" != podman ]] || PODMAN_ARGS=(--layers=false)
BLOG="${WS}/build/upstream-build.log"
if ! bg "$BLOG" ws_ctr build --platform linux/amd64 --no-cache "${PODMAN_ARGS[@]}" "${SORT_ARGS[@]}" -t "$BUILD_IMG" \
    --target build-stage -f "${WS}/build/Containerfile" "${WS}/source"; then
  kind="$(ws_gradle_failure_kind "$BLOG")"
  [[ "$kind" == source ]] || nov "The build failed (${kind}): no compiler or resource error, so not a verdict on the source (see build/upstream-build.log)."
  ws_error "The build failed with a compiler or resource error (see build/upstream-build.log)."
  ws_write_yaml ftbfs "v${vname} at ${commit} does not build: compiler or resource error. Official APK SHA-256 ${app_hash}, ${source_name}." "${YAML_HASHES[@]}"
  exit 1
fi
ws_info "Skipped Gradle tasks in the log: $(grep -c 'SKIPPED' "$BLOG" || true) (upstream's recipe leaves out the AIDL and RenderScript tasks)"
# Copied as the container's root, because the builder's home is private; the exit trap hands everything back.
ws_ctr run --rm --name "${CN}-export" --user 0:0 --network none -v "${WS}/output:/out" --entrypoint /bin/sh "$BUILD_IMG" -c '
  set -e
  cp -r /home/builder/project/wallet/build/outputs/apk /out/apk
  mkdir -p /out/gradle-home/caches/modules-2
  cp -r /home/builder/.gradle/caches/modules-2/files-2.1 /out/gradle-home/caches/modules-2/
  dpkg-query -W > /out/debian-packages.txt
  cd /home/builder/android-sdk
  find . -name source.properties | sort | while read -r f; do
    echo "$(dirname "$f") $(sed -n "s/^Pkg.Revision *= *//p" "$f")"; done > /out/android-sdk.txt
  chmod -R a+rX /out' || nov "Could not copy the build's output out of the build image."

ws_section "Build record (verdict unaffected)"
BL_DIR="${WS}/build-lock"; BUILD_LOCK_FILE=""; n_lock=0; bl_rc=none
if crun blget -v "${BL_DIR}:/bl" "$TOOLS_IMG" curl -fsSL --max-time 60 -o /bl/ws-buildlock.sh \
     "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   && [[ "$(ws_sha256 "${BL_DIR}/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then
  bl_rc=0
  crun lock --network none -v "${BL_DIR}:/bl" -v "${WS}/output/gradle-home:/gradle-home:ro" -v "${WS}/source:/source:ro" "$TOOLS_IMG" \
    timeout 1800 bash /bl/ws-buildlock.sh --out /bl --gradle-home /gradle-home --src /source --app-id "$APP_ID" \
    --version "$vname" --platform android --commit "$commit" > "${BL_DIR}/build-lock.log" 2>&1 || bl_rc=$?
  n_lock="$(grep -o '"ecosystem": *"gradle"' "${BL_DIR}/build-lock.json" 2>/dev/null | wc -l || true)"
fi
if [[ "$bl_rc" == 0 && "$n_lock" -gt 0 ]]; then
  BUILD_LOCK_FILE="${BL_DIR}/build-lock.json"
  ws_ok "build-lock.json: ${n_lock} Gradle entries, sha256 $(ws_sha256 "$BUILD_LOCK_FILE")"
else ws_warn "No usable build-lock.json (exit ${bl_rc}, ${n_lock} Gradle entries; see ${BL_DIR})"; fi
ws_info "Not in build-lock.json: $(wc -l < "${WS}/output/debian-packages.txt") Debian packages (output/debian-packages.txt) and the Android SDK (output/android-sdk.txt)"
own_libs="$(cd "${WS}/output/gradle-home/caches/modules-2/files-2.1" && find org.bitcoinj -type f \( -name '*.jar' -o -name '*.aar' \) 2>/dev/null \
  | sort | while IFS=/ read -r g a v s f; do echo "${g}:${a}:${v} SHA-256 $(ws_sha256 "$g/$a/$v/$s/$f")"; done)" || true
own_note="Ready-made library from the wallet's own developer, not rebuilt yet (#1034): ${own_libs:-none found in the Gradle cache}"
ws_info "$own_note"

ws_section "Comparison"
bg "${WS}/comparison/comparison.log" crun cmp --network none -v "${WS}:/work" "$TOOLS_IMG" python3 /work/ctx/worker.py compare \
  || nov "The comparison did not finish (a tool failed; see comparison/comparison.log)."
verdict="$(cat "${WS}/comparison/verdict.txt")" || nov "The comparison left no verdict."
case "$verdict" in
  reproducible)     rc=0; head_line="BUILDS MATCH BINARIES" ;;
  not_reproducible) rc=1; head_line="BUILDS DO NOT MATCH BINARIES" ;;
  *) nov "Unknown comparison result '${verdict}'." ;;
esac
summary="$(cat "${WS}/comparison/summary.txt")" || nov "The comparison left no summary."
ws_write_yaml "$verdict" "${APP_ID} ${vname} (versionCode ${vcode}) built from ${commit} (tag v${vname}) with the tag's own build.Containerfile, without its cache mounts.
Official APK: ${source_name}.
${summary}
Accepted: signature files that only the official APK has; MANIFEST.MF if every digest matches the build; resources.arsc if it decodes to the same files.
The aligned build with the official signature copied onto it must give the official SHA-256.
${sort_note} Upstream pins neither its Debian image nor the packages.
${own_note}" "${YAML_HASHES[@]}"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
$(cat "${WS}/comparison/block.txt")

Revision, tag (and its signature):
Built: ${commit}
Tag v${vname}: ${tag_line}"
echo
echo "Hash legend: appHash = SHA-256 of the official APK exactly as supplied (publish this one; with a directory, the first APK)."
echo "Built APK hash: our unsigned APK (evidence only)."
echo "APK source: ${source_name}"
echo "$own_note"
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Workspace: ${WS}"
exit "$rc"
