#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Campaign G: f3_coll.sbatch with the library complete (raiseplain + completion of the sets for ucx and libnbc) and the
# harness tool-g; configurations, rounds, and sizes unchanged. Comments below refer to campaign F.
#SBATCH -J mpit-g3
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
# Campaign F, step 3: collectives on N full nodes (N >= 2, HAN decides), final library (complete), harness tool-g.
# Small and large sizes in separate sweeps; the first size of each sweep is not evaluated. Blocked design, 10 rounds,
# 500 iterations (Alltoall 100) after ten times as many warm-up iterations. The attr runs print the internal messages
# per operation, from which the added time per internal message is computed.
# submit: sbatch -N <nodes> -t <limit> f3_coll.sbatch   (nodes: 2, 4, 8, 16)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-g RUN_TIMEOUT=${RUN_TIMEOUT:-900}
R=${R:-10}
CFGS=${CFGS:-"base none@complete pmpi@complete nop@complete attr@complete"}
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/g3-n$SLURM_JOB_NUM_NODES-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so > $OUT/TOOL_MD5
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
export MAPBY="--map-by core"
#        benchmark       tag    sizes (first not evaluated)  iterations  warm-up
SPECS="osu_allreduce    small  8:16                         500         5000
osu_allreduce    large  524288:1048576               500         5000
osu_bcast        small  8:16                         500         5000
osu_bcast        large  524288:1048576               500         5000
osu_iallreduce   small  8:16                         500         5000
osu_alltoall     small  512:1024                     100         1000"
echo "$SPECS" | while read b tag m i x; do
  blocked $R $CFGS | while read c; do run_cfg $c $NP $OUT/$b-$tag.txt $C/$b -m $m -i $i -x $x -f; done
done
for f in $OUT/osu_*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
