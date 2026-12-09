#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Campaign G: f5_usecases.sbatch with the library complete (raiseplain + completion of the sets for ucx and libnbc) and the
# harness tool-g; configurations, rounds, and sizes unchanged. Comments below refer to campaign F.
#SBATCH -J mpit-g5
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
#SBATCH -t 01:00:00
# Campaign F, step 5 (use cases, no timing comparison): 2 full nodes, UCX, final library, Score-P 9.3 with the MPI_T
# events prototype (scorep-ev2), traces. (1) overlapping non-blocking collectives with computation and a blocking
# Allreduce: attribution summary, where the library completes each request, timelines of two ranks (one per node);
# (2) HPCG (short run): communication matrix of the application's messages and of the internal messages.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
use_mpi complete
export UCX_TLS=self,sm,rc_x UCX_NET_DEVICES=mlx5_0:1 OMPI_MCA_pml=ucx
NP=$((SLURM_JOB_NUM_NODES * 192)); P=$EVAL/src/scorep-proto; S=$EVAL/install/${SCOREP_EV_DIR:-scorep-ev3}
OUT=$EVAL/results/g5-$SLURM_JOB_ID; mkdir -p $OUT; T=$EVAL/scratch/g5-$SLURM_JOB_ID; mkdir -p $T; cd $T   # shared FS
X="-x UCX_TLS -x UCX_NET_DEVICES -x OMPI_MCA_pml -x PMIX_MCA_gds -x PATH -x LD_LIBRARY_PATH -x OPAL_PREFIX --bind-to core --map-by core"
SX="-x SCOREP_EXPERIMENT_DIRECTORY -x SCOREP_ENABLE_TRACING -x SCOREP_ENABLE_PROFILING -x SCOREP_MPI_MPIT_EVENTS -x SCOREP_TOTAL_MEMORY"
export SCOREP_ENABLE_TRACING=1 SCOREP_ENABLE_PROFILING=0 SCOREP_MPI_MPIT_EVENTS=1 SCOREP_TOTAL_MEMORY=256M
check_files 4000
# (1) use-case program
$S/bin/scorep --nocompiler mpicc -O1 -o nbc $P/test_nbc_use.c || exit 1
export SCOREP_EXPERIMENT_DIRECTORY=$T/exp-nbc
mpirun -np $NP $X $SX ./nbc > $OUT/nbc.out 2>&1; echo "nbc rc=$?"
$S/bin/otf2-print -G $T/exp-nbc/traces.otf2 2>/dev/null | grep -i -m4 "clock\|resolution" | tee $OUT/clock.txt
$S/bin/otf2-print $T/exp-nbc/traces.otf2 > $T/tr-nbc.txt 2>&1
python3 $P/summarize.py $T/tr-nbc.txt | head -3 | tee $OUT/nbc-summary.txt
python3 $P/completion.py $T/tr-nbc.txt | tee $OUT/nbc-completion.txt
python3 $P/timeline.py $T/tr-nbc.txt | awk -F, 'NR==1 || $1==0 || $1==200' > $OUT/nbc-timeline-r0-r200.csv
echo "trace bytes nbc: $(du -sb $T/exp-nbc | cut -f1)"
# (2) HPCG, short run, communication matrix
export SCOREP_EXPERIMENT_DIRECTORY=$T/exp-hpcg
d=$EVAL/scorep-preload/$(basename $S)-xhpcg; mkdir -p $d
export LD_PRELOAD_SP=$($S/bin/scorep-preload-init --value-only --mpp=mpi --thread=none --nocompiler $EVAL/install/hpcg/xhpcg $d 2>>$OUT/hpcg.out)
mpirun -np $NP $X $SX -x LD_PRELOAD=$LD_PRELOAD_SP $EVAL/install/hpcg/xhpcg --nx=32 --ny=32 --nz=32 --rt=1 > $OUT/hpcg.out 2>&1; echo "hpcg rc=$?"
$S/bin/otf2-print $T/exp-hpcg/traces.otf2 > $T/tr-hpcg.txt 2>&1
python3 $P/commmatrix.py $T/tr-hpcg.txt $OUT/hpcg-matrix.csv | tee $OUT/hpcg-matrix-summary.txt
python3 $P/summarize.py $T/tr-hpcg.txt | head -1 | tee -a $OUT/hpcg-matrix-summary.txt
echo "trace bytes hpcg: $(du -sb $T/exp-hpcg | cut -f1)"
cp -r $T/exp-nbc $OUT/ 2>/dev/null; rm -rf $T
ls -la $OUT; echo done
