#!/usr/bin/env bash
# bitkit-v0.7.1_build.sh - Bitkit (to.bitkit) Android reproducible build verification
# Version:       v0.7.1
# Organization:  WalletScrutiny.com
# Last modified by: Claude Code for Danny
# Last modified on: 2026-12-22
# Project:       https://github.com/synonymdev/bitkit-android
# DISCLAIMER: provided as-is, without warranty; review before running. CPU, RAM and disk heavy.
# SUMMARY: per-run image; clones the tag at the official revision; BREEZ_API_KEY from the official APK.
# Play split set: bundleMainnetRelease, bundletool makes every split it holds, compared split by split.
# GitHub APK: assembleMainnetRelease, compared with the built APK of the same ABI (or universal).
# Writes COMPARISON_RESULTS.yaml next to the script. Env GITHUB_TOKEN (read:packages), passed by name only.
# Exit: 0 reproducible; 1 not reproducible, ftbfs or no verdict; 2 invalid input or no library; 130 stopped.

SCRIPT_NAME="bitkit-v0.7.1_build.sh"
SCRIPT_VERSION="v0.7.1"
SCRIPT_SHA256="$(sha256sum "$(readlink -f "$0")" 2>/dev/null | awk '{print $1}')"
SCRIPT_SHA256="${SCRIPT_SHA256:-N/A}"
echo "${SCRIPT_NAME} ${SCRIPT_VERSION} sha256:${SCRIPT_SHA256}"

set -euo pipefail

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

readonly APP_ID="to.bitkit"
readonly REPO_URL="https://github.com/synonymdev/bitkit-android.git"
readonly BASE_IMG="docker.io/library/ubuntu:22.04@sha256:b000e69a50ff940390233025e7a337fb8469b509e2334fa4d018ac30f3e18cdb"
readonly CMDLINE_SHA256="2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258"
readonly NDK_VERSION="28.1.13356709"  # upstream release.yml NDK_VERSION
readonly BUNDLETOOL_VERSION="1.18.3"  # = bundletool that AGP used to build the AAB
readonly BUNDLETOOL_SHA256="a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"
readonly BUILDLOCK_REV="6eb3c49f860de9b6fbe152cb0c71dd9a4413a979"
readonly BUILDLOCK_SHA256="fc1d41a45cd1fb455edab9478078c827937761c85966272f4487930f718f8812"
IMG="localhost/ws-bitkit:${WS_RUN_ID}"
VERSION=""
ARCH=""
GH=""  # GitHub APK: its ABI or universal; empty for a Play split set
APK_INPUT=""
INPUT_IS_DIR=false
INPUT_IS_ZIP=false
WORK_DIR=""
CTR=()
CONTAINER_RUN_EXTRA=""
VOLUME_RO=":ro"
VOLUME_RW=""
github_token=""
should_cleanup=false
OFFICIAL_APK=""
OFFICIAL_BASE_APK=""
BUILT_AAB=""
GIT_TAG=""
COMMIT=""
BUILD_LOCK_FILE=""
SPLIT_LANGS=""
SPLIT_DPIS=""
TOTAL_DIFFS=1
LEAK_DONE=0

ws_refuse_root
ws_install_traps

# Replaces GITHUB_TOKEN with *** in each output line.
read -r -d '' MASK_AWK <<'EOF' || true
BEGIN { t = ENVIRON["GITHUB_TOKEN"] }
{ s = $0; o = ""; if (t != "") while ((i = index(s, t)) > 0) { o = o substr(s, 1, i - 1) "***"; s = substr(s, i + length(t)) }
  print o s; fflush() }
EOF
# grep_tok PATH...: token via a file descriptor, never an argument; grep's status.
grep_tok() { grep -rlsF -f <(printf '%s\n' "$GITHUB_TOKEN") "$@"; }
# At exit: stop this run's containers, then count workspace files holding the token.
ws_cleanup_hook() {
    local x rc=0 n
    [[ -z "${WS_ENGINE:-}" || "${WS_KEEP:-}" == 1 ]] || for x in "${WS_CONTAINERS[@]}"; do ws_ctr rm -f "$x" &>/dev/null || true; done
    [[ "$LEAK_DONE" -eq 0 && -n "${GITHUB_TOKEN:-}" && -n "$WORK_DIR" && -d "$WORK_DIR" ]] || return 0
    LEAK_DONE=1
    n="$(grep_tok "$WORK_DIR" | wc -l)" || rc=$?
    if [[ "${n:-0}" -gt 0 ]]; then ws_warn "GITHUB_TOKEN found in ${n} workspace file(s); do not share them."
    elif [[ "$rc" -le 1 ]]; then ws_ok "Token scan: GITHUB_TOKEN is in no workspace file."
    else ws_warn "Token scan of ${WORK_DIR} incomplete: check files before sharing them."; fi
}
container_exec() {
    ws_ctr run --rm ${CONTAINER_RUN_EXTRA} -v "${WORK_DIR}:/work${VOLUME_RW}" -w /work "${IMG}" bash -c "$1"
}
container_sha256() {
    ws_ctr run --rm -v "$(dirname "$1"):/data${VOLUME_RO}" "${IMG}" \
        bash -c "sha256sum /data/$(basename "$1") | awk '{print \$1}'"
}
container_signer() {
    ws_ctr run --rm -v "$(dirname "$1"):/apk${VOLUME_RO}" "${IMG}" \
        bash -c "apksigner verify --print-certs /apk/$(basename "$1") 2>/dev/null \
                 | grep 'Signer #1 certificate SHA-256' | awk '{print \$6}'" || echo "unknown"
}
container_aapt_version() {  # $1 APK, $2 field
    ws_ctr run --rm -v "$(dirname "$1"):/apk${VOLUME_RO}" -e "APK_NAME=$(basename "$1")" -e "FIELD=$2" "${IMG}" \
        bash -c 'aapt dump badging "/apk/${APK_NAME}" 2>/dev/null \
            | sed -n "s/.*${FIELD}='"'"'\([^'"'"']*\)'"'"'.*/\1/p" | head -n1' 2>/dev/null || true
}
canonicalize_split_apk_name() {
    local apk_name="$1"
    case "${apk_name}" in
        base.apk|base-master.apk|standalone.apk) echo "base.apk" ;;
        split_config.*.apk) echo "${apk_name}" ;;
        base-*.apk) echo "split_config.${apk_name#base-}" ;;
        *) echo "${apk_name}" ;;
    esac
}
resolve_built_split_apk() {
    local n f; n="$(basename "$1")"
    for f in "$2/${n}" "$2/$(canonicalize_split_apk_name "${n}")"; do
        [[ -f "${f}" ]] && { echo "${f}"; return 0; }
    done
    return 1
}
find_base_apk() {  # $1 = directory
    local f
    for f in "$1"/{base.apk,base-master.apk} "$1"/base*.apk; do
        [[ -f "${f}" ]] && { echo "${f}"; return; }
    done
}
dpi_value() {
    case "$1" in ldpi) echo 120 ;; mdpi) echo 160 ;; tvdpi) echo 213 ;; hdpi) echo 240 ;;
        xhdpi) echo 320 ;; xxhdpi) echo 480 ;; xxxhdpi) echo 640 ;; *) return 1 ;; esac
}
# $1 path, $2 density name: --arch, that density, sdk 36 and every language split given (else en).
create_device_spec() {
    local l locs="" dpi; dpi="$(dpi_value "$2")"
    for l in ${SPLIT_LANGS:-en}; do locs+="${locs:+, }\"${l}\""; done
    printf '{"supportedAbis": ["%s"], "screenDensity": %s, "sdkVersion": 36, "supportedLocales": [%s]}\n' \
        "${ARCH}" "${dpi}" "${locs}" > "$1"
    ws_info "Device spec $2: $(cat "$1")"
}
write_java_tools() {
    mkdir -p "${WORK_DIR}/tools"
    # SetSparse: copy the AAB entry by entry; only BundleConfig.pb changes.
    cat > "${WORK_DIR}/tools/SetSparse.java" <<'JEOF'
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
JEOF
    # ArscCheck: Play writes ResTable_typeSpec.typesCount (number of ResTable_type chunks that
    # follow); bundletool writes 0. Zero that field on both sides only where it equals the real
    # count, then compare every byte. Exit 0 only if nothing else differs.
    cat > "${WORK_DIR}/tools/ArscCheck.java" <<'JEOF'
import java.nio.*; import java.nio.file.*;
public class ArscCheck {
  static int fix(ByteBuffer d, int s, int n) { int tc = d.getShort(s + 10) & 0xffff;
    if (tc != 0 && tc != n) throw new IllegalStateException("typesCount " + tc + " != " + n + " type chunks");
    d.putShort(s + 10, (short) 0); return tc != 0 ? 1 : 0; }
  static int mask(ByteBuffer d) { int k = 0, p = d.getShort(2) & 0xffff;
    while (p < d.capacity()) { int t = d.getShort(p) & 0xffff, h = d.getShort(p + 2) & 0xffff, z = d.getInt(p + 4);
      if (t == 0x200) { int q = p + h, s = -1, n = 0;
        while (q < p + z) { int c = d.getShort(q) & 0xffff;
          if (c == 0x202) { if (s >= 0) k += fix(d, s, n); s = q; n = 0; } else if (c == 0x201 && s >= 0) n++;
          q += d.getInt(q + 4); }
        if (s >= 0) k += fix(d, s, n); }
      p += z; }
    return k; }
  public static void main(String[] a) throws Exception {
    ByteBuffer o = ByteBuffer.wrap(Files.readAllBytes(Paths.get(a[0]))).order(ByteOrder.LITTLE_ENDIAN);
    ByteBuffer b = ByteBuffer.wrap(Files.readAllBytes(Paths.get(a[1]))).order(ByteOrder.LITTLE_ENDIAN);
    int no, nb; try { no = mask(o); nb = mask(b); } catch (IllegalStateException e) { System.out.println(e.getMessage()); System.exit(3); return; }
    boolean same = o.equals(b);
    System.out.println(same ? "typesCount only: set in " + no + " official / " + nb + " built typeSpecs, each equal to its type-chunk count; all other bytes identical"
                            : "resources.arsc bytes differ beyond typesCount");
    System.exit(same ? 0 : 3); } }
JEOF
    # play_meta.awk: move the meta-data Google Play adds (exact names/values) out of the
    # OFFICIAL manifest dump into the -v out file, which the log prints.
    cat > "${WORK_DIR}/tools/play_meta.awk" <<'AEOF'
function ok(s) { return (s ~ /"com\.android\.stamp\.source"/ && s ~ /="https:\/\/play\.google\.com\/store"/) ||
  (s ~ /"com\.android\.stamp\.type"/ && s ~ /="STAMP_TYPE_DISTRIBUTION_APK"/) ||
  (s ~ /"com\.android\.vending\.derived\.apk\.id"/ && s ~ /=\(type 0x10\)0x[0-9a-f]+$/) }
function flush() { if (held) print buf; held = 0 }
/^ *E: meta-data/ { flush(); held = 1; buf = $0; n = 1; next }
held { buf = buf "\n" $0; if (++n == 3) { if (ok(buf)) { print buf > out; held = 0 } else flush() } next }
{ print }
END { flush() }
AEOF
}
# $1 AAB, $2 output dir: one bundletool run per density split given (xxhdpi if none); the
# splits land in $2/splits under Play names, first run wins for those all runs make.
extract_split_apks_from_aab() {
    local aab_rel="${1#"${WORK_DIR}/"}" out="$2" dpi f n r
    mkdir -p "${out}/splits"
    # Play serves SDK 32+ devices a sparse-encoded variant; bundletool makes it only when
    # BundleConfig says VARIANT_FOR_SDK_32, so set that on a COPY of the AAB.
    ws_info "Setting BundleConfig sparseEncoding=VARIANT_FOR_SDK_32 on a copy of the AAB (Play's SDK 32+ variant)..."
    write_java_tools
    ws_ctr run --rm ${CONTAINER_RUN_EXTRA} -v "${WORK_DIR}:/work${VOLUME_RW}" -w /work "${IMG}" \
        java -cp /usr/local/lib/bundletool.jar tools/SetSparse.java "${aab_rel}" built-sdk32.aab
    for dpi in ${SPLIT_DPIS:-xxhdpi}; do
        create_device_spec "${WORK_DIR}/device-spec-${dpi}.json" "${dpi}"
        r="${out#"${WORK_DIR}/"}/run-${dpi}"
        ws_info "Running bundletool ${BUNDLETOOL_VERSION} build-apks (${dpi})..."
        container_exec "set -euo pipefail
            java -jar /usr/local/lib/bundletool.jar build-apks --bundle=built-sdk32.aab --output='built-${dpi}.apks' \
                --device-spec='device-spec-${dpi}.json' --mode=default --overwrite 2>&1
            mkdir -p '${r}' && unzip -qq -o 'built-${dpi}.apks' -d '${r}' 2>&1
            chmod -R a+rwX '${r}' 2>/dev/null || true"
        for f in "${WORK_DIR}/${r}"/splits/base-*.apk; do  # bundletool names -> Play names
            [[ -f "${f}" ]] || continue
            n="$(canonicalize_split_apk_name "$(basename "${f}")")"
            [[ -e "${out}/splits/${n}" ]] && continue
            mv "${f}" "${out}/splits/${n}"
            ws_info "Built split: $(basename "${f}") -> ${n}"
        done
    done
}
unzip_apk_in_container() {
    local apk_path="$1"
    local out_dir="$2"
    local apk_rel out_rel
    apk_rel="${apk_path#"${WORK_DIR}/"}"
    out_rel="${out_dir#"${WORK_DIR}/"}"
    # unzip exit != 0 (even a warning) is no verdict (ERR trap)
    container_exec "mkdir -p '${out_rel}' && unzip -qq '${apk_rel}' -d '${out_rel}' && \
        { chmod -R a+rwX '${out_rel}' 2>/dev/null || true; }"
}
# 0 when a diff line is only signing: official-only stamp-cert-sha256, or official-only root
# META-INF/MANIFEST.MF, *.SF, *.RSA, *.DSA, *.EC. Anything else in META-INF counts.
sig_line() {
    local l="$1" o="$2" f re='^(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC))$'
    [[ "${l}" == "Only in ${o}: stamp-cert-sha256" ]] && return 0
    if [[ "${l}" == "Only in ${o}/META-INF: "* ]]; then
        [[ "${l#"Only in ${o}/META-INF: "}" =~ ${re} ]]; return; fi
    [[ "${l}" == "Only in ${o}: META-INF" ]] || return 1
    while IFS= read -r f; do [[ "${f}" =~ ${re} ]] || return 1
    done < <(cd "${WORK_DIR}/${o}/META-INF" && find . -mindepth 1 | sed 's|^\./||')
}
compare_apks() {  # $1 official APK, $2 built APK, $3 label
    local r="${WORK_DIR}/comparison" o="comparison/official_$3" b="comparison/built_$3" d l f n=0 t=0
    mkdir -p "${r}"; d="${r}/diff_$3.txt"
    ws_info "Comparing split: $3"
    unzip_apk_in_container "$1" "${WORK_DIR}/${o}"
    unzip_apk_in_container "$2" "${WORK_DIR}/${b}"
    container_exec "diff -r '${o}' '${b}' > 'comparison/diff_$3.txt' 2>&1 || [ \$? -eq 1 ]"  # diff error (2): no verdict
    chmod -R a+rwX "${r}" 2>/dev/null || true
    if [[ -s "${d}" ]]; then
        t="$(wc -l < "${d}")"
        while IFS= read -r l; do
            [[ "${l}" =~ ^(Only\ in|Files|Binary\ files|diff\ -r)\  ]] || continue
            sig_line "${l}" "${o}" && continue
            # decoded and judged below (decode_and_diff_binaries)
            [[ "${l}" =~ ^(Binary\ files|Files)\ ${o}/(AndroidManifest\.xml|resources\.arsc)\ and ]] && continue
            n=$(( n + 1 ))
        done < "${d}"
    fi
    TOTAL_DIFFS=$(( TOTAL_DIFFS + n ))
    ws_info "  $3: ${n} non-signing diff(s) (${t} total diff lines)"
    if [[ -s "${d}" ]]; then
        ws_info "  First 5 lines (full diff: ${d}):"
        head -5 "${d}" | sed 's/^/    /'
        [[ "${t}" -le 5 ]] || ws_info "    ... (${t} total lines — see ${d})"
    else ws_ok "  $3: no differences"; fi
    decode_and_diff_binaries "$1" "$2" "$3" "${d}"
    for f in "${r}/diff_manifest_$3.txt" "${r}/diff_resources_$3.txt"; do
        if [[ -s "${f}" ]] && ! grep -q "Decoded output identical" "${f}"; then TOTAL_DIFFS=$(( TOTAL_DIFFS + 1 )); fi
    done
}
decode_and_diff_binaries() {  # $1 official APK, $2 built APK, $3 label, $4 its diff file
    local r=comparison o="${1#"${WORK_DIR}/"}" b="${2#"${WORK_DIR}/"}" m=0 s=0 c="set -e" f a rc=0
    grep -q 'Binary files.*AndroidManifest\.xml.*differ' "$4" && m=1
    grep -q 'Binary files.*resources\.arsc.*differ' "$4" && s=1
    [[ "${m}${s}" != 00 ]] || return 0
    ws_info "  Decoding binary files for deeper diff ($3)..."
    # A failed or empty decode is no verdict, never "identical".
    [[ "${m}" -eq 0 ]] || c+="
        aapt dump xmltree '${o}' AndroidManifest.xml > /tmp/o_mf.txt
        aapt dump xmltree '${b}' AndroidManifest.xml > /tmp/b_mf.txt
        [ -s /tmp/o_mf.txt ] || exit 2; [ -s /tmp/b_mf.txt ] || exit 2
        : > '${r}/play_additions_$3.txt'
        awk -v out='${r}/play_additions_$3.txt' -f tools/play_meta.awk /tmp/o_mf.txt > /tmp/o_mf_f.txt
        diff /tmp/o_mf_f.txt /tmp/b_mf.txt > '${r}/diff_manifest_$3.txt' || [ \$? -eq 1 ]"
    [[ "${s}" -eq 0 ]] || c+="
        aapt dump resources '${o}' > /tmp/o_rs.txt
        aapt dump resources '${b}' > /tmp/b_rs.txt
        [ -s /tmp/o_rs.txt ] || exit 2; [ -s /tmp/b_rs.txt ] || exit 2
        diff /tmp/o_rs.txt /tmp/b_rs.txt > '${r}/diff_resources_$3.txt' || [ \$? -eq 1 ]"
    container_exec "${c}"
    r="${WORK_DIR}/comparison"
    chmod -R a+rwX "${r}" 2>/dev/null || true
    if [[ -s "${r}/play_additions_$3.txt" ]]; then
        ws_info "  Google Play manifest additions (official only), left out of the manifest diff:"
        grep -o 'android:name([^)]*)="[^"]*"' "${r}/play_additions_$3.txt" | sed 's/.*="\(.*\)"/    \1/'
    fi
    for f in "${r}/diff_manifest_$3.txt" "${r}/diff_resources_$3.txt"; do
        [[ ! -f "${f}" || -s "${f}" ]] || echo "# Decoded output identical apart from the Google Play additions listed in the log" > "${f}" 2>/dev/null || true
    done
    f="${r}/diff_resources_$3.txt"
    if [[ "${s}" -eq 1 ]] && grep -q "Decoded output identical" "${f}"; then
        # ArscCheck: 0 same but typesCount, 3 differs, else no verdict
        a="$(container_exec "java tools/ArscCheck.java 'comparison/official_$3/resources.arsc' 'comparison/built_$3/resources.arsc'" 2>&1)" || rc=$?
        case "${rc}" in
            0) ws_info "  resources.arsc: ${a}" ;;
            3) ws_warn "  resources.arsc: ${a}"; echo "# ${a}" > "${f}" ;;
            *) ws_no_verdict "ArscCheck failed (exit ${rc}) on $3: ${a:0:300}" ;;
        esac
    fi
    for f in "${r}/diff_manifest_$3.txt" "${r}/diff_resources_$3.txt"; do
        [[ -f "${f}" ]] || continue
        a="$(wc -l < "${f}")"
        ws_info "  $(basename "${f}" .txt) (${a} lines — full: ${f}):"
        head -5 "${f}" | sed 's/^/    /'
        [[ "${a}" -le 5 ]] || ws_info "    ... (${a} total lines)"
    done
}
print_split_comparison_block() {
    local r="${WORK_DIR}/comparison" d l n f side tag po pb ns shown more any=""
    echo "==== Split by Split Comparison ===="
    while IFS= read -r d; do
        n="$(basename "${d}" .txt)"; n="${n#diff_}"
        [[ "${n}" != manifest_* && "${n}" != resources_* ]] || continue
        po="comparison/official_${n}" pb="comparison/built_${n}" ns=false shown=0 more=0
        printf '\n  %s.apk | %s.apk\n  diffs:\n' "${n}" "${n}"
        [[ -s "${d}" ]] || { echo "    (none)"; continue; }
        while IFS= read -r l; do
            side=""
            if [[ "${l}" =~ ^diff\ -r\ ${po}/(.+)\ ${pb}/ ]]; then f="${BASH_REMATCH[1]}"
            elif [[ "${l}" =~ ^(Binary\ files|Files)\ ${po}/(.+)\ and\ ${pb}/.+\ differ$ ]]; then f="${BASH_REMATCH[2]}"
            elif [[ "${l}" =~ ^Only\ in\ (${po}|${pb})(/(.+))?:\ (.+)$ ]]; then
                f="${BASH_REMATCH[3]:+${BASH_REMATCH[3]}/}${BASH_REMATCH[4]}" side=" (built only)"
                [[ "${BASH_REMATCH[1]}" != "${po}" ]] || side=" (official only)"
            else continue; fi
            if sig_line "${l}" "${po}"; then tag=" [signing]"
            elif [[ "${f}" == AndroidManifest.xml ]]; then tag=" [decoded: see diff_manifest_${n}.txt]"
                ! grep -qs "Decoded output identical" "${r}/diff_manifest_${n}.txt" || tag=" [decoded: identical apart from Google Play additions]"
            elif [[ "${f}" == resources.arsc ]]; then tag=" [decoded: see diff_resources_${n}.txt]"
                ! grep -qs "Decoded output identical" "${r}/diff_resources_${n}.txt" || tag=" [decoded: identical; typesCount header only]"
            else tag=" *** NON-SIGNATURE ***" ns=true; fi
            if [[ "${shown}" -lt 5 ]]; then echo "    - ${f}${side}${tag}"; shown=$(( shown + 1 )); else more=$(( more + 1 )); fi
        done < "${d}"
        [[ "${more}" -eq 0 ]] || echo "    ... ${more} more (full list: ${d})"
        [[ "${ns}" == false ]] || { echo "  *** Split has non-signature differences"; any+=" ${n}"; }
    done < <(find "${r}" -maxdepth 1 -name "diff_*.txt" 2>/dev/null | sort)
    printf '\n  Analysis:\n'
    if [[ -n "${any}" ]]; then for n in ${any}; do echo "    ${n}: non-signature diffs → NOT REPRODUCIBLE"; done
    else echo "    All diffs are signing/Play Store artifacts → REPRODUCIBLE"; fi
    echo "===="
}
print_results_block() {
    local verdict="$1"
    local meta_apk="${OFFICIAL_BASE_APK:-${OFFICIAL_APK}}"
    local version_name version_code signer app_hash tag_info d
    version_name="$(container_aapt_version "${meta_apk}" "versionName" || true)"
    version_code="$(container_aapt_version "${meta_apk}" "versionCode" || true)"
    signer="$(container_signer "${OFFICIAL_APK}" || true)"
    app_hash="$(container_sha256 "${OFFICIAL_APK}" || true)"
    tag_info="  (tag verification not available)"
    [[ ! -s "${WORK_DIR}/built-output/tag_verify.txt" ]] || tag_info="$(awk "${MASK_AWK}" "${WORK_DIR}/built-output/tag_verify.txt")"
    d="$(print_split_comparison_block)"$'\n\n'"Revision, tag (and its signature):"$'\n'"${tag_info}"
    echo ""
    ws_results_block "${APP_ID}" "${signer:-unknown}" "${version_name:-${VERSION}}" "${version_code:-unknown}" \
        "${verdict}" "${app_hash:-unknown}" "${COMMIT:-unknown}" "${d}"
    echo ""
    echo "Hash legend: appHash = SHA-256 of the official $(basename "${OFFICIAL_APK}") as supplied (publish this one)."
    [[ -z "$BUILD_LOCK_FILE" ]] || echo "build-lock.json (attach as output file): ${BUILD_LOCK_FILE}"
    if [[ "${should_cleanup}" != "true" ]]; then
        echo "Work directory: ${WORK_DIR}"
        echo "Diff files:     ${WORK_DIR}/comparison/"
    fi
}
usage() {
    cat <<EOF
Usage: ${SCRIPT_NAME} --binary <split dir|.zip of splits|split APK|GitHub APK> (alias --apk) [--version V]
  [--arch arm64-v8a] [--type (unused)] [--cleanup]
  Env GITHUB_TOKEN (read:packages), required; never pass it as an argument (ps would show it).
Exit: 0 reproducible, 1 not_reproducible/ftbfs/no verdict, 2 invalid input
EOF
}
parse_arguments() {
    while [[ "$#" -gt 0 ]]; do
        case "$1" in
            --version)        ws_require_value "$1" "${2:-}"; VERSION="${2#v}"; shift 2 ;;
            --apk|--binary)   ws_require_value "$1" "${2:-}"; APK_INPUT="$2"; shift 2 ;;
            --arch)           ws_require_value "$1" "${2:-}"; ARCH="$2"; shift 2 ;;
            --type)           ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;  # unused for Bitkit
            --cleanup)        should_cleanup=true; shift ;;
            --script-version) echo "${SCRIPT_NAME} ${SCRIPT_VERSION}"; exit 0 ;;
            --help|-h)        usage; exit 0 ;;
            *)                ws_unknown_arg "$1" "${2:-}"; shift "$WS_SHIFT" ;;
        esac
    done
    github_token="${GITHUB_TOKEN:-}"
    [[ -n "${APK_INPUT}" ]] || ws_invalid "--binary <split dir|split APK|.zip|GitHub APK> is required."
    APK_INPUT="$(realpath -e -- "${APK_INPUT}" 2>/dev/null)" || ws_invalid "--binary path not found."
    if [[ -d "${APK_INPUT}" ]]; then
        INPUT_IS_DIR=true
        ws_info "--binary is a directory; all *.apk files will be compared."
    elif [[ "${APK_INPUT,,}" == *.zip ]]; then
        INPUT_IS_ZIP=true
        ws_info "--binary is a zip; its APKs are extracted in a container."
    elif [[ "${APK_INPUT}" != *.apk ]]; then
        ws_invalid "--binary must be a directory of split APKs, a .zip of them, or one .apk file: ${APK_INPUT}"
    fi
    ARCH_SET="${ARCH}" ARCH="${ARCH:-arm64-v8a}"
    case "${ARCH}" in
        arm64-v8a|armeabi-v7a|x86_64) ;;
        *) ws_invalid "Unsupported --arch '${ARCH}'" ;;
    esac
    [[ -z "${VERSION}" || "${VERSION}" =~ ^[0-9][0-9A-Za-z._-]*$ ]] || ws_invalid "Unsafe version string: ${VERSION}"
    [[ -n "${github_token}" ]] || ws_invalid "GitHub token required: the com.synonym:* AARs are on GitHub Packages, which needs a PAT with read:packages even for public packages. Set GITHUB_TOKEN."
    export GITHUB_TOKEN="${github_token}"  # podman gets it by name (-e GITHUB_TOKEN), never by value
    ws_info "Arch: ${ARCH}"
    ws_info "APK input: ${APK_INPUT}"
}
build_image() {
    ws_section "BUILD IMAGE (per-run ${IMG}, removed at exit)"
    ws_info "JDK 17 Zulu, SDK 36, NDK ${NDK_VERSION}, bundletool ${BUNDLETOOL_VERSION}; 10-20 min."
    local dockerfile_path="${WORK_DIR}/Dockerfile.build"
    cat > "${dockerfile_path}" <<DOCKERFILE_END
FROM ${BASE_IMG}
ENV DEBIAN_FRONTEND=noninteractive
ENV ANDROID_HOME=/opt/android-sdk
ENV ANDROID_SDK_ROOT=/opt/android-sdk
ENV JAVA_HOME=/usr/lib/jvm/zulu17-ca-amd64
RUN apt-get update -q && \\
    apt-get install -y --no-install-recommends \\
        ca-certificates curl wget git unzip gnupg lsb-release apt-transport-https \\
    && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL https://repos.azul.com/azul-repo.key | gpg --dearmor \\
        -o /usr/share/keyrings/azul.gpg && \\
    echo "deb [signed-by=/usr/share/keyrings/azul.gpg] https://repos.azul.com/zulu/deb stable main" \\
        > /etc/apt/sources.list.d/zulu.list && \\
    apt-get update -q && \\
    apt-get install -y --no-install-recommends zulu17-ca-jdk && \\
    rm -rf /var/lib/apt/lists/*
RUN mkdir -p "\${ANDROID_HOME}" /root/.android && \\
    touch /root/.android/repositories.cfg && \\
    curl -fsSL "https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip" -o /tmp/sdk.zip && \\
    echo "${CMDLINE_SHA256}  /tmp/sdk.zip" | sha256sum -c - && \\
    unzip -q /tmp/sdk.zip -d "\${ANDROID_HOME}" && \\
    rm -f /tmp/sdk.zip
ENV PATH="/opt/android-sdk/cmdline-tools/bin:/opt/android-sdk/platform-tools:/opt/android-sdk/build-tools/35.0.0:/opt/android-sdk/build-tools/36.0.0:/usr/lib/jvm/zulu17-ca-amd64/bin:\${PATH}"
RUN yes | "\${ANDROID_HOME}/cmdline-tools/bin/sdkmanager" --sdk_root="\${ANDROID_HOME}" --licenses && \\
    "\${ANDROID_HOME}/cmdline-tools/bin/sdkmanager" --sdk_root="\${ANDROID_HOME}" \\
        "platform-tools" "platforms;android-36" "build-tools;35.0.0" "build-tools;36.0.0" "ndk;${NDK_VERSION}" && \\
    chmod -R a+rwX "\${ANDROID_HOME}"
RUN curl -fL "https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar" \\
        -o /usr/local/lib/bundletool.jar && \\
    echo "${BUNDLETOOL_SHA256}  /usr/local/lib/bundletool.jar" | sha256sum -c - && chmod 0644 /usr/local/lib/bundletool.jar
CMD ["bash"]
DOCKERFILE_END
    ws_track_image "${IMG}"
    local bargs=(-f "${dockerfile_path}" -t "${IMG}")
    [[ "${WS_ENGINE}" != podman ]] || bargs=(--format docker "${bargs[@]}")
    ws_ctr build "${bargs[@]}" "${WORK_DIR}" || ws_no_verdict "Build image failed (network, apt or registry?); see the output above."
    ws_ok "Build image ${IMG} ready."
}
resolve_git_tag() {  # the tag at the official revision (v3.2.0 was rc1, Play shipped rc4)
    local v="$1" t r
    ws_info "Resolving git tag for version ${v}..."
    t="$(ws_ctr run --rm "${IMG}" git ls-remote --tags "${REPO_URL}" "v${v}*" "${v}*" 2>/dev/null)" || return 1
    r="$(container_exec "unzip -p '${OFFICIAL_BASE_APK#"${WORK_DIR}/"}' META-INF/version-control-info.textproto" 2>/dev/null | sed -n 's/^ *revision: "\([0-9a-f]\{40\}\)"$/\1/p')" || true
    [[ -n "${r}" ]] || ws_no_verdict "No revision in the official base.apk."
    GIT_TAG="$(awk -v r="${r}" '$1==r{sub("refs/tags/","",$2);sub(/\^\{\}$/,"",$2);print $2;exit}' <<<"${t}")"
    [[ -n "${GIT_TAG}" ]] || ws_no_verdict "No tag v${v}* or ${v}* at the official revision ${r}."
}
prepare() {
    ws_section "PREPARE"
    local src pkg abi n f apk can copy_count=0 off="${WORK_DIR}/official-split-apks"
    mkdir -p "${off}" "${WORK_DIR}/built-output" "${WORK_DIR}/tools"
    chmod 777 "${WORK_DIR}/built-output"
    cat > "${WORK_DIR}/tools/check_splits.sh" <<'SEOF'
set -eu
d="$1" app="$2" abi="$3" want=""
for a in "$d"/*.apk; do
  l="$(aapt dump badging "$a" | head -n1)"
  p="$(printf '%s' "$l" | sed -n "s/.* name='\([^']*\)'.*/\1/p")"
  c="$(printf '%s' "$l" | sed -n "s/.* versionCode='\([^']*\)'.*/\1/p")"
  [ "$p" = "$app" ] && [ -n "$c" ] || { echo "${a##*/}: package '$p' versionCode '$c'"; exit 3; }
  [ -n "$want" ] || want="$c"
  [ "$c" = "$want" ] || { echo "${a##*/}: versionCode $c, others $want"; exit 3; }
  for x in $(unzip -Z1 "$a" 'lib/*' 2>/dev/null | cut -d/ -f2 | sort -u); do
    [ "$x" = "$abi" ] || [ "$abi" = universal ] || { echo "${a##*/}: native code for $x, not $abi"; exit 3; }
  done
done
SEOF
    src="${APK_INPUT}"
    if [[ "${INPUT_IS_ZIP}" == "true" ]]; then
        cp "${APK_INPUT}" "${WORK_DIR}/input.zip"
        container_exec "mkdir -p zip-extracted && unzip -qq input.zip -d zip-extracted"
        src="${WORK_DIR}/zip-extracted"
    fi
    # Stage copies first: every probe reads these, never the caller's files.
    while IFS= read -r apk; do
        can="$(canonicalize_split_apk_name "$(basename "${apk}")")"
        [[ "${can}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*\.apk$ ]] || ws_invalid "Unsafe APK file name: ${can}"
        [[ ! -e "${off}/${can}" ]] || ws_invalid "Two input APKs map to ${can}; give one split set."
        cp "${apk}" "${off}/${can}"
        ws_info "  Copied: $(basename "${apk}") -> ${can}"
        copy_count=$(( copy_count + 1 ))
    done < <(if [[ "${INPUT_IS_ZIP}" == "true" ]]; then find "${src}" -name "*.apk"
             elif [[ "${INPUT_IS_DIR}" == "true" ]]; then find "${src}" -maxdepth 1 -name "*.apk"; else echo "${src}"; fi)
    [[ "${copy_count}" -gt 0 ]] || ws_invalid "No *.apk in ${APK_INPUT}."
    if [[ "${INPUT_IS_DIR}" == "true" || "${INPUT_IS_ZIP}" == "true" ]]; then
        OFFICIAL_APK="${off}/base.apk"
        [[ -f "${OFFICIAL_APK}" ]] || ws_invalid "No base.apk among the splits in ${APK_INPUT}."
        OFFICIAL_BASE_APK="${OFFICIAL_APK}"
    else
        OFFICIAL_APK="${off}/$(canonicalize_split_apk_name "$(basename "${APK_INPUT}")")"
        OFFICIAL_BASE_APK="${OFFICIAL_APK}"
        if [[ ! "${OFFICIAL_APK##*/}" =~ ^(base|split_config\..+)\.apk$ ]]; then  # GitHub APK: native code inside
            abi="$(container_exec "unzip -Z1 '${OFFICIAL_APK#"${WORK_DIR}/"}' 'lib/*' | cut -d/ -f2 | sort -u" 2>/dev/null)" || true
            n="$(printf '%s\n' "${abi}" | grep -c . || true)"
            [[ "${n}" -gt 0 ]] || ws_invalid "${OFFICIAL_APK##*/} is no Play split and holds no native code: no Bitkit APK."
            GH=universal; [[ "${n}" -gt 1 ]] || GH="${abi}"
            [[ -n "${ARCH_SET}" || "${GH}" == universal ]] || ARCH="${GH}"
            [[ "${GH}" == universal || "${GH}" == "${ARCH}" ]] || ws_invalid "GitHub APK is ${GH}, --arch ${ARCH}."
            ws_info "GitHub APK (${GH}): assembleMainnetRelease."
        fi
        f="$(find_base_apk "$(dirname "${APK_INPUT}")" || true)"
        if [[ -n "${f}" && -z "${GH}" && "${OFFICIAL_APK##*/}" != base.apk ]]; then
            cp "${f}" "${WORK_DIR}/metadata-base.apk"
            OFFICIAL_BASE_APK="${WORK_DIR}/metadata-base.apk"
        fi
    fi
    [[ -n "${GH}" ]] && abi="" || abi="$(find "${off}" -name 'split_config.*.apk' -printf '%f\n' \
        | sed -n 's/^split_config\.\(arm64_v8a\|armeabi_v7a\|x86_64\|x86\)\.apk$/\1/p')"
    n="$(printf '%s\n' "${abi}" | grep -c . || true)"
    [[ "${n}" -le 1 ]] || ws_invalid "Several ABI splits (${abi//$'\n'/ }); give one split set."
    pkg="$(container_aapt_version "${OFFICIAL_BASE_APK}" "package: name" || true)"
    if [[ "${pkg}" != "${APP_ID}" || ( -n "${abi}" && "${abi}" != "${ARCH//-/_}" ) ]]; then
        ws_invalid "Input is package '${pkg:-unknown}' ABI '${abi:-none}'; expected ${APP_ID} ${ARCH}"
    fi
    # Every staged split: same package and versionCode as the others, native code only for --arch.
    local sc_out sc_rc=0
    sc_out="$(container_exec "bash tools/check_splits.sh official-split-apks '${APP_ID}' '${GH:-${ARCH}}'" 2>&1)" || sc_rc=$?
    [[ "${sc_rc}" -ne 3 ]] || ws_invalid "Split set mismatch: ${sc_out}"
    [[ "${sc_rc}" -eq 0 ]] || ws_no_verdict "Split check failed (exit ${sc_rc}): ${sc_out:0:300}"
    if [[ -z "${VERSION}" ]]; then
        VERSION="$(container_aapt_version "${OFFICIAL_BASE_APK}" "versionName" || true)"
        [[ "${VERSION}" =~ ^[0-9][0-9A-Za-z._-]*$ ]] || ws_invalid "Could not read a valid versionName from the base APK; pass --version."
        ws_info "Version detected: ${VERSION}"
        # Rename this run's workspace: exclusive mkdir, then replace that empty dir.
        f="${WS_CALLER_DIR}/bitkit_verification_$(ws_sanitize "${VERSION}")_$(ws_sanitize "${ARCH}")_${WS_RUN_ID}"
        mkdir "${f}" && mv -T "${WORK_DIR}" "${f}" || ws_no_verdict "Cannot rename ${WORK_DIR} to ${f}."
        OFFICIAL_APK="${f}${OFFICIAL_APK#"${WORK_DIR}"}" OFFICIAL_BASE_APK="${f}${OFFICIAL_BASE_APK#"${WORK_DIR}"}"
        WS_WORKDIR="${f}" WORK_DIR="${f}"
        ws_info "Work directory: ${WORK_DIR}"
    fi
    # Build every split given: each language and density split goes into a device spec.
    for f in "${WORK_DIR}"/official-split-apks/split_config.*.apk; do
        [[ -f "${f}" ]] || continue
        n="${f##*/split_config.}"; n="${n%.apk}"
        if [[ "${n}" =~ ^(arm64_v8a|armeabi_v7a|x86_64|x86)$ ]]; then :
        elif dpi_value "${n}" >/dev/null; then SPLIT_DPIS+=" ${n}"
        elif [[ "${n}" =~ ^[a-z]{2,3}$ ]]; then SPLIT_LANGS+=" ${n}"
        else ws_warn "split_config.${n}.apk: unknown split kind; a difference unless bundletool makes it."; fi
    done
    ws_ok "Package ${pkg}, ABI split ${abi:-none} (--arch ${ARCH}), version ${VERSION}"
    ws_info "Splits to build: languages${SPLIT_LANGS:- en (none given)}; densities${SPLIT_DPIS:- xxhdpi (none given)}"
}
# BREEZ_API_KEY: Bitkit's CI sets it from a secret; the value is public in every release APK. From 3.2.1 R8
# inlines BuildConfig, so take it from the dex string pool: the base64 X.509 cert whose DER length matches its
# header and whose issuer names Breez. Two or more: no verdict; none: only for tags whose Gradle files lack the key.
breez_key() {
    cat > "${WORK_DIR}/tools/breez.sh" <<'BEOF'
d=$(mktemp -d); unzip -qq "$1" 'classes*.dex' -d "$d" || exit 1
grep -ahoE 'MII[A-Za-z0-9+/=]{100,}' "$d"/classes*.dex | sort -u | while read -r s; do
  set -- $(printf %s "$s" | base64 -d 2>/dev/null | od -An -tu1 -N4)
  [ "$1" = 48 ] && [ "$2" = 130 ] && [ $(($3 * 256 + $4 + 4)) = "$(printf %s "$s" | base64 -d 2>/dev/null | wc -c)" ] &&
    printf %s "$s" | base64 -d | grep -aq Breez && echo "$s"; done; true
BEOF
    BREEZ_API_KEY="$(container_exec "bash tools/breez.sh '${OFFICIAL_BASE_APK#"${WORK_DIR}/"}'")" || ws_no_verdict "Reading BREEZ_API_KEY from the official APK failed."
    [[ "${BREEZ_API_KEY}" =~ ^[A-Za-z0-9+/=]*$ ]] || ws_no_verdict "More than one Breez certificate (BREEZ_API_KEY) in the official APK's dex."
    export BREEZ_API_KEY
    ws_info "BREEZ_API_KEY from the official APK: ${#BREEZ_API_KEY} characters, sha256 $(printf '%s' "${BREEZ_API_KEY}" | sha256sum | cut -c1-16)"
}
build() {
    ws_section "BUILD"
    local task=bundleMainnetRelease; [[ -z "${GH}" ]] || task=assembleMainnetRelease
    resolve_git_tag "${VERSION}" || ws_no_verdict "No tag v${VERSION} or ${VERSION} in ${REPO_URL} (or no network)."
    ws_info "Git tag: ${GIT_TAG}"
    breez_key
    ws_info "Build: ${task} --no-build-cache --no-configuration-cache; GITHUB_TOKEN passed by name, output masked."
    ws_info "Cloning + building in container. Typically 30-60 minutes."
    local rc=0 n="bitkit-${WS_RUN_ID}-build"
    ws_track_container "${n}"
    # Wrapper: exit 90 if the mask or log failed, else the container's exit code.
    bash -c 'l="$1" m="$2"; shift 2; "$@" < /dev/null 2>&1 | awk "$m" | tee "$l"; s=("${PIPESTATUS[@]}"); [[ ${s[1]} == 0 && ${s[2]} == 0 ]] || exit 90; exit "${s[0]}"' \
        _ "${WORK_DIR}/build.log" "${MASK_AWK}" "${CTR[@]}" run --rm --name "${n}" \
        ${CONTAINER_RUN_EXTRA} \
        -v "${WORK_DIR}/built-output:/workspace${VOLUME_RW}" \
        -e "HOME=/workspace" \
        -e "GRADLE_USER_HOME=/workspace/.gradle" \
        -e "ANDROID_HOME=/opt/android-sdk" \
        -e "ANDROID_SDK_ROOT=/opt/android-sdk" \
        -e "JAVA_HOME=/usr/lib/jvm/zulu17-ca-amd64" \
        -e "GITHUB_ACTOR=walletscrutiny" \
        -e "NDK_VERSION=${NDK_VERSION}" \
        -e GITHUB_TOKEN -e BREEZ_API_KEY \
        "${IMG}" \
        bash -c "set -euo pipefail
            echo '[INFO] Cloning ${REPO_URL} at tag ${GIT_TAG}...'
            git clone --branch '${GIT_TAG}' '${REPO_URL}' /workspace/app
            echo '[INFO] Clone complete.'
            cd /workspace/app
            [ -n \"\${BREEZ_API_KEY}\" ] || ! git grep -q BREEZ_API_KEY -- '*.kts' || { echo '[ERROR] This tag builds with BREEZ_API_KEY; the official APK holds none.'; exit 91; }
            git rev-parse HEAD > /workspace/commit.txt
            echo '[INFO] Commit: '\$(cat /workspace/commit.txt)
            tag_type=\$(git cat-file -t 'refs/tags/${GIT_TAG}' 2>/dev/null || echo 'missing')
            printf 'TAG_TYPE=%s\n' \"\${tag_type}\" > /workspace/tag_verify.txt
            if [ \"\${tag_type}\" = 'tag' ]; then
                echo '[INFO] Annotated tag detected; attempting GPG verify...'
                git tag -v '${GIT_TAG}' >> /workspace/tag_verify.txt 2>&1 || \
                    printf 'GPG verify skipped (no public key in container)\n' >> /workspace/tag_verify.txt
            elif [ \"\${tag_type}\" = 'commit' ]; then
                printf 'LIGHTWEIGHT_TAG (no GPG object attached)\n' >> /workspace/tag_verify.txt
            else
                printf 'NO_TAG_OBJECT found\n' >> /workspace/tag_verify.txt
            fi
            mkdir -p /workspace/app/app/src/mainnetRelease
            cat > /workspace/app/app/src/mainnetRelease/google-services.json <<'GSEOF'
{\"project_info\": {\"project_number\": \"783092706332\",\"project_id\": \"bitkit-prod\",\"storage_bucket\": \"bitkit-prod.firebasestorage.app\"},\"client\": [{\"client_info\": {\"mobilesdk_app_id\": \"1:783092706332:android:1bc9125e3a0db5d3b703d9\",\"android_client_info\": {\"package_name\": \"to.bitkit\"}},\"api_key\": [{\"current_key\": \"AIzaSyDIdnCadyHRiBAwYaJHTcXh5gaK0kJbKLc\"}],\"services\": {\"appinvite_service\": {\"other_platform_oauth_client\": []}}}],\"configuration_version\": \"1\"}
GSEOF
            echo '[INFO] google-services.json written for mainnetRelease flavor.'
            keytool -genkeypair -keystore /workspace/debug.keystore -storepass android -alias androiddebugkey \
                -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=Debug,O=Debug,C=US' -noprompt 2>/dev/null
            echo '[INFO] Debug keystore generated at /workspace/debug.keystore.'
            echo '[INFO] Running ${task}...'
            ./gradlew ${task} --no-build-cache --no-configuration-cache --gradle-user-home /workspace/.gradle \
                -Pandroid.injected.signing.store.file=/workspace/debug.keystore -Pandroid.injected.signing.store.password=android \
                -Pandroid.injected.signing.key.alias=androiddebugkey -Pandroid.injected.signing.key.password=android 2>&1
            echo '[INFO] Build complete.'
            chmod -R a+rwX /workspace 2>/dev/null || true
        " || rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        # 90 log, 128 clone, 125+ runtime/kill: no verdict. Only exit 1 is classified.
        [[ "${rc}" -eq 1 ]] || ws_no_verdict "Build container exited ${rc} (clone, runtime, log or kill). Log: ${WORK_DIR}/build.log"
        local kind; kind="$(ws_gradle_failure_kind "${WORK_DIR}/build.log")"
        [[ "${kind}" == source ]] || ws_no_verdict "Build stopped (exit ${rc}, ${kind}); not a source error. Log: ${WORK_DIR}/build.log"
        ws_error "Gradle reports a source error at ${GIT_TAG} (exit ${rc})."
        ws_write_yaml ftbfs "Bitkit ${VERSION}: ${task} failed at tag ${GIT_TAG} with a compiler or resource error; log: build.log in the workspace."
        exit 1
    fi
    COMMIT="$(cat "${WORK_DIR}/built-output/commit.txt" 2>/dev/null || true)"
    [[ "${COMMIT}" =~ ^[0-9a-f]{40}$ ]] || ws_no_verdict "Could not read the commit of ${GIT_TAG}."
    chmod -R a+rwX "${WORK_DIR}/built-output" 2>/dev/null || true
    local aabs=() o="${WORK_DIR}/built-output/app/app/build/outputs"
    if [[ -n "${GH}" ]]; then mapfile -t aabs < <(find "${o}/bitkit/mainnetRelease" -name "bitkit-mainnet-release-*-${GH}.apk" 2>/dev/null)
    else mapfile -t aabs < <(find "${o}/bundle" -name "*.aab" 2>/dev/null); fi
    [[ "${#aabs[@]}" -eq 1 ]] || ws_no_verdict "Expected one ${GH:-AAB} output under ${o}, found ${#aabs[@]}."
    BUILT_AAB="${aabs[0]}"
    ws_ok "Built: ${BUILT_AAB}"
}
build_lock() {
    ws_section "BUILD RECORD (ws-buildlock, verdict unaffected)"
    local bl_rc=0 bl_n=0 bl_t=0
    bl() { ws_ctr run --rm ${CONTAINER_RUN_EXTRA} -e HOME=/tmp -v "${WORK_DIR}:/w${VOLUME_RW}" -w /w "${IMG}" "$@"; }
    if bl curl -fsSL --max-time 60 -o /w/ws-buildlock.sh "https://gitlab.com/walletscrutiny/walletScrutinyCom/-/raw/${BUILDLOCK_REV}/scripts/rb/ws-buildlock.sh" \
       && [[ "$(ws_sha256 "${WORK_DIR}/ws-buildlock.sh")" == "${BUILDLOCK_SHA256}" ]]; then
        # Staged first: ABS uploads any build-lock/build-lock.json in its build dir.
        bl bash /w/ws-buildlock.sh --out /w/bl-staging --gradle-home /w/built-output/.gradle --src /w/built-output/app \
            --app-id "${APP_ID}" --version "${VERSION}" --platform android --commit "${COMMIT}" > "${WORK_DIR}/build-lock.log" 2>&1 || bl_rc=$?
        local s="${WORK_DIR}/bl-staging/build-lock.json"
        bl_n="$(grep -o '"ecosystem": *"gradle"' "${s}" 2>/dev/null | wc -l || true)"
        # Offered only if a regular file, no symlinks, and the token scan finds nothing (grep 1).
        if [[ -f "${s}" && ! -L "${s}" && -z "$(find "${WORK_DIR}/bl-staging" -type l)" ]]; then
            grep_tok "${s}" "${WORK_DIR}/bl-staging" >/dev/null || bl_t=$?
        fi
        if [[ "${bl_rc}" -eq 0 && "${bl_n:-0}" -gt 0 && "${bl_t}" -eq 1 ]] && mv -T "${WORK_DIR}/bl-staging" "${WORK_DIR}/build-lock"; then
            BUILD_LOCK_FILE="${WORK_DIR}/build-lock/build-lock.json"
            ws_ok "build-lock.json: ${BUILD_LOCK_FILE} (${bl_n} Gradle artifacts, sha256 $(ws_sha256 "${BUILD_LOCK_FILE}"))"
        else
            ws_warn "No usable build-lock.json (exit ${bl_rc}, ${bl_n:-0} Gradle artifacts, token scan ${bl_t}; see ${WORK_DIR}/build-lock.log)."
        fi
    else
        ws_warn "build-lock skipped: no ws-buildlock.sh with the expected sha256."
    fi
    rm -rf -- "${WORK_DIR}/bl-staging"
}
extract_and_compare() {
    ws_section "EXTRACT AND COMPARE"
    TOTAL_DIFFS=0
    if [[ -n "${GH}" ]]; then
        ws_info "Official ${OFFICIAL_APK##*/} <-> built ${BUILT_AAB##*/}"
        write_java_tools
        compare_apks "${OFFICIAL_APK}" "${BUILT_AAB}" "github_${GH}"
        ws_info "Total non-signing diffs: ${TOTAL_DIFFS}"
        return
    fi
    local built_splits_dir="${WORK_DIR}/built-split-apks"
    extract_split_apks_from_aab "${BUILT_AAB}" "${built_splits_dir}"
    local official_splits_dir="${WORK_DIR}/official-split-apks"
    local compared=0
    while IFS= read -r official_apk; do
        [[ -f "${official_apk}" ]] || continue
        local split_name split_label built_split
        split_name="$(basename "${official_apk}")"
        split_label="${split_name%.apk}"
        if built_split="$(resolve_built_split_apk "${official_apk}" "${built_splits_dir}/splits")"; then
            ws_info "Official ${split_name} <-> built $(basename "${built_split}")"
            compare_apks "${official_apk}" "${built_split}" "${split_label}"
            compared=$(( compared + 1 ))
        else
            ws_warn "No built split for ${split_name}: counted as a difference"
            ws_info "  Built splits:"
            find "${built_splits_dir}" -name "*.apk" 2>/dev/null \
                | while IFS= read -r f; do echo "    $(basename "${f}")"; done
            TOTAL_DIFFS=$(( TOTAL_DIFFS + 1 ))
        fi
    done < <(find "${official_splits_dir}" -name "*.apk" 2>/dev/null | sort)
    [[ "${compared}" -gt 0 ]] || ws_no_verdict "No official splits were compared. Check official-split-apks directory."
    ws_info "Total splits compared: ${compared}"
    ws_info "Total non-signing diffs (across all splits): ${TOTAL_DIFFS}"
}
result() {
    ws_section "RESULT"
    local verdict
    if [[ "${TOTAL_DIFFS}" -eq 0 ]]; then
        verdict="reproducible"
        ws_ok "VERDICT: REPRODUCIBLE"
    else
        verdict="not_reproducible"
        ws_warn "VERDICT: NOT REPRODUCIBLE (${TOTAL_DIFFS} non-signing difference(s))"
    fi
    print_results_block "${verdict}"
    local ch="Play split set: bundleMainnetRelease, bundletool ${BUNDLETOOL_VERSION}, device-spec ${ARCH}, sdkVersion=36,
densities${SPLIT_DPIS:- xxhdpi}, locales${SPLIT_LANGS:- en}; splits from a copy of the AAB with BundleConfig
sparseEncoding=VARIANT_FOR_SDK_32 (Play's SDK 32+ variant)."
    [[ -z "${GH}" ]] || ch="GitHub APK (${GH}): assembleMainnetRelease, compared with the built ${GH} APK."
    ws_write_yaml "${verdict}" "${ch}
JDK 17 Zulu, AGP 9.3.0, NDK ${NDK_VERSION}. Tag ${GIT_TAG}, commit ${COMMIT}.
Bitkit's CI injects two values from secrets: google-services.json (its public values, fixed in this script) and
BREEZ_API_KEY (read from the official APK's dex string pool, ${#BREEZ_API_KEY} chars).
Not rebuilt from source (C11): the bitkit-core, ldk-node, vss-rust-client-ffi and paykit AARs from GitHub
Packages, app/libs/btleplug.aar, app/libs/jni-utils.jar; they are checked only as part of the APK.
Accepted: root META-INF signing files, stamp-cert-sha256, Play manifest meta-data (stamp.source, stamp.type,
vending.derived.apk.id), resources.arsc typeSpec typesCount equal to its type-chunk count."
    if [[ "${should_cleanup}" == "true" ]]; then
        ws_info "Cleaning up ${WORK_DIR}..."
        rm -rf "${WORK_DIR}"
    fi
    [[ "${verdict}" == "reproducible" ]] && exit 0
    exit 1
}
main() {
    parse_arguments "$@"
    ws_results_init
    ws_engine
    CTR=(docker); [[ "${WS_ENGINE}" != podman ]] || CTR=(podman --cgroup-manager=cgroupfs)
    CONTAINER_RUN_EXTRA="$(ws_user_flags)"
    if [[ "${WS_ENGINE}" == podman ]]; then VOLUME_RO=":ro,Z" VOLUME_RW=":Z"; fi
    ws_workspace bitkit "${VERSION:-provided}" "${ARCH}"
    WORK_DIR="${WS_WORKDIR}"
    build_image
    prepare
    build
    build_lock
    extract_and_compare
    result
}
main "$@"
