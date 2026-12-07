/*
 * Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */
/* sendcache: does the cost of the events of a send depend on how many distinct peers the sender addresses?
 * Per iteration, rank 0 posts K = size-1 non-blocking 8-byte sends, cycling over the first P peers (dst = 1 + k % P),
 * and waits for them; the receivers have posted the matching receives before a barrier. Only rank 0's send loop is
 * measured: time, and with perf_event_open (own process, user space) cycles, instructions, L1d read misses, and
 * last-level-cache misses, per send. Linux only.
 * usage: sendcache <iterations> <P>      (warm-up: iterations / 10) */
#define _GNU_SOURCE
#include <linux/perf_event.h>
#include <mpi.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#define NC 4
static int fds[NC];
static const char *cname[NC] = {"cycles", "instructions", "l1d_miss", "llc_miss"};

static int open_counter(uint32_t type, uint64_t config, int group)
{
    struct perf_event_attr a;
    memset(&a, 0, sizeof(a));
    a.size = sizeof(a);
    a.type = type;
    a.config = config;
    a.disabled = group < 0;
    a.exclude_kernel = 1;
    a.exclude_hv = 1;
    a.read_format = PERF_FORMAT_GROUP;
    return (int) syscall(SYS_perf_event_open, &a, 0, -1, group, 0);
}

static double now(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double) t.tv_sec + 1e-9 * (double) t.tv_nsec;
}

int main(int argc, char **argv)
{
    int rank, size, iters = argc > 1 ? atoi(argv[1]) : 20000, P = argc > 2 ? atoi(argv[2]) : 1;
    MPI_Init(&argc, &argv);
    MPI_Comm_rank(MPI_COMM_WORLD, &rank);
    MPI_Comm_size(MPI_COMM_WORLD, &size);
    int K = size - 1, warm = iters / 10, have_perf = 0;
    if (P < 1) P = 1;
    if (P > K) P = K;
    if (0 == rank) {
        fds[0] = open_counter(PERF_TYPE_HARDWARE, PERF_COUNT_HW_CPU_CYCLES, -1);
        fds[1] = open_counter(PERF_TYPE_HARDWARE, PERF_COUNT_HW_INSTRUCTIONS, fds[0]);
        fds[2] = open_counter(PERF_TYPE_HW_CACHE, PERF_COUNT_HW_CACHE_L1D | (PERF_COUNT_HW_CACHE_OP_READ << 8)
                                                  | (PERF_COUNT_HW_CACHE_RESULT_MISS << 16), fds[0]);
        fds[3] = open_counter(PERF_TYPE_HARDWARE, PERF_COUNT_HW_CACHE_MISSES, fds[0]);
        have_perf = fds[0] >= 0 && fds[1] >= 0 && fds[2] >= 0 && fds[3] >= 0;
        if (!have_perf) fprintf(stderr, "sendcache: perf_event_open failed (%d %d %d %d)\n", fds[0], fds[1], fds[2], fds[3]);
    }
    /* receives per rank: rank r in 1..P gets the sends with k % P == r - 1 */
    int nr = 0;
    if (rank >= 1 && rank <= P) nr = K / P + ((rank - 1) < K % P ? 1 : 0);
    char *sb = calloc(8, 1), *rb = calloc((size_t) 8 * (size_t) (nr > 0 ? nr : 1), 1);
    MPI_Request *sq = malloc(sizeof(MPI_Request) * (size_t) K), *rq = malloc(sizeof(MPI_Request) * (size_t) (nr > 0 ? nr : 1));
    double tsend = 0;
    for (int i = -warm; i < iters; ++i) {
        for (int j = 0; j < nr; ++j) MPI_Irecv(rb + 8 * j, 8, MPI_CHAR, 0, 3, MPI_COMM_WORLD, &rq[j]);
        MPI_Barrier(MPI_COMM_WORLD);
        if (0 == rank) {
            if (have_perf && 0 == i) { ioctl(fds[0], PERF_EVENT_IOC_RESET, PERF_IOC_FLAG_GROUP); }
            if (have_perf && i >= 0) ioctl(fds[0], PERF_EVENT_IOC_ENABLE, PERF_IOC_FLAG_GROUP);
            double a = now();
            for (int k = 0; k < K; ++k) MPI_Isend(sb, 8, MPI_CHAR, 1 + k % P, 3, MPI_COMM_WORLD, &sq[k]);
            double b = now();
            if (have_perf && i >= 0) ioctl(fds[0], PERF_EVENT_IOC_DISABLE, PERF_IOC_FLAG_GROUP);
            MPI_Waitall(K, sq, MPI_STATUSES_IGNORE);
            if (i >= 0) tsend += b - a;
        }
        if (nr) MPI_Waitall(nr, rq, MPI_STATUSES_IGNORE);
    }
    if (0 == rank) {
        double nsend = (double) iters * K;
        printf("SENDCACHE ranks=%d peers=%d sends=%d iters=%d ns_per_send=%.1f", size, P, K, iters, 1e9 * tsend / nsend);
        if (have_perf) {
            uint64_t v[1 + NC];
            if (read(fds[0], v, sizeof(v)) == (ssize_t) sizeof(v) && v[0] == NC) {
                for (int c = 0; c < NC; ++c) printf(" %s_per_send=%.2f", cname[c], (double) v[1 + c] / nsend);
            }
        }
        printf("\n");
    }
    free(sb); free(rb); free(sq); free(rq);
    MPI_Finalize();
    return 0;
}
