.. _mpi_t_events:


MPI_T_Events
============

.. include_body

Open MPI's MPI_T events - overview and the built-in event sources and types

DESCRIPTION
-----------

The MPI tool information interface ("MPI_T") events facility (MPI-5.0 §15.3.8)
lets a tool register callback functions that the MPI implementation invokes
when it *raises* an event. Each event instance carries a timestamp, originates
from a *source* (a clock and ordering domain), and conveys a typed data
payload. See :ref:`MPI_T` for the broader MPI_T interface and
:ref:`MPI_T_init_thread` to initialize it.

Open MPI implements this facility and ships a set of built-in event sources and
event types, described below.

.. note:: The sources and event types listed on this page are an **initial set**
   -- implemented in large part as worked examples and to exercise Open MPI's
   MPI_T events infrastructure -- and are **not exhaustive**. They may be only a
   subset of what a given Open MPI installation exposes: the exported set depends
   on the platform, the Open MPI version, and MCA parameters, and more sources
   and event types may be added over time. **Do not hard-code these names**;
   discover the actual set at run time. From a program, enumerate with the MPI_T
   API
   (:ref:`MPI_T_source_get_num` / :ref:`MPI_T_source_get_info`, and
   :ref:`MPI_T_event_get_num` / :ref:`MPI_T_event_get_info` /
   :ref:`MPI_T_event_get_index`). From the command line, list them with
   ``ompi_info --event``.

Scope of the current implementation
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

Event delivery is synchronous and occurs only in normal (non-signal) execution
contexts. A callback registered at the
``MPI_T_CB_REQUIRE_ASYNC_SIGNAL_SAFE`` safety level is accepted but is never
selected for delivery in this release. Raising an event is near-free when no
tool is listening (a single atomic read plus a predicted branch), so the
built-in producers impose negligible overhead on applications that do not use
MPI_T.

Discovering and controlling the built-in events
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

List the registered sources and event types on an installation with:

.. code:: sh

   shell$ ompi_info --event

Event types are filtered by verbosity with ``--level``: the built-in types
register at levels 2 through 4. A plain ``ompi_info --event`` shows all of them
(``--event`` defaults to showing every event-type level); pass ``--level`` to
narrow the set. Event sources are always listed, regardless of ``--level``. Add ``--parsable`` for
machine-readable output.

The MCA parameter ``mca_base_event_register_producers`` is the master switch
for all built-in producers (default: enabled). When set to 0, no sources or
event types are registered, which exercises (and is a valid, conformant) empty
event set.

RECEIVING EVENTS
----------------

A tool receives events by registering a callback on an event type. The typical
sequence is:

#. Initialize MPI_T with :ref:`MPI_T_init_thread`.
#. Locate the event type, either by name with :ref:`MPI_T_event_get_index` or
   by iterating 0..N-1 from :ref:`MPI_T_event_get_num` and inspecting each with
   :ref:`MPI_T_event_get_info`.
#. Allocate a *registration handle* with :ref:`MPI_T_event_handle_alloc`,
   passing the object handle the event's ``bind`` requires (query it with
   :ref:`MPI_T_event_get_info`): a NULL object handle for
   ``MPI_T_BIND_NO_OBJECT`` event types, or the address of a handle of the
   bound class otherwise -- for example a communicator for the
   ``MPI_T_BIND_MPI_COMM`` point-to-point events. See
   `Binding an event to a specific object`_ below.
#. Attach a callback with :ref:`MPI_T_event_register_callback`, choosing a
   *callback safety level* (``MPI_T_CB_REQUIRE_NONE``,
   ``MPI_T_CB_REQUIRE_MPI_RESTRICTED``, or ``MPI_T_CB_REQUIRE_THREAD_SAFE``;
   see *Scope* above for the ``ASYNC_SIGNAL_SAFE`` limitation). Optionally,
   register a dropped-event handler with
   :ref:`MPI_T_event_set_dropped_handler`.
#. The implementation invokes the callback whenever it raises the event. Inside
   the callback, read the payload element by element with
   :ref:`MPI_T_event_read` (or copy it whole with :ref:`MPI_T_event_copy`),
   obtain the originating source with :ref:`MPI_T_event_get_source`, and the
   timestamp with :ref:`MPI_T_event_get_timestamp`.
#. Tear down with :ref:`MPI_T_event_handle_free`, then
   :ref:`MPI_T_finalize`.

For example, to observe communicator creation:

.. code:: c

   void my_cb(MPI_T_event_instance event, MPI_T_event_registration reg,
              MPI_T_cb_safety cb_safety, void *user_data)
   {
       int32_t size;
       uint32_t context_id;
       int source_index;
       MPI_Count timestamp;

       MPI_T_event_read(event, 0, &size);        /* element 0: communicator size */
       MPI_T_event_read(event, 1, &context_id);  /* element 1: context id        */
       MPI_T_event_get_source(event, &source_index);
       MPI_T_event_get_timestamp(event, &timestamp);
       /* ... record the observation ... */
   }

   /* ... elsewhere, during setup ... */
   int provided, index;
   MPI_T_event_registration reg;

   MPI_T_init_thread(MPI_THREAD_SINGLE, &provided);
   if (MPI_SUCCESS == MPI_T_event_get_index("ompi.mpi.communicator_created", &index)) {
       MPI_T_event_handle_alloc(index, NULL, MPI_INFO_NULL, &reg);
       MPI_T_event_register_callback(reg, MPI_T_CB_REQUIRE_THREAD_SAFE,
                                     MPI_INFO_NULL, NULL, my_cb);
       /* ... run the application; my_cb fires as communicators are created ... */
       MPI_T_event_handle_free(reg, NULL, NULL);
   }
   MPI_T_finalize();

EVENT SOURCES
-------------

All built-in event types are split across just two sources, distinguished by
the one property that differs between them: *ordering*. Both use Open MPI's
default event clock -- the same underlying system clock that backs
:ref:`MPI_Wtime` (``ticks_per_second`` is 1,000,000,000, i.e. nanoseconds, and
``max_ticks`` is the largest value representable in an ``MPI_Count``) -- and
both support *ad-hoc* timestamp reads via :ref:`MPI_T_source_get_timestamp`.
Query these properties at run time with :ref:`MPI_T_source_get_info`.

``ompi``
   Ordered (``MPI_T_SOURCE_ORDERED``); default clock; supports ad-hoc timestamp
   reads. The domain for essentially all of Open MPI's events: the lifecycle
   ones (initialization/finalization, communicator, RMA window, and
   error-handler) and the point-to-point events raised by the ``ob1`` PML.
   Because the source is ordered, the timestamps of
   successive events from it are monotonically non-decreasing, so a tool can use
   them to order the events.

``ompi.unordered``
   Unordered (``MPI_T_SOURCE_UNORDERED``); default clock; supports ad-hoc
   timestamp reads. **Registered only on platforms whose memory-release hooks
   can report releases** (for example, Linux); absent elsewhere. The domain for
   events whose underlying occurrences are aggregated before delivery, so
   per-occurrence chronology is not preserved -- currently just the OS-level
   memory-release event (``ompi.mca.memory.patcher.released``, below).

Sources, ordering, and timestamps
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

A *source* in MPI_T is fundamentally a clock-and-ordering domain, not a way to
group events by subsystem (event names and MPI_T categories already serve that
purpose). Two sources suffice here because the built-in events differ in
exactly one source-visible property: the ``ompi`` events are individually
timestamped and ordered, whereas the ``ompi.unordered`` memory-release event is
aggregated and therefore unordered.

**Timestamps are only comparable within a single source.** A timestamp obtained
from one source must not be compared against a timestamp from another; only
timestamps that share a source establish an ordering.

.. note:: The event clock and :ref:`MPI_Wtime` read the *same* underlying
   system clock and advance at the same rate, but their values are **not
   directly comparable**: an event timestamp is a 64-bit integer count of
   nanoseconds from a lazily-captured origin, whereas ``MPI_Wtime`` returns
   double-precision seconds from a different origin. The unit (integer
   nanoseconds vs. floating-point seconds) and the zero-point both differ, and
   the MPI standard does not require any relationship between the two.

EVENT TYPES
-----------

Many built-in event types bind to no MPI object: the ``bind`` value returned by
:ref:`MPI_T_event_get_info` is ``MPI_T_BIND_NO_OBJECT``, so a tool passes a NULL
object handle to :ref:`MPI_T_event_handle_alloc` and a single registration
observes every instance. The others are *bound* to a communicator (``bind`` is
``MPI_T_BIND_MPI_COMM``): a tool binds each registration to one specific
communicator and is notified only when *that* communicator is affected. Those
are ``ompi.mpi.communicator_name_set`` and the eighteen point-to-point event
types listed under `Point-to-point events from the ob1 PML`_. See `Binding an
event to a specific object`_ below. The *element layout* described for each event is the ordered sequence of
typed fields each instance carries, read with :ref:`MPI_T_event_read` or copied
with :ref:`MPI_T_event_copy`. The *source* of an instance can be queried in the
callback with :ref:`MPI_T_event_get_source`. The "level" shown is the MPI_T
verbosity level (on the 1-9 scale used by ``ompi_info --level``).

Binding an event to a specific object
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For an event type whose ``bind`` is not ``MPI_T_BIND_NO_OBJECT``, a tool binds
each registration handle to one specific object: it passes the *address of that
object's handle* as the ``obj_handle`` argument of
:ref:`MPI_T_event_handle_alloc`. The registration is then notified only when the
event occurs for that particular object; the event for any other object of the
same class is not delivered to that registration. (To watch several objects, a
tool allocates one registration per object.) For a ``MPI_T_BIND_NO_OBJECT``
event, ``obj_handle`` is ignored.

The bound object is not passed as a callback argument -- the tool already knows
it, having bound to it, and typically records it in the callback's ``user_data``.
A bound event whose payload would otherwise just echo the bound object instead
carries only the minimal data the callback needs; a callback queries any further
detail directly from the object it bound to.

.. note:: Several payloads carry an MPI object's *handle* (a communicator,
   window, error-handler, or session) as a ``uint64`` element. This is an opaque
   token, reported in the MPI ABI representation of the tool that registered the
   callback, and intended for identifying the object and correlating related
   events (for example pairing a "created" event with its "freed"). Do not
   dereference it. Under the Open MPI ABI the value is the C handle the
   application holds; with the (forthcoming) MPI Standard ABI it is that ABI's
   integer handle.

``ompi.mpi.communicator_created``
   Source ``ompi``; level 2. Raised after Open MPI successfully creates a new
   communicator -- for example via :ref:`MPI_Comm_dup`, :ref:`MPI_Comm_split`,
   :ref:`MPI_Comm_create`, the intercommunicator calls, and the communicators
   Open MPI builds internally -- once the communicator is usable. Payload
   (2 elements):

   * ``size`` (``int32``) -- the new communicator's group size.
   * ``handle`` (``uint64``) -- the ``MPI_Comm`` handle value, an opaque token
     for identifying the communicator and pairing this event with its "freed"
     event; it must not be dereferenced.

``ompi.mpi.communicator_freed``
   Source ``ompi``; level 2. Raised while a communicator is being destroyed (for
   example via :ref:`MPI_Comm_free`, or when Open MPI tears down an internal
   communicator), while its handle is still valid. Payload (1 element):

   * ``handle`` (``uint64``) -- the ``MPI_Comm`` handle value; matching it
     against a "created" event pairs creation with destruction.

``ompi.mpi.communicator_name_set``
   Source ``ompi``; level 4. **Bound to a communicator** (``bind`` =
   ``MPI_T_BIND_MPI_COMM``; see `Binding an event to a specific object`_): a tool
   binds a registration to one communicator and is notified only when *that*
   communicator's name is set with :ref:`MPI_Comm_set_name`. Payload (1 element):

   * ``handle`` (``uint64``) -- the ``MPI_Comm`` handle value (the bound
     communicator); an opaque token that must not be dereferenced.

   The new name itself is not in the payload: a callback reads it with
   :ref:`MPI_Comm_get_name` on the communicator it bound to. Open MPI also names
   some predefined and internal communicators, so a registration bound to such a
   communicator may observe those namings too.

``ompi.mpi.initialization``
   Source ``ompi``; level 2. Raised when an MPI instance has been initialized
   and is ready for use, for **both** MPI models: the world model
   (:ref:`MPI_Init` / :ref:`MPI_Init_thread`) and the session model
   (:ref:`MPI_Session_init`), which run through the same internal instance-init
   path. Payload (5 elements):

   * ``model`` (``int32``) -- the MPI model, as an ``OMPI_T_MODEL_*`` value from
     ``<mpi.h>``: ``OMPI_T_MODEL_WORLD`` or ``OMPI_T_MODEL_SESSION``.
   * ``thread_level`` (``int32``) -- the thread-support level the implementation
     provided (e.g. ``MPI_THREAD_MULTIPLE``).
   * ``world_rank`` (``int32``) -- this process' rank in ``MPI_COMM_WORLD``;
     meaningful only for the world model, and ``-1`` for a session (a process
     has no rank until a communicator is derived from a session).
   * ``world_size`` (``int32``) -- the size of ``MPI_COMM_WORLD``; meaningful
     only for the world model, and ``-1`` for a session.
   * ``instance_id`` (``uint64``) -- an opaque token that correlates this event
     with the matching ``ompi.mpi.finalization`` event for the same instance
     (most useful in the session model, where many instances may coexist); it
     must not be dereferenced.

   The world-model event fires during ``MPI_Init`` once ``MPI_COMM_WORLD``
   exists, so a tool must attach before ``MPI_Init`` to observe it.

``ompi.mpi.finalization``
   Source ``ompi``; level 2. Raised when an MPI instance is about to be
   finalized, for both models: the world model (:ref:`MPI_Finalize`) and the
   session model (:ref:`MPI_Session_finalize`). Payload (3 elements):

   * ``model`` (``int32``) -- the MPI model, as an ``OMPI_T_MODEL_*`` value from
     ``<mpi.h>``: ``OMPI_T_MODEL_WORLD`` or ``OMPI_T_MODEL_SESSION``.
   * ``world_rank`` (``int32``) -- this process' rank in ``MPI_COMM_WORLD`` for
     the world model; ``-1`` for a session.
   * ``instance_id`` (``uint64``) -- correlates with the
     ``ompi.mpi.initialization`` event for the same instance.

``ompi.mpi.errhandler_invoked``
   Source ``ompi``; level 4. Raised each time Open MPI invokes an error handler
   -- that is, whenever an MPI operation detects an error and calls the error
   handler attached to the relevant communicator, window, file, or session
   (including the predefined ``MPI_ERRORS_ARE_FATAL`` / ``MPI_ERRORS_RETURN``) --
   before the handler's effect (such as aborting the job) takes place. Payload
   (4 elements):

   * ``err_code`` (``int32``) -- the MPI error code being raised.
   * ``object_type`` (``int32``) -- which kind of MPI object the handler is
     associated with, as an ``MPI_T_BIND_*`` value: ``MPI_T_BIND_NO_OBJECT``
     (a predefined handler, or none), ``MPI_T_BIND_MPI_COMM``,
     ``MPI_T_BIND_MPI_WIN``, ``MPI_T_BIND_MPI_FILE``, or
     ``MPI_T_BIND_MPI_SESSION``.
   * ``errhandler_handle`` (``uint64``) -- the ``MPI_Errhandler`` handle value.
   * ``object_handle`` (``uint64``) -- the handle of the MPI object the handler
     is invoked on, of the kind given by ``object_type``.

   The two handle values are opaque tokens (each ``0`` when not available -- for
   example when an error is routed to a predefined handler before ``MPI_Init``);
   they must not be dereferenced.

``ompi.mpi.win_created``
   Source ``ompi``; level 4. Raised after Open MPI successfully creates a new
   RMA window, for any window flavor (:ref:`MPI_Win_create`,
   :ref:`MPI_Win_allocate`, :ref:`MPI_Win_allocate_shared`, or
   :ref:`MPI_Win_create_dynamic`), once the window is usable. Payload
   (4 elements):

   * ``size`` (``int64``) -- the local window size in bytes; ``0`` for a
     dynamic window.
   * ``disp_unit`` (``int32``) -- the displacement unit.
   * ``flavor`` (``int32``) -- the ``MPI_WIN_FLAVOR_*`` value identifying how the
     window was created.
   * ``handle`` (``uint64``) -- the ``MPI_Win`` handle value, an opaque token for
     identifying the window and pairing this event with its "freed" event.

``ompi.mpi.win_freed``
   Source ``ompi``; level 4. Raised by :ref:`MPI_Win_free`, before the window is
   torn down. Payload (2 elements):

   * ``flavor`` (``int32``) -- the ``MPI_WIN_FLAVOR_*`` value of the window being
     freed.
   * ``handle`` (``uint64``) -- the ``MPI_Win`` handle value.

Point-to-point events from the ob1 PML
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The ``ob1`` PML contributes eighteen event types covering its matching engine
and the lifecycle of a point-to-point request. Every one of them is source
``ompi``, level 4, and **bound to a communicator** (``bind`` =
``MPI_T_BIND_MPI_COMM``; see `Binding an event to a specific object`_), so a
registration observes only traffic on the communicator it was bound to.

Three correlators recur across their payloads:

* ``request`` (``uint64``) -- the address of ob1's internal request structure,
  an opaque token that must never be dereferenced. It ties together the events
  belonging to one request.
* ``frag`` (``uint64``) -- the same, for the fragment holding a queued
  unexpected message. It pairs an ``unexpected_insert`` with the
  ``unexpected_match`` that drains that fragment. The value is **not** globally
  unique within the process: fragments come from a pool, so once
  ``unexpected_match`` has fired that fragment can be recycled and the same
  value reappear for an unrelated message. A tool must retire the token there
  rather than treat it as a lasting identity; the same applies to ``request``
  once the request is freed.
* the *envelope* -- ``source``, ``tag``, ``context_id`` and ``sequence`` (all
  ``int32``) -- used where ob1 has a wire header but no request yet.

``ompi.pml_ob1_message_arrived``
   Envelope. A match header for the bound communicator arrived from a peer.

``ompi.pml_ob1_search_posted_begin``, ``ompi.pml_ob1_search_posted_end``
   Envelope. Bracket the search of the posted-receive queue for a match for
   that arriving message.

``ompi.pml_ob1_search_unexpected_begin``, ``ompi.pml_ob1_search_unexpected_end``
   ``request``. Bracket the search of the unexpected-message queue made on
   behalf of a newly posted receive.

``ompi.pml_ob1_posted_insert``, ``ompi.pml_ob1_posted_remove``
   ``request``. The receive request entered, or left, the posted-receive queue.

``ompi.pml_ob1_posted_match``
   ``request``. An arriving message matched this already-posted request.

``ompi.pml_ob1_unexpected_insert``
   ``frag`` + envelope (5 elements). A message matching no posted receive was
   queued as unexpected.

``ompi.pml_ob1_unexpected_match``
   ``request`` + ``frag`` (2 elements). A later receive matched a queued
   message and drained its fragment; ``frag`` is the token that fragment's
   ``unexpected_insert`` carried. Matching is the only way a fragment leaves
   the queue, so this is also its removal.

``ompi.pml_ob1_transfer_begin``, ``ompi.pml_ob1_transfer``, ``ompi.pml_ob1_transfer_end``
   ``request`` + ``length`` (``int64``). The start, an intermediate fragment or
   RDMA step, and the completion of a request's data movement. On
   ``transfer_end`` for a receive, ``length`` counts the bytes that actually
   reached the user buffer, which is less than the message size on a truncated
   receive.

``ompi.pml_ob1_request_activate``, ``ompi.pml_ob1_request_complete``
   ``request``. The request was activated, and later completed.

``ompi.pml_ob1_request_free``
   ``request``. The user released the request handle, either with
   :ref:`MPI_Request_free` or implicitly when a nonblocking request completed.
   This ends the handle's user-visible lifetime but does not imply the transfer
   finished, since an active request may be freed. It is not raised for
   blocking calls, which expose no handle.

``ompi.pml_ob1_receive_cancel``
   ``request``. The receive request was cancelled.

``ompi.pml_ob1_immediate_send``
   ``peer`` (``int32``), ``tag`` (``int32``), ``length`` (``int64``). A short,
   non-synchronous send that completed straight into the BTL without ever
   allocating a request. It carries the envelope and byte count rather than a
   correlator precisely because there is no request to correlate with, and it
   is the only event such a send produces.

Collective algorithm event
^^^^^^^^^^^^^^^^^^^^^^^^^^

``ompi.coll_algorithm_selected``
   Level 4, bound to a communicator. A collective component chose an algorithm
   for one operation on the communicator; raised after the decision, before the
   algorithm runs. Payload (9 elements): ``request`` (``uint64``, the request of
   a nonblocking collective, 0 for a blocking one), ``msg_size`` (``int64``,
   bytes per process as the decision saw them, 0 if not applicable),
   ``parent_comm`` (``uint64``, see below), ``operation`` (``int32``, order of
   the ``COLLTYPE`` enumeration in ``coll_base_functions.h``: 0 allgather,
   2 allreduce, 3 alltoall, 6 barrier, 7 bcast, 9 gather, 11 reduce,
   15 scatter, ...), ``algorithm`` (``int32``), ``component`` (``int32``: 1 basic,
   2 tuned, 3 han, 4 libnbc, 5 adapt, 6 xhc, 7 acoll, 8 ucc, 9 sm, 10 self,
   11 inter, 0 other), ``comm_size`` (``int32``), ``root`` (``int32``, -1 if
   the operation has none), ``level`` (``int32``).

   ``algorithm`` is the component's own number. For ``tuned`` and ``libnbc`` it
   is the value of the control variable ``coll_<component>_<operation>_algorithm``
   that selects this algorithm, and the enumeration of that control variable
   gives the name. For ``han`` it is the id of the HAN algorithm tables, 0 for
   the default task based algorithm and 255 for the default simple algorithm.
   ``tuned`` does not report algorithm 0 (that value asks for the built-in
   decision, which then reports the final choice). ``libnbc`` reports every operation
   for which it selects among algorithms: ``ibcast``, ``iallreduce``,
   ``ireduce``, ``iallgather``, ``ialltoall``, ``iscan`` and ``iexscan``. For
   ``ialltoall`` the new control variable ``coll_libnbc_ialltoall_algorithm``
   names the algorithms (1 linear, 2 pairwise, 3 dissemination, 4 in_place);
   only 1 and 2 can be forced, 4 is used whenever the send buffer is
   ``MPI_IN_PLACE``. ``basic`` reports its blocking operations with 1 (linear),
   2 (logarithmic) or 3 (inter-communicator). ``adapt`` reports ``ibcast`` and
   ``ireduce`` (and the blocking ``bcast`` and ``reduce``, which use them) with
   the value of its ``adapt_ibcast_algorithm`` / ``adapt_ireduce_algorithm``
   parameter (the tree type) and the request. ``xhc``, ``acoll`` and ``ucc``
   report each blocking operation they handle with 1, because the algorithm
   choice happens inside the component.

   The ``han`` component runs further collectives on helper communicators. Their
   events are delivered to registrations on the user's communicator, with
   ``level`` 1 (inter-node) or 2 (intra-node), ``parent_comm`` set to the user's
   communicator and ``comm_size`` the size of the helper communicator. The ``han``
   decision itself has ``level`` 0.

Request lifetime events
^^^^^^^^^^^^^^^^^^^^^^^

A tool cannot bind to a short-lived request after the call that created it returned: a non-blocking operation can
complete and its request can be released before the tool holds the handle. These two events tell a tool about every
request while it exists. They are not bound to an object.

``ompi.mpi.request_created``, ``ompi.mpi.request_freeing``
   Level 4. Payload (4 elements, as for the request state events below): ``request`` (``uint64``, the
   ``MPI_Request`` handle), ``comm`` (``uint64``), ``kind`` (``int32``: 0 point-to-point send, 1 point-to-point
   receive, 2 collective; -1 if the component that frees the request does not keep it, in which case the kind is
   that of the created event with the same token) and ``flags`` (``int32``, 0x1 persistent). The created event is
   raised when a non-blocking call creates the request or a persistent request is initialized (``MPI_Send_init``
   and so on), the freeing event before the request is released, so that an object-bound variable can still be
   read in the handler; the token is invalid afterwards. A persistent request has one created and one freeing
   event however often it is started; use the request state events for the activations.

   Raised for the requests of non-blocking calls, persistent requests, and the collective requests the ``libnbc``
   component creates. **Not** raised for the point-to-point requests Open MPI posts internally for a collective
   operation (tag below ``MPI_ANY_TAG``; nobody holds their handle, their envelope events still carry the parent
   token), and **not** for the internal requests of blocking calls
   and **not** for an operation that completes inline and returns a shared, pre-completed request (for example a
   one-byte ``MPI_Isend``): that request is not an object of its own, has no unique token, and has no events. A
   tool must accept a request handle it never saw created.

Binding a variable to a request
"""""""""""""""""""""""""""""""

A tool that wants a per-request value follows the pattern the two events make possible: in the handler of
``ompi.mpi.request_created`` it constructs the ``MPI_Request`` handle from the ``request`` element and allocates a
performance variable handle bound to it (``MPI_T_pvar_handle_alloc`` with an ``MPI_T_BIND_MPI_REQUEST`` variable); in
the handler of ``ompi.mpi.request_freeing`` it reads the handle and frees it. The ``ob1`` PML provides
``pml_ob1_request_bytes`` (class size, ``unsigned long long``): the bytes the request has moved; for a completed send
the size of the message. The ``ucx`` PML provides ``pml_ucx_request_bytes`` with the same class and type: the size of
a completed send, the received length of a completed receive, and 0 before completion, because UCX reports no partial
progress of a request. It is a size and not a counter because request objects are recycled, so the value at bind
time can be the one of the previous use. The value is only meaningful until the freeing handler returns. For non-blocking collectives of the ``libnbc`` component the variables ``coll_libnbc_request_messages`` and
``coll_libnbc_request_bytes`` (class counter, ``unsigned long long``, one element per peer of the communicator) count
the messages the request's schedule sent and their bytes. A handle bound in the created handler and read in the freeing
handler gives the internal traffic of that one request although other operations use the communicator meanwhile.
Binding a variable to a request of another kind fails. Other PMLs (``cm``) and collective components do not provide
such variables yet.

Request state events
^^^^^^^^^^^^^^^^^^^^

``ompi.mpi.request_activated``, ``ompi.mpi.request_completed``
   Level 4, bound to a communicator. A request was activated, or completed (all its work is done; raised before
   the request is completed towards the user). Not raised for the point-to-point requests Open MPI posts internally
   for a collective operation (see above). Payload (4 elements): ``request`` (``uint64``, the ``MPI_Request``
   handle, valid from the activated to the completed event of one activation), ``comm`` (``uint64``), ``kind``
   (``int32``: 0 point-to-point send, 1 point-to-point receive, 2 collective, 3 one-sided, 4 I/O, 5 generalized,
   6 partitioned) and ``flags`` (``int32``, 0x1 persistent). Currently raised for non-blocking and persistent
   collective requests of the ``libnbc`` component (kind 2); point-to-point requests report their envelope with the
   events of the next section.

``ompi.mpi.request_cancelled``
   Level 4, bound to a communicator, same four elements. A cancellation of a request was granted: the request will
   complete with the status cancelled (``MPI_Test_cancelled``). Raised for receives of ``ob1`` and for receives and
   sends of ``ucx``; the order of the events of one request is created, activated, cancelled, completed, freeing. Together with
   ``ompi.mpi.request_freeing`` (the freed state) the four events ``request_activated``, ``request_completed``,
   ``request_cancelled`` and ``request_freeing`` cover the request states of the entity set. Not raised for
   persistent requests of ``ucx`` and for requests that cannot be cancelled.

Point-to-point events common to all PMLs
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The ``ob1`` events above describe ob1's matching engine and exist only when ob1
is the PML. Four further event types describe a message from the point of view
of the user program and are raised by every PML that supports them (``ob1`` and
``ucx``). Every one is source ``ompi``, level 4, and bound to a communicator.

``ompi.pml_send_start``, ``ompi.pml_recv_start``
   ``request`` (``uint64``), ``parent`` (``uint64``, the token of the non-blocking collective request on whose behalf the message is sent, 0 if none), ``length``
   (``int64``), ``peer`` (``int32``), ``peer_world`` (``int32``), ``tag``
   (``int32``), ``flags`` (``int32``). A send was issued, or a receive was
   posted. ``peer`` is the destination, or the source of the receive
   (``MPI_ANY_SOURCE`` is possible), as a rank in the bound communicator;
   ``peer_world`` is the same process in ``MPI_COMM_WORLD`` (-1 if unknown).
   ``length`` is the message size of a send and the capacity of the buffer of a
   receive. ``request`` is an opaque token that must never be dereferenced and
   is 0 for an operation without a request. ``flags`` is a bit field: 0x01
   synchronous, 0x02 ready, 0x04 buffered, 0x08 blocking call, 0x10 persistent
   request. A negative ``tag`` marks a message that Open MPI sends internally for
   a collective operation.

``ompi.pml_send_complete``, ``ompi.pml_recv_complete``
   ``request`` (``uint64``), ``length`` (``int64``), ``peer`` (``int32``),
   ``peer_world`` (``int32``), ``tag`` (``int32``), ``flags`` (``int32``). The
   operation completed. For a receive, ``peer`` and ``tag`` are the actual
   source and tag and ``length`` is the number of bytes received. ``flags``:
   0x01 cancelled, 0x02 error, 0x04 truncated.

Memory-release events
^^^^^^^^^^^^^^^^^^^^^

``ompi.mca.memory.patcher.released``
   Source ``ompi.unordered``; level 4. Present only where the ``ompi.unordered``
   source is (see above). It reports memory returned to the operating system, as
   observed by Open MPI's memory-release hooks. Those are provided by the active
   memory component: either "patcher", which intercepts ``munmap``, ``mremap``,
   ``madvise``, ``brk`` / ``sbrk`` shrink, and SysV ``shmdt``; or "ucm", which is
   used instead when the UCX memory event layer has already hooked the C library
   memory functions, and which reports the same releases (plus, for example,
   an ``mmap`` with ``MAP_FIXED`` over an existing mapping). The event keeps the name
   ``patcher`` in both cases. The "kdreg2" component does not see every release,
   so the event is not available when it is the active memory component. Payload
   (2 elements, both ``uint64``):

   * ``count`` -- the number of release operations aggregated since the previous
     delivery.
   * ``bytes`` -- their cumulative size in bytes.

   This event differs from the others in how it is produced and delivered. The
   hook runs *inside* the intercepted call (e.g. ``munmap``), a context where it
   may not lock, allocate, or walk data structures, so it cannot deliver an
   event there. Instead it accumulates ``count`` and ``bytes`` in a lock-free
   sink, and the framework *drains* that sink and delivers one aggregated event
   at the next safe framework operation -- notably a
   :ref:`MPI_T_source_get_timestamp` read of the ``ompi.unordered`` source (and
   also event-handle allocation and free). A registration that has only a
   dropped-event handler (no callback) instead observes each aggregated batch as
   a single dropped event (see :ref:`MPI_T_event_set_dropped_handler`).

   Two consequences follow from relying on these memory hooks. First, the hooks
   are *chunk-level*: they fire only when memory is actually returned to the OS
   (for example a large ``free()`` that unmaps, or a heap-shrinking ``sbrk``),
   not on every ``free()``. Second, the hook cannot distinguish which call
   caused a release, so the payload is a coarse aggregate. A per-API breakdown,
   and capture of the individual freed addresses, are possible future extensions
   but are intentionally not provided here: they would require extending the
   memory-hook interface and, for addresses, allocating memory in a context
   where allocation is unsafe.

.. seealso::
   * :ref:`MPI_T`
   * :ref:`MPI_T_init_thread`
   * :ref:`MPI_T_source_get_num`
   * :ref:`MPI_T_source_get_info`
   * :ref:`MPI_T_source_get_timestamp`
   * :ref:`MPI_T_event_get_num`
   * :ref:`MPI_T_event_get_info`
   * :ref:`MPI_T_event_get_index`
   * :ref:`MPI_T_event_handle_alloc`
   * :ref:`MPI_T_event_register_callback`
   * :ref:`MPI_T_event_get_source`
   * :ref:`MPI_T_event_read`
   * :ref:`MPI_T_event_set_dropped_handler`
