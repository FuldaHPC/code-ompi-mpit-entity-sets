#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-f2
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=192
#SBATCH --mem=100G
#SBATCH -t 01:30:00
# Campaign F, step 2: delivery cost per event and per set for the steps of the delivery path (upstream engine = sets,
# lock-free = lf, fast clock = fastclock, final = raiseplain), 1/4/16 threads; blocked design, 10 rounds; harness tool-f.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-f
R=${R:-10}
CFGS=${CFGS:-"none pmpi nop nop-p2p nop-request nop-handle nop@lf nop-p2p@lf nop-request@lf nop-handle@lf nop@fastclock nop-p2p@fastclock nop-request@fastclock nop-handle@fastclock none@raiseplain nop@raiseplain nop-p2p@raiseplain nop-request@raiseplain nop-handle@raiseplain attr@raiseplain"}
( use_mpi sets; mkdir -p $EVAL/install/micro && mpicc -O2 -pthread -o $EVAL/install/micro/evcost $EVAL/bench/micro/evcost.c ) || exit 1
OUT=$EVAL/results/f2-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so > $OUT/TOOL_MD5
export MAPBY="--map-by ppr:1:node:PE=64"
for nt in ${THREADS:-1 4 16}; do
  blocked $R $CFGS | while read c; do run_cfg $c 1 $OUT/evcost-t$nt.txt $EVAL/install/micro/evcost 200000 $nt; done
done
for f in $OUT/evcost-t*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
