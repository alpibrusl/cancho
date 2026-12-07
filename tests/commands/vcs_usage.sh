# vcs_usage.sh -- the usage of `cancho vcs record` (#897, docs/vcs-cli.md section 19): `--usage-input`, `--usage-output`, `--usage-calls`, `--usage-cost` and
# `--usage-prices` are stored in the change's intent, once, and `show` prints them. U1 all five; U2 the token counts only; U3 a value that is not a number, a
# cost with a comma, a cost without its table and a table without its cost (bad-argument); U4 usage without an intent (bad-argument); U5 a replay of a change that
# has usage carries none (the work was paid for once); U6 a grant and usage together.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print, ids as <id>.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_usage"
mkdir -p "$2/vcs_usage"
cd "$2/vcs_usage" || exit 1
set -f

run() {
  label=$1
  shift
  echo "== $label"
  "$cancho" vcs "$@" --output json > ../vcs_usage.out 2>&1
  code=$?
  sed -e 's/[0-9a-f]\{64\}/<id>/g' ../vcs_usage.out
  echo "exit $code"
}
quiet() { "$cancho" vcs "$@" --output json > ../vcs_usage.out 2>&1 || { echo "failed: $*"; cat ../vcs_usage.out; }; }
rec() { label=$1; shift; run "$label" record --all --author 'Ada <ada@example.com>' --intent-prompt "$label" "$@"; }

printf 'pub fn one() -> [] int {\n    return 1;\n}\n' > a.cho
quiet init
quiet record --all --time 100 --author 'Ada <ada@example.com>' --intent-prompt base
quiet switch work --create

printf 'pub fn one() -> [] int {\n    return 2;\n}\n' > a.cho
rec "U1 all five" --time 200 --usage-input 1200 --usage-output 340 --usage-calls 3 --usage-cost 0.0412 --usage-prices table-2026-12
run "U1 show" show HEAD
run "U5 replay onto main" replay work --onto main --time 250
run "U5 show main" show main
printf 'pub fn one() -> [] int {\n    return 3;\n}\n' > a.cho
rec "U2 the token counts only" --time 300 --usage-input 7 --usage-output 0
printf 'pub fn one() -> [] int {\n    return 4;\n}\n' > a.cho
rec "U3 not a number" --time 400 --usage-input twelve
rec "U3 a cost with a comma" --time 400 --usage-cost 1,5 --usage-prices t
rec "U3 a cost without its table" --time 400 --usage-cost 1.5
rec "U3 a table without its cost" --time 400 --usage-prices t
rec "U3 a cost ending in a point" --time 400 --usage-cost 1. --usage-prices t
run "U4 usage without an intent" record --all --time 400 --usage-calls 1
rec "U6 a grant and usage" --time 400 --grant 'a.cho' --usage-calls 2
