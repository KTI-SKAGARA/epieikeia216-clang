# EpieiKeia216

Clang 24, built from a pinned [llvm-project](https://github.com/llvm/llvm-project)
commit `bb87bbedb5`, for KTI-SKAGARA's Android kernels (arm64, 4.14 and 4.19).

```
$ clang --version
EpieiKeia216 clang version 24.0.0git (https://github.com/llvm/llvm-project.git bb87bbedb5...)
```

Only the AArch64 and ARM backends are built. `aarch64-linux-gnu` is the default
target triple; ARM exists for `arch/arm64/kernel/vdso32`, which the kernel
compiles with `clang --target=arm-linux-gnueabi` when `CONFIG_COMPAT_VDSO=y`
(kernel 4.19 with `CONFIG_COMPAT=y`). Kernel host programs use the host `gcc`,
so the X86 backend would just double build time and disk use. ClangIR is off,
which also keeps MLIR out of the build.

## Install

```bash
tar -xf epieikeia216-clang-24.0.0-<date>.tar.gz -C toolchains/
```

The tarball also ships `scripts/` (the exact build/package/verify commands),
`patches/`, and `CHANGELOG.md` + `BUILD.md`, so a release can be rebuilt and
checked without this repo:

```bash
bash scripts/verify.sh /path/to/toolchain
```

The `bin/` directory needs to be on `PATH`. It contains `clang`, `ld.lld`,
`llvm-ar`, `llvm-nm`, `llvm-objcopy` and friends, sharing LLVM's usual symlink
layout — a single `llvm` binary dispatching on `argv[0]`, so the tarball is ~40 MB
rather than ~1 GB.

To build a kernel with it:

```bash
make O=out ARCH=arm64 CC=clang LLVM=1 LLVM_IAS=1 LD=ld.lld AR=llvm-ar NM=llvm-nm
```

## Build from source

```bash
bash scripts/build-clang.sh     # fetch, patch, configure, compile
bash scripts/package.sh         # strip, tar, sha256
```

Sources go to `llvm/llvm-project`, objects to `llvm/llvm-build`, the tarball to
`prebuilt/`. Override via `KTX_*` variables in `_ci/env.sh` or the environment.

A clean build is a few hours on four cores; ccache is on, so rebuilds after a
patch are much faster. CI does the same thing in
`.github/workflows/build-clang.yml` and publishes the tarball as a release asset.

## PGO build (the fast one)

`scripts/build-pgo.sh` produces a second, faster toolchain from the same commit:

```bash
bash scripts/build-pgo.sh          # all stages, resumable
bash scripts/build-pgo.sh 1        # only the instrumented clang
bash scripts/build-pgo.sh profile  # only the kernel-profile run
bash scripts/build-pgo.sh 2        # only the final PGO toolchain
```

It is a three-stage build:

| stage | what | output |
|---|---|---|
| 1 | clang compiled with `-fprofile-generate` | `llvm/pgo-instr` |
| 2 | Android 4.19 MT6768 (`selene_defconfig`) compiled with it | `llvm/pgo-profiles/clang.profdata` |
| 3 | clang rebuilt with that profile + ThinLTO + `-march=x86-64-v3` | `llvm/pgo-final` |

Stage 1 must be built with a host compiler that writes **raw profile version
11** — the version `llvm-profdata` from clang 24 reads — and can link
`-fprofile-generate`. Ubuntu 24.04's distro clang-18 writes version 9, and the
pinned prebuilts are AArch64-only with no compiler-rt. So stage 1 uses the
project's own x86_64 Cirrus clang 24 (`gf`, same LLVM commit) and builds
compiler-rt's profile runtime for it from the pinned source. Stage 3 links no
runtime, so it uses the pinned clang 24 for the final codegen. ccache is off for
both LLVM builds so the kernel ccache is not evicted.

The profile is a profile of clang, not of the kernel: it is consumed while
clang itself is built (`LLVM_PROFDATA_FILE`). `-fprofile-use` is not injected
into target compiles — it would match nothing in kernel sources and break
non-kernel users. See `BUILD.md` in the tarball.

`-march=x86-64-v3` is the widest ISA every Haswell+ host can run; change it in
`HOSTFLAGS` if the toolchain is meant for something older. A full run is
roughly 2× the time of a normal build (the instrumented kernel compile is the
slow part), and it is resumable stage by stage.

Package it with a distinct slug so both toolchains can coexist:

```bash
KTX_ROOT=$PWD KTX_LLVM_BUILD=$PWD/llvm/pgo-final KTX_NAME="EpieiKeia216 " \
KTX_SLUG=epieikeia216-pgo bash scripts/package.sh llvm/pgo-final prebuilt
```

### PGO in CI

`.github/workflows/build-pgo.yml` runs the same three stages as three jobs
(`instrumented` → `profile` → `final`), because a single job would blow the
360-minute limit:

- **instrumented** builds clang **and lld** with `-fprofile-generate`, using
  the project's x86_64 `gf` clang 24 (same LLVM commit) plus a
  compiler-rt profile runtime built from the pinned source. Both are uploaded.
- **profile** compiles a kernel tarball (default: vanilla 6.12) with that
  instrumented clang, then merges the raw profiles with its `llvm-profdata`.
- **final** rebuilds clang + lld with the profile and ThinLTO. The host
  compiler is the same `gf` clang 24 again: it reads the clang-24 profile and
  is x86_64-native, which the AArch64-only stage-1 clang is not.

Trigger it manually (`workflow_dispatch`) or by pushing a `v*-pgo` tag; set the
repo variable `KERNEL_TARBALL_URL` to profile against a real kernel tree
instead of the kernel.org default. The profile job builds without LTO so the
whole backend pipeline runs inside clang; lld is passed only as the kernel's
linker (and to enable `CONFIG_COMPAT_VDSO`, so vdso32 is in the profile).

The final configure passes `-DLLVM_ENABLE_LIBXML2=OFF`: lld does not need XML
for kernel links, and linking it would bake the builder's soname
(`libxml2.so.2` on Ubuntu) into the shipped binaries, which does not exist on
Arch or newer distros.

To iterate on the last stage without recompiling a kernel, pass
`profile_run=<run id>`: the workflow skips stages 1–2 and downloads that run's
`clang-profdata` artifact. Jobs that publish also overwrite an existing release
tag instead of failing, so a bad asset can be replaced in place.

### Measured

Same machine (i5-7200U, 2C/4T), `selene_defconfig`, clean `out/`, ccache off,
`-j4`, measured on the `bb87bbedb5` build:

| build | wall time | `Image.gz-dtb` |
|---|---|---|
| EpieiKeia216 24 (plain) | 25.7 min | 13,236,970 B |
| EpieiKeia216 PGO + ThinLTO | 16.7 min | 13,236,967 B |

Single-TU, same kbuild command line, pinned core, best of five:
`kernel/sched/core.c` 2155 → 1340 ms, `mm/page_alloc.c` 1249 → 895 ms,
`fs/ext4/inode.c` 1509 → 871 ms.

PGO is the bulk of the gain; ThinLTO adds ~6% on top. Two compilers built from
the same source with the same profile — one with ThinLTO, one without — differ
by 1244 vs 1325 ms on `kernel/sched/core.c` and 852 vs 906 ms on
`fs/ext4/inode.c` (15 interleaved runs, median, pinned core). Full LTO would go
slightly further, but its single serial link is impractical on a small builder;
ThinLTO keeps the build parallel.

## Patching

Drop `*.patch` files in `patches/`. Local builds and CI both apply them with
`git apply` and skip any that are already applied. Say what a patch changes and
why in the commit message.

What is in there now:

- `0001-arm-vector-types-predefined-int-types.patch` — generated
  `arm_vector_types.h` declares `fpm_t` and the `__arm_set_fpm_*` scale
  parameters with `uint64_t`/`int64_t`, but those three functions are compiler
  builtins whose signatures were registered with the canonical types
  (`unsigned long`/`long` on LP64, `unsigned long long`/`long long`
  otherwise). Switching to `__UINT64_TYPE__` is not enough: the Linux kernel
  redefines that macro in `asm/neon-intrinsics.h` to `unsigned long long`, so
  including `<arm_neon.h>` still failed with `conflicting types for
  __arm_set_fpm_lscale` (e.g. `arch/arm64/lib/xor-neon.c`). The patch spells
  the ABI-correct types out directly.

The flags live in one place (`scripts/build-clang.sh` and the workflow's
Configure step); keep the two in sync.

## Naming

| variable | visible where | value |
|---|---|---|
| `KTX_NAME` | README, release title | `EpieiKeia216` |
| `KTX_VENDOR` | `clang --version` banner | `EpieiKeia216 ` |
| `KTX_SLUG` | tarball filename | `epieikeia216` |

The trailing space in the vendor string is required — LLVM concatenates it
directly onto `clang` (`clang/lib/Basic/Version.cpp:103`), so without it the
banner reads `EpieiKeia216clang version`.

`EpieiKeia216` is Castorice's realname in *Honkai: Star Rail*, from the Greek
*epieikeia*: the correction of a law too general for the case in front of it.
Not affiliated with HoYoverse.

## License

LLVM and Clang are Apache-2.0 with the LLVM exception. Patches carry the license
of their upstream source.
