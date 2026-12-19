# vcs_clone_slash.sh -- `clone --branch NAME` with a `/` in NAME (#893 follow-up, docs/vcs-http.md section 7.5): the new repository's HEAD is the branch asked for, and `init` takes a ref name with a `/`.
# K1 clone from a path; K2 clone --via a command; K3 `init --branch` with a slash; K4 a bad name is still refused.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_clone_slash"
mkdir -p "$2/vcs_clone_slash/a"
cd "$2/vcs_clone_slash" || exit 1
base=$(pwd)
set -f
tags() { sed -nE 's/.*"ok": (true|false).*/ok \1/p;s/.*"tag": "(.*)".*/\1/p;s/.*"branch": "(.*)".*/branch \1/p'; }
(cd a && "$cancho" vcs init >/dev/null 2>&1 && echo hi > f && "$cancho" vcs record --all --intent-prompt x --time 100 >/dev/null 2>&1 && "$cancho" vcs branch create agent-7/x >/dev/null 2>&1)
printf '#!/bin/sh\nexec %s vcs serve --stdio --repo %s/a --time 1000\n' "$cancho" "$base" > via.sh
echo "K1 path:"; "$cancho" vcs clone a k1 --branch agent-7/x --time 200 --output json 2>&1 | tags
echo "K2 via:"; "$cancho" vcs clone --via "/bin/sh $base/via.sh" k2 --branch agent-7/x --time 200 --output json 2>&1 | tags
(cd k2 && "$cancho" vcs status --output json 2>&1 | tags; cat f)
echo "K3 init:"; mkdir k3; (cd k3 && "$cancho" vcs init --branch team/dev --output json 2>&1 | tags)
echo "K4 bad:"; mkdir k4; (cd k4 && "$cancho" vcs init --branch 'a//b' --output json 2>&1 | tags)
