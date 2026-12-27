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
| `make test` | alle Tests ausführen |
| `make mac` | Mac-App bauen, installieren und öffnen |
| `make mac-dev` | Debug-Version mit dem Python-Teil aus dem Projektordner starten, ohne sie zu installieren |
| `make mac-open`, `mac-stop`, `mac-restart` | Mac-App öffnen, beenden, neu starten |
| `make mac-xcode` | Projekt in Xcode öffnen |
| `make ios` | iPhone-App als unsignierte IPA bauen (`ios/build/Sign.ipa`) |
| `make ios-xcode` | iPhone-Projekt in Xcode öffnen |

## Mac-App

`make mac` baut die native App (SwiftUI, macOS 26+) und installiert sie als `/Applications/Sign.app`. Sie ist eine Oberfläche für denselben Kern: `signcli/bridge.py` läuft als Hintergrundprozess.

Die App enthält alles, was sie braucht (`mac/bundle.sh`): `signcli/`, den Befehl `sign`, `zsign`, `cloudflared` und OpenSSL. Vom Mac kommen nur Python 3 (Command Line Tools) und optional Xcode für die direkte Installation. Homebrew ist nur zum Bauen nötig.

Beim ersten Start führt ein Assistent durch Werkzeuge, Speicherort, Zertifikat, Terminal-Befehl und IPA-Zuordnung. Er liegt danach im Menü unter **Sign → Setup Assistant…** und erscheint von selbst, wenn Python oder der gewählte Ordner fehlt.

Der Speicherort ist `~/Library/Application Support/Sign` oder ein eigener Ordner, zum Beispiel dieser Projektordner. Der Pfad steht in `~/Library/Application Support/Sign/location`, der von der App installierte Befehl `sign` nutzt denselben Ordner.

Der Finder zeigt IPA-Dateien als normales Dokument mit dem Icon der enthaltenen App. Das macht die Quick-Look-Erweiterung in `mac/Thumbnail/`, sie wird mit der App installiert. Liegt eine Datei nur in iCloud, bleibt das Sign-Icon auf dem Dokument.

IPAs, Zertifikate und Tweaks lassen sich überall ins Fenster ziehen. Kürzel: ⌘O öffnen, ⌘↩ signieren, ⌘1–4 Bereiche, ⌘R neu laden.

Änderungen an `signcli/` oder `mac/` brauchen `make mac`. `make mac-dev` nutzt den Python-Teil direkt aus dem Projektordner, dort reicht ein Neustart.

## iPhone-App

`ios/` enthält die Begleit-App für iPhone und iPad (SwiftUI, iOS 16+, Bundle-ID `local.sign.ios`, URL-Schema `sign://`). Sie basiert auf [Ksign](https://github.com/Nyasami/Ksign) und steht unter der GPLv3, Herkunft und Änderungen stehen in [`ios/README.md`](ios/README.md). Mit der Mac-App ist sie noch nicht verbunden.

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
```
