import Storage
import SwiftUI

extension View {
    /// Übernimmt jeden neuen Stand einer Datenbank-Beobachtung, solange die Ansicht sichtbar ist.
    /// Ändert sich `id`, beginnt die Beobachtung neu (etwa bei einem neuen Suchbegriff) – nach `delay`,
    /// damit schnelles Tippen nicht jedes Mal eine Abfrage startet.
    func observing<Value: Sendable, ID: Equatable>(
        _ observation: @escaping () -> DatabaseObservation<Value>,
        id: ID,
        delay: Duration = .zero,
        perform: @escaping (Value) -> Void
    ) -> some View {
        task(id: id) {
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            do {
                for try await value in observation() {
                    perform(value)
                }
            } catch {
                // Die Beobachtung endet nur, wenn die Datenbank nicht lesbar ist – dann bleibt der letzte Stand stehen.
            }
        }
    }

    func observing<Value: Sendable>(
        _ observation: @escaping () -> DatabaseObservation<Value>,
        perform: @escaping (Value) -> Void
    ) -> some View {
        observing(observation, id: 0, perform: perform)
    }
}
