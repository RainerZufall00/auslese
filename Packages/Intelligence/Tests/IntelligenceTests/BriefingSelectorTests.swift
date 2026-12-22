import Foundation
import Storage
import Testing
@testable import Intelligence

struct BriefingSelectorTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var nextID: Int64 = 0

    /// Erzeugt Kandidaten mit aufsteigender ID; kleinerer `ageMinutes` = neuer.
    private mutating func candidate(
        source: Int64,
        role: SourceRole = .interest,
        mode: SourceMode = .normal,
        ageMinutes: Double,
        expired: Bool = false,
        vector: [Float]? = nil,
        cluster: Int64? = nil,
        clusterSources: Int = 1,
        travel: Bool = false,
        destination: String = "es",
        rank: Int? = nil,
        notLocal: Bool = false,
        soft: Bool = false,
        about: String? = nil
    ) -> BriefingCandidate {
        nextID += 1
        let published = now.addingTimeInterval(-ageMinutes * 60)
        return BriefingCandidate(
            articleID: nextID,
            sourceID: source,
            role: role,
            mode: mode,
            publishedAt: published,
            expiresAt: expired ? now.addingTimeInterval(-1) : published.addingTimeInterval(8 * 3600),
            vector: vector.map(VectorMath.normalized),
            clusterID: cluster,
            clusterSourceCount: clusterSources,
            travelDestination: travel ? destination : nil,
            editorialRank: rank,
            isNotLocalNews: notLocal,
            isSoftNews: soft,
            aboutDestination: about
        )
    }

    // MARK: Ohne Signale: chronologisch mit Quellen-Limit (Verhalten aus Phase 1)

    @Test mutating func forYouIsChronologicalWithSourceLimit() {
        let candidates = (0..<5).map { candidate(source: 1, ageMinutes: Double($0)) }
            + [candidate(source: 2, ageMinutes: 10)]
        let selection = BriefingSelector.select(candidates, configuration: .init(forYouLimit: 15, perSourceLimit: 3), now: now)
        #expect(selection.topStories.isEmpty)
        #expect(selection.forYou.map(\.articleID) == [1, 2, 3, 6])
        #expect(selection.more.map(\.articleID) == [4, 5])
    }

    @Test mutating func forYouRespectsLimit() {
        let candidates = (0..<10).map { candidate(source: Int64($0), ageMinutes: Double($0)) }
        let selection = BriefingSelector.select(candidates, configuration: .init(forYouLimit: 4), now: now)
        #expect(selection.forYou.map(\.articleID) == [1, 2, 3, 4])
        #expect(selection.more.map(\.articleID) == [5, 6, 7, 8, 9, 10])
    }

    @Test mutating func topStoriesComeOnlyFromOverviewSourcesAndAreSpread() {
        let busy = (0..<6).map { candidate(source: 1, role: .overview, ageMinutes: Double($0)) }
        let quiet = [candidate(source: 2, role: .overview, ageMinutes: 30)]
        let personal = [candidate(source: 3, ageMinutes: 0.5)]
        let selection = BriefingSelector.select(busy + quiet + personal, configuration: .init(topStoriesLimit: 5), now: now)
        // Nur Einzelmeldungen: drei Plätze, verteilt auf beide Quellen.
        #expect(selection.topStories.map(\.articleID) == [1, 2, 7])
        #expect(selection.forYou.first?.articleID == 8)
        #expect(selection.topStories.allSatisfy { $0.reason == .overview })
    }

    @Test mutating func sharedStoriesCrowdOutSingleReports() {
        var shared: [BriefingCandidate] = []
        var leads: [Int64] = []
        for i in 0..<4 {
            let lead = candidate(source: Int64(1 + i % 2), role: .overview, ageMinutes: Double(60 + i), cluster: Int64(100 + i))
            leads.append(lead.articleID)
            shared += [lead, candidate(source: 10, ageMinutes: 90, cluster: Int64(100 + i)), candidate(source: 11, ageMinutes: 90, cluster: Int64(100 + i))]
        }
        let single = candidate(source: 1, role: .overview, ageMinutes: 1)
        let selection = BriefingSelector.select(shared + [single], configuration: .init(topStoriesLimit: 5), now: now)
        #expect(selection.topStories.map(\.articleID) == leads)
        #expect(selection.topStories.allSatisfy { $0.reason == .sourcesReporting(3) })

        let one = BriefingSelector.select(Array(shared.prefix(3)) + [single], configuration: .init(topStoriesLimit: 5), now: now)
        #expect(one.topStories.map(\.articleID) == [leads[0], single.articleID], "Bis drei füllen Einzelmeldungen auf")
    }

    @Test mutating func expiredArticlesAreDropped() {
        let candidates = [candidate(source: 1, ageMinutes: 1, expired: true), candidate(source: 1, ageMinutes: 2)]
        let selection = BriefingSelector.select(candidates, now: now)
        #expect(selection.forYou.map(\.articleID) == [2])
        #expect(selection.more.isEmpty)
    }

    // MARK: Cluster

    @Test mutating func topStoriesAreSortedByImportanceNotRecency() {
        let fresh = candidate(source: 1, role: .overview, ageMinutes: 1)
        let big = candidate(source: 2, role: .overview, ageMinutes: 120, cluster: 7)
        let reports = (3..<7).map { candidate(source: Int64($0), role: .overview, ageMinutes: 120, cluster: 7) }
        let selection = BriefingSelector.select([fresh, big] + reports, configuration: .init(perSourceLimit: 3), now: now)
        #expect(selection.topStories.first?.reason == .sourcesReporting(5))
        #expect(selection.topStories.first?.clusterSize == 5)
        #expect(selection.topStories.map(\.articleID).contains(fresh.articleID))
    }

    @Test mutating func twoFeedsOfOnePublisherAreOneVoice() {
        var doubled = candidate(source: 1, role: .overview, ageMinutes: 1, cluster: 1)
        var alsoDoubled = candidate(source: 2, role: .overview, ageMinutes: 1, cluster: 1)
        doubled.publisher = "theguardian.com"
        alsoDoubled.publisher = "theguardian.com"
        let a = candidate(source: 3, role: .overview, ageMinutes: 60, cluster: 2)
        let b = candidate(source: 4, role: .overview, ageMinutes: 60, cluster: 2)
        let selection = BriefingSelector.select([doubled, alsoDoubled, a, b], now: now)
        #expect(selection.topStories.first?.reason == .sourcesReporting(2))
        #expect(selection.topStories.first?.articleID == a.articleID || selection.topStories.first?.articleID == b.articleID)
    }

    @Test mutating func aStoryMovesToAnotherPublisherWhenOneIsFull() {
        var picks: [BriefingCandidate] = []
        // Quelle 1 ist bei jeder Geschichte die neueste – trotzdem soll keine wegfallen.
        for story in 0..<3 {
            picks.append(candidate(source: 1, role: .overview, ageMinutes: Double(story + 1), cluster: Int64(story + 1)))
            picks.append(candidate(source: Int64(story + 2), role: .overview, ageMinutes: 20, cluster: Int64(story + 1)))
        }
        let selection = BriefingSelector.select(picks, configuration: .init(topStoriesLimit: 3), now: now)
        #expect(selection.topStories.count == 3)
        #expect(selection.topStories.filter { pick in picks.first { $0.articleID == pick.articleID }?.sourceID == 1 }.count == 1)
    }

    @Test mutating func specialistsCountLessThanNewsrooms() {
        let blog = candidate(source: 1, role: .overview, ageMinutes: 1, cluster: 1)
        let blogs = (2..<6).map { candidate(source: Int64($0), ageMinutes: 1, cluster: 1) }
        let world = (6..<9).map { candidate(source: Int64($0), role: .overview, ageMinutes: 1, cluster: 2) }
        let selection = BriefingSelector.select([blog] + blogs + world, now: now)
        #expect(selection.topStories.first.map { pick in world.contains { $0.articleID == pick.articleID } } == true)
    }

    @Test mutating func expiredReportsDoNotCount() {
        let lead = candidate(source: 1, role: .overview, ageMinutes: 1, cluster: 1)
        let gone = (2..<6).map { candidate(source: Int64($0), role: .overview, ageMinutes: 900, expired: true, cluster: 1) }
        let selection = BriefingSelector.select([lead] + gone, now: now)
        #expect(selection.topStories.first?.reason == .overview)
    }

    @Test mutating func oldStoriesMakeWayForNewOnes() {
        let old = (1..<4).map { candidate(source: Int64($0), role: .overview, ageMinutes: 30 * 60, cluster: 1) }
            .map { var late = $0; late.expiresAt = now.addingTimeInterval(3600); return late }
        let new = (4..<6).map { candidate(source: Int64($0), role: .overview, ageMinutes: 10, cluster: 2) }
        let selection = BriefingSelector.select(old + new, now: now)
        #expect(selection.topStories.first.map { pick in new.contains { $0.articleID == pick.articleID } } == true)
    }

    @Test mutating func hiddenPaywalledReportsStillCount() {
        var paid = candidate(source: 1, role: .overview, ageMinutes: 1, cluster: 1)
        paid.isPaywalled = true
        let free = candidate(source: 2, role: .overview, ageMinutes: 1, cluster: 1)
        let selection = BriefingSelector.select([paid, free], configuration: .init(hidePaywalled: true), now: now)
        #expect(selection.topStories.map(\.articleID) == [free.articleID])
        #expect(selection.topStories.first?.reason == .sourcesReporting(2))
    }

    // MARK: Hauptquellen und Sprache (Tageslage)

    @Test mutating func chosenMainSourcesLeadTopStories() {
        var chosen = candidate(source: 1, role: .overview, ageMinutes: 30)
        chosen.isMainSource = true
        let other = candidate(source: 2, role: .overview, ageMinutes: 1)
        let selection = BriefingSelector.select([chosen, other], now: now)
        #expect(selection.topStories.map(\.articleID) == [chosen.articleID])
        #expect(selection.forYou.map(\.articleID) == [other.articleID])
    }

    @Test mutating func reportsOfOtherSourcesStillCountForMainSources() {
        var lead = candidate(source: 1, role: .overview, ageMinutes: 30, cluster: 1)
        lead.isMainSource = true
        let echoes = (2..<4).map { candidate(source: Int64($0), role: .overview, ageMinutes: 5, cluster: 1) }
        let selection = BriefingSelector.select([lead] + echoes, now: now)
        #expect(selection.topStories.map(\.articleID) == [lead.articleID])
        #expect(selection.topStories.first?.reason == .sourcesReporting(3))
    }

    @Test mutating func quietMainSourcesFallBackToAllOverviewSources() {
        let overview = candidate(source: 2, role: .overview, ageMinutes: 1)
        var gone = candidate(source: 1, role: .overview, ageMinutes: 1, expired: true)
        gone.isMainSource = true
        let selection = BriefingSelector.select([overview, gone], now: now)
        #expect(selection.topStories.map(\.articleID) == [overview.articleID])
    }

    @Test mutating func reportInAppLanguageLeadsTheStory() {
        var foreign = candidate(source: 1, role: .overview, ageMinutes: 1, cluster: 1)
        foreign.inAppLanguage = false
        let native = candidate(source: 2, role: .overview, ageMinutes: 40, cluster: 1)
        let selection = BriefingSelector.select([foreign, native], now: now)
        #expect(selection.topStories.map(\.articleID) == [native.articleID])
    }

    @Test func configurationWithoutMainSourcesDecodes() throws {
        let data = Data(#"{"topStoriesLimit":4,"forYouLimit":10}"#.utf8)
        let configuration = try JSONDecoder().decode(BriefingConfiguration.self, from: data)
        #expect(configuration.mainSourceFeeds == nil)
        #expect(configuration.showsDailyBriefing)
        #expect(configuration.topStoriesLimit == 4)
    }

    @Test mutating func oneCardPerCluster() {
        let overview = candidate(source: 1, role: .overview, ageMinutes: 5, cluster: 9, clusterSources: 3)
        let sibling = candidate(source: 2, ageMinutes: 1, cluster: 9, clusterSources: 3)
        let a = candidate(source: 3, ageMinutes: 2, cluster: 4, clusterSources: 2)
        let b = candidate(source: 4, ageMinutes: 3, cluster: 4, clusterSources: 2)
        let selection = BriefingSelector.select([overview, sibling, a, b], now: now)
        #expect(selection.topStories.map(\.articleID) == [overview.articleID])
        #expect(selection.forYou.map(\.articleID) == [a.articleID])
        // Geschwister gezeigter Geschichten tauchen auch in „Weitere“ nicht erneut auf.
        #expect(selection.more.isEmpty)
    }

    // MARK: Interesse, Vielfalt, Highlights

    @Test mutating func interestReordersForYou() {
        let dull = candidate(source: 1, ageMinutes: 1, vector: [0, 1])
        let match = candidate(source: 2, ageMinutes: 60, vector: [1, 0])
        let context = BriefingSelector.Context(
            signals: Ranker.Signals(profile: [1, 0]),
            interestSeeds: [(title: "Self-Hosting", vector: [1, 0])]
        )
        let selection = BriefingSelector.select([dull, match], context: context, now: now)
        #expect(selection.forYou.map(\.articleID) == [match.articleID, dull.articleID])
        #expect(selection.forYou.first?.reason == .matchesInterest("Self-Hosting"))
    }

    @Test mutating func diversityRuleSkipsNearDuplicates() {
        let first = candidate(source: 1, ageMinutes: 1, vector: [1, 0])
        let twin = candidate(source: 2, ageMinutes: 2, vector: [0.99, 0.05])
        let other = candidate(source: 3, ageMinutes: 3, vector: [0, 1])
        let selection = BriefingSelector.select([first, twin, other], now: now)
        #expect(selection.forYou.map(\.articleID) == [first.articleID, other.articleID])
        #expect(selection.more.map(\.articleID) == [twin.articleID])
    }

    @Test mutating func diversityAlsoConsidersTopStories() {
        let top = candidate(source: 1, role: .overview, ageMinutes: 1, vector: [1, 0])
        let echo = candidate(source: 2, ageMinutes: 2, vector: [0.98, 0.1])
        let other = candidate(source: 3, ageMinutes: 3, vector: [0, 1])
        let selection = BriefingSelector.select([top, echo, other], now: now)
        #expect(selection.topStories.map(\.articleID) == [top.articleID])
        #expect(selection.forYou.map(\.articleID) == [other.articleID])
    }

    @Test mutating func highlightsSourcesNeedAVeryHighScore() {
        let ordinary = (0..<9).map { candidate(source: Int64($0 + 10), ageMinutes: Double($0 + 1)) }
        let highlightTop = candidate(source: 1, mode: .highlights, ageMinutes: 0)
        let highlightLate = candidate(source: 1, mode: .highlights, ageMinutes: 30)
        let selection = BriefingSelector.select(ordinary + [highlightTop, highlightLate], now: now)
        #expect(selection.forYou.contains { $0.articleID == highlightTop.articleID && $0.reason == .highlight })
        #expect(!selection.forYou.contains { $0.articleID == highlightLate.articleID })
    }

    @Test mutating func highlightsSourcesShowAtMostOneArticle() {
        let highlights = (0..<4).map { candidate(source: 1, mode: .highlights, ageMinutes: Double($0)) }
        let ordinary = (0..<36).map { candidate(source: Int64($0 + 10), ageMinutes: Double($0 + 10)) }
        let selection = BriefingSelector.select(highlights + ordinary, now: now)
        #expect(selection.forYou.filter { $0.reason == .highlight }.count == 1)
        #expect(selection.more.count { pick in highlights.contains { $0.articleID == pick.articleID } } == 3)
    }

    @Test mutating func frequentlyReadSourceIsExplained() {
        let loved = candidate(source: 1, ageMinutes: 30)
        let other = candidate(source: 2, ageMinutes: 30)
        let context = BriefingSelector.Context(signals: Ranker.Signals(sourceAffinity: [1: 0.9, 2: 0.2]))
        let selection = BriefingSelector.select([loved, other], context: context, now: now)
        #expect(selection.forYou.first?.articleID == loved.articleID)
        #expect(selection.forYou.first?.reason == .frequentlyRead)
    }

    @Test mutating func paywalledArticlesCanBeHidden() {
        var locked = candidate(source: 1, role: .overview, ageMinutes: 1)
        locked.isPaywalled = true
        let free = candidate(source: 2, ageMinutes: 2)
        let shown = BriefingSelector.select([locked, free], configuration: .init(hidePaywalled: false), now: now)
        #expect(shown.topStories.map(\.articleID) == [locked.articleID])

        // Standard: ausgeblendet.
        let hidden = BriefingSelector.select([locked, free], now: now)
        #expect(hidden.topStories.isEmpty)
        #expect(hidden.forYou.map(\.articleID) == [free.articleID])
        #expect(hidden.more.isEmpty) // auch nicht in „Weitere“
    }

    // MARK: Speicherung

    @Test func entriesCarryReasonsAndPositions() {
        let selection = BriefingSelection(
            topStories: [BriefingPick(articleID: 10, reason: .sourcesReporting(4), clusterSize: 4)],
            forYou: [BriefingPick(articleID: 20, reason: .matchesInterest("Tech")), BriefingPick(articleID: 30)],
            more: [BriefingPick(articleID: 40)]
        )
        let entries = selection.entries(generatedAt: now)
        #expect(entries.map(\.position) == [0, 1, 2, 3])
        #expect(entries.map(\.section) == [.topStories, .forYou, .forYou, .more])
        #expect(entries[0].clusterSize == 4)
        #expect(BriefingReason(kind: entries[0].reasonKind, value: entries[0].reasonValue) == .sourcesReporting(4))
        #expect(BriefingReason(kind: entries[1].reasonKind, value: entries[1].reasonValue) == .matchesInterest("Tech"))
        #expect(BriefingReason(kind: entries[2].reasonKind, value: entries[2].reasonValue) == nil)
    }

    @Test func configurationDecodesPhaseOneSettings() throws {
        let old = #"{"topStoriesLimit":4,"forYouLimit":20,"perSourceLimit":2,"highlightsPerSourceLimit":1}"#
        let configuration = try JSONDecoder().decode(BriefingConfiguration.self, from: Data(old.utf8))
        #expect(configuration.forYouLimit == 20)
        #expect(configuration.diversityThreshold == BriefingConfiguration.default.diversityThreshold)
    }

    // MARK: Redaktionell sortierte Feeds

    @Test mutating func editorsDecideOverHowManyReport() {
        // Über GTA 6 berichten vier Verlage, die tagesschau führt aber etwas anderes ganz oben.
        let loud = (1...4).map { candidate(source: Int64($0), role: .overview, ageMinutes: 30, cluster: 9, clusterSources: 4) }
        let lead = candidate(source: 5, role: .overview, ageMinutes: 120, rank: 0)
        let selection = BriefingSelector.select(loud + [lead], now: now)
        #expect(selection.topStories.map(\.articleID) == [lead.articleID])
        #expect(selection.topStories.first?.reason == .leading(1))
        // Die viel berichtete Geschichte fällt nicht weg, sie kommt nur nicht nach oben.
        #expect(selection.forYou.contains { pick in loud.contains { $0.articleID == pick.articleID } })
    }

    @Test mutating func storiesNearTheTopAtSeveralEditorsComeFirst() {
        let onlyFirst = candidate(source: 1, role: .overview, ageMinutes: 10, rank: 0)
        let shared = [
            candidate(source: 2, role: .overview, ageMinutes: 20, cluster: 3, clusterSources: 2, rank: 2),
            candidate(source: 3, role: .overview, ageMinutes: 25, cluster: 3, clusterSources: 2, rank: 1),
        ]
        let farDown = candidate(source: 4, role: .overview, ageMinutes: 5, rank: BriefingSelector.editorialDepth + 3)
        let selection = BriefingSelector.select([onlyFirst, farDown] + shared, now: now)
        let ids = selection.topStories.map(\.articleID)
        #expect(ids.count == 2) // Was weit unten steht, gilt nicht als wichtig.
        #expect(shared.contains { $0.articleID == ids.first })
        #expect(selection.topStories.first?.reason == .leading(2))
        #expect(ids.last == onlyFirst.articleID)
    }

    @Test mutating func topStoriesShowTheLeadingNewsroomNotATimeline() {
        // Die tagesschau führt drei Geschichten; vier Quellen, die nur nach Zeit sortieren (etwa die Süddeutsche),
        // berichten über alle drei – neuer. Oben stehen trotzdem die Berichte der tagesschau.
        let leads = (0..<3).map { candidate(source: 1, role: .overview, ageMinutes: 90, cluster: Int64(10 + $0), clusterSources: 5, rank: $0) }
        var timeline: [BriefingCandidate] = []
        for source in 2...5 {
            for story in 0..<3 {
                timeline.append(candidate(source: Int64(source), role: .overview, ageMinutes: 10, cluster: Int64(10 + story), clusterSources: 5))
            }
        }
        let selection = BriefingSelector.select(leads + timeline, now: now)
        #expect(selection.topStories.map(\.articleID) == leads.map(\.articleID))
    }

    @Test func feedOrderTellsEditorialFromChronological() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let chronological = (0..<20).map { base.addingTimeInterval(Double(-$0) * 1800) }
        #expect(!FeedOrder.isEditorial(dates: chronological))
        // Startseite: Aufmacher von heute früh, dazwischen Neues und ein Hintergrund von gestern.
        let hours: [Double] = [6, 1, 9, 2, 26, 3, 4, 14, 5, 1, 30, 7]
        #expect(FeedOrder.isEditorial(dates: hours.map { base.addingTimeInterval(-$0 * 3600) }))
        #expect(!FeedOrder.isEditorial(dates: Array(hours.prefix(3)).map { base.addingTimeInterval(-$0 * 3600) }))
        #expect(BriefingReason(kind: "leading", value: "3") == .leading(3))
    }

    // MARK: Urlaubsmodus

    private func trip(startingInDays days: Double, length: Double = 7, destinations: [String] = ["es"]) -> Trip {
        let start = now.addingTimeInterval(days * 86400)
        return Trip(destinations: destinations, start: start, end: start.addingTimeInterval(length * 86400), feedsByDestination: [:], addedFeeds: [])
    }

    @Test mutating func travelArticlesStandOnlyUnderVorOrtDuringATrip() {
        let home = (0..<3).map { candidate(source: 1, ageMinutes: Double($0)) }
        let travel = (0..<8).map { candidate(source: 10 + Int64($0 % 4), ageMinutes: Double($0) + 0.5, travel: true) }
        let configuration = BriefingConfiguration(trip: trip(startingInDays: -2))
        let selection = BriefingSelector.select(home + travel, configuration: configuration, now: now)
        let travelIDs = Set(travel.map(\.articleID))
        #expect(selection.travel.count == configuration.travelLimit)
        #expect(selection.travel.allSatisfy { travelIDs.contains($0.articleID) })
        #expect(selection.forYou.allSatisfy { !travelIDs.contains($0.articleID) })
        #expect(selection.topStories.allSatisfy { !travelIDs.contains($0.articleID) })
        // Der Rest vom Reiseziel steht auf dessen eigener Seite, nicht in „Weitere“.
        #expect(selection.more.allSatisfy { !travelIDs.contains($0.articleID) })
        #expect(selection.travel.allSatisfy { if case .travel = $0.reason { true } else { false } })
    }

    @Test mutating func travelArticlesStayHiddenBeforeAndAfterTheTrip() {
        let home = candidate(source: 1, ageMinutes: 5)
        let travel = candidate(source: 2, ageMinutes: 1, travel: true)
        for planned in [trip(startingInDays: 3), trip(startingInDays: -10)] {
            let selection = BriefingSelector.select([home, travel], configuration: BriefingConfiguration(trip: planned), now: now)
            #expect(selection.travel.isEmpty)
            #expect(selection.forYou.map(\.articleID) == [home.articleID])
            #expect(selection.more.isEmpty)
        }
        // Am Tag vor der Abreise schon.
        let tomorrow = BriefingSelector.select([home, travel], configuration: BriefingConfiguration(trip: trip(startingInDays: 0.5)), now: now)
        #expect(tomorrow.travel.map(\.articleID) == [travel.articleID])
    }

    @Test mutating func travelStoriesReportedByManySourcesComeFirst() {
        let single = candidate(source: 10, ageMinutes: 1, travel: true)
        let shared = [11, 12, 13].map { candidate(source: Int64($0), ageMinutes: 60, cluster: 7, clusterSources: 3, travel: true) }
        let selection = BriefingSelector.select([single] + shared, configuration: BriefingConfiguration(trip: trip(startingInDays: -1)), now: now)
        #expect(selection.travel.count == 2) // eine Karte pro Geschichte
        #expect(selection.travel.first?.reason == .travel(3))
        #expect(selection.travel.last?.articleID == single.articleID)
        #expect(selection.more.isEmpty)
    }

    @Test mutating func worldSportAndEntertainmentStayOutOfVorOrt() {
        // Die Premier League bei Free Malaysia Today: mehrere Quellen dort berichten, eine sortiert sie unter Sport ein.
        let football = [10, 11, 12].map { candidate(source: Int64($0), ageMinutes: 1, cluster: 3, clusterSources: 3, travel: true,
                                                    notLocal: $0 == 10) }
        let local = candidate(source: 13, ageMinutes: 90, travel: true)
        let selection = BriefingSelector.select(football + [local], configuration: BriefingConfiguration(trip: trip(startingInDays: -1)), now: now)
        #expect(selection.travel.map(\.articleID) == [local.articleID])
    }

    @Test mutating func homeSourcesReportingAboutTheDestinationCountForVorOrt() {
        // Die tagesschau meldet klein einen Waldbrand in Spanien (unter „Ausland“), der Sport dort bleibt draußen.
        let wildfire = candidate(source: 1, role: .overview, ageMinutes: 30, notLocal: true, about: "es")
        let football = candidate(source: 1, role: .overview, ageMinutes: 5, notLocal: true, soft: true, about: "es")
        let local = candidate(source: 10, ageMinutes: 60, travel: true)
        let selection = BriefingSelector.select([wildfire, football, local], configuration: BriefingConfiguration(trip: trip(startingInDays: -1)), now: now)
        #expect(selection.travel.map(\.articleID) == [wildfire.articleID, local.articleID])
        #expect(selection.travel.first?.reason == .aboutDestination)
        // Zu Hause bleibt die Meldung, wo sie war.
        #expect((selection.topStories + selection.forYou + selection.more).contains { $0.articleID == wildfire.articleID })
    }

    @Test mutating func severalDestinationsGetTheirOwnStoriesInTravelOrder() {
        let spain = (0..<5).map { candidate(source: 10 + Int64($0), ageMinutes: Double($0) + 1, travel: true, destination: "es") }
        let portugal = (0..<5).map { candidate(source: 20 + Int64($0), ageMinutes: Double($0), travel: true, destination: "pt") }
        let configuration = BriefingConfiguration(trip: trip(startingInDays: -1, destinations: ["es", "pt"]))
        let selection = BriefingSelector.select(spain + portugal, configuration: configuration, now: now)
        let limit = BriefingSelector.travelLimitPerDestination
        #expect(selection.travel.count == 2 * limit)
        #expect(selection.travel.prefix(limit).allSatisfy { pick in spain.contains { $0.articleID == pick.articleID } })
        #expect(selection.travel.suffix(limit).allSatisfy { pick in portugal.contains { $0.articleID == pick.articleID } })
    }

    @Test func tripCoversWholeDaysAndStartsTheDayBefore() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let first = try #require(calendar.date(from: DateComponents(year: 2027, month: 7, day: 10, hour: 15)))
        let last = try #require(calendar.date(from: DateComponents(year: 2027, month: 7, day: 17, hour: 9)))
        let trip = Trip(destinations: ["hr"], firstDay: first, lastDay: last, feedsByDestination: [:], addedFeeds: [], calendar: calendar)
        let dayBefore = try #require(calendar.date(from: DateComponents(year: 2027, month: 7, day: 9, hour: 8)))
        let twoDaysBefore = try #require(calendar.date(from: DateComponents(year: 2027, month: 7, day: 8, hour: 23)))
        let lastEvening = try #require(calendar.date(from: DateComponents(year: 2027, month: 7, day: 17, hour: 23)))
        let dayAfter = try #require(calendar.date(from: DateComponents(year: 2027, month: 7, day: 18, hour: 0, minute: 1)))
        #expect(trip.isActive(at: dayBefore))
        #expect(!trip.isActive(at: twoDaysBefore))
        #expect(trip.isActive(at: lastEvening))
        #expect(!trip.isActive(at: dayAfter))
        #expect(trip.hasEnded(at: dayAfter))
        #expect(calendar.component(.day, from: trip.lastDay) == 17)
    }

    @Test func tripSurvivesEncoding() throws {
        let url = try #require(URL(string: "https://example.com/feed"))
        let trip = Trip(destinations: ["gr", "cy"], start: now, end: now.addingTimeInterval(86400), feedsByDestination: ["gr": [url], "cy": []], addedFeeds: [url])
        let configuration = BriefingConfiguration(trip: trip)
        let decoded = try JSONDecoder().decode(BriefingConfiguration.self, from: JSONEncoder().encode(configuration))
        #expect(decoded == configuration)
        #expect(trip.feeds == [url])
        #expect(trip.destination(of: url) == "gr")
        #expect(BriefingReason(kind: "travel", value: "2") == .travel(2))
    }

    /// Reisen aus Version 1.2 vor mehreren Reisezielen (Backup, gespeicherte Einstellungen) lesen sich weiter.
    @Test func tripWithOneDestinationFromEarlierBuildsStillDecodes() throws {
        let json = #"{"destination":"my","start":0,"end":86400,"feeds":["https:\/\/example.com\/feed"],"addedFeeds":[]}"#
        let trip = try JSONDecoder().decode(Trip.self, from: Data(json.utf8))
        #expect(trip.destinations == ["my"])
        #expect(trip.feedsByDestination["my"]?.map(\.absoluteString) == ["https://example.com/feed"])
    }
}
