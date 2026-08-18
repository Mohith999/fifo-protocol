/* ============================================================================
 * fifo_model.c
 * Independent C reference model of the async FIFO's functional behavior
 * (a plain circular queue, DEPTH=256, DATA_WIDTH=32) — deliberately written
 * as a *separate* implementation from the Verilog RTL, not derived from it.
 *
 * Generates a randomized but VALID sequence of write/read operations
 * (never writes when full, never reads when empty — same rules the DUT
 * itself enforces), and emits two files:
 *   stimulus.txt  - one line per operation: "W <hex8 data>" or "R"
 *   expected.txt  - one hex8 value per line, in the order reads should
 *                   return them (i.e. the golden/expected output stream)
 *
 * The Verilog testbench (tb_fifo_cmodel.v) replays stimulus.txt against
 * the actual DUT and diffs its read outputs against expected.txt — so the
 * check is between two INDEPENDENTLY WRITTEN implementations (C queue vs
 * Verilog RTL), not the RTL checking itself.
 * ============================================================================ */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

#define DEPTH        256
#define NUM_OPS      2000     /* total write+read operations to generate */
#define SEED         42

int main(void) {
    uint32_t queue[DEPTH];
    int head = 0, count = 0;   /* head index, current occupancy */
    uint32_t next_data = 0xA000;

    FILE *stim = fopen("stimulus.txt", "w");
    FILE *exp  = fopen("expected.txt", "w");
    if (!stim || !exp) {
        fprintf(stderr, "ERROR: could not open output files\n");
        return 1;
    }

    srand(SEED);

    int writes_issued = 0, reads_issued = 0;

    for (int op = 0; op < NUM_OPS; op++) {
        int can_write = (count < DEPTH);
        int can_read  = (count > 0);

        /* Bias slightly toward writing early (fill-ish) and reading once
         * there's data, but keep genuine randomness so both full and
         * empty boundaries get exercised over the run. */
        int do_write;
        if (!can_write)      do_write = 0;
        else if (!can_read)  do_write = 1;
        else                 do_write = (rand() % 100) < 55; /* 55% write bias */

        if (do_write) {
            uint32_t data = next_data++;
            queue[(head + count) % DEPTH] = data;
            count++;
            fprintf(stim, "W %08X\n", data);
            writes_issued++;
        } else {
            uint32_t data = queue[head];
            head = (head + 1) % DEPTH;
            count--;
            fprintf(stim, "R\n");
            fprintf(exp, "%08X\n", data);
            reads_issued++;
        }
    }

    /* Drain whatever's left so every write has a matching expected read
     * (keeps the two files consistent for a clean final compare). */
    while (count > 0) {
        uint32_t data = queue[head];
        head = (head + 1) % DEPTH;
        count--;
        fprintf(stim, "R\n");
        fprintf(exp, "%08X\n", data);
        reads_issued++;
    }

    fclose(stim);
    fclose(exp);

    printf("C golden model: generated %d writes, %d reads (%d total ops)\n",
           writes_issued, reads_issued, writes_issued + reads_issued);
    printf("  -> stimulus.txt, expected.txt written\n");
    return 0;
}
