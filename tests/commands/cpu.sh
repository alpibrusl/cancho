# cpu.sh -- the script of tests/commands/script_tests.cho for `Cpu` (docs/cpu.md): the processor's own registers, as a capability.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# There is no bare AArch64 machine to run the probe on here, so what is read is the module (one instruction a builtin, the register in it) and the authority report.
# That the registers are the right ones is seen on a kernel: alpibrusl/cancho-os boots in QEMU with its timer, MMU and fault report written on these builtins.
cancho=$1
work=$2
. tests/commands/script_lib.sh

begin a_register_is_read_and_written_by_one_instruction_that_names_it
if "$cancho" build tests/probes/cpu.cho --target aarch64-none-elf --emit ll -o "$work/cpu.ll" > "$work/ll.txt" 2>&1; then
    same "$(grep -c 'call i64 asm sideeffect "mrs $0, cntvct_el0", "=r"()$' "$work/cpu.ll")" 1 "the read of the counter"
    same "$(grep -c 'call i64 asm sideeffect "mrs $0, cntfrq_el0", "=r"()$' "$work/cpu.ll")" 1 "the read of its frequency"
    same "$(grep -c 'call void asm sideeffect "msr cntv_tval_el0, $0\\0Aisb", "r"(i64 %t[0-9]*)$' "$work/cpu.ll")" 1 "a write, and the isb that makes it hold"
    same "$(grep -c 'call void asm sideeffect "wfi", ""()$' "$work/cpu.ll")" 1 "the wait"
    same "$(grep -c 'call void asm sideeffect "tlbi vmalle1\\0Adsb nsh\\0Aisb", ""()$' "$work/cpu.ll")" 1 "the flush"
    same "$(grep 'asm sideeffect "m[rs][rs] ' "$work/cpu.ll" | grep -vc 'tpidr_el1')" 4 "and no other register"
    # but the runtime's own: the state of the run is found through `tpidr_el1`, read by three functions and set by `main` (docs/cores.md)
    same "$(grep -c 'asm sideeffect "m[rs][rs] .*tpidr_el1' "$work/cpu.ll")" 4 "the runtime's reads and write of tpidr_el1"
    # the way down to a program (docs/cpu.md section 7): one call, after the check that the registers are 102 words, and the two functions written once
    same "$(grep -c 'call i64 @cancho_el0_run(ptr %t[0-9]*)$' "$work/cpu.ll")" 1 "the way down is one call"
    same "$(grep -B8 'call i64 @cancho_el0_run(ptr %t' "$work/cpu.ll" | grep -c 'icmp ult i64 %t[0-9]*, 102$')" 1 "after the check of the registers' length"
    same "$(grep -c '^define i64 @cancho_el0_run(ptr %regs) naked noinline {$' "$work/cpu.ll") $(grep -c '^define void @cancho_el0_left() naked noinline {$' "$work/cpu.ll")" "1 1" "the two functions of it"
    same "$(grep -c 'msr spsr_el1, x1\\0A.*\\0Aeret", ""()$' "$work/cpu.ll")" 1 "the one eret, after the flags are set"
else
    fail "--emit ll said: $(head -c 300 "$work/ll.txt")"
fi
end

begin the_report_names_each_register_and_no_foreign_code
"$cancho" authority tests/probes/cpu.cho > "$work/auth.txt" 2>&1
same "$?" 0 "the status"
same "$(grep '^    cpu(' "$work/auth.txt" | tr -d ' \n')" 'cpu("cntfrq_el0")cpu("cntv_ctl_el0")cpu("cntv_tval_el0")cpu("cntvct_el0")cpu("el0")cpu("tlbi_vmalle1")cpu("wfi")' "the registers, the instructions and the way down"
same "$(grep -c '^    foreign code$' "$work/auth.txt")" 1 "foreign code is never touched"
same "$(grep -c 'UNBOUNDED' "$work/auth.txt")" 0 "and the program is bounded"
end

# Another machine has other registers, and a program under a system is not let near them: the access is a trap, and none of the assembly is in the module.
begin on_another_target_an_access_traps
if "$cancho" build tests/probes/cpu.cho --emit ll -o "$work/host.ll" > "$work/hostll.txt" 2>&1; then
    same "$(grep -c 'mrs \|msr \|wfi\|tlbi\|eret\|cancho_el0' "$work/host.ll")" 0 "no AArch64 instruction in the module for this machine"
else
    fail "--emit ll for this machine said: $(head -c 300 "$work/hostll.txt")"
fi
if "$cancho" build tests/probes/cpu.cho -o "$work/hosted" > "$work/hosted.txt" 2>&1; then
    # (In a shell of its own, which is the one that says how the program died.)
    sh -c '"$1"; echo $? > "$2"' sh "$work/hosted" "$work/hosted.status" > /dev/null 2>&1
    case $(cat "$work/hosted.status") in
        0) fail "the hosted probe ran to the end" ;;
    esac
else
    fail "the build for this machine said: $(head -c 300 "$work/hosted.txt")"
fi
end

# The table of registers (`compiler/bare.cho`) is the compiler's word on which exist. The assembler's is asked here: a probe reads or writes each one, and builds.
begin every_register_the_compiler_lists_is_one_the_assembler_has
sed -n 's/^    return " \(.*\) ";$/\1/p' compiler/bare.cho | tr ' ' '\n' | LC_ALL=C sort > "$work/listed.txt"
grep '^fn all' tests/probes/cpu_registers.cho | grep -o 'cpu("[a-z0-9_]*")' | sed 's/cpu("\(.*\)")/\1/' | LC_ALL=C sort > "$work/probed.txt"
same "$(cmp -s "$work/listed.txt" "$work/probed.txt"; echo $?)" 0 "the probe names every register of the table and no other"
same "$(wc -l < "$work/listed.txt" | tr -d ' ')" 171 "how many there are"
same "$(LC_ALL=C uniq -d "$work/listed.txt" | wc -l | tr -d ' ')" 0 "none is listed twice"
if ! "$cancho" build tests/probes/cpu_registers.cho --target aarch64-none-elf --emit obj -o "$work/regs.o" > "$work/regs.txt" 2>&1; then
    fail "the assembler said: $(grep -m1 'error' "$work/regs.txt" | head -c 300)"
fi
end
