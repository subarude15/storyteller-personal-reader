#if os(iOS) || os(macOS)
import SwiftUI

typealias MetadataEditorAction = @MainActor @Sendable ([BookID]) -> Void
typealias BookSearchAndLinkAction = @MainActor @Sendable (BookID) -> Void

private struct MetadataEditorActionKey: EnvironmentKey {
    static let defaultValue: MetadataEditorAction? = nil
}

private struct BookSearchAndLinkActionKey: EnvironmentKey {
    static let defaultValue: BookSearchAndLinkAction? = nil
}

extension EnvironmentValues {
    var editMetadataAction: MetadataEditorAction? {
        get { self[MetadataEditorActionKey.self] }
        set { self[MetadataEditorActionKey.self] = newValue }
    }

    var searchAndLinkBookAction: BookSearchAndLinkAction? {
        get { self[BookSearchAndLinkActionKey.self] }
        set { self[BookSearchAndLinkActionKey.self] = newValue }
    }
}

#endif
