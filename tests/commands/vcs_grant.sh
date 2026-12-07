# vcs_grant.sh -- the path grant of `cancho vcs record` (#894, docs/vcs-cli.md section 18): `--grant`, `--grant-add` and `--grant-delete` name the paths a
# record may change, add and delete, and a record that touches another is refused `path-not-granted` with the path and the action. The repository has
# src/lib.cho, src/main.cho, tests/lib_test.cho and README.md; the grant G is cancho-code's rule for a builder: change `.cho` files under src/ and tests/,
# add them under tests/ only. G1 a change within the grant is recorded and `show` prints the grant; G2 a new file under src/ (add); G3 a changed README.md
# (change); G4 a deleted file (delete); G5 a bad pattern and G6 a grant without an intent (bad-argument); G7 `--dry-run` refuses the same way; G8 a new test
# file is recorded; G9 a replay carries the grant; G10 a record without a grant checks nothing.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print, ids as <id>.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_grant"
mkdir -p "$2/vcs_grant/src" "$2/vcs_grant/tests"
cd "$2/vcs_grant" || exit 1
# The patterns are words for the command, not for the shell.
set -f

run() {
  label=$1
  shift
  echo "== $label"
  "$cancho" vcs "$@" --output json > ../vcs_grant.out 2>&1
  code=$?
  sed -e 's/[0-9a-f]\{64\}/<id>/g' ../vcs_grant.out
  echo "exit $code"
}
quiet() { "$cancho" vcs "$@" --output json > ../vcs_grant.out 2>&1 || { echo "failed: $*"; cat ../vcs_grant.out; }; }
rec() { label=$1; shift; run "$label" record --all --author 'Ada <ada@example.com>' --intent-prompt "$label" --intent-session s1 "$@"; }
G="--grant src/*.cho --grant tests/*.cho --grant-add tests/*.cho"

printf 'pub fn twice(n: int) -> [] int {\n    return n + n;\n}\n' > src/lib.cho
printf 'pub fn main_value() -> [] int {\n    return 1;\n}\n' > src/main.cho
printf 'pub fn checks() -> [] int {\n    return 4;\n}\n' > tests/lib_test.cho
printf 'read me\n' > README.md
quiet init
quiet record --all --time 100 --author 'Ada <ada@example.com>' --intent-prompt base
quiet switch work --create

printf 'pub fn twice(n: int) -> [] int {\n    return 2 * n;\n}\n' > src/lib.cho
rec "G1 a change within the grant" --time 200 $G
run "G1 show" show HEAD
printf 'pub fn extra() -> [] int {\n    return 3;\n}\n' > src/extra.cho
rec "G2 a new file under src" --time 300 $G
rm src/extra.cho
printf 'read me twice\n' > README.md
rec "G3 a change outside the patterns" --time 300 $G
printf 'read me\n' > README.md
rm src/main.cho
rec "G4 a deletion" --time 300 $G
printf 'pub fn main_value() -> [] int {\n    return 1;\n}\n' > src/main.cho
printf 'pub fn checks() -> [] int {\n    return 5;\n}\n' > tests/lib_test.cho
rec "G5 a pattern with two stars" --time 300 --grant 'src/*/*.cho'
rec "G5 a pattern with .." --time 300 --grant '../x'
run "G6 a grant without an intent" record --all --time 300 --grant 'tests/*.cho'
printf 'read me twice\n' > README.md
rec "G7 a dry run outside the grant" --time 300 --dry-run $G
printf 'read me\n' > README.md
printf 'pub fn more() -> [] int {\n    return 6;\n}\n' > tests/more_test.cho
rec "G8 a new test file and a changed one" --time 300 $G
run "G9 replay onto main" replay work --onto main --time 400
run "G9 show" show main
printf 'read me three times\n' > README.md
run "G10 no grant" record --all --time 500 --author 'Ada <ada@example.com>' --intent-prompt 'no grant'

# cancho-code's own verdicts (its scripts/test-repo-patch.sh, read 2026-12-07): every path its `path_tag_in` answers `ok` or `path-outside` for, as a new file
# recorded under the grant that says the same area. `ok` must be allowed and `path-outside` must be `path-not-granted`. The paths it refuses for their
# syntax (`path-dotdot`, `path-chars`, `path-component`, `path-git`, `path-absolute`) are not the grant's to judge and are not here.
verdicts() {
  area=$1
  shift
  for spec in "$@"; do
    p=${spec%%:*}
    mkdir -p "$(dirname "$p")"
    printf 'pub fn one() -> [] int {\n    return 1;\n}\n' > "$p"
    "$cancho" vcs record --all --dry-run --no-gate --intent-prompt verdict $area --output json > ../vcs_grant.out 2>&1
    tag=$(sed -n 's/^ *"tag": "\(.*\)"$/\1/p' ../vcs_grant.out)
    echo "$p: cancho-code ${spec#*:}, record ${tag:-ok}"
    rm -rf "${p%%/*}"
  done
}
rm -rf ../vcs_grant_area
mkdir ../vcs_grant_area
cd ../vcs_grant_area || exit 1
printf 'notes\n' > notes.md
quiet init
quiet record --all --time 100 --intent-prompt base
echo "== C1 the area src and tests"
verdicts "--grant-add src/*.cho --grant-add tests/*.cho" 'src/a.cho:ok' 'tests/a_test.cho:ok' 'src/sub/dir/a.cho:ok' 'lib/a.cho:path-outside' \
  'README.md:path-outside' 'src/a.txt:path-outside'
echo "== C2 the area of a project: lib/plot, tools/plot, one/file.cho and tests"
verdicts "--grant-add lib/plot/*.cho --grant-add tools/plot/*.cho --grant-add one/file.cho --grant-add tests/*.cho" 'lib/plot/a.cho:ok' \
  'lib/plot/sub/a.cho:ok' 'tools/plot/main.cho:ok' 'tests/a_test.cho:ok' 'one/file.cho:ok' 'src/a.cho:path-outside' 'lib/a.cho:path-outside' \
  'lib/plotter/a.cho:path-outside' 'lib/plot.cho:path-outside' 'one/file.cho/x.cho:path-outside' 'one/other.cho:path-outside' \
  'generated/x.cho:path-outside' 'lib/plot/a.txt:path-outside' 'lib/plot:path-outside'
