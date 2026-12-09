// Functional tests for the beta report form's server (Code.gs + Setup.gs) against in-memory Drive,
// plus an end-to-end run of pull-reports.py against the pull endpoint served over local HTTP.
// Run: node ops/beta-intake/test/run-tests.mjs
import { readFileSync, mkdtempSync, readdirSync, existsSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn, spawnSync } from 'node:child_process';
import http from 'node:http';
import vm from 'node:vm';
import assert from 'node:assert/strict';

const here = dirname(fileURLToPath(import.meta.url));
const appDir = join(here, '..');
const { install } = createRequire(import.meta.url)('./gas-mock.js');

function fresh() {
  const ctx = vm.createContext({ Buffer, console });
  const mock = install(ctx);
  for (const f of ['Code.gs', 'Setup.gs']) vm.runInContext(readFileSync(join(appDir, f), 'utf8'), ctx, { filename: f });
  return { ctx, mock };
}
const run = (ctx, src) => vm.runInContext(src, ctx);
// Results cross the vm realm boundary, so compare their plain JSON shape.
const plain = (v) => JSON.parse(JSON.stringify(v));
const deq = (a, b, m) => assert.deepEqual(plain(a), plain(b), ...(m ? [m] : []));
const b64 = (s) => Buffer.from(s).toString('base64');
let passed = 0;
function test(name, fn) { return Promise.resolve().then(fn).then(() => { passed++; console.log('ok   ' + name); }); }

function withTesters(names) {
  const { ctx, mock } = fresh();
  run(ctx, 'setup()');
  run(ctx, `NEW_TESTERS = ${JSON.stringify(names)}; addTesters()`);
  const tokens = Object.keys(JSON.parse(mock.store.TESTERS));
  const byName = {};
  for (const t of tokens) byName[JSON.parse(mock.store.TESTERS)[t].name] = t;
  return { ctx, mock, byName };
}
const draft = (fields, severity = 'S3') => ({ fields, severity });

await test('setup creates a private folder, pull token and contact address, and is repeatable', () => {
  const { ctx, mock } = fresh();
  run(ctx, 'setup()');
  const root = mock.store.ROOT_FOLDER_ID;
  const pull = mock.store.PULL_TOKEN;
  assert.ok(root && pull.length >= 64);
  assert.equal(mock.store.CONTACT_EMAIL, 'owner@example.com');
  run(ctx, 'setup()');
  assert.equal(mock.store.ROOT_FOLDER_ID, root);
  assert.equal(mock.store.PULL_TOKEN, pull);
  const subs = Object.values(mock.items).filter((i) => i.kind === 'folder' && i.parents[0] === root).map((i) => i.name).sort();
  deq(subs, ['drafts', 'reports']);
});

await test('each tester gets one link; unknown, short and revoked tokens see only the refusal page', () => {
  const { ctx, mock, byName } = withTesters(['Ada', 'Ben']);
  assert.equal(Object.keys(byName).length, 2);
  assert.ok(mock.log.some((l) => l.startsWith('Ada: https://script.example/exec?t=' + byName.Ada)));
  run(ctx, `NEW_TESTERS = ['Ada']; addTesters()`);
  assert.equal(Object.keys(JSON.parse(mock.store.TESTERS)).length, 2, 'a second run reuses the link');
  const page = ctx.doGet({ parameter: { t: byName.Ada } });
  assert.equal(page._vars.testerName, 'Ada');
  assert.equal(page._vars.token, byName.Ada);
  for (const t of [undefined, '', 'abc', 'x'.repeat(64)]) {
    assert.match(ctx.doGet({ parameter: { t } }).getContent(), /isn’t working/);
  }
  run(ctx, `REVOKE_TESTERS = ['Ben']; revokeTesters()`);
  assert.match(ctx.doGet({ parameter: { t: byName.Ben } }).getContent(), /isn’t working/);
  assert.throws(() => ctx.getState(byName.Ben), /no longer active/);
});

await test('owner setup functions refuse a web visitor, who could otherwise call them through the page bridge', () => {
  const { ctx, mock, byName } = withTesters(['Ada']);
  const pull = mock.store.PULL_TOKEN;
  for (const visitor of ['', 'someone@else.com']) {
    mock.session.active = visitor;
    for (const fn of ['setup', 'addTesters', 'revokeTesters', 'listTesters', 'showPullLink', 'rotatePullLink']) {
      assert.throws(() => run(ctx, fn + '()'), /Only the owner/, fn);
    }
  }
  assert.equal(mock.store.PULL_TOKEN, pull);
  assert.ok(ctx.getState(byName.Ada), 'testers are unaffected');
});

await test('autosave keeps revisions, refuses a stale save with the stored copy, and allows an explicit overwrite', () => {
  const { ctx, mock, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  assert.equal(ctx.getState(t).draft, null);
  const r1 = ctx.saveDraft(t, draft({ tried: 'one' }), 0, false);
  assert.equal(r1.rev, 1);
  const r2 = ctx.saveDraft(t, draft({ tried: 'two' }), 1, false);
  assert.equal(r2.rev, 2);
  const stale = ctx.saveDraft(t, draft({ tried: 'other computer' }), 1, false);
  assert.equal(stale.conflict, true);
  assert.equal(stale.server.fields.tried, 'two');
  const forced = ctx.saveDraft(t, draft({ tried: 'kept' }), 1, true);
  assert.equal(forced.rev, 3);
  assert.equal(ctx.getState(t).draft.fields.tried, 'kept');
  const file = Object.values(mock.items).find((i) => i.kind === 'file' && i.name.endsWith('.json') && i.name !== 'index.json');
  assert.equal(file.versions, 2, 'later saves rewrite the same Drive file, keeping its version history');
});

await test('only known fields are stored, sizes are capped, severity is checked, attachments come from the server', () => {
  const { ctx, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  ctx.saveDraft(t, { fields: { tried: 'x'.repeat(30000), evil: 'no', happened: 7 }, severity: 'S0',
    attachments: [{ fileId: 'f1', name: 'forged' }] }, 0, false);
  const d = ctx.getState(t).draft;
  assert.equal(d.fields.tried.length, 20000);
  assert.equal(d.fields.happened, '7');
  assert.equal(d.fields.evil, undefined);
  assert.equal(d.severity, 'unsure');
  deq(d.attachments, []);
});

await test('attachments upload into the draft, respect the size and count limits, and can be removed', () => {
  const { ctx, mock, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  ctx.saveDraft(t, draft({ tried: 'a' }), 0, false);
  const up = ctx.uploadAttachment(t, '../evil/Reader.ips', 'text/plain', b64('crash text'));
  assert.equal(up.rev, 2);
  assert.equal(up.attachment.name, '.._evil_Reader.ips'.replace(/^\.+/, ''));
  assert.equal(Buffer.from(mock.items[up.attachment.fileId].bytes).toString(), 'crash text');
  assert.throws(() => ctx.uploadAttachment(t, 'big.bin', '', Buffer.alloc(10 * 1024 * 1024 + 1).toString("base64")), /larger than 10 MB/);
  assert.throws(() => ctx.uploadAttachment(t, 'empty', '', ''), /empty/);
  for (let i = 0; i < 7; i++) ctx.uploadAttachment(t, `s${i}.png`, 'image/png', b64('png' + i));
  assert.throws(() => ctx.uploadAttachment(t, 'ninth.png', 'image/png', b64('x')), /at most 8/);
  const rm = ctx.removeAttachment(t, up.attachment.fileId);
  assert.equal(rm.ok, true);
  assert.equal(mock.items[up.attachment.fileId].trashed, true);
  assert.equal(ctx.getState(t).draft.attachments.length, 7);
  assert.equal(ctx.removeAttachment(t, 'f-nope').ok, false);
  // The client's stale rev after an upload must be the one the upload returned.
  assert.equal(ctx.saveDraft(t, draft({ tried: 'b' }), 1, false).conflict, true);
});

await test('sending files the report with its attachments, clears the draft, and lists it only for its tester', () => {
  const { ctx, mock, byName } = withTesters(['Ada', 'Ben']);
  const t = byName.Ada;
  const s1 = ctx.saveDraft(t, draft({ title: 'Search empty', tried: 'searched' }), 0, false);
  const up = ctx.uploadAttachment(t, 'log.log', 'text/plain', b64('log'));
  assert.throws(() => ctx.submitReport(t, draft({}), up.rev, false, 'UA'), /what you tried/);
  const sent = ctx.submitReport(t, draft({ title: 'Search empty', tried: 'searched', happened: 'nothing' }, 'S2'), up.rev, false, 'UA');
  assert.equal(sent.ok, true);
  const report = Object.values(mock.items).find((i) => i.name === 'report.json');
  const json = JSON.parse(Buffer.from(report.bytes).toString());
  assert.equal(json.schema, 'archive-suite-beta-report/1');
  assert.equal(json.tester.name, 'Ada');
  assert.equal(json.severity, 'S2');
  assert.equal(json.fields.happened, 'nothing');
  assert.equal(json.attachments.length, 1);
  deq(mock.items[up.attachment.fileId].parents, report.parents, 'attachment moved beside report.json');
  const st = ctx.getState(t);
  assert.equal(st.draft, null);
  deq(st.submitted.map((r) => r.title), ['Search empty']);
  deq(ctx.getState(byName.Ben).submitted, []);
  // The next report starts fresh.
  assert.equal(ctx.saveDraft(t, draft({ tried: 'next' }), 0, false).rev, 1);
  assert.notEqual(ctx.getState(t).draft.draftId, json.reportId.split('-')[1]);
  void s1;
});

await test('a report sent without any autosave still files, and a stale send is refused', () => {
  const { ctx, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  assert.equal(ctx.submitReport(t, draft({ happened: 'quick' }), 0, false, '').ok, true);
  ctx.saveDraft(t, draft({ tried: 'x' }), 0, false);
  ctx.saveDraft(t, draft({ tried: 'y' }), 1, false);
  assert.equal(ctx.submitReport(t, draft({ tried: 'z' }), 1, false, '').conflict, true);
});

await test('a send that fails part way is finished by the retry, not filed twice', () => {
  const { ctx, mock, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  const up = ctx.uploadAttachment(t, 'a.png', 'image/png', b64('A'));
  const realWrite = ctx.writeIndex_;
  ctx.writeIndex_ = () => { throw new Error('Drive hiccup'); };
  assert.throws(() => ctx.submitReport(t, draft({ tried: 'x' }), up.rev, false, ''), /hiccup/);
  ctx.writeIndex_ = realWrite;
  const retry = ctx.submitReport(t, draft({ tried: 'x' }), 0, false, '');
  assert.equal(retry.ok, true);
  const folders = Object.values(mock.items).filter((i) => i.kind === 'folder' && i.name.startsWith(retry.reportId));
  assert.equal(folders.length, 1);
  const pull = JSON.parse(ctx.doGet({ parameter: { pull: mock.store.PULL_TOKEN } }).getContent());
  assert.equal(pull.reports.length, 1);
  deq(mock.items[up.attachment.fileId].parents, [folders[0].id]);
  assert.equal(ctx.getState(t).draft, null);
});

await test('files are opened by stored ID, so a same-named file in the folder changes nothing', () => {
  const { ctx, mock, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  ctx.saveDraft(t, draft({ tried: 'real' }), 0, false);
  const real = Object.values(mock.items).find((i) => i.kind === 'file' && i.name.endsWith('.json'));
  ctx.DriveApp.getFolderById(mock.store.DRAFTS_FOLDER_ID).createFile(real.name, '{"rev":99,"fields":{"tried":"decoy"}}', 'application/json');
  assert.equal(ctx.getState(t).draft.fields.tried, 'real');
  assert.equal(ctx.saveDraft(t, draft({ tried: 'next' }), 1, false).rev, 2);
});

await test('tester links need the /exec address; a /dev address is refused', () => {
  const { ctx, mock } = fresh();
  run(ctx, 'setup()');
  ctx.ScriptApp.getService = () => ({ getUrl: () => 'https://script.example/dev' });
  assert.throws(() => run(ctx, `NEW_TESTERS = ['Ada']; addTesters()`), /ending in \/exec/);
  run(ctx, `WEB_APP_URL = 'https://script.google.com/macros/s/ID/exec'; addTesters()`);
  assert.ok(mock.log.some((l) => l.startsWith('Ada: https://script.google.com/macros/s/ID/exec?t=')));
});

await test('one tester’s uploads are capped in total, across reports', () => {
  const { ctx, mock, byName } = withTesters(['Ada', 'Ben']);
  const key = ctx.testerKey_(byName.Ada);
  mock.store['USED_' + key] = String(300 * 1024 * 1024 - 2);
  assert.throws(() => ctx.uploadAttachment(byName.Ada, 'x', '', b64('abc')), /as much as this form can hold/);
  assert.equal(ctx.uploadAttachment(byName.Ben, 'x', '', b64('abc')).ok, true);
});

await test('one unreadable report does not hide the others from the pull listing', () => {
  const { ctx, mock, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  ctx.submitReport(t, draft({ tried: 'one' }), 0, false, '');
  ctx.submitReport(t, draft({ tried: 'two' }), 0, false, '');
  const first = JSON.parse(ctx.doGet({ parameter: { pull: mock.store.PULL_TOKEN } }).getContent()).reports[0];
  const idx = JSON.parse(Buffer.from(mock.items[mock.store.INDEX_FILE_ID].bytes).toString());
  delete mock.items[idx.find((r) => r.reportId === first.reportId).reportFileId];
  const out = JSON.parse(ctx.doGet({ parameter: { pull: mock.store.PULL_TOKEN } }).getContent());
  assert.equal(out.reports.length, 1);
  assert.equal(out.unreadable[0].reportId, first.reportId);
});

await test('the pull endpoint needs its token, filters by time, and serves only sent reports’ files', () => {
  const { ctx, mock, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  const up = ctx.uploadAttachment(t, 'shot.png', 'image/png', b64('PNGDATA'));
  ctx.submitReport(t, draft({ title: 'One', tried: 'x' }), up.rev, false, '');
  const pull = (p) => JSON.parse(ctx.doGet({ parameter: p }).getContent());
  assert.equal(pull({ pull: 'wrong' }).ok, false);
  assert.equal(pull({ pull: '' }).ok, false);
  assert.equal(pull({ pull: t }).ok, false, 'a tester token is not a pull token');
  const P = mock.store.PULL_TOKEN;
  const all = pull({ pull: P });
  assert.equal(all.reports.length, 1);
  assert.equal(all.reports[0].fields.title, 'One');
  assert.equal(pull({ pull: P, since: all.reports[0].submittedAt }).reports.length, 0);
  const f = pull({ pull: P, file: up.attachment.fileId });
  assert.equal(Buffer.from(f.base64, 'base64').toString(), 'PNGDATA');
  // A draft's file, the index, and any other file on the owner's Drive are refused.
  ctx.uploadAttachment(t, 'draft.png', 'image/png', b64('DRAFT'));
  const draftFile = Object.values(mock.items).find((i) => i.name === 'draft.png');
  const index = Object.values(mock.items).find((i) => i.name === 'index.json');
  const other = mock.myDrive.createFile('tax-return.pdf', 'secret', 'application/pdf');
  for (const id of [draftFile.id, index.id, other.getId(), 'nope']) assert.equal(pull({ pull: P, file: id }).ok, false, id);
});

await test('no tester token or pull token is written into Drive names or contents', () => {
  const { ctx, mock, byName } = withTesters(['Ada']);
  const t = byName.Ada;
  const up = ctx.uploadAttachment(t, 'a.txt', 'text/plain', b64('a'));
  ctx.submitReport(t, draft({ tried: 'x' }), up.rev, false, '');
  ctx.saveDraft(t, draft({ tried: 'y' }), 0, false);
  for (const it of Object.values(mock.items)) {
    const body = it.bytes ? Buffer.from(it.bytes).toString() : '';
    for (const secret of [t, mock.store.PULL_TOKEN]) {
      assert.ok(!it.name.includes(secret) && !body.includes(secret), it.name);
    }
  }
});

await test('pull-reports.py downloads each report once, with its attachments, through the endpoint', async () => {
  const { ctx, mock, byName } = withTesters(['Ada', 'Ben']);
  let up = ctx.uploadAttachment(byName.Ada, 'ArchiveReader.ips', 'text/plain', b64('{"crash":1}'));
  ctx.uploadAttachment(byName.Ada, 'archivereader.IPS', 'text/plain', b64('second'));
  ctx.uploadAttachment(byName.Ada, 'Report.JSON', 'text/plain', b64('not the report'));
  ctx.submitReport(byName.Ada, draft({ title: 'Crash', happened: 'quit' }, 'S2'), up.rev + 2, false, '');
  ctx.submitReport(byName.Ben, draft({ title: 'Wording\u001b[31m', tried: 'read' }, 'S4'), 0, false, '');
  const server = http.createServer((req, res) => {
    const u = new URL(req.url, 'http://x');
    const out = ctx.doGet({ parameter: Object.fromEntries(u.searchParams) });
    res.setHeader('content-type', 'application/json');
    res.end(out.getContent());
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const url = `http://127.0.0.1:${server.address().port}/exec?pull=${mock.store.PULL_TOKEN}`;
  const out = mkdtempSync(join(tmpdir(), 'beta-pull-'));
  const py = (extra = [], pullUrl = url) => new Promise((resolve) => {
    const p = spawn('python3', [join(appDir, 'pull-reports.py'), '--out', out, ...extra],
      { env: { ...process.env, BETA_INTAKE_PULL_URL: pullUrl } });
    let text = '';
    p.stdout.on('data', (d) => { text += d; });
    p.stderr.on('data', (d) => { text += d; });
    p.on('close', (code) => resolve({ code, text }));
  });
  try {
    const first = await py();
    assert.equal(first.code, 0, first.text);
    assert.match(first.text, /2 new report\(s\), 0 already here/);
    const dirs = readdirSync(out).sort();
    assert.equal(dirs.length, 2);
    const crashDir = dirs.map((d) => join(out, d)).find((d) => readFileSync(join(d, 'report.json'), 'utf8').includes('"Crash"'));
    deq(readdirSync(crashDir).sort(), ['ArchiveReader.ips', 'Report-2.JSON', 'archivereader-2.IPS', 'report.json']);
    const xattr = spawnSync('/usr/bin/xattr', ['-p', 'com.apple.quarantine', join(crashDir, 'ArchiveReader.ips')], { encoding: 'utf8' });
    assert.match(xattr.stdout, /pull-reports\.py/, 'attachments carry the quarantine mark');
    assert.equal(readFileSync(join(crashDir, 'ArchiveReader.ips'), 'utf8'), '{"crash":1}');
    const again = await py();
    assert.match(again.text, /0 new report\(s\), 2 already here/);
    const listed = await py(['--list']);
    assert.match(listed.text, /S4\tBen\tWording \[31m/, 'escape codes are not printed');
    // Not spawnSync: it would block this process's HTTP server.
    const bad = await py([], url.replace(/pull=\w+/, 'pull=wrong'));
    assert.equal(bad.code, 1);
    assert.match(bad.text, /refused/);
  } finally {
    server.close();
    rmSync(out, { recursive: true, force: true });
  }
  assert.ok(!existsSync(out));
});

console.log(`${passed} passed`);
