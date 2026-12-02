#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-lf
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 02:00:00
#SBATCH -o slurm-%x-%j.out
# Lock-free dispatch (branch mpit/event-dispatch-lockfree): release build -> install/lf (measurements),
# debug build -> install/lf-dbg; tests: test/util (event engine unit test), ompi/test/t (MPI_T suite), multi-threaded stress.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
SRC=$EVAL/src/ompi; OUT=$EVAL/results/lf-$SLURM_JOB_ID; mkdir -p $OUT
build() {   # build <name> <extra configure args>
  local name=$1 t=/dev/shm/mpit-$1-$SLURM_JOB_ID; shift
  ( cd $t && ./autogen.pl > autogen.log 2>&1 && ./configure --prefix=$EVAL/install/$name --with-ucx=$EBROOTUCX \
      --with-pmix=internal --with-hwloc=internal --with-prrte=internal --with-libevent=internal \
      --disable-mpi-fortran --disable-sphinx "$@" > configure.log 2>&1 \
    && make -j60 > make.log 2>&1 && make install > install.log 2>&1 ) \
    && { git -C $t rev-parse HEAD > $EVAL/install/$name/GIT_COMMIT; echo "BUILD OK: $name"; } \
    || { echo "BUILD FAILED: $name"; grep -B2 -A6 -E "error:" $t/make.log | head -60; tail -20 $t/configure.log; return 1; }
}
# lf1: lock-free dispatch only (5373711caa); lf: plus no lifetime events for internal requests (branch tip)
for nr in lf1:5373711caa lf:mpit/event-dispatch-lockfree lf-dbg:mpit/event-dispatch-lockfree; do
  n=${nr%%:*}; t=/dev/shm/mpit-$n-$SLURM_JOB_ID; rm -rf $t
  git -C $SRC worktree add -f --detach $t ${nr#*:} >/dev/null && git -C $t submodule update --init --recursive -q
done
build lf1 & build lf & build lf-dbg --enable-debug & wait
grep -E "warning:" /dev/shm/mpit-lf-$SLURM_JOB_ID/make.log | grep mca_base_event | head
T=/dev/shm/mpit-lf-dbg-$SLURM_JOB_ID
echo "== unit test of the event engine (debug)"
( cd $T/test/util && make check TESTS=mca_base_event_test > $OUT/unit.log 2>&1; grep -E "^(PASS|FAIL|ERROR|# )" $OUT/unit.log | head; grep -E "FAIL" $T/test/util/mca_base_event_test.log | head -20 )
for pml in ob1 ucx; do
  echo "== MPI_T suite (debug, $pml)"
  ( cd $T/ompi/test/t && OMPI_MCA_pml=$pml make check > $OUT/suite-$pml.log 2>&1; grep -E "^# (TOTAL|PASS|SKIP|FAIL|ERROR)" $OUT/suite-$pml.log; grep -E "^(FAIL|ERROR):" $OUT/suite-$pml.log )
done
echo "== multi-threaded stress with the tool (debug and release)"
for n in lf-dbg lf; do
  ( use_mpi $n; mpicc -O2 -pthread -o $OUT/lf_stress-$n $EVAL/bench/micro/lf_stress.c
    make -C $EVAL/bench/tool clean >/dev/null; make -C $EVAL/bench/tool MPICC=mpicc >/dev/null 2>&1; mkdir -p $EVAL/install/tool-$n; cp $EVAL/bench/tool/libmpitlite.so $EVAL/install/tool-$n/
    for mode in nop attr; do
      for nt in 2 8 32; do
        mpirun -np 1 --bind-to none -x LD_PRELOAD=$EVAL/install/tool-$n/libmpitlite.so -x MPITL_MODE=$mode -x MPITL_SETS=all \
          -x PATH -x LD_LIBRARY_PATH -x OPAL_PREFIX $OUT/lf_stress-$n 20000 $nt 2000 < /dev/null 2>&1 | grep -E "LFSTRESS|MPITL (mode|event ompi.mpi.communicator)|rror|ssert" | head -5
      done
    done )
done
# restore the tool build for the "sets" library
( use_mpi sets; make -C $EVAL/bench/tool clean >/dev/null; make -C $EVAL/bench/tool MPICC=mpicc >/dev/null 2>&1 && cp $EVAL/bench/tool/libmpitlite.so $EVAL/install/tool/ )
echo "== tool attribution check with lf (release), 192 ranks"
( source $EVAL/bench/otus/cfg.sh; use_mpi lf; export MAPBY="--map-by core"
  mpicc -O2 -o $OUT/overlap $EVAL/bench/micro/overlap.c
  for m in alone mixed; do mpirun -np 192 --bind-to core --map-by core --mca pml ucx -x LD_PRELOAD=$EVAL/install/tool-lf/libmpitlite.so -x MPITL_MODE=attr \
     -x PATH -x LD_LIBRARY_PATH -x OPAL_PREFIX $OUT/overlap $m < /dev/null 2>&1 | grep -E "OVERLAP|MPITL attr"; done )
rm -rf /dev/shm/mpit-lf1-$SLURM_JOB_ID /dev/shm/mpit-lf-$SLURM_JOB_ID /dev/shm/mpit-lf-dbg-$SLURM_JOB_ID
echo done
