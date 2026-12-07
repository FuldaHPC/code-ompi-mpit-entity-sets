/*
 * Copyright (C) Mellanox Technologies Ltd. 2001-2015.  ALL RIGHTS RESERVED.
 * Copyright (c) 2016-2021 The University of Tennessee and The University
 *                         of Tennessee Research Foundation.  All rights
 *                         reserved.
 * Copyright (c) 2022      IBM Corporation.  All rights reserved.
 * $COPYRIGHT$
 *
 * Additional copyrights may follow
 *
 * $HEADER$
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */

#ifndef PML_UCX_REQUEST_H_
#define PML_UCX_REQUEST_H_

#include "pml_ucx.h"
#include "pml_ucx_datatype.h"
#if MPI_VERSION >= 4
#include "ompi/mca/pml/base/pml_base_sendreq.h"
#include "ompi/mca/pml/base/pml_base_events.h"
#include "ompi/runtime/ompi_mpit_events.h"
#endif


enum {
    MCA_PML_UCX_REQUEST_FLAG_SEND         = (1 << 0), /* Persistent send */
    MCA_PML_UCX_REQUEST_FLAG_FREE_CALLED  = (1 << 1),
    MCA_PML_UCX_REQUEST_FLAG_COMPLETED    = (1 << 2)
};

/*
 * UCX tag structure:
 *
 * 01234567 01234567 01234567 01234567 01234567 0123 4567 01234567 01234567
 *                           |                      |
 *      message tag (24)     |   source rank (20)   |     context id (20)
 *                           |                      |
 */
#define PML_UCX_TAG_BITS                       24
#define PML_UCX_RANK_BITS                      20
#define PML_UCX_CONTEXT_BITS                   20
#define PML_UCX_ANY_SOURCE_MASK                0x80000000000ffffful
#define PML_UCX_SPECIFIC_SOURCE_MASK           0x800000fffffffffful
#define PML_UCX_TAG_MASK                       0x7fffff0000000000ul


#define PML_UCX_MAKE_SEND_TAG(_tag, _comm, _c_index) \
    ((((uint64_t) (_tag)            ) << (PML_UCX_RANK_BITS + PML_UCX_CONTEXT_BITS)) | \
     (((uint64_t)(_comm)->c_my_rank ) << PML_UCX_CONTEXT_BITS) | \
     ((uint64_t)(_c_index)))


#define PML_UCX_MAKE_RECV_TAG(_ucp_tag, _ucp_tag_mask, _tag, _src, _comm) \
    { \
        if ((_src) == MPI_ANY_SOURCE) { \
            _ucp_tag_mask = PML_UCX_ANY_SOURCE_MASK; \
        } else { \
            _ucp_tag_mask = PML_UCX_SPECIFIC_SOURCE_MASK; \
        } \
        \
        _ucp_tag = (((uint64_t)(_src) & UCS_MASK(PML_UCX_RANK_BITS)) << PML_UCX_CONTEXT_BITS) | \
                   (_comm)->c_index; \
        \
        if ((_tag) != MPI_ANY_TAG) { \
            _ucp_tag_mask |= PML_UCX_TAG_MASK; \
            _ucp_tag      |= ((uint64_t)(_tag)) << (PML_UCX_RANK_BITS + PML_UCX_CONTEXT_BITS); \
        } \
    }

#define PML_UCX_TAG_GET_SOURCE(_tag) \
    (((_tag) >> PML_UCX_CONTEXT_BITS) & UCS_MASK(PML_UCX_RANK_BITS))


#define PML_UCX_TAG_GET_MPI_TAG(_tag) \
    ((_tag) >> (PML_UCX_CONTEXT_BITS + PML_UCX_RANK_BITS))


#define PML_UCX_MESSAGE_NEW(_comm, _ucp_msg, _info, _message) \
    { \
        struct ompi_message_t *msg = ompi_message_alloc(); \
        if (msg == NULL) { \
            /* TODO release UCP message */ \
            return OMPI_ERR_OUT_OF_RESOURCE; \
        } \
        \
        msg->comm    = (_comm); \
        msg->req_ptr = (_ucp_msg); \
        msg->peer    = PML_UCX_TAG_GET_SOURCE((_info)->sender_tag); \
        msg->count   = (_info)->length; \
        *(_message)  = msg; \
    }


#define PML_UCX_MESSAGE_RELEASE(_message) \
    { \
        ompi_message_return(*(_message)); \
        *(_message) = MPI_MESSAGE_NULL; \
    }


struct pml_ucx_persistent_request {
    ompi_request_t                    ompi;
    ompi_request_t                    *tmp_req;
    unsigned                          flags;
    void                              *buffer;
    size_t                            count;
    ucp_datatype_t                    datatype;
    ompi_datatype_t                   *ompi_datatype;
    ucp_tag_t                         tag;
    struct {
        mca_pml_base_send_mode_t      mode;
        ucp_ep_h                      ep;
    } send;
    struct {
        ucp_tag_t                     tag_mask;
    } recv;
    int                               ev_peer;   /* destination / source and MPI tag, for the MPI_T events */
    int                               ev_tag;
};

/* A non-persistent request as UCX allocates it (params.request_size): the MPI request, followed by what the
 * send-completion event and the request-bound variable pml_ucx_request_bytes need.  UCX's completion callback
 * passes only the request, so the posting call records the peer and the size here.  ev_state is reset whenever
 * the request goes back to UCX (mca_pml_ucx_request_free); UCX invokes no callback for a freed request. */
typedef struct {
    ompi_request_t                    ompi;
    int                               ev_peer;
    size_t                            ev_bytes;
    opal_atomic_int32_t               ev_state;  /* MCA_PML_UCX_EV_* */
} mca_pml_ucx_nb_request_t;

#define MCA_PML_UCX_EV_SEND   0x1   /* send: communicator, tag, peer, and size are recorded */
#define MCA_PML_UCX_EV_RECV   0x2   /* receive: the size is taken from the status at completion */
#define MCA_PML_UCX_EV_DONE   0x4   /* UCX completed the send while the send-completion event was wanted */


void mca_pml_ucx_send_completion(void *request, ucs_status_t status);

void mca_pml_ucx_recv_completion(void *request, ucs_status_t status,
                                 ucp_tag_recv_info_t *info);

void mca_pml_ucx_send_completion_empty(void *request, ucs_status_t status);

void mca_pml_ucx_psend_completion(void *request, ucs_status_t status);

void mca_pml_ucx_bsend_completion(void *request, ucs_status_t status);

void mca_pml_ucx_precv_completion(void *request, ucs_status_t status,
                                  ucp_tag_recv_info_t *info);

void mca_pml_ucx_send_nbx_completion(void *request, ucs_status_t status,
                                     void *user_data);

void mca_pml_ucx_bsend_nbx_completion(void *request, ucs_status_t status,
                                      void *user_data);

void mca_pml_ucx_recv_nbx_completion(void *request, ucs_status_t status,
                                     const ucp_tag_recv_info_t *info,
                                     void *user_data);

void mca_pml_ucx_persistent_request_complete(mca_pml_ucx_persistent_request_t *preq,
                                             ompi_request_t *tmp_req);

void mca_pml_ucx_completed_request_init(ompi_request_t *ompi_req);

void mca_pml_ucx_request_init(void *request);

void mca_pml_ucx_request_cleanup(void *request);

int mca_pml_ucx_request_cancel(ompi_request_t *req, int flag);
#if MPI_VERSION >= 4
int mca_pml_ucx_request_cancel_send(ompi_request_t *req, int flag);
#endif


static inline void mca_pml_ucx_request_reset(ompi_request_t *req)
{
    req->req_complete          = REQUEST_PENDING;
}

/* Use when setting a request's status field.
 * Note that a new function 'mca_mpl_ucx_set_send_status_public' shall
 * be created and used instead if updating a publicly visible status becomes
 * necessary (i.e., the status argument in an user-visible procedure), see the
 * recv_status case below for rationale.
 */
__opal_attribute_always_inline__
static inline void mca_pml_ucx_set_send_status(ompi_status_public_t* mpi_status,
                                               ucs_status_t status)
{
    if (OPAL_LIKELY(status == UCS_OK)) {
        mpi_status->MPI_ERROR  = MPI_SUCCESS;
        mpi_status->_cancelled = false;
    } else if (status == UCS_ERR_CANCELED) {
        mpi_status->_cancelled = true;
    } else {
        mpi_status->MPI_ERROR  = MPI_ERR_INTERN;
    }
}

/* Use when setting a request's status field.
 * Note that the next function 'mca_mpl_ucx_set_recv_status_public' shall
 * be used instead when updating a  publicly visible status (i.e., the 
 * status argument in an user-visible procedure).
 */
static inline int mca_pml_ucx_set_recv_status(ompi_status_public_t* mpi_status,
                                               ucs_status_t ucp_status,
                                               const ucp_tag_recv_info_t *info)
{
    int64_t tag = info->sender_tag;

    if (OPAL_LIKELY(ucp_status == UCS_OK)) {
        mpi_status->MPI_ERROR  = MPI_SUCCESS;
        mpi_status->MPI_SOURCE = PML_UCX_TAG_GET_SOURCE(tag);
        mpi_status->MPI_TAG    = PML_UCX_TAG_GET_MPI_TAG(tag);
        mpi_status->_cancelled = false;
        mpi_status->_ucount    = info->length;
    } else if (ucp_status == UCS_ERR_MESSAGE_TRUNCATED) {
        mpi_status->MPI_ERROR = MPI_ERR_TRUNCATE;
        mpi_status->MPI_SOURCE = PML_UCX_TAG_GET_SOURCE(tag);
        mpi_status->MPI_TAG    = PML_UCX_TAG_GET_MPI_TAG(tag);
        mpi_status->_cancelled = false;
        mpi_status->_ucount    = info->length;
    } else if (ucp_status == UCS_ERR_CANCELED) {
        mpi_status->MPI_ERROR  = MPI_SUCCESS;
        mpi_status->_cancelled = true;
    } else {
        mpi_status->MPI_ERROR = MPI_ERR_INTERN;
    }

    return mpi_status->MPI_ERROR;
}

/* Use when setting a publicly visible status (i.e., the status argument in an
 * user-visible procedure).
 * Except in procedures that return MPI_ERR_IN_STATUS, the MPI_ERROR
 * field of a status object shall never be modified
 * See MPI-1.1 doc, sec 3.2.5, p.22
 */
static inline int mca_pml_ucx_set_recv_status_public(ompi_status_public_t* mpi_status,
                                                   ucs_status_t ucp_status,
                                                   const ucp_tag_recv_info_t *info)
{
    if (mpi_status != MPI_STATUS_IGNORE) {
        if (OPAL_LIKELY(ucp_status == UCS_OK)) {
            uint64_t tag = info->sender_tag;
            mpi_status->MPI_SOURCE = PML_UCX_TAG_GET_SOURCE(tag);
            mpi_status->MPI_TAG = PML_UCX_TAG_GET_MPI_TAG(tag);
            mpi_status->_cancelled = false;
            mpi_status->_ucount = info->length;
            return MPI_SUCCESS;
        } else if (ucp_status == UCS_ERR_MESSAGE_TRUNCATED) {
            uint64_t tag = info->sender_tag;
            mpi_status->MPI_SOURCE = PML_UCX_TAG_GET_SOURCE(tag);
            mpi_status->MPI_TAG = PML_UCX_TAG_GET_MPI_TAG(tag);
            mpi_status->_cancelled = false;
            mpi_status->_ucount = info->length;
            return MPI_ERR_TRUNCATE;
        } else if (ucp_status == UCS_ERR_CANCELED) {
            mpi_status->_cancelled = true;
            return MPI_SUCCESS;
        } else {
            return MPI_ERR_INTERN;
        }
    } else if (ucp_status == UCS_ERR_MESSAGE_TRUNCATED) {
        return MPI_ERR_TRUNCATE;
    } else if (OPAL_LIKELY(ucp_status == UCS_OK) || (ucp_status == UCS_ERR_CANCELED)) {
        return MPI_SUCCESS;
    }

    return MPI_ERR_INTERN;
}


/* PML independent MPI_T events (pml_base_events.h) */
static inline int mca_pml_ucx_event_mode_flags(mca_pml_base_send_mode_t mode)
{
    switch (mode) {
    case MCA_PML_BASE_SEND_SYNCHRONOUS:
        return MCA_PML_BASE_EVENT_FLAG_SYNC;
    case MCA_PML_BASE_SEND_READY:
        return MCA_PML_BASE_EVENT_FLAG_READY;
    case MCA_PML_BASE_SEND_BUFFERED:
        return MCA_PML_BASE_EVENT_FLAG_BUFFERED;
    default:
        return 0;
    }
}

/* which: MCA_PML_BASE_EVENT_SEND_START or _RECV_START; req: the request token or NULL */
static inline void mca_pml_ucx_event_start(int which, ompi_communicator_t *comm, const void *req,
                                           int peer, int tag, size_t count,
                                           ompi_datatype_t *datatype, int flags)
{
    size_t size = 0;

    if (OPAL_LIKELY(!mca_pml_base_event_wanted_for(which))) {
        return;
    }
    ompi_datatype_type_size(datatype, &size);
    mca_pml_base_event_raise_start(which, comm, req, peer, tag, size * count, flags);
}

/* persistent requests: start and completion of one activation; the token is the request the user holds */
static inline void mca_pml_ucx_event_preq_start(mca_pml_ucx_persistent_request_t *preq)
{
    int is_send = (preq->flags & MCA_PML_UCX_REQUEST_FLAG_SEND) ? 1 : 0;
    int which = is_send ? MCA_PML_BASE_EVENT_SEND_START : MCA_PML_BASE_EVENT_RECV_START;

    mca_pml_ucx_event_start(which, preq->ompi.req_mpi_object.comm, &preq->ompi, preq->ev_peer, preq->ev_tag,
                            preq->count, preq->ompi_datatype,
                            MCA_PML_BASE_EVENT_FLAG_PERSISTENT
                                | (is_send ? mca_pml_ucx_event_mode_flags(preq->send.mode) : 0));
}

static inline void mca_pml_ucx_event_preq_complete(mca_pml_ucx_persistent_request_t *preq,
                                                   const ompi_status_public_t *st)
{
    size_t size = 0;
    int flags = 0;

    if (preq->flags & MCA_PML_UCX_REQUEST_FLAG_SEND) {
        if (OPAL_LIKELY(!mca_pml_base_event_wanted_for(MCA_PML_BASE_EVENT_SEND_COMPLETE))) {
            return;
        }
        ompi_datatype_type_size(preq->ompi_datatype, &size);
        mca_pml_base_event_raise_complete(MCA_PML_BASE_EVENT_SEND_COMPLETE, preq->ompi.req_mpi_object.comm,
                                          &preq->ompi, preq->ev_peer, preq->ev_tag, size * preq->count, 0);
        return;
    }
    if (OPAL_LIKELY(!mca_pml_base_event_wanted_for(MCA_PML_BASE_EVENT_RECV_COMPLETE))) {
        return;
    }
    if (MPI_ERR_TRUNCATE == st->MPI_ERROR) {
        flags |= MCA_PML_BASE_EVENT_COMPLETE_TRUNCATED | MCA_PML_BASE_EVENT_COMPLETE_ERROR;
    } else if (st->_cancelled) {
        flags |= MCA_PML_BASE_EVENT_COMPLETE_CANCELLED;
    }
    mca_pml_base_event_raise_complete(MCA_PML_BASE_EVENT_RECV_COMPLETE, preq->ompi.req_mpi_object.comm,
                                      &preq->ompi, st->MPI_SOURCE, st->MPI_TAG, st->_ucount, flags);
}

static inline void mca_pml_ucx_event_recv_complete(ompi_communicator_t *comm, const void *req,
                                                   ucs_status_t status,
                                                   const ucp_tag_recv_info_t *info)
{
    int flags = 0, peer = -1, tag = -1;
    size_t length = 0;

    if (OPAL_LIKELY(!mca_pml_base_event_wanted_for(MCA_PML_BASE_EVENT_RECV_COMPLETE))) {
        return;
    }
    if (UCS_OK == status || UCS_ERR_MESSAGE_TRUNCATED == status) {
        int64_t sender_tag = info->sender_tag; /* signed: keeps negative internal tags */
        peer   = (int) PML_UCX_TAG_GET_SOURCE(sender_tag);
        tag    = (int) PML_UCX_TAG_GET_MPI_TAG(sender_tag);
        length = info->length;
    }
    if (UCS_ERR_MESSAGE_TRUNCATED == status) {
        flags |= MCA_PML_BASE_EVENT_COMPLETE_TRUNCATED | MCA_PML_BASE_EVENT_COMPLETE_ERROR;
    } else if (UCS_ERR_CANCELED == status) {
        flags |= MCA_PML_BASE_EVENT_COMPLETE_CANCELLED;
    } else if (UCS_OK != status) {
        flags |= MCA_PML_BASE_EVENT_COMPLETE_ERROR;
    }
    mca_pml_base_event_raise_complete(MCA_PML_BASE_EVENT_RECV_COMPLETE, comm, req, peer, tag,
                                      length, flags);
}

/* A receive that matches an unexpected message completes inside the call that posts it: the completion callback runs
   before the request pointer is known to the poster. The callback then does not raise recv_complete; it records the
   request here and the poster raises recv_start, request_created and recv_complete in this order, so that a tool sees
   the events of a request in the order of its life. */
extern _Thread_local int mca_pml_ucx_in_post;
extern _Thread_local const void *mca_pml_ucx_skipped_complete;

/* send_complete of a non-blocking send that UCX completes after the posting call returned.  The poster records the
   envelope and sets MCA_PML_UCX_EV_SEND, the completion callback sets MCA_PML_UCX_EV_DONE; whichever comes second
   raises the event, so it is raised once and after send_start even if another thread completes the request before
   the poster has recorded it.  The atomics are used only while the event is wanted and several threads may call
   into the library. */
static inline void mca_pml_ucx_event_nb_send_complete(mca_pml_ucx_nb_request_t *nb)
{
    ompi_request_t *req = &nb->ompi;
    int flags = req->req_status._cancelled ? MCA_PML_BASE_EVENT_COMPLETE_CANCELLED
              : (MPI_SUCCESS != req->req_status.MPI_ERROR ? MCA_PML_BASE_EVENT_COMPLETE_ERROR : 0);

    mca_pml_base_event_raise_complete(MCA_PML_BASE_EVENT_SEND_COMPLETE, req->req_mpi_object.comm, req, nb->ev_peer,
                                      req->req_status.MPI_TAG, nb->ev_bytes, flags);
}

static inline void mca_pml_ucx_event_nb_send_done(mca_pml_ucx_nb_request_t *nb)
{
    if (OPAL_LIKELY(!mca_pml_base_event_wanted_for(MCA_PML_BASE_EVENT_SEND_COMPLETE))) {
        return;
    }
    if (OPAL_THREAD_FETCH_OR32(&nb->ev_state, MCA_PML_UCX_EV_DONE) & MCA_PML_UCX_EV_SEND) {
        mca_pml_ucx_event_nb_send_complete(nb);
    }
}

static inline void mca_pml_ucx_event_nb_send_record(mca_pml_ucx_nb_request_t *nb, int peer, size_t bytes)
{
    nb->ev_peer  = peer;
    nb->ev_bytes = bytes;
    if (OPAL_LIKELY(!mca_pml_base_event_wanted_for(MCA_PML_BASE_EVENT_SEND_COMPLETE))) {
        nb->ev_state = MCA_PML_UCX_EV_SEND;    /* for the request-bound variable */
        return;
    }
    if (OPAL_THREAD_FETCH_OR32(&nb->ev_state, MCA_PML_UCX_EV_SEND) & MCA_PML_UCX_EV_DONE) {
        mca_pml_ucx_event_nb_send_complete(nb);
    }
}

int mca_pml_ucx_request_bytes(ompi_request_t *req, unsigned long long *value);

OBJ_CLASS_DECLARATION(mca_pml_ucx_persistent_request_t);


#endif /* PML_UCX_REQUEST_H_ */
