#!/usr/bin/env bash
# clench-v0.1.0_build.sh - reproducible-build check of Clench Wallet (net.clench.wallet) for Android
# Version:          v0.1.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2027-01-02
# Project:          https://github.com/clenchwallet/clench-wallet
# License: MIT. Changelog: script-notes/android/net.clench.wallet/changelog.md
#
# One script for both channels: the APK of the GitHub release and the one on F-Droid. F-Droid builds Clench itself
# and then publishes it with the developer's signature, so both files are signed with the same key.
# Steps: read the official file(s); clone the repository at the tag v<version>; check that the official files name the
# tag's commit (META-INF/version-control-info.textproto); run Clench's own scripts/release/rebuild-unsigned.sh, which
# builds BDK's native library from source (Rust, NDK) and then the unsigned APK; compare that APK with each official
# file entry by entry; write COMPARISON_RESULTS.yaml beside this script.
# Everything but this script and the library download runs in containers. No smartphone.
# - With --version, both files are downloaded. A file F-Droid doesn't have (yet) is named in the notes.
#   Files with the same sha256 are compared once. The verdict is reproducible only if every file matches.
# - Accepted, everything else counts: the root signature files that only the official APK has.
# - Clench pins the sha256 of the BDK package, so Gradle stops if our rebuild of BDK differs. Then the verdict is
#   not_reproducible, but only if our native library also differs from the one in the official APK.
# - Ready-made libraries with native code (from Maven) are listed with their sha256, not rebuilt yet (#1034).
# Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict. A network or tool failure gives
# no verdict (#1036); ftbfs needs a compiler or resource error in the build log.
# At exit the Gradle home and the Rust build folders are removed (several GB), unless WS_KEEP=1.
# Disclaimer: provided as-is, without warranty, for reproducible-build verification only. This is not a
# security audit. Use only where authorized and lawful.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_VERSION="v0.1.0"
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

APP_ID="net.clench.wallet"
REPO_URL="https://github.com/clenchwallet/clench-wallet.git"
BASE_IMG="docker.io/library/eclipse-temurin:21-jdk-noble@sha256:94b1944cddd1829ecf6adec6f7b0dd9eb8727320d91309cf053ee9429baf5630"
CMDLINE_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"      # cmdline-tools 11076708
NDK_VERSION="28.2.13676358"
APKTOOL_VERSION="3.0.3"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
APKSIGNER_TOOLS="35.0.0"                                                               # these three: upstream's release.yml
APKSIGNER_SHA256="b47549e373b895ce6ca620d0c7887e674d9615ffa837a86ac601dcfd04adb0f0"
APKSIGNER_JAR_SHA256="00ef9948f843fe395d2440ae3ef41405b8040a6d5d46493bd1902ac0ee6deae7"
BUILDLOCK_REV="7bbfddeced309af0ceef550c7b7254df2ad19bec"                               # ws-buildlock 0.5.3
BUILDLOCK_SHA256="8e5e50a4aea6d1b2db3399528151b92cb5573c9abdbe41fcd079dfb9759cedfd"
BUILD_TIMEOUT=14400                                                                    # seconds; ABS stops a job at 6 h

nov() { ws_no_verdict "$1"; }   # says nothing about the source: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --version <v>
       $(basename "$SCRIPT_PATH") --binary <APK | folder with the GitHub and F-Droid APKs> [--version <v>]
 --version        E.g. 0.3.37. Alone: download the APKs from GitHub and F-Droid. With --binary: must agree with the APK.
 --binary, --apk  Compare only the file(s) given, nothing is downloaded.
 --arch           Checked against the native code in the APK (arm64-v8a, armeabi-v7a, x86_64); or universal.
 --type           Accepted, not used.
Env WS_KEEP=1     Keep the build folders, images and containers.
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
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 0.3.37)"
[[ "$arch_arg" =~ ^(|universal|arm64-v8a|armeabi-v7a|x86|x86_64)$ ]] || inv "Unsupported --arch '${arch_arg}'"
[[ -n "$binary_arg" || -n "$version_arg" ]] || { usage; inv "--binary or --version is required"; }
if [[ -n "$binary_arg" ]]; then
  [[ -f "$binary_arg" || -d "$binary_arg" ]] || inv "--binary not found: ${binary_arg}"
  binary_arg="$(readlink -f "$binary_arg")"
fi
[[ "${binary_arg}${WS_CALLER_DIR}" != *[:$'\n']* ]] || inv "Paths must not contain a colon or a newline"

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine

# Every container is named and tracked, so the exit trap stops it if the run ends early.
CN="clench-${WS_RUN_ID}"
for c in fetch meta source blget build bdk libs lock cmp; do ws_track_container "${CN}-${c}"; done
# shellcheck disable=SC2046
crun() { local n="${CN}-$1"; shift; ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/tmp "$@"; }
# Long steps run in the background, so a stop ends them at once: bash defers a trap while a foreground command
# runs. bg LOG COMMAND...: output to the terminal and LOG; returns the command's exit code, 90 if the log failed.
BG=""
bg() { local rc=0 s log="$1"; shift
  { "$@" 2>&1 | tee "$log" || { s=("${PIPESTATUS[@]}"); [[ "${s[1]}" == 0 ]] || exit 90; exit "${s[0]}"; }; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k; for k in $(ps -o pid= --ppid "$1" 2>/dev/null); do kill_tree "$k"; done; kill "$1" 2>/dev/null; return 0; }
WS=""
# At exit: stop what still runs, then remove the big folders. The logs, the APKs and our BDK libraries stay.
ws_cleanup_hook() {
  local c b d
  [[ -z "$BG" ]] || kill_tree "$BG"
  [[ -n "$WS" && -d "$WS" && "$WS_KEEP" != 1 ]] || return 0
  for c in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$c" &>/dev/null || true; done
  b="${WS}/source/build/native-bdk"
  for d in "${WS}/gradle-home" "${WS}/home" "$b/target" "$b/cargo-home" "$b/rust" "$b/rust-install" "$b/downloads"; do
    [[ ! -d "$d" ]] || rm -rf -- "$d" 2>/dev/null || ws_warn "Could not remove ${d}"
  done
  return 0
}

ws_workspace clench "${version_arg:-provided}"
WS="$WS_WORKDIR"
IMG="localhost/ws-clench:${WS_RUN_ID}"; ws_track_image "$IMG"
mkdir -p "${WS}/ctx" "${WS}/official" "${WS}/download" "${WS}/build" "${WS}/gradle-home" "${WS}/home" "${WS}/built" \
  "${WS}/comparison" "${WS}/record" || nov "Cannot populate workspace ${WS}"

ws_section "Build image"
cat > "${WS}/ctx/Dockerfile" <<DOCKER
FROM ${BASE_IMG}
RUN apt-get update && apt-get install -y --no-install-recommends build-essential ca-certificates cmake curl diffutils \\
      git openssh-client perl python3 unzip xz-utils && rm -rf /var/lib/apt/lists/*
ENV LANG=C.UTF-8 ANDROID_HOME=/opt/android-sdk
RUN curl -fsSL --retry 3 --retry-max-time 120 -o /tmp/sdk.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip \\
    && echo "${CMDLINE_SHA256}  /tmp/sdk.zip" | sha256sum -c - && unzip -q /tmp/sdk.zip -d /opt/android-sdk && rm /tmp/sdk.zip \\
    && (yes || true) | /opt/android-sdk/cmdline-tools/bin/sdkmanager --sdk_root=/opt/android-sdk --licenses > /dev/null \\
    && /opt/android-sdk/cmdline-tools/bin/sdkmanager --sdk_root=/opt/android-sdk "platforms;android-37.0" \\
         "build-tools;36.0.0" "build-tools;${APKSIGNER_TOOLS}" "ndk;${NDK_VERSION}" > /dev/null \\
    && echo "${APKSIGNER_SHA256}  /opt/android-sdk/build-tools/${APKSIGNER_TOOLS}/apksigner" | sha256sum -c - \\
    && echo "${APKSIGNER_JAR_SHA256}  /opt/android-sdk/build-tools/${APKSIGNER_TOOLS}/lib/apksigner.jar" | sha256sum -c - \\
    && chmod -R a+rwX /opt/android-sdk
RUN curl -fsSL --retry 3 --retry-max-time 120 -o /opt/apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v${APKTOOL_VERSION}/apktool_${APKTOOL_VERSION}.jar \\
    && echo "${APKTOOL_SHA256}  /opt/apktool.jar" | sha256sum -c - && chmod 0644 /opt/apktool.jar
DOCKER
cat > "${WS}/ctx/worker.py" <<'PY'
import hashlib, json, pathlib, re, shutil, subprocess, sys, time, traceback, urllib.error, urllib.request, zipfile
W = pathlib.Path('/work')
APP = 'net.clench.wallet'
UPSTREAM = 'd161d82d633347948079cb5bbae0560c2f85622a51c69f3b4a0d283eefc853ca'  # also F-Droid's AllowedAPKSigningKeys
SIGNING = re.compile(r'META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC))')
TAG_KEY = 'cw@clench.net namespaces="git" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAININjtVha/2biugoYkQUT0SwL5Xc9hXFdK1M5067HKdw'
WRAPPER_9_6_1 = '497c8c2a7e5031f6aa847f88104aa80a93532ec32ee17bdb8d1d2f67a194a9c7'  # as published by Gradle
SDK = pathlib.Path('/opt/android-sdk')
TOOLS = SDK / 'build-tools/36.0.0'
NATIVE, BDK = W / 'source/build/native-bdk', 'org.bitcoindevkit:bdk-android'
# Libraries with native code whose source is public, last checked 2027-01-02. Any other one is named as not checked.
OPEN = ('androidx.camera:camera-core', 'androidx.graphics:graphics-path', 'net.java.dev.jna:jna', 'net.zetetic:sqlcipher-android')

class Invalid(Exception):
    '''Wrong input: exit 2. Any other exception is a tool, network or host failure: exit 1, no verdict.'''

def output(args, **kw):
    return subprocess.run([str(x) for x in args], check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kw).stdout

def sha(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1024 * 1024), b''): h.update(b)
    return h.hexdigest()

# ---- official files ----
def get(url, dest):
    # False only if the server says there is no such file. Anything else that fails is no verdict.
    for left in (2, 1, 0):
        try:
            with urllib.request.urlopen(url, timeout=120) as r, open(dest, 'wb') as f:
                shutil.copyfileobj(r, f)
                size = r.headers.get('Content-Length')
            if size and dest.stat().st_size != int(size): raise OSError('Incomplete download: ' + url)
            print('Downloaded', url)
            return True
        except urllib.error.HTTPError as e:
            if e.code == 404: print('Not there:', url); dest.unlink(missing_ok=True); return False
            if not left: raise
        except OSError:
            if not left: raise
        time.sleep(5)

def published(name):
    # The sha256 in the SHA256SUMS of the GitHub release; None if the release has no such file or line.
    sums = W / 'download/SHA256SUMS'
    found = re.findall(r'^([0-9a-f]{64}) [ *]' + re.escape(name) + '$', sums.read_text(), re.M) if sums.exists() else []
    return found[0] if len(found) == 1 else None

def fetch(version):
    d, name = W / 'download', f'clench-{version}-release.apk'
    release = f'https://github.com/clenchwallet/clench-wallet/releases/download/v{version}/'
    if not get(release + name, d / name): raise Invalid(f'The GitHub release v{version} has no {name}.')
    notes, got = [], sha(d / name)
    get(release + 'SHA256SUMS', d / 'SHA256SUMS')
    if published(name) is None: notes.append('The GitHub release has no published sha256 for its APK.')
    elif published(name) != got: raise RuntimeError(f'{name} is {got}, but SHA256SUMS in the same release says {published(name)}.')
    else: print('SHA256SUMS of the release lists the same sha256:', got)
    code = package_fields(d / name).get('versionCode', '')
    if not code.isdigit(): raise RuntimeError('No versionCode in ' + name)
    # F-Droid moves old versions to its archive.
    if not any(get(f'https://f-droid.org/{part}/{APP}_{code}.apk', d / f'{APP}_{code}.apk') for part in ('repo', 'archive')):
        notes.append(f'Not on F-Droid (yet): versionCode {code}. Only the GitHub file was compared.')
    (d / 'notes.txt').write_text(''.join(x + '\n' for x in notes))

def package_fields(p):
    out = output([TOOLS / 'aapt', 'dump', 'badging', p])
    line = next((x for x in out.splitlines() if x.startswith('package: ')), '')
    return dict(re.findall(r"(\w+)='([^']*)'", line))

def signer(p, name):
    # Only apksigner's own "DOES NOT VERIFY" means a bad signature; a crash is a tool failure.
    r = subprocess.run([str(TOOLS / 'apksigner'), 'verify', '--print-certs', str(p)], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode and 'DOES NOT VERIFY' not in r.stdout: raise RuntimeError('apksigner failed: ' + r.stdout[-800:])
    if r.returncode: raise Invalid(f'{name} has no valid signature, so it is not an official file.')
    found = {x.lower() for x in re.findall(r'^(?!Source Stamp).*certificate SHA-256 digest: ([0-9a-fA-F]{64})$', r.stdout, re.M)}
    if not found: raise RuntimeError(f'apksigner names no signer for {name}.')
    return ','.join(sorted(found))

def metadata(p, name, label):
    try:
        with zipfile.ZipFile(p) as z:
            names = z.namelist()
            text = z.read('META-INF/version-control-info.textproto').decode() if 'META-INF/version-control-info.textproto' in names else ''
    except zipfile.BadZipFile: raise Invalid(f'{name} is not an APK (not a ZIP file).')
    if 'AndroidManifest.xml' not in names: raise Invalid(f'{name} is not an APK (no AndroidManifest.xml).')
    f = package_fields(p)
    if f.get('name') != APP: raise Invalid(f'Wrong package in {name}: {f.get("name")!r}; expected {APP}.')
    if f.get('split'): raise Invalid(f'{name} is a split APK; Clench is published as one APK.')
    if not f.get('versionCode', '').isdigit(): raise Invalid(f'Missing versionCode in {name}.')
    revision = re.findall(r'^\s*revision: "([0-9a-f]{40})"$', text, re.M)
    return {'labels': [label], 'path': str(p), 'version': f.get('versionName', ''), 'code': f['versionCode'],
            'signer': signer(p, name), 'hash': sha(p), 'revision': revision[0] if len(revision) == 1 else '',
            'abis': sorted({n.split('/')[1] for n in names if n.startswith('lib/') and n.count('/') >= 2})}

def prepare(selected, requested, arch, mode):
    src, given = pathlib.Path('/input'), mode == 'given'
    paths = [src / selected] if selected else sorted(src.glob('*.apk'))
    if not paths: raise Invalid('No .apk file in the input.')
    if len(paths) > 2: raise Invalid(f'{len(paths)} APKs in the input; expected the GitHub file, the F-Droid file or both.')
    items = []
    for n, p in enumerate(paths):
        if not p.is_file() or not re.fullmatch(r'[\w.+-]+', p.name): raise Invalid(f'Not a regular APK file name: {p.name!r}')
        dest = W / 'official' / f'{n}.apk'  # work on a copy, never on the supplied file
        shutil.copyfile(p, dest)
        x = metadata(dest, p.name, p.name if given else 'F-Droid' if p.name.startswith(APP) else 'GitHub release')
        print(f"Official {p.name}: versionCode {x['code']}, native code {x['abis']}, sha256 {x['hash']}")
        same = next((y for y in items if y['hash'] == x['hash']), None)
        if same: same['labels'] += x['labels']
        else: items.append(x)
    if len({(x['version'], x['code'], x['signer']) for x in items}) != 1: raise Invalid('The official APKs differ in version or signer.')
    x = items[0]
    if not re.fullmatch(r'\d+(\.\d+){1,3}', x['version']): raise Invalid('Unsupported version name: ' + repr(x['version']))
    if requested and x['version'] != requested: raise Invalid(f"--version {requested} disagrees with the APK ({x['version']}).")
    for y in items:
        if arch and arch != 'universal' and arch not in y['abis']: raise Invalid(f"--arch {arch} does not match the native code in the APK: {y['abis']}.")
    if len({y['revision'] for y in items}) != 1 or not x['revision']: raise RuntimeError('The official APKs do not name one commit they were built from.')
    source = "signed with Clench's key" if x['signer'] == UPSTREAM else 'unrecognized signer ' + x['signer']
    (W / 'metadata.json').write_text(json.dumps(items, indent=2) + '\n')
    files = '; '.join(' and '.join(y['labels']) + (' (the same file)' if len(y['labels']) > 1 else '') for y in items)
    (W / 'metadata.fields').write_text(''.join(v + '\n' for v in (x['version'], x['code'], x['signer'], x['hash'], source,
        x['revision'], files, ' '.join(y['hash'] for y in items))))
    print(f"{files}; {source}; built from commit {x['revision']}")

# ---- source ----
def source():
    x = json.loads((W / 'metadata.json').read_text())[0]
    src, rev, tag = W / 'source', x['revision'], 'v' + x['version']
    git = lambda *a: output(['git', '-C', src, *a]).strip()
    head = git('rev-parse', 'HEAD')
    if head != rev: raise RuntimeError(f'The official APK names commit {rev}, but the tag {tag} is {head}.')
    signed = lambda obj: 'SIGNATURE-----' in git('cat-file', '-p', obj)
    if git('cat-file', '-t', 'refs/tags/' + tag) != 'tag': state = 'lightweight (cannot be signed)'
    elif not signed('refs/tags/' + tag): state = 'annotated, not signed'
    else:
        keys = W / 'build/tag-signers'
        keys.write_text(TAG_KEY + '\n')
        r = subprocess.run(['git', '-C', str(src), '-c', 'gpg.ssh.allowedSignersFile=' + str(keys), 'verify-tag', tag],
                           text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        print(r.stdout.strip())
        good = r.returncode == 0 and 'Good "git" signature for cw@clench.net' in r.stdout
        state = 'annotated, ' + ("good signature by Clench's release key (SSH)" if good else 'SIGNATURE NOT VERIFIED with the pinned release key')
    lines = [f'Built: {rev} (named in the official APK; commit of the tag); commit ' + ('signature present, not checked (no pinned key)' if signed(rev) else 'not signed'),
             f'Tag {tag}: {state}']
    gradle = (src / 'app/build.gradle.kts').read_text()
    for key, pattern, want in (('versionName', r'versionName = "([^"]+)"', x['version']), ('versionCode', r'versionCode = (\d+)', x['code'])):
        if re.findall(pattern, gradle) != [want]: raise RuntimeError(f'The source has another {key} than the official APK.')
    # What the image was made for. A later version that needs other tools ends here, before the long build.
    if not (src / 'scripts/release/rebuild-unsigned.sh').is_file(): raise RuntimeError('The source has no scripts/release/rebuild-unsigned.sh.')
    flow = (src / '.github/workflows/release.yml').read_text()
    for path, text, want in (('scripts/native/build-bdk.py', (src / 'scripts/native/build-bdk.py').read_text(), f"NDK_VERSION = '{sys.argv[2]}'"),
                             *(('release.yml', flow, w) for w in sys.argv[3:])):
        if want not in text: raise RuntimeError(f'{path} no longer has "{want}"; this script needs an update.')
    # The wrapper is a program committed to the repository: check it before anything runs it.
    jar = sha(src / 'gradle/wrapper/gradle-wrapper.jar')
    props = (src / 'gradle/wrapper/gradle-wrapper.properties').read_text()
    url = re.search(r'^distributionUrl=(https\\?://services\.gradle\.org/distributions/gradle-([\d.]+))-(?:bin|all)\.zip$', props, re.M)
    if not url or not re.search(r'^distributionSha256Sum=[0-9a-f]{64}$', props, re.M):
        raise RuntimeError('gradle-wrapper.properties names no Gradle release with its sha256.')
    if jar != WRAPPER_9_6_1:
        with urllib.request.urlopen(f'{url[1]}-wrapper.jar.sha256'.replace('\\', ''), timeout=60) as r: want = r.read().decode().strip()
        if jar != want: raise RuntimeError(f'gradle-wrapper.jar {jar} is not the one Gradle published for {url[2]}.')
    print(f'gradle-wrapper.jar sha256 {jar}: published by Gradle. Gradle {url[2]}, pinned by sha256')
    # Listed here, before the build runs, so the build can't change what is listed.
    names = sorted(n for n in git('ls-files', '-z').split('\0') if re.search(r'\.(aar|jar|so|a|dex)$', n) and not n.endswith('/gradle-wrapper.jar'))
    (W / 'build/committed.tsv').write_text(''.join(f'{n}\t-\t{sha(src / n)}\tcommitted in the repository\n' for n in names))
    (W / 'build/source.txt').write_text('\n'.join(lines) + '\n')
    print('\n'.join(lines))

def bdk(ndk):
    # After a failed build: is it because our BDK library is not the one Clench pins? Writes bdk.txt only if so.
    aars = sorted(NATIVE.glob('maven/org/bitcoindevkit/bdk-android/*/*.aar'))
    if len(aars) != 1: print('No BDK package was made, so BDK is not the reason.'); return
    ours = sha(aars[0])
    if ours in (W / 'source/gradle/verification-metadata.xml').read_text(): print('Our BDK package is the one Clench pins, so BDK is not the reason.'); return
    strip, lines, same = next((SDK / 'ndk' / ndk / 'toolchains/llvm/prebuilt').glob('*/bin/llvm-strip')), [], []
    item = json.loads((W / 'metadata.json').read_text())[0]
    with zipfile.ZipFile(item['path']) as z:
        for abi in item['abis']:
            name, made = f'lib/{abi}/libbdkffi.so', W / f'built/{abi}-libbdkffi.so'
            # The Android plugin strips each library before it goes into the APK; do the same with ours.
            output([strip, '--strip-unneeded', '-o', made, NATIVE / f'jni/{abi}/libbdkffi.so'])
            official = hashlib.sha256(z.read(name)).hexdigest()
            (same if official == sha(made) else lines).append(f'{name}: official {official}, ours {sha(made)}')
    print(f'Our BDK package {ours} is not the one Clench pins.', *lines, *same, sep='\n')
    if lines: (W / 'comparison/bdk.txt').write_text('\n'.join(lines) + '\n')

def libs():
    # Each library with native code in our APK: where it comes from, and its sha256.
    with zipfile.ZipFile(W / 'built/ours.apk') as z: inside = {n.rsplit('/', 1)[1] for n in z.namelist() if re.fullmatch(r'lib/[^/]+/[^/]+\.so', n)}
    rows, known = [x.split('\t') for x in (W / 'build/committed.tsv').read_text().splitlines()], {'libbdkffi.so'}
    cache = W / 'gradle-home/caches/modules-2/files-2.1'
    for p in sorted(cache.glob('*/*/*/*/*.aar')):
        with zipfile.ZipFile(p) as z: has = sorted({n.rsplit('/', 1)[1] for n in z.namelist() if re.fullmatch(r'jni/[^/]+/[^/]+\.so', n)} & inside)
        if not has: continue
        group, name, version = p.relative_to(cache).parts[:3]
        known |= set(has)
        rows.append([f'{group}:{name}:{version}', ','.join(has), sha(p), 'public source' if f'{group}:{name}' in OPEN else 'NOT CHECKED whether the source is public'])
    for p in sorted((NATIVE / 'vendor').glob('bdk-android-*.aar')):
        rows.append([f"{BDK}:{p.stem.removeprefix('bdk-android-')}", 'Kotlin part only', sha(p), 'public source'])
    rows += [['unknown', n, '-', 'NOT CHECKED: in no library package'] for n in sorted(inside - known)]
    with open(W / 'ready-made-libraries.tsv', 'w') as f: f.write('library\tfiles\tsha256\tsource\n' + ''.join('\t'.join(r) + '\n' for r in rows))
    (W / 'build/libs.txt').write_text(''.join(f'{a} ({b}), {d}, SHA-256 {c}\n' for a, b, c, d in rows))

# ---- comparison ----
def apk_entries(p):
    with zipfile.ZipFile(p) as z:
        names = [x.filename for x in z.infolist() if not x.is_dir()]
        if len(names) != len(set(names)): raise RuntimeError('Duplicate ZIP entry in ' + str(p))
        return {n: z.read(n) for n in names}

def decode(folder, off, ours, manifest, resources):
    # Only shows the reader what a difference is. It never changes the verdict, and failing does not hide anything.
    try:
        for label, apk in (('official', off), ('built', ours)):
            if manifest: (folder / f'manifest_{label}.txt').write_text(output([TOOLS / 'aapt', 'dump', 'xmltree', apk, 'AndroidManifest.xml']))
            if resources: output(['java', '-jar', '/opt/apktool.jar', 'd', '-f', '--no-src', '--frame-path', '/tmp/framework', '-o', folder / (label + '-decoded'), apk])
        with open(folder / 'diff_decoded.txt', 'w') as log:
            if manifest: subprocess.run(['diff', '-u', 'manifest_official.txt', 'manifest_built.txt'], cwd=folder, stdout=log, stderr=log)
            if resources: subprocess.run(['diff', '-ru', 'official-decoded/res', 'built-decoded/res'], cwd=folder, stdout=log, stderr=log)
    except (OSError, subprocess.CalledProcessError) as e: (folder / 'diff_decoded.txt').write_text(f"Not decoded: {e} {getattr(e, 'stderr', '')}\n")

def compare():
    items, ours = json.loads((W / 'metadata.json').read_text()), W / 'built/ours.apk'
    f = package_fields(ours)
    if (f.get('name'), f.get('versionName'), f.get('versionCode')) != (APP, items[0]['version'], items[0]['code']): raise RuntimeError('Our APK is another app or version.')
    b, built, summary, block, failed = apk_entries(ours), sha(ours), [], [], False
    for n, item in enumerate(items):
        off, label, folder = pathlib.Path(item['path']), ' and '.join(item['labels']), W / f'comparison/file-{n + 1}'
        folder.mkdir()
        a, remaining, accepted = apk_entries(off), [], []
        for name in sorted(set(a) | set(b)):
            if a.get(name) == b.get(name): continue
            line = ('Only in ours: ' if name not in a else 'Only in official: ' if name not in b else 'Differs: ') + name
            if name not in b and SIGNING.fullmatch(name): accepted.append(line + ' [official signature file]')
            else: remaining.append(line)
        differs = {x[9:] for x in remaining if x.startswith('Differs: ')}
        if differs & {'AndroidManifest.xml', 'resources.arsc'}: decode(folder, off, ours, 'AndroidManifest.xml' in differs, 'resources.arsc' in differs)
        for name, lines in (('diff_full.txt', sorted(remaining + accepted)), ('diff_remaining.txt', remaining), ('accepted.txt', accepted)):
            (folder / name).write_text(''.join(x + '\n' for x in lines))
        failed |= bool(remaining)
        total = f'{len(set(a) | set(b))} files, raw {len(remaining + accepted)}, accepted {len(accepted)}, unaccounted {len(remaining)}'
        block += [f"{label} - official {item['hash']} - built {built} - " + ('0 (DOES NOT MATCH)' if remaining else '1 (MATCHES)'), 'Totals: ' + total]
        block += remaining[:5] + ([f'... and {len(remaining) - 5} more'] if len(remaining) > 5 else [])
        summary.append(f"{label}, SHA-256 {item['hash']}: {'differs' if remaining else 'matches'}; {total}.")
        print(f'\n{label}: {total}' + ('\nFirst differences (at most five):' if remaining or accepted else ''))
        for x in (remaining + accepted)[:5]: print('  ' + x)
        print('Full lists:', str(folder).replace('/work', 'workspace', 1))
    want = published(f"clench-{items[0]['version']}-unsigned.apk")
    if want: summary.append(f"Our unsigned APK is {'byte for byte the one' if want == built else 'not the same file as the one'} in Clench's GitHub release (SHA-256 {built}); this does not count for the verdict.")
    for name, lines in (('block', block), ('summary', summary), ('verdict', ['not_reproducible' if failed else 'reproducible'])):
        (W / f'comparison/{name}.txt').write_text('\n'.join(lines) + '\n')

try:
    if sys.argv[1] == 'source': source()
    else: {'fetch': fetch, 'prepare': prepare, 'bdk': bdk, 'libs': libs, 'compare': compare}[sys.argv[1]](*sys.argv[2:])
except Invalid as e:
    print('ERROR:', e, file=sys.stderr)
    sys.exit(2)
except Exception as e:
    traceback.print_exc()
    print(f'ERROR: {type(e).__name__}: {e} {(getattr(e, "stderr", None) or "")[-800:]}', file=sys.stderr)
    sys.exit(1)
PY
bg "${WS}/image.log" ws_ctr build --platform linux/amd64 -t "$IMG" -f "${WS}/ctx/Dockerfile" "${WS}/ctx" \
  || nov "The build image failed (network, apt, the Android SDK or a pinned download; see image.log); nothing was built."
# Only the download and the source check have a network.
work() { local n="$1"; shift; local -a net=(--network none)
  [[ "$n" != fetch && "$n" != source ]] || net=()
  crun "$n" "${net[@]}" -v "${WS}:/work" "$IMG" python3 /work/ctx/worker.py "$@"; }

ws_section "Official APK"
declare -a YAML_HASHES=()
mode=given; missing=""
if [[ -z "$binary_arg" ]]; then
  mode=downloaded; rc=0
  bg "${WS}/build/fetch.log" work fetch fetch "$version_arg" || rc=$?
  [[ $rc -ne 2 ]] || inv "No GitHub release APK of version ${version_arg}; supply the file(s) with --binary"
  [[ $rc -eq 0 ]] || nov "Could not download the official APKs (see the error above)."
  missing="$(cat "${WS}/download/notes.txt")" || nov "No download record."
  binary_arg="${WS}/download"
fi
if [[ -d "$binary_arg" ]]; then in_dir="$binary_arg"; selected=""; else in_dir="$(dirname "$binary_arg")"; selected="$(basename "$binary_arg")"; fi
rc=0; crun meta --network none -v "${WS}:/work" -v "${in_dir}:/input:ro" "$IMG" \
  python3 /work/ctx/worker.py prepare "$selected" "$version_arg" "$arch_arg" "$mode" || rc=$?
[[ $rc -ne 2 || ( "$mode" == downloaded && -z "$arch_arg" ) ]] || inv "This input can't be verified by this script (see the error above)"
[[ $rc -eq 0 ]] || nov "Could not read the official APK."
mapfile -t meta < "${WS}/metadata.fields"
[[ ${#meta[@]} -eq 8 ]] || nov "Incomplete metadata for the official APK."
vname="${meta[0]}"; vcode="${meta[1]}"; signer="${meta[2]}"; app_hash="${meta[3]}"; source_name="${meta[4]}"; commit="${meta[5]}"; files="${meta[6]}"
if [[ "$mode" == downloaded ]]; then
  [[ "$source_name" != unrecognized* ]] || nov "The downloaded APK has an unknown signer (${signer})."
  read -r -a YAML_HASHES <<< "${meta[7]}"
fi
channel="Official file: ${files}, ${source_name}${missing:+
${missing}}"

ws_section "Source v${vname}"
ws_git_checkout "$IMG" "$REPO_URL" "v${vname}" "${WS}/source"
[[ "$WS_COMMIT" == "$commit" ]] || nov "The official APK names commit ${commit}, but the tag v${vname} is ${WS_COMMIT}."
work source source "$NDK_VERSION" "APKSIGNER_BUILD_TOOLS_VERSION: ${APKSIGNER_TOOLS}" "EXPECTED_APKSIGNER_SHA256: ${APKSIGNER_SHA256}" \
  "EXPECTED_APKSIGNER_JAR_SHA256: ${APKSIGNER_JAR_SHA256}" || nov "The source can't be used (see the error above)."
source_lines="$(cat "${WS}/build/source.txt")" || nov "No source record."
# Fetched now, so a long build isn't followed by a failed download.
have_bl=0
if crun blget -v "${WS}/record:/bl" "$IMG" curl -fsSL --retry 3 --retry-max-time 120 --max-time 60 -o /bl/ws-buildlock.sh \
     "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   && [[ "$(ws_sha256 "${WS}/record/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then have_bl=1; fi

ws_section "Build"
ws_info "Clench's own rebuild-unsigned.sh: BDK from source, then Gradle assembleRelease, no build cache, empty Gradle home."
BLOG="${WS}/build/build.log"; rc=0
bg "$BLOG" crun build -v "${WS}/source:/build/source" -v "${WS}/gradle-home:/build/gradle-home" -v "${WS}/home:/build/home" \
  -v "${WS}/built:/build/built" -w /build/source -e HOME=/build/home -e GRADLE_USER_HOME=/build/gradle-home \
  -e ANDROID_USER_HOME=/build/home/.android -e JAVA_TOOL_OPTIONS=-Duser.home=/build/home \
  -e APKSIGNER_BUILD_TOOLS_VERSION="$APKSIGNER_TOOLS" -e EXPECTED_APKSIGNER_SHA256="$APKSIGNER_SHA256" \
  -e EXPECTED_APKSIGNER_JAR_SHA256="$APKSIGNER_JAR_SHA256" "$IMG" timeout -k 60 "$BUILD_TIMEOUT" bash -c '
    scripts/release/rebuild-unsigned.sh /build/built/ours.apk || exit
    echo "Android SDK packages:"; cd "$ANDROID_HOME" && find . -maxdepth 3 -name source.properties | sort | while read -r f; do
      echo "$(dirname "$f") $(sed -n "s/^Pkg.Revision *= *//p" "$f")"; done' || rc=$?
if [[ $rc -ne 0 ]]; then
  [[ $rc -ne 124 && $rc -ne 137 ]] || nov "The build was ended after ${BUILD_TIMEOUT} s or killed (exit ${rc}; see build/build.log)."
  [[ $rc -eq 1 ]] || nov "The build container ended with exit ${rc} (see build/build.log)."
  if grep -q 'Dependency verification failed' "$BLOG"; then
    work bdk bdk "$NDK_VERSION" || nov "Could not check our BDK library against the official one."
    if [[ -s "${WS}/comparison/bdk.txt" ]]; then
      bdk_lines="$(cat "${WS}/comparison/bdk.txt")"
      ws_error "Our build of BDK's native library differs from the official one, so Clench's build stopped."
      ws_write_yaml not_reproducible "BDK's native library, built from source with Clench's own script, differs from the one in the official APK. Clench pins the sha256 of this library, so the build stopped there and the rest of the app was not compared.
${bdk_lines}
${APP_ID} ${vname} (versionCode ${vcode}), SHA-256 ${app_hash}. ${channel}
${source_lines}" "${YAML_HASHES[@]}"
      echo
      ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" not_reproducible "$app_hash" "$commit" "BUILDS DO NOT MATCH BINARIES
${bdk_lines}

Revision, tag (and its signature):
${source_lines}"
      echo "Workspace: ${WS}"
      exit 1
    fi
  fi
  # The network, disk and memory messages of curl, Python and cargo; the library knows Gradle's.
  hit="$(grep -m1 -E 'curl: \([0-9]+\)|URLError|Could(n.t| not) resolve host|name resolution|[Ff]ailed to (download|fetch|get) |spurious network error|checksum mismatch|range response|signal: 9|SIGKILL|No space left|Cannot allocate memory|[Tt]imed out|Connection reset' "$BLOG")" || [[ $? -eq 1 ]] || nov "Could not read the build log."
  why="$(ws_gradle_failure_kind "$BLOG")"
  if [[ -n "$hit" ]]; then why="infra: ${hit:0:160}"
  elif [[ "$why" == unknown ]] && grep -qE '^error\[E[0-9]+\]' "$BLOG" && grep -q '^error: could not compile' "$BLOG"; then why=source; fi
  [[ "$why" == source ]] || nov "The build failed (${why}): no compiler or resource error, so not a verdict on the source (see build/build.log)."
  ws_error "The build failed with a compiler or resource error (see build/build.log)."
  ws_write_yaml ftbfs "${APP_ID} ${vname} at ${commit} does not build: compiler or resource error. SHA-256 ${app_hash}. ${channel}" "${YAML_HASHES[@]}"
  exit 1
fi
[[ -s "${WS}/built/ours.apk" ]] || nov "The build left no APK."
ws_info "Lines with SKIPPED in the build log: $(grep -c SKIPPED "$BLOG" || true)"

ws_section "Build record (verdict unaffected)"
BUILD_LOCK_FILE=""; n_lock=0; n_cargo=0; bl_rc=none
if [[ $have_bl -eq 1 ]]; then
  bl_rc=0
  crun lock --network none -v "${WS}/record:/bl" -v "${WS}/gradle-home:/gradle-home:ro" -v "${WS}/source:/source:ro" "$IMG" \
    timeout 1800 bash /bl/ws-buildlock.sh --out /bl/out --gradle-home /gradle-home --src /source --cargo-home /source/build/native-bdk/cargo-home \
    --app-id "$APP_ID" --version "$vname" --platform android --commit "$commit" > "${WS}/record/build-lock.log" 2>&1 || bl_rc=$?
  n_lock="$(grep -o '"ecosystem": *"gradle"' "${WS}/record/out/build-lock.json" 2>/dev/null | wc -l || true)"
  n_cargo="$(grep -o '"ecosystem": *"cargo"' "${WS}/record/out/build-lock.json" 2>/dev/null | wc -l || true)"
fi
# ABS publishes any build-lock.json it finds, so an unusable one is removed.
if [[ "$bl_rc" == 0 && "$n_lock" -gt 0 && "$n_cargo" -gt 0 ]] && mv -T "${WS}/record/out" "${WS}/build-lock"; then
  BUILD_LOCK_FILE="${WS}/build-lock/build-lock.json"
  ws_ok "build-lock.json: ${n_lock} Gradle and ${n_cargo} cargo entries, sha256 $(ws_sha256 "$BUILD_LOCK_FILE")"
else
  rm -rf -- "${WS}/record/out"
  ws_warn "No usable build-lock.json (exit ${bl_rc}, ${n_lock} Gradle and ${n_cargo} cargo entries; see ${WS}/record)"
fi
work libs libs || nov "Could not list the ready-made libraries."
libs="$(cat "${WS}/build/libs.txt")" || nov "No list of the ready-made libraries."
own_note="BDK's native library (libbdkffi.so), the wallet engine, was built from source in this run.
Ready-made libraries with native code in the app, not rebuilt yet (#1034); they don't change the verdict:
${libs:-none}"
[[ "$libs" == *"NOT CHECKED"* ]] || own_note+="
No closed library found (last checked 2027-01-02)."
ws_info "$own_note"

ws_section "Comparison"
bg "${WS}/comparison/comparison.log" work cmp compare \
  || nov "The comparison did not finish (a tool failed; see comparison/comparison.log)."
verdict="$(cat "${WS}/comparison/verdict.txt")" || nov "The comparison left no verdict."
case "$verdict" in
  reproducible)     rc=0; head_line="BUILDS MATCH BINARIES" ;;
  not_reproducible) rc=1; head_line="BUILDS DO NOT MATCH BINARIES" ;;
  *) nov "Unknown comparison result '${verdict}'." ;;
esac
summary="$(cat "${WS}/comparison/summary.txt")" || nov "The comparison left no summary."
ws_write_yaml "$verdict" "${APP_ID} ${vname} (versionCode ${vcode}). ${channel}
${summary}
Accepted: signature files that only the official APK has.
${source_lines}
${own_note}" "${YAML_HASHES[@]}"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
$(cat "${WS}/comparison/block.txt")

Revision, tag (and its signature):
${source_lines}"
echo
echo "Hash legend: appHash = SHA-256 of the official APK exactly as supplied, the GitHub file if there are two (publish this one)."
echo "Built hash: our unsigned APK, built/ours.apk (evidence only)."
echo "$channel"
echo "Ready-made libraries: ${WS}/ready-made-libraries.tsv"
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Workspace: ${WS}"
exit "$rc"
