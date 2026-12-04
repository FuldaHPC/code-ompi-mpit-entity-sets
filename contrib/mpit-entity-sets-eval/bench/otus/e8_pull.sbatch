#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e8
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 01:00:00
#SBATCH -o slurm-%x-%j.out
# E8 (optional measurements of 2026-12-04), final library with fast clock:
#  (a) cost of the pull path: request-bound performance variables bound in REQUEST_CREATED and read/freed in
#      REQUEST_FREEING (harness mode pull, new prefix install/tool-pull), against none / PMPI / attribution:
#      osu_bw with ob1 (pml_ob1_request_bytes) intra- and inter-node, osu_iallreduce with libnbc (per-peer
#      coll_libnbc_request_bytes) on 192 ranks;
#  (b) delivery cost per event under full load: evcost with 1 and with 192 processes on one node (every core raises
#      events), none vs empty callbacks, with the mean core clock from /proc/cpuinfo during each run
#      (cause of the in-situ cost per send of the Bcast);
#  (c) lifetime test with 10^6 operations per rank (final release, as E7F with 200,000).
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
R=${R:-5}
OUT=$EVAL/results/e8-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
OSU=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi
TP=$EVAL/install/tool-pull
[ -e $TP ] && { echo "$TP exists, not overwriting"; exit 1; }
mkdir -p $TP && cp $EVAL/bench/tool/mpitlite.c $EVAL/bench/tool/Makefile $TP/
( use_mpi fastclock; make -B -C $TP MPICC=mpicc > $OUT/tool-build.log 2>&1 ) || { echo "tool build failed"; cat $OUT/tool-build.log; exit 1; }
md5sum $TP/mpitlite.c $TP/libmpitlite.so | tee $OUT/tool.md5

echo "== sanity: pull binds and reads ob1 and libnbc requests"
( export PML=ob1 MAPBY="--map-by core"; run_cfg pull@fastclock 2 $OUT/sanity.txt $OSU/pt2pt/osu_bw -m 8:8 -i 1000 -x 100 )
( export MAPBY="--map-by core"; run_cfg pull@fastclock 192 $OUT/sanity.txt $OSU/collective/osu_iallreduce -m 8:8 -i 100 -x 10 )
grep "MPITL pull" $OUT/sanity.txt
ok=$(grep "MPITL pull" $OUT/sanity.txt | awk '{for(i=1;i<=NF;i++){split($i,a,"="); v[a[1]]=a[2]} if (v["binds"]>0 && v["bind_fail"]==0 && v["read_fail"]==0) n++} END{print n+0}')
[ "$ok" = 2 ] || { echo "sanity failed ($ok of 2 runs ok)"; exit 1; }

echo "== (a) pull path"
for place in intra inter; do
  [ $place = intra ] && M="--map-by core" || M="--map-by ppr:1:node"
  shuffled $R none pmpi attr@fastclock pull@fastclock | while read c; do
    ( export PML=ob1 MAPBY="$M"; run_cfg $c 2 $OUT/osu_bw-ob1-$place.txt $OSU/pt2pt/osu_bw -m 1:65536 )
  done
done
shuffled $R none pmpi attr@fastclock pull@fastclock | while read c; do
  ( export MAPBY="--map-by core"; run_cfg $c 192 $OUT/osu_iallreduce.txt $OSU/collective/osu_iallreduce -m 1:1024 -i 500 -x 5000 -f )
done

echo "== (b) delivery cost per event under full load"
( use_mpi fastclock; mpicc -O2 -pthread -o $OUT/evcost $EVAL/bench/micro/evcost.c ) || exit 1
md5sum $EVAL/bench/micro/evcost.c | tee -a $OUT/tool.md5
freq_start() { ( while :; do awk '/^cpu MHz/ {s += $4; n++} END {if (n) printf "%.0f\n", s / n}' /proc/cpuinfo; sleep 0.2; done ) > $OUT/freq.tmp 2>/dev/null & FP=$!; }
freq_stop() { kill $FP 2>/dev/null; wait $FP 2>/dev/null
  echo "### freq_mhz_mean=$(awk '{s += $1; n++} END {if (n) printf "%.0f", s / n}' $OUT/freq.tmp) samples=$(wc -l < $OUT/freq.tmp)" >> $1; }
for np in 1 192; do
  shuffled $R none nop@fastclock | while read c; do
    freq_start
    ( export MAPBY="--map-by core"; run_cfg $c $np $OUT/evcost-np$np.txt $OUT/evcost 20000000 1 )
    freq_stop $OUT/evcost-np$np.txt
  done
done

echo "== (c) lifetime test, 10^6 operations per rank, final release"
P=$EVAL/install/final-tests
for pml in ob1 ucx; do
  ( use_mpi final-tests
    timeout 1800 mpirun -np 4 --map-by ppr:2:node --mca pml $pml -x LD_LIBRARY_PATH -x PATH -x OPAL_PREFIX \
      ${PMIX_MCA_gds:+-x PMIX_MCA_gds} $P/tests/mpi_t_event_request_handle 1000000 < /dev/null > $OUT/lifetime1M-$pml.log 2>&1
    echo "lifetime 1e6 $pml rc=$? $(grep -h -E 'RESULT|reads in freeing|requests were real' $OUT/lifetime1M-$pml.log | sort | uniq -c | tr -s ' ' | tr '\n' ';')" )
done

echo "== summary"
for f in osu_bw-ob1-intra osu_bw-ob1-inter osu_iallreduce evcost-np1 evcost-np192; do
  echo "$f: $(grep -c '^### end rc=0' $OUT/$f.txt) runs ok, $(grep -c '^### end' $OUT/$f.txt) runs"
done
grep -h "freq_mhz_mean" $OUT/evcost-np*.txt | sort | uniq -c | head
echo done
