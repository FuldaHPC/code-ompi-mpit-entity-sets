# Open MPI

> **This is a fork of Open MPI with request-centric MPI_T entity sets.**
> The branch `mpit/entity-sets` adds request lifecycle and state events, a
> point-to-point envelope with a parent token, a collective
> algorithm-selection event, request-bound performance variables, and a
> cheaper event delivery path. What was added, how to build it, and how to
> run the tests and the evaluation is described in
> [README-MPIT-ENTITY-SETS.md](README-MPIT-ENTITY-SETS.md). The evaluated
> state is the tag `mpit-entity-sets-eval-1`. Everything below is the
> unchanged README of Open MPI.

[The Open MPI Project](https://www.open-mpi.org/) is an open source
implementation of the [Message Passing Interface (MPI)
specification](https://www.mpi-forum.org/docs/) that is developed and
maintained by a consortium of academic, research, and industry
partners.  Open MPI is therefore able to combine the expertise,
technologies, and resources from all across the High Performance
Computing community in order to build the best MPI library available.
Open MPI offers advantages for system and software vendors,
application developers and computer science researchers.

## Official documentation

The Open MPI documentation can be viewed in the following ways:

1. Online at https://docs.open-mpi.org/
1. In self-contained (i.e., suitable for local viewing, without an
   internet connection) in official distribution tarballs under
   `docs/_build/html/index.html`.

## Building the documentation locally

The source code for Open MPI's docs can be found in the Open MPI Git
repository under the `docs` folder.

Developers who clone the Open MPI Git repository will not have the
HTML documentation and man pages by default; it must be built.
Instructions for how to build the Open MPI documentation can be found
here:
https://docs.open-mpi.org/en/main/developers/prerequisites.html#sphinx-and-therefore-python.
