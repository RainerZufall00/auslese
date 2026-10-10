import CloudBackup
import SwiftUI

/// Alle Backups in der eigenen iCloud – eins pro Gerät. Antippen stellt wieder her, Wischen löscht.
struct BackupListView: View {
    @Environment(AppModel.self) private var model
    @State private var lookup = AppModel.BackupLookup.searching
    @State private var restoring: StoredBackup?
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
                        Button { restoring = backup } label: {
                            BackupLabel(backup: backup, isThisDevice: backup.id == model.backupID)
                        }
                        .tint(.primary)
                        .swipeActions {
                            Button("Löschen", role: .destructive) { deleting = backup }
                        }
                    }
                } footer: {
                    Text("Jedes Gerät sichert für sich. Antippen stellt ein Backup auf diesem Gerät wieder her: Fehlende Quellen werden hinzugefügt, vorhandene übernehmen die gesicherten Einstellungen. Es wird nichts gelöscht.")
                }
            }
        }
        .disabled(isWorking)
        .navigationTitle("Backups in iCloud")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Aus iCloud wiederherstellen?", isPresented: Binding { restoring != nil } set: { if !$0 { restoring = nil } }, titleVisibility: .visible, presenting: restoring) { backup in
            Button("Wiederherstellen") { restore(backup) }
        } message: { backup in
            Text("\(BackupLabel.title(of: backup, isThisDevice: backup.id == model.backupID)) mit \(backup.payload.sources.count) Quellen. Fehlende Quellen werden hinzugefügt, es wird nichts gelöscht.")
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

    private func restore(_ backup: StoredBackup) {
        isWorking = true
        Task {
            do {
                let summary = try await model.restoreFromBackup(backup)
                result = String(localized: "\(summary.addedSources) Quellen hinzugefügt, \(summary.updatedSources) aktualisiert.")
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
