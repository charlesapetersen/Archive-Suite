"""Draw the synthetic S-074 scan inputs in a new directory (ReportLab and Poppler)."""

from pathlib import Path
import subprocess
import sys

from reportlab.pdfgen.canvas import Canvas


def draw_scan(folder, name):
    pdf = folder / (name + ".pdf")
    page = Canvas(str(pdf), pagesize=(612, 792), invariant=True)
    transcript = []

    def line(x, y, words, size=12, font="Times-Roman"):
        page.setFont(font, size)
        page.drawString(x, y, words)
        transcript.append(words)

    if name in ("body", "ambiguous-body"):
        line(67, 670, "Chapter One", 20, "Times-Bold")
        for y, words, number in (
            (552, "They discussed the early reports with the minister.", "2"),
            (490, "Others preferred the older account and left.", "3"),
        ):
            text = page.beginText(66, y)
            text.setFont("Times-Roman", 13)
            text.textOut(words)
            text.setRise(4)
            text.setFont("Times-Roman", 7.5)
            text.textOut(number)
            text.setRise(0)
            text.setFont("Times-Roman", 13)
            text.textOut(" The discussion continued.")
            page.drawText(text)
            transcript.append(words + number + " The discussion continued.")
            line(66, y - 19, "The historians agreed about the date of the event.", 13)
        if name == "ambiguous-body":
            line(66, 170, "2. A separate entry about salt duties.", 9)
            line(66, 142, "3. A separate entry about warehouse rent.", 9)
    elif name == "notes":
        line(67, 666, "Endnotes", 20, "Times-Bold")
        line(67, 597, "Notes to Chapter One", 15, "Times-Bold")
        line(83, 553, "1. First note. See the archive report.")
        line(83, 527, "2. The letter was printed in a local newspaper.")
        line(83, 501, "3. These dates appeared in a separate publication.")
    else:
        line(66, 552, "The next morning brought a strong wind from the west.", 13)
    page.showPage()
    page.save()
    (folder / (name + ".txt")).write_text("\n".join(transcript) + "\n", encoding="utf-8")
    subprocess.run(["pdftoppm", "-r", "300", "-gray", "-png", "-singlefile", str(pdf),
                    str(folder / name)], check=True)


if __name__ == "__main__":
    destination = Path(sys.argv[1])
    destination.mkdir()
    for scan in ("body", "ambiguous-body", "continuation", "notes"):
        draw_scan(destination, scan)
