#!/usr/bin/env bash
# Prove the real prose checker catches missing safety disclosures and shared-guide links.
# All mutations are in a temporary git repo (including a space in its path); no app/engine/network.
set -euo pipefail
python3 - "$(cd "$(dirname "$0")/../../.." && pwd)" <<'PY'
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

source = Path(sys.argv[1])
checker = source / 'ops/autonomous/check-policy-coherence.sh'
with tempfile.TemporaryDirectory(prefix='root-marker-policy-') as tmp:
    repo = Path(tmp) / 'repo with space'
    repo.mkdir()
    subprocess.run(['git', 'init', '-q', str(repo)], check=True)
    targets = re.search(r'TARGETS=\((.*?)\n\)', checker.read_text(), re.S).group(1)
    for name in shlex.split(targets):
        original = source / name
        if original.is_file():
            target = repo / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(original, target)
    script = repo / checker.name
    shutil.copyfile(checker, script)
    guide = repo / 'ArchiveReader/CLAUDE.md'
    original = guide.read_text()

    def run(expect, label, check='reader-root-marker-disclosed'):
        result = subprocess.run(['bash', str(script)], cwd=repo, text=True, capture_output=True)
        assert result.returncode == expect, label + '\n' + result.stdout + result.stderr
        assert check in result.stdout, result.stdout
        if expect:
            assert re.search(r'✗.*' + re.escape(check), result.stdout), result.stdout
        print('PASS ' + label)

    run(0, 'current policy passes from a spaced scratch path')
    guide.write_text(original.replace('One named exception: choosing a folder', 'omitted disclosure'))
    run(1, 'removing the choosing-a-folder disclosure fails despite mentions in other files')
    guide.write_text(original.replace('`.archive-suite-root.json`', '`omitted filename`'))
    run(1, 'removing the exact identity filename fails')
    guide.write_text(original)
    run(0, 'restoring the directive restores green')

    guide.write_text(original.replace('@AGENTS.md\n', '', 1))
    run(1, 'missing app guide import fails', 'ArchiveReader shared guides')
    guide.write_text(original)
    preamble = repo / 'ops/autonomous/codex-preamble.txt'
    original = preamble.read_text()
    preamble.write_text(original.replace('For an independent check required by AGENTS.md', 'For an optional check'))
    run(1, 'missing Codex independent check instruction fails', 'shared-independent-verification')
    preamble.write_text(original)
    run(0, 'restoring shared-guide links restores green')

    expansion_plan = repo / 'execution-plans/items/W52.bench-lang-script-expand.md'
    original = expansion_plan.read_text()
    expansion_plan.write_text(original.replace('5. **ZERO-TOLERANCE — benchmark ground truth',
                                               '5. **omitted ground truth rule'))
    run(1, 'missing ground truth rule fails', 'benchmark-ground-truth')
    expansion_plan.write_text(original.replace('Apply the **non-European material rule and standing source threshold** above',
                                               'omitted source threshold instruction'))
    run(1, 'missing source threshold instruction fails', 'benchmark-source-threshold')
    expansion_plan.write_text(original)
    run(0, 'restoring the benchmark rules restores green')

    testing_guide = repo / 'ArchiveProcessor/TESTING.md'
    original = testing_guide.read_text()
    testing_guide.write_text(original.replace('Combined in-app check gate (mandatory before every build',
                                              'omitted combined in-app check gate'))
    run(1, 'missing combined in-app check gate fails', 'dogfood-combined-in-app-check')
    testing_guide.write_text(original)
    run(0, 'restoring the combined in-app check gate restores green')
    # W52.ops-plan-completeness-guard: the Colab plans are covered, and the superseded Dec 25/27 cutoff is flagged
    # on a live line but not inside the plan's fenced historical text.
    colab_plan = repo / 'execution-plans/colab-dec27-finetune-plan.md'
    original = colab_plan.read_text()
    assert '<!-- policy-historical: begin' in original
    run(0, 'fenced historical Dec 25 cutoff wording passes', 'no-stale-dec25-colab-cutoff')
    colab_plan.write_text(original.replace('<!-- plan-manifest', 'Run 1A-3 before the Dec 25 22:00 PT cutoff.\n\n<!-- plan-manifest', 1))
    run(1, 'a live Dec 25 cutoff line in the Colab plan fails', 'no-stale-dec25-colab-cutoff')
    colab_plan.write_text(original.replace('<!-- policy-historical: begin', '<!-- (fence removed)', 1))
    run(1, 'removing the historical fence exposes the old cutoff wording', 'no-stale-dec25-colab-cutoff')
    colab_plan.write_text(original.replace('<!-- policy-historical: end -->', '<!-- (end removed) -->', 1))
    run(1, 'a historical fence with no end marker fails', 'historical-fence-closed')
    colab_plan.write_text(original + '\n```\n<!-- policy-historical: begin -->\n```\nLast normal GPU dispatch is Dec 25.\n')
    run(1, 'a fenced example marker does not hide a live line after it', 'no-stale-dec25-colab-cutoff')
    colab_plan.write_text(original)
    access = repo / 'execution-plans/colab-access.md'
    original = access.read_text()
    access.write_text(original + '\nLast normal GPU dispatch is Dec 25.\n')
    run(1, 'colab-access.md is a coherence target', 'no-stale-dec25-colab-cutoff')
    access.write_text(original + '\nThe old Dec 25 cutoff was superseded by the 20x plan.\n')
    run(0, 'a line that says the cutoff was superseded passes', 'no-stale-dec25-colab-cutoff')
    access.write_text(original)
PY
