# vcs_merge_types.sh -- `cancho vcs merge` on the types and statics of tests/vcs_fixtures/merge_types (#520, docs/vcs-merge.md section 6, step 5): each directory holds one
# program, program.cho. base has a struct Point, a static limit (an [int] slice) and a function origin. T1 merges stat (limit changed) and more (a function added): merged,
# and the merged file checks. T2 changes Point in two ways (point_z, point_w): conflicts, the keys `fn origin` (its identity follows the struct) and `type Point`. T3 renames
# a field in one variant and reads it in another (rename, use): the merge does not check, `gate-failed`. T4 adds an extern function (extern): refused merge-unsupported.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the command prints, with the scratch directory named SCRATCH;
# `vcs_merge_types.expected` is it.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_merge_types"
mkdir -p "$2/vcs_merge_types"
scratch=$(cd "$2/vcs_merge_types" && pwd)
out=$scratch/out
mkdir -p "$out"
fx=tests/vcs_fixtures/merge_types

scenario() {
  label=$1
  shift
  echo "== $label"
  "$cancho" vcs merge "$@" > "$scratch/o.txt" 2>&1
  code=$?
  sed "s#$scratch#SCRATCH#g" "$scratch/o.txt"
  echo "exit $code"
}

scenario "T1 a static and a function merged" --base $fx/base -o "$out" $fx/stat $fx/more
echo "== T1 the written file"
cat "$out/program.cho"
scenario "T2 a struct changed two ways" --base $fx/base -o "$out" $fx/point_z $fx/point_w
scenario "T3 a renamed field read by another variant" --base $fx/base -o "$out" $fx/rename $fx/use
scenario "T4 an extern function" --base $fx/base -o "$out" $fx/extern
