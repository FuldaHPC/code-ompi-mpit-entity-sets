#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e9
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 02:30:00
#SBATCH -o slurm-%x-%j.out
# E9: raise announcements without atomics when single-threaded (commit COMMIT on top of the measured release
# 29ea663d31). Builds the release and a debug build into new prefixes, runs the correctness tests of E7F (multi-process
# library tests, lifetime test, single-process MPI_T tests, engine unit test, multi-threaded stress test with the
# tool), and measures the new stage against the release on one node: collectives as in E2h, the root of a Bcast
# (bcastdiag), the send loop (sendcache), and the delivery cost per event with 1 and 4 threads (evcost, as E4).
# submit: sbatch --export=ALL,COMMIT=<commit> e9_raiseplain.sbatch
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
COMMIT=${COMMIT:?set COMMIT}
OUT=$EVAL/results/e9-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
SRC=$EVAL/src/ompi
for n in raiseplain raiseplain-dbg; do [ -e $EVAL/install/$n ] && { echo "prefix $EVAL/install/$n exists"; exit 1; }; done
check_files 8000
build() {   # build <name> <extra configure args>
  local name=$1 t=/dev/shm/mpit-$1-$SLURM_JOB_ID; shift
  ( cd $t && ./autogen.pl > autogen.log 2>&1 && ./configure --prefix=$EVAL/install/$name --with-ucx=$EBROOTUCX \
      --with-pmix=internal --with-hwloc=internal --with-prrte=internal --with-libevent=internal \
      --disable-mpi-fortran --disable-sphinx "$@" > configure.log 2>&1 \
    && make -j90 > make.log 2>&1 && make install > install.log 2>&1 ) \
    && { git -C $t rev-parse HEAD > $EVAL/install/$name/GIT_COMMIT; echo "BUILD OK: $name"; } \
    || { echo "BUILD FAILED: $name"; grep -B2 -A6 -E "error:" $t/make.log | head -60; tail -20 $t/configure.log; return 1; }
}
for n in raiseplain raiseplain-dbg; do
  t=/dev/shm/mpit-$n-$SLURM_JOB_ID; rm -rf $t
  git -C $SRC worktree add -f --detach $t $COMMIT >/dev/null && git -C $t submodule update --init --recursive -q
done
build raiseplain & p1=$!; build raiseplain-dbg --enable-debug & p2=$!
wait $p1; r1=$?; wait $p2; r2=$?
{ echo "commit $(git -C /dev/shm/mpit-raiseplain-$SLURM_JOB_ID rev-parse --short HEAD)"
  echo "== warnings in the changed files"
  grep -h -E "warning:" /dev/shm/mpit-raiseplain*-$SLURM_JOB_ID/make.log \
    | grep -E "mca_base_event_dispatch|create_join|init_thread|ompi_mpit_register_events" | sort -u | head; } | tee $OUT/summary.txt
[ $r1 -eq 0 ] && [ $r2 -eq 0 ] || { echo "build failed"; exit 1; }
REL=$EVAL/install/raiseplain; DBG=$EVAL/install/raiseplain-dbg
X="-x LD_LIBRARY_PATH -x PATH -x OPAL_PREFIX ${PMIX_MCA_gds:+-x PMIX_MCA_gds}"
withlib() { local P=$1; shift; ( export PATH=$P/bin:$PATH LD_LIBRARY_PATH=$P/lib:${LD_LIBRARY_PATH:-} OPAL_PREFIX=$P; "$@" ); }

echo "== U: engine unit test and make check" | tee -a $OUT/summary.txt
for b in rel:$REL dbg:$DBG; do n=${b%%:*}; P=${b#*:}; t=/dev/shm/mpit-raiseplain$([ $n = dbg ] && echo -dbg)-$SLURM_JOB_ID
  withlib $P bash -c "cd $t && make -C test/support libsupport.a >/dev/null 2>&1 && make -C test/util mca_base_event_test >/dev/null 2>&1 && test/util/mca_base_event_test" > $OUT/U-$n-unit.log 2>&1
  echo "$n unit rc=$? $(grep -h RESULT $OUT/U-$n-unit.log)"
  for pml in ob1 ucx; do
    withlib $P bash -c "cd $t && OMPI_MCA_pml=$pml make -C ompi/test/t check" > $OUT/U-$n-check-$pml.log 2>&1
    echo "$n make-check $pml rc=$? $(grep -E '^# (PASS|FAIL|ERROR|SKIP):' $t/ompi/test/t/test-suite.log | tr '\n' ' ')"
  done
  mkdir -p $OUT/bin-$n; cp $t/ompi/test/t/.libs/mpi_t_* $OUT/bin-$n/
done | tee -a $OUT/summary.txt

echo "== A: multi-process library tests and lifetime test" | tee -a $OUT/summary.txt
for b in rel:$REL dbg:$DBG; do n=${b%%:*}; P=${b#*:}
  for tt in mpi_t_event_pml_p2p mpi_t_event_coll_algorithm mpi_t_event_request_state mpi_t_event_request_handle \
            mpi_t_event_request_cancel mpi_t_event_request_pml_state mpi_t_pvar_coll_request; do
    for pml in ob1 ucx; do
      withlib $P timeout 600 mpirun -np 4 --map-by ppr:2:node --mca pml $pml $X $OUT/bin-$n/$tt < /dev/null > $OUT/A-$n-$tt-$pml.log 2>&1
      echo "$n $tt $pml rc=$? $(grep -h 'RESULT' $OUT/A-$n-$tt-$pml.log | sort | uniq -c | tr -s ' ' | tr '\n' ';')"
    done
  done
  for pml in ob1 ucx; do
    withlib $P timeout 1800 mpirun -np 4 --map-by ppr:2:node --mca pml $pml $X $OUT/bin-$n/mpi_t_event_request_handle 1000000 < /dev/null > $OUT/A-$n-lifetime1M-$pml.log 2>&1
    echo "$n lifetime 1e6 $pml rc=$? $(grep -h -E 'RESULT|reads in freeing' $OUT/A-$n-lifetime1M-$pml.log | sort | uniq -c | tr -s ' ' | tr '\n' ';')"
  done
done | tee -a $OUT/summary.txt

echo "== C: multi-threaded stress test with the tool" | tee -a $OUT/summary.txt
for b in rel:$REL dbg:$DBG; do n=${b%%:*}; P=${b#*:}
  mkdir -p $OUT/tool-$n; cp $EVAL/bench/tool/mpitlite.c $EVAL/bench/tool/Makefile $OUT/tool-$n/
  withlib $P bash -c "make -B -C $OUT/tool-$n MPICC=mpicc >/dev/null 2>&1 && mpicc -O2 -pthread -o $OUT/lf_stress-$n $EVAL/bench/micro/lf_stress.c"
  for mode in nop attr; do for nt in 2 8 32; do
    withlib $P mpirun -np 1 --bind-to none $X -x LD_PRELOAD=$OUT/tool-$n/libmpitlite.so -x MPITL_MODE=$mode -x MPITL_SETS=all \
      $OUT/lf_stress-$n 20000 $nt 2000 < /dev/null > $OUT/C-$n-$mode-$nt.log 2>&1
    echo "$n $mode threads=$nt rc=$? $(grep -h LFSTRESS $OUT/C-$n-$mode-$nt.log)"
  done; done
done | tee -a $OUT/summary.txt

echo "== M: measurements on one node (release vs. raiseplain)" | tee -a $OUT/summary.txt
R=${R:-5}
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
( use_mpi fastclock; mpicc -O2 -o $OUT/bcastdiag $EVAL/bench/micro/bcastdiag.c && mpicc -O2 -o $OUT/sendcache $EVAL/bench/micro/sendcache.c \
  && mpicc -O2 -pthread -o $OUT/evcost $EVAL/bench/micro/evcost.c ) || exit 1
md5sum $EVAL/bench/micro/{bcastdiag,sendcache,evcost}.c | tee -a $OUT/summary.txt
export MAPBY="--map-by core"
declare -A ARGS=(
  [osu_allreduce]="-m 8:65536 -i 500 -x 5000 -f"
  [osu_bcast]="-m 8:65536 -i 500 -x 5000 -f"
  [osu_alltoall]="-m 8:1024 -i 100 -x 1000 -f"
  [osu_iallreduce]="-m 1:1024 -i 500 -x 5000 -f"
)
for b in osu_allreduce osu_bcast osu_alltoall osu_iallreduce; do
  shuffled $R none nop@fastclock nop@raiseplain attr@fastclock attr@raiseplain | while read c; do
    run_cfg $c 192 $OUT/$b.txt $C/$b ${ARGS[$b]}
  done
done
shuffled $R none nop-p2p@fastclock nop-p2p@raiseplain | while read c; do run_cfg $c 192 $OUT/bcastdiag-default.txt $OUT/bcastdiag 20000 16; done
( export OMPI_MCA_coll_tuned_use_dynamic_rules=1 OMPI_MCA_coll_tuned_bcast_algorithm=1
  export EXTRA_MPIRUN="-x OMPI_MCA_coll_tuned_use_dynamic_rules -x OMPI_MCA_coll_tuned_bcast_algorithm"
  shuffled $R none nop-p2p@fastclock nop-p2p@raiseplain | while read c; do run_cfg $c 192 $OUT/bcastdiag-1.txt $OUT/bcastdiag 20000 8; done )
for P in 1 191; do
  shuffled $R none nop-p2p@fastclock nop-p2p@raiseplain | while read c; do run_cfg $c 192 $OUT/sendcache-p$P.txt $OUT/sendcache 20000 $P; done
done
export MAPBY="--map-by ppr:1:node:PE=64"
for nt in 1 4; do
  shuffled $R none nop@fastclock nop@raiseplain | while read c; do run_cfg $c 1 $OUT/evcost-t$nt.txt $OUT/evcost 2000000 $nt; done
done
for f in $OUT/osu_*.txt $OUT/bcastdiag-*.txt $OUT/sendcache-*.txt $OUT/evcost-*.txt; do
  echo "$(basename $f): $(grep -c '^### end rc=0' $f) runs ok, $(grep -c '^### end' $f) runs"
done | tee -a $OUT/summary.txt
for n in raiseplain raiseplain-dbg; do git -C $SRC worktree remove --force /dev/shm/mpit-$n-$SLURM_JOB_ID 2>/dev/null; done
echo done
