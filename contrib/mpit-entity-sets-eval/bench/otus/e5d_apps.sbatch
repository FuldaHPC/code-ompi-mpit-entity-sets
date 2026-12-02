#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e5d
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
#SBATCH -t 04:30:00
#SBATCH -o slurm-%x-%j.out
# E5 again with PMIX_MCA_gds=hash (env.sh), replacing E5/E5b/E5c (all ran with the busy UCX async thread).
#   HPCG on all cores; LULESH on the largest cube without -q (prints its timer and FOM);
#   NPB IS class D on 1024 ranks (the benchmark's maximum) with dc_x (rc_x QP creation fails at 1024 ranks).
# APPS selects the applications. submit: sbatch -N 16 e5d_apps.sbatch;  APPS=hpcg sbatch -N 4 e5d_apps.sbatch
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
echo "PMIX_MCA_gds=$PMIX_MCA_gds"
R=${R:-3}
APPS=${APPS:-"hpcg lulesh is"}
CFGS=${CFGS:-"none base pmpi attr attr@lf scorep-prof scorep-trace"}
N=$SLURM_JOB_NUM_NODES; CORES=$((N * 192))
OUT=$EVAL/results/e5d-n$N-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
k=1; while [ $(((k + 1) ** 3)) -le $CORES ]; do k=$((k + 1)); done; LNP=$((k ** 3))
INP=1024
echo "nodes=$N cores=$CORES lulesh_np=$LNP is_np=$INP apps=$APPS"
for a in $APPS; do case $a in
  hpcg)   export MAPBY="--map-by core"
          shuffled $R $CFGS | while read c; do
            run_cfg $c $CORES $OUT/hpcg.txt $EVAL/install/hpcg/xhpcg --nx=104 --ny=104 --nz=104 --rt=120; done ;;
  lulesh) export MAPBY="--map-by ppr:$(((LNP + N - 1) / N)):node"
          shuffled $R $CFGS | while read c; do
            run_cfg $c $LNP $OUT/lulesh.txt $EVAL/install/lulesh/lulesh2.0 -s 40 -i 300; done ;;
  is)     ( export UCX_TLS=self,sm,dc_x MAPBY="--map-by ppr:$((INP / N)):node"
          shuffled $R $CFGS | while read c; do
            run_cfg $c $INP $OUT/is.txt timeout 600 $EVAL/install/npb/is.D.x; done ) ;;
esac; done
echo done
