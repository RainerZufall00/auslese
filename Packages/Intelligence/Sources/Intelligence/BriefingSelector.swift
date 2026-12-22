import Foundation
import Storage

public struct BriefingCandidate: Sendable, Hashable {
    public var articleID: Int64
    public var sourceID: Int64
    public var role: SourceRole
    public var mode: SourceMode
    public var publishedAt: Date
    public var expiresAt: Date
    /// Zentriertes, normiertes Embedding (fehlt, solange der Artikel noch nicht eingebettet ist).
    public var vector: [Float]?
    public var clusterID: Int64?
    /// Anzahl Quellen, die über dieselbe Geschichte berichten (mindestens 1).
    public var clusterSourceCount: Int
    /// Hinter einer Bezahlschranke, für die der Nutzer kein Abo hat.
    public var isPaywalled: Bool
    /// Verlag hinter der Quelle (siehe `Source.publisher`): Zwei Feeds desselben Hauses sind keine zwei Stimmen.
    public var publisher: String
    /// In der Sprache der App geschrieben. Für „Das Wichtigste“ steht dann dieser Bericht vorn – die Tageslage fasst
    /// ihn zusammen, und Übersetzungen des Modells sind fehleranfälliger (Messung 12.12.2026).
    public var inAppLanguage: Bool
    /// Eine der gewählten Hauptquellen (siehe `BriefingConfiguration.mainSourceFeeds`).
    public var isMainSource: Bool
    /// Reiseziel, zu dem die Quelle gehört (siehe `Trip.destination(of:)`): Solche Artikel stehen während der Reise
    /// nur unter „Vor Ort“ und auf der Seite des Reiseziels, sonst gar nicht im Briefing.
    public var travelDestination: String?
    public var isTravel: Bool { travelDestination != nil }
    /// Position im redaktionell sortierten Feed der Quelle (0 = ganz oben, siehe `FeedOrder`); `nil` bei
    /// chronologischen Feeds oder wenn der Artikel nicht mehr im Feed steht.
    public var editorialRank: Int?
    /// Welt, Sport oder Unterhaltung laut Rubrik – auf Reisen keine Nachricht von dort, also nicht in „Vor Ort“.
    public var isNotLocalNews: Bool
    /// Sport oder Unterhaltung laut Rubrik.
    public var isSoftNews: Bool
    /// Eine Meldung aus den Quellen zu Hause über dieses Reiseziel (siehe `PlaceMatcher`) – zählt dann auch für
    /// „Vor Ort“, damit eine kleine Meldung über einen Waldbrand dort nicht untergeht.
    public var aboutDestination: String?

    public init(
        articleID: Int64,
        sourceID: Int64,
        role: SourceRole,
        mode: SourceMode,
        publishedAt: Date,
        expiresAt: Date,
        vector: [Float]? = nil,
        clusterID: Int64? = nil,
        clusterSourceCount: Int = 1,
        isPaywalled: Bool = false,
        publisher: String = "",
        inAppLanguage: Bool = true,
        isMainSource: Bool = false,
        travelDestination: String? = nil,
        editorialRank: Int? = nil,
        isNotLocalNews: Bool = false,
        isSoftNews: Bool = false,
        aboutDestination: String? = nil
    ) {
        self.articleID = articleID
        self.sourceID = sourceID
        self.role = role
        self.mode = mode
        self.publishedAt = publishedAt
        self.expiresAt = expiresAt
        self.vector = vector
        self.clusterID = clusterID
        self.clusterSourceCount = clusterSourceCount
        self.isPaywalled = isPaywalled
        self.publisher = publisher.isEmpty ? "quelle:\(sourceID)" : publisher
        self.inAppLanguage = inAppLanguage
        self.isMainSource = isMainSource
        self.travelDestination = travelDestination
        self.editorialRank = editorialRank
        self.isNotLocalNews = isNotLocalNews
        self.isSoftNews = isSoftNews
        self.aboutDestination = aboutDestination
    }
}

public struct BriefingConfiguration: Sendable, Hashable, Codable {
    /// „Das Wichtigste“: 3–5 Storys.
    public var topStoriesLimit: Int
    /// „Für dich“: Standard 15, einstellbar.
    public var forYouLimit: Int
    /// Höchstens so viele Artikel pro Quelle in „Für dich“.
    public var perSourceLimit: Int
    /// Quellen im Modus „Nur Highlights“ kommen nur mit einem Score in diesem oberen Anteil ins Briefing.
    public var highlightsTopFraction: Double
    /// Maximale Ähnlichkeit zu bereits gewählten Artikeln in „Für dich“ (Vielfalt-Regel).
    public var diversityThreshold: Float
    /// Bezahlartikel gar nicht erst ins Briefing nehmen – außer von Quellen, die sie zeigen dürfen (Abo o. ä.).
    public var hidePaywalled: Bool
    /// Hauptquellen für „Das Wichtigste“ bzw. die Tageslage, als Feed-Adressen (übersteht Backup und Wiederherstellen
    /// auf einem anderen Gerät); `nil` = alle Überblicksquellen. Die Pipeline markiert sie als `isMainSource`.
    public var mainSourceFeeds: Set<URL>?
    /// Tageslage: „Das Wichtigste“ mit je einer Zusammenfassung pro Story (nur mit Apple Intelligence).
    public var showsDailyBriefing: Bool
    /// Urlaubsmodus: die geplante oder laufende Reise.
    public var trip: Trip?
    /// „Vor Ort“: so viele Storys vom Reiseziel.
    public var travelLimit: Int

    public init(
        topStoriesLimit: Int = 5,
        forYouLimit: Int = 15,
        perSourceLimit: Int = 3,
        highlightsTopFraction: Double = 0.1,
        diversityThreshold: Float = 0.8,
        hidePaywalled: Bool = true,
        mainSourceFeeds: Set<URL>? = nil,
        showsDailyBriefing: Bool = true,
        trip: Trip? = nil,
        travelLimit: Int = 5
    ) {
        self.topStoriesLimit = topStoriesLimit
        self.forYouLimit = forYouLimit
        self.perSourceLimit = perSourceLimit
        self.highlightsTopFraction = highlightsTopFraction
        self.diversityThreshold = diversityThreshold
        self.hidePaywalled = hidePaywalled
        self.mainSourceFeeds = mainSourceFeeds
        self.showsDailyBriefing = showsDailyBriefing
        self.trip = trip
        self.travelLimit = travelLimit
    }

    public init(from decoder: any Decoder) throws {
        // Gespeicherte Einstellungen aus Phase 1 enthalten die neuen Felder noch nicht.
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BriefingConfiguration()
        topStoriesLimit = try container.decodeIfPresent(Int.self, forKey: .topStoriesLimit) ?? defaults.topStoriesLimit
        forYouLimit = try container.decodeIfPresent(Int.self, forKey: .forYouLimit) ?? defaults.forYouLimit
        perSourceLimit = try container.decodeIfPresent(Int.self, forKey: .perSourceLimit) ?? defaults.perSourceLimit
        highlightsTopFraction = try container.decodeIfPresent(Double.self, forKey: .highlightsTopFraction) ?? defaults.highlightsTopFraction
        diversityThreshold = try container.decodeIfPresent(Float.self, forKey: .diversityThreshold) ?? defaults.diversityThreshold
        hidePaywalled = try container.decodeIfPresent(Bool.self, forKey: .hidePaywalled) ?? defaults.hidePaywalled
        mainSourceFeeds = try container.decodeIfPresent(Set<URL>.self, forKey: .mainSourceFeeds)
        showsDailyBriefing = try container.decodeIfPresent(Bool.self, forKey: .showsDailyBriefing) ?? defaults.showsDailyBriefing
        trip = try container.decodeIfPresent(Trip.self, forKey: .trip)
        travelLimit = try container.decodeIfPresent(Int.self, forKey: .travelLimit) ?? defaults.travelLimit
    }

    public static let `default` = BriefingConfiguration()
}

/// „Warum sehe ich das?“
public enum BriefingReason: Sendable, Hashable {
    /// „5 Quellen berichten“
    case sourcesReporting(Int)
    /// Aus einer Überblicksquelle.
    case overview
    /// „Passt zu Self-Hosting“
    case matchesInterest(String)
    /// Ähnlich zu dem, was du liest (ohne passende Interessen-Kachel).
    case matchesReading
    /// Diese Quelle liest du oft.
    case frequentlyRead
    /// Gerade erschienen.
    case fresh
    /// Quelle im Modus „Nur Highlights“, dieser Artikel ist herausragend.
    case highlight
    /// Vom Reiseziel, unter „Vor Ort“.
    case travel(Int)
    /// „Oben bei tagesschau“ bzw. „Oben bei 3 Redaktionen“ – steht weit oben in redaktionell sortierten Feeds.
    case leading(Int)
    /// Unter „Vor Ort“, aber aus den Quellen zu Hause: Sie berichten über das Reiseziel.
    case aboutDestination

    public var kind: String {
        switch self {
        case .sourcesReporting: "sourcesReporting"
        case .overview: "overview"
        case .matchesInterest: "matchesInterest"
        case .matchesReading: "matchesReading"
        case .frequentlyRead: "frequentlyRead"
        case .fresh: "fresh"
        case .highlight: "highlight"
        case .travel: "travel"
        case .leading: "leading"
        case .aboutDestination: "aboutDestination"
        }
    }

    public var value: String? {
        switch self {
        case .sourcesReporting(let count), .travel(let count), .leading(let count): String(count)
        case .matchesInterest(let title): title
        default: nil
        }
    }

    public init?(kind: String?, value: String?) {
        switch kind {
        case "sourcesReporting": self = .sourcesReporting(value.flatMap(Int.init) ?? 2)
        case "overview": self = .overview
        case "matchesInterest": self = value.map(BriefingReason.matchesInterest) ?? .matchesReading
        case "matchesReading": self = .matchesReading
        case "frequentlyRead": self = .frequentlyRead
        case "fresh": self = .fresh
        case "highlight": self = .highlight
        case "travel": self = .travel(value.flatMap(Int.init) ?? 1)
        case "leading": self = .leading(value.flatMap(Int.init) ?? 1)
        case "aboutDestination": self = .aboutDestination
        default: return nil
        }
    }
}

public struct BriefingPick: Sendable, Hashable {
    public var articleID: Int64
    public var reason: BriefingReason?
    public var clusterSize: Int

    public init(articleID: Int64, reason: BriefingReason? = nil, clusterSize: Int = 1) {
        self.articleID = articleID
        self.reason = reason
        self.clusterSize = clusterSize
    }
}

public struct BriefingSelection: Sendable, Hashable {
    public var topStories: [BriefingPick]
    /// „Vor Ort“ – nur während einer Reise.
    public var travel: [BriefingPick]
    public var forYou: [BriefingPick]
    public var more: [BriefingPick]

    public init(topStories: [BriefingPick] = [], travel: [BriefingPick] = [], forYou: [BriefingPick] = [], more: [BriefingPick] = []) {
        self.topStories = topStories
        self.travel = travel
        self.forYou = forYou
        self.more = more
    }

    public func entries(generatedAt: Date) -> [BriefingEntry] {
        let sections: [(BriefingSection, [BriefingPick])] = [(.topStories, topStories), (.travel, travel), (.forYou, forYou), (.more, more)]
        return sections
            .flatMap { section, picks in picks.map { (section, $0) } }
            .enumerated()
            .map { position, pair in
                BriefingEntry(
                    section: pair.0,
                    position: position,
                    articleID: pair.1.articleID,
                    generatedAt: generatedAt,
                    reasonKind: pair.1.reason?.kind,
                    reasonValue: pair.1.reason?.value,
                    clusterSize: pair.1.clusterSize
                )
            }
    }
}

/// Stellt das Briefing zusammen – eine reine Funktion über gerankte Kandidaten.
public enum BriefingSelector {
    public struct Context: Sendable {
        public var signals: Ranker.Signals
        /// Zentrierte Embeddings der Interessen-Kacheln, für Begründungen wie „Passt zu Tech“.
        public var interestSeeds: [(title: String, vector: [Float])]

        public init(signals: Ranker.Signals = Ranker.Signals(), interestSeeds: [(title: String, vector: [Float])] = []) {
            self.signals = signals
            self.interestSeeds = interestSeeds
        }
    }

    /// Unter dieser Ähnlichkeit gilt eine Interessen-Kachel nicht als passende Begründung.
    static let seedMatchThreshold: Float = 0.2
    /// Nach dieser Zeit ohne neuen Bericht zählt eine Geschichte für „Das Wichtigste“ nur noch halb.
    static let importanceHalfLife: TimeInterval = 12 * 3600
    /// Gewicht eines Verlags ohne Überblicksquelle: Sechs Apple-Blogs machen keine Weltnachricht.
    static let specialistWeight = 0.25
    /// Bis hierhin füllen Einzelmeldungen „Das Wichtigste“ auf – an ruhigen Tagen und solange es noch keine Cluster gibt.
    static let minimumTopStories = 3

    public static func select(
        _ candidates: [BriefingCandidate],
        configuration: BriefingConfiguration = .default,
        context: Context = Context(),
        now: Date = .now
    ) -> BriefingSelection {
        let isTraveling = configuration.trip?.isActive(at: now) ?? false
        let shown = candidates.filter { $0.expiresAt > now && !(configuration.hidePaywalled && $0.isPaywalled) }
        let alive = shown.filter { !$0.isTravel }
        let ranked = Ranker.rank(alive, signals: context.signals, now: now)
        var usedClusters: Set<Int64> = []

        // „Das Wichtigste“: Geschichten mit mindestens einem Artikel aus einer Überblicksquelle (bzw. einer der
        // gewählten Hauptquellen), sortiert nach Wichtigkeit (siehe `importance`) – bewusst nicht nach Interesse.
        // Worüber mehrere Quellen berichten, kommt bis zum Limit hinein; Einzelmeldungen nur, bis es
        // `minimumTopStories` sind. Sonst stünde oben, was zufällig zuletzt erschien.
        // Ausgeblendete Bezahlartikel zeigen wir nicht, berichtet haben ihre Verlage trotzdem.
        let reports = Dictionary(grouping: candidates.filter { $0.expiresAt > now && !$0.isTravel }, by: storyKey)
        let isLead = leadFilter(alive: alive)
        // Sortieren Redaktionen ihre Feeds wie eine Startseite, entscheiden sie, was wichtig ist: Was bei mehreren weit
        // oben steht, kommt zuerst (`editorialScore`). Wie viele Verlage berichten, gibt nur noch den Ausschlag.
        // Sonst – ohne solche Feeds – zählt wie bisher, wie viele Verlage berichten.
        let leads = alive.filter(isLead)
        let isEditorial = leads.contains { $0.editorialRank != nil }
        let overviewStories = Dictionary(grouping: leads, by: storyKey)
            .map { key, members in importance(of: reports[key] ?? members, overview: members, now: now) }
            .filter { !isEditorial || $0.editorial > 0 }
            .sorted { lhs, rhs in
                let left = isEditorial ? lhs.editorial + consensusBonus * Double(min(lhs.publishers - 1, 4)) : lhs.score
                let right = isEditorial ? rhs.editorial + consensusBonus * Double(min(rhs.publishers - 1, 4)) : rhs.score
                return (left, lhs.score, lhs.latest, lhs.overview[0].articleID) > (right, rhs.score, rhs.latest, rhs.overview[0].articleID)
            }
        // Mit Redaktions-Rang zeigt jede Story den Bericht einer Redaktion, die sie führt – nicht den einer Quelle,
        // die nur nach Zeit sortiert (sonst stünde etwa die Süddeutsche oben, obwohl die tagesschau entschieden hat).
        func reportsToShow(_ story: TopStory) -> [BriefingCandidate] {
            isEditorial ? story.overview.filter { $0.editorialRank != nil } : story.overview
        }
        let overviewPublisherCount = Set(overviewStories.flatMap { reportsToShow($0).map(\.publisher) }).count
        // Kein Verlag belegt alle Plätze.
        func perPublisher(_ slots: Int) -> Int {
            overviewPublisherCount == 0 ? 0 : Int((Double(slots) / Double(overviewPublisherCount)).rounded(.up))
        }
        let minimumTopStories = min(Self.minimumTopStories, configuration.topStoriesLimit)

        var topStories: [BriefingPick] = []
        var topCountByPublisher: [String: Int] = [:]
        for story in overviewStories where topStories.count < configuration.topStoriesLimit {
            let isShared = story.publishers > 1 || isEditorial
            if !isShared, topStories.count >= minimumTopStories { continue }
            let slots = isShared ? configuration.topStoriesLimit : minimumTopStories
            // Hat ein Verlag schon seinen Platz, zeigt ein anderer die Geschichte – sie fällt deshalb nicht weg.
            guard let lead = reportsToShow(story).first(where: { topCountByPublisher[$0.publisher, default: 0] < perPublisher(slots) }) else { continue }
            topCountByPublisher[lead.publisher, default: 0] += 1
            if let clusterID = lead.clusterID { usedClusters.insert(clusterID) }
            let reason: BriefingReason = if story.leadingPublishers > 0 {
                .leading(story.leadingPublishers)
            } else if story.publishers > 1 {
                .sourcesReporting(story.publishers)
            } else {
                .overview
            }
            topStories.append(BriefingPick(articleID: lead.articleID, reason: reason, clusterSize: story.publishers))
        }

        // „Für dich“: bester verbleibender Kandidat, der alle Regeln erfüllt.
        let taken = Set(topStories.map(\.articleID))
        let highlightsThreshold = quantile(ranked.map(\.score), 1 - configuration.highlightsTopFraction)
        let means = meanComponents(ranked)
        var forYou: [BriefingPick] = []
        // Vielfalt auch gegenüber „Das Wichtigste“: dieselbe Geschichte soll nicht zweimal oben stehen.
        var chosenVectors: [[Float]] = alive.filter { taken.contains($0.articleID) }.compactMap(\.vector)
        var countBySource: [Int64: Int] = [:]

        for scored in ranked where forYou.count < configuration.forYouLimit {
            let candidate = scored.candidate
            guard !taken.contains(candidate.articleID) else { continue }
            if let clusterID = candidate.clusterID, usedClusters.contains(clusterID) { continue }
            let limit = candidate.mode == .highlights ? min(1, configuration.perSourceLimit) : configuration.perSourceLimit
            guard countBySource[candidate.sourceID, default: 0] < limit else { continue }
            if candidate.mode == .highlights, scored.score < highlightsThreshold { continue }
            if let vector = candidate.vector,
               chosenVectors.contains(where: { VectorMath.dot($0, vector) >= configuration.diversityThreshold }) {
                continue
            }

            countBySource[candidate.sourceID, default: 0] += 1
            if let clusterID = candidate.clusterID { usedClusters.insert(clusterID) }
            if let vector = candidate.vector { chosenVectors.append(vector) }
            forYou.append(BriefingPick(
                articleID: candidate.articleID,
                reason: candidate.mode == .highlights ? .highlight : reason(for: scored, means: means, context: context),
                clusterSize: candidate.clusterSourceCount
            ))
        }

        // „Weitere“: alles andere nach Score – ohne Geschwister bereits gezeigter Geschichten („+N Quellen“).
        let chosen = taken.union(forYou.map(\.articleID))
        let more = ranked
            .map(\.candidate)
            .filter { !chosen.contains($0.articleID) }
            .filter { candidate in candidate.clusterID.map { !usedClusters.contains($0) } ?? true }
            .map { BriefingPick(articleID: $0.articleID, clusterSize: $0.clusterSourceCount) }

        guard isTraveling, let trip = configuration.trip else {
            return BriefingSelection(topStories: topStories, forYou: forYou, more: more)
        }
        // „Vor Ort“ je Reiseziel in Reihenfolge der Reise; bei mehreren Zielen je Ziel weniger Storys. Alles Übrige
        // vom Reiseziel steht auf dessen eigener Seite im Briefing-Tab, nicht in „Weitere“.
        // Dazu Meldungen aus den Quellen zu Hause über das Reiseziel – ohne Sport und Unterhaltung.
        let local = shown.filter { $0.isTravel || ($0.aboutDestination != nil && !$0.isSoftNews) }
        let byDestination = Dictionary(grouping: local) { $0.travelDestination ?? $0.aboutDestination ?? "" }
        let perDestination = trip.destinations.count > 1 ? min(configuration.travelLimit, Self.travelLimitPerDestination) : configuration.travelLimit
        let travel = trip.destinations.flatMap { destination in
            travelStories(byDestination[destination] ?? [], limit: perDestination, now: now)
        }
        return BriefingSelection(topStories: topStories, travel: travel, forYou: forYou, more: more)
    }

    /// „Vor Ort“ je Reiseziel, wenn die Reise mehrere hat.
    static let travelLimitPerDestination = 3

    /// „Vor Ort“: die wichtigsten Geschichten vom Reiseziel – worüber mehrere Quellen dort berichten zuerst, sonst
    /// die neuesten. Höchstens zwei je Verlag, damit die Mischung aus Lokalpresse und Reisehinweisen bleibt.
    /// Welt, Sport und Unterhaltung aus der Lokalpresse (Premier League bei Free Malaysia Today) zählen nicht – berichtet
    /// eine Quelle dort sie so, bleibt die Geschichte draußen, auch wenn andere sie anders einsortieren.
    static func travelStories(_ candidates: [BriefingCandidate], limit: Int, now: Date) -> [BriefingPick] {
        let stories = Dictionary(grouping: candidates, by: storyKey)
            .values.filter { members in !members.contains { $0.isTravel && $0.isNotLocalNews } }
            .map { members in importance(of: members, overview: members, now: now, equalWeights: true) }
            .sorted { ($0.editorial, $0.score, $0.latest, $0.overview[0].articleID) > ($1.editorial, $1.score, $1.latest, $1.overview[0].articleID) }
        var picks: [BriefingPick] = []
        var countByPublisher: [String: Int] = [:]
        for story in stories where picks.count < limit {
            guard let lead = story.overview.first(where: { countByPublisher[$0.publisher, default: 0] < 2 }) else { continue }
            countByPublisher[lead.publisher, default: 0] += 1
            let reason: BriefingReason = !lead.isTravel && story.publishers == 1 ? .aboutDestination : .travel(story.publishers)
            picks.append(BriefingPick(articleID: lead.articleID, reason: reason, clusterSize: story.publishers))
        }
        return picks
    }

    /// Wer „Das Wichtigste“ anführen darf: die gewählten Hauptquellen, solange sie etwas Aktuelles haben, sonst alle
    /// Überblicksquellen. Gezählt wird die Wichtigkeit trotzdem über alle Verlage.
    private static func leadFilter(alive: [BriefingCandidate]) -> (BriefingCandidate) -> Bool {
        if alive.contains(where: \.isMainSource) {
            return { $0.isMainSource }
        }
        return { $0.role == .overview }
    }

    private struct TopStory {
        /// Die zeigbaren Berichte aus Überblicksquellen, die in der Sprache der App zuerst, sonst die neuesten.
        var overview: [BriefingCandidate]
        var latest: Date
        /// So viele verschiedene Verlage berichten gerade.
        var publishers: Int
        var score: Double
        /// Wie weit oben die Redaktionen die Geschichte führen, über alle Verlage summiert (`editorialPoints`).
        var editorial: Double = 0
        /// So viele Verlage führen sie in ihrem redaktionellen Feed.
        var leadingPublishers: Int = 0
    }

    /// Bis zu dieser Position im redaktionellen Feed zählt ein Artikel als „oben“.
    static let editorialDepth = 12
    /// Je weiterer Verlag, der berichtet, ein kleiner Zuschlag – bei bis zu vier weiteren.
    static let consensusBonus = 0.15

    /// Ganz oben 1, an Position `editorialDepth` 0.
    static func editorialPoints(rank: Int) -> Double {
        max(0, 1 - Double(rank) / Double(editorialDepth))
    }

    /// Unabhängige Redaktionen, die gerade berichten: Abgelaufenes zählt nicht, zwei Feeds eines Verlags zählen einmal,
    /// Fachquellen nur wenig. Mit dem letzten Bericht verliert die Geschichte an Gewicht.
    /// - Parameter equalWeights: Jeder Verlag zählt gleich (für „Vor Ort“, wo es keine Überblicksquellen gibt).
    private static func importance(of reports: [BriefingCandidate], overview: [BriefingCandidate], now: Date, equalWeights: Bool = false) -> TopStory {
        var isOverview: [String: Bool] = [:]
        for report in reports {
            isOverview[report.publisher, default: false] = isOverview[report.publisher, default: false] || report.role == .overview
        }
        let weight = equalWeights ? Double(isOverview.count) : isOverview.values.reduce(0) { $0 + ($1 ? 1 : specialistWeight) }
        let latest = reports.map(\.publishedAt).max() ?? now
        let age = max(now.timeIntervalSince(latest), 0)
        // Je Verlag zählt sein am weitesten oben stehender Bericht.
        var bestPoints: [String: Double] = [:]
        for report in overview {
            guard let rank = report.editorialRank else { continue }
            let points = editorialPoints(rank: rank)
            guard points > 0 else { continue }
            bestPoints[report.publisher] = max(bestPoints[report.publisher] ?? 0, points)
        }
        return TopStory(
            // Der Bericht in der Sprache der App vorn, dann der, den seine Redaktion am weitesten oben führt.
            overview: overview.sorted {
                ($0.inAppLanguage ? 1 : 0, -($0.editorialRank ?? Int.max), $0.publishedAt)
                    > ($1.inAppLanguage ? 1 : 0, -($1.editorialRank ?? Int.max), $1.publishedAt)
            },
            latest: latest,
            publishers: isOverview.count,
            score: weight * pow(0.5, age / importanceHalfLife),
            editorial: bestPoints.values.reduce(0, +),
            leadingPublishers: bestPoints.count
        )
    }

    private enum StoryKey: Hashable {
        case cluster(Int64)
        case article(Int64)
    }

    private static func storyKey(_ candidate: BriefingCandidate) -> StoryKey {
        candidate.clusterID.map(StoryKey.cluster) ?? .article(candidate.articleID)
    }

    /// Die Begründung ist der Bestandteil, in dem der Artikel am stärksten über dem Durchschnitt liegt.
    static func reason(for scored: ScoredCandidate, means: ScoreComponents, context: Context) -> BriefingReason {
        let w = context.signals.weights
        let c = scored.components
        var options: [(Double, BriefingReason)] = [
            (w.freshness * (c.freshness - means.freshness), .fresh),
        ]
        if context.signals.profile != nil, let vector = scored.candidate.vector {
            options.append((w.interest * (c.interest - means.interest), interestReason(vector, seeds: context.interestSeeds)))
        }
        if context.signals.sourceAffinity[scored.candidate.sourceID] != nil {
            options.append((w.source * (c.source - means.source), .frequentlyRead))
        }
        if scored.candidate.clusterSourceCount > 1 {
            options.append((w.importance * (c.importance - means.importance), .sourcesReporting(scored.candidate.clusterSourceCount)))
        }
        return options.max { $0.0 < $1.0 }?.1 ?? .fresh
    }

    static func interestReason(_ vector: [Float], seeds: [(title: String, vector: [Float])]) -> BriefingReason {
        let best = seeds
            .map { ($0.title, VectorMath.dot($0.vector, vector)) }
            .max { $0.1 < $1.1 }
        guard let best, best.1 >= seedMatchThreshold else { return .matchesReading }
        return .matchesInterest(best.0)
    }

    static func meanComponents(_ ranked: [ScoredCandidate]) -> ScoreComponents {
        guard !ranked.isEmpty else { return ScoreComponents(interest: 0, source: 0, freshness: 0, importance: 0) }
        let n = Double(ranked.count)
        return ScoreComponents(
            interest: ranked.map(\.components.interest).reduce(0, +) / n,
            source: ranked.map(\.components.source).reduce(0, +) / n,
            freshness: ranked.map(\.components.freshness).reduce(0, +) / n,
            importance: ranked.map(\.components.importance).reduce(0, +) / n
        )
    }

    static func quantile(_ values: [Double], _ q: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let index = Int((Double(sorted.count - 1) * min(max(q, 0), 1)).rounded())
        return sorted[index]
    }
}

/// Was sich am gezeigten Briefing ändern würde. Während der Nutzer liest, wartet jede sichtbare Änderung –
/// auch Wegfallendes und Umsortieren, sonst springt die Liste unter dem Finger.
public struct BriefingChange: Sendable, Hashable {
    /// Artikel, die oben („Das Wichtigste“, „Für dich“) neu hinzukämen – auch aus „Weitere“ aufgerückte.
    public var newArticles: Int

    /// `nil`, wenn alle Plätze gleich bleiben (geänderte Begründungen oder „+N Quellen“ verschieben nichts) –
    /// oder noch nichts zu sehen ist, das zu schützen wäre.
    public init?(current: [BriefingEntry], next: [BriefingEntry]) {
        guard !current.isEmpty, Self.places(current) != Self.places(next) else { return nil }
        let shown = Set(current.filter { $0.section != .more }.map(\.articleID))
        newArticles = next.filter { $0.section != .more && !shown.contains($0.articleID) }.count
    }

    private struct Place: Hashable {
        var section: BriefingSection
        var articleID: Int64
    }

    private static func places(_ entries: [BriefingEntry]) -> [Place] {
        entries.sorted { $0.position < $1.position }.map { Place(section: $0.section, articleID: $0.articleID) }
    }
}
