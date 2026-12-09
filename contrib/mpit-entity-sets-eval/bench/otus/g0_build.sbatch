#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-g0
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 01:30:00
#SBATCH -o slurm-%x-%j.out
# Campaign G, step 0: the final library of campaign F (raiseplain, commit cd0c0e0156) plus the completion of the sets
# for ucx and libnbc (fork commit e74120b: SEND_COMPLETE for non-blocking ucx sends, pml_ucx_request_bytes, algorithm
# events of libnbc ialltoall/iscan/iexscan), applied as $EVAL/src/g-complete.patch (library and tests only).
# Builds a release (install/complete) and a debug build (install/complete-dbg) into new prefixes in /dev/shm, builds the
# harness tool-g (campaign F harness + pml_ucx_request_bytes in pull mode) against the release, and runs the
# correctness tests: make check with ob1 and ucx (both builds), the multi-process MPI_T tests on 4 ranks over 2 nodes
# with ob1 and ucx (both builds), the lifetime test with 10^6 iterations. No measurement.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
BASE=cd0c0e0156; PATCH=$EVAL/src/g-complete.patch
OUT=$EVAL/results/g0-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
SRC=$EVAL/src/ompi
for n in complete complete-dbg tool-g; do [ -e $EVAL/install/$n ] && { echo "prefix $EVAL/install/$n exists"; exit 1; }; done
check_files 12000
md5sum $PATCH $EVAL/bench/tool/mpitlite.c | tee $OUT/SOURCE_MD5
build() {   # build <name> <extra configure args>
  local name=$1 t=/dev/shm/mpit-$1-$SLURM_JOB_ID; shift
  ( cd $t && ./autogen.pl > autogen.log 2>&1 && ./configure --prefix=$EVAL/install/$name --with-ucx=$EBROOTUCX \
      --with-pmix=internal --with-hwloc=internal --with-prrte=internal --with-libevent=internal \
      --disable-mpi-fortran --disable-sphinx "$@" > configure.log 2>&1 \
    && make -j90 > make.log 2>&1 && make install > install.log 2>&1 ) \
    && { echo "$(git -C $t rev-parse HEAD) + $(md5sum < $PATCH | cut -c1-12)" > $EVAL/install/$name/GIT_COMMIT; echo "BUILD OK: $name"; } \
    || { echo "BUILD FAILED: $name"; grep -B2 -A6 -E "error:" $t/make.log | head -60; tail -20 $t/configure.log; return 1; }
}
for n in complete complete-dbg; do
  t=/dev/shm/mpit-$n-$SLURM_JOB_ID; rm -rf $t
  git -C $SRC worktree add -f --detach $t $BASE >/dev/null && git -C $t submodule update --init --recursive -q \
    && git -C $t apply $PATCH && echo "$n: $(git -C $t diff --stat | tail -1)" || { echo "PATCH FAILED: $n"; exit 1; }
done
build complete & p1=$!; build complete-dbg --enable-debug & p2=$!
wait $p1; r1=$?; wait $p2; r2=$?
{ echo "== warnings in the changed files"
  grep -h -E "warning:" /dev/shm/mpit-complete*-$SLURM_JOB_ID/make.log | grep -E "pml_ucx|libnbc|nbc_" | sort -u | head; } | tee $OUT/summary.txt
[ $r1 -eq 0 ] && [ $r2 -eq 0 ] || { echo "build failed"; exit 1; }
REL=$EVAL/install/complete; DBG=$EVAL/install/complete-dbg
X="-x LD_LIBRARY_PATH -x PATH -x OPAL_PREFIX ${PMIX_MCA_gds:+-x PMIX_MCA_gds}"
withlib() { local P=$1; shift; ( export PATH=$P/bin:$PATH LD_LIBRARY_PATH=$P/lib:${LD_LIBRARY_PATH:-} OPAL_PREFIX=$P; "$@" ); }

echo "== H: harness tool-g" | tee -a $OUT/summary.txt
T=/dev/shm/mpit-toolg-$SLURM_JOB_ID; mkdir -p $T && cp $EVAL/bench/tool/mpitlite.c $EVAL/bench/tool/Makefile $T/
withlib $REL make -B -C $T MPICC=mpicc > $OUT/tool.log 2>&1 && mkdir -p $EVAL/install/tool-g && cp $T/libmpitlite.so $EVAL/install/tool-g/ \
  && md5sum $EVAL/bench/tool/mpitlite.c > $EVAL/install/tool-g/SOURCE_MD5 && echo "BUILD OK: tool-g $(cut -c1-12 $EVAL/install/tool-g/SOURCE_MD5)" | tee -a $OUT/summary.txt \
  || { echo "BUILD FAILED: tool-g" | tee -a $OUT/summary.txt; cat $OUT/tool.log; }
withlib $REL ompi_info --all --level 9 | grep -E "pml_ucx_request_bytes|coll_libnbc_ialltoall_algorithm" | tee -a $OUT/summary.txt

echo "== U: make check" | tee -a $OUT/summary.txt
for b in rel:$REL dbg:$DBG; do n=${b%%:*}; P=${b#*:}; t=/dev/shm/mpit-complete$([ $n = dbg ] && echo -dbg)-$SLURM_JOB_ID
  for pml in ob1 ucx; do
    withlib $P bash -c "cd $t && OMPI_MCA_pml=$pml timeout 1200 make -C ompi/test/t check" > $OUT/U-$n-check-$pml.log 2>&1
    echo "$n make-check $pml rc=$? $(grep -E '^# (PASS|FAIL|ERROR|SKIP):' $t/ompi/test/t/test-suite.log | tr '\n' ' ')"
  done
  mkdir -p $OUT/bin-$n; cp $t/ompi/test/t/.libs/mpi_t_* $OUT/bin-$n/
done | tee -a $OUT/summary.txt

echo "== A: multi-process tests on 4 ranks over 2 nodes and lifetime test" | tee -a $OUT/summary.txt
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
for n in complete complete-dbg; do git -C $SRC worktree remove --force /dev/shm/mpit-$n-$SLURM_JOB_ID 2>/dev/null; done
rm -rf $T; echo done
