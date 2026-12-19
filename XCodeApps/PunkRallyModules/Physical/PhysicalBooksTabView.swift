//
//  PhysicalBooksTabView.swift
//  ink+amp
//
//  Print shelf hosted in Library -> Print (3rd segment alongside Library & Explore).
//  Supports status filters (All, Reading, Want to Read, Finished, DNF), search,
//  adding physical books, and one-tap logging.
//
//  SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import SilveranAppleKit
import SilveranKit
import SwiftUI

struct PhysicalBooksTabView: View {
    private enum StatusFilter: Hashable, Identifiable {
        case all
        case status(PhysicalBookStatus)

        var id: String {
            switch self {
                case .all: return "all"
                case .status(let s): return s.rawValue
            }
        }

        var label: String {
            switch self {
                case .all: return "All"
                case .status(let s): return s.label
            }
        }
    }

    let searchText: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var store = PhysicalBookStore.shared
    @State private var sync = PhysicalBookSyncCoordinator.shared
    @State private var filter: StatusFilter = .all
    @State private var showAddBook = false
    @State private var quickLogBookID: UUID?
    @State private var showGeneralLog = false

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(scheme: colorScheme)
    }

    private var filterOptions: [StatusFilter] {
        [.all] + PhysicalBookStatus.allCases.map { .status($0) }
    }

    private var filteredBooks: [PhysicalBookRecord] {
        let base: [PhysicalBookRecord] = {
            switch filter {
                case .all: return store.activeBooks
                case .status(let s): return store.books(with: s)
            }
        }()
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { book in
            book.title.lowercased().contains(q)
                || (book.authorLine?.lowercased().contains(q) ?? false)
        }
    }

    private func count(for option: StatusFilter) -> Int {
        switch option {
            case .all: return store.activeBooks.count
            case .status(let s): return store.count(for: s)
        }
    }

    var body: some View {
        let _ = store.revision
        let _ = sync.revision
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                actionHeader
                statusFilterBar

                if filteredBooks.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredBooks) { book in
                            bookRowCard(book)
                        }
                    }
                }

                syncFooter
            }
            .padding(.horizontal, PunkRallyTheme.Metric.screenInset)
            .padding(.vertical, 12)
        }
        .background(chrome.bg)
        .refreshable {
            await sync.syncNow(reason: "printRefresh")
        }
        .sheet(isPresented: $showAddBook) {
            AddPhysicalBookSheet(initialStatus: preferredNewBookStatus)
        }
        .sheet(
            isPresented: Binding(
                get: { quickLogBookID != nil },
                set: { if !$0 { quickLogBookID = nil } }
            )
        ) {
            if let id = quickLogBookID {
                PhysicalLogReadingSheet(initialBookID: id)
            }
        }
        .sheet(isPresented: $showGeneralLog) {
            PhysicalLogReadingSheet()
        }
    }

    private var preferredNewBookStatus: PhysicalBookStatus {
        if case .status(let s) = filter { return s }
        return .reading
    }

    private var actionHeader: some View {
        HStack(spacing: 10) {
            Button {
                showAddBook = true
            } label: {
                Label("Add Book", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(PunkRallyTheme.Accent.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            Button {
                showGeneralLog = true
            } label: {
                Label("Log Reading", systemImage: "timer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(chrome.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(chrome.border, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private var statusFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filterOptions) { option in
                    let isSelected = filter == option
                    let itemCount = count(for: option)
                    Button {
                        filter = option
                    } label: {
                        HStack(spacing: 5) {
                            Text(option.label)
                                .font(.caption.weight(.semibold))
                            Text("\(itemCount)")
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .opacity(0.8)
                        }
                        .foregroundStyle(isSelected ? .white : chrome.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? PunkRallyTheme.Accent.primary : chrome.surface
                        )
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? Color.clear : chrome.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func bookRowCard(_ book: PhysicalBookRecord) -> some View {
        let pace = store.paceSummary(for: book)
        return HStack(spacing: 12) {
            NavigationLink {
                PhysicalBookDetailView(bookID: book.id)
            } label: {
                HStack(spacing: 12) {
                    PhysicalBookCoverView(coverURL: book.coverURL, width: 54, height: 82)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            KindBadgeView(kind: .print, scheme: colorScheme)
                            Text(book.status.label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(chrome.textMuted)
                        }

                        Text(book.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(chrome.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let author = book.authorLine {
                            Text(author)
                                .font(.caption)
                                .foregroundStyle(chrome.textMuted)
                                .lineLimit(1)
                        }

                        HStack(spacing: 8) {
                            if let caption = book.progressCaption {
                                Text(caption)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(PunkRallyTheme.Accent.primary)
                                    .monospacedDigit()
                            }
                            if let pph = pace.pagesPerHour {
                                Text("\(Int(pph.rounded())) p/hr")
                                    .font(.caption2)
                                    .foregroundStyle(chrome.textFaint)
                                    .monospacedDigit()
                            }
                        }

                        if book.totalPages != nil || book.status == .finished {
                            ProgressView(value: book.progressFraction)
                                .tint(
                                    book.status == .finished
                                        ? PunkRallyTheme.Accent.success
                                        : PunkRallyTheme.Accent.primary
                                )
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)

            Button {
                quickLogBookID = book.id
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(PunkRallyTheme.Accent.primary)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log reading for \(book.title)")
        }
        .padding(12)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "book.pages")
                .font(.system(size: 38))
                .foregroundStyle(chrome.textFaint)
            Text(emptyTitle)
                .font(.headline)
                .foregroundStyle(chrome.text)
            Text(emptySubtitle)
                .font(.subheadline)
                .foregroundStyle(chrome.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            if searchText.isEmpty {
                Button {
                    showAddBook = true
                } label: {
                    Label("Add Physical Book", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(PunkRallyTheme.Accent.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 16)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    private var emptyTitle: String {
        if !searchText.isEmpty {
            return "No matching print books"
        }
        switch filter {
            case .all: return "No physical books yet"
            case .status(let s): return "Nothing in \(s.fullLabel)"
        }
    }

    private var emptySubtitle: String {
        if !searchText.isEmpty {
            return "Try another title or author."
        }
        return "Track books you read on paper at home — every session counts toward your streak and daily reading goal."
    }

    private var syncFooter: some View {
        let canRetry = sync.status != .syncing
        return Button {
            guard canRetry else { return }
            Task { await sync.syncNow(reason: "footerRetry") }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: sync.status.footerSymbol)
                Text(
                    sync.status == .offlineLocalOnly
                        ? "Print shelf offline · Tap to retry"
                        : (sync.status == .syncing ? "Syncing print shelf…" : "Print shelf synced across devices")
                )
            }
            .font(.caption2)
            .foregroundStyle(chrome.textFaint)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
        .buttonStyle(.plain)
        .disabled(!canRetry)
    }
}
#endif
