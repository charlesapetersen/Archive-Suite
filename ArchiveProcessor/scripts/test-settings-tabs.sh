#!/bin/bash
# Key-free ($0) self-test of the Settings window's tabs (W49.proc-settings-redesign-core): runs
# SettingsTabsTestDriver headless, which checks that every setting has exactly one home tab (`SettingsTabOwnership`),
# that the Advanced groups know their defaults and count and reset as the Processing tab says, that every route row has
# a tier, and that the reader menu and presets read the backend flags as a run does. Then holds each tab's source to the
# owner table: a stored setting a tab's file writes (a `$binding`, an assignment or a toggle) must be one the table gives
# that tab, unless the line says `// side effect`; holds the Advanced defaults to every `@AppStorage` declaration of the
# same key with a literal default; and checks that none of the eight retired panels, the level gate, the stage cards,
# the old settings sheet or interview or their tests is back, that the reader and document-break choices each have one
# picker in the window, that the long methodology is in REFERENCE.md's Handbook (whose headings the `?` links land
# on) rather than the window, and that the window shows no "Not switched on yet" / "Read with this" split. No model
# call, no network, no Keychain read, no window, never the corpus.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/require-unsandboxed.sh"   # no app launch inside the Codex sandbox
set -euo pipefail
cd "$(dirname "$0")/.."

bin="$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
if [ ! -x "$bin" ]; then
    echo "ArchiveProcessor is not built; run the documented Debug build first." >&2
    exit 1
fi

work=$(mktemp -d)
source "$PWD/scripts/test-child.sh"
processor_test_init "$work"
report="$work/result.txt"
log="$work/app.log"
ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$work/backup" \
    SETTINGS_TABS_TEST=1 SETTINGS_TABS_TEST_OUT="$report" \
    processor_test_start pid "$bin" >"$log" 2>&1

for _ in $(seq 1 90); do
    [ -f "$report" ] && break
    sleep 1
done

if [ ! -f "$report" ]; then
    echo "Settings tabs test timed out." >&2
    tail -40 "$log" >&2
    exit 1
fi

grep -v '^OWNER \|^DEFAULT ' "$report"
grep -q '^ALL PASS$' "$report" || exit 1

# The source check: each file a tab draws, and the tab it belongs to.
python3 - "$report" "$PWD/macOS/Sources/ArchiveProcessor" <<'PY'
import re, sys
report, src = sys.argv[1], sys.argv[2]
owner = {}
for line in open(report):
    if line.startswith('OWNER '):
        key, panel = line[len('OWNER '):].rstrip('\n').rsplit(' ', 1)
        owner[key] = panel
defaults = {}
for m in re.finditer(r'static let (\w+) = "([^"]+)"', open(f'{src}/Models/DefaultsKeys.swift').read()):
    defaults[m.group(1)] = m.group(2)
files = {
    'Views/Settings/SettingsGeneralTab.swift': 'general',
    'Views/Settings/SettingsProcessingTab.swift': 'processing',
    'Views/Settings/SettingsReaderPicker.swift': 'processing',
    'Views/Settings/SettingsPresets.swift': 'general',
    'Views/Settings/SettingsEstimateFooter.swift': None,   # reads only
    'Views/SegmentationChooserView.swift': 'processing',
    'Views/Settings/SettingsOutputTab.swift': 'output',
    'Views/Settings/SettingsCaptureTab.swift': 'capture',
    'Views/Settings/SettingsModelsTab.swift': 'models',
    'Views/Settings/SettingsLocalAI.swift': 'models',
    'Views/Settings/SettingsSubscriptionsTab.swift': 'subscriptions',
    'Views/Settings/SettingsAPIsTab.swift': 'apis',
    'Views/Settings/SettingsAdvancedTab.swift': 'advanced',
}
layered = dict(re.findall(r'static let (\w+) = SettingsKey\(rawValue: "([^"]+)"\)',
                          open(f'{src}/Settings/SettingsLayers.swift').read()))
bad, checked = [], 0
for rel, panel in files.items():   # panel: the tab
    text = open(f'{src}/{rel}').read()
    for m in re.finditer(r'@AppStorage\((DefaultsKeys\.(\w+)|AppAppearance\.defaultsKey)\)\s+(?:private\s+)?var\s+(\w+)', text):
        key = defaults.get(m.group(2)) if m.group(2) else 'archiveAppearance'   # AppAppearance.defaultsKey
        name = m.group(3)
        writes = [l for l in text.split('\n')
                  if (re.search(r'\$' + name + r'\b', l) or re.search(r'(?<![\w.])' + name + r'\s*=(?!=)', l)
                      or re.search(r'(?<![\w.])' + name + r'\.toggle\(\)', l))
                  and '@AppStorage' not in l and '// side effect' not in l]
        if not writes:
            continue
        checked += 1
        if panel is None or owner.get(key) != panel:
            bad.append(f'{rel}: writes {key} (owned by {owner.get(key, "no tab")})')
    # Writes that are not `@AppStorage` bindings: a layered key through the scope, a defaults key set directly.
    for lineno, l in enumerate(text.split('\n'), 1):
        if '// side effect' in l:
            continue
        for m in re.finditer(r'scope\.set\(\.(\w+)', l):
            key = layered.get(m.group(1), m.group(1))
            checked += 1
            if panel is None or owner.get(key) != panel:
                bad.append(f'{rel}:{lineno}: writes {key} (owned by {owner.get(key, "no tab")})')
        for m in re.finditer(r'\bd\.set\([^\n]*forKey: DefaultsKeys\.(\w+)\)', l):
            key = defaults.get(m.group(1))
            checked += 1
            if panel is None or owner.get(key) != panel:
                bad.append(f'{rel}:{lineno}: writes {key} (owned by {owner.get(key, "no tab")})')
if bad:
    print('FAIL source: a tab writes a setting it does not own'); print('\n'.join(bad)); sys.exit(1)
print(f'PASS source: the {checked} stored settings the tabs write are each written by their home tab only')

# The Advanced groups' defaults against the app's own declarations.
import glob, json
table = {}
for line in open(report):
    if line.startswith('DEFAULT '):
        key, value = line[len('DEFAULT '):].rstrip('\n').split('\t', 1)
        try: table[key] = json.loads(value)
        except ValueError: sys.exit(f"FAIL defaults: unreadable DEFAULT line {line!r}")
names = {v: k for k, v in defaults.items()}
wrong, compared = [], 0
for path in glob.glob(f'{src}/**/*.swift', recursive=True):
    text = open(path).read()
    for m in re.finditer(r'@AppStorage\(DefaultsKeys\.(\w+)\)\s+(?:private\s+)?var\s+\w+(?:\s*:\s*[\w.]+)?\s*=\s*([^\n]+)', text):
        key = defaults.get(m.group(1))
        expr = m.group(2).strip().split('//')[0].strip()
        if key not in table:
            continue
        if expr in ('true', 'false'):
            lit = expr == 'true'
        elif re.fullmatch(r'-?\d+(\.\d+)?', expr):
            lit = float(expr)
        elif re.fullmatch(r'"[^"]*"', expr):
            lit = expr[1:-1]
        else:
            continue   # an enum case or a constant: the driver's own checks cover the table's value
        compared += 1
        want = table[key]
        same = (abs(float(want) - lit) < 1e-9) if isinstance(lit, float) and not isinstance(want, (bool, str)) else want == lit
        if not same:
            wrong.append(f'{path[len(src)+1:]}: {key} defaults to {expr}, SettingsAdvanced says {want!r}')
if wrong:
    print('FAIL defaults: a default differs from SettingsAdvanced'); print('\n'.join(wrong)); sys.exit(1)
print(f'PASS defaults: the {compared} literal @AppStorage defaults of Advanced settings match SettingsAdvanced')

# The retired window is gone, and the window draws no solver-against-run split.
import os
retired = ['Views/SettingsPanels', 'Views/SettingsStageCards.swift', 'Settings/SettingsLevels.swift',
           'Settings/SettingsPanels.swift', 'Views/CollectionSettingsSection.swift', 'Views/LocalModelSettingsView.swift',
           'Views/CollectionInterviewView.swift', 'Views/SettingsSheetView.swift',
           'Settings/SettingsPanelsTestDriver.swift', '../../Tests/ArchiveProcessorUITests/SettingsPanelsUITests.swift',
           '../../Tests/ArchiveProcessorUITests/SettingsLevelsUITests.swift', '../../../scripts/test-settings-panels.sh']
back = [os.path.normpath(r) for r in retired if os.path.exists(f'{src}/{r}')]
if back:
    sys.exit('FAIL retired: ' + ', '.join(back) + ' came back')
split = []
for path in glob.glob(f'{src}/Views/Settings/*.swift') + [f'{src}/Views/SettingsView.swift']:
    text = open(path).read()
    for phrase in ('Not switched on yet', 'Read with this', 'SettingsLevel', 'settingsLevel'):
        if phrase in text:
            split.append(f'{path[len(src)+1:]}: {phrase}')
if split:
    print('FAIL split: the Settings window still says'); print('\n'.join(split)); sys.exit(1)
print('PASS retired: no legacy panel, level gate, stage card, old sheet or old test, and no split wording in the window')

# No stacked pickers: the reader and the document-break approach each have one picker in the Settings window, on
# Processing (the old window stacked a stage card's menu, a panel's pickers and the chooser for the same choice).
pickers = {'ap.settings.readerPicker': 'SettingsReaderPicker(', 'ap.segmentation.picker': 'SegmentationChooserView('}
window = glob.glob(f'{src}/Views/Settings/*.swift') + [f'{src}/Views/SettingsView.swift']
stacked = []
for ident, view in pickers.items():
    homes = [p for p in glob.glob(f'{src}/**/*.swift', recursive=True)
             if f'"{ident}"' in open(p).read() and 'TestDriver' not in p]
    uses = sum(open(p).read().count(view) for p in window)
    if len(homes) != 1 or uses != 1:
        stacked.append(f'{ident}: declared in {len(homes)} files, {view[:-1]} placed {uses} times in the window')
if stacked:
    print('FAIL stacked: a choice has more than one picker'); print('\n'.join(stacked)); sys.exit(1)
print('PASS stacked: one reader picker and one document-break picker in the Settings window')

# The long methodology lives in REFERENCE.md §"Settings Handbook", not in the window, and every `?` link lands on a
# heading there (GitHub's anchor: lower case, punctuation dropped, spaces to hyphens).
reference = open(f'{src}/../../../REFERENCE.md').read()
anchors = {re.sub(r'\s', '-', re.sub(r'[^\w\s-]', '', h.strip().lower()))
           for h in re.findall(r'^#{2,4} (.+)$', reference, re.M)}
handbook = re.search(r'enum Section: String, CaseIterable \{(.*?)\n    \}', open(f'{src}/Views/SettingsView.swift').read(), re.S)
sections = re.findall(r'case \w+ = "([^"]+)"', handbook.group(1)) if handbook else []
missing = [a for a in sections if a not in anchors]
if not sections or missing:
    sys.exit(f'FAIL handbook: no Handbook sections found' if not sections else f'FAIL handbook: no REFERENCE.md heading for {missing}')
moved = ['All routes use the same documents', 'conditional on the truth', 'at about 3 seconds a place',
         'Stamps, signatures and notes in the margin', 'What a better figure would need', 'is not offered yet']
prose = [f'{p[len(src)+1:]}: {m}' for p in window + [f'{src}/Views/SegmentationChooserView.swift',
         f'{src}/Views/SettingsRangeView.swift', f'{src}/Settings/SettingsSheetModel.swift', f'{src}/Settings/SettingsAdvisor.swift']
         for m in moved if m in open(p).read()]
if prose:
    print('FAIL prose: methodology the Handbook holds is back in the window'); print('\n'.join(prose)); sys.exit(1)
print(f'PASS handbook: the {len(sections)} Handbook links land on REFERENCE.md headings, and the long methodology is out of the window')
PY
