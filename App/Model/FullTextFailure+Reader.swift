import FeedCore
import Foundation
import Storage

extension FullTextFailure {
    /// `nil`, wenn der Lesemodus einen Volltext gefunden hat.
    nonisolated init?(result: ExtractedArticle) {
        guard result.contentHTML == nil else { return nil }
        self = result.isShortItem ? .short : .unreadable
    }

    nonisolated init(error: any Error) {
        switch error {
        case let error as ArticleExtractionError where error.isTemporary: self = .offline
        case ArticleExtractionError.consentRequired: self = .consent
        case ArticleExtractionError.httpStatus: self = .blocked
        case is URLError: self = .offline
        default: self = .unreadable
        }
    }
}

extension Article {
    /// Der Feed liefert nur einen Anriss, und der Lesemodus hat es noch nicht versucht – oder scheiterte am Netz.
    var needsFullText: Bool {
        url != nil && wordCount < RefreshPipeline.teaserWordCount && (fullTextFetchedAt == nil || fullTextFailure == .offline)
    }
}
