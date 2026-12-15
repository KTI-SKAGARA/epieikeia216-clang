#!/usr/bin/env bash
# build-pgo.sh — EpieiKeia216: IR-PGO + ThinLTO + host-tuned build.
#
# Two LLVM builds are required:
#   stage 1  instrumented clang  (-fprofile-generate=<dir>)  -> clang.profdata
#   stage 2  same source compiled with that profile + ThinLTO + -march
#
# The profile is collected from a real kernel compile (Android 4.19 MT6768,
# selene_defconfig), so the compiler is tuned for the workload it is actually
# used for. That run includes the arm32 vdso32 build, so the ARM backend is
# covered by the profile too.
#
# Why stage 1 uses /usr/bin/clang and not the gf/epieikeia toolchain:
#   -fprofile-generate links libclang_rt.profile into every instrumented
#   binary. The pinned toolchains are AArch64-only prebuilts without
#   compiler-rt, so they cannot link an x86_64 instrumented clang. The distro
#   clang (23.x) ships the profile runtime. Stage 2 has no runtime dependency,
#   so it uses the pinned clang 24 for the final codegen.
#
# ccache is deliberately OFF for both LLVM builds: a one-shot build is 100%
# misses, and filling the 20 GB cache would evict the kernel ccache that makes
# your normal rebuilds take minutes.
#
# Resumable: each stage is skipped when its output already exists.
#
# Usage:  bash scripts/build-pgo.sh [stage]
#   stage = all (default) | src | 1 | profile | 2 | verify
#   env: KTX_JOBS (default nproc), KTX_ROOT
set -uo pipefail

# The scripts ship inside the tarball too, so derive the patch/script locations
# from this file rather than assuming a checkout path.
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCHDIR="$REPO/patches"
ROOT="${KTX_ROOT:-/home/naidra/Projects/Kernel}"
SRC="$ROOT/llvm/llvm-project"
B1="$ROOT/llvm/pgo-instr"
B2="$ROOT/llvm/pgo-final"
PROF="$ROOT/llvm/pgo-profiles"
RAW="$PROF/raw"
# Profile corpus: the 4.19 MT6768 tree, which exercises the same arm64 + arm32
# (vdso32) paths the toolchain ships for. Override for another tree/defconfig.
KDIR="${KTX_PROFILE_KERNEL:-$ROOT/android_kernel_xiaomi_mt6768-k419}"
KDEFCONFIG="${KTX_PROFILE_DEFCONFIG:-selene_defconfig}"
KOUT="$ROOT/llvm/pgo-kernel-out"
GFBIN="$ROOT/toolchains/gf-clang-24.0.0-20261024/bin"
SYSCC="/usr/bin/clang"          # distro clang: has libclang_rt.profile
SYSCCXX="/usr/bin/clang++"
SHA="bb87bbedb513c7cc9f3a8c058adc00154181cca1"
VER="24.0.0"
VENDOR="EpieiKeia216 "
TARGETS="AArch64;ARM"
JOBS="${KTX_JOBS:-$(nproc)}"
STAGE="${1:-all}"
# -march=x86-64-v3 is what this i5-7200U (Skylake/AVX2) supports natively, but
# portable to every Haswell+ host. -mtune=native only affects scheduling and
# never emits an instruction the CPU cannot run.
HOSTFLAGS="-march=x86-64-v3 -mtune=native"

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing tool: $1"; }

# ------------------------------------------------------------------ source --
stage_src() {
  if [[ ! -d "$SRC/llvm" ]]; then
    log "fetch llvm-project @ ${SHA:0:12}"
    mkdir -p "$SRC"
    git -C "$SRC" init -q
    git -C "$SRC" remote add origin https://github.com/llvm/llvm-project.git 2>/dev/null || \
      git -C "$SRC" remote set-url origin https://github.com/llvm/llvm-project.git
    git -C "$SRC" fetch --depth 1 origin "$SHA" || die "fetch failed"
    git -C "$SRC" checkout -q FETCH_HEAD
  fi
  actual=$(git -C "$SRC" rev-parse HEAD)
  [[ "$actual" == "$SHA" ]] || die "source HEAD $actual != $SHA"
  info "source: $SHA"

  for p in "$PATCHDIR"/*.patch; do
    [[ -e "$p" ]] || continue
    if git -C "$SRC" apply --check "$p" 2>/dev/null; then
      log "apply $(basename "$p")"
      git -C "$SRC" apply "$p"
    else
      log "skip $(basename "$p") (already applied or conflict)"
    fi
  done
}

# ------------------------------------------------ stage 1: instrumented clang --
stage_one() {
  [[ -x "$B1/bin/clang" && -x "$B1/bin/llvm-profdata" ]] && { info "stage 1 already built"; return 0; }
  need cmake; need ninja
  [[ -x "$SYSCC" ]] || die "distro clang not found: $SYSCC"
  [[ -f "$(/usr/bin/clang -print-resource-dir)/lib/linux/libclang_rt.profile-x86_64.a" ]] \
    || die "no profile runtime in $($SYSCC -print-resource-dir)"

  log "stage 1: configure instrumented clang (IR PGO, host: $($SYSCC --version | head -1))"
  cmake -G Ninja -S "$SRC/llvm" -B "$B1" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$SYSCC" \
    -DCMAKE_CXX_COMPILER="$SYSCCXX" \
    -DLLVM_USE_LINKER=lld \
    -DLLVM_ENABLE_PROJECTS="clang" \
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
    -DLLVM_CCACHE_BUILD=OFF \
    -DLLVM_INSTALL_UTILS=OFF \
    -DLLVM_BUILD_INSTRUMENTED=IR \
    -DLLVM_PROFILE_DATA_DIR="$RAW" \
    -DLLVM_ENABLE_LTO=OFF \
    -DCMAKE_C_FLAGS="$HOSTFLAGS" \
    -DCMAKE_CXX_FLAGS="$HOSTFLAGS" || die "stage 1 configure failed"

  log "stage 1: build instrumented clang + llvm-profdata (-j$JOBS)"
  mkdir -p "$RAW"
  ninja -C "$B1" -j"$JOBS" clang llvm-profdata || die "stage 1 build failed"
  info "instrumented clang: $("$B1/bin/clang" --version | head -1)"
}

# ------------------------------- stage 3: profile from a real kernel compile --
stage_profile() {
  [[ -s "$PROF/clang.profdata" ]] && { info "profile already merged"; return 0; }
  [[ -x "$B1/bin/clang" ]] || die "stage 1 missing — run: $0 1"
  [[ -d "$KDIR" ]] || die "kernel tree missing: $KDIR"

  log "stage 3: kernel compile with instrumented clang (this is the slow part)"
  info "output: $KOUT   profiles: $RAW"
  rm -rf "$KOUT"
  mkdir -p "$KOUT" "$RAW"
  rm -f "$RAW"/*.profraw

  local -a M=( O="$KOUT" ARCH=arm64 CC="$B1/bin/clang" HOSTCC=gcc
               CROSS_COMPILE=aarch64-linux-gnu- LD=ld.lld AR=llvm-ar )
  export PATH="$GFBIN:$PATH"
  export LLVM_PROFILE_FILE="$RAW/default_%m.profraw"

  (
    cd "$KDIR" || exit 1
    make "${M[@]}" "$KDEFCONFIG" || exit 1
    # No LTO: with ThinLTO clang only emits bitcode and the optimizer runs in
    # lld, so a non-LTO run exercises the full backend pipeline inside clang.
    # WERROR off: only counter data matters here, and a newer clang must not
    # fail the run on a new -Werror diagnostic.
    ./scripts/config --file "$KOUT/.config" -d LTO_CLANG -d THINLTO -e LTO_NONE
    ./scripts/config --file "$KOUT/.config" -d WERROR
    make "${M[@]}" olddefconfig || exit 1
    make "${M[@]}" -j"$JOBS" || exit 1
  ) || die "profile compile failed"

  local n
  n=$(find "$RAW" -maxdepth 1 -name '*.profraw' | wc -l)
  (( n > 0 )) || die "no .profraw produced in $RAW"
  log "stage 3: merging $n raw profiles"
  "$B1/bin/llvm-profdata" merge -output="$PROF/clang.profdata" "$RAW" \
    || die "profdata merge failed"
  info "profile size: $(du -h "$PROF/clang.profdata" | cut -f1)"
}

# ------------------------------- stage 2: final PGO + ThinLTO + native clang --
stage_two() {
  [[ -x "$B2/bin/clang" && -x "$B2/bin/ld.lld" ]] && { info "stage 2 already built"; return 0; }
  [[ -s "$PROF/clang.profdata" ]] || die "profile missing — run: $0 profile"
  [[ -x "$GFBIN/clang" ]] || die "pinned clang not found: $GFBIN"

  log "stage 2: configure PGO + ThinLTO + host-tuned (host: $($GFBIN/clang --version | head -1))"
  export PATH="$GFBIN:$PATH"
  cmake -G Ninja -S "$SRC/llvm" -B "$B2" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$GFBIN/clang" \
    -DCMAKE_CXX_COMPILER="$GFBIN/clang++" \
    -DLLVM_USE_LINKER=lld \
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
    -DLLVM_CCACHE_BUILD=OFF \
    -DLLVM_INSTALL_UTILS=OFF \
    -DLLVM_PROFDATA_FILE="$PROF/clang.profdata" \
    -DLLVM_ENABLE_LTO=Thin \
    -DLLVM_PARALLEL_LINK_JOBS=1 \
    -DCMAKE_C_FLAGS="$HOSTFLAGS" \
    -DCMAKE_CXX_FLAGS="$HOSTFLAGS" || die "stage 2 configure failed"

  log "stage 2: build clang + lld + binutils aliases (-j$JOBS, thinlto link jobs=1)"
  ninja -C "$B2" -j"$JOBS" clang lld llvm-ar llvm-nm llvm-objcopy \
    llvm-strip llvm-objdump || die "stage 2 build failed"
}

stage_verify() {
  [[ -x "$B2/bin/clang" ]] || die "no stage 2 build"
  log "verify"
  "$B2/bin/clang" --version | head -3
  "$B2/bin/ld.lld" --version
  log "package with:"
  cat <<EOF
  KTX_ROOT=$ROOT KTX_LLVM_BUILD=$B2 KTX_NAME="$VENDOR" KTX_SLUG=epieikeia216 \\
    bash "$REPO/scripts/package.sh" "$B2" "$ROOT/prebuilt"
EOF
}

log "EpieiKeia216 PGO build — stage=$STAGE jobs=$JOBS"
case "$STAGE" in
  all)     stage_src; stage_one; stage_profile; stage_two; stage_verify ;;
  src)     stage_src ;;
  1)       stage_src; stage_one ;;
  profile) stage_profile ;;
  2)       stage_two; stage_verify ;;
  verify)  stage_verify ;;
  *)       die "unknown stage: $STAGE (all|src|1|profile|2|verify)" ;;
esac
log "done"
