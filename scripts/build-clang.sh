# Fetch + configure LLVM for cross-compiling the kernel trees.
#
# Usage:  bash scripts/build-clang.sh [--clean]
#
# Reads the pinned SHA from _ci/env.sh. Defaults are deliberately minimal:
# only AArch64 and ARM are built (the kernel hostprogs are built by host gcc,
# so the X86 backend is dead weight and roughly doubles build time). ARM is
# required for arch/arm64/kernel/vdso32, which clang compiles with
# --target=arm-linux-gnueabi.

set -euo pipefail

ROOT="${KTX_ROOT:-/home/naidra/Projects/Kernel}"
SRC="${KTX_LLVM_SRC:-$ROOT/llvm/llvm-project}"
BUILD="${KTX_LLVM_BUILD:-$ROOT/llvm/llvm-build}"
SHA="${KTX_LLVM_SHA:?set KTX_LLVM_SHA (see _ci/env.sh)}"
TARGETS="${KTX_TARGETS:-AArch64;ARM}"
VENDOR="${KTX_VENDOR:-KTI-SKAGARA}"
JOBS="${KTX_JOBS:-$(nproc)}"

log() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

[[ $# -gt 0 && "$1" == "--clean" ]] && { log "removing $BUILD"; rm -rf "$BUILD"; }

# ---- 1. source -----------------------------------------------------------
if [[ ! -d "$SRC/llvm" ]]; then
  log "fetching llvm-project @ ${SHA:0:12}"
  mkdir -p "$SRC"
  git -C "$SRC" init -q 2>/dev/null || true
  git -C "$SRC" remote add origin https://github.com/llvm/llvm-project.git 2>/dev/null || \
    git -C "$SRC" remote set-url origin https://github.com/llvm/llvm-project.git
  git -C "$SRC" fetch --depth 1 origin "$SHA" || die "fetch failed -- check network/SHA"
  git -C "$SRC" checkout -q FETCH_HEAD
fi

actual_sha=$(git -C "$SRC" rev-parse HEAD)
[[ "$actual_sha" == "$SHA" ]] || die "source HEAD is $actual_sha, expected $SHA"

# ---- 2. patches ----------------------------------------------------------
if compgen -G "patches/*.patch" >/dev/null; then
  for p in patches/*.patch; do
    if git -C "$SRC" apply --check "$PWD/$p" 2>/dev/null; then
      log "applying $(basename "$p")"
      git -C "$SRC" apply "$PWD/$p"
    else
      log "skipping $(basename "$p") (already applied or conflicts)"
    fi
  done
fi

# ---- 3. configure --------------------------------------------------------
log "configuring (targets=$TARGETS, jobs=$JOBS)"
cmake -G Ninja -S "$SRC/llvm" -B "$BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DLLVM_ENABLE_PROJECTS="clang;lld" \
  -DCLANG_ENABLE_CIR=OFF \
  -DLLVM_DEFAULT_TARGET_TRIPLE=aarch64-linux-gnu \
  -DLLVM_TARGETS_TO_BUILD="$TARGETS" \
  -DLLVM_ENABLE_ASSERTIONS=OFF \
  -DLLVM_INCLUDE_TESTS=OFF \
  -DLLVM_INCLUDE_EXAMPLES=OFF \
  -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_INCLUDE_DOCS=OFF \
  -DLLVM_ENABLE_BINDINGS=OFF \
  -DLLVM_ENABLE_TERMINFO=OFF \
  -DLLVM_ENABLE_ZSTD=OFF \
  -DCLANG_ENABLE_STATIC_ANALYZER=OFF \
  -DCLANG_ENABLE_ARCMT=OFF \
  -DCLANG_VENDOR="$VENDOR" \
  -DLLVM_CCACHE_BUILD=ON \
  -DLLVM_INSTALL_UTILS=OFF

# ---- 4. build ------------------------------------------------------------
log "building (this takes hours on 4 cores; ccache makes reruns cheap)"
ninja -C "$BUILD" -j"$JOBS" clang lld llvm-ar llvm-nm llvm-objcopy llvm-strip llvm-objdump

log "done: $BUILD/bin/clang"
