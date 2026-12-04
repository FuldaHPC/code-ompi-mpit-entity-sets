/*
 * Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */
/* overlap: attribution check for the minimal tool (mode attr).
 *   overlap alone [op]     K x { Iop(n); Wait }
 *   overlap mixed [op]     K x { Iop(n) A; Iop(n) B; blocking op(n); Sendrecv ring; Wait A, B }
 *   op: iallreduce (default; libnbc), ibcast or ireduce (with --mca coll_adapt_priority 100: adapt)
 * Expected: the attributed bytes per non-blocking call are identical in both runs (the tool prints them per
 * function), and bytes sent equal bytes received over all ranks. */
#include <mpi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv)
{
    int r, p, K = 1000, n = 1024, mixed = argc > 1 && !strcmp(argv[1], "mixed");
    const char *op = argc > 2 ? argv[2] : "iallreduce";
    MPI_Init(&argc, &argv);
    MPI_Comm_rank(MPI_COMM_WORLD, &r);
    MPI_Comm_size(MPI_COMM_WORLD, &p);
    double *a = calloc(n, 8), *b = calloc(n, 8), *c = calloc(n, 8), *d = calloc(n, 8), *e = calloc(n, 8), *f = calloc(n, 8);
    char sb[64] = {0}, rb[64];
    for (int k = 0; k < K; ++k) {
        MPI_Request q[2];
        if (!strcmp(op, "ibcast")) {
            MPI_Ibcast(a, n, MPI_DOUBLE, 0, MPI_COMM_WORLD, &q[0]);
        } else if (!strcmp(op, "ireduce")) {
            MPI_Ireduce(a, b, n, MPI_DOUBLE, MPI_SUM, 0, MPI_COMM_WORLD, &q[0]);
        } else {
            MPI_Iallreduce(a, b, n, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD, &q[0]);
        }
        if (mixed) {
            if (!strcmp(op, "ibcast")) {
                MPI_Ibcast(c, n, MPI_DOUBLE, 0, MPI_COMM_WORLD, &q[1]);
                MPI_Bcast(e, n, MPI_DOUBLE, 0, MPI_COMM_WORLD);
            } else if (!strcmp(op, "ireduce")) {
                MPI_Ireduce(c, d, n, MPI_DOUBLE, MPI_SUM, 0, MPI_COMM_WORLD, &q[1]);
                MPI_Reduce(e, f, n, MPI_DOUBLE, MPI_SUM, 0, MPI_COMM_WORLD);
            } else {
                MPI_Iallreduce(c, d, n, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD, &q[1]);
                MPI_Allreduce(e, f, n, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD);
            }
            MPI_Sendrecv(sb, 64, MPI_CHAR, (r + 1) % p, 7, rb, 64, MPI_CHAR, (r + p - 1) % p, 7, MPI_COMM_WORLD,
                         MPI_STATUS_IGNORE);
            MPI_Waitall(2, q, MPI_STATUSES_IGNORE);
        } else {
            MPI_Wait(&q[0], MPI_STATUS_IGNORE);
        }
    }
    if (0 == r) printf("OVERLAP mode=%s op=%s K=%d n=%d ranks=%d\n", mixed ? "mixed" : "alone", op, K, n, p);
    MPI_Finalize();
    return 0;
}
