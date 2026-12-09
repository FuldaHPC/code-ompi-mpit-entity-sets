#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Campaign G: f34.sbatch with the library complete (raiseplain + completion of the sets for ucx and libnbc) and the
# harness tool-g; configurations, rounds, and sizes unchanged. Comments below refer to campaign F.
#SBATCH -J mpit-g34
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
# Campaign F, steps 3 and 4 in one allocation (saves queue time): collectives (f3_coll.sbatch), then HPCG (f4_apps.sbatch).
# submit: sbatch -N <n> -t <limit> f34.sbatch   (n: 4, 8, 16)
set -uo pipefail
bash $MPIT_EVAL/bench/otus/g3_coll.sbatch
APPS=hpcg bash $MPIT_EVAL/bench/otus/g4_apps.sbatch
