# native_macho.sh -- the script of tests/commands/script_tests.cho for the Mach-O objects of the native backend (docs/native-macho.md, epic #840 N15).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# The object of tests/native/gen/tricky.ll for macOS is kept as the bytes `od` prints (tests/native/gen/tricky-macho.o.hex, and with registers
# tricky-macho-registers.o.hex): the generator must write those bytes again. What can read a Mach-O file reads them where it is (`llvm-otool` and
# `llvm-objdump`, or the system's `otool` on a Mac) with no complaint; clang's object of the same module, where clang can write one for macOS, calls the same
# functions and defines the same names; `ld64.lld`, where it is, links each object against a libSystem that is a list of names; and on a Mac on AArch64 the
# three modules are linked by the system's linker and run, and print what clang's build of them prints (tests/native/gen/*.run). Elsewhere the bytes, the
# readers and the link are the test: this machine cannot run macOS's code.
cancho=$1
work=$2
. tests/commands/script_lib.sh
hex() { od -An -v -tx1 "$1" | tr -s ' \n' '\n\n' | grep . | awk '{ printf "%s%s", $0, (NR % 16 == 0 ? "\n" : " ") } END { if (NR % 16) print "" }'; }
native="compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/lllayout.cho compiler/native/llout.cho compiler/native/llvalue.cho compiler/native/mem2reg.cho compiler/native/regs.cho compiler/native/regalloc.cho compiler/native/share.cho compiler/native/ranges.cho compiler/native/widen.cho compiler/native/opt.cho compiler/native/folding.cho compiler/native/dead.cho compiler/native/passes.cho compiler/native/reduce.cho compiler/native/ct.cho compiler/native/a64.cho compiler/native/a64sys.cho compiler/native/a64frame.cho compiler/native/a64call.cho compiler/native/a64gen.cho compiler/native/a64simd.cho compiler/native/a64vec.cho compiler/native/llvector.cho compiler/native/a64fn.cho compiler/native/wide.cho compiler/native/rotate.cho compiler/native/elf.cho compiler/native/macho.cho"
# The first of the names that is a command here, or nothing.
tool() { for t in "$@"; do command -v "$t" > /dev/null 2>&1 && { echo "$t"; return; }; done; }
otool=$(tool llvm-otool llvm-otool-18 llvm-otool-19 llvm-otool-20 otool)
objdump=$(tool llvm-objdump llvm-objdump-18 llvm-objdump-19 llvm-objdump-20)
# A Mac's `objdump` is LLVM's; elsewhere it may be GNU's, which reads no Mach-O.
[ -z "$objdump" ] && [ "$(uname -s)" = Darwin ] && objdump=$(tool objdump)
nm=$(tool llvm-nm llvm-nm-18 llvm-nm-19 llvm-nm-20 nm)
lld=$(tool ld64.lld ld64.lld-18 ld64.lld-19 ld64.lld-20)
# read FILE: what the readers say of it, if anything (each must say nothing on its standard error, and succeed).
read_object() {
    if [ -n "$otool" ]; then
        "$otool" -l "$1" > "$work/otool.txt" 2> "$work/otool.err" || fail "$otool -l failed on $1"
        [ -s "$work/otool.err" ] && fail "$otool -l said of $1: $(head -c 200 "$work/otool.err")"
    fi
    if [ -n "$objdump" ]; then
        "$objdump" --macho -d -r "$1" > "$work/objdump.txt" 2> "$work/objdump.err" || fail "$objdump -dr failed on $1"
        [ -s "$work/objdump.err" ] && fail "$objdump said of $1: $(head -c 200 "$work/objdump.err")"
        # x18 is the platform's: no instruction names it.
        same "$(grep -cE '\b[xw]18\b' "$work/objdump.txt")" 0 "instructions of $1 that name x18"
    fi
}
# tbd DIR OBJECT...: a libSystem for ld64.lld that is the names the objects leave to it.
tbd() {
    mkdir -p "$1/usr/lib"
    d=$1
    shift
    names=$(for o in "$@"; do "$nm" -u "$o"; done | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g')
    printf -- "--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-macos ]\ninstall-name: '/usr/lib/libSystem.B.dylib'\ncurrent-version: 1319\nexports:\n  - targets: [ arm64-macos ]\n    symbols: [ %s, dyld_stub_binder ]\n...\n" "$names" > "$d/usr/lib/libSystem.tbd"
}

begin the_writer_writes_the_object_kept
# shellcheck disable=SC2086
if "$cancho" build tests/native/macho_object.cho $native --std -o "$work/object" > "$work/build.txt" 2>&1; then
    "$work/object" tests/native/gen/tricky.ll > "$work/tricky.o" 2> "$work/tricky.txt"
    same "$?" 0 "the status"
    same "$(cat "$work/tricky.txt")" "ok: words 1583 functions 15 relocations 73" "what it says"
    hex "$work/tricky.o" > "$work/tricky.o.hex"
    same "$(cmp -s "$work/tricky.o.hex" tests/native/gen/tricky-macho.o.hex; echo $?)" 0 "the bytes against tests/native/gen/tricky-macho.o.hex"
    same "$(od -An -tx1 -N8 "$work/tricky.o" | tr -d ' \n')" "cffaedfe0c000001" "MH_MAGIC_64 and CPU_TYPE_ARM64"
    same "$(od -An -tx1 -j12 -N4 "$work/tricky.o" | tr -d ' \n')" "01000000" "MH_OBJECT"
    "$work/object" tests/native/gen/tricky.ll registers > "$work/tricky-r.o" 2> "$work/tricky-r.txt"
    same "$?" 0 "the status with registers"
    hex "$work/tricky-r.o" > "$work/tricky-r.o.hex"
    same "$(cmp -s "$work/tricky-r.o.hex" tests/native/gen/tricky-macho-registers.o.hex; echo $?)" 0 "the bytes against tests/native/gen/tricky-macho-registers.o.hex"
    for m in vars narrow; do
        "$work/object" tests/native/gen/$m.ll > "$work/$m.o" 2> /dev/null
        same "$?" 0 "the status of $m.ll"
        "$work/object" tests/native/gen/$m.ll registers > "$work/$m-r.o" 2> /dev/null
        same "$?" 0 "the status of $m.ll with registers"
    done
else
    fail "building the object writer said: $(head -c 300 "$work/build.txt")"
fi
end

# One instruction changed is other bytes: the comparison above can fail.
begin a_changed_module_is_another_object
sed 's/^  %d = sub i64 %b, %m$/  %d = add i64 %b, %m/' tests/native/gen/tricky.ll > "$work/code.ll"
"$work/object" "$work/code.ll" > "$work/code.o" 2> /dev/null
hex "$work/code.o" > "$work/code.hex"
same "$(diff "$work/code.hex" tests/native/gen/tricky-macho.o.hex | grep -c '^<')" 1 "lines of bytes that differ for the instruction"
end

begin the_readers_read_every_object
for m in tricky tricky-r vars vars-r narrow narrow-r; do
    read_object "$work/$m.o"
done
# The calls of `show` to `printf`: the value past the format is stored at `[sp]`, as clang's object for macOS stores it, and not passed in `x1`.
if [ -n "$objdump" ]; then
    "$objdump" --macho -d "$work/tricky.o" | awk '/^_show:/ { on = 1; next } /^_/ { on = 0 } on' > "$work/show.txt"
    same "$(grep -c 'str	x15, \[sp\]$' "$work/show.txt")" 1 "the variadic argument stored at the stack pointer"
    same "$(grep -c 'ldr	x1,' "$work/show.txt")" 0 "the variadic argument in x1"
fi
end

# A program of the compiler for macOS, from any machine: an object the readers read, whose names left to the linker are the C library's, each with its underscore.
begin the_compiler_writes_objects_for_macos
for f in tests/accept/arithmetic.cho tests/accept/sha256.cho examples/hello.cho; do
    n=$(basename "$f" .cho)
    "$cancho" build "$f" --std --backend native --host darwin --emit obj --clang /nonexistent/clang -o "$work/$n-mac.o" > "$work/$n.txt" 2>&1
    same "$?" 0 "the status for $f"
    same "$(od -An -tx1 -N8 "$work/$n-mac.o" 2> /dev/null | tr -d ' \n')" "cffaedfe0c000001" "what the object of $f is"
    read_object "$work/$n-mac.o"
    if [ -n "$nm" ]; then
        same "$("$nm" -u "$work/$n-mac.o" | grep -vc '^_')" 0 "names left to the linker with no underscore in $f"
        same "$("$nm" -u "$work/$n-mac.o" | grep -c 'cancho\|lexs\|llvm')" 0 "names of the program or of LLVM left to the linker in $f"
    fi
done
end

# Clang's object of the same module for macOS calls the same functions of the module and of the library (but `memset`, which this backend writes as a loop)
# and defines the same names (a private one is `l_NAME` there and `_NAME` here: section 3 of the document).
begin clangs_object_calls_and_defines_the_same
if [ -n "$objdump" ] && [ -n "$nm" ] && clang -target arm64-apple-macos11 -Wno-override-module -c tests/native/gen/tricky.ll -o "$work/clang.o" > /dev/null 2>&1; then
    calls() { "$objdump" --macho -r "$1" | awk '/^Relocation information \(__TEXT,__text\)/ { on = 1; next } /^Relocation information/ { on = 0 } on && $5 == "BR26" { print $NF }' | grep -v '^_memset$' | sort -u; }
    same "$(calls "$work/clang.o")" "$(calls "$work/tricky.o")" "the functions called"
    defined() { "$nm" "$1" | awk '$(NF - 1) != "U" && $NF !~ /^ltmp/ { print $NF }' | sed 's/^l_/_/' | sort; }
    same "$(defined "$work/clang.o")" "$(defined "$work/tricky.o")" "the names defined"
    same "$("$nm" -u "$work/clang.o" | grep -v '^_memset$')" "$("$nm" -u "$work/tricky.o")" "the names left to the linker"
fi
end

# Where ld64.lld is, each object links, the stubs of the C library made by the linker from the calls.
begin the_objects_link
if [ -n "$lld" ] && [ -n "$nm" ]; then
    tbd "$work/sdk" "$work"/*.o
    for o in tricky tricky-r vars narrow arithmetic-mac sha256-mac hello-mac; do
        "$lld" -arch arm64 -platform_version macos 13.0 13.0 -syslibroot "$work/sdk" -lSystem "$work/$o.o" -o "$work/$o.linked" > "$work/$o.lld" 2>&1 || fail "ld64.lld on $o said: $(head -c 300 "$work/$o.lld")"
    done
fi
end

begin the_objects_run_as_clangs_build_does
if [ "$(uname -sm)" = "Darwin arm64" ]; then
    for m in tricky vars narrow tricky-r vars-r narrow-r; do
        if clang "$work/$m.o" -o "$work/$m" > "$work/$m.link" 2>&1; then
            "$work/$m" > "$work/$m.out" 2>&1
            echo "status $?" >> "$work/$m.out"
            same "$(cmp -s "$work/$m.out" tests/native/gen/${m%-r}.run; echo $?)" 0 "what $m printed"
        else
            fail "linking $m said: $(head -c 300 "$work/$m.link")"
        fi
    done
    clang "$work/code.o" -o "$work/code" > /dev/null 2>&1
    "$work/code" > "$work/code.out" 2>&1
    echo "status $?" >> "$work/code.out"
    same "$(cmp -s "$work/code.out" tests/native/gen/tricky.run; echo $?)" 1 "what the changed module printed differs"
fi
end
