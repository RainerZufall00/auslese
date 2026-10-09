import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let opml = UTType(filenameExtension: "opml", conformingTo: .xml) ?? .xml
}

struct OPMLImportButton: View {
    @Environment(AppModel.self) private var model
    @State private var isImporting = false
    @State private var isWorking = false
    @State private var result: String?

    var body: some View {
        Button {
            isImporting = true
        } label: {
            HStack {
                Label("OPML importieren", systemImage: "square.and.arrow.down")
                if isWorking {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(isWorking)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.opml, .xml]) { outcome in
            guard case let .success(url) = outcome else { return }
            isWorking = true
            Task {
                defer { isWorking = false }
                do {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    let count = try await model.importOPML(try Data(contentsOf: url))
                    result = String(localized: "\(count) neue Quellen importiert.")
                } catch {
                    result = error.localizedDescription
                }
            }
        }
        .alert("OPML-Import", isPresented: Binding { result != nil } set: { if !$0 { result = nil } }) {
            Button("OK") { result = nil }
        } message: {
            Text(result ?? "")
        }
    }
}

struct OPMLExportButton: View {
    @Environment(AppModel.self) private var model
    @State private var document: OPMLDocument?

    var body: some View {
        Button {
            Task {
                if let text = try? await model.exportOPML() {
                    document = OPMLDocument(text: text)
                }
            }
        } label: {
            Label("OPML exportieren", systemImage: "square.and.arrow.up")
        }
        .fileExporter(
            isPresented: Binding { document != nil } set: { if !$0 { document = nil } },
            document: document,
            contentType: .opml,
            defaultFilename: String(localized: "Abonnements") + ".opml"
        ) { _ in
            document = nil
        }
    }
}

nonisolated struct OPMLDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.opml, .xml]
    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
