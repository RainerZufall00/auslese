# App-Store-Release von Auslese

Alles für den Eintrag in App Store Connect. Die Texte liegen im Layout von `fastlane deliver` und lassen sich so auch automatisch hochladen. Von Hand kopieren geht genauso gut.

```
AppStore/
  metadata/
    de-DE/                Hauptsprache: Name, Untertitel, Beschreibung, Keywords, Werbetext, Neuerungen
    en-US/                Englisch
    review_information/   Hinweise für das App-Review (Kontaktdaten noch eintragen)
    copyright.txt, primary_category.txt, secondary_category.txt
  Screenshots/
    de-DE/, en-US/        je Sprache:
      iPhone-6.9/         7 Bilder, 1320 × 2868
      iPhone-6.3/         7 Bilder, 1206 × 2622 – für das Feld „6,1″/6,3″“ in App Store Connect
      iPad-13/            6 Bilder, 2064 × 2752 – Hochformat, Briefing als Magazin
      iPhone-Duo-aussen/  5 Bilder, 1398 × 2034 – zugeklappt, andere Motive als innen
      iPhone-Duo-innen/   5 Bilder, 2007 × 2853 – aufgeklappt, Briefing als Magazin
      Promo/              Querformat 1920 × 1080 für Website, Social Media, Presse
      Creative/           „Creative Assets“ (seit Oktober 2026 in App Store Connect, Bereich „Asset-Bibliothek“):
                          header-3840x1646.png – Kopfzeile der Produktseite (21:9)
                          search-3840x2560.png – Suchergebnisse (3:2)
    raw/de, raw/en        Rohaufnahmen (nicht im Repo)
  Tools/
    capture-screenshots.sh     Rohaufnahmen im Simulator mit Demo-Daten
    capture-duo-screenshots.sh dasselbe fürs iPhone Duo, je Display ein Lauf (Falten von Hand im Device Hub)
    compose-screenshots.swift  Überschrift, Rahmen, Hintergrund
    make-website.py            baut docs/ (GitHub Pages) aus Datenschutz.md, Privacy.md und contact.json
  Datenschutz.md          Datenschutzerklärung (Deutsch) – Quelle für die Website
  Privacy.md              dieselbe auf Englisch
  Website/contact.json    Kontaktdaten für die Seiten (Ergebnis landet in docs/)
```

## Screenshots neu erzeugen

```bash
AppStore/Tools/capture-screenshots.sh        # oder nur ein Gerät: … ipad bzw. … iphone
swift AppStore/Tools/compose-screenshots.swift AppStore/Screenshots/raw AppStore/Screenshots
```

Jede Ansicht wird auf Deutsch und Englisch aufgenommen (`-AppleLanguages`). Die App startet dabei mit `-screenshotDemo` (nur in Debug-Builds, siehe `App/Debug/ScreenshotDemo.swift`): Die Quellen und Artikel sind erfunden, die Bilder gezeichnet, und es wird nichts aus dem Netz geladen. Echte Verlagsnamen und Schlagzeilen sind so nirgends zu sehen. Überschriften der Bilder ändern: `german` und `english` in `compose-screenshots.swift`. Die Uhrzeit in Statusleiste, Begrüßung („Guten Abend“) und „Stand …“ ist die der Aufnahme – wer „Guten Morgen“ will, nimmt morgens auf.

## Vor dem Einreichen

### Muss noch erledigt werden
- [x] **Datenschutz- und Support-URL:** liegen auf GitHub Pages im öffentlichen Repo `RainerZufall00/auslese` (nur die Website, kein App-Code). Kontakt läuft vorerst über die Issues dieses Repos.
  - Datenschutz: https://rainerzufall00.github.io/auslese/datenschutz/ · https://rainerzufall00.github.io/auslese/privacy/
  - Support: https://rainerzufall00.github.io/auslese/support/ · https://rainerzufall00.github.io/auslese/support/en/
  - Ändern: Texte in `Datenschutz.md`/`Privacy.md` bzw. `Tools/make-website.py`, dann `AppStore/Tools/publish-website.sh`.
- [ ] **Verantwortlicher und E-Mail auf der Website:** In `Website/contact.json` `name`, `address` und gern `email` ergänzen, dann neu veröffentlichen. Bis dahin steht dort nur „der Entwickler von Auslese (GitHub: RainerZufall00)“ – für die DSGVO gehören Name und Anschrift hinein.
- [ ] **Copyright**: In `copyright.txt` steht vorläufig „2026 Matthias“ – vollständigen Namen eintragen.
- [ ] **Review-Kontakt**: Name, E-Mail, Telefon in `review_information/`.
- [ ] **Name prüfen**: Ist „Auslese – Dein RSS-Briefing“ im App Store frei? Beim Anlegen der App sagt App Store Connect Bescheid.
- [ ] **CloudKit nach Production deployen**: Die Record-Typen `Backup` und `ArticleState` in der CloudKit Console von Development nach Production übernehmen. Sonst schlagen Backup und Abgleich in der App-Store-Version fehl.
- [ ] **Version**: `MARKETING_VERSION` steht jetzt auf 1.1, Build 21. Für den Upload einen neuen Build hochzählen, archivieren und hochladen.

### App Store Connect – Angaben

| Feld | Wert |
| --- | --- |
| Hauptsprache | Deutsch, dazu Englisch (USA) als zweite Sprache – in App Store Connect unter „Lokalisierung hinzufügen“ |
| Name | Auslese – Dein RSS-Briefing (27/30) |
| Untertitel | Weniger Flut, mehr Überblick (28/30) |
| Kategorie | Nachrichten, zweite Kategorie Produktivität |
| Preis | Kostenlos, keine In-App-Käufe |
| Verfügbarkeit | Weltweit möglich – App, Store-Eintrag und Katalog gibt es auf Deutsch und Englisch. Regionale Nachrichten nur für Deutschland, Österreich und die Schweiz. |
| Bundle-ID | app.auslese.Auslese |
| Exportkontrolle | Keine eigene Verschlüsselung – `ITSAppUsesNonExemptEncryption = NO` ist gesetzt |

### App-Datenschutz („Nutzungsdaten“)

**„Daten werden nicht erfasst“.** Begründung: Der Entwickler empfängt keinerlei Daten. Feeds werden direkt bei den Verlagen abgerufen. Das iCloud-Backup und der Abgleich liegen verschlüsselt in der privaten iCloud des Nutzers, der Entwickler kann sie nicht lesen. Nach Apples Definition gilt das nicht als „erfasst“. Die Zusammenfassungen laufen auf dem Gerät. `PrivacyInfo.xcprivacy` passt dazu (kein Tracking, keine erfassten Datentypen).

### Altersfreigabe

Die Fragen selbst beantworten. Hinweise:
- Die Inhalte stammen aus Feeds, die Nutzer selbst abonnieren, plus einem kuratierten Katalog seriöser Quellen.
- **Uneingeschränkter Webzugriff**: Artikel-Links öffnen sich im In-App-Browser und führen auf beliebige Websites. Wer das mit „Ja“ beantwortet, landet bei der höchsten Altersstufe. Viele RSS-Reader sind deshalb hoch eingestuft. Ehrlich beantworten – im Zweifel „Ja“.
- Keine Nutzerkonten, kein Chat, keine nutzergenerierten Inhalte innerhalb der App, kein Glücksspiel, keine Werbung.

### Creative Assets (Kopfzeile und Suchergebnisse)

In App Store Connect unter der Asset-Bibliothek pro Sprache hochladen: `header-3840x1646.png` als Kopfzeile der Produktseite, `search-3840x2560.png` für die Suchergebnisse. Sie werden getrennt von der App-Version geprüft. Apple beschneidet die Bilder je nach Gerät und Ausrichtung stark und legt Icon, Name und Laden-Knopf darüber, wo genau, ist nicht dokumentiert. Deshalb steht alles Wichtige mittig, im sicheren Bereich aus Apples Vorlage (Kopfzeile etwa 1646 × 661, Suche etwa 2168 × 1030 px). Vor dem Einreichen mit der Vorschau in App Store Connect prüfen (auch im Dark Mode). Ohne Suchbild nimmt Apple die Screenshots.

### Review-Hinweise

Stehen auf Englisch in `review_information/notes.txt`: kein Login nötig, Ablauf zum Testen, „Kurz gesagt“ nur mit Apple Intelligence, iCloud optional, Hintergrundaktualisierung.

## Bekannte Punkte

- **Hintergrundmodus `processing`:** Wird in App-Store-Builds nicht genutzt (nur vom KI-Test in Test-Builds). Fragt das Review nach, ist das die Erklärung. Alternativ den Modus erst mit der nächtlichen Vorbereitung (Phase 3) wieder aufnehmen.
- **Kurzbefehl-Aktion „KI-Test ausführen“** (`ModelProbeIntent`): App Intents lassen sich nicht auf Test-Builds beschränken, die Aktion steht also auch im App-Store-Build in Kurzbefehle und antwortet dort nur „Nur in TestFlight-Builds verfügbar“. Vor dem nächsten Release entfernen oder durch die echte Aktion „Briefing vorbereiten“ ersetzen.
- **Englisch:** Die App folgt der Gerätesprache (Deutsch oder Englisch, sonst Englisch). Für englische Nutzer stehen je Thema englische Quellen vorn und sind vorausgewählt. Unter „Nachrichten“ gibt es dafür BBC News, The Guardian, DW, The Local Germany und Al Jazeera als Überblicksquellen. „Kurz gesagt“ fasst in der Sprache der App zusammen. Der englische Prompt ist noch nicht auf einem echten Gerät gemessen – vor dem Release einmal mit Apple Intelligence auf Englisch ausprobieren.
