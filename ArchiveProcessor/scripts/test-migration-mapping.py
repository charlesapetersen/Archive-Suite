#!/usr/bin/env python3
"""End-to-end disclosure contract using a temporary archive and a loopback stub."""

import base64
import hashlib
import http.server
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading


ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "ArchiveProcessor/scripts/migrate-archive.sh"
CLOUD = "openai:gpt-6-luna"
IMAGE = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMBAAZ+e1sAAAAASUVORK5CYII="
)
MAPPING = {
    "schemaVersion": 1,
    "sourceProfile": {
        "roots": ["primary"],
        "sidecars": [{"id": "table-1", "format": "csv", "path": "table-1.csv"}],
    },
    "pairing": {
        "sidecarJoins": [{"sidecar": "table-1", "column": "column-1", "matchBy": "filename"}],
    },
    "folderLayout": {"mode": "preserve-relative-paths"},
    "fieldRules": [{
        "id": "title-export", "from": "sidecar:table-1.column-2", "to": "title",
        "rationale": "The title column identifies the record.", "confidence": "medium",
        "questions": ["Does the title describe the whole folder?"],
    }],
}


def blank_pdf():
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 72 72] /Resources << >> >>",
    ]
    data = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, obj in enumerate(objects, 1):
        offsets.append(len(data))
        data += f"{number} 0 obj\n".encode() + obj + b"\nendobj\n"
    xref = len(data)
    data += b"xref\n0 4\n0000000000 65535 f \n"
    for offset in offsets:
        data += f"{offset:010d} 00000 n \n".encode()
    return data + f"trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()


class Stub(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        self.server.requests.append((self.path, self.rfile.read(int(self.headers["Content-Length"]))))
        if self.server.redirect:
            self.send_response(307)
            self.send_header("Location", "/unexpected")
            self.end_headers()
            return
        reply = {
            "choices": [{"finish_reason": "stop", "message": {"content": json.dumps(self.server.mapping)}}],
            "usage": {"prompt_tokens": 123, "completion_tokens": 49},
        }
        body = json.dumps(reply).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def exercise(scratch, server):
    local = f"local:migration-test@{server.server_port}"
    source, state = scratch / "source-secret", scratch / "state"
    source.mkdir()
    state.mkdir(mode=0o700)
    folder = source / "PrivateName"
    folder.mkdir()
    scan = folder / "1964-03-02_PrivateName.pdf"
    scan.write_bytes(blank_pdf())
    (source / "page.png").write_bytes(IMAGE)
    (folder / "1964-04_Meeting.pdf").write_bytes(blank_pdf())
    table = source / "private-export.csv"
    table.write_text(f"filename,title,Restricted path\n{scan.name},PrivateName entry,/absolute-secret/file\n")
    note = source / "selected.txt"
    text = "PrivateName attended. " + "x" * 600 + "after-boundary"
    note.write_text(text)
    (source / "unselected.txt").write_text("NEVER SEND THIS")
    originals = {p: p.read_bytes() for p in source.rglob("*") if p.is_file()}
    payload = state / "llm-payload.json"
    report = state / "llm-disclosure-preview.md"
    proposal = state / "migration-proposal.json"
    env = os.environ.copy()
    # Force the invalid-credential case without touching the user's real Keychain.
    env["ARCHIVE_MIGRATION_OPENAI_KEY"] = ""

    def run(command, *args, error=None):
        process = subprocess.run(
            [TOOL, command, state, *args], env=env, capture_output=True, text=True, timeout=120,
        )
        if error is None:
            assert process.returncode == 0, process.stderr
        else:
            assert process.returncode != 0 and error in process.stderr, (command, process.stdout, process.stderr)
        return process

    def inspect(tier):
        raw = payload.read_bytes()
        approval = hashlib.sha256(raw).hexdigest()
        assert approval in report.read_text()
        data = json.loads(json.loads(raw)["messages"][1]["content"])
        assert data["tier"] == tier
        return raw, approval, data

    run("inventory", source)
    run("propose-mapping", "--offline-template", "--image-mode", "wrap-image-pdf")
    starter = state / "migration-starter.json"
    spec = json.loads(starter.read_bytes())
    assert spec["pairing"]["imageGrouping"]["importMode"] == "wrap-image-pdf"
    assert spec["pairing"]["sidecarJoins"][0]["matchBy"] == "filename"
    assert any(rule["to"] == "documentDate" for rule in spec["fieldRules"])
    run("dry-run", starter)
    frozen_mapping = (state / "migration-spec.json").read_bytes()
    frozen_manifest = (state / "migration-manifest.json").read_bytes()
    april = next(entry for entry in json.loads(frozen_manifest)["entries"] if entry["sourceKey"].endswith("Meeting.pdf"))
    assert april["documentFields"]["documentDate"]["value"]["date"] == "1964-04"

    run("prepare-disclosure", "--route", local)
    raw, approval, data = inspect(0)
    assert f"http://127.0.0.1:{server.server_port}/v1/chat/completions" in report.read_text()
    wrong_port = 1 if server.server_port != 1 else 2
    run("propose-mapping", "--route", f"local:migration-test@{wrong_port}",
        "--confirm-disclosure", approval, "--max-usd", "0",
        error="The disclosure, route or inventory changed")
    assert set(data).isdisjoint({"samplePaths", "sampleRows", "textExcerpts"})
    assert any(key.startswith("YYYY-MM-DD") for key in data["filenameTemplates"])
    assert data["sidecarTables"][0]["id"] == "table-1"
    for forbidden in ["PrivateName", str(source), table.name, "NEVER SEND THIS", "/absolute-secret", "data:image"]:
        assert forbidden.encode() not in raw
    assert server.requests == []

    run("propose-mapping", "--route", local, "--max-usd", "0", error="Usage")
    run("propose-mapping", "--route", local, "--confirm-disclosure", "0" * 64, "--max-usd", "0",
        error="The disclosure, route or inventory changed")
    run("propose-mapping", "--route", CLOUD, "--confirm-disclosure", approval, "--max-usd", "1",
        error="The disclosure, route or inventory changed")
    payload.write_bytes(raw + b" ")
    run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "0",
        error="The disclosure, route or inventory changed")
    payload.write_bytes(raw)
    preview = report.read_bytes()
    report.write_bytes(preview + b"edited")
    run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "0",
        error="The disclosure, route or inventory changed")
    report.write_bytes(preview)
    inventory = state / "inventory.json"
    saved_inventory = inventory.read_bytes()
    inventory.write_bytes(saved_inventory + b" ")
    run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "0",
        error="The disclosure, route or inventory changed")
    inventory.write_bytes(saved_inventory)
    run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "-1",
        error="Set --max-usd")
    assert server.requests == [] and not proposal.exists()
    run("prepare-disclosure", "--route", CLOUD)
    _, cloud_digest, _ = inspect(0)
    run("propose-mapping", "--route", CLOUD, "--confirm-disclosure", cloud_digest, "--max-usd", "0.29",
        error="at least $0.3")
    run("propose-mapping", "--route", CLOUD, "--confirm-disclosure", cloud_digest, "--max-usd", "0.30",
        error="ARCHIVE_MIGRATION_OPENAI_KEY")

    samples = [
        "--sample-path", str(scan.relative_to(source)), "--sample-row", table.name, "1", "--redact", "PrivateName",
        "--redact", r"/absolute-secret/\w+",
    ]
    run("prepare-disclosure", "--route", local, *samples, error="Choose Tier 1 or 2")
    run("prepare-disclosure", "--route", local, "--tier", "1", *samples)
    raw, approval, data = inspect(1)
    assert data["samplePaths"] == ["[REDACTED]/1964-03-02_[REDACTED].pdf"]
    assert data["sampleRows"][0]["cells"]["column-2"] == "[REDACTED] entry"
    assert data["sampleRows"][0]["cells"]["column-3"] == "[REDACTED]"
    assert "textExcerpts" not in data and b"PrivateName" not in raw
    run("prepare-disclosure", "--route", local, "--tier", "2", "--excerpt", "page.png",
        error="require inventoried UTF-8")
    note.write_text("changed after inventory")
    run("prepare-disclosure", "--route", local, "--tier", "2", "--excerpt", note.name,
        error="changed after inventory")
    note.write_text(text)
    run("prepare-disclosure", "--route", local, "--tier", "2", "--excerpt", note.name, *samples)
    raw, approval, data = inspect(2)
    excerpt = data["textExcerpts"][0]["excerpt"]
    assert len(excerpt) == 500 and excerpt.startswith("[REDACTED] attended")
    assert b"after-boundary" not in raw and b"NEVER SEND THIS" not in raw
    assert server.requests == []

    proposal.symlink_to(note)
    run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "0",
        error="must be a regular file")
    assert server.requests == []
    proposal.unlink()
    run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "0")
    assert server.requests == [("/v1/chat/completions", raw)]
    result = json.loads(proposal.read_bytes())
    assert result["sourceProfile"]["sidecars"][0]["path"] == table.name
    assert result["pairing"]["sidecarJoins"][0]["column"] == "filename"
    assert result["fieldRules"][0]["from"] == "sidecar:table-1.title"
    assert "123 input, 49 output" in (state / "mapping-rationale.md").read_text()
    assert (state / "migration-spec.json").read_bytes() == frozen_mapping
    assert (state / "migration-manifest.json").read_bytes() == frozen_manifest
    run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "0",
        error="approval was used")
    assert len(server.requests) == 1

    accepted_bytes = proposal.read_bytes()
    refused_mappings = (
        {**MAPPING, "runCommand": "unexpected executable field"},
        {**MAPPING, "pairing": {**MAPPING["pairing"], "imageGrouping": {
            "mode": "folder-as-document", "sortBy": "natural-filename", "importMode": "wrap-image-pdf",
        }}},
        {**MAPPING, "folderLayout": {"mode": "template", "template": "Other folder/{name}"}},
    )
    for requests, invalid in enumerate(refused_mappings, start=2):
        server.mapping = invalid
        run("prepare-disclosure", "--route", local)
        _, approval, _ = inspect(0)
        run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "0",
            error="did not satisfy the migration mapping rules")
        assert proposal.read_bytes() == accepted_bytes
        assert len(server.requests) == requests

    server.redirect = True
    run("prepare-disclosure", "--route", local)
    _, approval, _ = inspect(0)
    run("propose-mapping", "--route", local, "--confirm-disclosure", approval, "--max-usd", "0",
        error="HTTP 307")
    assert len(server.requests) == len(refused_mappings) + 2
    assert all(path == "/v1/chat/completions" for path, _ in server.requests)
    run("dry-run", proposal)
    assert (state / "review-sheet.html").is_file()
    entries = json.loads((state / "migration-manifest.json").read_bytes())["entries"]
    pdf = next(entry for entry in entries if entry["sourceKey"].endswith(scan.name))
    assert pdf["documentFields"]["title"]["value"] == "PrivateName entry"
    assert pdf["documentFields"]["title"]["origin"] == "imported"
    assert all(p.read_bytes() == bytes_before for p, bytes_before in originals.items())


if __name__ == "__main__":
    with http.server.HTTPServer(("127.0.0.1", 0), Stub) as server:
        server.requests, server.mapping, server.redirect = [], MAPPING, False
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            with tempfile.TemporaryDirectory(prefix="mapping-proof-", dir=ROOT / "build") as directory:
                exercise(Path(directory), server)
        finally:
            server.shutdown()
    print("Migration disclosure and mapping contract passed with loopback transport only.")
