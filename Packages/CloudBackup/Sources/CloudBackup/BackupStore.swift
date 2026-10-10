import CloudKit
import Foundation

/// Ein gespeichertes Backup. Jedes Gerät sichert unter seiner eigenen Kennung – ein neu eingerichtetes Gerät
/// überschreibt so nie die Sicherung eines anderen (oder seine eigene von vor der Neuinstallation).
public struct StoredBackup: Sendable, Hashable, Identifiable {
    public var id: String
    public var payload: BackupPayload
    public var savedAt: Date

    public init(id: String, payload: BackupPayload, savedAt: Date) {
        self.id = id
        self.payload = payload
        self.savedAt = savedAt
    }
}

public protocol BackupStore: Sendable {
    /// Ob ein iCloud-Konto verfügbar ist.
    func isAvailable() async -> Bool
    /// Alle Backups in dieser iCloud, das neueste zuerst.
    func list() async throws -> [StoredBackup]
    /// Sichert unter der Kennung dieses Geräts und ersetzt nur dessen frühere Sicherung.
    func save(_ payload: BackupPayload, id: String) async throws
    func delete(id: String) async throws
}

extension BackupStore {
    public func load(id: String) async throws -> StoredBackup? {
        try await list().first { $0.id == id }
    }
}

public enum BackupError: Error, LocalizedError, Equatable {
    case iCloudUnavailable
    case unsupportedVersion(Int)

    /// Übersetzt im String Catalog der App (`String(localized:)` liest aus dem Haupt-Bundle).
    public var errorDescription: String? {
        switch self {
        case .iCloudUnavailable: String(localized: "iCloud ist auf diesem Gerät nicht verfügbar. Bitte in den Einstellungen bei iCloud anmelden.")
        case .unsupportedVersion: String(localized: "Dieses Backup stammt aus einer neueren Version der App.")
        }
    }
}

/// Speichert jedes Backup als einen Datensatz in der privaten iCloud-Datenbank des Nutzers, einen pro Gerät,
/// in der eigenen Zone „Backups“ – die lässt sich ohne Abfrage-Index vollständig auflisten.
/// Der Inhalt liegt in `encryptedValues` und ist damit Ende-zu-Ende-verschlüsselt:
/// Die Schlüssel liegen im iCloud-Schlüsselbund des Nutzers, auch Apple kann ihn nicht lesen.
public struct CloudKitBackupStore: BackupStore {
    static let recordType = "Backup"
    static let zoneID = CKRecordZone.ID(zoneName: "Backups")
    /// Bis Build 16 gab es nur dieses eine Backup in der Standardzone, von jedem Gerät überschrieben.
    /// Es wird weiter angezeigt und lässt sich wiederherstellen, aber nicht mehr beschrieben.
    static let legacyRecordID = CKRecord.ID(recordName: "backup")
    static let legacyID = "backup"
    static let payloadKey = "payload"

    private let containerIdentifier: String

    public init(containerIdentifier: String) {
        self.containerIdentifier = containerIdentifier
    }

    private var container: CKContainer { CKContainer(identifier: containerIdentifier) }
    private var database: CKDatabase { container.privateCloudDatabase }

    private func recordID(for id: String) -> CKRecord.ID {
        id == Self.legacyID ? Self.legacyRecordID : CKRecord.ID(recordName: id, zoneID: Self.zoneID)
    }

    public func isAvailable() async -> Bool {
        (try? await container.accountStatus()) == .available
    }

    public func list() async throws -> [StoredBackup] {
        guard await isAvailable() else { throw BackupError.iCloudUnavailable }
        var backups: [StoredBackup] = []
        do {
            let legacy = try await database.record(for: Self.legacyRecordID)
            if let backup = Self.backup(from: legacy, id: Self.legacyID) { backups.append(backup) }
        } catch let error as CKError where error.code == .unknownItem {}

        var token: CKServerChangeToken?
        do {
            while true {
                let changes = try await database.recordZoneChanges(inZoneWith: Self.zoneID, since: token)
                for result in changes.modificationResultsByID.values {
                    guard case .success(let modification) = result else { continue }
                    let record = modification.record
                    if let backup = Self.backup(from: record, id: record.recordID.recordName) { backups.append(backup) }
                }
                token = changes.changeToken
                if !changes.moreComing { break }
            }
        } catch let error as CKError where error.code == .zoneNotFound {}

        let readable = backups.filter { $0.payload.version <= BackupPayload.currentVersion }
        if readable.isEmpty, let newer = backups.first {
            throw BackupError.unsupportedVersion(newer.payload.version)
        }
        return readable.sorted { $0.savedAt > $1.savedAt }
    }

    static func backup(from record: CKRecord, id: String) -> StoredBackup? {
        guard record.recordType == recordType,
              let data = record.encryptedValues[payloadKey] as? Data,
              let payload = try? BackupPayload.decode(data) else { return nil }
        return StoredBackup(id: id, payload: payload, savedAt: record.modificationDate ?? payload.createdAt)
    }

    public func save(_ payload: BackupPayload, id: String) async throws {
        guard await isAvailable() else { throw BackupError.iCloudUnavailable }
        precondition(id != Self.legacyID, "Das alte gemeinsame Backup wird nicht mehr beschrieben.")
        let record = CKRecord(recordType: Self.recordType, recordID: recordID(for: id))
        record.encryptedValues[Self.payloadKey] = try payload.encoded()
        do {
            try await write(record)
        } catch let error as CKError where error.code == .zoneNotFound {
            _ = try await database.save(CKRecordZone(zoneID: Self.zoneID))
            try await write(record)
        }
    }

    /// Ein Datensatz pro Gerät, immer komplett überschrieben – nur dieses Gerät schreibt ihn.
    private func write(_ record: CKRecord) async throws {
        let (results, _) = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
        _ = try results[record.recordID]?.get()
    }

    public func delete(id: String) async throws {
        guard await isAvailable() else { throw BackupError.iCloudUnavailable }
        do {
            _ = try await database.deleteRecord(withID: recordID(for: id))
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            return
        }
    }
}

/// Für Tests und Vorschauen.
public actor InMemoryBackupStore: BackupStore {
    private var stored: [String: StoredBackup] = [:]
    private let available: Bool

    public init(available: Bool = true) {
        self.available = available
    }

    public func isAvailable() async -> Bool { available }

    public func list() async throws -> [StoredBackup] {
        guard available else { throw BackupError.iCloudUnavailable }
        return stored.values.sorted { $0.savedAt > $1.savedAt }
    }

    public func save(_ payload: BackupPayload, id: String) async throws {
        guard available else { throw BackupError.iCloudUnavailable }
        stored[id] = StoredBackup(id: id, payload: payload, savedAt: .now)
    }

    public func delete(id: String) async throws {
        stored[id] = nil
    }
}
