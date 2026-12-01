# native_reach.sh -- the script of tests/commands/script_tests.cho for what `--link own` leaves out (docs/native-link.md section 13; docs/native-gap.md
# section 5, candidate 7): compiler/native/dynreach.cho keeps of the native backend's object what `main` reaches through its relocations, and
# compiler/native/dynexe.cho writes the program of that. The object (`--emit obj`) keeps everything.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# The programs are built with a PATH that has no program in it (no linker is started) and run where the machine is Linux on x86-64 or AArch64 (the
# AArch64 one also under qemu-aarch64 where there is one). Names are read with `nm`; the checks that need it are skipped where it is not installed.
cancho=$1
work=$2
. tests/commands/script_lib.sh
mkdir -p "$work/empty"
own() { PATH="$work/empty" "$cancho" "$@" --backend native --link own --clang /nonexistent; }
machine=$(uname -sm)
here=
case $machine in "Linux x86_64") here=linux ;; "Linux aarch64") here=linux-aarch64 ;; esac
a64=
if [ "$machine" = "Linux aarch64" ]; then
    a64=" "
elif command -v qemu-aarch64 > /dev/null 2>&1 && [ -e /usr/aarch64-linux-gnu/lib/libc.so.6 ]; then
    a64="qemu-aarch64 -L /usr/aarch64-linux-gnu"
fi
nm_ok=
command -v nm > /dev/null 2>&1 && nm_ok=1
# names FILE: `size kind name` of each name FILE defines, but `_start` and the stubs, which the object has not.
names() { nm -S --defined-only "$1" | awk 'NF == 4 && $4 != "_start" && $4 !~ /@plt$/ { print $2, $3, $4 }' | LC_ALL=C sort; }

begin what_main_does_not_reach_is_left_out
if [ -n "$here" ] && [ -n "$nm_ok" ]; then
    own build examples/hello.cho --std -o "$work/hello" > "$work/hello.txt" 2>&1 || fail "hello did not build: $(head -c 300 "$work/hello.txt")"
    "$cancho" build examples/hello.cho --std --backend native --emit obj -o "$work/hello.o" > /dev/null 2>&1 || fail "hello's object did not build"
    same "$(PATH="$work/empty" "$work/hello")" "Hello, world!" "what it printed"
    names "$work/hello" > "$work/hello.names"
    names "$work/hello.o" > "$work/hello.o.names"
    # Every name the program defines is one the object defines, with its size and kind; the object defines more.
    same "$(LC_ALL=C comm -23 "$work/hello.names" "$work/hello.o.names")" "" "names of the program that are not the object's"
    left=$(LC_ALL=C comm -13 "$work/hello.names" "$work/hello.o.names" | wc -l | tr -d ' ')
    [ "$left" -ge 20 ] || fail "only $left names of the object were left out"
    grep -q ' cancho_fd_lock$' "$work/hello.o.names" || fail "the object has no cancho_fd_lock"
    grep -q ' cancho_fd_lock$' "$work/hello.names" && fail "the program kept cancho_fd_lock, which hello does not call"
    grep -q ' main$' "$work/hello.names" || fail "the program has no main"
    # The size: every function of the runtime was about 20 KB of it.
    size=$(wc -c < "$work/hello" | tr -d ' ')
    [ "$size" -lt 8192 ] || fail "hello is $size bytes, not under 8192"
fi
end

# `twice` and `thrice` are only given to `apply` as values: their addresses are taken, and neither is called by name. Both are kept, and each runs.
begin a_function_reached_only_as_a_value_is_kept
if [ -n "$here" ]; then
    own build tests/native/reach.cho --std -o "$work/reach" > "$work/reach.txt" 2>&1 || fail "reach did not build: $(head -c 300 "$work/reach.txt")"
    same "$("$work/reach" | tr '\n' ' ')" "42 1016 " "what it printed with no arguments"
    same "$("$work/reach" 1 2 3 4 5 6 | tr '\n' ' ')" "63 1016 " "what it printed with six"
    if [ -n "$nm_ok" ]; then
        "$cancho" build tests/native/reach.cho --std --emit ll -o "$work/reach.ll" > /dev/null 2>&1 || fail "reach's module did not build"
        values=$(grep -o 'getelementptr i8, ptr @[a-z_0-9]*' "$work/reach.ll" | sed 's/.*ptr @//' | LC_ALL=C sort -u)
        same "$(echo "$values" | wc -l | tr -d ' ')" 2 "the functions given as values"
        # And neither is called by name in the module.
        for v in $values; do
            grep -q "call [^(]* @$v(" "$work/reach.ll" && fail "$v is called by name"
        done
        names "$work/reach" > "$work/reach.names"
        for v in $values; do
            grep -q " T $v\$" "$work/reach.names" || fail "$v, reached only as a value, is not in the program"
        done
    fi
fi
end

# `squares`'s header (`sdN`, in `.data`) holds the address of its elements (`sdN.data`, in `.rodata`): they are reached through it alone, and kept.
# `cubes` is read by nothing: neither its header nor its elements is in the program. The object has the three statics, with both parts each.
begin a_value_reached_only_through_a_value_is_kept
if [ -n "$here" ] && [ -n "$nm_ok" ]; then
    "$cancho" build tests/native/reach.cho --std --backend native --emit obj -o "$work/reach.o" > /dev/null 2>&1 || fail "reach's object did not build"
    names "$work/reach.o" > "$work/reach.o.names"
    same "$(grep -c ' sd[0-9]*$' "$work/reach.o.names")" 3 "the statics' headers in the object"
    same "$(grep -c ' sd[0-9]*\.data$' "$work/reach.o.names")" 3 "the statics' elements in the object"
    same "$(grep ' sd[0-9]*' "$work/reach.names" | awk '{ print $2, $3 }' | tr '\n' ' ' | sed 's/sd[0-9]*/sd/g')" "d sd r sd.data " "the statics' parts in the program"
    header=$(awk '$3 ~ /^sd[0-9]*$/ { print $3 }' "$work/reach.names")
    grep -q " r $header.data\$" "$work/reach.names" || fail "the elements of $header are not in the program"
    same "$(LC_ALL=C comm -23 "$work/reach.names" "$work/reach.o.names")" "" "names of the program that are not the object's"
fi
end

# The tables `dynexe` writes are of the kept object: the readers say nothing; each name of the library in `.symtab` is in `.dynsym`, and no more; the GOT
# is in the RELRO part; and the program is the same bytes when written again.
begin the_tables_are_of_what_is_kept
if [ -n "$here" ] && command -v readelf > /dev/null 2>&1; then
    for p in hello reach; do
        [ -f "$work/$p" ] || continue
        same "$(readelf -a -W "$work/$p" 2>&1 | grep -iE 'warning|corrupt' | head -3)" "" "what readelf says of $p"
        readelf -W --dyn-syms "$work/$p" | awk '$7 == "UND" && $8 != "" { sub(/@.*/, "", $8); print $8 }' | LC_ALL=C sort > "$work/$p.dyn"
        readelf -W -s "$work/$p" | awk '/Symbol table .\.symtab./ { t = 1 } t && $7 == "UND" && $8 != "" { print $8 }' | LC_ALL=C sort > "$work/$p.und"
        same "$(cmp -s "$work/$p.dyn" "$work/$p.und"; echo $?)" 0 "the library's names in .dynsym and .symtab of $p ($(tr '\n' ' ' < "$work/$p.dyn") against $(tr '\n' ' ' < "$work/$p.und"))"
        same "$(readelf -lW "$work/$p" | grep -c GNU_RELRO)" 1 "one PT_GNU_RELRO in $p"
    done
    cp "$work/reach" "$work/reach.first"
    own build tests/native/reach.cho --std -o "$work/reach" > /dev/null 2>&1
    same "$(cmp -s "$work/reach" "$work/reach.first"; echo $?)" 0 "the same bytes the second time"
fi
end

# AArch64's program, written on any machine, and run where there is one.
begin the_aarch64_program
own build tests/native/reach.cho --std --host linux-aarch64 -o "$work/reach-a64" > "$work/a64.txt" 2>&1
same "$?" 0 "the status ($(head -c 300 "$work/a64.txt"))"
if [ -n "$nm_ok" ]; then
    "$cancho" build tests/native/reach.cho --std --backend native --host linux-aarch64 --emit obj -o "$work/reach-a64.o" > /dev/null 2>&1 || fail "the object did not build"
    names "$work/reach-a64" > "$work/reach-a64.names"
    names "$work/reach-a64.o" > "$work/reach-a64.o.names"
    same "$(LC_ALL=C comm -23 "$work/reach-a64.names" "$work/reach-a64.o.names")" "" "names of the program that are not the object's"
    grep -q ' cancho_fd_lock$' "$work/reach-a64.names" && fail "the program kept cancho_fd_lock"
fi
if [ -n "$a64" ]; then
    # shellcheck disable=SC2086
    same "$($a64 "$work/reach-a64" | tr '\n' ' ')" "42 1016 " "what it printed with no arguments"
    # shellcheck disable=SC2086
    same "$($a64 "$work/reach-a64" 1 2 3 4 5 6 | tr '\n' ' ')" "63 1016 " "what it printed with six"
fi
end
