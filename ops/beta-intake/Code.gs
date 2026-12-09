/**
 * Archive Suite Closed Beta report form (W50.beta-intake-app).
 *
 * A private Google Apps Script web app that runs as the owner and stores everything in one private
 * folder on his Drive. Each tester opens `<web app URL>?t=<token>`; a request without a known token
 * sees only a short "this link isn't working" page. Sessions read submitted reports through the
 * pull endpoint `<web app URL>?pull=<pull token>` (see README.md and pull-reports.py).
 *
 * Files are opened by the IDs kept in script properties, never looked up by name: Drive's name
 * search can lag just after a file is created, and a second autosave would then make a duplicate.
 *
 * Drive layout under the root folder:
 *   drafts/<testerKey>.json                    the report a tester is writing (autosaved)
 *   drafts/<testerKey>-<draftId>/              its attachments until it is sent
 *   reports/<stamp>-<tester>-<id>/report.json  a sent report, with its attachments beside it
 *   reports/index.json                         one line per sent report, newest last
 *
 * Owner setup and tester links live in Setup.gs. Nothing here sends email.
 */

var REPORT_SCHEMA = 'archive-suite-beta-report/1';
var DRAFT_SCHEMA = 'archive-suite-beta-draft/1';
var MAX_ATTACHMENT_BYTES = 10 * 1024 * 1024;
var MAX_TESTER_BYTES = 300 * 1024 * 1024;   // all of one tester's uploads, across reports
var MAX_ATTACHMENTS = 8;
var MAX_FIELD_CHARS = 20000;
var FIELD_NAMES = ['title', 'app', 'appVersion', 'device', 'tried', 'expected', 'happened',
  'couldContinue', 'attachmentNote'];
var SEVERITIES = ['S1', 'S2', 'S3', 'S4', 'note', 'unsure', ''];

// ---- web entry point -------------------------------------------------------------------------

function doGet(e) {
  var p = (e && e.parameter) || {};
  if (p.pull !== undefined) return pullResponse_(p);
  var tester = testerForToken_(p.t);
  if (!tester) {
    return HtmlService.createHtmlOutput(
      '<!doctype html><meta charset="utf-8"><title>Archive Suite beta</title>' +
      '<body style="font-family:Georgia,serif;background:#ede4d5;padding:3em;max-width:36em">' +
      '<h1 style="font-family:Arial,sans-serif">This link isn’t working</h1>' +
      '<p>Please open the link from your invitation email exactly as it was sent. ' +
      'If it still doesn’t work, reply to the invitation with your report instead.</p></body>')
      .setTitle('Archive Suite beta');
  }
  var page = HtmlService.createTemplateFromFile('Form');
  page.token = p.t;
  page.testerName = tester.name;
  page.contactEmail = props_().getProperty('CONTACT_EMAIL') || '';
  page.maxAttachmentMB = Math.round(MAX_ATTACHMENT_BYTES / 1024 / 1024);
  page.maxAttachments = MAX_ATTACHMENTS;
  return page.evaluate()
    .setTitle('Archive Suite beta report')
    .addMetaTag('viewport', 'width=device-width, initial-scale=1');
}

// ---- calls from the form (google.script.run) -------------------------------------------------

/** The tester's name, current draft (or null) and the reports they have already sent. */
function getState(token) {
  var tester = requireTester_(token);
  var key = testerKey_(token);
  var sent = readIndex_().filter(function (r) { return r.testerKey === key; })
    .map(function (r) { return { reportId: r.reportId, title: r.title, submittedAt: r.submittedAt }; });
  return { testerName: tester.name, draft: readDraft_(key), submitted: sent };
}

/**
 * Saves the draft. `baseRev` is the revision the form last loaded or saved; if the stored draft has
 * moved on (another window or computer) the save is refused with the stored copy unless `force`.
 * Attachments are owned by the server and are never taken from the client.
 */
function saveDraft(token, draft, baseRev, force) {
  requireTester_(token);
  var key = testerKey_(token);
  return withLock_(function () {
    var current = readDraft_(key);
    if (current && current.rev !== baseRev && !force) {
      return { ok: false, conflict: true, server: current };
    }
    var next = cleanDraft_(draft, current);
    next.rev = (current ? current.rev : 0) + 1;
    next.savedAt = new Date().toISOString();
    writeDraft_(key, next);
    return { ok: true, rev: next.rev, savedAt: next.savedAt, draftId: next.draftId };
  });
}

/** Stores one attachment for the current draft. `base64` is the file's bytes. */
function uploadAttachment(token, name, mimeType, base64) {
  requireTester_(token);
  var key = testerKey_(token);
  var bytes = Utilities.base64Decode(String(base64 || ''));
  if (!bytes.length) throw new Error('That file is empty.');
  if (bytes.length > MAX_ATTACHMENT_BYTES) {
    throw new Error('That file is larger than ' + Math.round(MAX_ATTACHMENT_BYTES / 1048576) + ' MB.');
  }
  return withLock_(function () {
    var current = readDraft_(key) || newDraft_();
    if (current.attachments.length >= MAX_ATTACHMENTS) {
      throw new Error('A report can carry at most ' + MAX_ATTACHMENTS + ' files.');
    }
    var used = Number(props_().getProperty('USED_' + key) || 0);
    if (used + bytes.length > MAX_TESTER_BYTES) {
      throw new Error('You have attached as much as this form can hold. Please email further files instead.');
    }
    var folder = current.filesFolderId ? DriveApp.getFolderById(current.filesFolderId)
      : draftsFolder_().createFolder(key + '-' + current.draftId);
    current.filesFolderId = folder.getId();
    var safe = safeFileName_(name);
    var file = folder.createFile(Utilities.newBlob(bytes, String(mimeType || 'application/octet-stream'), safe));
    var att = { fileId: file.getId(), name: safe, mimeType: file.getMimeType(), size: bytes.length,
      uploadedAt: new Date().toISOString() };
    current.attachments.push(att);
    props_().setProperty('USED_' + key, String(used + bytes.length));
    current.rev = (current.rev || 0) + 1;
    current.savedAt = att.uploadedAt;
    writeDraft_(key, current);
    return { ok: true, attachment: att, rev: current.rev, savedAt: current.savedAt, draftId: current.draftId };
  });
}

/** Removes one of the current draft's attachments (moves it to the Drive trash). */
function removeAttachment(token, fileId) {
  requireTester_(token);
  var key = testerKey_(token);
  return withLock_(function () {
    var current = readDraft_(key);
    if (!current) return { ok: false };
    var kept = current.attachments.filter(function (a) { return a.fileId !== fileId; });
    if (kept.length === current.attachments.length) return { ok: false };
    DriveApp.getFileById(fileId).setTrashed(true);
    current.attachments = kept;
    current.rev += 1;
    current.savedAt = new Date().toISOString();
    writeDraft_(key, current);
    return { ok: true, rev: current.rev, savedAt: current.savedAt };
  });
}

/**
 * Saves the draft one last time, files it as a report, and clears the draft. The draft is marked
 * with its report ID before the report is listed, so a retry after a failure part way (a time
 * limit, a Drive error) finishes that same report instead of filing a second one.
 */
function submitReport(token, draft, baseRev, force, userAgent) {
  var tester = requireTester_(token);
  var key = testerKey_(token);
  return withLock_(function () {
    var current = readDraft_(key);
    if (current && current.submittedAs) return finishSubmit_(key, current);
    if (current && current.rev !== baseRev && !force) {
      return { ok: false, conflict: true, server: current };
    }
    var d = cleanDraft_(draft, current);
    if (!d.fields.tried && !d.fields.happened && !d.fields.title) {
      throw new Error('Please say what you tried or what happened before sending.');
    }
    var now = new Date();
    var reportId = Utilities.formatDate(now, 'UTC', "yyyyMMdd'T'HHmmss'Z'") + '-' + d.draftId.slice(0, 8);
    var folder = reportsFolder_().createFolder(reportId + ' ' + safeFileName_(tester.name));
    var report = {
      schema: REPORT_SCHEMA,
      reportId: reportId,
      tester: { name: tester.name, key: key },
      submittedAt: now.toISOString(),
      startedAt: d.startedAt,
      severity: d.severity,
      fields: d.fields,
      attachments: d.attachments,
      userAgent: String(userAgent || '').slice(0, 500)
    };
    var reportFile = folder.createFile('report.json', JSON.stringify(report, null, 2), 'application/json');
    d.submittedAs = { reportId: reportId, submittedAt: report.submittedAt, folderId: folder.getId(),
      reportFileId: reportFile.getId(), title: d.fields.title, severity: d.severity, tester: tester.name };
    d.rev += 1;
    writeDraft_(key, d);
    return finishSubmit_(key, d);
  });
}

/** Moves the files beside report.json, lists the report once, and removes the draft. Repeatable. */
function finishSubmit_(key, d) {
  var s = d.submittedAs;
  var folder = DriveApp.getFolderById(s.folderId);
  d.attachments.forEach(function (a) {
    var f = DriveApp.getFileById(a.fileId);
    if (!inAllowedFolder_(f, oneKey_(s.folderId))) f.moveTo(folder);
  });
  var index = readIndex_();
  if (!index.some(function (r) { return r.reportId === s.reportId; })) {
    index.push({ reportId: s.reportId, testerKey: key, tester: s.tester, title: s.title,
      severity: s.severity, submittedAt: s.submittedAt, folderId: s.folderId, reportFileId: s.reportFileId });
    writeIndex_(index);
  }
  if (d.filesFolderId) DriveApp.getFolderById(d.filesFolderId).setTrashed(true);
  var draftId = props_().getProperty('DRAFT_' + key);
  if (draftId) DriveApp.getFileById(draftId).setTrashed(true);
  props_().deleteProperty('DRAFT_' + key);
  return { ok: true, reportId: s.reportId, submittedAt: s.submittedAt };
}

function oneKey_(k) { var o = {}; o[k] = true; return o; }

// ---- pull endpoint for sessions --------------------------------------------------------------

function pullResponse_(p) {
  var expected = props_().getProperty('PULL_TOKEN');
  if (!expected || !sameSecret_(String(p.pull || ''), expected)) {
    return json_({ ok: false, error: 'not authorised' });
  }
  if (p.file) {
    var allowed = {};
    readIndex_().forEach(function (r) { allowed[r.folderId] = true; });
    var file;
    try { file = DriveApp.getFileById(String(p.file)); } catch (err) { file = null; }
    if (!file || file.isTrashed() || !inAllowedFolder_(file, allowed)) {
      return json_({ ok: false, error: 'no such report file' });
    }
    return json_({ ok: true, name: file.getName(), mimeType: file.getMimeType(),
      base64: Utilities.base64Encode(file.getBlob().getBytes()) });
  }
  var since = String(p.since || '');
  var unreadable = [];
  var reports = readIndex_().filter(function (r) { return !since || r.submittedAt > since; })
    .map(function (r) {
      try {
        var report = JSON.parse(DriveApp.getFileById(r.reportFileId).getBlob().getDataAsString());
        report.folderId = r.folderId;
        return report;
      } catch (err) {
        unreadable.push({ reportId: r.reportId, error: String(err && err.message || err) });
        return null;
      }
    }).filter(function (r) { return r; });
  return json_({ ok: true, schema: REPORT_SCHEMA, generatedAt: new Date().toISOString(), reports: reports,
    unreadable: unreadable });
}

function inAllowedFolder_(file, allowed) {
  var parents = file.getParents();
  while (parents.hasNext()) {
    if (allowed[parents.next().getId()]) return true;
  }
  return false;
}

// ---- drafts ----------------------------------------------------------------------------------

function newDraft_() {
  var now = new Date().toISOString();
  return { schema: DRAFT_SCHEMA, draftId: Utilities.getUuid().replace(/-/g, ''), rev: 0,
    startedAt: now, savedAt: now, severity: '', fields: emptyFields_(), attachments: [] };
}

function emptyFields_() {
  var f = {};
  FIELD_NAMES.forEach(function (n) { f[n] = ''; });
  return f;
}

/** Copies only known fields from the client, trimmed to size; identity and files come from the server. */
function cleanDraft_(draft, current) {
  var base = current || newDraft_();
  var src = (draft && draft.fields) || {};
  var fields = emptyFields_();
  FIELD_NAMES.forEach(function (n) {
    fields[n] = String(src[n] == null ? '' : src[n]).slice(0, MAX_FIELD_CHARS);
  });
  var severity = String((draft && draft.severity) || '');
  return { schema: DRAFT_SCHEMA, draftId: base.draftId, rev: base.rev, startedAt: base.startedAt,
    savedAt: base.savedAt, severity: SEVERITIES.indexOf(severity) >= 0 ? severity : 'unsure',
    fields: fields, attachments: base.attachments.slice(), filesFolderId: base.filesFolderId || '' };
}

function readDraft_(key) {
  var f = fileByProperty_('DRAFT_' + key);
  return f ? JSON.parse(f.getBlob().getDataAsString()) : null;
}

function writeDraft_(key, draft) {
  // setContent keeps earlier text in the file's Drive version history (Drive keeps a limited number).
  writeByProperty_('DRAFT_' + key, draftsFolder_, key + '.json', JSON.stringify(draft, null, 2));
}

function readIndex_() {
  var f = fileByProperty_('INDEX_FILE_ID');
  return f ? JSON.parse(f.getBlob().getDataAsString()) : [];
}

function writeIndex_(index) {
  writeByProperty_('INDEX_FILE_ID', reportsFolder_, 'index.json', JSON.stringify(index, null, 2));
}

function fileByProperty_(prop) {
  var id = props_().getProperty(prop);
  if (!id) return null;
  var f = DriveApp.getFileById(id);
  return f.isTrashed() ? null : f;
}

function writeByProperty_(prop, folderFn, name, text) {
  var f = fileByProperty_(prop);
  if (f) { f.setContent(text); return; }
  props_().setProperty(prop, folderFn().createFile(name, text, 'application/json').getId());
}

// ---- testers, tokens, folders ----------------------------------------------------------------

function props_() { return PropertiesService.getScriptProperties(); }

function testers_() {
  return JSON.parse(props_().getProperty('TESTERS') || '{}');
}

function testerForToken_(token) {
  if (!token || String(token).length < 32) return null;
  var all = testers_();
  var t = all[String(token)];
  return t && !t.revoked ? t : null;
}

function requireTester_(token) {
  var t = testerForToken_(token);
  if (!t) throw new Error('This link is no longer active. Please reply to the invitation instead.');
  return t;
}

/** A stable, non-secret name for a tester's files, so the token itself never appears in Drive. */
function testerKey_(token) {
  var digest = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, String(token),
    Utilities.Charset.UTF_8);
  return digest.slice(0, 8).map(function (b) { return ((b + 256) % 256).toString(16).padStart(2, '0'); }).join('');
}

function sameSecret_(a, b) {
  if (a.length !== b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function rootFolder_() {
  var id = props_().getProperty('ROOT_FOLDER_ID');
  if (!id) throw new Error('The report form has not been set up yet (run setup in Setup.gs).');
  return DriveApp.getFolderById(id);
}

function draftsFolder_() { return folderByProperty_('DRAFTS_FOLDER_ID', 'drafts'); }
function reportsFolder_() { return folderByProperty_('REPORTS_FOLDER_ID', 'reports'); }

/** Opens a folder under the root by its stored ID, creating it (and storing the ID) the first time. */
function folderByProperty_(prop, name) {
  var id = props_().getProperty(prop);
  if (id) {
    var f = DriveApp.getFolderById(id);
    if (!f.isTrashed()) return f;
  }
  var made = rootFolder_().createFolder(name);
  props_().setProperty(prop, made.getId());
  return made;
}

function safeFileName_(name) {
  var s = String(name || 'file').replace(/[\/\\:\u0000-\u001f]/g, '_').replace(/^\.+/, '').trim();
  return (s || 'file').slice(0, 120);
}

function withLock_(fn) {
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try { return fn(); } finally { lock.releaseLock(); }
}

function json_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}
