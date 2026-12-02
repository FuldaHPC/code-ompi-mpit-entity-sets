/*
 * Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */
/* overlap: attribution check for the minimal tool (mode attr).
 *   overlap alone     K x { Iallreduce(n); Wait }
 *   overlap mixed     K x { Iallreduce(n) A; Iallreduce(n) B; Allreduce(n); Sendrecv ring; Wait A, B }
 * Expected: the attributed bytes per Iallreduce are identical in both runs (the tool prints them per function). */
#include <mpi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv)
{
    int r, p, K = 1000, n = 1024, mixed = argc > 1 && !strcmp(argv[1], "mixed");
    MPI_Init(&argc, &argv);
    MPI_Comm_rank(MPI_COMM_WORLD, &r);
    MPI_Comm_size(MPI_COMM_WORLD, &p);
    double *a = calloc(n, 8), *b = calloc(n, 8), *c = calloc(n, 8), *d = calloc(n, 8), *e = calloc(n, 8), *f = calloc(n, 8);
    char sb[64] = {0}, rb[64];
    for (int k = 0; k < K; ++k) {
        MPI_Request q[2];
        MPI_Iallreduce(a, b, n, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD, &q[0]);
        if (mixed) {
            MPI_Iallreduce(c, d, n, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD, &q[1]);
            MPI_Allreduce(e, f, n, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD);
            MPI_Sendrecv(sb, 64, MPI_CHAR, (r + 1) % p, 7, rb, 64, MPI_CHAR, (r + p - 1) % p, 7, MPI_COMM_WORLD,
                         MPI_STATUS_IGNORE);
            MPI_Waitall(2, q, MPI_STATUSES_IGNORE);
        } else {
            MPI_Wait(&q[0], MPI_STATUS_IGNORE);
        }
    }
    if (0 == r) printf("OVERLAP mode=%s K=%d n=%d ranks=%d\n", mixed ? "mixed" : "alone", K, n, p);
    MPI_Finalize();
    return 0;
}
