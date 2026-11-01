import Foundation

/// Fasst Artikel verschiedener Quellen über dieselbe Geschichte zusammen – inkrementell.
///
/// Kriterium (an echten Feeds kalibriert): zeitlich nah **und** semantisch ähnlich **und** mit gemeinsamen
/// Schlüsselwörtern. Die Ähnlichkeit allein reicht nicht: Kurze, allgemeine Posts desselben Themas
/// („My first homelab!“) liegen so nah wie echte Doppelmeldungen, teilen aber keine Namen oder Zahlen.
public enum Clusterer {
    public struct Item: Sendable, Hashable {
        public var id: Int64
        public var publishedAt: Date
        /// Zentriert und normiert (siehe `VectorMath.centered`).
        public var vector: [Float]
        public var stems: Set<String>
        public var clusterID: Int64?

        public init(id: Int64, publishedAt: Date, vector: [Float], stems: Set<String>, clusterID: Int64? = nil) {
            self.id = id
            self.publishedAt = publishedAt
            self.vector = vector
            self.stems = stems
            self.clusterID = clusterID
        }
    }

    public struct Tier: Sendable, Hashable {
        public var similarity: Float
        public var sharedStems: Int

        public init(similarity: Float, sharedStems: Int) {
            self.similarity = similarity
            self.sharedStems = sharedStems
        }
    }

    public struct Configuration: Sendable, Hashable {
        public var timeWindow: TimeInterval = 36 * 3600
        /// Eine der Stufen muss erfüllt sein: je ähnlicher, desto weniger gemeinsame Schlüsselwörter nötig.
        public var tiers: [Tier] = [
            Tier(similarity: 0.74, sharedStems: 3),
            Tier(similarity: 0.82, sharedStems: 2),
            Tier(similarity: 0.90, sharedStems: 0),
        ]

        public init() {}
    }

    public struct Plan: Sendable, Hashable {
        /// Artikel → bestehender Cluster.
        public var joins: [Int64: Int64] = [:]
        /// Neue Cluster aus bisher ungeclusterten Artikeln.
        public var newClusters: [[Int64]] = []
    }

    public static func isSameStory(_ a: Item, _ b: Item, configuration: Configuration = Configuration()) -> Bool {
        guard abs(a.publishedAt.timeIntervalSince(b.publishedAt)) <= configuration.timeWindow else { return false }
        let similarity = VectorMath.dot(a.vector, b.vector)
        // Die Schnittmenge ist viel teurer als das Skalarprodukt und bei den meisten Paaren unnötig.
        guard configuration.tiers.contains(where: { similarity >= $0.similarity }) else { return false }
        let shared = a.stems.intersection(b.stems).count
        return configuration.tiers.contains { similarity >= $0.similarity && shared >= $0.sharedStems }
    }

    /// Ordnet `new` (noch ohne Cluster) den `existing` Artikeln oder einander zu.
    /// Jeder neue Artikel schließt sich dem ähnlichsten passenden Artikel an (Single-Linkage).
    public static func plan(new: [Item], existing: [Item], configuration: Configuration = Configuration()) -> Plan {
        // Gruppe je Artikel: bestehender Cluster (.existing) oder vorläufige neue Gruppe (.provisional).
        enum Group: Hashable { case existing(Int64), provisional(Int) }

        var pool: [(item: Item, group: Group?)] = existing.map { ($0, $0.clusterID.map(Group.existing)) }
        var provisional: [[Int64]] = []
        var plan = Plan()

        for item in new.sorted(by: { $0.publishedAt < $1.publishedAt }) {
            let best = pool.indices
                .filter { isSameStory(item, pool[$0].item, configuration: configuration) }
                .max { VectorMath.dot(item.vector, pool[$0].item.vector) < VectorMath.dot(item.vector, pool[$1].item.vector) }

            var group: Group?
            if let best {
                switch pool[best].group {
                case .existing(let clusterID):
                    plan.joins[item.id] = clusterID
                    group = .existing(clusterID)
                case .provisional(let index):
                    provisional[index].append(item.id)
                    group = .provisional(index)
                case nil:
                    provisional.append([pool[best].item.id, item.id])
                    group = .provisional(provisional.count - 1)
                    pool[best].group = group
                }
            }
            pool.append((item, group))
        }

        // Ein bestehender, noch ungeclusterter Artikel kann Teil einer neuen Gruppe sein – das ist gewollt.
        plan.newClusters = provisional
        return plan
    }
}
