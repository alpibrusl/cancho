# vcs_merge_files.sh -- `cancho vcs merge` on directories of several files (#520, docs/vcs-merge.md section 6, step 6, increment 2) in tests/vcs_fixtures/merge_files:
# each directory holds lib.cho (helper) and prog.cho (use_it calls helper), and the variants change them. F1 merges a changed helper and an added file (extra.cho);
# F2 conflicts on the helper changed two ways; F3 moves the helper into prog.cho, so lib.cho is not written; F4 renames the helper in lib.cho, and prog.cho's call of it
# does not check: gate-failed, the rule of the first refusal (32); F5 refuses an OUT that already holds one of the files; F6 moves the callee and edits the caller
# in another file: a false conflict, because the views are per file and a call across files has another body id than in the whole program (docs/vcs-merge.md
# section 6, increment 3). The `decls` of F1 and F3 are the records of the merge; F3's `body-changed` of use_it is that same identity, its text did not change.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the command prints, with the scratch directory named
# SCRATCH; `vcs_merge_files.expected` is it.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_merge_files"
mkdir -p "$2/vcs_merge_files"
scratch=$(cd "$2/vcs_merge_files" && pwd)
fx=tests/vcs_fixtures/merge_files

scenario() {
  label=$1
  shift
  echo "== $label"
  "$cancho" vcs merge "$@" > "$scratch/o.txt" 2>&1
  code=$?
  sed "s#$scratch#SCRATCH#g" "$scratch/o.txt"
  echo "exit $code"
}

mkdir -p "$scratch/o1" "$scratch/o2" "$scratch/o3" "$scratch/o4" "$scratch/o5" "$scratch/o6"
scenario "F1 a changed helper and an added file" --base $fx/base -o "$scratch/o1" $fx/three $fx/extra
for f in "$scratch/o1"/*.cho; do echo "-- written $(basename "$f")"; cat "$f"; done
scenario "F2 the helper changed two ways" --base $fx/base -o "$scratch/o2" $fx/three $fx/four
scenario "F3 the helper moved into prog.cho" --base $fx/base -o "$scratch/o3" $fx/moved
echo "-- written $(ls "$scratch/o3" | tr '\n' ' ')"
cat "$scratch/o3/prog.cho"
scenario "F4 a rename that breaks a call in another file" --base $fx/base -o "$scratch/o4" $fx/rename
cp "$fx/base/lib.cho" "$scratch/o5/lib.cho"
scenario "F5 the output already holds lib.cho" --base $fx/base -o "$scratch/o5" $fx/three $fx/extra
scenario "F6 a move of the callee and an edit of the caller in another file (a false conflict: per-file views)" --base $fx/base -o "$scratch/o6" $fx/edit $fx/moved
