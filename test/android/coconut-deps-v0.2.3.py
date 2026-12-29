#!/usr/bin/env python3
# coconut-deps-v0.2.3.py - package versions for the Coconut Wallet build, WalletScrutiny.com
# Last modified by: Claude Opus 5.6 for Danny Garcia, 2026-12-29
# Used by coconut-v0.2.3_build.sh, which fetches this file by commit and sha256 and runs it in the build container.
# Disclaimer: provided as-is, without warranty. Review before running. This is not a security audit.
#
# Upstream commits no lock files, so the package versions of the official build have to be inferred.
# deps.py CUT FOLDER, in the source folder: CUT is the commit time (UTC), FOLDER the official build folder.
#   Reads /t/ev.json: {"abi": ..., "libs": {library: [[crate-version, ...], [name-hash, ...]]}}, what the official
#   libraries name. Writes the missing Cargo.lock files and /tmp/ws-out/cut.txt (one line for the result), then keeps
#   serving pub.dev's lists on 127.0.0.1:8099 until it is killed.
# How: it serves the package lists without versions published after a time, and lets cargo choose. The time starts at
#   the commit and is moved back until cargo gives every crate version readable in the official library, and the same
#   build folder names (target/<...>/build/<name-hash>). Such a hash covers the versions of a crate and its
#   dependencies, the Rust version and the build computer, so it also vouches for versions that are not readable.
#   The oldest time that fits counts. The names come from a cargo run with a rustc stand-in that compiles nothing.
# Dart leaves no such trace: it gets the newest Rust time from the week before the commit, else the commit time.
import http.server, json, os, re, shutil, subprocess, sys, threading, time, tomllib, urllib.error, urllib.request
from datetime import datetime, timedelta
from glob import glob
cut0, home = sys.argv[1:3]; O, C, ev = '/tmp/ws-out/', {}, json.load(open('/t/ev.json'))
allow, dart, fits, notes = set(), [cut0], [], []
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
                j['versions'] = [v for v in j['versions'] if v['published'][:19] <= dart[0]]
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
    best, cut = (0, cut0, '', ''), cut0
    for _ in range(90 if seen else 0):
        if (pk := lock(cut)) is None: break
        miss = [x for x in seen if x not in pk]
        host = '' if miss else next((h for h in HOSTS if names and names <= units(h)), '')
        lv = 0 if miss else 2 if host else 1
        if lv < best[0]: break
        if lv: best = lv, cut, host, open('Cargo.lock').read()
        late = [t for n, v in miss for (a, w), t in pk.items() if a == n and series(w) == series(v) and (a, w) not in seen and t > dates(n)[v]]
        print(f'  as of {cut}: {len(seen) - len(miss)} of {len(seen)} crate versions fit, folder names {"fit" if host else "not checked" if miss else "do not fit"}', flush=True)
        if miss and not late: break
        cut = (datetime.fromisoformat(min(late) if miss else max(pk.values())) - timedelta(seconds=1)).isoformat()
    lv, cut, host, text = best
    if lv: open('Cargo.lock', 'w').write(text); fits.append(cut)
    elif lock(cut0) is None: sys.exit('no Rust package versions at the commit time')
    if not seen: return f'{cut} (the commit time: the official library names no crate versions)'
    if not lv: return f'{cut} (the commit time: no time fits all {len(seen)} crate versions readable in the official library)'
    return f'{cut} (all {len(seen)} readable crate versions fit, the build folder names ' + (f'too, on {host})' if lv > 1 else 'do not)' if names else 'are unknown)')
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
for d in ['rust/trezor-bridge', *sorted(glob('third_party/*/rust'))]:
    if not os.path.isfile(f'{top}/{d}/Cargo.toml') or os.path.isfile(f'{top}/{d}/Cargo.lock'): continue
    os.chdir(f'{top}/{d}'); print(f'== Rust package versions for {d}', flush=True)
    t = tomllib.load(open('Cargo.toml', 'rb')); n = t.get('lib', {}).get('name') or t['package']['name'].replace('-', '_')
    notes.append(f'{d} {fit(f"lib{n}.so")}')
# A Rust time close to the commit is the better guess for Dart too; an old one only says that lock file is old.
w = (datetime.fromisoformat(cut0) - timedelta(days=7)).isoformat()
dart[0] = max([x for x in fits if x >= w], default=cut0)
open(O + 'cut.txt', 'w').write(f'Rust packages as of (UTC): {"; ".join(notes) or "own lock files"}.{" Withdrawn (yanked) since then, still allowed: " + ", ".join(sorted(allow)) + "." if allow else ""} Dart packages as of {dart[0]}.\n')
print(open(O + 'cut.txt').read(), flush=True); threading.Event().wait()
