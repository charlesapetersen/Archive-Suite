#!/bin/bash
# Publish only the evaluated MLX build to the signed-in owner's public repo.
# Run with explicit publication approval. Pin the resulting revision in LocalSegmenter.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="${1:-charlesapetersen/archive-suite-seg-qwen3.5-2b-8bit}"
build="${2:-$HOME/Models/archive-suite/seg-qwen3.5-2b-8bit}"
hf auth whoami
python3 - "$here/../institutional-compute" "$build" "$here/../../../segbench-results/seg-general-eval-ship.json" <<'PY'
import json, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from train_seg import sha256_of

expected = json.loads(Path(sys.argv[3]).read_text())["weights"]["shipped-c1"]
if sha256_of(Path(sys.argv[2])) != expected:
    sys.exit("Refusing to publish a build that differs from shipped-c1.")
PY
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
for f in config.json generation_config.json processor_config.json chat_template.jinja \
         tokenizer.json tokenizer_config.json model.safetensors model.safetensors.index.json; do
    cp "$build/$f" "$stage/"
done
cp "$here/README.md" "$here/LICENSE" "$stage/"
gitleaks dir --redact "$stage"
hf upload "$repo" "$stage" . --type model --commit-message "Document the verified shipped-c1 MLX build and include the Apache 2.0 license"
