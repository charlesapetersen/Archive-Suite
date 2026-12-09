// Drives the real Form.html in headless Chrome (nothing is drawn on screen) with the real Code.gs
// running in the same page on mock Drive, through a google.script.run stand-in that answers
// asynchronously as Apps Script does. Prints each check and writes a screenshot of the filled form.
// Run: node ops/beta-intake/test/form-test.mjs [screenshot.png]
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const here = dirname(fileURLToPath(import.meta.url));
const appDir = join(here, '..');
const CHROME = process.env.CHROME_BIN || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const TOKEN = 'a'.repeat(64);

// Apps Script templates: <?= expr ?> is HTML-escaped, <?!= expr ?> is raw, <? code ?> is a statement.
function renderTemplate(src, vars) {
  const esc = (v) => String(v).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  let code = 'let out = "";\n';
  let last = 0;
  for (const m of src.matchAll(/<\?(!=|=)?([\s\S]*?)\?>/g)) {
    code += `out += ${JSON.stringify(src.slice(last, m.index))};\n`;
    if (m[1] === '=') code += `out += esc(${m[2]});\n`;
    else if (m[1] === '!=') code += `out += String(${m[2]});\n`;
    else code += m[2] + '\n';
    last = m.index + m[0].length;
  }
  code += `out += ${JSON.stringify(src.slice(last))};\nreturn out;`;
  return new Function('esc', ...Object.keys(vars), code)(esc, ...Object.values(vars));
}

const pageScript = `
<script>${readFileSync(join(here, 'gas-mock.js'), 'utf8')}</script>
<script>
  var MOCK = installGasMock(window);
</script>
<script>${readFileSync(join(appDir, 'Code.gs'), 'utf8')}</script>
<script>${readFileSync(join(appDir, 'Setup.gs'), 'utf8')}</script>
<script>
  setup();
  MOCK.store.TESTERS = JSON.stringify({ ${JSON.stringify(TOKEN)}: { name: 'Ada Tester', created: 'x' } });
  // google.script.run: each call answers on a later turn, with a plain JSON copy, like the real bridge.
  window.google = { script: { run: (function make(ok, fail) {
    return new Proxy({}, { get: function (_, name) {
      if (name === 'withSuccessHandler') return function (f) { return make(f, fail); };
      if (name === 'withFailureHandler') return function (f) { return make(ok, f); };
      return function () {
        var args = JSON.parse(JSON.stringify(Array.prototype.slice.call(arguments)));
        setTimeout(function () {
          try { var r = window[name].apply(null, args); ok && ok(r === undefined ? r : JSON.parse(JSON.stringify(r))); }
          catch (e) { fail && fail(e); }
        }, 30);
      };
    } });
  })() } };
  window.alert = function (m) { (window.ALERTS = window.ALERTS || []).push(m); };
</script>`;

const testScript = `
<pre id="result">pending</pre>
<script>
(async function () {
  var lines = [], failed = 0;
  var wait = function (ms) { return new Promise(function (r) { setTimeout(r, ms); }); };
  var check = function (name, cond) { lines.push((cond ? 'ok   ' : 'FAIL ') + name); if (!cond) failed++; };
  var $ = function (id) { return document.getElementById(id); };
  var server = function () { return getState(${JSON.stringify(TOKEN)}); };
  var type = function (id, text) { var el = $(id); el.value = text; el.dispatchEvent(new Event('input')); };
  var pick = function (input, files) { var dt = new DataTransfer(); files.forEach(function (f) { dt.items.add(f); }); input.files = dt.files; input.dispatchEvent(new Event('change')); };
  try {
    await wait(300);
    check('page loads with no draft', $('status').textContent === 'Ready');
    type('title', 'Search found nothing');
    type('tried', 'Searched for “Coolidge” in Reader');
    await wait(400);
    check('typing waits for a pause before saving', server().draft === null);
    await wait(1200);
    check('autosave after a pause', server().draft && server().draft.fields.tried === 'Searched for “Coolidge” in Reader');
    check('status says saved', /^Saved /.test($('status').textContent));
    document.querySelector('input[name=severity][value=S2]').click();
    $('app').value = 'Archive Reader'; $('app').dispatchEvent(new Event('change'));
    await wait(300);
    check('choices save at once', server().draft.severity === 'S2' && server().draft.fields.app === 'Archive Reader');

    var d = server().draft;
    saveDraft(${JSON.stringify(TOKEN)}, { fields: Object.assign({}, d.fields, { expected: 'from the other computer' }), severity: 'S2' }, d.rev, false);
    type('happened', 'No results, no message');
    await wait(1500);
    check('a save over a newer copy shows the conflict choice', !$('conflict').classList.contains('hidden'));
    check('the newer copy is not overwritten silently', server().draft.fields.expected === 'from the other computer');
    $('keepMine').click();
    await wait(300);
    check('keeping this screen saves it', server().draft.fields.happened === 'No results, no message' && server().draft.fields.expected === '');

    pick($('files'), [new File(['{"crash":true}'], 'ArchiveReader-2026-12-10.ips', { type: 'text/plain' }),
      new File(['log line'], 'archive-reader-diagnostics.log', { type: 'text/plain' })]);
    for (var i = 0; i < 50 && server().draft.attachments.length < 2; i++) await wait(100);
    check('two files upload', server().draft.attachments.length === 2 && $('fileList').children.length === 2);
    type('couldContinue', 'Yes, by searching in Finder');
    await wait(1300);
    check('saving after uploads keeps going (no stale conflict)', $('conflict').classList.contains('hidden') && server().draft.fields.couldContinue === 'Yes, by searching in Finder');
    $('fileList').querySelector('button').click();
    await wait(300);
    check('a file can be removed', server().draft.attachments.length === 1 && $('fileList').children.length === 1);
    window.SHOT_READY = true;
    await wait(200);

    var backup = JSON.stringify({ schema: 'archive-suite-beta-draft/1', fields: { title: 'Restored', tried: 'from backup' }, severity: 'S4' });
    var keepTitle = $('title').value;
    pick($('restore'), [new File([backup], 'backup.json', { type: 'application/json' })]);
    // Reading a file takes real time, which headless virtual time runs ahead of: poll.
    for (var j = 0; j < 50 && !(server().draft && server().draft.severity === 'S4'); j++) await wait(100);
    check('restore backup fills the form and saves it', $('title').value === 'Restored' && server().draft.fields.tried === 'from backup' && server().draft.severity === 'S4');
    type('title', keepTitle); type('tried', 'Searched again'); type('happened', 'Nothing');
    await wait(1300);

    $('send').click();
    check('fields are locked while sending', $('tried').disabled && $('send').disabled);
    await wait(600);
    check('fields unlock after sending', !$('tried').disabled && !$('send').disabled);
    var st = server();
    check('sending clears the draft', st.draft === null);
    check('the sent report is listed', st.submitted.length === 1 && $('sent').children.length === 1 && !$('sentCard').classList.contains('hidden'));
    check('thank-you note shows the reference', /reference \\d{8}T\\d{6}Z-/.test($('thanks').textContent));
    check('the form is empty for the next report', $('title').value === '' && $('fileList').children.length === 0);
    var idx = JSON.parse(DriveApp.getFolderById(MOCK.store.ROOT_FOLDER_ID).getFoldersByName('reports').next().getFilesByName('index.json').next().getBlob().getDataAsString());
    var rep = JSON.parse(DriveApp.getFileById(idx[0].reportFileId).getBlob().getDataAsString());
    check('report carries the fields, severity and remaining file', rep.fields.title === keepTitle && rep.severity === 'S4' && rep.attachments.length === 1 && /Chrome/.test(rep.userAgent));

    $('send').click();
    await wait(200);
    check('an empty report is not sent', (window.ALERTS || []).length === 1 && server().submitted.length === 1);
    MOCK.store.TESTERS = JSON.stringify({ ${JSON.stringify(TOKEN)}: { name: 'Ada Tester', revoked: 'now' } });
    type('tried', 'after revoke');
    await wait(1500);
    check('a turned-off link says so and stops retrying', /turned off/.test($('status').textContent));
    var calls = 0, realSave = window.saveDraft;
    window.saveDraft = function () { calls++; return realSave.apply(null, arguments); };
    await wait(6000);
    check('no retry loop after turn-off', calls === 0);
  } catch (e) {
    lines.push('FAIL exception: ' + e + ' ' + e.stack); failed++;
  }
  $('result').textContent = lines.join('\\n') + '\\n' + (failed ? failed + ' FAILED' : 'ALL PASSED');
})();
</script>`;

const form = readFileSync(join(appDir, 'Form.html'), 'utf8');
const rendered = renderTemplate(form, { token: TOKEN, testerName: 'Ada <Tester>', contactEmail: 'owner@example.com',
  maxAttachmentMB: 10, maxAttachments: 8 });
if (!rendered.includes('For Ada &lt;Tester&gt;.')) throw new Error('tester name was not escaped');
const tmp = mkdtempSync(join(tmpdir(), 'beta-form-'));
const testPage = join(tmp, 'test.html');
// The mock and server run before the form's own script, as Apps Script's bridge exists before page scripts.
const withMock = rendered.replace('<base target="_top">', '<base target="_top">' + pageScript);
const end = withMock.lastIndexOf('</body>'); // Code.gs itself contains a '</body>' string
writeFileSync(testPage, withMock.slice(0, end) + testScript + withMock.slice(end));
const chromeArgs = [...(process.env.FORM_TEST_DEBUG ? ['--enable-logging=stderr', '--v=0'] : []), '--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check',
  `--user-data-dir=${join(tmp, 'profile')}`, '--allow-file-access-from-files'];
const dom = spawnSync(CHROME, [...chromeArgs, '--virtual-time-budget=20000', '--dump-dom', 'file://' + testPage],
  { encoding: 'utf8', timeout: 90000 });
const m = /<pre id="result">([\s\S]*?)<\/pre>/.exec(dom.stdout || '');
const result = m ? m[1].replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&') : 'no result: ' + (dom.stderr || '').slice(-800);
console.log(result);
if (process.env.FORM_TEST_DEBUG) console.log((dom.stderr || '').split('\n').filter((l) => /CONSOLE|Uncaught/.test(l)).join('\n'));

const shot = process.argv[2];
if (shot) {
  // A static render of the empty form, for reading by eye.
  const still = join(tmp, 'still.html');
  writeFileSync(still, withMock);
  spawnSync(CHROME, [...chromeArgs, '--virtual-time-budget=3000', '--window-size=900,2600', `--screenshot=${shot}`, 'file://' + still],
    { encoding: 'utf8', timeout: 60000 });
  console.log('screenshot: ' + shot);
}
rmSync(tmp, { recursive: true, force: true });
process.exit(/ALL PASSED$/.test(result.trim()) ? 0 : 1);
