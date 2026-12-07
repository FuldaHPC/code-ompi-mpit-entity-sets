# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Configuration of one measurement: library, preload and environment; prints the mpirun options.
#   cfg_mpirun_args <cfg>[@<lib>]   cfg: none | base | pmpi | nop | nop-<set> | attr | pull | scorep-prof | scorep-trace
#                                   lib: sets (default) | lf1 | lf     ("base" is the unmodified library)
# The application binary and the tool are the same for all configurations (the libraries share the ABI).
# PMIX_MCA_gds, if set, is passed on: gds=hash avoids the busy UCX async thread caused by PMIx gds/shmem3 of the
# bundled PMIx 7.0.0a1 (found by bisecting Open MPI main).
# Transport fixed to InfiniBand RC (accelerated) + shared memory on the first IB port: the default selection
# of UCX gave slow and noisy collectives on full nodes (diagnosis runs).
cfg_mpirun_args() {
  local cfg=${1%@*} tool=$EVAL/install/${TOOL_DIR:-tool}/libmpitlite.so
  local common="--bind-to core ${MAPBY:---map-by core} --mca pml ${PML:-ucx} -x UCX_TLS -x UCX_NET_DEVICES -x PATH -x LD_LIBRARY_PATH -x OPAL_PREFIX ${PMIX_MCA_gds:+-x PMIX_MCA_gds} ${MPITL_ALGLOG:+-x MPITL_ALGLOG} ${EXTRA_MPIRUN:-}"
  case $cfg in
    none)         echo "$common" ;;
    base)         echo "$common" ;;           # the caller switches the library with use_mpi base
    pmpi)         echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=pmpi" ;;
    off)          echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off" ;;
    off-barrier)  echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_INIT_BARRIER=1" ;;   # diagnosis only
    off-delay-*)  echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_DELAY_NS=${cfg#off-delay-}" ;;   # diagnosis only
    off-sleepbefore) echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_SLEEP_BEFORE_MS=1000" ;;   # diagnosis only
    off-sleepafter)  echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_SLEEP_AFTER_MS=1000" ;;    # diagnosis only
    off-sleepafter-*) echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_SLEEP_AFTER_MS=${cfg#off-sleepafter-}" ;;   # diagnosis only
    off-dup)      echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_INIT_ACTION=dup" ;;        # diagnosis only
    off-pingpong) echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_INIT_ACTION=pingpong" ;;   # diagnosis only
    off-alltoall) echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_INIT_ACTION=alltoall" ;;   # diagnosis only
    scorep-libs)  echo "$common -x LD_PRELOAD=$SCOREP_DEPS:$EVAL/install/scorep/lib/libscorep_measurement.so" ;;   # diagnosis only: Score-P's measurement library and its dependencies, no adapter
    scorep-deps)  echo "$common -x LD_PRELOAD=$SCOREP_DEPS" ;;   # diagnosis only: only the libraries Score-P's measurement library depends on
    off-reserve)  echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_RESERVE_MB=512" ;;   # diagnosis only
    off-reserve-touch) echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=off -x MPITL_RESERVE_MB=512 -x MPITL_RESERVE_TOUCH=1" ;;   # diagnosis only
    nop)          echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=nop -x MPITL_SETS=all" ;;
    nopd-*)       echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=nop -x MPITL_SETS=all -x MPITL_CB_DELAY_NS=${cfg#nopd-}" ;;   # E14: empty callbacks, <ns> busy-wait per event
    nop-*)        echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=nop -x MPITL_SETS=${cfg#nop-}" ;;
    attr)         echo "$common -x LD_PRELOAD=$tool -x MPITL_MODE=attr -x MPITL_SETS=all" ;;
    pull)         echo "$common -x LD_PRELOAD=${PULL_TOOL:-$EVAL/install/tool-pull/libmpitlite.so} -x MPITL_MODE=pull" ;;   # request-bound PVARs (E8; campaign F: PULL_TOOL=tool-f)
    attrnl)       echo "$common -x LD_PRELOAD=$EVAL/install/tool-nolock/libmpitlite.so -x MPITL_MODE=attr -x MPITL_SETS=all" ;;   # attribution, tables unlocked when single-threaded (E10)
    nop12)        echo "$common -x LD_PRELOAD=$EVAL/install/tool-e12/libmpitlite.so -x MPITL_MODE=nop -x MPITL_SETS=all" ;;   # E12: empty callbacks
    nopcopy)      echo "$common -x LD_PRELOAD=$EVAL/install/tool-e12/libmpitlite.so -x MPITL_MODE=nop -x MPITL_SETS=all -x MPITL_NOP_COPY=1" ;;   # E12: + payload copy
    attr12)       echo "$common -x LD_PRELOAD=$EVAL/install/tool-e12/libmpitlite.so -x MPITL_MODE=attr -x MPITL_SETS=all" ;;   # E12: attribution
    attrie)       echo "$common -x LD_PRELOAD=$EVAL/install/tool-e12ie/libmpitlite.so -x MPITL_MODE=attr -x MPITL_SETS=all" ;;   # E12: attribution, initial-exec TLS
    nop13)        echo "$common -x LD_PRELOAD=$EVAL/install/tool-e13/libmpitlite.so -x MPITL_MODE=nop -x MPITL_SETS=all" ;;   # E13: empty callbacks
    nopread13)    echo "$common -x LD_PRELOAD=$EVAL/install/tool-e13/libmpitlite.so -x MPITL_MODE=nop -x MPITL_SETS=all -x MPITL_NOP_COPY=2" ;;   # E13: + read one element
    nopcopy13)    echo "$common -x LD_PRELOAD=$EVAL/install/tool-e13/libmpitlite.so -x MPITL_MODE=nop -x MPITL_SETS=all -x MPITL_NOP_COPY=1" ;;   # E13: + copy the payload
    attr13)       echo "$common -x LD_PRELOAD=$EVAL/install/tool-e13/libmpitlite.so -x MPITL_MODE=attr -x MPITL_SETS=all" ;;   # E13: attribution, copy
    attrrd13)     echo "$common -x LD_PRELOAD=$EVAL/install/tool-e13/libmpitlite.so -x MPITL_MODE=attr -x MPITL_SETS=all -x MPITL_READ=1" ;;   # E13: attribution, element reads
    scorep-prof)  echo "$common -x LD_PRELOAD=$SCOREP_PRELOAD -x SCOREP_ENABLE_PROFILING=true -x SCOREP_ENABLE_TRACING=false -x SCOREP_TOTAL_MEMORY=512M -x SCOREP_EXPERIMENT_DIRECTORY" ;;
    scorep-nomeas) echo "$common -x LD_PRELOAD=$SCOREP_PRELOAD -x SCOREP_ENABLE_PROFILING=false -x SCOREP_ENABLE_TRACING=false -x SCOREP_TOTAL_MEMORY=512M -x SCOREP_EXPERIMENT_DIRECTORY" ;;   # diagnosis only
    scorep-nomeas-smallmem) echo "$common -x LD_PRELOAD=$SCOREP_PRELOAD -x SCOREP_ENABLE_PROFILING=false -x SCOREP_ENABLE_TRACING=false -x SCOREP_TOTAL_MEMORY=4M -x SCOREP_EXPERIMENT_DIRECTORY" ;;   # diagnosis only
    scorep-prof-smallmem) echo "$common -x LD_PRELOAD=$SCOREP_PRELOAD -x SCOREP_ENABLE_PROFILING=true -x SCOREP_ENABLE_TRACING=false -x SCOREP_TOTAL_MEMORY=16M -x SCOREP_EXPERIMENT_DIRECTORY" ;;   # diagnosis only
    scorep-trace) echo "$common -x LD_PRELOAD=$SCOREP_PRELOAD -x SCOREP_ENABLE_PROFILING=false -x SCOREP_ENABLE_TRACING=true -x SCOREP_TOTAL_MEMORY=1G -x SCOREP_EXPERIMENT_DIRECTORY" ;;
    scorep-prof-ne) echo "$common -x LD_PRELOAD=$SCOREP_PRELOAD -x SCOREP_ENABLE_PROFILING=true -x SCOREP_ENABLE_TRACING=false -x SCOREP_TOTAL_MEMORY=512M -x SCOREP_EXPERIMENT_DIRECTORY -x SCOREP_MPI_MPIT_EVENTS=0" ;;   # F4: Score-P with the prototype, events off
    scorep-prof-ev) echo "$common -x LD_PRELOAD=$SCOREP_PRELOAD -x SCOREP_ENABLE_PROFILING=true -x SCOREP_ENABLE_TRACING=false -x SCOREP_TOTAL_MEMORY=512M -x SCOREP_EXPERIMENT_DIRECTORY -x SCOREP_MPI_MPIT_EVENTS=1" ;;   # F4: Score-P with the prototype, events on
    *) echo "unknown cfg $cfg" >&2; return 1 ;;
  esac
}
# lib "defer0": the defer library with deferral switched off (control)
# Score-P configurations without @<lib> use the final library (campaign F, from 2026-12-05 21:00; before: sets)
cfg_lib() { case $1 in base) echo base ;; scorep-*@*) echo ${1#*@} ;; scorep-*) echo ${SCOREP_LIB:-raiseplain} ;; *@defer0) echo defer ;; *@fastclock0) echo fastclock ;; *@*) echo ${1#*@} ;; *) echo sets ;; esac; }
# run_cfg <cfg> <np> <outfile> <command...>: one run, output appended with a header line
run_cfg() {
  local cfg=$1 np=$2 out=$3; shift 3
  check_files $([ "${cfg%@*}" = scorep-trace ] && echo $((2 * np)) || echo 0)   # a trace writes about one file per rank
  ( use_mpi $(cfg_lib $cfg)
    export UCX_TLS=${UCX_TLS:-self,sm,rc_x} UCX_NET_DEVICES=${UCX_NET_DEVICES:-mlx5_0:1}
    case $cfg in *@defer0) export OMPI_MCA_mca_base_event_defer_max=0
                           EXTRA_MPIRUN="${EXTRA_MPIRUN:-} -x OMPI_MCA_mca_base_event_defer_max" ;;
                 *@fastclock0) export OMPI_MCA_mca_base_event_fast_clock=0
                           EXTRA_MPIRUN="${EXTRA_MPIRUN:-} -x OMPI_MCA_mca_base_event_fast_clock" ;; esac
    case ${cfg%@*} in scorep-*)   # LD_PRELOAD value for this (uninstrumented) binary, MPI adapter only
      local sdir=${SCOREP_DIR_ALL:-scorep}; case ${cfg%@*} in *-ne|*-ev) sdir=${SCOREP_EV_DIR:-scorep-ev3} ;; esac
      local bin=$(readlink -f "$1") d=$EVAL/scorep-preload/$sdir-$(basename "$1")
      mkdir -p "$d"
      export SCOREP_PRELOAD=$($EVAL/install/$sdir/bin/scorep-preload-init --value-only --mpp=mpi --thread=none \
                                --nocompiler "$bin" "$d" 2>>$out)
      [ -n "$SCOREP_PRELOAD" ] || { echo "### scorep preload failed" >> $out; return 1; }
      export SCOREP_DEPS=$(ldd $EVAL/install/$sdir/lib/libscorep_measurement.so | awk '/=> \// {print $3}' \
        | grep -v -E '/(libc|libm|libpthread|libdl|librt|ld-linux[^/]*)\.so' | paste -sd: -) ;;
    esac
    mkdir -p $EVAL/scratch
    export SCOREP_EXPERIMENT_DIRECTORY=$EVAL/scratch/scorep-$SLURM_JOB_ID-$cfg-$RANDOM
    echo "### cfg=$cfg np=$np nodes=$SLURM_JOB_NUM_NODES job=$SLURM_JOB_ID start=$(date +%s.%N) cmd=$*" >> $out
    # a run that hangs (e.g., a lost remote daemon) is killed after RUN_TIMEOUT seconds instead of blocking the job
    timeout -k 30 ${RUN_TIMEOUT:-1800} mpirun -np $np $(cfg_mpirun_args $cfg) "$@" < /dev/null >> $out 2>&1   # stdin: the caller loops over "read"
    echo "### end rc=$? t=$(date +%s.%N)" >> $out
    if [ -d "$SCOREP_EXPERIMENT_DIRECTORY" ]; then
      echo "### scorep_bytes=$(du -sb "$SCOREP_EXPERIMENT_DIRECTORY" | cut -f1)" >> $out
      rm -rf "$SCOREP_EXPERIMENT_DIRECTORY"
    fi )
}
# shuffled list of configurations, one line each, repeated R times (seeded by the job id)
shuffled() { local r=$1; shift; for i in $(seq $r); do printf '%s\n' "$@"; done | shuf --random-source=<(yes $SLURM_JOB_ID); }
# blocked <R> <cfg...>: R rounds, each a random permutation of all configurations (seeded by the job id and the round),
# so that a change of the system state during the job (e.g., other traffic in the fabric) affects all configurations
# of a round alike; evaluate the overhead per round against the run without a tool of the same round
blocked() { local r=$1; shift; for i in $(seq $r); do printf '%s\n' "$@" | shuf --random-source=<(yes "$(echo "$SLURM_JOB_ID-$i" | sha256sum)"); done; }
