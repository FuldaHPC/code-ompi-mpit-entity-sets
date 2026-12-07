#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-f0
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 01:30:00
# Campaign F, step 0: builds the harness (tool-f) and Score-P 9.3 with the MPI_T events prototype (scorep-ev), both
# against the final library (raiseplain), into new prefixes; smoke test with 4 ranks on this node (no measurement).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
use_mpi raiseplain
I=$EVAL/install; P=$EVAL/src/scorep-proto; T=/dev/shm/mpit-f0-$SLURM_JOB_ID; mkdir -p $T
GOTCHA=/opt/software/pc2/EB-SW/software/GOTCHA/1.0.8-GCCcore-14.2.0   # as for the earlier Score-P build
SP=${SP:-scorep-ev}; BUILD_TOOL=${BUILD_TOOL:-1}
[ $BUILD_TOOL = 1 ] && [ -e $I/tool-f ] && { echo "prefix $I/tool-f exists"; exit 1; }
[ -e $I/$SP ] && { echo "prefix $I/$SP exists"; exit 1; }
date
[ $BUILD_TOOL = 1 ] && { mkdir -p $T/tool && cp $EVAL/bench/tool/mpitlite.c $EVAL/bench/tool/Makefile $T/tool/ \
  && make -B -C $T/tool MPICC=mpicc > $T/tool.log 2>&1 && mkdir -p $I/tool-f && cp $T/tool/libmpitlite.so $I/tool-f/ \
  && md5sum $EVAL/bench/tool/mpitlite.c > $I/tool-f/SOURCE_MD5 && echo "BUILD OK: tool-f $(cut -c1-12 $I/tool-f/SOURCE_MD5)" \
  || { echo "BUILD FAILED: tool-f"; cat $T/tool.log; exit 1; }
grep -i warning $T/tool.log | head; }
cd $T && tar xzf $EVAL/src/scorep-9.3.tar.gz && cp $P/scorep_mpi_mpit_events.c $P/scorep_mpi_mpit_events.h scorep-9.3/src/adapters/mpi/ \
  && python3 - <<'PY' || { echo "BUILD FAILED: patch"; exit 1; }
p='scorep-9.3/src/adapters/mpi/scorep_mpi_init.c'; s=open(p).read()
a="#include <scorep_mpi_io_mgmt.h>\n"; assert s.count(a)==1
s=s.replace(a,a+'#include "scorep_mpi_mpit_events.c"\n')
a="    deprecate_xnonblock();\n\n    return SCOREP_SUCCESS;"; assert s.count(a)==1
s=s.replace(a,"    deprecate_xnonblock();\n\n    scorep_mpi_mpit_events_init();\n\n    return SCOREP_SUCCESS;")
a="mpi_subsystem_end( void )\n{\n    /* Prevent all further events */\n"; assert s.count(a)==1
s=s.replace(a,"mpi_subsystem_end( void )\n{\n    scorep_mpi_mpit_events_end();\n\n    /* Prevent all further events */\n")
open(p,'w').write(s)
PY
mkdir -p $T/scorep-9.3/_build && cd $T/scorep-9.3/_build \
  && ../configure --prefix=$I/$SP --with-mpi=openmpi --without-shmem --enable-shared --disable-static \
       --with-nocross-compiler-suite=gcc --with-libgotcha=$GOTCHA > $T/scorep.log 2>&1 \
  && make -j96 >> $T/scorep.log 2>&1 && make install >> $T/scorep.log 2>&1 \
  && md5sum $P/scorep_mpi_mpit_events.c > $I/$SP/PROTOTYPE_MD5 && echo "BUILD OK: $SP" \
  || { echo "BUILD FAILED: $SP"; grep -i "error" $T/scorep.log | tail -20; tail -20 $T/scorep.log; cp $T/scorep.log $EVAL/logs/f0-scorep-$SLURM_JOB_ID.log; exit 1; }
# smoke test (function only): harness and Score-P prototype on the overlap test, 4 ranks, UCX shared memory
cd $T && export UCX_TLS=self,sm PMIX_MCA_gds=hash
mpicc -O1 -o plain $P/test_overlap.c && $I/$SP/bin/scorep --nocompiler mpicc -O1 -o sp $P/test_overlap.c || exit 1
MPITL_MODE=attr MPITL_ALGLOG=1 LD_PRELOAD=$I/tool-f/libmpitlite.so mpirun -np 4 -x UCX_TLS -x PMIX_MCA_gds -x MPITL_MODE -x MPITL_ALGLOG -x LD_PRELOAD ./plain 2>&1 | grep "^MPITL"
SCOREP_EXPERIMENT_DIRECTORY=$T/exp SCOREP_ENABLE_TRACING=1 SCOREP_ENABLE_PROFILING=0 SCOREP_MPI_MPIT_EVENTS=1 \
  mpirun -np 4 -x UCX_TLS -x PMIX_MCA_gds -x SCOREP_EXPERIMENT_DIRECTORY -x SCOREP_ENABLE_TRACING -x SCOREP_ENABLE_PROFILING -x SCOREP_MPI_MPIT_EVENTS ./sp > /dev/null 2>&1
echo "scorep rc=$?"; $I/$SP/bin/otf2-print $T/exp/traces.otf2 > $T/tr.txt 2>&1 && python3 $P/summarize.py $T/tr.txt
# profile mode with events on a full node: Score-P unifies its definitions with its own MPI communication at the end
$I/$SP/bin/scorep --nocompiler mpicc -O1 -o spu $P/test_nbc_use.c || exit 1
SCOREP_EXPERIMENT_DIRECTORY=$T/expp SCOREP_ENABLE_TRACING=0 SCOREP_ENABLE_PROFILING=1 SCOREP_MPI_MPIT_EVENTS=1 \
  mpirun -np 192 --bind-to core -x UCX_TLS -x PMIX_MCA_gds -x SCOREP_EXPERIMENT_DIRECTORY -x SCOREP_ENABLE_TRACING -x SCOREP_ENABLE_PROFILING -x SCOREP_MPI_MPIT_EVENTS ./spu > $T/spu.out 2>&1
echo "profile smoke test (192 ranks, events on) rc=$? profile=$(ls $T/expp/profile.cubex 2>/dev/null)"; grep -m3 -i "assert\|fatal" $T/spu.out
cp $T/*.log $EVAL/logs/ 2>/dev/null; date
