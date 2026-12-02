#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-deps
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH --ntasks-per-node=1
#SBATCH --mem=200G
#SBATCH -t 02:00:00
#SBATCH -o slurm-%x-%j.out
# (Score-P is built by build_scorep.sbatch.)
# Builds everything on top of the "sets" library: the minimal tool, OSU 7.5, NPB IS, HPCG, LULESH.
# Benchmarks are compiled once; the "base" library is swapped in at run time (same ABI).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
use_mpi sets
I=$EVAL/install; S=$EVAL/src; T=/tmp/mpit-deps-$SLURM_JOB_ID; mkdir -p $T
ok() { echo "BUILD OK: $1"; }; fail() { echo "BUILD FAILED: $1"; tail -30 "$2"; }
date
( make -C $EVAL/bench/tool MPICC=mpicc > $T/tool.log 2>&1 && mkdir -p $I/tool && cp $EVAL/bench/tool/libmpitlite.so $I/tool/ ) \
  && ok tool || fail tool $T/tool.log
( cd $T && tar xzf $S/osu-micro-benchmarks-7.5.tar.gz && cd osu-micro-benchmarks-7.5 \
  && ./configure CC=mpicc CXX=mpicxx --prefix=$I/osu > ../osu.log 2>&1 && make -j32 >> ../osu.log 2>&1 && make install >> ../osu.log 2>&1 ) \
  && ok osu || fail osu $T/osu.log
( cd $T && tar xzf $S/NPB3.4.3.tar.gz && cd NPB3.4.3/NPB3.4-MPI && cp config/make.def.template config/make.def \
  && sed -i -e 's|^MPICC.*|MPICC = mpicc|' -e 's|^MPIFC.*|MPIFC = false|' config/make.def \
  && for c in C D; do make IS CLASS=$c > ../../npb-$c.log 2>&1 || exit 1; done && mkdir -p $I/npb && cp bin/is.* $I/npb/ ) \
  && ok npb-is || fail npb-is $T/npb-D.log
( cd $T && cp -r $S/hpcg hpcg && mkdir hpcg/build && cd hpcg/build \
  && sed -e 's|^CXX .*|CXX = mpicxx|' -e 's|^CXXFLAGS .*|CXXFLAGS = $(HPCG_DEFS) -O3 -march=native|' ../setup/Make.Linux_MPI > ../setup/Make.Otus \
  && ../configure Otus > ../../hpcg.log 2>&1 && make -j32 >> ../../hpcg.log 2>&1 && mkdir -p $I/hpcg && cp bin/xhpcg $I/hpcg/ ) \
  && ok hpcg || fail hpcg $T/hpcg.log
( cd $T && cp -r $S/LULESH lulesh && cd lulesh \
  && make CXX="mpicxx -DUSE_MPI=1" CXXFLAGS="-O3 -march=native -DUSE_OMP=0 -I." LDFLAGS="-O3" > ../lulesh.log 2>&1 \
  && mkdir -p $I/lulesh && cp lulesh2.0 $I/lulesh/ ) \
  && ok lulesh || fail lulesh $T/lulesh.log
cp $T/*.log $EVAL/logs/ 2>/dev/null
date
