/**
 * Owner-only setup for the beta report form. Run these from the Apps Script editor
 * (choose the function in the toolbar, then Run); results appear in the Execution log.
 * README.md walks through the steps in order.
 */

/**
 * Paste the web app address from Deploy ▸ Manage deployments here (it ends in /exec), then save.
 * Tester links are built from it. Without it the script asks Google, which can give the /dev
 * address that only you can open.
 */
var WEB_APP_URL = '';

/** Add testers here, one name per entry, then run addTesters. Names are only for your records. */
var NEW_TESTERS = [
  // 'Example Tester',
];

/** Put a tester's name here and run revokeTesters to turn their link off. */
var REVOKE_TESTERS = [
  // 'Example Tester',
];

/** Creates the private Drive folder and the session pull token. Safe to run again. */
function setup() {
  requireOwner_();
  var props = PropertiesService.getScriptProperties();
  var id = props.getProperty('ROOT_FOLDER_ID');
  var folder = null;
  if (id) {
    try { folder = DriveApp.getFolderById(id); } catch (err) { folder = null; }
  }
  if (!folder || folder.isTrashed()) {
    folder = DriveApp.createFolder('Archive Suite Beta Reports');
    props.setProperty('ROOT_FOLDER_ID', folder.getId());
    ['DRAFTS_FOLDER_ID', 'REPORTS_FOLDER_ID', 'INDEX_FILE_ID'].forEach(function (k) { props.deleteProperty(k); });
  }
  draftsFolder_();
  reportsFolder_();
  if (!props.getProperty('PULL_TOKEN')) props.setProperty('PULL_TOKEN', newToken_());
  if (!props.getProperty('CONTACT_EMAIL')) {
    props.setProperty('CONTACT_EMAIL', Session.getEffectiveUser().getEmail());
  }
  if (!props.getProperty('TESTERS')) props.setProperty('TESTERS', '{}');
  Logger.log('Reports folder: ' + folder.getUrl());
  Logger.log('Sharing: keep this folder private. Nothing here needs to be shared with anyone.');
  Logger.log('Next: Deploy ▸ New deployment (README step 4), then add testers and run addTesters.');
}

/** Gives each name in NEW_TESTERS its own private link and prints the links. */
function addTesters() {
  requireOwner_();
  var props = PropertiesService.getScriptProperties();
  var all = testers_();
  var url = webAppUrl_();
  NEW_TESTERS.forEach(function (name) {
    name = String(name).trim();
    if (!name) return;
    var existing = Object.keys(all).filter(function (t) { return all[t].name === name && !all[t].revoked; });
    if (existing.length) {
      Logger.log(name + ' already has a link: ' + url + '?t=' + existing[0]);
      return;
    }
    var token = newToken_();
    all[token] = { name: name, created: new Date().toISOString() };
    Logger.log(name + ': ' + url + '?t=' + token);
  });
  props.setProperty('TESTERS', JSON.stringify(all));
  Logger.log('Send each person only their own link. Then clear NEW_TESTERS.');
}

/** Turns off the links of the names in REVOKE_TESTERS. Reports already sent are kept. */
function revokeTesters() {
  requireOwner_();
  var props = PropertiesService.getScriptProperties();
  var all = testers_();
  Object.keys(all).forEach(function (t) {
    if (REVOKE_TESTERS.indexOf(all[t].name) >= 0 && !all[t].revoked) {
      all[t].revoked = new Date().toISOString();
      Logger.log('Turned off the link for ' + all[t].name);
    }
  });
  props.setProperty('TESTERS', JSON.stringify(all));
}

/** Lists every tester and link, active or not. */
function listTesters() {
  requireOwner_();
  var all = testers_();
  var url = webAppUrl_();
  Object.keys(all).forEach(function (t) {
    Logger.log(all[t].name + (all[t].revoked ? ' (turned off)' : '') + ': ' + url + '?t=' + t);
  });
}

/** Prints the link sessions use to read reports. Store it in the Mac's Keychain (README step 6). */
function showPullLink() {
  requireOwner_();
  var token = PropertiesService.getScriptProperties().getProperty('PULL_TOKEN');
  if (!token) throw new Error('Run setup first.');
  Logger.log(webAppUrl_() + '?pull=' + token);
}

/** Replaces the session pull token, for example if the link was ever pasted somewhere public. */
function rotatePullLink() {
  requireOwner_();
  PropertiesService.getScriptProperties().setProperty('PULL_TOKEN', newToken_());
  showPullLink();
}

/**
 * Any page this script serves carries Google's script bridge, so a visitor could call these
 * functions by name. They run only for the owner in the editor: for an anonymous web visitor the
 * active user is empty.
 */
function requireOwner_() {
  var active = Session.getActiveUser().getEmail();
  if (!active || active !== Session.getEffectiveUser().getEmail()) {
    throw new Error('Only the owner can run this, from the Apps Script editor.');
  }
}

function newToken_() {
  return (Utilities.getUuid() + Utilities.getUuid()).replace(/-/g, '');
}

function webAppUrl_() {
  var url = String(WEB_APP_URL || '').trim() || ScriptApp.getService().getUrl() || '';
  if (!/\/exec$/.test(url)) {
    throw new Error('Paste the web app address ending in /exec into WEB_APP_URL in Setup.gs (README step 5).');
  }
  return url;
}
