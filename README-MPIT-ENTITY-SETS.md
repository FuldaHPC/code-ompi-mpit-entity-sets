# MPI_T entity sets for observing non-blocking MPI operations

This fork of Open MPI (development branch, 6.1.0a1) adds *request-centric MPI_T entity sets*: events and request-bound
performance variables that let a tool attribute the internal messages of a non-blocking collective to the request
that caused them, and see when the request was created, started, completed and freed.
Following the MPI Forum's tools working group, variables and events are called *entities*, and a named group of
entities with defined semantics an *entity set*.
The code is on the branch `mpit/entity-sets`. The tag `mpit-entity-sets-eval-1` (same commit as the older tag
`mpit-event-sets-eval-1`) marks the state of the library that the measurements were made with, based on Open MPI
main of 2026-11-11 (`89b41f785f`). The branch has since been synchronized with Open MPI main of 2026-12-01
(`a7be05b316`); the library's MPI_T unit test, `make check` with ob1 and UCX, and the multi-process tests pass on
both states. The programs and scripts for the measurements are in
`contrib/mpit-entity-sets-eval/` (see "Reproducing the evaluation").

`main` of this fork is unchanged upstream. Everything below refers to `mpit/entity-sets`.

## What is added

Four entity sets; their events are registered through the standard MPI_T events interface (MPI-5.0, Sect. 15.3.8):

| Set | Events | Raised when |
|---|---|---|
| `p2p` | `ompi.pml_send_start`, `ompi.pml_recv_start`, `ompi.pml_send_complete`, `ompi.pml_recv_complete` | a point-to-point message starts or completes, whatever the PML (ob1, UCX); messages sent for a collective carry a negative tag and the token of the collective request (`parent`) |
| `request` | `ompi.mpi.request_created`, `ompi.mpi.request_activated`, `ompi.mpi.request_completed`, `ompi.mpi.request_cancelled`, `ompi.mpi.request_freeing` | the lifetime and state changes of a request; the token is the `MPI_Request` handle, valid from `created` to `freeing` |
| `handle` | `ompi.mpi.communicator_created`, `ompi.mpi.communicator_freed` | communicators appear and disappear |
| `coll` | `ompi.coll_algorithm_selected` | a collective component picks an algorithm (tuned, han, basic, adapt, xhc, acoll, ucc) |

Request-bound performance variables (for example `pml_ob1_request_bytes`) can be bound inside the `created` callback and
read inside the `freeing` callback, which the library raises before it releases the request. Without these
events a tool can bind to a request only after the call that created it has returned (MPI-4.1, Sect. 15.3.2:
the object handle must be valid as an argument of another MPI call), by which time an eager message may be sent and
the request completed and freed.

Further changes:

* A lock-free delivery path (`opal/mca/base/mca_base_event_dispatch.c`): raising an event reads an immutable snapshot
  of the registrations, takes no lock, and keeps the events of one source ordered.
* Internal requests of collectives raise no lifetime events (no tool can hold their handle); their `p2p` events are raised.
* A default event clock that reads the CPU's time-stamp counter, if it is invariant (MCA parameter
  `mca_base_event_fast_clock`, default 1; 0 uses `clock_gettime`).
* Raising an event costs a load and a predicted branch when nobody listens.

`ompi_info --event` lists the events of an installation. The reference page is `docs/man-openmpi/man3/MPI_T_Events.3.rst`.
The changelog entry is in `docs/release-notes/changelog/v6.1.x.rst`.

## Building

Like any Open MPI build from a git clone (see `docs/developers/building-open-mpi.rst`). The evaluation used:

```sh
git clone https://github.com/FuldaHPC/code-ompi-mpit-entity-sets.git ompi && cd ompi
git checkout mpit-entity-sets-eval-1     # or the branch mpit/entity-sets
git submodule update --init --recursive
./autogen.pl
./configure --prefix=$PREFIX --with-ucx=$UCX_DIR \
    --with-pmix=internal --with-hwloc=internal --with-prrte=internal --with-libevent=internal \
    --disable-mpi-fortran --disable-sphinx
make -j && make install
```

Used compilers and libraries: GCC 14.3, UCX 1.19.0, Python 3.13, Autotools 2025-05-27.
For the ob1 PML no UCX is needed.

## Tests

Unit test of the event engine (no MPI launch):

```sh
make -C test/support libsupport.a
cd test/util && make mca_base_event_test && ./mca_base_event_test
```

It checks delivery and payloads, dropped-event accounting, timestamp ordering, the selection of the callback safety level,
concurrent raising while another thread allocates and frees handles, object binding, and the default clock.

MPI_T tests (single process, both PMLs):

```sh
cd ompi/test/t
OMPI_MCA_pml=ob1 make check
OMPI_MCA_pml=ucx make check
```

Multi-process tests of the new events and variables (4 ranks, two per node), after `make install` and
`make -C ompi/test/t check TESTS=` (this builds the programs without running them):

```sh
for t in mpi_t_event_pml_p2p mpi_t_event_coll_algorithm mpi_t_event_request_state mpi_t_event_request_handle \
         mpi_t_event_request_cancel mpi_t_event_request_pml_state mpi_t_pvar_coll_request; do
  for pml in ob1 ucx; do
    mpirun -np 4 --map-by ppr:2:node --mca pml $pml ompi/test/t/.libs/$t
  done
done
```

Each test checks exact values: for example that the number of requests seen in `created` equals those seen in `freeing`,
that two overlapping non-blocking collectives are attributed separately, and that the bytes sent for a collective
equal the bytes received.

## Using the events

Register a callback on an event with `MPI_T_event_handle_alloc` and read its elements with `MPI_T_event_read`
or `MPI_T_event_copy`. `contrib/mpit-entity-sets-eval/bench/tool/mpitlite.c` is a complete small tool (a PMPI library) that
does this. The sequence is:

1. `MPI_T_init_thread`; find the events by name with `MPI_T_event_get_index`.
2. Register on the communicator (`MPI_T_BIND_MPI_COMM`) when it appears (`communicator_created`).
3. In `request_created`, allocate a performance-variable handle for the request; read it in `request_freeing` and free it there.
4. Attribute the messages with the `parent` element of the `p2p` start events.

## Reproducing the evaluation

The measurement programs, job scripts and analysis scripts are in
[`contrib/mpit-entity-sets-eval/`](contrib/mpit-entity-sets-eval/README.md) on this branch. They build this library (tag `mpit-entity-sets-eval-1`), the same library without the changes
(`main` at commit `89b41f785f`), the tool, and the benchmarks, and runs the experiments of the paper.

## Branches

| Branch | Content |
|---|---|
| `mpit/entity-sets` | the state described here |
| `mpit/pml-common-events`, `mpit/coll-events`, `mpit/coll-nbc-events`, `mpit/request-entity-pvars`, `mpit/entity-dispatch-lockfree`, `mpit/entity-fastclock` | the same work in the order it was developed; each contains its predecessors |
| `mpit/entity-defer` | an experiment (deferred delivery inside blocking collectives) that did not pay off; not part of the evaluated library |

License: that of Open MPI (`LICENSE`).
