# zstd.sh -- `std.zstd` (docs/zstd.md section 4) against frames the reference library wrote and frames built to be wrong in one way. tests/programs/zstd_driver.cho
# answers a line for each and the answers are compared, line for line; the number of cases is part of what is compared, so a file that lost cases is a red gate.
# Then frames cut at every length and changed at every byte.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$1
work=$2
. tests/commands/script_lib.sh
vec=tests/vectors/zstd

begin zstd_answers_what_the_reference_library_says_of_every_frame
if build tests/programs/zstd_driver.cho driver; then
    grep -v '^#' "$vec/frames.txt" | sed 's/^/D /; s/ | .*//' > "$work/in"
    grep -v '^#' "$vec/frames.txt" | sed 's/.* | //' > "$work/want"
    same "$(wc -l < "$work/in" | tr -d ' ')" 1069 "the cases of frames.txt"
    "$work/driver" < "$work/in" > "$work/got" 2> "$work/err" || fail "the driver stopped: $(head -c 200 "$work/err")"
    cmp -s "$work/got" "$work/want" || fail "case $(cmp "$work/got" "$work/want" 2>/dev/null | sed 's/.*line //') is not what frames.txt says"
fi
end

begin zstd_frames_cut_at_every_length_or_changed_at_every_byte_are_refused_or_bounded
sed 's/^/C /' "$vec/cuts.txt" | "$work/driver" > "$work/got" 2> "$work/err" || fail "the driver stopped: $(head -c 200 "$work/err")"
same "$(sort "$work/got" | uniq -c | tr -s ' ')" " 10 0" "how many were read as whole"
end
