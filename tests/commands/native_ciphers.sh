# native_ciphers.sh -- the script of tests/commands/script_tests.cho for the hardware ciphers through the native backend (docs/native-ciphers.md).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# compiler/runtime/crypto_aarch64_linux.ll, the AES, GHASH and SHA-256 that use the processor's instructions, is read and lowered by the native backend for
# AArch64. tests/native/gen/ciphers.s (with registers) and ciphers-no-registers.s are what the generator writes for it: the very code that ran, inside
# tests/programs/crypto_builtins_driver.cho and sha256_builtins_driver.cho built natively for linux-aarch64, under qemu-aarch64 -cpu max, where the two
# drivers answered every recorded case of tests/commands/crypto_builtins.sh and sha256_builtins.sh (docs/native-ciphers.md section 10). The gate has no
# AArch64 machine, so here the generator must write that code again.
# compiler/runtime/crypto_x86_64.ll is lowered by the x86-64 generator the same way (section 13): tests/native/gen/ciphers-x64.o.hex (with registers) and
# ciphers-x64-no-registers.o.hex are the objects it writes for the file, the code of the two drivers built natively for Linux on x86-64 and run on this
# kind of machine, where they answered every recorded case (section 14). Here the generator must write those bytes again.
cancho=$1
work=$2
. tests/commands/script_lib.sh
native="compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/lllayout.cho compiler/native/llout.cho compiler/native/llvalue.cho compiler/native/a64.cho compiler/native/a64sys.cho compiler/native/a64frame.cho compiler/native/a64call.cho compiler/native/a64gen.cho compiler/native/a64simd.cho compiler/native/a64vec.cho compiler/native/llvector.cho compiler/native/a64fn.cho compiler/native/wide.cho compiler/native/rotate.cho compiler/native/mem2reg.cho compiler/native/regs.cho compiler/native/regalloc.cho compiler/native/share.cho compiler/native/ranges.cho compiler/native/widen.cho compiler/native/opt.cho compiler/native/folding.cho compiler/native/dead.cho compiler/native/passes.cho compiler/native/reduce.cho compiler/native/ct.cho"

x64native="compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/lllayout.cho compiler/native/llout.cho compiler/native/llvalue.cho compiler/native/llvector.cho compiler/native/mem2reg.cho compiler/native/regs.cho compiler/native/regalloc.cho compiler/native/share.cho compiler/native/ranges.cho compiler/native/widen.cho compiler/native/opt.cho compiler/native/folding.cho compiler/native/dead.cho compiler/native/passes.cho compiler/native/reduce.cho compiler/native/ct.cho compiler/native/x64.cho compiler/native/x64simd.cho compiler/native/x64emit.cho compiler/native/x64frame.cho compiler/native/x64call.cho compiler/native/x64vec.cho compiler/native/x64gen.cho compiler/native/x64fn.cho compiler/native/wide.cho compiler/native/rotate.cho compiler/native/elf.cho"
# The bytes of a file, sixteen to a line, written the same way whatever `od` this machine has.
hex() { od -An -v -tx1 "$1" | tr -s ' \n' '\n\n' | grep . | awk '{ printf "%s%s", $0, (NR % 16 == 0 ? "\n" : " ") } END { if (NR % 16) print "" }'; }

begin the_generator_writes_the_cipher_code_that_was_run
# shellcheck disable=SC2086
if "$cancho" build tests/native/gen_dump.cho $native --std -o "$work/dump" > "$work/build.txt" 2>&1; then
    "$work/dump" compiler/runtime/crypto_aarch64_linux.ll registers > "$work/ciphers.s" 2> "$work/ciphers.txt"
    same "$?" 0 "the status"
    same "$(cat "$work/ciphers.txt")" "ok: words 4861 functions 21 relocations 40" "what it says"
    same "$(cmp -s "$work/ciphers.s" tests/native/gen/ciphers.s; echo $?)" 0 "the code against tests/native/gen/ciphers.s"
    "$work/dump" compiler/runtime/crypto_aarch64_linux.ll > "$work/ciphers0.s" 2> "$work/ciphers0.txt"
    same "$(cat "$work/ciphers0.txt")" "ok: words 7056 functions 21 relocations 40" "what it says without registers"
    same "$(cmp -s "$work/ciphers0.s" tests/native/gen/ciphers-no-registers.s; echo $?)" 0 "the code against tests/native/gen/ciphers-no-registers.s"
    # Darwin's file asks its question with sysctlbyname and is the same file otherwise: the same code but for the two questions.
    "$work/dump" compiler/runtime/crypto_aarch64_darwin.ll registers > "$work/darwin.s" 2> "$work/darwin.txt"
    same "$(cat "$work/darwin.txt")" "ok: words 4962 functions 21 relocations 47" "what it says of Darwin's"
    sed -n '/^cancho_aes1:/,$p' "$work/ciphers.s" | sed '/^cancho_hw_sha256:/,/^cancho_sha256_rounds:/d' > "$work/linux.body"
    sed -n '/^cancho_aes1:/,$p' "$work/darwin.s" | sed '/^cancho_hw_sha256:/,/^cancho_sha256_rounds:/d' > "$work/darwin.body"
    same "$(cmp -s "$work/linux.body" "$work/darwin.body"; echo $?)" 0 "the ciphers' code for Linux and for Darwin"
else
    fail "building the dump said: $(head -c 300 "$work/build.txt")"
fi
end

begin the_x86_64_generator_writes_the_cipher_code_that_was_run
# shellcheck disable=SC2086
if "$cancho" build tests/native/x64_object.cho $x64native --std -o "$work/object" > "$work/build-x64.txt" 2>&1; then
    "$work/object" compiler/runtime/crypto_x86_64.ll registers > "$work/x64.o" 2> "$work/x64.txt"
    same "$?" 0 "the status"
    same "$(sed 's/ promoted.*//' "$work/x64.txt")" "ok: bytes 33574 functions 21 relocations 34" "what it says"
    hex "$work/x64.o" > "$work/x64.o.hex"
    same "$(cmp -s "$work/x64.o.hex" tests/native/gen/ciphers-x64.o.hex; echo $?)" 0 "the object against tests/native/gen/ciphers-x64.o.hex"
    "$work/object" compiler/runtime/crypto_x86_64.ll > "$work/x640.o" 2> "$work/x640.txt"
    same "$(cat "$work/x640.txt")" "ok: bytes 40203 functions 21 relocations 34" "what it says without registers"
    hex "$work/x640.o" > "$work/x640.o.hex"
    same "$(cmp -s "$work/x640.o.hex" tests/native/gen/ciphers-x64-no-registers.o.hex; echo $?)" 0 "the object against tests/native/gen/ciphers-x64-no-registers.o.hex"
else
    fail "building the object writer said: $(head -c 300 "$work/build-x64.txt")"
fi
end

# cpuid writes rbx, which a callee keeps (section 13.3): tests/native/gen/cpuid.ll keeps values in rbx across calls of functions that ask it. Where there is
# the machine, its objects with registers and without are linked and run, and print what clang's build prints on the same processor.
begin cpuid_keeps_the_callers_registers
"$work/object" tests/native/gen/cpuid.ll registers > "$work/cpuid-r.o" 2> /dev/null
same "$?" 0 "the status with registers"
"$work/object" tests/native/gen/cpuid.ll > "$work/cpuid.o" 2> /dev/null
same "$?" 0 "the status without"
if [ "$(uname -sm)" = "Linux x86_64" ]; then
    if clang -O0 -Wno-override-module tests/native/gen/cpuid.ll -o "$work/cpuid-clang" > "$work/cpuid.link" 2>&1 && clang "$work/cpuid-r.o" -o "$work/cpuid-r" >> "$work/cpuid.link" 2>&1 && clang "$work/cpuid.o" -o "$work/cpuid" >> "$work/cpuid.link" 2>&1; then
        "$work/cpuid-clang" > "$work/cpuid-clang.out"
        same "$("$work/cpuid-r")" "$(cat "$work/cpuid-clang.out")" "what the build with registers prints"
        same "$("$work/cpuid")" "$(cat "$work/cpuid-clang.out")" "what the build without prints"
    else
        fail "linking cpuid.ll said: $(head -c 300 "$work/cpuid.link")"
    fi
fi
end

# The cipher module branches on lengths and counters only (docs/native-ciphers.md section 6): the lowering of its vectors adds no branch, so the conditional
# branches of the code (`b.cond`, `cbz`, `cbnz`, `tbz`, `tbnz`) are as many as the module's conditional `br`s, with registers and without.
begin the_lowering_of_the_vectors_adds_no_branch
count_branches() {
    python3 -c 'import re, sys
words = [int(w, 16) for w in re.findall(r"\.inst 0x([0-9a-f]{8})", open(sys.argv[1]).read())]
print(sum(1 for w in words if (w & 0xff000010) == 0x54000000 or (w & 0x7e000000) in (0x34000000, 0x36000000)))' "$1"
}
brs=$(grep -c '^ *br i1 ' compiler/runtime/crypto_aarch64_linux.ll)
same "$brs" 17 "the module's conditional br"
same "$(count_branches "$work/ciphers.s")" "$brs" "the conditional branches of the code with registers"
same "$(count_branches "$work/ciphers0.s")" "$brs" "the conditional branches of the code without"
end

# The same for x86-64 (section 13): its file has as many conditional `br`s, and the code as many conditional jumps (`jcc`; `cmov` and `setcc` are not
# branches). Counted from a disassembly where there is a disassembler of x86-64; the objects' bytes, held above, are the code that was counted.
begin the_x86_64_lowering_of_the_vectors_adds_no_branch
same "$(grep -c '^ *br i1 ' compiler/runtime/crypto_x86_64.ll)" 17 "the x86-64 module's conditional br"
dis=
for d in llvm-objdump objdump; do
    if command -v $d > /dev/null 2>&1 && $d -d "$work/x64.o" > /dev/null 2>&1; then dis=$d; break; fi
done
if [ -n "$dis" ]; then
    jumps() { $dis -d --no-show-raw-insn "$1" | awk '$2 ~ /^j/ && $2 != "jmp" && $2 != "jmpq" { n++ } END { print n + 0 }'; }
    same "$(jumps "$work/x64.o")" 17 "the conditional jumps of the code with registers"
    same "$(jumps "$work/x640.o")" 17 "the conditional jumps of the code without"
fi
end

# A program that calls the builtins is given the file and its code: the words of `aese v16.16b, v17.16b` and `sha256h q16, q17, v18.4s` are in its object for
# Linux and for macOS on AArch64, and the bytes of `aesenc xmm0, xmm1` and `sha256rnds2 xmm1, xmm2` in its object for Linux on x86-64 (section 13).
begin a_program_has_the_instructions
has_word() { od -An -v -tx1 "$1" | tr -d ' \n' | grep -c "$2"; }
for host in linux-aarch64 darwin; do
    if "$cancho" build tests/programs/crypto_builtins_driver.cho --std --backend native --host $host --emit obj -o "$work/aes-$host.o" > "$work/aes-$host.txt" 2>&1; then
        same "$(has_word "$work/aes-$host.o" 304a284e)" 1 "aese in the object for $host"
    else
        fail "building for $host said: $(head -c 300 "$work/aes-$host.txt")"
    fi
    if "$cancho" build tests/programs/sha256_builtins_driver.cho --std --backend native --host $host --emit obj -o "$work/sha-$host.o" > "$work/sha-$host.txt" 2>&1; then
        same "$(has_word "$work/sha-$host.o" 3042125e)" 1 "sha256h in the object for $host"
    else
        fail "building for $host said: $(head -c 300 "$work/sha-$host.txt")"
    fi
done
"$cancho" build tests/programs/crypto_builtins_driver.cho --std --backend native --host linux --emit obj -o "$work/aes-x64.o" > /dev/null 2>&1
same "$?" 0 "the status for x86-64"
same "$(has_word "$work/aes-x64.o" 660f38dcc1)" 1 "aesenc in the object for x86-64"
"$cancho" build tests/programs/sha256_builtins_driver.cho --std --backend native --host linux --emit obj -o "$work/sha-x64.o" > /dev/null 2>&1
same "$?" 0 "the status of SHA-256's for x86-64"
same "$(has_word "$work/sha-x64.o" 0f38cbca)" 1 "sha256rnds2 in the object for x86-64"
end

# refused NAME WANT: the module in $work/NAME.ll is refused with WANT (the line and the reason), and nothing is written.
refused() {
    "$work/dump" "$work/$1.ll" > "$work/$1.s" 2> "$work/$1.txt"
    same "$?" 1 "the status for $1"
    same "$(cat "$work/$1.txt")" "$2" "what is said of $1"
    same "$(wc -c < "$work/$1.s" | tr -d ' ')" 0 "what is written for $1"
}

# What the module does not have is refused with its line, never guessed at: a compare of vectors, an index that is not a number, a mask that is not one,
# a shift by lanes that differ, a vector of floating point, a vector too large for one register passed to a function.
begin a_vector_form_the_ciphers_do_not_have_is_refused
v="a vector, which the native backend has no code for"
printf 'define i16 @f(<16 x i8> %%a) {\nentry:\n  %%c = icmp eq <16 x i8> %%a, zeroinitializer\n  %%m = bitcast <16 x i1> %%c to i16\n  ret i16 %%m\n}\n' > "$work/compare.ll"
refused compare "generate: line 3: $v"
printf 'define i64 @f(<2 x i64> %%a, i32 %%i) {\nentry:\n  %%e = extractelement <2 x i64> %%a, i32 %%i\n  ret i64 %%e\n}\n' > "$work/index.ll"
refused index "generate: line 3: $v"
printf 'define <2 x i64> @f(<2 x i64> %%a) {\nentry:\n  %%s = shl <2 x i64> %%a, <i64 1, i64 2>\n  ret <2 x i64> %%s\n}\n' > "$work/lanes.ll"
refused lanes "generate: line 3: $v"
printf 'define <2 x double> @f(<2 x double> %%a) {\nentry:\n  %%s = fadd <2 x double> %%a, %%a\n  ret <2 x double> %%s\n}\n' > "$work/float.ll"
refused float "generate: line 3: an instruction whose operands are not of a type the native backend has code for"
printf 'define i64 @f(<8 x i64> %%a) {\nentry:\n  ret i64 0\n}\n' > "$work/wide.ll"
refused wide "generate: line 3: $v"
end

# x86-64 refuses what it does not have the same way, and a shift of lanes of eight bits, which it has no instruction for (nor the file any).
begin a_vector_form_x86_64_does_not_have_is_refused
v="a vector, which the native backend has no code for"
for n in compare index lanes wide; do
    "$work/object" "$work/$n.ll" > "$work/x64-$n.o" 2> "$work/x64-$n.txt"
    same "$?" 1 "the status for $n on x86-64"
    same "$(cat "$work/x64-$n.txt")" "generate: line 3: $v" "what is said of $n on x86-64"
done
printf 'define <16 x i8> @f(<16 x i8> %%a) {\nentry:\n  %%s = shl <16 x i8> %%a, <i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1, i8 1>\n  ret <16 x i8> %%s\n}\n' > "$work/bytes.ll"
"$work/object" "$work/bytes.ll" > "$work/x64-bytes.o" 2> "$work/x64-bytes.txt"
same "$?" 1 "the status for a shift of bytes on x86-64"
same "$(cat "$work/x64-bytes.txt")" "generate: line 3: $v" "what is said of a shift of bytes on x86-64"
end
