#if os(iOS)
import SwiftUI

/// Navigation wrapper around the shared book-details surface.
struct iOSBookDetailView: View {
    let item: BookMetadata
    let mediaKind: MediaKind

    @Environment(MediaViewModel.self) private var mediaViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismissDetail
    @Environment(\.editMetadataAction) private var editMetadataAction
    @Environment(\.searchAndLinkBookAction) private var searchAndLinkBookAction
    @State private var selectedStatusName: String?
    @State private var isUpdatingStatus = false
    @State private var showOfflineError = false
    @State private var showingOptionsSheet = false
    @State private var isShowingRelatedBook = false

    private var currentItem: BookMetadata {
        mediaViewModel.library.bookMetaData.first { $0.id == item.id } ?? item
    }

    private var sortedStatuses: [BookStatus] {
        mediaViewModel.availableStatusesBySourceID[currentItem.sourceID] ?? []
    }

    var body: some View {
        MediaGridInfoSidebar(
            item: currentItem,
            mediaKind: mediaKind,
            onClose: {},
            onReadNow: {},
            onRename: {},
            onDelete: {},
            showsInspectorToolbar: false,
            onRelatedItemChange: { isShowingRelatedBook = $0 },
        )
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(colorScheme, for: .navigationBar)
        .navigationBarBackButtonHidden(isShowingRelatedBook)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingOptionsSheet = true
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
        .sheet(isPresented: $showingOptionsSheet) {
            BookOptionsSheet(
                item: currentItem,
                availableStatuses: sortedStatuses,
                selectedStatusName: $selectedStatusName,
                isUpdatingStatus: $isUpdatingStatus,
                showOfflineError: $showOfflineError,
                searchAndLinkBookAction: searchAndLinkBookAction,
                editMetadataAction: editMetadataAction,
                onDeleted: {
                    showingOptionsSheet = false
                    dismissDetail()
                },
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onAppear {
            selectedStatusName = currentItem.status?.name
        }
        .onChange(of: currentItem.status?.name) { _, newValue in
            selectedStatusName = newValue
        }
        .alert("Cannot Change Status", isPresented: $showOfflineError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Please connect to the server to change the book status.")
        }
        .navigationDestination(for: SeriesNavIdentifier.self) { series in
            MediaGridView(
                title: series.name,
                searchText: "",
                mediaKind: mediaKind,
                viewOptionsKey: "seriesView.\(mediaKind.rawValue)",
                tagFilter: nil,
                seriesFilter: series.name,
                statusFilter: nil,
                defaultSort: "seriesPosition",
                preferredTileWidth: 110,
                minimumTileWidth: 90,
                columnBreakpoints: [
                    MediaGridView.ColumnBreakpoint(columns: 3, minWidth: 0)
                ],
                initialNarrationFilterOption: .both,
            )
            .navigationTitle(series.name)
        }
    }
}

private struct BookOptionsSheet: View {
    let item: BookMetadata
    let availableStatuses: [BookStatus]
    @Binding var selectedStatusName: String?
    @Binding var isUpdatingStatus: Bool
    @Binding var showOfflineError: Bool
    let searchAndLinkBookAction: BookSearchAndLinkAction?
    let editMetadataAction: MetadataEditorAction?
    let onDeleted: () -> Void

    @Environment(MediaViewModel.self) private var mediaViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showDeleteConfirmation = false
    @State private var showServerDeleteConfirmation = false
    @State private var showServerDeleteError = false
    @State private var isDeletingServerBook = false

    private var currentItem: BookMetadata {
        mediaViewModel.library.bookMetaData.first { $0.id == item.id } ?? item
    }

    private var sortedStatuses: [BookStatus] {
        availableStatuses.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    StatusPickerView(
                        item: item,
                        availableStatuses: sortedStatuses,
                        selectedStatusName: $selectedStatusName,
                        isUpdatingStatus: $isUpdatingStatus,
                        showOfflineError: $showOfflineError,
                    )
                } label: {
                    HStack {
                        Label("Status", systemImage: "bookmark")
                        Spacer()
                        if isUpdatingStatus {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(selectedStatusName ?? "-")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if mediaViewModel.isServerBook(item.id), let searchAndLinkBookAction {
                    Button {
                        dismiss()
                        Task { @MainActor in
                            await Task.yield()
                            searchAndLinkBookAction(item.id)
                        }
                    } label: {
                        Label("Search & Link Cover & Details…", systemImage: "magnifyingglass")
                    }
                }

                if let editMetadataAction {
                    Button {
                        dismiss()
                        Task { @MainActor in
                            await Task.yield()
                            editMetadataAction([item.id])
                        }
                    } label: {
                        Label("Edit Metadata...", systemImage: "pencil")
                    }
                }

                if mediaViewModel.isServerBook(item.id) {
                    NavigationLink {
                        BookFormatLinkRoot(item: item)
                    } label: {
                        Label("Manage book formats", systemImage: "link")
                    }
                }

                if mediaViewModel.isServerBook(item.id) {
                    Section {
                        Button(role: .destructive) {
                            showServerDeleteConfirmation = true
                        } label: {
                            Label("Delete from Library", systemImage: "trash")
                        }
                        .disabled(isDeletingServerBook)
                    }
                } else if mediaViewModel.isLocalFolderBook(item.id) {
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            Label("Delete from Folder", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(
                "Delete \(currentItem.title)?",
                isPresented: $showDeleteConfirmation,
                titleVisibility: .visible,
            ) {
                Button("Delete", role: .destructive) {
                    Task {
                        if await mediaViewModel.deleteFolderBook(currentItem) {
                            dismiss()
                        }
                    }
                }
            } message: {
                Text(
                    "This permanently deletes \(currentItem.title) and all its files from the folder source."
                )
            }
            .confirmationDialog(
                "Delete \(currentItem.title)?",
                isPresented: $showServerDeleteConfirmation,
                titleVisibility: .visible,
            ) {
                Button("Delete", role: .destructive) {
                    Task { await deleteFromLibrary() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "This permanently deletes the book and all its media from the Storyteller server and removes local downloads. This cannot be undone."
                )
            }
            .alert("Couldn't delete book", isPresented: $showServerDeleteError) {
                Button("OK", role: .cancel) {}
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            if selectedStatusName == nil {
                selectedStatusName = currentItem.status?.name
            }
        }
    }

    private func deleteFromLibrary() async {
        isDeletingServerBook = true
        let deleted = await mediaViewModel.deleteStorytellerLibraryBook(currentItem.id)
        if deleted {
            dismiss()
            onDeleted()
        } else {
            isDeletingServerBook = false
            showServerDeleteError = true
        }
    }
}

private struct StatusPickerView: View {
    let item: BookMetadata
    let availableStatuses: [BookStatus]
    @Binding var selectedStatusName: String?
    @Binding var isUpdatingStatus: Bool
    @Binding var showOfflineError: Bool

    @Environment(\.dismiss) private var dismiss

    private var sortedStatuses: [BookStatus] {
        availableStatuses.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        List {
            ForEach(sortedStatuses, id: \.name) { status in
                Button {
                    Task { await updateStatus(to: status.name) }
                } label: {
                    HStack {
                        Text(status.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        if status.name == selectedStatusName {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .disabled(isUpdatingStatus)
            }
        }
        .navigationTitle("Status")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func updateStatus(to statusName: String) async {
        guard statusName != selectedStatusName else { return }
        let sourceID = item.sourceID
        guard
            await BookServiceActor.shared.connectionStatus(sourceID: sourceID) == .connected
        else {
            showOfflineError = true
            return
        }

        isUpdatingStatus = true
        defer { isUpdatingStatus = false }

        let success = await BookServiceActor.shared.updateStatus(
            forBooks: [item.id],
            toStatusNamed: statusName,
        )

        if success {
            selectedStatusName = statusName
            dismiss()
        }
    }
}

#endif
