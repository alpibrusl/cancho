# native_elf.sh -- the script of tests/commands/script_tests.cho for the native backend's objects (docs/native-backend.md section 13, epic #840 N4).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# The object of tests/native/gen/tricky.ll is kept, as the bytes `od` prints (tests/native/gen/tricky.o.hex): it is the object that was linked by the system's
# linker and run under qemu, where it printed what clang's build of the module prints, and that `llvm-readelf -a` (kept beside it, tricky.readelf) and `llvm-objdump -dr`
# read with no warning. The gate has no AArch64 machine but one (stage `native`, on Linux on AArch64, is where programs built so are run), so here the
# writer must write those bytes again; and the compiler must write an object for a machine with no system from any host.
cancho=$1
work=$2
. tests/commands/script_lib.sh
# The bytes of a file, sixteen to a line, written the same way whatever `od` this machine has (they space their columns differently).
hex() { od -An -v -tx1 "$1" | tr -s ' \n' '\n\n' | grep . | awk '{ printf "%s%s", $0, (NR % 16 == 0 ? "\n" : " ") } END { if (NR % 16) print "" }'; }
native="compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/lllayout.cho compiler/native/llout.cho compiler/native/llvalue.cho compiler/native/a64.cho compiler/native/a64sys.cho compiler/native/a64frame.cho compiler/native/a64call.cho compiler/native/a64gen.cho compiler/native/a64simd.cho compiler/native/a64vec.cho compiler/native/llvector.cho compiler/native/a64fn.cho compiler/native/wide.cho compiler/native/rotate.cho compiler/native/mem2reg.cho compiler/native/regs.cho compiler/native/regalloc.cho compiler/native/share.cho compiler/native/ranges.cho compiler/native/widen.cho compiler/native/opt.cho compiler/native/folding.cho compiler/native/dead.cho compiler/native/passes.cho compiler/native/reduce.cho compiler/native/ct.cho compiler/native/elf.cho"

begin the_writer_writes_the_object_that_was_run
# shellcheck disable=SC2086
if "$cancho" build tests/native/gen_object.cho $native --std -o "$work/object" > "$work/build.txt" 2>&1; then
    "$work/object" tests/native/gen/tricky.ll > "$work/tricky.o" 2> "$work/tricky.txt"
    same "$?" 0 "the status"
    hex "$work/tricky.o" > "$work/tricky.o.hex"
    same "$(cmp -s "$work/tricky.o.hex" tests/native/gen/tricky.o.hex; echo $?)" 0 "the bytes against tests/native/gen/tricky.o.hex"
    same "$(od -An -tx1 -N4 "$work/tricky.o" | tr -d ' \n')" "7f454c46" "the magic"
    same "$(od -An -tx1 -j16 -N4 "$work/tricky.o" | tr -d ' \n')" "0100b700" "a relocatable file for AArch64"
else
    fail "building the object writer said: $(head -c 300 "$work/build.txt")"
fi
end

# One instruction changed, and one value, are other bytes: the comparison above can fail.
begin a_changed_module_is_another_object
sed 's/^  %d = sub i64 %b, %m$/  %d = add i64 %b, %m/' tests/native/gen/tricky.ll > "$work/code.ll"
"$work/object" "$work/code.ll" > "$work/code.o" 2> /dev/null
hex "$work/code.o" > "$work/code.hex"
same "$(diff "$work/code.hex" tests/native/gen/tricky.o.hex | grep -c '^<')" 1 "lines of bytes that differ for the instruction"
sed 's/^@cell = global i64 5$/@cell = global i64 6/' tests/native/gen/tricky.ll > "$work/value.ll"
"$work/object" "$work/value.ll" > "$work/value.o" 2> /dev/null
hex "$work/value.o" > "$work/value.hex"
same "$(diff "$work/value.hex" tests/native/gen/tricky.o.hex | grep -c '^<')" 1 "lines of bytes that differ for the value"
end

# From any machine, a program for a machine with no system is an object the native backend writes itself: no clang is started (the one named does not exist).
begin the_compiler_writes_an_object_for_no_system_with_no_clang
for probe in freestanding cpu mmio bare_heap; do
    "$cancho" build tests/probes/$probe.cho --std --target aarch64-none-elf --emit obj --backend native --clang /nonexistent/clang -o "$work/$probe.o" > "$work/$probe.txt" 2>&1
    same "$?" 0 "the status for $probe"
    same "$(od -An -tx1 -N4 "$work/$probe.o" 2> /dev/null | tr -d ' \n')" "7f454c46" "the magic of $probe"
    same "$(od -An -tx1 -j16 -N4 "$work/$probe.o" 2> /dev/null | tr -d ' \n')" "0100b700" "what $probe is for"
done
same "$(ls "$work" | grep -c 'native.o$\|link.log$')" 0 "nothing is left beside the objects"
# The LLVM backend's object for the same program is another file, and that one needs clang.
"$cancho" build tests/probes/freestanding.cho --std --target aarch64-none-elf --emit obj --clang /nonexistent/clang -o "$work/llvm.o" > /dev/null 2>&1
same "$?" 3 "the LLVM backend with no clang"
end

# The hashes and the ciphers (docs/native-backend.md sections 13.2 and 14, and docs/native-ciphers.md since): that the answers are the published ones is
# tests/accept/sha256.cho and its kin, which stage `native` of the gate builds and runs, and tests/commands/native_ciphers.sh.
# A program that hashes asks the processor for its SHA-256 instructions, as LLVM's does, on AArch64 and on x86-64 (docs/native-ciphers.md sections 4 and
# 13): the module the native backend is given has the hardware file itself. A program that reaches none of the ciphers has the few functions that say there
# are no instructions (`nativert.settle`), so its object is what it was before the ciphers were lowered.
begin a_program_that_hashes_asks_the_processor
"$cancho" build tests/accept/sha256.cho --std --emit ll --host linux-aarch64 -o "$work/sha.ll" > /dev/null 2>&1
case "$(grep -c 'sha256h\|<4 x i32>' "$work/sha.ll")" in 0) fail "the module for the LLVM backend has none of the instructions: the next check shows nothing" ;; esac
"$cancho" build tests/accept/sha256.cho --std --emit ll --host linux-aarch64 --backend native -o "$work/sha.native.ll" > "$work/sha.txt" 2>&1
same "$?" 0 "the status for the native backend's module"
same "$(grep -c 'llvm.aarch64.crypto.sha256h(' "$work/sha.native.ll")" "$(grep -c 'llvm.aarch64.crypto.sha256h(' "$work/sha.ll")" "the hash instructions in it, as in LLVM's"
question() { awk '/^define internal i8 @cancho_hw_sha256\(\) \{$/ { on = 1; next } on && /^}/ { exit } on { printf "%s;", $0 }' "$1"; }
same "$(question "$work/sha.native.ll")" "$(question "$work/sha.ll")" "what the question asks, as in LLVM's"
"$cancho" build tests/accept/sha256.cho --std --emit obj --host linux-aarch64 --backend native -o "$work/sha.o" > /dev/null 2>&1
same "$?" 0 "the status for its object"
same "$(od -An -tx1 -j16 -N4 "$work/sha.o" 2> /dev/null | tr -d ' \n')" "0100b700" "what the object is for"
"$cancho" build tests/accept/sha256.cho --std --emit ll --host linux -o "$work/sha.x64.llvm.ll" > /dev/null 2>&1
"$cancho" build tests/accept/sha256.cho --std --emit ll --host linux --backend native -o "$work/sha.x64.ll" > /dev/null 2>&1
case "$(grep -c 'llvm.x86.sha256rnds2(' "$work/sha.x64.llvm.ll")" in 0) fail "the module for x86-64 and the LLVM backend has none of the instructions" ;; esac
same "$(grep -c 'llvm.x86.sha256rnds2(' "$work/sha.x64.ll")" "$(grep -c 'llvm.x86.sha256rnds2(' "$work/sha.x64.llvm.ll")" "the hash instructions for x86-64, as in LLVM's"
same "$(question "$work/sha.x64.ll")" "$(question "$work/sha.x64.llvm.ll")" "what the question asks on x86-64, as in LLVM's"
"$cancho" build examples/hello.cho --std --emit ll --host linux --backend native -o "$work/hello.x64.ll" > /dev/null 2>&1
# (since `--std` brings only the library a program imports, alpibrusl/cancho#916, a program that reaches no cipher has no question at all: the few
# functions that said "no instructions" were there because a module of the library it never imported had switched the ciphers' support on)
same "$(grep -c 'cancho_hw_' "$work/hello.x64.ll")" 0 "the questions of a program that reaches no cipher, on x86-64"
"$cancho" build examples/hello.cho --std --emit ll --host linux-aarch64 --backend native -o "$work/hello.ll" > /dev/null 2>&1
same "$(grep -c '<[0-9]* x ' "$work/hello.ll")" 0 "vectors in a program that reaches no cipher"
same "$(grep -c 'cancho_hw_' "$work/hello.ll")" 0 "its questions"
end

# A program the front end refuses is refused the same way whichever backend is asked for: the backend is not reached. So tests/reject needs no native run.
begin a_refused_program_is_refused_the_same_with_either_backend
n=0
for f in tests/reject/assignment_type_mismatch.cho tests/reject/box_leaked.cho tests/reject/effect_not_propagated.cho; do
    [ -f "$f" ] || continue
    n=$((n + 1))
    "$cancho" check "$f" --output json > "$work/llvm.json" 2> /dev/null
    one=$?
    "$cancho" check "$f" --output json --backend native --host linux-aarch64 > "$work/native.json" 2> /dev/null
    same "$?" "$one" "the status for $f"
    same "$(cmp -s "$work/llvm.json" "$work/native.json"; echo $?)" 0 "what is said of $f"
done
[ "$n" -ge 1 ] || fail "none of the fixtures named here exists"
end

# Every machine the compiler builds for has the native backend's code since N15 (docs/native-macho.md section 8): macOS's is a Mach-O object, which
# native_macho.sh reads; this machine's linker cannot link it.
begin every_machine_has_code
printf 'fn main(world: World) -> [] int {\n    let Split { io, ffi, fs, heap, args } = split(world);\n    release(io);\n    release(ffi);\n    release(fs);\n    release(heap);\n    release(args);\n    return 0;\n}\n' > "$work/plain.cho"
mkdir "$work/out"
"$cancho" build "$work/plain.cho" --backend native --host darwin --emit obj -o "$work/out/plain.o" > "$work/darwin.txt" 2>&1
same "$?" 0 "the status for darwin"
same "$(od -An -tx1 -N4 "$work/out/plain.o" 2> /dev/null | tr -d ' \n')" "cffaedfe" "the magic of its object"
same "$(ls "$work/out" | wc -l | tr -d ' ')" 1 "what was written"
end
