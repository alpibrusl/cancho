#!/bin/sh
# division_check.sh -- the signed divisions and remainders by a constant of docs/native-backend.md section 22.6, held to clang. Not a test of the gate: it
# needs what tests/native/gen_run.sh needs. tests/native/division_vectors.py writes the functions and a driver; the functions are built by clang and by the
# native backend's code generator with the clean-ups (`gen_dump ... clean`), each linked with the driver and run under qemu-aarch64, and what they print
# compared. Prints `division: same N` or `division: DIFF` with the first lines that differ.
#
#   tests/native/division_check.sh GEN_DUMP [WORK]
dump=$1; work=${2:-${TMPDIR:-/tmp}/division-check}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$work" && cd "$work" || exit 1
python3 "$here/division_vectors.py" .
clang --target=aarch64-linux-gnu -O0 -Wno-override-module -c div.ll -o clang.o
aarch64-linux-gnu-gcc -O0 -c drv.c -o drv.o
aarch64-linux-gnu-gcc clang.o drv.o -o clang.prog
"$dump" div.ll registers counts clean > gen.s 2> gen.txt || { echo "division: DIFF $(cat gen.txt)"; exit 1; }
clang --target=aarch64-linux-gnu -c gen.s -o gen.o
aarch64-linux-gnu-gcc gen.o drv.o -o gen.prog
qemu-aarch64 -L /usr/aarch64-linux-gnu ./clang.prog > clang.out
qemu-aarch64 -L /usr/aarch64-linux-gnu ./gen.prog > gen.out
rm -f qemu_*.core
if cmp -s clang.out gen.out && [ -s clang.out ]; then
    echo "division: same $(wc -l < clang.out) $(cat gen.txt)"
else
    echo "division: DIFF $(diff clang.out gen.out | head -4 | tr '\n' ' ')"
    exit 1
fi
