# vcs_multimerge.sh -- `selfhost.vcsmultimerge.merge_files` on the directory scenarios of tests/vcs_fixtures/multimerge (#520, docs/vcs-merge.md section 6, step 6,
# increment 2): A a helper changed in one variant, B the helper changed two ways, C the helper moved into prog.cho, D a file added by one variant, E a rename that breaks a
# call in another file (gate-failed, rule 32). The driver's views and file sets are generated, with their lengths measured. $1 is the compiler, $2 a scratch directory
# (unused: the driver writes nothing); run from the root of the repository. The transcript is what the driver prints, NULs shown as spaces, and
# `vcs_multimerge.expected` is it. The compiler files are the command line's import closure (`compiler/cancho.files`) without its `cli.cho` and `vcsmultimerge.cho`, which is named on its own.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
files=$(sed 's#^#compiler/#' compiler/cancho.files | grep -v '^compiler/cli.cho$' | grep -v '^compiler/vcsmultimerge.cho$' | tr '\n' ' ')
"$cancho" run tests/vcs_fixtures/multimerge/driver.cho compiler/vcsmultimerge.cho $files --std | tr '\000' ' '
