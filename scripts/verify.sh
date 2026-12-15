#!/usr/bin/env bash
# Verify a packaged EpieiKeia216 toolchain without a kernel checkout.
#
# Usage:  bash scripts/verify.sh [toolchain-dir]
#         (default: the directory containing this script's parent)
#
# Checks the release contract:
#   - banner: EpieiKeia216 + the pinned llvm-project commit
#   - backends: aarch64 and arm (arm is required for vdso32)
#   - smoke compile for aarch64-linux-gnu and arm-linux-gnueabi
#   - every required tool runs as an x86_64 host tool
set -uo pipefail

TC="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
BIN="$TC/bin"
SHA="${KTX_LLVM_SHA:-bb87bbedb513c7cc9f3a8c058adc00154181cca1}"
fail=0

ok()   { printf '  ok   %s\n' "$*"; }
bad()  { printf '  FAIL %s\n' "$*"; fail=1; }
info() { printf '\n==> %s\n' "$*"; }

[[ -x "$BIN/clang" ]] || { echo "no clang in $BIN" >&2; exit 1; }

info "banner"
banner=$("$BIN/clang" --version | head -1)
echo "  $banner"
case "$banner" in
  *"EpieiKeia216 clang version"*) ok "vendor string" ;;
  *) bad "vendor string" ;;
esac
case "$banner" in
  *"$SHA"*) ok "llvm commit $SHA" ;;
  *) bad "llvm commit (expected $SHA)" ;;
esac

info "targets"
targets=$("$BIN/clang" -print-targets 2>/dev/null)
grep -q '^ *aarch64 ' <<<"$targets" && ok "aarch64" || bad "aarch64 backend"
grep -q '^ *arm ' <<<"$targets" && ok "arm (vdso32)" || bad "arm backend"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/smoke.c" <<'EOF'
int smoke(int x) { return x * 3 + 1; }
EOF

info "smoke compiles"
if "$BIN/clang" --target=aarch64-linux-gnu -c "$tmp/smoke.c" -o "$tmp/a64.o" 2>"$tmp/a64.err"; then
  ok "aarch64-linux-gnu"
else
  bad "aarch64-linux-gnu: $(head -1 "$tmp/a64.err")"
fi
if "$BIN/clang" --target=arm-linux-gnueabi -c "$tmp/smoke.c" -o "$tmp/arm.o" 2>"$tmp/arm.err"; then
  ok "arm-linux-gnueabi"
else
  bad "arm-linux-gnueabi: $(head -1 "$tmp/arm.err")"
fi

info "host tools (x86_64)"
for t in clang clang++ clang-cpp ld.lld lld llvm-ar llvm-nm llvm-objcopy \
         llvm-objdump llvm-readelf llvm-readobj llvm-size llvm-strip; do
  if [[ ! -e "$BIN/$t" ]]; then
    bad "$t missing"
  elif [[ "$t" == lld ]]; then
    # The generic driver refuses --version; pick a flavor.
    "$BIN/lld" -flavor gnu --version >/dev/null 2>&1 && ok "$t" || bad "$t does not run"
  elif "$BIN/$t" --version >/dev/null 2>&1; then
    ok "$t"
  else
    bad "$t does not run"
  fi
done

# Host tools must not depend on builder-only shared libraries.
if command -v ldd >/dev/null 2>&1; then
  for f in "$BIN"/clang-24 "$BIN"/lld "$BIN"/llvm-ar \
           "$BIN"/llvm-nm "$BIN"/llvm-objcopy; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    if ldd "$f" 2>&1 | grep -q 'not found'; then
      bad "$(basename "$f") has a missing shared library"
    else
      ok "$(basename "$f") links on this host"
    fi
  done
fi

info "resource dir"
resdir=$(find "$TC/lib/clang" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | head -1)
[[ -n "$resdir" ]] && ok "${resdir#$TC/}" || bad "lib/clang/<version> missing"
[[ -f "$resdir/include/stddef.h" ]] && ok "stddef.h" || bad "stddef.h missing"
[[ -f "$resdir/include/arm_neon.h" ]] && ok "arm_neon.h" || bad "arm_neon.h missing"

echo
if (( fail )); then
  echo "verify: FAILED"
  exit 1
fi
echo "verify: OK"
