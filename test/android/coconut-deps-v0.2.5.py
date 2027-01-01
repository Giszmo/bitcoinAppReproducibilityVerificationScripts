#!/usr/bin/env python3
# coconut-deps-v0.2.5.py - package versions for the Coconut Wallet build, WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia, 2026-12-31
# Used by coconut-v0.2.5_build.sh, which fetches this file by commit and sha256 and runs it in the build container.
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
#
# Up to 1.3.1 upstream's tags hold no lock files, so the package versions of the official build have to be inferred.
# deps.py CUT FOLDER TREZOR-FOLDER, in the source folder: CUT is the commit time (UTC), FOLDER the official build
#   folder, TREZOR-FOLDER the one the official Trezor library names. If it is another one, the source is copied there,
#   and the Cargo.lock used there is also put into the source folder, for the build record.
#   Reads /t/ev.json: {"abi": ..., "libs": {library: [[crate-version, ...], [name-hash, ...]]}}, what the official
#   libraries name, and /t/NOTICES.Z, the official app's licence file. Writes the missing Cargo.lock files and
#   pubspec.lock, /tmp/ws-out/versions.txt (one line for the result) and /tmp/ws-out/dart-sets.txt (both Dart sets).
# A lock file that is already there is used. Exception: a Cargo.lock without all crate versions readable in the official
#   library, if a time (see below) gives them all. pubspec.lock is only compared with the official licence file.
# LATER: a tag without lock files, and the later upstream commit that holds the ones of that release.
#   1.3.1: upstream names the commit in its issue 761.
# How: it serves the package lists without versions published after a time, and lets cargo choose. The time starts at
#   the commit and is moved back until cargo gives every crate version readable in the official library, and the same
#   build folder names (target/<...>/build/<name-hash>). Such a hash covers the versions of a crate and its
#   dependencies, the Rust version and the build computer, so it also vouches for versions that are not readable.
#   The oldest time that fits counts; times after the commit are not tried. The names come from a cargo run with a rustc stand-in that compiles nothing.
# Dart: two sets are installed and compared with the official licence file, which holds the licence text of every
#   package of the official build.
#   list    the versions in upstream's own lib/oss_licenses.dart; pub replaces one only where pubspec.yaml rules it out
#   newest  the newest versions as of the newest Rust time from the week before the commit, else as of the commit
#   Only packages that differ between the sets and leave another trace in the licence file count: another text, or in
#   one set only. The set that more of them fit is used. As many for both: the list if upstream last changed it in the
#   week before the commit, else newest. A set that does not fit fully is still used, and the result names what differs.
import gzip, http.server, json, os, re, shutil, subprocess, sys, threading, time, tomllib, urllib.error, urllib.parse, urllib.request
from datetime import datetime, timedelta
from glob import glob
cut0, home, tsrc = sys.argv[1:4]; O, C, ev = '/tmp/ws-out/', {}, json.load(open('/t/ev.json'))
LATER = {'579bd58b05ee55bd6d5850ded332dba41c8fefae': '4ffb749042c4cdf570ad29e304dcd17fd23266e0'}
allow, dart, keep, fits, notes = set(), [cut0], {}, [], []
HOSTS = ['aarch64-apple-darwin', 'x86_64-apple-darwin'] if home.startswith('/Users') else ['x86_64-unknown-linux-gnu']
TARGET = {'arm64-v8a': 'aarch64-linux-android', 'armeabi-v7a': 'armv7-linux-androideabi', 'x86_64': 'x86_64-linux-android'}[ev['abi']]
def get(u):
    for t in range(4):
        try:
            with urllib.request.urlopen(u, timeout=60) as r: return 200, r.read()
        except urllib.error.HTTPError as e:
            if e.code < 500 and e.code != 429: return e.code, b''
        except OSError: pass
        time.sleep(3 * t + 1)
    return 502, b''
def index(p):
    if p not in C:
        c, d = get('https://index.crates.io/' + p)
        if c != 200: return c, d
        C[p] = c, d if p == 'config.json' else [json.loads(l) for l in d.splitlines() if l]
    return C[p]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        p = self.path
        if p.startswith('/cargo/'):
            cut, yes, p = p[7:].split('/', 2); c, d = index(p)
            if c == 200 and p != 'config.json':  # versions without a date stay in
                d = b'\n'.join(json.dumps({**j, 'yanked': j['yanked'] and j['name'] not in yes.split(',')}).encode() for j in d if j.get('pubtime', '')[:19] <= cut)
        else:
            c, d = get('https://pub.dev' + p)
            if c == 200 and re.fullmatch('/api/packages/[^/]+', p):
                j = json.loads(d); j.pop('advisoriesUpdated', None)
                j['versions'] = [v for v in j['versions'] if v['published'][:19] <= dart[0] or v['version'] == keep.get(j['name'])]
                if j['versions']: j['latest'] = j['versions'][-1]
                d = json.dumps(j).encode() if j['versions'] else b''
        if c == 200 and not d: c = 404
        self.send_response(c); self.send_header('Content-Length', str(len(d))); self.end_headers(); self.wfile.write(d)
def cargo(*a, **e): return subprocess.run(['cargo', *a], capture_output=True, text=True, env={**os.environ, 'CARGO_HOME': '/tmp/ch', 'CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS': 'fallback', **e})
def lock(cut):  # {(crate, version): published}, or None: no versions fit
    for i in range(20):
        if os.path.exists('Cargo.lock'): os.remove('Cargo.lock')
        r = cargo('--config', 'source.crates-io.replace-with="cut"', '--config', f'source.cut.registry="sparse+http://127.0.0.1:8099/cargo/{cut}/{",".join(["-", *sorted(allow)])}/"', 'generate-lockfile')
        if not r.returncode: return {(p['name'], p['version']): dates(p['name'])[p['version']] for p in tomllib.load(open('Cargo.lock', 'rb'))['package'] if p.get('source', '').startswith('registry')}
        m = re.search(r'requirement `([\w-]+) = ', r.stderr)
        if m and 'yanked' in r.stderr and m[1] not in allow: allow.add(m[1])  # yanked since then
        elif 'failed to select' in r.stderr: return None
        elif i > 3: break
        else: time.sleep(9 * i + 1)
    sys.exit(r.stderr[-900:])
def dates(n):
    k = n.lower(); p = f'{len(k)}/{k[0] + "/" if len(k) == 3 else ""}{k}' if len(k) < 4 else f'{k[:2]}/{k[2:4]}/{k}'
    return {j['vers']: j.get('pubtime', '')[:19] for j in index(p)[1]}
def units(host):  # the folder names on that build computer
    for i in range(3):
        shutil.rmtree('/tmp/plan', True); r = cargo('build', '--release', '--target', TARGET, '--target-dir', '/tmp/plan', RUSTC='/tmp/rustc-plan', WSHOST=host)
        u = {d for p, ds, _ in os.walk('/tmp/plan') if p.endswith('.fingerprint') for d in ds}
        if u: return u
        time.sleep(9 * i + 1)
    sys.exit(r.stderr[-900:])
def series(v): return re.match(r'0\.0\.\d+|0\.\d+|\d+', v)[0]
def fit(lib):
    seen, names = ev['libs'].get(lib, [[], []]); names = set(names)
    seen = [re.match(r'(.+?)-(\d+\..+)', x).groups() for x in seen]
    best, cut = (0, cut0, '', '', cut0), cut0
    for _ in range(90 if seen else 0):
        if (pk := lock(cut)) is None: break
        miss = [x for x in seen if x not in pk]
        host = '' if miss else next((h for h in HOSTS if names and names <= units(h)), '')
        lv = 0 if miss else 2 if host else 1
        if lv < best[0]: break
        if lv: best = lv, cut, host, open('Cargo.lock').read(), best[4] if lv == best[0] else cut
        late = [t for n, v in miss for (a, w), t in pk.items() if a == n and series(w) == series(v) and (a, w) not in seen and t > dates(n)[v]]
        print(f'  as of {cut}: {len(seen) - len(miss)} of {len(seen)} crate versions fit, folder names {"fit" if host else "not checked" if miss else "do not fit"}', flush=True)
        if miss and not late: break
        cut = (datetime.fromisoformat(min(late) if miss else max(pk.values())) - timedelta(seconds=1)).isoformat()
    lv, cut, host, text, last = best
    if lv: open('Cargo.lock', 'w').write(text); fits.append(cut)
    elif lock(cut0) is None: sys.exit('no Rust package versions at the commit time')
    if not seen: return f'{cut} (the commit time: the official library names no crate versions)'
    if not lv: return f'{cut} (the commit time: no time fits all {len(seen)} crate versions readable in the official library)'
    span = 'the only time found that fits' if last == cut else f'the oldest of the times found that fit, the newest is {last}'
    if last == cut0: span += ', the commit time; later ones are not tried'
    return f'{cut} ({span}: all {len(seen)} readable crate versions fit, the build folder names ' + (f'too, on {host})' if lv > 1 else 'do not)' if names else 'are unknown)')
open('/tmp/rustc-plan', 'w').write('''#!/bin/sh
case " $* " in
  *" -vV "*) rustc -vV | sed "s/^host: .*/host: $WSHOST/";;
  *" --target "*___*|*___*" --target "*) exec rustc "$@";;
  *___*) exec rustc "$@" --target "$WSHOST";;
  *) exit 1;;
esac
'''); os.chmod('/tmp/rustc-plan', 0o755)
s = http.server.ThreadingHTTPServer(('127.0.0.1', 8099), H)
s.handle_error = lambda *a: None  # a client that hangs up
threading.Thread(target=s.serve_forever, daemon=True).start()
top = os.getcwd()
def git(*a):
    for i in range(3):
        r = subprocess.run(['git', *a], capture_output=True, text=True)
        if not r.returncode: return r.stdout
        time.sleep(9 * i + 1)
    sys.exit(r.stderr[-900:])
rev = LATER.get(git('rev-parse', 'HEAD').strip()); later = []
for f in git('ls-tree', '-r', '--name-only', rev).split('\n') if rev else []:
    if re.search(r'(^|/)(pubspec|Cargo)\.lock$', f) and not os.path.exists(f):
        d = git('show', f'{rev}:{f}'); open(f, 'w').write(d); later.append(f)
def name(f): return f"upstream's {os.path.basename(f)} of commit {rev[:9]}" if f in later else f"upstream's own {os.path.basename(f)}"
if tsrc != top: shutil.copytree(top, tsrc, symlinks=True)
for d in ['rust/trezor-bridge', *sorted(glob('third_party/*/rust'))]:
    src = tsrc if d == 'rust/trezor-bridge' else top
    if not os.path.isfile(f'{src}/{d}/Cargo.toml'): continue
    os.chdir(f'{src}/{d}'); print(f'== Rust package versions for {d}', flush=True)
    t = tomllib.load(open('Cargo.toml', 'rb')); lib = f"lib{t.get('lib', {}).get('name') or t['package']['name'].replace('-', '_')}.so"
    own, seen = open('Cargo.lock').read() if os.path.isfile('Cargo.lock') else '', ev['libs'].get(lib, [[]])[0]
    have = {f"{p['name']}-{p['version']}" for p in tomllib.loads(own).get('package', [])}
    miss, k, up = [x for x in seen if x not in have], len(fits), name(f'{d}/Cargo.lock')
    if own: print(f"  {up}: {len(seen) - len(miss)} of {len(seen)} crate versions fit" + (f'; not in it: {", ".join(miss)}' if miss else ''), flush=True)
    if own and not miss:
        notes.append(f"{d} from {up} ({f'all {len(seen)} crate versions readable in the official library are in it' if seen else 'the official library names no crate versions'})")
    else:
        n = f'{d} as of {fit(lib)}'
        if own and len(fits) == k:
            open('Cargo.lock', 'w').write(own); n = f"{d} from {up}, although it lacks {len(miss)} of the {len(seen)} crate versions readable in the official library: no time fits them all either"
        elif own: n += f", not from {up}, which lacks {len(miss)} of these {len(seen)}"
        notes.append(n)
    if src != top: shutil.copy('Cargo.lock', f'{top}/{d}/Cargo.lock')
os.chdir(top)
# A Rust time close to the commit is the better guess for Dart too; an old one only says that lock file is old.
week = (datetime.fromisoformat(cut0) - timedelta(days=7)).isoformat()
dart[0] = max([x for x in fits if x >= week], default=cut0)
SEP, LIST, LOCK = b'\n' + b'-' * 80 + b'\n', 'lib/oss_licenses.dart', 'pubspec.lock'
def entries(name, text):  # {(package, licence text)}, cut up as Flutter's license_collector.dart does it
    parts, out = text.split(SEP), set()
    for p in parts:
        head, gap, body = p.partition(b'\n\n')
        out |= {(n, body) for n in head.decode().split('\n')} if gap and (len(parts) > 1 or not name) else {(name, p)}
    return out
def licences():  # {package: licence entries} of the installed set
    lic = {}
    for p in json.load(open('.dart_tool/package_config.json'))['packages']:
        d = urllib.request.url2pathname(urllib.parse.urlparse(urllib.parse.urljoin(f'file://{top}/.dart_tool/x', p['rootUri'])).path)
        f = next((x for x in (f'{d}/NOTICES', f'{d}/LICENSE') if os.path.isfile(x)), None)
        lic[p['name']] = entries(p['name'], open(f, 'rb').read().removeprefix(b'\xef\xbb\xbf')) if f else set()
    return lic
def pub(want):  # installs a set: (pubspec.lock, {package: version}, {package: licence entries}), or None: pub finds no versions
    keep.clear(); keep.update(want)
    if os.path.exists(LOCK): os.remove(LOCK)
    if want:  # pub keeps to a lock file as far as pubspec.yaml allows
        open(LOCK, 'w').write('packages:\n' + ''.join(f'  {n}:\n    dependency: transitive\n    description:\n      name: {n}\n      url: "http://127.0.0.1:8099"\n    source: hosted\n    version: "{v}"\n' for n, v in sorted(want.items())) + 'sdks:\n  dart: ">=3.0.0 <4.0.0"\n')
    for i in range(3):
        r = subprocess.run(['flutter', 'pub', 'get'], capture_output=True, text=True, env={**os.environ, 'PUB_CACHE': '/tmp/pc', 'PUB_HOSTED_URL': 'http://127.0.0.1:8099'})
        if not r.returncode: break
        if 'version solving failed' in r.stdout + r.stderr: return None
        time.sleep(9 * i + 1)
    else: sys.exit(r.stderr[-900:])
    text, lic = open(LOCK).read(), licences()
    ver = {m[1]: m[3] + (f' {m[2][:12]}' if m[2] else '') for m in re.finditer(r'^  (\w+):\n(?:    .*\n)*?(?:      resolved-ref: "?(\w+)"?\n(?:    .*\n)*?)?    version: "([^"]+)"', text, re.M)}
    return text.replace('http://127.0.0.1:8099', 'https://pub.dev'), ver, lic
def official(): return entries('', gzip.decompress(open('/t/NOTICES.Z', 'rb').read())) if os.path.getsize('/t/NOTICES.Z') else set()
def own_lock():
    for i in range(3):
        r = subprocess.run(['flutter', 'pub', 'get', '--enforce-lockfile'], capture_output=True, text=True, env={**os.environ, 'PUB_CACHE': '/tmp/pc'})
        if not r.returncode: return f'from {name(LOCK)}. ' + check(licences(), official())
        time.sleep(9 * i + 1)
    sys.exit((r.stdout + r.stderr)[-900:])
def choose():
    names = dict(re.findall(r"^ +name: '(\w+)',$.*?^ +version: '([^']+)',$", open(LIST).read(), re.M | re.S)) if os.path.isfile(LIST) else {}
    a, b = pub(names) if names else None, pub({})
    if not a and not b: sys.exit('pub finds no Dart package versions')
    off = official()
    new = f'the newest versions as of {dart[0]}'
    if a and b:
        known = {k for k, _ in off}
        diff, told = sorted(n for n in {*a[1], *b[1]} if a[1].get(n) != b[1].get(n)), {}
        for n in diff:
            x, y = a[2].get(n, set()), b[2].get(n, set())
            z = off & (x | y)  # nothing of it, but its name: a third version
            if off and x != y: told[n] = 'neither' if not z and {k for k, _ in x | y} & known else 'list' if z == x else 'newest' if z == y else 'neither'
        n1, n2, n0 = ([*told.values()].count(x) for x in ('list', 'newest', 'neither'))
        one = sum((n in a[1]) != (n in b[1]) for n in told)
        with open(O + 'dart-sets.txt', 'w') as f:
            f.write('package | list | newest | the official licence file fits\n')
            f.writelines(f'{n} | {a[1].get(n, "-")} | {b[1].get(n, "-")} | {told.get(n, "both, no evidence")}\n' for n in diff)
        moved = sum(a[1].get(n, v).split()[0] not in (v, '0.0.0') for n, v in names.items())  # 0.0.0: part of Flutter
        t = f"two sets tried, upstream's own list ({LIST}{f', {moved} of its versions replaced because pub cannot install them' if moved else ''}) and {new}. {len(diff)} packages differ between them. "
        if diff and not told: t += 'The official licence file can tell none of these apart. '
        elif told: t += f'The choice rests on the {len(told)} of these that the official licence file can tell apart ({len(told) - one} by their text, {one} because only one set has them): {n1} fit the list, {n2} the newest, {n0} neither. The other {len(diff) - len(told)} are taken on trust. '
        if n1 != n2: use, why = (a, 'the list') if n1 > n2 else (b, 'the newest'), ''
        else:
            day = subprocess.run(['git', 'log', '-1', '--date=format-local:%Y-%m-%dT%H:%M:%S', '--format=%cd', '--', LIST], capture_output=True, text=True, env={**os.environ, 'TZ': 'UTC'}).stdout.strip()
            use = (a, 'the list') if day >= week else (b, 'the newest')
            why = f', because the licence file favours neither and upstream last changed its list on {day[:10] or "an unknown day"}, {"in" if day >= week else "not in"} the week before the commit' if diff else ', both are the same'
        t += f'Used: {use[1]}{why}. '; use = use[0]
    else:
        use = a or b
        t = f"{new}, the only set: {'pub cannot install the list in ' + LIST if names else 'upstream has no readable list in ' + LIST}. " if b else f"upstream's own list ({LIST}), the only set: pub finds no versions as of {dart[0]}. "
    open(LOCK, 'w').write(use[0])
    return t + check(use[2], off)
def check(lic, off):  # the last sentence: does the set fit the official licence file?
    shutil.rmtree('.dart_tool', True)
    if not off: return 'The official app has no licence file to compare with.'
    mine = set().union(*lic.values()); bad = sorted({n for n, _ in mine ^ off})
    return (f'This set does not fit fully: other licence entries for {", ".join(bad[:15])}{f" and {len(bad) - 15} more" if len(bad) > 15 else ""}.' if bad else f'All {len(mine)} licence entries of this set and of the official app are the same.')
line = own_lock() if os.path.isfile(LOCK) else choose()
with open(O + 'versions.txt', 'w') as f: f.write(f'Rust packages (times in UTC): {"; ".join(notes) or "none"}.{" Withdrawn (yanked) since then, still allowed: " + ", ".join(sorted(allow)) + "." if allow else ""} Dart packages: {line}{f' This tag has no lock files; upstream committed those of this release later, in {rev}, and names that commit in its issue 761.' if later else ''}\n')
print(open(O + 'versions.txt').read(), flush=True)
