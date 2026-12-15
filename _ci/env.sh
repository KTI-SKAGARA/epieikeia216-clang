# KTX_NAME
# Build LLVM/Clang from a pinned llvm-project commit for the KTI-SKAGARA kernel
# trees (selene 4.14, mt6768-k419 4.19, port_rom 4.14).
#
# Everything repo-specific lives here. Rename the toolchain by editing the
# four variables below -- nothing else needs to change.
#
#   NAME        human-readable label (release title, README). Never enters the binary.
#   VENDOR      baked into `clang --version` via -DCLANG_VENDOR. This is the
#               string people actually see. LLVM concatenates it directly onto
#               "clang", so a TRAILING SPACE IS REQUIRED:  "EpieiKeia216 "
#               -> "EpieiKeia216 clang version 24.0.0 (...)"
#               Without the space you get "EpieiKeia216clang version".
#   SLUG        lowercase, filenames only: <slug>-clang-<ver>-<date>.tar.gz
#   LLVM_SHA    pinned llvm-project commit (llvm-project main, 24.0.0dev)

set -gx KTX_NAME   "EpieiKeia216"
set -gx KTX_VENDOR "EpieiKeia216 "
set -gx KTX_SLUG   "epieikeia216"
set -gx KTX_LLVM_SHA "a9d64fda9bc0bdbface00d3c337b8886d8a124f9"
set -gx KTX_LLVM_VER "24.0.0"
set -gx KTX_TARGETS  "AArch64"
set -gx KTX_JOBS     (nproc)

# Where the kernels live and where builds are staged.
set -gx KTX_ROOT   "/home/naidra/Projects/Kernel"
set -gx KTX_LLVM_SRC   "$KTX_ROOT/llvm/llvm-project"
set -gx KTX_LLVM_BUILD "$KTX_ROOT/llvm/llvm-build"
set -gx KTX_PREBUILT   "$KTX_ROOT/prebuilt"

function ktx-info
    printf '%-12s %s\n' \
        NAME      "$KTX_NAME" \
        VENDOR    "$KTX_VENDOR" \
        SLUG      "$KTX_SLUG" \
        LLVM_SHA  "$KTX_LLVM_SHA" \
        LLVM_VER  "$KTX_LLVM_VER" \
        TARGETS   "$KTX_TARGETS" \
        JOBS      "$KTX_JOBS" \
        ROOT      "$KTX_ROOT"
end
