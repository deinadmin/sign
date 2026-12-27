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

In den Dateiköpfen stehen weiter Ksign und Feather, damit die Herkunft erkennbar bleibt.
