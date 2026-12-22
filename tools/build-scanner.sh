#!/bin/sh
# Build a static Capstone helper from an already pinned source tree.
set -eu
[ "$#" = 2 ] || { echo "Usage: $0 CAPSTONE_SOURCE host|armv7|aarch64" >&2; exit 2; }
src=$(cd "$1" && pwd)
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
out="$root/.build/capstone-$2"
mkdir -p "$out" "$root/app/bin" "$root/app/licenses"
case "$2" in
    host)
        target=$(uname -m)
        cc=gcc; ar=ar; ranlib=ranlib
        ;;
    armv7|aarch64)
        target=$2
        # Zig's musl toolchain avoids dynamic libc dependencies on webOS.
        zig=${ZIG:-$(python3 -c 'import pathlib, ziglang; print(pathlib.Path(ziglang.__file__).parent / "zig")')}
        [ "$("$zig" version)" = 0.15.2 ] || { echo 'Expected Zig 0.15.2.' >&2; exit 1; }
        zigroot=$(dirname "$zig")
        case "$target" in
            armv7) cc="$zig cc -target arm-linux-musleabi -mcpu=generic+v7a";;
            aarch64) cc="$zig cc -target aarch64-linux-musl";;
        esac
        ar="$zig ar"; ranlib="$zig ranlib"
        cp "$zigroot/lib/libc/musl/COPYRIGHT" "$root/app/licenses/musl-COPYRIGHT.txt"
        cp "$zigroot/LICENSE" "$root/app/licenses/Zig-LICENSE.txt"
        ;;
    *) echo 'Unsupported build target.' >&2; exit 2;;
esac
# Separate Capstone object trees per ABI; compile only its ARM decoder.
# AArch64 refers to the helper's host architecture, not supported input ELFs.
make -C "$src" -j2 BUILDDIR="$out" CROSS= CC="$cc" AR="$ar" RANLIB="$ranlib" \
    CAPSTONE_ARCHS=arm CAPSTONE_SHARED=no CAPSTONE_STATIC=yes \
    CAPSTONE_BUILD_CORE_ONLY=yes
# cc contains the selected, fixed compiler command and target flags.
$cc -O2 -Wall -Wextra -Werror -static -s -I"$src/include" \
    "$root/native/hid-scan.c" "$out/libcapstone.a" -o "$root/app/bin/hid-scan-$target"
chmod 755 "$root/app/bin/hid-scan-$target"
cp "$src/LICENSE.TXT" "$root/app/licenses/Capstone-LICENSE.txt"
cp "$src/LICENSE_LLVM.TXT" "$root/app/licenses/Capstone-LLVM-LICENSE.txt"
# These helpers must not depend on the target firmware's libc or interpreter.
readelf -h "$root/app/bin/hid-scan-$target"
if readelf -l "$root/app/bin/hid-scan-$target" | grep -q 'INTERP'; then
    echo 'Scanner has a dynamic interpreter; refusing to package.' >&2
    exit 1
fi
