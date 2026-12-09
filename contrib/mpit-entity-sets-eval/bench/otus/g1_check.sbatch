#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Campaign G: f1_check.sbatch with the library complete (raiseplain + completion of the sets for ucx and libnbc) and the
# harness tool-g; configurations, rounds, and sizes unchanged. Comments below refer to campaign F.
#SBATCH -J mpit-g1
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 01:00:00
# Campaign F, step 1 (correctness, no timing): 2 full nodes, UCX, final library (complete), harness tool-g.
# (a) attribution under HAN: per operation, messages/bytes sent must equal messages/bytes received; algorithm and
#     component of every decision logged (MPITL_ALGLOG); (b) Score-P prototype (scorep-ev) records the same internal
#     messages, algorithm decisions and request tokens as the harness on the overlap test.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-g MPITL_ALGLOG=1
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/g1-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
P=$EVAL/src/scorep-proto
export MAPBY="--map-by core"
[ "${PART:-ab}" = b ] || for b in osu_allreduce osu_bcast osu_alltoall osu_iallreduce; do
  for m in 8:1024 1048576:1048576; do
    [ $b = osu_alltoall ] && [ $m = 1048576:1048576 ] && m=65536:65536
    run_cfg attr@complete $NP $OUT/$b.txt $C/$b -m $m -i 20 -x 20 -f
  done
done
# (b) Score-P prototype against the harness, same source, same library
[ "${PART:-ab}" = a ] || ( use_mpi complete
  export UCX_TLS=self,sm,rc_x UCX_NET_DEVICES=mlx5_0:1 OMPI_MCA_pml=ucx
  T=$EVAL/scratch/g1-$SLURM_JOB_ID; mkdir -p $T; cd $T   # shared file system: the binaries must be visible on all nodes
  mpicc -O1 -o plain $P/test_overlap.c && $EVAL/install/${SCOREP_EV_DIR:-scorep-ev3}/bin/scorep --nocompiler mpicc -O1 -o sp $P/test_overlap.c || exit 1
  X="-x UCX_TLS -x UCX_NET_DEVICES -x OMPI_MCA_pml -x PMIX_MCA_gds -x PATH -x LD_LIBRARY_PATH -x OPAL_PREFIX --bind-to core --map-by core"
  echo "== harness overlap test, $NP ranks"
  mpirun -np $NP $X -x LD_PRELOAD=$EVAL/install/tool-g/libmpitlite.so -x MPITL_MODE=attr -x MPITL_ALGLOG=1 ./plain 2>&1 | grep "^MPITL"
  mkdir -p $EVAL/scratch; E=$EVAL/scratch/g1-scorep-$SLURM_JOB_ID
  echo "== Score-P prototype overlap test, $NP ranks"
  SCOREP_EXPERIMENT_DIRECTORY=$E SCOREP_ENABLE_TRACING=1 SCOREP_ENABLE_PROFILING=0 SCOREP_MPI_MPIT_EVENTS=1 SCOREP_TOTAL_MEMORY=64M \
    mpirun -np $NP $X -x SCOREP_EXPERIMENT_DIRECTORY -x SCOREP_ENABLE_TRACING -x SCOREP_ENABLE_PROFILING -x SCOREP_MPI_MPIT_EVENTS -x SCOREP_TOTAL_MEMORY ./sp > /dev/null 2>&1
  echo "scorep rc=$?"
  $EVAL/install/${SCOREP_EV_DIR:-scorep-ev3}/bin/otf2-print $E/traces.otf2 > $T/tr.txt 2>&1
  python3 $P/peruser.py $T/tr.txt; python3 $P/summarize.py $T/tr.txt > $T/sum.txt; head -3 $T/sum.txt
  echo "trace bytes: $(du -sb $E | cut -f1)"; mv $E $OUT/scorep-trace; rm -rf $T ) 2>&1 | tee $OUT/scorep.txt
# check (a)
for f in $OUT/osu_*.txt; do
  echo "== $(basename $f): runs ok $(grep -c '^### end rc=0' $f)/$(grep -c '^### end' $f)"
  grep -h "^MPITL attr" $f | awk '{for(i=3;i<=NF;i++){split($i,a,"=");v[a[1]]=a[2]} ok=(v["msgs_out"]==v["msgs_in"] && v["bytes_out"]==v["bytes_in"])?"OK":"MISMATCH"; print "   ",$3,$4,"out",v["msgs_out"]"/"v["bytes_out"],"in",v["msgs_in"]"/"v["bytes_in"],ok}'
  grep -h "^MPITL alg" $f | sort | uniq -c | sed 's/^/    /'
done
echo done
