#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-g35
#SBATCH -p normal
#SBATCH -N 2
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=400G
#SBATCH -t 01:15:00
# Campaign G, steps 3p and 5 in one allocation: point-to-point between two nodes (g3p_p2p.sbatch), then the use case
# with Score-P traces (g5_usecases.sbatch).
set -uo pipefail
bash $MPIT_EVAL/bench/otus/g3p_p2p.sbatch
bash $MPIT_EVAL/bench/otus/g5_usecases.sbatch
