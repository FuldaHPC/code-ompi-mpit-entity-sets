#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-build
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH -t 02:00:00
#SBATCH -o slurm-%x-%j.out
# Builds upstream main at the fork point ("base") and the first version of the sets ("sets", branch mpit/request-entity-pvars, commit 10af6564c6) with identical options,
# in node-local /tmp, and installs them to $EVAL/install/{base,sets}.
set -euo pipefail
source $MPIT_EVAL/bench/otus/env.sh
SRC=$EVAL/src/ompi
build() {   # build <name> <git rev>
  local name=$1 rev=$2 tree=/tmp/mpit-$1-$SLURM_JOB_ID
  ( cd "$tree" && ./autogen.pl > autogen.log 2>&1 \
    && ./configure --prefix=$EVAL/install/$name --with-ucx=$EBROOTUCX \
         --with-pmix=internal --with-hwloc=internal --with-prrte=internal --with-libevent=internal \
         --disable-mpi-fortran --disable-sphinx > configure.log 2>&1 \
    && make -j48 > make.log 2>&1 && make install > install.log 2>&1 ) \
    || { echo "BUILD FAILED: $name"; tail -40 $tree/*.log; return 1; }
  git -C "$tree" rev-parse HEAD > $EVAL/install/$name/GIT_COMMIT
  $EVAL/install/$name/bin/ompi_info --parsable | grep -E "^(ompi:version:full|mca:pml:|mca:coll:)" | head -30 > $EVAL/install/$name/OMPI_INFO
  echo "BUILD OK: $name $(cat $EVAL/install/$name/GIT_COMMIT)"
}
date
# worktrees one after the other (git locks), builds in parallel
for nr in base:89b41f785f sets:10af6564c6; do
  t=/tmp/mpit-${nr%%:*}-$SLURM_JOB_ID; rm -rf "$t"
  git -C $SRC worktree add -f --detach "$t" "${nr#*:}" >/dev/null
  git -C "$t" submodule update --init --recursive -q
done
build base 89b41f785f &
build sets 10af6564c6 &
wait
date
