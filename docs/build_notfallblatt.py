#!/usr/bin/env python3
"""Erzeugt das druckbare Notfallblatt (A4, 2 Seiten, Deutsch) mit Feldern zum HANDSCHRIFTLICHEN Ausfuellen.

Es werden bewusst KEINE Zugangsdaten eingetragen: Benutzername, Passwort und Passphrase schreibst du von Hand
auf das ausgedruckte Blatt (oder du druckst die Felder leer und traegst sie ein).

Aufruf:
  pip install reportlab qrcode   (qrcode ist optional; reportlab bringt auch einen eigenen QR-Code mit)
  python3 build_notfallblatt.py --out Notfallblatt.pdf [--url https://github.com/KONTO/REPO/releases/latest] [--name Vorname]
"""
import argparse
import os

from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.pdfgen import canvas
from reportlab.lib.utils import ImageReader
from reportlab.graphics.barcode import qr
from reportlab.graphics.shapes import Drawing
from reportlab.graphics import renderPDF

BLUE = (0 / 255, 102 / 255, 180 / 255)
GREY = (0.35, 0.35, 0.35)
W, H = A4
M = 18 * mm


def wrap(c, text, font, size, width):
    words = text.split()
    lines, cur = [], ""
    for w in words:
        t = (cur + " " + w).strip()
        if c.stringWidth(t, font, size) <= width:
            cur = t
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines


def para(c, x, y, text, font="Helvetica", size=11, width=None, leading=None, color=(0, 0, 0)):
    width = width or (W - 2 * M)
    leading = leading or size * 1.4
    c.setFont(font, size)
    c.setFillColorRGB(*color)
    for line in wrap(c, text, font, size, width):
        c.drawString(x, y, line)
        y -= leading
    c.setFillColorRGB(0, 0, 0)
    return y


def header(c, title, sub=None):
    c.setFillColorRGB(*BLUE)
    c.rect(0, H - 28 * mm, W, 28 * mm, stroke=0, fill=1)
    c.setFillColorRGB(1, 1, 1)
    c.setFont("Helvetica-Bold", 22)
    c.drawString(M, H - 14 * mm, title)
    if sub:
        c.setFont("Helvetica", 11)
        c.drawString(M, H - 22 * mm, sub)
    c.setFillColorRGB(0, 0, 0)


def field(c, x, y, label, width, height=11 * mm):
    c.setFont("Helvetica-Bold", 11)
    c.drawString(x, y + height + 2 * mm, label)
    c.setStrokeColorRGB(0.2, 0.2, 0.2)
    c.setLineWidth(1)
    c.rect(x, y, width, height, stroke=1, fill=0)


def footer(c, n):
    c.setFont("Helvetica", 8.5)
    c.setFillColorRGB(*GREY)
    c.drawString(M, 10 * mm, "Dieses Blatt enthaelt Zugangsdaten. Bitte verschlossen aufbewahren, nicht fotografieren, nicht weitergeben.".replace("enthaelt", "enthält"))
    c.drawRightString(W - M, 10 * mm, f"Seite {n} von 2")
    c.setFillColorRGB(0, 0, 0)


IMG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "img")


def image(c, name, x, y_top, width):
    """Bild (PNG) mit gegebener Breite, oberer Rand bei y_top. Gibt die untere Kante zurueck."""
    ir = ImageReader(os.path.join(IMG, name))
    iw, ih = ir.getSize()
    h = width * ih / iw
    c.drawImage(ir, x, y_top - h, width=width, height=h, mask="auto")
    return y_top - h


def heading(c, y, text):
    c.setFont("Helvetica-Bold", 12)
    c.setFillColorRGB(*BLUE)
    c.drawString(M, y, text)
    c.setFillColorRGB(0, 0, 0)


def page1(c, url, name, hinweis=""):
    header(c, "Notfallblatt: Unsere Daten", "So bekommst du unsere Dateien zurück, auch ohne Computerkenntnisse")
    bw = W - 2 * M
    y = H - 40 * mm
    c.setFont("Helvetica-Bold", 12)
    c.drawString(M, y, f"Liebe {name}," if name else "Liebe/r ______________________,")
    y -= 6.5 * mm
    y = para(c, M, y,
             "unsere wichtigen Dateien (Fotos, Dokumente, …) sind verschlüsselt außerhalb des Hauses gesichert. Mit diesem Blatt und "
             "einem Windows-Laptop mit Internet holst du sie zurück. Es kann nichts kaputtgehen: Die Sicherung wird nur gelesen.", size=11)
    y -= 3 * mm
    y = image(c, "ablauf.png", M, y, bw) - 7 * mm

    heading(c, y, "Deine drei Angaben (von Hand eintragen)")
    y -= 21 * mm
    field(c, M, y, "1. Benutzername der Storage Box (beginnt mit u)", bw)
    y -= 25 * mm
    field(c, M, y, "2. Passwort der Storage Box", bw)
    y -= 25 * mm
    field(c, M, y, "3. Passphrase der Sicherung (alle Wörter, genau so, mit den Trennzeichen)", bw, 14 * mm)
    y -= 20 * mm

    heading(c, y, "Hier lädst du das Programm herunter")
    y -= 6 * mm
    if url:
        y2 = para(c, M, y, url, font="Helvetica-Bold", size=11, width=bw - 36 * mm)
        d = Drawing(28 * mm, 28 * mm)
        w = qr.QrCodeWidget(url)
        b = w.getBounds()
        d.add(w)
        d.scale(28 * mm / (b[2] - b[0]), 28 * mm / (b[3] - b[1]))
        renderPDF.draw(Drawing(28 * mm, 28 * mm, d), c, W - M - 28 * mm, y - 22 * mm)
        para(c, M, y2 - 1 * mm, "Dort „Releases“ anklicken und die Datei „RMLab-Wiederherstellung.zip“ laden. Oder den QR-Code mit dem Handy scannen.",
             size=10, width=bw - 36 * mm, color=GREY)
    else:
        c.setStrokeColorRGB(0.2, 0.2, 0.2)
        c.rect(M, y - 11 * mm, bw, 10 * mm, stroke=1, fill=0)
        para(c, M, y - 16 * mm, "Link von Hand eintragen. Dort „Releases“ anklicken, Datei „RMLab-Wiederherstellung.zip“ laden.", size=10, color=GREY)
    y -= 38 * mm if url else 30 * mm
    heading(c, y, "Es gibt noch mehr")
    y -= 6 * mm
    y = para(c, M, y,
             "Im Programm gibt es oben die Auswahl „Was wiederherstellen?“. Dort liegt auch der Eintrag „Backup“: "
             "Im Ordner „backup“ liegen weitere wichtige Dateien, darunter Anleitungen für weitere Wiederherstellungen." +
             ((" " + hinweis) if hinweis else ""), size=10.5, width=bw)
    footer(c, 1)


def step(c, x, y, n, title, text, width):
    c.setFillColorRGB(*BLUE)
    c.circle(x + 3.5 * mm, y + 1.2 * mm, 3.4 * mm, stroke=0, fill=1)
    c.setFillColorRGB(1, 1, 1)
    c.setFont("Helvetica-Bold", 10.5)
    c.drawCentredString(x + 3.5 * mm, y - 0.5 * mm, str(n))
    c.setFillColorRGB(0, 0, 0)
    c.setFont("Helvetica-Bold", 10.5)
    c.drawString(x + 10 * mm, y, title)
    return para(c, x + 10 * mm, y - 4.8 * mm, text, size=9.5, width=width - 10 * mm, leading=12.5)


def page2(c):
    header(c, "So geht es, Schritt für Schritt")
    bw = W - 2 * M
    y = H - 36 * mm
    y = image(c, "fenster.png", M, y, bw) - 5 * mm
    steps = [
        ("Entpacken", "ZIP-Datei rechtsklicken, „Eigenschaften“, falls da ein Haken „Zulassen“ ist: setzen, „OK“. Dann rechtsklicken und „Alle extrahieren“."),
        ("Starten", "Im Ordner „Start.cmd“ doppelklicken. Warnt Windows: „Weitere Informationen“, dann „Trotzdem ausführen“. Das Programm ist sicher."),
        ("Anmelden", "Die drei Angaben von Seite 1 eintippen (mit „Eingaben anzeigen“ siehst du, was du getippt hast). Gibt es eine Auswahl „Was wiederherstellen?“, wähle die passende. Dann „Verbindung testen“."),
        ("Auswählen", "Haken bei „Alles“ oder nur bei einzelnen Ordnern oder Dateien. Mit dem Pfeil öffnest du Ordner. Dann „Weiter“."),
        ("Zielordner und Starten", "Einen leeren Ordner auf dem Laptop oder einer externen Festplatte wählen, „Starten“. Laptop am Strom lassen, Fenster offen lassen, bis „Fertig!“ erscheint."),
    ]
    for i, (t, x) in enumerate(steps, 1):
        y = step(c, M, y, i, t, x, bw) - 3.5 * mm

    y -= 2 * mm
    heading(c, y, "Wenn etwas nicht klappt")
    y -= 6 * mm
    rows = [
        ("Benutzername oder Passwort falsch", "Noch einmal genau abschreiben (Groß- und Kleinschreibung)."),
        ("Passphrase stimmt nicht", "Alle Wörter genau wie auf Seite 1, mit den Trennzeichen."),
        ("Keine Verbindung", "Hotspot am Handy einschalten, Laptop damit verbinden, noch einmal versuchen."),
        ("Windows blockiert eine Datei", "ZIP rechtsklicken, „Eigenschaften“, „Zulassen“, neu entpacken."),
    ]
    for a, b in rows:
        c.setFont("Helvetica-Bold", 9.5)
        c.drawString(M, y, a)
        y = para(c, M + 62 * mm, y, b, size=9.5, width=bw - 62 * mm, leading=12) - 1.5 * mm

    y -= 3 * mm
    heading(c, y, "Hier bekommst du Hilfe")
    y -= 17 * mm
    field(c, M, y, "Name und Telefon", bw / 2 - 3 * mm, 9 * mm)
    field(c, M + bw / 2 + 3 * mm, y, "Name und Telefon", bw / 2 - 3 * mm, 9 * mm)
    footer(c, 2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="Notfallblatt.pdf")
    ap.add_argument("--url", default="")
    ap.add_argument("--name", default="")
    ap.add_argument("--hinweis", default="", help="Zusatztext fuer Seite 1 (nur fuer den privaten Ausdruck, nicht ins oeffentliche Repo)")
    a = ap.parse_args()
    c = canvas.Canvas(a.out, pagesize=A4)
    c.setTitle("Notfallblatt: Unsere Daten")
    page1(c, a.url, a.name, a.hinweis)
    c.showPage()
    page2(c)
    c.showPage()
    c.save()
    print("geschrieben:", a.out)


if __name__ == "__main__":
    main()
