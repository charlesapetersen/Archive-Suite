# Cloud Drive Support & Policy (`W49.reader-cloud-drives`)

## Finder-Tag Round-Trip Survival by Provider

Archive Suite stores document metadata in macOS Finder tags (`com.apple.metadata:_kMDItemUserTags`). Cloud-drive File Providers handle extended attributes differently:

| Provider | macOS Mount Pattern | Finder Tags Survive Round-Trip? | Policy in Archive Suite |
|---|---|---|---|
| **iCloud Drive** | `~/Library/Mobile Documents/com~apple~CloudDocs` | Yes (Apple File Provider syncs `_kMDItemUserTags`) | Supported with placeholder & conflict-copy guards; warn on evicted files |
| **Google Drive** | `~/Library/CloudStorage/GoogleDrive-*` | **No** (Google Drive File Provider strips macOS xattrs on round-trip) | Explicit tag-loss warning via `CloudDriveWarning` / `CloudDrivePolicy` |
| **OneDrive** | `~/Library/CloudStorage/OneDrive-*` | **No** (OneDrive File Provider strips macOS xattrs on round-trip) | Explicit tag-loss warning via `CloudDriveWarning` / `CloudDrivePolicy` |
| **Dropbox** | `~/Library/CloudStorage/Dropbox` | **No** (Dropbox File Provider does not preserve Finder tags across devices) | Explicit tag-loss warning via `CloudDriveWarning` / `CloudDrivePolicy` |

## Placeholder Download Policy (`CloudDrivePolicy`)

- **Background indexing & scanning (`CorpusWalker.withDatalessMaterializationDisabled`):** Never materializes dataless/evicted cloud placeholders (`placeholderState(for:) == .placeholder`), preventing surprise multi-gigabyte downloads and 0.54s/file stalls.
- **Explicit user open (`CloudDrivePolicy.requestDownloadIfPlaceholder(at:)`):** Triggers `FileManager.default.startDownloadingUbiquitousItem(at:)` only when the user explicitly opens a single placeholder item.

## Conflict-Copy Detection (`CloudDrivePolicy.conflictCopy(for:siblingNames:)`)

- **Unconditional match:** Explicit cloud conflict suffixes (`(Jane's conflicted copy 2026-12-03)`, `(Conflict)`).
- **Sibling-verified match:** Numbered duplicates (`Name (1).pdf`, `Name 2.pdf`) are flagged as conflict copies **only** when the unsuffixed sibling (`Name.pdf`) exists in the same folder, preventing false positives on sequentially numbered archival files (`Box 1.pdf`, `Box 2.pdf`).
