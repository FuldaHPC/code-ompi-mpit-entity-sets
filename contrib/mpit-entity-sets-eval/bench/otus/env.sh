# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Common environment for all Otus jobs of the MPI_T evaluation.
export EVAL=${MPIT_EVAL:?set MPIT_EVAL to the work directory (it contains bench/ and src/ompi)}
module load compiler >/dev/null 2>&1; module load GCC/14.3.0
module load lib >/dev/null 2>&1;      module load UCX/1.19.0-GCCcore-14.3.0
module load lang >/dev/null 2>&1;     module load Python/3.13.5-GCCcore-14.3.0 flex/2.6.4-GCCcore-14.3.0 Perl/5.40.2-GCCcore-14.3.0
module load devel >/dev/null 2>&1;    module load Autotools/20250527-GCCcore-14.3.0
use_mpi() {   # use_mpi base|sets
  export MPI_HOME=$EVAL/install/$1
  export PATH=$MPI_HOME/bin:$PATH
  export LD_LIBRARY_PATH=$MPI_HOME/lib:$LD_LIBRARY_PATH
  export OPAL_PREFIX=$MPI_HOME
}
# /tmp on the compute nodes is GPFS: keep the PRRTE session directory (shared-memory backing files) node-local
export TMPDIR=/dev/shm
export PRTE_MCA_prte_tmpdir_base=/dev/shm
# PMIx 7.0.0a1 (bundled with Open MPI main) gds/shmem3 makes UCX's async thread spin in every process of jobs that
# span several nodes (found by bisecting Open MPI main); the hash store avoids it. Applies to all runs from 2026-11-23 on.
export PMIX_MCA_gds=${PMIX_MCA_gds-hash}
# The project file system has a limit of about 200,000 files (shared with the other work of the project).
# check_files <needed>: stops the whole job when fewer than MIN_FREE_FILES + <needed> files are left.
MIN_FREE_FILES=${MIN_FREE_FILES:-20000}
check_files() {
  local free=$(df --output=iavail $EVAL | tail -1 | tr -d ' ')
  if [ -z "$free" ] || [ "$free" -lt $((MIN_FREE_FILES + ${1:-0})) ]; then
    echo "### STOP: only $free files left on $EVAL (keep $MIN_FREE_FILES + ${1:-0}); job $SLURM_JOB_ID cancelled" >&2
    scancel $SLURM_JOB_ID; sleep 60; exit 1
  fi
}
