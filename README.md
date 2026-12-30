# sign

Signiert IPA-Dateien mit den eigenen Zertifikaten und installiert sie direkt auf verbundene Geräte oder per QR-Code.

```
sign              Menü öffnen
sign <datei.ipa>  direkt zu den Signier-Optionen
./install.sh      Abhängigkeiten installieren, `sign` in ~/.local/bin verlinken
```

## Make-Befehle

`make` zeigt alle Befehle.

| Befehl | Wirkung |
|---|---|
| `make install` | Abhängigkeiten installieren, `sign` verlinken |
| `make run` | Menü öffnen, mit `IPA=pfad/app.ipa` direkt signieren |
| `make test` | Tests des Python-Teils |
| `make test-sync` | Tests des Abgleichs, mit dem Worker auf diesem Mac (braucht Node.js) |
| `make mac` | iPhone-App und Mac-App bauen, Mac-App installieren und öffnen |
| `make mac-dev` | Debug-Version mit dem Python-Teil aus dem Projektordner starten, ohne sie zu installieren |
| `make mac-open`, `mac-stop`, `mac-restart` | Mac-App öffnen, beenden, neu starten |
| `make mac-xcode` | Projekt in Xcode öffnen |
| `make ios` | iPhone-App als unsignierte IPA bauen (`ios/build/Sign.ipa`) |
| `make ios-xcode` | iPhone-Projekt in Xcode öffnen |

## Mac-App

`make mac` baut die native App (SwiftUI, macOS 26+) und installiert sie als `/Applications/Sign.app`. Sie ist eine Oberfläche für denselben Kern: `signcli/bridge.py` läuft als Hintergrundprozess.

Die App enthält alles, was sie braucht (`mac/bundle.sh`): `signcli/`, den Befehl `sign`, `zsign`, `cloudflared`, OpenSSL und die aktuelle iPhone-App als `Sign.ipa`. Vom Mac kommen nur Python 3 (Command Line Tools) und optional Xcode für die direkte Installation. Homebrew ist nur zum Bauen nötig.

Beim ersten Start führt ein Assistent durch Werkzeuge, Speicherort, Zertifikat, Terminal-Befehl und IPA-Zuordnung. Er liegt danach im Menü unter **Sign → Setup Assistant…** und erscheint von selbst, wenn Python oder der gewählte Ordner fehlt.

Der Speicherort ist `~/Library/Application Support/Sign` oder ein eigener Ordner, zum Beispiel dieser Projektordner. Der Pfad steht in `~/Library/Application Support/Sign/location`, der von der App installierte Befehl `sign` nutzt denselben Ordner.

Der Finder zeigt IPA-Dateien als normales Dokument mit dem Icon der enthaltenen App. Das macht die Quick-Look-Erweiterung in `mac/Thumbnail/`, sie wird mit der App installiert. Die iPhone-App benutzt denselben Code für die Dateien-App. Liegt eine Datei nur in iCloud, bleibt das Sign-Icon auf dem Dokument.

Die Startseite ist die **Bibliothek**, wie in der iPhone-App: **Imported** zeigt die Apps, die noch signiert werden, **Signed** die fertigen. Ein Klick auf eine importierte App öffnet die Signier-Optionen, ein Klick auf eine signierte ihre Infos. Mit **Select** lassen sich mehrere Apps auf einmal löschen oder mit den Optionen aus den Einstellungen signieren.

Geöffnete IPAs werden in die Bibliothek kopiert (`downloads/`), das Original bleibt, wo es ist. Eine einzelne IPA öffnet sich danach direkt zum Signieren, mehrere landen nur in der Liste. **Download from Link…** lädt eine IPA von einer HTTPS-Adresse.

Nach dem Signieren steht **This Mac** als erstes in der Geräteliste (nur Apple Silicon). Installieren geht, wenn die UDID des Macs im Profil ist. Das übernimmt das Installationsprogramm von macOS, Xcode ist dafür nicht nötig.

IPAs, Zertifikate und Tweaks lassen sich überall ins Fenster ziehen. Kürzel: ⌘O öffnen, ⌘↩ signieren, ⌘1–4 Bereiche, ⌘R neu laden.

### Signier-Optionen

Die Mac-App hat dieselben erweiterten Optionen wie die iPhone-App:

| Ort | Inhalt |
|---|---|
| **All Options…** beim Signieren | Hell/Dunkel, Liquid Glass, App-Funktionen, URL-Schemas und Profil entfernen, Ladepfad und Ordner für Tweaks, Tweaks auch in Erweiterungen, ElleKit statt Substrate, Signaturart, Entitlements, importierte App danach in den Papierkorb |
| **Contents…** beim Signieren | Dylibs, Frameworks und Erweiterungen einzeln entfernen |
| Klick auf das Icon | eigenes Bild, oder eines der anderen Icons aus der App |
| **Sign → Settings…** (⌘,) | Standardwerte für alle Apps, Präfix und Suffix, Ersatz für Namen und Bundle-IDs, PPQ-Schutz |

IPAs ohne Zertifikat (ad hoc oder nur geändert) bekommen einen eigenen Dateinamen und lassen sich nicht direkt installieren. Ohne Provisioning-Profil geht die Installation nur auf Geräten, die das Profil schon haben. „Force Localize“ gibt es nicht als Schalter: Ein geänderter Name gilt auf dem Mac immer für alle Sprachen. Der Befehl `sign` im Terminal kennt die neuen Optionen und die Einstellungen nicht.

Wird das Fenster geschlossen, bleibt Sign in der Menüleiste und verschwindet aus dem Dock. Das Menü öffnet das Fenster wieder oder beendet die App, ebenso beendet sie ⌘Q.

Der **Store** zeigt Apps aus AltStore-Quellen, wie in der iPhone-App und mit denselben drei Quellen zu Beginn. Geladene Apps landen in `downloads/` und öffnen sich direkt zum Signieren. Ist die neueste Version schon geladen, steht dort **Sign** statt **Get** (gemerkt in `downloads/.store.json`). Die Apps aller Quellen bleiben gespeichert und sind sofort da. Beide Apps fragen die Quellen alle 30 Minuten im Hintergrund ab, oder wenn man die Liste nach unten zieht, und ändern nur, was sich unterscheidet. Die Seite einer App ergänzt, was die Quelle nicht angibt, aus dem App Store: Screenshots, Beschreibung, Bewertung, Alter und Sprachen. Dafür fragt Sign bei Apple nach der Bundle-ID. Ist sie dort unbekannt, sucht es den Namen und nimmt den Treffer nur, wenn auch der Entwickler passt.

**Pair iPhone…** koppelt ein iPhone per QR-Code. Danach haben beide dieselben Zertifikate und Store-Quellen, auch in verschiedenen Netzen. Die Daten liegen verschlüsselt im eigenen Cloudflare-Konto, die Anmeldung ist nur einmal nötig. Wie das funktioniert und was noch nicht geprüft ist, steht in [`docs/pairing.md`](docs/pairing.md).

Die Seitenleiste zeigt Geräte im Netzwerk mit einem grauen Netzwerk-Symbol und gekoppelte Geräte mit einem grünen Punkt. Ein Klick auf ein Gerät öffnet seine Seite:

- **Nicht gekoppelt:** koppeln oder die iPhone-App darauf installieren.
- **Gekoppelt:** alle Apps, die nicht aus dem App Store kommen, Updates zuerst. Ganz oben steht Sign selbst, wenn dieser Mac eine neuere iPhone-App mitbringt als die installierte. **Update** lädt die neue Version, signiert sie mit denselben Optionen wie beim letzten Mal und installiert sie. Weiß dieser Mac nicht, wie die App signiert wurde, fehlt ein Tweak oder passt kein Zertifikat desselben Teams, öffnen sich stattdessen die Signier-Optionen. Die Quelle für Updates steht im Kontextmenü.

Verbindet man ein gekoppeltes iPhone einmal per Kabel, bekommt Sign darauf eine Kopplungsdatei und kann Apps dann [ohne Nachfrage installieren](docs/pairing.md#ohne-nachfrage-installieren).

Die App-Liste braucht Xcode und ein erreichbares Gerät. Wie sie auf das iPhone kommt, steht in [`docs/pairing.md`](docs/pairing.md#installierte-apps).

Änderungen an `signcli/` oder `mac/` brauchen `make mac`. `make mac-dev` nutzt den Python-Teil direkt aus dem Projektordner, dort reicht ein Neustart.

## iPhone-App

`ios/` enthält die Begleit-App für iPhone und iPad (SwiftUI, iOS 16+, Bundle-ID `local.sign.ios`, URL-Schema `sign://`). Sie basiert auf [Ksign](https://github.com/Nyasami/Ksign) und steht unter der GPLv3, Herkunft und Änderungen stehen in [`ios/README.md`](ios/README.md). Die Mac-App bringt sie mit und kann sie installieren. `sync/` enthält den Code, den beide Apps für Kopplung und Abgleich teilen.

```
make ios
make run IPA=ios/build/Sign.ipa
```

## Ordner

| Ort | Inhalt |
|---|---|
| `certs/` und alle anderen Unterordner | `.p12` + `.mobileprovision`, beliebig verschachtelt. Paare werden über den Zertifikat-Fingerabdruck erkannt. |
| `tweaks/` | `.dylib`, `.deb`, `.framework`, `.bundle` |
| `signed/` | fertige IPAs. Gleicher Name und gleiche Version überschreibt die alte Datei. |
| `downloads/` | in der Mac-App importierte oder im Store geladene IPAs |
| `sources.json` | Quellen des Stores |

Das `.p12`-Passwort wird aus einer `.txt` im selben Ordner gelesen (`password: …`) oder einmal abgefragt und dann im macOS-Schlüsselbund gespeichert.

## Installation auf Geräte

- **Direkt:** über `xcrun devicectl` (USB oder WLAN, Gerät muss mit dem Mac gekoppelt sein).
- **QR-Code:** iOS verlangt HTTPS mit einem vertrauenswürdigen Zertifikat. Darum läuft die IPA über einen Cloudflare Quick Tunnel mit zufälliger Adresse. Er ist nur aktiv, solange der Installationsbildschirm offen ist. Wer den Link kennt, kann die IPA in dieser Zeit laden.
- Beide Wege gehen nur auf Geräten, deren UDID im Provisioning-Profil steht (außer bei Enterprise-Profilen).

## Tweaks

Tweaks landen in `Frameworks/` und werden als schwache Abhängigkeit geladen. Verweise auf Substrate/ElleKit, Orion und Cephei werden auf mitgelieferte Versionen umgebogen. Fehlt eine andere Abhängigkeit, warnt `sign` vor der Installation.

## Tests

```
make test
make test-sync
```
