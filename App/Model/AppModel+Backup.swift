import CloudBackup
import Foundation
import Intelligence
import Storage

/// iCloud-Backup: ein Ende-zu-Ende-verschlüsselter Datensatz in der privaten iCloud-Datenbank.
extension AppModel {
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
        do {
            let payload = BackupPayload(
                sources: try await database.sources(),
                interests: selectedInterests,
                region: selectedRegion,
                briefingConfiguration: try? JSONEncoder().encode(configuration),
                interestProfile: try await database.interestProfile()?.vector,
                syncEnabled: isSyncEnabled
            )
            try await backupStore.save(payload)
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
        case found(sourceCount: Int, savedAt: Date)
        case none
        case iCloudUnavailable
        case failed(String)
    }

    /// Sucht das Backup in der privaten iCloud – es liegt immer am selben Ort, die App findet es ohne Zutun.
    func lookUpBackup() async -> BackupLookup {
        guard !isScreenshotDemo else { return .none }
        guard await backupStore.isAvailable() else { return .iCloudUnavailable }
        do {
            guard let backup = try await backupStore.load() else { return .none }
            return .found(sourceCount: backup.payload.sources.count, savedAt: backup.savedAt)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Stellt Quellen und Einstellungen wieder her. Vorhandenes bleibt erhalten, es wird nichts gelöscht.
    /// Danach ist das Onboarding abgeschlossen und das Backup eingeschaltet.
    @discardableResult
    func restoreFromBackup() async throws -> RestoreSummary {
        guard let backup = try await backupStore.load() else { return RestoreSummary(addedSources: 0, updatedSources: 0) }
        let payload = backup.payload
        let summary = try await database.restore(payload)

        selectedInterests = Array(Set(selectedInterests).union(payload.interests)).sorted()
        defaults.set(selectedInterests, forKey: Keys.interests)
        if selectedRegion == nil, let region = payload.region {
            selectedRegion = region
            defaults.set(region, forKey: Keys.region)
        }
        if let data = payload.briefingConfiguration,
           let restored = try? JSONDecoder().decode(BriefingConfiguration.self, from: data) {
            configuration = restored
        }

        hasCompletedOnboarding = true
        isBackupEnabled = true
        lastBackupAt = backup.savedAt
        if payload.syncEnabled == true {
            isSyncEnabled = true
        }
        await refresh()
        return summary
    }
}
