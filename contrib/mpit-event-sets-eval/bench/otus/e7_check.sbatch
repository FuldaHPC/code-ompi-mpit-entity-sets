#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e7
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 02:00:00
#SBATCH -o slurm-%x-%j.out
# E7: correctness on Otus. (1) the fork's MPI_T tests (build tree in /tmp, make check + 4 ranks on 2 nodes);
# (2) the minimal tool: attribution of overlapping Iallreduce, internal bytes sent == received, events per operation.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
OUT=$EVAL/results/e7-$SLURM_JOB_ID; mkdir -p $OUT
# --- (2) tool checks
( use_mpi sets; mkdir -p $EVAL/install/micro && mpicc -O2 -o $EVAL/install/micro/overlap $EVAL/bench/micro/overlap.c ) || exit 1
export MAPBY="--map-by ppr:2:node"
for m in alone mixed; do run_cfg attr 4 $OUT/overlap-$m.txt $EVAL/install/micro/overlap $m; done
export MAPBY="--map-by core"
run_cfg attr 384 $OUT/overlap-384-alone.txt $EVAL/install/micro/overlap alone
run_cfg attr 384 $OUT/overlap-384-mixed.txt $EVAL/install/micro/overlap mixed
# --- smoke test of every configuration (one run each, 384 ranks, osu_allreduce and osu_iallreduce)
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
for c in none base pmpi nop attr scorep-prof scorep-trace; do
  run_cfg $c 384 $OUT/smoke.txt $C/osu_allreduce -m 8:65536 -i 200
  run_cfg $c 384 $OUT/smoke-nbc.txt $C/osu_iallreduce -m 8:65536 -i 200
done
# --- (1) library tests
T=/tmp/mpit-e7-$SLURM_JOB_ID; SRC=$EVAL/src/ompi
git -C $SRC worktree add -f --detach $T mpit/request-events-pvars >/dev/null && git -C $T submodule update --init --recursive -q
( cd $T && ./autogen.pl > autogen.log 2>&1 && ./configure --prefix=$T/inst --with-ucx=$EBROOTUCX --with-pmix=internal \
    --with-hwloc=internal --with-prrte=internal --with-libevent=internal --disable-mpi-fortran --disable-sphinx > configure.log 2>&1 \
  && make -j190 > make.log 2>&1 && make install > install.log 2>&1 ) || { echo "build failed"; tail -30 $T/make.log; exit 1; }
for pml in ob1 ucx; do
  ( cd $T/ompi/test/t && OMPI_MCA_pml=$pml make check > $OUT/make-check-$pml.log 2>&1; grep -E "^(# |PASS|FAIL|SKIP|ERROR)" $OUT/make-check-$pml.log | tail -12 )
done
export PATH=$T/inst/bin:$PATH LD_LIBRARY_PATH=$T/inst/lib:${LD_LIBRARY_PATH:-}
for t in mpi_t_event_pml_p2p mpi_t_event_coll_algorithm mpi_t_event_request_state mpi_t_event_request_handle \
         mpi_t_event_request_cancel mpi_t_event_request_pml_state mpi_t_pvar_coll_request; do
  for pml in ob1 ucx; do
    mpirun -np 4 --map-by ppr:2:node --mca pml $pml $T/ompi/test/t/.libs/$t > $OUT/$t-$pml.log 2>&1
    echo "$t $pml rc=$?"
  done
done | tee $OUT/summary.txt
echo done
