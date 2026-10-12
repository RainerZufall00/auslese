import CloudBackup
import Storage
import SwiftUI

/// Alle Backups in der eigenen iCloud – eins pro Gerät. Antippen ersetzt nach einer Warnung den Stand dieses Geräts, Wischen löscht.
struct BackupListView: View {
    @Environment(AppModel.self) private var model
    @State private var lookup = AppModel.BackupLookup.searching
    @State private var restoring: StoredBackup?
    @State private var losses: RestoreLosses?
    @State private var deleting: StoredBackup?
    @State private var isWorking = false
    @State private var result: String?

    var body: some View {
        List {
            switch lookup {
            case .searching:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Suche nach Backups in iCloud …").foregroundStyle(.secondary)
                }
            case .none:
                Text("In iCloud gibt es noch kein Backup.").foregroundStyle(.secondary)
            case .iCloudUnavailable:
                Text(BackupError.iCloudUnavailable.localizedDescription).foregroundStyle(.secondary)
            case .failed(let message):
                Text(message).foregroundStyle(.red)
            case .found(let backups):
                Section {
                    ForEach(backups) { backup in
                        Button { confirmRestore(backup) } label: {
                            BackupLabel(backup: backup, isThisDevice: backup.id == model.backupID)
                        }
                        .tint(.primary)
                        .swipeActions {
                            Button("Löschen", role: .destructive) { deleting = backup }
                        }
                    }
                } footer: {
                    Text("Jedes Gerät sichert für sich. Antippen ersetzt Quellen, Interessen und Einstellungen dieses Geräts durch das Backup – vorher siehst du, was dabei wegfällt.")
                }
            }
        }
        .disabled(isWorking)
        .navigationTitle("Backups in iCloud")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Dieses Gerät ersetzen?", isPresented: Binding { restoring != nil } set: { if !$0 { restoring = nil } }, titleVisibility: .visible, presenting: restoring) { backup in
            Button("Ersetzen", role: .destructive) { restore(backup) }
        } message: { backup in
            Text(restoreWarning(for: backup))
        }
        .confirmationDialog("Backup löschen?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible, presenting: deleting) { backup in
            Button("Löschen", role: .destructive) { delete(backup) }
        } message: { _ in
            Text("Das Backup wird aus iCloud entfernt. Die Daten auf deinen Geräten bleiben erhalten.")
        }
        .alert("iCloud", isPresented: Binding { result != nil } set: { if !$0 { result = nil } }) {
            Button("OK") { result = nil }
        } message: {
            Text(result ?? "")
        }
    }

    private func load() async {
        lookup = await model.lookUpBackup()
    }

    /// Erst nachsehen, was wegfiele – die Warnung nennt es konkret.
    private func confirmRestore(_ backup: StoredBackup) {
        isWorking = true
        Task {
            losses = try? await model.restoreLosses(backup)
            restoring = backup
            isWorking = false
        }
    }

    private func restoreWarning(for backup: StoredBackup) -> String {
        var text = String(localized: "Quellen, Interessen und Einstellungen werden durch das Backup „\(BackupLabel.title(of: backup, isThisDevice: backup.id == model.backupID))“ mit \(backup.payload.sources.count) Quellen ersetzt.")
        if let losses, !losses.sources.isEmpty {
            var names = ListFormatter.localizedString(byJoining: losses.sources.prefix(5).map(\.title))
            if losses.sources.count > 5 { names += " …" }
            text += "\n\n" + String(localized: "Entfernt werden \(losses.sources.count) Quellen samt ihrer Artikel: \(names)")
            if losses.savedArticles > 0 {
                text += " " + String(localized: "Darunter \(losses.savedArticles) gemerkte Artikel.")
            }
        }
        return text
    }

    private func restore(_ backup: StoredBackup) {
        isWorking = true
        Task {
            do {
                let summary = try await model.restoreFromBackup(backup)
                result = summary.removedSources > 0
                    ? String(localized: "\(summary.addedSources) Quellen hinzugefügt, \(summary.updatedSources) aktualisiert, \(summary.removedSources) entfernt.")
                    : String(localized: "\(summary.addedSources) Quellen hinzugefügt, \(summary.updatedSources) aktualisiert.")
            } catch {
                result = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func delete(_ backup: StoredBackup) {
        isWorking = true
        Task {
            do {
                try await model.deleteBackup(backup)
                await load()
            } catch {
                result = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// „iPad“ mit Anzahl der Quellen und Alter – so lassen sich mehrere Backups auseinanderhalten.
struct BackupLabel: View {
    let backup: StoredBackup
    var isThisDevice = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(Self.title(of: backup, isThisDevice: isThisDevice), systemImage: Self.symbol(of: backup))
            Text("\(backup.payload.sources.count) Quellen · gesichert \(backup.savedAt, format: .relative(presentation: .named))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    static func title(of backup: StoredBackup, isThisDevice: Bool) -> String {
        if isThisDevice { return String(localized: "Dieses Gerät") }
        return backup.payload.deviceName ?? String(localized: "Älteres Backup")
    }

    static func symbol(of backup: StoredBackup) -> String {
        switch backup.payload.deviceName {
        case "iPad": "ipad"
        case "iPhone": "iphone"
        default: "icloud"
        }
    }
}
