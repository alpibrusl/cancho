# vcs_repo.sh -- the script of tests/commands/script_tests.cho for slice R1 of docs/vcs-routing.md: `cancho vcs init`, `log` and `show` of the command line in cancho against what the Rust command printed:
# the pins of tests/vcs_fixtures/pins/ and the goldens of tests/vcs_fixtures/golden/, on copies of the repository of tests/vcs_fixtures/three_changes (made by tests/vcs_fixtures/make.sh).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. Standard output is compared byte for byte (the root, which differs by machine, made `<root>`).
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
root=$(pwd)
work=$2
fx=$root/tests/vcs_fixtures
pins=$root/tests/vcs_fixtures/pins
gold=$fx/golden

norm() { sed 's#"root": "[^"]*"#"root": "<root>"#'; }
same() { # NAME WANTED_FILE GOT_FILE
    if cmp -s "$2" "$3"; then echo "ok $1"; else echo "FAILS $1"; diff "$2" "$3" | head -8; fi
}
exit_is() { # NAME WANTED
    got=$(cat "$work/code.txt")
    if [ "$got" = "$2" ]; then echo "ok $1 (exit $2)"; else echo "FAILS $1: exit $got, wanted $2"; fi
}
repo() { rm -rf "$work/r"; mkdir -p "$work/r"; cp -R "$fx/three_changes/." "$work/r/"; cd "$work/r" || exit 1; }
empty() { rm -rf "$work/e"; mkdir -p "$work/e"; cd "$work/e" || exit 1; }
vcs() { "$cancho" vcs "$@" --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; }

echo "== log"
repo; vcs log;                same "log is the pin" "$pins/log.json" "$work/out.json"; exit_is "log" 0
repo; vcs log HEAD~1;         same "log HEAD~1" "$gold/log_rev.json" "$work/out.json"
repo; vcs log --limit 1;      same "log --limit 1" "$gold/log_limit_1.json" "$work/out.json"
repo; vcs log --limit=1;      same "log --limit=1 is the same" "$gold/log_limit_1.json" "$work/out.json"
repo; vcs log --limit 0;      same "log --limit 0 lists one change, as the Rust command does" "$gold/log_limit_0.json" "$work/out.json"
repo; vcs log nosuchbranch;   same "log of a name that names nothing" "$gold/refuse_log_bad_revision.json" "$work/out.json"; exit_is "log refused" 1
repo; vcs log --limit x;      same "log --limit x is a bad argument" "$gold/refuse_log_bad_limit.json" "$work/out.json"; exit_is "log --limit x refused" 1

echo "== show"
repo; vcs show HEAD;          same "show HEAD is the pin" "$pins/show.json" "$work/out.json"; exit_is "show" 0
repo; vcs show;               same "show with no revision is HEAD" "$pins/show.json" "$work/out.json"
repo; vcs show HEAD~1;        same "show HEAD~1" "$gold/show_parent.json" "$work/out.json"
repo; vcs show nosuchbranch;  same "show of a name that names nothing" "$gold/refuse_show_bad_revision.json" "$work/out.json"; exit_is "show refused" 1
repo; vcs show HEAD~9;        same "show past the first change" "$gold/refuse_show_past_the_first.json" "$work/out.json"
empty; vcs show;              same "show with no repository is not-a-repository" "$gold/refuse_show_not_a_repository.json" "$work/out.json"; exit_is "show, no repository" 1

echo "== finding the repository"
repo; mkdir -p sub/deeper; cd sub/deeper || exit 1
vcs show;                     same "show from two directories down" "$pins/show.json" "$work/out.json"
vcs log;                      same "log from two directories down is the repository log" "$pins/log.json" "$work/out.json"
cd "$work" || exit 1; empty
vcs show --repo "$work/r";    same "show --repo PATH from another directory" "$pins/show.json" "$work/out.json"
vcs show --repo="$work/r/sub/deeper"; same "show --repo=PATH from a directory of the repository" "$pins/show.json" "$work/out.json"

echo "== init"
empty; vcs init;              norm < "$work/out.json" > "$work/norm.json"; same "init is the pin" "$pins/init.json" "$work/norm.json"; exit_is "init" 0
[ -f .cancho/vcs/format ] && [ "$(cat .cancho/vcs/HEAD)" = "ref: refs/heads/main" ] && echo "ok init made a store with HEAD on main" || echo "FAILS init made no store"
vcs init;                     norm < "$work/out.json" > "$work/norm.json"; same "init again is the pin" "$pins/init_again.json" "$work/norm.json"
vcs show;                     if grep -q '"tag": "bad-revision"' "$work/out.json" && grep -q 'HEAD has no change yet' "$work/out.json"; then echo "ok show in the new repository: HEAD has no change yet"; else echo "FAILS show in the new repository"; fi
empty; vcs init --dry-run;    same "init --dry-run" "$gold/init_dry.json" "$work/out.json"; [ -e .cancho ] && echo "FAILS --dry-run made a store" || echo "ok --dry-run made nothing"
repo; vcs init --dry-run;     same "init --dry-run in a repository" "$gold/init_dry_existing.json" "$work/out.json"
empty; vcs init --branch dev; norm < "$work/out.json" > "$work/norm.json"; same "init --branch dev" "$gold/init_branch_dev.json" "$work/norm.json"
[ "$(cat .cancho/vcs/HEAD)" = "ref: refs/heads/dev" ] && echo "ok HEAD is on dev" || echo "FAILS HEAD is not on dev"
empty; vcs init sub/new;      sed 's#"root": ".*/sub/new"#"root": "<root>/sub/new"#' < "$work/out.json" > "$work/norm.json"; same "init of a directory that is not there" "$gold/init_new_directory.json" "$work/norm.json"
[ -f sub/new/.cancho/vcs/format ] && echo "ok the directory was made, with its store" || echo "FAILS no store in sub/new"
empty; vcs init --branch 'bad name'; same "init with a bad branch name" "$gold/refuse_init_bad_branch.json" "$work/out.json"; exit_is "init, bad branch" 1

echo "== branch"
repo; vcs branch create feature --from HEAD~1;  same "branch create is the pin" "$pins/branch_create.json" "$work/out.json"; exit_is "branch create" 0
[ "$(cat .cancho/vcs/refs/heads/feature)" = "9e58c8a764b7d26837b806d291d8f7e50838343c3bd37076d1bc4bb5b1aaf442" ] && echo "ok the ref file holds the id and a newline" || echo "FAILS the ref file"
[ -e .cancho/vcs/refs/heads/feature.lock ] && echo "FAILS the lock was left" || echo "ok the lock is gone"
sed 's/ [0-9]* / T /' .cancho/vcs/refs/heads/feature.log > "$work/log.txt"; printf -- '- 9e58c8a764b7d26837b806d291d8f7e50838343c3bd37076d1bc4bb5b1aaf442 T branch create\n' > "$work/want.txt"; same "the ref log has the line the Rust command writes (time made T)" "$work/want.txt" "$work/log.txt"
vcs branch list;                  same "branch list is the pin" "$pins/branch_list.json" "$work/out.json"
vcs branch;                       same "branch with no word is branch list" "$pins/branch_list.json" "$work/out.json"
vcs branch delete feature --expect HEAD~1; same "branch delete is the pin" "$pins/branch_delete.json" "$work/out.json"; exit_is "branch delete" 0
[ -e .cancho/vcs/refs/heads/feature ] && echo "FAILS the ref is still there" || echo "ok the ref file is gone"
[ -e .cancho/vcs/refs/heads/feature.lock ] && echo "FAILS the lock was left" || echo "ok the lock is gone"
sed 's/ [0-9]* / T /' .cancho/vcs/refs/heads/feature.log > "$work/log.txt"; printf -- '- 9e58c8a764b7d26837b806d291d8f7e50838343c3bd37076d1bc4bb5b1aaf442 T branch create\n9e58c8a764b7d26837b806d291d8f7e50838343c3bd37076d1bc4bb5b1aaf442 - T deleted\n' > "$work/want.txt"; same "the ref log has the deletion too" "$work/want.txt" "$work/log.txt"
vcs branch list;                  same "branch list after the delete" "$gold/branch_list_after_delete.json" "$work/out.json"
repo; vcs branch list;            same "branch list of the repository" "$gold/branch_list_initial.json" "$work/out.json"
empty; "$cancho" vcs init --output json > /dev/null; vcs branch list; same "branch list of an empty repository" "$gold/branch_list_empty.json" "$work/out.json"
vcs branch create x;              same "branch create when HEAD has no change yet" "$gold/refuse_branch_create_no_change.json" "$work/out.json"; exit_is "branch create, no change" 1
repo; vcs branch create topic;    same "branch create from HEAD" "$gold/branch_create_head.json" "$work/out.json"
repo; vcs branch create feature --from HEAD~1 > /dev/null; vcs branch create feature --from HEAD~1; same "branch create again is created: false" "$gold/branch_create_again.json" "$work/out.json"
repo; vcs branch create feature --from HEAD~1 > /dev/null; vcs branch create feature --from HEAD; same "branch create where it is elsewhere is ref-moved" "$gold/refuse_branch_create_moved.json" "$work/out.json"; exit_is "ref-moved" 1
repo; vcs branch create feature --dry-run; same "branch create --dry-run" "$gold/branch_create_dry.json" "$work/out.json"; [ -e .cancho/vcs/refs/heads/feature ] && echo "FAILS --dry-run made the ref" || echo "ok --dry-run made nothing"
repo; vcs branch create 'bad name'; same "branch create with a bad name" "$gold/refuse_branch_name.json" "$work/out.json"
repo; vcs branch create;          same "branch create with no name" "$gold/refuse_branch_no_name.json" "$work/out.json"
repo; vcs branch create x --from nosuch; same "branch create --from a name that names nothing" "$gold/refuse_branch_create_bad_from.json" "$work/out.json"
repo; vcs branch frobnicate;      same "branch with a word it does not know" "$gold/refuse_branch_unknown.json" "$work/out.json"
repo; vcs branch create feature --from HEAD~1 > /dev/null; vcs branch delete feature --expect HEAD~1 --dry-run; same "branch delete --dry-run" "$gold/branch_delete_dry.json" "$work/out.json"; [ -e .cancho/vcs/refs/heads/feature ] && echo "ok --dry-run kept the ref" || echo "FAILS --dry-run deleted the ref"
repo; vcs branch create feature --from HEAD~1 > /dev/null; vcs branch delete feature; same "branch delete needs --expect" "$gold/refuse_branch_delete_no_expect.json" "$work/out.json"
repo; vcs branch create feature --from HEAD~1 > /dev/null; vcs branch delete feature --expect HEAD; same "branch delete --expect the wrong change is ref-moved" "$gold/refuse_branch_delete_moved.json" "$work/out.json"; [ -e .cancho/vcs/refs/heads/feature ] && echo "ok the ref was kept" || echo "FAILS the ref was deleted"
repo; vcs branch delete main --expect HEAD; same "the checked-out branch cannot be deleted" "$gold/refuse_branch_delete_current.json" "$work/out.json"
repo; vcs branch delete nosuch;   same "deleting a branch that is not there" "$gold/branch_delete_missing.json" "$work/out.json"
repo; vcs branch create 'a.b' > /dev/null; vcs branch create 'a/b' --from HEAD~1 > /dev/null; vcs branch create a0 --from HEAD~2 > /dev/null; vcs branch create b > /dev/null; vcs branch list; same "branch list: a.b, a/b, a0 in the order of the bytes of their paths" "$gold/branch_list_sorted.json" "$work/out.json"

echo "== status"
empty; mkdir x && cd x; "$cancho" vcs init --output json > /dev/null; printf 'module a;\npub fn twice(n: int) -> [] int { return n + n; }\n' > a.cho; printf '# notes\none\ntwo\nthree\n' > notes.md
vcs status;                   same "status of a new repository is the pin (head null)" "$pins/status_dirty.json" "$work/out.json"; exit_is "status" 0
repo; echo 960fd3a813e8e05e68c304a1ea92bf374b61dd07399c70166822fd6e6c7b716f > .cancho/vcs/refs/heads/main; printf 'module a;\npub fn twice(n: int) -> [] int { return n + n; }\n' > a.cho; printf '# notes\none\ntwo\nthree\n' > notes.md
vcs status;                   same "status clean at the first change is the pin" "$pins/status_clean.json" "$work/out.json"
repo; echo 9e58c8a764b7d26837b806d291d8f7e50838343c3bd37076d1bc4bb5b1aaf442 > .cancho/vcs/refs/heads/main
vcs status;                   same "status with one file left is the pin" "$pins/status_one_left.json" "$work/out.json"
repo; vcs status;             same "status of the clean repository" "$gold/status_clean_fixture.json" "$work/out.json"
repo; rm a.cho; vcs status;   same "status: a deleted file" "$gold/status_deleted.json" "$work/out.json"
repo; mkdir -p sub/deep; printf 'x\n' > sub/deep/new.txt; printf 'y\n' > top.txt; vcs status; same "status: added files, one in a new directory" "$gold/status_added.json" "$work/out.json"
repo; chmod +x notes.md; vcs status; same "status: the execute bit" "$gold/status_mode_changed.json" "$work/out.json"
repo; ln -s a.cho lnk; vcs status; same "status: a link added" "$gold/status_link_added.json" "$work/out.json"
repo; ln -s a.cho lnk; ln -s notes.md lnk2; ln -s nowhere dangling; mkdir sub; ln -s ../a.cho sub/up; ln -s sub link_to_dir; vcs status; same "status: links to a file, a name that is not there, a directory" "$gold/status_links.json" "$work/out.json"
repo; rm notes.md; ln -s a.cho notes.md; vcs status; same "status: a file that became a link" "$gold/status_file_became_link.json" "$work/out.json"
repo; ln -s "$(printf 'x%.0s' $(seq 1 500))" long; vcs status; same "status: a link target of 500 bytes" "$gold/status_long_link.json" "$work/out.json"
repo; printf '*.log\nsub/up\n' > .canchoignore; ln -s x1 a.log; mkdir sub; ln -s ../a.cho sub/up; vcs status; same "status: ignored links are not listed" "$gold/status_ignored.json" "$work/out.json"
repo; rm a.cho; mkdir a.cho; printf z > a.cho/inner; vcs status; same "status: a file that became a directory" "$gold/status_file_became_dir.json" "$work/out.json"
repo; ln -s "$(printf '\377\376')" bad; vcs status; if grep -q '"tag": "path-unsupported"' "$work/out.json"; then echo "ok status: a link target that is not UTF-8 is path-unsupported"; else echo "FAILS bad link target"; fi; exit_is "status, bad link target" 1
empty; "$cancho" vcs init --output json > /dev/null; vcs status; same "status of a repository with nothing in it" "$gold/status_empty_repository.json" "$work/out.json"
empty; vcs status;            same "status with no repository is not-a-repository" "$gold/refuse_status_not_a_repository.json" "$work/out.json"; exit_is "status, no repository" 1
repo; mkdir -p sub/deeper; cd sub/deeper || exit 1; vcs status; same "status from two directories down is the clean status" "$gold/status_clean_fixture.json" "$work/out.json"
cd "$work" || exit 1; empty; vcs status --repo "$work/r"; same "status --repo PATH from another directory" "$gold/status_clean_fixture.json" "$work/out.json"

echo "== restore"
tree_is_head() { if diff -r --exclude=.cancho "$fx/three_changes" "$work/r" > /dev/null; then echo "ok $1: the working copy is HEAD's"; else echo "FAILS $1: the working copy differs from HEAD's"; diff -r --exclude=.cancho "$fx/three_changes" "$work/r" | head -5; fi; }
no_lock() { [ -e "$work/r/.cancho/vcs/lock" ] && echo "FAILS $1: the lock was left" || echo "ok $1: the lock is gone"; }
repo; printf 'scribble\n' > notes.md; vcs restore notes.md; same "restore one file" "$gold/restore_one.json" "$work/out.json"; exit_is "restore" 0; tree_is_head "restore one file"; no_lock "restore"
repo; printf 'scribble\n' > notes.md; vcs restore ./notes.md; same "restore ./notes.md is notes.md (a dot component was once left in the path, and nothing was restored)" "$gold/restore_one.json" "$work/out.json"; tree_is_head "restore ./notes.md"
repo; printf 'scribble\n' > notes.md; vcs restore s/../notes.md; same "restore s/../notes.md is notes.md" "$gold/restore_one.json" "$work/out.json"; tree_is_head "restore s/../notes.md"
repo; printf 'scribble\n' > notes.md; vcs restore notes.md --dry-run; same "restore --dry-run" "$gold/restore_dry.json" "$work/out.json"; [ "$(cat notes.md)" = "scribble" ] && echo "ok --dry-run wrote nothing" || echo "FAILS --dry-run wrote"
repo; vcs restore notes.md;   same "restore of a file that is already HEAD's" "$gold/restore_clean.json" "$work/out.json"
repo; rm a.cho; chmod +x notes.md; ln -s a.cho lnk; mkdir -p sub/deep; printf x > sub/new; printf y > sub/deep/new2; printf z > top.txt; vcs restore .; same "restore . after every kind of change" "$gold/restore_all.json" "$work/out.json"; tree_is_head "restore ."; no_lock "restore ."
vcs restore .;                same "restore . again restores nothing" "$gold/restore_clean.json" "$work/out.json"
repo; rm a.cho; mkdir a.cho; printf z > a.cho/inner; vcs restore .; if grep -q '"tag": "io-error"' "$work/out.json"; then echo "ok restore . where a file became a directory: io-error, as the Rust command stops"; else echo "FAILS file became a directory"; cat "$work/out.json"; fi; exit_is "restore, file became a directory" 3; no_lock "restore, io-error"
repo; rm a.cho; mkdir a.cho; printf z > a.cho/inner; vcs restore .; if grep -q '"errno": [0-9]' "$work/out.json"; then echo "ok restore, io-error: the refusal carries the errno (#906)"; else echo "FAILS restore, io-error has no errno"; cat "$work/out.json"; fi
repo; mkdir -p sub/deep; printf x > sub/new; printf y > sub/deep/new2; printf z > top.txt; vcs restore sub; same "restore a directory" "$gold/restore_beneath.json" "$work/out.json"; [ -e top.txt ] && echo "ok a path outside the one named is left" || echo "FAILS top.txt was removed"
repo; vcs restore . --from HEAD~1; same "restore . --from HEAD~1" "$gold/restore_from_parent.json" "$work/out.json"; cmp -s notes.md "$gold/restore_from_parent.notes.md" && cmp -s a.cho "$gold/restore_from_parent.a.cho" && echo "ok the files are the parent's" || echo "FAILS the files are not the parent's"
repo; vcs restore --from HEAD~1; same "restore with no path" "$gold/refuse_restore_no_path.json" "$work/out.json"; exit_is "restore, no path" 1
repo; printf 'scribble\n' > notes.md; vcs restore nosuchfile; same "restore of a name nothing has" "$gold/restore_no_match.json" "$work/out.json"; [ "$(cat notes.md)" = "scribble" ] && echo "ok nothing else was restored" || echo "FAILS another file was restored"
repo; vcs restore ../elsewhere; same "restore of a path outside the repository" "$gold/refuse_restore_escapes.json" "$work/out.json"; exit_is "restore, path escapes" 1
repo; vcs restore notes.md --from nosuch; same "restore --from a name that names nothing" "$gold/refuse_restore_bad_from.json" "$work/out.json"
repo; mkdir -p sub; printf x > sub/new; printf 'scribble\n' > notes.md; cd sub || exit 1; vcs restore ../notes.md; same "restore ../notes.md from a subdirectory" "$gold/restore_from_subdir.json" "$work/out.json"
cd "$work/r" || exit 1; printf 'scribble\n' > notes.md; cd sub || exit 1; vcs restore .; same "restore . in a subdirectory covers only it" "$gold/restore_in_subdir.json" "$work/out.json"; [ "$(cat ../notes.md)" = "scribble" ] && echo "ok the rest of the working copy is left" || echo "FAILS the rest was restored"
cd "$work" || exit 1; repo; rm a.cho; vcs restore a.cho notes.md; same "restore with two paths" "$gold/restore_two_paths.json" "$work/out.json"
repo; printf 'scribble\n' > notes.md; printf '4242 1000' > .cancho/vcs/lock; vcs restore notes.md --dry-run; same "restore --dry-run takes no lock" "$gold/restore_dry_locked.json" "$work/out.json"
vcs restore notes.md; if grep -q '"tag": "lock-held"' "$work/out.json" && grep -q '"pid": 4242' "$work/out.json" && grep -q '"age_seconds": [0-9]' "$work/out.json" && grep -q "\"lock\": \"$(cd "$work/r" && pwd -P)/.cancho/vcs/lock\"" "$work/out.json" && grep -q 'is locked by pid 4242 for [0-9]*s; if that process is gone, run `cancho vcs unlock`' "$work/out.json"; then echo "ok restore with the lock held: lock-held with its pid, age and path"; else echo "FAILS lock-held"; cat "$work/out.json"; fi; exit_is "restore, lock held" 1
[ "$(cat notes.md)" = "scribble" ] && [ "$(cat .cancho/vcs/lock)" = "4242 1000" ] && echo "ok a held lock changes nothing and is left" || echo "FAILS the held lock was disturbed"
printf '0 5' > .cancho/vcs/lock; vcs restore notes.md; if grep -q '"pid": null' "$work/out.json" && grep -q '"tag": "lock-held"' "$work/out.json"; then echo "ok a lock stamped with pid 0 has a null pid"; else echo "FAILS pid 0"; fi

echo "== switch"
head_is() { if cmp -s "$work/r/.cancho/vcs/HEAD" "$2"; then echo "ok $1: HEAD is as the Rust command left it"; else echo "FAILS $1: HEAD differs"; fi; }
listing() { find . -path ./.cancho -prune -o -print | sort | while read -r f; do if [ -L "$f" ]; then echo "l $f -> $(readlink "$f")"; elif [ -d "$f" ]; then echo "d $f"; elif [ -x "$f" ]; then echo "x $f $(cksum < "$f")"; else echo "f $f $(cksum < "$f")"; fi; done; }
wide() { rm -rf "$work/r"; mkdir -p "$work/r"; cp -R "$fx/four_changes/." "$work/r/"; cd "$work/r" || exit 1; }
parent_files() { cmp -s notes.md "$gold/restore_from_parent.notes.md" && cmp -s a.cho "$gold/restore_from_parent.a.cho" && echo "ok $1: the files are the parent's" || echo "FAILS $1: the files are not the parent's"; }
branch_old() { "$cancho" vcs branch create old --from HEAD~1 --output json > /dev/null; }
repo; vcs switch main;        same "switch to the branch HEAD is on" "$gold/switch_noop.json" "$work/out.json"; exit_is "switch, nowhere" 0; no_lock "switch, nowhere"
repo; vcs switch topic --create; same "switch --create" "$gold/switch_create.json" "$work/out.json"; head_is "switch --create" "$gold/switch_create.HEAD"; [ "$(cat .cancho/vcs/refs/heads/topic)" = "$(cat .cancho/vcs/refs/heads/main)" ] && echo "ok the new branch is at HEAD's change" || echo "FAILS the new branch is elsewhere"; no_lock "switch --create"
repo; vcs switch topic --create --dry-run; same "switch --create --dry-run" "$gold/switch_create_dry.json" "$work/out.json"; [ -e .cancho/vcs/refs/heads/topic ] && echo "FAILS --dry-run made the branch" || echo "ok --dry-run made no branch"
repo; vcs switch main --create; same "switch --create over a branch that exists" "$gold/refuse_switch_create_exists.json" "$work/out.json"; exit_is "switch --create, exists" 1; no_lock "switch --create, exists"
repo; vcs switch 'bad name' --create; same "switch --create with a name that is not a ref name" "$gold/refuse_switch_create_bad_name.json" "$work/out.json"; exit_is "switch --create, bad name" 1
empty; "$cancho" vcs init --output json > /dev/null; vcs switch x --create; same "switch --create where HEAD has no change" "$gold/refuse_switch_create_no_change.json" "$work/out.json"
empty; "$cancho" vcs init --output json > /dev/null; vcs switch main; same "switch in a repository with no change" "$gold/refuse_switch_empty_repository.json" "$work/out.json"
repo; branch_old; vcs switch old; same "switch to a branch" "$gold/switch_branch.json" "$work/out.json"; exit_is "switch to a branch" 0; head_is "switch to a branch" "$gold/switch_branch.HEAD"; parent_files "switch to a branch"; no_lock "switch to a branch"
repo; branch_old; vcs switch old --dry-run; same "switch --dry-run" "$gold/switch_branch_dry.json" "$work/out.json"; [ "$(cat .cancho/vcs/HEAD)" = "ref: refs/heads/main" ] && [ "$(cat notes.md)" = "$(cd "$fx/three_changes" && cat notes.md)" ] && echo "ok --dry-run moved nothing" || echo "FAILS --dry-run moved something"
repo; vcs switch HEAD~1;      same "switch to a change detaches" "$gold/switch_detach_parent.json" "$work/out.json"; head_is "switch to a change" "$gold/switch_detach_parent.HEAD"; parent_files "switch to a change"
repo; vcs switch main --detach; same "switch --detach reads a branch name as a change" "$gold/switch_detach_branch.json" "$work/out.json"; head_is "switch --detach" "$gold/switch_detach_branch.HEAD"
repo; vcs switch nosuch;      same "switch to a name that names nothing" "$gold/refuse_switch_bad_revision.json" "$work/out.json"; exit_is "switch, bad revision" 1
repo; vcs switch;             same "switch with no argument" "$gold/refuse_switch_no_argument.json" "$work/out.json"; exit_is "switch, no argument" 1
repo; vcs switch a b;         same "switch with two arguments" "$gold/refuse_switch_two_arguments.json" "$work/out.json"; exit_is "switch, two arguments" 1
repo; branch_old; printf 'scribble\n' > notes.md; vcs switch old; same "switch over a dirty file the move touches" "$gold/refuse_switch_dirty.json" "$work/out.json"; exit_is "switch, dirty" 1; [ "$(cat notes.md)" = "scribble" ] && [ "$(cat .cancho/vcs/HEAD)" = "ref: refs/heads/main" ] && echo "ok a refused switch changed nothing" || echo "FAILS a refused switch changed something"; no_lock "switch, dirty"
repo; branch_old; printf 'z\n' > zzz.txt; vcs switch old; same "switch over a dirty file the move does not touch (no flag)" "$gold/refuse_switch_dirty_other.json" "$work/out.json"
repo; branch_old; printf 'z\n' > zzz.txt; vcs switch old --keep; same "switch --keep carries a dirty file the move does not touch" "$gold/switch_keep_carries.json" "$work/out.json"; [ "$(cat zzz.txt)" = "z" ] && parent_files "switch --keep" || echo "FAILS --keep lost the file"
repo; branch_old; printf 'scribble\n' > notes.md; vcs switch old --keep; same "switch --keep still refuses a dirty file in the way" "$gold/refuse_switch_keep_in_the_way.json" "$work/out.json"
repo; branch_old; printf 'scribble\n' > notes.md; printf 'z\n' > zzz.txt; vcs switch old --discard; same "switch --discard lists what it overwrote" "$gold/switch_discard.json" "$work/out.json"; parent_files "switch --discard"; [ "$(cat zzz.txt)" = "z" ] && echo "ok --discard leaves a file the move does not touch" || echo "FAILS --discard removed zzz.txt"
repo; branch_old; printf 'scribble\n' > notes.md; vcs switch old --dry-run; same "switch --dry-run still refuses a dirty working copy" "$gold/refuse_switch_dry_dirty.json" "$work/out.json"
repo; branch_old; vcs switch old; vcs switch main; same "switch back" "$gold/switch_back.json" "$work/out.json"; tree_is_head "switch back"; no_lock "switch back"
wide; vcs switch wide;        same "switch to a branch that adds, removes, links and changes a mode" "$gold/switch_wide.json" "$work/out.json"; head_is "switch wide" "$gold/switch_wide.HEAD"; [ "$(listing)" = "$(cat "$gold/switch_wide.tree")" ] && echo "ok switch wide: the working copy is what the Rust command made" || { echo "FAILS switch wide: the working copy differs"; listing | diff "$gold/switch_wide.tree" - | head -8; }
vcs switch main;              same "switch back from it" "$gold/switch_wide_back.json" "$work/out.json"; [ "$(listing)" = "$(cat "$gold/switch_wide_back.tree")" ] && echo "ok switch back: files removed, directories with them" || { echo "FAILS switch back: the working copy differs"; listing | diff "$gold/switch_wide_back.tree" - | head -8; }; tree_is_head "switch back from wide"
wide; printf 'q\n' > unrelated.txt; vcs switch wide --keep; same "switch --keep carries a file the move does not name" "$gold/switch_wide_keep.json" "$work/out.json"; [ "$(listing)" = "$(cat "$gold/switch_wide_keep.tree")" ] && echo "ok switch --keep: the same tree" || echo "FAILS switch --keep: the tree differs"
wide; vcs switch wide --dry-run; same "switch --dry-run to a wider branch" "$gold/switch_wide_dry.json" "$work/out.json"; tree_is_head "switch --dry-run, wide"
wide; mkdir -p sub; vcs switch wide; cd sub || exit 1; vcs switch main; same "switch from a subdirectory" "$gold/switch_from_subdir.json" "$work/out.json"
cd "$work/r" 2> /dev/null || cd "$work" || exit 1
repo; branch_old; printf '4242 1000' > .cancho/vcs/lock; vcs switch old --dry-run; same "switch --dry-run takes no lock" "$gold/switch_dry_locked.json" "$work/out.json"
vcs switch old; if grep -q '"tag": "lock-held"' "$work/out.json" && grep -q '"command": "switch"' "$work/out.json" && grep -q '"pid": 4242' "$work/out.json" && grep -q "\"lock\": \"$(cd "$work/r" && pwd -P)/.cancho/vcs/lock\"" "$work/out.json"; then echo "ok switch with the lock held: lock-held with its pid and path"; else echo "FAILS switch lock-held"; cat "$work/out.json"; fi; exit_is "switch, lock held" 1
[ "$(cat .cancho/vcs/HEAD)" = "ref: refs/heads/main" ] && [ "$(cat .cancho/vcs/lock)" = "4242 1000" ] && echo "ok a held lock changes nothing and is left" || echo "FAILS the held lock was disturbed"

echo "== apply"
apx() { printf '%s' "$1" > "$work/edits.json"; shift; "$cancho" vcs apply "$work/edits.json" "$@" --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; }
tree_was() { if [ "$(listing)" = "$(cat "$gold/$2")" ]; then echo "ok $1: the working copy is as the Rust command left it"; else echo "FAILS $1: the working copy differs"; fi; }
no_lock_after() { [ -e .cancho/vcs/lock ] && echo "FAILS $1: the lock was left" || echo "ok $1: no lock left"; }
repo; apx '[{"path":"notes.md","old":"2","new":"two"}]' ; same "apply: basic" "$gold/apply_basic.json" "$work/out.json"; tree_was "apply: basic" apply_basic.tree; no_lock_after "apply: basic"
repo; apx '[{"path":"notes.md","old":"one","new":"uno"},{"path":"notes.md","old":"uno\n","new":"UNO\n"}]' ; same "apply: seq" "$gold/apply_seq.json" "$work/out.json"; tree_was "apply: seq" apply_seq.tree; no_lock_after "apply: seq"
repo; apx '[{"path":"notes.md","old":"one","new":"1"},{"path":"a.cho","old":"twice","new":"TWICE"}]' ; same "apply: two files" "$gold/apply_two_files.json" "$work/out.json"; tree_was "apply: two files" apply_two_files.tree; no_lock_after "apply: two files"
repo; apx '[{"path":"a.cho","old":"twice","new":"TWICE"},{"path":"notes.md","old":"one","new":"1"}]' ; same "apply: two files reversed" "$gold/apply_two_files_reversed.json" "$work/out.json"; tree_was "apply: two files reversed" apply_two_files_reversed.tree; no_lock_after "apply: two files reversed"
repo; printf 'aaa\n' > notes.md; apx '[{"path":"notes.md","old":"aa","new":"b"}]' ; same "apply: overlap" "$gold/apply_overlap.json" "$work/out.json"; tree_was "apply: overlap" apply_overlap.tree; no_lock_after "apply: overlap"
repo; apx '[{"path":"notes.md","old":"2","new":"two"}]' --dry-run; same "apply: dry" "$gold/apply_dry.json" "$work/out.json"; tree_was "apply: dry" apply_dry.tree; no_lock_after "apply: dry"
repo; apx '[{"path":"a.cho","old":"twice","new":"TWICE"},{"path":"notes.md","old":"zzz","new":"b"}]' ; same "apply: atomic" "$gold/apply_atomic.json" "$work/out.json"; tree_was "apply: atomic" apply_atomic.tree; no_lock_after "apply: atomic"
repo; apx '[{"path":"notes.md","old":"zzz","new":"b"},{"path":"a.cho","old":"twice","new":"TWICE"}]' ; same "apply: atomic reversed" "$gold/apply_atomic_reversed.json" "$work/out.json"; tree_was "apply: atomic reversed" apply_atomic_reversed.tree; no_lock_after "apply: atomic reversed"
repo; apx '[{"path":"notes.md","old":"zzz","new":"b"}]' ; same "apply: not found" "$gold/apply_not_found.json" "$work/out.json"; tree_was "apply: not found" apply_not_found.tree; no_lock_after "apply: not found"
repo; printf 'x x\n' > notes.md; apx '[{"path":"notes.md","old":"x","new":"b"}]' ; same "apply: ambiguous" "$gold/apply_ambiguous.json" "$work/out.json"; tree_was "apply: ambiguous" apply_ambiguous.tree; no_lock_after "apply: ambiguous"
repo; apx '[{"path":"a.cho","old":"fn","new":"FN"}]' ; same "apply: ambiguous code" "$gold/apply_ambiguous_code.json" "$work/out.json"; tree_was "apply: ambiguous code" apply_ambiguous_code.tree; no_lock_after "apply: ambiguous code"
repo; apx '[{"path":"notes.md","old":"","new":"b"}]' ; same "apply: empty anchor" "$gold/apply_empty_anchor.json" "$work/out.json"; tree_was "apply: empty anchor" apply_empty_anchor.tree; no_lock_after "apply: empty anchor"
repo; apx '[{"path":"../x","old":"a","new":"b"}]' ; same "apply: escapes" "$gold/apply_escapes.json" "$work/out.json"; tree_was "apply: escapes" apply_escapes.tree; no_lock_after "apply: escapes"
repo; apx '[]' ; same "apply: empty list" "$gold/apply_empty_list.json" "$work/out.json"; tree_was "apply: empty list" apply_empty_list.tree; no_lock_after "apply: empty list"
repo; chmod +x notes.md; apx '[{"path":"notes.md","old":"2","new":"two"}]' ; same "apply: exec" "$gold/apply_exec.json" "$work/out.json"; tree_was "apply: exec" apply_exec.tree; no_lock_after "apply: exec"
repo; printf 'caf\303\251 ok\n' > notes.md; apx '[{"path":"notes.md","old":"caf\u00e9","new":"tea \ud83d\ude00"}]' ; same "apply: unicode" "$gold/apply_unicode.json" "$work/out.json"; tree_was "apply: unicode" apply_unicode.tree; no_lock_after "apply: unicode"
repo; apx '[{"path":"./sub/../notes.md","old":"2","new":"two"}]' ; same "apply: dotted" "$gold/apply_dotted.json" "$work/out.json"; tree_was "apply: dotted" apply_dotted.tree; no_lock_after "apply: dotted"
repo; apx '[{"path":"./sub/../notes.md","old":"zz","new":"two"}]' ; same "apply: dotted refused" "$gold/apply_dotted_refused.json" "$work/out.json"; tree_was "apply: dotted refused" apply_dotted_refused.tree; no_lock_after "apply: dotted refused"
repo; apx '[{"path":"notes.md","old":"one","new":"1"},{"path":"./notes.md","old":"2","new":"two"}]' ; same "apply: spellings" "$gold/apply_spellings.json" "$work/out.json"; tree_was "apply: spellings" apply_spellings.tree; no_lock_after "apply: spellings"
repo; apx '[{"path":"notes.md","old":"one","new":"1"},{"path":"./notes.md","old":"qq","new":"two"}]' ; same "apply: spellings refused" "$gold/apply_spellings_refused.json" "$work/out.json"; tree_was "apply: spellings refused" apply_spellings_refused.tree; no_lock_after "apply: spellings refused"
repo; mkdir -p s/t; printf 'x y\n' > s/t/f.txt; apx '[{"path":"s/t/f.txt","old":"y","new":"z"}]' ; same "apply: subdirectory" "$gold/apply_subdirectory.json" "$work/out.json"; tree_was "apply: subdirectory" apply_subdirectory.tree; no_lock_after "apply: subdirectory"
repo; printf 'a\r\nb\r\n' > notes.md; apx '[{"path":"notes.md","old":"a\r\nb","new":"c"}]' ; same "apply: crlf" "$gold/apply_crlf.json" "$work/out.json"; tree_was "apply: crlf" apply_crlf.tree; no_lock_after "apply: crlf"
repo; apx '[{"path":"notes.md","old":"one\n","new":""}]' ; same "apply: deleting" "$gold/apply_deleting.json" "$work/out.json"; tree_was "apply: deleting" apply_deleting.tree; no_lock_after "apply: deleting"
repo; seq 1 5000 > notes.md; apx '[{"path":"notes.md","old":"\n2500\n","new":"\nX\n"}]' ; same "apply: large" "$gold/apply_large.json" "$work/out.json"; tree_was "apply: large" apply_large.tree; no_lock_after "apply: large"
repo; apx '  [ { "new" : "ONE" , "old" : "one" , "path" : "notes.md" } ]  ' ; same "apply: spaced json" "$gold/apply_spaced_json.json" "$work/out.json"; tree_was "apply: spaced json" apply_spaced_json.tree; no_lock_after "apply: spaced json"
repo; apx '[{"path":"notes.md","old":"2","new":"two","note":1}]' ; same "apply: extra key" "$gold/apply_extra_key.json" "$work/out.json"; tree_was "apply: extra key" apply_extra_key.tree; no_lock_after "apply: extra key"
repo; "$cancho" vcs apply --output json > "$work/out.json" 2> /dev/null; echo $? > "$work/code.txt"; same "apply with no argument" "$gold/refuse_apply_no_argument.json" "$work/out.json"; exit_is "apply, no argument" 1
repo; "$cancho" vcs apply a b --output json > "$work/out.json" 2> /dev/null; echo $? > "$work/code.txt"; same "apply with two arguments" "$gold/refuse_apply_two_arguments.json" "$work/out.json"; exit_is "apply, two arguments" 1
repo; mkdir -p s; apx '[{"path":"nope.txt","old":"a","new":"b"}]'; if grep -q '"tag": "io-error"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 3 ]; then echo "ok apply, a file that is not there: io-error, exit 3"; else echo "FAILS apply, a file that is not there"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '[{"path":"nope.txt","old":"a","new":"b"}]'; if grep -q '"errno": 2,' "$work/out.json" && grep -q '"path": "nope.txt"' "$work/out.json"; then echo "ok apply, a file that is not there: the refusal carries errno 2 and the path (#906)"; else echo "FAILS apply, a file that is not there: no errno or path"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '[{"path":"s","old":"a","new":"b"}]'; if grep -q '"tag": "io-error"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 3 ]; then echo "ok apply, a directory: io-error, exit 3"; else echo "FAILS apply, a directory"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '[{"path":".","old":"a","new":"b"}]'; if grep -q '"tag": "io-error"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 3 ]; then echo "ok apply, the root: io-error, exit 3"; else echo "FAILS apply, the root"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '[{"path":"","old":"a","new":"b"}]'; if grep -q '"tag": "io-error"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 3 ]; then echo "ok apply, an empty path: io-error, exit 3"; else echo "FAILS apply, an empty path"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '{"a":1}'; if grep -q '"tag": "bad-argument"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 1 ]; then echo "ok apply, an object, not an array: bad-argument, exit 1"; else echo "FAILS apply, an object, not an array"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '[{"path":"notes.md","old":"a"}]'; if grep -q '"tag": "bad-argument"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 1 ]; then echo "ok apply, an edit with no new: bad-argument, exit 1"; else echo "FAILS apply, an edit with no new"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '[{"path":"notes.md","old":1,"new":"a"}]'; if grep -q '"tag": "bad-argument"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 1 ]; then echo "ok apply, a number as old: bad-argument, exit 1"; else echo "FAILS apply, a number as old"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '[{"path":"notes.md","old":'; if grep -q '"tag": "bad-argument"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 1 ]; then echo "ok apply, JSON that stops: bad-argument, exit 1"; else echo "FAILS apply, JSON that stops"; cat "$work/out.json"; fi
repo; mkdir -p s; apx '[{"path":"notes.md","old":"1","new":"2"},]'; if grep -q '"tag": "bad-argument"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 1 ]; then echo "ok apply, a trailing comma: bad-argument, exit 1"; else echo "FAILS apply, a trailing comma"; cat "$work/out.json"; fi
repo; "$cancho" vcs apply nosuch.json --output json > "$work/out.json" 2> /dev/null; echo $? > "$work/code.txt"; if grep -q '"tag": "io-error"' "$work/out.json" && [ "$(cat "$work/code.txt")" = 3 ]; then echo "ok apply, an edits file that is not there: io-error, exit 3"; else echo "FAILS apply, no such file"; fi
repo; "$cancho" vcs apply nosuch.json --output json > "$work/out.json" 2> /dev/null; if grep -q '"errno": 2,' "$work/out.json" && grep -q '"path": "nosuch.json"' "$work/out.json"; then echo "ok apply, an edits file that is not there: the refusal carries errno 2 and the path (#906)"; else echo "FAILS apply, no such file: no errno or path"; cat "$work/out.json"; fi
repo; printf '4242 1000' > .cancho/vcs/lock; apx '[{"path":"notes.md","old":"2","new":"two"}]' --dry-run; if grep -q '"tag": "lock-held"' "$work/out.json" && grep -q '"command": "apply"' "$work/out.json" && grep -q '"pid": 4242' "$work/out.json"; then echo "ok apply --dry-run takes the lock, unlike restore and switch: lock-held"; else echo "FAILS apply --dry-run, held lock"; fi; [ "$(cat .cancho/vcs/lock)" = "4242 1000" ] && echo "ok a held lock is left" || echo "FAILS the held lock was disturbed"
repo; mkdir -p s; cd s || exit 1; apx '[{"path":"../notes.md","old":"2","new":"two"}]'; [ "$(cat ../notes.md | sed -n 3p)" = two ] && grep -q '"applied"' "$work/out.json" && grep -q '"notes.md"' "$work/out.json" && echo "ok apply from a subdirectory: paths are the current directory's" || echo "FAILS apply from a subdirectory"; cd "$work/r" || exit 1

echo "== unlock"
ulx() { r=$(pwd -P); "$cancho" vcs unlock "$@" --output json 2> "$work/err.txt" | sed "s#$r#<root>#g" > "$work/out.json"; }
left() { find .cancho/vcs -name '*lock*' | sort; }
repo; ulx ; same "unlock: none" "$gold/unlock_none.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_none.left")" ]; then echo "ok unlock: none: the locks left are the Rust command's"; else echo "FAILS unlock: none: locks left differ"; fi
repo; ulx --dry-run; same "unlock: none dry" "$gold/unlock_none_dry.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_none_dry.left")" ]; then echo "ok unlock: none dry: the locks left are the Rust command's"; else echo "FAILS unlock: none dry: locks left differ"; fi
repo; echo '4242 99999999999' > .cancho/vcs/lock; ulx ; same "unlock: top" "$gold/unlock_top.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_top.left")" ]; then echo "ok unlock: top: the locks left are the Rust command's"; else echo "FAILS unlock: top: locks left differ"; fi
repo; echo '4242 99999999999' > .cancho/vcs/lock; ulx --dry-run; same "unlock: top dry" "$gold/unlock_top_dry.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_top_dry.left")" ]; then echo "ok unlock: top dry: the locks left are the Rust command's"; else echo "FAILS unlock: top dry: locks left differ"; fi
repo; echo '7 99999999999' > .cancho/vcs/refs/heads/main.lock; ulx ; same "unlock: ref" "$gold/unlock_ref.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_ref.left")" ]; then echo "ok unlock: ref: the locks left are the Rust command's"; else echo "FAILS unlock: ref: locks left differ"; fi
repo; echo '7 99999999999' > .cancho/vcs/refs/heads/main.lock; echo '9 99999999999' > .cancho/vcs/lock; ulx ; same "unlock: both" "$gold/unlock_both.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_both.left")" ]; then echo "ok unlock: both: the locks left are the Rust command's"; else echo "FAILS unlock: both: locks left differ"; fi
repo; echo xyz > .cancho/vcs/lock; ulx ; same "unlock: garbage" "$gold/unlock_garbage.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_garbage.left")" ]; then echo "ok unlock: garbage: the locks left are the Rust command's"; else echo "FAILS unlock: garbage: locks left differ"; fi
repo; : > .cancho/vcs/lock; ulx ; same "unlock: empty" "$gold/unlock_empty.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_empty.left")" ]; then echo "ok unlock: empty: the locks left are the Rust command's"; else echo "FAILS unlock: empty: locks left differ"; fi
repo; echo 12 > .cancho/vcs/lock; ulx ; same "unlock: pid only" "$gold/unlock_pid_only.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_pid_only.left")" ]; then echo "ok unlock: pid only: the locks left are the Rust command's"; else echo "FAILS unlock: pid only: locks left differ"; fi
repo; echo '99999999999 99999999999' > .cancho/vcs/lock; ulx ; same "unlock: big pid" "$gold/unlock_big_pid.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_big_pid.left")" ]; then echo "ok unlock: big pid: the locks left are the Rust command's"; else echo "FAILS unlock: big pid: locks left differ"; fi
repo; echo '+12 +99999999999' > .cancho/vcs/lock; ulx ; same "unlock: plus" "$gold/unlock_plus.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_plus.left")" ]; then echo "ok unlock: plus: the locks left are the Rust command's"; else echo "FAILS unlock: plus: locks left differ"; fi
repo; echo '0 99999999999' > .cancho/vcs/lock; ulx ; same "unlock: zero" "$gold/unlock_zero.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_zero.left")" ]; then echo "ok unlock: zero: the locks left are the Rust command's"; else echo "FAILS unlock: zero: locks left differ"; fi
repo; mkdir -p .cancho/vcs/refs/heads/a/b; echo '1 99999999999' > .cancho/vcs/refs/heads/a/b/x.lock; ulx ; same "unlock: nested" "$gold/unlock_nested.json" "$work/out.json"; if [ "$(left)" = "$(cat "$gold/unlock_nested.left")" ]; then echo "ok unlock: nested: the locks left are the Rust command's"; else echo "FAILS unlock: nested: locks left differ"; fi

echo "== routing"
empty; "$cancho" vcs log > "$work/out.txt" 2>&1; echo "exit $?"; grep -c "nothing published yet" "$work/out.txt" | sed 's/^/manifest log lines: /'
repo; "$cancho" vcs log --store elsewhere > "$work/out.txt" 2>&1; echo "exit $?"; grep -o "nothing published yet at .elsewhere." "$work/out.txt"

step() { "$cancho" vcs record --all --author "Ada <ada@example.com>" --time "$1" --output json > /dev/null; }
stepng() { "$cancho" vcs record --all --no-gate --author "Ada <ada@example.com>" --time "$1" --output json > /dev/null; }
stepq() { "$cancho" vcs record --all --author "Ada <ada@example.com>" --time "$1" --intent-prompt 'say "hi" \ end' --output json > /dev/null; }
echo "== log filters and show --patch"
lgx() { "$cancho" vcs log "$@" --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; }
shx() { "$cancho" vcs show "$@" --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; }
many() { repo; printf 'x\n' > extra.txt; "$cancho" vcs record --all --author "Bob <bob@example.com>" --time 2000 --intent-prompt "bob adds extra" --intent-session s2 --intent-issue 9 --output json > /dev/null; printf 'y\n' >> extra.txt; "$cancho" vcs record --all --author "Cy" --time 2001 --intent-prompt 'say "hi" \ x' --output json > /dev/null; chmod +x extra.txt; "$cancho" vcs record --all --author "Bob <bob@example.com>" --time 2002 --intent-prompt mode --intent-session s2 --output json > /dev/null; }
repo; lgx --path a.cho; same "log path file" "$gold/log_path_file.json" "$work/out.json"
repo; lgx --path notes.md; same "log path notes" "$gold/log_path_notes.json" "$work/out.json"
repo; lgx --path nonesuch; same "log path none" "$gold/log_path_none.json" "$work/out.json"
repo; lgx --path .; same "log path root" "$gold/log_path_root.json" "$work/out.json"
repo; lgx --path sub; same "log path dir" "$gold/log_path_dir.json" "$work/out.json"
repo; lgx --path=notes.md; same "log path inline" "$gold/log_path_inline.json" "$work/out.json"
repo; lgx --path notes.md --limit 1; same "log path limit" "$gold/log_path_limit.json" "$work/out.json"
repo; lgx HEAD~1 --path notes.md; same "log path from rev" "$gold/log_path_from_rev.json" "$work/out.json"
wide; lgx wide --path a.cho; same "log path wide deleted" "$gold/log_path_wide_deleted.json" "$work/out.json"
wide; lgx wide --path notes.md; same "log path wide mode" "$gold/log_path_wide_mode.json" "$work/out.json"
wide; lgx wide --path lnk; same "log path wide link" "$gold/log_path_wide_link.json" "$work/out.json"
wide; lgx wide --path sub/deep/x.txt; same "log path wide nested" "$gold/log_path_wide_nested.json" "$work/out.json"
repo; lgx --intent second; same "log intent" "$gold/log_intent.json" "$work/out.json"
repo; lgx --intent ''; same "log intent empty" "$gold/log_intent_empty.json" "$work/out.json"
repo; lgx --intent nothing; same "log intent none" "$gold/log_intent_none.json" "$work/out.json"
repo; lgx --intent 'third: n'; same "log intent colon" "$gold/log_intent_colon.json" "$work/out.json"
repo; lgx --session s1; same "log session" "$gold/log_session.json" "$work/out.json"
repo; lgx --session s; same "log session none" "$gold/log_session_none.json" "$work/out.json"
repo; lgx --issue 7; same "log issue" "$gold/log_issue.json" "$work/out.json"
repo; lgx --issue ''; same "log issue empty" "$gold/log_issue_empty.json" "$work/out.json"
repo; lgx --author Ada; same "log author" "$gold/log_author.json" "$work/out.json"
repo; lgx --author '<ada@'; same "log author angle" "$gold/log_author_angle.json" "$work/out.json"
repo; lgx --author Bob; same "log author none" "$gold/log_author_none.json" "$work/out.json"
repo; lgx --author ''; same "log author empty" "$gold/log_author_empty.json" "$work/out.json"
repo; lgx --author Ada --issue 7; same "log two filters" "$gold/log_two_filters.json" "$work/out.json"
repo; lgx --author Ada --issue 7 --intent sec --path a.cho; same "log all filters" "$gold/log_all_filters.json" "$work/out.json"
many; lgx --author Bob; same "log many author" "$gold/log_many_author.json" "$work/out.json"
many; lgx --session s2; same "log many session" "$gold/log_many_session.json" "$work/out.json"
many; lgx --session s2 --limit 1; same "log many session limit" "$gold/log_many_session_limit.json" "$work/out.json"
many; lgx --path extra.txt; same "log many path mode" "$gold/log_many_path_mode.json" "$work/out.json"
many; lgx --intent 'say "hi"'; same "log many quoted" "$gold/log_many_quoted.json" "$work/out.json"
many; lgx --intent '\ x' --author Cy; same "log many escape" "$gold/log_many_escape.json" "$work/out.json"
repo; lgx --limit x --path ../outside; same "log bad limit and path" "$gold/log_bad_limit_and_path.json" "$work/out.json"
repo; lgx --path ../outside; same "refuse log path outside" "$gold/refuse_log_path_outside.json" "$work/out.json"
repo; lgx nosuchbranch --path ../outside; same "refuse log path outside bad revision" "$gold/refuse_log_path_outside_bad_revision.json" "$work/out.json"
repo; shx --patch; same "show patch" "$gold/show_patch.json" "$work/out.json"
repo; shx HEAD~1 --patch; same "show patch parent" "$gold/show_patch_parent.json" "$work/out.json"
repo; shx HEAD~2 --patch; same "show patch root" "$gold/show_patch_root.json" "$work/out.json"
repo; shx --patch HEAD~2; same "show patch first" "$gold/show_patch_first.json" "$work/out.json"
wide; shx --patch wide; same "show patch wide" "$gold/show_patch_wide.json" "$work/out.json"
many; shx --patch HEAD; same "show patch many mode" "$gold/show_patch_many_mode.json" "$work/out.json"
repo; shx --patch nosuchbranch; same "show patch bad revision" "$gold/show_patch_bad_revision.json" "$work/out.json"
longf() { repo; seq 1 30 > big.txt; "$cancho" vcs record --all --author "Ada <ada@example.com>" --time 2000 --output json > /dev/null; awk 'NR==15{print "FIFTEEN";next}{print}' big.txt > b2; mv b2 big.txt; "$cancho" vcs record --all --author "Ada <ada@example.com>" --time 2001 --output json > /dev/null; }
longf; shx --patch; same "show patch context" "$gold/show_patch_context.json" "$work/out.json"
repo; lgx --path notes.md --limit 0; same "log path limit 0" "$gold/log_path_limit_0.json" "$work/out.json"
echo "== blame"
blx() { "$cancho" vcs blame "$@" --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; }
repo; blx notes.md; same "blame notes" "$gold/blame_notes.json" "$work/out.json"
repo; blx notes.md --rev HEAD~1; same "blame notes parent" "$gold/blame_notes_parent.json" "$work/out.json"
repo; blx notes.md --rev HEAD~2; same "blame notes root" "$gold/blame_notes_root.json" "$work/out.json"
repo; blx notes.md --rev=HEAD~1; same "blame notes inline" "$gold/blame_notes_inline.json" "$work/out.json"
repo; blx a.cho; same "blame cho" "$gold/blame_cho.json" "$work/out.json"
repo; blx a.cho --decl 'fn a.thrice'; same "blame decl thrice" "$gold/blame_decl_thrice.json" "$work/out.json"
repo; blx a.cho --decl 'fn a.twice'; same "blame decl twice" "$gold/blame_decl_twice.json" "$work/out.json"
repo; blx a.cho --decl 'fn a.twice' --rev HEAD~1; same "blame decl twice parent" "$gold/blame_decl_twice_parent.json" "$work/out.json"
repo; blx a.cho --decl='fn a.thrice'; same "blame decl inline" "$gold/blame_decl_inline.json" "$work/out.json"
repo; blx a.cho --decl nope; same "refuse blame decl not found" "$gold/refuse_blame_decl_not_found.json" "$work/out.json"
repo; blx a.cho --decl ''; same "refuse blame decl empty" "$gold/refuse_blame_decl_empty.json" "$work/out.json"
repo; blx notes.md --decl 'fn a.twice'; same "refuse blame decl not cho" "$gold/refuse_blame_decl_not_cho.json" "$work/out.json"
repo; blx nonesuch; same "refuse blame path not found" "$gold/refuse_blame_path_not_found.json" "$work/out.json"
many; blx sub; same "refuse blame directory" "$gold/refuse_blame_directory.json" "$work/out.json"
repo; blx .; same "refuse blame root" "$gold/refuse_blame_root.json" "$work/out.json"
repo; blx ; same "refuse blame no path" "$gold/refuse_blame_no_path.json" "$work/out.json"
repo; blx notes.md a.cho; same "refuse blame two paths" "$gold/refuse_blame_two_paths.json" "$work/out.json"
repo; blx ../outside; same "refuse blame outside" "$gold/refuse_blame_outside.json" "$work/out.json"
repo; blx notes.md --rev nosuchbranch; same "refuse blame bad revision" "$gold/refuse_blame_bad_revision.json" "$work/out.json"
repo; blx notes.md --rev HEAD~9; same "refuse blame past first" "$gold/refuse_blame_past_first.json" "$work/out.json"
repo; blx nonesuch --rev nosuchbranch; same "refuse blame bad revision and path" "$gold/refuse_blame_bad_revision_and_path.json" "$work/out.json"
many; blx extra.txt; same "blame many" "$gold/blame_many.json" "$work/out.json"
many; blx notes.md; same "blame many notes" "$gold/blame_many_notes.json" "$work/out.json"
many; blx extra.txt --rev HEAD~1; same "blame many parent" "$gold/blame_many_parent.json" "$work/out.json"
longf; blx big.txt; same "blame long" "$gold/blame_long.json" "$work/out.json"
longf; blx big.txt --rev HEAD~1; same "blame long parent" "$gold/blame_long_parent.json" "$work/out.json"
wide; blx notes.md --rev wide; same "blame wide mode" "$gold/blame_wide_mode.json" "$work/out.json"
wide; blx lnk --rev wide; same "blame wide link" "$gold/blame_wide_link.json" "$work/out.json"
wide; blx a.cho --rev wide; same "refuse blame wide deleted" "$gold/refuse_blame_wide_deleted.json" "$work/out.json"
wide; blx sub/deep/x.txt --rev wide; same "blame wide new dir" "$gold/blame_wide_new_dir.json" "$work/out.json"
repo; printf '\377\376' > bad.txt; stepng 3000; blx bad.txt; same "refuse blame binary" "$gold/refuse_blame_binary.json" "$work/out.json"
repo; printf '\377\376' > bad.txt; stepng 3000; blx bad.txt --rev HEAD~1; same "refuse blame binary old" "$gold/refuse_blame_binary_old.json" "$work/out.json"
repo; printf 'one\ntwo' > nonl.txt; stepng 3000; printf 'one\ntwo\nthree' > nonl.txt; stepng 3001; blx nonl.txt; same "blame no newline" "$gold/blame_no_newline.json" "$work/out.json"
repo; printf 'one\ntwo' > nonl.txt; stepng 3000; printf 'one\ntwo\nthree' > nonl.txt; stepng 3001; blx nonl.txt --rev HEAD~1; same "blame no newline parent" "$gold/blame_no_newline_parent.json" "$work/out.json"
repo; printf 'module b;\npub fn k( {\n' > b.cho; stepng 3000; blx b.cho --decl 'fn b.k'; same "refuse blame decl unparsable" "$gold/refuse_blame_decl_unparsable.json" "$work/out.json"
repo; printf 'module b;\npub fn k( {\n' > b.cho; stepng 3000; blx b.cho; same "blame unparsable lines" "$gold/blame_unparsable_lines.json" "$work/out.json"
repo; mkdir -p sub; cd sub; blx ../notes.md; same "blame from subdirectory" "$gold/blame_from_subdirectory.json" "$work/out.json"
repo; mkdir -p sub; cd sub; blx ../../x; same "refuse blame from subdirectory outside" "$gold/refuse_blame_from_subdirectory_outside.json" "$work/out.json"
repo; : > e.txt; stepng 3000; blx e.txt; same "blame empty file" "$gold/blame_empty_file.json" "$work/out.json"
repo; blx notes.md --rev; same "refuse blame no value rev" "$gold/refuse_blame_no_value_rev.json" "$work/out.json"
repo; seq 1 12 > s.txt; stepng 3000; awk 'NR==8{print "eight";next}{print}' s.txt > s2; mv s2 s.txt; stepng 3005; awk 'NR==3{print "x";next} NR==4{next}{print}' s.txt > s2; mv s2 s.txt; stepng 3001; awk 'NR==1{print "one";next}{print}' s.txt > s2; mv s2 s.txt; stepng 3002; blx s.txt; same "blame shifted" "$gold/blame_shifted.json" "$work/out.json"
repo; seq 1 12 > s.txt; stepng 3000; awk 'NR==8{print "eight";next}{print}' s.txt > s2; mv s2 s.txt; stepng 3005; awk 'NR==3{print "x";next} NR==4{next}{print}' s.txt > s2; mv s2 s.txt; stepng 3001; awk 'NR==1{print "one";next}{print}' s.txt > s2; mv s2 s.txt; stepng 3002; blx s.txt --rev HEAD~1; same "blame shifted parent" "$gold/blame_shifted_parent.json" "$work/out.json"
repo; printf '\377\376' > bt.txt; stepng 3000; printf 'ok\n' > bt.txt; stepng 3001; blx bt.txt; same "refuse blame parent binary" "$gold/refuse_blame_parent_binary.json" "$work/out.json"
repo; printf 'module b;\npub fn k() -> [] int { return 1; }\n' > b.cho; stepng 3000; blx b.cho --decl nope; same "refuse blame decl not found one" "$gold/refuse_blame_decl_not_found_one.json" "$work/out.json"
repo; printf 'module b;\n' > b.cho; stepng 3000; blx b.cho --decl nope; same "refuse blame decl not found none" "$gold/refuse_blame_decl_not_found_none.json" "$work/out.json"
wide; "$cancho" vcs switch wide --output json > /dev/null; blx notes.md; same "blame default revision on branch" "$gold/blame_default_revision_on_branch.json" "$work/out.json"
echo "== verify"
vfx() { "$cancho" vcs verify --output json 2> "$work/err.txt" | sed 's#"lock": ".*/\.cancho/vcs/#"lock": "<root>/.cancho/vcs/#' > "$work/out.json"; }
vsetup() { v=.cancho/vcs; b1=$(ls $v/objects/blob/*/* | head -1); t1=$(ls $v/objects/tree/*/* | head -1); c1=$(ls $v/objects/change/*/* | head -1); }
vo=$fx/verify_objects
repo; vsetup; :; vfx; same "verify sound" "$gold/verify_sound.json" "$work/out.json"
empty; "$cancho" vcs init > /dev/null; vfx; same "verify empty" "$gold/verify_empty.json" "$work/out.json"
repo; vsetup; echo x > $b1; vfx; same "verify corrupt blob" "$gold/verify_corrupt_blob.json" "$work/out.json"
repo; vsetup; echo x > $t1; vfx; same "verify corrupt tree" "$gold/verify_corrupt_tree.json" "$work/out.json"
repo; vsetup; echo x > $c1; vfx; same "verify corrupt change" "$gold/verify_corrupt_change.json" "$work/out.json"
repo; vsetup; : > $b1; vfx; same "verify empty blob" "$gold/verify_empty_blob.json" "$work/out.json"
repo; vsetup; rm $b1; vfx; same "verify missing blob" "$gold/verify_missing_blob.json" "$work/out.json"
repo; vsetup; rm $t1; vfx; same "verify missing tree" "$gold/verify_missing_tree.json" "$work/out.json"
repo; vsetup; rm $c1; vfx; same "verify missing change" "$gold/verify_missing_change.json" "$work/out.json"
repo; vsetup; rm -r $v/objects/blob; vfx; same "verify missing all blobs" "$gold/verify_missing_all_blobs.json" "$work/out.json"
repo; vsetup; mkdir -p $v/objects/blob/zz; touch $v/objects/blob/zz/notanid; vfx; same "verify stray blob" "$gold/verify_stray_blob.json" "$work/out.json"
repo; vsetup; touch $v/objects/tree/0b/short; vfx; same "verify stray short" "$gold/verify_stray_short.json" "$work/out.json"
repo; vsetup; touch $v/objects/blob/.DS_Store; vfx; same "verify stray kind file" "$gold/verify_stray_kind_file.json" "$work/out.json"
repo; vsetup; mkdir -p $v/objects/change/ab/dir; vfx; same "verify stray dir" "$gold/verify_stray_dir.json" "$work/out.json"
repo; vsetup; printf 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff\n' > $v/refs/heads/x; vfx; same "verify ref missing" "$gold/verify_ref_missing.json" "$work/out.json"
repo; vsetup; mkdir -p $v/refs/tags; printf 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff\n' > $v/refs/tags/t; vfx; same "verify tag missing" "$gold/verify_tag_missing.json" "$work/out.json"
repo; vsetup; mkdir -p $v/refs/remotes/o; printf 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff\n' > $v/refs/remotes/o/m; vfx; same "verify remote missing" "$gold/verify_remote_missing.json" "$work/out.json"
repo; vsetup; cp $v/refs/heads/main $v/refs/heads/y; vfx; same "verify ref extra" "$gold/verify_ref_extra.json" "$work/out.json"
repo; vsetup; mkdir -p $v/refs/heads/a; cp $v/refs/heads/main $v/refs/heads/a/b; vfx; same "verify ref nested" "$gold/verify_ref_nested.json" "$work/out.json"
repo; vsetup; echo deadbeef > $v/refs/heads/x; vfx; same "verify ref garbage" "$gold/verify_ref_garbage.json" "$work/out.json"
repo; vsetup; : > $v/refs/heads/x; vfx; same "verify ref empty" "$gold/verify_ref_empty.json" "$work/out.json"
repo; vsetup; echo ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff > $v/HEAD; vfx; same "verify head detached missing" "$gold/verify_head_detached_missing.json" "$work/out.json"
repo; vsetup; cp $v/refs/heads/main $v/HEAD; vfx; same "verify head detached ok" "$gold/verify_head_detached_ok.json" "$work/out.json"
repo; vsetup; echo nonsense > $v/HEAD; vfx; same "verify head garbage" "$gold/verify_head_garbage.json" "$work/out.json"
repo; vsetup; echo 'ref: refs/heads/none' > $v/HEAD; vfx; same "verify head unborn" "$gold/verify_head_unborn.json" "$work/out.json"
repo; vsetup; rm $c1; printf 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff\n' > $v/refs/heads/main; vfx; same "verify ref to missing head" "$gold/verify_ref_to_missing_head.json" "$work/out.json"
repo; vsetup; echo '4242 99999999999' > $v/refs/heads/main.lock; vfx; same "verify lock future" "$gold/verify_lock_future.json" "$work/out.json"
repo; vsetup; echo '1 99999999999' > $v/lock; vfx; same "verify lock top" "$gold/verify_lock_top.json" "$work/out.json"
repo; vsetup; echo '7 99999999999' > $v/lock; echo '9 99999999999' > $v/refs/heads/main.lock; vfx; same "verify lock both" "$gold/verify_lock_both.json" "$work/out.json"
repo; vsetup; echo 'x y' > $v/refs/heads/main.lock; vfx; same "verify lock bad" "$gold/verify_lock_bad.json" "$work/out.json"
repo; vsetup; : > $v/refs/heads/main.lock; vfx; same "verify lock empty" "$gold/verify_lock_empty.json" "$work/out.json"
repo; vsetup; mkdir -p $v/refs/heads/a; echo '3 99999999999' > $v/refs/heads/a/lock; vfx; same "verify lock nested" "$gold/verify_lock_nested.json" "$work/out.json"
repo; vsetup; mkdir -p $v/tmp; touch $v/tmp/a $v/tmp/b; mkdir $v/tmp/c; vfx; same "verify tmp garbage" "$gold/verify_tmp_garbage.json" "$work/out.json"
repo; vsetup; echo x > $b1; rm $t1; echo x > $c1; touch $v/objects/blob/zz; printf 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff\n' > $v/refs/heads/x; vfx; same "verify many problems" "$gold/verify_many_problems.json" "$work/out.json"
repo; vsetup; rm $b1; printf 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff\n' > $v/refs/heads/x; vfx; same "verify blob and ref" "$gold/verify_blob_and_ref.json" "$work/out.json"
repo; vsetup; rm -r $v/objects; vfx; same "verify no objects dir" "$gold/verify_no_objects_dir.json" "$work/out.json"
repo; vsetup; rm -r $v/refs; vfx; same "verify no refs dir" "$gold/verify_no_refs_dir.json" "$work/out.json"
repo; vsetup; rm -rf $v/tmp; vfx; same "verify no tmp dir" "$gold/verify_no_tmp_dir.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_attest_int/." "$v/"; vfx; same "verify crafted change attest int" "$gold/verify_crafted_change_attest_int.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_big_time/." "$v/"; vfx; same "verify crafted change big time" "$gold/verify_crafted_change_big_time.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_decls_missing/." "$v/"; vfx; same "verify crafted change decls missing" "$gold/verify_crafted_change_decls_missing.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_decls_null/." "$v/"; vfx; same "verify crafted change decls null" "$gold/verify_crafted_change_decls_null.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_dup_tree/." "$v/"; vfx; same "verify crafted change dup tree" "$gold/verify_crafted_change_dup_tree.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_edits_ok/." "$v/"; vfx; same "verify crafted change edits ok" "$gold/verify_crafted_change_edits_ok.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_extra_field/." "$v/"; vfx; same "verify crafted change extra field" "$gold/verify_crafted_change_extra_field.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_float_time/." "$v/"; vfx; same "verify crafted change float time" "$gold/verify_crafted_change_float_time.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_garbage/." "$v/"; vfx; same "verify crafted change garbage" "$gold/verify_crafted_change_garbage.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_git_badhex/." "$v/"; vfx; same "verify crafted change git badhex" "$gold/verify_crafted_change_git_badhex.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_git_hex/." "$v/"; vfx; same "verify crafted change git hex" "$gold/verify_crafted_change_git_hex.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_git_oddhex/." "$v/"; vfx; same "verify crafted change git oddhex" "$gold/verify_crafted_change_git_oddhex.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_git_plushex/." "$v/"; vfx; same "verify crafted change git plushex" "$gold/verify_crafted_change_git_plushex.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_intent_full/." "$v/"; vfx; same "verify crafted change intent full" "$gold/verify_crafted_change_intent_full.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_intent_int/." "$v/"; vfx; same "verify crafted change intent int" "$gold/verify_crafted_change_intent_int.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_intent_noprompt/." "$v/"; vfx; same "verify crafted change intent noprompt" "$gold/verify_crafted_change_intent_noprompt.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_missing_parent/." "$v/"; vfx; same "verify crafted change missing parent" "$gold/verify_crafted_change_missing_parent.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_missing_tree/." "$v/"; vfx; same "verify crafted change missing tree" "$gold/verify_crafted_change_missing_tree.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_three_parents/." "$v/"; vfx; same "verify crafted change three parents" "$gold/verify_crafted_change_three_parents.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_trailing/." "$v/"; vfx; same "verify crafted change trailing" "$gold/verify_crafted_change_trailing.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_two_parents/." "$v/"; vfx; same "verify crafted change two parents" "$gold/verify_crafted_change_two_parents.json" "$work/out.json"
repo; vsetup; cp -R "$vo/change_whitespace/." "$v/"; vfx; same "verify crafted change whitespace" "$gold/verify_crafted_change_whitespace.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_bad_mode/." "$v/"; vfx; same "verify crafted tree bad mode" "$gold/verify_crafted_tree_bad_mode.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_blank_line/." "$v/"; vfx; same "verify crafted tree blank line" "$gold/verify_crafted_tree_blank_line.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_crlf/." "$v/"; vfx; same "verify crafted tree crlf" "$gold/verify_crafted_tree_crlf.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_dir_conflict/." "$v/"; vfx; same "verify crafted tree dir conflict" "$gold/verify_crafted_tree_dir_conflict.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_dot_path/." "$v/"; vfx; same "verify crafted tree dot path" "$gold/verify_crafted_tree_dot_path.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_dup/." "$v/"; vfx; same "verify crafted tree dup" "$gold/verify_crafted_tree_dup.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_garbage/." "$v/"; vfx; same "verify crafted tree garbage" "$gold/verify_crafted_tree_garbage.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_missing_blob/." "$v/"; vfx; same "verify crafted tree missing blob" "$gold/verify_crafted_tree_missing_blob.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_no_newline/." "$v/"; vfx; same "verify crafted tree no newline" "$gold/verify_crafted_tree_no_newline.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_nonadjacent/." "$v/"; vfx; same "verify crafted tree nonadjacent" "$gold/verify_crafted_tree_nonadjacent.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_quote_path/." "$v/"; vfx; same "verify crafted tree quote path" "$gold/verify_crafted_tree_quote_path.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_space_path/." "$v/"; vfx; same "verify crafted tree space path" "$gold/verify_crafted_tree_space_path.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_two_missing_unsorted/." "$v/"; vfx; same "verify crafted tree two missing unsorted" "$gold/verify_crafted_tree_two_missing_unsorted.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_unsorted/." "$v/"; vfx; same "verify crafted tree unsorted" "$gold/verify_crafted_tree_unsorted.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_empty/." "$v/"; vfx; same "verify crafted tree empty" "$gold/verify_crafted_tree_empty.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_crlf_missing/." "$v/"; vfx; same "verify crafted tree crlf missing" "$gold/verify_crafted_tree_crlf_missing.json" "$work/out.json"
repo; vsetup; cp -R "$vo/tree_missing_blob/." "$v/"; cp -R "$vo/change_garbage/." "$v/"; vfx; same "verify crafted both kinds" "$gold/verify_crafted_both_kinds.json" "$work/out.json"
# What a golden cannot say: `verify` leaves the locks it lists, and its exit statuses (0 sound, 1 a problem or a refusal).
vcode() { "$cancho" vcs verify --output json > /dev/null 2> "$work/err.txt"; echo $? > "$work/code.txt"; }
repo; vsetup; echo '4242 99999999999' > $v/refs/heads/main.lock; vcode; if [ -f $v/refs/heads/main.lock ]; then echo "ok verify leaves the lock"; else echo "FAILS verify removed the lock"; fi; exit_is "verify with a lock" 0
repo; vsetup; vcode; exit_is "verify of a sound store" 0
repo; vsetup; rm $b1; vcode; exit_is "verify with a missing blob" 1
repo; vsetup; echo x > $c1; vcode; exit_is "verify with a damaged change" 1
repo; vsetup; echo deadbeef > $v/refs/heads/x; vcode; exit_is "verify with a ref that holds no id" 1
repo; vsetup; echo nonsense > $v/HEAD; vcode; exit_is "verify with HEAD that is nothing" 1
echo "== what is not an option"
repo; vcs log --bogus;          exit_is "log --bogus" 2; grep -q "unknown option" "$work/err.txt" && echo "ok log --bogus is an unknown option" || echo "FAILS log --bogus"
repo; "$cancho" vcs show --output text > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; exit_is "show --output text" 2
# `--limit` as the last word has no value (a helper that added `--output json` after it would hand `--output` to it, as the Rust parser does).
repo; "$cancho" vcs log --limit > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; exit_is "log --limit with no value" 2; grep -q "needs a value" "$work/err.txt" && echo "ok it says --limit needs a value" || echo "FAILS --limit with no value said nothing of the kind"
cd "$root" || exit 1
echo done

echo "== record"
rcx() { "$cancho" vcs record "$@" --author "Ada <ada@example.com>" --time 2000 --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; }
store() { find .cancho/vcs -type f -not -name '*.log' -not -name lock | sort | while read -r f; do echo "$f $(cksum < "$f")"; done; }
store_was() { if [ "$(store)" = "$(cat "$gold/$2")" ]; then echo "ok $1: the store is as the Rust command left it"; else echo "FAILS $1: the store differs"; fi; }
facts() { grep -E '"(path|rule|tag|ok)":' "$1"; }
same_facts() { if [ "$(facts "$2")" = "$(facts "$3")" ]; then echo "ok $1: the tag, the rule and the path are the Rust command's"; else echo "FAILS $1"; diff "$2" "$3" | head -8; fi; }
repo; rcx --all; same "record: clean" "$gold/record_clean.json" "$work/out.json"; store_was "record: clean" record_clean.store; no_lock_after "record: clean"
repo; printf 'four\n' >> notes.md; rcx --all; same "record: notes" "$gold/record_notes.json" "$work/out.json"; store_was "record: notes" record_notes.store; no_lock_after "record: notes"
repo; printf 'four\n' >> notes.md; printf 'module a;\npub fn twice(n: int) -> [] int { return n + n + 1; }\n' > a.cho; rcx notes.md; same "record: notes path" "$gold/record_notes_path.json" "$work/out.json"; store_was "record: notes path" record_notes_path.store; no_lock_after "record: notes path"
repo; printf 'module a;\npub fn twice(n: int) -> [] int { return n + n + 1; }\npub fn thrice(n: int) -> [] int { return n * 3; }\n' > a.cho; rcx a.cho; same "record: cho body" "$gold/record_cho_body.json" "$work/out.json"; store_was "record: cho body" record_cho_body.store; no_lock_after "record: cho body"
repo; printf 'module a;\npub fn twice(n: int, m: int) -> [] int { return n + m; }\npub fn thrice(n: int) -> [] int { return n * 3; }\n' > a.cho; rcx a.cho; same "record: cho sig" "$gold/record_cho_sig.json" "$work/out.json"; store_was "record: cho sig" record_cho_sig.store; no_lock_after "record: cho sig"
repo; printf 'module a;\npub fn twice(n: int) -> [] int { return n + n + 0; }\npub fn thrice(n: int) -> [] int { return n * 3; }\npub struct P { x: int }\n' > a.cho; rcx a.cho; same "record: cho add" "$gold/record_cho_add.json" "$work/out.json"; store_was "record: cho add" record_cho_add.store; no_lock_after "record: cho add"
repo; printf 'module a;\npub fn twice(n: int) -> [] int { return n + n + 0; }\n' > a.cho; rcx a.cho; same "record: cho remove" "$gold/record_cho_remove.json" "$work/out.json"; store_was "record: cho remove" record_cho_remove.store; no_lock_after "record: cho remove"
repo; mkdir -p d/e; printf 'x\n' > d/e/x.txt; printf 'y\n' > y.txt; ln -s notes.md lnk; rcx --all; same "record: new files" "$gold/record_new_files.json" "$work/out.json"; store_was "record: new files" record_new_files.store; no_lock_after "record: new files"
repo; rm notes.md; rcx --all; same "record: delete" "$gold/record_delete.json" "$work/out.json"; store_was "record: delete" record_delete.store; no_lock_after "record: delete"
repo; chmod +x notes.md; rcx --all; same "record: mode" "$gold/record_mode.json" "$work/out.json"; store_was "record: mode" record_mode.store; no_lock_after "record: mode"
repo; printf 'four\n' >> notes.md; rcx --all --dry-run; same "record: dry" "$gold/record_dry.json" "$work/out.json"; store_was "record: dry" record_dry.store; no_lock_after "record: dry"
repo; printf 'module a;\npub fn twice(n: int) -> [] int { return true; }\n' > a.cho; rcx --all --no-gate; same "record: no gate" "$gold/record_no_gate.json" "$work/out.json"; store_was "record: no gate" record_no_gate.store; no_lock_after "record: no gate"
repo; printf 'four\n' >> notes.md; rcx --all --intent-prompt 'why: four' --intent-model m --intent-session s --intent-issue 9; same "record: intent" "$gold/record_intent.json" "$work/out.json"; store_was "record: intent" record_intent.store; no_lock_after "record: intent"
repo; printf 'four\n' >> notes.md; rcx --all --expect main; same "record: expect ok" "$gold/record_expect_ok.json" "$work/out.json"; store_was "record: expect ok" record_expect_ok.store; no_lock_after "record: expect ok"
repo; printf 'four\n' >> notes.md; rcx --all --expect HEAD~1; same_facts "record: expect wrong" "$gold/record_expect_wrong.json" "$work/out.json"; store_was "record: expect wrong" record_expect_wrong.store; no_lock_after "record: expect wrong"
repo; rcx ; same "record: nothing selected" "$gold/record_nothing_selected.json" "$work/out.json"; store_was "record: nothing selected" record_nothing_selected.store; no_lock_after "record: nothing selected"
repo; vcs record --all --time abc; same "record: bad time on a clean tree is unchanged, as in Rust" "$gold/record_bad_time_clean.json" "$work/out.json"; store_was "record: bad time clean" record_bad_time_clean.store
repo; printf 'four\n' >> notes.md; vcs record --all --time abc; same "record: bad time" "$gold/record_bad_time.json" "$work/out.json"; store_was "record: bad time" record_bad_time.store; no_lock_after "record: bad time"
repo; rcx ../x; same "record: escapes" "$gold/record_escapes.json" "$work/out.json"; store_was "record: escapes" record_escapes.store; no_lock_after "record: escapes"
repo; printf 'module b;\nimport a;\npub fn h() -> [] int { return a.twice(1); }\n' > b.cho; rcx --all; same "record: imports" "$gold/record_imports.json" "$work/out.json"; store_was "record: imports" record_imports.store; no_lock_after "record: imports"
repo; printf 'edition 12;\nmodule s;\nimport std.bytes;\npub fn h() -> [] bool { return bytes.equal("a", "b"); }\n' > s.cho; rcx --all; same "record: std" "$gold/record_std.json" "$work/out.json"; store_was "record: std" record_std.store; no_lock_after "record: std"
# A file that declares no module (a test file, a program's `main`) is checked with what it imports, as a declared module is. No golden: the first native compiler checked such a file alone and refused it `unknown-name`.
has() { if grep -q "$2" "$work/out.json"; then echo "ok $1"; else echo "FAILS $1"; head -12 "$work/out.json"; fi; }
repo; printf 'import a;\npub fn h() -> [] int { return a.twice(1); }\n' > root.cho; rcx --all; exit_is "record: a file with no module that imports one of the tree" 0; has "record: a file with no module: it is recorded and was checked" '^    "checked": \[$'; no_lock_after "record: a file with no module"
repo; printf 'edition 12;\nimport std.bytes;\nimport a;\npub fn h() -> [] bool { return bytes.equal("a", "b") && a.twice(1) == 2; }\n' > root.cho; rcx --all; exit_is "record: a file with no module that imports std and one of the tree" 0
repo; printf 'import a;\npub fn h() -> [] int { return a.nope(1); }\n' > root.cho; rcx --all; exit_is "record: a file with no module that does not check" 1; has "record: a file with no module that does not check is gate-failed, by its own fault" '"tag": "gate-failed"'
repo; printf '\377\376abc' > bin.dat; rcx --all; same "record: binary" "$gold/record_binary.json" "$work/out.json"; store_was "record: binary" record_binary.store; no_lock_after "record: binary"
repo; seq 1 40 > notes.md; rcx --all; same "record: multi hunk" "$gold/record_multi_hunk.json" "$work/out.json"; store_was "record: multi hunk" record_multi_hunk.store; no_lock_after "record: multi hunk"
repo; printf 'module a;\npub fn twice(n: int) -> [] int { return true; }\n' > a.cho; rcx --all; same_facts "record: gate fail" "$gold/record_gate_fail.json" "$work/out.json"; store_was "record: gate fail" record_gate_fail.store; no_lock_after "record: gate fail"
repo; printf 'module b;\nimport a;\npub fn h() -> [] int { return nope(1); }\n' > b.cho; rcx --all; same_facts "record: gate fail import" "$gold/record_gate_fail_import.json" "$work/out.json"; store_was "record: gate fail import" record_gate_fail_import.store; no_lock_after "record: gate fail import"
repo; printf 'module a;\npub fn twice( {\n' > a.cho; rcx --all; same_facts "record: parse fail" "$gold/record_parse_fail.json" "$work/out.json"; store_was "record: parse fail" record_parse_fail.store; no_lock_after "record: parse fail"
repo; rm notes.md; printf 'module a;\npub fn twice(n: int) -> [] int { return n + n + 1; }\n' > a.cho; rcx a.cho; same "record: one path of two changes" "$gold/record_one_of_two.json" "$work/out.json"; store_was "record: one path of two changes" record_one_of_two.store
repo; rm a.cho; rcx --all; same "record: a deleted code file is not checked" "$gold/record_delete_cho.json" "$work/out.json"; store_was "record: a deleted code file" record_delete_cho.store
repo; printf '\377\376abc' > bin.dat; "$cancho" vcs record --all --author "Ada <ada@example.com>" --time 1999 --output json > /dev/null; printf '\377\376abd' > bin.dat; rcx --all; same "record: a changed binary file has no edits" "$gold/record_binary_change.json" "$work/out.json"; store_was "record: a changed binary file" record_binary_change.store
repo; printf 'a.cho' > t.txt; ln -s notes.md lnk; "$cancho" vcs record --all --author "Ada <ada@example.com>" --time 1999 --output json > /dev/null; rm lnk; ln -s a.cho lnk; rcx --all; same "record: a changed link has no edits" "$gold/record_link_change.json" "$work/out.json"; store_was "record: a changed link" record_link_change.store
repo; "$cancho" vcs switch --detach HEAD~1 --output json > /dev/null; printf 'four\n' >> notes.md; rcx --all; same "record: detached" "$gold/record_detached.json" "$work/out.json"; { store; cat .cancho/vcs/HEAD; } > "$work/store.txt"; if cmp -s "$work/store.txt" "$gold/record_detached.store"; then echo "ok record: detached: HEAD moved to the change, as the Rust command moves it"; else echo "FAILS record: detached: the store or HEAD differs"; fi
repo; mkdir -p d; printf 'q\n' > d/y.txt; cd d || exit 1; rcx y.txt ../notes.md; cd "$work/r" || exit 1; same "record: from a subdirectory" "$gold/record_subdir.json" "$work/out.json"; store_was "record: from a subdirectory" record_subdir.store
empty; "$cancho" vcs init --output json > /dev/null; rcx --all; same "record: nothing in an empty repository" "$gold/record_empty_nothing.json" "$work/out.json"; exit_is "record, empty and nothing" 1; store_was "record: nothing in an empty repository" record_empty_nothing.store
empty; "$cancho" vcs init --output json > /dev/null; printf 'one\n' > f.txt; rcx --all; same "record: first change of an empty repository" "$gold/record_empty_first.json" "$work/out.json"; store_was "record: first change" record_empty_first.store
repo; printf 'four\n' >> notes.md; printf '4242 1000' > .cancho/vcs/lock; rcx --all; if grep -q '"tag": "lock-held"' "$work/out.json" && grep -q '"command": "record"' "$work/out.json" && grep -q '"pid": 4242' "$work/out.json"; then echo "ok record with the lock held: lock-held with its pid"; else echo "FAILS record, lock held"; cat "$work/out.json"; fi; exit_is "record, lock held" 1; [ "$(cat .cancho/vcs/lock)" = "4242 1000" ] && echo "ok a held lock is left" || echo "FAILS the held lock was disturbed"
repo; printf 'four\n' >> notes.md; printf '4242 1000' > .cancho/vcs/lock; rcx --all --dry-run; if grep -q '"dry_run": true' "$work/out.json"; then echo "ok record --dry-run does not take the lock"; else echo "FAILS record --dry-run with a held lock"; fi
repo; rcx --all; exit_is "record, nothing changed" 0
repo; printf 'module a;\npub fn twice( {\n' > a.cho; rcx --all; exit_is "record, a gate refusal" 1
repo; rcx; exit_is "record, nothing selected" 1
repo; printf 'four\n' >> notes.md; vcs record --all --time abc; exit_is "record, a bad time" 1
repo; printf 'four\n' >> notes.md; rcx --all --expect HEAD~1; exit_is "record, a wrong expect" 1

echo "== revert"
rv() { "$cancho" vcs revert "$@" --author "Ada <ada@example.com>" --time 3000 --output json; }
rvx() { "$cancho" vcs revert "$@" --author "Ada <ada@example.com>" --time 3000 --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; }
repo; rvx HEAD; same "revert: head" "$gold/revert_head.json" "$work/out.json"; store_was "revert: head" revert_head.store; tree_was "revert: head" revert_head.tree; no_lock_after "revert: head"
repo; rvx HEAD~1; same "revert: second" "$gold/revert_second.json" "$work/out.json"; store_was "revert: second" revert_second.store; tree_was "revert: second" revert_second.tree; no_lock_after "revert: second"
repo; rvx HEAD~2; same "revert: first" "$gold/revert_first.json" "$work/out.json"; store_was "revert: first" revert_first.store; tree_was "revert: first" revert_first.tree; no_lock_after "revert: first"
repo; rvx HEAD --dry-run; same "revert: dry" "$gold/revert_dry.json" "$work/out.json"; store_was "revert: dry" revert_dry.store; tree_was "revert: dry" revert_dry.tree; no_lock_after "revert: dry"
repo; rv HEAD > /dev/null; rvx HEAD~1; same "revert: twice" "$gold/revert_twice.json" "$work/out.json"; store_was "revert: twice" revert_twice.store; tree_was "revert: twice" revert_twice.tree; no_lock_after "revert: twice"
repo; printf 'five\n' >> notes.md; step 2500; rvx HEAD~1; same "revert: conflict" "$gold/revert_conflict.json" "$work/out.json"; store_was "revert: conflict" revert_conflict.store; tree_was "revert: conflict" revert_conflict.tree; no_lock_after "revert: conflict"
repo; echo z >> notes.md; rvx HEAD; same "revert: dirty" "$gold/revert_dirty.json" "$work/out.json"; store_was "revert: dirty" revert_dirty.store; tree_was "revert: dirty" revert_dirty.tree; no_lock_after "revert: dirty"
repo; mkdir -p d/e; printf 'x\n' > d/e/f; printf 'y\n' > g; ln -s notes.md lk; step 2500; rvx HEAD; same "revert: added" "$gold/revert_added.json" "$work/out.json"; store_was "revert: added" revert_added.store; tree_was "revert: added" revert_added.tree; no_lock_after "revert: added"
repo; rm notes.md; step 2500; rvx HEAD; same "revert: deleted" "$gold/revert_deleted.json" "$work/out.json"; store_was "revert: deleted" revert_deleted.store; tree_was "revert: deleted" revert_deleted.tree; no_lock_after "revert: deleted"
repo; chmod +x notes.md; step 2500; rvx HEAD; same "revert: mode" "$gold/revert_mode.json" "$work/out.json"; store_was "revert: mode" revert_mode.store; tree_was "revert: mode" revert_mode.tree; no_lock_after "revert: mode"
repo; rvx HEAD --intent-prompt mine --intent-model m; same "revert: intent" "$gold/revert_intent.json" "$work/out.json"; store_was "revert: intent" revert_intent.store; tree_was "revert: intent" revert_intent.tree; no_lock_after "revert: intent"
repo; printf 'q\n' >> notes.md; stepq 2500; rvx HEAD; same "revert: quote" "$gold/revert_quote.json" "$work/out.json"; store_was "revert: quote" revert_quote.store; tree_was "revert: quote" revert_quote.tree; no_lock_after "revert: quote"
repo; printf 'module a;\npub fn twice(n: int) -> [] int { return true; }\n' > a.cho; stepng 2500; printf 'module a;\npub fn twice(n: int) -> [] int { return n; }\n' > a.cho; step 2600; rvx HEAD; same_facts "revert: gate" "$gold/revert_gate.json" "$work/out.json"; store_was "revert: gate" revert_gate.store; tree_was "revert: gate" revert_gate.tree; no_lock_after "revert: gate"
repo; printf 'module a;\npub fn twice(n: int) -> [] int { return true; }\n' > a.cho; stepng 2500; printf 'module a;\npub fn twice(n: int) -> [] int { return n; }\n' > a.cho; step 2600; rvx HEAD --no-gate; same "revert: no gate" "$gold/revert_no_gate.json" "$work/out.json"; store_was "revert: no gate" revert_no_gate.store; tree_was "revert: no gate" revert_no_gate.tree; no_lock_after "revert: no gate"
repo; rvx ; same "revert: none" "$gold/revert_none.json" "$work/out.json"; store_was "revert: none" revert_none.store; tree_was "revert: none" revert_none.tree; no_lock_after "revert: none"
repo; rvx a b; same "revert: two" "$gold/revert_two.json" "$work/out.json"; store_was "revert: two" revert_two.store; tree_was "revert: two" revert_two.tree; no_lock_after "revert: two"
repo; rvx nosuch; same "revert: bad revision" "$gold/revert_bad_revision.json" "$work/out.json"; store_was "revert: bad revision" revert_bad_revision.store; tree_was "revert: bad revision" revert_bad_revision.tree; no_lock_after "revert: bad revision"
repo; rvx HEAD --expect HEAD~1; same_facts "revert: expect wrong" "$gold/revert_expect_wrong.json" "$work/out.json"; store_was "revert: expect wrong" revert_expect_wrong.store; tree_was "revert: expect wrong" revert_expect_wrong.tree; no_lock_after "revert: expect wrong"
repo; rvx HEAD --expect main; same "revert: expect ok" "$gold/revert_expect_ok.json" "$work/out.json"; store_was "revert: expect ok" revert_expect_ok.store; tree_was "revert: expect ok" revert_expect_ok.tree; no_lock_after "revert: expect ok"
repo; printf 'edition 12;\nmodule b;\npub fn k(n: int) -> [] int { return n; }\n' > b.cho; step 2500; rvx HEAD; same "revert: cho" "$gold/revert_cho.json" "$work/out.json"; store_was "revert: cho" revert_cho.store; tree_was "revert: cho" revert_cho.tree; no_lock_after "revert: cho"
repo; printf '4242 1000' > .cancho/vcs/lock; rvx HEAD; if grep -q '"tag": "lock-held"' "$work/out.json" && grep -q '"command": "revert"' "$work/out.json" && grep -q '"pid": 4242' "$work/out.json"; then echo "ok revert with the lock held: lock-held with its pid"; else echo "FAILS revert, lock held"; cat "$work/out.json"; fi; exit_is "revert, lock held" 1
repo; echo z >> notes.md; rvx HEAD; exit_is "revert, a dirty working copy" 1
repo; printf 'five\n' >> notes.md; step 2500; rvx HEAD~1; exit_is "revert, a conflict" 1
repo; rvx HEAD~2; exit_is "revert, a first change" 1
repo; rvx; exit_is "revert, no change named" 1
repo; rvx HEAD; exit_is "revert" 0
repo; rvx HEAD; if [ "$(tail -n 1 .cancho/vcs/refs/heads/main.log | awk '{print $NF}')" = revert ]; then echo "ok revert: the log of the branch says revert"; else echo "FAILS revert: the note of the log"; fi

echo "== diff"
sw() { "$cancho" vcs switch "$@" --output json; }
dfx() { "$cancho" vcs diff "$@" --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt"; }
repo; dfx ; same "diff: clean" "$gold/diff_clean.json" "$work/out.json"
repo; dfx HEAD~1; same "diff: rev" "$gold/diff_rev.json" "$work/out.json"
repo; dfx HEAD~2 HEAD; same "diff: revs" "$gold/diff_revs.json" "$work/out.json"
repo; dfx HEAD HEAD~2; same "diff: revs back" "$gold/diff_revs_back.json" "$work/out.json"
repo; dfx HEAD HEAD; same "diff: same" "$gold/diff_same.json" "$work/out.json"
repo; dfx HEAD~2 HEAD~1; same "diff: id prefix" "$gold/diff_id_prefix.json" "$work/out.json"
repo; dfx HEAD~2 HEAD a.cho; same "diff: path" "$gold/diff_path.json" "$work/out.json"
wide; dfx main wide sub; same "diff: path dir" "$gold/diff_path_dir.json" "$work/out.json"
wide; dfx main wide a.cho top.txt; same "diff: paths two" "$gold/diff_paths_two.json" "$work/out.json"
repo; dfx HEAD~2 HEAD .; same "diff: root dot" "$gold/diff_root_dot.json" "$work/out.json"
repo; dfx HEAD~2 HEAD notes.md --context 0; same "diff: context 0" "$gold/diff_context_0.json" "$work/out.json"
repo; dfx HEAD~2 HEAD notes.md --context 1; same "diff: context 1" "$gold/diff_context_1.json" "$work/out.json"
repo; dfx HEAD~2 HEAD notes.md --context=9; same "diff: context 9" "$gold/diff_context_9.json" "$work/out.json"
repo; printf 'four\n' >> notes.md; dfx ; same "diff: modified" "$gold/diff_modified.json" "$work/out.json"
repo; printf 'last' > notes.md; dfx ; same "diff: no newline" "$gold/diff_no_newline.json" "$work/out.json"
repo; printf 'h\303\251llo \360\237\230\200 "q" \\ \t tab\r\nnext\177\n' > notes.md; dfx ; same "diff: unicode" "$gold/diff_unicode.json" "$work/out.json"
repo; printf 'new\n' > new.txt; : > empty.txt; mkdir -p d/e; printf 'x\n' > d/e/f; dfx ; same "diff: added" "$gold/diff_added.json" "$work/out.json"
repo; printf '#!/bin/sh\n' > run.sh; chmod +x run.sh; dfx ; same "diff: added exec" "$gold/diff_added_exec.json" "$work/out.json"
repo; printf 'a\000b' > bin; printf '\377\376' > bad.txt; dfx ; same "diff: added binary" "$gold/diff_added_binary.json" "$work/out.json"
repo; rm notes.md; dfx ; same "diff: deleted" "$gold/diff_deleted.json" "$work/out.json"
repo; rm notes.md a.cho; dfx ; same "diff: deleted all" "$gold/diff_deleted_all.json" "$work/out.json"
repo; chmod +x notes.md; dfx ; same "diff: mode" "$gold/diff_mode.json" "$work/out.json"
repo; chmod +x notes.md; printf 'four\n' >> notes.md; dfx ; same "diff: mode and text" "$gold/diff_mode_and_text.json" "$work/out.json"
repo; ln -s notes.md lk; dfx ; same "diff: link added" "$gold/diff_link_added.json" "$work/out.json"
wide; sw wide > /dev/null; rm lnk; ln -s a.cho lnk; dfx wide; same "diff: link changed" "$gold/diff_link_changed.json" "$work/out.json"
repo; rm notes.md; ln -s a.cho notes.md; dfx ; same "diff: file to link" "$gold/diff_file_to_link.json" "$work/out.json"
wide; sw wide > /dev/null; rm lnk; printf 'now a file\n' > lnk; dfx wide; same "diff: link to file" "$gold/diff_link_to_file.json" "$work/out.json"
wide; dfx main wide; same "diff: wide branch" "$gold/diff_wide_branch.json" "$work/out.json"
wide; dfx wide; same "diff: wide wc" "$gold/diff_wide_wc.json" "$work/out.json"
repo; printf 'module a;\npub fn twice(n: int) -> [] int { return n; }\npub fn thrice(n: int) -> [] int { return n * 3; }\n' > a.cho; dfx ; same "diff: cho body" "$gold/diff_cho_body.json" "$work/out.json"
repo; printf 'edition 12;\nmodule b;\npub fn k(n: int) -> [] int { return n; }\nstruct P { x: int }\n' > b.cho; dfx ; same "diff: cho added" "$gold/diff_cho_added.json" "$work/out.json"
repo; printf 'module a;\npub fn twice(n: int, m: int) -> [] int { return n; }\npub fn thrice(n: int) -> [] int { return n * 3; }\n' > a.cho; dfx ; same "diff: cho signature" "$gold/diff_cho_signature.json" "$work/out.json"
repo; printf 'module a;\n' > a.cho; dfx ; same "diff: cho removed" "$gold/diff_cho_removed.json" "$work/out.json"
repo; rm a.cho; dfx ; same "diff: cho deleted" "$gold/diff_cho_deleted.json" "$work/out.json"
repo; printf 'module a;\npub fn twice( {\n' > a.cho; dfx ; same "diff: cho unparsable" "$gold/diff_cho_unparsable.json" "$work/out.json"
repo; printf 'module a;\npub fn twice( {\n' > a.cho; printf 'module a;\npub fn twice(n: int) -> [] int { return n; }\n' > a.cho; dfx HEAD~2 HEAD; same "diff: cho unparsable before" "$gold/diff_cho_unparsable_before.json" "$work/out.json"
repo; dfx --context x; same "diff: bad context" "$gold/diff_bad_context.json" "$work/out.json"
repo; dfx --context -1; same "diff: bad context negative" "$gold/diff_bad_context_negative.json" "$work/out.json"
repo; dfx ../outside; same "diff: outside" "$gold/diff_outside.json" "$work/out.json"
repo; dfx nosuchname; same "diff: nothing named" "$gold/diff_nothing_named.json" "$work/out.json"
repo; dfx -- HEAD; same "diff: revision as path" "$gold/diff_revision_as_path.json" "$work/out.json"
repo; printf 'shadow\n' > main; dfx main; same "diff: file named like a branch" "$gold/diff_file_named_like_a_branch.json" "$work/out.json"
repo; printf 'shadow\n' > main; dfx HEAD~1 main; same "diff: file named like a branch second" "$gold/diff_file_named_like_a_branch_second.json" "$work/out.json"
repo; printf 'x\n' > HEAD~1; dfx HEAD~2 HEAD~1 HEAD; same "diff: third revision is a path" "$gold/diff_third_revision_is_a_path.json" "$work/out.json"
repo; dfx --bogus; same "diff: unknown option" "$gold/diff_unknown_option.json" "$work/out.json"
repo; dfx --context; same "diff: context no value" "$gold/diff_context_no_value.json" "$work/out.json"
empty; dfx; same "diff: not a repository" "$gold/diff_not_a_repository.json" "$work/out.json"
repo; mkdir -p sub/deep; printf 'x\n' > sub/deep/x; printf 'y\n' > sub/y; cd sub || exit 1; dfx; same "diff: from a subdirectory" "$gold/diff_subdir.json" "$work/out.json"
repo; mkdir -p sub/deep; printf 'x\n' > sub/deep/x; printf 'y\n' > sub/y; cd sub || exit 1; dfx .; same "diff: . from a subdirectory" "$gold/diff_subdir_dot.json" "$work/out.json"
repo; mkdir -p sub/deep; printf 'x\n' > sub/deep/x; printf 'y\n' > sub/y; cd sub || exit 1; dfx deep; same "diff: a directory from its parent" "$gold/diff_subdir_deep.json" "$work/out.json"
repo; seq 1 30 > big.txt; stepng 2500; awk 'NR==3{print "THREE";next} NR==25{print "TWENTYFIVE";next}{print}' big.txt > b2; mv b2 big.txt; dfx --context 2; same "diff: two hunks" "$gold/diff_two_hunks.json" "$work/out.json"
repo; seq 1 30 > big.txt; stepng 2500; awk 'NR==3{print "THREE";next} NR==25{print "TWENTYFIVE";next}{print}' big.txt > b2; mv b2 big.txt; dfx --context 8; same "diff: two hunks joined" "$gold/diff_two_hunks_joined.json" "$work/out.json"
repo; seq 1 30 > big.txt; stepng 2500; awk 'NR==3{print "THREE";next} NR==25{print "TWENTYFIVE";next}{print}' big.txt > b2; mv b2 big.txt; dfx --context 0; same "diff: two hunks none" "$gold/diff_two_hunks_none.json" "$work/out.json"
repo; seq 1 30 > big.txt; stepng 2500; awk 'NR==3{print "THREE";next} NR==8{print "EIGHT";next}{print}' big.txt > b2; mv b2 big.txt; dfx --context 2; same "diff: gap equal" "$gold/diff_gap_equal.json" "$work/out.json"
repo; seq 1 30 > big.txt; stepng 2500; awk 'NR==3{print "THREE";next} NR==9{print "NINE";next}{print}' big.txt > b2; mv b2 big.txt; dfx --context 2; same "diff: gap over" "$gold/diff_gap_over.json" "$work/out.json"
repo; mkdir main; printf 'x\n' > main/f; dfx main; same "diff: directory named like a branch" "$gold/diff_directory_named_like_a_branch.json" "$work/out.json"

# ---- import-git --dry-run (R14): the repositories of tests/vcs_fixtures/git (made by make_git.sh with `git`, a measuring tool; the gate does not run it), against what the Rust command printed (tests/vcs_fixtures/golden_git)
echo "== import-git --dry-run"
gg=$fx/golden_git
rm -rf "$work/g"; mkdir -p "$work/g"; cp -R "$fx/git/." "$work/g/"; mkdir "$work/g/notgit.git"
empty; vcs init > /dev/null; mkdir -p "$work/k"; cp -R "$work/e/." "$work/k/"; cp "$gg/plain_known.gitmap" "$work/k/.cancho/vcs/gitmap"
ig() { ( cd "$work/g" && "$cancho" vcs import-git "$@" --repo "$work/e" --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt" ); }
for n in plain packed refdelta packedrefs alternate odd detached blobref filedir_apart canchodir twobad octal89 headers badtag packedremote alternate2 remotes tags notgit missing corrupt truncated submodule badmode badmodetext nonutf8name gitdir newline dupname filedir dotdot emptyname blobkind treekind badtree truncatedtree many trunk oddref; do
    ig "$n.git" --dry-run; same "import-git $n" "$gg/$n.json" "$work/out.json"; exit_is "import-git $n" "$(cat "$gg/$n.code")"
done
ig plain.git --dry-run --no-checkout; same "import-git --no-checkout" "$gg/nocheckout.json" "$work/out.json"
ig --dry-run; same "import-git with no directory" "$gg/noarg.json" "$work/out.json"; exit_is "import-git, no directory" 1
ig plain.git packed.git --dry-run; same "import-git with two directories" "$gg/twoargs.json" "$work/out.json"
( cd "$work/g" && "$cancho" vcs import-git plain.git --dry-run --repo "$work/k" --output json > "$work/out.json" 2> "$work/err.txt" ); same "import-git knows two commits from the gitmap" "$gg/plain_known.json" "$work/out.json"
mkdir -p "$work/wt"; cp -R "$work/g/plain.git" "$work/wt/.git"
( cd "$work/g" && "$cancho" vcs import-git ../wt --dry-run --repo "$work/e" --output json > "$work/out.json" 2> "$work/err.txt" ); same "import-git of a work tree reads its .git" "$gg/plain.json" "$work/out.json"
mkdir -p "$work/none"; ( cd "$work/none" && "$cancho" vcs import-git ../g/plain.git --dry-run --output json 2> /dev/null > "$work/out.json" ); same "import-git with no repository is not-a-repository" "$gg/norepo.json" "$work/out.json"
[ ! -e "$work/e/.cancho/vcs/gitmap" ] && echo "ok a dry run writes no gitmap" || echo "FAILS a dry run wrote a gitmap"

echo "== import-git (writing)"
gi=$fx/golden_import
store_list() { ( cd "$1" && find .cancho -type f ! -name '*.log' ! -path '*/tmp/*' | sort | while read -r f; do echo "$f $(cksum < "$f" | tr ' ' ':')"; done ); }
wc_list() { ( cd "$1" && find . -path ./.cancho -prune -o -type f -print -o -type l -print | sort | while read -r f; do if [ -L "$f" ]; then echo "$f -> $(readlink "$f")"; else echo "$f $(cksum < "$f" | tr ' ' ':') $([ -x "$f" ] && echo x)"; fi; done ); }
fresh() { rm -rf "$work/w"; mkdir -p "$work/w"; ( cd "$work/w" && "$cancho" vcs init > /dev/null ); }
iw() { ( cd "$work/g" && "$cancho" vcs import-git "$@" --repo "$work/w" --output json > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt" ); }
for f in "$gi"/*.code; do
    n=$(basename "$f" .code)
    case $n in again|kept|known) continue ;; esac
    fresh; iw "$n.git" --no-checkout; same "import $n: the document" "$gi/$n.json" "$work/out.json"; exit_is "import $n" "$(cat "$gi/$n.code")"
    if [ "$(cat "$gi/$n.code")" = 0 ]; then store_list "$work/w" > "$work/store.txt"; else store_list "$work/w" | grep -v '^\.cancho/vcs/objects/' > "$work/store.txt"; fi
    same "import $n: the store" "$gi/$n.store" "$work/store.txt"
    fresh; iw "$n.git"; wc_list "$work/w" > "$work/wc.txt"; same "import $n: the working copy" "$gi/$n.wc" "$work/wc.txt"
done
fresh; iw plain.git --no-checkout; iw plain.git --no-checkout; same "a second import is a no-op: the document" "$gi/again.json" "$work/out.json"
store_list "$work/w" > "$work/store.txt"; same "a second import is a no-op: the store" "$gi/again.store" "$work/store.txt"
fresh; iw plain.git --no-checkout; iw headers.git --no-checkout; same "a ref that is at another change is kept: the document" "$gi/kept.json" "$work/out.json"
store_list "$work/w" > "$work/store.txt"; same "a ref that is at another change is kept: the store" "$gi/kept.store" "$work/store.txt"
fresh; cp "$gg/plain_known.gitmap" "$work/w/.cancho/vcs/gitmap"; iw plain.git --no-checkout; same "a gitmap whose changes are not in the store is not believed: the document" "$gi/known.json" "$work/out.json"
store_list "$work/w" > "$work/store.txt"; same "a gitmap whose changes are not in the store is not believed: the store" "$gi/known.store" "$work/store.txt"
rm -rf "$work/fresh"; mkdir -p "$work/fresh"; ( cd "$work/fresh" && "$cancho" vcs import-git ../g/plain.git --no-checkout --output json > "$work/out.json" 2> "$work/err.txt" )
[ -e "$work/fresh/.cancho/vcs/format" ] && echo "ok an import makes the repository when there is none" || echo "FAILS an import made no repository"

echo "== export-git"
ge=$fx/golden_export
gitdir=$work/g
. "$fx/export_scenarios.sh"
git_list() { ( cd "$1" && find . | sort | while read -r f; do if [ -d "$f" ]; then echo "$f/"; else echo "$f $(cksum < "$f" | tr ' ' ':')"; fi; done ); }
ex() { ( cd "$work" && "$cancho" vcs export-git x.git --repo r --output json "$@" > "$work/out.json" 2> "$work/err.txt"; echo $? > "$work/code.txt" ); }
here_r() { rm -rf "$work/r" "$work/x.git"; mkdir "$work/r"; }
# The Rust command walks a hash map to list the commits that do not come back as they were, so two or more of them are in no fixed order: those documents are compared line by line, sorted.
doc_is() { # NAME GOLDEN
    if [ "$(grep -c '"original"' "$2")" -gt 1 ]; then
        if [ "$(sort "$2")" = "$(sort "$work/out.json")" ]; then echo "ok $1: the document (as a set of lines)"; else echo "FAILS $1: the document"; fi
    else
        same "$1: the document" "$2" "$work/out.json"
    fi
}
for f in "$ge"/*.git; do
    n=$(basename "$f" .git)
    case $n in made|mixed|empty|headonly) continue ;; esac
    here_r; ( cd "$work/r" && "$cancho" vcs init > /dev/null ); ( cd "$work/g" && "$cancho" vcs import-git "$n.git" --no-checkout --repo "$work/r" --output json > /dev/null 2>&1 )
    [ "$n" = odd ] && rm -f "$work"/r/.cancho/vcs/refs/heads/octopus*
    ex; doc_is "export $n" "$ge/$n.json"; exit_is "export $n" "$(cat "$ge/$n.code")"
    git_list "$work/x.git" > "$work/gitlist.txt"; same "export $n: the git directory, file for file" "$ge/$n.git" "$work/gitlist.txt"
done
for s in made mixed empty headonly; do
    here_r; ( cd "$work/r" && "scn_$s" )
    ex; doc_is "export $s" "$ge/$s.json"; exit_is "export $s" "$(cat "$ge/$s.code")"
    git_list "$work/x.git" > "$work/gitlist.txt"; same "export $s: the git directory, file for file" "$ge/$s.git" "$work/gitlist.txt"
done
here_r; ( cd "$work/r" && scn_made ); ex --dry-run; same "export --dry-run: the document" "$ge/dry_made.json" "$work/out.json"; exit_is "export --dry-run" 0
[ ! -e "$work/x.git" ] && echo "ok a dry run writes no directory" || echo "FAILS a dry run made a directory"
here_r; ( cd "$work/r" && "$cancho" vcs init > /dev/null ); ( cd "$work/g" && "$cancho" vcs import-git plain.git --no-checkout --repo "$work/r" --output json > /dev/null 2>&1 )
ex --dry-run; doc_is "export --dry-run of an import" "$ge/dry_plain.json"
here_r; ( cd "$work/r" && "$cancho" vcs init > /dev/null ); ( cd "$work/g" && "$cancho" vcs import-git plain.git --no-checkout --repo "$work/r" --output json > /dev/null 2>&1 )
ex; ex; if grep -q '"objects_written": 0,' "$work/out.json"; then echo "ok an export again writes no object"; else echo "FAILS an export again wrote objects"; fi
here_r; ( cd "$work/r" && "$cancho" vcs init > /dev/null ); ( cd "$work/r" && "$cancho" vcs export-git --output json > "$work/out.json" 2> /dev/null; echo $? > "$work/code.txt" ); same "export with no directory: the document" "$ge/refuse_no_dir.json" "$work/out.json"; exit_is "export with no directory" "$(cat "$ge/refuse_no_dir.code")"
( cd "$work/r" && "$cancho" vcs export-git a b --output json > "$work/out.json" 2> /dev/null; echo $? > "$work/code.txt" ); same "export with two directories: the document" "$ge/refuse_two_dirs.json" "$work/out.json"; exit_is "export with two directories" "$(cat "$ge/refuse_two_dirs.code")"
rm -rf "$work/nr"; mkdir -p "$work/nr"; ( cd "$work/nr" && "$cancho" vcs export-git x.git --output json > "$work/out.json" 2> /dev/null; echo $? > "$work/code.txt" ); same "export outside a repository: the document" "$ge/refuse_no_repository.json" "$work/out.json"; exit_is "export outside a repository" "$(cat "$ge/refuse_no_repository.code")"
# Refusals whose Rust message carries what only the Rust store knows (the id of a change, the OS's words) are compared by their rule tag and exit status.
: > "$work/afile"; ( cd "$work/r" && "$cancho" vcs export-git ../afile/sub.git --output json > "$work/out.json" 2> /dev/null; echo $? > "$work/code.txt" )
[ "$(grep '"tag"' "$work/out.json")" = "$(grep '"tag"' "$ge/refuse_unwritable.json")" ] && echo "ok export into a directory that cannot be made: the tag" || echo "FAILS export into a directory that cannot be made: the tag"; exit_is "export into a directory that cannot be made" "$(cat "$ge/refuse_unwritable.code")"
here_r; ( cd "$work/r" && scn_made ); c=$(cat "$work/r/.cancho/vcs/refs/heads/main"); rm -f "$work/r/.cancho/vcs/objects/change/$(echo "$c" | cut -c1-2)/$(echo "$c" | cut -c3-)"
ex; [ "$(grep '"tag"' "$work/out.json")" = "$(grep '"tag"' "$ge/refuse_missing_change.json")" ] && echo "ok export with a change missing from the store: the tag" || echo "FAILS export with a change missing from the store: the tag"; exit_is "export with a change missing from the store" "$(cat "$ge/refuse_missing_change.code")"
here_r; ( cd "$work/r" && "$cancho" vcs init > /dev/null ); ( cd "$work/g" && "$cancho" vcs import-git odd.git --no-checkout --repo "$work/r" --output json > /dev/null 2>&1 )
ex; [ "$(grep '"tag"' "$work/out.json")" = "$(grep '"tag"' "$ge/refuse_octopus.json")" ] && echo "ok export with a change of three parents: the tag" || echo "FAILS export with a change of three parents: the tag"; exit_is "export with a change of three parents" "$(cat "$ge/refuse_octopus.code")"
