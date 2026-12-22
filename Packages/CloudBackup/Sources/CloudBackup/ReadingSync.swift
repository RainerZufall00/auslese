import CloudKit
import Foundation
import Storage

/// Gleicht „Gemerkt“ und „Gelesen“ zwischen den eigenen Geräten ab – über eine eigene Zone in der privaten
/// iCloud-Datenbank, ein Datensatz pro Artikel, Inhalt in `encryptedValues` (Ende-zu-Ende-verschlüsselt).
///
/// Anders als das Backup (ein Schnappschuss, den man bei Bedarf zurückholt) läuft der Abgleich laufend und in beide
/// Richtungen. `CKSyncEngine` übernimmt Zeitplanung, Push-Benachrichtigungen und Wiederholungen.
public actor ReadingSync: CKSyncEngineDelegate {
    public enum Event: Sendable {
        case synced(Date)
        case failed(String)
        case accountUnavailable
    }

    static let zoneID = CKRecordZone.ID(zoneName: "Lesestand")
    static let recordType = "ArticleState"
    /// Gelesene, nicht gemerkte Artikel werden nach dieser Zeit aus dem Abgleich genommen.
    static let readRetention: TimeInterval = 60 * 86400

    private let containerIdentifier: String
    private let database: AppDatabase
    private let stateURL: URL
    private let onEvent: @Sendable (Event) -> Void
    private var engine: CKSyncEngine?

    public init(
        containerIdentifier: String,
        database: AppDatabase,
        stateURL: URL,
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.containerIdentifier = containerIdentifier
        self.database = database
        self.stateURL = stateURL
        self.onEvent = onEvent
    }

    public var isRunning: Bool { engine != nil }

    /// Erst bei Bedarf anlegen – ohne iCloud-Berechtigung (Tests, Vorschauen) darf es gar nicht erst dazu kommen.
    private var container: CKContainer { CKContainer(identifier: containerIdentifier) }

    /// Startet den Abgleich. Beim allerersten Start lädt er alle gemerkten und die zuletzt gelesenen Artikel hoch.
    public func start() async {
        guard engine == nil else { return }
        guard (try? await container.accountStatus()) == .available else {
            onEvent(.accountUnavailable)
            return
        }
        let savedState = loadState()
        let engine = CKSyncEngine(CKSyncEngine.Configuration(
            database: container.privateCloudDatabase,
            stateSerialization: savedState,
            delegate: self
        ))
        self.engine = engine
        if savedState == nil {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
            let since = Date.now.addingTimeInterval(-Self.readRetention)
            enqueue((try? await database.captureAllSyncStates(readSince: since)) ?? [])
        }
        await prune()
    }

    /// Hält an. Die Daten in iCloud bleiben; beim nächsten Start wird alles einmal neu abgeglichen.
    public func stop() {
        engine = nil
        try? FileManager.default.removeItem(at: stateURL)
    }

    /// Nach einer Änderung durch den Nutzer: den neuen Stand festhalten und hochladen. Läuft der Abgleich gerade nicht
    /// (aus, kein iCloud), bleibt der Stand mit seinem Zeitpunkt liegen, und der nächste Start gleicht alles neu ab.
    public func articlesChanged(_ ids: [Int64], savedChanged: Bool) async {
        let keys = try? await database.captureSyncStates(articleIDs: ids, savedChangedAt: savedChanged ? .now : nil)
        guard engine != nil else {
            try? FileManager.default.removeItem(at: stateURL)
            return
        }
        enqueue(keys ?? [])
    }

    /// Beim Öffnen der App: Änderungen der anderen Geräte holen und eigene gleich senden.
    public func syncNow() async {
        guard let engine else { return }
        do {
            try await engine.fetchChanges()
            try await engine.sendChanges()
        } catch {
            report(error)
        }
    }

    // MARK: - CKSyncEngineDelegate

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            saveState(update.stateSerialization)

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                enqueue((try? await database.clearSyncSystemFields()) ?? [])
            case .signOut, .switchAccounts:
                _ = try? await database.clearSyncSystemFields()
                stop()
                onEvent(.accountUnavailable)
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            // Zone gelöscht (etwa über „iCloud-Daten löschen“): beim nächsten Senden neu anlegen und alles hochladen.
            if changes.deletions.contains(where: { $0.zoneID == Self.zoneID }) {
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                enqueue((try? await database.clearSyncSystemFields()) ?? [])
            }

        case .fetchedRecordZoneChanges(let changes):
            var reupload: [String] = []
            for modification in changes.modifications {
                guard let state = Self.state(from: modification.record) else { continue }
                if (try? await database.applyRemoteSyncState(state)) == true {
                    reupload.append(state.key)
                }
            }
            for deletion in changes.deletions where deletion.recordType == Self.recordType {
                try? await database.deleteSyncState(key: deletion.recordID.recordName)
            }
            enqueue(reupload)

        case .sentRecordZoneChanges(let sent):
            for record in sent.savedRecords {
                try? await database.setSyncSystemFields(Self.systemFields(of: record), key: record.recordID.recordName)
            }
            var retry: [CKRecord.ID] = []
            for failure in sent.failedRecordSaves {
                let recordID = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    // Ein anderes Gerät war schneller: zusammenführen und mit dessen Änderungskennung erneut senden.
                    if let server = failure.error.serverRecord, let state = Self.state(from: server) {
                        _ = try? await database.applyRemoteSyncState(state)
                        retry.append(recordID)
                    }
                case .zoneNotFound:
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                    try? await database.setSyncSystemFields(nil, key: recordID.recordName)
                    retry.append(recordID)
                case .unknownItem:
                    try? await database.setSyncSystemFields(nil, key: recordID.recordName)
                    retry.append(recordID)
                case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                     .notAuthenticated, .operationCancelled, .requestRateLimited:
                    break // wiederholt die Engine selbst
                default:
                    report(failure.error)
                }
            }
            syncEngine.state.add(pendingRecordZoneChanges: retry.map { .saveRecord($0) })

        case .didFetchChanges, .didSendChanges:
            onEvent(.synced(.now))

        default:
            break
        }
    }

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = context.options.scope
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        let database = database
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { recordID in
            guard let state = try? await database.syncState(key: recordID.recordName) else {
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
                return nil
            }
            return Self.record(for: state)
        }
    }

    // MARK: - Hilfen

    private func enqueue(_ keys: [String]) {
        guard let engine, !keys.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: keys.map { .saveRecord(Self.recordID(for: $0)) })
    }

    /// Alte Lese-Stände auch in iCloud entfernen, damit die Zone nicht endlos wächst.
    private func prune() async {
        guard let engine else { return }
        let keys = (try? await database.pruneSyncStates(readBefore: .now.addingTimeInterval(-Self.readRetention))) ?? []
        guard !keys.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: keys.map { .deleteRecord(Self.recordID(for: $0)) })
    }

    private func report(_ error: any Error) {
        if let error = error as? CKError, error.code == .notAuthenticated {
            onEvent(.accountUnavailable)
        } else {
            onEvent(.failed(error.localizedDescription))
        }
    }

    private func loadState() -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func saveState(_ state: CKSyncEngine.State.Serialization) {
        guard engine != nil, let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stateURL, options: .atomic)
    }

    static func recordID(for key: String) -> CKRecord.ID {
        CKRecord.ID(recordName: key, zoneID: zoneID)
    }

    static func record(for state: ArticleSyncState) -> CKRecord {
        let record = state.systemFields.flatMap(Self.record(fromSystemFields:))
            ?? CKRecord(recordType: recordType, recordID: recordID(for: state.key))
        let values = record.encryptedValues
        values["url"] = state.url?.absoluteString
        values["guid"] = state.guid
        values["feedURL"] = state.feedURL.absoluteString
        values["title"] = state.title
        values["sourceTitle"] = state.sourceTitle
        values["publishedAt"] = state.publishedAt
        values["imageURL"] = state.imageURL?.absoluteString
        values["isSaved"] = Int64(state.isSaved ? 1 : 0)
        values["savedChangedAt"] = state.savedChangedAt
        values["readAt"] = state.readAt
        return record
    }

    static func state(from record: CKRecord) -> ArticleSyncState? {
        guard record.recordType == recordType else { return nil }
        let values = record.encryptedValues
        guard let guid = values["guid"] as? String,
              let feedURL = (values["feedURL"] as? String).flatMap(URL.init(string:)),
              let title = values["title"] as? String,
              let publishedAt = values["publishedAt"] as? Date
        else { return nil }
        var state = ArticleSyncState(
            url: (values["url"] as? String).flatMap(URL.init(string:)),
            guid: guid,
            feedURL: feedURL,
            title: title,
            sourceTitle: values["sourceTitle"] as? String ?? "",
            publishedAt: publishedAt,
            imageURL: (values["imageURL"] as? String).flatMap(URL.init(string:)),
            isSaved: (values["isSaved"] as? Int64) == 1,
            savedChangedAt: values["savedChangedAt"] as? Date,
            readAt: values["readAt"] as? Date,
            systemFields: systemFields(of: record)
        )
        // Der Name des Datensatzes ist maßgeblich – auch falls sich die Schlüsselbildung einmal ändert.
        state.key = record.recordID.recordName
        return state
    }

    static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    static func record(fromSystemFields data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }
}
