import ImageIO
import SwiftUI
import UIKit

/// Bild aus dem Netz, verkleinert auf die angezeigte Größe und im Speicher gehalten.
///
/// `AsyncImage` dekodiert jedes Bild in voller Größe (oft 1200 px für ein 64-pt-Vorschaubild) und lädt es nach dem
/// Zurückscrollen neu – beides kostet beim Scrollen Bilder pro Sekunde. Hier dekodiert ImageIO direkt in der
/// Zielgröße, abseits des Main Threads, und bereits geladene Bilder erscheinen sofort.
struct RemoteImage<Placeholder: View>: View {
    let url: URL
    /// Längste Kante in Punkten, in der das Bild höchstens gebraucht wird.
    let maxSize: CGFloat
    @ViewBuilder var placeholder: () -> Placeholder
    @Environment(\.displayScale) private var displayScale
    @State private var loaded: UIImage?

    var body: some View {
        let pixels = Int(maxSize * displayScale)
        let image = loaded ?? ImagePipeline.shared.cachedImage(for: url, maxPixelSize: pixels)
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .animation(.easeOut(duration: 0.2), value: image != nil)
        .task(id: url) {
            guard image == nil else { return }
            loaded = await ImagePipeline.shared.image(for: url, maxPixelSize: pixels)
        }
    }
}

extension RemoteImage where Placeholder == Color {
    init(url: URL, maxSize: CGFloat) {
        self.init(url: url, maxSize: maxSize) { Color(uiColor: .quaternarySystemFill) }
    }
}

/// Lädt und verkleinert Bilder; gleiche Anfragen laufen nur einmal.
actor ImagePipeline {
    static let shared = ImagePipeline()

    private nonisolated let memory = MemoryCache()
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // Die Originale auf der Platte: Nach einem Neustart der App kommen sie ohne Netz wieder.
        configuration.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 150 << 20)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()
    private var running: [NSString: Task<UIImage?, Never>] = [:]

    nonisolated func cachedImage(for url: URL, maxPixelSize: Int) -> UIImage? {
        memory.object(forKey: Self.key(url, maxPixelSize))
    }

    func image(for url: URL, maxPixelSize: Int) async -> UIImage? {
        let key = Self.key(url, maxPixelSize)
        if let image = memory.object(forKey: key) { return image }
        if let task = running[key] { return await task.value }
        let session = session
        let task = Task<UIImage?, Never>(priority: .utility) {
            guard let (data, _) = try? await session.data(from: url) else { return nil }
            return Self.downsample(data, maxPixelSize: maxPixelSize)
        }
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image { memory.setObject(image, forKey: key) }
        return image
    }

    private nonisolated static func key(_ url: URL, _ maxPixelSize: Int) -> NSString {
        "\(maxPixelSize)|\(url.absoluteString)" as NSString
    }

    /// Dekodiert nur so viele Pixel wie nötig – statt das ganze Bild zu entpacken und dann zu skalieren.
    private nonisolated static func downsample(_ data: Data, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map(UIImage.init(cgImage:))
    }
}

/// Verkleinerte Bilder im Speicher – `NSCache` ist threadsicher und gibt bei Speicherdruck selbst frei.
private nonisolated final class MemoryCache: @unchecked Sendable {
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    func object(forKey key: NSString) -> UIImage? { cache.object(forKey: key) }
    func setObject(_ image: UIImage, forKey key: NSString) { cache.setObject(image, forKey: key) }
}
