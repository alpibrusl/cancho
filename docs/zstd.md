# `std.zstd`: Zstandard

> **Status: built.** One Zstandard frame (RFC 8878), read from memory and written to it. Moved from cancho-tools' `archive`; checked against
> libzstd 1.6.0; 80 mutants, all killed.

## 1. Why it is in `std`

cancho-tools wrote a zstd for `.tar.zst` (`tools/archive/zstd.cho`, its `docs/archive.md` §18). The second asker is
[cancho-parquet](https://github.com/alpibrusl/cancho-parquet): zstd is one of the codecs Parquet files are written with, and it refuses those files today. Two askers,
as `docs/standard-library.md` asks, and the way `std.flate` came (`docs/flate.md` §1). That the interface is enough for the second was tried before the move: a copy of cancho-parquet
with ten lines more read files PyArrow (levels 1, 3 and 19), DuckDB and Spark wrote with zstd; the four of them that had an uncompressed twin gave the same rows.

## 2. What it has

| function | does |
|---|---|
| `looks_like(src)` | whether `src` begins with the four bytes of a frame |
| `decompress(heap, src, limit)` | the one frame that is all of `src`; answers `(content, status)`, and never more than `limit` bytes of content |
| `compress(heap, data)` | `data` as one frame, with its size and the XXH64 checksum; the same input gives the same bytes |

Statuses (nothing here traps on any input; the numbers are `flate.gunzip`'s where the fault is the same): 0 whole, 1 invalid, 2 the input ended, 3 the content
would pass `limit`, 10 not a zstd frame, 11 it needs a dictionary, 13 the checksum is not the content's, 15 bytes after the frame. With any status but 0 the content is what
was made before the fault, and is not to be used.

**Read:** every kind of block, of literals, of sequence table and of repeat offset. **Not read:** dictionaries (11), more than one frame (15), and a stream in pieces: the input and the
content are both held.

**Written:** the small subset. Blocks of 128 KiB, each a run, raw, or compressed with raw literals and the tables the format predefines; a greedy matcher of one candidate in a window
of 8 MiB. No Huffman literals and no levels.

## 3. Measured

macOS on Apple silicon, the LLVM backend, best of five, the time to read standard input taken off; gzip is `std.flate`, libzstd is 1.6.0 at level 3.

| 33.6 MB of | `compress` | gzip writes | size | gzip's | libzstd's | `decompress` | gzip reads | libzstd reads |
|---|---|---|---|---|---|---|---|---|
| words | 51 MB/s | 41 MB/s | 50 % | 33 % | 31 % | 274 MB/s | 227 MB/s | 1,628 MB/s |
| JSON records | 93 MB/s | 104 MB/s | 28 % | 15 % | 15 % | 430 MB/s | 308 MB/s | 2,416 MB/s |
| cancho source (4.8 MB) | 69 MB/s | 75 MB/s | 34 % | 21 % | 20 % | 328 MB/s | 256 MB/s | 2,077 MB/s |

So a program that chooses what to write should choose `flate.gzip` for size; `compress` is for a reader that asks for zstd. The reader is the part with two askers.

## 4. How it is checked

- **`tests/commands/zstd.sh`**, in the gate: 1,069 frames (`tests/vectors/zstd/frames.txt`) and what each must answer. 67 are libzstd's, at six levels and in frames of eight small blocks, where trees and
  tables are kept from one block to the next; the others are built by hand: 160 of repeat offsets, whose content a model of ten lines gave, and frames wrong in one way. Then ten frames
  cut at every length, with the block's header saying the shorter length, and with every byte changed to five others.
- **`tests/lex/zstd_test.cho`**, in the gate: what `compress` writes, read again, at the sizes where a header grows, across blocks and past the window.
- **`scripts/zstd_mutants.sh`**: 80 mutants, all killed by these two. Seven survived a first run and got a case each.
- **By hand, not in the gate:** libzstd read 3,000 frames `compress` wrote, and `decompress` 3,000 of libzstd's. The 11,004 frames that cancho-tools' tests make have the same answer and content
  from this module as from `archive`. 60,000 frames with one bit changed: no trap, and the same content wherever both libraries read one (26,640). A content of 4 GiB and 5 bytes goes there and back. The native backend gives
  the same answers to the frames.

**Where it and libzstd differ:** libzstd reads some blocks whose four literal streams do not end where the last literal does (373 of those 60,000); RFC 8878 §4.2.2 calls that corrupted, and it is
refused here. libzstd refuses four streams for fewer than six literals, which are read here.

## 5. What the move changed

Three faults of the code as it was in cancho-tools, which has them until it uses this module:

- `compress` gave the size of a content of 4 GiB or more in four bytes, so the frame was wrong. It takes eight there.
- `decompress` passed over bytes after a block that says it has no sequences. They are refused.
- `decompress` let a block hold more than the frame's window, up to 128 KiB. It is refused, as RFC 8878 §3.1.1.2.4 asks.

## 6. What is next

1. A release of the compiler with this module; then cancho-parquet reads zstd, and cancho-tools imports `std.zstd` and deletes its copy. Each is a change in its own repository.
2. Huffman literals in `compress`, if a program asks to write zstd for its size.
