/*
 * Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */
/* evcost: time per non-blocking point-to-point exchange on a private communicator, 1..T threads.
 * Each thread posts Irecv + Isend (8 B) to itself on its own duplicate of MPI_COMM_SELF and waits.
 * With the tool in "nop" mode the difference to "none", divided by the events per operation that the tool
 * reports, is the library's delivery cost per event; with several threads it shows contention in the
 * event engine.   usage: evcost <iterations> <threads>        (one MPI process is enough) */
#include <mpi.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

static int iters;
static pthread_barrier_t bar;
static double tmin[64], tmax[64];

typedef struct { int id; MPI_Comm comm; } targ_t;

static void *loop(void *p)
{
    targ_t *a = p;
    char sb[8] = {0}, rb[8];
    MPI_Request rq[2];
    for (int w = 0; w < 1000; ++w) {             /* warm-up */
        MPI_Irecv(rb, 8, MPI_CHAR, 0, 1, a->comm, &rq[0]);
        MPI_Isend(sb, 8, MPI_CHAR, 0, 1, a->comm, &rq[1]);
        MPI_Waitall(2, rq, MPI_STATUSES_IGNORE);
    }
    pthread_barrier_wait(&bar);
    double t0 = MPI_Wtime();
    for (int i = 0; i < iters; ++i) {
        MPI_Irecv(rb, 8, MPI_CHAR, 0, 1, a->comm, &rq[0]);
        MPI_Isend(sb, 8, MPI_CHAR, 0, 1, a->comm, &rq[1]);
        MPI_Waitall(2, rq, MPI_STATUSES_IGNORE);
    }
    double t1 = MPI_Wtime();
    tmin[a->id] = t0; tmax[a->id] = t1;
    return NULL;
}

int main(int argc, char **argv)
{
    int provided, nt;
    iters = argc > 1 ? atoi(argv[1]) : 200000;
    nt = argc > 2 ? atoi(argv[2]) : 1;
    if (nt < 1 || nt > 64) return 1;
    MPI_Init_thread(&argc, &argv, nt > 1 ? MPI_THREAD_MULTIPLE : MPI_THREAD_SINGLE, &provided);
    if (nt > 1 && provided < MPI_THREAD_MULTIPLE) { fprintf(stderr, "no MPI_THREAD_MULTIPLE\n"); MPI_Abort(MPI_COMM_WORLD, 1); }
    targ_t a[64];
    pthread_t th[64];
    pthread_barrier_init(&bar, NULL, (unsigned) nt);
    for (int t = 0; t < nt; ++t) { a[t].id = t; MPI_Comm_dup(MPI_COMM_SELF, &a[t].comm); }
    for (int t = 1; t < nt; ++t) pthread_create(&th[t], NULL, loop, &a[t]);
    loop(&a[0]);
    for (int t = 1; t < nt; ++t) pthread_join(th[t], NULL);
    double lo = tmin[0], hi = tmax[0];
    for (int t = 1; t < nt; ++t) { if (tmin[t] < lo) lo = tmin[t]; if (tmax[t] > hi) hi = tmax[t]; }
    /* throughput view: ns per operation per thread, and aggregate operations per second */
    printf("EVCOST threads=%d iters=%d ns_per_op=%.1f mops=%.3f\n", nt, iters,
           (hi - lo) * 1e9 / iters, (double) nt * iters / (hi - lo) / 1e6);
    for (int t = 0; t < nt; ++t) MPI_Comm_free(&a[t].comm);
    MPI_Finalize();
    return 0;
}
