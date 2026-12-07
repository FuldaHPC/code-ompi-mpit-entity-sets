/* -*- Mode: C; c-basic-offset:4 ; indent-tabs-mode:nil -*- */
/*
 * Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
 * $COPYRIGHT$
 *
 * Additional copyrights may follow
 *
 * $HEADER$
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 *
 * Request lifetime test (the problem of the MPI Forum Tools WG "entities and sets" side document): a tool cannot bind
 * to a short-lived request after the call returned, so it learns of every request from ompi.mpi.request_created and
 * ompi.mpi.request_freeing.  A loop of non-blocking one-byte operations (MPI_Isend/MPI_Irecv pairs and, with at
 * least two processes, MPI_Ibcast) must produce exactly one created and one freeing event for each request, with the
 * same token, and the freeing event must come while the request still exists.  Persistent requests are covered by
 * a second loop.  The freeing event of a collective request must also carry the kind and the communicator (run
 * with --mca coll_adapt_priority 100 to cover coll/adapt).  Arguments: [iterations] (default 20000).
 */

#include "opal_config.h"

#include <mpi.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static long n_created = 0, n_freeing = 0, n_unmatched = 0, n_bad_kind = 0, n_coll_freeing = 0, n_coll_freeing_bad = 0;
/* request-bound PVAR (pml_ob1_request_bytes or pml_ucx_request_bytes): bound in the created handler, read in the
   freeing handler */
static MPI_T_pvar_session pv_session;
static int pv_index = -1;
static const char *pv_name = "";
static int check_values = 0;       /* only the one-byte point-to-point phases have a known value */
static long n_pv_read = 0, n_pv_wrong = 0, n_pv_fail = 0, n_pv_val[3] = {0, 0, 0}, n_pv_kind[2] = {0, 0}, n_pv_ok_kind[2] = {0, 0};
#define PVTAB 65536
static struct { uint64_t token; MPI_T_pvar_handle h; } pv[PVTAB];
#define TABLE 65536
static uint64_t live[TABLE];       /* tokens that were created and not yet freed */
static int32_t live_kind[TABLE];   /* kind of the created event of that token */
static int failures = 0;

static void expect(const char *what, int cond)
{
    printf("%s: %s\n", cond ? "PASS" : "FAIL", what);
    if (!cond) {
        ++failures;
    }
}

static size_t slot(uint64_t t) { return (size_t) ((t >> 4) * 11400714819323198485ull) % TABLE; }

static void cb(MPI_T_event_instance ev, MPI_T_event_registration h __opal_attribute_unused__,
               MPI_T_cb_safety s __opal_attribute_unused__, void *user)
{
    int created = (int) (intptr_t) user;
    uint64_t token = 0, comm = 0;
    int32_t kind = -2;
    size_t i;
    (void) MPI_T_event_read(ev, 0, &token);   /* request, comm, kind, flags */
    (void) MPI_T_event_read(ev, 1, &comm);
    (void) MPI_T_event_read(ev, 2, &kind);
    if (created) {
        ++n_created;
        if (kind < 0 || kind > 2) {
            ++n_bad_kind;
        }
        if (pv_index >= 0 && (0 == kind || 1 == kind)) {       /* bind in the created handler: the request exists now */
            MPI_Request rq = (MPI_Request) (uintptr_t) token;
            MPI_T_pvar_handle h;
            int cnt;
            size_t j = slot(token);
            if (MPI_SUCCESS == MPI_T_pvar_handle_alloc(pv_session, pv_index, &rq, &h, &cnt)) {
                while (pv[j].token > 1) {
                    j = (j + 1) % PVTAB;
                }
                pv[j].token = token;
                pv[j].h = h;
            } else {
                ++n_pv_fail;
            }
        }
        for (i = slot(token);; i = (i + 1) % TABLE) {
            if (0 == live[i] || 1 == live[i]) {
                live[i] = token;
                live_kind[i] = kind;
                break;
            }
        }
    } else {
        ++n_freeing;
        if (pv_index >= 0) {                                    /* read in the freeing handler: the request still exists */
            size_t j;
            for (j = slot(token); 0 != pv[j].token; j = (j + 1) % PVTAB) {
                if (pv[j].token == token) {
                    unsigned long long v = 0;
                    if (MPI_SUCCESS == MPI_T_pvar_read(pv_session, pv[j].h, &v)) {
                        ++n_pv_read;
                        ++n_pv_val[v > 1 ? 2 : v];
                        ++n_pv_kind[kind == 1];
                        if (!check_values) {
                            /* not checked */
                        } else if (1 != v) {
                            ++n_pv_wrong;
                        } else {
                            ++n_pv_ok_kind[kind == 1];
                        }
                    } else {
                        ++n_pv_fail;
                    }
                    (void) MPI_T_pvar_handle_free(pv_session, &pv[j].h);
                    pv[j].token = 1;
                    break;
                }
            }
        }
        for (i = slot(token); 0 != live[i]; i = (i + 1) % TABLE) {
            if (live[i] == token) {
                live[i] = 1;
                if (2 == live_kind[i]) {        /* collective: the owner knows kind and communicator */
                    ++n_coll_freeing;
                    if (2 != kind || 0 == comm) {
                        ++n_coll_freeing_bad;
                    }
                }
                return;
            }
        }
        ++n_unmatched;                      /* a freeing event without a created event of the same token */
    }
}

int main(int argc, char **argv)
{
    int provided, size, rank, i_cr, i_fr, iters = argc > 1 ? atoi(argv[1]) : 20000;
    MPI_T_event_registration r_cr, r_fr;
    char s = 1, r = 0;
    long nb_expected = 0, k, still_live = 0;

    MPI_Init(&argc, &argv);
    MPI_Comm_size(MPI_COMM_WORLD, &size);
    MPI_Comm_rank(MPI_COMM_WORLD, &rank);
    if (MPI_SUCCESS != MPI_T_init_thread(MPI_THREAD_SINGLE, &provided)
        || MPI_SUCCESS != MPI_T_event_get_index("ompi.mpi.request_created", &i_cr)
        || MPI_SUCCESS != MPI_T_event_get_index("ompi.mpi.request_freeing", &i_fr)) {
        printf("SKIP: request handle events not available\n");
        MPI_Finalize();
        return 77;
    }
    if (MPI_SUCCESS == MPI_T_pvar_session_create(&pv_session)) {
        int nm = 64, verb, vclass, bind, readonly, cont, atomic;
        char nbuf[64], dbuf[128];
        int dl = 128, num = 0;
        MPI_Datatype dt;
        MPI_T_enum en;
        if (MPI_SUCCESS == MPI_T_pvar_get_index(pv_name = "pml_ob1_request_bytes", MPI_T_PVAR_CLASS_SIZE, &pv_index)
            || MPI_SUCCESS == MPI_T_pvar_get_index(pv_name = "pml_ucx_request_bytes", MPI_T_PVAR_CLASS_SIZE, &pv_index)) {
            (void) MPI_T_pvar_get_info(pv_index, nbuf, &nm, &verb, &vclass, &dt, &en, dbuf, &dl, &bind, &readonly, &cont,
                                       &atomic);
            (void) num;
            if (MPI_T_BIND_MPI_REQUEST != bind) {
                pv_index = -1;
            }
        } else {
            pv_index = -1;
        }
    }
    /* not bound to an object: a tool cannot bind to a request that does not exist yet */
    expect("alloc handles", MPI_SUCCESS == MPI_T_event_handle_alloc(i_cr, NULL, MPI_INFO_NULL, &r_cr)
                                && MPI_SUCCESS == MPI_T_event_handle_alloc(i_fr, NULL, MPI_INFO_NULL, &r_fr));
    (void) MPI_T_event_register_callback(r_cr, MPI_T_CB_REQUIRE_NONE, MPI_INFO_NULL, (void *) 1, cb);
    (void) MPI_T_event_register_callback(r_fr, MPI_T_CB_REQUIRE_NONE, MPI_INFO_NULL, (void *) 0, cb);

    check_values = 1;
    /* self messages: Isend + Irecv + Waitall on MPI_COMM_SELF, no partner needed */
    for (k = 0; k < iters; ++k) {
        MPI_Request rq[2];
        MPI_Irecv(&r, 1, MPI_CHAR, 0, 5, MPI_COMM_SELF, &rq[0]);
        MPI_Isend(&s, 1, MPI_CHAR, 0, 5, MPI_COMM_SELF, &rq[1]);
        MPI_Waitall(2, rq, MPI_STATUSES_IGNORE);
    }
    nb_expected += 2L * iters;
    /* A one-byte MPI_Isend usually completes inline and returns the shared pre-completed ("dummy") request: it has no
       created and no freeing event. Every other request has exactly one of each; the receives always do. */
    expect("p2p loop: created and freeing events match, at least one request per iteration (the receive)",
           n_created == n_freeing && n_created >= iters && n_created <= nb_expected);
    printf("INFO: p2p loop: %ld of %ld requests were real, %ld were dummy requests without events\n", n_created, nb_expected,
           nb_expected - n_created);

    /* persistent requests: created once, freeing once, restarted many times */
    {
        MPI_Request pr[2];
        long c0 = n_created, f0 = n_freeing;
        MPI_Recv_init(&r, 1, MPI_CHAR, 0, 6, MPI_COMM_SELF, &pr[0]);
        MPI_Send_init(&s, 1, MPI_CHAR, 0, 6, MPI_COMM_SELF, &pr[1]);
        for (k = 0; k < 1000; ++k) {
            MPI_Startall(2, pr);
            MPI_Waitall(2, pr, MPI_STATUSES_IGNORE);
        }
        expect("persistent: created once per request, not per start", n_created - c0 == 2 && n_freeing == f0);
        MPI_Request_free(&pr[0]);
        MPI_Request_free(&pr[1]);
        expect("persistent: freeing once per request", n_freeing - f0 == 2);
    }

    check_values = 0;
    if (size >= 2) {                                           /* non-blocking collectives */
        long c0 = n_created, f0 = n_freeing;
        int buf = rank;
        for (k = 0; k < 1000; ++k) {
            MPI_Request rq;
            MPI_Ibcast(&buf, 1, MPI_INT, 0, MPI_COMM_WORLD, &rq);
            MPI_Wait(&rq, MPI_STATUS_IGNORE);
        }
        expect("Ibcast loop: created and freeing events match (at least one request per call)",
               n_created - c0 >= 1000 && n_created - c0 == n_freeing - f0);
        c0 = n_created;
        f0 = n_freeing;
        for (k = 0; k < 1000; ++k) {
            MPI_Request rq;
            int out = 0;
            MPI_Ireduce(&buf, &out, 1, MPI_INT, MPI_SUM, 0, MPI_COMM_WORLD, &rq);
            MPI_Wait(&rq, MPI_STATUS_IGNORE);
        }
        expect("Ireduce loop: created and freeing events match (at least one request per call)",
               n_created - c0 >= 1000 && n_created - c0 == n_freeing - f0);
        printf("INFO: %ld freeing events of collective requests\n", n_coll_freeing);
        expect("freeing event of a collective request carries kind collective and the communicator",
               n_coll_freeing >= 2000 && 0 == n_coll_freeing_bad);
    }

    for (k = 0; k < TABLE; ++k) {
        if (live[k] > 1) {
            ++still_live;
        }
    }
    expect("every freeing event matches a created event of the same token", 0 == n_unmatched);
    expect("every created request was freed", 0 == still_live);
    if (pv_index >= 0) {
        printf("INFO: request-bound PVAR %s: %ld reads in freeing handlers, %ld wrong, %ld failed\n",
               pv_name, n_pv_read, n_pv_wrong, n_pv_fail);
        printf("INFO: values: 0 bytes %ld, 1 byte %ld, more %ld; sends read %ld (1 byte: %ld), receives read %ld (1 byte: %ld)\n",
               n_pv_val[0], n_pv_val[1], n_pv_val[2], n_pv_kind[0], n_pv_ok_kind[0], n_pv_kind[1], n_pv_ok_kind[1]);
        expect("request-bound PVAR: bound in the created handler, read in the freeing handler, value = 1 byte",
               n_pv_read > 0 && 0 == n_pv_wrong && 0 == n_pv_fail);
    } else {
        printf("INFO: no request-bound PVAR of the PML available: PVAR part skipped\n");
    }
    expect("kinds are send, receive or collective", 0 == n_bad_kind);
    printf("INFO: rank %d: %ld created, %ld freeing\n", rank, n_created, n_freeing);

    (void) MPI_T_event_handle_free(r_cr, NULL, NULL);
    (void) MPI_T_event_handle_free(r_fr, NULL, NULL);
    MPI_T_finalize();
    MPI_Finalize();
    printf("RESULT: %s (%d failures)\n", 0 == failures ? "PASS" : "FAIL", failures);
    return 0 == failures ? 0 : 1;
}
