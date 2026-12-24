#!/usr/bin/env bash
# greenfdroid-v0.3.0_build.sh - reproducible-build check of Blockstream Green APKs from F-Droid
# Version:          v0.3.0
# Organization:     WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia
# Last modified on: 2026-12-24
# Project:          https://github.com/Blockstream/green_android
# App ID:           com.greenaddress.greenbits_android_wallet
# License: MIT. Changelog: script-notes/android/com.greenaddress.greenbits_android_wallet/changelog.md
#
# Steps: read the supplied APK, or with --version only download F-Droid's; refuse any APK that F-Droid did not
# sign; read F-Droid's recipe for that versionCode and stop unless its build steps are the audited ones; build
# GDK and the app from source as the recipe does, at F-Droid's paths and as user vagrant; copy the official
# signature onto our APK, which must verify; write COMPARISON_RESULTS.yaml beside this script.
# Everything but this script and the library download runs in containers. No smartphone.
# Differences from F-Droid's own build:
# - the recipe deletes "+3" lines after signingConfigs.getByName, this script "+4": fdroidserver removes one of
#   those lines itself before the recipe runs. Without that, "+3" leaves a stray brace;
# - Debian trixie is pinned by digest and its packages by a snapshot.debian.org date.
# Signature files that only the official APK has are set aside (root META-INF only). Every other difference
# counts; what is printed about a difference is evidence and never changes the verdict.
# Blockstream's ready-made libraries are listed with their sha256, not rebuilt (#1034).
# Library ws-rb-core (#1023); build-lock.json (#1000) never changes the verdict. A failed image build, network or
# tool failure, or a stopped run gives no verdict (#1036); ftbfs needs a compiler or resource error in the Gradle log.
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

APP_ID="com.greenaddress.greenbits_android_wallet"
REPO_URL="https://github.com/Blockstream/green_android.git"
GDK_REPO_URL="https://github.com/Blockstream/gdk.git"
FDROID_SIGNER="376ef6f4b01bb8c54d941b471280485c70c27d108f7eaaa3a2233b7d70b50a59"
# sha256 of the recipe's build block without blank, versionName, versionCode and commit lines. A changed recipe
# must be read against the build container below before this value changes. This one: 5.8.0 (22000530).
RECIPE_SHA256="9d2f1ac7f3b77d7922792f4782ff43887e925be613883c5768969c95690788ab"
DEBIAN="docker.io/library/debian@sha256:913f6706df59a68922d1dd08f78c2476560a8d367897200a6005b00e5f67c2d5"   # trixie
APT_SNAPSHOT="20261203T120000Z"   # the day F-Droid built 5.8.0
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
 --binary, --apk   Official F-Droid APK, or a directory holding exactly one APK.
 --version         With --binary: must agree with the APK. Alone: download the APK from f-droid.org.
 --arch            Checked against the APK's lib/ folders ("universal" always fits).
 --type            Accepted, not used: this script builds productionFDroidRelease.
 --cleanup         Remove the workspace, with its evidence, after a verdict.
 --script-version  Print the version and exit.
APKs not signed by F-Droid (Google Play, GitHub) are refused: other scripts verify those.
Exit codes: 0 = reproducible, 1 = differences, ftbfs or no verdict, 2 = invalid parameters.
USAGE
}

version_arg=""; binary_arg=""; arch_arg=""; cleanup=0
while [[ $# -gt 0 ]]; do
  case $1 in
    --version)        ws_require_value "$1" "${2:-}"; version_arg="${2#v}"; shift 2 ;;
    --apk|--binary)   ws_require_value "$1" "${2:-}"; binary_arg="$2"; shift 2 ;;
    --arch)           ws_require_value "$1" "${2:-}"; arch_arg="$2"; shift 2 ;;
    --type)           ws_require_value "$1" "${2:-}"; ws_info "$1 $2 accepted, not used"; shift 2 ;;
    --cleanup)        cleanup=1; shift ;;
    --script-version) exit 0 ;;   # printed above, as in every run
    -h|--help)        usage; exit 0 ;;
    *)                ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
  esac
done
[[ -z "$version_arg" || "$version_arg" =~ ^[0-9]+(\.[0-9]+)+$ ]] || inv "Invalid --version '${version_arg}' (expected e.g. 5.8.0)"
[[ -n "$binary_arg" || -n "$version_arg" ]] || { usage; inv "--binary or --version is required"; }
if [[ -d "$binary_arg" ]]; then
  mapfile -t found < <(find "$binary_arg" -maxdepth 1 -name '*.apk' -type f)
  [[ ${#found[@]} -eq 1 ]] || inv "--binary ${binary_arg} holds ${#found[@]} APKs; F-Droid ships exactly one"
  binary_arg="${found[0]}"
fi
[[ -z "$binary_arg" || ( -f "$binary_arg" && -r "$binary_arg" ) ]] || inv "--binary not found or not readable: ${binary_arg}"
[[ "$WS_CALLER_DIR" != *[:$'\n']* ]] || inv "The current directory's path must not contain a colon or a newline"

ws_results_init   # one run per folder; a stale YAML is removed here
ws_engine

# Every container and image is named and tracked, so the exit trap removes it if the run ends early.
CN="greenfdroid-${WS_RUN_ID}"
for c in recipe fetch meta source blget cmp build; do ws_track_container "${CN}-${c}"; done
BASE_IMG="localhost/ws-greenfdroid-base-${WS_RUN_ID}:run"; TOOLS_IMG="localhost/ws-greenfdroid-tools-${WS_RUN_ID}:run"
BUILD_IMG="localhost/ws-greenfdroid-build-${WS_RUN_ID}:run"
for i in "$TOOLS_IMG" "$BUILD_IMG" "$BASE_IMG"; do ws_track_image "$i"; done
# Long steps run in the background, so a stop ends them at once: bash defers a trap while a foreground
# command runs. bg LOG COMMAND...: output also goes to LOG; returns the command's exit code.
BG=""
bg() { local rc=0 log="$1"; shift
  { "$@" 2>&1 | tee "$log" || exit "${PIPESTATUS[0]}"; } & BG=$!
  wait "$BG" || rc=$?
  BG=""; return "$rc"; }
kill_tree() { local k kids; kids="$(ps -o pid= --ppid "$1" 2>/dev/null)"; kill "$1" 2>/dev/null; for k in $kids; do kill_tree "$k"; done; return 0; }
ws_cleanup_hook() {
  if [[ -n "$BG" ]]; then kill_tree "$BG"; { wait "$BG"; } 2>/dev/null || true; fi
  if [[ "$WS_ENGINE" == podman ]]; then
    # A stopped `podman build` leaves its working containers behind. They are named after the images they start
    # from, and every image name here holds this run's ID.
    ws_ctr ps -a --external --format '{{.Names}}' 2>/dev/null | grep -F -- "$WS_RUN_ID" | xargs -r "$WS_ENGINE" rm -f -t 0 &>/dev/null || true
  fi
  if [[ "$cleanup" == 1 && "$WS_RESULTS_WRITTEN" == 1 && -n "$WS_WORKDIR" ]]; then
    rm -rf -- "$WS_WORKDIR" && ws_info "Workspace removed (--cleanup)."
  fi
  return 0; }
# worker NAME ARGS...: one step of worker.py in the tools image, files owned by the caller.
worker() { local n="$1"; shift
  # shellcheck disable=SC2046
  bg "${WS}/logs/${n}.log" ws_ctr run --rm --name "${CN}-${n}" $(ws_user_flags) -e HOME=/tmp "${NET[@]}" \
    -v "${WS}:/work" "$TOOLS_IMG" python3 /work/in/worker.py "$n" "$@"; }

ws_workspace greenfdroid "${version_arg:-provided}"
WS="$WS_WORKDIR"
mkdir "${WS}/ctx" "${WS}/in" "${WS}/logs" "${WS}/official" "${WS}/output" "${WS}/comparison" || nov "Cannot populate workspace ${WS}"

cat > "${WS}/ctx/Dockerfile" <<EOF
FROM ${BASE_IMG} AS tools
RUN sed -i -E 's#http://deb.debian.org/(debian(-security)?)\$#http://snapshot.debian.org/archive/\1/${APT_SNAPSHOT}#' /etc/apt/sources.list.d/debian.sources \\
 && printf 'Acquire::Check-Valid-Until "false";\nAcquire::Retries "5";\nAPT::Update::Error-Mode "any";\n' > /etc/apt/apt.conf.d/90ws
COPY apt-retry /usr/local/bin/apt-retry
RUN bash /usr/local/bin/apt-retry ca-certificates curl git python3 aapt apksigcopier apksigner apktool binutils
ENV LANG=C.UTF-8

# F-Droid's build environment: Debian trixie, user vagrant, NDK r26b. JDK 21 stays the default (javac, java, the
# GDK build, Gradle itself), as F-Droid's build log shows; JDK 25 from the recipe is only installed beside it.
FROM ${BASE_IMG} AS build
COPY --from=${TOOLS_IMG} /etc/apt/sources.list.d/debian.sources /etc/apt/sources.list.d/debian.sources
COPY --from=${TOOLS_IMG} /etc/apt/apt.conf.d/90ws /etc/apt/apt.conf.d/90ws
EOF
cat >> "${WS}/ctx/Dockerfile" <<'EOF'
ENV DEBIAN_FRONTEND=noninteractive \
    ANDROID_HOME=/opt/android-sdk \
    ANDROID_SDK_ROOT=/opt/android-sdk \
    ANDROID_NDK=/opt/android-sdk/ndk/26.1.10909125 \
    ANDROID_NDK_HOME=/opt/android-sdk/ndk/26.1.10909125 \
    JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
COPY apt-retry /usr/local/bin/apt-retry
RUN bash /usr/local/bin/apt-retry \
        autoconf automake bison build-essential ca-certificates clang cmake curl file flex gettext git gperf jq \
        libffi-dev libtool make ninja-build openjdk-21-jdk-headless openjdk-25-jdk-headless patch perl pkg-config \
        python3 python3-dev python3-pip rsync rustup swig unzip virtualenv wget xz-utils zip zlib1g-dev \
    && update-java-alternatives --set java-1.21.0-openjdk-amd64 \
    && test "$(readlink -f /usr/bin/javac)" = "$JAVA_HOME/bin/javac" && test "$(readlink -f /usr/bin/java)" = "$JAVA_HOME/bin/java" \
    && test -x /usr/lib/jvm/java-25-openjdk-amd64/bin/javac \
    && pip3 install --break-system-packages --no-cache-dir setuptools==84.0.0
RUN cd /tmp \
    && curl --fail --location --retry 5 --output clt.zip https://dl.google.com/android/repository/commandlinetools-linux-9477386_latest.zip \
    && echo "bd1aa17c7ef10066949c88dc6c9c8d536be27f992a1f3b5a584f9bd2ba5646a0  clt.zip" | sha256sum --check \
    && mkdir -p "$ANDROID_HOME/cmdline-tools" && unzip -q clt.zip \
    && mv cmdline-tools "$ANDROID_HOME/cmdline-tools/latest" && rm clt.zip \
    && { yes | "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" --licenses > /dev/null; } \
    && "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" "build-tools;34.0.0" "build-tools;36.0.0" "ndk;26.1.10909125" \
        "platform-tools" "platforms;android-36" "platforms;android-37.0" \
    && test -x "$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
RUN groupadd --gid 1000 vagrant && useradd --create-home --uid 1000 --gid 1000 --shell /bin/bash vagrant \
    && mkdir -p /home/vagrant/build/com.greenaddress.greenbits_android_wallet /output \
    && chown -R vagrant:vagrant /home/vagrant /output
USER vagrant
ENV HOME=/home/vagrant \
    CARGO_HOME=/home/vagrant/.cargo \
    RUSTUP_HOME=/home/vagrant/.rustup \
    GRADLE_USER_HOME=/home/vagrant/.gradle \
    PATH=/home/vagrant/.cargo/bin:/home/vagrant/.local/bin:/opt/android-sdk/platform-tools:/opt/android-sdk/build-tools/34.0.0:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN rustup toolchain install 1.85.0 && rustup default 1.85.0 \
    && rustup target add aarch64-linux-android armv7-linux-androideabi
WORKDIR /home/vagrant/build/com.greenaddress.greenbits_android_wallet
EOF
cat > "${WS}/ctx/apt-retry" <<'EOF'
# apt-get update and install, tried five times: snapshot.debian.org often refuses or drops a connection.
for i in 1 2 3 4 5; do
  if apt-get update && apt-get install -y --no-install-recommends "$@"; then rm -rf /var/lib/apt/lists/*; exit 0; fi
  echo "apt attempt $i of 5 failed"; [ "$i" = 5 ] || sleep $((i * 15))
done
exit 1
EOF

cat > "${WS}/in/worker.py" <<'PY'
import hashlib, json, pathlib, re, shutil, subprocess, sys, time, traceback, urllib.error, urllib.request, zipfile
W = pathlib.Path('/work')
APP = 'com.greenaddress.greenbits_android_wallet'
RECIPE = f'https://gitlab.com/fdroid/fdroiddata/-/raw/master/metadata/{APP}.yml'
# Gradle's checksums of its wrapper jars, as kept by gradle/actions (pinned commit).
WRAPPERS = ('https://raw.githubusercontent.com/gradle/actions/399f0d30eada823574cf687cf8871154d0fc66e5'
            '/sources/src/wrapper-validation/wrapper-checksums.json')
SIGNING = re.compile(r'META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC))')

class Invalid(Exception):
    '''Wrong input: exit 2. Any other exception is a tool, network or host failure: exit 1, no verdict.'''

def output(args):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout

def sha(data):
    return hashlib.sha256(data).hexdigest()

def get(url):
    for n in range(4):
        try:
            with urllib.request.urlopen(url, timeout=120) as r:
                data, size = r.read(), r.headers.get('Content-Length')
            if size and len(data) != int(size): raise OSError('Incomplete download: ' + url)
            return data
        except urllib.error.HTTPError as e:
            if n == 3 or e.code in (403, 404): raise
        except OSError:
            if n == 3: raise
        time.sleep(5 * (n + 1))

def field(block, key):
    m = re.search(rf'^\s+(?:- )?{key}:\s*(\S+)\s*$', block, re.M)
    return m[1].strip('\'"') if m else ''

def blocks():
    '''The recipe's build blocks: each starts at "  - versionName:", the list ends at the next top-level key.'''
    text = (W / 'official/recipe.yml').read_text()
    m = re.search(r'^Builds:\n((?:[ \t].*\n|\n)*)', text, re.M)
    found = re.split(r'^(?=  - versionName:)', m[1], flags=re.M)[1:] if m else []
    if not found: raise RuntimeError("F-Droid's recipe has a form this script does not know.")
    return found

def recipe():
    (W / 'official/recipe.yml').write_bytes(get(RECIPE))
    print(f"F-Droid's recipe: {len(blocks())} builds")

def fetch(version):
    codes = [field(b, 'versionCode') for b in blocks() if field(b, 'versionName') == version]
    if not codes: raise Invalid(f"F-Droid's recipe has no version {version}.")
    for folder in ('repo', 'archive'):   # F-Droid moves older versions to its archive
        url = f'https://f-droid.org/{folder}/{APP}_{codes[-1]}.apk'
        try: data = get(url)
        except urllib.error.HTTPError as e:
            if e.code != 404: raise
            print('Not there:', url); continue
        (W / 'official/official.apk').write_bytes(data)
        print('Downloaded', url); return
    raise Invalid(f'F-Droid hosts no APK of version {version}.')

def package_fields(p):
    line = next((x for x in output(['aapt', 'dump', 'badging', str(p)]).splitlines() if x.startswith('package: ')), '')
    return dict(re.findall(r"(\w+)='([^']*)'", line))

def signature(p):
    # Only apksigner's own "DOES NOT VERIFY" means a bad signature; a crash is a tool failure.
    r = subprocess.run(['apksigner', 'verify', '--print-certs', str(p)], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode and 'DOES NOT VERIFY' not in r.stdout: raise RuntimeError('apksigner failed: ' + r.stdout[-800:])
    return r.returncode == 0, r.stdout

def meta(expected_signer, requested, arch):
    p = W / 'official/official.apk'
    try:
        with zipfile.ZipFile(p) as z: names = z.namelist()
    except zipfile.BadZipFile: raise Invalid('The official file is not an APK (not a ZIP file).')
    if 'AndroidManifest.xml' not in names: raise Invalid('The official file is not an APK (no AndroidManifest.xml).')
    fields = package_fields(p)
    if fields.get('name') != APP: raise Invalid(f"Wrong app: {fields.get('name')!r}, expected {APP}.")
    if fields.get('split'): raise Invalid('This is a split APK; F-Droid ships one APK.')
    ok, text = signature(p)
    if not ok: raise Invalid("The official APK's signature does not verify.")
    signers = re.findall(r'^Signer #\d+ certificate SHA-256 digest: ([0-9a-fA-F]{64})$', text, re.M)
    if not signers: raise RuntimeError('apksigner names no signer.')
    signer = ','.join(sorted(x.lower() for x in signers))
    if signer != expected_signer:
        raise Invalid(f"Signer {signer} is not F-Droid's ({expected_signer}). This script verifies F-Droid's APK only.")
    version, code = fields.get('versionName', ''), fields.get('versionCode', '')
    if not re.fullmatch(r'\d+(\.\d+)+', version) or not code.isdigit(): raise Invalid(f'Unexpected version {version!r} ({code!r}).')
    if requested and version != requested: raise Invalid(f'--version {requested} disagrees with the APK ({version}).')
    abis = sorted({n.split('/')[1] for n in names if n.startswith('lib/') and n.count('/') >= 2})
    if arch and arch != 'universal' and arch not in abis: raise Invalid(f'--arch {arch} is not in the APK ({abis}).')
    info = {'version': version, 'code': code, 'hash': sha(p.read_bytes()), 'signer': signer}
    (W / 'official/meta.json').write_text(json.dumps(info) + '\n')
    (W / 'official/meta.fields').write_text(''.join(x + '\n' for x in info.values()))
    print(f"Official APK {version} ({code}), sha256 {info['hash']}, signed by F-Droid, native code: {', '.join(abis)}")

def source(repo, audited):
    '''Which commit F-Droid built, if its build steps are the ones this script does.'''
    info = json.loads((W / 'official/meta.json').read_text())
    block = next((b for b in blocks() if field(b, 'versionCode') == info['code']), None)
    if block is None: raise Invalid(f"F-Droid's recipe has no versionCode {info['code']}.")
    (W / 'official/recipe-block.yml').write_text(block)
    steps = [x for x in block.splitlines() if x.strip() and not re.match(r'\s+(- )?(versionName|versionCode|commit):', x)]
    got = sha(''.join(x + '\n' for x in steps).encode())
    if got != audited: raise Invalid(f"F-Droid's build steps for {info['code']} have sha256 {got}, this script does {audited}.")
    print("F-Droid's build steps match this script: sha256", got)
    if field(block, 'versionName') != info['version']: raise RuntimeError('The recipe names another version for this versionCode.')
    refs = dict(reversed(x.split('\t')) for x in output(['git', 'ls-remote', '--tags', repo]).splitlines())
    find = lambda tag: refs.get(f'refs/tags/{tag}^{{}}') or refs.get(f'refs/tags/{tag}', '')
    commit, tag = field(block, 'commit'), 'release_' + info['version']
    if not re.fullmatch('[0-9a-f]{40}', commit): commit = find(commit)
    if not commit: raise RuntimeError("The recipe's commit is not a hash and not a tag of the repository.")
    if not find(tag): line = f'Tag {tag}: not found upstream; built the commit in F-Droid\'s recipe'
    elif find(tag) != commit: raise RuntimeError(f'The recipe builds {commit}, but tag {tag} is {find(tag)}.')
    else: line = f'Tag {tag}: is this commit'
    print(f'Commit {commit}. {line}')
    (W / 'official/source.fields').write_text(f'{commit}\n{line}\n')

def wrappers(folder):
    '''Runs in the build container, before anything there starts Gradle.'''
    jars = sorted(p for p in pathlib.Path(folder).rglob('gradle-wrapper.jar') if '.git' not in p.parts)
    known = {x['checksum']: x['version'] for x in json.loads(get(WRAPPERS))} if jars else {}
    for p in jars:
        h = sha(p.read_bytes())
        name = known.get(h)
        if not name:   # newer than the pinned list: ask Gradle for the version the wrapper names
            m = re.search(r'/gradle-([0-9][\w.-]*)-(?:bin|all)\.zip', p.with_name('gradle-wrapper.properties').read_text())
            if m and get(f'https://services.gradle.org/distributions/gradle-{m[1]}-wrapper.jar.sha256').decode().strip() == h: name = m[1]
        if not name: raise RuntimeError(f'{p} (sha256 {h}) is not a known Gradle wrapper; not running it.')
        print(f'{p.relative_to(folder)}: Gradle {name} wrapper, sha256 {h}')

def apk_entries(p):
    with zipfile.ZipFile(p) as z:
        names = [x.filename for x in z.infolist() if not x.is_dir()]
        if len(names) != len(set(names)): raise RuntimeError('Duplicate ZIP entry in ' + str(p))
        return {name: z.read(name) for name in names}

def so_evidence(name, a, b):
    ranges = []
    for n, data in enumerate((a, b)):
        f = pathlib.Path(f'/tmp/{n}.so'); f.write_bytes(data)
        m = re.search(r'\.note\.gnu\.build-id\s+NOTE\s+\S+\s+(\S+)\s+(\S+)', output(['readelf', '-SW', str(f)]))
        ranges.append((int(m[1], 16), int(m[1], 16) + int(m[2], 16)) if m else None)
    if len(a) != len(b): return f'{name}: {len(a)} bytes, ours {len(b)}'
    if ranges[0] and ranges[0] == ranges[1]:
        s, e = ranges[0]
        if a[:s] + a[e:] == b[:s] + b[e:]: return f'{name}: differs only in .note.gnu.build-id'
    return f'{name}: same size, {sum(x != y for x, y in zip(a, b))} bytes differ'

def arsc_evidence(official, built):
    for label, apk in (('official', official), ('ours', built)):
        r = subprocess.run(['apktool', 'd', '-f', '--no-src', '--no-debug-info', '--frame-path', '/tmp/framework', '-o', '/tmp/' + label,
                            str(apk)], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if r.returncode:
            why = next((x for x in r.stdout.splitlines() if 'xception' in x), f'exit {r.returncode}')
            return f'resources.arsc: apktool could not decode {label} ({why.strip()[:160]})'
    with open(W / 'comparison/diff_resources_decoded.txt', 'w') as f:
        subprocess.run(['diff', '-ru', 'official/res', 'ours/res'], cwd='/tmp', stdout=f, stderr=subprocess.STDOUT)
    size = len((W / 'comparison/diff_resources_decoded.txt').read_text(errors='replace').splitlines())
    return f'resources.arsc: {size} lines differ after decoding (comparison/diff_resources_decoded.txt)'

def copied_signature(official, built):
    '''The official signature on our APK. It covers every byte of the ZIP, so it verifies only if ours is the same file.'''
    signed = W / 'comparison/signature-copied.apk'
    r = subprocess.run(['apksigcopier', 'copy', str(official), str(built), str(signed)], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode:
        # apksigcopier refuses in two cases that are real differences.
        if 'offset < central directory offset' in r.stdout: return False, 'our APK is longer than the official one'
        if 'Unexpected metadata' in r.stdout: return False, 'our APK already holds signature files'
        raise RuntimeError('apksigcopier failed: ' + r.stdout[-800:])
    if not signature(signed)[0]: return False, 'does not verify'
    if signed.read_bytes() != official.read_bytes(): return False, 'verifies, but does not give the official sha256'
    return True, 'verifies, and gives the official sha256'

def zip_evidence(official, built):
    '''What differs in the ZIP itself when every file inside is the same.'''
    lists = []
    for p in (official, built):
        with zipfile.ZipFile(p) as z: lists.append([x for x in z.infolist() if not SIGNING.fullmatch(x.filename)])
    a, b = lists
    if [x.filename for x in a] != [x.filename for x in b]: return 'ZIP: same files, but the entries or their order differ'
    found = [f'{what} of {n} entries' for key, what in (('date_time', 'timestamp'), ('compress_type', 'compression method'),
             ('compress_size', 'compressed size'), ('extra', 'extra field'), ('external_attr', 'file mode'))
             if (n := sum(getattr(x, key) != getattr(y, key) for x, y in zip(a, b)))]
    return 'ZIP: same files in the same order; differs: ' + (', '.join(found) or 'only alignment, padding or other header fields')

def cmp():
    info = json.loads((W / 'official/meta.json').read_text())
    official, built, folder = W / 'official/official.apk', W / 'output/built-unsigned.apk', W / 'comparison'
    fields = package_fields(built)
    if (fields.get('name'), fields.get('versionName'), fields.get('versionCode')) != (APP, info['version'], info['code']):
        raise RuntimeError(f'The built APK is another app or version than the official one: {fields}')
    a, b, built_hash = apk_entries(official), apk_entries(built), sha(built.read_bytes())
    aside, remaining, evidence = [], [], []
    for name in sorted(set(a) | set(b)):
        if a.get(name) == b.get(name): continue
        if name not in b and SIGNING.fullmatch(name): aside.append(name); continue
        remaining.append(('Only in ours: ' if name not in a else 'Only in official: ' if name not in b else 'Differs: ') + name)
    try: ok, text = copied_signature(official, built)
    except RuntimeError as e:
        if not remaining: raise   # nothing else shows a difference, so without this check there is no verdict
        ok, text = False, 'not checked, a tool failed'
        (folder / 'signature-error.txt').write_text(str(e) + '\n')
    if ok and remaining: raise RuntimeError('The copied signature gives the official APK although files differ.')
    # Evidence only: a tool failing here must not hide the differences found above.
    for name in sorted(set(a) & set(b)):
        if a[name] == b[name] or not (name.endswith('.so') or name == 'resources.arsc'): continue
        try: evidence.append(so_evidence(name, a[name], b[name]) if name.endswith('.so') else arsc_evidence(official, built))
        except Exception as e: evidence.append(f'{name}: not examined ({type(e).__name__})')
    if not ok and not remaining:
        try: evidence.append(zip_evidence(official, built))
        except Exception as e: evidence.append(f'ZIP: not examined ({type(e).__name__})')
    for name, lines in (('diff.txt', remaining), ('set-aside.txt', aside), ('evidence.txt', evidence)):
        (folder / name).write_text(''.join(x + '\n' for x in lines))
    total = (f'{len(set(a) | set(b))} files: {len(remaining)} differ, {len(aside)} signature files only in the official APK set aside')
    more = [f'... and {len(remaining) - 5} more in comparison/diff.txt'] if len(remaining) > 5 else []
    (folder / 'block.txt').write_text('\n'.join([f"official.apk - {built_hash} - {'1 (MATCHES)' if ok else '0 (DOES NOT MATCH)'}",
        'Totals: ' + total, *remaining[:5], *more, 'Official signature on our APK: ' + text]) + '\n')
    (folder / 'summary.txt').write_text(f'Built APK SHA-256 {built_hash}. {total}.\nOfficial signature on our APK: {text}.\n'
        + ''.join(x + '\n' for x in evidence[:5]))
    (folder / 'verdict.txt').write_text('reproducible\n' if ok else 'not_reproducible\n')
    print(total)
    for x in evidence: print('Evidence:', x)

try: {'recipe': recipe, 'fetch': fetch, 'meta': meta, 'source': source, 'wrappers': wrappers, 'cmp': cmp}[sys.argv[1]](*sys.argv[2:])
except Invalid as e:
    print('ERROR:', e, file=sys.stderr)
    sys.exit(2)
except Exception as e:
    traceback.print_exc()
    print(f'ERROR: {type(e).__name__}: {e} {getattr(e, "stderr", None) or ""}', file=sys.stderr)
    sys.exit(1)
PY

# Runs as vagrant in the build container. The checkout must be this very folder: GDK writes its path into the library.
cat > "${WS}/in/build.sh" <<'EOF'
set -euo pipefail
stage() { echo "$1" > /output/stage; echo; echo "[BUILD] $1"; }
stage setup
echo "$WS_LIB_SHA256  /in/ws-rb-core.sh" | sha256sum -c --quiet - || exit 91
. /in/ws-rb-core.sh
APP_DIR=/home/vagrant/build/com.greenaddress.greenbits_android_wallet
cd "$APP_DIR"

stage source
git clone --quiet "$APP_REPO" .
git -c advice.detachedHead=false checkout --quiet "$APP_COMMIT"
git log -1 --format='%H %cI %s'
python3 /in/worker.py wrappers "$APP_DIR" | tee /output/wrappers.txt
t="$(git cat-file -t "refs/tags/$APP_TAG" 2>/dev/null || true)"
case "$t" in
  tag) if git cat-file tag "$APP_TAG" | grep -q 'BEGIN .*SIGNATURE'; then t="annotated, signed (signature not checked, no pinned key)"; else t="annotated, not signed"; fi ;;
  commit) t="lightweight (no signature possible)" ;;
  *) t="no such tag" ;;
esac
if git cat-file commit "$APP_COMMIT" | grep '^gpgsig' > /dev/null; then t="$t; commit signed (signature not checked, no pinned key)"; else t="$t; commit not signed"; fi
echo "$t" > /output/tag-type.txt
sdk="$(sed -n -E 's/^androidCompileSdk[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' gradle/libs.versions.toml | head -1)"
[[ -n "$sdk" && ( -d "$ANDROID_HOME/platforms/android-$sdk" || -d "$ANDROID_HOME/platforms/android-$sdk.0" ) ]] \
  || { echo "ERROR: the app needs Android platform '$sdk', which this image does not have"; exit 1; }
SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)"; export SOURCE_DATE_EPOCH   # OpenSSL writes it into libgreen_gdk_java.so

stage "recipe patches"
cd androidApp
sed -i -e '/:gms/d' ../settings.gradle.kts build.gradle.kts
sed -i -e '/googleServices/d' ../build.gradle.kts
# The recipe has +3d; see "Differences" in the script's header.
sed -i -e '/signingConfigs {/,+8d' -e '/signingConfigs.getByName/,+4d' -e '/versionNameSuffix/d' -e '/googleServices/d' build.gradle.kts
[[ "$(tr -cd '{' < build.gradle.kts | wc -c)" == "$(tr -cd '}' < build.gradle.kts | wc -c)" ]] \
  || { echo "ERROR: the recipe's patches left unbalanced braces in androidApp/build.gradle.kts"; exit 1; }
sed -i -e '/foojay-resolver/d' ../settings.gradle.kts
cd ../gdk
gdkVersion="$(sed -n -E 's/.*TAGNAME="(.*)"/\1/p' prepare_gdk_clang.sh)"
[[ -n "$gdkVersion" ]]
git clone --quiet "$GDK_REPO" gdk
git -C gdk -c advice.detachedHead=false checkout --quiet "$gdkVersion"
echo "GDK $gdkVersion $(git -C gdk rev-parse HEAD)" | tee /output/gdk.txt
rustVersion="$(sed -n -E 's/.*RUST_VERSION=(.*)/\1/p' gdk/docker/android/Dockerfile)"
rustup default "$rustVersion"
rustup target add aarch64-linux-android armv7-linux-androideabi
sed -i -e 's|boostorg.jfrog.io/artifactory/main|archives.boost.io|' gdk/tools/builddeps.sh
sed -i -e '1a set -x' -e '/requirements/a pip install setuptools' prepare_gdk_clang.sh
cd ..
rm -rf gradle/verification-metadata.xml gms gdk/gdk/subprojects/gdk_rust/gdk_electrum/test_data/store
{ git diff; git -C gdk/gdk diff; } > /output/recipe-patches.diff

stage gdk
( cd gdk
  JAVA_HOME="$(readlink -f /usr/bin/javac | sed 's:/bin/javac::')" PATH="$HOME/.local/bin:$PATH" ./prepare_gdk_clang.sh "armeabi-v7a arm64-v8a" )

stage gradle
gradle() { ./gradlew "$@"; }
ws_run_gradle /output/gradle.log assembleProductionFDroidRelease

stage collect
mapfile -t apks < <(find androidApp/build/outputs/apk -name '*productionFDroid*release*.apk')
[[ ${#apks[@]} -eq 1 ]] || { echo "ERROR: expected one built APK, found ${#apks[@]}: ${apks[*]}"; exit 1; }
cp "${apks[0]}" /output/built-unsigned.apk
dpkg-query -W > /output/debian-packages.txt
find "$ANDROID_HOME" -maxdepth 4 -name source.properties | sort | while read -r f; do
  echo "$(dirname "${f#"$ANDROID_HOME"/}") $(sed -n 's/^Pkg.Revision *= *//p' "$f")"; done > /output/android-sdk.txt
# Blockstream's own ready-made libraries, as the build downloaded them.
( cd "$GRADLE_USER_HOME/caches/modules-2/files-2.1" && find . -path './com.blockstream*' \( -name '*.aar' -o -name '*.jar' \) \
  ! -name '*-sources.jar' | sort | while IFS=/ read -r _ g a v s f; do
    echo "$g:$a:$v $f SHA-256 $(sha256sum "$g/$a/$v/$s/$f" | cut -d' ' -f1)"; done ) > /output/own-libraries.txt
if [[ -f /in/ws-buildlock.sh ]]; then
  echo "$BUILDLOCK_SHA256  /in/ws-buildlock.sh" | sha256sum -c --quiet - && timeout 1800 bash /in/ws-buildlock.sh --out /output/build-lock \
    --gradle-home "$GRADLE_USER_HOME" --cargo-home "$CARGO_HOME" --src "$APP_DIR" --app-id com.greenaddress.greenbits_android_wallet \
    --version "$APP_VERSION" --platform android --commit "$APP_COMMIT" > /output/build-lock.log 2>&1 \
    || { echo "WARNING: ws-buildlock failed, see output/build-lock.log"; rm -f /output/build-lock/build-lock.json; }
fi
stage finished
EOF
cp "$WS_LIB_PATH" "${WS}/in/ws-rb-core.sh" || nov "Cannot copy the library into the workspace."

IMG_ARGS=(--platform linux/amd64 -f "${WS}/ctx/Dockerfile"); [[ "$WS_ENGINE" != podman ]] || IMG_ARGS+=(--layers=false)

ws_section "Tools image"
bg "${WS}/logs/pull.log" ws_ctr pull --platform linux/amd64 "$DEBIAN" && ws_ctr tag "$DEBIAN" "$BASE_IMG" \
  || nov "Could not get the pinned Debian image; nothing was built."
bg "${WS}/logs/tools-image.log" ws_ctr build "${IMG_ARGS[@]}" --target tools -t "$TOOLS_IMG" "${WS}/ctx" \
  || nov "The tools image did not build (network, apt or disk space, see logs/tools-image.log); nothing was built."

ws_section "Official APK and F-Droid's recipe"
NET=()
worker recipe || nov "Could not read F-Droid's recipe."
declare -a YAML_HASHES=()
if [[ -n "$binary_arg" ]]; then
  cp -- "$binary_arg" "${WS}/official/official.apk" || nov "Could not copy the official APK into the workspace."
else
  rc=0; worker fetch "$version_arg" || rc=$?
  [[ $rc -ne 2 ]] || inv "F-Droid has no version ${version_arg} to download (see above)"
  [[ $rc -eq 0 ]] || nov "Could not download the official APK from F-Droid."
fi
NET=(--network none)
rc=0; worker meta "$FDROID_SIGNER" "$version_arg" "$arch_arg" || rc=$?
[[ $rc -ne 2 || -n "$binary_arg" ]] || nov "The APK downloaded from F-Droid is not the expected one (see above)."
[[ $rc -ne 2 ]] || inv "This script can't verify the supplied APK (see above)"
[[ $rc -eq 0 ]] || nov "Could not read the official APK."
mapfile -t meta < "${WS}/official/meta.fields"
[[ ${#meta[@]} -eq 4 ]] || nov "Incomplete metadata for the official APK."
vname="${meta[0]}"; vcode="${meta[1]}"; app_hash="${meta[2]}"; signer="${meta[3]}"
[[ -n "$binary_arg" ]] || YAML_HASHES=("$app_hash")
NET=()
rc=0; worker source "$REPO_URL" "$RECIPE_SHA256" || rc=$?
[[ $rc -ne 2 ]] || inv "This script does not do F-Droid's build steps for ${vname} (see above); nothing was built"
[[ $rc -eq 0 ]] || nov "Could not settle which commit F-Droid built (see above)."
mapfile -t src < "${WS}/official/source.fields"
[[ "${src[0]:-}" =~ ^[0-9a-f]{40}$ ]] || nov "No commit from F-Droid's recipe."
commit="${src[0]}"; tag_line="${src[1]}"
# The build record is extra: without the tool the run goes on.
# shellcheck disable=SC2046
if ! bg "${WS}/logs/blget.log" ws_ctr run --rm --name "${CN}-blget" $(ws_user_flags) -v "${WS}/in:/in" "$TOOLS_IMG" curl -fsSL --retry 3 --max-time 60 \
     -o /in/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
   || [[ "$(ws_sha256 "${WS}/in/ws-buildlock.sh")" != "$BUILDLOCK_SHA256" ]]; then
  rm -f -- "${WS}/in/ws-buildlock.sh"; ws_warn "ws-buildlock is not available; this run writes no build-lock.json"
fi

ws_section "Build image"
bg "${WS}/logs/build-image.log" ws_ctr build "${IMG_ARGS[@]}" --target build -t "$BUILD_IMG" "${WS}/ctx" \
  || nov "The build image did not build (network, apt, SDK download or disk space, see logs/build-image.log); the app was not built."

ws_section "Build ${vname} at ${commit}"
chmod -R a+rX "${WS}/in" || nov "Cannot make the build scripts readable for the container."
build_rc=0
bg "${WS}/logs/build.log" ws_ctr run --name "${CN}-build" -v "${WS}/in:/in:ro" -e "APP_REPO=${REPO_URL}" -e "GDK_REPO=${GDK_REPO_URL}" \
  -e "APP_COMMIT=${commit}" -e "APP_TAG=release_${vname}" -e "APP_VERSION=${vname}" -e "WS_LIB_SHA256=${WS_LIB_SHA256}" \
  -e "BUILDLOCK_SHA256=${BUILDLOCK_SHA256}" "$BUILD_IMG" bash /in/build.sh || build_rc=$?
ws_ctr cp "${CN}-build:/output/." "${WS}/output/" || nov "Could not copy the build's output out of the container (build exit ${build_rc})."
ws_ctr rm -f "${CN}-build" >/dev/null 2>&1 || true
stage="$(cat "${WS}/output/stage" 2>/dev/null || true)"
GLOG="${WS}/output/gradle.log"
if [[ "$build_rc" -ne 0 ]]; then
  [[ "$stage" != gradle || "$build_rc" -ne 90 ]] || nov "Gradle's log could not be written: no verdict on the source."
  if [[ "$stage" == gdk ]]; then
    ws_error "GDK FAILED TO BUILD (exit ${build_rc}), before the app's own build started. Last error lines in logs/build.log:"
    grep -nE '(^|[^[:alnum:]_])(error(\[E[0-9]+\])?:|ERROR|FAILED|Error [0-9]+$)' "${WS}/logs/build.log" | tail -n 5 | cut -c1-300 || true
    nov "GDK did not build. A person must check why (compile error, download or tool failure): see from '[BUILD] gdk' in logs/build.log."
  fi
  [[ "$stage" == gradle ]] \
    || nov "The build stopped at step '${stage:-start}' (exit ${build_rc}), not in Gradle: not a verdict on the source (see logs/build.log)."
  kind="$(ws_gradle_failure_kind "$GLOG")"
  # A resource file that is not valid XML: AGP reports a parse error the library does not know yet.
  if [[ "$kind" == unknown ]] && grep -qE '^> Task :\S*Resource\S* FAILED' "$GLOG" && grep -qF 'ParseError at [row,col]' "$GLOG"; then kind=source; fi
  [[ "$kind" == source ]] || nov "Gradle failed (${kind}): no compiler or resource error, so not a verdict on the source (see output/gradle.log)."
  ws_error "Gradle failed with a compiler or resource error (see output/gradle.log)."
  ws_write_yaml ftbfs "${APP_ID} ${vname} (versionCode ${vcode}) at ${commit} does not build: compiler or resource error. Official APK SHA-256 ${app_hash}, signed by F-Droid." "${YAML_HASHES[@]}"
  exit 1
fi
[[ "$stage" == finished && -s "${WS}/output/built-unsigned.apk" ]] || nov "The build container ended at step '${stage}' without an APK."
tag_line="${tag_line}; $(cat "${WS}/output/tag-type.txt")"
ws_info "Gradle tasks marked SKIPPED: $(grep -c '^> Task .* SKIPPED$' "$GLOG" || true) (list: grep SKIPPED output/gradle.log)"
own_libs="$(cat "${WS}/output/own-libraries.txt")"
own_note="Ready-made libraries from Blockstream in this build, not rebuilt yet (#1034):
${own_libs:-none found in the Gradle cache}"
echo "$own_note"

BUILD_LOCK_FILE="${WS}/output/build-lock/build-lock.json"
n_gradle="$(grep -c '"ecosystem": *"gradle"' "$BUILD_LOCK_FILE" 2>/dev/null || true)"; n_cargo="$(grep -c '"ecosystem": *"cargo"' "$BUILD_LOCK_FILE" 2>/dev/null || true)"
if [[ "${n_gradle:-0}" -gt 0 ]]; then
  ws_ok "build-lock.json: ${n_gradle} Gradle and ${n_cargo} Rust packages, sha256 $(ws_sha256 "$BUILD_LOCK_FILE")"
else rm -f -- "$BUILD_LOCK_FILE"; BUILD_LOCK_FILE=""; ws_warn "No usable build-lock.json (see output/build-lock.log)"; fi
ws_info "Not in build-lock.json: Debian packages, Android SDK packages, GDK's C and C++ sources (output/debian-packages.txt, output/android-sdk.txt, logs/build.log)"

ws_section "Comparison"
NET=(--network none)
worker cmp || nov "The comparison did not finish (a tool failed, see logs/cmp.log)."
ws_diff_preview "${WS}/comparison/diff.txt"
verdict="$(cat "${WS}/comparison/verdict.txt")" || nov "The comparison left no verdict."
case "$verdict" in
  reproducible)     rc=0; head_line="BUILDS MATCH BINARIES" ;;
  not_reproducible) rc=1; head_line="BUILDS DO NOT MATCH BINARIES" ;;
  *) nov "Unknown comparison result '${verdict}'." ;;
esac
summary="$(cat "${WS}/comparison/summary.txt")" && gdk_line="$(cat "${WS}/output/gdk.txt")" || nov "The run left no summary."
ws_write_yaml "$verdict" "${APP_ID} ${vname} (versionCode ${vcode}), productionFDroidRelease, built from ${commit} with F-Droid's build steps (recipe block SHA-256 ${RECIPE_SHA256}).
${tag_line}.
${gdk_line}, built from source.
Official APK SHA-256 ${app_hash}, signed by F-Droid.
${summary}
Differences from F-Droid's own build: one recipe line deletes +4 instead of +3 lines (fdroidserver removes one itself); Debian trixie by digest, packages from snapshot ${APT_SNAPSHOT}.
${own_note}" "${YAML_HASHES[@]}"
echo
ws_results_block "$APP_ID" "$signer" "$vname" "$vcode" "$verdict" "$app_hash" "$commit" "${head_line}
$(cat "${WS}/comparison/block.txt")

Revision, tag (and its signature):
Built: ${commit}
${tag_line}"
echo
echo "Hash legend: appHash = SHA-256 of the official APK exactly as supplied (publish this one)."
echo "The hash after \"official.apk -\" is our unsigned APK (evidence only)."
echo "$own_note"
if [[ "$cleanup" == 0 ]]; then
  [[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
  echo "Workspace: ${WS}"
fi
exit "$rc"
