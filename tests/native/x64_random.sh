#!/bin/sh
# x64_random.sh -- one module of tests/native/regalloc_random.py (or share_random.py, GEN=share) built three ways and run on Linux on x86-64
# (docs/native-x64.md section 14): by clang, and by the native backend's x86-64 code generator with the variables made values, the clean-ups run and the
# values given registers, and without (`--no-registers`), each linked by clang and run natively. The x86-64 counterpart of tests/native/regalloc_random.sh;
# not a test of the gate. Prints `SEED same N` (N lines printed, the same by all three) or `SEED DIFF ...`, and keeps the files of a difference in WORK.
#
#   tests/native/x64_random.sh X64_OBJECT SEED [FUNCTIONS [WORK]]
#   seq 1 100 | xargs -P 3 -I{} sh tests/native/x64_random.sh X64_OBJECT {} 50 /tmp/x64-random
#
# X64_OBJECT is tests/native/x64_object.cho built with compiler/native/*.cho (the command is at its head). With GEN=vector the module is one of
# tests/native/vector_random.py's for x86-64 (the hardware ciphers' forms, docs/native-ciphers.md section 13). With INLINE=EXE (tests/native/inline_dump.cho
# built) the module is also written with its functions of at most LIMIT (default 64) instructions copied into their callers, and that text is built by
# clang and by the generator with registers: five builds that must print the same.
object=$1; seed=$2; count=${3:-50}; top=${4:-${TMPDIR:-/tmp}/x64-random}
here=$(cd "$(dirname "$0")" && pwd)
work=$top/$seed
mkdir -p "$work"
cd "$work" || exit 1
VECTOR_ARCH=x86_64 python3 "$here/${GEN:-regalloc}_random.py" "$seed" "$count" module.ll
clang -O0 -Wno-override-module module.ll -o clang.prog -lm 2> clang.err || { echo "$seed DIFF clang: $(head -c 200 clang.err)"; exit 0; }
"$object" module.ll registers > registers.o 2> registers.txt || { echo "$seed DIFF registers: $(cat registers.txt)"; exit 0; }
"$object" module.ll > none.o 2> none.txt || { echo "$seed DIFF none: $(cat none.txt)"; exit 0; }
clang registers.o -o registers.prog -lm
clang none.o -o none.prog -lm
progs="clang registers none"
if [ -n "$INLINE" ]; then
    "$INLINE" module.ll "${LIMIT:-64}" > inl.ll 2> inl.txt || { echo "$seed DIFF inline: $(cat inl.txt)"; exit 0; }
    clang -O0 -Wno-override-module inl.ll -o clang-inl.prog -lm 2> clang-inl.err || { echo "$seed DIFF clang-inl: $(head -c 200 clang-inl.err)"; exit 0; }
    "$object" inl.ll registers > inl.o 2> inl-registers.txt || { echo "$seed DIFF inl: $(cat inl-registers.txt)"; exit 0; }
    clang inl.o -o inl.prog -lm
    progs="$progs clang-inl inl"
fi
for prog in $progs; do
    timeout 60 ./$prog.prog > $prog.out 2>&1
    echo "[status $?]" >> $prog.out
done
same=yes
for prog in $progs; do
    cmp -s clang.out $prog.out || same=no
done
if [ $same = yes ]; then
    echo "$seed same $(($(wc -l < clang.out) - 1)) $(cat registers.txt) $(cat inl.txt 2>/dev/null)"
    rm -f ./*.o ./*.prog
else
    echo "$seed DIFF$(for prog in $progs; do printf ' %s=%s' $prog "$(cmp -s clang.out $prog.out && echo same || echo differs)"; done)"
fi
