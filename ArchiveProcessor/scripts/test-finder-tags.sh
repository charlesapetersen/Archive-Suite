#!/bin/bash
# test-finder-tags.sh — the Spotlight-free Finder-tag read, and the E2E oracle that depends on it.
#
# Three lanes, no app build, no key, no cost, no network:
#   1. `finder_tags.py --self-test`  — every status branch of the reader against a scratch fixture.
#   2. `assert_mac.py` end-to-end    — a TESTOUT whose expected year exists ONLY as a Finder tag.
#   3. `tier2_assert.py`             — every Process Files tagging mode fails closed when its tag read is blind.
#
# Lane 2 is the point. It builds the incident (Wave 26 · W26.oracle) inside the test lane: a fixture
# under /tmp that Spotlight has never indexed, tagged on disk. Four assertions, and each one is there
# because without it lane 2 could pass for the wrong reason:
#   (a) `mdls` finds no year on that fixture     — the predecessor was blind, measured, not assumed;
#   (b) `assert_mac.py` PASSES on it             — the xattr read supplies what mdls could not;
#   (c) strip the tag and it FAILS               — so (b) passed BECAUSE of the tag, not despite it;
#   (d) make the tag unreadable and it FAILS     — but says the check went blind rather than blaming
#                                                  tagging (the "no tags" vs "couldn't read" split).
# Plus: the oracle writes nothing (mtimes + tags unchanged across a run).
#
# Usage: ./scripts/test-finder-tags.sh      Exit 0 = PASS. Writes only under mktemp.
set -uo pipefail
cd "$(dirname "$0")"
HERE="$PWD"

echo "=== lane 1: finder_tags.py --self-test ==="
python3 "$HERE/finder_tags.py" --self-test || { echo "RESULT: FAIL (reader self-test)"; exit 1; }

echo
echo "=== lane 2: assert_mac.py against a tag-only year, under /tmp ==="
python3 - "$HERE" <<'PY' || exit 1
import binascii, json, os, plistlib, shutil, subprocess, sys, tempfile

here = sys.argv[1]
ORACLE = os.path.join(here, 'assert_mac.py')
TAG_XATTR = 'com.apple.metadata:_kMDItemUserTags'
YEAR, TOKEN = '1962', 'MEMO-ALPHA-4471'
fails = []


def check(cond, msg):
    print(("  ok   " if cond else "  FAIL ") + msg)
    if not cond:
        fails.append(msg)


def write_tags(path, tags):
    blob = binascii.hexlify(plistlib.dumps(tags, fmt=plistlib.FMT_BINARY)).decode()
    subprocess.run(['xattr', '-wx', TAG_XATTR, blob, path], check=True)


# /tmp on purpose: this is where e2e-phone-mac.sh puts TESTOUT, and it is not Spotlight-indexed.
root = tempfile.mkdtemp(prefix='ap-e2e-oracletest-', dir='/tmp')
try:
    testout = os.path.join(root, 'out')
    os.makedirs(testout)
    pdf = os.path.join(testout, 'doc.pdf')          # NB: the YEAR must not appear in any filename
    with open(pdf, 'wb') as f:
        f.write(b'%PDF-1.4 scratch\n')
    write_tags(pdf, [YEAR, '03 March', 'Unread'])
    # Stand in for PDFKit. The year must come from the Finder tag.
    pdftext = os.path.join(root, 'pdftext')
    with open(pdftext, 'w') as f:
        f.write(f"#!/bin/sh\nprintf '%s\\n' '{TOKEN}'\n")
    os.chmod(pdftext, 0o700)
    # Keep expected values outside the output directory.
    gt = os.path.join(root, 'ground_truth.json')
    with open(gt, 'w') as f:
        json.dump([{'file': 'doc.pdf', 'token': TOKEN, 'year': YEAR}], f)

    def oracle():
        return subprocess.run([sys.executable, ORACLE, testout, gt, pdftext],
                              capture_output=True, text=True, cwd='/')   # foreign cwd on purpose

    # (a) the predecessor's read, on this exact fixture.
    mdls = subprocess.run(['mdls', '-name', 'kMDItemUserTags', pdf], capture_output=True, text=True)
    print(f"       mdls rc={mdls.returncode} out={mdls.stdout.strip()!r}")
    check(YEAR not in mdls.stdout,
          f"mdls cannot see the year tag here — the old oracle was blind, not merely fragile")

    # (b) the oracle passes, and says what it read.
    r = oracle()
    check(r.returncode == 0, f"oracle PASSES with the year only in a Finder tag (rc={r.returncode})")
    check(f"'{YEAR}'" in r.stdout and 'no Spotlight' in r.stdout,
          "oracle reports the tags it read from the xattr")
    if r.returncode != 0:
        print('\n'.join('       | ' + x for x in r.stdout.splitlines()))

    # no-write: the oracle is a reader.
    before = (os.stat(pdf).st_mtime_ns, subprocess.run(['xattr', '-px', TAG_XATTR, pdf],
                                                       capture_output=True, text=True).stdout)
    oracle()
    after = (os.stat(pdf).st_mtime_ns, subprocess.run(['xattr', '-px', TAG_XATTR, pdf],
                                                      capture_output=True, text=True).stdout)
    check(before == after, "oracle wrote nothing (mtime + tag xattr unchanged)")

    # (d) unreadable tags: must fail, but must not blame tagging.
    os.chmod(pdf, 0o000)
    try:
        r = oracle()
    finally:
        os.chmod(pdf, 0o644)
    check(r.returncode == 1, f"unreadable tags -> FAIL (rc={r.returncode})")
    check('could not READ Finder tags' in r.stdout, "unreadable tags are reported as a blind read")
    check('may be a blind check rather than a real failure' in r.stdout,
          "the year failure does not misattribute a blind read to broken tagging")

    # (c) the mutation that proves (b) was caused by the tag.
    subprocess.run(['xattr', '-d', TAG_XATTR, pdf], check=True)
    r = oracle()
    check(r.returncode == 1, f"tag stripped -> FAIL (rc={r.returncode}); (b) passed BECAUSE of the tag")
    check('(none)' in r.stdout, "oracle reports no tags on output when there are none")
finally:
    shutil.rmtree(root, ignore_errors=True)

if fails:
    print(f"\nRESULT: FAIL ({len(fails)} failures)")
    sys.exit(1)
print("\nRESULT: PASS")
PY

echo
echo "RESULT: PASS — reader self-test + oracle differential both green"

echo
echo "=== lane 3: tier2_assert.py rejects unreadable tags in every mode ==="
python3 - "$HERE" <<'PY' || exit 1
import contextlib, io, os, shutil, sys, tempfile

here = sys.argv[1]
sys.path.insert(0, here)
import tier2_assert

fails = []


def check(cond, msg):
    print(("  ok   " if cond else "  FAIL ") + msg)
    if not cond:
        fails.append(msg)


root = tempfile.mkdtemp(prefix='ap-tier2-assert-oracletest-', dir='/tmp')
old_argv, old_facts, old_pdf_reader = (sys.argv, tier2_assert.pdf_facts, tier2_assert.PdfReader)
old_catalogue = tier2_assert.read_catalogue
try:
    pdf = os.path.join(root, 'doc.pdf')
    with open(pdf, 'wb') as f:
        f.write(b'%PDF-1.4 scratch fixture\n')
    with open(os.path.join(root, 'manifest.tsv'), 'w') as f:
        f.write('# provider scratch\n')
        f.write('doc.pdf\tdocument_start\tsucceeded\n')

    # The PDF structure is separately asserted by pypdf in production. This scratch test isolates the tag
    # oracle: a valid two-page/text answer makes a failure prove that `read_tags` is fail-closed, not PDF noise.
    tier2_assert.PdfReader = object()
    tier2_assert.pdf_facts = lambda _path: (2, 'Extracted text. scratch')
    tier2_assert.read_catalogue = lambda _path: (
        {'fileID': 'fixture', 'fileFields': {}},
        {'id': 'doc', 'ownerFileID': 'fixture', 'fields': {}},
    )

    # This is a real unreadable output fixture, not merely a mocked status:
    # finder_tags.read_tags must return UNREADABLE for the output xattr when
    # the PDF is mode 000.
    os.chmod(pdf, 0o000)

    for mode in ('none', 'copySource', 'automatic'):
        sys.argv = ['tier2_assert.py', root, mode]
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = tier2_assert.main()
        text = out.getvalue()
        check(rc == 1, f'{mode}: unreadable tag read -> FAIL (rc={rc})')
        check('Finder metadata could not be read' in text, f'{mode}: failure names the unreadable tag read')
        check('RESULT: PASS' not in text, f'{mode}: never reports a blind PASS')
        if mode == 'automatic':
            check('output projects Finder metadata' not in text,
                  'automatic: does not misreport a blind read as projected tags')

    # The converse is load-bearing: an xattr that is demonstrably absent is the valid no-tags result for
    # PROCESSFILES_TAGGING=none, not an unreadable failure with a more convenient name.
    os.chmod(pdf, 0o644)
    sys.argv = ['tier2_assert.py', root, 'none']
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        rc = tier2_assert.main()
    check(rc == 0, f'none: verified-absent tag xattr -> PASS (rc={rc})')
    check('RESULT: PASS' in out.getvalue(), 'none: distinguishes verified absence from unreadable')
finally:
    sys.argv = old_argv
    tier2_assert.pdf_facts, tier2_assert.PdfReader, tier2_assert.read_catalogue = old_facts, old_pdf_reader, old_catalogue
    if os.path.exists(pdf):
        os.chmod(pdf, 0o644)
    shutil.rmtree(root, ignore_errors=True)

if fails:
    print(f'\nRESULT: FAIL ({len(fails)} failures)')
    sys.exit(1)
print('\nRESULT: PASS — tier2_assert rejects every blind tag read')
PY
