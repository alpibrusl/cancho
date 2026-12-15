# native_gen.sh -- the script of tests/commands/script_tests.cho for the first AArch64 code generator (docs/native-backend.md section 12, epic #840 N3).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# tests/native/gen/tricky.ll is a module of the cases that are easy to get wrong (two `phi`s that read each other, the six overflow checks at their edges, a
# result too large for registers, thirteen arguments, frames of five thousand bytes and of two megabytes, integers of 8 to 128 bits, atomics, floating point,
# a `switch`), with every instruction the generator lowers in it. tests/native/gen/tricky.s is what the generator writes for it, as assembly: the very text
# that was assembled, linked and run under qemu, where it printed tests/native/gen/tricky.out, which is what clang's build of the module prints
# (tests/native/gen_run.sh does that, where there is an AArch64 toolchain). The gate has none, so here the generator must write that text again.
cancho=$1
work=$2
. tests/commands/script_lib.sh
native="compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/lllayout.cho compiler/native/llout.cho compiler/native/llvalue.cho compiler/native/a64.cho compiler/native/a64sys.cho compiler/native/a64frame.cho compiler/native/a64call.cho compiler/native/a64gen.cho compiler/native/a64simd.cho compiler/native/a64vec.cho compiler/native/llvector.cho compiler/native/a64fn.cho compiler/native/wide.cho compiler/native/rotate.cho compiler/native/mem2reg.cho compiler/native/regs.cho compiler/native/regalloc.cho compiler/native/share.cho compiler/native/ranges.cho compiler/native/widen.cho compiler/native/opt.cho compiler/native/folding.cho compiler/native/dead.cho compiler/native/passes.cho compiler/native/reduce.cho compiler/native/ct.cho"

begin the_generator_writes_the_code_that_was_run
# shellcheck disable=SC2086
if "$cancho" build tests/native/gen_dump.cho $native --std -o "$work/dump" > "$work/build.txt" 2>&1; then
    "$work/dump" tests/native/gen/tricky.ll > "$work/tricky.s" 2> "$work/tricky.txt"
    same "$?" 0 "the status"
    same "$(cat "$work/tricky.txt")" "ok: words 1581 functions 15 relocations 73" "what it says"
    same "$(cmp -s "$work/tricky.s" tests/native/gen/tricky.s; echo $?)" 0 "the assembly against tests/native/gen/tricky.s"
else
    fail "building the dump said: $(head -c 300 "$work/build.txt")"
fi
end

# The variables of a module made values (docs/native-backend.md section 17.2): tests/native/gen/vars.ll is written as the front end writes, every local an
# `alloca` (a swap through a third variable in a loop, a diamond, nested loops, `double` and `float`, `i1`, `i8` and `i16` through a `switch`, an alloca that
# escapes beside one that does not, a pointer variable, a block no jump reaches). tests/native/gen/vars.s is the code with the pass and the values given
# registers (section 17.3) and tests/native/gen/vars-no-registers.s without either; both were assembled, linked and run under qemu by
# tests/native/gen_run.sh, where each printed tests/native/gen/vars.printed, which is what clang's build of the module prints. tricky.ll's two allocas are
# aggregates, so the pass leaves them, but its values are given registers: tests/native/gen/tricky-registers.s is that code, which was run the same way and
# printed tests/native/gen/tricky.printed, what clang's build prints.
begin the_variables_made_values_are_the_code_that_was_run
"$work/dump" tests/native/gen/vars.ll registers > "$work/vars.s" 2> "$work/vars.txt"
same "$?" 0 "the status"
same "$(cat "$work/vars.txt")" "ok: words 303 functions 10 relocations 32" "what it says with the pass"
same "$(cmp -s "$work/vars.s" tests/native/gen/vars.s; echo $?)" 0 "the assembly against tests/native/gen/vars.s"
"$work/dump" tests/native/gen/vars.ll > "$work/vars0.s" 2> "$work/vars0.txt"
same "$(cat "$work/vars0.txt")" "ok: words 722 functions 10 relocations 32" "what it says without"
same "$(cmp -s "$work/vars0.s" tests/native/gen/vars-no-registers.s; echo $?)" 0 "the assembly against tests/native/gen/vars-no-registers.s"
"$work/dump" tests/native/gen/tricky.ll registers > "$work/tricky-registers.s" 2> "$work/tricky-registers.txt"
same "$(cat "$work/tricky-registers.txt")" "ok: words 928 functions 15 relocations 73" "what it says of tricky.ll with the pass"
same "$(cmp -s "$work/tricky-registers.s" tests/native/gen/tricky-registers.s; echo $?)" 0 "tricky.ll with the pass against tests/native/gen/tricky-registers.s"
end

# A call's arguments as one parallel copy (docs/native-backend.md section 29): tests/native/gen/pcopy.ll is cycles of two and three, chains each way, an
# argument passed twice, ten arguments two of which go to the stack from registers the copy writes, doubles and a float swapped, narrow integers and a call
# through a pointer that arrives in x0. tests/native/gen/pcopy-registers.s is its code with registers; where there is an AArch64 toolchain and qemu-aarch64
# it is assembled, linked and run here, with and without the clean-ups, and prints tests/native/gen/pcopy.run, which is what clang's build of the module
# prints.
begin a_calls_arguments_are_one_parallel_copy
"$work/dump" tests/native/gen/pcopy.ll registers > "$work/pcopy.s" 2> "$work/pcopy.txt"
same "$?" 0 "the status"
same "$(cat "$work/pcopy.txt")" "ok: words 672 functions 23 relocations 64" "what it says"
same "$(cmp -s "$work/pcopy.s" tests/native/gen/pcopy-registers.s; echo $?)" 0 "the assembly against tests/native/gen/pcopy-registers.s"
if command -v qemu-aarch64 > /dev/null && command -v aarch64-linux-gnu-gcc > /dev/null && command -v clang > /dev/null && command -v python3 > /dev/null; then
    python3 tests/native/gen_data.py tests/native/gen/pcopy.ll "$work/pcopy-data.ll"
    clang --target=aarch64-linux-gnu -O1 -Wno-override-module -c "$work/pcopy-data.ll" -o "$work/pcopy-data.o"
    for mode in registers clean; do
        if [ "$mode" = clean ]; then
            "$work/dump" tests/native/gen/pcopy.ll registers counts clean > "$work/pcopy-$mode.s" 2> /dev/null
        else
            cp "$work/pcopy.s" "$work/pcopy-$mode.s"
        fi
        clang --target=aarch64-linux-gnu -c "$work/pcopy-$mode.s" -o "$work/pcopy-$mode.o"
        aarch64-linux-gnu-gcc "$work/pcopy-$mode.o" "$work/pcopy-data.o" -o "$work/pcopy-$mode" > "$work/pcopy-$mode.link" 2>&1 || fail "linking pcopy ($mode) said: $(head -c 300 "$work/pcopy-$mode.link")"
        timeout 60 qemu-aarch64 -L /usr/aarch64-linux-gnu "$work/pcopy-$mode" > "$work/pcopy-$mode.out" 2>&1
        echo "status $?" >> "$work/pcopy-$mode.out"
        same "$(cmp -s "$work/pcopy-$mode.out" tests/native/gen/pcopy.run; echo $?)" 0 "what pcopy.ll printed ($mode)"
    done
fi
end

# Checks merged into the first of their stretch, and the jump a removed check left (docs/native-backend.md sections 30.3 and 30.4):
# tests/native/gen/merge.ll has a loop that reads three elements a run (merged into one check), two reads of a static's slice whose length is loaded for
# each (merged), two checks with a store between (kept), and a last call whose third check fails after its run printed. With the checks and the
# clean-ups as the compiler runs them, 7 checks are left (10 without merging, the mask 15), and no jump goes to the next instruction; tests/native/gen/
# merge-registers.s is that code. Where there is an AArch64 toolchain and qemu-aarch64 it is run, and prints tests/native/gen/merge.run, what clang's
# build of the module prints, the trap's line and status included.
begin checks_of_a_stretch_merged_and_no_jump_to_the_next_instruction
"$work/dump" tests/native/gen/merge.ll registers counts clean > "$work/merge.s" 2> "$work/merge.txt"
same "$?" 0 "the status"
same "$(cat "$work/merge.txt")" "ok: words 201 functions 6 relocations 38 promoted 0 allocated 53 spilled 0 without 0 shared 0 again 0 folded 0 decided 0 reduced 5 removed 1 unreached 5" "what it says"
same "$(grep -c 'bl cancho_trap' "$work/merge.s")" 7 "the checks left"
same "$(grep -c '0x14000001' "$work/merge.s")" 0 "the jumps to the next instruction"
"$work/dump" tests/native/gen/merge.ll registers counts clean 15 > "$work/merge-kept.s" 2> /dev/null
same "$(grep -c 'bl cancho_trap' "$work/merge-kept.s")" 10 "the checks left when none is merged"
same "$(cmp -s "$work/merge.s" tests/native/gen/merge-registers.s; echo $?)" 0 "the assembly against tests/native/gen/merge-registers.s"
if command -v qemu-aarch64 > /dev/null && command -v aarch64-linux-gnu-gcc > /dev/null && command -v clang > /dev/null && command -v python3 > /dev/null; then
    python3 tests/native/gen_data.py tests/native/gen/merge.ll "$work/merge-data.ll"
    clang --target=aarch64-linux-gnu -O1 -Wno-override-module -c "$work/merge-data.ll" -o "$work/merge-data.o"
    clang --target=aarch64-linux-gnu -c "$work/merge.s" -o "$work/merge.o"
    aarch64-linux-gnu-gcc "$work/merge.o" "$work/merge-data.o" -o "$work/merge" > "$work/merge.link" 2>&1 || fail "linking merge said: $(head -c 300 "$work/merge.link")"
    timeout 60 qemu-aarch64 -L /usr/aarch64-linux-gnu "$work/merge" > "$work/merge.out" 2>&1
    echo "status $?" >> "$work/merge.out"
    same "$(cmp -s "$work/merge.out" tests/native/gen/merge.run; echo $?)" 0 "what merge.ll printed"
fi
end

# A value's copy before its first call (docs/native-backend.md section 31): tests/native/gen/copies.ll has a parameter and a call's result passed on in
# the register they were made in and used after the call, a straight line of blocks, and the cases that must read no copy (a call between, a second call,
# a parameter after a call, a loop, a join, nine values that want the copy's register, an `i32`); its code with registers is tests/native/gen/
# copies-registers.s, eight moves fewer than with no copies (469 words). Where there is an AArch64 toolchain and qemu-aarch64 it is run, and prints
# tests/native/gen/copies.run, what clang's build prints.
begin a_value_is_passed_from_its_copy_at_its_first_call
"$work/dump" tests/native/gen/copies.ll registers counts > "$work/copies.s" 2> "$work/copies.txt"
same "$?" 0 "the status"
same "$(cat "$work/copies.txt")" "ok: words 461 functions 18 relocations 48 promoted 0 allocated 103 spilled 0 without 0 shared 2 again 0 folded 0 decided 0 reduced 0 removed 0 unreached 0" "what it says"
same "$(cmp -s "$work/copies.s" tests/native/gen/copies-registers.s; echo $?)" 0 "the assembly against tests/native/gen/copies-registers.s"
if command -v qemu-aarch64 > /dev/null && command -v aarch64-linux-gnu-gcc > /dev/null && command -v clang > /dev/null && command -v python3 > /dev/null; then
    python3 tests/native/gen_data.py tests/native/gen/copies.ll "$work/copies-data.ll"
    clang --target=aarch64-linux-gnu -O1 -Wno-override-module -c "$work/copies-data.ll" -o "$work/copies-data.o"
    clang --target=aarch64-linux-gnu -c "$work/copies.s" -o "$work/copies.o"
    aarch64-linux-gnu-gcc "$work/copies.o" "$work/copies-data.o" -o "$work/copies" > "$work/copies.link" 2>&1 || fail "linking copies said: $(head -c 300 "$work/copies.link")"
    timeout 60 qemu-aarch64 -L /usr/aarch64-linux-gnu "$work/copies" > "$work/copies.out" 2>&1
    echo "status $?" >> "$work/copies.out"
    same "$(cmp -s "$work/copies.out" tests/native/gen/copies.run; echo $?)" 0 "what copies.ll printed"
fi
end

# A rotation by a number as one instruction (docs/native-backend.md section 33): tests/native/gen/rotate.ll has the rotations of 64 bits that
# `std.crypto.rotr64`'s copies leave (`ashr`, the mask, `shl`, `or`; `lshr` for the masked `ashr`; the mask a phi of an inlined copy whose branch folding
# decided; a shift used again after it), those of 32 bits of a value below 2^32 (`m32(x << n | x >> 32 - n)`, its mirror, one of the other; section 34's
# word cut to 32 bits first, whose cut the rotation then reads past, and a cut of 16 bits, which it must not), and shapes that are not rotations (two
# values, a mask one bit short, `ashr` unmasked, a 32-bit shape of a value with bits above 32 or not cut to 32 bits). With the clean-ups eleven are one `ror` each (`extr` of one register: 64 bits `0x93c`/`0x93d`, 32 bits `0x138`/`0x139`), and without the pass (the mask 23) none;
# tests/native/gen/rotate-registers.s is that code. Where there is an AArch64 toolchain and qemu-aarch64 both are run, and print tests/native/gen/
# rotate.run, what clang's build of the module prints.
begin a_rotation_by_a_number_is_one_ror
"$work/dump" tests/native/gen/rotate.ll registers counts clean > "$work/rotate.s" 2> "$work/rotate.txt"
same "$?" 0 "the status"
same "$(cat "$work/rotate.txt")" "ok: words 253 functions 17 relocations 35 promoted 1 allocated 75 spilled 0 without 0 shared 0 again 0 folded 1 decided 1 reduced 0 removed 36 unreached 1" "what it says"
same "$(grep -cE '\.inst 0x(93[cd]|13[89])' "$work/rotate.s")" 11 "the rotations"
"$work/dump" tests/native/gen/rotate.ll registers counts clean 23 > "$work/rotate-kept.s" 2> /dev/null
same "$(grep -cE '\.inst 0x(93[cd]|13[89])' "$work/rotate-kept.s")" 0 "the rotations without the pass"
same "$(cmp -s "$work/rotate.s" tests/native/gen/rotate-registers.s; echo $?)" 0 "the assembly against tests/native/gen/rotate-registers.s"
if command -v qemu-aarch64 > /dev/null && command -v aarch64-linux-gnu-gcc > /dev/null && command -v clang > /dev/null && command -v python3 > /dev/null; then
    python3 tests/native/gen_data.py tests/native/gen/rotate.ll "$work/rotate-data.ll"
    clang --target=aarch64-linux-gnu -O1 -Wno-override-module -c "$work/rotate-data.ll" -o "$work/rotate-data.o"
    for v in rotate rotate-kept; do
        clang --target=aarch64-linux-gnu -c "$work/$v.s" -o "$work/$v.o"
        aarch64-linux-gnu-gcc "$work/$v.o" "$work/rotate-data.o" -o "$work/$v" > "$work/$v.link" 2>&1 || fail "linking $v said: $(head -c 300 "$work/$v.link")"
        timeout 60 qemu-aarch64 -L /usr/aarch64-linux-gnu "$work/$v" > "$work/$v.out" 2>&1
        echo "status $?" >> "$work/$v.out"
        same "$(cmp -s "$work/$v.out" tests/native/gen/rotate.run; echo $?)" 0 "what $v printed"
    done
fi
end

# One instruction changed in the module is a change in what is written: the comparison above can fail.
begin a_changed_instruction_is_other_code
sed 's/^  %d = sub i64 %b, %m$/  %d = add i64 %b, %m/' tests/native/gen/tricky.ll > "$work/changed.ll"
same "$(cmp -s tests/native/gen/tricky.ll "$work/changed.ll"; echo $?)" 1 "the module was changed"
"$work/dump" "$work/changed.ll" > "$work/changed.s" 2> /dev/null
same "$(diff "$work/changed.s" tests/native/gen/tricky.s | grep -c '^[<>]')" 2 "one word differs"
end

# Every instruction and every function of LLVM's own the compiler may write (tests/native/subset.txt) is lowered or refused on purpose
# (tests/native/lowering.txt), and every one that is lowered is in the module above, so it was run, or says which test runs it (`lowered, run in`).
begin every_form_is_lowered_or_refused_and_the_lowered_ones_were_run
grep '^instruction \|^intrinsic ' tests/native/subset.txt | LC_ALL=C sort > "$work/may.txt"
grep '^instruction \|^intrinsic ' tests/native/lowering.txt | sed 's/ lowered$//; s/ lowered, run in .*$//; s/ refused .*$//' | LC_ALL=C sort > "$work/decided.txt"
same "$(diff "$work/may.txt" "$work/decided.txt" | head -3)" "" "tests/native/subset.txt against tests/native/lowering.txt"
[ "$(wc -l < "$work/may.txt" | tr -d ' ')" -gt 50 ] || fail "the list is short: $(wc -l < "$work/may.txt") forms"
"$cancho" build scripts/ll-census.cho --std -o "$work/census" > /dev/null 2>&1
"$work/census" tests/native/gen/tricky.ll 2> /dev/null | cut -f1 | grep '^instruction \|^intrinsic ' | LC_ALL=C sort > "$work/run.txt"
grep ' lowered$' tests/native/lowering.txt | sed 's/ lowered$//' | LC_ALL=C sort > "$work/lowered.txt"
same "$(LC_ALL=C comm -23 "$work/lowered.txt" "$work/run.txt" | head -3)" "" "lowered forms that are not in the module that was run"
end

# An overflow check whose flag's last use the clean-ups fold away (#931, docs/native-backend.md section 22.4): tests/native/gen/flag.ll is written with
# registers and the clean-ups, which the code before the fix refused ("generate: line 12: an instruction whose operands are not of a type ..."). The
# x86-64 generator's test (native_x64gen.sh) runs it against what clang's build prints; the AArch64 code was run so under qemu (section 22.4).
begin an_overflow_flag_folded_away_is_written
"$work/dump" tests/native/gen/flag.ll registers counts clean > "$work/flag.s" 2> "$work/flag.txt"
same "$?" 0 "the status: $(head -c 200 "$work/flag.txt")"
same "$(cut -d' ' -f1 "$work/flag.txt")" "ok:" "what it says"
end

# refused NAME WANT: the module in $work/NAME.ll is refused with WANT (the line and the reason).
refused() {
    "$work/dump" "$work/$1.ll" > "$work/$1.s" 2> "$work/$1.txt"
    same "$?" 1 "the status for $1"
    same "$(cat "$work/$1.txt")" "$2" "what is said of $1"
    same "$(wc -c < "$work/$1.s" | tr -d ' ')" 0 "what is written for $1"
}

begin what_the_generator_has_no_code_for_is_refused_with_its_line
# (an `insertelement` was the example until the hardware ciphers' forms were lowered, docs/native-ciphers.md; a product of vectors is in no module)
printf 'define i64 @f(i64 %%a) {\nentry:\n  %%v = mul <2 x i64> zeroinitializer, zeroinitializer\n  ret i64 %%a\n}\n' > "$work/vector.ll"
refused vector "generate: line 3: a vector, which the native backend has no code for"
printf 'define ptr @f(i64 %%n) {\nentry:\n  %%p = alloca i8, i64 %%n\n  ret ptr %%p\n}\n' > "$work/alloca.ll"
refused alloca "generate: line 3: an \`alloca\` whose size is not known when the program is built"
printf 'define void @f() {\nentry:\n  call void asm sideeffect "ud2", ""()\n  ret void\n}\n' > "$work/asm.ll"
refused asm "generate: line 3: inline assembly the native backend has no instruction for"
printf 'define void @f() {\nentry:\n  %%r = call i64 asm sideeffect "mrs $0, midr_el9", "=r"()\n  ret void\n}\n' > "$work/register.ll"
refused register "generate: line 3: inline assembly the native backend has no instruction for"
printf 'define i128 @f(i128 %%a, i128 %%b) {\nentry:\n  %%c = add i128 %%a, %%b\n  ret i128 %%c\n}\n' > "$work/wide.ll"
refused wide "generate: line 3: an integer wider than 64 bits used in a way the native backend has no code for"
printf 'define i64 @f(i64 %%a) {\nentry:\n  %%c = call i64 @llvm.bitreverse.i64(i64 %%a)\n  ret i64 %%c\n}\n' > "$work/intrinsic.ll"
refused intrinsic "generate: line 3: a function of LLVM's own the native backend has no code for"
printf 'define i64 @f(i64 %%a) {\nentry:\n  br label %%next\nnext:\n  %%p = phi i64 [ %%a, %%other ]\n  ret i64 %%p\nother:\n  br label %%next\n}\n' > "$work/phi.ll"
refused phi "generate: line 3: an instruction whose operands are not of a type the native backend has code for"
printf 'define void @f() {\nentry:\n  call void @llvm.nothing()\n  %%u = frobnicate i64 1\n  ret void\n}\n' > "$work/unread.ll"
refused unread "read: line 4: an instruction the native backend does not read"
# a function marked `naked` is its assembly and nothing else (docs/native-backend.md section 19): other assembly, another instruction, a jump, assembly with a value; and the
# address a function was called from is asked of the function itself only
printf 'define void @f() naked {\nentry:\n  call void asm sideeffect "ret", ""()\n  unreachable\n}\n' > "$work/naked.ll"
refused naked "generate: line 3: inline assembly the native backend has no instruction for"
printf 'define void @f(ptr %%p) naked {\nentry:\n  store i64 0, ptr %%p\n  unreachable\n}\n' > "$work/nakedstore.ll"
refused nakedstore "generate: line 3: inline assembly the native backend has no instruction for"
printf 'define void @f() naked {\nentry:\n  br label %%next\nnext:\n  unreachable\n}\n' > "$work/nakedblocks.ll"
refused nakedblocks "generate: line 3: inline assembly the native backend has no instruction for"
printf 'define void @f() naked {\nentry:\n  %%s = call i64 asm "mov $0, sp", "=r"()\n  unreachable\n}\n' > "$work/nakedvalue.ll"
refused nakedvalue "generate: line 3: inline assembly the native backend has no instruction for"
printf 'declare ptr @llvm.returnaddress(i32)\ndefine ptr @f() {\nentry:\n  %%a = call ptr @llvm.returnaddress(i32 1)\n  ret ptr %%a\n}\n' > "$work/caller.ll"
refused caller "generate: line 4: a function of LLVM's own the native backend has no code for"
end

# The modules the compiler writes for a machine with no system go through whole: the probes of the tests of that target, registers and volatile accesses in them.
begin the_probes_for_no_system_have_code
for probe in freestanding cpu cpu_registers mmio bare_heap; do
    if "$cancho" build tests/probes/$probe.cho --std --target aarch64-none-elf --emit ll -o "$work/$probe.ll" > "$work/$probe.build.txt" 2>&1; then
        "$work/dump" "$work/$probe.ll" > "$work/$probe.s" 2> "$work/$probe.txt"
        same "$?" 0 "the status for $probe"
        case "$(cat "$work/$probe.txt")" in "ok: words "*) ;; *) fail "$probe: $(cat "$work/$probe.txt")" ;; esac
    else
        fail "$probe as a module said: $(head -c 200 "$work/$probe.build.txt")"
    fi
done
# every register `Cpu` accepts is read or written in one of them: 284 instructions that name one, and the runtime's four of `tpidr_el1`, which
# reach the state of the run of the core the code runs on (docs/cores.md)
same "$(grep -c '^	\.inst 0xd5[13]' "$work/cpu_registers.s")" 288 "the reads and writes of a system register in cpu_registers"
end
