#!/bin/bash
# Mutation check of std/zstd.cho (docs/zstd.md section 4).
#
#     scripts/zstd_mutants.sh <cancho binary> [<number of the only one to run>]
#
# Each mutant is the module with one deliberate fault, built as a local module (`zstd`) beside copies of tests/lex/zstd_test.cho and tests/programs/zstd_driver.cho, and held to
# the tests of the one and to the frames of tests/vectors/zstd through the other. It is killed when either fails. The module as it is goes first and must pass.
# The text a fault replaces must be in the module exactly once. Exit status 1 if a mutant survives, does not apply or does not build.
#
# Not here: guards that another check stands behind with the same answer, for which no input was found that tells them apart. They are the `pos < ...` checks of the sequences'
# bitstream (the next one, or `pos != 0` at the end, refuses the same stream) and `used < 0` after a tree that is none. And a content of 4 GiB, whose size takes eight bytes.
cd "$(dirname "$0")/.." || exit 2
C=${1:?usage: scripts/zstd_mutants.sh CANCHO [NUMBER]}; only=$2
W=build/zstd_mutants.$$; mkdir -p "$W" || exit 2; trap 'rm -rf "$W"' EXIT
sed 's/^import std.zstd;/import zstd;/' tests/lex/zstd_test.cho > "$W/test.cho"; sed 's/^import std.zstd;/import zstd;/' tests/programs/zstd_driver.cho > "$W/driver.cho"
{ grep -v '^#' tests/vectors/zstd/frames.txt | sed 's/^/D /; s/ | .*//'; sed 's/^/C /' tests/vectors/zstd/cuts.txt; } > "$W/in"
{ grep -v '^#' tests/vectors/zstd/frames.txt | sed 's/.* | //'; sed 's/.*/0/' tests/vectors/zstd/cuts.txt; } > "$W/want"
module() { sed 's/^module std.zstd;/module zstd;/' std/zstd.cho > "$W/zstd.cho"; }
passes() { # 0 it passes, 1 it does not, 2 it does not build
    "$C" build "$W/driver.cho" "$W/zstd.cho" --std -o "$W/driver" > "$W/build.txt" 2>&1 || return 2
    { "$W/driver" < "$W/in" > "$W/got"; } 2>/dev/null; cmp -s "$W/got" "$W/want" || return 1
    "$C" test "$W/test.cho" "$W/zstd.cho" --std > "$W/test.txt" 2>&1 || return 1
}
module; passes || { echo "the module as it is does not pass"; cat "$W/build.txt"; exit 1; }
n=0; killed=0; wrong=0
mut() { # name, old text, new text
    n=$((n + 1)); [ -n "$only" ] && [ "$only" != "$n" ] && return
    module
    if ! OLD=$2 NEW=$3 perl -0777 -i -pe '$o = $ENV{OLD}; $c = () = /\Q$o\E/g; $c == 1 or die; s/\Q$o\E/$ENV{NEW}/' "$W/zstd.cho" 2>/dev/null; then echo "MISS     $n $1: the text is not there once"; wrong=$((wrong + 1)); return; fi
    passes
    case $? in
        0) echo "SURVIVED $n $1"; wrong=$((wrong + 1)) ;;
        1) echo "killed   $n $1"; killed=$((killed + 1)) ;;
        *) echo "MISS     $n $1: it does not build"; wrong=$((wrong + 1)) ;;
    esac
}
mut 'p >= end' '    if p >= end {
        return (2, p, 0);' '    if false {
        return (2, p, 0);'
mut 'p + 2 > end' '            if p + 2 > end {
                return (2, p, 0);' '            if false {
                return (2, p, 0);'
mut 'p + 3 > end' '            if p + 3 > end {
                return (2, p, 0);' '            if false {
                return (2, p, 0);'
mut 'size > 131072' '        if size > 131072 {
            return (1, p, 0);' '        if false {
            return (1, p, 0);'
mut 'p + header + size > end' '            if p + header + size > end {
                return (2, p, 0);' '            if false {
                return (2, p, 0);'
mut 'p + header + 1 > end' '        if p + header + 1 > end {
            return (2, p, 0);' '        if false {
            return (2, p, 0);'
mut 'p + 3 > end (2)' '        if p + 3 > end {
            return (2, p, 0);' '        if false {
            return (2, p, 0);'
mut 'p + 4 > end' '        if p + 4 > end {
            return (2, p, 0);' '        if false {
            return (2, p, 0);'
mut 'p + 5 > end' '        if p + 5 > end {
            return (2, p, 0);' '        if false {
            return (2, p, 0);'
mut 'regen > 131072' '    if regen > 131072 {
        return (1, p, 0);' '    if false {
        return (1, p, 0);'
mut 'section_end > end' '    if section_end > end {
        return (2, p, 0);' '    if false {
        return (2, p, 0);'
mut 'state[3] == 0' '    } else if state[3] == 0 {
        return (1, p, 0);' '    } else if false {
        return (1, p, 0);'
mut 'huffman_stream(src, at, section_end, regen, lits, 0, hsym, h' '        if huffman_stream(src, at, section_end, regen, lits, 0, hsym, hnb, max_bits) != 0 {
            return (1, p, 0);' '        if false {
            return (1, p, 0);'
mut 'at + 6 > section_end' '    if at + 6 > section_end {
        return (1, p, 0);' '    if false {
        return (1, p, 0);'
mut 's4 < 1' '    if s4 < 1 {
        return (1, p, 0);' '    if false {
        return (1, p, 0);'
mut '3 * seg > regen' '    if 3 * seg > regen {
        return (1, p, 0);' '    if false {
        return (1, p, 0);'
mut 'huffman_stream(src, data, data + s1, seg, lits, 0, hsym, hnb' '    if huffman_stream(src, data, data + s1, seg, lits, 0, hsym, hnb, max_bits) != 0 || huffman_stream(src, data + s1, data + s1 + s2, seg, lits, seg, hsym, hnb, max_bits) != 0 || huffman_stream(src, data + s1 + s2, data + s1 + s2 + s3, seg, lits, 2 * seg, hsym, hnb, max_bits) != 0 || huffman_stream(src, data + s1 + s2 + s3, section_end, regen - 3 * seg, lits, 3 * seg, hsym, hnb, max_bits) != 0 {
        return (1, p, 0);' '    if false {
        return (1, p, 0);'
mut 'at >= end' '    var count = 0;
    if at >= end {
        return (2, made);
    }' '    var count = 0;
    if false {
        return (2, made);
    }'
mut 'at >= end (2)' '        if at >= end {
            return (2, made);' '        if false {
            return (2, made);'
mut 'at + 2 > end' '        if at + 2 > end {
            return (2, made);' '        if false {
            return (2, made);'
mut 'at >= end (3)' '    }
    if at >= end {
        return (2, made);
    }' '    }
    if false {
        return (2, made);
    }'
mut 'modes & 3 != 0' '    if modes & 3 != 0 {
        return (1, made);' '    if false {
        return (1, made);'
mut 'build_table(norm, len(text), default_accuracy(which), off, s' '            if build_table(norm, len(text), default_accuracy(which), off, sym, nbits, base, next) != 0 {
                return (1, made);' '            if false {
                return (1, made);'
mut 'at >= end (4)' '            if at >= end {
                return (2, made);' '            if false {
                return (2, made);'
mut 'only > max_symbol(which)' '            if only > max_symbol(which) {
                return (1, made);' '            if false {
                return (1, made);'
mut 'al < 0 || build_table(norm, nsym, al, off, sym, nbits, base,' '            if al < 0 || build_table(norm, nsym, al, off, sym, nbits, base, next) != 0 {
                return (1, made);' '            if false {
                return (1, made);'
mut 'state[5 + which] == 0' '        } else if state[5 + which] == 0 {
            return (1, made);' '        } else if false {
            return (1, made);'
mut 'offset == 0' '                if offset == 0 {
                    return (1, made);' '                if false {
                    return (1, made);'
mut 'lit_at + ll > lits_len' '        if lit_at + ll > lits_len {
            return (1, made);' '        if false {
            return (1, made);'
mut 'offset > made || offset > window' '        if offset > made || offset > window {
            return (1, made);' '        if false {
            return (1, made);'
mut 'pos != 0' '    if pos != 0 {
        return (1, made);' '    if false {
        return (1, made);'
mut 'made + (lits_len - lit_at) > room' '    if made + (lits_len - lit_at) > room {
        return (3, made);' '    if false {
        return (3, made);'
mut 'p + 3 > len(src)' '                                                                if p + 3 > len(src) {
                                                                    status = 2;' '                                                                if false {
                                                                    status = 2;'
mut 'kind == 3 || size > biggest' '                                                                    if kind == 3 || size > biggest {
                                                                        status = 1;' '                                                                    if false {
                                                                        status = 1;'
mut 'p + size > len(src)' '                                                                        if p + size > len(src) {
                                                                            status = 2;' '                                                                        if false {
                                                                            status = 2;'
mut 'p + 1 > len(src)' '                                                                        if p + 1 > len(src) {
                                                                            status = 2;' '                                                                        if false {
                                                                            status = 2;'
mut 'made + size > limit (2)' '                                                                        if p + 1 > len(src) {
                                                                            status = 2;
                                                                        } else if made + size > limit {
                                                                            status = 3;
                                                                        } else {' '                                                                        if p + 1 > len(src) {
                                                                            status = 2;
                                                                        } else if false {
                                                                            status = 3;
                                                                        } else {'
mut 'p + size > len(src) (2)' '                                                                    } else if p + size > len(src) {
                                                                        status = 2;' '                                                                    } else if false {
                                                                        status = 2;'
mut 'a frame with a reserved descriptor bit is read' '    if descriptor & 8 != 0 {' '    if false {'
mut 'a frame that needs a dictionary is read' '    if id_size > 0 && le_n(src, p, id_size) != 0 {' '    if false {'
mut 'a content size past the cap is not noticed up front' '        if content_size < 0 || content_size > limit {' '        if false {'
mut 'a content size that is not the contents is accepted' '    if result == 0 && content_size >= 0 && content_size != made {' '    if false {'
mut 'a content checksum is not verified' '                same = xxh64(contents(dr)[0..made]) & 0xffffffff == le_n(src, end, 4);' '                same = true;'
mut 'bytes after a frame are accepted' '    if result == 0 && end != n {' '    if false {'
mut 'a repeat offset is not shifted when there are no literals' '            if ll == 0 {
                which_rep = which_rep + 1;' '            if false {
                which_rep = which_rep + 1;'
mut 'a offset of repeat-one-minus-one is the first offset' '                offset = state[0] - 1;' '                offset = state[0];'
mut 'writing: a match may reach past the window' '        if cand >= 0 && p - cand <= 8388608 && le_n(data, cand, 4) == v {' '        if cand >= 0 && p - cand <= 99999999 && le_n(data, cand, 4) == v {'
mut 'writing: a candidate is not compared' '        if cand >= 0 && p - cand <= 8388608 && le_n(data, cand, 4) == v {' '        if cand >= 0 && p - cand <= 8388608 {'
mut 'writing: every position is a match' '        if length >= 4 {
            seqs[n] = p - anchor;' '        if length >= 0 {
            seqs[n] = p - anchor;'
mut 'writing: an offset value is one off' '            seqs[65552 + n] = p - cand + 3;' '            seqs[65552 + n] = p - cand + 2;'
mut 'writing: a run is not a run' '            if end - start > 1 && all_same(data, start, end) {' '            if false && all_same(data, start, end) {'
mut 'writing: a block that does not shrink is compressed' '                if body_size > 0 && body_size < end - start {' '                if body_size > 0 {'
mut 'writing: the window is smaller' '    out = buffer.push(heap, out, byte_of(0x68));' '    out = buffer.push(heap, out, byte_of(0x58));'
mut 'writing: the checksum is another' '    let sum = xxh64(data);' '    let sum = xxh64(data) + 1;'
mut 'writing: the content size is cut' '        out = buffer.push(heap, out, byte_of(n >> 8 * i & 255));' '        out = buffer.push(heap, out, byte_of(n >> 8 * i & 127));'
mut 'writing: the one-byte literals header runs a byte long' '    if lits < 32 {' '    if lits < 33 {'
mut 'writing: the two-byte literals header runs a byte long' '    } else if lits < 4096 {' '    } else if lits < 4097 {'
mut 'writing: the one-byte sequence count runs a byte long' '    if n < 128 {
        body = buffer.push(heap, body, byte_of(n));' '    if n < 129 {
        body = buffer.push(heap, body, byte_of(n));'
mut 'writing: the last block is not known at the size of a block' 'if end >= n {' 'if end > n {'
mut 'writing: a state is not looked for in its range' '            if target < 0 || base[off + y] <= target && target < base[off + y] + (1 << nbits[off + y]) {' '            if true {'
mut 'a raw block may pass the limit' '                                                                            status = 2;
                                                                        } else if made + size > limit {
                                                                            status = 3;
                                                                        } else {
                                                                            dict = grown(heap, dict, made, made + size);
                                                                            borrow' '                                                                            status = 2;
                                                                        } else if false {
                                                                            status = 3;
                                                                        } else {
                                                                            dict = grown(heap, dict, made, made + size);
                                                                            borrow'
mut 'literals alone may pass the limit' '        if made + lits_len > room {' '        if false {'
mut 'a sequence may pass the limit' '        if made + ll + ml > room {' '        if false {'
mut 'a two-byte content size has no 256 added' '            content_size = content_size + 256;' '            content_size = content_size + 255;'
mut 'a frame of one segment has no size of one byte' '            size_size = 1;' '            size_size = 0;'
mut 'an offset may be as far as twice the window' '        window = floor + floor / 8 * (w & 7);' '        window = 2 * floor;'
mut 'a tree is not kept for the next block' '    } else if state[3] == 0 {' '    } else if true {'
mut 'a repeated symbol has two states' '            state[8 + which] = 0;' '            state[8 + which] = 1;'
mut 'the count of sequences in three bytes is one less' '* 256 + 0x7f00;' '* 256 + 0x7eff;'
mut 'the count of sequences in two bytes is one more' 'count = (first - 128) * 256 + int_of(src[at]);' 'count = (first - 128) * 256 + int_of(src[at]) + 1;'
mut 'the third offset is not kept' '                offset = state[2];
                state[2] = state[1];' '                offset = state[2];'
mut 'a run of zero counts ends at three' '                    if two != 3 {' '                    if true {'
mut 'the states move in another order' '            st_of = base[512 + st_of] + bits_at(src, at * 8 + pos, n3);' '            st_of = base[512 + st_of] + bits_at(src, at * 8 + pos, n3) ^ 1;'
mut 'a checksum of 32 bytes or more merges three lanes' '        h = merge(h, v4);
' ''
mut 'a checksum leaves the last bytes out' '        h = h ^ wrapping_mul(int_of(data[at]), p5());' '        h = h ^ 0;'
mut 'a checksum leaves the last four out' '        h = h ^ wrapping_mul(le_n(data, at, 4), p1());' '        h = h ^ 0;'
mut 'a checksum leaves the last eight out' '        h = h ^ xround(0, le64(data, at));' '        h = h ^ 0;'
mut 'writing: the content size is eight bytes' '    var size_bytes = 4;' '    var size_bytes = 8;'
mut 'bytes after a count of no sequences are passed over' '        if at != end {
            return (1, made);' '        if false {
            return (1, made);'
mut 'a block may hold more than its window' 'var room = made + biggest;' 'var room = made + 131072;'
echo "killed $killed, wrong $wrong"
[ "$wrong" -eq 0 ]
