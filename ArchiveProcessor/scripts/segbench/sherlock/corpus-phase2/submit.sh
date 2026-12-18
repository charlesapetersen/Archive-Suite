#!/bin/bash
# W49.colab-corpus-convert-full, Phase 2 Stage 2 on Sherlock: the whole corpus read by Qwen3.6-35B-A3B (primary) and
# Qwen3.5-9B (disagreement checker). Owner-attended submission only; nothing waits on the login node.
#   bash support/corpus-phase2/submit.sh PACK [--dry-run]
# PACK is the small pack folder (support/, code/, kit.json, pages-*.jsonl). The owner first uploads the tar shards and
# their .sha256 files through the DTN to $FS_ROOT/<pack>/kit/ (about 110 GB; too big for batch_mac.py send).
# Chain: stage (CPU: both models' weights, each shard's SHA-256, unpack to in/) -> pilot (35B, first 200 pages, 1 h)
# -> 35B array (SHARDS tasks, 12 h each, a task requeues itself while pages remain and it is making progress) -> 9B array after the 35B array
# -> results (CPU: out-35b/ and out-9b/ as tars in sherlock-results). Job ids: <scratch root>/jobs.tsv.
# --dry-run (the engine's only mode) checks the pack locally and prints the sbatch lines; it never contacts the cluster.
set -euo pipefail
SOURCE="${1:?PACK required}"; DRY="${2:-}"
SHARDS="${W49_SHARDS:-16}"; WALL_MIN=720
[ -z "$DRY" ] || [ "$DRY" = --dry-run ] || { echo 'expected --dry-run'; exit 2; }
if [ "${ARCHIVE_UNATTENDED:-0}" = 1 ] && [ "$DRY" != --dry-run ]; then
  echo 'Sherlock needs an owner-attended session; engine sessions may only dry-run'; exit 2
fi
[ -s "$SOURCE/kit.json" ] && [ -f "$SOURCE/code/institutional-compute/cluster_ocr.py" ] || { echo 'prepared pack required'; exit 2; }
SOURCE="$(cd "$SOURCE" && pwd)"
SUPPORT="$SOURCE/support/corpus-phase2"
if [ "$DRY" = --dry-run ]; then
  ROOT="/scratch/users/cp1/fs-ocr/$(basename "$SOURCE")"; TSV=''; SH_DIR="$SOURCE/support/sherlock"
  SH_GPU_C='GPU_MEM:48GB|GPU_MEM:80GB'
  python3 - "$SOURCE" <<'PY'
import json, sys
from pathlib import Path
pack = Path(sys.argv[1]); kit = json.loads((pack / "kit.json").read_text())
names = [s["tar"] for s in kit["shards"]]
assert names and all(s.get("sha256") for s in kit["shards"]), "every shard needs a SHA-256"
rows = sum(1 for p in pack.glob("pages-*.jsonl") for _ in p.open())
assert rows == kit["pages"], f"pages-*.jsonl has {rows} rows, kit.json says {kit['pages']}"
print(f"pack ok: {len(names)} shards, {kit['members']} images, {kit['pages']} pages")
PY
else
  source "$SOURCE/support/sherlock/sh.env"
  ROOT="$FS_ROOT/$(basename "$SOURCE")"
  [ -s "$ROOT/kit/kit.json" ] || { echo "upload the shards to $ROOT/kit/ through the DTN first"; exit 2; }
  cmp "$SOURCE/kit.json" "$ROOT/kit/kit.json" || { echo 'the uploaded kit is not this pack'"'"'s'; exit 2; }
  mkdir -p "$ROOT/logs"
  TSV="$ROOT/jobs.tsv"
  (set -o noclobber; : > "$TSV") || { echo 'jobs.tsv exists: inspect existing submissions'; exit 2; }
fi
run() { if [ "$DRY" = --dry-run ]; then printf '%q ' "$@" >&2; printf '\n' >&2; echo 0; else "$@"; fi; }
record() {
  [[ "$2" =~ ^[0-9]+$ ]] || { echo 'invalid job id'; exit 2; }
  if [ "$DRY" = --dry-run ]; then printf '%s\t%s\n' "$1" "$2" >&2; else printf '%s\t%s\n' "$1" "$2" >> "$TSV"; fi
}
gpu=(--partition=gpu -G 1 -C "$SH_GPU_C" --cpus-per-task=8 --mem=64G --requeue --open-mode=append
     --output="$ROOT/logs/slurm-%A_%a.out")
stage=$(run sbatch --parsable --output="$ROOT/logs/stage-%j.out" "$SUPPORT/stage-job.sh" "$SOURCE" "$ROOT" "$SH_DIR")
record stage "$stage"
# A cold 35B load can take 20 minutes, so the pilot gets 90 to read its 200 pages.
pilot=$(run sbatch --parsable "${gpu[@]}" --time=01:30:00 --dependency="afterok:$stage" --job-name=w49-pilot \
  "$SUPPORT/job.sh" "$ROOT" qwen3.6-35b-a3b 1 90 200)
record pilot "$pilot"
big=$(run sbatch --parsable "${gpu[@]}" --time="$((WALL_MIN / 60)):00:00" --array="0-$((SHARDS - 1))" \
  --dependency="afterok:$pilot" --job-name=w49-35b "$SUPPORT/job.sh" "$ROOT" qwen3.6-35b-a3b "$SHARDS" "$WALL_MIN")
record qwen3.6-35b-a3b "$big"
small=$(run sbatch --parsable "${gpu[@]}" --time="$((WALL_MIN / 60)):00:00" --array="0-$((SHARDS - 1))" \
  --dependency="afterany:$big" --job-name=w49-9b "$SUPPORT/job.sh" "$ROOT" qwen3.5-9b "$SHARDS" "$WALL_MIN")
record qwen3.5-9b "$small"
results=$(run sbatch --parsable --output="$ROOT/logs/results-%j.out" --dependency="afterany:$small" \
  "$SUPPORT/results-job.sh" "$ROOT" "$SH_DIR")
record results "$results"
