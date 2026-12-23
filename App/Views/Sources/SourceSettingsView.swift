import FeedCore
import Storage
import SwiftUI

struct SourceSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var source: Source
    @State private var isConfirmingUnfollow = false
    @State private var isShowingBrowser = false

    init(source: Source) {
        _source = State(initialValue: source)
    }

    /// Mit Abo sind Bezahlartikel ohnehin sichtbar.
    private var showsPaywalled: Binding<Bool> {
        Binding { source.allowsPaywalled } set: { source.showsPaywalled = $0 }
    }

    /// Die Website der Quelle, für die der Lesemodus Cookies mitschicken darf (siehe `ReaderCookies`).
    private var readerSite: String? {
        ReaderCookies.site(of: source.siteURL ?? source.feedURL)
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $source.title)
                TopicPicker(selection: $source.category)
            } footer: {
                Text("Über das Thema findest du die Quelle beim Stöbern nach Themen im Briefing.")
            }

            Section {
                Picker("Rolle", selection: $source.role) {
                    ForEach(SourceRole.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text(source.role.explanation)
            }

            Section {
                Picker("Im Briefing", selection: $source.mode) {
                    ForEach(SourceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Bei „Nur Highlights“ erscheint höchstens ein Artikel dieser Quelle in „Für dich“.")
            }

            Section {
                Toggle("Bezahlartikel zeigen", isOn: showsPaywalled)
                    .disabled(source.hasSubscription)
                Toggle("Ich habe hier ein Abo", isOn: $source.hasSubscription)
            } header: {
                Text("Bezahlartikel")
            } footer: {
                Text(source.hasSubscription
                    ? "Bezahlartikel dieser Quelle erscheinen ohne Kennzeichnung. Lesen kannst du sie mit deinem Login über „Original öffnen“."
                    : "Normalerweise blendet die App Bezahlartikel aus (Einstellungen → Inhalte). Hier kannst du sie für diese Quelle trotzdem zeigen – sie bleiben gekennzeichnet.")
            }

            Section {
                Picker("Lebensdauer", selection: $source.velocityOverride) {
                    Text("Automatisch – \(Text(source.velocity.title))").tag(Velocity?.none)
                    ForEach(Velocity.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
            } footer: {
                Text("Wie lange Artikel im Briefing bleiben, bevor sie still ins Archiv wandern. Automatisch geschätzt aus der Veröffentlichungsfrequenz; lange Texte leben länger.")
            }

            if let site = readerSite {
                Section {
                    Toggle("Eigene Zustimmung und Anmeldung nutzen", isOn: Binding {
                        model.readerCookieSites.contains(site)
                    } set: { isOn in
                        if isOn {
                            Task { await model.allowReaderCookies(site: site) }
                        } else {
                            model.readerCookieSites.remove(site)
                        }
                    })
                    Button("\(site) im Browser öffnen") { isShowingBrowser = true }
                } header: {
                    Text("Lesemodus")
                } footer: {
                    Text("Verlangt \(site) eine Cookie-Zustimmung, oder hast du dort ein Abo? Stimme im Browser selbst zu oder melde dich an – mit dem Schalter schickt der Lesemodus dann die Cookies dieser Website mit, nur an sie. Die App stimmt nie von selbst zu.")
                }
            }

            Section("Status") {
                LabeledContent("Zustand") {
                    HStack(spacing: 4) {
                        if let symbol = source.health.symbol {
                            Image(systemName: symbol).foregroundStyle(source.health.tint)
                        }
                        Text(source.health.title)
                    }
                }
                if let lastFetchedAt = source.lastFetchedAt {
                    LabeledContent("Zuletzt abgerufen") {
                        Text(lastFetchedAt, format: .relative(presentation: .named))
                    }
                }
                if let lastNewArticleAt = source.lastNewArticleAt {
                    LabeledContent("Neuester Artikel") {
                        Text(lastNewArticleAt, format: .relative(presentation: .named))
                    }
                }
                if let lastError = source.lastError {
                    LabeledContent("Letzter Fehler", value: lastError)
                }
            }

            Section("Adressen") {
                if let siteURL = source.siteURL {
                    Link(destination: siteURL) {
                        LabeledContent("Website", value: siteURL.host() ?? siteURL.absoluteString)
                    }
                }
                LabeledContent("Feed") {
                    Text(source.feedURL.absoluteString)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }

            Section {
                Button("Entfolgen", role: .destructive) { isConfirmingUnfollow = true }
            }
        }
        .sheet(isPresented: $isShowingBrowser) {
            if let site = readerSite {
                InAppBrowser(url: source.siteURL ?? URL(string: "https://\(site)")!, remembersReader: false)
            }
        }
        .navigationTitle(source.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig", systemImage: "checkmark") {
                    Task {
                        await model.update(source)
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Abbrechen", systemImage: "xmark", role: .cancel) { dismiss() }
            }
        }
        .confirmationDialog("\(source.title) entfolgen?", isPresented: $isConfirmingUnfollow, titleVisibility: .visible) {
            Button("Entfolgen", role: .destructive) {
                Task {
                    await model.unsubscribe(source)
                    dismiss()
                }
            }
        } message: {
            Text("Die Artikel dieser Quelle werden entfernt. Gemerkte Artikel gehen dabei ebenfalls verloren.")
        }
    }
}

/// Thema einer Quelle – aus dem Katalog, dazu Lokales.
struct TopicPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: String?
    var noneTitle: LocalizedStringKey = "Ohne Thema"

    var body: some View {
        Picker("Thema", selection: $selection) {
            Text(noneTitle).tag(String?.none)
            Text(model.categoryTitle(Catalog.regionalCategory)).tag(Optional(Catalog.regionalCategory))
            if selection == Catalog.travelCategory {
                Text(model.categoryTitle(Catalog.travelCategory)).tag(Optional(Catalog.travelCategory))
            }
            ForEach(model.catalog.interestGroups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.interests) { interest in
                        Text(interest.title).tag(Optional(interest.id))
                    }
                }
            }
        }
    }
}
