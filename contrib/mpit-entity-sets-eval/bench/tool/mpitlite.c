/*
 * Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */
/*
 * mpitlite: minimal PMPI + MPI_T tool for measuring the cost of observation.
 *
 * Injected with LD_PRELOAD=libmpitlite.so. Configuration by environment:
 *   MPITL_MODE  = off | pmpi | nop | attr | pull      (default pmpi)
 *     off   wrappers forward to PMPI, nothing else
 *     pmpi  two time-stamp-counter reads per call, per-function count/cycles/bytes in memory (mpiP-like)
 *     nop   pmpi + MPI_T event registration of MPITL_SETS; callbacks only count the event and return
 *     attr  pmpi + MPI_T with attribution: internal messages of blocking collectives (thread context) and of
 *           non-blocking collectives (parent token), received bytes of internal receives (token -> parent),
 *           completion time of non-blocking collectives (REQUEST_COMPLETED), algorithm (COLL_ALGORITHM_SELECTED)
 *     pull  pmpi + request-bound performance variables: handle allocated in REQUEST_CREATED, read and freed in
 *           REQUEST_FREEING (ob1 point-to-point requests, libnbc collective requests); no other events
 *   MPITL_SETS  = comma list of p2p,request,handle,coll,match   or "all" (default all)
 *   MPITL_QUIET = 1 suppresses the summary on rank 0
 *   MPITL_INIT_BARRIER = 1 adds an MPI_Barrier at the end of MPI_Init (diagnosis: start-up skew, as Score-P's
 *                 clock synchronization at initialization)
 *   MPITL_RESERVE_MB = n allocates n MiB when the library is loaded, before main, and keeps it (diagnosis:
 *                 Score-P reserves SCOREP_TOTAL_MEMORY at start-up); MPITL_RESERVE_TOUCH = 1 also writes it
 *   MPITL_DELAY_NS = n busy-waits n ns at the entry of every wrapped call (diagnosis: does a small per-call cost,
 *                 like that of Score-P's wrappers, change the timing of collectives on a full node?)
 *   MPITL_SLEEP_BEFORE_MS / MPITL_SLEEP_AFTER_MS = n  sleep n ms before / after PMPI_Init (diagnosis: Score-P's
 *                 initialization takes time before and after the library's own initialization)
 *   MPITL_INIT_ACTION = dup | pingpong | alltoall   communication right after MPI_Init (diagnosis: what Score-P
 *                 does during its initialization): dup = MPI_Comm_dup of MPI_COMM_WORLD plus a barrier on it,
 *                 pingpong = rank 0 exchanges 10 ping-pongs with every other rank (clock synchronization),
 *                 alltoall = one 1-byte MPI_Alltoall on MPI_COMM_WORLD
 *
 * At MPI_Finalize rank 0 prints one summary line per item (sums over all ranks), used for validation and
 * for events-per-operation numbers. No file output, no background thread.
 */
#define _GNU_SOURCE
#include <mpi.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <x86intrin.h>

/* ------------------------------------------------------------------ configuration */
enum { M_OFF, M_PMPI, M_NOP, M_ATTR, M_PULL };
enum { S_P2P = 1, S_REQ = 2, S_HANDLE = 4, S_COLL = 8, S_MATCH = 16 };
static int mode = M_PMPI;
static unsigned sets = S_P2P | S_REQ | S_HANDLE | S_COLL | S_MATCH;
static int rank_ = -1;
static long delay_ns_ = 0;

static void read_config(void)
{
    const char *m = getenv("MPITL_MODE"), *s = getenv("MPITL_SETS");
    if (getenv("MPITL_DELAY_NS")) delay_ns_ = atol(getenv("MPITL_DELAY_NS"));
    if (m) {
        mode = !strcmp(m, "off") ? M_OFF : !strcmp(m, "nop") ? M_NOP : !strcmp(m, "attr") ? M_ATTR : !strcmp(m, "pull") ? M_PULL : M_PMPI;
    }
    if (s && strcmp(s, "all")) {
        sets = 0;
        if (strstr(s, "p2p")) sets |= S_P2P;
        if (strstr(s, "request")) sets |= S_REQ;
        if (strstr(s, "handle")) sets |= S_HANDLE;
        if (strstr(s, "coll")) sets |= S_COLL;
        if (strstr(s, "match")) sets |= S_MATCH;
    }
}

/* ------------------------------------------------------------------ PMPI profile */
#define FUNCS(X) X(Send) X(Recv) X(Isend) X(Irecv) X(Sendrecv) X(Wait) X(Waitall) X(Waitany) X(Test) X(Testall) \
    X(Barrier) X(Bcast) X(Reduce) X(Allreduce) X(Alltoall) X(Alltoallv) X(Allgather) X(Allgatherv) X(Gather)   \
    X(Scatter) X(Reduce_scatter_block) X(Ibarrier) X(Ibcast) X(Iallreduce) X(Ialltoall) X(Iallgather) X(Ireduce)
#define ENUM_F(n) F_##n,
#define NAME_F(n) #n,
enum { FUNCS(ENUM_F) F_N };
static const char *fname[F_N] = {FUNCS(NAME_F)};

typedef struct { uint64_t n, cyc, bytes; } prof_t;
static prof_t prof[F_N];

static inline uint64_t tsc(void) { return __rdtsc(); }
static inline uint64_t tsize(MPI_Datatype t, int count)
{
    int s = 0;
    PMPI_Type_size(t, &s);
    return (uint64_t) s * (uint64_t) (count < 0 ? 0 : count);
}

/* ------------------------------------------------------------------ attribution data */
typedef struct {
    uint64_t token;          /* request handle of a non-blocking collective, 0: free slot */
    int func;
    uint64_t t0;             /* tsc at the call */
    uint64_t done;           /* tsc of REQUEST_COMPLETED if it came before the call returned, else 0 */
    uint64_t msgs_out, bytes_out, msgs_in, bytes_in;
    int alg_events;
#ifdef MPITL_DEBUG
    int origin;              /* context of REQUEST_CREATED: 1 nbc call, 2 blocking call, 3 none, 4 nbc with token */
    int cfunc;               /* function in progress at REQUEST_CREATED */
    int ncompl;              /* REQUEST_COMPLETED seen */
#endif
} nbc_t;

typedef struct { uint64_t msgs_out, bytes_out, msgs_in, bytes_in, alg_events, completed, completion_cyc; } agg_t;
static agg_t agg[F_N];       /* attributed internal traffic per MPI function */

typedef struct { uint64_t msgs_out, bytes_out, msgs_in, bytes_in; int alg_events; int func; } call_t;
static __thread call_t *cur_call;          /* blocking collective in progress on this thread */
static __thread nbc_t *cur_nbc;            /* non-blocking collective call in progress on this thread */

#define NBC_SLOTS 4096
#define RMAP_SLOTS 16384
static nbc_t nbc_tab[NBC_SLOTS];
static struct { uint64_t token, parent; } rmap[RMAP_SLOTS];   /* internal receive token -> parent */
static atomic_flag lock = ATOMIC_FLAG_INIT;
static inline void lk(void) { while (atomic_flag_test_and_set_explicit(&lock, memory_order_acquire)) { } }
static inline void ulk(void) { atomic_flag_clear_explicit(&lock, memory_order_release); }
static inline unsigned hsh(uint64_t t, unsigned n) { return (unsigned) ((t >> 4) * 0x9E3779B97F4A7C15ull >> 40) & (n - 1); }

static nbc_t *nbc_find(uint64_t tok, int create)
{
    unsigned h = hsh(tok, NBC_SLOTS);
    for (unsigned i = 0; i < NBC_SLOTS; ++i, h = (h + 1) & (NBC_SLOTS - 1)) {
        if (nbc_tab[h].token == tok) return &nbc_tab[h];
        if (0 == nbc_tab[h].token) {
            if (!create) return NULL;
            memset(&nbc_tab[h], 0, sizeof(nbc_tab[h]));
            nbc_tab[h].token = tok;
            nbc_tab[h].func = -1;
            return &nbc_tab[h];
        }
    }
    return NULL;
}
static void nbc_remove(nbc_t *e)
{   /* backward-shift deletion for linear probing */
    unsigned i = (unsigned) (e - nbc_tab), j = i;
    e->token = 0;
    for (;;) {
        j = (j + 1) & (NBC_SLOTS - 1);
        if (0 == nbc_tab[j].token) return;
        unsigned k = hsh(nbc_tab[j].token, NBC_SLOTS);
        if ((j > i && (k <= i || k > j)) || (j < i && (k <= i && k > j))) {
            nbc_tab[i] = nbc_tab[j];
            nbc_tab[j].token = 0;
            i = j;
        }
    }
}
static void rmap_put(uint64_t tok, uint64_t parent)
{
    unsigned h = hsh(tok, RMAP_SLOTS);
    for (unsigned i = 0; i < 64; ++i, h = (h + 1) & (RMAP_SLOTS - 1)) {
        if (0 == rmap[h].token || rmap[h].token == tok) { rmap[h].token = tok; rmap[h].parent = parent; return; }
    }
}
static uint64_t rmap_take(uint64_t tok)
{
    unsigned h = hsh(tok, RMAP_SLOTS);
    for (unsigned i = 0; i < 64; ++i, h = (h + 1) & (RMAP_SLOTS - 1)) {
        if (rmap[h].token == tok) { rmap[h].token = 0; return rmap[h].parent; }
    }
    return 0;
}
#ifdef MPITL_DEBUG
static int dbg_lines_;
#define DBG(...) do { if (dbg_lines_ < 40) { ++dbg_lines_; fprintf(stderr, "MPITL_DBG r%d ", rank_); \
                                                 fprintf(stderr, __VA_ARGS__); } } while (0)
static const char *fname_(int f) { return f >= 0 && f < F_N ? fname[f] : "-"; }
static void dbg_entry(const char *what, const nbc_t *e)
{
    DBG("%s tok=%llx func=%s origin=%d cfunc=%s ncompl=%d out=%llu in=%llu alg=%d\n", what,
        (unsigned long long) e->token, fname_(e->func), e->origin, fname_(e->cfunc), e->ncompl,
        (unsigned long long) e->msgs_out, (unsigned long long) e->msgs_in, e->alg_events);
}
#endif
static void nbc_finish(nbc_t *e, uint64_t now)
{
#ifdef MPITL_DEBUG
    if ((F_Ibcast == e->func || F_Ireduce == e->func || F_Bcast == e->func || F_Reduce == e->func)
        && 1 != e->alg_events) {
        dbg_entry("finish-alg!=1", e);
    }
#endif
    if (e->func >= 0) {
        agg_t *a = &agg[e->func];
        a->msgs_out += e->msgs_out; a->bytes_out += e->bytes_out;
        a->msgs_in += e->msgs_in; a->bytes_in += e->bytes_in;
        a->alg_events += (uint64_t) e->alg_events;
        a->completed++; a->completion_cyc += now - e->t0;
    }
    nbc_remove(e);
}

/* ------------------------------------------------------------------ MPI_T events */
enum { E_SEND_START, E_RECV_START, E_SEND_COMPLETE, E_RECV_COMPLETE, E_REQ_ACT, E_REQ_COMPL, E_REQ_CANC,
       E_REQ_CREATED, E_REQ_FREEING, E_ALG, E_OB1_ACT, E_OB1_MATCH, E_OB1_TRANSFER, E_COMM_CREATED, E_N };
static const struct { const char *name; unsigned set; int bound; } evdef[E_N] = {
    [E_SEND_START] = {"ompi.pml_send_start", S_P2P, 1},
    [E_RECV_START] = {"ompi.pml_recv_start", S_P2P, 1},
    [E_SEND_COMPLETE] = {"ompi.pml_send_complete", S_P2P, 1},
    [E_RECV_COMPLETE] = {"ompi.pml_recv_complete", S_P2P, 1},
    [E_REQ_ACT] = {"ompi.mpi.request_activated", S_REQ, 1},
    [E_REQ_COMPL] = {"ompi.mpi.request_completed", S_REQ, 1},
    [E_REQ_CANC] = {"ompi.mpi.request_cancelled", S_REQ, 1},
    [E_REQ_CREATED] = {"ompi.mpi.request_created", S_HANDLE, 0},
    [E_REQ_FREEING] = {"ompi.mpi.request_freeing", S_HANDLE, 0},
    [E_ALG] = {"ompi.coll_algorithm_selected", S_COLL, 1},
    [E_OB1_ACT] = {"ompi.pml_ob1_request_activate", S_MATCH, 1},
    [E_OB1_MATCH] = {"ompi.pml_ob1_posted_match", S_MATCH, 1},
    [E_OB1_TRANSFER] = {"ompi.pml_ob1_transfer", S_MATCH, 1},
    [E_COMM_CREATED] = {"ompi.mpi.communicator_created", 0, 0},
};
static int evidx[E_N];
static uint64_t evcount[E_N];
static int registrations;

typedef struct { uint64_t request, parent; int64_t length; int32_t peer, peer_world, tag, flags; } start_ev_t;
typedef struct { uint64_t request; int64_t length; int32_t peer, peer_world, tag, flags; } compl_ev_t;
typedef struct { uint64_t request, comm; int32_t kind, flags; } req_ev_t;
typedef struct { uint64_t request; int64_t msg_size; uint64_t parent_comm;
                 int32_t operation, algorithm, component, comm_size, root, level; } alg_ev_t;

static void cb_count(MPI_T_event_instance ev, MPI_T_event_registration reg, MPI_T_cb_safety s, void *u)
{
    (void) ev; (void) reg; (void) s;
    evcount[(intptr_t) u]++;
}

static void cb_start(MPI_T_event_instance ev, MPI_T_event_registration reg, MPI_T_cb_safety s, void *u)
{
    (void) reg; (void) s;
    int k = (int) (intptr_t) u;
    evcount[k]++;
    start_ev_t p;
    MPI_T_event_copy(ev, &p);
    if (p.parent) {                                    /* message of a non-blocking collective */
        lk();
        nbc_t *e = nbc_find(p.parent, 0);
        /* the token of the current call is known from REQUEST_CREATED; only without the HANDLE set the first
           unknown parent seen inside the call is taken as its token (wrong if a callback of an older request
           posts a message during the call, as adapt does) */
        if (!e && cur_nbc && (cur_nbc->token == p.parent || (0 == cur_nbc->token && !(sets & S_HANDLE)))) {
            cur_nbc->token = p.parent;
            e = cur_nbc;
        }
        if (e) {
            if (E_SEND_START == k) { e->msgs_out++; e->bytes_out += (uint64_t) p.length; }
            else rmap_put(p.request, p.parent);
        }
        ulk();
    } else if (p.tag < 0 && cur_call && E_SEND_START == k) { /* internal message of a blocking collective */
        cur_call->msgs_out++;
        cur_call->bytes_out += (uint64_t) p.length;
    }
}

static void cb_complete(MPI_T_event_instance ev, MPI_T_event_registration reg, MPI_T_cb_safety s, void *u)
{
    (void) reg; (void) s;
    int k = (int) (intptr_t) u;
    evcount[k]++;
    if (E_RECV_COMPLETE != k) return;
    compl_ev_t p;
    MPI_T_event_copy(ev, &p);
    if (p.tag >= 0) return;
    lk();
    uint64_t parent = p.request ? rmap_take(p.request) : 0;
    nbc_t *e = parent ? nbc_find(parent, 0) : NULL;
    if (!e && parent && cur_nbc && cur_nbc->token == parent) e = cur_nbc;
    if (e) { e->msgs_in++; e->bytes_in += (uint64_t) p.length; }
    ulk();
    if (!parent && cur_call) { cur_call->msgs_in++; cur_call->bytes_in += (uint64_t) p.length; }
}

static void cb_request(MPI_T_event_instance ev, MPI_T_event_registration reg, MPI_T_cb_safety s, void *u)
{
    (void) reg; (void) s;
    int k = (int) (intptr_t) u;
    evcount[k]++;
    req_ev_t p;
    MPI_T_event_copy(ev, &p);
    if (2 != p.kind) return;                           /* collective requests only */
    lk();
    if (E_REQ_CREATED == k) {
#ifdef MPITL_DEBUG
        nbc_t *old_ = nbc_find(p.request, 0);
        if (old_) dbg_entry("created-on-live-entry", old_);
#endif
        nbc_t *e = nbc_find(p.request, 1);             /* known before its first message */
#ifdef MPITL_DEBUG
        if (e) {
            e->origin = cur_nbc ? (cur_nbc->token ? 4 : 1) : cur_call ? 2 : 3;
            e->cfunc = cur_nbc ? cur_nbc->func : cur_call ? cur_call->func : -1;
            if (3 == e->origin || 4 == e->origin) dbg_entry("created-orphan", e);
        }
#endif
        if (cur_nbc && 0 == cur_nbc->token) {
            cur_nbc->token = p.request;                /* the request of the non-blocking call in progress */
        } else if (e && cur_call && !cur_nbc) {
            e->func = cur_call->func;                  /* internal request of a blocking collective (adapt) */
            e->t0 = tsc();
        }
    } else if (E_REQ_COMPL == k) {
        nbc_t *e = nbc_find(p.request, 0);
#ifdef MPITL_DEBUG
        if (e && e->ncompl++) dbg_entry("completed-twice", e);
#endif
        if (e && e->func >= 0) nbc_finish(e, tsc());
        else if (e) e->done = tsc();                                        /* completed inside the call */
        else if (cur_nbc && cur_nbc->token == p.request) cur_nbc->done = tsc();
    } else if (E_REQ_FREEING == k) {
        nbc_t *e = nbc_find(p.request, 0);
        if (e) nbc_finish(e, tsc());                   /* no completion event registered */
    }
    ulk();
}

static void cb_alg(MPI_T_event_instance ev, MPI_T_event_registration reg, MPI_T_cb_safety s, void *u)
{
    (void) reg; (void) s;
    evcount[(intptr_t) u]++;
    alg_ev_t p;
    MPI_T_event_copy(ev, &p);
    if (p.request) {
        lk();
        nbc_t *e = nbc_find(p.request, 0);
#ifdef MPITL_DEBUG
        if (e && cur_call && !cur_nbc && e->func != cur_call->func) dbg_entry("alg-in-blocking-call-of-other", e);
        if (!e && !cur_nbc && !cur_call) DBG("alg-unattributed tok=%llx\n", (unsigned long long) p.request);
#endif
        if (!e && cur_nbc && (cur_nbc->token == p.request || (0 == cur_nbc->token && !(sets & S_HANDLE)))) e = cur_nbc;
        if (e) e->alg_events++;
        else if (cur_call && !cur_nbc) cur_call->alg_events++;
        ulk();
    } else if (cur_call) {
        cur_call->alg_events++;
    }
}

/* ------------------------------------------------------------------ pull: request-bound performance variables */
/* Mode pull: the pattern of the working group (Listing 1 of the paper). REQUEST_CREATED allocates a handle of the
   request-bound variable of the request's kind (ob1: pml_ob1_request_bytes; libnbc: coll_libnbc_request_bytes, one
   value per peer), REQUEST_FREEING reads it and frees the handle. No other event is registered. */
static MPI_T_pvar_session pull_sess;
static int pull_idx_p2p = -1, pull_idx_coll = -1;
#define PULL_SLOTS 65536
#define PULL_MAXCOUNT 4096
typedef struct { uint64_t token; MPI_T_pvar_handle h; int count; } pull_t;
static pull_t pull_tab[PULL_SLOTS];
static uint64_t pull_stat[5];               /* binds, bind failures, reads, read failures, bytes read */
static unsigned long long pull_buf[PULL_MAXCOUNT];

static pull_t *pull_find(uint64_t tok, int create)
{
    unsigned h = hsh(tok, PULL_SLOTS);
    for (unsigned i = 0; i < PULL_SLOTS; ++i, h = (h + 1) & (PULL_SLOTS - 1)) {
        if (pull_tab[h].token == tok) return &pull_tab[h];
        if (0 == pull_tab[h].token) {
            if (!create) return NULL;
            pull_tab[h].token = tok;
            return &pull_tab[h];
        }
    }
    return NULL;
}
static void pull_remove(pull_t *e)
{   /* backward-shift deletion for linear probing, as nbc_remove */
    unsigned i = (unsigned) (e - pull_tab), j = i;
    e->token = 0;
    for (;;) {
        j = (j + 1) & (PULL_SLOTS - 1);
        if (0 == pull_tab[j].token) return;
        unsigned k = hsh(pull_tab[j].token, PULL_SLOTS);
        if ((j > i && (k <= i || k > j)) || (j < i && (k <= i && k > j))) {
            pull_tab[i] = pull_tab[j];
            pull_tab[j].token = 0;
            i = j;
        }
    }
}
static void pull_release(pull_t *e)
{
    int n = e->count;
    if (n > 0 && n <= PULL_MAXCOUNT && MPI_SUCCESS == MPI_T_pvar_read(pull_sess, e->h, pull_buf)) {
        pull_stat[2]++;
        for (int i = 0; i < n; ++i) pull_stat[4] += pull_buf[i];
    } else {
        pull_stat[3]++;
    }
    MPI_T_pvar_handle_free(pull_sess, &e->h);
    pull_remove(e);
}
static void cb_pull(MPI_T_event_instance ev, MPI_T_event_registration reg, MPI_T_cb_safety s, void *u)
{
    (void) reg; (void) s;
    int k = (int) (intptr_t) u;
    evcount[k]++;
    req_ev_t p;
    MPI_T_event_copy(ev, &p);
    lk();
    if (E_REQ_CREATED == k) {
        int idx = (0 == p.kind || 1 == p.kind) ? pull_idx_p2p : 2 == p.kind ? pull_idx_coll : -1;
        if (idx >= 0) {
            pull_t *old = pull_find(p.request, 0);
            if (old) pull_release(old);                /* token reused without a freeing event */
            MPI_Request rq = (MPI_Request) (uintptr_t) p.request;
            MPI_T_pvar_handle h;
            int cnt = 0;
            if (MPI_SUCCESS == MPI_T_pvar_handle_alloc(pull_sess, idx, &rq, &h, &cnt)) {
                pull_t *e = pull_find(p.request, 1);
                if (e) { e->h = h; e->count = cnt; pull_stat[0]++; }
                else { MPI_T_pvar_handle_free(pull_sess, &h); pull_stat[1]++; }
            } else {
                pull_stat[1]++;
            }
        }
    } else {
        pull_t *e = pull_find(p.request, 0);
        if (e) pull_release(e);
    }
    ulk();
}

static MPI_T_event_cb_function callback_for(int k)
{
    if (M_NOP == mode) return cb_count;
    if (M_PULL == mode) return (E_REQ_CREATED == k || E_REQ_FREEING == k) ? cb_pull : cb_count;
    switch (k) {
    case E_SEND_START: case E_RECV_START: return cb_start;
    case E_SEND_COMPLETE: case E_RECV_COMPLETE: return cb_complete;
    case E_REQ_ACT: case E_REQ_COMPL: case E_REQ_CANC: case E_REQ_CREATED: case E_REQ_FREEING: return cb_request;
    case E_ALG: return cb_alg;
    default: return cb_count;
    }
}

static void register_one(int k, MPI_Comm *comm)
{
    MPI_T_event_registration r;
    if (evidx[k] < 0) return;
    if (MPI_SUCCESS == MPI_T_event_handle_alloc(evidx[k], comm, MPI_INFO_NULL, &r)
        && MPI_SUCCESS == MPI_T_event_register_callback(r, MPI_T_CB_REQUIRE_NONE, MPI_INFO_NULL,
                                                        (void *) (intptr_t) k, callback_for(k))) {
        registrations++;
    }
}
static void register_comm(MPI_Comm c)
{
    for (int k = 0; k < E_N; ++k) {
        if (evdef[k].bound && (sets & evdef[k].set)) register_one(k, &c);
    }
}
static void cb_comm_created(MPI_T_event_instance ev, MPI_T_event_registration reg, MPI_T_cb_safety s, void *u)
{
    (void) reg; (void) s; (void) u;
    uint64_t h = 0;
    evcount[E_COMM_CREATED]++;
    MPI_T_event_read(ev, 1, &h);                       /* elements: context id (i32), handle (u64) */
    if (h) register_comm((MPI_Comm) (uintptr_t) h);
}

static void mpit_setup_before(int level)
{
    int provided;
    for (int k = 0; k < E_N; ++k) evidx[k] = -1;
    if (mode < M_NOP) return;
    if (MPI_SUCCESS != MPI_T_init_thread(level, &provided)) { mode = M_PMPI; return; }
    for (int k = 0; k < E_N; ++k) {
        if (MPI_SUCCESS != MPI_T_event_get_index(evdef[k].name, &evidx[k])) evidx[k] = -1;
    }
}
static void mpit_setup_after(void)
{
    if (mode < M_NOP) return;
    if (M_PULL == mode) {                              /* only the two unbound handle events */
        if (MPI_SUCCESS == MPI_T_pvar_session_create(&pull_sess)) {
            if (MPI_SUCCESS != MPI_T_pvar_get_index("pml_ob1_request_bytes", MPI_T_PVAR_CLASS_SIZE, &pull_idx_p2p))
                pull_idx_p2p = -1;
            if (MPI_SUCCESS != MPI_T_pvar_get_index("coll_libnbc_request_bytes", MPI_T_PVAR_CLASS_COUNTER,
                                                    &pull_idx_coll))
                pull_idx_coll = -1;
        }
        register_one(E_REQ_CREATED, NULL);
        register_one(E_REQ_FREEING, NULL);
        return;
    }
    if (evidx[E_COMM_CREATED] >= 0) {
        MPI_T_event_registration r;
        if (MPI_SUCCESS == MPI_T_event_handle_alloc(evidx[E_COMM_CREATED], NULL, MPI_INFO_NULL, &r)) {
            MPI_T_event_register_callback(r, MPI_T_CB_REQUIRE_NONE, MPI_INFO_NULL, NULL, cb_comm_created);
            registrations++;
        }
    }
    for (int k = 0; k < E_N; ++k) {
        if (!evdef[k].bound && evdef[k].set && (sets & evdef[k].set)) register_one(k, NULL);
    }
    register_comm(MPI_COMM_WORLD);
    register_comm(MPI_COMM_SELF);
}

/* ------------------------------------------------------------------ wrapper helpers */
static inline void delay_(void)
{
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    do { clock_gettime(CLOCK_MONOTONIC, &b); }
    while ((b.tv_sec - a.tv_sec) * 1000000000L + (b.tv_nsec - a.tv_nsec) < delay_ns_);
}
#define ENTER() if (delay_ns_) delay_(); uint64_t t0_ = mode ? tsc() : 0
#define LEAVE(f, b) do { if (mode) { prof[f].n++; prof[f].cyc += tsc() - t0_; prof[f].bytes += (b); } } while (0)
#define COLL_BEGIN(f) call_t cc_ = {0}; call_t *saved_ = cur_call; if (M_ATTR == mode) { cc_.func = f; cur_call = &cc_; }
#define COLL_END(f) do { if (M_ATTR == mode) { cur_call = saved_; agg_t *a_ = &agg[f]; a_->msgs_out += cc_.msgs_out; \
    a_->bytes_out += cc_.bytes_out; a_->msgs_in += cc_.msgs_in; a_->bytes_in += cc_.bytes_in; \
    a_->alg_events += (uint64_t) cc_.alg_events; a_->completed++; } } while (0)
#ifdef MPITL_DEBUG
#define NBC_END_DBG(e, f) do { if ((e) && ((e)->func >= 0 || 1 != (e)->origin)) dbg_entry("nbc-end-unexpected", (e)); } while (0)
#else
#define NBC_END_DBG(e, f) do { } while (0)
#endif
#define NBC_BEGIN(f) nbc_t nb_ = {0}; if (M_ATTR == mode) { nb_.func = f; nb_.t0 = tsc(); cur_nbc = &nb_; }
#define NBC_END(f, req) do { if (M_ATTR == mode) { cur_nbc = NULL; lk(); \
    nbc_t *e_ = nbc_find((uint64_t) (uintptr_t) *(req), 1); \
    NBC_END_DBG(e_, f); \
    if (e_) { e_->func = f; e_->t0 = nb_.t0; e_->msgs_out += nb_.msgs_out; e_->bytes_out += nb_.bytes_out; \
              e_->msgs_in += nb_.msgs_in; e_->bytes_in += nb_.bytes_in; e_->alg_events += nb_.alg_events; \
              if (nb_.done && !e_->done) e_->done = nb_.done; \
              if (e_->done) nbc_finish(e_, e_->done); } \
    ulk(); } } while (0)

/* ------------------------------------------------------------------ init / finalize */
static void *reserve_ = NULL;
static MPI_Comm init_dup_ = MPI_COMM_NULL;
static void sleep_ms_(const char *var)
{
    const char *v = getenv(var);
    if (v && atol(v) > 0) { struct timespec t = { atol(v) / 1000, (atol(v) % 1000) * 1000000L }; nanosleep(&t, NULL); }
}
static void init_action(void)
{
    const char *a = getenv("MPITL_INIT_ACTION");
    if (!a) return;
    int n, r;
    PMPI_Comm_size(MPI_COMM_WORLD, &n);
    PMPI_Comm_rank(MPI_COMM_WORLD, &r);
    if (!strcmp(a, "dup")) {
        PMPI_Comm_dup(MPI_COMM_WORLD, &init_dup_);
        PMPI_Barrier(init_dup_);
    } else if (!strcmp(a, "pingpong")) {
        double t = 0;
        for (int p = 1; p < n; ++p)
            for (int i = 0; i < 10; ++i) {
                if (r == 0) {
                    PMPI_Send(&t, 1, MPI_DOUBLE, p, 4711, MPI_COMM_WORLD);
                    PMPI_Recv(&t, 1, MPI_DOUBLE, p, 4711, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
                } else if (r == p) {
                    PMPI_Recv(&t, 1, MPI_DOUBLE, 0, 4711, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
                    PMPI_Send(&t, 1, MPI_DOUBLE, 0, 4711, MPI_COMM_WORLD);
                }
            }
        PMPI_Barrier(MPI_COMM_WORLD);
    } else if (!strcmp(a, "alltoall")) {
        char *sb = calloc(n, 1), *rb = calloc(n, 1);
        PMPI_Alltoall(sb, 1, MPI_CHAR, rb, 1, MPI_CHAR, MPI_COMM_WORLD);
        free(sb); free(rb);
    }
}
__attribute__((constructor)) static void mpitl_reserve(void)
{
    const char *r = getenv("MPITL_RESERVE_MB");
    if (!r || atol(r) <= 0) return;
    size_t n = (size_t)atol(r) << 20;
    reserve_ = malloc(n);
    if (reserve_ && getenv("MPITL_RESERVE_TOUCH")) memset(reserve_, 0, n);
}

int MPI_Init(int *argc, char ***argv)
{
    read_config();
    mpit_setup_before(MPI_THREAD_SINGLE);
    sleep_ms_("MPITL_SLEEP_BEFORE_MS");
    int rc = PMPI_Init(argc, argv);
    sleep_ms_("MPITL_SLEEP_AFTER_MS");
    PMPI_Comm_rank(MPI_COMM_WORLD, &rank_);
    mpit_setup_after();
    if (getenv("MPITL_INIT_BARRIER")) PMPI_Barrier(MPI_COMM_WORLD);
    init_action();
    return rc;
}
int MPI_Init_thread(int *argc, char ***argv, int required, int *provided)
{
    read_config();
    mpit_setup_before(required);
    sleep_ms_("MPITL_SLEEP_BEFORE_MS");
    int rc = PMPI_Init_thread(argc, argv, required, provided);
    sleep_ms_("MPITL_SLEEP_AFTER_MS");
    PMPI_Comm_rank(MPI_COMM_WORLD, &rank_);
    mpit_setup_after();
    if (getenv("MPITL_INIT_BARRIER")) PMPI_Barrier(MPI_COMM_WORLD);
    init_action();
    return rc;
}

int MPI_Finalize(void)
{
    if (mode && !getenv("MPITL_QUIET")) {
        uint64_t loc[F_N * 3 + E_N + F_N * 7 + 1 + 5], sum[sizeof(loc) / sizeof(loc[0])];
        int n = 0;
        for (int f = 0; f < F_N; ++f) { loc[n++] = prof[f].n; loc[n++] = prof[f].cyc; loc[n++] = prof[f].bytes; }
        for (int k = 0; k < E_N; ++k) loc[n++] = evcount[k];
        for (int f = 0; f < F_N; ++f) {
            loc[n++] = agg[f].msgs_out; loc[n++] = agg[f].bytes_out; loc[n++] = agg[f].msgs_in;
            loc[n++] = agg[f].bytes_in; loc[n++] = agg[f].alg_events; loc[n++] = agg[f].completed;
            loc[n++] = agg[f].completion_cyc;
        }
        for (int i = 0; i < 5; ++i) loc[n++] = pull_stat[i];
        loc[n++] = (uint64_t) registrations;
        PMPI_Reduce(loc, sum, n, MPI_UINT64_T, MPI_SUM, 0, MPI_COMM_WORLD);
        if (0 == rank_) {
            static const char *mn[] = {"off", "pmpi", "nop", "attr", "pull"};
            int i = 0, size;
            PMPI_Comm_size(MPI_COMM_WORLD, &size);
            printf("MPITL mode=%s sets=0x%x ranks=%d registrations=%llu\n", mn[mode], sets, size,
                   (unsigned long long) sum[n - 1]);
            for (int f = 0; f < F_N; ++f, i += 3) {
                if (sum[i]) printf("MPITL call %s n=%llu bytes=%llu\n", fname[f], (unsigned long long) sum[i],
                                   (unsigned long long) sum[i + 2]);
            }
            for (int k = 0; k < E_N; ++k, ++i) {
                if (sum[i]) printf("MPITL event %s n=%llu\n", evdef[k].name, (unsigned long long) sum[i]);
            }
            for (int f = 0; f < F_N; ++f, i += 7) {
                if (sum[i] || sum[i + 2] || sum[i + 4])
                    printf("MPITL attr %s calls=%llu msgs_out=%llu bytes_out=%llu msgs_in=%llu bytes_in=%llu alg=%llu\n",
                           fname[f], (unsigned long long) sum[i + 5], (unsigned long long) sum[i],
                           (unsigned long long) sum[i + 1], (unsigned long long) sum[i + 2],
                           (unsigned long long) sum[i + 3], (unsigned long long) sum[i + 4]);
            }
            if (M_PULL == mode)
                printf("MPITL pull idx_p2p=%d idx_coll=%d binds=%llu bind_fail=%llu reads=%llu read_fail=%llu bytes=%llu\n",
                       pull_idx_p2p, pull_idx_coll, (unsigned long long) sum[i], (unsigned long long) sum[i + 1],
                       (unsigned long long) sum[i + 2], (unsigned long long) sum[i + 3],
                       (unsigned long long) sum[i + 4]);
            fflush(stdout);
        }
    }
    int rc = PMPI_Finalize();
    if (M_PULL == mode) MPI_T_pvar_session_free(&pull_sess);
    if (mode >= M_NOP) MPI_T_finalize();
    return rc;
}

/* ------------------------------------------------------------------ point-to-point */
int MPI_Send(const void *buf, int count, MPI_Datatype dt, int dest, int tag, MPI_Comm comm)
{ ENTER(); int rc = PMPI_Send(buf, count, dt, dest, tag, comm); LEAVE(F_Send, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Recv(void *buf, int count, MPI_Datatype dt, int src, int tag, MPI_Comm comm, MPI_Status *st)
{ ENTER(); int rc = PMPI_Recv(buf, count, dt, src, tag, comm, st); LEAVE(F_Recv, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Isend(const void *buf, int count, MPI_Datatype dt, int dest, int tag, MPI_Comm comm, MPI_Request *rq)
{ ENTER(); int rc = PMPI_Isend(buf, count, dt, dest, tag, comm, rq); LEAVE(F_Isend, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Irecv(void *buf, int count, MPI_Datatype dt, int src, int tag, MPI_Comm comm, MPI_Request *rq)
{ ENTER(); int rc = PMPI_Irecv(buf, count, dt, src, tag, comm, rq); LEAVE(F_Irecv, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Sendrecv(const void *sb, int sc, MPI_Datatype st, int dest, int stag, void *rb, int rc_, MPI_Datatype rt,
                 int src, int rtag, MPI_Comm comm, MPI_Status *status)
{ ENTER(); int rc = PMPI_Sendrecv(sb, sc, st, dest, stag, rb, rc_, rt, src, rtag, comm, status);
  LEAVE(F_Sendrecv, mode ? tsize(st, sc) : 0); return rc; }
int MPI_Wait(MPI_Request *rq, MPI_Status *st)
{ ENTER(); int rc = PMPI_Wait(rq, st); LEAVE(F_Wait, 0); return rc; }
int MPI_Waitall(int n, MPI_Request rq[], MPI_Status st[])
{ ENTER(); int rc = PMPI_Waitall(n, rq, st); LEAVE(F_Waitall, 0); return rc; }
int MPI_Waitany(int n, MPI_Request rq[], int *idx, MPI_Status *st)
{ ENTER(); int rc = PMPI_Waitany(n, rq, idx, st); LEAVE(F_Waitany, 0); return rc; }
int MPI_Test(MPI_Request *rq, int *flag, MPI_Status *st)
{ ENTER(); int rc = PMPI_Test(rq, flag, st); LEAVE(F_Test, 0); return rc; }
int MPI_Testall(int n, MPI_Request rq[], int *flag, MPI_Status st[])
{ ENTER(); int rc = PMPI_Testall(n, rq, flag, st); LEAVE(F_Testall, 0); return rc; }

/* ------------------------------------------------------------------ blocking collectives */
int MPI_Barrier(MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Barrier); int rc = PMPI_Barrier(comm); COLL_END(F_Barrier); LEAVE(F_Barrier, 0); return rc; }
int MPI_Bcast(void *b, int count, MPI_Datatype dt, int root, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Bcast); int rc = PMPI_Bcast(b, count, dt, root, comm); COLL_END(F_Bcast);
  LEAVE(F_Bcast, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Reduce(const void *sb, void *rb, int count, MPI_Datatype dt, MPI_Op op, int root, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Reduce); int rc = PMPI_Reduce(sb, rb, count, dt, op, root, comm); COLL_END(F_Reduce);
  LEAVE(F_Reduce, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Allreduce(const void *sb, void *rb, int count, MPI_Datatype dt, MPI_Op op, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Allreduce); int rc = PMPI_Allreduce(sb, rb, count, dt, op, comm); COLL_END(F_Allreduce);
  LEAVE(F_Allreduce, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Alltoall(const void *sb, int sc, MPI_Datatype st, void *rb, int rc_, MPI_Datatype rt, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Alltoall); int rc = PMPI_Alltoall(sb, sc, st, rb, rc_, rt, comm); COLL_END(F_Alltoall);
  LEAVE(F_Alltoall, mode ? tsize(st, sc) : 0); return rc; }
int MPI_Alltoallv(const void *sb, const int sc[], const int sd[], MPI_Datatype st, void *rb, const int rcs[],
                  const int rd[], MPI_Datatype rt, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Alltoallv); int rc = PMPI_Alltoallv(sb, sc, sd, st, rb, rcs, rd, rt, comm); COLL_END(F_Alltoallv);
  LEAVE(F_Alltoallv, 0); return rc; }
int MPI_Allgather(const void *sb, int sc, MPI_Datatype st, void *rb, int rc_, MPI_Datatype rt, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Allgather); int rc = PMPI_Allgather(sb, sc, st, rb, rc_, rt, comm); COLL_END(F_Allgather);
  LEAVE(F_Allgather, mode ? tsize(st, sc) : 0); return rc; }
int MPI_Allgatherv(const void *sb, int sc, MPI_Datatype st, void *rb, const int rcs[], const int d[],
                   MPI_Datatype rt, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Allgatherv); int rc = PMPI_Allgatherv(sb, sc, st, rb, rcs, d, rt, comm); COLL_END(F_Allgatherv);
  LEAVE(F_Allgatherv, mode ? tsize(st, sc) : 0); return rc; }
int MPI_Gather(const void *sb, int sc, MPI_Datatype st, void *rb, int rc_, MPI_Datatype rt, int root, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Gather); int rc = PMPI_Gather(sb, sc, st, rb, rc_, rt, root, comm); COLL_END(F_Gather);
  LEAVE(F_Gather, mode ? tsize(st, sc) : 0); return rc; }
int MPI_Scatter(const void *sb, int sc, MPI_Datatype st, void *rb, int rc_, MPI_Datatype rt, int root, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Scatter); int rc = PMPI_Scatter(sb, sc, st, rb, rc_, rt, root, comm); COLL_END(F_Scatter);
  LEAVE(F_Scatter, mode ? tsize(rt, rc_) : 0); return rc; }
int MPI_Reduce_scatter_block(const void *sb, void *rb, int count, MPI_Datatype dt, MPI_Op op, MPI_Comm comm)
{ ENTER(); COLL_BEGIN(F_Reduce_scatter_block); int rc = PMPI_Reduce_scatter_block(sb, rb, count, dt, op, comm);
  COLL_END(F_Reduce_scatter_block); LEAVE(F_Reduce_scatter_block, mode ? tsize(dt, count) : 0); return rc; }

/* ------------------------------------------------------------------ non-blocking collectives */
int MPI_Ibarrier(MPI_Comm comm, MPI_Request *rq)
{ ENTER(); NBC_BEGIN(F_Ibarrier); int rc = PMPI_Ibarrier(comm, rq); NBC_END(F_Ibarrier, rq); LEAVE(F_Ibarrier, 0); return rc; }
int MPI_Ibcast(void *b, int count, MPI_Datatype dt, int root, MPI_Comm comm, MPI_Request *rq)
{ ENTER(); NBC_BEGIN(F_Ibcast); int rc = PMPI_Ibcast(b, count, dt, root, comm, rq); NBC_END(F_Ibcast, rq);
  LEAVE(F_Ibcast, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Iallreduce(const void *sb, void *rb, int count, MPI_Datatype dt, MPI_Op op, MPI_Comm comm, MPI_Request *rq)
{ ENTER(); NBC_BEGIN(F_Iallreduce); int rc = PMPI_Iallreduce(sb, rb, count, dt, op, comm, rq); NBC_END(F_Iallreduce, rq);
  LEAVE(F_Iallreduce, mode ? tsize(dt, count) : 0); return rc; }
int MPI_Ialltoall(const void *sb, int sc, MPI_Datatype st, void *rb, int rc_, MPI_Datatype rt, MPI_Comm comm,
                  MPI_Request *rq)
{ ENTER(); NBC_BEGIN(F_Ialltoall); int rc = PMPI_Ialltoall(sb, sc, st, rb, rc_, rt, comm, rq); NBC_END(F_Ialltoall, rq);
  LEAVE(F_Ialltoall, mode ? tsize(st, sc) : 0); return rc; }
int MPI_Iallgather(const void *sb, int sc, MPI_Datatype st, void *rb, int rc_, MPI_Datatype rt, MPI_Comm comm,
                   MPI_Request *rq)
{ ENTER(); NBC_BEGIN(F_Iallgather); int rc = PMPI_Iallgather(sb, sc, st, rb, rc_, rt, comm, rq);
  NBC_END(F_Iallgather, rq); LEAVE(F_Iallgather, mode ? tsize(st, sc) : 0); return rc; }
int MPI_Ireduce(const void *sb, void *rb, int count, MPI_Datatype dt, MPI_Op op, int root, MPI_Comm comm,
                MPI_Request *rq)
{ ENTER(); NBC_BEGIN(F_Ireduce); int rc = PMPI_Ireduce(sb, rb, count, dt, op, root, comm, rq); NBC_END(F_Ireduce, rq);
  LEAVE(F_Ireduce, mode ? tsize(dt, count) : 0); return rc; }
