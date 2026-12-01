# vcs_merge.sh -- the decisions of the structural merge (#520, docs/vcs-merge.md section 3) on the fixtures of tests/vcs_fixtures/merge: A to D of section 2, and the
# removal, the no-change and the neighbour cases. $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the
# driver prints; `vcs_merge.expected` is it.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
"$cancho" run tests/vcs_fixtures/merge/driver.cho compiler/vcsmerge.cho --std
