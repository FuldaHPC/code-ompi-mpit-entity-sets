#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-g4p
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
# Campaign G, step 4p (author's request 2026-12-08): PETSc 3.26.2 as an application with non-blocking collectives for
# Tab. apps, configurations and rounds as g4_apps.sbatch (HPCG): base, none, PMPI, attribution, Score-P with the events
# off and on; blocked design, 5 rounds.
# KSP tutorial ex45 (3D Laplacian, 7-point stencil on a DMDA) with pipelined CG (-ksp_type pipecg: one MPI_Iallreduce
# per iteration, overlapped with the matrix-vector product) and Jacobi; weak scaling with 64^3 points per rank
# (process grid below); 3,000 iterations (no convergence test: -ksp_rtol 1e-50). Figure of merit: KSPSolve time
# (-log_view, max over ranks). Built by g4b_petsc.sbatch against the library complete; base swapped in at run time.
# submit: sbatch -N <nodes> -t <limit> g4p_petsc.sbatch     (nodes: 2, 4, 8, 16)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
module load numlib >/dev/null 2>&1; module load OpenBLAS/0.3.30-GCC-14.3.0
export SCOREP_LIB=complete
export TOOL_DIR=tool-g RUN_TIMEOUT=${RUN_TIMEOUT:-600}
R=${R:-5}
CFGS=${CFGS:-"base none@complete pmpi@complete attr@complete scorep-prof-ne scorep-prof-ev"}
N=$SLURM_JOB_NUM_NODES; NP=$((N * 192))
case $N in 2) PG="8 6 8" ;; 4) PG="8 12 8" ;; 8) PG="8 12 16" ;; 16) PG="16 12 16" ;;
           *) echo "no process grid for $N nodes"; exit 1 ;; esac
set -- $PG
OPTS="-da_grid_x $((64 * $1)) -da_grid_y $((64 * $2)) -da_grid_z $((64 * $3))
      -da_processors_x $1 -da_processors_y $2 -da_processors_z $3
      -ksp_type pipecg -pc_type jacobi -ksp_max_it ${ITS:-3000} -ksp_rtol 1e-50 -ksp_converged_reason -log_view"
OUT=$EVAL/results/g4p-n$N-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so $EVAL/install/${SCOREP_EV_DIR:-scorep-ev2}/PROTOTYPE_MD5 \
       $EVAL/install/petsc/bin/ex45 > $OUT/TOOL_MD5 2>&1
echo "$OPTS" > $OUT/OPTS
export MAPBY="--map-by core"
blocked $R $CFGS | while read c; do run_cfg $c $NP $OUT/petsc.txt $EVAL/install/petsc/bin/ex45 $OPTS; done
echo "petsc.txt: $(grep -c '^### end rc=0' $OUT/petsc.txt) ok / $(grep -c '^### end' $OUT/petsc.txt)"
grep -E "^### cfg|^KSPSolve " $OUT/petsc.txt | sed 's/ cmd=.*//' | paste - - | awk '{print $2, $10}'
echo done
