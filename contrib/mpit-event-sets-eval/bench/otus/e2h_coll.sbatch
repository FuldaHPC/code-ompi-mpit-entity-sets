#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e2h
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 04:00:00
#SBATCH -o slurm-%x-%j.out
# E2 again between nodes, with PMIX_MCA_gds=hash (env.sh): the runs before 2026-11-23 had the busy UCX async thread
# of PMIx gds/shmem3 in every process (found by bisecting Open MPI main). 5 repetitions instead of 3; nop@lf1 only matters on one
# node (breakdown of Fig. 5) and runs only there.
# Warm-up 10 times longer than in E2: the first milliseconds after MPI_Init are slow, and with E2's short warm-up
# the first message sizes of each sweep fell into that phase (diagnosis runs; Alltoall
# 8 B 33.8 instead of 22.2 us; Score-P's longer initialization partly skipped the phase and looked faster).
# submit: sbatch -N <nodes> e2h_coll.sbatch   (nodes: 1, 2, 4, 16)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
echo "PMIX_MCA_gds=$PMIX_MCA_gds"
R=${R:-5}
CFGS=${CFGS:-"none base pmpi nop attr nop@lf attr@lf scorep-prof scorep-trace"}
[ $SLURM_JOB_NUM_NODES -eq 1 ] && CFGS="$CFGS nop@lf1"
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/e2h-n$SLURM_JOB_NUM_NODES-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
export MAPBY="--map-by core"
declare -A ARGS=(
  [osu_allreduce]="-m 8:1048576 -i 500 -x 5000 -f"
  [osu_bcast]="-m 8:1048576 -i 500 -x 5000 -f"
  [osu_alltoall]="-m 8:1024 -i 100 -x 1000 -f"
  [osu_iallreduce]="-m 8:1048576 -i 200 -x 2000 -f"
  [osu_ibcast]="-m 8:1048576 -i 200 -x 2000 -f"
)
for b in osu_allreduce osu_bcast osu_alltoall osu_iallreduce osu_ibcast; do
  shuffled $R $CFGS | while read c; do run_cfg $c $NP $OUT/$b.txt $C/$b ${ARGS[$b]}; done
done
echo done
