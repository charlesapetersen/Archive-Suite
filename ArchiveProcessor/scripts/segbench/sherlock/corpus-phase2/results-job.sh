#!/bin/bash
#SBATCH --job-name=w49-results
#SBATCH --partition=normal
#SBATCH --cpus-per-task=2
#SBATCH --mem=4G
#SBATCH --time=04:00:00
# W49.colab-corpus-convert-full: pack both readings (one small file a page, about 450k files) into two tars in
# $GROUP_HOME/$USER/archive-suite/sherlock-results/<pack>/ with the job evidence, for batch_mac.py fetch.
#   sbatch ... results-job.sh ROOT SH_DIR
set -euo pipefail
ROOT="$1"; SH_DIR="$2"
: "${SLURM_JOB_ID:?must run as a Slurm job}"
source "$SH_DIR/sh.env"
saved="$GROUP_HOME/$USER/archive-suite/sherlock-results/$(basename "$ROOT")"
mkdir -p "$saved/logs"
for out in out-35b out-9b; do
  [ -d "$ROOT/$out" ] || { echo "no $out"; continue; }
  tar -cf "$saved/$out.tar.partial" -C "$ROOT" "$out"
  mv "$saved/$out.tar.partial" "$saved/$out.tar"
  (cd "$saved" && sha256sum "$out.tar" > "$out.tar.sha256")
  echo "$out: $(find "$ROOT/$out" -name '*.txt' | wc -l) readings"
done
cp "$ROOT/jobs.tsv" "$saved/" 2>/dev/null || true
rsync -a --include='slurm-*' --include='stage-*' --include='results-*' --exclude='*' "$ROOT/logs/" "$saved/logs/"
