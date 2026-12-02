#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-bfastclk
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 02:00:00
#SBATCH -o slurm-%x-%j.out
# Timestamps from the CPU tick counter (branch mpit/entity-fastclock, commit 29ea663d31, on top of lf):
# release build -> install/fastclock, debug build -> install/fastclock-dbg; unit test, MPI_T suite (ob1, ucx),
# and a comparison with lf: same event counts and the same attribution with the tool.
# Fails (exit 1) if a build or a test fails, so that the dependent measurement does not start.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
SRC=$EVAL/src/ompi; OUT=$EVAL/results/bfastclk-$SLURM_JOB_ID; mkdir -p $OUT
check_files 4000
build() {   # build <name> <extra configure args>
  local name=$1 t=/dev/shm/mpit-$1-$SLURM_JOB_ID; shift
  ( cd $t && ./autogen.pl > autogen.log 2>&1 && ./configure --prefix=$EVAL/install/$name --with-ucx=$EBROOTUCX \
      --with-pmix=internal --with-hwloc=internal --with-prrte=internal --with-libevent=internal \
      --disable-mpi-fortran --disable-sphinx "$@" > configure.log 2>&1 \
    && make -j90 > make.log 2>&1 && make install > install.log 2>&1 ) \
    && { git -C $t rev-parse HEAD > $EVAL/install/$name/GIT_COMMIT; echo "BUILD OK: $name"; } \
    || { echo "BUILD FAILED: $name"; grep -B2 -A6 -E "error:" $t/make.log | head -60; tail -20 $t/configure.log; return 1; }
}
for n in fastclock fastclock-dbg; do
  t=/dev/shm/mpit-$n-$SLURM_JOB_ID; rm -rf $t
  git -C $SRC worktree add -f --detach $t 29ea663d31 >/dev/null && git -C $t submodule update --init --recursive -q
done
build fastclock & p1=$!; build fastclock-dbg --enable-debug & p2=$!
wait $p1; r1=$?; wait $p2; r2=$?
echo "== warnings in the changed files"
grep -h -E "warning:" /dev/shm/mpit-fastclock-$SLURM_JOB_ID/make.log /dev/shm/mpit-fastclock-dbg-$SLURM_JOB_ID/make.log \
  | grep -E "mca_base_event|pml_base_events|/c/[a-z_]+\.c" | sort -u | head -20
fail=0; [ $r1 -eq 0 ] && [ $r2 -eq 0 ] || fail=1
T=/dev/shm/mpit-fastclock-dbg-$SLURM_JOB_ID
if [ $fail -eq 0 ]; then
  echo "== unit test of the event engine (debug)"
  ( make -C $T/test/support libsupport.a > $OUT/unit.log 2>&1 && cd $T/test/util && make mca_base_event_test >> $OUT/unit.log 2>&1 && ./mca_base_event_test > $OUT/unit-test.log 2>&1 ); u=$?
  L=$OUT/unit-test.log
  grep -E "^FAIL" $L | head -20
  echo "passed: $(grep -c "^PASS" $L)"; grep -E "default clock" $L
  [ $u -eq 0 ] || { echo "UNIT TEST FAILED"; fail=1; }
  for pml in ob1 ucx; do
    echo "== MPI_T suite (debug, $pml)"
    ( cd $T/ompi/test/t && OMPI_MCA_pml=$pml make check > $OUT/suite-$pml.log 2>&1 ); s=$?
    grep -E "^# (TOTAL|PASS|SKIP|FAIL|ERROR)" $OUT/suite-$pml.log; grep -E "^(FAIL|ERROR):" $OUT/suite-$pml.log
    [ $s -eq 0 ] || { echo "SUITE FAILED ($pml)"; fail=1; }
  done
fi
if [ $fail -eq 0 ]; then
  echo "== same events and same attribution as lf (release, 192 ranks, tool built against sets)"
  source $EVAL/bench/otus/cfg.sh
  C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
  export MAPBY="--map-by core"
  mpicc_lf=$EVAL/install/lf/bin/mpicc
  $mpicc_lf -O2 -o $OUT/overlap $EVAL/bench/micro/overlap.c
  for lib in lf fastclock; do
    for b in osu_bcast osu_allreduce osu_alltoall; do
      run_cfg nop@$lib 192 $OUT/count-$lib.txt $C/$b -m 8:1024 -i 200 -x 20 -f
    done
    for m in alone mixed; do run_cfg attr@$lib 192 $OUT/overlap-$lib-$m.txt $OUT/overlap $m; done
  done
  diff <(grep "^MPITL event" $OUT/count-lf.txt) <(grep "^MPITL event" $OUT/count-fastclock.txt) > $OUT/count.diff \
    && echo "event counts: identical" || { echo "event counts DIFFER"; head -20 $OUT/count.diff; }
  for m in alone mixed; do
    diff <(grep -E "OVERLAP|MPITL attr" $OUT/overlap-lf-$m.txt) <(grep -E "OVERLAP|MPITL attr" $OUT/overlap-fastclock-$m.txt) \
      > $OUT/overlap-$m.diff && echo "attribution ($m): identical" || { echo "attribution ($m) DIFFERS"; head -20 $OUT/overlap-$m.diff; }
  done
fi
for n in fastclock fastclock-dbg; do git -C $SRC worktree remove --force /dev/shm/mpit-$n-$SLURM_JOB_ID; done
echo done fail=$fail
exit $fail
