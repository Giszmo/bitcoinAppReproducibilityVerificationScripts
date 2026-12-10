#!/bin/bash
# bisq1windows-v0.1.2_build.sh - Bisq 1 Windows (EXE) Reproducible Build Verifier
# Version: v0.1.2
# Organization: WalletScrutiny.com
# Last modified by: Claude Opus 5.5 for Danny Garcia
# Last modified on: 2026-12-10
# Project: https://github.com/bisq-network/bisq
# Disclaimer: for reproducible-build verification and research only. No warranty; users assume all risk and are responsible for legal compliance; the developers assume no liability for misuse.
# Steps: read the tag's release JDK pin (Amazon Corretto, from the tag's gradle.properties and release-builder
# Dockerfile), take Amazon's published sha256 of the Windows zip, build the tag with upstream's own task
# (gradlew :desktop:generateInstallers, as in its .github/workflows/installers.yml) in a throw-away Windows
# Server 2022 VM (dockur/windows, KVM) at D:\a\bisq\bisq, then compare the EXE with the official one byte for
# byte (the verdict); a 7z-extracted diff is evidence only. No GitHub token and no GitHub Actions: the build
# runs on this host. Needs /dev/kvm, the golden image and the VM key (GitLab #984).
# Shared steps (engine pick, workspace, traps, YAML, results block) come from the WalletScrutiny library
# ws-rb-core, pinned by sha256 below (GitLab #1023). Offline: WS_LIB_FILE=/path/to/ws-rb-core-1.1.0.sh.
# Linux (deb/rpm): bisq1desktop_build.sh. Design notes: script-notes/desktop/bisq1windows/changelog.md
# Exit codes: 0 = reproducible, 1 = not_reproducible, ftbfs or a failure with no verdict, 2 = invalid parameters or library unavailable, 130 = stopped.
set -euo pipefail

SCRIPT_VERSION="v0.1.2"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_SHA256="$(sha256sum "$SCRIPT_PATH" 2>/dev/null | cut -d' ' -f1)" || true
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "$(basename "$SCRIPT_PATH") ${SCRIPT_VERSION} sha256: ${SCRIPT_SHA256}"
echo ""

WS_ENGINE="${WS_ENGINE:-${DOCKER_CMD:-}}"   # DOCKER_CMD kept as the old name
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

APP_ID="bisq"
REPO_URL="https://github.com/bisq-network/bisq"
RAW_URL="https://raw.githubusercontent.com/bisq-network/bisq"
HELPER_BASE="docker.io/library/debian:bookworm-slim@sha256:12c396bd585df7ec21d5679bb6a83d4878bc4415ce926c9e5ea6426d23c60bdc"
DOCKUR_IMAGE="docker.io/dockurr/windows@sha256:16fd7c39a3e48bb946d29c59dc6015942e5b900a1fa5d7e5552053bfc48ee2ea"
WIN_DIR="${WIN_DIR:-/var/lib/walletscrutiny-windows}"
# The release's own build path on upstream's windows-2025 runner (installers.yml, actions/checkout).
VM_SRC='D:\a\bisq\bisq'
HELPER_IMAGE="" VM_NAME="" VM_PORT="" BUILD_PID="" SSH_NAME=""

APP_VERSION="" APP_ARCH="" APP_TYPE="" BINARY_PATH=""
WORK_DIR="" OFFICIAL_FILE="" BUILT_FILE="" OFFICIAL_SHA="" BUILT_NAME=""
RESOLVED_COMMIT="unknown" BINARY_SOURCE="operator-supplied (--binary)" SIG_STATUS="not checked"
JDK_VER="" JDK_ZIP="" JDK_SHA="" JDK_MIN="" GRADLE_V="unknown" WIX_V="unknown" AUTOCRLF="unknown" WRAPPER_NOTE="not checked"

# ---- Helper container (downloads, JSON, gpg, 7z, ssh): the host needs only the engine, KVM and the VM files ----
build_helper() {
  HELPER_IMAGE="localhost/bisq1-win-helper:${WS_RUN_ID}"
  ws_track_image "$HELPER_IMAGE"
  ws_info "Building helper container..."
  ws_ctr build -t "$HELPER_IMAGE" - << HEOF || ws_no_verdict "helper image build failed"
FROM ${HELPER_BASE}
RUN apt-get update -qq \\
&& apt-get install -y --no-install-recommends curl ca-certificates gnupg jq p7zip-full openssh-client diffutils \\
&& rm -rf /var/lib/apt/lists/*
HEOF
}
helper_c() {
  local u=()
  is_rootless || u=(--user "$(id -u):$(id -g)")
  ws_ctr run --rm "${u[@]}" -v "${WORK_DIR}:/work" -w /work --entrypoint "$1" "$HELPER_IMAGE" "${@:2}"
}

# True when the engine runs rootless (container UID 0 = invoking user); asks the engine, not its name.
is_rootless() {
  local r=""
  case "$WS_ENGINE" in
    podman) r="$(ws_ctr info --format '{{.Host.Security.Rootless}}' 2>/dev/null || true)" ;;
    docker) if ws_ctr info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless
        then r="true"; else r="false"; fi ;;
  esac
  [[ "$r" == "true" ]]
}

# ---- The tag's release JDK: vendor and minimum from gradle.properties, exact build from the Dockerfile ----
# Amazon's sha256 for the Windows zip comes from the Corretto release notes (GitHub API; GITHUB_TOKEN only
# lifts the rate limit, goes to curl on stdin and is never required).
resolve_jdk() {
  local d="${WORK_DIR}/tag" vendor major
  mkdir -p "$d"
  ws_fetch "${RAW_URL}/v${APP_VERSION}/gradle.properties" "${d}/gradle.properties"
  ws_fetch "${RAW_URL}/v${APP_VERSION}/docker/release-builder/linux/Dockerfile" "${d}/Dockerfile"
  vendor="$(sed -n 's/^releaseBuild\.javaVendor=//p' "${d}/gradle.properties" | tr -d '\r' | head -1)"
  JDK_MIN="$(sed -n 's/^releaseBuild\.javaVersion=//p' "${d}/gradle.properties" | tr -d '\r' | head -1)"
  JDK_VER="$(sed -nE 's#^ADD .*/amazon-corretto-([0-9.]+)-linux-x64\.tar\.gz.*#\1#p' "${d}/Dockerfile" | head -1)"
  ws_info "Tag v${APP_VERSION}: releaseBuild.javaVendor='${vendor}', javaVersion>=${JDK_MIN}; Dockerfile Corretto ${JDK_VER:-none}"
  [[ "$vendor" == "Amazon.com Inc." ]] \
    || ws_no_verdict "tag asks for JDK vendor '${vendor:-none}'; this script builds only Corretto tags (Bisq 1.10.12 and later)"
  [[ "$JDK_VER" =~ ^[0-9]+(\.[0-9]+){3,5}$ && "$JDK_MIN" =~ ^[0-9]+(\.[0-9]+)+$ ]] \
    || ws_no_verdict "could not read the tag's Corretto pin (Dockerfile '${JDK_VER}', minimum '${JDK_MIN}')"
  [[ "$(printf '%s\n%s\n' "$JDK_MIN" "$JDK_VER" | sort -V | head -1)" == "$JDK_MIN" ]] \
    || ws_no_verdict "tag's Dockerfile Corretto ${JDK_VER} is below its own minimum ${JDK_MIN}"
  major="${JDK_VER%%.*}"
  JDK_ZIP="amazon-corretto-${JDK_VER}-windows-x64-jdk.zip"
  ws_fetch "https://api.github.com/repos/corretto/corretto-${major}/releases/tags/${JDK_VER}" "${d}/corretto-release.json"
  JDK_SHA="$(helper_c jq -r .body /work/tag/corretto-release.json | grep -F "/${JDK_ZIP})" | grep -oE '[0-9a-f]{64}' | head -1 || true)"
  [[ "$JDK_SHA" =~ ^[0-9a-f]{64}$ ]] || ws_no_verdict "no sha256 for ${JDK_ZIP} in Amazon's corretto-${major} ${JDK_VER} release notes"
  ws_info "JDK: Amazon Corretto ${JDK_VER}, ${JDK_ZIP} sha256 ${JDK_SHA} (Amazon's release notes)"
}

# ---- Official installer; its detached signature is evidence only (keys from the tag itself) ----
get_official() {
  local name="Bisq-64bit-${APP_VERSION}.exe" k
  OFFICIAL_FILE="${WORK_DIR}/official/${name}"
  mkdir -p "${WORK_DIR}/official"
  if [[ -n "$BINARY_PATH" ]]; then
    ws_info "Using provided official installer: ${BINARY_PATH}"
    cp "$BINARY_PATH" "$OFFICIAL_FILE"
    [[ ! -f "${BINARY_PATH}.asc" ]] || cp "${BINARY_PATH}.asc" "${OFFICIAL_FILE}.asc"
  else
    ws_info "Downloading official ${name}..."
    ws_fetch "${REPO_URL}/releases/download/v${APP_VERSION}/${name}" "$OFFICIAL_FILE"
    BINARY_SOURCE="downloaded from bisq-network/bisq release v${APP_VERSION}"
  fi
  OFFICIAL_SHA="$(ws_sha256 "$OFFICIAL_FILE")"
  ws_ok "Official: ${name} sha256 ${OFFICIAL_SHA}"
  [[ -f "${OFFICIAL_FILE}.asc" ]] \
    || helper_c curl -fsSL --max-time 120 -o "/work/official/${name}.asc" "${REPO_URL}/releases/download/v${APP_VERSION}/${name}.asc" \
       < /dev/null >/dev/null 2>&1 || true
  if [[ ! -s "${OFFICIAL_FILE}.asc" ]]; then SIG_STATUS="no detached signature found (evidence only)"; return 0; fi
  for k in signingkey.asc E222AA02.asc 387C8307.asc; do
    helper_c curl -fsSL --max-time 60 -o "/work/official/key-${k}" "${RAW_URL}/v${APP_VERSION}/desktop/package/${k}" \
      < /dev/null >/dev/null 2>&1 || true
  done
  helper_c bash -c "export GNUPGHOME=/work/gnupg; mkdir -p \$GNUPGHOME && chmod 700 \$GNUPGHOME
    for k in /work/official/key-*.asc; do gpg --batch -q --import \"\$k\" 2>/dev/null || true; done
    gpg --batch --status-fd 1 --verify '/work/official/${name}.asc' '/work/official/${name}'" \
    > "${WORK_DIR}/logs/gpg-verify.txt" 2>&1 || true
  k="$(sed -n 's/.*VALIDSIG \([0-9A-F]\{40\}\).*/\1/p' "${WORK_DIR}/logs/gpg-verify.txt" | head -1)"
  if [[ -n "$k" ]]; then SIG_STATUS="valid, key ${k} (from the tag's desktop/package; evidence only)"
  else SIG_STATUS="NOT verified (see logs/gpg-verify.txt; evidence only)"; fi
  ws_info "Detached signature: ${SIG_STATUS}"
}

# ---- Windows VM (as sparrowwindows): KVM, golden image, key; per-run qcow2 overlays ----
# VM_SSH_LIMIT: coreutils timeout inside the helper; exit 124 when it fires.
vm_ssh() {
  local e=(--entrypoint ssh) t=()
  [[ -z "${VM_SSH_LIMIT:-}" ]] || { e=(--entrypoint timeout); t=("$VM_SSH_LIMIT" ssh); }
  ws_ctr run --rm -i ${VM_SSH_NAME:+--name "$VM_SSH_NAME"} --network host -v "${WORK_DIR}/vm/key:/key:ro" "${e[@]}" \
    "${HELPER_IMAGE}" "${t[@]}" -i /key -p "$VM_PORT" -o BatchMode=yes -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    Docker@127.0.0.1 "$@"
}

# Missing KVM, golden image or key: environment problem, no verdict.
check_vm_prereqs() {
  local g="${WIN_DIR}/golden-2022" f ends
  [[ -r /dev/kvm && -w /dev/kvm ]] || ws_no_verdict "/dev/kvm is not usable by $(id -un) (kvm group?)"
  for f in storage/data.qcow2 storage/windows.boot storage2/data2.qcow2; do
    [[ -r "${g}/${f}" ]] || ws_no_verdict "Golden image file missing: ${g}/${f} (see GitLab #984)"
  done
  [[ -r "${WIN_DIR}/vm-key/ws-windows-vm" ]] || ws_no_verdict "VM key not readable: ${WIN_DIR}/vm-key/ws-windows-vm"
  ends=$(sed -n 's/.*evaluation ends ~\([0-9-]*\).*/\1/p' "${g}/GOLDEN-INFO.txt" 2>/dev/null | head -1)
  [[ -z "$ends" || ! "$(date -u +%F)" > "$ends" ]] || ws_no_verdict "Golden image evaluation ended ${ends}; rebuild it"
  ws_info "Golden image: ${g} (evaluation ends ${ends:-unknown})"
}

start_vm() {
  local g="${WIN_DIR}/golden-2022" vm="${WORK_DIR}/vm" i u=() x=()
  mkdir -p "${vm}/storage" "${vm}/storage2"
  install -m 600 "${WIN_DIR}/vm-key/ws-windows-vm" "${vm}/key"
  cp "${g}"/storage/windows.* "${vm}/storage/" && chmod u+w "${vm}"/storage/windows.*
  is_rootless || u=(--user "$(id -u):$(id -g)")
  [[ "$WS_ENGINE" != podman ]] || x=(--group-add keep-groups)
  local mounts=(-v "${g}/storage:/golden:ro" -v "${g}/storage2:/golden2:ro")
  ws_ctr run --rm "${u[@]}" "${mounts[@]}" -v "${vm}:/w" --entrypoint sh "$DOCKUR_IMAGE" -c \
    'qemu-img create -q -f qcow2 -b /golden/data.qcow2 -F qcow2 /w/storage/data.qcow2 &&
    qemu-img create -q -f qcow2 -b /golden2/data2.qcow2 -F qcow2 /w/storage2/data2.qcow2' \
    || ws_no_verdict "Could not create the per-run VM disks"

  VM_NAME="ws-bisq1-${WS_RUN_ID}"
  ws_ctr run -d --name "$VM_NAME" "${x[@]}" "${mounts[@]}" \
    -e VERSION=2022 -e RAM_SIZE=8G -e CPU_CORES=4 -e DISK_SIZE=64G -e DISK2_SIZE=32G -e DISK_FMT=qcow2 \
    -v "${vm}/storage:/storage" -v "${vm}/storage2:/storage2" -p 127.0.0.1::22 \
    --device /dev/kvm --device /dev/net/tun --cap-add NET_ADMIN "$DOCKUR_IMAGE" >/dev/null \
    || ws_no_verdict "Could not start the Windows VM container"
  VM_PORT=$(ws_ctr port "$VM_NAME" 22/tcp | head -1 | sed 's/.*://')
  [[ "$VM_PORT" =~ ^[0-9]+$ ]] || ws_no_verdict "No SSH port published for ${VM_NAME}"
  ws_info "VM ${VM_NAME} booting; SSH on 127.0.0.1:${VM_PORT}"
  for i in $(seq 1 60); do
    if vm_ssh 'type C:\OEM\done.txt' 2>/dev/null | grep -q done; then
      ws_info "Windows ready (attempt ${i})"; return 0
    fi
    ws_ctr ps -q --filter "name=${VM_NAME}" | grep -q . || ws_no_verdict "The VM container exited during boot"
    sleep 10
  done
  ws_no_verdict "Windows VM did not answer over SSH within 10 minutes"
}

# Upstream's Windows recipe in D:\a\bisq\bisq: clone, the tag's Corretto (sha256-checked), WiX 3.14.1 from the
# golden image, gradlew :desktop:generateInstallers. ftbfs only for a compiler/resource diagnostic in the
# log (ws_gradle_failure_kind); a packaging-tool, wrapper, SSH, log or any other failure: no verdict.
build_in_vm() {
  local log="${WORK_DIR}/logs/vm-build.log" c kind st s_sed s_ssh s_tee
  ws_info "Building Bisq ${APP_VERSION} inside the VM (log: logs/vm-build.log)..."
  SSH_NAME="ws-bisq1-ssh-${WS_RUN_ID}"; ws_track_container "$SSH_NAME"
  # In the background so INT/TERM run the trap now (it removes the VM). Statuses of sed, ssh (5 h cap,
  # inside ABS's 6 h) and tee go to vm-build.st; a missing or nonzero one is never a verdict.
  { set +e; sed -e "s/@VER@/${APP_VERSION}/g" -e "s/@JDKVER@/${JDK_VER}/g" -e "s/@JDKZIP@/${JDK_ZIP}/g" \
    -e "s/@JDKSHA@/${JDK_SHA}/g" << 'PSEOF' | VM_SSH_NAME="$SSH_NAME" VM_SSH_LIMIT=5h vm_ssh 'powershell -NoProfile -NonInteractive -Command -' 2>&1 | tee "$log"; echo "${PIPESTATUS[*]}" > "${log%.log}.st"; } &
$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'
cmd /c "mkdir D:\a\bisq 2>nul & git -c core.longpaths=true -c core.autocrlf=false clone -c core.autocrlf=false --progress --depth 1 --branch v@VER@ --recurse-submodules --shallow-submodules https://github.com/bisq-network/bisq D:\a\bisq\bisq 2>&1"
if ($LASTEXITCODE) { 'NO-VERDICT: clone failed'; exit 1 }
Set-Location D:\a\bisq\bisq
'COMMIT=' + (git rev-parse HEAD)
'AUTOCRLF=' + (cmd /c "git config --get core.autocrlf 2>nul")
# v0.1.0: 4 submodule files (no attributes) got CRLF from autocrlf; the release has LF. Files whose own
# .gitattributes asks for conversion (text=auto, eol=crlf) follow it, as on upstream's Windows runner.
$bad=@(git ls-files --eol; git submodule foreach --quiet --recursive 'git ls-files --eol') | Where-Object { $_ -match 'i/lf\s+w/crlf\s+attr/\s' }
if ($bad) { 'NO-VERDICT: checkout turned LF into CRLF with no attribute asking: ' + $bad[0]; exit 1 }
'EOL: no attribute-less LF->CRLF conversion in the checkout or submodules'
$df=Get-Content docker\release-builder\linux\Dockerfile -Raw
$pin=[regex]::Match($df,'amazon-corretto-([0-9.]+)-linux-x64').Groups[1].Value
if ($pin -ne '@JDKVER@') { 'NO-VERDICT: JDK_MISMATCH: the clone pins Corretto ' + $pin + ', the host read @JDKVER@'; exit 1 }
$n=0; $ok=0
foreach ($l in Get-Content gradle\wrapper\gradle-wrapper.sha256) {
  if ($l -match '^\s*(#|$)') { continue }
  $n++
  if ($l -match '^([0-9a-f]{64})\s+\*?(\S+)$' -and (Test-Path -LiteralPath $Matches[2]) -and
      (Get-FileHash -LiteralPath $Matches[2] -Algorithm SHA256).Hash.ToLower() -eq $Matches[1]) { $ok++; 'WRAPPER OK ' + $Matches[2] }
  else { 'NO-VERDICT: Gradle wrapper file fails the tag''s gradle-wrapper.sha256: ' + $l; exit 1 }
}
if ($n -eq 0 -or $ok -ne $n) { 'NO-VERDICT: gradle-wrapper.sha256 checked ' + $ok + ' of ' + $n; exit 1 }
New-Item -ItemType Directory -Force C:\dl,C:\jdk | Out-Null
curl.exe -sSfL -o C:\dl\jdk.zip 'https://corretto.aws/downloads/resources/@JDKVER@/@JDKZIP@'
if ($LASTEXITCODE) { 'NO-VERDICT: JDK download failed'; exit 1 }
if ((Get-FileHash C:\dl\jdk.zip -Algorithm SHA256).Hash -ne '@JDKSHA@'.ToUpper()) { 'NO-VERDICT: JDK zip sha256 mismatch'; exit 1 }
'JDK zip sha256 OK'
Expand-Archive C:\dl\jdk.zip C:\jdk -Force
$j=Get-ChildItem C:\jdk -Recurse -Filter java.exe | Where-Object { $_.Directory.Name -eq 'bin' } | Select-Object -First 1
if (-not $j) { 'NO-VERDICT: java.exe not found in the JDK zip'; exit 1 }
$env:JAVA_HOME=$j.Directory.Parent.FullName; $env:Path=$env:JAVA_HOME + '\bin;' + $env:Path
'JDK: ' + (cmd /c "java -version 2>&1" | Select-Object -First 1)
foreach ($t in 'candle.exe','light.exe') {
  $w=(cmd /c "$t -? 2>&1" | Select-String -Pattern 'version [0-9.]+' | Select-Object -First 1)
  if (-not $w -or $w.Matches[0].Value -ne 'version 3.14.1.8722') { 'NO-VERDICT: WiX ' + $t + ' is not 3.14.1.8722 (upstream pin): ' + $w; exit 1 }
  'WIX: ' + $t + ' ' + (Get-Command $t).Source + ' ' + $w.Matches[0].Value
}
cmd /c "call gradlew.bat --no-daemon -v 2>&1"
if ($LASTEXITCODE) { 'NO-VERDICT: gradlew -v failed'; exit 1 }
cmd /c "call gradlew.bat --no-daemon :desktop:generateInstallers 2>&1"
if ($LASTEXITCODE) { throw 'build failed' }
$e=@(Get-ChildItem desktop\build\packaging\Bisq-*.exe)
if ($e.Count -ne 1) { 'NO-VERDICT: expected one Bisq-*.exe in desktop\build\packaging, found ' + $e.Count; exit 1 }
'HASH ' + (Get-FileHash $e[0].FullName -Algorithm SHA256).Hash.ToLower() + ' ' + $e[0].Name
'BUILD-OK'

PSEOF
  BUILD_PID=$!
  wait "$BUILD_PID" || true
  BUILD_PID=""
  tr -d '\r' < "$log" > "${log}.tmp" && mv "${log}.tmp" "$log"
  c=$(sed -n 's/^COMMIT=//p' "$log" | head -1)
  [[ ! "$c" =~ ^[0-9a-f]{40}$ ]] || RESOLVED_COMMIT="$c"
  AUTOCRLF="$(sed -n 's/^AUTOCRLF=//p' "$log" | head -1)"; AUTOCRLF="${AUTOCRLF:-unset}"
  GRADLE_V="$(sed -n 's/^Gradle \([0-9][0-9.]*\)$/\1/p' "$log" | head -1)"; GRADLE_V="${GRADLE_V:-unknown}"
  WIX_V="$(sed -n 's/^WIX: //p' "$log" | tr '\n' ';')"; WIX_V="${WIX_V:-unknown}"
  WRAPPER_NOTE="all $(grep -c '^WRAPPER OK' "$log" || true) files match the tag's gradle-wrapper.sha256"
  st="$(cat "${log%.log}.st" 2>/dev/null || true)"; rm -f "${log%.log}.st"
  read -r s_sed s_ssh s_tee <<< "${st:-x x x}"
  [[ "$s_sed" == 0 && "$s_tee" == 0 ]] || ws_no_verdict "VM build pipeline broke (sed/ssh/tee status: ${st:-none}); see logs/vm-build.log"
  [[ "$s_ssh" != 124 ]] || ws_no_verdict "VM build stopped after 5 hours"
  ! grep -q '^NO-VERDICT' "$log" || ws_no_verdict "$(grep -m1 '^NO-VERDICT' "$log")"
  if [[ "$s_ssh" != 0 ]] || ! grep -qx 'BUILD-OK' "$log"; then
    grep -q 'BUILD FAILED' "$log" && ! grep -qx 'BUILD-OK' "$log" \
      || ws_no_verdict "VM build ended without a verdict (ssh status ${s_ssh}, no Gradle BUILD FAILED); see logs/vm-build.log"
    kind="$(ws_gradle_failure_kind "$log")"
    [[ "$kind" == source ]] || ws_no_verdict "Gradle failed inside the VM (${kind}), not on the source's own fault; see logs/vm-build.log"
    ws_error "Gradle build failed inside the VM (${kind}); see logs/vm-build.log"
    ws_write_yaml ftbfs "Bisq ${APP_VERSION} Windows EXE failed to build (${kind}). Tag v${APP_VERSION}, commit ${RESOLVED_COMMIT}." "$OFFICIAL_SHA"
    ws_results_block "$APP_ID" N/A "$APP_VERSION" N/A ftbfs "$OFFICIAL_SHA" "$RESOLVED_COMMIT" "Bisq-64bit-${APP_VERSION}.exe - not built (ftbfs): ${kind}"
    exit "$WS_EXIT_FAIL"
  fi
  BUILT_NAME="$(awk '$1 == "HASH" {print $3; exit}' "$log")"
  [[ "$BUILT_NAME" =~ ^Bisq-[0-9A-Za-z._-]+\.exe$ ]] || ws_no_verdict "No usable installer name in the VM log"
}

# Copies the installer out of the VM; a hash mismatch is a tool error.
fetch_from_vm() {
  local dest="$1" want got ps
  want=$(awk -v n="$BUILT_NAME" '$1 == "HASH" && $3 == n {print $2}' "${WORK_DIR}/logs/vm-build.log")
  ps=$(printf '$s=[IO.File]::OpenRead(%s%s\\desktop\\build\\packaging\\%s%s); $o=[Console]::OpenStandardOutput(); $s.CopyTo($o); $o.Flush()' "'" "$VM_SRC" "$BUILT_NAME" "'")
  vm_ssh "powershell -NoProfile -Command $ps" > "$dest" || ws_no_verdict "Could not copy ${BUILT_NAME} out of the VM"
  got=$(ws_sha256 "$dest")
  [[ -n "$want" && "$got" == "$want" ]] || ws_no_verdict "${BUILT_NAME} copied out of the VM is corrupt (${got} vs ${want:-none})"
  ws_info "${BUILT_NAME} copied out of the VM; sha256 matches Windows' own hash"
}

# Run first by ws_on_exit: stop the build, remove the VM, hand the workspace back, delete the per-run
# disks and key copy. The disks stay if the VM may still be running on them.
ws_cleanup_hook() {
  local i vm_gone=1 ids rc
  [[ -z "$SSH_NAME" ]] || ws_ctr rm -f "$SSH_NAME" >/dev/null 2>&1 || true
  if [[ -n "$BUILD_PID" ]]; then
    kill "$BUILD_PID" 2>/dev/null || true
    for i in $(seq 1 15); do kill -0 "$BUILD_PID" 2>/dev/null || break; sleep 1; done
    kill -9 "$BUILD_PID" 2>/dev/null || true; wait "$BUILD_PID" 2>/dev/null || true
  fi
  # Only a successful, empty listing proves the VM is gone; a failed query keeps the disks.
  if [[ -n "$VM_NAME" ]]; then
    ws_ctr rm -f "$VM_NAME" >/dev/null 2>&1 || true
    rc=0; ids="$(ws_ctr ps -aq --filter "name=^${VM_NAME}\$" 2>/dev/null)" || rc=$?
    [[ "$rc" == 0 && -z "$ids" ]] || vm_gone=0
  fi
  [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] || return 0
  ws_hand_back
  if [[ "$vm_gone" == 1 ]]; then rm -rf "${WORK_DIR}/vm" 2>/dev/null || ws_warn "Could not delete ${WORK_DIR}/vm"
  else ws_warn "Container ${VM_NAME} not removed; kept ${WORK_DIR}/vm. Remove both by hand."; fi
}

# Evidence only: both installers unpacked with 7z, diff -r of the trees. Never changes the verdict.
diag_diff() {
  local out="${WORK_DIR}/diff_exe.txt" st
  helper_c bash -c '
    mkdir -p ex-official ex-built
    7z x -y -oex-official "official/$1" >/dev/null 2>&1 && 7z x -y -oex-built "built/$2" >/dev/null 2>&1 \
      || { echo extract_failed; exit 0; }
    diff -r ex-official ex-built > diff-r.txt 2>&1; echo "$?"' _ "$(basename "$OFFICIAL_FILE")" "$BUILT_NAME" \
    > "${WORK_DIR}/diff-status.txt" 2>&1 || true
  st="$(tail -1 "${WORK_DIR}/diff-status.txt" 2>/dev/null || echo unavailable)"
  { echo "=== EVIDENCE ONLY (the verdict is the whole-file sha256): 7z x of both, diff -r (status ${st}) ==="
    cat "${WORK_DIR}/diff-r.txt" 2>/dev/null || true; } > "$out"
  rm -f "${WORK_DIR}/diff-r.txt" "${WORK_DIR}/diff-status.txt"
  ws_diff_preview "$out"
  DIFF_STATUS="$st"
}

verify() {
  ws_workspace bisq1windows "$APP_VERSION" "$APP_TYPE"
  WORK_DIR="$WS_WORKDIR"
  mkdir -p "${WORK_DIR}/logs" "${WORK_DIR}/built"
  cd "$WORK_DIR"
  ws_section "Bisq 1 v${APP_VERSION} - Windows EXE (${APP_ARCH})"

  build_helper
  WS_CHOWN_IMAGE="$HELPER_IMAGE"
  get_official
  resolve_jdk
  start_vm
  build_in_vm
  BUILT_FILE="${WORK_DIR}/built/${BUILT_NAME}"
  fetch_from_vm "$BUILT_FILE"
  ws_ctr rm -f "$VM_NAME" >/dev/null 2>&1 && VM_NAME=""

  local bsha verdict note diff_line
  bsha="$(ws_sha256 "$BUILT_FILE")"
  ws_section "EXE Comparison"
  ws_info "official $(basename "$OFFICIAL_FILE") sha256: ${OFFICIAL_SHA}"
  ws_info "built    ${BUILT_NAME} sha256: ${bsha}"
  DIFF_STATUS="not run"
  if [[ "$bsha" == "$OFFICIAL_SHA" ]]; then
    verdict="reproducible"; note="The official and the built EXE are byte-identical."
    diff_line="Bisq-64bit-${APP_VERSION}.exe - ${APP_ARCH} - built ${bsha} - 1 (MATCHES)"
  else
    verdict="not_reproducible"
    diag_diff
    note="The built EXE differs from the official one (whole-file sha256). Evidence only: 7z-extracted trees, diff -r status ${DIFF_STATUS} (diff_exe.txt)."
    diff_line="Bisq-64bit-${APP_VERSION}.exe - ${APP_ARCH} - built ${bsha} - 0 (DOESN'T MATCH)"$'\n'"7z-extracted diff -r status ${DIFF_STATUS} (evidence only): ${WORK_DIR}/diff_exe.txt"
  fi
  ws_write_yaml "$verdict" "${note}
Built in a Windows Server 2022 VM (dockurr/windows ${DOCKUR_IMAGE##*@}) at ${VM_SRC}: tag v${APP_VERSION}, commit ${RESOLVED_COMMIT}, gradlew :desktop:generateInstallers (upstream installers.yml), Gradle ${GRADLE_V}, Amazon Corretto ${JDK_VER} (tag's pin; zip sha256 ${JDK_SHA} per Amazon's release notes), WiX ${WIX_V}, git core.autocrlf ${AUTOCRLF}. Gradle wrapper ${WRAPPER_NOTE}.
Official Bisq-64bit-${APP_VERSION}.exe: ${BINARY_SOURCE}; detached signature ${SIG_STATUS}.
artifact_identical=$([[ "$verdict" == reproducible ]] && echo true || echo false)" "$OFFICIAL_SHA"

  echo ""
  echo "======================================================"
  echo "RESULTS"
  echo "======================================================"
  cat "$WS_RESULTS_FILE"
  echo ""
  ws_results_block "$APP_ID" N/A "$APP_VERSION" N/A "$verdict" "$OFFICIAL_SHA" "$RESOLVED_COMMIT" "${diff_line}

Revision, tag (and its signature):
tag:            v${APP_VERSION}
commit:         ${RESOLVED_COMMIT}

Signature Summary:
official artifact: ${BINARY_SOURCE}
detached signature: ${SIG_STATUS}
[WARNING] Tag and commit signatures not checked by this script"
  echo "appHash = SHA-256 of the official EXE as downloaded (or given with --binary); publish this one."
  echo "libHash = SHA-256 of the shared library this run loaded; never publish it as the app's hash."
  echo "Run a full"
  echo "diffoscope \"$OFFICIAL_FILE\" \"$BUILT_FILE\""
  echo "for more details."
  echo "YAML: $WS_RESULTS_FILE"
  echo ""
  if [[ "$verdict" == reproducible ]]; then echo "✅ VERDICT: REPRODUCIBLE"; exit "$WS_EXIT_OK"; fi
  echo "❌ VERDICT: NOT REPRODUCIBLE"
  exit "$WS_EXIT_FAIL"
}

show_help() {
  cat << EOF
Usage: $(basename "$0") --version VERSION [--arch x86_64-windows] [--type exe] [--binary FILE|DIR]
  --version VERSION  Bisq 1 version, e.g. 1.10.13 (a leading v is dropped); read from a
                     Bisq-64bit-<ver>.exe name given to --binary when omitted. Corretto tags only (1.10.12+).
  --binary FILE|DIR  official Bisq-64bit-<ver>.exe (or a folder holding it); --apk is an alias.
                     Without it the installer is downloaded from the GitHub release.
  --windows-dir DIR  golden image and VM key (default /var/lib/walletscrutiny-windows)
  Ignored: --quiet --keep-container --no-cache. Unknown parameters warn and are ignored.
  Needs /dev/kvm, the golden image and the VM key (GitLab #984). No GitHub token needed.
  The YAML goes next to this script; the per-run workspace goes in the current directory.
EOF
}

parse_arguments() {
  [[ $# -gt 0 ]] || { show_help; exit "$WS_EXIT_INVALID"; }
  while [[ $# -gt 0 ]]; do
    case $1 in
      --version) ws_require_value "$1" "${2:-}"; APP_VERSION="$2"; shift 2 ;;
      --arch)    ws_require_value "$1" "${2:-}"; APP_ARCH="$2"; shift 2 ;;
      --type)    ws_require_value "$1" "${2:-}"; APP_TYPE="$2"; shift 2 ;;
      --binary|--apk) ws_require_value "$1" "${2:-}"; BINARY_PATH="$2"; shift 2 ;;
      --windows-dir) ws_require_value "$1" "${2:-}"; WIN_DIR="$2"; shift 2 ;;
      --keep-container|--quiet|--no-cache) shift ;;
      -h|--help) show_help; exit "$WS_EXIT_OK" ;;
      *) ws_unknown_arg "$@"; shift "$WS_SHIFT" ;;
    esac
  done

  WIN_DIR="$(realpath -m -- "$WIN_DIR")"
  if [[ -n "$BINARY_PATH" ]]; then
    if [[ -d "$BINARY_PATH" ]]; then
      local cand
      cand="$(find "$BINARY_PATH" -maxdepth 1 -type f -name 'Bisq-64bit-*.exe' | sort | head -1)"
      [[ -n "$cand" ]] || cand="$(find "$BINARY_PATH" -maxdepth 1 -type f -name '*.exe' | sort | head -1)"
      [[ -n "$cand" ]] || ws_invalid "--binary folder has no .exe: $BINARY_PATH"
      BINARY_PATH="$cand"
    fi
    [[ -f "$BINARY_PATH" ]] || ws_invalid "--binary is not a file: $BINARY_PATH"
    BINARY_PATH="$(realpath -m -- "$BINARY_PATH")"
    [[ "$BINARY_PATH" == *.exe ]] || ws_invalid "--binary '$(basename "$BINARY_PATH")' is not an .exe"
    [[ -n "$APP_VERSION" ]] || APP_VERSION="$(basename "$BINARY_PATH" | sed -n 's/^Bisq-64bit-\([0-9][0-9.]*\)\.exe$/\1/p')"
  fi
  APP_VERSION="${APP_VERSION#v}"
  [[ -n "$APP_VERSION" ]] || ws_invalid "Missing required parameter: --version"
  [[ "$APP_VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] || ws_invalid "Invalid --version '$APP_VERSION'"
  APP_ARCH="${APP_ARCH:-x86_64-windows}"
  case "$APP_ARCH" in
    x86_64-windows|x86_64-win|win-x64|win64|windows) APP_ARCH="x86_64-windows" ;;
    *) ws_invalid "--arch '$APP_ARCH' is not a Windows arch; deb/rpm are handled by bisq1desktop_build.sh" ;;
  esac
  APP_TYPE="${APP_TYPE:-exe}"
  [[ "$APP_TYPE" == exe ]] || ws_invalid "Invalid --type '$APP_TYPE' (only exe; deb/rpm are handled by bisq1desktop_build.sh)"
}

main() {
  echo "======================================================"
  echo "Bisq 1 Windows (EXE) Reproducible Build Verifier ${SCRIPT_VERSION}"
  echo "======================================================"
  echo ""
  ws_refuse_root
  ws_install_traps
  parse_arguments "$@"
  ws_results_init
  ws_engine
  check_vm_prereqs
  verify
}

main "$@"
