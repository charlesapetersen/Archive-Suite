# Archive Lab

Three native macOS apps for turning shelves of historical documents into a searchable, readable,
triageable archive you can take notes from — built for historians and archivists working through tens
of thousands of scanned pages.

| App | Role | Does |
|-----|------|------|
| **Archive Processor** | *Capture · OCR · Tag* | Import scans or capture with the Android and iPhone companions, or switch to **Scanned PDFs** mode for books and articles headed for Zotero. Read pages with Apple Vision, downloadable models on your Mac, or a cloud model using your own key. File searchable or image-plus-text PDFs with `.archivesuite.json` catalogue companions (or clean standalone searchable PDFs / extracted text in Scanned PDFs mode). |
| **Archive Reader** | *Find · Read · Triage* | Browse PDFs directly from your archive folder. Search OCR text, filter by subject or date, read the scan alongside its text, and update catalogue fields such as quality and read state. |
| **Archive Notebook** | *Note · Extract · Cite* | Provenance‑first Markdown note‑taking (`.archivenotes` libraries backed by a local SQLite FTS5 index) from the documents you read: notes and extracts keep **durable links** back to the exact source page (surviving moves), Zotero references, folders / smart folders / replication, and full‑text search — designed for 100k notes / 2M words. |

You can run each app on its own. Processor files each PDF with a catalogue companion that holds
its subjects, dates, and other archive fields. Reader edits those fields in the companion. Notes uses
Reader’s durable links to cite the exact source page and stores its own metadata in the Markdown
note. Keep each PDF and its `.archivesuite.json` file together when copying or backing up an archive.
The shared contracts are documented in [`SPEC/tag-format.md`](SPEC/tag-format.md) and
[`SPEC/catalogue.md`](SPEC/catalogue.md).

```
   Archive Processor                         Archive Reader                        Archive Notebook
   ┌───────────────────┐   archival PDFs    ┌───────────────────┐   durable links  ┌───────────────────┐
   │ capture / import  │   + catalogue      │ find (folder walk)│  ──────────────▶ │ Markdown notes    │
   │ OCR (Vision / MLX │  ───────────────▶  │ read (image+OCR)  │   (archivereader │ extracts & quotes │
   │ / API gateways)   │    companions      │ triage / filter   │    source URIs)  │ Zotero & search   │
   │ tag & classify    │                    │ edit safely       │                  │                   │
   └───────────────────┘                    └───────────────────┘                  └───────────────────┘
```

## Install

The 1.0 Mac apps require an **Apple silicon Mac (M1 or later)** with **macOS 14 Sonoma or later**.
The first distribution is a closed beta. Use the builds shared by the beta organizer. Public
downloads will appear on the [Releases page](https://github.com/charlesapetersen/Archive-Lab/releases).
During release preparation you can also [build from source](#build-from-source).

- **Mac.** Open the Apple-notarized Archive Lab DMG and drag **Archive Processor**, **Archive
  Reader**, and **Archive Notebook** to **Applications**.
  Each app’s third-party notices are under `Contents/Resources/ThirdParty` inside its package.
- **Android.** On an Android 8.0 or later phone, open the signed Archive Capture APK from the suite
  release and follow Android’s install prompt. [Android instructions](ArchiveProcessor/ArchiveCapture/README.md)
- **iPhone.** On an iPhone running iOS 17 or later, install TestFlight, open your Archive Capture
  invitation, and tap **Install**. [iPhone instructions](ArchiveProcessor/ArchiveCaptureiOS/README.md)

In any macOS app, choose **Help ▸ Check for Updates…** to look for a newer
Archive Lab release. The check runs on demand and sends a public GitHub
request with no account, cookies, or installed version. Stable builds look for
stable releases. Beta and release-candidate builds can also find published
previews. If an update is available, you can open its release page in your browser.

The [five-minute Quick Start](docs/QUICK_START.md) uses a small Library of Congress sample
to make a searchable PDF, open it in Reader and cite it in Notes.
The [showcase mini-archives](docs/showcase-mini-archives/README.md) add Civil War correspondence,
French constitutional dates, and a footnoted historical essay with a starter Notes library.
For help choosing a reader for historical print, handwriting, newspapers, tables, or non-Latin
scripts, see [Reading Historical Sources with AI](docs/HISTORICAL_OCR_GUIDE.md).

## Bring an existing archive

Reader can browse legacy Finder-tagged folders. To adopt those tags into a catalogue, use the
source checkout’s adoption tool to review a proposed catalogue and file copies into a separate
archive. The import is one-way and preserves the originals. Future catalogue edits live in the
companions. [Legacy Finder-tag adoption](SPEC/adoption.md)

Use the Personal Repository Migration Kit from this source checkout. Start with
`ArchiveProcessor/scripts/migrate-archive.sh` in Terminal and review the proposed records in a local
browser sheet. The kit inventories your sources read-only and files the approved records into a separate
archive. It can combine PDFs and photo folders with metadata exported from Zotero, Tropy, or a spreadsheet.
[Migration guide](SPEC/migration-kit.md)

## Archive Lab with an agent

Download the optional `ArchiveLab-Agent-Tools-<version>.zip` beside the DMG and unzip it.
The local `archivelab` command searches PDFs, stored OCR, notes, and extracts and returns page
numbers and source links when available. Start by granting only folders you want the client to
read. See the [CLI grant instructions](packages/ArchiveSuiteCLI/README.md#archive-lab-cli).
The server runs on your Mac. Your agent client can send returned material to its model provider.

**Host-shell agents.** Copy `archivelab` from the extracted **Agent Tools** folder to a stable location
on your `PATH`, or [build it from source](packages/ArchiveSuiteCLI/README.md). Copy the
[`archive-lab` Skill folder](packages/ArchiveSuiteCLI/skills/archive-lab) to your client's skill
directory to teach the agent how to search and cite from the command line. To register the same
command as a read-only MCP server, run the setup command for your client.

| Client | MCP setup command | Personal Skill directory |
|---|---|---|
| Claude Code | `archivelab setup claude-code` | `~/.claude/skills/` |
| Codex | `archivelab setup codex` | `~/.agents/skills/` |
| Antigravity | `archivelab setup antigravity` | `~/.gemini/config/skills/` |
| Cursor | `archivelab setup cursor` | `~/.cursor/skills/` |

Close Cursor or Antigravity before editing their settings with the helper. Claude Code and Codex
setup use their respective command-line clients on your `PATH`. Add `--print` to preview the
registration or configure it by hand. Restart the client and give the agent the relevant scope
IDs from `archivelab config show`. See [Claude Code MCP](https://code.claude.com/docs/en/mcp),
[Codex MCP](https://developers.openai.com/codex/mcp), [Antigravity MCP](https://antigravity.google/docs/ide-mcp),
and [Cursor MCP](https://cursor.com/docs/mcp).

**Claude Desktop and Cowork.** Open `ArchiveLab.mcpb` from **Agent Tools**, or drag it into
Claude Desktop's extension manager. Select already-granted archive roots and optionally a
`.archivenotes` library in the extension settings. Leave unused entries blank. Keep **Read-only
access** enabled. The selection limits what the extension shares from your grants. Use
**Additional excluded folders** for a JSON array such as `["Private"]` when that directory exists
in every selected root. Your CLI exclusions also apply. Restart the extension after changing its
settings and ask for the scope list at `archivelab://scopes`, or provide a selected scope ID from
`archivelab config show`. Use a local Desktop session with extensions enabled.
[Claude Desktop extensions](https://support.claude.com/en/articles/10949351-getting-started-with-local-mcp-servers-on-claude-desktop)
· [Cowork and local connectors](https://support.claude.com/en/articles/15520349-use-claude-cowork-on-web-desktop-and-mobile).

If you used the previous beta’s Agent Tools, remove the old server registration or Desktop
extension from your client before installing this version. The CLI still reads your existing grants.

**Build the Agent Tools folder from source.** Install the official packager with
`npm install -g @anthropic-ai/mcpb@2.1.2`, then run
`release/build-agent-tools.sh 1.0.0 /path/to/agent-tools` in a worktree. The builder stages a
universal macOS executable, the signed extension, the Skill, and license notices. Its default
local signing identity and PEM files come from `ops/setup-signing-cert.sh`. Distribution builds
can set `SIGN_IDENTITY` for macOS and `MCPB_SIGN_CERT`, `MCPB_SIGN_KEY`, and optionally
`MCPB_SIGN_INTERMEDIATE` for the bundle's signing certificate, key, and intermediate. A local
self-signed bundle is subject to the client's extension policy. The release builder uses this
staging step to create the ZIP beside the DMG. [MCPB packaging and signing](https://github.com/modelcontextprotocol/mcpb/blob/main/CLI.md).

## The irreplaceable-files guarantee

Archive Reader preserves the original PDFs and images in place. Catalogue metadata edits go to
separate records, and Notes edits its own library. Reader’s legacy Finder-tag mode still allows
deliberate edits to existing tagged archives. [Catalogue saves and recovery](SPEC/catalogue.md#guarded-local-saves-and-recovery)

## Repository layout

This is a **monorepo** — one clone, one place to maintain all three apps.

```
Archive-Lab/
├── README.md                  ← you are here
├── CLAUDE.md · AGENTS.md       ← umbrella dev guides (link to per-app docs, which stay authoritative)
├── SPEC/                       ← shared contracts (`tag-format.md`, `catalogue.md`, `containers.md`, …)
├── packages/ArchiveCore/       ← shared Swift package (`ArchiveCore` + `ArchiveCoreUI`: tags, PDF, catalogue, links, containers)
├── packages/VisionOCRKit/      ← local OCR / text-layer / layout / compression Swift package used by Processor
├── packages/UITestSupport/     ← shared XCUITest layout, accessibility, and transient-UI harnesses
├── release/build-suite-dmg.sh  ← builds all three apps + the one combined DMG
├── launch.sh                   ← dispatcher: ./launch.sh reader | processor | notes
├── ArchiveProcessor/           ← the Processor app (+ iOS & Android capture companions)
├── ArchiveReader/              ← the Reader app
└── ArchiveNotes/               ← the Notes app
```

Each app keeps its own authoritative `README.md`, `CLAUDE.md`, `AGENTS.md`, `launch.sh`, and
`bootstrap.sh` inside its subdirectory. Start there for app‑specific detail:
[Archive Processor](ArchiveProcessor/README.md) · [Archive Reader](ArchiveReader/README.md) ·
[Archive Notebook](ArchiveNotes/README.md).

## Build from source

Requires macOS 14+, Xcode 16+, and Homebrew tools:

```bash
brew install xcodegen jbig2enc qpdf                 # XcodeGen + Processor searchable-PDF compression tools
./ops/setup-signing-cert.sh                         # one-time local code-signing cert (keeps TCC grants across rebuilds)
./ArchiveProcessor/scripts/bootstrap-pdfium.sh --download   # pinned static PDFium for Archive Processor
```

All three apps use [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml` is authoritative;
the `.xcodeproj` is generated and gitignored — run `xcodegen generate` after cloning). From the repo
root:

```bash
./launch.sh reader                 # Archive Reader (Release)
./launch.sh processor              # Archive Processor (Debug)
./launch.sh notes                  # Archive Notebook (Debug)
./launch.sh processor --release    # Archive Processor (Release)
./launch.sh notes --release        # Archive Notebook (Release)
```

or per app: `cd ArchiveReader && ./bootstrap.sh && ./launch.sh`. See [CLAUDE.md](CLAUDE.md) for
conventions and the release process.

Before the first Processor Release build in a checkout, prepare its PDF compression tools using the first
two commands below. Each launcher builds the selected app if needed and opens it.

### Verify the macOS release build

On the Apple silicon build Mac, install CMake and prepare the Processor's pinned
PDF compression tools once per worktree. The same signed-app audit runs before
DMG packaging.

```bash
brew install cmake
python3 ops/autonomous/heavy-run.py run -- ArchiveProcessor/scripts/bootstrap-release-compression.sh
release/build-suite-dmg.sh 1.0.0 --audit-only
```

## Test from source

The suite smoke dispatcher starts with the shared packages, then their app consumers:

```bash
./test-smoke.sh archivecore   # ArchiveCore + ArchiveCoreUI unit tests only; free and headless
./test-smoke.sh visionocrkit  # VisionOCRKit package checks; free and headless
./test-smoke.sh all           # ArchiveCore, VisionOCRKit, Reader, Notes, then the paid Processor OCR smoke
```

Use `reader`, `notes`, or `processor` to run one app lane instead. The Processor lane makes two small OCR
requests; all other lanes are free and do not use a corpus.

**Optional Drive relay for source builds.** Wi-Fi and USB work without a Google account. To build
Archive Capture with Cloud mode enabled, configure an OAuth client for your companion app’s identity
and signing setup. [Drive setup for source builds](ArchiveProcessor/ArchiveCapture/README-oauth.md)

## Status and expectations

Keep working archives and Notes libraries on a local disk and back them up with their companion
files. Live Capture over Wi-Fi uses unencrypted HTTP. On an untrusted network, use a USB cable or
the Google Drive relay where available. See the known limits for
[Processor](ArchiveProcessor/KNOWN_ISSUES.md), [Reader](ArchiveReader/KNOWN_ISSUES.md), and
[Notes](ArchiveNotes/KNOWN_ISSUES.md).

## Licence

MIT — see [LICENSE](LICENSE).
