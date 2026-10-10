#if DEBUG
import FeedCore
import Intelligence
import Storage
import SwiftUI

/// Feste Demo-Daten für die App-Store-Screenshots: erfundene Quellen und Artikel, gezeichnete Bilder, kein Netz.
///
/// Start mit `-screenshotDemo`, dazu optional `-demoDesign calm|vivid` und
/// `-demoScreen briefing|forYou|reader|readerForYou|topics|topicsReader|saved|welcome|design|interests`. Nur in Debug-Builds.
enum ScreenshotDemo {
    static var isActive: Bool { ProcessInfo.processInfo.arguments.contains("-screenshotDemo") }
    static var screen: String { isActive ? UserDefaults.standard.string(forKey: "demoScreen") ?? "briefing" : "" }

    static let generatedAt = Date.now.addingTimeInterval(-8 * 60)

    static let interests = ["news", "climate", "tech", "selfhosting", "science", "space", "photo", "bike", "cooking"]
    static let onboardingInterests: Set<String> = ["news", "tech", "selfhosting", "space", "photo", "cooking", "bike"]

    static func makeModel() -> AppModel {
        let suite = "ScreenshotDemo"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        let onboarding = ["welcome", "design", "interests"].contains(screen)
        defaults.set(UserDefaults.standard.string(forKey: "demoDesign") ?? AppDesign.calm.rawValue, forKey: AppModel.Keys.design)
        defaults.set(!onboarding, forKey: AppModel.Keys.onboarding)
        defaults.set(onboarding ? [] : interests, forKey: AppModel.Keys.interests)
        defaults.set(Date.now, forKey: AppModel.Keys.lastRefresh)
        defaults.set(Date.now, forKey: AppModel.Keys.lastHygiene)

        let database = try! AppDatabase.inMemory()
        let model = AppModel(database: database, catalog: AppModel.loadCatalog(), defaults: defaults)
        let images = renderImages()
        Task {
            guard let ids = try? await seed(database, images: images) else { return }
            switch screen {
            case "reader": model.pendingArticleID = ids[readerTitle]
            case "readerForYou", "topicsReader": model.pendingArticleID = ids[forYouReaderTitle]
            default: break
            }
        }
        return model
    }

    // MARK: - Inhalte

    private struct DemoSource {
        let key: String
        let title: String
        let category: String
        var role: SourceRole = .interest
        var velocity: Velocity = .article
    }

    private static let sources = [
        DemoSource(key: "morgenecho", title: "Morgenecho", category: "news", role: .overview, velocity: .news),
        DemoSource(key: "tageslage", title: "Tageslage", category: "news", role: .overview, velocity: .news),
        DemoSource(key: "weltblick", title: "Weltblick", category: "news", role: .overview, velocity: .news),
        DemoSource(key: "zeitgeschehen", title: "Zeitgeschehen", category: "news", role: .overview, velocity: .news),
        DemoSource(key: "nachrichtenwerk", title: "Nachrichtenwerk", category: "news", role: .overview, velocity: .news),
        DemoSource(key: "bitwerk", title: "Bitwerk", category: "tech"),
        DemoSource(key: "homelab", title: "Homelab-Notizen", category: "selfhosting", velocity: .essay),
        DemoSource(key: "kuechenzettel", title: "Küchenzettel", category: "cooking", velocity: .evergreen),
        DemoSource(key: "sternwarte", title: "Sternwarte", category: "space"),
        DemoSource(key: "kettenblatt", title: "Kettenblatt", category: "bike", velocity: .essay),
        DemoSource(key: "lichtwerk", title: "Lichtwerk", category: "photo", velocity: .essay),
        DemoSource(key: "klimadaten", title: "Klimadaten", category: "climate"),
        DemoSource(key: "forscherdrang", title: "Forscherdrang", category: "science"),
    ]

    private struct DemoArticle {
        let source: String
        let title: String
        var excerpt: String?
        var image: String?
        /// Minuten vor jetzt; negativ heißt: längst abgelaufen (Archiv).
        var age: Int
        var section: BriefingSection?
        var reason: BriefingReason?
        var story: String?
        var saved = false
        var expired = false
    }

    /// Bilder: SF Symbol auf Verlauf – Name → (Symbol, Farbe oben links, Farbe unten rechts).
    private static let art: [String: (String, UInt32, UInt32)] = [
        "nachtzug": ("tram.fill", 0x1E2A78, 0x7B4DFF),
        "solar": ("sun.max.fill", 0xFF8A3D, 0xFFC93D),
        "vogel": ("bird.fill", 0x00A3A3, 0x2F80ED),
        "bibliothek": ("books.vertical.fill", 0x1FA35B, 0x0E7C66),
        "backup": ("externaldrive.fill.badge.checkmark", 0x2F3A4F, 0x5B6CFF),
        "komet": ("moon.stars.fill", 0x241A5C, 0xE8367A),
        "kuerbis": ("fork.knife", 0xE0700F, 0xC2410C),
        "chip": ("cpu.fill", 0x5B6CFF, 0x8B5CF6),
        "rad": ("bicycle", 0x1FA35B, 0x00A3A3),
        "foto": ("camera.fill", 0xFFB36B, 0xFF6F91),
        "schlaf": ("bed.double.fill", 0x3A2A6B, 0x5B6CFF),
        "laptop": ("laptopcomputer", 0x4B5563, 0x2F80ED),
        "waerme": ("heat.waves", 0xD9480F, 0xE8367A),
        "brot": ("birthday.cake.fill", 0xC08A3E, 0x8A5A2B),
        "jupiter": ("globe.americas.fill", 0xE0A100, 0xD9480F),
        "cloud": ("photo.stack.fill", 0x0E7C66, 0x2F80ED),
    ]

    private static let topStoryArt: Set<String> = ["nachtzug", "solar", "vogel", "bibliothek"]

    private static let articles: [DemoArticle] = [
        // Das Wichtigste
        DemoArticle(source: "morgenecho", title: "Neue Nachtzüge verbinden ab Dezember zwölf Städte in Europa",
                    excerpt: "Schlafwagen statt Flughafen: Von Hamburg bis Rom sollen bald jede Nacht moderne Züge mit Einzelabteilen fahren.",
                    image: "nachtzug", age: 38, section: .topStories, reason: .sourcesReporting(5), story: "nachtzug"),
        DemoArticle(source: "tageslage", title: "Sonne und Wind liefern erstmals mehr als die Hälfte des Stroms",
                    excerpt: "Der September brachte einen Rekord bei den erneuerbaren Energien – und die niedrigsten Großhandelspreise seit Jahren.",
                    image: "solar", age: 64, section: .topStories, reason: .sourcesReporting(4), story: "solar"),
        DemoArticle(source: "weltblick", title: "Wie Zugvögel das Magnetfeld der Erde sehen können",
                    excerpt: "Ein Forschungsteam hat erstmals beobachtet, welches Molekül im Auge der Vögel als Kompass dient.",
                    image: "vogel", age: 95, section: .topStories, reason: .sourcesReporting(3), story: "vogel"),
        DemoArticle(source: "nachrichtenwerk", title: "Immer mehr Städte öffnen ihre Bibliotheken auch sonntags",
                    excerpt: "Lesen, lernen, arbeiten: Ein Modellprojekt in zwanzig Städten wird nach großem Andrang verlängert.",
                    image: "bibliothek", age: 130, section: .topStories, reason: .sourcesReporting(2), story: "bibliothek"),

        // Weitere Artikel derselben Geschichten
        DemoArticle(source: "tageslage", title: "Zwölf Ziele, ein Fahrplan: Das Nachtzug-Netz wächst", age: 50, story: "nachtzug"),
        DemoArticle(source: "weltblick", title: "Europas Nachtzüge erleben ein Comeback", age: 72, story: "nachtzug"),
        DemoArticle(source: "nachrichtenwerk", title: "Mit dem Schlafwagen nach Rom: Was das neue Angebot kostet", age: 80, story: "nachtzug"),
        DemoArticle(source: "kettenblatt", title: "Nachtzüge nehmen künftig mehr Fahrräder mit", age: 110, story: "nachtzug"),
        DemoArticle(source: "morgenecho", title: "Rekordmonat für Solarstrom", age: 70, story: "solar"),
        DemoArticle(source: "klimadaten", title: "Mehr als die Hälfte: Was hinter den Zahlen zum Solarstrom steckt", age: 90, story: "solar"),
        DemoArticle(source: "zeitgeschehen", title: "Strom aus Sonne und Wind so günstig wie lange nicht", age: 100, story: "solar"),
        DemoArticle(source: "forscherdrang", title: "Der Kompass im Vogelauge", age: 120, story: "vogel"),
        DemoArticle(source: "morgenecho", title: "Rätsel um den Orientierungssinn der Zugvögel gelöst?", age: 140, story: "vogel"),
        DemoArticle(source: "zeitgeschehen", title: "Sonntags in die Bücherei: Modellprojekt wird verlängert", age: 150, story: "bibliothek"),

        // Für dich
        DemoArticle(source: "homelab", title: "Die 3-2-1-Regel im Heimnetz: Backups, die wirklich funktionieren",
                    excerpt: "Drei Kopien, zwei Medien, eine außer Haus – so setzt du das mit einem kleinen Server und wenig Aufwand um.",
                    image: "backup", age: 55, section: .forYou, reason: .matchesInterest("Self-Hosting"), saved: true),
        DemoArticle(source: "sternwarte", title: "Komet am Abendhimmel: Wann und wo du ihn diese Woche siehst",
                    excerpt: "Am besten kurz nach Sonnenuntergang im Westen. Ein Fernglas hilft, nötig ist es aber nicht.",
                    image: "komet", age: 25, section: .forYou, reason: .matchesInterest("Weltraum")),
        DemoArticle(source: "kuechenzettel", title: "Kürbis-Risotto in 30 Minuten – ganz ohne ständiges Rühren",
                    excerpt: "Der Trick liegt im Ofen: So wird das Risotto cremig, während du dich um etwas anderes kümmerst.",
                    image: "kuerbis", age: 180, section: .forYou, reason: .matchesInterest("Kochen")),
        DemoArticle(source: "bitwerk", title: "Kleine Sprachmodelle laufen jetzt flüssig direkt auf dem Smartphone",
                    excerpt: "Ohne Cloud und ohne Wartezeit: Was die neuen On-Device-Modelle können – und wo sie noch scheitern.",
                    image: "chip", age: 75, section: .forYou, reason: .frequentlyRead),
        DemoArticle(source: "kettenblatt", title: "Herbsttour: Fünf Flussradwege für ein langes Wochenende",
                    excerpt: "Flach, gut ausgeschildert und mit Bahnhof in der Nähe – ideal für die letzten warmen Tage.",
                    image: "rad", age: 240, section: .forYou, reason: .matchesReading),
        DemoArticle(source: "lichtwerk", title: "Goldene Stunde im Herbst: So gelingen Fotos mit dem Handy",
                    excerpt: "Gegenlicht, Nebel und bunte Blätter: Fünf Einstellungen, die den Unterschied machen.",
                    image: "foto", age: 300, section: .forYou, reason: .matchesInterest("Fotografie"), saved: true),
        DemoArticle(source: "forscherdrang", title: "Warum wir nach dem Urlaub so schlecht schlafen – und was hilft",
                    excerpt: "Der „Erste-Nacht-Effekt“ ist gut erforscht. Mit ein paar Kniffen gewöhnt sich das Gehirn schneller um.",
                    image: "schlaf", age: 12, section: .forYou, reason: .fresh),
        DemoArticle(source: "bitwerk", title: "Reparierbar statt verklebt: Laptops mit austauschbarem Speicher kehren zurück",
                    excerpt: "Mehrere Hersteller setzen wieder auf Module statt verlöteter Chips. Ein Überblick.",
                    image: "laptop", age: 200, section: .forYou, reason: .matchesInterest("Tech")),
        DemoArticle(source: "klimadaten", title: "Wärmepumpe im Altbau: Was die Messdaten aus 300 Häusern zeigen",
                    excerpt: "Die Auswertung räumt mit einigen Mythen auf – und zeigt, worauf es bei der Planung ankommt.",
                    image: "waerme", age: 360, section: .forYou, reason: .highlight),
        DemoArticle(source: "homelab", title: "Eigener Fotospeicher statt Cloud: Ein Erfahrungsbericht nach einem Jahr",
                    excerpt: "Was gut lief, was nervte und warum ich trotzdem nicht zurück will.",
                    image: "cloud", age: 420, section: .forYou, reason: .matchesInterest("Self-Hosting")),
        DemoArticle(source: "kuechenzettel", title: "Sauerteig für Ungeduldige: Brot mit 15 Minuten Arbeit",
                    excerpt: "Der Teig ruht über Nacht im Kühlschrank, am Morgen geht es direkt in den Ofen.",
                    image: "brot", age: 480, section: .forYou, reason: .matchesInterest("Kochen"), saved: true),
        DemoArticle(source: "sternwarte", title: "Neue Aufnahmen zeigen Eisvulkane auf einem Jupitermond",
                    excerpt: "Die Bilder der Raumsonde sind die schärfsten, die es bisher von der Oberfläche gibt.",
                    image: "jupiter", age: 520, section: .forYou, reason: .matchesInterest("Weltraum"), saved: true),

        // Weitere
        DemoArticle(source: "morgenecho", title: "Goldener Oktober: Bis zu 22 Grad zum Wochenende", age: 150, section: .more),
        DemoArticle(source: "morgenecho", title: "Stadtrat beschließt mehr Grün für Innenhöfe", age: 230, section: .more),
        DemoArticle(source: "morgenecho", title: "Museumsnacht lockt so viele Gäste wie nie", age: 280, section: .more),
        DemoArticle(source: "morgenecho", title: "Neue Fähre verbindet die Inseln im Stundentakt", age: 330, section: .more),
        DemoArticle(source: "tageslage", title: "Mehr Menschen fahren mit dem Rad zur Arbeit", age: 160, section: .more),
        DemoArticle(source: "tageslage", title: "Verbraucherschützer warnen vor Abofallen in Apps", age: 260, section: .more),
        DemoArticle(source: "tageslage", title: "Tafeln suchen Helferinnen und Helfer", age: 390, section: .more),
        DemoArticle(source: "bitwerk", title: "Fünf E-Reader im Vergleich", age: 290, section: .more),
        DemoArticle(source: "bitwerk", title: "Passkeys im Alltag: Wie gut klappt das inzwischen?", age: 410, section: .more),
        DemoArticle(source: "zeitgeschehen", title: "Wohnungsbau zieht wieder an", age: 210, section: .more),
        DemoArticle(source: "zeitgeschehen", title: "Aufsteiger überrascht an der Tabellenspitze", age: 340, section: .more),
        DemoArticle(source: "weltblick", title: "Island meldet Rekordzahl an Polarlichtern", age: 250, section: .more),

        // Archiv
        DemoArticle(source: "homelab", title: "Reverse Proxy einfach erklärt", age: 5 * 1440, saved: true, expired: true),
        DemoArticle(source: "lichtwerk", title: "Nachtfotografie ohne Stativ: Geht das?", age: 6 * 1440, expired: true),
        DemoArticle(source: "kettenblatt", title: "Kettenpflege in fünf Minuten", age: 8 * 1440, expired: true),
        DemoArticle(source: "sternwarte", title: "Die Sternbilder des Herbstes", age: 9 * 1440, expired: true),
        DemoArticle(source: "bitwerk", title: "Was taugen Mesh-Router für die Altbauwohnung?", age: 4 * 1440, expired: true),
    ]

    /// Die Artikel für die Reader-Screenshots – mit Volltext und „Kurz gesagt“.
    private static let readerTitle = "Neue Nachtzüge verbinden ab Dezember zwölf Städte in Europa"
    private static let forYouReaderTitle = "Die 3-2-1-Regel im Heimnetz: Backups, die wirklich funktionieren"

    private struct FullText {
        let author: String
        let summary: String
        let content: String
    }

    private static var fullTexts: [String: FullText] {
        [
            readerTitle: FullText(author: "Lena Hartmann", summary: readerSummary, content: readerContent),
            forYouReaderTitle: FullText(author: "Jonas Weber", summary: backupSummary, content: backupContent),
        ]
    }

    private static let backupSummary = """
        Die 3-2-1-Regel sieht drei Kopien der eigenen Daten auf zwei verschiedenen Medien vor, eine davon außer Haus. \
        Im Heimnetz lässt sich das mit einem kleinen Server, einer externen Festplatte und einem verschlüsselten \
        Speicher bei Freunden oder einem Anbieter umsetzen. Entscheidend ist, dass die Sicherungen automatisch laufen \
        und regelmäßig getestet werden.
        """

    private static let backupContent = """
        <p>Festplatten gehen kaputt, Laptops werden gestohlen, und manchmal löscht man einfach den falschen Ordner. \
        Gegen all das hilft eine alte Faustregel aus der IT: drei Kopien, zwei Medien, eine außer Haus.</p>
        <h2>Drei Kopien</h2>
        <p>Neben dem Original auf dem Rechner oder Server gibt es zwei Sicherungen. Fällt eine aus, bleibt immer \
        noch eine zweite. Bei mir läuft das Original auf einem kleinen, sparsamen Heimserver.</p>
        <h2>Zwei Medien</h2>
        <p>Die erste Sicherung landet jede Nacht auf einer externen Festplatte. Ein anderes Medium schützt davor, dass \
        ein Fehler – etwa ein defekter Controller – alle Kopien auf einmal trifft.</p>
        <h2>Eine außer Haus</h2>
        <p>Die zweite Sicherung geht verschlüsselt an einen anderen Ort: zu Freunden, zur Familie oder zu einem \
        Speicheranbieter. So übersteht sie auch einen Wasserschaden oder Einbruch.</p>
        <p>Das Wichtigste aber: Sicherungen müssen automatisch laufen und regelmäßig getestet werden. Ein Backup, das \
        sich nicht zurückspielen lässt, ist keines. Einmal im Monat stelle ich deshalb probehalber einen Ordner wieder her.</p>
        """

    private static let readerSummary = """
        Ab Dezember fahren neue Nachtzüge jede Nacht zwischen zwölf europäischen Städten, darunter Hamburg, Wien, \
        Amsterdam und Rom. Die Züge bieten Einzelabteile mit eigener Dusche, aber auch günstige Liegeplätze. \
        Tickets sollen ab 49 Euro kosten und ab Anfang November buchbar sein. Fahrgastverbände loben das Angebot, \
        wünschen sich aber mehr Verbindungen nach Osteuropa.
        """

    private static let readerContent = """
        <p>Wer abends in Hamburg einsteigt, soll am nächsten Morgen ausgeschlafen in Wien, Amsterdam oder Rom ankommen: \
        Ab dem Fahrplanwechsel im Dezember fahren neue Nachtzüge jede Nacht zwischen zwölf europäischen Städten. \
        Die Betreiber setzen dabei auf eine komplett neue Fahrzeuggeneration.</p>
        <p>Herzstück sind kleine Einzelabteile, sogenannte Mini-Kabinen, mit eigenem Schloss, Leselicht und Steckdose. \
        Daneben gibt es klassische Liegewagen mit vier oder sechs Plätzen sowie Schlafwagenabteile mit eigener Dusche \
        und Toilette.</p>
        <h2>Preise ab 49 Euro</h2>
        <p>Ein Platz im Liegewagen soll ab 49 Euro kosten, eine Mini-Kabine ab 79 Euro. Die Tickets werden ab Anfang \
        November buchbar sein, früh Buchende bekommen die günstigsten Preise. Fahrräder können auf allen Verbindungen \
        mitgenommen werden, allerdings nur mit Reservierung.</p>
        <p>„Wir sehen seit Jahren, dass die Nachfrage nach Nachtzügen stärker wächst als das Angebot“, sagt eine \
        Sprecherin des Betreibers. Auf mehreren Strecken seien die bisherigen Züge in der Hauptsaison wochenlang \
        ausgebucht gewesen.</p>
        <h2>Lob und Wünsche</h2>
        <p>Fahrgastverbände begrüßen den Ausbau. Mit den neuen Verbindungen werde der Zug auch auf langen Strecken \
        zu einer echten Alternative zum Flugzeug. Gleichzeitig wünschen sie sich mehr Verbindungen nach Osteuropa \
        und eine bessere Abstimmung der Fahrpläne über Ländergrenzen hinweg.</p>
        <p>Die erste Fahrt ist für den 14. Dezember geplant. Bis zum Sommer sollen weitere Ziele hinzukommen, \
        darunter Kopenhagen und Barcelona.</p>
        """

    // MARK: - Englisch

    /// Läuft die App auf Englisch, bekommen Quellen und Artikel englische Namen und Texte.
    private static var isEnglish: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true }

    private static let englishSourceTitles = [
        "morgenecho": "Morning Echo", "tageslage": "Daily Ledger", "weltblick": "Worldview",
        "zeitgeschehen": "Front Page", "nachrichtenwerk": "Newsdesk", "bitwerk": "Bitworks",
        "homelab": "Homelab Notes", "kuechenzettel": "Pantry Notes", "sternwarte": "Stargazer",
        "kettenblatt": "Chainring", "lichtwerk": "Lightworks", "klimadaten": "Climate Ledger",
        "forscherdrang": "Curious Minds",
    ]

    /// Deutscher Titel → englischer Titel und Auszug.
    private static let englishArticles: [String: (title: String, excerpt: String?)] = [
        "Neue Nachtzüge verbinden ab Dezember zwölf Städte in Europa": ("New night trains will link twelve European cities from December",
            "Sleeper cars instead of airports: modern trains with private cabins are set to run every night from Hamburg to Rome."),
        "Sonne und Wind liefern erstmals mehr als die Hälfte des Stroms": ("Sun and wind supply more than half of all power for the first time",
            "September brought a record for renewables – and the lowest wholesale prices in years."),
        "Wie Zugvögel das Magnetfeld der Erde sehen können": ("How migratory birds can see Earth’s magnetic field",
            "Researchers have observed for the first time which molecule in birds’ eyes works as a compass."),
        "Immer mehr Städte öffnen ihre Bibliotheken auch sonntags": ("More and more cities open their libraries on Sundays",
            "Read, learn, work: a pilot project in twenty cities is being extended after huge demand."),
        "Zwölf Ziele, ein Fahrplan: Das Nachtzug-Netz wächst": ("Twelve destinations, one timetable: the night train network grows", nil),
        "Europas Nachtzüge erleben ein Comeback": ("Europe’s night trains are making a comeback", nil),
        "Mit dem Schlafwagen nach Rom: Was das neue Angebot kostet": ("By sleeper to Rome: what the new service costs", nil),
        "Nachtzüge nehmen künftig mehr Fahrräder mit": ("Night trains will carry more bikes", nil),
        "Rekordmonat für Solarstrom": ("A record month for solar power", nil),
        "Mehr als die Hälfte: Was hinter den Zahlen zum Solarstrom steckt": ("More than half: what’s behind the solar numbers", nil),
        "Strom aus Sonne und Wind so günstig wie lange nicht": ("Solar and wind power cheaper than it’s been in years", nil),
        "Der Kompass im Vogelauge": ("The compass in a bird’s eye", nil),
        "Rätsel um den Orientierungssinn der Zugvögel gelöst?": ("Has the mystery of bird navigation been solved?", nil),
        "Sonntags in die Bücherei: Modellprojekt wird verlängert": ("Sunday at the library: pilot project extended", nil),
        "Die 3-2-1-Regel im Heimnetz: Backups, die wirklich funktionieren": ("The 3-2-1 rule at home: backups that actually work",
            "Three copies, two media, one off-site – here’s how to do it with a small server and little effort."),
        "Komet am Abendhimmel: Wann und wo du ihn diese Woche siehst": ("A comet in the evening sky: when and where to see it this week",
            "Look west shortly after sunset. Binoculars help, but you won’t need them."),
        "Kürbis-Risotto in 30 Minuten – ganz ohne ständiges Rühren": ("Pumpkin risotto in 30 minutes – no constant stirring",
            "The trick is the oven: the risotto turns creamy while you get on with something else."),
        "Kleine Sprachmodelle laufen jetzt flüssig direkt auf dem Smartphone": ("Small language models now run smoothly right on your phone",
            "No cloud, no waiting: what the new on-device models can do – and where they still fall short."),
        "Herbsttour: Fünf Flussradwege für ein langes Wochenende": ("Autumn rides: five riverside bike routes for a long weekend",
            "Flat, well signposted and close to a train station – perfect for the last warm days."),
        "Goldene Stunde im Herbst: So gelingen Fotos mit dem Handy": ("Golden hour in autumn: great photos with your phone",
            "Backlight, fog and colorful leaves: five settings that make the difference."),
        "Warum wir nach dem Urlaub so schlecht schlafen – und was hilft": ("Why we sleep so badly after a vacation – and what helps",
            "The “first-night effect” is well researched. A few tricks help your brain adjust faster."),
        "Reparierbar statt verklebt: Laptops mit austauschbarem Speicher kehren zurück": ("Repairable, not glued: laptops with replaceable storage are back",
            "Several manufacturers are switching back to modules instead of soldered chips. An overview."),
        "Wärmepumpe im Altbau: Was die Messdaten aus 300 Häusern zeigen": ("Heat pumps in old houses: what data from 300 homes shows",
            "The analysis busts a few myths – and shows what matters when planning."),
        "Eigener Fotospeicher statt Cloud: Ein Erfahrungsbericht nach einem Jahr": ("My own photo library instead of the cloud: one year in",
            "What went well, what was annoying and why I’m not going back."),
        "Sauerteig für Ungeduldige: Brot mit 15 Minuten Arbeit": ("Sourdough for the impatient: bread with 15 minutes of work",
            "The dough rests overnight in the fridge and goes straight into the oven in the morning."),
        "Neue Aufnahmen zeigen Eisvulkane auf einem Jupitermond": ("New images reveal ice volcanoes on a moon of Jupiter",
            "The probe’s pictures are the sharpest ever taken of its surface."),
        "Goldener Oktober: Bis zu 22 Grad zum Wochenende": ("Golden October: up to 22 degrees this weekend", nil),
        "Stadtrat beschließt mehr Grün für Innenhöfe": ("City council approves more green courtyards", nil),
        "Museumsnacht lockt so viele Gäste wie nie": ("Museum night draws record crowds", nil),
        "Neue Fähre verbindet die Inseln im Stundentakt": ("New ferry links the islands every hour", nil),
        "Mehr Menschen fahren mit dem Rad zur Arbeit": ("More people are cycling to work", nil),
        "Verbraucherschützer warnen vor Abofallen in Apps": ("Consumer advocates warn of subscription traps in apps", nil),
        "Tafeln suchen Helferinnen und Helfer": ("Food banks are looking for volunteers", nil),
        "Fünf E-Reader im Vergleich": ("Five e-readers compared", nil),
        "Passkeys im Alltag: Wie gut klappt das inzwischen?": ("Passkeys in everyday life: how well do they work now?", nil),
        "Wohnungsbau zieht wieder an": ("Housing construction picks up again", nil),
        "Aufsteiger überrascht an der Tabellenspitze": ("Promoted side surprises at the top of the table", nil),
        "Island meldet Rekordzahl an Polarlichtern": ("Iceland reports a record number of auroras", nil),
        "Reverse Proxy einfach erklärt": ("Reverse proxies, simply explained", nil),
        "Nachtfotografie ohne Stativ: Geht das?": ("Night photography without a tripod: can it work?", nil),
        "Kettenpflege in fünf Minuten": ("Chain care in five minutes", nil),
        "Die Sternbilder des Herbstes": ("The constellations of autumn", nil),
        "Was taugen Mesh-Router für die Altbauwohnung?": ("Are mesh routers worth it for an old apartment?", nil),
    ]

    private static var englishFullTexts: [String: FullText] {
        [
            readerTitle: FullText(author: "Emma Hartley", summary: """
                Starting in December, new night trains will run every night between twelve European cities, including \
                Hamburg, Vienna, Amsterdam and Rome. The trains offer private cabins with their own shower as well as \
                affordable couchettes. Tickets are set to start at €49 and go on sale in early November. Passenger \
                groups welcome the service but would like more connections to Eastern Europe.
                """, content: """
                <p>Board in Hamburg in the evening and wake up rested in Vienna, Amsterdam or Rome: from the December \
                timetable change, new night trains will run every night between twelve European cities. The operators \
                are relying on an entirely new generation of trains.</p>
                <p>The highlight are small private compartments, so-called mini cabins, with their own lock, reading \
                light and power outlet. There are also classic couchette cars with four or six berths and sleeper \
                compartments with their own shower and toilet.</p>
                <h2>Fares from €49</h2>
                <p>A couchette berth is set to cost from €49, a mini cabin from €79. Tickets go on sale in early \
                November, and early bookers get the lowest fares. Bikes can be taken on all routes, but only with a \
                reservation.</p>
                <p>“For years we have seen demand for night trains grow faster than supply,” says a spokeswoman for \
                the operator. On several routes, the previous trains were booked out for weeks during peak season.</p>
                <h2>Praise and wishes</h2>
                <p>Passenger groups welcome the expansion. With the new connections, the train becomes a real \
                alternative to flying even on long routes. At the same time, they would like more connections to \
                Eastern Europe and better coordinated timetables across borders.</p>
                <p>The first trip is planned for December 14. More destinations, including Copenhagen and Barcelona, \
                are to follow by summer.</p>
                """),
            forYouReaderTitle: FullText(author: "Jonah Weber", summary: """
                The 3-2-1 rule calls for three copies of your data on two different media, with one of them off-site. \
                At home, a small server, an external drive and encrypted storage with friends or a provider are enough \
                to put it into practice. What matters most is that backups run automatically and are tested regularly.
                """, content: """
                <p>Hard drives fail, laptops get stolen, and sometimes you simply delete the wrong folder. An old IT \
                rule of thumb protects against all of it: three copies, two media, one off-site.</p>
                <h2>Three copies</h2>
                <p>Besides the original on your computer or server, there are two backups. If one fails, you still \
                have the other. My original lives on a small, energy-efficient home server.</p>
                <h2>Two media</h2>
                <p>The first backup goes to an external drive every night. A different medium protects you from a \
                single fault – say, a broken controller – hitting all copies at once.</p>
                <h2>One off-site</h2>
                <p>The second backup goes, encrypted, to another place: to friends, family or a storage provider. That \
                way it survives water damage or a burglary too.</p>
                <p>Most important of all: backups have to run automatically and be tested regularly. A backup you can’t \
                restore isn’t a backup. That’s why I restore a test folder once a month.</p>
                """),
        ]
    }

    // MARK: - Füllen

    /// - Returns: Artikel-IDs nach deutschem Titel.
    private static func seed(_ database: AppDatabase, images: [String: URL]) async throws -> [String: Int64] {
        var sourceIDs: [String: Int64] = [:]
        var sourceList: [Source] = []
        for demo in sources {
            let site = URL(string: "https://\(demo.key).example")!
            let source = try await database.insertSource(Source(
                feedURL: site.appending(path: "feed"),
                siteURL: site,
                title: isEnglish ? englishSourceTitles[demo.key] ?? demo.title : demo.title,
                role: demo.role,
                velocity: demo.velocity,
                lastFetchedAt: .now,
                category: demo.category
            ))
            sourceIDs[demo.key] = source.id
            sourceList.append(source)
        }

        let now = Date.now
        var records: [Article] = []
        for (index, demo) in articles.enumerated() {
            let site = URL(string: "https://\(demo.source).example")!
            let published = now.addingTimeInterval(-Double(demo.age) * 60)
            let fullText = (isEnglish ? englishFullTexts : fullTexts)[demo.title]
            let english = isEnglish ? englishArticles[demo.title] : nil
            let title = english?.title ?? demo.title
            let excerpt = (isEnglish ? english?.excerpt : demo.excerpt)
                ?? (isEnglish ? "\(title). More in the article." : "\(title). Mehr dazu im Artikel.")
            records.append(Article(
                sourceID: sourceIDs[demo.source]!,
                guid: "demo-\(index)",
                url: site.appending(path: "artikel/\(index)"),
                title: title,
                author: fullText?.author,
                excerpt: excerpt,
                content: fullText?.content ?? "<p>\(excerpt)</p>",
                imageURL: demo.image.flatMap { images[$0] },
                wordCount: 450,
                publishedAt: published,
                fetchedAt: published,
                expiresAt: demo.expired ? published.addingTimeInterval(86400) : now.addingTimeInterval(2 * 86400),
                isSaved: demo.saved,
                fullTextFetchedAt: now,
                // Mit `-demoSummaryFailures` ohne gespeicherte Zusammenfassung – dann fasst der Reader selbst zusammen.
                summary: ProcessInfo.processInfo.arguments.contains("-demoSummaryFailures") ? nil : fullText?.summary
            ))
        }
        let inserted = try await database.insertNewArticles(records)

        // Geschichten: Artikel mehrerer Quellen zu einem Cluster zusammenfassen.
        var stories: [String: [Int64]] = [:]
        for (demo, article) in zip(articles, inserted) {
            if let story = demo.story, let id = article.id { stories[story, default: []].append(id) }
        }
        try await database.applyClusters(joins: [:], newClusters: Array(stories.values))

        var positions: [BriefingSection: Int] = [:]
        var entries: [BriefingEntry] = []
        for (demo, article) in zip(articles, inserted) {
            guard let section = demo.section, let id = article.id else { continue }
            let position = positions[section, default: 0]
            positions[section] = position + 1
            entries.append(BriefingEntry(
                section: section,
                position: position,
                articleID: id,
                generatedAt: generatedAt,
                reasonKind: demo.reason?.kind,
                // Themennamen wie im übersetzten Katalog („Passt zu Self-Hosting“ / „Matches Self-Hosting“).
                reasonValue: demo.reason?.value.map { Bundle.main.localizedString(forKey: $0, value: $0, table: "Catalog") },
                clusterSize: demo.story.flatMap { stories[$0]?.count } ?? 1
            ))
        }
        try await database.replaceBriefing(with: entries)

        return Dictionary(zip(articles, inserted).compactMap { demo, article in article.id.map { (demo.title, $0) } },
                          uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Bilder

    /// Zeichnet die Artikelbilder einmal in den Cache – `RemoteImage` lädt sie wie Bilder aus dem Netz.
    private static func renderImages() -> [String: URL] {
        let directory = URL.cachesDirectory.appending(path: "ScreenshotDemo", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var urls: [String: URL] = [:]
        for (name, (symbol, from, to)) in art {
            let url = directory.appending(path: "\(name).jpg")
            let art = DemoArt(symbol: symbol, colors: [Color(hex: from), Color(hex: to)], pattern: topStoryArt.contains(name))
            let renderer = ImageRenderer(content: art)
            renderer.scale = 1
            if let data = renderer.uiImage?.jpegData(compressionQuality: 0.9) {
                try? data.write(to: url)
                urls[name] = url
            }
        }
        return urls
    }

    /// Ein Symbol auf Verlauf – für „Das Wichtigste“ als Muster, damit im Karussell nichts hinter dem Text liegt.
    private struct DemoArt: View {
        let symbol: String
        let colors: [Color]
        var pattern = false

        var body: some View {
            ZStack {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(.white.opacity(0.14))
                    .frame(width: 560, height: 560)
                    .offset(x: 300, y: -210)
                Circle()
                    .fill(.white.opacity(0.09))
                    .frame(width: 320, height: 320)
                    .offset(x: -330, y: 230)
                if pattern {
                    VStack(spacing: 46) {
                        ForEach(0..<5) { row in
                            HStack(spacing: 56) {
                                ForEach(0..<8) { _ in
                                    Image(systemName: symbol).font(.system(size: 64, weight: .medium))
                                }
                            }
                            .offset(x: row.isMultiple(of: 2) ? 0 : 60)
                        }
                    }
                    .foregroundStyle(.white.opacity(0.28))
                    .rotationEffect(.degrees(-12))
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 200, weight: .medium))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.2), radius: 24, y: 12)
                }
            }
            .frame(width: 900, height: 600)
            .clipped()
        }
    }
}
#endif
