import CloudKit
import Foundation

public protocol BackupStore: Sendable {
    /// Ob ein iCloud-Konto verfügbar ist.
    func isAvailable() async -> Bool
    /// Das gespeicherte Backup, falls vorhanden – mit dem Zeitpunkt der letzten Sicherung.
    func load() async throws -> (payload: BackupPayload, savedAt: Date)?
    func save(_ payload: BackupPayload) async throws
    func delete() async throws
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

/// Speichert das Backup als einen einzigen Datensatz in der privaten iCloud-Datenbank des Nutzers.
/// Der Inhalt liegt in `encryptedValues` und ist damit Ende-zu-Ende-verschlüsselt:
/// Die Schlüssel liegen im iCloud-Schlüsselbund des Nutzers, auch Apple kann ihn nicht lesen.
public struct CloudKitBackupStore: BackupStore {
    static let recordType = "Backup"
    static let recordName = "backup"
    static let payloadKey = "payload"

    private let containerIdentifier: String

    public init(containerIdentifier: String) {
        self.containerIdentifier = containerIdentifier
    }

    private var container: CKContainer { CKContainer(identifier: containerIdentifier) }
    private var database: CKDatabase { container.privateCloudDatabase }
    private var recordID: CKRecord.ID { CKRecord.ID(recordName: Self.recordName) }

    public func isAvailable() async -> Bool {
        (try? await container.accountStatus()) == .available
    }

    public func load() async throws -> (payload: BackupPayload, savedAt: Date)? {
        guard await isAvailable() else { throw BackupError.iCloudUnavailable }
        do {
            let record = try await database.record(for: recordID)
            guard let data = record.encryptedValues[Self.payloadKey] as? Data else { return nil }
            let payload = try BackupPayload.decode(data)
            guard payload.version <= BackupPayload.currentVersion else {
                throw BackupError.unsupportedVersion(payload.version)
            }
            return (payload, record.modificationDate ?? payload.createdAt)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    public func save(_ payload: BackupPayload) async throws {
        guard await isAvailable() else { throw BackupError.iCloudUnavailable }
        let record = CKRecord(recordType: Self.recordType, recordID: recordID)
        record.encryptedValues[Self.payloadKey] = try payload.encoded()
        // Ein einziger Datensatz, immer komplett überschrieben – keine Konflikte zwischen Geräten.
        _ = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
    }

    public func delete() async throws {
        guard await isAvailable() else { throw BackupError.iCloudUnavailable }
        do {
            _ = try await database.deleteRecord(withID: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return
        }
    }
}

/// Für Tests und Vorschauen.
public actor InMemoryBackupStore: BackupStore {
    private var stored: (payload: BackupPayload, savedAt: Date)?
    private let available: Bool

    public init(available: Bool = true) {
        self.available = available
    }

    public func isAvailable() async -> Bool { available }

    public func load() async throws -> (payload: BackupPayload, savedAt: Date)? {
        guard available else { throw BackupError.iCloudUnavailable }
        return stored
    }

    public func save(_ payload: BackupPayload) async throws {
        guard available else { throw BackupError.iCloudUnavailable }
        stored = (payload, .now)
    }

    public func delete() async throws {
        stored = nil
    }
}
