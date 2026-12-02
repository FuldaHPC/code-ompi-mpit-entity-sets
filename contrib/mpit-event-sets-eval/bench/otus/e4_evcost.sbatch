#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e4
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=192
#SBATCH --mem=100G
#SBATCH -t 02:00:00
#SBATCH -o slurm-%x-%j.out
# E4: delivery cost per event and per set, and contention with 1..32 threads (MPI_THREAD_MULTIPLE).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
R=${R:-5}
CFGS=${CFGS:-"none base pmpi nop-p2p nop-request nop-handle nop attr nop@lf1 nop-p2p@lf nop-request@lf nop-handle@lf nop@lf attr@lf none@lf"}
( use_mpi sets; mkdir -p $EVAL/install/micro && mpicc -O2 -pthread -o $EVAL/install/micro/evcost $EVAL/bench/micro/evcost.c ) || exit 1
OUT=$EVAL/results/e4-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
export MAPBY="--map-by ppr:1:node:PE=64"
for nt in ${THREADS:-1 4 16}; do
  shuffled $R $CFGS | while read c; do run_cfg $c 1 $OUT/evcost-t$nt.txt $EVAL/install/micro/evcost 200000 $nt; done
done
echo done
