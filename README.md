# RMLab Wiederherstellung

Ein kleines Windows-Programm, mit dem man **Dateien aus einer verschlüsselten Offsite-Sicherung zurückholt** (Fotos, Dokumente, was gesichert wurde). Ohne Kommandozeile, ohne Computerkenntnisse, von jedem Windows-Laptop und aus jedem WLAN.

![Ablauf in vier Schritten](docs/img/ablauf.png)

## So geht es

1. **[Neueste Version herunterladen](../../releases/latest)** (Datei `RMLab-Wiederherstellung.zip`).
2. ZIP-Datei rechtsklicken, *Eigenschaften*, falls vorhanden **Zulassen** anhaken, dann *Alle extrahieren*.
3. `Start.cmd` doppelklicken. (Warnt Windows: *Weitere Informationen*, dann *Trotzdem ausführen*.)
4. Die drei Angaben vom Notfallblatt eintippen, Ordner oder Dateien auswählen, Zielordner wählen, starten.

![Die Fenster des Programms](docs/img/fenster.png)

Klappt die Verbindung nicht, hilft meist der **Hotspot des Handys**: Manche öffentlichen WLANs sperren den benötigten Port.

## Was es tut und was nicht

- Es **liest** die Sicherung nur. Auf dem Server wird nichts verändert oder gelöscht.
- Es **speichert keine Zugangsdaten**. Alles bleibt im Arbeitsspeicher.
- Die Daten sind mit [restic](https://restic.net) verschlüsselt. Ohne die Passphrase kann sie niemand lesen, auch nicht der Speicheranbieter.
- Verbunden wird mit [rclone](https://rclone.org), per WebDAV (HTTPS) oder SFTP. SFTP prüft den festen Schlüssel des Servers, damit niemand im fremden WLAN das Passwort abfangen kann.
- Ein Protokoll **ohne Passwörter** liegt im Windows-Ordner für temporäre Dateien (Pfad steht unter *Hilfe*).

## Inhalt

| Datei | Zweck |
|---|---|
| `Start.cmd` | Starter (Doppelklick) |
| `RMLab-Wiederherstellung.ps1` | Die Oberfläche (PowerShell 5.1, Windows Forms) |
| `bin\restic.exe`, `bin\rclone.exe` | Unveränderte Programme von den offiziellen Seiten, im ZIP mit geprüfter Prüfsumme |
| `einstellungen.json` | Welche Sicherungen es gibt (Liste `sicherungen`), Hilfe-Kontakt (keine Geheimnisse) |
| `hetzner-hostkeys.txt` | Öffentliche Server-Schlüssel (für SFTP) |
| `docs/Notfallblatt.pdf` | Druckvorlage mit Feldern zum Eintragen von Hand |

Dieses Repository enthält **keine Zugangsdaten**, keine Passwörter und keine Adressen privater Geräte. Einrichtung, Release und Testplan: [docs/EINRICHTUNG.md](docs/EINRICHTUNG.md).

## English (short)

A small Windows wizard (PowerShell + Windows Forms, German UI) that restores files (photos, documents, whatever was backed up) from an encrypted off-site [restic](https://restic.net) repository on a Hetzner Storage Box, meant for a non-technical person in an emergency. Download the ZIP from *Releases*, unblock and extract it, double-click `Start.cmd`, enter the three values from the printed sheet (Storage Box user, password, repository passphrase), tick folders or files, choose a target folder. Several backups can be offered in a drop-down (list `sicherungen` in `einstellungen.json`). Read-only, nothing stored. restic (BSD-2-Clause) and [rclone](https://rclone.org) (MIT) are bundled unmodified in the release ZIP.
