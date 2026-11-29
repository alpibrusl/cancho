#!/bin/sh
# regalloc_random.sh -- one module of tests/native/regalloc_random.py built three ways and run (docs/native-backend.md section 17.9): by clang, and by the
# native backend's code generator with the variables made values and the values given registers and without (`--no-registers`), each linked and run
# under qemu-aarch64. Not a test of the gate: it needs what tests/native/gen_run.sh needs. Prints `SEED same N` (N lines printed, the same by all three) or
# `SEED DIFF ...`, and keeps the files of a difference in WORK.
#
#   tests/native/regalloc_random.sh GEN_DUMP SEED [FUNCTIONS [WORK]]
#   seq 1 60 | xargs -P 4 -I{} sh tests/native/regalloc_random.sh GEN_DUMP {} 50 /tmp/regalloc-random     # the run of section 17.9
#
# GEN_DUMP is tests/native/gen_dump.cho built with compiler/native/*.cho. With GEN=share the module is one of tests/native/share_random.py (aggregates,
# section 18.2) instead of tests/native/regalloc_random.py. With INLINE=EXE (tests/native/inline_dump.cho built) the module is also written with its
# functions of at most LIMIT (default 64) instructions copied into their callers (section 21.2), and that text is built by clang and by the generator
# with registers: five builds that must print the same. With CLEAN=1 the generator also writes the module (and the inlined text) with the checks proven away
# and the clean-ups of section 22 run (`gen_dump ... clean`; CLEAN=N runs those of the mask N).
dump=$1; seed=$2; count=${3:-50}; top=${4:-${TMPDIR:-/tmp}/regalloc-random}
here=$(cd "$(dirname "$0")" && pwd)
work=$top/$seed
mkdir -p "$work"
cd "$work" || exit 1
python3 "$here/${GEN:-regalloc}_random.py" "$seed" "$count" module.ll
python3 "$here/gen_data.py" module.ll data.ll
clang --target=aarch64-linux-gnu -O1 -Wno-override-module -c data.ll -o data.o 2> data.err || { echo "$seed DIFF data: $(head -c 200 data.err)"; exit 0; }
clang --target=aarch64-linux-gnu -O0 -Wno-override-module -c module.ll -o clang.o 2> clang.err || { echo "$seed DIFF clang: $(head -c 200 clang.err)"; exit 0; }
aarch64-linux-gnu-gcc clang.o -o clang.prog -lm
for mode in registers none; do
    "$dump" module.ll $mode counts > $mode.s 2> $mode.txt || { echo "$seed DIFF $mode: $(cat $mode.txt)"; exit 0; }
    clang --target=aarch64-linux-gnu -c $mode.s -o $mode.o
    aarch64-linux-gnu-gcc $mode.o data.o -o $mode.prog -lm
done
progs="clang registers none"
if [ -n "$CLEAN" ]; then
    passes=7
    [ "$CLEAN" = 1 ] || passes=$CLEAN
    "$dump" module.ll registers counts clean $passes > clean.s 2> clean.txt || { echo "$seed DIFF clean: $(cat clean.txt)"; exit 0; }
    clang --target=aarch64-linux-gnu -c clean.s -o clean.o
    aarch64-linux-gnu-gcc clean.o data.o -o clean.prog -lm
    progs="$progs clean"
fi
if [ -n "$INLINE" ]; then
    "$INLINE" module.ll "${LIMIT:-64}" > inl.ll 2> inl.txt || { echo "$seed DIFF inline: $(cat inl.txt)"; exit 0; }
    clang --target=aarch64-linux-gnu -O0 -Wno-override-module -c inl.ll -o clang-inl.o 2> clang-inl.err || { echo "$seed DIFF clang-inl: $(head -c 200 clang-inl.err)"; exit 0; }
    aarch64-linux-gnu-gcc clang-inl.o -o clang-inl.prog -lm
    "$dump" inl.ll registers counts > inl.s 2> inl-registers.txt || { echo "$seed DIFF inl: $(cat inl-registers.txt)"; exit 0; }
    clang --target=aarch64-linux-gnu -c inl.s -o inl.o
    aarch64-linux-gnu-gcc inl.o data.o -o inl.prog -lm
    progs="$progs clang-inl inl"
    if [ -n "$CLEAN" ]; then
        "$dump" inl.ll registers counts clean $passes > inl-clean.s 2> inl-clean.txt || { echo "$seed DIFF inl-clean: $(cat inl-clean.txt)"; exit 0; }
        clang --target=aarch64-linux-gnu -c inl-clean.s -o inl-clean.o
        aarch64-linux-gnu-gcc inl-clean.o data.o -o inl-clean.prog -lm
        progs="$progs inl-clean"
    fi
fi
for prog in $progs; do
    timeout 60 qemu-aarch64 -L /usr/aarch64-linux-gnu ./$prog.prog > $prog.out 2>&1
    echo "[status $?]" >> $prog.out
done
rm -f qemu_*.core
same=yes
for prog in $progs; do
    cmp -s clang.out $prog.out || same=no
done
if [ $same = yes ]; then
    echo "$seed same $(($(wc -l < clang.out) - 1)) $(cat registers.txt) $(cat inl.txt 2>/dev/null) $(cat clean.txt 2>/dev/null)"
    rm -f ./*.o ./*.prog ./*.s
else
    echo "$seed DIFF$(for prog in $progs; do printf ' %s=%s' $prog "$(cmp -s clang.out $prog.out && echo same || echo differs)"; done)"
fi
