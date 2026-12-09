#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Campaign G: f3p_p2p.sbatch with the library complete (raiseplain + completion of the sets for ucx and libnbc) and the
# harness tool-g; configurations, rounds, and sizes unchanged. Comments below refer to campaign F.
#SBATCH -J mpit-g3p
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 01:00:00
# Campaign F, step 3p: point-to-point between two nodes (one rank per node), UCX, final library, harness tool-g.
# osu_latency and osu_bw, sizes 4 B..64 KiB (4 B is the first size and not evaluated; 8 B and 64 KiB are reported),
# OSU default iterations; base, none, PMPI, empty callbacks, attribution; blocked design, 10 rounds.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-g
R=${R:-10}
export PULL_TOOL=$EVAL/install/tool-g/libmpitlite.so
CFGS=${CFGS:-"base none@complete pmpi@complete nop@complete attr@complete pull@complete"}
OUT=$EVAL/results/g3p-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so > $OUT/TOOL_MD5
P=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/pt2pt
export MAPBY="--map-by ppr:1:node"
for b in osu_latency osu_bw; do
  blocked $R $CFGS | while read c; do run_cfg $c 2 $OUT/$b.txt $P/$b -m 4:65536; done
done
for f in $OUT/*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
