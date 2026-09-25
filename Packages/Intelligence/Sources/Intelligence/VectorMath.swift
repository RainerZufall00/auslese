import Foundation

/// Kleine, reine Vektor-Hilfen. Vektoren werden roh gespeichert und erst beim Vergleich zentriert:
/// Kontext-Embeddings liegen alle in einem engen Kegel (Anisotropie), erst nach Abzug des
/// Korpus-Mittelwerts trennen sich Themen deutlich.
public enum VectorMath {
    public static func dot(_ a: [Float], _ b: [Float]) -> Float {
        precondition(a.count == b.count, "Dimensionen passen nicht")
        var sum: Float = 0
        for i in a.indices { sum += a[i] * b[i] }
        return sum
    }

    public static func normalized(_ v: [Float]) -> [Float] {
        let length = dot(v, v).squareRoot()
        guard length > 0 else { return v }
        return v.map { $0 / length }
    }

    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        let denominator = (dot(a, a) * dot(b, b)).squareRoot()
        return denominator > 0 ? dot(a, b) / denominator : 0
    }

    public static func mean(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for v in vectors where v.count == sum.count {
            for i in v.indices { sum[i] += v[i] }
        }
        return sum.map { $0 / Float(vectors.count) }
    }

    /// Zieht den Korpus-Mittelwert ab und normiert auf Länge 1 – danach ist das Skalarprodukt der Kosinus.
    public static func centered(_ v: [Float], mean: [Float]?) -> [Float] {
        guard let mean, mean.count == v.count else { return normalized(v) }
        return normalized(zip(v, mean).map { $0 - $1 })
    }
}
