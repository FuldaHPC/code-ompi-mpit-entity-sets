/*
 * Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */
/* lf_stress: concurrent raises while the registration set changes.
 * Threads 1..T-1 run Irecv/Isend/Waitall on their own communicator (raising events); thread 0 repeatedly
 * duplicates and frees a communicator, so that a tool registering on every new communicator (mpitlite)
 * allocates handles -- and the library rebuilds dispatch snapshots -- while the other threads raise.
 * usage: lf_stress <iterations per worker> <threads> <dup/free cycles>   (needs MPI_THREAD_MULTIPLE) */
#include <mpi.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
static int iters;
typedef struct { MPI_Comm comm; long done; } w_t;
static void *worker(void *p)
{
    w_t *w = p; char s[8] = {0}, r[8]; MPI_Request q[2];
    for (int i = 0; i < iters; ++i) {
        MPI_Irecv(r, 8, MPI_CHAR, 0, 1, w->comm, &q[0]);
        MPI_Isend(s, 8, MPI_CHAR, 0, 1, w->comm, &q[1]);
        MPI_Waitall(2, q, MPI_STATUSES_IGNORE);
        w->done++;
    }
    return NULL;
}
int main(int argc, char **argv)
{
    int prov, nt, cycles;
    iters = argc > 1 ? atoi(argv[1]) : 100000;
    nt = argc > 2 ? atoi(argv[2]) : 8;
    cycles = argc > 3 ? atoi(argv[3]) : 2000;
    MPI_Init_thread(&argc, &argv, MPI_THREAD_MULTIPLE, &prov);
    if (prov < MPI_THREAD_MULTIPLE) { printf("LFSTRESS no MPI_THREAD_MULTIPLE\n"); MPI_Abort(MPI_COMM_WORLD, 1); }
    w_t w[64]; pthread_t th[64];
    for (int t = 1; t < nt; ++t) { MPI_Comm_dup(MPI_COMM_SELF, &w[t].comm); w[t].done = 0; pthread_create(&th[t], NULL, worker, &w[t]); }
    for (int c = 0; c < cycles; ++c) { MPI_Comm d; MPI_Comm_dup(MPI_COMM_SELF, &d); MPI_Comm_free(&d); }
    long total = 0;
    for (int t = 1; t < nt; ++t) { pthread_join(th[t], NULL); total += w[t].done; MPI_Comm_free(&w[t].comm); }
    printf("LFSTRESS threads=%d cycles=%d ops=%ld expected=%ld %s\n", nt, cycles, total, (long) (nt - 1) * iters,
           total == (long) (nt - 1) * iters ? "PASS" : "FAIL");
    MPI_Finalize();
    return 0;
}
