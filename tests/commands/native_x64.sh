# native_x64.sh -- the script of tests/commands/script_tests.cho for the x86-64 encoder (docs/native-x64.md section 4, epic #840 N14).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# tests/native/x64.vectors is 11,925 instructions, each as the operands of a form of compiler/native/x64.cho (or x64simd.cho, the hardware ciphers') and the bytes LLVM's assembler made of it
# (tests/native/x64_vectors.py wrote it, and is not run here: the gate needs no assembler). tests/native/x64_check.cho calls the encoder for each and compares.
cancho=$1
work=$2
. tests/commands/script_lib.sh

begin every_vector_of_llvms_assembler_is_the_bytes_the_encoder_writes
if "$cancho" build tests/native/x64_check.cho tests/native/x64_forms.cho compiler/native/x64.cho compiler/native/x64simd.cho --std -o "$work/check" > "$work/build.txt" 2>&1; then
    "$work/check" tests/native/x64.vectors > "$work/said.txt" 2> "$work/wrong.txt"
    same "$?" 0 "the status"
    same "$(cat "$work/said.txt")" "vectors 11925 forms 54 bytes 62569 wrong 0" "what it says"
    same "$(head -3 "$work/wrong.txt")" "" "the vectors that are wrong"
else
    fail "building the check said: $(head -c 300 "$work/build.txt")"
fi
end

# The file has a vector for every form, 150 at least for each but the eight instructions with no operand (`plain`'s seven and `cpuid`); and the complete sets are there: every base
# with every index (18 bases, 16 indices, rip with none, 9 displacements), every pair of registers at every width, every pair of xmm, every setcc.
begin the_vectors_cover_every_form_and_every_address
same "$(cut -d' ' -f1 tests/native/x64.vectors | LC_ALL=C sort -u | wc -l | tr -d ' ')" 54 "the forms in the file"
[ "$(cut -d' ' -f1 tests/native/x64.vectors | grep -v '^plain$' | grep -v '^cpuid$' | LC_ALL=C sort | uniq -c | awk '{ print $1 }' | LC_ALL=C sort -n | head -1)" -ge 150 ] || fail "a form other than plain and cpuid has fewer than 150 vectors"
same "$(awk '$1 == "mov_rm" && $2 == 8 { print $4, $5 }' tests/native/x64.vectors | LC_ALL=C sort -u | wc -l | tr -d ' ')" 273 "the pairs of a base and an index"
same "$(awk '$1 == "alu_rr" { print $3, $4, $5 }' tests/native/x64.vectors | LC_ALL=C sort -u | wc -l | tr -d ' ')" 1024 "the widths and pairs of registers"
same "$(awk '$1 == "sse_rr" { print $4, $5 }' tests/native/x64.vectors | LC_ALL=C sort -u | wc -l | tr -d ' ')" 256 "the pairs of xmm"
same "$(awk '$1 == "setcc" { print $2, $3 }' tests/native/x64.vectors | LC_ALL=C sort -u | wc -l | tr -d ' ')" 256 "the conditions and byte registers"
end

# The check can fail: one byte of one instruction changed, and one taken away, are each said.
begin a_wrong_byte_is_said
sed '500s/\([0-9a-f]\) ; /X ; /' tests/native/x64.vectors | awk 'NR == 500 { sub(/X ; /, "0 ; ") } { print }' > "$work/one.vectors"
same "$(cmp -s tests/native/x64.vectors "$work/one.vectors"; echo $?)" 1 "the changed file differs"
"$work/check" "$work/one.vectors" > "$work/one.txt" 2> "$work/one.err"
same "$?" 1 "the status with one byte changed"
same "$(cat "$work/one.txt")" "vectors 11925 forms 54 bytes 62569 wrong 1" "what it says"
same "$(grep -c '^wrong: ' "$work/one.err")" 1 "the line is given"
sed '600s/[0-9a-f][0-9a-f] ; / ; /' tests/native/x64.vectors > "$work/short.vectors"
"$work/check" "$work/short.vectors" > "$work/short.txt" 2> /dev/null
same "$?" 1 "the status with one byte taken away"
same "$(cat "$work/short.txt")" "vectors 11925 forms 54 bytes 62568 wrong 1" "what it says of that"
"$work/check" "$work/missing.vectors" > /dev/null 2>&1
same "$?" 2 "the status for a file that is not there"
end
