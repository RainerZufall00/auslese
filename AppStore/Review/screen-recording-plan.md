# Bildschirmaufnahme für das App-Review

Apple verlangt eine Aufnahme auf einem **echten Gerät** mit dem **neuesten iOS**, die **mit dem Start der App beginnt** und den typischen Ablauf zeigt. Konto, nutzergenerierte Inhalte und Bezahlinhalte gibt es in Auslese nicht. Diese Teile entfallen, das steht auch in der Antwort.

Ziel: **2½ bis 4 Minuten**, ohne Schnitt, ruhig getippt. Die App auf **Englisch**, damit das Review-Team alles lesen kann.

## Vorbereitung (einmal, vor der Aufnahme)

1. **iOS aktualisieren:** Einstellungen → Allgemein → Softwareupdate, auf die neueste Version.
2. **Frisch installieren:** Auslese löschen, dann **Build 14 aus TestFlight** installieren. So beginnt die App mit dem Onboarding.
3. **App auf Englisch:** Einstellungen → Apps → Auslese → Sprache → English. Das iPhone selbst bleibt deutsch.
4. **Apple Intelligence einschalten** (Einstellungen → Apple Intelligence & Siri), damit „In Short“ erscheint. Vorher in einem beliebigen Artikel prüfen, dass das Modell geladen ist.
5. **Störungen vermeiden:** Fokus „Nicht stören“ an, damit keine Mitteilungen ins Bild kommen.
6. **WLAN an,** gute Verbindung. Der erste Abruf soll in Sekunden fertig sein.
7. **Bildschirmaufnahme ins Kontrollzentrum** legen (Kontrollzentrum bearbeiten → „Bildschirmaufnahme“). Mikrofon aus.
8. **Einen Durchlauf proben,** dann App wieder löschen und neu aus TestFlight installieren.

## Ablauf der Aufnahme

| # | Was zeigen | Dauer |
|---|---|---|
| 1 | **Aufnahme starten** im Kontrollzentrum, auf dem Home-Bildschirm warten, bis der Countdown vorbei ist. Dann **Auslese-Icon antippen** (der App-Start muss im Video sein). | 5 s |
| 2 | **Willkommen:** kurz stehen lassen („No account, no server, no tracking“), dann „Get Started“. | 5 s |
| 3 | **Design:** „Calm“ antippen, dann wieder „Vivid“ (zeigt den Live-Wechsel), „Continue“. | 8 s |
| 4 | **Interessen:** „News“, „Tech“, „Science“ und „Space“ antippen, „Continue“. | 10 s |
| 5 | **Region:** „Skip“ (oder eine Region wählen, wenn du lokale Nachrichten zeigen willst). | 4 s |
| 6 | **Quellen:** kurz durchscrollen (vorausgewählt, mit Rolle), „Hide Paywalled Articles“ und „Use iCloud“ zeigen, dann „Start Briefing“. | 12 s |
| 7 | **Briefing lädt:** warten, bis „Top Stories“ und „For You“ da sind. Karussell in „Top Stories“ einmal wischen, dann langsam nach unten scrollen. Gründe wie „Matches Tech“ sind sichtbar. | 20 s |
| 8 | **Warum sehe ich das?** Einen Artikel lange drücken, Kontextmenü zeigen, wieder schließen. | 6 s |
| 9 | **Weitere:** ganz unten eine Quelle unter „More“ aufklappen. | 6 s |
| 10 | **Artikel lesen:** einen längeren Artikel öffnen. „In Short“ erscheint oben (kurz warten, bis der Text fertig ist). Etwas scrollen, unten „Also reported by“ zeigen, falls vorhanden. | 25 s |
| 11 | **Merken und Teilen:** Lesezeichen-Knopf oben antippen. Teilen-Knopf antippen und das Teilen-Menü wieder schließen. | 8 s |
| 12 | **Original öffnen:** Globus-Knopf, In-App-Browser kurz zeigen, schließen, zurück zum Briefing. | 10 s |
| 13 | **Themen:** vom linken Rand hereinwischen, ein Thema antippen (z. B. „Tech“), dann wieder „Briefing“. | 10 s |
| 14 | **Saved:** Tab „Saved“, der eben gemerkte Artikel ist da. | 5 s |
| 15 | **Archive:** Tab „Archive“, ein Suchwort eingeben (z. B. „Apple“), Treffer zeigen. Direkt nach der Einrichtung ist das Archiv womöglich noch leer; dann reicht es, die Suche zu zeigen. | 10 s |
| 16 | **Quelle hinzufügen:** Briefing → Zahnrad → „Sources“ → „Add Source“, eine Website eintippen (z. B. `theverge.com`), Feed wird gefunden, „Subscribe“. Zurück und kurz „Transfer Subscriptions“ (OPML) zeigen, ohne etwas zu importieren. | 25 s |
| 17 | **Einstellungen:** durchscrollen: „Appearance“ (Calm/Vivid), „Summaries“ („In Short“ an/aus), „Content“ (Bezahlartikel), „iCloud“ (Backup, Abgleich), „In-App Browser“. Mit „Done“ schließen. | 15 s |
| 18 | **Optional, Widget:** Home-Bildschirm, Briefing-Widget hinzufügen und antippen, damit sich der Artikel öffnet. | 20 s |
| 19 | **Aufnahme beenden** über die rote Anzeige oben links. | – |

## Danach

1. Video in Fotos öffnen und Anfang und Ende kürzen, aber **nicht vor dem App-Start** schneiden.
2. In App Store Connect: App Review → Nachricht → **Antworten**, Text aus `AppStore/Review/reply.txt` einfügen, Platzhalter ausfüllen (iPhone-Modell, iOS-Version, Name) und das Video **anhängen**. Ist es zu groß, auf etwa 3 Minuten kürzen oder als iCloud-Drive-Link teilen.
3. Den Text aus `metadata/review_information/notes.txt` (Platzhalter ausgefüllt) in **App-Review-Informationen → Notizen** einfügen.
4. Erneut zur Prüfung einreichen.
