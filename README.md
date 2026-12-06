# Archive Suite

Three native macOS apps for turning shelves of historical documents into a searchable, readable,
triageable archive you can take notes from — built for historians and archivists working through tens
of thousands of scanned pages.

| App | Role | Does |
|-----|------|------|
| **Archive Processor** | *Capture · OCR · Tag* | Photograph or import document images, OCR them (Apple Vision, app-managed local MLX models, or bring-your-own Gemini/Mistral/OpenRouter/Claude keys), and write archival PDFs (searchable or 2‑page image + OCR text) with per-PDF `.archivesuite.json` catalogue companions and optional Finder tags (subject, date, quality `Q1`–`Q3`, color, read state). Includes iPhone + Android capture companions (Live Capture). |
| **Archive Reader** | *Find · Read · Triage* | Read and triage the PDFs the Processor produces: discovery walks your archive folder directly — **no Spotlight**, so a stale or dead index can never hide your files (~100k PDFs in ~10 s, instant warm start from a local cache, kept live by FSEvents) — chronological navigation, filter by subject/quality/read‑state/date, full‑text search, a two‑up image+OCR viewer, safe catalogue and Finder-tag editing, and one‑keystroke Read/Unread triage. |
| **Archive Notes** | *Note · Extract · Cite* | Provenance‑first Markdown note‑taking (`.archivenotes` libraries backed by a local SQLite FTS5 index) from the documents you read: notes and extracts keep **durable links** back to the exact source page (surviving moves), Zotero references, folders / smart folders / replication, and full‑text search — designed for 100k notes / 2M words. |

They are **three separate apps by design** — you can run any one alone — but they share one contract
and ship together. The Processor *writes* archival PDFs, catalogue records, and tags; the Reader *reads
and edits* them; Notes *builds on* the Reader's durable links to cite exactly where a note came from.
The shared contracts are documented in [`SPEC/tag-format.md`](SPEC/tag-format.md) and
[`SPEC/catalogue.md`](SPEC/catalogue.md).

```
   Archive Processor                         Archive Reader                        Archive Notes
   ┌───────────────────┐   archival PDFs    ┌───────────────────┐   durable links  ┌───────────────────┐
   │ capture / import  │   + catalogue /    │ find (folder walk)│  ──────────────▶ │ Markdown notes    │
   │ OCR (Vision / MLX │  ───────────────▶  │ read (image+OCR)  │   (archivereader │ extracts & quotes │
   │ / API gateways)   │    Finder tags     │ triage / filter   │    source URIs)  │ Zotero & search   │
   │ tag & classify    │                    │ edit safely       │                  │                   │
   └───────────────────┘                    └───────────────────┘                  └───────────────────┘
```

## Install

The macOS release requires an Apple silicon Mac (M1 or later) with macOS 14
Sonoma or later. Each app includes its third-party notices under
`Contents/Resources/ThirdParty`. In Finder, Control-click the app and choose
**Show Package Contents** to find them.

**Build from source** — see [Build from source](#build-from-source) below. That is currently the only
route: the earlier DMGs were built for private use and have been withdrawn, and no public release is
posted yet. When one is, it will appear on the
[Releases page](https://github.com/charlesapetersen/Archive-Suite/releases) as a single DMG holding
all three apps plus **Agent Tools**.

In any macOS app, choose **Help ▸ Check for Updates…** to look for a newer
Archive Suite release. The check runs on demand and sends a public GitHub
request with no account, cookies, or installed version. Stable builds look for
stable releases. Beta and release-candidate builds can also find published
previews. If an update is available, you can open its release page in your browser.

A note for whenever that lands: unsigned / self‑signed builds are **not notarized**. On macOS 15+
(Sequoia and later), macOS removed the old Control‑click → Open shortcut; the first time you open each
app from Applications, dismiss the Gatekeeper alert and then go to
**System Settings ▸ Privacy & Security ▸ Open Anyway**. After that they launch normally.

You can build just the apps you need, but the Suite is designed to be used together.

The [five-minute Quick Start](docs/QUICK_START.md) uses a small Library of Congress sample
to make a searchable PDF, open it in Reader and cite it in Notes.
The [showcase mini-archives](docs/showcase-mini-archives/README.md) add Civil War correspondence,
French constitutional dates, and a footnoted historical essay with a starter Notes library.

## Bring an existing archive

Use the Personal Repository Migration Kit from this source checkout. Start with
`ArchiveProcessor/scripts/migrate-archive.sh` in Terminal and review the proposed records in a local
browser sheet. The kit inventories your sources read-only and files the approved records into a separate
archive. It can combine PDFs and photo folders with metadata exported from Zotero, Tropy, or a spreadsheet.
[Migration guide](SPEC/migration-kit.md)

## Archive Suite with an agent

The local `archivesuite` command searches PDFs, stored OCR, notes, and extracts and returns page
numbers and source links when available. Start by granting only folders you want the client to
read. See the [CLI grant instructions](packages/ArchiveSuiteCLI/README.md#archive-suite-cli).
The server runs on your Mac. Your agent client can send returned material to its model provider.

**Host-shell agents.** Copy `archivesuite` from the DMG's **Agent Tools** folder to a stable location
on your `PATH`, or [build it from source](packages/ArchiveSuiteCLI/README.md). Copy the
[`archive-suite` Skill folder](packages/ArchiveSuiteCLI/skills/archive-suite) to your client's skill
directory to teach the agent how to search and cite from the command line. To register the same
command as a read-only MCP server, run the setup command for your client.

| Client | MCP setup command | Personal Skill directory |
|---|---|---|
| Claude Code | `archivesuite setup claude-code` | `~/.claude/skills/` |
| Codex | `archivesuite setup codex` | `~/.agents/skills/` |
| Antigravity | `archivesuite setup antigravity` | `~/.gemini/config/skills/` |
| Cursor | `archivesuite setup cursor` | `~/.cursor/skills/` |

Close Cursor or Antigravity before editing their settings with the helper. Claude Code and Codex
setup use their respective command-line clients on your `PATH`. Add `--print` to preview the
registration or configure it by hand. Restart the client and give the agent the relevant scope
IDs from `archivesuite config show`. See [Claude Code MCP](https://code.claude.com/docs/en/mcp),
[Codex MCP](https://developers.openai.com/codex/mcp), [Antigravity MCP](https://antigravity.google/docs/ide-mcp),
and [Cursor MCP](https://cursor.com/docs/mcp).

**Claude Desktop and Cowork.** Open `ArchiveSuite.mcpb` from **Agent Tools**, or drag it into
Claude Desktop's extension manager. Select already-granted archive roots and optionally a
`.archivenotes` library in the extension settings. Leave unused entries blank. Keep **Read-only
access** enabled. The selection limits what the extension shares from your grants. Use
**Additional excluded folders** for a JSON array such as `["Private"]` when that directory exists
in every selected root. Your CLI exclusions also apply. Restart the extension after changing its
settings and ask for the scope list at `archivesuite://scopes`, or provide a selected scope ID from
`archivesuite config show`. Use a local Desktop session with extensions enabled.
[Claude Desktop extensions](https://support.claude.com/en/articles/10949351-getting-started-with-local-mcp-servers-on-claude-desktop)
· [Cowork and local connectors](https://support.claude.com/en/articles/15520349-use-claude-cowork-on-web-desktop-and-mobile).

**Build the Agent Tools folder from source.** Install the official packager with
`npm install -g @anthropic-ai/mcpb@2.1.2`, then run
`release/build-agent-tools.sh 1.0.0 /path/to/agent-tools` in a worktree. The builder stages a
universal macOS executable, the signed extension, the Skill, and license notices. Its default
local signing identity and PEM files come from `ops/setup-signing-cert.sh`. Distribution builds
can set `SIGN_IDENTITY` for macOS and `MCPB_SIGN_CERT`, `MCPB_SIGN_KEY`, and optionally
`MCPB_SIGN_INTERMEDIATE` for the bundle's signing certificate, key, and intermediate. A local
self-signed bundle is subject to the client's extension policy. The combined DMG builder uses
this same staging step. [MCPB packaging and signing](https://github.com/modelcontextprotocol/mcpb/blob/main/CLI.md).

## The irreplaceable-files guarantee

Archival images cannot be re‑shot and their tagging is enormously time‑consuming. **Archive Reader
never deletes, moves, renames, or alters any file's bytes or location** — the *only* thing it ever
changes is a file's macOS Finder tags, and only as a deliberate, verified, reversible action routed
through a single audited writer. See [`ArchiveReader/CLAUDE.md`](ArchiveReader/CLAUDE.md) → Core
Directive.

## Repository layout

This is a **monorepo** — one clone, one place to maintain all three apps.

```
Archive-Suite/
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
[Archive Notes](ArchiveNotes/README.md).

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
./launch.sh notes                  # Archive Notes (Debug)
./launch.sh processor --release    # Archive Processor (Release)
./launch.sh notes --release        # Archive Notes (Release)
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

**Optional — the Drive cloud relay.** Live Capture's LAN and USB transports need no setup at all. The
Google Drive relay, for reading rooms whose Wi‑Fi blocks device‑to‑device traffic, needs an OAuth
client you create yourself: it is bound to your app's package name and signing key, so no shared one
can exist. Steps: [`ArchiveProcessor/ArchiveCapture/README-oauth.md`](ArchiveProcessor/ArchiveCapture/README-oauth.md).
Builds without it work fine — only Drive sign-in is disabled.

## Status and expectations

This is a working tool built for one historian's own archive, published because it may be useful to
others doing the same work — not a supported product. It is maintained by an AI agent under the
conventions in [CLAUDE.md](CLAUDE.md), with no CI. Known limitations are recorded honestly in each
app's `KNOWN_ISSUES.md`, including an
[accepted, unfixed weakness](ArchiveProcessor/KNOWN_ISSUES.md) in the Live Capture LAN transport —
read that before using Live Capture over untrusted Wi‑Fi.

## Licence

MIT — see [LICENSE](LICENSE).
