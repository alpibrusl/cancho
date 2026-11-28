#!/bin/sh
# The name a compiler built from the seed is cached under in CI (docs/gate.md section 6): one line, `cancho-seed-OS-ARCH-HASH`, where HASH is of
# everything `scripts/build-standalone.sh --seed` reads to decide the bytes it writes except the commit it stamps: the files of seed/, compiler/ and std/
# (their contents, as they are in the working tree), the three scripts it runs, the clang it is given (its path and its `--version`), the machine
# (`uname -sm`) and, on a hosted runner, the runner's image ($ImageOS, $ImageVersion). The commit is left out on purpose: a stamp changes only what
# `--version` says (scripts/stamp-version.sh), and no check the cached compiler is used for compares it with the checkout (docs/gate.md section 6 says
# how that was found). Two checkouts with the same key build the same compiler, so one that built and reproduced itself once need not be built again.
#
#   scripts/compiler-key.sh
#
# Run from anywhere. Exit status: 0, or 2 if there is no git checkout or no clang.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
git rev-parse --git-dir > /dev/null 2>&1 || { echo "compiler-key: $here is not a git checkout (the files are listed by git)" >&2; exit 2; }
clang=$(command -v "${CLANG:-clang}") || { echo "compiler-key: no ${CLANG:-clang} on PATH" >&2; exit 2; }
sha256() { if command -v sha256sum > /dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
hash=$({
  echo "machine $(uname -sm)"
  echo "image ${ImageOS:-} ${ImageVersion:-}"
  echo "clang $clang"
  "$clang" --version
  # Each file with the hash of what is in the working tree now (not what is committed: a changed file is a changed compiler).
  git ls-files -- seed compiler std scripts/build-standalone.sh scripts/seed-build.sh scripts/stamp-version.sh | while IFS= read -r file; do
    echo "$(git hash-object -- "$file") $file"
  done
} | sha256)
echo "cancho-seed-$(uname -s)-$(uname -m)-$hash"
