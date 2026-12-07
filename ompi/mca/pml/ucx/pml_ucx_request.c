/*
 * Copyright (C) Mellanox Technologies Ltd. 2001-2011.  ALL RIGHTS RESERVED.
 * Copyright (c) 2016      The University of Tennessee and The University
 *                         of Tennessee Research Foundation.  All rights
 *                         reserved.
 * Copyright (c) 2022      IBM Corporation.  All rights reserved.
 * Copyright (c) 2025      Triad National Security, LLC. All rights
 *                         reserved.
 * $COPYRIGHT$
 *
 * Additional copyrights may follow
 *
 * $HEADER$
 * SPDX-License-Identifier: BSD-3-Clause-Open-MPI
 */

#include "pml_ucx_request.h"
#include "ompi/mca/pml/base/pml_base_bsend.h"
#include "ompi/message/message.h"
#include "ompi/runtime/ompi_spc.h"
#include "ompi/request/request.h"
#include <inttypes.h>


_Thread_local int mca_pml_ucx_in_post = 0;
_Thread_local const void *mca_pml_ucx_skipped_complete = NULL;

static int mca_pml_ucx_request_free(ompi_request_t **rptr)
{
    ompi_request_t *req = *rptr;

    PML_UCX_VERBOSE(9, "free request *%p=%p", (void*)rptr, (void*)req);

    /* UCX does not keep whether this was a send or a receive: the kind of the freeing event is unknown here, a tool
       takes it from the created event with the same token */
    if (!MCA_PML_BASE_EVENT_TAG_INTERNAL(req->req_status.MPI_TAG)) {   /* set by the posting call */
        ompi_mpit_raise_request_handle(0, req->req_mpi_object.comm, req, OMPI_REQUEST_KIND_UNKNOWN, 0);
    }
    *rptr = MPI_REQUEST_NULL;
    mca_pml_ucx_request_reset(req);
    ((mca_pml_ucx_nb_request_t *) req)->ev_state = 0;   /* UCX invokes no callback for a freed request */
    ucp_request_free(req);
    return OMPI_SUCCESS;
}

int mca_pml_ucx_request_cancel(ompi_request_t *req, int flag)
{
    ucp_request_cancel(ompi_pml_ucx.ucp_worker, req);
    return OMPI_SUCCESS;
}

#if MPI_VERSION >= 4
int mca_pml_ucx_request_cancel_send(ompi_request_t *req, int flag)
{
    mca_pml_cancel_send_callback(req, flag);
    return mca_pml_ucx_request_cancel(req, flag);
}
#endif

__opal_attribute_always_inline__ static inline void
mca_pml_ucx_send_completion_internal(void *request, ucs_status_t status)
{
    ompi_request_t *req = request;

    PML_UCX_VERBOSE(8, "send request %p completed with status %s", (void*)req,
                    ucs_status_string(status));

    mca_pml_ucx_set_send_status(&req->req_status, status);
    PML_UCX_ASSERT( !(REQUEST_COMPLETE(req)));
    if (OPAL_UNLIKELY(UCS_ERR_CANCELED == status && !mca_pml_ucx_in_post)) {
        ompi_mpit_raise_request_cancelled(req->req_mpi_object.comm, req, OMPI_REQUEST_KIND_PML_SEND, 0);
    }
    mca_pml_ucx_event_nb_send_done((mca_pml_ucx_nb_request_t *) req);
    ompi_request_complete(req, true);
}

__opal_attribute_always_inline__ static inline void
mca_pml_ucx_bsend_completion_internal(void *request, ucs_status_t status)
{
    ompi_request_t *req = request;
    ompi_communicator_t *comm;

    PML_UCX_VERBOSE(8, "bsend request %p buffer %p completed with status %s", (void*)req,
                    req->req_complete_cb_data, ucs_status_string(status));
    comm = req->req_mpi_object.comm;
    mca_pml_base_bsend_request_free(comm, req->req_complete_cb_data);
    req->req_complete_cb_data = NULL;
    mca_pml_ucx_set_send_status(&req->req_status, status);
    PML_UCX_ASSERT( !(REQUEST_COMPLETE(req)));
    mca_pml_ucx_request_free(&req);
}

__opal_attribute_always_inline__ static inline void
mca_pml_ucx_recv_completion_internal(void *request, ucs_status_t status,
                                     const ucp_tag_recv_info_t *info)
{
    ompi_request_t *req = request;

    PML_UCX_VERBOSE(8, "receive request %p completed with status %s tag %"PRIx64" len %zu",
                    (void*)req, ucs_status_string(status), info->sender_tag,
                    info->length);

    SPC_USER_OR_MPI(PML_UCX_TAG_GET_MPI_TAG(info->sender_tag), info->length,
                    OMPI_SPC_BYTES_RECEIVED_USER, OMPI_SPC_BYTES_RECEIVED_MPI);

    mca_pml_ucx_set_recv_status(&req->req_status, status, info);
    PML_UCX_ASSERT( !(REQUEST_COMPLETE(req)));
    if (OPAL_UNLIKELY(UCS_ERR_CANCELED == status && !mca_pml_ucx_in_post)) {
        ompi_mpit_raise_request_cancelled(req->req_mpi_object.comm, req, OMPI_REQUEST_KIND_PML_RECV, 0);
    }
    if (OPAL_UNLIKELY(mca_pml_ucx_in_post)) {
        mca_pml_ucx_skipped_complete = req;           /* the poster raises the event after recv_start */
    } else if (OPAL_UNLIKELY(mca_pml_base_event_wanted_for(MCA_PML_BASE_EVENT_RECV_COMPLETE))) {
        /* the request's communicator may not be set yet when UCX completes
           inside the receive call: find it from the context id in the tag */
        ompi_communicator_t *comm
            = ompi_comm_lookup((uint32_t) (info->sender_tag & UCS_MASK(PML_UCX_CONTEXT_BITS)));
        if (NULL != comm) {
            mca_pml_ucx_event_recv_complete(comm, req, status, info);
        }
    }
    ompi_request_complete(req, true);
}

void mca_pml_ucx_send_completion(void *request, ucs_status_t status)
{
    mca_pml_ucx_send_completion_internal(request, status);
}

void mca_pml_ucx_send_completion_empty(void *request, ucs_status_t status)
{
    /* empty */
}

void mca_pml_ucx_bsend_completion(void *request, ucs_status_t status)
{
    mca_pml_ucx_bsend_completion_internal(request, status);
}

void mca_pml_ucx_recv_completion(void *request, ucs_status_t status,
                                 ucp_tag_recv_info_t *info)
{
    mca_pml_ucx_recv_completion_internal(request, status, info);
}

void mca_pml_ucx_send_nbx_completion(void *request, ucs_status_t status,
                                     void *user_data)
{
    mca_pml_ucx_send_completion_internal(request, status);
}

void mca_pml_ucx_bsend_nbx_completion(void *request, ucs_status_t status,
                                      void *user_data)
{
    mca_pml_ucx_bsend_completion_internal(request, status);
}

void mca_pml_ucx_recv_nbx_completion(void *request, ucs_status_t status,
                                     const ucp_tag_recv_info_t *info,
                                     void *user_data)
{
    mca_pml_ucx_recv_completion_internal(request, status, info);
}

static void mca_pml_ucx_persistent_request_detach(mca_pml_ucx_persistent_request_t *preq,
                                                  ompi_request_t *tmp_req)
{
    tmp_req->req_complete_cb_data = NULL;
    preq->tmp_req                 = NULL;
}

inline void
mca_pml_ucx_persistent_request_complete(mca_pml_ucx_persistent_request_t *preq,
                                        ompi_request_t *tmp_req)
{
    preq->ompi.req_status = tmp_req->req_status;
    mca_pml_ucx_event_preq_complete(preq, &preq->ompi.req_status);
    mca_pml_ucx_request_reset(tmp_req);
    mca_pml_ucx_persistent_request_detach(preq, tmp_req);
    ucp_request_free(tmp_req);
    ompi_request_complete(&preq->ompi, true);
}

static inline void mca_pml_ucx_preq_completion(ompi_request_t *tmp_req)
{
    mca_pml_ucx_persistent_request_t *preq;

    ompi_request_complete(tmp_req, false);
    preq = (mca_pml_ucx_persistent_request_t*)tmp_req->req_complete_cb_data;
    if (preq != NULL) {
        PML_UCX_ASSERT(preq->tmp_req != NULL);
        mca_pml_ucx_persistent_request_complete(preq, tmp_req);
    }
}

void mca_pml_ucx_psend_completion(void *request, ucs_status_t status)
{
    ompi_request_t *tmp_req = request;

    PML_UCX_VERBOSE(8, "persistent send request %p completed with status %s",
                    (void*)tmp_req, ucs_status_string(status));

    mca_pml_ucx_set_send_status(&tmp_req->req_status, status);
    mca_pml_ucx_preq_completion(tmp_req);
}

void mca_pml_ucx_precv_completion(void *request, ucs_status_t status,
                                  ucp_tag_recv_info_t *info)
{
    ompi_request_t *tmp_req = request;

    PML_UCX_VERBOSE(8, "persistent receive request %p completed with status %s tag %"PRIx64" len %zu",
                    (void*)tmp_req, ucs_status_string(status), info->sender_tag,
                    info->length);

    mca_pml_ucx_set_recv_status(&tmp_req->req_status, status, info);
    mca_pml_ucx_preq_completion(tmp_req);
}

static void mca_pml_ucx_request_init_common(ompi_request_t* ompi_req,
                                            bool req_persistent,
                                            ompi_request_state_t state,
                                            ompi_request_free_fn_t req_free,
                                            ompi_request_cancel_fn_t req_cancel)
{
    OMPI_REQUEST_INIT(ompi_req, req_persistent);
    ompi_req->req_type             = OMPI_REQUEST_PML;
    ompi_req->req_state            = state;
    ompi_req->req_start            = mca_pml_ucx_start;
    ompi_req->req_free             = req_free;
    ompi_req->req_cancel           = req_cancel;
    /* This field is used to attach persistent request to a temporary req.
     * Receive (ucp_tag_recv_nb) may call completion callback
     * before the field is set. If the field is not NULL then mca_pml_ucx_preq_completion() 
     * will try to complete bogus persistent request.
     */ 
    ompi_req->req_complete_cb_data = NULL;
}

void mca_pml_ucx_request_init(void *request)
{
    ompi_request_t* ompi_req = request;
    OBJ_CONSTRUCT(ompi_req, ompi_request_t);
    mca_pml_ucx_request_init_common(ompi_req, false, OMPI_REQUEST_ACTIVE,
                                    mca_pml_ucx_request_free,
                                    mca_pml_ucx_request_cancel);
    ((mca_pml_ucx_nb_request_t *) request)->ev_state = 0;
}

void mca_pml_ucx_request_cleanup(void *request)
{
    ompi_request_t* ompi_req = request;
    ompi_req->req_state = OMPI_REQUEST_INVALID;
    OMPI_REQUEST_FINI(ompi_req);
    OBJ_DESTRUCT(ompi_req);
}

static int mca_pml_ucx_persistent_request_free(ompi_request_t **rptr)
{
    mca_pml_ucx_persistent_request_t* preq = (mca_pml_ucx_persistent_request_t*)*rptr;
    ompi_request_t *tmp_req = preq->tmp_req;

    ompi_mpit_raise_request_handle(0, preq->ompi.req_mpi_object.comm, &preq->ompi,
                                   (preq->flags & MCA_PML_UCX_REQUEST_FLAG_SEND) ? OMPI_REQUEST_KIND_PML_SEND
                                                                                  : OMPI_REQUEST_KIND_PML_RECV,
                                   OMPI_REQUEST_FLAG_PERSISTENT);
    preq->ompi.req_state = OMPI_REQUEST_INVALID;
    if (tmp_req != NULL) {
        mca_pml_ucx_persistent_request_detach(preq, tmp_req);
        ucp_request_free(tmp_req);
    }
    OMPI_DATATYPE_RELEASE(preq->ompi_datatype);
    OMPI_REQUEST_FINI(&preq->ompi);
    PML_UCX_FREELIST_RETURN(&ompi_pml_ucx.persistent_reqs, &preq->ompi.super);
    *rptr = MPI_REQUEST_NULL;
    return OMPI_SUCCESS;
}

static int mca_pml_ucx_persistent_request_cancel(ompi_request_t *req, int flag)
{
    mca_pml_ucx_persistent_request_t* preq = (mca_pml_ucx_persistent_request_t*)req;

    if (preq->tmp_req != NULL) {
        ucp_request_cancel(ompi_pml_ucx.ucp_worker, preq->tmp_req);
    }
    return OMPI_SUCCESS;
}

static void mca_pml_ucx_persisternt_request_construct(mca_pml_ucx_persistent_request_t* req)
{
    mca_pml_ucx_request_init_common(&req->ompi, true, OMPI_REQUEST_INACTIVE,
                                    mca_pml_ucx_persistent_request_free,
                                    mca_pml_ucx_persistent_request_cancel);
    req->tmp_req = NULL;
}

static void mca_pml_ucx_persisternt_request_destruct(mca_pml_ucx_persistent_request_t* req)
{
    req->ompi.req_state = OMPI_REQUEST_INVALID;
    OMPI_REQUEST_FINI(&req->ompi);
}

OBJ_CLASS_INSTANCE(mca_pml_ucx_persistent_request_t,
                   ompi_request_t,
                   mca_pml_ucx_persisternt_request_construct,
                   mca_pml_ucx_persisternt_request_destruct);

/* Value of the request-bound variable pml_ucx_request_bytes: the message size of a completed send, the received
   length of a completed receive, 0 before completion (UCX reports no partial progress of a request).  Only requests
   of this PML are accepted, recognized by their free function: the shared pre-completed request of inline sends,
   requests of another PML, and collective requests are refused. */
int mca_pml_ucx_request_bytes(ompi_request_t *req, unsigned long long *value)
{
    if (NULL == req) {
        return OMPI_ERR_BAD_PARAM;
    }
    if (mca_pml_ucx_request_free == req->req_free) {
        mca_pml_ucx_nb_request_t *nb = (mca_pml_ucx_nb_request_t *) req;
        int32_t state = nb->ev_state;

        if (state & MCA_PML_UCX_EV_SEND) {
            *value = REQUEST_COMPLETE(req) ? (unsigned long long) nb->ev_bytes : 0;
        } else if (state & MCA_PML_UCX_EV_RECV) {
            *value = REQUEST_COMPLETE(req) ? (unsigned long long) req->req_status._ucount : 0;
        } else {
            return OMPI_ERR_BAD_PARAM;
        }
    } else if (mca_pml_ucx_persistent_request_free == req->req_free) {
        mca_pml_ucx_persistent_request_t *preq = (mca_pml_ucx_persistent_request_t *) req;
        size_t size = 0;

        if (!REQUEST_COMPLETE(req)) {
            *value = 0;
        } else if (preq->flags & MCA_PML_UCX_REQUEST_FLAG_SEND) {
            ompi_datatype_type_size(preq->ompi_datatype, &size);
            *value = (unsigned long long) (size * preq->count);
        } else {
            *value = (unsigned long long) req->req_status._ucount;
        }
    } else {
        return OMPI_ERR_BAD_PARAM;
    }
    return OMPI_SUCCESS;
}

static int mca_pml_completed_request_free(struct ompi_request_t** rptr)
{
    *rptr = MPI_REQUEST_NULL;
    return OMPI_SUCCESS;
}

static int mca_pml_completed_request_cancel(struct ompi_request_t* ompi_req, int flag)
{
    return OMPI_SUCCESS;
}

void mca_pml_ucx_completed_request_init(ompi_request_t *ompi_req)
{
    mca_pml_ucx_request_init_common(ompi_req, false, OMPI_REQUEST_ACTIVE,
                                    mca_pml_completed_request_free,
                                    mca_pml_completed_request_cancel);
    ompi_req->req_mpi_object.comm = &ompi_mpi_comm_null.comm;
    ompi_request_complete(ompi_req, false);
}

