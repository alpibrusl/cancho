# cli_out_dotdot.sh -- the script of tests/commands/script_tests.cho for an output path with `..` in it (docs/cli-in-cancho.md section 43). An `Fs` traps on
# a path with two dots in a row (docs/filesystem.md section 4.1), and `build -o ../NAME` reached that trap (`Illegal instruction`, status 132) on every
# backend and link. A leading `..` is now resolved against the directory the command was run in and honoured; any other `..` is refused (status 2) before
# anything is written. Each case is run from a directory below the scratch one, so `../NAME` is in the scratch directory.
# $1 is the compiler, $2 a scratch directory.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
root=$(pwd)
work=$2
mkdir -p "$work/w/sub" "$work/w/deeper/still" || exit 1
cp "$root/examples/hello.cho" "$work/w/hello.cho" || exit 1
cp "$root/examples/hello.cho" "$work/w/deeper/still/hello.cho" || exit 1
cd "$work/w" || exit 1

# The status of what was just run, said, and a trap said as a failure.
said() {
    if [ "$1" -ge 128 ]; then echo "FAILS $2: status $1, a signal (a trap reached)"; else echo "$2: status $1"; fi
}

# Built and run from `..`: the status of the build, then what the program says.
built() {
    label=$1; out=$2; shift 2
    "$cancho" build hello.cho "$@" -o "$out" > said.txt 2>&1
    said $? "$label"
    if [ -x "$work/$(basename "$out")" ]; then echo "  $label runs: $("$work/$(basename "$out")")"; else echo "  $label: no program at ../$(basename "$out")"; head -3 said.txt; fi
}
built "build --backend llvm -o ../out_llvm" ../out_llvm --backend llvm
built "build --backend native -o ../out_native" ../out_native --backend native
built "build --backend native --link system -o ../out_system" ../out_system --backend native --link system
case $(uname -s) in
    Linux) "$cancho" build hello.cho --backend native --link own -o ../out_own > said.txt 2>&1; st=$? ;;
    *) st=0; cp "$work/out_native" "$work/out_own" ;;
esac
said $st "build --backend native --link own -o ../out_own (Linux)"
[ -x "$work/out_own" ] && echo "  out_own runs: $("$work/out_own")"

# Two levels up, and `./` in front.
(cd deeper/still && "$cancho" build hello.cho -o ./../../../two_up > ../../said.txt 2>&1; said $? "build -o ./../../../two_up from w/deeper/still")
[ -x "$work/two_up" ] && echo "  two_up runs: $("$work/two_up")"

# An object file.
"$cancho" build hello.cho --emit obj -o ../x.o > said.txt 2>&1
said $? "build --emit obj -o ../x.o"
if [ -s "$work/x.o" ]; then echo "  ../x.o is written"; else echo "  no ../x.o"; head -3 said.txt; fi

# `run`: the program is made at `-o`, run, and taken away.
"$cancho" run hello.cho -o ../ran > said.txt 2>&1
said $? "run -o ../ran"
sed -n 1p said.txt
if [ -e "$work/ran" ]; then echo "  ../ran is left"; else echo "  ../ran is taken away"; fi

# Refused: a `..` after a name (a link there would make it another place), a name with two dots in a row, and the same for `run`. Nothing is written.
for out in sub/../after_name ../a..b ../sub/../x; do
    "$cancho" build hello.cho -o "$out" > said.txt 2>&1
    said $? "build -o $out"
    sed -n 1p said.txt | cut -c1-80
done
"$cancho" run hello.cho -o sub/../q > said.txt 2>&1
said $? "run -o sub/../q"
sed -n 1p said.txt | cut -c1-80
"$cancho" build hello.cho --emit obj -o sub/../y.o > said.txt 2>&1
said $? "build --emit obj -o sub/../y.o"
# A path of 4,096 bytes or more (an `Fs` traps on it too), with no `..` in it: said as too long, not as a `..`, and nothing written.
long=$(printf 'n%.0s' $(seq 1 4100))
"$cancho" build hello.cho -o "$long" > said.txt 2>&1
said $? "build -o a name of 4,100 bytes"
sed -n 1p said.txt | cut -c4100- | cut -c1-60

# What is in the scratch directory and in `w` afterwards: the outputs asked for and nothing else (no temporary, no host note, no refused output).
echo "left in the scratch directory: $(cd "$work" && ls | LC_ALL=C sort | tr '\n' ' ')"
echo "left in w: $(ls | LC_ALL=C sort | tr '\n' ' ')"
echo "left in w/sub: $(ls sub | tr '\n' ' ')"
