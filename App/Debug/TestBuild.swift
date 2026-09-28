import StoreKit

/// Ob die App aus Xcode oder über TestFlight läuft – dann gibt es Entwicklerwerkzeuge wie den KI-Test.
enum TestBuild {
    static func isActive() async -> Bool {
        #if DEBUG
        return true
        #else
        guard case .verified(let transaction) = try? await AppTransaction.shared else { return false }
        return transaction.environment == .sandbox || transaction.environment == .xcode
        #endif
    }
}
