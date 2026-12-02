# Measurement tools for the MPI_T entity sets

Programs, job scripts and analysis scripts used to measure what it costs to observe non-blocking MPI operations with
the MPI_T entity sets of this Open MPI fork (branch `mpit/entity-sets`; the measured library is the tag
`mpit-entity-sets-eval-1`; see `README-MPIT-ENTITY-SETS.md` in the top directory), and to compare it with Score-P.
Only the **performance** is measured here; the correctness tests are part of the library's test suite.

The scripts were written for the Otus cluster of PC2 (2 x AMD EPYC 9655 = 192 cores per node, InfiniBand NDR, Slurm,
EasyBuild modules). Everything cluster specific is in `bench/otus/env.sh` (modules, node-local temporary directory) and
in the `#SBATCH` lines. To use another cluster, change those and nothing else, unless noted.

## Contents

| Path | What |
|---|---|
| `bench/tool/mpitlite.c` | minimal PMPI + MPI_T tool (preloaded library); modes `off`, `pmpi`, `nop`, `attr`; selectable entity sets; prints per-call and per-event sums at `MPI_Finalize`. All options are documented at the top of the file |
| `bench/micro/` | `evcost.c`: cost per delivered event, one to many threads (E4); `overlap.c`: overlapping non-blocking collectives; the attributed bytes per `Iallreduce` must be identical alone and mixed (E7); `lf_stress.c`: threads raise events while another thread duplicates and frees communicators (tool registers on every new communicator) |
| `bench/otus/env.sh` | modules, `use_mpi <build>`, workarounds, file-quota guard |
| `bench/otus/cfg.sh` | `run_cfg`: one measured run for a configuration; `shuffled`: random order of runs |
| `bench/otus/build_*.sbatch` | builds of the libraries and benchmarks |
| `bench/otus/e*.sbatch` | the experiments |
| `bench/analysis/` | `parse.py`, `summarize.py`, `apps.py` |

## Set-up

```sh
export MPIT_EVAL=$HOME/mpit-eval          # work directory; on Otus a directory of the project file system
mkdir -p $MPIT_EVAL/src $MPIT_EVAL/install $MPIT_EVAL/results $MPIT_EVAL/logs $MPIT_EVAL/scratch
git clone -b mpit/entity-sets https://github.com/FuldaHPC/code-ompi-mpit-entity-sets.git $MPIT_EVAL/src/ompi
cp -R $MPIT_EVAL/src/ompi/contrib/mpit-entity-sets-eval/bench $MPIT_EVAL/   # the scripts expect $MPIT_EVAL/bench
```

The build scripts check out the revisions they need from `src/ompi` into temporary worktrees. The scripts are
copied so that building the tool does not leave files in the clone.

Sources that the build scripts expect in `src/` (obtain them from their projects):

| File or directory | Version |
|---|---|
| `osu-micro-benchmarks-7.5.tar.gz` | OSU Micro-Benchmarks 7.5 |
| `NPB3.4.3.tar.gz` | NAS Parallel Benchmarks 3.4.3 (only `IS`, classes C and D, is built) |
| `hpcg/` | HPCG 3.1 reference implementation |
| `LULESH/` | LULESH 2.0 |
| `scorep-9.3.tar.gz` | Score-P 9.3 |

Submit the scripts with `sbatch`, adding the options of your site (account, QOS, partition), for example
`sbatch -A <account> -q <qos> bench/otus/build_ompi.sbatch`. `MPIT_EVAL` must be set in the submitting shell (Slurm passes it on).
Log files are written to the submit directory (`slurm-<job name>-<job id>.out`).

Build in this order:

1. `build_ompi.sbatch` installs `install/base` (upstream Open MPI at the fork point, commit `89b41f785f`) and
   `install/sets` (first version of the entity sets, branch `mpit/request-entity-pvars`, with the upstream dispatch engine).
2. `build_lf.sbatch` installs `install/lf1` (lock-free delivery only) and `install/lf` (plus no lifetime events for
   internal requests), also with debug builds.
3. `build_fastclock.sbatch` installs `install/fastclock` (adds the tick-counter clock; this is the final library of the paper)
   and runs the unit test of the event engine.
4. `build_deps.sbatch` builds the tool, OSU, NPB IS, HPCG, LULESH against `sets`. Benchmarks are compiled once; the
   libraries share the ABI, so the experiments swap the library at run time (`use_mpi`).
5. `build_scorep.sbatch` builds Score-P 9.3 (needs GOTCHA 1.0.8: `export GOTCHA=<install dir of GOTCHA>`).

On Otus `/tmp` of the compute nodes is on GPFS, which is why `env.sh` points `TMPDIR` and the PRRTE session directory to
`/dev/shm`. The scripts build in `/tmp` or `/dev/shm` (see each script).

## Configurations

An experiment runs a list of *configurations*, each written `<config>[@<library>]`:

| Config | Meaning |
|---|---|
| `none` | no tool; the library `sets` (or the one given after `@`) |
| `base` | no tool; the unmodified upstream library |
| `pmpi` | `mpitlite` with PMPI wrappers only |
| `nop`, `nop-p2p`, `nop-request`, `nop-handle`, `nop-coll` | `mpitlite` registers all sets or one set, callbacks only count |
| `attr` | `mpitlite` with attribution of internal messages to the calling collective |
| `scorep-prof`, `scorep-trace` | Score-P 9.3, MPI adapter only, profile or trace |

The suffix selects the library: `@lf1`, `@lf`, `@fastclock` (default: `sets`), for example `nop@fastclock`.
`cfg.sh` documents the rest (diagnosis configurations are only used for the investigations in the paper).
Configurations are measured in random order, `R` repetitions each (the median is reported).

## Experiments

Set the list of configurations with the environment variable `CFGS` (the defaults are those of the paper's earlier runs;
the final measurements used the `@fastclock` suffix instead of `@lf`), the number of repetitions with `R`.

| Script | Experiment | Nodes | Command (add site options) |
|---|---|---|---|
| `e1_p2p.sbatch` | OSU latency and bandwidth, within and between nodes | 2 | `CFGS="none base pmpi nop-p2p@fastclock nop@fastclock attr@fastclock scorep-prof scorep-trace" sbatch e1_p2p.sbatch` |
| `e2h_coll.sbatch` | OSU Allreduce, Bcast, Alltoall, Iallreduce, Ibcast, 192 ranks per node | 1, 2, 4, 16 | `CFGS="..." sbatch -N 1 e2h_coll.sbatch` |
| `e4_evcost.sbatch` | cost per event and per set, 1 to 16 threads | 1 | `sbatch e4_evcost.sbatch` |
| `e5d_apps.sbatch` | HPCG, LULESH, NPB IS D | 16 (4) | `APPS="hpcg lulesh is" sbatch -N 16 e5d_apps.sbatch` |
| `e7_check.sbatch`, `e7b_tests.sbatch` | tool checks (overlap, bytes sent equal bytes received) and the multi-process tests of the fork | 2 | `sbatch e7b_tests.sbatch` |

Each job writes its raw output to `results/<experiment>-<job id>/`, one text file per benchmark, with a header line per run
(`### cfg=... np=... job=...`) and a trailer with the exit code.

## Analysis

```sh
python3 bench/analysis/parse.py results/e1-<id>/*.txt > parsed.csv      # tidy table: one row per run and message size
python3 bench/analysis/summarize.py parsed.csv > summary.csv            # median, 95 % interval or min/max, ratio to "none"
python3 bench/analysis/apps.py results/e5d-*/ > apps.csv                # application results
```

`summarize.py` reports the median and, with six or more runs, a nonparametric 95 % confidence interval, otherwise min and
max. The overhead of a configuration is its median relative to `none` of the same file (column `rel_to_none`).

## Pitfalls that change the results

* **PMIx and several nodes.** The PMIx 7.0.0a1 bundled with Open MPI main makes the UCX asynchronous thread spin in every
  process of a multi-node job when its `gds/shmem3` component is used. `env.sh` sets `PMIX_MCA_gds=hash`, which avoids it.
  Without it, collectives between nodes are slower for all configurations.
* **Start-up phase.** The first milliseconds after `MPI_Init` are slow. A short OSU warm-up lets the first message sizes fall into
  that phase, so a tool whose initialization takes longer (Score-P) can look faster than no tool. `e2h_coll.sbatch` therefore
  uses long warm-ups (`-x 5000` for Allreduce and Bcast, 1000 for Alltoall, 2000 for non-blocking collectives).
* **Transport.** The scripts fix UCX to shared memory plus InfiniBand RC (`rc_x`) on the first port; NPB IS on 1024 ranks
  uses `dc_x`, because creating the RC queue pairs fails at that size. Change `UCX_TLS` and `UCX_NET_DEVICES` for another network.
* **File quota.** `env.sh` stops a job when fewer than `MIN_FREE_FILES` (20,000) inodes are free on `$MPIT_EVAL`; a Score-P
  trace writes about one file per rank. Adjust it to your quota.
* **Timing source.** The library's default clock reads the time-stamp counter if the CPU has an invariant one. Compare
  `none@fastclock` with `none` to see that the clock alone does not change results.
