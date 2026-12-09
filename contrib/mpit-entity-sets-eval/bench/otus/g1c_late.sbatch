#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Campaign G: f1c_late.sbatch with the library complete (raiseplain + completion of the sets for ucx and libnbc) and the
# harness tool-g; configurations, rounds, and sizes unchanged. Comments below refer to campaign F.
#SBATCH -J mpit-g1c
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 00:30:00
# Campaign F, step 1c (correctness, no timing), 2 full nodes, UCX, final library:
# (a) without lifecycle events a tool can bind a request-bound variable only after MPI_Iallreduce returns: harness
#     tool-g2 (new prefix) in mode attr with MPITL_LATE=1 binds coll_libnbc_request_bytes right after the call, reads it
#     before and after the wait, and attributes the same operations through the parent token in the same run;
# (b) the Score-P prototype against the harness per user call (f1_check.sbatch PART=b, trace kept).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
NP=$((SLURM_JOB_NUM_NODES * 192)); P=$EVAL/src/scorep-proto
OUT=$EVAL/results/g1c-$SLURM_JOB_ID; mkdir -p $OUT
TL=$EVAL/install/tool-g2
[ -e $TL ] && { echo "prefix $TL exists"; exit 1; }
( use_mpi complete; mkdir -p $TL && cp $EVAL/bench/tool/mpitlite.c $EVAL/bench/tool/Makefile $TL/ && make -B -C $TL MPICC=mpicc > $OUT/tool.log 2>&1 ) \
  || { echo "BUILD FAILED: tool-g2"; cat $OUT/tool.log; exit 1; }
md5sum $TL/mpitlite.c | tee $OUT/TOOL_MD5
( use_mpi complete
  export UCX_TLS=self,sm,rc_x UCX_NET_DEVICES=mlx5_0:1 OMPI_MCA_pml=ucx
  T=$EVAL/scratch/g1c-$SLURM_JOB_ID; mkdir -p $T; cd $T
  X="-x UCX_TLS -x UCX_NET_DEVICES -x OMPI_MCA_pml -x PMIX_MCA_gds -x PATH -x LD_LIBRARY_PATH -x OPAL_PREFIX --bind-to core --map-by core"
  for t in test_overlap test_nbc_use; do
    mpicc -O1 -o $t $P/$t.c || exit 1
    echo "== late binding vs. parent token: $t, $NP ranks"
    mpirun -np $NP $X -x LD_PRELOAD=$TL/libmpitlite.so -x MPITL_MODE=attr -x MPITL_LATE=1 ./$t 2>&1 | grep -E "^MPITL (late|attr I)"
  done
  rm -rf $T ) 2>&1 | tee $OUT/late.txt
echo "== (b) Score-P prototype per user call"
PART=b bash $EVAL/bench/otus/g1_check.sbatch
echo "== (a) attribution under han, messages and bytes out = in"
PART=a bash $EVAL/bench/otus/g1_check.sbatch
echo done
