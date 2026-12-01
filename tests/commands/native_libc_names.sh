# native_libc_names.sh -- the script of tests/commands/script_tests.cho that holds the names a native program asks of the C library to the machine's
# `libc.so.6` (docs/native-link.md section 8, slice 4; issue #917, N16).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# A program written by `--link own` (the default on Linux) names no library file at build time: a function the C library lacks is found missing by the dynamic loader when the
# program starts, and it exits 127 before `main`. So the names are held to the library here, before a program meets them: every undefined name of the object
# of the compiler (which has the whole runtime: a program built with `--std` has only what it imports), and `__libc_start_main`, which `_start` calls, must be defined by the `libc.so.6` of each machine
# found (x86-64 here, AArch64 here or the cross library), and `posix_spawn` must have the version `dynexe.cho` asks for on x86-64, GLIBC_2.15. Where there
# is no `libc.so.6` or no `nm` the check says nothing. A name the library lacks is shown to be found: `bytes_to_c.cho` with its `write` renamed `writq`.
cancho=$1
work=$2
. tests/commands/script_lib.sh
nm=
if command -v llvm-nm > /dev/null 2>&1; then nm=llvm-nm; elif command -v nm > /dev/null 2>&1; then nm=nm; fi
library() {
    for f in "$@"; do
        if [ -e "$f" ]; then echo "$f"; return; fi
    done
}
x64=$(library /lib/x86_64-linux-gnu/libc.so.6 /usr/lib/x86_64-linux-gnu/libc.so.6 /usr/x86_64-linux-gnu/lib/libc.so.6)
a64=$(library /lib/aarch64-linux-gnu/libc.so.6 /usr/lib/aarch64-linux-gnu/libc.so.6 /usr/aarch64-linux-gnu/lib/libc.so.6)
# missing OBJECT LIBRARY: the undefined names of OBJECT (and `__libc_start_main`) that LIBRARY does not define, one a line.
missing() {
    { $nm -u "$1" | awk '{ print $NF }'; echo __libc_start_main; } | sort -u > "$work/wanted"
    $nm -D --defined-only "$2" | awk '{ print $NF }' | sed 's/@.*//' | sort -u > "$work/defined"
    comm -23 "$work/wanted" "$work/defined"
}

begin the_runtimes_names_are_in_the_c_library
if [ -n "$nm" ]; then
    for machine in x64 a64; do
        if [ "$machine" = x64 ]; then libc=$x64; host=linux; else libc=$a64; host=linux-aarch64; fi
        [ -n "$libc" ] || continue
        # shellcheck disable=SC2046
        if "$cancho" build $(sed 's|^|compiler/|' compiler/cancho.files) --std --backend native --host $host --emit obj -o "$work/$machine.o" > "$work/$machine.txt" 2>&1; then
            same "$(missing "$work/$machine.o" "$libc" | tr '\n' ' ')" "" "the names $libc lacks"
            count=$(wc -l < "$work/wanted" | tr -d ' ')
            [ "$count" -ge 80 ] || fail "only $count names asked of the library for $machine: the runtime was not all there"
            echo "$count" > "$work/$machine.count"
        else
            fail "building for $host said: $(head -c 300 "$work/$machine.txt")"
        fi
    done
fi
end

begin posix_spawn_has_the_version_asked_for
if [ -n "$nm" ] && [ -n "$x64" ]; then
    $nm -D --defined-only "$x64" | grep -q ' posix_spawn@\{1,2\}GLIBC_2\.15$' || fail "no posix_spawn@GLIBC_2.15 in $x64"
fi
end

begin a_name_the_library_lacks_is_found
if [ -n "$nm" ] && [ -n "$x64$a64" ]; then
    sed 's/\bwrite\b/writq/g' tests/accept/bytes_to_c.cho > "$work/writq.cho"
    host=linux; libc=$x64
    [ -n "$x64" ] || { host=linux-aarch64; libc=$a64; }
    if "$cancho" build "$work/writq.cho" --backend native --host $host --emit obj -o "$work/writq.o" > "$work/writq.txt" 2>&1; then
        same "$(missing "$work/writq.o" "$libc" | tr '\n' ' ')" "writq " "the name found missing"
    else
        fail "building writq.cho said: $(head -c 300 "$work/writq.txt")"
    fi
fi
end
