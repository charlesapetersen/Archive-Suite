# Personal Repository Migration Kit

The local inventory reads a selected source directory and, optionally, a separate originals directory.
It records relative paths, file formats and sizes, SHA-256 content and extended-attribute fingerprints,
folder depth and name patterns, and candidate metadata joins. It refuses symlinks, hard-linked files,
non-regular files, and cloud placeholders. Directories it cannot read are listed with their reason.

Metadata comes from Finder tags and labels, PDF Info and XMP, image EXIF/IPTC/XMP, and UTF-8 CSV,
TSV, JSON, and JSON-LD exports. JSON tables may be an array of objects or use an `items` or `@graph`
array. Spreadsheet workbooks can be exported to CSV or TSV. Metadata parsers read files up to 128 MiB.
The first six usable page samples are small PNG previews. Image-only folders are potential documents,
with numeric filename ordering. The inventory is private local data, including actual paths, metadata
values, and previews. Use the dedicated disclosure stage when it is available to prepare any model input.

See the [execution plan](../execution-plans/personal-repository-migration-kit.md) for the staged migration
workflow and the owner decisions for 1.1.
