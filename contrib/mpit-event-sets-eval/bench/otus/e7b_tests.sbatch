#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e7b
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 01:00:00
#SBATCH -o slurm-%x-%j.out
# E7 part 1b: the fork's multi-process MPI_T tests on 4 ranks over 2 nodes. Build tree node-local, installation on
# /scratch so that the remote daemons find it.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
OUT=$EVAL/results/e7b-$SLURM_JOB_ID; mkdir -p $OUT
T=/dev/shm/mpit-e7b-$SLURM_JOB_ID; P=$EVAL/install/sets-tests; SRC=$EVAL/src/ompi
git -C $SRC worktree add -f --detach $T mpit/request-events-pvars >/dev/null && git -C $T submodule update --init --recursive -q
( cd $T && ./autogen.pl > autogen.log 2>&1 && ./configure --prefix=$P --with-ucx=$EBROOTUCX --with-pmix=internal \
    --with-hwloc=internal --with-prrte=internal --with-libevent=internal --disable-mpi-fortran --disable-sphinx > configure.log 2>&1 \
  && make -j190 > make.log 2>&1 && make install > install.log 2>&1 && make -C ompi/test/t -j32 check TESTS= > check-build.log 2>&1 ) \
  || { echo "build failed"; tail -30 $T/*.log; exit 1; }
export PATH=$P/bin:$PATH LD_LIBRARY_PATH=$P/lib:${LD_LIBRARY_PATH:-} OPAL_PREFIX=$P
mkdir -p $P/tests && cp $T/ompi/test/t/.libs/mpi_t_* $P/tests/ 2>/dev/null
for t in mpi_t_event_pml_p2p mpi_t_event_coll_algorithm mpi_t_event_request_state mpi_t_event_request_handle \
         mpi_t_event_request_cancel mpi_t_event_request_pml_state mpi_t_pvar_coll_request; do
  for pml in ob1 ucx; do
    mpirun -np 4 --map-by ppr:2:node --mca pml $pml -x LD_LIBRARY_PATH -x PATH -x OPAL_PREFIX $P/tests/$t > $OUT/$t-$pml.log 2>&1
    echo "$t $pml rc=$? $(grep -ciE 'fail' $OUT/$t-$pml.log) fail-lines"
  done
done | tee $OUT/summary.txt
rm -rf $T
