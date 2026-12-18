#!/bin/bash
#SBATCH --job-name=w49-stage
#SBATCH --partition=normal
#SBATCH --cpus-per-task=4
#SBATCH --mem=8G
#SBATCH --time=08:00:00
# W49.colab-corpus-convert-full: on a CPU node, copy the pack's code and manifests into scratch, fetch both models'
# weights, check every DTN-uploaded shard against its SHA-256 and unpack the page images into in/.
#   sbatch ... stage-job.sh SOURCE ROOT SH_DIR
# Never touches readings; re-unpacking a shard rewrites identical, hash-named images. A shard that fails its check
# stops the chain. Only the shards kit.json lists are checked and unpacked.
set -euo pipefail
SOURCE="$1"; ROOT="$2"; SH_DIR="$3"
: "${SLURM_JOB_ID:?must run as a Slurm job}"
source "$SH_DIR/sh.env"
[ -s "$SOURCE/kit.json" ] && [ -s "$ROOT/kit/kit.json" ] || { echo 'pack or uploaded kit missing'; exit 2; }
cmp "$SOURCE/kit.json" "$ROOT/kit/kit.json" || { echo 'the uploaded kit is not this pack'"'"'s'; exit 2; }
mkdir -p "$ROOT" "$HF_HOME" "$SH_SHIM"
printf 'import sys\nsys.modules.setdefault("torchcodec", None)\n' > "$SH_SHIM/sitecustomize.py"
rsync -a --ignore-existing --exclude=/in --exclude='/out-*' --exclude=/logs --exclude=/kit "$SOURCE/" "$ROOT/"
for model in Qwen/Qwen3.6-35B-A3B-FP8 Qwen/Qwen3.5-9B; do
  echo "download $model"
  apptainer -s exec --bind "$SCRATCH,$GROUP_HOME" --env HF_HOME="$HF_HOME" "$SH_IMG" hf download "$model" \
    --exclude '*.gguf' --exclude '*.pth' --exclude 'original/*' > /dev/null
  echo "${model//\//--} $(cat "$HF_HOME/hub/models--${model//\//--}/refs/main")"
done
mkdir -p "$ROOT/in"
cd "$ROOT/kit"
mapfile -t shards < <("$FS_PY" -c 'import json
for s in json.load(open("kit.json"))["shards"]: print(s["tar"])')
"$FS_PY" - <<'PY'
import json
kit = json.load(open("kit.json"))
for shard in kit["shards"]:
    got = open(shard["tar"] + ".sha256").read().split()[0]
    assert got == shard["sha256"], f"{shard['tar']}: .sha256 file differs from kit.json"
print(f"{len(kit['shards'])} shards listed")
PY
for tar in "${shards[@]}"; do sha256sum -c "$tar.sha256"; done
# GNU tar 1.26 (CentOS 7) has no --skip-old-files; the images are named by their hash, so rewriting is harmless.
for tar in "${shards[@]}"; do tar -xf "$tar" -C "$ROOT/in"; done
want=$("$FS_PY" -c 'import json;print(json.load(open("kit.json"))["members"])')
have=$(find "$ROOT/in" -name '*.jpg' | wc -l)
[ "$have" -eq "$want" ] || { echo "unpacked $have images, kit.json lists $want"; exit 2; }
echo "staged $ROOT: $have images"
