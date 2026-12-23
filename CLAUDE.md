# RSS-Reader für iOS/iPadOS – Projektkontext

## Vision

Ein kostenloser, leichtgewichtiger RSS-Reader für iPhone und iPad, der gegen die Nachrichtenflut hilft.
Statt einer Inbox mit Ungelesen-Zähler gibt es ein tägliches, begrenztes **Briefing**.
Alle Intelligenz läuft **on-device**: kein Backend, kein Account, keine Serverkosten, keine Daten verlassen das Gerät.

Kernprinzipien:
- Kein Ungelesen-Zähler, keine Badges. Artikel altern still ins Archiv.
- Begrenzte, abwechslungsreiche Auswahl statt Vollständigkeit.
- Die App schlägt vor, der Nutzer entscheidet (nie automatisch entfolgen oder löschen).
- Transparenz: Jeder Artikel im Briefing kann zeigen, warum er dort ist.
- Modernes, ruhiges Design. Die Oberfläche bleibt simpel, die Komplexität liegt unter der Haube.

## Tech-Stack

- Swift, SwiftUI, Mindestversion iOS/iPadOS 26 (wegen Foundation Models)
- `NavigationSplitView` – eine Codebasis für iPhone und iPad
- WidgetKit – Briefing-Widget
- GRDB (SQLite) mit FTS5 für Volltextsuche
- FeedKit zum Parsen von RSS/Atom/JSON Feed
- Readability-Portierung für den Lesemodus (Kandidaten evaluieren, nur bei Bedarf laden) → entschieden: Mozilla Readability.js (unverändert, Apache 2.0) in JavaScriptCore, HTML vorher mit SwiftSoup normalisiert. Keine WebView, kein Seiten-JavaScript, keine Cookies.
- NaturalLanguage (`NLEmbedding` bzw. `NLContextualEmbedding`, deutsche Unterstützung prüfen) für Embeddings
- FoundationModels (`LanguageModelSession`, `@Generable`) für Zusammenfassungen
- BackgroundTasks (`BGAppRefreshTask`, `BGProcessingTask`)
- Später: CloudKit (`CKSyncEngine`) für Sync von Abos und Lesestatus
- Tests mit Swift Testing
- Keine Analytics- oder Tracking-SDKs
- UI-Texte auf Deutsch (Quellsprache) und Englisch über String Catalogs: `App/Resources/Localizable.xcstrings`, `Widget/Localizable.xcstrings`, Katalognamen in `App/Resources/Catalog.xcstrings` (Tabelle `Catalog`, siehe `AppModel.loadCatalog`). Fehlermeldungen in Packages mit `String(localized:)` – sie lesen aus dem Catalog der App, Einträge dort von Hand pflegen. Andere Gerätesprachen fallen auf Englisch zurück (`DEVELOPMENT_LANGUAGE = en`) – deshalb braucht jeder Eintrag auch einen ausdrücklichen `de`-Wert, sonst erscheint er auf deutschen Geräten englisch.

Aktuelle Versionen der Abhängigkeiten vor der Einbindung prüfen.

## Modulstruktur (lokale Swift Packages)

```
App/            SwiftUI-App, Views, ViewModels, Onboarding
Widget/         WidgetKit-Extension
Packages/
  FeedCore/     FeedProvider-Protokoll, Fetching, Parsing, Feed-Discovery
  Storage/      GRDB-Datenbank, Schema, Migrationen, Repositories
  Intelligence/ Embeddings, Clustering, Ranking, Briefing-Auswahl, Hygiene, Zusammenfassungen
  CloudBackup/  Verschlüsseltes iCloud-Backup von Quellen, Interessen, Region, Einstellungen und Profil;
                Abgleich von Gemerkt/Gelesen zwischen Geräten (`ReadingSync`, CKSyncEngine)
```

Abhängigkeiten nur nach unten: App → Intelligence/FeedCore → Storage. Die UI weiß nicht, woher Artikel kommen.

## FeedProvider-Abstraktion

Alle Artikelquellen stecken hinter einem Protokoll, zum Beispiel:

```swift
protocol FeedProvider {
    /// Übergibt neue Artikel quellenweise an `store`; ETag/Last-Modified erst danach fortschreiben.
    func refresh(store: @escaping @Sendable ([FetchedArticle]) async throws -> Void) async throws
    func subscribe(to url: URL) async throws -> Source
    func unsubscribe(_ source: Source) async throws
    func markRead(_ articleIDs: [Article.ID]) async throws
}
```

- `LocalProvider` (Phase 1): Die App fragt jeden Feed selbst ab. Parallel, mit Conditional GET (ETag/Last-Modified).
- Später optional `FreshRSSProvider` (Google-Reader-API) und `MinifluxProvider`: Ein selbst gehosteter Server holt die Feeds rund um die Uhr, die App fragt nur „was ist neu?“.

## Datenmodell (Entwurf)

- **Source**: id, feedURL, siteURL, title, role (`overview` | `interest`), category (Katalog-Kategorie bzw. `regional`, optional), velocity, velocityOverride, mode (`normal` | `highlights`), etag, lastModified, lastFetchedAt, health (`healthy` | `stale` | `warning` | `error`)
- **Article**: id, sourceID, guid, url, title, excerpt, content, publishedAt, fetchedAt, expiresAt, embedding (Blob), clusterID, isSaved
- **Cluster**: id, representativeArticleID, sourceCount, createdAt, summary (optional)
- **Interaction**: articleID, type (`impression` | `open` | `readComplete` | `save` | `share` | `moreLikeThis` | `lessLikeThis`), dwellSeconds, timestamp
- **InterestProfile**: Embedding-Vektor, updatedAt

Duplikate beim Speichern über `guid` bzw. `url` pro Quelle vermeiden.

## Ablauf beim Öffnen der App

Es darf nie ein leerer Bildschirm entstehen.

1. **Sofort anzeigen**: Das letzte Briefing aus der Datenbank laden.
2. **Feeds holen**: Parallel, nur Änderungen (Conditional GET).
3. **Neues klassifizieren**: Nur Artikel ohne Embedding verarbeiten (inkrementell), dann Clustering.
4. **Briefing sortieren**: Ranking und Auswahl neu berechnen, die UI aktualisiert sich leise. Während man liest, baut sich die Liste aber nie von selbst um – auch nicht durch Wegfallendes, Umsortieren oder „Weitere“: Das neue Briefing wird nur berechnet, unten erscheint „N neue Artikel“ bzw. „Briefing aktualisiert“, ein Tipp übernimmt es und scrollt nach oben (`BriefingChange`, `AppModel.waitingChange`). „Liest“ heißt: seit dem ersten Scrollen im Briefing oder einem geöffneten Artikel, bis die App länger als 30 Minuten im Hintergrund war (`AppModel.noteReading`, `readingPause`). Beim Kaltstart oder nach einer Pause erscheint das neue Briefing sofort, Abgelaufenes wird gleich beim Öffnen ausgeräumt. Ziehen zum Aktualisieren und eigene Aktionen (Quelle hinzufügen, Einstellungen, Mehr/Weniger davon) zeigen es immer sofort; Ziehen während eines laufenden Abrufs holt nicht alles noch einmal, sondern zeigt dessen Ergebnis.
5. **Zusammenfassen**: Zusammenfassungen pro Cluster nach und nach nachladen.

Zusätzlich: `BGAppRefreshTask` für gelegentliches Fetching und `BGProcessingTask` nachts am Ladekabel, um das Briefing vorzubereiten.
**Früh testen**, ob Foundation Models im Hintergrund zuverlässig läuft.

## Briefing-Engine

### Struktur des Briefings

- **„Das Wichtigste“** (3–5 Storys): aus Quellen mit Rolle `overview` (bzw. den Hauptquellen), sortiert nach Wichtigkeit, **nicht** nach persönlichem Interesse. **Die Redaktionen entscheiden**: Viele Feeds sind von der Redaktion sortiert (tagesschau, SPIEGEL-Startseite, ZDFheute, n-tv, BBC, Guardian …), nicht nach Zeit. `FeedOrder.isEditorial` erkennt das am Anteil älterer Einträge über neueren (ab 12 %, mindestens 6 Einträge; Zeitleisten liegen bei 0–8 %, redaktionelle bei 17–55 %) und setzt `Source.isEditorial`; die Position im Feed steht in `Article.feedRank` (nur Einträge, die gerade im Feed stehen, `AppDatabase.updateFeedRanks`). Gibt es redaktionelle Hauptquellen, zählen nur Storys, die bei ihnen unter den ersten 12 stehen (`BriefingSelector.editorialPoints`, je Verlag die beste Position, über Verlage addiert, dazu ein Bonus je weiterem berichtenden Verlag); Gezeigt wird dann immer der Bericht aus einem redaktionell sortierten Feed, nie der einer Zeitleiste (etwa der Süddeutschen), und nur diese Verlage zählen fürs Platz-Limit je Verlag. Grund `.leading` („Oben bei tagesschau“ / „Oben bei 3 Redaktionen“). Viel Berichtetes, das keine Redaktion oben führt, landet in „Für dich“. Ohne redaktionelle Quellen gilt weiter: Wichtigkeit = verschiedene Verlage (`Source.publisher`, zwei Feeds eines Hauses zählen einmal) mit noch aktuellen Berichten, Überblicksverlage 1, Fachquellen 0,25, halbiert sich alle 12 h ohne neuen Bericht (`BriefingSelector.importance`). Geschichten, über die mehrere Verlage berichten, füllen bis zu 5 Plätze; Einzelmeldungen nur, bis 3 dastehen (`BriefingSelector.minimumTopStories`) – an ruhigen Tagen und solange es noch keine Cluster gibt.
- **„Für dich“** (Standard-Limit 15, einstellbar): persönliches Ranking.
- **„Weitere“**: alles, was nicht ins Limit passt, sortiert und pro Quelle gebündelt („heise: 18 weitere“). Läuft nach Ablauf der Lebensdauer still ab.

Im Briefing-Tab eine Themenleiste links (vom linken Rand hereinwischen oder oben links öffnen): „Briefing · Alle Artikel · Themen …“. „Alle“ zeigt alle aktuellen Artikel (genau die Kandidaten fürs Briefing), die Themenseiten alle Artikel eines Themas. Das Archiv enthält nur Abgelaufenes; die Suche dort findet alles. Quellen verwalten: Einstellungen → Quellen.

Auf dem iPad und dem aufgeklappten iPhone Duo (volle Breite, `horizontalSizeClass == .regular`, nie nach Gerätetyp oder Ausrichtung unterscheiden) ist der Briefing-Tab ein Stapel statt Liste + Reader nebeneinander: das Briefing als Magazin-Raster (`BriefingMagazine` – Top-Story groß mit zwei kleineren daneben, „Für dich“ in 2–3 Spalten, „Weitere“ als aufklappbare Kapseln), „Alle Artikel“ und Themen als Liste auf Lesebreite, der Reader im Vollbild (`BriefingContainer`, `isMagazineLayout`). In schmalen Fenstern wie auf dem iPhone. Gemerkt und Archiv bleiben nebeneinander.

iPhone Duo: außen 466 × 678 pt (compact), innen 669 × 951 pt (regular, Magazin mit mindestens zwei Spalten). iOS legt Statusleiste und Tab-Leiste je nach Haltung an den rechten Rand, die Inhalte müssen im sicheren Bereich bleiben. Simulator: braucht die eigene Runtime `iOS-27-2-iPhone19-4` (die normale iOS-27.2-Runtime schließt das Duo aus), Falten geht nur im Device Hub.

### Ranking

Das Ranking ist **eine reine Funktion** im Intelligence-Package: Artikel und Signale rein, sortierte Liste raus. Isoliert testbar und austauschbar.

Startformel (Gewichte sind Startwerte, später mit echten Daten tunen):

```swift
score = 0.45 * interesse      // Kosinus-Ähnlichkeit Artikel-Embedding vs. Interessenprofil
      + 0.25 * quelle         // (opens + 1) / (impressions + 2)
      + 0.20 * frische        // exponentieller Abfall, abhängig von der Velocity
      + 0.10 * wichtigkeit    // min(clusterQuellenAnzahl / 5, 1)
```

- **Interessenprofil**: gleitender Mittelwert der Embeddings gelesener Artikel. Kaltstart über die Embeddings der im Onboarding gewählten Interessen.
- **Signal-Gewichtung**: Eine Impression ohne Klick zählt bei `Breaking`/`News` kaum negativ (die Überschrift reicht oft), bei Artikeln und Essays normal.
- **Vergessen**: Signale verlieren mit der Zeit an Gewicht, die Quellen-Affinität driftet Richtung neutral.

### Auswahlregeln für „Für dich“

Schrittweise auffüllen, jeweils den besten verbleibenden Kandidaten nehmen, der alle Regeln erfüllt:
- Maximal 2–3 Artikel pro Quelle.
- Pro Cluster nur eine Karte (mit Hinweis „+N Quellen“).
- Neue Artikel müssen sich thematisch (Embedding-Abstand) von bereits gewählten unterscheiden.
- 1–2 **Entdeckungs-Slots** für niedrig bewertete Quellen, damit keine Filterblase entsteht.
- Quellen im Modus `highlights` nur bei sehr hohem Score.

### „Warum sehe ich das?“

Jeder Briefing-Eintrag speichert einen kurzen Grund, z. B. „Passt zu Self-Hosting“ oder „5 Quellen berichten“.

## Velocity (Lebensdauer)

Fünf Stufen: Breaking (3 h), News (8 h), Artikel (18 h), Essay (3 Tage), Evergreen (7 Tage).

- **Startwert pro Quelle** aus der Posting-Frequenz der Feed-Historie.
- **Korrektur pro Artikel** über die Textlänge (langer Hintergrundtext auf einer News-Seite lebt länger).
- Optional (Phase 3): lokales LLM klassifiziert anhand von Titel und erstem Absatz.
- Manuelle Überschreibung pro Quelle möglich.
- Die Velocity steuert das Altern in „Weitere“ und den Frische-Faktor im Ranking.

## Quellen-Hygiene

Wöchentliche Auswertung pro Quelle über die letzten 30 Tage:
- Oft gezeigt, nie geöffnet → „Entfolgen?“
- Viele Artikel, selten gelesen → „Nur Highlights?“
- 90 Tage nichts Neues oder dauerhafte Fehler → „Entfernen?“
- Stark abgesunkene `overview`-Quelle → „Als Überblick behalten oder entfolgen?“

Anzeige als gelegentliche „Aufräumen“-Karte im Briefing mit Ein-Tipp-Aktionen. **Niemals automatisch entfernen.**

## Onboarding

- Gestaltung wählen: „Lebendig“ (vorausgewählt) oder „Ruhig“, mit kleiner Vorschau; Antippen stellt sofort um (`DesignStep`).
- Interessen per Kacheln wählen (Tech, Self-Hosting, Nachrichten, Kochen …).
- Passende Quellen-Bundles aus dem Katalog vorschlagen, jede Quelle mit Rolle.
- Beliebige URL einfügen → Feed automatisch finden:
  - `<link rel="alternate">` im HTML
  - gängige Pfade (`/feed`, `/rss`, `/atom.xml`, `/index.xml`)
  - YouTube-Kanäle, Mastodon-/Bluesky-Profile, Subreddits auf ihre RSS-URLs abbilden
- OPML-Import und -Export.
- Danach „Bezahlartikel ausblenden“ (vorausgewählt) bei den Quellen, zum Schluss ein eigener Schritt „iCloud nutzen?“ (Backup + Abgleich) mit zwei Knöpfen statt eines vorausgewählten Schalters; vorhandene Backups lassen sich dort übernehmen (`ICloudStep`). Pro Quelle später: „Bezahlartikel zeigen“ bzw. „Ich habe hier ein Abo“ (`Source.showsPaywalled`, `hasSubscription`). Ausgeblendet wird im Briefing, unter „Alle Artikel“ und in den Themen; Gemerktes und das Archiv zeigen alles.
- Bezahlartikel großer Verlage stehen nicht im Feed, sondern nur auf der Artikelseite (`isAccessibleForFree`, SPIEGEL rund 40 %). Deshalb fragt `RefreshPipeline.store` die Seite **vor dem Speichern** (`ArticleExtractor.isAccessibleForFree` lädt nur den Seitenanfang, auch im Datensparmodus): Quellen mit gefundenen Bezahlartikeln komplett, alle anderen stichprobenartig bis 12 Prüfungen ohne Fund (`PaywallSampling`). `recheckPaywalls` holt parallel zum Einbetten nach, was am Netz scheiterte oder schon gespeichert war (höchstens 60 je Abruf). Ergebnis in `Article.paywallCheckedAt`. Volltext vorab bleibt Fangnetz fürs Briefing und läuft bis zu dreimal, weil nachrückende Artikel ungeprüft sein können.

- Neuerungen nach einem Update: `WhatsNewView` (Seiten zum Durchklicken, letzte Seite mit „Los geht’s“) erscheint einmal, wenn `WhatsNew.version` neuer ist als die zuletzt gesehene (`whatsNewSeenVersion` in den UserDefaults). Neu Eingerichtete sehen sie nicht. Bei einer neuen Version mit Neuerungen Seiten und `WhatsNew.version` anpassen.

### Katalog

Themen-Kategorien mit Oberbegriff (`group`), dazu Regionen: Bundesländer, Österreich und die Schweiz mit Städten, Südtirol, Luxemburg, Ostbelgien, dazu weitere Länder mit englischsprachigen Quellen (UK, Irland, USA, Kanada, Australien, Neuseeland, „The Local“ u. a. für Zugezogene in Europa). Im Onboarding ist jede Quelle der gewählten Region samt übergeordneter vorausgewählt – deshalb je Region nur 2–4 Quellen und keine fremdsprachigen in deutschsprachigen Regionen. Jede Quelle bekommt beim Abonnieren ihr Thema aus dem Katalog (`Source.category`); darüber lässt sich im Briefing nach Themen stöbern. Im Onboarding sind je Thema nur die ersten Quellen vorausgewählt – die in der Sprache der App zuerst (`Catalog.localized`). Neue Katalog-Feeds vorher prüfen: `LIVE_FEEDS=urls.txt swift test --filter LiveCatalogTests` im FeedCore-Package – höchstens ~30 URLs pro Lauf, sonst laufen alle parallelen Abrufe in Zeitüberschreitungen (auch `LIVE_FEEDS=1`). Für Überblicksquellen den von der Redaktion sortierten Feed nehmen (`Tools/feedcheck` meldet „order EDITORIAL“). Zieht ein Katalog-Feed um, die alte Adresse in `Catalog.movedFeeds` eintragen – bestehende Abos und gewählte Hauptquellen ziehen beim Aktualisieren mit (`AppModel.moveRenamedFeeds`).

Liegt als `catalog.json` im App-Bundle (nicht im Code), damit später ohne Umbau eine Online-Version nachgeladen werden kann. Schema-Entwurf:

```json
{
  "version": 1,
  "interests": [
    {
      "id": "selfhosting",
      "title": "Self-Hosting",
      "group": "Technik",
      "sources": [
        { "title": "…", "feedURL": "https://…", "language": "de", "role": "interest" }
      ]
    }
  ]
}
```

## Umsetzungsphasen

Jede Phase ist für sich nutzbar. Nicht vorgreifen.

1. **Ohne KI**: Datenbank, LocalProvider, Onboarding mit Katalog und Feed-Discovery, Feed-Liste und Reader, chronologisches Briefing mit Quellen-Limit, Velocity aus Posting-Frequenz, Überblick-Bereich, Hygiene über einfache Zähler, Interaction-Logging.
2. **Embeddings**: Clustering, Interessenprofil, Ranking-Formel, Vielfalt-Regel, „Warum sehe ich das?“.
3. **Lokales LLM**: Cluster-Zusammenfassungen, nächtliche Vorbereitung per `BGProcessingTask`, optional Velocity-Klassifizierung. Fallback ohne Apple Intelligence: nur Überschriften.
   - Entschieden: Zusammenfassungen in der Sprache der App – Deutsch oder Englisch, auch bei Artikeln in anderer Sprache (`FoundationModelSummarizer.Language.app`), 3–4 Sätze Fließtext (höchstens 375 Tokens), im Reader automatisch oben („Kurz gesagt“), Hinweis „Automatisch erstellt · kann Fehler enthalten“, abschaltbar.
   - Nur `SystemLanguageModel` on-device mit `guardrails: .permissiveContentTransformations`; kein Private Cloud Compute. Antwort als reiner `String`, nie `@Generable` – sonst gelten laut Apple die strengen Standard-Guardrails. Ablehnungen kommen dann unter iOS 26 als Text und werden am Anfang erkannt (`FoundationModelSummarizer.isRefusal`), unter iOS 27 als `LanguageModelError.refusal` (Begründung landet im KI-Test). Zwei Fassungen der Aufgabe (`Framing`): zuerst knapp als Redaktionsaufgabe, nach einer Ablehnung noch einmal mit ausdrücklicher Erlaubnis für ernste Themen. Überschriften, Vorreden („Here is a summary…“) und Markdown entfernt `cleaned(_:)` – der Reader zeigt reinen Text. Teaser unter 120 Wörtern und Bezahlartikel ohne Volltext werden nicht zusammengefasst.
   - Schritt 0 (Messung): Debug- und TestFlight-Builds → Einstellungen → Entwicklung → „KI-Test“ (Vordergrund, parallel, App im Hintergrund, `BGProcessingTask` mit oder ohne Ladekabel, Kurzbefehl-Aktion „KI-Test ausführen“ per Automation). Hintergrund-Läufe hören nach 3 Fehlschlägen in Folge auf; jeder Lauf vermerkt Ladekabel und Sperre. Im Simulator meldet das Modell „verfügbar“, jede Anfrage scheitert aber – nur auf echten Geräten messen.
   - Messung 28.09.2026, iPhone 15 Pro, iOS 27.0: Vordergrund Median 2,4 s bis zum ersten Wort, 5,4 s bis fertig; Qualität gut. Rund 1 von 5 Artikeln scheitert (Guardrail-Fehlalarm, Ablehnung eines englischen KI-Newsletters) → „Kurz gesagt“ bleibt stehen, mit kurzem Grund und Knopf „Erneut versuchen“ (außer bei „zu lang“/„Sprache nicht unterstützt“); früher gescheiterte Artikel bieten „Zusammenfassung erstellen“ an, statt es von selbst zu wiederholen. Liefert eine Quelle zu wenig Text für eine Zusammenfassung (Anriss, Bezahlartikel; nicht bei Kurzmeldungen), bietet „Kurz gesagt“ mit Apple Intelligence „<Quelle> entfolgen“ an – mit Rückfrage (`AppModel.lacksTextForSummary`). Zum Ausprobieren im Simulator: `-screenshotDemo -demoScreen reader -demoSummaryFailures` (jeder zweite Versuch scheitert). Mit der App im Hintergrund: nach 1–2 Anfragen „rateLimited“ bzw. Sicherheitsprüfung nicht geladen → Vorab-Zusammenfassen nur im Vordergrund oder per `BGProcessingTask` (funktioniert am Ladekabel, siehe Messung 12.12.2026). `contextSize` meldet unter iOS 27.0 fälschlich 0. Messung 10.10.2026, macOS 26.6 (Mac, nicht iPhone): 51 Artikel (42 englische, viele über Krieg und Gewalt), App-Sprache Deutsch und Englisch – keine einzige Ablehnung; die auf dem iPhone unter iOS 27 gemeldeten Ablehnungen englischer Artikel ließen sich dort nicht nachstellen.
   - Messung 12.12.2026, iPhone 15 Pro, iOS 27.2.1 (Kontextfenster jetzt korrekt 8.192 Tokens): `BGProcessingTask` am Ladekabel, gesperrt: 20 von 20 Artikeln ohne Fehler in 183 s (Median 8,3 s je Artikel, langsamer als im Vordergrund, aber keine Drosselung) – startete wenige Minuten nach dem Einplanen, sobald das iPhone am Kabel lag. Kurzbefehl-Aktion (App Intent im Hintergrund): sofort „Gedrosselt“, 0 von 3 – Kurzbefehle taugen nicht zum Vorbereiten. Vordergrund nacheinander: Median 1,2 s bis zum ersten Wort, 4,2 s fertig, 10 Artikel in 45 s; drei gleichzeitig: 5 Artikel in 23 s, also kein Gewinn, aber das erste Wort kommt später (Median 4,7 s) → nacheinander zusammenfassen. Qualität: Übersetzungen aus dem Englischen enthalten gelegentlich grobe Fehler (BBC: „Baby … entführt“ statt entbunden), dieselbe Meldung ergab einmal „schließt … aus“, einmal „schließt … nicht aus“ – Hinweis „kann Fehler enthalten“ bleibt Pflicht, für die Tageslage Artikel in der Sprache der App bevorzugen. SPIEGEL/ZEIT/Golem liefern oft „zu wenig Text“ (Bezahlartikel, Anriss, Cookie-Umleitung).
   - Geplant (Dezember 2026), in dieser Reihenfolge:
     1. ~~Messung~~ → erledigt, siehe oben.
     2. ~~**Tageslage**~~ → umgesetzt (Version 1.2): keine eigene Auswahl und kein eigener Reiter mehr (beides doppelte „Das Wichtigste“), sondern ein Knopf „Kurz gefasst“ in der Überschrift von „Das Wichtigste“ (Liste und Magazin, `BriefingSectionHeader.Action`) bzw. „Das Wichtigste vor Ort“ auf der Seite eines Reiseziels. Er öffnet `DailyBriefingView` als Blatt (`Scope.home` / `.destination`) – die Storys als ruhiger Lesetext: Überschrift, Zusammenfassung (`Article.summary`, dieselbe wie „Kurz gesagt“ im Reader, wird mit dem Briefing geladen), darunter klein Quelle und „N Quellen berichten“; ohne Zusammenfassung den Anriss. Bewusst `ScrollView` statt `List`, weil wachsender Live-Text in Listenzeilen falsch vermessen wird und Zeilen übereinanderrutschen; das Briefing selbst zeigt keine Zusammenfassungen. Kein Gesamttext, keine feste Morgenausgabe, keine Mitteilung. Schalter Einstellungen → Zusammenfassungen → „Tageslage („Kurz gefasst“)“ (`BriefingConfiguration.showsDailyBriefing`, braucht „Kurz gesagt“ und Apple Intelligence, `AppModel.isDailyBriefingActive`). Hauptquellen (Einstellungen → Briefing → Hauptquellen, `BriefingConfiguration.mainSourceFeeds` als Feed-URLs, damit sie ein Backup überstehen; `nil` = Überblicksquellen) führen „Das Wichtigste“ an, gezählt wird die Wichtigkeit über alle Verlage; haben sie nichts Aktuelles, gelten wieder alle Überblicksquellen (`BriefingCandidate.isMainSource`). Je Story steht der Bericht in der Sprache der App vorn (`inAppLanguage`, `TextLanguage`). Zusammengefasst wird nacheinander, wichtigste Story zuerst, mit Live-Text (`AppModel.summaryDrafts`, `prepareDailyBriefing` nach jedem Abruf, Briefing-Neuberechnung und beim Öffnen) und per `BGProcessingTask` `….prepare` am Ladekabel mit Netz (`scheduleBriefingPreparation` beim Wechsel in den Hintergrund; abends/nachts frühestens 4:30, tagsüber nach 1 h): Abruf, dann bis zu 20 Zusammenfassungen (Tageslage, dann „Für dich“). Drosselung bricht ab, 3 Fehlschläge in Folge auch; früher Gescheitertes wird nicht von selbst wiederholt. Widget (groß) zeigt die Zusammenfassung der ersten Story. Kurzbefehl/Siri „Tageslage vorlesen“ (`DailyBriefingIntent`, Phrasen in `App/Resources/AppShortcuts.xcstrings`) liest nur fertige Texte. Beschreibungen von App Intents dürfen das Wort „Siri“ nicht enthalten, sonst lehnt App Store Connect den Build ab (ITMS-90626). Die App-Store-Screenshots zeigen vorerst weiter die Bildkarten.
     3. ~~**Urlaubsmodus**~~ → umgesetzt (Version 1.2): Einstellungen → Urlaubsmodus (`TripView`): ein oder mehrere Reiseziele (nach Erdteil, durchsuchbar; etwa eine Rundreise), Hin- und Rückreise für alle gemeinsam, Quellen je Ziel abwählbar, später über „Reiseziele und Quellen ändern“ anpassbar. Die Reise steht in `BriefingConfiguration.trip` (`Trip`: `destinations` in Reiseroute, `feedsByDestination`, ganze Tage, übersteht das Backup; Reisen mit nur `destination`/`feeds` aus früheren Builds lesen sich weiter). Ab dem Tag vor der Abreise bis zum Ende des letzten Tags schaltet oben im Briefing-Tab ein Umschalter (`TravelSwitcher`) zwischen „Zuhause“ – dem normalen Briefing ohne Reiseartikel – und „Reise“ (bei einem Ziel dessen Name; öffnet das zuletzt angesehene Ziel, `AppModel.lastTripDestination`); bei mehreren Zielen wechselt man die Länder oben auf der Reiseseite (`DestinationTabs`, auch in der Themenleiste unter „Vor Ort“). Je Reiseziel eine Seite (`BriefingPage.destination`, `DestinationPage`: oben „Das Wichtigste vor Ort“, darunter alles Aktuelle von dort). „Vor Ort“ (`BriefingSelection.travel`) wählt je Ziel bis 5 Storys, bei mehreren Zielen je 3 (`travelLimitPerDestination`), worüber mehrere Quellen dort berichten zuerst, höchstens 2 je Verlag, redaktionell Sortiertes oben zuerst; „Kurz gefasst“ auf der Seite des Ziels zeigt sie mit Zusammenfassung. Meldungen der Quellen zu Hause über ein Reiseziel zählen dort mit (`PlaceMatcher`: Überschrift und erster Satz des Anrisses gegen `Catalog.Destination.places` – Landesnamen, Bewohner, Städte auf Deutsch und Englisch, `*` = Wortanfang; nicht fürs eigene Land, nicht Sport und Unterhaltung, `Article.isSoftNews`; Grund `.aboutDestination` „Aus deinen Quellen zu Hause“), zu Hause bleiben sie trotzdem stehen – damit eine kleine tagesschau-Meldung über einen Waldbrand dort nicht untergeht. Welt, Sport und Unterhaltung aus der Lokalpresse (laut Kategorie oder den ersten Ebenen des URL-Pfads, `LocalNews`, `Article.isNotLocalNews`) kommen nicht in „Das Wichtigste vor Ort“ – sortiert eine Quelle dort eine Geschichte so ein, bleibt sie ganz draußen; auf der Seite des Ziels stehen sie weiter. Messung 13.12.2026 (`Tools/feedcheck/check-sections.py`): rund 15 % der Einträge, bei Free Malaysia Today und New Straits Times fast die Hälfte. Artikel der Reisequellen (`BriefingCandidate.travelDestination`, alle Feeds in `Trip.feedsByDestination`, auch vorher abonnierte) stehen sonst nirgends im Briefing, auch nicht in „Weitere“. Überschriften übersetzt das `Translation`-Framework (`TravelTranslation`, je Sprache eine Sitzung, fehlende Sprachpakete fragt iOS selbst; abgelehnte Sprachen bleiben bis zum Neustart im Original), Zusammenfassungen kommen mit der Tageslage (nach ihr, in der Sprache der App). Neu abonnierte Reisequellen (`Trip.addedFeeds`) bekommen das Thema `Catalog.travelCategory` und zählen nicht für Profil und Hygiene; nach der Reise fragt eine Karte unter „Aufräumen“ „Quellen entfernen“ oder „Behalten“ – nie automatisch. Siri „Tageslage vorlesen“ liest danach „Vor Ort“ je Ziel (nur Storys mit Zusammenfassung). Katalog-Abschnitt `destinations`: 117 Länder (Ländercode nach ISO 3166, Name über `Locale`, Erdteil in `group`), je Land bis zu 2 deutsch- und 3 englischsprachige Quellen vor Ort, 2 Leitmedien in Landessprache (Malaysia und Singapur mit mehr, auch Ausgeh- und Reisetipps), dazu die Reisehinweise von GOV.UK als Atom-Feed (`gov.uk/foreign-travel-advice/<land>.atom`) und als Link die Reise- und Sicherheitshinweise des Auswärtigen Amts (`advisory` = Kennung aus dessen Open-Data-Schnittstelle, `…/de/service/laender/-/<Kennung>`). Geprüft mit `Tools/feedcheck` (GitHub Actions, weil Cloud-Sessions Nachrichtenseiten nicht erreichen: Änderung unter `Tools/feedcheck/` pushen, Log lesen); manche Seiten sperren Rechenzentren und laufen auf dem iPhone trotzdem. Ohne funktionierenden Feed fehlen u. a. Seychellen, Äthiopien, Libanon, Armenien, Mongolei, Trinidad, Aruba, Curaçao, Guadeloupe, Martinique.
4. **Feintuning**: Gewichte, Signal-Vergessen, Entdeckungs-Slots, Widget-Feinschliff, CloudKit-Sync, optional FreshRSS/Miniflux-Provider.

## Konventionen

- Geschäftslogik (Ranking, Auswahl, Velocity, Hygiene) als reine, getestete Funktionen ohne UI- oder Datenbankabhängigkeit.
- Netzwerk nur im FeedCore-Package.
- Alles Rechenintensive inkrementell: nur neue oder geänderte Daten verarbeiten.
- Views beobachten die Datenbank über `.observing(model.database.observe…) { … }`; Bilder aus dem Netz immer über `RemoteImage` (verkleinert dekodiert, im Speicher gehalten), nie `AsyncImage`.
- `AppModel` ist nach Aufgaben aufgeteilt: Kern und Aktualisieren, `+Sources`, `+Reading`, `+Summaries`, `+Backup`, `+Sync`.
- Keine Daten verlassen das Gerät (außer später optionaler Sync über CloudKit oder den eigenen Server).

## Offene Punkte

- ~~App-Name~~ → „Auslese“ (Build-Setting `APP_DISPLAY_NAME`). Bundle-ID `app.auslese.Auslese`, Widget `app.auslese.Auslese.BriefingWidget`, App-Group `group.app.auslese.Auslese`, iCloud-Container `iCloud.app.auslese.Auslese`, URL-Schema `auslese`. Keine Markenanmeldung geplant.
- ~~Design~~ → entschieden: „Lebendig“ ist Standard (Verlauf Orange/Pink/Violett, Begrüßung zur Tageszeit, „Das Wichtigste“ als Bildkarussell, Karten für „Für dich“, Quellenfarben, runde Schrift), „Ruhig“ bleibt wählbar – im Onboarding und unter Einstellungen → Darstellung.
- App-Icon: Traube auf Bordeaux, drei goldene Beeren als „Auslese“ – für beide Gestaltungen, erzeugt mit `Tools/make-app-icon.swift`.
- ~~Ob Foundation Models im Hintergrund zuverlässig nutzbar ist~~ → im `BGProcessingTask` am Ladekabel ja (20/20), als App im Hintergrund und per Kurzbefehl nein (gedrosselt). Messung 12.12.2026.
- ~~Qualität deutscher Embeddings (`NLEmbedding` vs. `NLContextualEmbedding`)~~ → entschieden: `NLContextualEmbedding(script: .latin)`, Mean-Pooling, beim Vergleich um den Korpus-Mittelwert zentriert. Trennt Themen in deutschen Texten deutlich besser als `NLEmbedding` und bildet Deutsch/Englisch in einen Raum ab. Clustering zusätzlich über gemeinsame Schlüsselwörter und ein 36-h-Fenster (siehe `Clusterer`).
- Modell-Assets lädt iOS bei Bedarf nach; im Simulator klappt das nicht (Sandbox) – dort läuft die App ohne Embeddings wie in Phase 1.
- Zeitpunkt für Server-Provider
- Abgleich zwischen Geräten (opt-in, im Onboarding zusammen mit dem Backup als „iCloud nutzen“): `CKSyncEngine`, Zone `Lesestand`, ein Datensatz `ArticleState` pro Artikel (Name = SHA-256 aus URL bzw. GUID, Inhalt in `encryptedValues`). „Gemerkt“: neuere Änderung gewinnt; „gelesen“: frühester Zeitpunkt. Lokal in der Tabelle `articleSyncState`; neu geholte Artikel übernehmen den Stand beim Speichern. Gemerkte Artikel, die ein Gerät nicht kennt, werden unter derselben Quelle angelegt (nur wenn sie dort abonniert ist). Gelesen-Stände älter als 60 Tage fliegen raus. Braucht Push (`aps-environment`, Hintergrundmodus `remote-notification`); der Record-Typ `ArticleState` muss wie `Backup` nach Production deployt werden.
- iCloud-Backup (ein Datensatz `Backup` pro Gerät in der Zone `Backups` der privaten DB, Inhalt in `encryptedValues`, Gerätekennung `AppModel.backupID`) braucht ein Team, die iCloud-Capability und den Container `iCloud.app.auslese.Auslese`. Jedes Gerät beschreibt nur seine eigene Sicherung – auch nach einer Neuinstallation (neue Kennung) wird nie ein vorhandenes Backup überschrieben. Bis Build 16 gab es nur einen gemeinsamen Datensatz `backup` in der Standardzone; er wird noch als „Älteres Backup“ angezeigt, aber nicht mehr beschrieben. Wiederherstellen (Einstellungen → Backups, Willkommensbildschirm) ersetzt den Stand des Geräts: Quellen, die im Backup fehlen, werden samt Artikeln entfernt, Interessen, Region, Einstellungen und Profil übernommen – vorher warnt ein Dialog mit den wegfallenden Quellen und gemerkten Artikeln (`AppDatabase.restoreLosses`). Nur „Übernehmen“ im Onboarding-Schritt „iCloud nutzen?“ ergänzt die eigene Auswahl. Beim ersten Start sucht die App selbst nach Backups und bietet die Wiederherstellung an (bei mehreren mit Auswahl); Einstellungen → „Backups in iCloud“ listet alle zum Wiederherstellen und Löschen. Xcode-Builds nutzen die Development-Umgebung, TestFlight/App Store die Production-Umgebung – getrennte Daten; der Record-Typ muss per CloudKit Console nach Production deployt werden.
- Lesemodus-Grenzen (Messung 30.09.2026 über 18 Quellen): stern blockiert automatische Abrufe (Akamai 403) – wird bewusst nicht umgangen; Golem leitet auf eine Cookie-Einwilligung um (die App stimmt nie selbst zu); SPIEGEL/SZ/WELT/ZEIT/Handelsblatt-Bezahlartikel liefern nur den Anriss. Dort bleibt „Original öffnen“. Handelsblatt kennzeichnet Bezahlartikel nur auf der Artikelseite (`isAccessibleForFree`), nicht im Feed. Warum ein Volltext fehlt, steht in `Article.fullTextFailure` (`blocked`, `consent`, `short` = Kurzmeldung, auch die Seite hat nicht mehr, `unreadable`, `offline` = beim nächsten Öffnen neu); der Reader zeigt dazu einen passenden Hinweis. Die App stimmt nie selbst zu: Der Nutzer stimmt im Browser der App selbst zu oder meldet sich an (Reader: „Im Browser zustimmen“, Quelle: Abschnitt „Lesemodus“), danach schickt der Lesemodus für diese Website die Cookies aus `WKWebsiteDataStore.default()` mit (`ReaderCookies`, Freigaben in `AppModel.readerCookieSites`, nur auf dem Gerät) – auch für Abos mit Login. Gescheiterte Volltexte der Website werden dabei zurückgesetzt (`resetFailedFullTexts`). Im Browser der App gibt es zusätzlich einen Reader-Knopf (`InAppBrowser.showReader`): Er liest den Text aus der dort schon geladenen Seite, ruft nichts selbst ab und hilft deshalb auch bei stern und Golem; der Text wird nicht gespeichert. Die Stellung des Knopfs bleibt (`browserPrefersReader`): An = nächste Artikel öffnen gleich im Reader, außer auf Startseiten, Einwilligungsseiten und in den Browsern zum Zustimmen/Anmelden (`remembersReader: false`). Bis der Text steht, verdeckt eine Ladeanzeige das Original (`isCovered`); ist das Original einmal zu sehen, schaltet nichts mehr von selbst um. Prüfen ohne Mac: `Tools/feedcheck/check-pages.py` (Seitenabruf, Umleitungen, Paywall) und `Tools/readercheck/feeds.txt` (echter Extraktor auf macOS, `LiveExtractionTests`, startet bei Änderungen unter `Tools/readercheck/`). Messung 13.12.2026: ZDFheute 5/5 lesbar, Golem immer Einwilligung, n-tv lesbar.
- Das Archiv bleibt vollständig, die Datenbank wird trotzdem nicht endlos groß: Mit der wöchentlichen Hygiene verwirft `AppDatabase.trim` Embeddings älterer Artikel ohne Lese-Signal (30 Tage), Volltexte nicht gemerkter Artikel (180 Tage, der Reader lädt sie bei Bedarf neu) und alte Impressionen (90 Tage).
- Aktualisieren, Messung 31.10.2026 (Mac, 66 Quellen, 300 neue Artikel, 20.000 Impressionen): gesamt von 9,5 s auf 5–7 s, neue Artikel im Briefing nach rund 2,5 s statt 3,8 s. „Wird aktualisiert …“ steht nur fürs Holen (`isFetching`), Einbetten und Vorladen laufen danach still weiter. Das Zwischen-Briefing nach 5 s sorgt dafür, dass eine hängende Quelle (bis zu 20 s) das Übrige nicht aufhält. Bremsen waren `sourceStats` ohne Index, ein einzelnes Embedding-Modell (jetzt drei, `ContextualEmbedder.workerCount`) und nur 6 parallele Abrufe (jetzt 12).
- Listen laden ohne die großen Spalten (`Article.listColumns`) und melden nur echte Änderungen (`removeDuplicates`); dieselbe Seite aus mehreren Feeds erscheint nur einmal (`storyKey`, Überblicksquelle bevorzugt). Der Aktualisierungsablauf läuft mit Priorität `.utility`.
- App-Store-Eintrag liegt unter `AppStore/` (Texte im fastlane-Layout, Screenshots, Datenschutzerklärung, Checkliste in `AppStore/README.md`). Screenshots entstehen auf Deutsch und Englisch mit erfundenen Demo-Daten: Debug-Build mit `-screenshotDemo` (`App/Debug/ScreenshotDemo.swift`), Aufnahme per `AppStore/Tools/capture-screenshots.sh`, Gestaltung per `compose-screenshots.swift`.
- Widget liest einen JSON-Auszug (`WidgetSnapshot`) aus dem App-Group-Container statt der Datenbank – bewusst, um geteilten SQLite-Zugriff zwischen Prozessen zu vermeiden.

## Bauen ohne Mac

Cloud-Sessions laufen auf Linux und können kein iOS bauen. Deshalb:

- Jeder Push startet `.github/workflows/ci.yml` (Simulator-Build mit Xcode 27.2, ohne Signatur, dazu die reinen
  Intelligence-Tests per `swift test`). Nach dem Push
  das Ergebnis abwarten und Build-Fehler beheben, bevor die Arbeit als fertig gilt (`gh run watch`,
  `gh run view --log-failed`).
- TestFlight- und App-Store-Builds macht GitHub Actions: `.github/workflows/testflight.yml`, von Hand gestartet
  (Actions → TestFlight → Run workflow; `gh workflow run testflight.yml -f version=1.2.3`). Der Workflow ruft
  `ci_scripts/testflight.sh` auf: archivieren, mit den eigenen Zertifikaten signieren (Repo-Secrets), Signatur prüfen,
  hochladen. Build-Nummer = UTC-Zeit `yyMMddHHmm`. Ist die Version im Projekt schon freigegeben, eine neue
  angeben. Nicht Xcode Cloud: dessen Cloud-Zertifikat scheitert am Umlaut im Kontonamen (ITMS-90035).
  `ci_scripts/ci_post_clone.sh` schreibt weiterhin `Config/Local.xcconfig` mit der Team-ID.
- Getestet wird über TestFlight (Release-Build, CloudKit **Production**). Neue Record-Typen oder Felder müssen in
  der CloudKit Console nach Production deployt werden – in der Zusammenfassung ausdrücklich darauf hinweisen.
