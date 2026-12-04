#!/usr/bin/env bash
# Package a completed LLVM build into the tarball layout Greenforce uses,
# so build.sh's `find -name '*clang*'` keeps working unchanged.
#
# Usage:  bash scripts/package.sh [build-dir] [out-dir]
#
# Output: <out>/<slug>-clang-<ver>-<date>.tar.gz  + SHA256SUMS
set -euo pipefail

ROOT="${KTX_ROOT:-/home/naidra/Projects/Kernel}"
BUILD="${1:-${KTX_LLVM_BUILD:-$ROOT/llvm/llvm-build}}"
OUT="${2:-${KTX_PREBUILT:-$ROOT/prebuilt}}"
SLUG="${KTX_SLUG:-toolchain-name}"
NAME="${KTX_NAME:-TOOLCHAIN_NAME}"
VER="${KTX_LLVM_VER:-24.0.0}"
DATE="${KTX_DATE:-$(date +%Y%m%d)}"

name="${SLUG}-clang-${VER}-${DATE}"
stage="$OUT/.stage/$name"

log() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

[[ -x "$BUILD/bin/clang" ]] || die "no clang in $BUILD -- run scripts/build-clang.sh first"

# Tools the kernel Makefile actually invokes. Keep this list tight: every
# extra binary costs release size and the 2 GiB per-asset ceiling is real.
TOOLS=(clang clang++ ld.lld llvm-ar llvm-nm llvm-objcopy llvm-objdump
       llvm-strip llvm-readelf llvm-size clang-cpp)

log "staging into $stage"
rm -rf "$stage"
mkdir -p "$stage/bin" "$stage/lib"

for t in "${TOOLS[@]}"; do
  src=$(readlink -f "$BUILD/bin/$t" 2>/dev/null || true)
  [[ -x "$src" ]] || { log "  skip $t (not built)"; continue; }
  cp --preserve=mode "$src" "$stage/bin/$t"
done

# Shared libs, if the build produced any (Release usually links statically).
if compgen -G "$BUILD/lib/*.so*" >/dev/null; then
  cp -a "$BUILD"/lib/*.so* "$stage/lib/" 2>/dev/null || true
fi

# clang needs its resource dir (headers: stddef.h, arm_neon.h, ...).
resdir=$(find "$BUILD/lib/clang" -maxdepth 2 -type d -name "[0-9]*" 2>/dev/null | head -1)
[[ -n "$resdir" ]] || die "clang resource dir not found under $BUILD/lib/clang"
log "  resource dir: ${resdir#$BUILD/}"
mkdir -p "$stage/lib/clang"
cp -a "$resdir" "$stage/lib/clang/"

# Provenance, and keep the layout build.sh expects.
cat > "$stage/BASE_VERSION" <<EOF
name: $NAME
release: $DATE
tarball: $name
vendor: ${KTX_VENDOR:-KTI-SKAGARA}
llvm_commit: ${KTX_LLVM_SHA:-unknown}
installed: $(date -I)
EOF

# Symlink farm: some kernel scripts call $CROSS_COMPILE-prefixed names.
for t in "${TOOLS[@]}"; do
  [[ -x "$stage/bin/$t" ]] && ln -sf "$t" "$stage/bin/aarch64-linux-gnu-$t" 2>/dev/null || true
done

log "compressing"
mkdir -p "$OUT"
tar -C "$OUT/.stage" -czf "$OUT/$name.tar.gz" "$name"
rm -rf "$OUT/.stage"

log "hashing"
sha=$(sha256sum "$OUT/$name.tar.gz" | awk '{print $1}')
printf '%s  %s\n' "$sha" "$name.tar.gz" > "$OUT/$name.tar.gz.sha256"
printf '%s  %s\n' "$sha" "$name.tar.gz" >> "$OUT/SHA256SUMS"

log "wrote $OUT/$name.tar.gz ($(du -h "$OUT/$name.tar.gz" | cut -f1))"
echo "$sha  $name.tar.gz"
