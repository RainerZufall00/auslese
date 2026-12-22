import CloudBackup
import Foundation
import UIKit

/// Abgleich zwischen Geräten: Gemerktes und Gelesenes, laufend und in beide Richtungen (siehe `ReadingSync`).
extension AppModel {
    /// Startet oder stoppt den Abgleich passend zur Einstellung.
    func applySyncSetting() async {
        if isSyncEnabled, hasCompletedOnboarding, databaseError == nil {
            // Stille Push-Benachrichtigungen, damit Änderungen der anderen Geräte gleich ankommen. Ohne Nachfrage.
            UIApplication.shared.registerForRemoteNotifications()
            await readingSync.start()
        } else {
            await readingSync.stop()
            lastSyncAt = nil
            syncError = nil
        }
    }

    /// Beim Öffnen der App: Änderungen der anderen Geräte holen.
    func syncIfEnabled() async {
        guard isSyncEnabled, hasCompletedOnboarding, databaseError == nil else { return }
        if await !readingSync.isRunning {
            await applySyncSetting()
        }
        await readingSync.syncNow()
    }

    /// Nach Merken oder Lesen: den neuen Stand hochladen. Merken wird auch bei ausgeschaltetem Abgleich festgehalten,
    /// damit beim Einschalten die neuere Änderung gewinnt.
    func syncArticles(_ ids: [Int64], savedChanged: Bool) {
        guard isSyncEnabled || savedChanged else { return }
        Task { await readingSync.articlesChanged(ids, savedChanged: savedChanged) }
    }

    /// Läuft, solange die App lebt, und zeigt den Stand in den Einstellungen.
    func observeSyncEvents() async {
        for await event in syncEvents {
            switch event {
            case .synced(let date):
                lastSyncAt = date
                syncError = nil
            case .failed(let message):
                syncError = message
            case .accountUnavailable:
                syncError = String(localized: "iCloud ist nicht verfügbar. Bitte in den Einstellungen bei iCloud anmelden.")
            }
        }
    }
}
