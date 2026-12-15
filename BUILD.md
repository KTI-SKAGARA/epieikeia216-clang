# Building EpieiKeia216 clang

This release is built by `.github/workflows/build-pgo.yml` on `ubuntu-24.04`
with the commands below; `scripts/build-pgo.sh` runs the same three stages
locally. Base source is pinned to
`bb87bbedb513c7cc9f3a8c058adc00154181cca1` and that commit is verified from
`clang --version` after every build.

```
git init llvm-src
git -C llvm-src remote add origin https://github.com/llvm/llvm-project.git
git -C llvm-src fetch --depth 1 origin bb87bbedb513c7cc9f3a8c058adc00154181cca1
git -C llvm-src checkout FETCH_HEAD
```

Apply `patches/*.patch` with `git apply` before configuring. The only local
patch is `0001-arm-vector-types-predefined-int-types.patch`; see
`CHANGELOG.md`.

## Order: instrument -> run -> use

### 1. Instrumented clang

The host compiler must (a) write raw profile version 11, which the
`llvm-profdata` from this tree reads, and (b) link `-fprofile-generate`.
Ubuntu's clang-18 writes version 9, so use an x86_64 clang 24 and build
compiler-rt's profile runtime from the pinned source:

```
cmake -G Ninja -S llvm-src/compiler-rt -B rt-build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="$HOST_CLANG_BIN/clang" \
  -DCMAKE_CXX_COMPILER="$HOST_CLANG_BIN/clang++" \
  -DCMAKE_C_COMPILER_TARGET=x86_64-pc-linux-gnu \
  -DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-linux-gnu \
  -DCOMPILER_RT_BUILD_SANITIZERS=OFF -DCOMPILER_RT_BUILD_XRAY=OFF \
  -DCOMPILER_RT_BUILD_LIBFUZZER=OFF -DCOMPILER_RT_BUILD_MEMPROF=OFF \
  -DCOMPILER_RT_BUILD_ORC=OFF -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF \
  -DCOMPILER_RT_BUILD_BUILTINS=OFF -DCOMPILER_RT_BUILD_PROFILE=ON \
  -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON -DCOMPILER_RT_INCLUDE_TESTS=OFF
ninja -C rt-build
cp rt-build/lib/linux/libclang_rt.profile-x86_64.a \
   "$("$HOST_CLANG_BIN/clang" -print-resource-dir)/lib/linux/"
```

```
cmake -G Ninja -S llvm-src/llvm -B llvm-build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="$HOST_CLANG_BIN/clang" \
  -DCMAKE_CXX_COMPILER="$HOST_CLANG_BIN/clang++" \
  -DCMAKE_C_COMPILER_LAUNCHER=ccache \
  -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
  -DLLVM_USE_LINKER=lld \
  -DLLVM_ENABLE_PROJECTS="clang;lld" \
  -DCLANG_ENABLE_CIR=OFF \
  -DLLVM_DEFAULT_TARGET_TRIPLE=aarch64-linux-gnu \
  -DLLVM_TARGETS_TO_BUILD="AArch64;ARM" \
  -DLLVM_ENABLE_ASSERTIONS=OFF \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
  -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
  -DLLVM_ENABLE_BINDINGS=OFF -DLLVM_ENABLE_TERMINFO=OFF \
  -DLLVM_ENABLE_ZSTD=OFF \
  -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DCLANG_ENABLE_ARCMT=OFF \
  -DCLANG_VENDOR="EpieiKeia216 " \
  -DLLVM_INSTALL_UTILS=OFF \
  -DLLVM_BUILD_INSTRUMENTED=IR \
  -DLLVM_PROFILE_DATA_DIR="$PWD/profiles/raw" \
  -DLLVM_ENABLE_LTO=OFF \
  -DCMAKE_C_FLAGS="-march=x86-64-v3 -mtune=skylake" \
  -DCMAKE_CXX_FLAGS="-march=x86-64-v3 -mtune=skylake"
ninja -C llvm-build -j4 clang lld llvm-profdata
```

### 2. Profile run on the real kernel

Corpus: Android 4.19 MT6768, `selene_defconfig`
(`android_kernel_xiaomi_mt6768_k419`, commit `312614269fb0`). LTO is disabled
so the whole backend pipeline runs inside clang, and `LD=ld.lld` is passed so
`CONFIG_LD_IS_LLD=y` enables `CONFIG_COMPAT_VDSO=y`; the arm32 vdso32 compile
is part of the profile. The build is out-of-tree (`O=out`) because Kbuild only adds the source-directory `-I` flags in that mode, and the MTK drivers need them for `<angled>` sibling includes.

```
make O=out ARCH=arm64 CC="$ICLANG/bin/clang-24" LD="$ICLANG/bin/ld.lld" \
     HOSTCC=gcc CROSS_COMPILE=aarch64-linux-gnu- selene_defconfig
./scripts/config --file out/.config -d LTO_CLANG -d THINLTO -e LTO_NONE
./scripts/config --file out/.config -d WERROR
make O=out ARCH=arm64 CC="$ICLANG/bin/clang-24" LD="$ICLANG/bin/ld.lld" \
     HOSTCC=gcc CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
LLVM_PROFILE_FILE="$PROFILE_DIR/default_%m.profraw" \
  make O=out ARCH=arm64 CC="$ICLANG/bin/clang-24" LD="$ICLANG/bin/ld.lld" \
       HOSTCC=gcc CROSS_COMPILE=aarch64-linux-gnu- -j4
"$ICLANG/bin/llvm-profdata" merge -output=clang.profdata "$PROFILE_DIR"
```

### 3. Final compiler: profile use + ThinLTO

```
cmake -G Ninja -S llvm-src/llvm -B llvm-build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="$HOST_CLANG_BIN/clang" \
  -DCMAKE_CXX_COMPILER="$HOST_CLANG_BIN/clang++" \
  -DCMAKE_C_COMPILER_LAUNCHER=ccache \
  -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
  -DLLVM_USE_LINKER=lld \
  -DLLVM_ENABLE_PROJECTS="clang;lld" \
  -DCLANG_ENABLE_CIR=OFF \
  -DLLVM_DEFAULT_TARGET_TRIPLE=aarch64-linux-gnu \
  -DLLVM_TARGETS_TO_BUILD="AArch64;ARM" \
  -DLLVM_ENABLE_ASSERTIONS=OFF \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
  -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
  -DLLVM_ENABLE_BINDINGS=OFF -DLLVM_ENABLE_TERMINFO=OFF \
  -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF \
  -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DCLANG_ENABLE_ARCMT=OFF \
  -DCLANG_VENDOR="EpieiKeia216 " \
  -DLLVM_INSTALL_UTILS=OFF \
  -DLLVM_PROFDATA_FILE="$PWD/clang.profdata" \
  -DLLVM_ENABLE_LTO=Thin \
  -DLLVM_PARALLEL_LINK_JOBS=1 \
  -DCMAKE_C_FLAGS="-march=x86-64-v3 -mtune=skylake" \
  -DCMAKE_CXX_FLAGS="-march=x86-64-v3 -mtune=skylake"
ninja -C llvm-build -j4 clang lld llvm-ar llvm-nm llvm-objcopy \
      llvm-strip llvm-objdump llvm-readobj llvm-size
```

Host tuning: `-march=x86-64-v3` needs Haswell+; `-mtune=skylake` keeps the
result independent of the runner CPU. BOLT is not used.

## Packaging

```
KTX_NAME="EpieiKeia216 PGO" KTX_SLUG=epieikeia216-pgo \
KTX_LLVM_SHA=bb87bbedb513c7cc9f3a8c058adc00154181cca1 KTX_DATE=20261215 \
  bash scripts/package.sh "$PWD/llvm-build" "$PWD/dist"
```

## Verify

```
bash scripts/verify.sh /path/to/toolchain
```

Checks the banner (vendor + base commit), that the `aarch64` and `arm`
backends are present, smoke-compiles one file per target, runs every host
tool, and checks the resource dir. It never touches a kernel checkout.

## Why the profile is not passed to kernel compiles

`clang.profdata` describes the instrumented clang binary. `-fprofile-use` only
matches functions present in the same instrumentation map, so handing this
profile to a kernel compile matches nothing. Verified with an unrelated
instrumented profile: compiling a test file with and without
`-fprofile-use=<unrelated.profdata>` produced byte-identical objects
(`9ad0ad1a…` both). Making it a per-installation default would therefore add
no speed and would break any user whose sources do not match the profile, so
the profile is consumed only when clang itself is built
(`LLVM_PROFDATA_FILE` above). The benefit — a faster clang on kernel
workloads — comes from stage 3.

## Reproducibility

- Same source commit, patch set, target list and host flags produce the same
  `clang --version` banner and the same command-line behavior.
- Builds are timestamp-free in `bin/`; only `BASE_VERSION` and the tarball
  name carry `KTX_DATE`.
- ccache is deliberately off for both LLVM stages: a one-shot build is all
  misses, and it would evict the kernel ccache.
