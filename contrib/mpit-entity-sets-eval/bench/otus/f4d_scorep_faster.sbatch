#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-f4d
#SBATCH -p normal
#SBATCH -N 8
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
#SBATCH -t 03:00:00
# Diagnosis (author's request 2026-12-05): why is HPCG with Score-P 0.2-0.6 % faster than without a tool (F4, 8 nodes)?
# Finding before the job: in F4 the Score-P configurations ran on the library "sets" (upstream engine), the reference
# on raiseplain (cfg_lib default; fixed in cfg.sh on 2026-12-05). The job separates the library from Score-P itself.
# HPCG as in F4 on 8 full nodes, blocked design, 5 rounds (application rule). Configurations:
#   none@raiseplain            reference (final library, no tool)
#   none                       library "sets" (upstream engine), no tool            -> library effect alone
#   scorep-prof-ne@sets        Score-P, events off, on "sets" (exactly as in F4)    -> reproduces the effect
#   scorep-prof-ne             Score-P, events off, on the final library            -> Score-P effect alone
#   scorep-nomeas@raiseplain   Score-P loaded, profiling and tracing off
#   off-reserve-touch          the harness (no MPI_T) reserves and touches 512 MiB at load time (SCOREP_TOTAL_MEMORY)
#   off-barrier                MPI_Barrier at the end of MPI_Init
#   off-sleepafter             1 s sleep after MPI_Init (longer initialization)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-f SCOREP_DIR_ALL=scorep-ev3 RUN_TIMEOUT=${RUN_TIMEOUT:-1200}
R=${R:-5}
CFGS=${CFGS:-"none@raiseplain none scorep-prof-ne@sets scorep-prof-ne scorep-nomeas@raiseplain off-reserve-touch@raiseplain off-barrier@raiseplain off-sleepafter@raiseplain"}
N=$SLURM_JOB_NUM_NODES; CORES=$((N * 192))
OUT=$EVAL/results/f4d-n$N-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
export MAPBY="--map-by core"
blocked $R $CFGS | while read c; do
  run_cfg $c $CORES $OUT/hpcg.txt $EVAL/install/hpcg/xhpcg --nx=104 --ny=104 --nz=104 --rt=120; done
echo "hpcg.txt: $(grep -c '^### end rc=0' $OUT/hpcg.txt) ok / $(grep -c '^### end' $OUT/hpcg.txt)"
echo done
