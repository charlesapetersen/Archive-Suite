/*
 * In-memory stand-ins for the Apps Script services Code.gs and Setup.gs use (Drive folders and files
 * with parents, trash and content; script properties; Utilities; locks; HTML and JSON output).
 * Loaded by run-tests.mjs under Node and by form-harness.html in a headless browser, so both test
 * the real server file. Only the calls the form makes are modelled.
 */
(function (root) {
  function install(g, opts) {
    opts = opts || {};
    var nextId = 1;
    var items = {};             // id -> folder or file
    var log = [];

    function iter(list) {
      var i = 0;
      return { hasNext: function () { return i < list.length; }, next: function () { return list[i++]; } };
    }
    function children(folderId, kind, name) {
      return Object.keys(items).map(function (k) { return items[k]; }).filter(function (it) {
        return it.kind === kind && it.parents.indexOf(folderId) >= 0 && (name === undefined || it.name === name);
      });
    }
    function bytesOf(str) {
      if (typeof TextEncoder !== 'undefined') return Array.from(new TextEncoder().encode(str));
      return Array.from(Buffer.from(str, 'utf8'));
    }
    function strOf(bytes) {
      var u = Uint8Array.from(bytes.map(function (b) { return (b + 256) % 256; }));
      if (typeof TextDecoder !== 'undefined') return new TextDecoder().decode(u);
      return Buffer.from(u).toString('utf8');
    }
    function makeBlob(bytes, mime, name) {
      return {
        getBytes: function () { return bytes.slice(); },
        getDataAsString: function () { return strOf(bytes); },
        getContentType: function () { return mime; },
        getName: function () { return name; },
        _bytes: bytes, _mime: mime, _name: name
      };
    }
    function makeFile(parentId, name, bytes, mime) {
      var f = { kind: 'file', id: 'f' + (nextId++), name: name, parents: [parentId], bytes: bytes,
        mime: mime || 'application/octet-stream', trashed: false, versions: 0 };
      items[f.id] = f;
      return wrapFile(f);
    }
    function wrapFile(f) {
      return {
        getId: function () { return f.id; },
        getName: function () { return f.name; },
        getMimeType: function () { return f.mime; },
        getBlob: function () { return makeBlob(f.bytes, f.mime, f.name); },
        setContent: function (s) { f.bytes = bytesOf(s); f.versions++; return this; },
        setTrashed: function (t) { f.trashed = !!t; return this; },
        isTrashed: function () { return f.trashed; },
        moveTo: function (folder) { f.parents = [folder.getId()]; return this; },
        getParents: function () { return iter(f.parents.map(function (p) { return wrapFolder(items[p]); })); },
        _raw: f
      };
    }
    function makeFolder(parentId, name) {
      var d = { kind: 'folder', id: 'd' + (nextId++), name: name, parents: parentId ? [parentId] : [],
        trashed: false };
      items[d.id] = d;
      return wrapFolder(d);
    }
    function wrapFolder(d) {
      return {
        getId: function () { return d.id; },
        getName: function () { return d.name; },
        getUrl: function () { return 'https://drive.example/' + d.id; },
        isTrashed: function () { return d.trashed; },
        setTrashed: function (t) { d.trashed = !!t; return this; },
        createFolder: function (name) { return makeFolder(d.id, name); },
        createFile: function (a, content, mime) {
          if (typeof a === 'string') return makeFile(d.id, a, bytesOf(content), mime);
          return makeFile(d.id, a._name, a._bytes, a._mime);
        },
        getFoldersByName: function (n) { return iter(children(d.id, 'folder', n).map(wrapFolder)); },
        getFilesByName: function (n) { return iter(children(d.id, 'file', n).map(wrapFile)); },
        getFiles: function () { return iter(children(d.id, 'file').map(wrapFile)); },
        getFolders: function () { return iter(children(d.id, 'folder').map(wrapFolder)); },
        _raw: d
      };
    }
    var myDrive = makeFolder(null, 'My Drive');

    var store = {};
    g.PropertiesService = { getScriptProperties: function () {
      return {
        getProperty: function (k) { return Object.prototype.hasOwnProperty.call(store, k) ? store[k] : null; },
        setProperty: function (k, v) { store[k] = String(v); return this; },
        deleteProperty: function (k) { delete store[k]; return this; }
      };
    } };
    g.DriveApp = {
      createFolder: function (n) { return myDrive.createFolder(n); },
      getFolderById: function (id) {
        if (!items[id] || items[id].kind !== 'folder') throw new Error('No item with the given ID');
        return wrapFolder(items[id]);
      },
      getFileById: function (id) {
        if (!items[id] || items[id].kind !== 'file') throw new Error('No item with the given ID');
        return wrapFile(items[id]);
      }
    };
    var uuid = 0;
    g.Utilities = {
      getUuid: function () {
        uuid++;
        var hex = '';
        for (var i = 0; i < 32; i++) hex += Math.floor(Math.random() * 16).toString(16);
        return hex.slice(0, 8) + '-' + hex.slice(8, 12) + '-' + hex.slice(12, 16) + '-' + hex.slice(16, 20) + '-' + hex.slice(20);
      },
      DigestAlgorithm: { SHA_256: 'sha256' },
      Charset: { UTF_8: 'utf8' },
      computeDigest: function (alg, s) {
        // FNV-style stand-in: deterministic and signed like Apps Script's bytes; not a real SHA-256.
        var out = [], h = 2166136261;
        for (var r = 0; r < 32; r++) {
          for (var i = 0; i < s.length; i++) { h ^= s.charCodeAt(i) + r; h = Math.imul(h, 16777619) >>> 0; }
          out.push(((h & 255) > 127) ? (h & 255) - 256 : (h & 255));
        }
        return out;
      },
      base64Decode: function (s) {
        if (typeof atob !== 'undefined') return Array.from(atob(s), function (c) { return c.charCodeAt(0); });
        return Array.from(Buffer.from(s, 'base64'));
      },
      base64Encode: function (bytes) {
        var u = Uint8Array.from(bytes.map(function (b) { return (b + 256) % 256; }));
        if (typeof btoa !== 'undefined') { var s = ''; u.forEach(function (b) { s += String.fromCharCode(b); }); return btoa(s); }
        return Buffer.from(u).toString('base64');
      },
      newBlob: function (bytes, mime, name) { return makeBlob(bytes, mime, name); },
      formatDate: function (d) { return d.toISOString().replace(/[-:]/g, '').replace(/\.\d+Z$/, 'Z'); }
    };
    var lockHeld = false;
    g.LockService = { getScriptLock: function () {
      return {
        waitLock: function () { if (lockHeld) throw new Error('lock already held (re-entrant call)'); lockHeld = true; },
        releaseLock: function () { lockHeld = false; }
      };
    } };
    g.ContentService = {
      MimeType: { JSON: 'application/json' },
      createTextOutput: function (s) {
        return { _text: s, setMimeType: function (m) { this._mime = m; return this; }, getContent: function () { return this._text; } };
      }
    };
    function htmlOut(html) {
      return { _html: html, setTitle: function (t) { this._title = t; return this; },
        addMetaTag: function () { return this; }, getContent: function () { return this._html; } };
    }
    g.HtmlService = {
      createHtmlOutput: htmlOut,
      createTemplateFromFile: function (name) {
        var t = { _file: name, evaluate: function () { var o = htmlOut('<template ' + name + '>'); o._vars = t; return o; } };
        return t;
      }
    };
    var session = { active: 'owner@example.com' };
    g.Session = {
      getEffectiveUser: function () { return { getEmail: function () { return 'owner@example.com'; } }; },
      getActiveUser: function () { return { getEmail: function () { return session.active; } }; }
    };
    g.ScriptApp = { getService: function () { return { getUrl: function () { return opts.url || 'https://script.example/exec'; } }; } };
    g.Logger = { log: function (s) { log.push(String(s)); } };
    return { items: items, store: store, log: log, myDrive: myDrive, session: session };
  }
  if (typeof module !== 'undefined') module.exports = { install: install };
  else root.installGasMock = install;
})(this);
