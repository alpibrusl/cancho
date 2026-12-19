# vcs_gate_together.sh -- the gate checks the touched files as one program when it can (#1004, docs/vcs-cli.md section 21): a record of many `.cho` files was a check of the program of each file.
# T1 files that import each other: the gate passes, and says each file it checked; T2 one of them broken: refused, naming that file; T3 two files declaring one module cannot be one program, and
# each passes alone; T4 one of those broken: the refusal names it; T5 a file that is not touched is still checked as part of what a touched one imports.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_gate_together"
mkdir -p "$2/vcs_gate_together"
cd "$2/vcs_gate_together" || exit 1
set -f
AUTH='Ada <ada@example.com>'
words() { sed -nE 's/.*"ok": (true|false).*/ok \1/p;s/^ *"path": "(.*)",?$/path \1/p;s/.*"tag": "(.*)".*/tag \1/p;s/^ *"(lib\/[a-z.]*)",?$/checked \1/p'; }
rec() { (cd "$1" && shift && "$cancho" vcs record --all --time 100 --author "$AUTH" --intent-prompt t --output json 2>&1 | words); }

mkdir t1 && (cd t1 && "$cancho" vcs init >/dev/null 2>&1; mkdir lib)
printf 'module lib.a;\n\npub fn one() -> [] int {\n    return 1;\n}\n' > t1/lib/a.cho
printf 'module lib.b;\n\nimport lib.a;\n\npub fn two() -> [] int {\n    return a.one() + 1;\n}\n' > t1/lib/b.cho
printf 'module lib.c;\n\nimport lib.a;\n\npub fn three() -> [] int {\n    return a.one() + 2;\n}\n' > t1/lib/c.cho
echo "T1 three files:"; rec t1 x
printf 'module lib.c;\n\nimport lib.a;\n\npub fn three() -> [] int {\n    return a.one() + missing;\n}\n' > t1/lib/c.cho
printf 'module lib.b;\n\nimport lib.a;\n\npub fn two() -> [] int {\n    return a.one() + 3;\n}\n' > t1/lib/b.cho
echo "T2 one broken:"; rec t1 x

mkdir t3 && (cd t3 && "$cancho" vcs init >/dev/null 2>&1; mkdir lib)
printf 'module lib.m;\n\npub fn f() -> [] int {\n    return 1;\n}\n' > t3/lib/m.cho
printf 'module lib.m;\n\npub fn g() -> [] int {\n    return 2;\n}\n' > t3/lib/n.cho
echo "T3 one module name twice:"; rec t3 x
printf 'module lib.m;\n\npub fn f() -> [] int {\n    return 3;\n}\n' > t3/lib/m.cho
printf 'module lib.m;\n\npub fn g() -> [] int {\n    return nothing;\n}\n' > t3/lib/n.cho
echo "T4 the second broken:"; rec t3 x

mkdir t5 && (cd t5 && "$cancho" vcs init >/dev/null 2>&1; mkdir lib)
printf 'module lib.a;\n\npub fn one() -> [] int {\n    return 1;\n}\n' > t5/lib/a.cho
printf 'module lib.b;\n\nimport lib.a;\n\npub fn two() -> [] int {\n    return a.one() + 1;\n}\n' > t5/lib/b.cho
(cd t5 && "$cancho" vcs record --all --time 100 --author "$AUTH" --intent-prompt base >/dev/null 2>&1)
printf 'module lib.a;\n\npub fn one() -> [] int {\n    return 1;\n}\n\npub fn uno() -> [] int {\n    return 1;\n}\n' > t5/lib/a.cho
printf 'module lib.b;\n\nimport lib.a;\n\npub fn two() -> [] int {\n    return a.one() + 2;\n}\n' > t5/lib/b.cho
echo "T5 two touched, the second imports the first:"; rec t5 x
