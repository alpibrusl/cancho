/* `docs/mlkem-audit.md` section 3: does any branch or memory index of `std.mlkem` depend on a secret?
 *
 * The ctgrind method, as tests/ct/ctgrind.c: what is secret is marked undefined for Valgrind's Memcheck, which
 * reports every conditional jump, and every load or store whose address, depends on an undefined value.
 *
 * This file is the machine of tests/native/ct_mlkem.cho, whose `main` the script renames: `ct_word(i)` answers
 * word `i` of the secret, undefined; `ct_pub(v)` answers `v`, defined (a key made from a secret seed is public);
 * `ct_mark(k)` begins section `k`, and at its end the reports made inside it are counted; `ct_out` takes the
 * answer. `scripts/mlkem_ctgrind.sh` builds it, runs it and reads the log.
 *
 * Run without Valgrind, it answers section 6's question instead: is anything left in the memory an operation
 * used? A region's memory is a chunk of 64 KiB that the runtime takes from `malloc` once and keeps for the next
 * region, so what is left in a chunk stays in the process. The script links this file with `--wrap=malloc`; the
 * first chunk asked for is the program's own region (it holds the key and the answers, which are the caller's to
 * keep or not), every later one is an operation's, and at the end of a section those are read. One section a run,
 * so that the first chunk is the program's.
 *
 *     mlkem_ct SECTIONS [RUN]      SECTIONS as ct_mlkem.cho's word -1; RUN picks the secret (default 3)
 */
#include <stdio.h>
#include <stdlib.h>
#include <valgrind/memcheck.h>

long cancho_main(void);

static long sections, run = 3, section, errors_at, hash = 1469598103934665603L;
static unsigned long state;

/* The chunks the runtime took, in the order it asked. */
#define CHUNKS 16
#define CHUNK 65536
static unsigned char *chunks[CHUNKS];
static int taken;

void *__real_malloc(size_t);

void *__wrap_malloc(size_t size) {
    unsigned char *p = __real_malloc(size);
    if (size == CHUNK && taken < CHUNKS) chunks[taken++] = p;
    return p;
}

long ct_word(long i) {
    if (i == -1) return sections;
    /* splitmix64 of the run and the index: any bytes will do, they are marked undefined. */
    unsigned long z = (unsigned long)run * 0x9e3779b97f4a7c15UL + (unsigned long)i * 0xbf58476d1ce4e5b9UL + 1;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    volatile long v = (long)(z ^ (z >> 31));
    VALGRIND_MAKE_MEM_UNDEFINED(&v, sizeof v);
    return v;
}

long ct_pub(long v) {
    volatile long w = v;
    VALGRIND_MAKE_MEM_DEFINED(&w, sizeof w);
    return w;
}

long ct_mark(long k) {
    long now = (long)VALGRIND_COUNT_ERRORS;
    if (section != 0) {
        if (RUNNING_ON_VALGRIND) {
            fprintf(stderr, "section %ld: %ld reports\n", section, now - errors_at);
        } else {
            long left = 0;
            for (int c = 1; c < taken; c++)
                for (int j = 0; j < CHUNK; j++) left += chunks[c][j] != 0;
            fprintf(stderr, "section %ld: %ld bytes left in %d chunk(s) of an operation\n", section, left, taken - 1);
        }
        VALGRIND_PRINTF("END OF SECTION %ld\n", section);
    }
    if (k != 0) VALGRIND_PRINTF("SECTION %ld\n", k);
    section = k;
    errors_at = now;
    return 0;
}

long ct_out(long v) {
    volatile long w = v;
    VALGRIND_MAKE_MEM_DEFINED(&w, sizeof w);
    hash = (hash ^ w) * 1099511628211L;
    state++;
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    sections = strtol(argv[1], 0, 0);
    if (argc > 2) run = strtol(argv[2], 0, 0);
    long status = cancho_main();
    printf("status %ld, %lu words out, hash %016lx\n", status, state, (unsigned long)hash);
    return 0;
}
