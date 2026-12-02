#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e1
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 03:00:00
#SBATCH -o slurm-%x-%j.out
# E1 + E6 (point-to-point): osu_latency and osu_bw, intra-node (2 ranks, adjacent cores) and inter-node (1 rank per node).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
R=${R:-5}
CFGS=${CFGS:-"none base pmpi nop-p2p nop-request nop-handle nop-coll nop attr nop@lf1 nop@lf attr@lf none@lf scorep-prof scorep-trace"}
OUT=$EVAL/results/e1-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
OSU=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/pt2pt
for place in intra inter; do
  [ $place = intra ] && export MAPBY="--map-by core" || export MAPBY="--map-by ppr:1:node"
  for b in osu_latency osu_bw; do
    shuffled $R $CFGS | while read c; do run_cfg $c 2 $OUT/$b-$place.txt $OSU/$b -m 1:4194304; done
  done
done
echo done
