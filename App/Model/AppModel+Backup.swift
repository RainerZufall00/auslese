import CloudBackup
import Foundation
import Intelligence
import Storage
import UIKit

/// iCloud-Backup: ein Ende-zu-Ende-verschlüsselter Datensatz in der privaten iCloud-Datenbank.
extension AppModel {
    /// Unter dieser Kennung sichert dieses Gerät. Nach einer Neuinstallation gibt es eine neue –
    /// die alte Sicherung bleibt so erhalten, bis man sie in den Einstellungen löscht.
    var backupID: String {
        if let id = defaults.string(forKey: Keys.backupID) { return id }
        let id = "device-" + UUID().uuidString
        defaults.set(id, forKey: Keys.backupID)
        return id
    }

    /// Kurz gebündelt, damit mehrere Änderungen hintereinander nur eine Sicherung auslösen.
    func scheduleBackup(immediately: Bool = false) {
        guard isBackupEnabled, hasCompletedOnboarding else { return }
        backupTask?.cancel()
        backupTask = Task {
            if !immediately {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
            }
            await backupNow()
        }
    }

    func backupNow() async {
        guard databaseError == nil else { return }
        do {
            let payload = BackupPayload(
                sources: try await database.sources(),
                interests: selectedInterests,
                region: selectedRegion,
                briefingConfiguration: try? JSONEncoder().encode(configuration),
                interestProfile: try await database.interestProfile()?.vector,
                syncEnabled: isSyncEnabled,
                deviceName: UIDevice.current.model
            )
            try await backupStore.save(payload, id: backupID)
            lastBackupAt = .now
            defaults.set(lastBackupAt, forKey: Keys.lastBackup)
            backupError = nil
        } catch {
            backupError = error.localizedDescription
        }
    }

    /// Ergebnis der Suche nach einem Backup beim ersten Start.
    enum BackupLookup: Equatable {
        case searching
        case found([StoredBackup])
        case none
        case iCloudUnavailable
        case failed(String)
    }

    /// Sucht die Backups in der privaten iCloud – sie liegen immer am selben Ort, die App findet sie ohne Zutun.
    func lookUpBackup() async -> BackupLookup {
        guard !isScreenshotDemo else { return .none }
        guard await backupStore.isAvailable() else { return .iCloudUnavailable }
        do {
            let backups = try await backupStore.list()
            return backups.isEmpty ? .none : .found(backups)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func deleteBackup(_ backup: StoredBackup) async throws {
        try await backupStore.delete(id: backup.id)
        if backup.id == backupID {
            lastBackupAt = nil
            defaults.removeObject(forKey: Keys.lastBackup)
        }
    }

    /// Was beim Ersetzen durch dieses Backup verloren ginge – für die Warnung vorher.
    func restoreLosses(_ backup: StoredBackup) async throws -> RestoreLosses {
        try await database.restoreLosses(backup.payload)
    }

    /// Macht dieses Gerät zum Stand des Backups: Quellen, Interessen, Region und Einstellungen werden ersetzt,
    /// Quellen, die dort fehlen, samt ihrer Artikel entfernt. Nur nach ausdrücklicher Bestätigung aufrufen.
    /// Danach ist das Onboarding abgeschlossen und das Backup eingeschaltet – dieses Gerät sichert aber
    /// weiter unter seiner eigenen Kennung, das wiederhergestellte Backup bleibt unverändert.
    @discardableResult
    func restoreFromBackup(_ backup: StoredBackup) async throws -> RestoreSummary {
        let summary = try await applyBackup(backup, replacing: true)
        hasCompletedOnboarding = true
        isBackupEnabled = true
        await refresh()
        return summary
    }

    /// Übernimmt Quellen, Interessen, Region und Einstellungen.
    /// - Parameter replacing: `true` ersetzt alles durch den Stand des Backups, `false` ergänzt nur und löscht nie
    ///   (im Onboarding zusätzlich zur eigenen Auswahl).
    @discardableResult
    func applyBackup(_ backup: StoredBackup, replacing: Bool = false) async throws -> RestoreSummary {
        let payload = backup.payload
        let summary = try await database.restore(payload, replacing: replacing)

        selectedInterests = replacing ? payload.interests.sorted() : Array(Set(selectedInterests).union(payload.interests)).sorted()
        defaults.set(selectedInterests, forKey: Keys.interests)
        if replacing || selectedRegion == nil {
            selectedRegion = payload.region
            defaults.set(payload.region, forKey: Keys.region)
        }
        if let data = payload.briefingConfiguration,
           let restored = try? JSONDecoder().decode(BriefingConfiguration.self, from: data) {
            configuration = restored
        }

        if payload.syncEnabled == true {
            isSyncEnabled = true
        }
        return summary
    }
}
