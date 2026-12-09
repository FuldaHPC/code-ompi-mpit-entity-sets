#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-g3l
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
# Campaign G, step 3l (author's request 2026-12-08): large non-blocking collectives on N full nodes, so that Fig. coll
# shows the same operations for 16 B and 1 MiB: osu_iallreduce and osu_ireduce, 512 KiB and 1 MiB (the first size of
# the sweep is not evaluated), 500 iterations after 5000 warm-up as the large operations of F3; UCX rc_x (libnbc uses
# reduce-scatter + allgather/gather here, log P peers per rank), library complete, harness tool-g; base, none, PMPI,
# empty callbacks, attribution; blocked design, 10 rounds. If a run hits RUN_TIMEOUT, the rest of that benchmark is
# skipped.
# submit: sbatch -N <nodes> -t <limit> g3l_large.sbatch          (BENCH="..." restricts the benchmarks)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-g RUN_TIMEOUT=${RUN_TIMEOUT:-900}
R=${R:-10}
CFGS=${CFGS:-"base none@complete pmpi@complete nop@complete attr@complete"}
BENCH=${BENCH:-"osu_ireduce osu_iallreduce"}
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/g3l-n$SLURM_JOB_NUM_NODES-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so > $OUT/TOOL_MD5
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
export MAPBY="--map-by core"
#        benchmark       tag    sizes (first not evaluated)  iterations  warm-up
SPECS="osu_ireduce      large  524288:1048576               500         5000
osu_iallreduce   large  524288:1048576               500         5000"
echo "$SPECS" | while read b tag m i x; do
  case " $BENCH " in *" $b "*) ;; *) continue ;; esac
  f=$OUT/$b-$tag.txt
  blocked $R $CFGS | while read c; do
    run_cfg $c $NP $f $C/$b -m $m -i $i -x $x -f
    rc=$(grep '^### end rc=' $f | tail -1 | sed 's/.*rc=\([0-9]*\).*/\1/')
    if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then echo "### skipped: run hit RUN_TIMEOUT=$RUN_TIMEOUT" >> $f; break; fi
  done
done
for f in $OUT/osu_*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
