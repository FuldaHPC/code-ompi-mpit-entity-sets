#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-g4b
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
#SBATCH -t 01:30:00
# Campaign G, step 4b (author's request 2026-12-08): an application with non-blocking collectives for Tab. apps.
# (1) Build PETSc 3.26.2 (C only, release, OpenBLAS) against the library complete and its KSP tutorial ex45 (3D
#     Laplacian on a DMDA); the base library is swapped in at run time (same ABI), as for the other applications.
# (2) Test on 2 nodes: pipelined CG (-ksp_type pipecg, one MPI_Iallreduce per iteration) with Jacobi, 64^3 points per
#     rank, without a tool and with attribution: run time, KSPSolve time, Iallreduce calls and events per second.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
module load numlib >/dev/null 2>&1; module load OpenBLAS/0.3.30-GCC-14.3.0
I=$EVAL/install; P=$I/petsc; T=/dev/shm/petsc-$SLURM_JOB_ID; mkdir -p $T $EVAL/logs
OUT=$EVAL/results/g4b-$SLURM_JOB_ID; mkdir -p $OUT
date
( use_mpi complete
  cd $T && tar xzf $EVAL/src/petsc-3.26.2.tar.gz && cd petsc-3.26.2 \
  && ./configure --prefix=$P --with-mpi-dir=$I/complete --with-debugging=0 --with-fc=0 --with-cxx=0 --with-x=0 \
       --with-shared-libraries=1 --with-blaslapack-dir=$EBROOTOPENBLAS COPTFLAGS="-O3 -march=native" \
       > $T/configure.log 2>&1 \
  && make PETSC_DIR=$T/petsc-3.26.2 PETSC_ARCH=arch-linux-c-opt -j64 > $T/make.log 2>&1 \
  && make PETSC_DIR=$T/petsc-3.26.2 PETSC_ARCH=arch-linux-c-opt install > $T/install.log 2>&1 \
  && mkdir -p $P/bin \
  && mpicc -O3 -march=native -o $P/bin/ex45 src/ksp/ksp/tutorials/ex45.c -I$P/include -L$P/lib -Wl,-rpath,$P/lib \
       -lpetsc > $T/ex45.log 2>&1 ) \
  && echo "BUILD OK: petsc $(ls $P/lib/libpetsc.so*)" \
  || { echo "BUILD FAILED"; for f in $T/*.log; do echo "== $f"; tail -25 $f; done; cp $T/*.log $EVAL/logs/; exit 1; }
cp $T/*.log $EVAL/logs/ 2>/dev/null
ldd $P/bin/ex45 | grep -E "libmpi|libpetsc|openblas"
date
# (2) test: 2 nodes = 384 ranks as an 8 x 6 x 8 process grid with 64^3 points each
export TOOL_DIR=tool-g RUN_TIMEOUT=900 MAPBY="--map-by core"
md5sum $I/$TOOL_DIR/libmpitlite.so > $OUT/TOOL_MD5
OPTS="-da_grid_x 512 -da_grid_y 384 -da_grid_z 512 -da_processors_x 8 -da_processors_y 6 -da_processors_z 8
      -ksp_type pipecg -pc_type jacobi -ksp_max_it 500 -ksp_rtol 1e-50 -ksp_converged_reason -log_view"
for c in none@complete attr@complete; do run_cfg $c 384 $OUT/petsc-test.txt $P/bin/ex45 $OPTS; done
grep -E "^### |KSP Object|DIVERGED|CONVERGED|^KSPSolve |^MatMult |^VecReduceArith|^VecReduceComm|Time \(sec\):|MPITL call|MPITL event ompi.mpi.request_created|MPITL attr" $OUT/petsc-test.txt
date
