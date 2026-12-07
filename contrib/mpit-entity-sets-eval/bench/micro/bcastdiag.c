/*
 * Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */
/* bcastdiag: separates the duration of a broadcast from the arrival skew that the preceding barrier leaves.
 * Like osu_bcast, every iteration is MPI_Barrier followed by a timed MPI_Bcast. All ranks must run on one node, so
 * that CLOCK_MONOTONIC is a common time base. Rank 0 is the root and reports, averaged over the iterations:
 *   osu_avg / osu_max  each rank's own Bcast time, averaged over iterations, then averaged / maximized over ranks
 *                      (what osu_bcast reports)
 *   root_call          time the root spends in MPI_Bcast
 *   span               from the root entering MPI_Bcast to the last rank leaving it (the true broadcast duration)
 *   root_lag           how much later the root enters MPI_Bcast than the earliest rank (skew left by the barrier)
 *   enter_spread       latest minus earliest entry into MPI_Bcast
 *   barrier            mean time of a rank in the barrier
 * usage: bcastdiag <iterations> <bytes>        (warm-up: iterations / 10) */
#include <mpi.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static double now(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double) t.tv_sec + 1e-9 * (double) t.tv_nsec;
}

int main(int argc, char **argv)
{
    int rank, size, iters = argc > 1 ? atoi(argv[1]) : 20000, n = argc > 2 ? atoi(argv[2]) : 8;
    MPI_Init(&argc, &argv);
    MPI_Comm_rank(MPI_COMM_WORLD, &rank);
    MPI_Comm_size(MPI_COMM_WORLD, &size);
    int warm = iters / 10;
    char *buf = calloc((size_t) (n > 0 ? n : 1), 1);
    double *t0 = malloc(sizeof(double) * (size_t) iters), *t1 = malloc(sizeof(double) * (size_t) iters);
    double *mx1 = malloc(sizeof(double) * (size_t) iters), *mn0 = malloc(sizeof(double) * (size_t) iters),
           *mx0 = malloc(sizeof(double) * (size_t) iters);
    double own = 0, bar = 0;
    for (int i = -warm; i < iters; ++i) {
        double b0 = now();
        MPI_Barrier(MPI_COMM_WORLD);
        double a = now();
        MPI_Bcast(buf, n, MPI_CHAR, 0, MPI_COMM_WORLD);
        double b = now();
        if (i >= 0) {
            t0[i] = a;
            t1[i] = b;
            own += b - a;
            bar += a - b0;
        }
    }
    own /= iters;
    bar /= iters;
    double own_sum = 0, own_max = 0, bar_sum = 0;
    MPI_Reduce(&own, &own_sum, 1, MPI_DOUBLE, MPI_SUM, 0, MPI_COMM_WORLD);
    MPI_Reduce(&own, &own_max, 1, MPI_DOUBLE, MPI_MAX, 0, MPI_COMM_WORLD);
    MPI_Reduce(&bar, &bar_sum, 1, MPI_DOUBLE, MPI_SUM, 0, MPI_COMM_WORLD);
    MPI_Reduce(t1, mx1, iters, MPI_DOUBLE, MPI_MAX, 0, MPI_COMM_WORLD);
    MPI_Reduce(t0, mn0, iters, MPI_DOUBLE, MPI_MIN, 0, MPI_COMM_WORLD);
    MPI_Reduce(t0, mx0, iters, MPI_DOUBLE, MPI_MAX, 0, MPI_COMM_WORLD);
    if (0 == rank) {
        double span = 0, lag = 0, spread = 0;
        for (int i = 0; i < iters; ++i) {
            span += mx1[i] - t0[i];
            lag += t0[i] - mn0[i];
            spread += mx0[i] - mn0[i];
        }
        printf("BCASTDIAG ranks=%d bytes=%d iters=%d osu_avg_us=%.3f osu_max_us=%.3f root_call_us=%.3f span_us=%.3f "
               "root_lag_us=%.3f enter_spread_us=%.3f barrier_us=%.3f\n",
               size, n, iters, 1e6 * own_sum / size, 1e6 * own_max, 1e6 * own, 1e6 * span / iters,
               1e6 * lag / iters, 1e6 * spread / iters, 1e6 * bar_sum / size);
    }
    free(buf); free(t0); free(t1); free(mx1); free(mn0); free(mx0);
    MPI_Finalize();
    return 0;
}
