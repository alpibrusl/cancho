# cli_front.sh -- the script of tests/commands/script_tests.cho for `compiler/clifront.cho`: `check` and `authority` with no `Exec` and no `Clock`, the entry a
# system that lends a program only its heap, streams, arguments and files can run (cancho-os's docs/compile.md). Built for this machine with a `main` of three lines,
# it must answer every command here as `cancho` does: the same bytes on each stream and the same exit status. $1 is the compiler, $2 a scratch directory.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
root=$(pwd)
work=$2
cd "$work" || exit 1

# The files: clifront.cho and every module it imports, followed from the `import selfhost.` lines (as cancho-os's build.sh follows them).
grep -H '^module selfhost\.' "$root"/compiler/*.cho "$root"/compiler/native/*.cho | sed 's/^\(.*\):module selfhost\.\([a-z0-9_]*\);.*/\2 \1/' > modules.txt
files=; todo=clifront; seen=" "
while [ -n "$todo" ]; do
    set -- $todo; m=$1; shift; todo="$*"
    case "$seen" in *" $m "*) continue ;; esac
    seen="$seen$m "
    f=$(awk -v m="$m" '$1 == m { print $2; exit }' modules.txt)
    [ -n "$f" ] || { echo "FAILS selfhost.$m is not a module of compiler/"; exit 0; }
    files="$files $f"
    todo=$(echo $todo $(sed -n 's/^import selfhost\.\([a-z0-9_]*\).*/\1/p' "$f"))
done
cat > front_main.cho << 'CHO'
import selfhost.clifront;

fn main(world: World) -> [] int {
    let Split { io, ffi, fs, heap, args } = split(world);
    release(ffi);
    var status = 0;
    borrow mut heap as &!h in {
        borrow mut io as &!i in {
            borrow args as &a in {
                borrow fs as &f in {
                    status = clifront.run(h, a, f, i);
                }
            }
        }
    }
    release(fs);
    release(args);
    release(heap);
    release(io);
    return status;
}
CHO
if "$cancho" build front_main.cho $files --std -o front > build.txt 2>&1; then echo "ok clifront builds, with no Exec and no Clock"; else echo "FAILS clifront builds: $(head -3 build.txt)"; exit 0; fi
# What it performs is what a kernel that reads files lends: nothing that writes a file, starts a program, tells the time or reaches a network.
"$cancho" authority front_main.cho $files --std 2>&1 | sed -n '2,/^never touches/p' | sed '$d' | tr -d ' ' | tr '\n' ' ' > front.row
echo "clifront performs: $(cat front.row)"

cp "$root/examples/hello.cho" "$root/examples/rational.cho" "$root/examples/tally.cho" .
cat > wrong.cho << 'CHO'
module wrong;

pub fn wrong(n: int) -> [] int {
    return n > 1;
}
CHO
same() { # NAME ARGS...: the two answer alike
    name=$1
    shift
    "$cancho" "$@" > a.out 2> a.err
    a=$?
    ./front "$@" > b.out 2> b.err
    b=$?
    if [ "$a" = "$b" ] && cmp -s a.out b.out && cmp -s a.err b.err; then echo "ok $name (status $a)"; else echo "FAILS $name: status $a and $b"; diff a.err b.err | head -5; fi
}
same "check, accepted" check hello.cho
same "check, accepted with the library" check tally.cho --std
same "check, refused" check rational.cho
same "check, two refusals in two files" check hello.cho wrong.cho
same "check, as data" check --output json hello.cho wrong.cho
same "check, no main" check wrong.cho
same "check, a file not there" check nothere.cho
same "check, no file" check
same "check, an unknown option" check --frobnicate hello.cho
same "check, for no system" check --target aarch64-none-elf hello.cho
same "authority" authority hello.cho
same "authority, with the library" authority tally.cho --std
same "authority, as data" authority --output json tally.cho --std
same "authority, for no system" authority --target aarch64-none-elf hello.cho
same "authority, for WASI" authority --target wasm32-wasip1 hello.cho
same "authority, refused" authority rational.cho
./front build hello.cho > c.out 2> c.err
c=$?
if [ "$c" = 2 ] && grep -q "has \`check\` and \`authority\` only" c.err; then echo "ok another command is a usage error"; else echo "FAILS another command: status $c"; fi
./front check --backend native hello.cho > c.out 2> c.err
c=$?
if [ "$c" = 2 ] && grep -q "not in this build" c.err; then echo "ok --backend is not in this build"; else echo "FAILS --backend: status $c"; fi
