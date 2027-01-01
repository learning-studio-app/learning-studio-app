#!/usr/bin/env python3
"""Writes the small PDFs the paper tests read (needs reportlab and pypdf).

    python3 tool/make_test_pdfs.py

The text is made up for these tests; no published paper is copied.
"""
import io
from pathlib import Path

from pypdf import PdfReader, PdfWriter
from reportlab.lib.pagesizes import A4
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas

OUT = Path(__file__).resolve().parent.parent / "test" / "fixtures" / "papers"
WIDTH, HEIGHT = A4
LEFT, RIGHT, TOP, LEADING = 56, 310, HEIGHT - 110, 14


def column(page, x, y, lines):
    page.setFont("Times-Roman", 10)
    for line in lines:
        page.drawString(x, y, line)
        y -= LEADING
    return y


def heading(page, x, y, text, key):
    page.setFont("Times-Bold", 12)
    page.drawString(x, y, text)
    page.bookmarkPage(key, fit="XYZ", left=0, top=y + 20)
    page.addOutlineEntry(text, key, level=0)


def two_column():
    page = canvas.Canvas(str(OUT / "two_column.pdf"), pagesize=A4, invariant=1)
    page.setTitle("Sorting Marbles by Weight")
    page.setFont("Times-Bold", 16)
    page.drawCentredString(WIDTH / 2, HEIGHT - 70, "Sorting Marbles by Weight")
    heading(page, LEFT, TOP, "1 Introduction", "intro")
    column(page, LEFT, TOP - 20, [
        "A marble sorter weighs each marble and",
        "drops it into one of four trays. The tray is",
        "chosen by a fixed table, so the same mar-",
        "ble always lands in the same place.",
        "",
        "We measure how often two marbles of",
        "equal weight are separated by noise.",
    ])
    column(page, RIGHT, TOP - 20, [
        "The second column starts here and must",
        "be read after the whole first column.",
    ])
    page.setFont("Times-Roman", 10)
    page.drawString(RIGHT, TOP - 70, "See the results on page 3.")
    page.linkAbsolute("", "results", (RIGHT, TOP - 74, RIGHT + 130, TOP - 60))
    page.drawString(RIGHT, TOP - 100, "Project page: example.org")
    page.linkURL("https://example.org/marbles", (RIGHT, TOP - 104, RIGHT + 130, TOP - 90))
    page.showPage()

    heading(page, LEFT, TOP, "2 Method", "method")
    column(page, LEFT, TOP - 20, [f"Line {n} of the method section." for n in range(1, 41)])
    column(page, RIGHT, TOP - 20, ["Each tray holds forty marbles."] * 5)
    page.showPage()

    heading(page, LEFT, TOP, "3 Results", "results")
    column(page, LEFT, TOP - 20, [
        "The sorter agreed with a hand count in",
        "every trial. A marble was never lost.",
    ])
    page.showPage()
    page.save()


def image_only():
    from PIL import Image, ImageDraw

    scan = Image.new("L", (300, 420), 255)
    pen = ImageDraw.Draw(scan)
    for y in range(40, 380, 18):
        pen.rectangle((30, y, 270, y + 6), fill=90)
    page = canvas.Canvas(str(OUT / "image_only.pdf"), pagesize=A4, invariant=1)
    for _ in range(2):
        page.drawImage(ImageReader(scan), 0, 0, WIDTH, HEIGHT)
        page.showPage()
    page.save()


def locked():
    data = io.BytesIO()
    page = canvas.Canvas(data, pagesize=A4, invariant=1)
    page.drawString(72, 700, "Only with the password.")
    page.save()
    writer = PdfWriter()
    writer.append(PdfReader(data))
    writer.encrypt("open sesame", algorithm="RC4-128")
    with open(OUT / "locked.pdf", "wb") as out:
        writer.write(out)


OUT.mkdir(parents=True, exist_ok=True)
two_column()
image_only()
locked()
