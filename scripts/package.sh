#!/usr/bin/env bash
# Package a completed LLVM build into the tarball layout Greenforce uses,
# so build.sh's `find -name '*clang*'` keeps working unchanged.
#
# Usage:  bash scripts/package.sh [build-dir] [out-dir]
#
# Output: <out>/<slug>-clang-<ver>-<date>.tar.gz  + SHA256SUMS
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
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
       llvm-strip llvm-readobj llvm-size clang-cpp)

# A tool listed here that ninja never built is a silent hole: the skip is
# logged, the package succeeds, and the gap only shows up when a kernel script
# calls it. Warn loudly, then let REQUIRED below decide what is fatal.
absent=()
for t in "${TOOLS[@]}"; do
  [[ -e "$BUILD/bin/$t" ]] || absent+=("$t")
done
(( ${#absent[@]} )) && log "  not in this build: ${absent[*]}"

log "staging into $stage"
rm -rf "$stage"
mkdir -p "$stage/bin" "$stage/lib"

# LLVM builds every tool as a symlink onto one (or two) large real binaries --
# e.g. clang, ld.lld, llvm-ar, llvm-nm and llvm-objcopy all point at `llvm` and
# dispatch on argv[0]. Resolving those symlinks with `cp` copies the same
# 113 MB binary once per tool: ~1.2 GB of duplicates instead of ~113 MB.
# So copy symlinks as symlinks, and pull in whatever real file they point at.

declare -A need=()          # real basename -> true
for t in "${TOOLS[@]}"; do
  src="$BUILD/bin/$t"
  [[ -e "$src" ]] || { log "  skip $t (not built)"; continue; }
  cp -P --preserve=mode "$src" "$stage/bin/$t"
  if [[ -L "$src" ]]; then
    target=$(readlink "$src")
    # Only follow targets that live in the same bin dir; anything else is a
    # system dependency and must not be bundled.
    [[ "$target" != */* ]] && need["$target"]=1
  fi
done

# Copy each distinct real binary exactly once.
for target in "${!need[@]}"; do
  [[ -f "$BUILD/bin/$target" && ! -L "$BUILD/bin/$target" ]] || continue
  cp --preserve=mode "$BUILD/bin/$target" "$stage/bin/$target"
done

# Some tool names exist only as symlinks created by `ninja install`, never in
# the build tree: llvm-readelf and llvm-size are alt-entries onto llvm-objdump
# / llvm-readobj, wired up by LLVM_INSTALL_BINUTILS_SYMLINKS at install time.
# Kernel builds (and kernel-ci-kit) call them by name, so recreate the links.
declare -A ALT=( [llvm-readelf]=llvm-readobj [llvm-size]=llvm-objdump
                 [llvm-strip]=llvm-objcopy )
for alt in "${!ALT[@]}"; do
  [[ -e "$stage/bin/$alt" ]] && continue
  real="${ALT[$alt]}"
  [[ -e "$stage/bin/$real" ]] || { log "  cannot alias $alt: $real missing"; continue; }
  ln -sf "$real" "$stage/bin/$alt"
  log "  aliased $alt -> $real"
done

# build.sh:365 hard-requires these, and llvm-strip is handy for modules.
# A silent skip here means the kernel build dies hours later with a confusing
# "tool missing" -- fail at package time instead.
REQUIRED=(clang ld.lld llvm-ar llvm-nm llvm-objcopy)
missing=()
for t in "${REQUIRED[@]}"; do
  [[ -x "$stage/bin/$t" ]] || missing+=("$t")
done
if (( ${#missing[@]} )); then
  die "required tool(s) missing from build: ${missing[*]} -- check that the ninja targets included them"
fi

# Strip. Debug info from the build is most of the size and none of it is needed
# to run the toolchain. Only regular files: never dereference the symlink farm,
# and never let the same real binary get stripped twice through two names.
log "stripping"
stripper=$(command -v llvm-strip || command -v strip || true)
if [[ -z "$stripper" ]]; then
  log "  no strip tool found -- tarball will be large"
else
  for f in "$stage"/bin/*; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    "$stripper" --strip-unneeded "$f" 2>/dev/null || true
  done
fi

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

# Repro kit: the scripts that produced this toolchain and the notes that
# explain it travel with it, so no kernel checkout or repo clone is needed to
# rebuild or audit a release.
log "bundling build scripts, patches and notes"
mkdir -p "$stage/scripts"
cp -a "$HERE"/scripts/*.sh "$stage/scripts/"
[[ -f "$HERE/_ci/env.sh" ]] && cp -a "$HERE/_ci/env.sh" "$stage/scripts/env.sh"
[[ -d "$HERE/patches" ]] && cp -a "$HERE/patches" "$stage/patches"
for doc in CHANGELOG.md BUILD.md; do
  [[ -f "$HERE/$doc" ]] && cp -a "$HERE/$doc" "$stage/$doc"
done
chmod +x "$stage"/scripts/*.sh

# Provenance, and keep the layout build.sh expects.
cat > "$stage/BASE_VERSION" <<EOF
name: $NAME
release: $DATE
tarball: $name
vendor: ${KTX_VENDOR:-KTI-SKAGARA}
llvm_commit: ${KTX_LLVM_SHA:-unknown}
installed: ${DATE:0:4}-${DATE:4:2}-${DATE:6:2}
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

# Stable alias so consumers never pin a date: /releases/latest/download/${alias}
# keeps working across releases. Same bytes, second name, one checksum file
# listing both so integrity still works without a moving target.
alias="${SLUG}-clang-latest.tar.gz"
cp -f "$OUT/$name.tar.gz" "$OUT/$alias"

{
  printf '%s  %s\n' "$sha" "$name.tar.gz"
  printf '%s  %s\n' "$sha" "$alias"
} > "$OUT/SHA256SUMS"

log "wrote $OUT/$name.tar.gz ($(du -h "$OUT/$name.tar.gz" | cut -f1))"
log "alias $OUT/$alias"
echo "$sha  $name.tar.gz"
