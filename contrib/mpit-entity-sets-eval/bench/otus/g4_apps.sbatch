#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Campaign G: f4_apps.sbatch with the library complete (raiseplain + completion of the sets for ucx and libnbc) and the
# harness tool-g; configurations, rounds, and sizes unchanged. Comments below refer to campaign F.
#SBATCH -J mpit-g4
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
# Campaign F, step 4: applications on full nodes, final library (complete), harness tool-g, Score-P 9.3 with the
# MPI_T events prototype (scorep-ev2) with events off (scorep-prof-ne) and on (scorep-prof-ev). Blocked design, 5 rounds.
#   hpcg:   all cores, local grid 104^3, --rt=120;   lulesh: 12^3 = 1,728 ranks = 9 full nodes, -s 40 -i 300
#   is:     NPB IS class D, 1,024 ranks balanced over the nodes (partial nodes; e.g. 8 nodes x 128)
# submit: APPS=hpcg sbatch -N <n> -t <limit> f4_apps.sbatch;  APPS=lulesh sbatch -N 9 ... (also called from f34.sbatch)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export SCOREP_LIB=complete
export TOOL_DIR=tool-g RUN_TIMEOUT=${RUN_TIMEOUT:-1200}
R=${R:-5}
APPS=${APPS:-hpcg}
CFGS=${CFGS:-"base none@complete pmpi@complete attr@complete scorep-prof-ne scorep-prof-ev"}
N=$SLURM_JOB_NUM_NODES; CORES=$((N * 192))
OUT=$EVAL/results/g4-n$N-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so $EVAL/install/${SCOREP_EV_DIR:-scorep-ev2}/PROTOTYPE_MD5 > $OUT/TOOL_MD5 2>&1
export MAPBY="--map-by core"
for a in $APPS; do case $a in
  hpcg)   blocked $R $CFGS | while read c; do
            run_cfg $c $CORES $OUT/hpcg.txt $EVAL/install/hpcg/xhpcg --nx=104 --ny=104 --nz=104 --rt=120; done ;;
  lulesh) [ $CORES -eq 1728 ] || { echo "lulesh needs exactly 9 nodes (12^3 ranks)"; continue; }
          blocked $R $CFGS | while read c; do
            run_cfg $c 1728 $OUT/lulesh.txt $EVAL/install/lulesh/lulesh2.0 -s 40 -i 300; done ;;
  is)     # NPB IS class D: powers of two only, at most 1,024 ranks -> partial nodes (author decision 2026-12-05);
          # balanced over the nodes so that han decides; dc_x because one rc_x connection per peer exceeded the adapter
          [ $((1024 % N)) -eq 0 ] || { echo "is needs a node count that divides 1024"; continue; }
          ( export UCX_TLS=self,sm,dc_x MAPBY="--map-by ppr:$((1024 / N)):node"
            blocked $R $CFGS | while read c; do
              run_cfg $c 1024 $OUT/is.txt timeout 600 $EVAL/install/npb/is.D.x; done ) ;;
esac; done
for f in $OUT/*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
