#!/usr/bin/env bash
# vultisig-v0.1.0_build.sh - reproducible-build check of Vultisig (com.vultisig.wallet) for Android
# Version:          v0.1.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-25
# Project:          https://github.com/vultisig/vultisig-android
# License: MIT. Changelog: script-notes/android/com.vultisig.wallet/changelog.md
#
# One script for both channels: the Google Play split set and the universal APK of the GitHub release.
# Steps: read the official file(s); read the commit they were built from (META-INF/version-control-info.textproto);
# clone the repository and check out that commit; bundleRelease; make the APKs from the bundle with bundletool;
# compare them with the official ones entry by entry; write COMPARISON_RESULTS.yaml beside this script.
# Everything but this script and the library download runs in containers. No smartphone.
# - The commit, not the tag: v1.0.126 points at 29a4004b, the official APKs name f680c621, the head of a pull request
#   that was squash-merged. The commit is accepted only if it is on a branch or tag of the repository, or if a commit
#   on the default branch has the same files. Otherwise there is no verdict.
# - Play splits: bundletool makes the languages and densities given, from a copy of the bundle with
#   BundleConfig sparseEncoding=VARIANT_FOR_SDK_32 (the variant Play serves to SDK 32+). GitHub: --mode=universal.
# - Accepted, everything else counts: root signature files and stamp-cert-sha256 that only the official APK has;
#   the meta-data Google Play adds to the manifest, by exact name and value; resources.arsc if only typesCount
#   differs and it equals the real number of type chunks.
# - Ready-made libraries (app/libs, Trust Wallet Core) are listed with their sha256, not rebuilt yet (#1034).
# Env GITHUB_TOKEN: a classic token with read:packages and nothing else, for Trust Wallet Core on GitHub Packages.
# It reaches the build container by name, as GH_TOKEN. The log is masked and the workspace searched for it at exit.
# Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict. A network or tool failure gives
# no verdict (#1036); ftbfs needs a compiler or resource error in the Gradle log.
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

APP_ID="com.vultisig.wallet"
REPO_URL="https://github.com/vultisig/vultisig-android.git"
BASE_IMG="docker.io/library/eclipse-temurin:21-jdk-jammy@sha256:22f88be5b263ffcbe2e2d70eeea13478a6010736146194f0bfb7f68d91d5bbf1"
CMDLINE_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"      # cmdline-tools 11076708
BUNDLETOOL_VERSION="1.18.3"                                                            # the one AGP 9.2.1 depends on
BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
APKTOOL_VERSION="3.0.3"
APKTOOL_SHA256="dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423"
BUILDLOCK_REV="d2bf8a242fd9cc7a3d050d8060c191f04ad31ae8"                               # ws-buildlock 0.5.0
BUILDLOCK_SHA256="b927cb139ee3c2e3f8c8129ee80d28a09a368221d758366fbcb96a9726a7e17f"
BUILD_TIMEOUT=14400                                                                    # seconds; ABS stops a job at 6 h

nov() { ws_no_verdict "$1"; }   # says nothing about the source: no YAML
inv() { ws_invalid "$1"; }      # invalid parameters: exit 2, no YAML

ws_refuse_root
ws_install_traps

usage() {
  cat <<USAGE
Usage: $(basename "$SCRIPT_PATH") --binary <folder or .zip of the Play splits | GitHub APK> [--version <v>] [--arch <abi>]
       $(basename "$SCRIPT_PATH") --version <v>
 --binary, --apk  Google Play: base.apk with all its split_config APKs. GitHub: the universal APK.
 --version        E.g. 1.0.126. With --binary: must agree with the APK. Alone: download the GitHub release APK.
 --arch           Checked against the native code in the APKs; read from them if not given.
 --type           Accepted, not used.
Env GITHUB_TOKEN  Required: classic token with read:packages only. Never pass it as an argument.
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
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 1.0.126)"
[[ "$arch_arg" =~ ^(|arm64-v8a|armeabi-v7a|x86|x86_64)$ ]] || inv "Unsupported --arch '${arch_arg}'"
[[ -n "$binary_arg" || -n "$version_arg" ]] || { usage; inv "--binary or --version is required"; }
if [[ -n "$binary_arg" ]]; then
  [[ -f "$binary_arg" || -d "$binary_arg" ]] || inv "--binary not found: ${binary_arg}"
  binary_arg="$(readlink -f "$binary_arg")"
fi
[[ "${binary_arg}${WS_CALLER_DIR}" != *[:$'\n']* ]] || inv "Paths must not contain a colon or a newline"
[[ -n "${GITHUB_TOKEN:-}" ]] || inv "GITHUB_TOKEN is not set. Trust Wallet Core is on GitHub Packages, which wants a token with read:packages even for public packages."
[[ "$GITHUB_TOKEN" =~ ^[A-Za-z0-9_]{20,}$ ]] || inv "GITHUB_TOKEN does not look like a GitHub token (value not shown)."
export GITHUB_TOKEN

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine

# Every container is named and tracked, so the exit trap stops it if the run ends early.
CN="vultisig-${WS_RUN_ID}"
for c in fetch meta source blget build libs lock cmp; do ws_track_container "${CN}-${c}"; done
# shellcheck disable=SC2046
crun() { local n="${CN}-$1"; shift; ws_ctr run --rm --name "$n" $(ws_user_flags) -e HOME=/tmp "$@"; }
# Replaces the token with *** in each output line.
read -r -d '' MASK_AWK <<'AWK' || true
BEGIN { t = ENVIRON["GITHUB_TOKEN"] }
{ s = $0; o = ""; while ((i = index(s, t)) > 0) { o = o substr(s, 1, i - 1) "***"; s = substr(s, i + length(t)) }
  print o s; fflush() }
AWK
# Long steps run in the background, so a stop ends them at once: bash defers a trap while a foreground command
# runs. bg LOG COMMAND...: masked output to the terminal and LOG; returns the command's exit code, 90 if the log failed.
BG=""
bg() { local rc=0 s log="$1"; shift
  { "$@" 2>&1 | awk "$MASK_AWK" | tee "$log" || { s=("${PIPESTATUS[@]}"); [[ "${s[1]}${s[2]}" == 00 ]] || exit 90; exit "${s[0]}"; }; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k; for k in $(ps -o pid= --ppid "$1" 2>/dev/null); do kill_tree "$k"; done; kill "$1" 2>/dev/null; return 0; }
# token_files PATH...: names of files holding the token (read from a file descriptor, never an argument); grep's status.
token_files() { grep -rlsF -f <(printf '%s\n' "$GITHUB_TOKEN") "$@"; }
WS=""
# At exit: stop what still runs, then look for the token in the workspace.
ws_cleanup_hook() {
  local c rc=0 hits
  [[ -z "$BG" ]] || kill_tree "$BG"
  [[ -n "$WS" && -d "$WS" ]] || return 0
  for c in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$c" &>/dev/null || true; done
  hits="$(token_files "$WS")" || rc=$?
  if [[ -n "$hits" ]]; then ws_warn "GITHUB_TOKEN is in these workspace files, do not share them: ${hits//$'\n'/, }"
  elif [[ $rc -eq 1 ]]; then ws_ok "Token search: GITHUB_TOKEN is in no workspace file."
  else ws_warn "The token search did not finish; check the workspace before you share files."; fi
  return 0
}

ws_workspace vultisig "${version_arg:-provided}"
WS="$WS_WORKDIR"
IMG="localhost/ws-vultisig:${WS_RUN_ID}"; ws_track_image "$IMG"
mkdir -p "${WS}/ctx" "${WS}/official" "${WS}/download" "${WS}/build" "${WS}/gradle-home" "${WS}/home" "${WS}/built" \
  "${WS}/comparison" "${WS}/record" || nov "Cannot populate workspace ${WS}"

ws_section "Build image"
cat > "${WS}/ctx/Dockerfile" <<DOCKER
FROM ${BASE_IMG}
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl diffutils git python3 unzip \\
    && rm -rf /var/lib/apt/lists/*
ENV LANG=C.UTF-8 ANDROID_HOME=/opt/android-sdk
RUN curl -fsSL --retry 3 --retry-max-time 120 -o /tmp/sdk.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip \\
    && echo "${CMDLINE_SHA256}  /tmp/sdk.zip" | sha256sum -c - && unzip -q /tmp/sdk.zip -d /opt/android-sdk && rm /tmp/sdk.zip \\
    && (yes || true) | /opt/android-sdk/cmdline-tools/bin/sdkmanager --sdk_root=/opt/android-sdk --licenses > /dev/null \\
    && /opt/android-sdk/cmdline-tools/bin/sdkmanager --sdk_root=/opt/android-sdk "platforms;android-36" "build-tools;36.0.0" > /dev/null \\
    && chmod -R a+rwX /opt/android-sdk
RUN curl -fsSL --retry 3 --retry-max-time 120 -o /opt/bundletool.jar https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar \\
    && curl -fsSL --retry 3 --retry-max-time 120 -o /opt/apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v${APKTOOL_VERSION}/apktool_${APKTOOL_VERSION}.jar \\
    && echo "${BUNDLETOOL_SHA256}  /opt/bundletool.jar" | sha256sum -c - && echo "${APKTOOL_SHA256}  /opt/apktool.jar" | sha256sum -c - \\
    && chmod 0644 /opt/*.jar
ENV PATH="/opt/android-sdk/build-tools/36.0.0:\${PATH}"
DOCKER
cat > "${WS}/ctx/SetSparse.java" <<'JAVA'
// Copies a bundle entry by entry; only BundleConfig.pb changes.
import java.io.*; import java.util.*; import java.util.zip.*; import com.android.bundle.Config.*;
public class SetSparse { public static void main(String[] a) throws Exception {
  try (ZipFile in = new ZipFile(a[0]); ZipOutputStream out = new ZipOutputStream(new FileOutputStream(a[1]))) {
    for (Enumeration<? extends ZipEntry> en = in.entries(); en.hasMoreElements();) {
      ZipEntry e = en.nextElement(); byte[] b = in.getInputStream(e).readAllBytes();
      if (e.getName().equals("BundleConfig.pb")) {
        BundleConfig.Builder c = BundleConfig.parseFrom(b).toBuilder();
        ResourceOptimizations.Builder r = c.getOptimizationsBuilder().getResourceOptimizationsBuilder();
        System.out.println("BundleConfig sparseEncoding: " + r.getSparseEncoding() + " -> VARIANT_FOR_SDK_32");
        r.setSparseEncoding(ResourceOptimizations.SparseEncoding.VARIANT_FOR_SDK_32);
        b = c.build().toByteArray(); }
      ZipEntry o = new ZipEntry(e.getName()); o.setTime(e.getTime());
      if (e.getMethod() == ZipEntry.STORED) { CRC32 k = new CRC32(); k.update(b);
        o.setMethod(ZipEntry.STORED); o.setSize(b.length); o.setCompressedSize(b.length); o.setCrc(k.getValue()); }
      out.putNextEntry(o); out.write(b); out.closeEntry(); } } } }
JAVA
cat > "${WS}/ctx/worker.py" <<'PY'
import hashlib, json, pathlib, re, shutil, struct, subprocess, sys, traceback, urllib.error, urllib.request, zipfile
W = pathlib.Path('/work')
APP = 'com.vultisig.wallet'
UPSTREAM = '5e55875ebb5b57d834fe8d0c2d58021f076de68e0660dfb4dc9ad1c8c1d95dda'
SIGNING = re.compile(r'META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC))')
ABIS = {'arm64_v8a': 'arm64-v8a', 'armeabi_v7a': 'armeabi-v7a', 'x86': 'x86', 'x86_64': 'x86_64'}
DPIS = {'ldpi': 120, 'mdpi': 160, 'tvdpi': 213, 'hdpi': 240, 'xhdpi': 320, 'xxhdpi': 480, 'xxxhdpi': 640}
WRAPPER_8_14 = '7d3a4ac4de1c32b59bc6a4eb8ecb8e612ccd0cf1ae1e99f66902da64df296172'  # as published for Gradle 8.14 to 8.14.5

class Invalid(Exception):
    '''Wrong input: exit 2. Any other exception is a tool, network or host failure: exit 1, no verdict.'''

def output(args, **kw):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kw).stdout

def sha(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1024 * 1024), b''): h.update(b)
    return h.hexdigest()

# ---- official files ----
def fetch(version):
    for name in (f'vultisig-v{version}.apk', f'v{version}.apk'):  # releases up to v1.0.119 have the short name
        url, dest = f'https://github.com/vultisig/vultisig-android/releases/download/v{version}/{name}', W / 'download' / name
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
    raise Invalid(f'The GitHub release v{version} has no APK.')

def package_fields(p):
    out = output(['aapt', 'dump', 'badging', str(p)])
    line = next((x for x in out.splitlines() if x.startswith('package: ')), '')
    return dict(re.findall(r"(\w+)='([^']*)'", line), sdk=''.join(re.findall(r"^sdkVersion:'(\d+)'$", out, re.M)))

def signer(p, name):
    # Only apksigner's own "DOES NOT VERIFY" means a bad signature; a crash is a tool failure.
    r = subprocess.run(['apksigner', 'verify', '--print-certs', str(p)], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode and 'DOES NOT VERIFY' not in r.stdout: raise RuntimeError('apksigner failed: ' + r.stdout[-800:])
    if r.returncode: raise Invalid(f'The signature of {name} does not verify.')
    # The source stamp of Google Play has a certificate of its own; it is not the signer of the app.
    found = {x.lower() for x in re.findall(r'^(?!Source Stamp).*certificate SHA-256 digest: ([0-9a-fA-F]{64})$', r.stdout, re.M)}
    if not found: raise RuntimeError(f'apksigner names no signer for {name}.')
    return ','.join(sorted(found))

def metadata(p, name):
    try:
        with zipfile.ZipFile(p) as z: names = z.namelist()
    except zipfile.BadZipFile: raise Invalid(f'{name} is not an APK (not a ZIP file).')
    if 'AndroidManifest.xml' not in names: raise Invalid(f'{name} is not an APK (no AndroidManifest.xml).')
    f = package_fields(p)
    if f.get('name') != APP: raise Invalid(f'Wrong package in {name}: {f.get("name")!r}; expected {APP}.')
    if not f.get('versionCode', '').isdigit(): raise Invalid(f'Missing versionCode in {name}.')
    return {'name': name, 'path': str(p), 'split': f.get('split', ''), 'version': f.get('versionName', ''),
            'code': f['versionCode'], 'sdk': f['sdk'], 'signer': signer(p, name), 'hash': sha(p),
            'abis': sorted({n.split('/')[1] for n in names if n.startswith('lib/') and n.count('/') >= 2})}

def prepare(selected, requested, arch):
    src = pathlib.Path('/input')
    if selected.lower().endswith('.zip'):
        try:
            with zipfile.ZipFile(src / selected) as z:
                members = [x for x in z.infolist() if not x.is_dir() and x.filename.lower().endswith('.apk')]
                src = W / 'official/zip'; src.mkdir()
                for n, x in enumerate(members):
                    with z.open(x) as i, open(src / f'{n:02}-{pathlib.PurePosixPath(x.filename).name}', 'wb') as o: shutil.copyfileobj(i, o)
        except zipfile.BadZipFile: raise Invalid('The given .zip is not a ZIP file.')
        selected = ''
    paths = [src / selected] if selected else sorted(src.glob('*.apk'))
    if not paths: raise Invalid('No .apk files in the input.')
    items = []
    for n, p in enumerate(paths):
        if not p.is_file() or not re.fullmatch(r'[\w.+-]+', p.name): raise Invalid(f'Not a regular APK file name: {p.name!r}')
        dest = W / 'official' / f'{n:02}.apk'  # work on a copy, never on the supplied file
        shutil.copyfile(p, dest)
        items.append(metadata(dest, p.name))
    if len({(x['code'], x['signer']) for x in items}) != 1: raise Invalid('The supplied APKs mix versions or signers.')
    by = {x['split']: x for x in items}
    if len(by) != len(items): raise Invalid('Two of the supplied APKs are the same split; give one split set.')
    if '' not in by: raise Invalid('No base APK in the input.')
    base = by['']
    info = {'items': sorted(items, key=lambda x: x['split']), 'languages': [], 'densities': []}
    if len(items) == 1 and base['abis']:
        info['kind'], abis = 'universal', base['abis']
        if len(abis) < 2: raise Invalid('An APK for one ABI only: neither a Play split set nor the universal GitHub APK.')
    else:
        info['kind'], abis = 'play', []
        for s in filter(None, by):
            c = s.removeprefix('config.')
            if c in ABIS: abis.append(ABIS[c])
            elif c in DPIS: info['densities'].append(c)
            elif re.fullmatch(r'[a-z]{2,3}', c): info['languages'].append(c)
            else: raise Invalid(f'Unknown split {s!r}.')
        native = sorted({a for x in items for a in x['abis']})
        if len(abis) != 1 or native != abis or not info['languages'] or not info['densities']:
            raise Invalid(f'Expected base.apk with all its splits: one ABI, density and language. Given: {sorted(filter(None, by))}, native code {native}.')
    if not base['sdk']: raise Invalid('The base APK names no minSdkVersion.')
    info['sdk'] = int(base['sdk'])  # Play writes the floor of the variant it served: 32 on Android 12L and later, else the app's own
    if arch and arch not in abis: raise Invalid(f'--arch {arch} does not match the native code in the input: {abis}.')
    info['abis'] = abis
    if not re.fullmatch(r'\d+(\.\d+){1,3}', base['version']): raise Invalid('Unsupported version name: ' + repr(base['version']))
    if requested and base['version'] != requested: raise Invalid(f"--version {requested} disagrees with the APK ({base['version']}).")
    with zipfile.ZipFile(base['path']) as z:
        try: text = z.read('META-INF/version-control-info.textproto').decode()
        except KeyError: text = ''
    revision = re.findall(r'^\s*revision: "([0-9a-f]{40})"$', text, re.M)
    if len(revision) != 1: raise RuntimeError('The official APK does not name the commit it was built from.')
    info['source'] = 'signed by Vultisig' if base['signer'] == UPSTREAM else 'unrecognized signer ' + base['signer']
    info.update(version=base['version'], code=base['code'], revision=revision[0])
    (W / 'metadata.json').write_text(json.dumps(info, indent=2) + '\n')
    (W / 'metadata.fields').write_text(''.join(x + '\n' for x in (base['version'], base['code'], base['signer'], base['hash'],
        info['source'], info['kind'], revision[0])))
    for x in info['items']: print(f"Official {x['name']}: {x['split'] or 'base'}, native code {x['abis'] or 'none'}, sha256 {x['hash']}")
    print(f"{info['kind']} input, {info['source']}, built from commit {revision[0]}")

# ---- source ----
def source():
    info = json.loads((W / 'metadata.json').read_text())
    src, rev, tag = W / 'source', info['revision'], 'v' + info['version']
    git = lambda *a: output(['git', '-C', str(src), *a]).strip()
    def signed(obj): return 'signature present, not checked (no pinned key)' if 'SIGNATURE-----' in git('cat-file', '-p', obj) else 'not signed'
    lines = []
    tagged, annotated = git('rev-parse', tag + '^{commit}'), git('cat-file', '-t', 'refs/tags/' + tag) == 'tag'
    if subprocess.run(['git', '-C', str(src), 'cat-file', '-e', rev + '^{commit}'], stderr=subprocess.DEVNULL).returncode:
        git('fetch', '--quiet', 'origin', rev)
    # GitHub also hands out commits that only a fork or an open pull request holds, so a hash alone proves no origin.
    refs = git('for-each-ref', '--contains', rev, '--format=%(refname:short)', 'refs/remotes/origin', 'refs/tags').split()
    if refs: where = 'on ' + ', '.join(refs[:3])
    else:
        tree = git('rev-parse', rev + '^{tree}')
        same = [c for c, t in (x.split() for x in git('log', '--format=%H %T', 'refs/remotes/origin/HEAD').splitlines()) if t == tree]
        if not same: raise RuntimeError(f'Commit {rev} is on no branch or tag, and no commit on the default branch has the same files.')
        where = f'on no branch or tag; same files as {same[-1]} on the default branch'
    git('-c', 'advice.detachedHead=false', 'checkout', '--quiet', rev)
    git('submodule', 'update', '--quiet', '--init', '--recursive')
    if git('rev-parse', 'HEAD') != rev: raise RuntimeError('The checkout is not at ' + rev)
    lines.append(f'Built: {rev} (named in the official APK; {where}); commit {signed(rev)}')
    lines.append(f"Tag {tag}: {tagged}, {'annotated, ' + signed('refs/tags/' + tag) if annotated else 'lightweight (cannot be signed)'}"
                 + ('' if tagged == rev else '; not the commit of the official APK'))
    gradle = (src / 'app/build.gradle.kts').read_text()
    for key, pattern, want in (('versionName', r'versionName = "([^"]+)"', info['version']), ('versionCode', r'versionCode = (\d+)', info['code'])):
        if re.findall(pattern, gradle) != [want]: raise RuntimeError(f'The source has another {key} than the official APK.')
    # The wrapper is a program committed to the repository: check it before anything runs it.
    jar = sha(src / 'gradle/wrapper/gradle-wrapper.jar')
    props = (src / 'gradle/wrapper/gradle-wrapper.properties').read_text()
    url = re.search(r'^distributionUrl=(https\\?://services\.gradle\.org/distributions/gradle-([\d.]+))-(?:bin|all)\.zip$', props, re.M)
    if not url or not re.search(r'^distributionSha256Sum=[0-9a-f]{64}$', props, re.M):
        raise RuntimeError('gradle-wrapper.properties names no Gradle release with its sha256.')
    if jar != WRAPPER_8_14:
        with urllib.request.urlopen(f'{url[1]}-wrapper.jar.sha256'.replace('\\', ''), timeout=60) as r: want = r.read().decode().strip()
        if jar != want: raise RuntimeError(f'gradle-wrapper.jar {jar} is not the one Gradle published for {url[2]}.')
    print(f'gradle-wrapper.jar sha256 {jar}: published by Gradle. Gradle {url[2]}, pinned by sha256')
    (W / 'build/source.txt').write_text('\n'.join(lines) + '\n')
    print('\n'.join(lines))

def libs():
    src, cache = W / 'source', W / 'gradle-home/caches/modules-2/files-2.1'
    names = output(['git', '-C', str(src), 'ls-files', '-z']).split('\0')
    rows = [f'{n} SHA-256 {sha(src / n)}' for n in sorted(names) if re.search(r'\.(aar|jar|so|a|dex)$', n) and not n.endswith('/gradle-wrapper.jar')]
    core = sorted(p for p in cache.glob('com.trustwallet/*/*/*/*') if p.suffix in ('.aar', '.jar'))
    rows += ['com.trustwallet:{}:{} SHA-256 {}'.format(*p.relative_to(cache).parts[1:3], sha(p)) for p in core]
    if not core: rows.append('com.trustwallet:wallet-core: not found in the Gradle cache')
    (W / 'build/ready-made.txt').write_text('\n'.join(rows) + '\n')

# ---- comparison ----
def bundletool(bundle, name, *args):
    apks = W / 'built' / (name + '.apks')
    print(output(['java', '-jar', '/opt/bundletool.jar', 'build-apks', f'--bundle={bundle}', f'--output={apks}', *args]), end='')
    made = []
    with zipfile.ZipFile(apks) as z:
        for n in z.namelist():
            if n.endswith('.apk'):
                dest = W / 'built' / f'{name}-{pathlib.PurePosixPath(n).name}'
                dest.write_bytes(z.read(n)); made.append(dest)
    return made

def build_apks(info):
    found = sorted((W / 'source/app/build/outputs/bundle').rglob('*.aab'))
    if len(found) != 1: raise RuntimeError(f'Expected one bundle, found {len(found)}.')
    print('Bundle:', found[0].name, 'sha256', sha(found[0]))
    if info['kind'] == 'universal': made = bundletool(found[0], 'universal', '--mode=universal')
    else:
        sparse = W / 'built/sdk32.aab'
        print(output(['java', '-cp', '/opt/bundletool.jar', str(W / 'ctx/SetSparse.java'), str(found[0]), str(sparse)]), end='')
        made = []
        for dpi in info['densities']:
            spec = {'supportedAbis': info['abis'], 'screenDensity': DPIS[dpi], 'sdkVersion': info['sdk'], 'supportedLocales': info['languages']}
            (W / f'built/{dpi}.json').write_text(json.dumps(spec) + '\n')
            print('Device spec:', json.dumps(spec))
            made += bundletool(sparse, dpi, f'--device-spec={W}/built/{dpi}.json')
    built = {}
    for p in made:
        f = package_fields(p)
        if (f.get('name'), f.get('versionCode')) != (APP, info['code']): raise RuntimeError(f'{p.name} is not {APP} {info["code"]}.')
        built.setdefault(f.get('split', ''), p)  # with several densities, the other splits are made more than once
    return built

def apk_entries(p):
    with zipfile.ZipFile(p) as z:
        names = [x.filename for x in z.infolist() if not x.is_dir()]
        if len(names) != len(set(names)): raise RuntimeError('Duplicate ZIP entry in ' + str(p))
        return {n: z.read(n) for n in names}

def play_meta(block, kind):
    m = re.search(r':name\(0x01010003\)="([^"]+)"', block[1])
    value = block[2].split(':value(0x01010024)=', 1)[-1]
    stamp = 'STAMP_TYPE_DISTRIBUTION_APK' if kind == 'play' else 'STAMP_TYPE_STANDALONE_APK'
    name = m[1] if m else ''
    ok = (name == 'com.android.stamp.source' and value.startswith('"https://play.google.com/store" ')
          or name == 'com.android.stamp.type' and value.startswith(f'"{stamp}" ')
          or name == 'com.android.vending.derived.apk.id' and kind == 'play' and re.fullmatch(r'\(type 0x10\)0x[0-9a-f]+', value))
    return name if ok else None

def manifest_matches(off, built, folder, kind):
    # Compares the decoded manifests after taking out the meta-data that Google Play adds to the official one.
    dump = lambda p: output(['aapt', 'dump', 'xmltree', str(p), 'AndroidManifest.xml']).splitlines()
    a, b, kept, added, i = dump(off), dump(built), [], [], 0
    if not a or not b: raise RuntimeError('aapt decoded an empty manifest.')
    while i < len(a):
        block = a[i:i + 3]
        # Exactly one name and one value, and no further attribute.
        if a[i].lstrip().startswith('E: meta-data ') and len(block) == 3 and all(x.lstrip().startswith('A: ') for x in block[1:]) \
                and not (i + 3 < len(a) and a[i + 3].lstrip().startswith('A: ')):
            name = play_meta(block, kind)
            if name: added.append(name); i += 3; continue
        kept.append(a[i]); i += 1
    for n, x in (('official', kept), ('built', b)): (folder / f'manifest_{n}.txt').write_text('\n'.join(x) + '\n')
    if len(added) != len(set(added)): return None
    return ('decoded manifest identical; added by Google Play: ' + (', '.join(added) or 'nothing')) if kept == b else None

def mask_types_count(data):
    # Google Play fills ResTable_typeSpec.typesCount with the number of ResTable_type chunks that follow; bundletool
    # writes 0. Sets the field to 0 where it equals the real number. Returns the bytes and how often that happened.
    d, u16, u32 = bytearray(data), lambda o: struct.unpack_from('<H', data, o)[0], lambda o: struct.unpack_from('<I', data, o)[0]
    n, p = 0, u16(2)
    while p < len(d):
        if u32(p + 4) < 8: raise RuntimeError('Malformed resources.arsc')
        if u16(p) == 0x200:
            specs, q = [], p + u16(p + 2)
            while q < p + u32(p + 4):
                if u32(q + 4) < 8: raise RuntimeError('Malformed resources.arsc')
                if u16(q) == 0x202: specs.append([q, 0])
                elif u16(q) == 0x201 and specs: specs[-1][1] += 1
                q += u32(q + 4)
            for o, count in specs:
                if u16(o + 10) and u16(o + 10) == count: struct.pack_into('<H', d, o + 10, 0); n += 1
        p += u32(p + 4)
    return bytes(d), n

def resources_match(a, b, off, built, folder):
    (ma, na), (mb, _) = mask_types_count(a), mask_types_count(b)
    if ma == mb: return f'all bytes identical but typesCount, set by Google Play in {na} type specs to the real number'
    # A real difference. The decoded files only show the reader what it is; apktool failing does not hide it.
    try:
        for label, apk in (('official', off), ('built', built)):
            with open(folder / (label + '-apktool.log'), 'w') as log:
                subprocess.run(['java', '-jar', '/opt/apktool.jar', 'd', '-f', '--no-src', '--frame-path', '/tmp/framework',
                                '-o', str(folder / (label + '-decoded')), str(apk)], check=True, stdout=log, stderr=subprocess.STDOUT)
        with open(folder / 'diff_resources_decoded.txt', 'w') as log:
            subprocess.run(['diff', '-ru', 'official-decoded/res', 'built-decoded/res'], cwd=folder, stdout=log, stderr=subprocess.STDOUT)
    except (OSError, subprocess.CalledProcessError) as e: (folder / 'diff_resources_decoded.txt').write_text(f'Not decoded: {e}\n')
    return None

def compare():
    info = json.loads((W / 'metadata.json').read_text())
    built = build_apks(info)
    summary, block, failed = [], [], False
    for item in info['items']:
        off, label = pathlib.Path(item['path']), item['split'] or ('base' if info['kind'] == 'play' else 'universal')
        folder = W / 'comparison' / label
        folder.mkdir()
        raw, remaining, accepted, ours = [], [], [], built.get(item['split'])
        a, b = apk_entries(off), apk_entries(ours) if ours else {}
        if not ours: raw = remaining = ['Our bundle gives no such split']
        for name in sorted(set(a) | set(b)) if ours else []:
            if a.get(name) == b.get(name): continue
            both, why = name in a and name in b, None
            line = ('Differs: ' if both else 'Only in ours: ' if name in b else 'Only in official: ') + name
            raw.append(line)
            if name not in b and SIGNING.fullmatch(name): why = 'official signature file'
            elif name not in b and name == 'stamp-cert-sha256': why = "Google Play's source stamp"
            elif both and name == 'AndroidManifest.xml': why = manifest_matches(off, ours, folder, info['kind'])
            elif both and name == 'resources.arsc': why = resources_match(a[name], b[name], off, ours, folder)
            if why: accepted.append(f'{line} [{why}]')
            else: remaining.append(line)
        for name, lines in (('diff_full.txt', raw), ('diff_remaining.txt', remaining), ('accepted.txt', accepted)):
            (folder / name).write_text(''.join(x + '\n' for x in lines))
        failed |= bool(remaining)
        total = f'{len(set(a) | set(b))} files, raw {len(raw)}, accepted {len(accepted)}, unaccounted {len(remaining)}'
        block.append(f"{item['name']} ({label}) - official {item['hash']} - built {sha(ours) if ours else 'none'} - "
                     + ('0 (DOES NOT MATCH)' if remaining else '1 (MATCHES)'))
        block.append('Totals: ' + total)
        block += remaining[:5] + ([f'... and {len(remaining) - 5} more'] if len(remaining) > 5 else [])
        summary.append(f"{item['name']} ({label}) SHA-256 {item['hash']}: {total}.")
        print(f"\n{item['name']} ({label}): {total}\nFirst differences (at most five):")
        for x in (remaining + accepted)[:5]: print('  ' + x)
        print('Full lists:', str(folder).replace('/work', 'workspace', 1))
    for name, lines in (('block', block), ('summary', summary), ('verdict', ['not_reproducible' if failed else 'reproducible'])):
        (W / f'comparison/{name}.txt').write_text('\n'.join(lines) + '\n')

try: {'fetch': fetch, 'prepare': prepare, 'source': source, 'libs': libs, 'compare': compare}[sys.argv[1]](*sys.argv[2:])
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
work() { local n="$1"; shift; crun "$n" -v "${WS}:/work" "$@"; }

ws_section "Official APK"
declare -a YAML_HASHES=()
if [[ -z "$binary_arg" ]]; then
  rc=0; work fetch "$IMG" python3 /work/ctx/worker.py fetch "$version_arg" || rc=$?
  [[ $rc -ne 2 ]] || inv "No GitHub release APK of version ${version_arg}; supply the files with --binary"
  [[ $rc -eq 0 ]] || nov "Could not download the official APK from GitHub."
  binary_arg="${WS}/download"
fi
if [[ -d "$binary_arg" ]]; then in_dir="$binary_arg"; selected=""; else in_dir="$(dirname "$binary_arg")"; selected="$(basename "$binary_arg")"; fi
rc=0; work meta --network none -v "${in_dir}:/input:ro" "$IMG" \
  python3 /work/ctx/worker.py prepare "$selected" "$version_arg" "$arch_arg" || rc=$?
[[ $rc -ne 2 ]] || inv "This input can't be verified by this script (see the error above)"
[[ $rc -eq 0 ]] || nov "Could not read the official APK."
mapfile -t meta < "${WS}/metadata.fields"
[[ ${#meta[@]} -eq 7 ]] || nov "Incomplete metadata for the official APK."
vname="${meta[0]}"; vcode="${meta[1]}"; signer="${meta[2]}"; app_hash="${meta[3]}"; source_name="${meta[4]}"; kind="${meta[5]}"; commit="${meta[6]}"
if [[ "$in_dir" == "${WS}/download" ]]; then
  [[ "$source_name" != unrecognized* ]] || nov "The APK downloaded from GitHub has an unknown signer (${signer})."
  YAML_HASHES=("$app_hash")
fi
if [[ "$kind" == play ]]; then channel="Google Play split set, ${source_name}"; else channel="Universal APK as in the GitHub release, ${source_name}"; fi

ws_section "Source ${commit}"
ws_git_checkout "$IMG" "$REPO_URL" "v${vname}" "${WS}/source"   # the full clone, at the tag; the next step moves it to the commit
work source "$IMG" python3 /work/ctx/worker.py source \
  || nov "The commit named in the official APK can't be used (see the error above)."
source_lines="$(cat "${WS}/build/source.txt")" || nov "No source record."
# Fetched now, so a long build isn't followed by a failed download.
have_bl=0
if crun blget -v "${WS}/record:/bl" "$IMG" curl -fsSL --retry 3 --retry-max-time 120 --max-time 60 -o /bl/ws-buildlock.sh \
     "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   && [[ "$(ws_sha256 "${WS}/record/ws-buildlock.sh")" == "$BUILDLOCK_SHA256" ]]; then have_bl=1; fi

ws_section "Build"
ws_info "gradlew bundleRelease, no build cache, empty Gradle home. The build sees only the source, its Gradle home and the token."
BLOG="${WS}/build/gradle.log"; rc=0
bg "$BLOG" crun build -v "${WS}/source:/build/source" -v "${WS}/gradle-home:/build/gradle-home" -v "${WS}/home:/build/home" \
  -w /build/source -e HOME=/build/home -e GRADLE_USER_HOME=/build/gradle-home -e ANDROID_USER_HOME=/build/home/.android \
  -e JAVA_TOOL_OPTIONS=-Duser.home=/build/home -e GITHUB_TOKEN "$IMG" timeout -k 60 "$BUILD_TIMEOUT" bash -c '
    export GH_TOKEN="$GITHUB_TOKEN"; unset GITHUB_TOKEN
    ./gradlew --no-daemon --no-build-cache --no-configuration-cache bundleRelease || exit
    echo "Android SDK packages:"; cd "$ANDROID_HOME" && find . -name source.properties | sort | while read -r f; do
      echo "$(dirname "$f") $(sed -n "s/^Pkg.Revision *= *//p" "$f")"; done' || rc=$?
if [[ $rc -ne 0 ]]; then
  [[ $rc -ne 124 && $rc -ne 137 ]] || nov "The build was ended after ${BUILD_TIMEOUT} s or killed (exit ${rc}; see build/gradle.log)."
  [[ $rc -eq 1 ]] || nov "The build container ended with exit ${rc} (see build/gradle.log)."
  why="$(ws_gradle_failure_kind "$BLOG")"
  [[ "$why" == source ]] || nov "The build failed (${why}): no compiler or resource error, so not a verdict on the source (see build/gradle.log)."
  ws_error "The build failed with a compiler or resource error (see build/gradle.log)."
  ws_write_yaml ftbfs "${APP_ID} ${vname} at ${commit} does not build: compiler or resource error. ${channel}, SHA-256 ${app_hash}." "${YAML_HASHES[@]}"
  exit 1
fi
ws_info "Lines with SKIPPED in the Gradle log: $(grep -c SKIPPED "$BLOG" || true)"

ws_section "Build record (verdict unaffected)"
BUILD_LOCK_FILE=""; n_lock=0; bl_rc=none; scan=0
if [[ $have_bl -eq 1 ]]; then
  bl_rc=0
  crun lock --network none -v "${WS}/record:/bl" -v "${WS}/gradle-home:/gradle-home:ro" -v "${WS}/source:/source:ro" "$IMG" \
    timeout 1800 bash /bl/ws-buildlock.sh --out /bl/out --gradle-home /gradle-home --src /source --app-id "$APP_ID" \
    --version "$vname" --platform android --commit "$commit" > "${WS}/record/build-lock.log" 2>&1 || bl_rc=$?
  n_lock="$(grep -o '"ecosystem": *"gradle"' "${WS}/record/out/build-lock.json" 2>/dev/null | wc -l || true)"
  token_files "${WS}/record/out" > /dev/null || scan=$?
fi
# ABS publishes any build-lock.json it finds, so an unusable one is removed.
if [[ "$bl_rc" == 0 && "$n_lock" -gt 0 && $scan -eq 1 ]] && mv -T "${WS}/record/out" "${WS}/build-lock"; then
  BUILD_LOCK_FILE="${WS}/build-lock/build-lock.json"
  ws_ok "build-lock.json: ${n_lock} Gradle entries, sha256 $(ws_sha256 "$BUILD_LOCK_FILE")"
else
  rm -rf -- "${WS}/record/out"
  ws_warn "No usable build-lock.json (exit ${bl_rc}, ${n_lock} Gradle entries, token search ${scan}; see ${WS}/record)"
fi
work libs --network none "$IMG" python3 /work/ctx/worker.py libs || nov "Could not list the ready-made libraries."
own_note="Ready-made libraries in the app, not rebuilt yet (#1034):
$(cat "${WS}/build/ready-made.txt")" || nov "No list of the ready-made libraries."
ws_info "$own_note"

ws_section "Comparison"
bg "${WS}/comparison/comparison.log" work cmp --network none "$IMG" python3 /work/ctx/worker.py compare \
  || nov "The comparison did not finish (a tool failed; see comparison/comparison.log)."
verdict="$(cat "${WS}/comparison/verdict.txt")" || nov "The comparison left no verdict."
case "$verdict" in
  reproducible)     rc=0; head_line="BUILDS MATCH BINARIES" ;;
  not_reproducible) rc=1; head_line="BUILDS DO NOT MATCH BINARIES" ;;
  *) nov "Unknown comparison result '${verdict}'." ;;
esac
summary="$(cat "${WS}/comparison/summary.txt")" || nov "The comparison left no summary."
ws_write_yaml "$verdict" "${APP_ID} ${vname} (versionCode ${vcode}). ${channel}.
${source_lines}
${summary}
Accepted: signature files and the source stamp that only the official APK has; meta-data Google Play adds to the manifest; resources.arsc if only typesCount differs and holds the real number.
${own_note}" "${YAML_HASHES[@]}"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
$(cat "${WS}/comparison/block.txt")

Revision, tag (and its signature):
${source_lines}"
echo
echo "Hash legend: appHash = SHA-256 of the official APK exactly as supplied, base.apk for a split set (publish this one)."
echo "Built hashes: our unsigned APKs (evidence only)."
echo "$channel"
echo "$own_note"
[[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
echo "Workspace: ${WS}"
exit "$rc"
