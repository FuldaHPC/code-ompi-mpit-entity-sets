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
 * Coverage for the PML independent point-to-point events
 * ompi.pml_send_start, ompi.pml_recv_start, ompi.pml_send_complete and
 * ompi.pml_recv_complete.  A rank sends to itself over MPI_COMM_SELF
 * (non-blocking, then blocking) and the test checks that the envelope the
 * events report -- peer, tag, byte count -- is what the program used.  The
 * checks hold for the ob1 and ucx PMLs, including send_complete of a
 * non-blocking send.
 */

#include "opal_config.h"

#include <mpi.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define NEV 4
static const char *names[NEV] = {"ompi.pml_send_start", "ompi.pml_recv_start",
                                 "ompi.pml_send_complete", "ompi.pml_recv_complete"};
enum { SEND_START, RECV_START, SEND_COMPLETE, RECV_COMPLETE };

typedef struct {
    int fired;
    int64_t length;
    int32_t peer, tag, flags;
} seen_t;

static seen_t seen[NEV];
static int failures = 0;

static void expect(const char *what, int cond)
{
    printf("%s: %s\n", cond ? "PASS" : "FAIL", what);
    if (!cond) {
        ++failures;
    }
}

static void cb(MPI_T_event_instance ev, MPI_T_event_registration h __opal_attribute_unused__,
               MPI_T_cb_safety s __opal_attribute_unused__, void *user)
{
    int which = (int) (intptr_t) user;
    seen_t *e = &seen[which];
    /* start: request, parent, length, peer, peer_world, tag, flags
       complete: request, length, peer, peer_world, tag, flags */
    int il, ip, it, ifl;
    if (SEND_START == which || RECV_START == which) {
        il = 2; ip = 3; it = 5; ifl = 6;
    } else {
        il = 1; ip = 2; it = 4; ifl = 5;
    }
    ++e->fired;
    (void) MPI_T_event_read(ev, il, &e->length);
    (void) MPI_T_event_read(ev, ip, &e->peer);
    (void) MPI_T_event_read(ev, it, &e->tag);
    (void) MPI_T_event_read(ev, ifl, &e->flags);
}

static void reset(void)
{
    memset(seen, 0, sizeof(seen));
}

int main(int argc, char **argv)
{
    int provided, idx[NEV], i, in[4] = {1, 2, 3, 4}, out[4] = {0, 0, 0, 0};
    MPI_Comm self = MPI_COMM_SELF;
    MPI_T_event_registration reg[NEV];
    MPI_Request sreq, rreq;

    if (MPI_SUCCESS != MPI_Init(&argc, &argv)) {
        printf("SKIP: MPI_Init failed (no singleton support here)\n");
        return 77;
    }
    if (MPI_SUCCESS != MPI_T_init_thread(MPI_THREAD_SINGLE, &provided)) {
        printf("SKIP: MPI_T_init_thread failed\n");
        MPI_Finalize();
        return 77;
    }
    for (i = 0; i < NEV; ++i) {
        if (MPI_SUCCESS != MPI_T_event_get_index(names[i], &idx[i])) {
            printf("SKIP: %s not registered\n", names[i]);
            MPI_T_finalize();
            MPI_Finalize();
            return 77;
        }
        expect("register handle", MPI_SUCCESS == MPI_T_event_handle_alloc(idx[i], &self, MPI_INFO_NULL, &reg[i]));
        (void) MPI_T_event_register_callback(reg[i], MPI_T_CB_REQUIRE_NONE, MPI_INFO_NULL,
                                             (void *) (intptr_t) i, cb);
    }

    /* non-blocking pair */
    reset();
    MPI_Irecv(out, 4, MPI_INT, 0, 7, self, &rreq);
    MPI_Isend(in, 4, MPI_INT, 0, 7, self, &sreq);
    MPI_Wait(&sreq, MPI_STATUS_IGNORE);
    MPI_Wait(&rreq, MPI_STATUS_IGNORE);
    expect("data arrived", 0 == memcmp(in, out, sizeof(in)));
    expect("send_start once", 1 == seen[SEND_START].fired);
    expect("send_start envelope (peer 0, tag 7, 16 bytes)",
           0 == seen[SEND_START].peer && 7 == seen[SEND_START].tag && 16 == seen[SEND_START].length);
    expect("recv_start once", 1 == seen[RECV_START].fired);
    expect("recv_start envelope (peer 0, tag 7, capacity 16)",
           0 == seen[RECV_START].peer && 7 == seen[RECV_START].tag && 16 == seen[RECV_START].length);
    expect("recv_complete once", 1 == seen[RECV_COMPLETE].fired);
    expect("recv_complete envelope (source 0, tag 7, 16 bytes)",
           0 == seen[RECV_COMPLETE].peer && 7 == seen[RECV_COMPLETE].tag
               && 16 == seen[RECV_COMPLETE].length);
    expect("send_complete once for the non-blocking send", 1 == seen[SEND_COMPLETE].fired);
    expect("send_complete envelope (peer 0, tag 7, 16 bytes)",
           0 == seen[SEND_COMPLETE].peer && 7 == seen[SEND_COMPLETE].tag && 16 == seen[SEND_COMPLETE].length);

    /* large non-blocking pair: no receive is posted yet, so the send cannot complete inside MPI_Isend and its
       send_complete comes from the completion path later; the request-bound variable of the PML (if any) gives the
       size of the completed send */
    {
        enum { BIG = 1 << 20 };
        static char bigin[BIG], bigout[BIG];
        MPI_T_pvar_session ses = MPI_T_PVAR_SESSION_NULL;
        MPI_T_pvar_handle h = MPI_T_PVAR_HANDLE_NULL;
        int pidx = -1, cnt = 0, flag = 0;
        unsigned long long bytes = 0;

        reset();
        MPI_Isend(bigin, BIG, MPI_CHAR, 0, 11, self, &sreq);
        if (MPI_SUCCESS == MPI_T_pvar_session_create(&ses)
            && (MPI_SUCCESS == MPI_T_pvar_get_index("pml_ob1_request_bytes", MPI_T_PVAR_CLASS_SIZE, &pidx)
                || MPI_SUCCESS == MPI_T_pvar_get_index("pml_ucx_request_bytes", MPI_T_PVAR_CLASS_SIZE, &pidx))
            && MPI_SUCCESS == MPI_T_pvar_handle_alloc(ses, pidx, &sreq, &h, &cnt)) {
            expect("request-bound variable: one value", 1 == cnt);
        } else {
            pidx = -1;
        }
        MPI_Irecv(bigout, BIG, MPI_CHAR, 0, 11, self, &rreq);
        MPI_Wait(&rreq, MPI_STATUS_IGNORE);
        while (!flag) {
            MPI_Request_get_status(sreq, &flag, MPI_STATUS_IGNORE);   /* completes without freeing the request */
        }
        if (pidx >= 0) {
            expect("request-bound variable read", MPI_SUCCESS == MPI_T_pvar_read(ses, h, &bytes));
            expect("request-bound variable: size of the completed send", BIG == bytes);
            (void) MPI_T_pvar_handle_free(ses, &h);
        } else {
            printf("INFO: no request-bound variable of the PML for the large send\n");
        }
        MPI_Wait(&sreq, MPI_STATUS_IGNORE);
        if (MPI_T_PVAR_SESSION_NULL != ses) {
            (void) MPI_T_pvar_session_free(&ses);
        }
        expect("large: send_complete once", 1 == seen[SEND_COMPLETE].fired);
        expect("large: send_complete envelope (peer 0, tag 11, 1 MiB)",
               0 == seen[SEND_COMPLETE].peer && 11 == seen[SEND_COMPLETE].tag && BIG == seen[SEND_COMPLETE].length);
        expect("large: recv_complete once, 1 MiB", 1 == seen[RECV_COMPLETE].fired && BIG == seen[RECV_COMPLETE].length);
    }

    /* blocking pair, message smaller than the buffer, synchronous send flag */
    reset();
    MPI_Irecv(out, 4, MPI_INT, MPI_ANY_SOURCE, MPI_ANY_TAG, self, &rreq);
    MPI_Ssend(in, 2, MPI_INT, 0, 9, self);
    MPI_Wait(&rreq, MPI_STATUS_IGNORE);
    expect("any-source recv_start reports MPI_ANY_SOURCE", MPI_ANY_SOURCE == seen[RECV_START].peer);
    expect("blocking send_start flags: blocking + synchronous",
           (seen[SEND_START].flags & 0x08) && (seen[SEND_START].flags & 0x01));
    expect("recv_complete reports the real source and tag and 8 bytes",
           0 == seen[RECV_COMPLETE].peer && 9 == seen[RECV_COMPLETE].tag
               && 8 == seen[RECV_COMPLETE].length);
    expect("blocking send_complete fired", 1 == seen[SEND_COMPLETE].fired);

    /* persistent requests: one activation each, flagged persistent (0x10) */
    reset();
    {
        MPI_Request pr[2];
        MPI_Recv_init(out, 4, MPI_INT, 0, 11, self, &pr[0]);
        MPI_Send_init(in, 4, MPI_INT, 0, 11, self, &pr[1]);
        MPI_Startall(2, pr);
        MPI_Waitall(2, pr, MPI_STATUSES_IGNORE);
        expect("persistent: send_start and recv_start once each, flagged persistent",
               1 == seen[SEND_START].fired && 1 == seen[RECV_START].fired && (seen[SEND_START].flags & 0x10)
                   && (seen[RECV_START].flags & 0x10) && 11 == seen[SEND_START].tag && 11 == seen[RECV_START].tag);
        expect("persistent: recv_complete once with source 0, tag 11, 16 bytes",
               1 == seen[RECV_COMPLETE].fired && 0 == seen[RECV_COMPLETE].peer && 11 == seen[RECV_COMPLETE].tag
                   && 16 == seen[RECV_COMPLETE].length);
        expect("persistent: send_complete once", 1 == seen[SEND_COMPLETE].fired);
        MPI_Request_free(&pr[0]);
        MPI_Request_free(&pr[1]);
    }

    for (i = 0; i < NEV; ++i) {
        (void) MPI_T_event_handle_free(reg[i], NULL, NULL);
    }
    MPI_T_finalize();
    MPI_Finalize();

    printf("RESULT: %s (%d failures)\n", 0 == failures ? "PASS" : "FAIL", failures);
    return 0 == failures ? 0 : 1;
}
