# x86_bare.sh -- the script of tests/commands/script_tests.cho for x86-64 with no system under the program (docs/x86-bare.md): `--target x86_64-none-elf` on
# both backends, and `cpu_id`. $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# Nothing is run: the boot from UEFI to the kernel's `main` is cancho-os's. What is read is the module, the objects (their machine, and in their disassembly no
# vector or x87 register and `ud2` as the trap), the link of each at 16 MB by `ld.lld` where there is one, and the authority report.
cancho=$1
work=$2
. tests/commands/script_lib.sh

probe=tests/probes/x86_kernel.cho
# What a disassembly may not hold (docs/x86-bare.md 2.4): an `xmm`, `ymm` or `zmm` register, an MMX one, or the x87's stack.
vector='xmm|ymm|zmm|%mm[0-7]|%st\b|%st\('
dis() { objdump -d "$1" 2>/dev/null; }
linker=
if command -v ld.lld > /dev/null 2>&1; then linker=yes; fi

begin the_module_asks_cpuid_after_its_checks
if "$cancho" build "$probe" --target x86_64-none-elf --emit ll -o "$work/k.ll" > "$work/ll.txt" 2>&1; then
    same "$(grep -c 'call { i32, i32, i32, i32 } asm sideeffect "cpuid", "={ax},={bx},={cx},={dx},{ax},{cx}"(i32 %t[0-9]*, i32 %t[0-9]*)$' "$work/k.ll")" 3 "one cpuid a call of cpu_id"
    # the one function that asks (`identity`), whose only comparisons with 4 and with 2^32 - 1 are cpu_id's, each followed by its branch to the trap
    awk '/^define/ { body = "" } { body = body $0 "\n" } /^}/ { if (body ~ /"cpuid"/) printf "%s", body }' "$work/k.ll" > "$work/asks.ll"
    same "$(grep -c 'icmp ult i64 %t[0-9]*, 4$' "$work/asks.ll")" 3 "each after the check that the answers have four words"
    same "$(grep -c 'icmp ugt i64 [%t0-9]*, 4294967295$' "$work/asks.ll")" 6 "and that the leaf and the subleaf are 32 bits"
    same "$(grep -A1 'icmp ugt i64 [%t0-9]*, 4294967295$' "$work/asks.ll" | grep -c 'br i1 %t[0-9]*, label %trap')" 6 "which trap"
    same "$(grep -c 'asm sideeffect "ud2", ""()$' "$work/k.ll") $(grep -c 'udf #' "$work/k.ll")" "1 0" "the trap is x86-64's"
    same "$(grep -c '^define void @cancho_trap() noreturn noinline {$' "$work/k.ll")" 1 "and called, not written in line (the runtime of no system)"
    same "$(grep -c '^declare .*@\(malloc\|free\|fopen\|fwrite\)(' "$work/k.ll") $(grep -c '^define ptr @malloc(' "$work/k.ll")" "0 1" "no libc: the heap is the module's own"
else
    fail "--emit ll said: $(head -c 300 "$work/ll.txt")"
fi
end

# Each backend makes an ELF object for x86-64 (machine 62, `3e00` at offset 18) that keeps nothing in a vector register, and ld.lld links it at 16 MB.
begin each_backend_makes_an_object_that_links_at_16_mb
for b in llvm native; do
    if "$cancho" build "$probe" --target x86_64-none-elf --backend "$b" --emit obj -o "$work/k_$b.o" > "$work/obj_$b.txt" 2>&1; then
        same "$(od -An -tx1 -N4 "$work/k_$b.o" | tr -d ' ')" 7f454c46 "$b: an ELF object"
        same "$(od -An -tx1 -j18 -N2 "$work/k_$b.o" | tr -d ' ')" 3e00 "$b: for x86-64"
        if dis "$work/k_$b.o" > "$work/k_$b.dis" && [ -s "$work/k_$b.dis" ]; then
            same "$(grep -cE "$vector" "$work/k_$b.dis")" 0 "$b: no vector or x87 register in the code"
            same "$(grep -c 'cpuid' "$work/k_$b.dis")" 3 "$b: the three cpuid"
            # no red zone (2.3): nothing is reached below the stack pointer
            same "$(grep -cE -- '-0x[0-9a-f]+\(%rsp\)' "$work/k_$b.dis")" 0 "$b: nothing below rsp"
            [ "$(grep -c 'ud2' "$work/k_$b.dis")" -ge 1 ] || fail "$b: no ud2 in the object"
        else
            echo "x86_bare: no objdump here that reads an x86-64 object: $b's code was built and not read" >&2
        fi
        if [ -n "$linker" ]; then
            if ld.lld --gc-sections -T tests/native/asm/x86_kernel.ld "$work/k_$b.o" -o "$work/k_$b.elf" > "$work/link_$b.txt" 2>&1; then
                at=$(nm "$work/k_$b.elf" | awk '$3 == "main" { print $1 }')
                same "$(printf '%s\n' "$at" | grep -c '^00000000010[0-9a-f]\{5\}$')" 1 "$b: main is at 16 MB ($at)"
                same "$(nm -u "$work/k_$b.elf" | wc -l | tr -d ' ')" 0 "$b: nothing left undefined"
            else
                fail "$b: ld.lld said: $(head -c 300 "$work/link_$b.txt")"
            fi
        fi
        same "$(nm -u "$work/k_$b.o" | awk '{ print $NF }' | LC_ALL=C sort | tr '\n' ' ')" "__cancho_heap_end __cancho_heap_start " "$b: the object asks for the heap and nothing else"
    else
        fail "$b: --emit obj said: $(head -c 300 "$work/obj_$b.txt")"
    fi
done
[ -n "$linker" ] || echo "x86_bare: no ld.lld here: the objects were built and not linked" >&2
end

begin the_report_lists_the_addresses_and_cpuid
"$cancho" authority "$probe" --target x86_64-none-elf > "$work/auth.txt" 2>&1
same "$?" 0 "the status"
same "$(grep '^    cpu(\|^    mmio(' "$work/auth.txt" | tr -d ' \n')" 'cpu("cpuid")mmio("0x80000000..0x80400000")mmio("0x9000..0x9020")mmio("0xe0000..0x100000")' "cpuid and the three bounds"
same "$(grep -c '^    foreign code$' "$work/auth.txt")" 1 "foreign code is never touched"
same "$(grep -c 'UNBOUNDED' "$work/auth.txt")" 0 "and the program is bounded"
"$cancho" check "$probe" --target x86_64-none-elf > "$work/check.txt" 2>&1
same "$?" 0 "check takes the target"
end

# On every other target cpuid is a trap, and no cpuid is in the module (docs/x86-bare.md 3).
begin elsewhere_cpu_id_traps
for t in host aarch64-none-elf; do
    target="--target $t"
    [ "$t" = host ] && target=
    # shellcheck disable=SC2086
    if "$cancho" build "$probe" $target --emit ll -o "$work/other.ll" > "$work/other.txt" 2>&1; then
        same "$(grep -c 'cpuid' "$work/other.ll")" 0 "$t: no cpuid in the module"
    else
        fail "$t: --emit ll said: $(head -c 300 "$work/other.txt")"
    fi
done
end

# With no vector register there is no floating point (docs/x86-bare.md 2.5): a float the program reaches is refused, where it is written; one it does not reach
# is not; and the same program builds for AArch64 with no system.
begin a_float_reached_is_refused_on_this_target_alone
split='    let Split { io, ffi, fs, heap, args, out, ports, clock, signals, exec, tty, camera, mic, speaker, mmio, cpu } = split(world);
    release(io); release(ffi); release(fs); release(heap); release(args); release(out); release(ports); release(clock);
    release(signals); release(exec); release(tty); release(camera); release(mic); release(speaker); release(mmio);
    release(cpu);'
program() { printf 'edition 17;\n\n%s\n\nfn main(world: World) -> [] int {\n%s\n    return %s;\n}\n' "$1" "$split" "$2" > "$work/$3.cho"; }
program 'fn half(x: int) -> [] int {
    return truncate(float_of(x));
}' 'half(4)' builtin
program 'fn lit() -> [] float {
    return 1.5;
}

fn one() -> [] int {
    let f = lit();
    return 1;
}' 'one()' literal
program 'fn add(a: float, b: float) -> [] float {
    return a + b;
}

fn one() -> [] int {
    return 1;
}' 'one()' unreached
for p in builtin literal; do
    "$cancho" check "$work/$p.cho" --target x86_64-none-elf --output json > "$work/$p.json" 2>&1
    same "$?" 1 "$p: refused"
    same "$(grep -o '"rule": *"[a-z-]*"' "$work/$p.json" | tr -d ' ')" '"rule":"unsupported-on-target"' "$p: by the rule of the target"
    "$cancho" build "$work/$p.cho" --target aarch64-none-elf --emit obj -o "$work/$p.o" > "$work/$p.txt" 2>&1
    same "$?" 0 "$p: built for aarch64-none-elf"
done
same "$(grep -o '"line": *[0-9]*' "$work/builtin.json" | tr -d ' ')" '"line":4' "the builtin is refused on its line"
same "$(grep -o '"line": *[0-9]*' "$work/literal.json" | tr -d ' ')" '"line":4' "the literal is refused on its line"
"$cancho" build "$work/unreached.cho" --target x86_64-none-elf --emit obj -o "$work/unreached.o" > "$work/unreached.txt" 2>&1
same "$?" 0 "a float nothing reaches is not refused"
end

begin what_is_aarch64s_alone_is_refused
"$cancho" build "$probe" --target x86_64-none-elf -o "$work/x" > /dev/null 2>&1
same "$?" 2 "an object or a module, never an executable"
"$cancho" build "$probe" --target x86_64-none-elf --program --emit obj -o "$work/x" > /dev/null 2>&1
same "$?" 2 "--program is AArch64's"
"$cancho" build "$probe" --target x86_64-none-elf --backend native --layout tests/native/asm/virt_el0.layout -o "$work/x" > /dev/null 2>&1
same "$?" 2 "--layout is AArch64's"
"$cancho" run "$probe" --target x86_64-none-elf > /dev/null 2>&1
same "$?" 2 "run has nothing to run it on"
end

# x86-64's I/O ports (docs/x86-ports.md): in the module one `inb` from 0x64 and one `outb` to 0x80, the value checked first; each backend writes `in al, dx` and `out dx, al`;
# the report names both ports; on another target there is no port instruction in the module.
ports=tests/probes/x86_ports.cho
begin a_port_is_one_in_or_one_out
if "$cancho" build "$ports" --target x86_64-none-elf --emit ll -o "$work/p.ll" > "$work/p_ll.txt" 2>&1; then
    same "$(grep -c 'call i8 asm sideeffect "inb %dx, %al", "={ax},{dx}"(i16 100)$' "$work/p.ll")" 1 "one inb from 0x64"
    same "$(grep -c 'call void asm sideeffect "outb %al, %dx", "{ax},{dx}"(i8 %t[0-9]*, i16 128)$' "$work/p.ll")" 1 "one outb to 0x80"
    same "$(grep -B8 'outb %al, %dx' "$work/p.ll" | grep -c 'icmp ugt i64 [%t0-9]*, 255$')" 1 "after the check that the value is a byte"
else
    fail "--emit ll said: $(head -c 300 "$work/p_ll.txt")"
fi
for b in llvm native; do
    if "$cancho" build "$ports" --target x86_64-none-elf --backend "$b" --emit obj -o "$work/p_$b.o" > "$work/p_$b.txt" 2>&1; then
        if dis "$work/p_$b.o" > "$work/p_$b.dis" && [ -s "$work/p_$b.dis" ]; then
            # (clang may copy the two small functions into `main` as well, so at least one of each)
            inb=no; outb=no
            grep -Eq 'inb?[[:space:]]+(\()?%dx\)?, *%al' "$work/p_$b.dis" && inb=yes
            grep -Eq 'outb?[[:space:]]+%al, *(\()?%dx' "$work/p_$b.dis" && outb=yes
            same "$inb $outb" "yes yes" "$b: in al, dx and out dx, al"
        fi
    else
        fail "$b said: $(head -c 300 "$work/p_$b.txt")"
    fi
done
"$cancho" authority "$ports" --target x86_64-none-elf > "$work/p_auth.txt" 2>&1
same "$(grep '^    cpu(' "$work/p_auth.txt" | tr -d ' \n')" 'cpu("port0x64")cpu("port0x80")' "the report names the two ports"
if "$cancho" build "$ports" --target aarch64-none-elf --emit ll -o "$work/p_other.ll" > /dev/null 2>&1; then
    same "$(grep -c 'inb %dx\|outb %al' "$work/p_other.ll")" 0 "aarch64-none-elf: no port instruction, a trap"
fi
end
