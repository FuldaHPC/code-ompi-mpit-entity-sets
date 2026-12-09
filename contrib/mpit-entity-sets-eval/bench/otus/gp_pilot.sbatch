#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-gp
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 01:15:00
# Campaign G, pilot: does the completion of the sets for ucx (SEND_COMPLETE of every non-blocking ucx send, including
# the internal messages of collectives) change the results of campaign F? The library of campaign F (raiseplain) and
# the new library (complete) in the same job, on the same nodes, in the same blocked rounds, with the same harness
# (tool-g; it differs from tool-f only in the pull mode, which is not used here). Configurations: no tool, empty
# callbacks, attribution, each on both libraries; 5 rounds. Benchmarks: the cases with the largest share of internal
# messages per operation (16 B Allreduce/Bcast/Iallreduce, 1 KiB Alltoall on 384 ranks), 1 MiB Allreduce as a
# control, and osu_bw between two nodes (non-blocking sends of the application). Sizes, iterations, and warm-up as in
# F3 and F3p. The attribution runs print the events per operation (MPITL lines).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-g RUN_TIMEOUT=${RUN_TIMEOUT:-900}
R=${R:-5}
CFGS=${CFGS:-"none@raiseplain none@complete nop@raiseplain nop@complete attr@raiseplain attr@complete"}
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/gp-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so > $OUT/TOOL_MD5
cat $EVAL/install/raiseplain/GIT_COMMIT $EVAL/install/complete/GIT_COMMIT > $OUT/LIBS
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
export MAPBY="--map-by core"
#        benchmark       tag    sizes (first not evaluated)  iterations  warm-up
SPECS="osu_allreduce    small  8:16                         500         5000
osu_bcast        small  8:16                         500         5000
osu_iallreduce   small  8:16                         500         5000
osu_alltoall     small  512:1024                     100         1000
osu_allreduce    large  524288:1048576               500         5000"
echo "$SPECS" | while read b tag m i x; do
  blocked $R $CFGS | while read c; do run_cfg $c $NP $OUT/$b-$tag.txt $C/$b -m $m -i $i -x $x -f; done
done
P=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/pt2pt
export MAPBY="--map-by ppr:1:node"
blocked $R $CFGS | while read c; do run_cfg $c 2 $OUT/osu_bw.txt $P/osu_bw -m 4:65536; done
for f in $OUT/osu_*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
