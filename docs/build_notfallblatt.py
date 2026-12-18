#!/usr/bin/env python3
"""Erzeugt das druckbare Notfallblatt (A4, 2 Seiten, Deutsch) mit Feldern zum HANDSCHRIFTLICHEN Ausfuellen.

Es werden bewusst KEINE Zugangsdaten eingetragen: Benutzername, Passwort und Passphrase schreibst du von Hand
auf das ausgedruckte Blatt (oder du druckst die Felder leer und traegst sie ein).

Aufruf:
  pip install reportlab qrcode   (qrcode ist optional; reportlab bringt auch einen eigenen QR-Code mit)
  python3 build_notfallblatt.py --out Notfallblatt.pdf [--url https://github.com/KONTO/rmlab-restore/releases/latest] [--name Vorname]
"""
import argparse

from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.pdfgen import canvas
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


def page1(c, url, name):
    header(c, "Notfallblatt: Unsere Fotos", "So bekommst du die Fotos zurück, auch ohne Computerkenntnisse")
    y = H - 40 * mm
    greet = f"Liebe {name}," if name else "Liebe/r ______________________,"
    c.setFont("Helvetica-Bold", 12)
    c.drawString(M, y, greet)
    y -= 7 * mm
    y = para(c, M, y,
             "wenn du dieses Blatt liest, brauchst du Zugriff auf unsere Fotos. Sie sind verschlüsselt außerhalb unseres Hauses "
             "gesichert, und du kannst sie mit diesem Blatt und einem Windows-Laptop zurückholen. "
             "Du musst nichts reparieren und es kann nichts kaputtgehen: Die Sicherung wird nur gelesen.", size=11)
    y -= 4 * mm

    c.setFont("Helvetica-Bold", 12)
    c.setFillColorRGB(*BLUE)
    c.drawString(M, y, "Das brauchst du")
    c.setFillColorRGB(0, 0, 0)
    y -= 6 * mm
    for t in ["Einen Windows-Laptop (Windows 10 oder 11), am besten am Strom angeschlossen",
              "Internet: ein beliebiges WLAN. Klappt es nicht, den Hotspot deines Handys nehmen",
              "Genug freien Speicher oder eine externe Festplatte (die Fotos sind ca. ______ GB groß)",
              "Etwas Zeit: Das Zurückholen kann je nach Menge mehrere Stunden dauern"]:
        c.rect(M, y - 0.5 * mm, 3.5 * mm, 3.5 * mm, stroke=1, fill=0)
        y = para(c, M + 6 * mm, y, t, size=11, width=W - 2 * M - 8 * mm)
    y -= 5 * mm

    c.setFont("Helvetica-Bold", 12)
    c.setFillColorRGB(*BLUE)
    c.drawString(M, y, "Deine drei Angaben (bitte von Hand eintragen)")
    c.setFillColorRGB(0, 0, 0)
    y -= 5 * mm
    bw = W - 2 * M
    y -= 14 * mm
    field(c, M, y, "1. Benutzername der Storage Box (beginnt mit u)", bw)
    y -= 23 * mm
    field(c, M, y, "2. Passwort der Storage Box", bw)
    y -= 23 * mm
    field(c, M, y, "3. Passphrase der Sicherung (alle Wörter, genau so schreiben)", bw, 16 * mm)
    y -= 14 * mm

    c.setFont("Helvetica-Bold", 12)
    c.setFillColorRGB(*BLUE)
    c.drawString(M, y, "Hier lädst du das Programm herunter")
    c.setFillColorRGB(0, 0, 0)
    y -= 6 * mm
    if url:
        y = para(c, M, y, url, font="Helvetica-Bold", size=11, width=W - 2 * M - 40 * mm)
        d = Drawing(30 * mm, 30 * mm)
        w = qr.QrCodeWidget(url)
        b = w.getBounds()
        d.add(w)
        d.scale(30 * mm / (b[2] - b[0]), 30 * mm / (b[3] - b[1]))
        renderPDF.draw(Drawing(30 * mm, 30 * mm, d), c, W - M - 30 * mm, y - 24 * mm)
        y = para(c, M, y - 2 * mm, "Auf der Seite: rechts auf „Releases“ klicken, dann die ZIP-Datei „RMLab-Wiederherstellung.zip“ herunterladen. "
                 "Oder den QR-Code mit dem Handy scannen und den Link an den Laptop schicken.", size=10, width=W - 2 * M - 40 * mm, color=GREY)
    else:
        c.setStrokeColorRGB(0.2, 0.2, 0.2)
        c.rect(M, y - 12 * mm, bw, 11 * mm, stroke=1, fill=0)
        y -= 16 * mm
        y = para(c, M, y, "Link von Hand eintragen. Dort: „Releases“, dann die ZIP-Datei „RMLab-Wiederherstellung.zip“ herunterladen.", size=10, color=GREY)
    footer(c, 1)


def step(c, x, y, n, title, text, width):
    c.setFillColorRGB(*BLUE)
    c.circle(x + 3.5 * mm, y + 1.2 * mm, 3.6 * mm, stroke=0, fill=1)
    c.setFillColorRGB(1, 1, 1)
    c.setFont("Helvetica-Bold", 11)
    c.drawCentredString(x + 3.5 * mm, y - 0.6 * mm, str(n))
    c.setFillColorRGB(0, 0, 0)
    c.setFont("Helvetica-Bold", 11)
    c.drawString(x + 10 * mm, y, title)
    return para(c, x + 10 * mm, y - 5 * mm, text, size=10, width=width - 10 * mm, leading=13.5)


def page2(c):
    header(c, "So geht es, Schritt für Schritt")
    y = H - 38 * mm
    bw = W - 2 * M
    steps = [
        ("Programm herunterladen und entpacken",
         "ZIP-Datei herunterladen (siehe Seite 1). Dann: Rechtsklick auf die ZIP-Datei, „Eigenschaften“, unten ein Häkchen bei „Zulassen“ setzen (falls es "
         "da ist), „OK“. Danach Rechtsklick auf die ZIP-Datei und „Alle extrahieren“ wählen."),
        ("Programm starten",
         "Im entpackten Ordner die Datei „Start.cmd“ doppelklicken. Meldet Windows „Der Computer wurde durch Windows geschützt“, dann auf „Weitere "
         "Informationen“ und „Trotzdem ausführen“ klicken. Das Programm ist sicher."),
        ("Anmelden",
         "Die drei Angaben von Seite 1 eintippen. Mit „Eingaben anzeigen“ siehst du, was du getippt hast. Dann auf „Verbindung testen“."),
        ("Auswählen, was zurückkommen soll",
         "Haken setzen bei „Alle Fotos“ oder nur bei einzelnen Ordnern oder Fotos. Mit dem kleinen Pfeil öffnest du Ordner. Dann „Weiter“."),
        ("Zielordner wählen",
         "Mit „Ordner wählen“ einen neuen, leeren Ordner auf dem Laptop oder einer externen Festplatte aussuchen, dann „Starten“."),
        ("Warten",
         "Der Balken zeigt den Fortschritt. Das Fenster offen lassen, den Laptop nicht zuklappen und am Strom lassen. Am Ende erscheint „Fertig!“ "
         "und du kannst den Zielordner direkt öffnen."),
    ]
    for i, (t, x) in enumerate(steps, 1):
        y = step(c, M, y, i, t, x, bw) - 5 * mm

    y -= 1 * mm
    c.setFont("Helvetica-Bold", 12)
    c.setFillColorRGB(*BLUE)
    c.drawString(M, y, "Wenn etwas nicht klappt")
    c.setFillColorRGB(0, 0, 0)
    y -= 6 * mm
    rows = [
        ("„Benutzername/Passwort falsch“", "Noch einmal genau abschreiben (Groß- und Kleinschreibung)."),
        ("„Passphrase stimmt nicht“", "Alle Wörter genau so, wie sie auf Seite 1 stehen."),
        ("„Keine Verbindung“", "Handy-Hotspot einschalten und den Laptop damit verbinden, dann noch einmal."),
        ("Windows blockiert eine Datei", "Rechtsklick auf die ZIP-Datei, Eigenschaften, „Zulassen“, neu entpacken."),
        ("Es dauert sehr lange", "Das ist bei vielen Fotos normal. Nicht schließen, einfach warten."),
    ]
    for a, b in rows:
        c.setFont("Helvetica-Bold", 10)
        c.drawString(M, y, a)
        y = para(c, M + 62 * mm, y, b, size=10, width=bw - 62 * mm, leading=13)
        y -= 2.5 * mm

    y -= 4 * mm
    c.setFont("Helvetica-Bold", 12)
    c.setFillColorRGB(*BLUE)
    c.drawString(M, y, "Hier bekommst du Hilfe")
    c.setFillColorRGB(0, 0, 0)
    y -= 20 * mm
    field(c, M, y, "Name und Telefon", bw / 2 - 3 * mm, 9 * mm)
    field(c, M + bw / 2 + 3 * mm, y, "Name und Telefon", bw / 2 - 3 * mm, 9 * mm)
    footer(c, 2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="Notfallblatt.pdf")
    ap.add_argument("--url", default="")
    ap.add_argument("--name", default="")
    a = ap.parse_args()
    c = canvas.Canvas(a.out, pagesize=A4)
    c.setTitle("Notfallblatt: Unsere Fotos")
    page1(c, a.url, a.name)
    c.showPage()
    page2(c)
    c.showPage()
    c.save()
    print("geschrieben:", a.out)


if __name__ == "__main__":
    main()
