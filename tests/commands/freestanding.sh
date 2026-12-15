# freestanding.sh -- the script of tests/commands/script_tests.cho for `--target aarch64-none-elf` and `--emit ll` (docs/freestanding.md).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# There is no machine to run the program on here, so what is checked is what the module asks of whoever links it: the functions it calls and does not define. For a
# hosted target that list is a libc; for this one it must be the program's own foreign function and nothing else (the two symbols of the heap are data, and are
# looked for by name). An operating system that boots from such an object is the test that it runs: alpibrusl/cancho-os builds with this target in its CI.
cancho=$1
work=$2
. tests/commands/script_lib.sh

# calls_undefined FILE: the names the module FILE calls and does not define, apart from LLVM's own intrinsics, sorted, on one line.
calls_undefined() {
    grep '^define' "$1" | sed 's/^[^@]*@\([A-Za-z0-9_.]*\).*/\1/' | LC_ALL=C sort -u > "$work/defined.txt"
    grep -o 'call [^@]*@[A-Za-z0-9_.]*' "$1" | sed 's/.*@//' | grep -v '^llvm\.' | LC_ALL=C sort -u > "$work/called.txt"
    LC_ALL=C comm -23 "$work/called.txt" "$work/defined.txt" | tr '\n' ' '
}

begin a_module_for_no_system_calls_nothing_but_the_programs_own_foreign_function
if "$cancho" build tests/probes/freestanding.cho --std --target aarch64-none-elf --emit ll -o "$work/bare.ll" > "$work/ll.txt" 2>&1; then
    same "$(calls_undefined "$work/bare.ll")" "probe_out " "what the module calls and does not define"
    same "$(grep -c 'udf #0xc11f' "$work/bare.ll")" 1 "the trap is aarch64's"
    same "$(grep -c '^@__cancho_heap_start = external global' "$work/bare.ll")" 1 "the heap is the link's"
    same "$(grep -c '^define ptr @memset(' "$work/bare.ll")" 1 "memset is the module's own"
else
    fail "--emit ll said: $(head -c 300 "$work/ll.txt")"
fi
end

# The same program for the machine this runs on calls a libc: the check above can fail.
begin the_same_module_for_this_machine_calls_a_libc
if "$cancho" build tests/probes/freestanding.cho --std --emit ll -o "$work/host.ll" > "$work/hostll.txt" 2>&1; then
    case " $(calls_undefined "$work/host.ll")" in
        *" malloc "*) ;;
        *) fail "the hosted module does not call malloc: $(calls_undefined "$work/host.ll")" ;;
    esac
    same "$(ls "$work" | grep -c 'host.ll.clang.log\|host.ll.ll')" 0 "nothing is left beside the module"
else
    fail "--emit ll for this machine said: $(head -c 300 "$work/hostll.txt")"
fi
end

# The heap (docs/freestanding.md 8): a program that boxes a value and grows a buffer builds for no system, and what it calls for memory is the module's own.
begin a_program_for_no_system_has_a_heap_of_its_own
if "$cancho" build tests/probes/bare_heap.cho --std --target aarch64-none-elf --emit ll -o "$work/heap.ll" > "$work/heap.txt" 2>&1; then
    same "$(calls_undefined "$work/heap.ll")" "" "what the module calls and does not define"
    same "$(grep -c '^define ptr @malloc(i64' "$work/heap.ll")" 1 "malloc is the module's own"
    same "$(grep -c '^define void @free(ptr' "$work/heap.ll")" 1 "free is the module's own"
    same "$(grep -c '^define ptr @calloc(i64' "$work/heap.ll")" 1 "calloc is the module's own"
    same "$(grep -c '^declare ptr @malloc\|^declare void @free\|^declare ptr @calloc' "$work/heap.ll")" 0 "none of the three is declared as somebody else's"
    case "$(grep -c 'call ptr @malloc\|call void @free' "$work/heap.ll")" in
        0) fail "the module never calls malloc or free: the check above shows nothing" ;;
    esac
    same "$(grep -c 'needs-system' "$work/heap.ll")" 0 "the heap needs no system"
else
    fail "a program that uses the heap, for no system, said: $(head -c 300 "$work/heap.txt")"
fi
# and it is a program: for the machine this runs on it answers the length of the object it made, {"sum":7}
if "$cancho" build tests/probes/bare_heap.cho --std -o "$work/heap-host" > "$work/heap-host.txt" 2>&1; then
    "$work/heap-host"
    same "$?" 9 "what the same program answers on this machine"
else
    fail "the same program for this machine said: $(head -c 300 "$work/heap-host.txt")"
fi
end

# A system lent for a block (docs/bare-system.md): a program that writes to its `Io` and reads its `Args` builds for no system when a module of its own answers
# them, and the functions the builtins call are then the module's own. Without the block the same builtins are refused, as before.
begin a_program_for_no_system_lends_one
if "$cancho" build tests/probes/bare_system.cho tests/probes/bare_system_io.cho --target aarch64-none-elf --emit ll -o "$work/system.ll" > "$work/system.txt" 2>&1; then
    same "$(calls_undefined "$work/system.ll")" "" "what the module calls and does not define"
    same "$(grep -c '^define i64 @cancho_write_bytes(ptr %p, i64 %n)\|^define i32 @putchar(i32 %c)\|^define i64 @write(i32 %fd, ptr %p, i64 %n)\|^define i32 @getchar()\|^define void @cancho_flush_out(ptr %out)\|^define ptr @cancho_arg(i64 %n)\|^define i64 @strlen(ptr %s)' "$work/system.ll")" 7 "the seven functions the builtins call are the module's own"
    same "$(grep -c '^@cancho_sys_on = global i64 0' "$work/system.ll")" 1 "whether something is lent"
    same "$(grep -c 'store i64 1, ptr @cancho_sys_on' "$work/system.ll")" 1 "it is lent at the block"
    same "$(grep -c 'store i64 0, ptr @cancho_sys_on' "$work/system.ll")" 1 "and not after it"
    same "$(grep -c '^declare i32 @putchar\|^declare i32 @getchar\|^declare i64 @write' "$work/system.ll")" 0 "none is declared as somebody else's"
else
    fail "a program that lends a system, for no system, said: $(head -c 300 "$work/system.txt")"
fi
# the same program for the machine this runs on: the block is only its body, and the arguments are the command line's
if "$cancho" build tests/probes/bare_system.cho tests/probes/bare_system_io.cho -o "$work/system-host" > "$work/system-host.txt" 2>&1; then
    "$work/system-host" one two > "$work/system-out.txt"
    same "$?" 3 "what it answers on this machine"
    same "$(tail -n 2 "$work/system-out.txt" | tr '\n' ' ')" "one two " "what it writes on this machine"
else
    fail "the same program for this machine said: $(head -c 300 "$work/system-host.txt")"
fi
# without the block, the builtin is refused where it is written
sed 's/^                system probe_io(mem, used) in {$/                region q {/' tests/probes/bare_system.cho > "$work/nosystem.cho"
same "$(grep -c 'system probe_io' "$work/nosystem.cho")" 0 "the block was taken out"
"$cancho" build "$work/nosystem.cho" tests/probes/bare_system_io.cho --target aarch64-none-elf --emit ll -o "$work/nosystem.ll" > "$work/nosystem.txt" 2>&1
same "$?" 1 "the status without the block"
case "$(cat "$work/nosystem.txt")" in
    *"this target cannot do"*) ;;
    *) fail "without the block the build said: $(head -c 300 "$work/nosystem.txt")" ;;
esac
end

# The same for files that are read (docs/bare-system.md, step 3): a program that opens a directory, opens a file under it and reads it builds for no system when
# the module answers `folder`, `step`, `open`, `read`, `read_at`, `size` and `close`; a path is held to its capability, and a name to being one component, by
# functions of the runtime before the module is asked.
begin a_lent_system_reads_files
if "$cancho" build tests/probes/bare_system_files.cho tests/probes/bare_system_fs.cho --target aarch64-none-elf --emit ll -o "$work/files.ll" > "$work/files.txt" 2>&1; then
    same "$(calls_undefined "$work/files.ll")" "" "what the module calls and does not define"
    same "$(grep -c '^define void @cancho_dir_open(\|^define void @cancho_dir_step(\|^define i64 @cancho_open(\|^define i64 @cancho_fd_read(\|^define i64 @cancho_fd_pread(\|^define i64 @cancho_fd_size(\|^define i64 @cancho_fd_close(' "$work/files.ll")" 7 "the seven functions the file builtins call are the module's own"
    same "$(grep -c 'call i1 @cancho_path_covers(' "$work/files.ll")" 2 "a path is held to its capability before the module is asked, for a directory and for a file"
    same "$(awk '/^define void @cancho_dir_step\(/ { on = 1 } on && /call i1 @cancho_sys_component\(/ { print "held"; exit } on && /^}/ { exit }' "$work/files.ll")" "held" "and a name to being one component"
else
    fail "a program that reads files from a lent system, for no system, said: $(head -c 300 "$work/files.txt")"
fi
# a module with no `step`: the function is there and traps, so the program still builds
grep -v '^$' tests/probes/bare_system_fs.cho | sed 's/^pub fn step\[/pub fn stepped[/' > "$work/nostep.cho"
if "$cancho" build tests/probes/bare_system_files.cho "$work/nostep.cho" --target aarch64-none-elf --emit ll -o "$work/nostep.ll" > "$work/nostep.txt" 2>&1; then
    same "$(awk '/^define void @cancho_dir_step\(/ { on = 1 } on && /cancho_trap/ { print "traps"; exit } on && /^}/ { exit }' "$work/nostep.ll")" "traps" "an operation the module does not answer"
else
    fail "with no \`step\` the build said: $(head -c 300 "$work/nostep.txt")"
fi
# a function that does not fit its place is refused where the block is written
sed 's/^pub fn size\[&u\](at: &!u \[int\], file: int)/pub fn size[\&u, \&p](at: \&!u [int], file: \&p [byte])/' tests/probes/bare_system_fs.cho > "$work/badsize.cho"
same "$(grep -c 'file: &p \[byte\]' "$work/badsize.cho")" 1 "the function was changed"
"$cancho" build tests/probes/bare_system_files.cho "$work/badsize.cho" --target aarch64-none-elf --emit ll -o "$work/badsize.ll" > "$work/badsize.txt" 2>&1
same "$?" 1 "the status with a function that does not fit"
end

# And for what a directory holds (docs/bare-system.md, step 4): `dir_list`, `dir_next`, `dir_list_close` and `dir_stat` are the module's `list`, `next`,
# `close` and `stat`; a name given to `dir_stat` is held to being one component first.
begin a_lent_system_lists_a_directory
if "$cancho" build tests/probes/bare_system_list.cho tests/probes/bare_system_fs.cho --target aarch64-none-elf --emit ll -o "$work/list.ll" > "$work/list.txt" 2>&1; then
    same "$(calls_undefined "$work/list.ll")" "" "what the module calls and does not define"
    same "$(grep -c '^define void @cancho_dir_list(\|^define void @cancho_dir_next(\|^define i64 @cancho_dir_list_close(\|^define void @cancho_dir_stat(' "$work/list.ll")" 4 "the four functions the listing builtins call are the module's own"
    same "$(awk '/^define void @cancho_dir_stat\(/ { on = 1 } on && /call i1 @cancho_sys_component\(/ { print "held"; exit } on && /^}/ { exit }' "$work/list.ll")" "held" "a name is held to being one component before the module is asked about it"
    same "$(awk '/^define void @cancho_dir_stat\(/ { on = 1 } on && /call i64 @lexs_/ { n++ } on && /^}/ { print n; exit }' "$work/list.ll")" 3 "the kind, the size and the time are asked one after the other"
else
    fail "a program that lists a directory of a lent system, for no system, said: $(head -c 300 "$work/list.txt")"
fi
end

# And for what writes (docs/bare-system.md, step 4): `file_write`, `file_sync`, `file_lock`, `dir_rename` and `dir_rename_new`, `dir_remove` and `dir_sync` are
# the module's `write`, `sync`, `lock`, `rename`, `remove` and `sync` again; `file_pwrite` and `file_truncate` its `write_at` and `cut` (11i); `dir_open_new` and `dir_open_append` are its `step`. Both names of a rename, and
# the name removed, are held to being one component first.
begin a_lent_system_writes_a_file
if "$cancho" build tests/probes/bare_system_write.cho tests/probes/bare_system_fs.cho --target aarch64-none-elf --emit ll -o "$work/write.ll" > "$work/write.txt" 2>&1; then
    same "$(calls_undefined "$work/write.ll")" "" "what the module calls and does not define"
    same "$(grep -c '^define i64 @cancho_fd_write(\|^define i64 @cancho_fd_sync(\|^define i64 @cancho_fd_lock(\|^define void @cancho_dir_rename(\|^define void @cancho_dir_remove(\|^define void @cancho_dir_sync(\|^define i64 @cancho_fd_pwrite(\|^define i64 @cancho_fd_truncate(' "$work/write.ll")" 8 "the eight functions the writing builtins call are the module's own"
    same "$(awk '/^define i64 @cancho_fd_pwrite\(/ { on = 1 } on && /call i64 @lexs_/ { print "asked"; exit } on && /^}/ { exit }' "$work/write.ll")" "asked" "bytes at an offset are the module's \`write_at\` (11i)"
    same "$(awk '/^define i64 @cancho_fd_truncate\(/ { on = 1 } on && /call i64 @lexs_/ { print "asked"; exit } on && /^}/ { exit }' "$work/write.ll")" "asked" "and a file cut to a length is its \`cut\`"
    same "$(awk '/^define void @cancho_dir_rename\(/ { on = 1 } on && /call i1 @cancho_sys_component\(/ { n++ } on && /^}/ { print n; exit }' "$work/write.ll")" 2 "both names of a rename are held to being one component before the module is asked"
    same "$(awk '/^define void @cancho_dir_remove\(/ { on = 1 } on && /call i1 @cancho_sys_component\(/ { print "held"; exit } on && /^}/ { exit }' "$work/write.ll")" "held" "and so is a name that is removed"
else
    fail "a program that replaces a file of a lent system, for no system, said: $(head -c 300 "$work/write.txt")"
fi
# without the functions that write, the same program's calls are a trap, not a call of something missing
sed '/^\/\/ What is written: /,$d' tests/probes/bare_system_fs.cho > "$work/readonly_fs.cho"
if "$cancho" build tests/probes/bare_system_write.cho "$work/readonly_fs.cho" --target aarch64-none-elf --emit ll -o "$work/readonly.ll" > "$work/readonly.txt" 2>&1; then
    same "$(calls_undefined "$work/readonly.ll")" "" "what the module calls and does not define, when the system has nothing that writes"
    same "$(awk '/^define i64 @cancho_fd_write\(/ { on = 1 } on && /call void @cancho_trap\(/ { print "trap"; exit } on && /^}/ { exit }' "$work/readonly.ll")" "trap" "writing to a system that has no function for it is a trap"
    same "$(awk '/^define i64 @cancho_fd_pwrite\(/ { on = 1 } on && /call void @cancho_trap\(/ { print "trap"; exit } on && /^}/ { exit }' "$work/readonly.ll")" "trap" "and so is writing at an offset"
else
    fail "with a system that has nothing that writes, the build said: $(head -c 300 "$work/readonly.txt")"
fi
end

# What a `system` block discharges (docs/bare-system.md 12). rule_for FILES...: the rule `check` refuses the program by, for no system; nothing if it is accepted.
rule_for() { "$cancho" check "$@" --target aarch64-none-elf --output json 2> /dev/null | grep -o '"rule": "[a-z-]*"' | head -n 1 | sed 's/.*: "\(.*\)"/\1/'; }
# rule_here FILES...: the same, for the machine this runs on.
rule_here() { "$cancho" check "$@" --output json 2> /dev/null | grep -o '"rule": "[a-z-]*"' | head -n 1 | sed 's/.*: "\(.*\)"/\1/'; }
# performs FILE: the labels of the report FILE, on one line.
performs() { awk '/^performs/ { on = 1; next } /^[a-z]/ { on = 0 } on { sub(/^ */, ""); printf "%s ", $0 }' "$1"; }
never() { awk '/^never touches/ { on = 1; next } /^[a-z]/ { on = 0 } on { sub(/^ */, ""); printf "%s, ", $0 }' "$1"; }

# The function that contains the block performs, for no system, none of the labels the module answers every function of: its row is empty, and one that still lists
# them says more than the body does. For this machine the block is only its body and the same function performs them: the empty row says less.
begin a_lent_system_discharges_the_labels_it_answers
same "$(rule_for tests/probes/bare_discharge.cho tests/probes/bare_system_io.cho)" "" "the row with nothing in it, for no system"
sed 's/^\(fn lend\[.*\) -> \[\] int {$/\1 -> [io_write, args] int {/' tests/probes/bare_discharge.cho > "$work/hosted_row.cho"
same "$(grep -c '^fn lend.* -> \[io_write, args\] int {$' "$work/hosted_row.cho")" 1 "the row for a system was written in"
same "$(rule_for "$work/hosted_row.cho" tests/probes/bare_system_io.cho)" "effect-declared-not-performed" "a row that still lists what is discharged, for no system"
sed 's/^\(fn lend\[.*\) -> \[\] int {$/\1 -> [args] int {/' tests/probes/bare_discharge.cho > "$work/one_left.cho"
same "$(rule_for "$work/one_left.cho" tests/probes/bare_system_io.cho)" "effect-declared-not-performed" "a row that still lists one of them"
same "$(rule_here tests/probes/bare_discharge.cho tests/probes/bare_system_io.cho)" "effect-not-declared" "the row with nothing in it, for this machine"
same "$(rule_here "$work/one_left.cho" tests/probes/bare_system_io.cho)" "effect-not-declared" "half of the row, for this machine"
if "$cancho" build "$work/hosted_row.cho" tests/probes/bare_system_io.cho -o "$work/discharge-host" > "$work/discharge-host.txt" 2>&1; then
    same "$("$work/discharge-host" one two | tail -n 2 | tr '\n' ' ')" "one two " "what it writes on this machine, with the row for a system"
else
    fail "with the row for a system, for this machine, the build said: $(head -c 300 "$work/discharge-host.txt")"
fi
# The module without `flush`: `io_write` has a function missing and is not discharged; `args` still is.
grep -v '^$' tests/probes/bare_system_io.cho | sed 's/^pub fn flush\[/pub fn flushed[/' > "$work/noflush.cho"
same "$(rule_for tests/probes/bare_discharge.cho "$work/noflush.cho")" "effect-not-declared" "with no flush in the module, the empty row"
sed 's/^\(fn lend\[.*\) -> \[\] int {$/\1 -> [io_write] int {/' tests/probes/bare_discharge.cho > "$work/write_left.cho"
same "$(rule_for "$work/write_left.cho" "$work/noflush.cho")" "" "with no flush in the module, the row with io_write"
# The report: for no system the discharged labels are not in it, whoever performed them; for this machine they are.
"$cancho" authority tests/probes/bare_discharge.cho tests/probes/bare_system_io.cho --target aarch64-none-elf > "$work/discharge-auth.txt" 2>&1
same "$(head -n 1 "$work/discharge-auth.txt")" "performs nothing" "the report for no system"
same "$(never "$work/discharge-auth.txt")" "the console, the filesystem, the network, the heap, the command line, signals, other programs, foreign code, " "what it never touches"
"$cancho" authority "$work/hosted_row.cho" tests/probes/bare_system_io.cho > "$work/discharge-auth-host.txt" 2>&1
same "$(performs "$work/discharge-auth-host.txt")" "args io_write " "the report for this machine"
"$cancho" authority "$work/write_left.cho" "$work/noflush.cho" --target aarch64-none-elf > "$work/noflush-auth.txt" 2>&1
same "$(performs "$work/noflush-auth.txt")" "io_write " "the report with no flush in the module"
# a file opened to change in place (11i): `fs_write` is discharged as `fs_read` is, so the function performs nothing for no system
same "$(rule_for tests/probes/bare_system_rw.cho tests/probes/bare_system_fs.cho)" "" "a file opened to change, with an empty row, for no system"
"$cancho" authority tests/probes/bare_system_rw.cho tests/probes/bare_system_fs.cho --target aarch64-none-elf > "$work/rw-auth.txt" 2>&1
same "$(grep -c 'fs_write' "$work/rw-auth.txt")" 0 "and its report has no fs_write"
same "$(rule_here tests/probes/bare_system_rw.cho tests/probes/bare_system_fs.cho)" "effect-not-declared" "for this machine the same row says less than the body does"
end

# What the block does not discharge stays in the row, exactly: the addresses the module's own functions write to, the addresses the body writes to itself inside the block,
# and a hosted label the module has no function for.
begin what_a_lent_system_does_not_answer_stays_in_the_row
if "$cancho" build tests/probes/bare_discharge_own.cho tests/probes/bare_discharge_dev.cho --target aarch64-none-elf --emit ll -o "$work/own.ll" > "$work/own.txt" 2>&1; then
    same "$(calls_undefined "$work/own.ll")" "" "what the module calls and does not define"
    same "$(awk '/^define i32 @getchar\(/ { on = 1 } on && /call void @cancho_trap\(/ { print "trap"; exit } on && /^}/ { exit }' "$work/own.ll")" "trap" "reading with no key in the module is a trap"
else
    fail "a block with hardware of its own, for no system, said: $(head -c 300 "$work/own.txt")"
fi
sed 's/^\(fn lend\[.*\), mmio("0x2000\.\.0x2008")\] int {$/\1] int {/' tests/probes/bare_discharge_own.cho > "$work/nolamp.cho"
same "$(grep -c '^fn lend.*0x2000\.\.0x2008")\] int {$' "$work/nolamp.cho")" 0 "the lamp was taken out of the row"
same "$(rule_for "$work/nolamp.cho" tests/probes/bare_discharge_dev.cho)" "effect-not-declared" "without the addresses the body writes to itself"
sed 's/^\(fn lend\[.*\) -> \[io_read, mmio("0x1000\.\.0x1010"), /\1 -> [io_read, /' tests/probes/bare_discharge_own.cho > "$work/nocon.cho"
same "$(rule_for "$work/nocon.cho" tests/probes/bare_discharge_dev.cho)" "effect-not-declared" "without the addresses the module writes to"
sed 's/^\(fn lend\[.*\)\] int {$/\1, mmio("0x3000..0x3008")] int {/' tests/probes/bare_discharge_own.cho > "$work/extra.cho"
same "$(rule_for "$work/extra.cho" tests/probes/bare_discharge_dev.cho)" "effect-declared-not-performed" "with addresses nothing writes to"
sed 's/^\(fn lend\[.*\) -> \[io_read, /\1 -> [/' tests/probes/bare_discharge_own.cho > "$work/noread.cho"
same "$(grep -c '^fn lend.* -> \[mmio' "$work/noread.cho")" 1 "io_read was taken out of the row"
same "$(rule_for "$work/noread.cho" tests/probes/bare_discharge_dev.cho)" "effect-not-declared" "without io_read, which the module has no key for"
# A row that still lists what the block discharged is refused in a function that has addresses in its row too, where `check` alone would not say so.
sed 's/^\(fn lend\[.*\) -> \[io_read, /\1 -> [io_read, io_write, /' tests/probes/bare_discharge_own.cho > "$work/stale.cho"
same "$(grep -c '^fn lend.* -> \[io_read, io_write, mmio' "$work/stale.cho")" 1 "io_write was written into the row"
same "$(rule_for "$work/stale.cho" tests/probes/bare_discharge_dev.cho)" "effect-declared-not-performed" "a row with addresses that still lists what is discharged"
# The same for a path, with a module that answers paths: the row lists `fs_read("")` and nothing reads a file.
{ cat tests/probes/bare_discharge_dev.cho; printf '\npub fn open[&c, &u, &p](con: &!c Mmio("0x1000..0x1010"), used: &!u [int], path: &p [byte], mode: int) -> [] int {\n    return 0 - 2;\n}\n\npub fn folder[&c, &u, &p](con: &!c Mmio("0x1000..0x1010"), used: &!u [int], path: &p [byte]) -> [] int {\n    return 0 - 2;\n}\n'; } > "$work/withpaths.cho"
sed 's/^\(fn lend\[.*\) -> \[io_read, /\1 -> [io_read, fs_read(""), /' tests/probes/bare_discharge_own.cho > "$work/stale_path.cho"
same "$(rule_for tests/probes/bare_discharge_own.cho "$work/withpaths.cho")" "" "the row as it is, with a module that answers paths"
same "$(rule_for "$work/stale_path.cho" "$work/withpaths.cho")" "effect-declared-not-performed" "a row with addresses that lists a path nothing reads"
# With a `key` in the module the same row is the right one.
{ cat tests/probes/bare_discharge_dev.cho; printf '\npub fn key[&c, &u](con: &!c Mmio("0x1000..0x1010"), used: &!u [int]) -> [] int {\n    return 0 - 1;\n}\n'; } > "$work/withkey.cho"
same "$(rule_for "$work/noread.cho" "$work/withkey.cho")" "" "without io_read, with a key in the module"
"$cancho" authority tests/probes/bare_discharge_own.cho tests/probes/bare_discharge_dev.cho --target aarch64-none-elf > "$work/own-auth.txt" 2>&1
same "$(performs "$work/own-auth.txt")" 'io_read mmio("0x1000..0x1010") mmio("0x2000..0x2008") ' "the report: what was not discharged, the module's own and the body's own"
"$cancho" authority "$work/noread.cho" "$work/withkey.cho" --target aarch64-none-elf > "$work/key-auth.txt" 2>&1
same "$(performs "$work/key-auth.txt")" 'mmio("0x1000..0x1010") mmio("0x2000..0x2008") ' "the report with a key in the module"
end

# And a path: `fs_read("")` and `file_read` are discharged when the module has `open` and `folder`, and `read`, `read_at` and `size`. A file read outside the block is
# the function's own, before the block or after it.
begin a_lent_system_discharges_the_paths_it_answers
same "$(rule_for tests/probes/bare_discharge_files.cho tests/probes/bare_system_fs.cho)" "" "the row with nothing in it, for no system"
same "$(rule_here tests/probes/bare_discharge_files.cho tests/probes/bare_system_fs.cho)" "effect-not-declared" "the same row for this machine"
grep -v '^$' tests/probes/bare_system_fs.cho | sed 's/^pub fn open\[/pub fn opened[/' > "$work/noopen.cho"
same "$(rule_for tests/probes/bare_discharge_files.cho "$work/noopen.cho")" "effect-not-declared" "with no open in the module, the empty row"
sed 's/^\(fn lend\[.*\) -> \[\] int {$/\1 -> [fs_read("")] int {/' tests/probes/bare_discharge_files.cho > "$work/path_left.cho"
same "$(rule_for "$work/path_left.cho" "$work/noopen.cho")" "" "with no open in the module, the row with the path"
sed 's/^    var c = 0;$/    var c = first(fs);/' tests/probes/bare_discharge_files.cho > "$work/before.cho"
same "$(grep -c '^    var c = first(fs);$' "$work/before.cho")" 1 "a file is read before the block"
same "$(rule_for "$work/before.cho" tests/probes/bare_system_fs.cho)" "effect-not-declared" "a file read before the block, the empty row"
sed 's/^\(fn lend\[.*\) -> \[\] int {$/\1 -> [fs_read(""), file_read] int {/' "$work/before.cho" > "$work/before_row.cho"
same "$(rule_for "$work/before_row.cho" tests/probes/bare_system_fs.cho)" "" "a file read before the block, with its row"
sed 's/^    return c;$/    return c + first(fs);/' tests/probes/bare_discharge_files.cho > "$work/after.cho"
same "$(grep -c '^    return c + first(fs);$' "$work/after.cho")" 1 "a file is read after the block"
same "$(rule_for "$work/after.cho" tests/probes/bare_system_fs.cho)" "effect-not-declared" "a file read after the block, the empty row"
"$cancho" authority tests/probes/bare_discharge_files.cho tests/probes/bare_system_fs.cho --target aarch64-none-elf > "$work/files-auth.txt" 2>&1
same "$(head -n 1 "$work/files-auth.txt")" "performs nothing" "the report for no system"
"$cancho" authority "$work/path_left.cho" "$work/noopen.cho" --target aarch64-none-elf > "$work/noopen-auth.txt" 2>&1
same "$(performs "$work/noopen-auth.txt")" 'fs_read("") ' "the report with no open in the module"
end

# And the clock (docs/bare-system.md, "The clock"): `clock_ms` and `clock_unix_ms` are the module's `clock`, and the block discharges `clock`, so the
# function that holds the block declares nothing; the same source built for the host keeps `clock` in its rows.
begin a_lent_system_answers_the_clock
if "$cancho" build tests/probes/bare_system_clock.cho tests/probes/bare_system_clockmod.cho --target aarch64-none-elf --emit ll -o "$work/clock.ll" > "$work/clock.txt" 2>&1; then
    same "$(calls_undefined "$work/clock.ll")" "" "what the module calls and does not define"
    same "$(grep -c '^define i64 @cancho_clock_ms(' "$work/clock.ll")" 1 "the function the clock builtins call is the module's own"
    same "$("$cancho" authority tests/probes/bare_system_clock.cho tests/probes/bare_system_clockmod.cho --target aarch64-none-elf | head -1)" "performs nothing" "the block discharges the clock"
else
    fail "a program that asks a lent system the time, for no system, said: $(head -c 300 "$work/clock.txt")"
fi
# without a `clock` in the module, asking the time is a trap, not a call of something missing, and the label is not discharged
sed 's/^pub fn clock\[/pub fn hour[/' tests/probes/bare_system_clockmod.cho > "$work/noclock.cho"
if "$cancho" build tests/probes/bare_system_clock.cho "$work/noclock.cho" --target aarch64-none-elf --emit ll -o "$work/noclock.ll" > "$work/noclock.txt" 2>&1; then
    same "$(calls_undefined "$work/noclock.ll")" "" "what the module calls and does not define, when the system has no clock"
    same "$(awk '/^define i64 @cancho_clock_ms\(/ { on = 1 } on && /call void @cancho_trap\(/ { print "trap"; exit } on && /^}/ { exit }' "$work/noclock.ll")" "trap" "asking a system that has no clock is a trap"
    same "$("$cancho" authority tests/probes/bare_system_clock.cho "$work/noclock.cho" --target aarch64-none-elf | sed -n 2p | tr -d ' ')" "clock" "and the clock is in the report"
else
    fail "with a system that has no clock, the build said: $(head -c 300 "$work/noclock.txt")"
fi
end

begin a_lent_system_answers_a_connection_out
if "$cancho" build tests/probes/bare_system_net.cho tests/probes/bare_system_netmod.cho --target aarch64-none-elf --emit ll -o "$work/net.ll" > "$work/net.txt" 2>&1; then
    same "$(calls_undefined "$work/net.ll")" "" "what the module calls and does not define"
    same "$(grep -c '^define void @cancho_net_tcp_connect(\|^define void @cancho_net_conn_read(\|^define void @cancho_net_conn_write(' "$work/net.ll")" 3 "the functions the connection builtins call are the module's own"
    same "$(awk '/^define void @cancho_net_tcp_connect\(/ { on = 1 } on && /call void @cancho_sys_dial_check\(/ { print "checked"; exit } on && /^}/ { exit }' "$work/net.ll")" "checked" "the host and port are held to the bound before the module is asked"
    same "$("$cancho" authority tests/probes/bare_system_net.cho tests/probes/bare_system_netmod.cho --target aarch64-none-elf | head -1)" "performs nothing" "the block discharges the connection"
else
    fail "a program that connects out through a lent system, for no system, said: $(head -c 300 "$work/net.txt")"
fi
# without a `dial` in the module, connecting is a trap, not a call of something missing, and the label is not discharged
sed 's/^pub fn dial\[/pub fn ring[/' tests/probes/bare_system_netmod.cho > "$work/nodial.cho"
if "$cancho" build tests/probes/bare_system_net.cho "$work/nodial.cho" --target aarch64-none-elf --emit ll -o "$work/nodial.ll" > "$work/nodial.txt" 2>&1; then
    same "$(calls_undefined "$work/nodial.ll")" "" "what the module calls and does not define, when the system cannot dial"
    same "$(awk '/^define void @cancho_net_tcp_connect\(/ { on = 1 } on && /call void @cancho_trap\(/ { print "trap"; exit } on && /^}/ { exit }' "$work/nodial.ll")" "trap" "connecting through a system that cannot dial is a trap"
    same "$("$cancho" authority tests/probes/bare_system_net.cho "$work/nodial.cho" --target aarch64-none-elf | sed -n 2p | tr -d ' ')" 'net_out("10.0.0.1:80")' "and the dial is in the report"
else
    fail "with a system that cannot dial, the build said: $(head -c 300 "$work/nodial.txt")"
fi
end

# A block that runs (docs/bare-system.md, 11e): the body is a program in a block of memory of its own, on its own stack, and a trap
# in it ends it and not the machine. Where there are a qemu-system-aarch64 and an ld.lld the probe is booted, and QEMU's serial
# line is the judge: each of five programs a hundred times, the words on each side of the block untouched, and a trap in the
# kernel's own answer still the machine's. What the rule refuses is refused with the rule's sentence.
runs_line="it runs 1 2 42 s 2 3 1 @ s 3 3 2 s 4 3 3 s 5 3 3 s 1 g d "
# boot_runs ELF NAME: the probe booted as QEMU's `virt`, and its serial line in $work/NAME.serial
boot_runs() {
    rm -f "$work/$2.serial"
    (qemu-system-aarch64 -M virt -cpu cortex-a72 -m 2G -display none -nic none -serial "file:$work/$2.serial" -kernel "$1" > /dev/null 2>&1 &
     pid=$!; n=0; while [ $n -lt 300 ] && ! grep -q '^d' "$work/$2.serial" 2> /dev/null; do sleep 0.1; n=$((n + 1)); done; sleep 1; kill $pid 2> /dev/null; wait $pid 2> /dev/null)
}
# the serial line of NAME with where the program failed left out, and that place: the function of the linked ELF whose code holds it (`nm`)
runs_seen() { tr '\n' ' ' < "$work/$1.serial" | sed 's/@[0-9]*/@/'; }
runs_where() {
    at=$(grep '^@' "$work/$1.serial" | tr -d '@')
    [ -n "$at" ] || return 0
    nm -n "$work/$1.elf" | while read -r v k n; do case $k in t|T) [ $((0x$v)) -le "$at" ] && echo "$n" ;; esac; done | tail -1
}
booting=no
if command -v qemu-system-aarch64 > /dev/null 2>&1 && command -v ld.lld > /dev/null 2>&1; then booting=yes; fi
begin a_block_that_runs_is_left_by_a_trap_and_the_machine_goes_on
if "$cancho" build tests/probes/bare_runs.cho tests/probes/bare_runs_sys.cho --target aarch64-none-elf --emit ll -o "$work/runs.ll" > "$work/runs.txt" 2>&1; then
    # (the switch is defined in the module's assembly, which the reader of calls does not read)
    same "$(calls_undefined "$work/runs.ll" | sed 's/cancho_switch //')" "" "what the module calls and does not define"
    same "$(grep -c '^define internal i64 @cancho_runs_body(ptr %copies)' "$work/runs.ll")" 1 "the body is a function of its own"
    same "$(grep -c '^module asm "cancho_switch:"' "$work/runs.ll")" 1 "the switch is written once"
else
    fail "a program with a block that runs said: $(head -c 300 "$work/runs.txt")"
fi
if [ $booting = yes ] && "$cancho" build tests/probes/bare_runs.cho tests/probes/bare_runs_sys.cho --target aarch64-none-elf --emit obj -o "$work/runs.o" > "$work/runso.txt" 2>&1; then
    clang --target=aarch64-none-elf -c tests/native/asm/virt.S -o "$work/runsboot.o" && ld.lld -T tests/probes/bare_runs/virt.ld "$work/runsboot.o" "$work/runs.o" -o "$work/runs.elf"
    boot_runs "$work/runs.elf" runs
    same "$(runs_seen runs)" "$runs_line" "what the probe prints on the serial line"
else
    echo "freestanding: no qemu-system-aarch64 or ld.lld here: the block that runs was built and not booted" >&2
fi
# refused: a body that names what is not a whole number of the function, or assigns to one; `runs` with two words; on this machine
sed 's/return program(io, heap, which, n);/return program(io, heap, which, used[0]);/' tests/probes/bare_runs.cho > "$work/names.cho"
sed 's/return program(io, heap, which, n);/n = 3; return program(io, heap, which, n);/' tests/probes/bare_runs.cho > "$work/assigns.cho"
sed 's/runs (m, block, 1048576) as/runs (m, block) as/' tests/probes/bare_runs.cho > "$work/two.cho"
for case in names:unknown-name assigns:assign-to-immutable two:arity-mismatch; do
    "$cancho" check "$work/${case%%:*}.cho" tests/probes/bare_runs_sys.cho --target aarch64-none-elf --output json > "$work/refused.txt" 2>&1
    same "$(grep -c "\"${case#*:}\"" "$work/refused.txt")" 1 "${case%%:*} is refused by ${case#*:}"
    "$cancho" check "$work/${case%%:*}.cho" tests/probes/bare_runs_sys.cho --target aarch64-none-elf --backend native --output json > "$work/refused.txt" 2>&1
    same "$(grep -c "\"${case#*:}\"" "$work/refused.txt")" 1 "${case%%:*} is refused by ${case#*:}, with the backend of cancho's own"
done
"$cancho" check tests/probes/bare_runs.cho tests/probes/bare_runs_sys.cho --output json > "$work/host.txt" 2>&1
same "$(grep -c '"unsupported-on-target"' "$work/host.txt")" 1 "a block that runs, for this machine"
end

# The same probe built by the backend of cancho's own (docs/native-backend.md section 19), as an object linked by ld.lld, as an ELF
# executable and, with its variables left in memory, as an object again: each prints what LLVM's build prints, and the program that
# reads past a string failed in the same function of the probe as there. The switch is a function marked `naked` whose text the
# backend writes with its encoder: the 25 words of it below are the ones clang's assembler made of the `module asm` of LLVM's module
# (`llvm-objdump -d`, as bytes), and both objects must hold them.
begin a_block_that_runs_is_built_by_the_backend_of_canchos_own_and_left_the_same_way
switch=135000a9155801a9176002a9196803a91b7004a91d7805a9e9030091093000f908a4066d0aac076d0cb4086d0ebc096d335040a9355841a9376042a9396843a93b7044a93d7845a9293040f93f01009128a4466d2aac476d2cb4486d2ebc496dc0035fd6
holds() { od -An -tx1 -v "$1" | tr -d ' \n' | grep -o "$switch" | wc -l | tr -d ' '; }
if "$cancho" build tests/probes/bare_runs.cho tests/probes/bare_runs_sys.cho --target aarch64-none-elf --backend native --emit ll -o "$work/runsn.ll" > "$work/runsn.txt" 2>&1; then
    same "$(calls_undefined "$work/runsn.ll")" "" "what the module for the native backend calls and does not define"
    same "$(grep -c '^module asm' "$work/runsn.ll")" 0 "no assembly of the module's own"
    same "$(grep -c '^define internal void @cancho_switch(ptr %from, ptr %to) naked noinline {' "$work/runsn.ll")" 1 "the switch is a naked function"
    same "$(grep -c 'call void @cancho_stack_check()' "$work/runsn.ll")" "$(grep -c 'call void @cancho_stack_check()' "$work/runs.ll")" "every function asks for its stack, as for LLVM"
    # its frames are larger: the room for the kernel's answer and above the heap's end are its own (section 19.3)
    same "$(grep -c '%need = sub i64 %sp, 65536$' "$work/runsn.ll") $(grep -c '%need = sub i64 %sp, 16384$' "$work/runs.ll")" "1 1" "the room for the kernel's answer"
    # where the stack ends is set twice: when the block is entered, and when a program that waits is entered again (bare-system.md, 11f)
    same "$(grep -c '%end = add i64 %low, 16384$' "$work/runsn.ll") $(grep -c '%end = add i64 %low, 4096$' "$work/runs.ll")" "2 2" "where the stack ends"
else
    fail "a block that runs, with the backend of cancho's own, said: $(head -c 300 "$work/runsn.txt")"
fi
if "$cancho" build tests/probes/bare_runs.cho tests/probes/bare_runs_sys.cho --target aarch64-none-elf --backend native --emit obj -o "$work/runsn.o" > "$work/runsno.txt" 2>&1; then
    same "$(holds "$work/runsn.o")" 1 "the switch in the native object"
    # and they are all its function is: no frame is taken around them (`naked`)
    same "$(nm -S "$work/runsn.o" | awk '$4 == "cancho_switch" { print $2 }')" 0000000000000064 "the size of the switch"
    [ -f "$work/runs.o" ] && same "$(holds "$work/runs.o")" 1 "the switch in clang's object"
else
    fail "an object of a block that runs, with the backend of cancho's own, said: $(head -c 300 "$work/runsno.txt")"
fi
if [ $booting = yes ] && [ -f "$work/runsboot.o" ] && [ -f "$work/runsn.o" ]; then
    ld.lld -T tests/probes/bare_runs/virt.ld "$work/runsboot.o" "$work/runsn.o" -o "$work/runsn.elf"
    boot_runs "$work/runsn.elf" runsn
    same "$(runs_seen runsn)" "$runs_line" "what the native object prints on the serial line"
    same "$(runs_where runsn)" "$(runs_where runs)" "the function the program failed in"
    case "$(runs_where runsn)" in lexs_*) ;; *) fail "the program failed outside the probe's code: $(runs_where runsn)" ;; esac
    if "$cancho" build tests/probes/bare_runs.cho tests/probes/bare_runs_sys.cho --target aarch64-none-elf --backend native --layout tests/native/asm/virt.layout --emit exe -o "$work/runsx.elf" > "$work/runsx.txt" 2>&1; then
        same "$(holds "$work/runsx.elf")" 1 "the switch in the native executable"
        boot_runs "$work/runsx.elf" runsx
        same "$(runs_seen runsx)" "$runs_line" "what the native executable prints on the serial line"
    else
        fail "an executable of a block that runs said: $(head -c 300 "$work/runsx.txt")"
    fi
    if "$cancho" build tests/probes/bare_runs.cho tests/probes/bare_runs_sys.cho --target aarch64-none-elf --backend native --no-registers --emit obj -o "$work/runsm.o" > "$work/runsm.txt" 2>&1; then
        ld.lld -T tests/probes/bare_runs/virt.ld "$work/runsboot.o" "$work/runsm.o" -o "$work/runsm.elf"
        boot_runs "$work/runsm.elf" runsm
        same "$(runs_seen runsm)" "$runs_line" "what the native object with its variables in memory prints"
    else
        fail "--no-registers said: $(head -c 300 "$work/runsm.txt")"
    fi
fi
end

# Two programs in blocks of their own, each told "later" by its system three times (docs/bare-system.md, 11f): the kernel enters
# whichever waits, in turn, and each goes on where it was, with its own argument; one ends with 42, the other traps after its waits.
begin a_block_that_runs_is_left_to_wait_and_entered_again
if "$cancho" build tests/probes/bare_runs_wait.cho tests/probes/bare_runs_wait_sys.cho --target aarch64-none-elf --emit ll -o "$work/wait.ll" > "$work/wait.txt" 2>&1; then
    same "$(calls_undefined "$work/wait.ll" | sed 's/cancho_switch //')" "" "what the module calls and does not define"
    same "$(grep -c '^define internal void @cancho_runs_resume(' "$work/wait.ll")" 1 "a program that waits is entered again by one function"
else
    fail "a program that waits said: $(head -c 300 "$work/wait.txt")"
fi
if command -v qemu-system-aarch64 > /dev/null 2>&1 && command -v ld.lld > /dev/null 2>&1 && "$cancho" build tests/probes/bare_runs_wait.cho tests/probes/bare_runs_wait_sys.cho --target aarch64-none-elf --emit obj -o "$work/wait.o" > "$work/waito.txt" 2>&1; then
    clang --target=aarch64-none-elf -c tests/native/asm/virt.S -o "$work/waitboot.o" && ld.lld -T tests/probes/bare_runs/virt.ld "$work/waitboot.o" "$work/wait.o" -o "$work/wait.elf"
    rm -f "$work/wait.serial"
    (qemu-system-aarch64 -M virt -cpu cortex-a72 -m 2G -display none -nic none -serial "file:$work/wait.serial" -kernel "$work/wait.elf" > /dev/null 2>&1 &
     pid=$!; n=0; while [ $n -lt 200 ] && ! grep -q '^d' "$work/wait.serial" 2> /dev/null; do sleep 0.1; n=$((n + 1)); done; sleep 1; kill $pid 2> /dev/null; wait $pid 2> /dev/null)
    same "$(tr '\n' '/' < "$work/wait.serial")" " 1:4/ 2:4/a 1:4/b 2:4/a 1:4/b 2:4/a 1:2=42/b 2:3=1/d/" "what the probe prints on the serial line"
else
    echo "freestanding: no qemu-system-aarch64 or ld.lld here: the blocks that wait were built and not booted" >&2
fi
end

# Two programs whose every call of the clock is "later" once (docs/bare-system.md, 11g): each leaves its block at each call and is asked again when
# it is entered again, and its count of calls answered is its own. Built by LLVM and by the backend of cancho's own, the serial is the same.
begin a_block_that_runs_is_left_at_any_call_and_entered_again
turns=" 1:4/ 2:4/a 1:4/b 2:4/a 1:4/b 2:4/a 1:4/b 2:4/a 1:4/b 2:4/a 1:2=51/b 2:2=52/d/"
if "$cancho" build tests/probes/bare_runs_turns.cho tests/probes/bare_runs_turns_sys.cho --target aarch64-none-elf --emit ll -o "$work/turns.ll" > "$work/turns.txt" 2>&1; then
    # every function the system block writes for a call checks for "later": write, flush and the clock here
    same "$(grep -c 'icmp eq i64 %r, -9223372036854775808' "$work/turns.ll")" 4 "the calls that check for later"
else
    fail "a program left at any call said: $(head -c 300 "$work/turns.txt")"
fi
for backend in llvm native; do
    if command -v qemu-system-aarch64 > /dev/null 2>&1 && command -v ld.lld > /dev/null 2>&1 && "$cancho" build tests/probes/bare_runs_turns.cho tests/probes/bare_runs_turns_sys.cho --target aarch64-none-elf --emit obj --backend $backend -o "$work/turns.$backend.o" > "$work/turnso.txt" 2>&1; then
        clang --target=aarch64-none-elf -c tests/native/asm/virt.S -o "$work/turnsboot.o" && ld.lld -T tests/probes/bare_runs/virt.ld "$work/turnsboot.o" "$work/turns.$backend.o" -o "$work/turns.$backend.elf"
        rm -f "$work/turns.serial"
        (qemu-system-aarch64 -M virt -cpu cortex-a72 -m 2G -display none -nic none -serial "file:$work/turns.serial" -kernel "$work/turns.$backend.elf" > /dev/null 2>&1 &
         pid=$!; n=0; while [ $n -lt 200 ] && ! grep -q '^d' "$work/turns.serial" 2> /dev/null; do sleep 0.1; n=$((n + 1)); done; sleep 1; kill $pid 2> /dev/null; wait $pid 2> /dev/null)
        same "$(tr '\n' '/' < "$work/turns.serial")" "$turns" "what the probe prints on the serial line, built by $backend"
    else
        echo "freestanding: no qemu-system-aarch64 or ld.lld here, or the $backend object was not made: the blocks left at any call were not booted" >&2
    fi
done
end

# A function that asks its system more than once is asked again where it was told "later" (docs/bare-system.md, 11g): `dir_stat` asks three
# times, and a system that answers one call each time the program is entered gives all three in three more entries. A `dir_stat` that went back
# to its first ask would be left waiting for ever. Built by LLVM and by the backend of cancho's own, the serial is the same.
begin a_function_that_asks_three_times_is_asked_again_where_it_was
stats=" 4/ 4/ 4/s 2=163/#4/d/"
if "$cancho" build tests/probes/bare_runs_stat.cho tests/probes/bare_runs_stat_sys.cho --target aarch64-none-elf --emit ll -o "$work/stat.ll" > "$work/stat.txt" 2>&1; then
    same "$(sed -n '/^define void @cancho_dir_stat/,/^}/p' "$work/stat.ll" | grep -c 'br label %lent$')" 1 "the branches back to the first ask: its own, and not the second's or the third's"
else
    fail "a program that asks about a file said: $(head -c 300 "$work/stat.txt")"
fi
for backend in llvm native; do
    if command -v qemu-system-aarch64 > /dev/null 2>&1 && command -v ld.lld > /dev/null 2>&1 && "$cancho" build tests/probes/bare_runs_stat.cho tests/probes/bare_runs_stat_sys.cho --target aarch64-none-elf --emit obj --backend $backend -o "$work/stat.$backend.o" > "$work/stato.txt" 2>&1; then
        clang --target=aarch64-none-elf -c tests/native/asm/virt.S -o "$work/statboot.o" && ld.lld -T tests/probes/bare_runs/virt.ld "$work/statboot.o" "$work/stat.$backend.o" -o "$work/stat.$backend.elf"
        rm -f "$work/stat.serial"
        (qemu-system-aarch64 -M virt -cpu cortex-a72 -m 2G -display none -nic none -serial "file:$work/stat.serial" -kernel "$work/stat.$backend.elf" > /dev/null 2>&1 &
         pid=$!; n=0; while [ $n -lt 200 ] && ! grep -q '^d' "$work/stat.serial" 2> /dev/null; do sleep 0.1; n=$((n + 1)); done; sleep 1; kill $pid 2> /dev/null; wait $pid 2> /dev/null)
        same "$(tr '\n' '/' < "$work/stat.serial")" "$stats" "what the probe prints on the serial line, built by $backend"
    else
        echo "freestanding: no qemu-system-aarch64 or ld.lld here, or the $backend object was not made: the file asked about was not booted" >&2
    fi
done
end

# A program that listens (docs/bare-system.md, 11h): a `Ports` the block makes, `tcp_listen` held to its bound, `tcp_accept` told "later"
# twice before a connection is taken, and what comes on it read. Built by LLVM and by the backend of cancho's own, the serial is the same.
begin a_block_that_runs_listens_and_takes_a_connection
if "$cancho" build tests/probes/bare_runs_listen.cho tests/probes/bare_runs_listen_sys.cho --target aarch64-none-elf --emit ll -o "$work/listen.ll" > "$work/listen.txt" 2>&1; then
    same "$(grep -c '^define void @cancho_net_tcp_listen(' "$work/listen.ll") $(grep -c '^define void @cancho_net_tcp_accept(' "$work/listen.ll")" "1 1" "listening and taking, written by the block"
    same "$(grep -c 'call void @cancho_sys_listen_check(' "$work/listen.ll")" 1 "the port held to its bound"
else
    fail "a program that listens said: $(head -c 300 "$work/listen.txt")"
fi
for backend in llvm native; do
    if command -v qemu-system-aarch64 > /dev/null 2>&1 && command -v ld.lld > /dev/null 2>&1 && "$cancho" build tests/probes/bare_runs_listen.cho tests/probes/bare_runs_listen_sys.cho --target aarch64-none-elf --emit obj --backend $backend -o "$work/listen.$backend.o" > "$work/listeno.txt" 2>&1; then
        clang --target=aarch64-none-elf -c tests/native/asm/virt.S -o "$work/listenboot.o" && ld.lld -T tests/probes/bare_runs/virt.ld "$work/listenboot.o" "$work/listen.$backend.o" -o "$work/listen.$backend.elf"
        rm -f "$work/listen.serial"
        (qemu-system-aarch64 -M virt -cpu cortex-a72 -m 2G -display none -nic none -serial "file:$work/listen.serial" -kernel "$work/listen.$backend.elf" > /dev/null 2>&1 &
         pid=$!; n=0; while [ $n -lt 200 ] && ! grep -q '^d' "$work/listen.serial" 2> /dev/null; do sleep 0.1; n=$((n + 1)); done; sleep 1; kill $pid 2> /dev/null; wait $pid 2> /dev/null)
        same "$(tr '\n' '/' < "$work/listen.serial")" " 1:4/ 1:4/hi 1:2=2/d/" "what the probe prints on the serial line, built by $backend"
    else
        echo "freestanding: no qemu-system-aarch64 or ld.lld here, or the $backend object was not made: the block that listens was not booted" >&2
    fi
done
end

# The other end, and a handle that does not wait (docs/bare-system.md, 11j): `listener_nonblocking` and `conn_nonblocking` are the module's
# `nonblocking`, `conn_peer` its `peer`, and minus 11 from `take` and `receive` is `Again`. The system answers "not yet" only to a handle made
# not to wait, so a program whose calls never reached it fails. Built by LLVM and by the backend of cancho's own, the serial is the same.
begin a_block_that_runs_asks_the_other_end_and_does_not_wait
if "$cancho" build tests/probes/bare_runs_peer.cho tests/probes/bare_runs_peer_sys.cho --target aarch64-none-elf --emit ll -o "$work/peer.ll" > "$work/peer.txt" 2>&1; then
    same "$(calls_undefined "$work/peer.ll")" "cancho_switch " "what the module calls and does not define: only the switch, which is its \`module asm\`"
    same "$(awk '/^define i64 @cancho_conn_peer\(/ { on = 1 } on && /call i64 @lexs_/ { print "asked"; exit } on && /^}/ { exit }' "$work/peer.ll")" "asked" "the other end is the module's \`peer\`"
    same "$(awk '/^define i64 @cancho_net_nonblocking\(/ { on = 1 } on && /call i64 @lexs_/ { print "asked"; exit } on && /^}/ { exit }' "$work/peer.ll")" "asked" "and a handle made not to wait its \`nonblocking\`"
else
    fail "a program that asks the other end said: $(head -c 300 "$work/peer.txt")"
fi
# with a system that has neither, the other end is a trap and a handle made not to wait is answered 0, asking nothing
sed '/^\/\/ The other end, and a handle that does not wait/,$d' tests/probes/bare_runs_peer_sys.cho > "$work/nopeer_sys.cho"
if "$cancho" build tests/probes/bare_runs_peer.cho "$work/nopeer_sys.cho" --target aarch64-none-elf --emit ll -o "$work/nopeer.ll" > "$work/nopeer.txt" 2>&1; then
    same "$(calls_undefined "$work/nopeer.ll")" "cancho_switch " "what the module calls and does not define, when the system has neither: only the switch, which is its \`module asm\`"
    same "$(awk '/^define i64 @cancho_conn_peer\(/ { on = 1 } on && /call void @cancho_trap\(/ { print "trap"; exit } on && /^}/ { exit }' "$work/nopeer.ll")" "trap" "asking the other end of a system that has no \`peer\` is a trap"
    same "$(awk '/^define i64 @cancho_net_nonblocking\(/ { on = 1; next } on && /^}/ { exit } on && /@lexs_|@cancho_trap/ { print "asked"; exit } on && /ret i64 0$/ { print "0" }' "$work/nopeer.ll")" "0" "and with no \`nonblocking\` the call is answered 0, asking nothing"
else
    fail "with a system that has neither, the build said: $(head -c 300 "$work/nopeer.txt")"
fi
for backend in llvm native; do
    if command -v qemu-system-aarch64 > /dev/null 2>&1 && command -v ld.lld > /dev/null 2>&1 && "$cancho" build tests/probes/bare_runs_peer.cho tests/probes/bare_runs_peer_sys.cho --target aarch64-none-elf --emit obj --backend $backend -o "$work/peer.$backend.o" > "$work/peero.txt" 2>&1; then
        clang --target=aarch64-none-elf -c tests/native/asm/virt.S -o "$work/peerboot.o" && ld.lld -T tests/probes/bare_runs/virt.ld "$work/peerboot.o" "$work/peer.$backend.o" -o "$work/peer.$backend.elf"
        rm -f "$work/peer.serial"
        (qemu-system-aarch64 -M virt -cpu cortex-a72 -m 2G -display none -nic none -serial "file:$work/peer.serial" -kernel "$work/peer.$backend.elf" > /dev/null 2>&1 &
         pid=$!; n=0; while [ $n -lt 200 ] && ! grep -q '^d' "$work/peer.serial" 2> /dev/null; do sleep 0.1; n=$((n + 1)); done; sleep 1; kill $pid 2> /dev/null; wait $pid 2> /dev/null)
        same "$(tr '\n' '/' < "$work/peer.serial")" "hi 1:2=11112/d/" "what the probe prints on the serial line, built by $backend"
    else
        echo "freestanding: no qemu-system-aarch64 or ld.lld here, or the $backend object was not made: the block that asks the other end was not booted" >&2
    fi
done
end

begin an_object_for_no_system_is_an_elf_for_aarch64
if "$cancho" build tests/probes/freestanding.cho --std --target aarch64-none-elf --emit obj -o "$work/bare.o" > "$work/obj.txt" 2>&1; then
    # The four bytes of the magic, then (at 18) the machine: 183, AArch64, little-endian.
    same "$(od -An -tx1 -N4 "$work/bare.o" | tr -d ' \n')" "7f454c46" "the magic"
    same "$(od -An -tx1 -j18 -N2 "$work/bare.o" | tr -d ' \n')" "b700" "the machine"
else
    fail "--emit obj said: $(head -c 300 "$work/obj.txt")"
fi
end

# The same object from the native backend (docs/native-backend.md section 13): no clang is started, the allocator in it is code the native backend made, and
# the only names it leaves to the link are the heap's two ends, as for the object clang makes. `nm` is the judge: it is not the compiler's.
begin a_native_object_for_no_system_leaves_the_heaps_two_ends_to_the_link
if "$cancho" build tests/probes/bare_heap.cho --std --target aarch64-none-elf --emit obj --backend native --clang /nonexistent/clang -o "$work/heap.native.o" > "$work/heap.native.txt" 2>&1; then
    same "$(nm -u "$work/heap.native.o" | awk '{ print $NF }' | LC_ALL=C sort | tr '\n' ' ')" "__cancho_heap_end __cancho_heap_start " "what the native object does not define"
    same "$(nm "$work/heap.native.o" | awk '$2 == "T" && ($3 == "malloc" || $3 == "free" || $3 == "main") { print $3 }' | LC_ALL=C sort | tr '\n' ' ')" "free main malloc " "the allocator and the program, defined in it"
    if "$cancho" build tests/probes/bare_heap.cho --std --target aarch64-none-elf --emit obj -o "$work/heap.llvm.o" > /dev/null 2>&1; then
        same "$(nm -u "$work/heap.llvm.o" | awk '{ print $NF }' | LC_ALL=C sort | tr '\n' ' ')" "__cancho_heap_end __cancho_heap_start " "what clang's object does not define"
    else
        fail "the LLVM backend did not make the object to compare with"
    fi
else
    fail "--emit obj --backend native said: $(head -c 300 "$work/heap.native.txt")"
fi
# A program for Linux leaves only functions of the C library: no name of the compiler's runtime, and no function of LLVM's.
"$cancho" build tests/probes/bare_heap.cho --std --host linux-aarch64 --emit obj --backend native -o "$work/hosted.native.o" > "$work/hosted.native.txt" 2>&1
same "$?" 0 "the status for Linux"
same "$(nm -u "$work/hosted.native.o" | grep -c 'cancho\|llvm')" 0 "names of the runtime or of LLVM left to the link"
case "$(nm -u "$work/hosted.native.o" | grep -c ' malloc$')" in 1) ;; *) fail "the object for Linux does not ask the C library for malloc" ;; esac
end

begin a_program_for_no_system_is_not_linked_by_the_compiler
"$cancho" build tests/probes/freestanding.cho --std --target aarch64-none-elf -o "$work/bare.out" > "$work/exe.txt" 2>&1
same "$?" 2 "the status without --emit"
same "$(head -1 "$work/exe.txt")" '`--target aarch64-none-elf` makes an object file or a module, which the program'"'"'s own link script places: add `--emit obj` or `--emit ll`' "what it says"
"$cancho" run tests/probes/freestanding.cho --std --target aarch64-none-elf > "$work/run.txt" 2>&1
same "$?" 2 "the status of run"
end

# A builtin that needs a system (docs/freestanding.md 5). In a function nothing calls it is left out with the function; reached, it is refused by a rule, where it is written,
# and not by clang at a name the program never wrote.
begin a_builtin_that_needs_a_system_is_refused_only_if_the_program_reaches_it
if "$cancho" build tests/probes/bare_hosted.cho --target aarch64-none-elf --emit ll -o "$work/unreached.ll" > "$work/unreached.txt" 2>&1; then
    same "$(calls_undefined "$work/unreached.ll")" "" "what the module calls and does not define"
    same "$(grep -c 'needs-system' "$work/unreached.ll")" 0 "the note went with the function"
else
    fail "with the call not reached, the build said: $(head -c 300 "$work/unreached.txt")"
fi
sed 's/^    release(io);$/    borrow mut io as \&!i in { say(i, 65); }\
    release(io);/' tests/probes/bare_hosted.cho > "$work/reached.cho"
same "$(grep -c 'say(i, 65)' "$work/reached.cho")" 1 "the call was written in"
"$cancho" build "$work/reached.cho" --target aarch64-none-elf --emit obj -o "$work/reached.o" > "$work/reached.txt" 2>&1
same "$?" 1 "the status with the call reached"
same "$(head -1 "$work/reached.txt" | sed 's/^[^:]*:\([0-9]*:[0-9]*\): error: \(The program reaches something this target cannot do\).*/\1 \2/')" "7:12 The program reaches something this target cannot do" "where and what"
same "$(ls "$work" | grep -c '^reached.o$')" 0 "no object is written"
"$cancho" check "$work/reached.cho" --target aarch64-none-elf --output json 2> /dev/null | grep -c '"rule": "unsupported-on-target"' > "$work/tagged.txt"
same "$(cat "$work/tagged.txt")" 1 "check says it with the rule's tag"
if ! "$cancho" build "$work/reached.cho" -o "$work/reached" > "$work/reachedhost.txt" 2>&1; then
    fail "for this machine the same program is refused: $(head -c 300 "$work/reachedhost.txt")"
fi
end

# A program for a system that keeps it apart (docs/program-target.md): every call of the system is an `svc`. The module defines all it calls, `@cancho_svc` is
# the one function that leaves it, each function of the runtime asks by the number of its operation (the list of `syscode.system_files` and `system_glue`,
# written out here, not read from the compiler), and the entry asks for the arguments (1001) and says the program ended (1000).
# asked FUNCTION FILE: the number the function of the runtime asks `@cancho_svc` with, in module FILE.
asked() {
    awk -v fn="define [a-z0-9 ]*@$1\\\\(" '$0 ~ fn { inside = 1; next } inside && /^}/ { inside = 0 } inside && /@cancho_svc\(i64 [0-9]+/ { match($0, /@cancho_svc\(i64 [0-9]+/); print substr($0, RSTART + 16, RLENGTH - 16); exit }' "$2"
}
begin a_program_asks_its_system_by_svc_and_by_the_number_of_each_operation
if "$cancho" build tests/probes/bare_program.cho --target aarch64-none-elf --program --emit ll -o "$work/program.ll" > "$work/program.txt" 2>&1; then
    same "$(calls_undefined "$work/program.ll")" "" "what the module calls and does not define"
    same "$(grep -c '^define i64 @cancho_svc(i64 %op, ...) naked noinline {$' "$work/program.ll")" 1 "the one function that leaves the program"
    same "$(grep -c 'mov x8, x0\\0Amov x0, x1\\0Amov x1, x2\\0Amov x2, x3\\0Amov x3, x4\\0Amov x4, x5\\0Amov x5, x6\\0Amov x6, x7\\0Asvc #0\\0Aret' "$work/program.ll")" 1 "its text"
    for pair in cancho_write_bytes:1 write:2 getchar:3 cancho_flush_out:4 cancho_arg:5 cancho_dir_open:6 cancho_dir_step:7 cancho_open:8 cancho_fd_read:9 \
        cancho_fd_pread:10 cancho_fd_size:11 cancho_fd_close:12 cancho_dir_list:13 cancho_dir_next:14 cancho_dir_stat:16 cancho_fd_write:17 cancho_fd_sync:18 \
        cancho_fd_lock:19 cancho_dir_rename:20 cancho_dir_remove:21 cancho_clock_ms:23 cancho_net_tcp_connect:24 cancho_net_conn_read:25 cancho_net_conn_write:26 \
        cancho_poller_new:27 cancho_poller_ctl:28 cancho_poller_remove:29 cancho_poller_wait:30 cancho_net_tcp_listen:31 cancho_net_tcp_accept:32 \
        cancho_fd_pwrite:33 cancho_fd_truncate:34 cancho_conn_peer:35 cancho_net_nonblocking:36; do
        same "$(asked "${pair%%:*}" "$work/program.ll")" "${pair#*:}" "the number ${pair%%:*} asks with"
    done
    same "$(grep -c '@cancho_svc(i64 1001)' "$work/program.ll")" 1 "the entry asks how many arguments there are"
    same "$(grep -c '@cancho_svc(i64 1000, i64 %w)' "$work/program.ll")" 1 "and says the program has ended, with main's value"
    same "$(grep -c '@cancho_sys_on' "$work/program.ll" | tr -d ' ')" "$(grep -c '^@cancho_sys_on = global' "$work/program.ll")" "nothing waits for a lent system"
else
    fail "--program --emit ll said: $(head -c 300 "$work/program.txt")"
fi
end

# The same program as an object by each backend: the function that leaves it is the same ten instructions, linked at the address a system's layout gives.
begin a_program_is_the_same_svc_by_both_backends
if command -v llvm-objdump > /dev/null 2>&1 && command -v ld.lld > /dev/null 2>&1; then
    printf 'ENTRY(cancho_program_start)\nSECTIONS { . = 0x400000; .text : { *(.text .text.*) } . = ALIGN(4096); .rodata : { *(.rodata .rodata.*) } . = ALIGN(4096); .data : { *(.data .data.*) } .bss : { *(.bss .bss.* COMMON) } . = ALIGN(4096); __cancho_heap_start = .; __cancho_heap_end = 0x3400000; }\n' > "$work/program.ld"
    for b in llvm native; do
        if "$cancho" build tests/probes/bare_program.cho --target aarch64-none-elf --program --backend $b --emit obj -o "$work/program-$b.o" > "$work/program-$b.txt" 2>&1 \
            && ld.lld -T "$work/program.ld" "$work/program-$b.o" -o "$work/program-$b.elf" > "$work/link-$b.txt" 2>&1; then
            llvm-objdump -d --no-show-raw-insn "$work/program-$b.elf" | sed -n '/<cancho_svc>:/,/^$/p' | sed 1d | grep -v '^$' | sed 's/^ *[0-9a-f]*: *//; s/^[[:space:]]*//; s/#0x0$/#0/' | tr -s ' \t' ' ' | tr '\n' ';' > "$work/svc-$b.txt"
            same "$(cat "$work/svc-$b.txt")" "mov x8, x0;mov x0, x1;mov x1, x2;mov x2, x3;mov x3, x4;mov x4, x5;mov x5, x6;mov x6, x7;svc #0;ret;" "the function that leaves it, --backend $b"
            same "$(llvm-readelf -h "$work/program-$b.elf" | grep -c 'Entry point address: *0x400028')" 1 "the entry, the function after it, --backend $b"
        else
            fail "--backend $b: $(head -c 300 "$work/program-$b.txt") $(head -c 300 "$work/link-$b.txt")"
        fi
    done
else
    echo "freestanding: no llvm-objdump or ld.lld here: the program was not disassembled" >&2
fi
end

# `--program` is of the target with no system, and a program does not lend a system: both are refused, and nothing is written.
begin a_program_is_refused_where_it_is_not_one
"$cancho" build tests/probes/bare_program.cho --program --emit obj -o "$work/hosted-program.o" > "$work/hosted-program.txt" 2>&1
same "$?" 2 "the status of --program without the target"
same "$(head -1 "$work/hosted-program.txt")" '`--program` builds a program for a system that keeps it apart: it goes with `--target aarch64-none-elf`' "what it says"
"$cancho" build tests/probes/bare_system_files.cho tests/probes/bare_system_fs.cho --target aarch64-none-elf --program --emit obj -o "$work/lends.o" > "$work/lends.txt" 2>&1
same "$?" 1 "the status of a program with a system block"
same "$(grep -c 'The program reaches something this target cannot do' "$work/lends.txt")" 1 "the rule"
same "$(ls "$work" | grep -c '^lends.o$\|^hosted-program.o$')" 0 "no object is written"
end

# The way down to a program (docs/cpu.md section 7): `cpu_run_el0` is one call of `@cancho_el0_run`, and the module has that function and
# `@cancho_el0_left`, which a kernel's vector table branches to by name, so it is not `internal`. Both are written by hand, as naked
# functions of one string of assembly, for either backend. The words below are what clang's assembler made of the two lists of
# instructions (`llvm-objdump -d`, as bytes): each object must hold them, and the two disassemble to the same instructions.
el0_run=ffc302d1f35300a9f55b01a9f76302a9f96b03a9fb7304a9fd7b05a9e827066dea2f076dec37086dee3f096de05300f9017c40f9014118d5018040f9214018d5018440f9210c6492014018d5019040f901441bd5019440f921441bd5008449ad028c4aad04944bad069c4cad08a44dad0aac4ead0cb44fad0ebc50ad10c451ad12cc52ad14d453ad16dc54ad18e455ad1aec56ad1cf457ad1efc58ad020c41a9041442a9061c43a9082444a90a2c45a90c3446a90e3c47a9104448a9124c49a914544aa9165c4ba918644ca91a6c4da91c744ea91e7840f9000440a9e0039fd6
el0_left=e15b40f9220c01a9241402a9261c03a9282404a92a2c05a92c3406a92e3c07a9304408a9324c09a934540aa9365c0ba938640ca93a6c0da93c740ea93e7800f9e20fc1a8220c00a9024138d5227c00f9224038d5228000f9024038d5228400f9025238d5228800f9026038d5228c00f902443bd5229000f922443bd5229400f9208409ad228c0aad24940bad269c0cad28a40dad2aac0ead2cb40fad2ebc10ad30c411ad32cc12ad34d413ad36dc14ad38e415ad3aec16ad3cf417ad3efc18adf35340a9f55b41a9f76342a9f96b43a9fb7344a9fd7b45a9e827466dea2f476dec37486dee3f496dffc30291c0035fd6
# has FILE WORDS: how many times the bytes are in the file
has() { od -An -tx1 -v "$1" | tr -d ' \n' | grep -o "$2" | wc -l | tr -d ' '; }
# el0_code OBJECT: the instructions of the two functions, one a line, without their addresses
el0_code() {
    for f in cancho_el0_run cancho_el0_left; do
        llvm-objdump -d --no-show-raw-insn "$1" | sed -n "/<$f>:/,/^\$/p" | sed 1d | grep -v '^$' | sed 's/^ *[0-9a-f]*: *//; s/^[[:space:]]*//' | tr -s ' \t' ' '
    done
}
begin the_way_down_to_a_program_is_the_same_two_functions_by_both_backends
for b in llvm native; do
    if "$cancho" build tests/probes/bare_el0.cho --target aarch64-none-elf --backend $b --emit ll -o "$work/el0-$b.ll" > "$work/el0-$b.txt" 2>&1; then
        same "$(calls_undefined "$work/el0-$b.ll")" "" "what the module calls and does not define, --backend $b"
        same "$(grep -c '^define i64 @cancho_el0_run(ptr %regs) naked noinline {$' "$work/el0-$b.ll")" 1 "the way down, --backend $b"
        same "$(grep -c '^define void @cancho_el0_left() naked noinline {$' "$work/el0-$b.ll")" 1 "the way back, which is not internal, --backend $b"
        same "$(grep -c '^module asm' "$work/el0-$b.ll")" 0 "no assembly of the module's own, --backend $b"
        same "$(grep -c 'call i64 @cancho_el0_run(ptr %t[0-9]*)$' "$work/el0-$b.ll")" 1 "the builtin is one call, --backend $b"
        same "$(grep -B8 'call i64 @cancho_el0_run(ptr %t' "$work/el0-$b.ll" | grep -c 'icmp ult i64 %t[0-9]*, 102$')" 1 "after the check that the registers are 102 words, --backend $b"
    else
        fail "--backend $b --emit ll said: $(head -c 300 "$work/el0-$b.txt")"
    fi
    if "$cancho" build tests/probes/bare_el0.cho --target aarch64-none-elf --backend $b --emit obj -o "$work/el0-$b.o" > "$work/el0-$b.txt" 2>&1; then
        same "$(has "$work/el0-$b.o" "$el0_run")" 1 "the 56 words of the way down, --backend $b"
        same "$(has "$work/el0-$b.o" "$el0_left")" 1 "the 60 words of the way back, --backend $b"
        same "$(nm "$work/el0-$b.o" | awk '$3 == "cancho_el0_left" || $3 == "cancho_el0_run" { printf "%s %s;", $2, $3 }')" "T cancho_el0_left;T cancho_el0_run;" "both are the link's to name, --backend $b"
    else
        fail "--backend $b --emit obj said: $(head -c 300 "$work/el0-$b.txt")"
    fi
done
# a program that never goes down has neither function
same "$(grep -c 'cancho_el0' "$work/runs.ll")" 0 "a module that does not go down has neither"
if command -v llvm-objdump > /dev/null 2>&1 && [ -f "$work/el0-llvm.o" ] && [ -f "$work/el0-native.o" ]; then
    el0_code "$work/el0-llvm.o" > "$work/el0-llvm.code"
    el0_code "$work/el0-native.o" > "$work/el0-native.code"
    same "$(wc -l < "$work/el0-llvm.code" | tr -d ' ')" 116 "the instructions of the two functions"
    same "$(cmp "$work/el0-native.code" "$work/el0-llvm.code" 2>&1)" "" "the native backend's instructions against clang's"
    same "$(sed -n '1p;56p;57p;116p' "$work/el0-native.code" | tr '\n' ';')" "sub sp, sp, #0xb0;eret;ldr x1, [sp, #0xb0];ret;" "where each begins and ends"
else
    echo "freestanding: no llvm-objdump here: the way down was not disassembled" >&2
fi
# on another machine there is no program to go down to: a trap, and neither function
if "$cancho" build tests/probes/bare_el0.cho --emit ll -o "$work/el0-host.ll" > "$work/el0-host.txt" 2>&1; then
    same "$(grep -c 'cancho_el0\|eret' "$work/el0-host.ll")" 0 "nothing of it in the module for this machine"
else
    fail "--emit ll for this machine said: $(head -c 300 "$work/el0-host.txt")"
fi
end

# The probe booted (docs/cpu.md section 7): a program of seven instructions run at EL0 twice, the second from where the first left.
# Each line is why it left (0: a synchronous exception), x0, x8, the exception's class (21: `svc`), the program counter from the
# program's start, and three words of the vector registers (one the program wrote, two it did not). The boot page with the vector
# table is tests/native/asm/virt_el0.S, assembled by clang for the two objects and by the compiler for its own executable.
el0_line="0 42 7 21 16 42 7 9 0 43 7 21 24 42 7 9 d "
begin a_program_runs_at_el0_and_the_kernel_is_entered_again_when_it_asks
if [ $booting = yes ] && [ -f "$work/el0-llvm.o" ] && [ -f "$work/el0-native.o" ]; then
    clang --target=aarch64-none-elf -c tests/native/asm/virt_el0.S -o "$work/el0boot.o"
    for b in llvm native; do
        ld.lld -T tests/probes/bare_runs/virt.ld "$work/el0boot.o" "$work/el0-$b.o" -o "$work/el0-$b.elf"
        boot_runs "$work/el0-$b.elf" "el0-$b"
        same "$(tr '\n' ' ' < "$work/el0-$b.serial")" "$el0_line" "what the probe prints on the serial line, --backend $b"
    done
    if "$cancho" build tests/probes/bare_el0.cho --target aarch64-none-elf --backend native --layout tests/native/asm/virt_el0.layout --emit exe -o "$work/el0x.elf" > "$work/el0x.txt" 2>&1; then
        boot_runs "$work/el0x.elf" el0x
        same "$(tr '\n' ' ' < "$work/el0x.serial")" "$el0_line" "what the native executable prints on the serial line"
    else
        fail "an executable of the probe said: $(head -c 300 "$work/el0x.txt")"
    fi
    # the test can fail: with the second `svc` an instruction that is not one, the program leaves for another reason (class 0)
    sed 's/mmio_write32(m, start + 20, 0xd4000001);/mmio_write32(m, start + 20, 0x00000000);/' tests/probes/bare_el0.cho > "$work/el0bad.cho"
    if "$cancho" build "$work/el0bad.cho" --target aarch64-none-elf --emit obj -o "$work/el0bad.o" > "$work/el0bad.txt" 2>&1; then
        ld.lld -T tests/probes/bare_runs/virt.ld "$work/el0boot.o" "$work/el0bad.o" -o "$work/el0bad.elf"
        boot_runs "$work/el0bad.elf" el0bad
        same "$(tr '\n' ' ' < "$work/el0bad.serial")" "0 42 7 21 16 42 7 9 0 43 7 0 20 42 7 9 d " "what a program with an instruction that is not one prints"
    else
        fail "the changed probe said: $(head -c 300 "$work/el0bad.txt")"
    fi
    # the same program with its registers in an `Mmio`'s memory (`cpu_run_el0_in`, docs/cores.md), by both backends: the same line
    for b in llvm native; do
        if "$cancho" build tests/probes/bare_el0_in.cho --target aarch64-none-elf --backend $b --emit obj -o "$work/el0in-$b.o" > "$work/el0in-$b.txt" 2>&1; then
            ld.lld -T tests/probes/bare_runs/virt.ld "$work/el0boot.o" "$work/el0in-$b.o" -o "$work/el0in-$b.elf"
            boot_runs "$work/el0in-$b.elf" "el0in-$b"
            same "$(tr '\n' ' ' < "$work/el0in-$b.serial")" "$el0_line" "the registers in an Mmio's memory, --backend $b"
        else
            fail "--backend $b: the probe with its registers in an Mmio said: $(head -c 300 "$work/el0in-$b.txt")"
        fi
    done
    # and the check can fail: the registers written at the very end of the bound, and the first run given them 8 bytes further on, past the
    # bound, is a trap before the program runs: nothing is printed. (Given them where they are, the same probe prints the same line.)
    sed 's/let at = 0x480f0000;/let at = 0x480ffcd0;/; s/let first = down(p, m, at);/let first = down(p, m, at + 8);/' tests/probes/bare_el0_in.cho > "$work/el0inbad.cho"
    if "$cancho" build "$work/el0inbad.cho" --target aarch64-none-elf --emit obj -o "$work/el0inbad.o" > "$work/el0inbad.txt" 2>&1; then
        ld.lld -T tests/probes/bare_runs/virt.ld "$work/el0boot.o" "$work/el0inbad.o" -o "$work/el0inbad.elf"
        boot_runs "$work/el0inbad.elf" el0inbad
        same "$(tr '\n' ' ' < "$work/el0inbad.serial")" "" "registers that do not fit in the bound are a trap"
    else
        fail "the changed probe said: $(head -c 300 "$work/el0inbad.txt")"
    fi
else
    echo "freestanding: no qemu-system-aarch64 or ld.lld here: the way down was built and not booted" >&2
fi
end

# The other cores of a kernel (docs/cores.md, edition 17): `main` on core 0 gives cores 1 to 3 a function and a shared word each, and each core
# writes in its word. A line for each core: its number, 1 if it started, and what it finished with (1000 times its number, and the sum to 10
# times it, by calls; core 3 never finishes: it calls until its own stack is spent, and its own check stops it, not core 0's or core 2's). The
# boot page, tests/native/asm/virt_cores.S, powers the three on with PSCI and sends them to `cancho_core_wait`.
cores_line="1 1 1055 2 1 2210 3 1 0 d "
# boot_cores ELF NAME: as boot_runs, with four processors
boot_cores() {
    rm -f "$work/$2.serial"
    (qemu-system-aarch64 -M virt -cpu cortex-a72 -smp 4 -m 2G -display none -nic none -serial "file:$work/$2.serial" -kernel "$1" > /dev/null 2>&1 &
     pid=$!; n=0; while [ $n -lt 300 ] && ! grep -q '^d' "$work/$2.serial" 2> /dev/null; do sleep 0.1; n=$((n + 1)); done; sleep 1; kill $pid 2> /dev/null; wait $pid 2> /dev/null)
}
begin three_other_cores_run_a_function_each_beside_core_0
for b in llvm native; do
    if "$cancho" build tests/probes/bare_cores.cho --target aarch64-none-elf --backend $b --emit ll -o "$work/cores-$b.ll" > "$work/cores-$b.txt" 2>&1; then
        same "$(calls_undefined "$work/cores-$b.ll")" "" "what the module calls and does not define, --backend $b"
        same "$(grep -c "^@__cancho_core_stacks = external global i8$" "$work/cores-$b.ll")" 1 "the stacks are the link's, --backend $b"
        same "$(grep -c 'call void @cancho_core_go(i64 [123], ptr %t[0-9]*)$' "$work/cores-$b.ll")" 3 "each start is one call, --backend $b"
        same "$(grep -c '^define void @cancho_core_wait(i64 %n) noreturn noinline {$' "$work/cores-$b.ll")" 1 "the wait, which is not internal, --backend $b"
        same "$(grep -c '^define void @cancho_core_enter(ptr %rec) naked noinline {$' "$work/cores-$b.ll")" 1 "the way in, --backend $b"
        same "$(grep -c 'call void asm sideeffect "dc cvau, $0", "r"(i64 1191182336)$' "$work/cores-$b.ll") $(grep -c 'call void asm sideeffect "dsb ish\\0Aic iallu\\0Adsb ish\\0Aisb", ""()$' "$work/cores-$b.ll")" "1 1" "a line cleaned, and a core's instructions dropped, --backend $b"
    else
        fail "--backend $b --emit ll said: $(head -c 300 "$work/cores-$b.txt")"
    fi
    "$cancho" build tests/probes/bare_cores.cho --target aarch64-none-elf --backend $b --emit obj -o "$work/cores-$b.o" > "$work/cores-$b.txt" 2>&1 || fail "--backend $b --emit obj said: $(head -c 300 "$work/cores-$b.txt")"
done
# a kernel that starts no core has none of it, and its runtime's state is still reached through `tpidr_el1`, which `main` sets to 0
same "$(grep -c 'cancho_core_go\|cancho_core_wait\|__cancho_core_stacks' "$work/el0-llvm.ll")" 0 "a module that starts no core has none of the three"
same "$(grep -c 'msr tpidr_el1, $0' "$work/el0-llvm.ll")" 1 "main says it runs on core 0"
if command -v llvm-objdump > /dev/null 2>&1 && [ -f "$work/cores-llvm.o" ] && [ -f "$work/cores-native.o" ]; then
    for b in llvm native; do
        llvm-objdump -d --no-show-raw-insn "$work/cores-$b.o" | sed -n "/<cancho_core_enter>:/,/^\$/p" | sed 1d | grep -v '^$' | sed 's/^ *[0-9a-f]*: *//; s/^[[:space:]]*//; s/ *\/\/.*//' | tr -s ' \t' ' ' | sed 's/0x[0-9a-f]* <[^>]*>/1b/' > "$work/cores-$b.code"
    done
    same "$(wc -l < "$work/cores-llvm.code" | tr -d ' ')" 7 "the instructions of the way in"
    same "$(cmp "$work/cores-native.code" "$work/cores-llvm.code" 2>&1)" "" "the native backend's instructions against clang's"
    # `dc_cvau` and `ic_iallu` (with its barriers), as the native backend encodes them and as clang does
    for b in llvm native; do
        llvm-objdump -d --no-show-raw-insn "$work/cores-$b.o" | grep -E -o 'dc[[:space:]]+cvau, x[0-9]+|ic[[:space:]]+iallu|dsb[[:space:]]+ish' | tr -s ' \t' ' ' | sed 's/x[0-9]*$/x/' > "$work/cache-$b.code"
    done
    same "$(LC_ALL=C sort "$work/cache-llvm.code" | tr '\n' ';')" "dc cvau, x;dsb ish;dsb ish;ic iallu;" "the cache's instructions, clang"
    same "$(cmp "$work/cache-native.code" "$work/cache-llvm.code" 2>&1)" "" "the native backend's cache instructions against clang's"
else
    echo "freestanding: no llvm-objdump here: the way into a core was not disassembled" >&2
fi
if [ $booting = yes ] && [ -f "$work/cores-llvm.o" ] && [ -f "$work/cores-native.o" ]; then
    clang --target=aarch64-none-elf -c tests/native/asm/virt_cores.S -o "$work/coresboot.o"
    for b in llvm native; do
        ld.lld -T tests/probes/bare_cores/virt.ld "$work/coresboot.o" "$work/cores-$b.o" -o "$work/cores-$b.elf"
        boot_cores "$work/cores-$b.elf" "cores-$b"
        same "$(tr '\n' ' ' < "$work/cores-$b.serial")" "$cores_line" "what the probe prints on the serial line, --backend $b"
    done
    # the test can fail: a core that is never started leaves its word 0, and core 0 says so
    sed 's/cpu_core_start(p, "core", 2, work, two);/release(two);/' tests/probes/bare_cores.cho > "$work/coresbad.cho"
    if "$cancho" build "$work/coresbad.cho" --target aarch64-none-elf --emit obj -o "$work/coresbad.o" > "$work/coresbad.txt" 2>&1; then
        ld.lld -T tests/probes/bare_cores/virt.ld "$work/coresboot.o" "$work/coresbad.o" -o "$work/coresbad.elf"
        boot_cores "$work/coresbad.elf" coresbad
        same "$(tr '\n' ' ' < "$work/coresbad.serial")" "1 1 1055 2 0 0 3 1 0 d " "what a kernel that does not start core 2 prints"
    else
        fail "the changed probe said: $(head -c 300 "$work/coresbad.txt")"
    fi
else
    echo "freestanding: no qemu-system-aarch64 or ld.lld here: the other cores were built and not booted" >&2
fi
end
