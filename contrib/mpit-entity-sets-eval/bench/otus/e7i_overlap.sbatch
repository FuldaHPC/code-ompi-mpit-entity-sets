#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e7i
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 00:20:00
#SBATCH -o slurm-%x-%j.out
# E7I: repetition of E7G (attribution of overlapping non-blocking collectives, libnbc Iallreduce, adapt Ibcast/Ireduce)
# with the harness actually rebuilt from source (E7G/E7H copied a stale libmpitlite.so that make kept). Harness with
# token binding from REQUEST_CREATED. A second build with -DMPITL_DEBUG runs the adapt mixed cases and prints
# anomalies (entries finishing with alg events != 1, tokens reused while live, CREATED outside a call).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
OUT=$EVAL/results/e7i-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
P=$EVAL/install/fastclock
export PATH=$P/bin:$PATH LD_LIBRARY_PATH=$P/lib:${LD_LIBRARY_PATH:-} OPAL_PREFIX=$P
mkdir -p $OUT/tool $OUT/tool-dbg
cp $EVAL/bench/tool/mpitlite.c $EVAL/bench/tool/Makefile $OUT/tool/
cp $EVAL/bench/tool/mpitlite.c $EVAL/bench/tool/Makefile $OUT/tool-dbg/
make -B -C $OUT/tool MPICC=mpicc >/dev/null 2>&1 || { echo "tool build failed"; exit 1; }
make -B -C $OUT/tool-dbg MPICC=mpicc CFLAGS="-O2 -g -Wall -fPIC -DMPITL_DEBUG" >/dev/null 2>&1 || { echo "dbg build failed"; exit 1; }
[ "$(strings $OUT/tool-dbg/libmpitlite.so | grep -c MPITL_DBG)" -gt 0 ] || { echo "dbg build has no debug code"; exit 1; }
md5sum $OUT/tool/libmpitlite.so $OUT/tool-dbg/libmpitlite.so $EVAL/bench/tool/libmpitlite.so
mpicc -O2 -o $OUT/overlap $EVAL/bench/micro/overlap.c || exit 1
run() { # np map pml op mode lib tag
  local np=$1 map=$2 pml=$3 op=$4 m=$5 lib=$6 tag=$7 extra=""
  [ $op != iallreduce ] && extra="--mca coll_adapt_priority 100"
  local X="-x LD_LIBRARY_PATH -x PATH -x OPAL_PREFIX ${PMIX_MCA_gds:+-x PMIX_MCA_gds} -x LD_PRELOAD=$lib -x MPITL_MODE=attr -x MPITL_SETS=all"
  local log=$OUT/$np-$pml-$op-$m$tag.log
  timeout 300 mpirun -np $np $map --mca pml $pml $extra $X $OUT/overlap $m $op < /dev/null > $log 2>&1
  echo "np=$np $pml $op $m$tag rc=$? $(grep -h -E '^MPITL attr (Iallreduce|Ibcast|Ireduce) ' $log | cut -c1-200)"
}
{
for layout in "4:--map-by ppr:2:node" "384:--map-by core --bind-to core"; do np=${layout%%:*}; map=${layout#*:}
  for pml in ob1 ucx; do
    [ $np = 384 ] && [ $pml = ob1 ] && continue   # ob1 between nodes runs over btl/uct DC, which fails at 384 ranks
    for op in iallreduce ibcast ireduce; do
      for m in alone mixed; do run $np "$map" $pml $op $m $OUT/tool/libmpitlite.so ""; done
    done
  done
done
echo "== debug build, adapt mixed"
for layout in "4:--map-by ppr:2:node:ob1" "4:--map-by ppr:2:node:ucx" "384:--map-by core --bind-to core:ucx"; do
  np=${layout%%:*}; rest=${layout#*:}; map=${rest%:*}; pml=${rest##*:}
  for op in ibcast ireduce; do
    run $np "$map" $pml $op mixed $OUT/tool-dbg/libmpitlite.so "-dbg"
    log=$OUT/$np-$pml-$op-mixed-dbg.log
    grep -h MPITL_DBG $log | awk '{print $3}' | sort | uniq -c
    grep -h MPITL_DBG $log | head -8
  done
done
} | tee $OUT/summary.txt
echo done
