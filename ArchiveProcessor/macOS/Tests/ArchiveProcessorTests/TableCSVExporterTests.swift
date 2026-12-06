import CoreGraphics
import ProcessorCore
import XCTest

final class TableCSVExporterTests: XCTestCase {
    func testMarkdownPipeTableExtractionAndRFC4180Quoting() {
        let md = """
        Summary of Ledger Entries:

        | Name | Date | Amount | Notes |
        | --- | :---: | ---: | --- |
        | Smith, John | 1954-03-12 | $120.00 | "Approved" by board |
        | Doe, Jane | 1954-04-01 | $85.50 | Pipe \\| test |
        | Short Row | 1954-05-02 |
        """
        let result = TableCSVExporter.extract(text: md)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.source, .markdownTable)
        XCTAssertEqual(result?.rowCount, 4)
        XCTAssertEqual(result?.columnCount, 4)
        XCTAssertEqual(result?.rows[1], ["Smith, John", "1954-03-12", "$120.00", "\"Approved\" by board"])
        XCTAssertEqual(result?.rows[2][3], "Pipe | test")
        XCTAssertEqual(result?.rows[3], ["Short Row", "1954-05-02", "", ""])
        XCTAssertTrue(result?.csv.contains("\"Smith, John\",1954-03-12,$120.00,\"\"\"Approved\"\" by board\"") == true)
    }

    func testHTMLTableWithColspanAndEntities() {
        let html = """
        <table>
          <tr><th>Department</th><th colspan="2">Budget &amp; Staff</th></tr>
          <tr><td>History</td><td>$42,000</td><td>14</td></tr>
          <tr><td>Physics</td><td>$98,500</td><td>27</td></tr>
        </table>
        """
        let result = TableCSVExporter.extract(text: html)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.source, .htmlTable)
        XCTAssertEqual(result?.rowCount, 3)
        XCTAssertEqual(result?.columnCount, 3)
        XCTAssertEqual(result?.rows[0], ["Department", "Budget & Staff", ""])
        XCTAssertEqual(result?.rows[1], ["History", "$42,000", "14"])
        XCTAssertTrue(result?.csv.contains("History,\"$42,000\",14") == true)
    }

    func testGeometricColumnClusterTableAndProseAbstention() {
        func cell(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat = 0.16) -> PrintedNoteLinks.Line {
            PrintedNoteLinks.Line(text: text, box: CGRect(x: x, y: y, width: w, height: 0.02))
        }
        let ledgerLines: [PrintedNoteLinks.Line] = [
            cell("Item", x: 0.08, y: 0.12), cell("Year", x: 0.34, y: 0.12), cell("Box", x: 0.56, y: 0.12), cell("Status", x: 0.76, y: 0.12),
            cell("Ledger A", x: 0.08, y: 0.18), cell("1948", x: 0.34, y: 0.18), cell("12", x: 0.56, y: 0.18), cell("Verified", x: 0.76, y: 0.18),
            cell("Ledger B", x: 0.08, y: 0.24), cell("1949", x: 0.34, y: 0.24), cell("Pending", x: 0.76, y: 0.24),
            cell("Ledger C", x: 0.08, y: 0.30), cell("1950", x: 0.34, y: 0.30), cell("15", x: 0.56, y: 0.30), cell("Verified", x: 0.76, y: 0.30),
        ]
        let geo = TableCSVExporter.extract(text: "Ledger A 1948", lines: ledgerLines)
        XCTAssertNotNil(geo)
        XCTAssertEqual(geo?.source, .geometricColumns)
        XCTAssertEqual(geo?.rowCount, 4)
        XCTAssertEqual(geo?.columnCount, 4)
        XCTAssertEqual(geo?.rows[2], ["Ledger B", "1949", "", "Pending"])

        // Negative control: ordinary single-column prose must abstain cleanly.
        let proseLines = [
            PrintedNoteLinks.Line(text: "This is an ordinary paragraph of archival correspondence.", box: CGRect(x: 0.10, y: 0.20, width: 0.78, height: 0.02)),
            PrintedNoteLinks.Line(text: "It contains no columns, no pipe tables, and no HTML tables.", box: CGRect(x: 0.10, y: 0.24, width: 0.76, height: 0.02)),
            PrintedNoteLinks.Line(text: "So the CSV exporter must return nil.", box: CGRect(x: 0.10, y: 0.28, width: 0.60, height: 0.02)),
        ]
        XCTAssertNil(TableCSVExporter.extract(text: proseLines.map(\.text).joined(separator: "\n"), lines: proseLines))
    }

    /// W49.proc-table-csv-verify (S-085): a merged document's CSV holds its pages' tables in page order; a repeated
    /// header row is given once, a quoted header is never cut, and pages with no table add nothing.
    func testMergedDocumentCSVCombinesPagesInOrder() {
        XCTAssertNil(TableCSVExporter.combine([]))
        XCTAssertNil(TableCSVExporter.combine(["", ""]))
        XCTAssertEqual(TableCSVExporter.combine(["Item,Amount\nPaper,10\n", "", "Item,Amount\nInk,15\n"]),
                       "Item,Amount\nPaper,10\nInk,15\n")
        XCTAssertEqual(TableCSVExporter.combine(["Name,Date\nA,1958", "\u{FEFF}Box,Folder\n1,2\n"]),
                       "Name,Date\nA,1958\nBox,Folder\n1,2\n", "a different table keeps its own header")
        XCTAssertEqual(TableCSVExporter.combine(["\"Line\none\",B\nx,y\n", "\"Line\none\",B\nz,w\n"]),
                       "\"Line\none\",B\nx,y\n\"Line\none\",B\nz,w\n")
        XCTAssertEqual(TableCSVExporter.csvURL(for: URL(fileURLWithPath: "/tmp/out/memo_merged.pdf")).path,
                       "/tmp/out/memo_merged.csv")
    }

    func testMergedCaptureReadingsCombineMarkdownAndHTMLAcrossAProsePage() {
        let readings = [
            "| Item | Amount |\n| --- | --- |\n| Paper, white | 10 |",
            "This page contains a note without any columns.",
            "<table><tr><th>Item</th><th>Amount</th></tr><tr><td>Black ink</td><td>15</td></tr></table>"
        ]
        let csvs = readings.compactMap { TableCSVExporter.extract(text: $0)?.csv }

        XCTAssertEqual(csvs.count, 2)
        XCTAssertEqual(TableCSVExporter.combine(csvs), "Item,Amount\n\"Paper, white\",10\nBlack ink,15\n")
    }
}
