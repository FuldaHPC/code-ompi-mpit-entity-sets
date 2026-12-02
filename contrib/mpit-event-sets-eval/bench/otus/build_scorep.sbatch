#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-scorep
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH --ntasks-per-node=1
#SBATCH --mem=200G
#SBATCH -t 01:30:00
#SBATCH -o slurm-%x-%j.out
# Rebuild of the minimal tool and Score-P 9.3 against the "sets" library (GOTCHA from the system's 14.2 build: libc only).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
use_mpi sets
I=$EVAL/install; S=$EVAL/src; T=/tmp/mpit-scorep-$SLURM_JOB_ID; mkdir -p $T
GOTCHA=${GOTCHA:?set GOTCHA to an installation of GOTCHA 1.0.8 (module GOTCHA)}
( make -C $EVAL/bench/tool clean >/dev/null; make -C $EVAL/bench/tool MPICC=mpicc > $T/tool.log 2>&1 && mkdir -p $I/tool \
  && cp $EVAL/bench/tool/libmpitlite.so $I/tool/ ) && echo "BUILD OK: tool" || { echo "BUILD FAILED: tool"; cat $T/tool.log; }
grep -i warning $T/tool.log | head
( cd $T && tar xzf $S/scorep-9.3.tar.gz && cd scorep-9.3 && mkdir _build && cd _build \
  && ../configure --prefix=$I/scorep --with-mpi=openmpi --without-shmem --enable-shared --disable-static \
       --with-nocross-compiler-suite=gcc --with-libgotcha=$GOTCHA > ../../scorep.log 2>&1 \
  && make -j96 >> ../../scorep.log 2>&1 && make install >> ../../scorep.log 2>&1 ) \
  && echo "BUILD OK: scorep" || { echo "BUILD FAILED: scorep"; grep -iE "error" $T/scorep.log | tail -20; tail -20 $T/scorep.log; }
cp $T/*.log $EVAL/logs/ 2>/dev/null
ls $I/scorep/bin 2>/dev/null | tr '\n' ' '; echo
$I/scorep/bin/scorep-info config-summary 2>/dev/null | grep -iE "MPI|preload|gotcha|unwind|PAPI" | head -20
