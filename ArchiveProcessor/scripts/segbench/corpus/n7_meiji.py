"""Prepare the fixed N7 draw from the audited NDL and Minna de Honkoku files.

The input folder contains PID-NNN.jpg and PID-NNN.txt (canvas zero-padded to
three digits), the three PID.json IIIF manifests, and the pinned release.md.
The output folder receives only the derived main text and draw.jsonl.
"""
import argparse
import csv
import json
from pathlib import Path
import re

import common as C


INVENTORY = Path(__file__).resolve().parents[3] / 'segbench-results/bench-corpus/n7-meiji-candidates.csv'
RIGHTS = 'NDL scans: Public Domain Mark 1.0; Minna de Honkoku transcription and N7 adaptation: CC BY-SA 4.0'
CONVENTION = 'Vertical main text, right leaf first; published volunteer transcription with spot corrections'
OVERLAP = 'No matches in checked NDL and CODH source lists; training-image and undisclosed overlap unverified'

# Scan-confirmed changes to the volunteer text. Anchor each change to its canvas.
CORRECTIONS = {
    '835181-004': (
        ('内務省録事', '内務省錄事'),
        ('県', '縣'),
        ('横浜', '横濱'),
        ('神奈川駅', '神奈川驛'),
        ('号', '號'),
        ('総員', '總員'),
        ('処十日頃', '處十日頃'),
        ('真ノ亜細亜', '眞ノ亞細亞'),
        ('虎列刺病予防心得', '虎列刺病豫防心得'),
        ('警視本署乙第二十四號明治十年九月二十日', '警視本署乙第二十四號明治十年九月二十日區戶長へ'),
        ('虎列刺病伝染', '虎列刺病傳染'),
    ),
    '835181-005': (
        ('神奈川県管内横浜港', '神奈川縣管内横濱港'),
        ('虎列刺伝染病', '虎列刺傳染病'),
        ('東京府丙第二百三号明治十年九月二十日', '東京府丙第二百三號明治十年九月二十日區戶長へ'),
    ),
    '835181-008': (
        ('各府県ヘ┌東京府┐└ヲ除ク┘', '各府縣ヘ（東京府ヲ除ク）'),
        ('虎列刺病予防法必得', '虎列刺病豫防法心得'),
    ),
    '835181-010': (('亜細亜虎列刺', '亞細亞虎列刺'),),
    '835181-014': (('人体', '人體'),),
    '836957-004': (
        ('今新たんい', '今新たに'),
        ('空気', '空氣'),
        ('湿気', '濕氣'),
        ('大小両便所', '大小兩便所'),
    ),
    '837084-004': (('沸かしたるのもを冷し', '沸かしたるものを冷し'),),
    '837084-009': (
        ('其伝染するもの', '其傳染するもの'),
        ('十全の予防法', '十全の豫防法'),
    ),
    '837084-010': (('喉頭気管コロープ性炎予防心得', '喉頭氣管コロープ性炎豫防心得'),),
}


def main_text(raw, page):
    """Read the published main-text stream, preserving case, kana and printed order."""
    raw = re.sub(r'(?m)^【(?:右|左)丁?】[^\S\n]*$', '', raw)
    raw = re.sub(r'〖[^〗]*〗|#[1-9][0-9]*|／', '', raw)
    # The one ASCII reading guide in this draw. Other ASCII parentheses carry body text.
    if page == '836957-019':
        raw = raw.replace('一生(いつしやう)', '一生')
    raw = re.sub(r'（[^（）\n]*）', '', raw)
    raw = re.sub(r'《振り仮名：([^｜》]+)｜[^》]*》', r'\1', raw)
    raw = re.sub(r'《割書：([^》]*)》', lambda match: match[1].replace('｜', ''), raw)
    raw = re.sub(r'《題：([^》]+)》', r'\1', raw)
    if re.search(r'[《》〖〗｜【】（）#]', raw):
        raise ValueError(f'{page}: unhandled publication markup')
    remove_spacing = str.maketrans('', '', ' \t　')
    text = '\n'.join(line.translate(remove_spacing) for line in raw.splitlines() if line.strip())
    for old, new in CORRECTIONS.get(page, ()):
        if old not in text:
            raise ValueError(f'{page}: missing correction anchor {old!r}')
        text = text.replace(old, new)
    if not text:
        raise ValueError(f'{page}: empty main text')
    return text + '\n'


def draw(inputs, output):
    if inputs == output:
        raise ValueError('put the source files and derived text in separate folders')
    release = (inputs / 'release.md').read_text(encoding='utf-8')
    if 'https://creativecommons.org/licenses/by-sa/4.0/' not in release:
        raise ValueError('pinned Minna de Honkoku release lacks the expected CC BY-SA 4.0 link')
    with INVENTORY.open(newline='', encoding='utf-8') as handle:
        candidates = list(csv.DictReader(handle))
    manifests = {}
    for pid in sorted({row['ndl_pid'] for row in candidates}):
        manifest = json.loads((inputs / f'{pid}.json').read_text(encoding='utf-8'))
        metadata = {item['label']: item['value'] for item in manifest['metadata']}
        if metadata.get('Access Restrictions') != 'PDM' or metadata.get('Persistent ID') != f'info:ndljp/pid/{pid}':
            raise ValueError(f'{pid}: NDL identity or Public Domain Mark differs from the audit')
        manifests[pid] = manifest
    rows, derived = [], {}
    for row in candidates:
        pid, number = row['ndl_pid'], int(row['canvas'])
        page = f'{pid}-{number:03d}'
        canvas = manifests[pid]['sequences'][0]['canvases'][number - 1]
        service = canvas['images'][0]['resource']['service']['@id']
        if canvas['label'] != str(number) or row['image_url'] != f'{service}/full/2400,/0/default.jpg':
            raise ValueError(f'{page}: candidate URL and IIIF canvas disagree')
        image, transcript = inputs / f'{page}.jpg', inputs / f'{page}.txt'
        for path, wanted in ((image, row['image_sha256']), (transcript, row['transcription_sha256'])):
            if C.sha256(path) != wanted:
                raise ValueError(f'{path.name}: SHA-256 differs from the audit')
        truth = output / f'{page}.txt'
        rows.append({
            'source': 'ndl-minna-de-honkoku',
            'collection': f"National Diet Library · {manifests[pid]['label']}",
            'page_id': f'{pid}/{number}',
            'stratum': 'N7',
            'language': 'Japanese',
            'script': 'Jpan',
            'era': 'Meiji (1877–1884)',
            'kind': 'Vertical print',
            'item_url': f'https://dl.ndl.go.jp/pid/{pid}/1/{number}',
            'licence': RIGHTS,
            'convention': CONVENTION,
            'contamination': OVERLAP,
            'publish_image': True,
            'over_cap': False,
            'image': str(image),
            'truth': str(truth),
        })
        derived[truth] = main_text(transcript.read_text(encoding='utf-8'), page)
    output.mkdir(parents=True, exist_ok=True)
    for truth, content in derived.items():
        truth.write_text(content, encoding='utf-8', newline='\n')
    C.write_jsonl(output / 'draw.jsonl', rows)
    print(f'{len(rows)} audited spreads prepared in {output / "draw.jsonl"}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    draw(args.inputs.resolve(), args.output.resolve())
