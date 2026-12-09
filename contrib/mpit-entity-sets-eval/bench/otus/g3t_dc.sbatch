#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-g3t
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
# Campaign G, step 3t (test, author's request 2026-12-08): do OSU Ialltoall and Iallgather run on N >= 4 nodes with
# the UCX transport dc_x instead of rc_x, and how long does one operation take? With rc_x, libnbc's linear algorithms
# connect every pair of ranks and run out of queue pairs on 4 nodes (job 4708848). One round, no tool and attribution,
# few iterations; the result decides the iterations and time limits of the measurement.
# submit: sbatch -N <nodes> -t <limit> g3t_dc.sbatch
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-g RUN_TIMEOUT=${RUN_TIMEOUT:-300}
export UCX_TLS=${UCX_TLS:-self,sm,dc_x}
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/g3t-n$SLURM_JOB_NUM_NODES-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so > $OUT/TOOL_MD5
echo "UCX_TLS=$UCX_TLS" > $OUT/ENV
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
export MAPBY="--map-by core"
#        benchmark       tag    sizes       iterations  warm-up
SPECS="osu_ialltoall    small  512:1024    20          10
osu_iallgather   small  8:16        20          10"
echo "$SPECS" | while read b tag m i x; do
  for c in none@complete attr@complete; do run_cfg $c $NP $OUT/$b-$tag.txt $C/$b -m $m -i $i -x $x -f; done
done
for f in $OUT/osu_*.txt; do
  echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"
  awk '/^### cfg/{c=$2; s=$6} /^### end/{split(s,a,"="); split($3,b,"="); printf "  %s %.0f s\n", c, b[2]-a[2]}' $f
done
echo done
