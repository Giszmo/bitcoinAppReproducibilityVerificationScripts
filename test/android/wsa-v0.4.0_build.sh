#!/usr/bin/env bash
# wsa-v0.4.0_build.sh - reproducible-build check of the WalletScrutiny Android app
# Version:          v0.4.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-26
# Project:          https://gitlab.com/walletscrutiny/walletscrutinyandroid
# App ID:           com.walletscrutiny.ng_app
# License: MIT. Changelog: script-notes/android/com.walletscrutiny.ng_app/changelog.md
#
# Steps: read the supplied APK, or with --version only download the GitLab release's APK and check it against
# the release's own .sha256; clone the release tag; check the committed Gradle wrapper against Gradle's
# published checksums; run the Gradle command of upstream's release job in upstream's CI image; compare; write
# COMPARISON_RESULTS.yaml beside this script. Everything but this script and the library download runs in
# containers. No smartphone.
# Without the release key the tag signs with its public dummy key. The comparison takes that signature off our
# build and copies the official one onto it (apksigcopier). The verdict is reproducible only if the result
# verifies and is byte for byte the official APK. That covers every file and the ZIP metadata.
# Accepted by name: root META-INF signature files that only the official APK has. In the APK Signing Block,
# which is copied whole, Google's encrypted dependency list is accepted if our build has one too.
# Every other difference counts. resources.arsc is decoded as evidence. Full evidence stays in the workspace.
# Native libraries come ready-made from other developers: listed with origin and sha256, not rebuilt.
# Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict. A network or tool failure
# gives no verdict (#1036); ftbfs needs a compiler or resource error in the Gradle log.
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. This is not a
# security audit. Use only where authorized and lawful.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.4.0"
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

APP_ID="com.walletscrutiny.ng_app"
REPO_URL="https://gitlab.com/walletscrutiny/walletscrutinyandroid.git"
TOOLS_BASE="docker.io/library/debian:trixie-slim@sha256:a29215f6a35e51e22adffa17f89e9d2ef06214e64a2bad10d765c46aea49f11f"
# Upstream's CI image, as pinned in .gitlab-ci.yml at the tag. The source step stops if a tag pins another one.
BUILD_IMAGE="docker.io/mobiledevops/android-sdk-image:34.0.0-jdk17@sha256:e593140503932fc9f32ca5a8f01163713108f1649c5bb0f07bc9f9a968bdb8ec"
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"      # ws-buildlock 0.5.0
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"

nov() { ws_no_verdict "$1"; }   # says nothing about the source: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --binary <apk | directory> [--version <v>] [--arch <abi>]
       $(basename "$SCRIPT_PATH") --version <v> [--arch <abi>]
 --binary, --apk  Official APK, or a directory holding only that APK (one APK per flavour, no splits).
 --version        E.g. 3.6.1. With --binary: must agree with the APK. Alone: download that GitLab release.
 --arch           arm (default for downloads) or x86, or an ABI name; must agree with the APK.
 --type           Accepted, not used: this script builds the release type.
Releases before the arm and x86 flavours (before 1.99.10) need wsa-v0.3.1_build.sh.
Exit codes: 0 = reproducible, 1 = differences, ftbfs or no verdict, 2 = invalid parameters.
USAGE
}

version_arg=""; binary_arg=""; arch_arg=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)      ws_require_value "$1" "${2:-}"; version_arg="${2#v}"; shift 2 ;;
    --apk|--binary) ws_require_value "$1" "${2:-}"; binary_arg="$2"; shift 2 ;;
    --arch)         ws_require_value "$1" "${2:-}"; arch_arg="$2"; shift 2 ;;
    --type)         ws_require_value "$1" "${2:-}"; ws_info "$1 $2 accepted, not used"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 3.6.1)"
[[ -n "$binary_arg" || -n "$version_arg" ]] || { usage; inv "--binary or --version is required"; }
case "${arch_arg,,}" in
  "") want_abi="" ;;
  arm) want_abi=arm ;;
  arm64-v8a|arm64|aarch64) want_abi=arm64-v8a ;;
  armeabi-v7a|armv7) want_abi=armeabi-v7a ;;
  x86) want_abi=x86 ;;
  x86_64|x86-64|amd64) want_abi=x86_64 ;;
  *) inv "Unknown --arch '${arch_arg}' (the app has the flavours arm and x86)" ;;
esac
if [[ -n "$binary_arg" ]]; then
  [[ -f "$binary_arg" || -d "$binary_arg" ]] || inv "--binary not found: ${binary_arg}"
  binary_arg="$(readlink -f "$binary_arg")"
fi
[[ "${binary_arg}${WS_CALLER_DIR}" != *[:$'\n']* ]] || inv "Paths must not contain a colon or a newline"

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine

# Every container is named and tracked, so the exit trap stops it if the run ends early.
CN="wsa-${WS_RUN_ID}"
for c in fetch meta source build blget lock cmp; do ws_track_container "${CN}-${c}"; done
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

ws_workspace wsa "${version_arg:-provided}"
WS="$WS_WORKDIR"
TOOLS_IMG="localhost/ws-wsa-tools:${WS_RUN_ID}"; ws_track_image "$TOOLS_IMG"
mkdir -p "${WS}/ctx" "${WS}/official" "${WS}/download" "${WS}/build" "${WS}/gradle-home" "${WS}/comparison" "${WS}/build-lock" \
  || nov "Cannot populate workspace ${WS}"

ws_section "Tools image"
cat > "${WS}/ctx/Dockerfile" <<DOCKER
FROM ${TOOLS_BASE}
RUN apt-get update && apt-get install -y --no-install-recommends \\
    ca-certificates curl git python3 aapt apksigcopier apksigner apktool diffutils && rm -rf /var/lib/apt/lists/*
ENV LANG=C.UTF-8
DOCKER
cat > "${WS}/ctx/worker.py" <<'PY'
import hashlib, json, pathlib, re, shutil, struct, subprocess, sys, traceback, zipfile
W = pathlib.Path('/work')
APP = 'com.walletscrutiny.ng_app'
RELEASE = '615bf6cba1c73c90b0515e74f871224ba4e7ed6d6355b9d5ee4a5d1c9d28cfb2'
DUMMY = '833df9af46ea76a857320b9573c511dbe4116dba0914a82bfc5cc428ee4ea16f'  # public key in the repository
API = 'https://gitlab.com/api/v4/projects/16054680/releases/v'
SUMS = 'https://gradle.org/release-checksums/'
KNOWN_WRAPPER = '70239e6ca1f0d5e3b2808ef6d82390cf9ad58d3a3a0d271677a51d1b89475857'  # Gradle 6.5.1: proves the page is the list
FLAVOURS = {'arm': {'arm64-v8a', 'armeabi-v7a'}, 'x86': {'x86', 'x86_64'}}
SIGNING = re.compile(r'META-INF/([^/]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)')
COMPILED = re.compile(r'\.(jar|aar|so|a|o|dll|dylib|exe|dex|apk|class|bin|wasm)$|\.so\.\d', re.I)
SIG_BLOCKS = {0x7109871a: 'v2 signature', 0xf05368c0: 'v3 signature', 0x1b93ad61: 'v3.1 signature', 0x42726577: 'padding'}
OTHER_BLOCKS = {0x504b4453: "Google's dependency list (encrypted)"}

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

def download(url, dest):  # True if there, False on 404, an exception on anything else
    code = output(['curl', '-sSL', '--retry', '5', '--retry-all-errors', '--max-time', '1800', '-w', '%{http_code}', '-o', str(dest), url])
    if code == '404': dest.unlink(missing_ok=True); return False
    if code != '200': raise OSError(f'HTTP {code} from {url}')
    return True

def fetch(version, arch):
    rel = W / 'build/release.json'
    if not download(API + version, rel): raise Invalid(f'GitLab has no release v{version}.')
    data = json.loads(rel.read_text())
    flavour = next(k for k, v in FLAVOURS.items() if not arch or arch == k or arch in v)
    name = f'walletscrutiny-v{version}-{flavour}.apk'
    links = {x['name']: x.get('direct_asset_url') or x['url'] for x in data['assets']['links']}
    if name not in links: raise Invalid(f'Release v{version} has no {name}. Its files: {sorted(links)}')
    if name + '.sha256' not in links: raise RuntimeError(f'Release v{version} has no checksum file for {name}.')
    for n in (name, name + '.sha256'):
        if not links[n].startswith('https://gitlab.com/'): raise RuntimeError('Not a GitLab URL: ' + links[n])
        if not download(links[n], W / ('download' if n == name else 'build') / n): raise OSError('Missing: ' + links[n])
    want, got = (W / 'build' / (name + '.sha256')).read_text().split()[0].lower(), sha(W / 'download' / name)
    if want != got: raise RuntimeError(f'{name} has sha256 {got}, the release says {want}.')
    (W / 'build/release-commit.txt').write_text(data['commit']['id'])
    print(f'Downloaded {name}; its sha256 is the one the release names.')

def package_fields(p):
    line = next((x for x in output(['aapt', 'dump', 'badging', str(p)]).splitlines() if x.startswith('package: ')), '')
    return dict(re.findall(r"(\w+)='([^']*)'", line))

def signature(p):
    # Only apksigner's own "DOES NOT VERIFY" means a bad signature; a crash is a tool failure.
    r = subprocess.run(['apksigner', 'verify', '--print-certs', str(p)], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode and 'DOES NOT VERIFY' not in r.stdout: raise RuntimeError('apksigner failed: ' + r.stdout[-800:])
    signers = re.findall(r'^Signer #\d+ certificate SHA-256 digest: ([0-9a-fA-F]{64})$', r.stdout, re.M)
    return r.returncode == 0, ','.join(sorted(x.lower() for x in signers))

def prepare(selected, requested, arch):
    src = pathlib.Path('/input')
    paths = [src / selected] if selected else sorted(src.glob('*.apk'))
    if len(paths) != 1: raise Invalid(f'The directory holds {len(paths)} .apk files. This app ships one APK, so pass that file alone.')
    p, name = W / 'official/official.apk', paths[0].name
    if not paths[0].is_file() or any(ord(c) < 32 for c in name): raise Invalid(f'Not a regular APK file: {name!r}')
    shutil.copyfile(paths[0], p)  # work on a copy, never on the supplied file
    try:
        with zipfile.ZipFile(p) as z: names = z.namelist()
    except zipfile.BadZipFile: raise Invalid(f'{name} is not an APK (not a ZIP file).')
    if 'AndroidManifest.xml' not in names: raise Invalid(f'{name} is not an APK (no AndroidManifest.xml).')
    fields = package_fields(p)
    if fields.get('name') != APP: raise Invalid(f'Wrong package in {name}: {fields.get("name")!r}; expected {APP}.')
    if fields.get('split'): raise Invalid(f'{name} is a config split. This app ships whole APKs only.')
    version, code = fields.get('versionName', ''), fields.get('versionCode', '')
    if not re.fullmatch(r'\d+(\.\d+){1,2}', version) or not code.isdigit(): raise Invalid(f'Unsupported version: {version!r} ({code!r}).')
    if requested and version != requested: raise Invalid(f'--version {requested} disagrees with the APK ({version}).')
    abis = {n.split('/')[1] for n in names if n.startswith('lib/') and n.count('/') >= 2}
    flavour = next((k for k, v in FLAVOURS.items() if abis and abis <= v), None)
    if not flavour: raise Invalid(f'The APK has the ABIs {sorted(abis)}, so it is neither the arm nor the x86 flavour.')
    if arch and arch != flavour and arch not in abis: raise Invalid(f'--arch {arch} does not match the APK ABIs {sorted(abis)}.')
    ok, signer = signature(p)
    if not ok: raise Invalid(f'The signature of {name} does not verify.')
    if not signer: raise RuntimeError(f'apksigner names no signer for {name}.')
    if signer == DUMMY: raise Invalid(f"{name} is signed with the repository's public dummy key. That is no official release.")
    source = 'signed with the WalletScrutiny release key' if signer == RELEASE else 'unrecognized signer ' + signer
    info = dict(version=version, code=code, signer=signer, hash=sha(p), source=source, flavour=flavour, name=name)
    (W / 'metadata.json').write_text(json.dumps(info, indent=2) + '\n')
    (W / 'metadata.fields').write_text(''.join(x + '\n' for x in info.values()))
    print(f'Official {name}: {version} ({code}), flavour {flavour}, ABIs {sorted(abis)}, sha256 {info["hash"]}\n{source}')

def source(commit, image):
    info = json.loads((W / 'metadata.json').read_text())
    src, tag = W / 'source', 'refs/tags/v' + info['version']
    released = W / 'build/release-commit.txt'
    if released.exists() and released.read_text() != commit: raise RuntimeError(f'The GitLab release names commit {released.read_text()}, the tag {commit}.')
    gradle = (src / 'app/build.gradle').read_text()
    if 'productFlavors' not in gradle: raise Invalid('This release is older than the arm and x86 flavours. Use wsa-v0.3.1_build.sh.')
    for key, pattern, expected in (('versionName', r'^\s*versionName\s+"([^"]+)"', info['version']), ('versionCode', r'^\s*versionCode\s+(\d+)', info['code'])):
        match = re.search(pattern, gradle, re.M)
        if not match or match[1] != expected: raise RuntimeError(f'The source has another {key} than the official APK.')
    if image.removeprefix('docker.io/') not in (src / '.gitlab-ci.yml').read_text():
        raise RuntimeError("This tag's CI uses another build image than this script. The script needs an update.")
    git = ['git', '-C', str(src)]
    line = 'lightweight tag (no signature possible)'
    if output(git + ['cat-file', '-t', tag]).strip() == 'tag':
        signed = '-----BEGIN ' in output(git + ['cat-file', 'tag', tag])
        line = 'annotated tag, ' + ('signature present, not checked (no pinned key)' if signed else 'not signed')
    line += '; commit ' + ('signature present, not checked' if '\ngpgsig' in output(git + ['cat-file', 'commit', commit]).split('\n\n')[0] else 'not signed')
    (W / 'build/tag.txt').write_text(line + '\n')
    files = [x for x in output(git + ['ls-files', '-z']).split('\0') if x]
    if 'keystore.properties' in files: raise RuntimeError('The tag holds a keystore.properties, so the build would not use the dummy key.')
    # Committed build tools and binaries (C11). The wrapper is checked before it runs.
    page = W / 'build/gradle-checksums.html'
    if not download(SUMS, page) or KNOWN_WRAPPER not in page.read_text(): raise OSError(f'{SUMS} is not the expected list.')
    report, wrappers = [], 0
    for f in (x for x in files if COMPILED.search(x)):
        h = sha(src / f)
        if f.endswith('gradle-wrapper.jar'):
            if h not in page.read_text(): raise RuntimeError(f"{f} ({h}) is not in Gradle's published checksums. Not run; a person has to look at it.")
            report.append(f"{f} SHA-256 {h}: in Gradle's published checksums"); wrappers += 1
        else: report.append(f'{f} SHA-256 {h}: committed binary, NOT CHECKED')
    if not wrappers: raise RuntimeError('The tag holds no gradle-wrapper.jar.')
    (W / 'build/committed.txt').write_text('\n'.join(report) + '\n')
    print('\n'.join(report))

def apk_entries(p):
    with zipfile.ZipFile(p) as z:
        names = [x.filename for x in z.infolist()]
        if len(names) != len(set(names)): raise RuntimeError('Duplicate ZIP entry in ' + str(p))
        return {name: z.read(name) for name in names}

def signing_blocks(p):  # {ID: length} of the APK Signing Block
    d = p.read_bytes()
    end = d.rfind(b'PK\5\6')
    if end < 0: raise RuntimeError('No ZIP end record in ' + str(p))
    cd = struct.unpack('<I', d[end + 16:end + 20])[0]
    if d[cd - 16:cd] != b'APK Sig Block 42': return {}
    found, at = {}, cd - struct.unpack('<Q', d[cd - 24:cd - 16])[0]
    while at < cd - 24:
        length, key = struct.unpack('<QI', d[at:at + 12])
        if length < 4 or key in found: raise RuntimeError('Malformed APK Signing Block in ' + str(p))
        found[key] = length - 4; at += 8 + length
    return found

def decoded_resources(off, built):  # evidence only: a different resources.arsc counts anyway
    try:
        for label, apk in (('official', off), ('built', built)):
            with open(W / f'comparison/{label}-apktool.log', 'w') as log:
                run(['apktool', 'd', '-f', '--no-src', '--no-debug-info', '--frame-path', '/tmp/apktool-framework',
                     '-o', str(W / f'comparison/{label}-decoded'), str(apk)], stdout=log, stderr=subprocess.STDOUT)
        with open(W / 'comparison/diff_resources_decoded.txt', 'w') as log:
            code = subprocess.run(['diff', '-ru', 'official-decoded/res', 'built-decoded/res'], cwd=W / 'comparison', stdout=log, stderr=subprocess.STDOUT).returncode
        return {0: 'decoded res/ trees identical', 1: 'decoded res/ trees differ, see diff_resources_decoded.txt'}.get(code, 'decoded trees not compared')
    except (OSError, subprocess.CalledProcessError): return 'could not be decoded, see the apktool logs'

def copied_signature(off, unsigned, signed):
    # Only identical ZIP bytes verify and give the official hash. Returns (hash or None, text). Raises if a tool fails.
    r = subprocess.run(['apksigcopier', 'copy', str(off), str(unsigned), str(signed)], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode:
        # apksigcopier refuses when our ZIP is longer than the official one: a real difference.
        if 'offset < central directory offset' in r.stdout: return None, 'our build is longer than the official APK'
        raise RuntimeError('apksigcopier failed: ' + r.stdout[-800:])
    return sha(signed), 'verifies' if signature(signed)[0] else 'does not verify'

def native_libraries(entries):  # origin of each .so: the downloaded package that holds the same bytes
    libs, origin = {n: d for n, d in entries.items() if n.startswith('lib/') and n.endswith('.so')}, {}
    root = W / 'gradle-home/caches/modules-2/files-2.1'
    for p in sorted(x for x in root.rglob('*') if x.suffix in ('.aar', '.jar') and x.is_file()):
        try:
            with zipfile.ZipFile(p) as z:
                for x in z.infolist():
                    for n, d in libs.items():
                        if x.file_size == len(d) and x.filename.endswith('.so') and n not in origin and z.read(x) == d:
                            origin[n] = ':'.join(p.relative_to(root).parts[:3])
        except zipfile.BadZipFile: continue
    return [f'{n} SHA-256 {hashlib.sha256(d).hexdigest()} from {origin.get(n, "an unknown origin")}' for n, d in sorted(libs.items())]

def compare():
    import apksigcopier
    info = json.loads((W / 'metadata.json').read_text())
    off, built, out = W / 'official/official.apk', W / 'build/built.apk', W / 'comparison'
    fields = package_fields(built)
    if (fields.get('name'), fields.get('versionName'), fields.get('versionCode')) != (APP, info['version'], info['code']):
        raise RuntimeError('The built APK has another package or version than the official APK.')
    signer = signature(built)[1]
    print(f"Built APK as Gradle wrote it: sha256 {sha(built)}, signer {signer or 'none'}" + (' (dummy key, as expected)' if signer == DUMMY else ''))
    unsigned, signed = out / 'built-unsigned.apk', out / 'signature-copied.apk'
    apksigcopier.copy_apk(str(built), str(unsigned), exclude=apksigcopier.exclude_meta)
    a, b = apk_entries(off), apk_entries(unsigned)
    raw, remaining, accepted = [], [], []
    for name in sorted(set(a) | set(b)):
        if name in a and name in b and a[name] == b[name]: continue
        line = ('Only in ours: ' if name not in a else 'Only in official: ' if name not in b else 'Differs: ') + name
        if name == 'resources.arsc' and name in a and name in b: line += f' [{decoded_resources(off, unsigned)}]'
        raw.append(line)
        (accepted if name not in b and SIGNING.fullmatch(name) else remaining).append(line)
    # The Signing Block is copied whole, so what is no signature needs a counterpart in our own build.
    ours, notes = signing_blocks(built), []
    for key, length in signing_blocks(off).items():
        if key in SIG_BLOCKS: continue
        line = f'APK Signing Block: {OTHER_BLOCKS.get(key, "unknown block")} 0x{key:08x}, {length} bytes'
        if key in OTHER_BLOCKS and key in ours: accepted.append(line + ' [our build has one too; content not compared]')
        else: remaining.append(line + (' [our build has one too]' if key in ours else ' [not in our build]'))
        raw.append(line); notes.append(line.split(': ', 1)[1])
    try: copied, why = copied_signature(off, unsigned, signed)
    except RuntimeError as e:
        if not remaining: raise   # without a counted difference this check decides, so no verdict
        copied, why = None, 'not done, a tool failed'
        (out / 'signature-copy-error.txt').write_text(str(e) + '\n')
    same = copied == info['hash'] and why == 'verifies'
    sig = 'verifies, sha256 = official' if same else why + (f', sha256 {copied}' if copied else '')
    if not same and not why.startswith('not done'):
        raw.append('Official signature on our build: ' + sig); remaining.append(raw[-1])
    for name, lines in (('diff_full.txt', raw), ('diff_remaining.txt', remaining), ('accepted.txt', accepted)):
        (out / name).write_text(''.join(x + '\n' for x in lines))
    total = f'raw {len(raw)}, accepted {len(accepted)}, unaccounted {len(remaining)}'
    print(f'{total}\nFirst differences (at most five):')
    for x in raw[:5]: print('  ' + x)
    print('Full lists: workspace/comparison')
    files = [x for x in remaining if not x.startswith('Official signature')]  # that line follows on its own
    block = [f"{info['name']} - {sha(unsigned)} - {'0 (DOES NOT MATCH)' if remaining else '1 (MATCHES)'}", f'Totals: {len(set(a) | set(b))} files, {total}']
    block += files[:5] + ([f'... and {len(files) - 5} more'] if len(files) > 5 else []) + ['Official signature on our build: ' + sig]
    summary = f"{info['name']} SHA-256 {info['hash']}: {total}. Official signature on our build: {sig}."
    if notes: summary += '\nCopied with the signature, content not compared: ' + '; '.join(notes) + '.'
    libs = native_libraries(b)
    for name, lines in (('block', block), ('summary', [summary]), ('native', libs), ('verdict', ['not_reproducible' if remaining else 'reproducible'])):
        (out / (name + '.txt')).write_text('\n'.join(lines) + '\n')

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
  || nov "Tools image build failed (network, apt or registry; see tools-image.log); nothing was built."

ws_section "Official APK"
declare -a YAML_HASHES=()
if [[ -z "$binary_arg" ]]; then
  rc=0; crun fetch -v "${WS}:/work" "$TOOLS_IMG" python3 /work/ctx/worker.py fetch "$version_arg" "$want_abi" || rc=$?
  [[ $rc -ne 2 ]] || inv "GitLab has no such release or APK; supply the APK with --binary"
  [[ $rc -eq 0 ]] || nov "Could not download the official APK from GitLab, or it fails the release's checksum."
  binary_arg="${WS}/download"
fi
if [[ -d "$binary_arg" ]]; then in_dir="$binary_arg"; selected=""; else in_dir="$(dirname "$binary_arg")"; selected="$(basename "$binary_arg")"; fi
rc=0; crun meta --network none -v "${in_dir}:/input:ro" -v "${WS}:/work" "$TOOLS_IMG" \
  python3 /work/ctx/worker.py prepare "$selected" "$version_arg" "$want_abi" || rc=$?
[[ $rc -ne 2 ]] || inv "The supplied APK can't be verified by this script (see the error above)"
[[ $rc -eq 0 ]] || nov "Could not read the official APK."
mapfile -t meta < "${WS}/metadata.fields"
[[ ${#meta[@]} -eq 7 ]] || nov "Incomplete metadata for the official APK."
vname="${meta[0]}"; vcode="${meta[1]}"; signer="${meta[2]}"; app_hash="${meta[3]}"; source_name="${meta[4]}"; flavour="${meta[5]}"
if [[ "$in_dir" == "${WS}/download" ]]; then
  [[ "$source_name" != unrecognized* ]] || nov "The APK downloaded from GitLab has an unknown signer (${signer})."
  YAML_HASHES=("$app_hash")
fi

ws_section "Source v${vname}"
ws_git_checkout "$TOOLS_IMG" "$REPO_URL" "v${vname}" "${WS}/source"
commit="$WS_COMMIT"
rc=0; crun source -v "${WS}:/work" "$TOOLS_IMG" python3 /work/ctx/worker.py source "$commit" "$BUILD_IMAGE" || rc=$?
[[ $rc -ne 2 ]] || inv "This script does not build v${vname} (see the error above)"
[[ $rc -eq 0 ]] || nov "The release source does not fit this script or the official APK, or a check failed (see the error above)."
tag_line="$(cat "${WS}/build/tag.txt")" || nov "No tag record."

ws_section "Build"
for i in 1 2 3; do
  bg "${WS}/build/pull.log" ws_ctr pull --platform linux/amd64 "$BUILD_IMAGE" && break
  [[ $i -lt 3 ]] || nov "Could not pull upstream's CI image (registry or network)."
  ws_warn "Pull failed (try $i of 3); trying again in $((i * 30)) s"; bg /dev/null sleep $((i * 30)) || true
done
gradle_args=(--no-daemon "assemble${flavour^}Release" "test${flavour^}ReleaseUnitTest")   # upstream's release job
build_command="./gradlew ${gradle_args[*]}"
cat > "${WS}/ctx/build.sh" <<'BUILD'
set -uo pipefail
flavour="$1"; shift
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/android-sdk}}"
cd /ws/source || exit 90
[[ -z "$(ls -A "$GRADLE_USER_HOME")" ]] || { echo "The Gradle cache is not empty"; exit 90; }
echo "sdk.dir=$ANDROID_HOME" > local.properties || exit 90
./gradlew "$@" 2>&1 | tee /ws/out/gradle.log
st=("${PIPESTATUS[@]}")
[[ ${st[1]} -eq 0 ]] || { echo "Gradle log not written"; exit 90; }
[[ ${st[0]} -lt 128 ]] || { echo "Gradle was killed (exit ${st[0]})"; exit 91; }
[[ ${st[0]} -eq 0 ]] || exit 92
cp "app/build/outputs/apk/${flavour}/release/app-${flavour}-release.apk" /ws/out/built.apk || exit 93
find "$ANDROID_HOME" -maxdepth 4 -name source.properties | sort | while read -r f; do
  echo "$(dirname "$f") $(sed -n "s/^Pkg.Revision *= *//p" "$f")"; done > /ws/out/android-sdk.txt
exit 0
BUILD
ws_info "Command: ${build_command}"
# As the container's root: Gradle adds Build-Tools to the image's SDK folder, which belongs to the image's own
# user. The exit trap hands the files back. The build sees the source, its cache and its output folder only.
GLOG="${WS}/build/gradle.log"; rc=0
bg "${WS}/build/container.log" ws_ctr run --rm --name "${CN}-build" --platform linux/amd64 --user 0:0 \
  -e GRADLE_USER_HOME=/ws/gradle-home -e GRADLE_OPTS=-Dorg.gradle.daemon=false \
  -v "${WS}/source:/ws/source" -v "${WS}/gradle-home:/ws/gradle-home" -v "${WS}/build:/ws/out" -v "${WS}/ctx/build.sh:/build.sh:ro" \
  --entrypoint /bin/bash "$BUILD_IMAGE" /build.sh "$flavour" "${gradle_args[@]}" || rc=$?
case "$rc" in
  0) ;;
  92) kind="$(ws_gradle_failure_kind "$GLOG")"
      [[ "$kind" == source ]] || nov "Gradle failed (${kind}): no compiler or resource error, so not a verdict on the source (see build/gradle.log)."
      ws_error "The build failed with a compiler or resource error (see build/gradle.log)."
      ws_write_yaml ftbfs "v${vname} at ${commit} does not build with ${build_command}: compiler or resource error. Official APK SHA-256 ${app_hash}, ${source_name}." "${YAML_HASHES[@]}"
      ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" ftbfs "$app_hash" "$commit" "Nothing to compare: the build failed with a compiler or resource error."
      exit 1 ;;
  91) nov "Gradle was killed (memory or a stop; see build/gradle.log)." ;;
  *)  nov "The build container failed outside Gradle (exit ${rc}; see build/container.log)." ;;
esac
ws_info "Skipped Gradle tasks in the log: $(grep -c 'SKIPPED' "$GLOG" || true). CI and GITHUB_ACTIONS are not set."

ws_section "Build record (verdict unaffected)"
BL_DIR="${WS}/build-lock"; BUILD_LOCK_FILE=""; n_lock=0; bl_rc=none
if crun blget -v "${BL_DIR}:/bl" "$TOOLS_IMG" curl -fsSL --retry 3 --max-time 60 -o /bl/ws-buildlock.sh \
     "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   && [[ "$(ws_sha256 "${BL_DIR}/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then
  bl_rc=0
  crun lock --network none -v "${BL_DIR}:/bl" -v "${WS}/gradle-home:/gradle-home:ro" -v "${WS}/source:/source:ro" "$TOOLS_IMG" \
    timeout 1800 bash /bl/ws-buildlock.sh --out /bl --gradle-home /gradle-home --src /source --app-id "$APP_ID" \
    --version "$vname" --platform android --commit "$commit" > "${BL_DIR}/build-lock.log" 2>&1 || bl_rc=$?
  n_lock="$(grep -o '"ecosystem": *"gradle"' "${BL_DIR}/build-lock.json" 2>/dev/null | wc -l || true)"
fi
if [[ "$bl_rc" == 0 && "$n_lock" -gt 0 ]]; then
  BUILD_LOCK_FILE="${BL_DIR}/build-lock.json"
  ws_ok "build-lock.json: ${n_lock} Gradle entries, sha256 $(ws_sha256 "$BUILD_LOCK_FILE")"
else ws_warn "No usable build-lock.json (exit ${bl_rc}, ${n_lock} Gradle entries; see ${BL_DIR})"; fi
ws_info "Not in build-lock.json: the Android SDK packages (build/android-sdk.txt)"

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
native="$(cat "${WS}/comparison/native.txt")" || nov "The comparison left no list of native libraries."
committed="$(cat "${WS}/build/committed.txt")" || nov "No list of committed binaries."
ws_write_yaml "$verdict" "${APP_ID} ${vname} (versionCode ${vcode}, flavour ${flavour}) built from ${commit} (tag v${vname}) in upstream's CI image with ${build_command}.
Official APK: ${source_name}.
${summary}
Accepted: root META-INF signature files that only the official APK has, once our dummy signature is removed.
The build with the official signature copied onto it must verify and give the official SHA-256.
Committed binaries: ${committed}
Ready-made native libraries from other developers, not rebuilt:
${native}" "${YAML_HASHES[@]}"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
$(cat "${WS}/comparison/block.txt")

Revision, tag (and its signature):
Built: ${commit}
Tag v${vname}: ${tag_line}"
echo
echo "Hash legend: appHash = SHA-256 of the official APK exactly as supplied or downloaded (publish this one)."
echo "Hash in the Diff section: our build without its dummy signature (evidence only)."
echo "APK source: ${source_name}"
echo "Committed binaries: ${committed}"
echo "Ready-made native libraries from other developers, not rebuilt:"
echo "$native"
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Workspace: ${WS}"
exit "$rc"
