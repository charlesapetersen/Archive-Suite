// Run with osascript -l JavaScript on a disposable .dtBase2 copy only.
// Emit tag names and aggregate record counts, without fetching any note contents.
ObjC.import('Foundation');

function run([appPath, copyPath]) {
    if (!appPath || !copyPath || !copyPath.endsWith('.dtBase2')) {
        throw new Error('Expected the DEVONthink application and a disposable .dtBase2 copy.');
    }
    const canonical = path => ObjC.unwrap($(path).stringByResolvingSymlinksInPath);
    const scratch = canonical(copyPath);
    const temporary = ObjC.unwrap($.NSTemporaryDirectory()).replace(/\/$/, '');
    if (![temporary, '/private/tmp', '/tmp']
        .some(parent => scratch.startsWith(canonical(parent).replace(/\/$/, '') + '/'))) {
        throw new Error('Put the disposable copy in temporary storage before opening it.');
    }

    const bundle = $.NSBundle.bundleWithPath(appPath);
    const bundleID = ObjC.unwrap(bundle.bundleIdentifier);
    if (!bundleID) throw new Error('Expected the installed DEVONthink application bundle.');
    const app = Application(bundleID);
    const db = app.openDatabase(scratch);
    if (!db) throw new Error('DEVONthink could not open the disposable database copy.');
    if (canonical(db.path()) !== scratch) {
        throw new Error('DEVONthink returned a different database. Close the conflicting database first.');
    }
    try {
        const root = db.root();
        const inbox = db.incomingGroup();
        const trash = db.trashGroup();
        const catalog = db.tagsGroup();
        const catalogID = catalog.id();
        const trashID = trash.id();

        function collect(stack, excluded) {
            const visited = new Set(excluded);
            const tags = new Set();
            while (stack.length) {
                const group = stack.pop();
                const records = group.children();
                if (!records.length) continue;
                const children = group.children;
                const ids = children.id();
                const tagsByChild = children.tags();
                const types = children.type();
                if (records.length !== ids.length || ids.length !== tagsByChild.length || ids.length !== types.length) {
                    throw new Error('DEVONthink returned incomplete group metadata.');
                }
                ids.forEach((id, index) => {
                    if (visited.has(id)) return;
                    visited.add(id);
                    const subjects = tagsByChild[index] || [];
                    if (!Array.isArray(subjects)) throw new Error('Unexpected DEVONthink record tags.');
                    for (const tag of subjects) tags.add(tag);
                    if (types[index] === 'group') stack.push(records[index]);
                });
            }
            return { tags, records: visited.size - excluded.length };
        }

        const excluded = [catalogID, trashID];
        // Some database layouts expose Inbox separately from the root's children.
        const active = collect([root, inbox].filter(Boolean), excluded);
        const trashed = collect([trash], [catalogID]);
        return JSON.stringify({
            activeTags: Array.from(active.tags).sort(),
            trashedTags: Array.from(trashed.tags).sort(),
            catalogTags: db.tagGroups().map(tag => tag.name()).sort(),
            activeRecords: active.records,
            trashRecords: trashed.records
        });
    } finally {
        app.close(db);
    }
}
