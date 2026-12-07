#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-f34
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
# Campaign F, steps 3 and 4 in one allocation (saves queue time): collectives (f3_coll.sbatch), then HPCG (f4_apps.sbatch).
# submit: sbatch -N <n> -t <limit> f34.sbatch   (n: 4, 8, 16)
set -uo pipefail
bash $MPIT_EVAL/bench/otus/f3_coll.sbatch
APPS=hpcg bash $MPIT_EVAL/bench/otus/f4_apps.sbatch
