# Archive Suite CLI

Build the headless Swift executable from the suite checkout.

```sh
swift build --package-path packages/ArchiveSuiteCLI
packages/ArchiveSuiteCLI/.build/debug/archivesuite --help
```

The owner gives the CLI explicit local access with `config replace`. Supply the complete grant
list as a JSON array on standard input. Use `config show` to see the assigned scope IDs. Paths
are absolute and identify physical directories. Use the actual path for a directory reached
through a symlink. Set the mode to `adopted` when the root uses catalogue companions, or
`legacy` for Finder tags and PDF headers. Notes libraries use the `.archivenotes` extension.

```json
[
  {"kind":"archive","path":"/Volumes/Research/Papers","mode":"adopted","excludePaths":["Private"]},
  {"kind":"notes","path":"/Volumes/Research/Research.archivenotes","excludeFolders":[]}
]
```

Optional `excluded: true` hides the whole scope, including its physical subtree in overlapping
grants. An empty array revokes all grants. Config lives in
`~/Library/Application Support/ArchiveSuiteCLI/`. [Interface contract](../../SPEC/agent-interface.md)
