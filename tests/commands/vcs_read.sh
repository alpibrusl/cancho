# vcs_read.sh -- the script of tests/commands/script_tests.cho for #892 (docs/vcs-cli.md section 16): `cancho vcs cat REV PATH` and `cancho vcs tree REV [PREFIX]`
# on a copy of tests/vcs_fixtures/three_changes (a.cho changed by the second change, notes.md by the third). $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
work=$2
. tests/commands/script_lib.sh
root=$(pwd)
fx=$root/tests/vcs_fixtures/three_changes

# r ARGS...: runs the compiler; $out (standard output, as bytes in a file), $code (the exit status).
r() { "$cancho" vcs "$@" > "$work/vr.out" 2> "$work/vr.err"; code=$?; }
# has NEEDLE WHAT: the last output holds NEEDLE.
has() { grep -F -q -- "$1" "$work/vr.out" || fail "$2: '$1' is not in $(head -c 300 "$work/vr.out")"; }
# exits N WHAT
exits() { [ "$code" = "$1" ] || fail "$2: exit $code, wanted $1: $(head -c 300 "$work/vr.out")$(head -c 300 "$work/vr.err")"; }
# same_file FILE WHAT: the last output is FILE's bytes.
same_file() { cmp -s "$work/vr.out" "$1" || fail "$2: the bytes differ from $1"; }

begin vcs_read_cat_writes_the_file_at_the_change
rm -rf "$work/vr"; mkdir -p "$work/vr"; cp -R "$fx/." "$work/vr/"; cd "$work/vr" || exit 1
r cat HEAD a.cho; exits 0 "cat HEAD a.cho"; same_file "$work/vr/a.cho" "cat HEAD a.cho is the working file (HEAD is the third change, which did not touch a.cho)"
r cat HEAD notes.md; exits 0 "cat HEAD notes.md"; same_file "$work/vr/notes.md" "cat HEAD notes.md is the working file"
r cat HEAD~1 a.cho; exits 0 "cat HEAD~1 a.cho"; cp "$work/vr.out" "$work/second_a.cho"
r cat HEAD~2 a.cho; exits 0 "cat HEAD~2 a.cho"; cp "$work/vr.out" "$work/first_a.cho"
cmp -s "$work/second_a.cho" "$work/first_a.cho" && fail "a.cho at HEAD~1 and at HEAD~2 is the same, but the second change edited it"
cmp -s "$work/second_a.cho" "$work/vr/a.cho" || fail "a.cho at HEAD~1 is not the working file, though nothing after the second change touched it"
end

begin vcs_read_cat_refuses_what_it_cannot_read
r cat HEAD no_such.cho; exits 1 "cat of a path not in the tree"; has '"tag": "path-not-found"' "cat of a path not in the tree is path-not-found"
same "$(sed -n 's/.*"path": "\([^"]*\)".*/\1/p' "$work/vr.out")" no_such.cho "the path-not-found refusal names the path"
r cat nosuchrev a.cho; exits 1 "cat of a revision that names nothing"; has '"tag": "bad-revision"' "cat of a revision that names nothing is bad-revision"
r cat "$(printf 'g%.0s' $(seq 64))" a.cho; exits 1 "cat of a 64-character name that is not hex"; has '"tag": "bad-revision"' "a name that is not an id is bad-revision, not bad-id (bad-id is not reachable from the command line)"
r cat HEAD ../a.cho; exits 1 "cat of a path that escapes"; has '"ok": false' "cat of a path that escapes is refused"
r cat HEAD /a.cho; exits 1 "cat of an absolute path"; has '"tag": "path-escapes"' "cat of an absolute path is path-escapes"
r cat HEAD; exits 1 "cat with no path"; has '"tag": "bad-argument"' "cat with no path is bad-argument"
end

begin vcs_read_cat_names_the_blob_that_is_missing
rm -rf "$work/vm"; mkdir -p "$work/vm"; cp -R "$fx/." "$work/vm/"; cd "$work/vm" || exit 1
r tree HEAD a.cho; exits 0 "tree HEAD a.cho"
blob=$(sed -n 's/.*"blob": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out" | head -1)
[ ${#blob} = 64 ] || fail "the blob of a.cho is not an id: '$blob'"
rm -f "$work/vm/.cancho/vcs/objects/blob/$(printf %s "$blob" | cut -c1-2)/$(printf %s "$blob" | cut -c3-)"
r cat HEAD a.cho; exits 1 "cat of a file whose blob is gone"; has '"tag": "object-missing"' "cat of a file whose blob is gone is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$blob" "the refusal names the blob that is missing"
end

begin vcs_read_tree_lists_the_entries_at_and_below_a_prefix
r tree HEAD; exits 0 "tree HEAD"; has '"command": "tree"' "tree names its command"
has '"path": "a.cho"' "tree HEAD lists a.cho"; has '"path": "notes.md"' "tree HEAD lists notes.md"
r tree HEAD a; exits 0 "tree HEAD a"; has '"entries": []' "a prefix that is a part of a file name lists nothing (a is not a.cho's directory)"
r tree HEAD a.cho/; exits 0 "tree HEAD a.cho/"; has '"path": "a.cho"' "a trailing slash is dropped from the prefix"
r tree HEAD no_such_dir; exits 0 "tree of a prefix that names nothing"; has '"entries": []' "a prefix that names nothing lists nothing, and is not a refusal"
r tree nosuchrev; exits 1 "tree of a revision that names nothing"; has '"tag": "bad-revision"' "tree of a revision that names nothing is bad-revision"
r tree HEAD ../x; exits 1 "tree of a prefix that escapes"; has '"ok": false' "tree of a prefix that escapes is refused"
r tree; exits 1 "tree with no revision"; has '"tag": "bad-argument"' "tree with no revision is bad-argument"
end

begin vcs_read_every_reading_command_names_a_missing_change
rm -rf "$work/vx"; mkdir -p "$work/vx"; cp -R "$fx/." "$work/vx/"; cd "$work/vx" || exit 1
hid=$(cat .cancho/vcs/refs/heads/main)
[ ${#hid} = 64 ] || fail "the head of main is not an id: '$hid'"
rm -f ".cancho/vcs/objects/change/$(printf %s "$hid" | cut -c1-2)/$(printf %s "$hid" | cut -c3-)"
r show HEAD; exits 1 "show of a missing change"; has '"tag": "object-missing"' "show of a missing change is object-missing"; same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "show names the missing change"
r log; exits 1 "log of a missing change"; has '"tag": "object-missing"' "log of a missing change is object-missing"; same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "log names the missing change"
r tree HEAD; exits 1 "tree of a missing change"; has '"tag": "object-missing"' "tree of a missing change is object-missing"; same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "tree names the missing change"
r cat HEAD a.cho; exits 1 "cat of a missing change"; has '"tag": "object-missing"' "cat of a missing change is object-missing"; same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "cat names the missing change"
r status; exits 1 "status with a missing head change"; has '"tag": "object-missing"' "status with a missing head change is object-missing"; same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "status names the missing change"
r diff; exits 1 "diff with a missing head change"; has '"tag": "object-missing"' "diff with a missing head change is object-missing"; same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "diff names the missing change"
r blame a.cho; exits 1 "blame over a missing change"; has '"tag": "object-missing"' "blame over a missing change is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "blame names the missing change"
r replay main --onto main; exits 1 "replay over a missing change"; has '"tag": "object-missing"' "replay over a missing change is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "replay names the missing change"
r restore main; exits 1 "restore over a missing change"; has '"tag": "object-missing"' "restore over a missing change is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$hid" "restore names the missing change"
end

begin vcs_read_log_names_a_missing_parent
rm -rf "$work/vp"; mkdir -p "$work/vp"; cp -R "$fx/." "$work/vp/"; cd "$work/vp" || exit 1
r log; exits 0 "log of the fixture"
pid=$(sed -n 's/.*"change": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out" | sed -n 2p)
[ ${#pid} = 64 ] || fail "the second change of log is not an id: '$pid'"
rm -f ".cancho/vcs/objects/change/$(printf %s "$pid" | cut -c1-2)/$(printf %s "$pid" | cut -c3-)"
r log; exits 1 "log over a missing parent"; has '"tag": "object-missing"' "log over a missing parent is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$pid" "log names the missing parent"
end

begin vcs_read_a_refused_path_names_itself
rm -rf "$work/vl"; mkdir -p "$work/vl"; cp -R "$fx/." "$work/vl/"; cd "$work/vl" || exit 1
ln -s "$(printf '\377\376')" badlink
r status; exits 1 "status with a link whose target is not UTF-8"; has '"tag": "path-unsupported"' "status with a link whose target is not UTF-8 is path-unsupported"
same "$(sed -n 's/.*"path": "\([^"]*\)".*/\1/p' "$work/vr.out")" badlink "the refusal names the link"
r record --all --intent-prompt x --time 9; exits 1 "record with that link"; has '"tag": "path-unsupported"' "record with that link is path-unsupported"
same "$(sed -n 's/.*"path": "\([^"]*\)".*/\1/p' "$work/vr.out")" badlink "record names the link"
end

begin vcs_read_a_missing_tree_is_named_as_the_tree
rm -rf "$work/vt"; mkdir -p "$work/vt"; cp -R "$fx/." "$work/vt/"; cd "$work/vt" || exit 1
r show HEAD; exits 0 "show HEAD"
tid=$(sed -n 's/.*"tree": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out" | head -1)
[ ${#tid} = 64 ] || fail "the tree of HEAD is not an id: '$tid'"
rm -f ".cancho/vcs/objects/tree/$(printf %s "$tid" | cut -c1-2)/$(printf %s "$tid" | cut -c3-)"
r tree HEAD; exits 1 "tree of a missing tree"; has '"tag": "object-missing"' "tree of a missing tree is object-missing"; same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$tid" "tree names the missing tree, not the change"
r diff; exits 1 "diff with a missing tree"; has '"tag": "object-missing"' "diff with a missing tree is object-missing"; same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$tid" "diff names the missing tree, not the change"
end

begin vcs_read_blame_and_restore_name_a_missing_blob
rm -rf "$work/vb"; mkdir -p "$work/vb"; cp -R "$fx/." "$work/vb/"; cd "$work/vb" || exit 1
r tree HEAD a.cho; exits 0 "tree of a.cho at HEAD"
bid=$(sed -n 's/.*"blob": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out" | head -1)
[ ${#bid} = 64 ] || fail "the blob of a.cho is not an id: '$bid'"
rm -f ".cancho/vcs/objects/blob/$(printf %s "$bid" | cut -c1-2)/$(printf %s "$bid" | cut -c3-)"
r blame a.cho; exits 1 "blame over a missing blob"; has '"tag": "object-missing"' "blame over a missing blob is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$bid" "blame names the missing blob"
r tree HEAD~2 a.cho; exits 0 "tree of a.cho at HEAD~2"
oid=$(sed -n 's/.*"blob": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out" | head -1)
rm -f ".cancho/vcs/objects/blob/$(printf %s "$oid" | cut -c1-2)/$(printf %s "$oid" | cut -c3-)"
r restore . --from HEAD~2; exits 1 "restore of a missing blob"; has '"tag": "object-missing"' "restore of a missing blob is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$oid" "restore names the missing blob"
end

begin vcs_read_blame_and_replay_name_a_missing_parent_tree
rm -rf "$work/vq"; mkdir -p "$work/vq"; cp -R "$fx/." "$work/vq/"; cd "$work/vq" || exit 1
r show HEAD~1; exits 0 "show of the parent"
ptid=$(sed -n 's/.*"tree": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out" | head -1)
[ ${#ptid} = 64 ] || fail "the tree of the parent is not an id: '$ptid'"
rm -f ".cancho/vcs/objects/tree/$(printf %s "$ptid" | cut -c1-2)/$(printf %s "$ptid" | cut -c3-)"
r blame a.cho; exits 1 "blame over a missing parent tree"; has '"tag": "object-missing"' "blame over a missing parent tree is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$ptid" "blame names the missing parent tree"
r replay HEAD --onto main; exits 1 "replay over a missing parent tree"; has '"tag": "object-missing"' "replay over a missing parent tree is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$ptid" "replay names the missing parent tree"
end

begin vcs_read_blame_decl_names_a_missing_parent_tree
rm -rf "$work/vd"; mkdir -p "$work/vd"; cd "$work/vd" || exit 1
r init; exits 0 "init"
printf 'module a;\npub fn f() -> [] int {\n    return 1;\n}\n' > a.cho
r record --all --intent-prompt one --time 2; exits 0 "the first change"
printf 'module a;\npub fn f() -> [] int {\n    return 2;\n}\n' > a.cho
r record --all --intent-prompt two --time 3; exits 0 "the second change"
r show HEAD~1; exits 0 "show of the parent"
ptid=$(sed -n 's/.*"tree": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out" | head -1)
[ ${#ptid} = 64 ] || fail "the tree of the parent is not an id: '$ptid'"
rm -f ".cancho/vcs/objects/tree/$(printf %s "$ptid" | cut -c1-2)/$(printf %s "$ptid" | cut -c3-)"
r blame a.cho --decl 'fn a.f'; exits 1 "blame --decl over a missing parent tree"; has '"tag": "object-missing"' "blame --decl over a missing parent tree is object-missing"
same "$(sed -n 's/.*"object": "\([0-9a-f]*\)".*/\1/p' "$work/vr.out")" "$ptid" "blame --decl names the missing parent tree"
end

begin vcs_read_a_file_named_git_is_not_scanned
rm -rf "$work/vg"; mkdir -p "$work/vg"; cp -R "$fx/." "$work/vg/"; cd "$work/vg" || exit 1
printf 'x\n' > .git
r status; exits 0 "status with a file named .git"; has '"ok": true' "a file named .git is skipped by the scan, so it is no refusal (path-escapes cannot come from a scan on disk)"
end
