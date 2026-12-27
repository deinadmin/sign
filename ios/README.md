# Sign für iPhone und iPad

Eine veränderte Version von [Ksign](https://github.com/Nyasami/Ksign) von Nyasami, das auf [Feather](https://github.com/claration/Feather) von claration basiert. Lizenz: GPLv3 ([`LICENSE`](LICENSE)). Wer die App weitergibt, muss auch den Quellcode dieses Ordners unter der GPLv3 anbieten. `AltSourceKit`, `NimbleKit`, `IDeviceKit` und `Zsign` haben eigene Lizenzen in ihren Ordnern.

## Herkunft

Übernommen am 27.12.2026, ohne Git-Historie und Submodule:

| Ordner | Quelle | Commit |
|---|---|---|
| `Sign/`, `Sign.xcodeproj/`, `AltSourceKit/`, `NimbleKit/` | [Nyasami/Ksign](https://github.com/Nyasami/Ksign) (1.6.1) | `c14dedc0c9dadb669021cce83435b14f781b8412` |
| `IDeviceKit/` | [khcrysalis/IDeviceKit](https://github.com/khcrysalis/IDeviceKit) | `837cf1e14d4875771dd5ee1b754a4c86215c5db3` |
| `Zsign/` (ohne `build/` und `test/`) | [khcrysalis/Zsign-Package](https://github.com/khcrysalis/Zsign-Package) | `6ffe703df73ef9069adacdbb19d571f11a69a801` |

## Änderungen gegenüber Ksign

- Name, Bundle-ID (`local.sign.ios`), URL-Schema (`sign://`), Dateitypen, Einstellungs-Schlüssel und Datenbank heißen Sign. Version beginnt bei 1.0.
- App-Icon, Startbild und Akzentfarbe stammen aus der Mac-App. Kana-Bilder und die Auswahl anderer App-Icons sind entfernt.
- Spendenkarte, Telegram-, Discord- und GitHub-Links sowie die Versionshinweise von Ksign sind entfernt. Die Urheber stehen unter **Einstellungen → Über**.
- Die App-Quelle von Ksign ist nicht mehr voreingestellt.
- `.ksign`-Dateien werden nicht mehr erkannt. Ksign selbst zeigte dafür nur noch eine Fehlermeldung.

### Neue Oberfläche

Aufbau und Aussehen folgen der Mac-App. Die gemeinsamen Bausteine liegen in `Sign/Views/Design/`.

- Drei Bereiche: **Bibliothek**, **Store** (alle Quellen) und **Einstellungen**. In der Bibliothek wechselt ein Schalter aus Liquid Glass zwischen importierten und signierten Apps.
- Zertifikate, Tweaks, Downloads und Dateien stehen in den Einstellungen, die wie die Einstellungen-App von iOS aufgebaut sind. Auf dem iPad gibt es sie zusätzlich in der Seitenleiste, zusammen mit den Quellen.
- Signieren ist eine Seite in der Farbe des App-Icons: bearbeiten, signieren, installieren. Die Leiste mit Zertifikat und Knopf bleibt immer sichtbar.
- Beim Installieren erscheint nur die Frage von iOS, ohne Browser. Lässt iOS das mit dem verwendeten Zertifikat nicht zu, öffnet sich wie früher eine Safari-Seite.
- Mehrere Apps werden nacheinander signiert, mit einem Status pro App.
- Tweaks liegen in einer eigenen Bibliothek und lassen sich beim Signieren einschalten.
- Neue Texte gibt es auf Deutsch und Englisch. Andere Sprachen zeigen sie auf Englisch.

- Aktionen für einen Eintrag liegen im Kontextmenü (gedrückt halten), es gibt keine Knöpfe mit drei Punkten.
- Die Dateien-App und **Einstellungen → Dateien** zeigen IPA-Dateien als normales iOS-Dokument mit dem Icon der enthaltenen App. Das macht die Quick-Look-Erweiterung `Thumbnail`. Sie benutzt den Code der Mac-App in `../mac/Thumbnail/`, ihre `Info.plist` liegt in `Thumbnail/`. Wird Sign ohne App-Erweiterungen signiert, bleibt das Sign-Icon auf dem Dokument.
- Der Store merkt sich, welche Version einer App schon geladen ist, und zeigt dann **Signieren** statt **Laden**. Die Herkunft steht in `Imported.source`.
- Downloads aus dem Store zeigen ab iOS 26 auf dem Sperrbildschirm und in der Dynamic Island das Icon und den Namen der App. Das macht die Erweiterung `DownloadActivity`. Downloads über einen Link behalten die Anzeige von iOS mit Sign-Icon und Dateinamen. Diese erscheint mit dem Namen der App auch im Store, wenn Sign ohne App-Erweiterungen signiert wurde, Live-Aktivitäten aus sind oder **Im Hintergrund aktiv bleiben** ausgeschaltet ist.

### Kopplung mit dem Mac

- **Einstellungen → Abgleich** koppelt die App mit Sign auf dem Mac und hält Zertifikate und Quellen auf beiden gleich ([`docs/pairing.md`](../docs/pairing.md)). Dafür gibt es einen QR-Scanner (Kamera-Berechtigung) und den Link `sign://pair`.
- Der Mac teilt der App die UDID des Geräts mit. Damit wählt sie immer ein Zertifikat aus, das auf diesem Gerät funktioniert.
- Neu ist das Paket `../sync`, das auch die Mac-App benutzt. Ohne diesen Ordner und `../mac/Thumbnail` lässt sich die App nicht bauen, beide gehören also zum Quellcode, den man bei einer Weitergabe anbieten muss.
- **Alles zurücksetzen** löst zuerst die Kopplung, damit nichts auf dem Mac gelöscht wird.

### Behobene Fehler

- Die Einstellungen zeigten „Semi-lokal“, der Installationsserver benutzte aber „Voll lokal“.
- „Voll lokal“ benutzte den Platzhalter `*.backloop.dev` als Adresse. Die Installation klappt damit erst wieder, wenn backloop.dev das am 29.10.2026 abgelaufene Zertifikat erneuert.
- Beim Hinzufügen oder Löschen eines Zertifikats wechselte das ausgewählte.
- Beim Signieren mehrerer Apps schloss sich das Fenster nach der ersten.
- Fehler beim Installieren mehrerer Apps wurden nicht angezeigt.
- Profile für alle Geräte (`ProvisionsAllDevices`) wurden nicht als solche erkannt.
- `Zsign`: Die Prüfung auf widerrufene Zertifikate las einen nicht gesetzten Zeiger.

In den Dateiköpfen stehen weiter Ksign und Feather, damit die Herkunft erkennbar bleibt.
