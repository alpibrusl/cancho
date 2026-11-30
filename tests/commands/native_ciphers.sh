# native_ciphers.sh -- the script of tests/commands/script_tests.cho for the hardware ciphers through the native backend (docs/native-ciphers.md).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# compiler/runtime/crypto_aarch64_linux.ll, the AES, GHASH and SHA-256 that use the processor's instructions, is read and lowered by the native backend for
# AArch64. tests/native/gen/ciphers.s (with registers) and ciphers-no-registers.s are what the generator writes for it: the very code that ran, inside
# tests/programs/crypto_builtins_driver.cho and sha256_builtins_driver.cho built natively for linux-aarch64, under qemu-aarch64 -cpu max, where the two
# drivers answered every recorded case of tests/commands/crypto_builtins.sh and sha256_builtins.sh (docs/native-ciphers.md section 10). The gate has no
# AArch64 machine, so here the generator must write that code again.
cancho=$1
work=$2
. tests/commands/script_lib.sh
native="compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/lllayout.cho compiler/native/llout.cho compiler/native/llvalue.cho compiler/native/a64.cho compiler/native/a64sys.cho compiler/native/a64frame.cho compiler/native/a64call.cho compiler/native/a64gen.cho compiler/native/a64simd.cho compiler/native/a64vec.cho compiler/native/a64fn.cho compiler/native/wide.cho compiler/native/mem2reg.cho compiler/native/regs.cho compiler/native/regalloc.cho compiler/native/share.cho compiler/native/ranges.cho compiler/native/opt.cho compiler/native/folding.cho compiler/native/dead.cho compiler/native/passes.cho compiler/native/reduce.cho compiler/native/ct.cho"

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

# A program that calls the builtins is given the file and its code: the words of `aese v16.16b, v17.16b` and `sha256h q16, q17, v18.4s` are in its object for
# Linux and for macOS on AArch64; for x86-64 the native backend still writes the functions that say there is no hardware (section 7).
begin a_program_has_the_instructions_on_aarch64_only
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
same "$(has_word "$work/aes-x64.o" 660f38dc)" 0 "aesenc in the object for x86-64"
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
