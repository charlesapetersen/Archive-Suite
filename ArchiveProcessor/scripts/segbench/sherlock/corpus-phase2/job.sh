#!/bin/bash
# W49.colab-corpus-convert-full: one reader on one shard of the corpus pages (cluster_ocr.py bulk, unchanged).
#   sbatch ... job.sh ROOT PRESET SHARDS WALL_MIN [LIMIT]   (PRESET qwen3.6-35b-a3b or qwen3.5-9b; LIMIT > 0: a pilot)
# The shard is $SLURM_ARRAY_TASK_ID of SHARDS. bulk stops sending pages 15 min before the wall and exits 75 while
# pages remain; the task then requeues itself (same job id, so the dependent arrays keep waiting), at most 10 times,
# and only if this run added readings: a page that times out on every try must not hold the chain for days.
# Readings stay in scratch (<root>/out-35b or out-9b, one small file a page); results-job.sh tars them for home.
set -euo pipefail
ROOT="$1"; PRESET="$2"; SHARDS="$3"; WALL_MIN="$4"; LIMIT="${5:-0}"
: "${SLURM_JOB_ID:?must run as a Slurm job}"
: "${FS_ENV:?source sherlock/sh.env before submission}"
source "$FS_ENV"
export HF_HOME HF_HUB_OFFLINE=1 TOKENIZERS_PARALLELISM=false
start=$(date +%s)
mkdir -p "$ROOT/logs"
case "$PRESET" in
  qwen3.6-35b-a3b) OUT="$ROOT/out-35b" ;;
  qwen3.5-9b) OUT="$ROOT/out-9b" ;;
  *) echo "unknown preset $PRESET"; exit 2 ;;
esac
IC_GPU_MEMORY_GB=48 source "$ROOT/code/institutional-compute/models.sh"
IC_GPU_MEMORY_GB=48 preset "$PRESET"
cache="$HF_HOME/hub/models--${IC_MODEL//\//--}"
snaps=("$cache"/snapshots/*)
[ "${#snaps[@]}" -eq 1 ] && [ -f "${snaps[0]}/config.json" ] || { echo "no usable snapshot for $IC_MODEL"; exit 1; }
PORT=$((16000 + SLURM_JOB_ID % 10000)); URL="http://127.0.0.1:$PORT"
SERVER_LOG="$ROOT/logs/vllm-${SLURM_JOB_ID}-${SLURM_ARRAY_TASK_ID:-0}-${PRESET}.log"
# shellcheck disable=SC2086  # IC_VLLM_ARGS is the preset's word list
"$FS_VLLM" serve "${snaps[0]}" --served-model-name "$IC_MODEL" --host 127.0.0.1 --port "$PORT" $IC_VLLM_ARGS \
  > "$SERVER_LOG" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true' EXIT
for _ in $(seq 1 360); do
  curl -sf "$URL/health" >/dev/null && break
  kill -0 "$server" 2>/dev/null || { tail -60 "$SERVER_LOG"; exit 1; }
  sleep 5
done
curl -sf "$URL/health" >/dev/null || { tail -60 "$SERVER_LOG"; exit 1; }
export CLUSTER_NAME=Sherlock IC_PRESET="$PRESET" IC_MODEL IC_GPUS IC_VLLM_ARGS
shard="${SLURM_ARRAY_TASK_ID:-0}/$SHARDS"
count() { find "$OUT" -name '*.txt' 2>/dev/null | "$FS_PY" -c 'import hashlib,sys
out, (i, n) = sys.argv[1], map(int, sys.argv[2].split("/"))
keys = [l.strip()[len(out) + 1:-4] for l in sys.stdin if "/_meta/" not in l]
print(sum(int(hashlib.sha1(k.encode()).hexdigest(), 16) % n == i for k in keys))' "$OUT" "$shard"; }
before=$(count)
set +e
"$FS_PY" "$ROOT/code/institutional-compute/cluster_ocr.py" bulk --url "$URL" --model "$IC_MODEL" --in "$ROOT/in" \
  --out "$OUT" --shard "$shard" --deadline "$((start + WALL_MIN * 60 - 900))" --limit "$LIMIT"
rc=$?
set -e
after=$(count)
echo "shard $shard: $before -> $after readings"
if [ "$rc" -eq 75 ] && [ "$LIMIT" -eq 0 ] && [ "${SLURM_RESTART_COUNT:-0}" -lt 10 ] && [ "$after" -gt "$before" ]; then
  echo "pages remain: requeue (restart ${SLURM_RESTART_COUNT:-0})"
  scontrol requeue "$SLURM_JOB_ID" || { echo 'requeue refused'; exit 75; }
  exit 0
fi
# A pilot that ran out of time on 200 pages is a failed gate, not work to continue.
exit "$rc"
