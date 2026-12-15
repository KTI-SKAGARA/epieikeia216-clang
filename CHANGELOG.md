# EpieiKeia216 clang — changelog

Release identity: `EpieiKeia216 clang version 24.0.0git`.
The base LLVM commit is part of that identity and must not change without an
explicit decision: `bb87bbedb513c7cc9f3a8c058adc00154181cca1`, the same commit
Greenforce Cirrus clang 24.0.0 is built from.

## 24.0.0-20261215 (24.0.0git)

Targets: `AArch64` (default triple `aarch64-linux-gnu`) and `ARM`
(`armv7`/`armv8-a` for `arch/arm64/kernel/vdso32`).

Changes since `24.0.0-20261205`:

- **ARM backend enabled** (`LLVM_TARGETS_TO_BUILD=AArch64;ARM`). Kernel 4.19
  with `CONFIG_COMPAT=y` / `CONFIG_COMPAT_VDSO=y` now builds
  `arch/arm64/kernel/vdso32` with `clang --target=arm-linux-gnueabi`, using
  the kernel's built-in `CC_COMPAT = $(CC) --target=arm-linux-gnueabi` path.
  No `CC_COMPAT`/`CROSS_COMPILE_COMPAT` override is needed.
- **PGO profile retrained** on Android 4.19 MT6768 (`selene_defconfig`). The
  profile run passes `LD=ld.lld` so `CONFIG_LD_IS_LLD=y`, which enables
  `CONFIG_COMPAT_VDSO=y`; the corpus therefore covers the AArch64 and ARM
  frontend/backend paths the toolchain is shipped for. LTO is disabled during
  profiling so the optimizer runs inside clang, not lld.
- **Reproducibility kit**: `scripts/` (including `verify.sh`), `patches/`,
  `BUILD.md` and this changelog are inside the tarball.
- `BASE_VERSION` `installed:` now follows the release date (`KTX_DATE`) instead
  of the packaging machine's clock.

Local patches (1):

| patch | file(s) touched | reason |
|---|---|---|
| `0001-arm-vector-types-predefined-int-types.patch` | `clang/utils/TableGen/NeonEmitter.cpp` | Generated `arm_vector_types.h` declared `fpm_t` and the `__arm_set_fpm_*` scale parameters as `uint64_t`/`int64_t`, but those are compiler builtins registered with canonical `unsigned long`/`long` (LP64) or `unsigned long long`/`long long` (ILP32/LLP64). The Linux kernel redefines `uint64_t` in `asm/neon-intrinsics.h`, so `<arm_neon.h>` failed with `conflicting types for __arm_set_fpm_lscale`. The patch spells the ABI-correct types out directly. |

## Target-code PGO note

The shipped `clang.profdata` is a profile **of clang itself** (IR-level
instrumentation of the compiler binary), consumed when clang is built via
`LLVM_PROFDATA_FILE`. It is not a profile of the kernel sources.

Passing `-fprofile-use=<clang.profdata>` while compiling kernel code is a
no-op — the function hashes do not match, so the objects are byte-identical to
a build without it (verified with an unrelated instrumented profile) — and
forcing it by default would break non-kernel users
whose files do not match the profile. It is deliberately **not** injected into
target compiles. The supported workflow is the one in `BUILD.md`:
instrument clang, run it on a real kernel build, rebuild clang with the merged
profile. BOLT is not used in this release.
