//
//  PhysicalLogReadingSheet.swift
//  ink+amp
//
//  Unified sheet for physical book reading sessions:
//  - Timer mode (live stopwatch with Pause / Resume / Finish & Log)
//  - Manual Log mode (Today or Yesterday only, preset durations, optional pages)
//  - Edit mode (for sessions within the 1-day Today/Yesterday window)
//
//  SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import SilveranAppleKit
import SilveranKit
import SwiftUI

struct PhysicalLogReadingSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case timer = "Timer"
        case manual = "Log Time"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let initialBookID: UUID?
    let initialMode: Mode
    let editingSession: PhysicalReadingSession?

    @State private var store = PhysicalBookStore.shared
    @State private var timerStore = PhysicalTimerStore.shared

    @State private var mode: Mode = .manual
    @State private var selectedBookID: UUID?
    @State private var logDay: PhysicalBookLogDay = .today
    @State private var durationHours: Int = 0
    @State private var durationMinutes: Int = 30

    @State private var pageMode: PhysicalPageEntryMode = .pageReached
    @State private var pageInputText: String = ""

    /// Set when the user finishes a timed session and is confirming pages before saving.
    @State private var pendingTimedDuration: TimeInterval?

    @State private var showAddBook = false
    @State private var showDiscardConfirm = false
    @State private var errorMessage: String?

    init(
        initialBookID: UUID? = nil,
        initialMode: Mode? = nil,
        editingSession: PhysicalReadingSession? = nil
    ) {
        self.initialBookID = initialBookID
        self.editingSession = editingSession
        if editingSession != nil {
            self.initialMode = .manual
        } else if let initialMode {
            self.initialMode = initialMode
        } else if PhysicalTimerStore.shared.isActive {
            self.initialMode = .timer
        } else {
            self.initialMode = .manual
        }
    }

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(scheme: colorScheme)
    }

    private var selectedBook: PhysicalBookRecord? {
        if let selectedBookID {
            return store.book(id: selectedBookID)
        }
        return nil
    }

    private var totalManualSeconds: TimeInterval {
        TimeInterval(durationHours * 3600 + durationMinutes * 60)
    }

    private var effectiveDurationSeconds: TimeInterval {
        if let pendingTimedDuration {
            return pendingTimedDuration
        }
        return totalManualSeconds
    }

    private var parsedPageValue: Int? {
        let trimmed = pageInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Int(trimmed), value > 0 else { return nil }
        return value
    }

    private var navigationTitleText: String {
        if editingSession != nil { return "Edit Session" }
        if pendingTimedDuration != nil { return "Finish & Log" }
        return mode == .timer ? "Reading Timer" : "Log Reading"
    }

    var body: some View {
        let _ = store.revision
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if editingSession == nil && pendingTimedDuration == nil {
                        Picker("Logging mode", selection: $mode) {
                            ForEach(Mode.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    bookSelectorSection

                    if selectedBook != nil {
                        if pendingTimedDuration != nil {
                            timedConfirmationCard
                            pagesCard
                            saveActionButton
                        } else if mode == .timer && editingSession == nil {
                            timerCard
                        } else {
                            dayPickerCard
                            durationCard
                            pagesCard
                            saveActionButton
                        }
                    }
                }
                .padding(.horizontal, PunkRallyTheme.Metric.screenInset)
                .padding(.vertical, 16)
            }
            .background(chrome.bg)
            .navigationTitle(navigationTitleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(pendingTimedDuration != nil ? "Back" : "Cancel") {
                        if pendingTimedDuration != nil {
                            pendingTimedDuration = nil
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .onAppear {
                bootstrapInitialState()
            }
            .sheet(isPresented: $showAddBook) {
                AddPhysicalBookSheet(initialStatus: .reading) { created in
                    selectedBookID = created.id
                    if timerStore.isActive {
                        timerStore.switchBook(to: created.id)
                    }
                }
            }
            .alert("Discard active timer?", isPresented: $showDiscardConfirm) {
                Button("Discard", role: .destructive) {
                    timerStore.discard()
                }
                Button("Keep", role: .cancel) {}
            } message: {
                Text("This stopwatch session won't be saved to your reading log.")
            }
            .alert(
                "Couldn't Save Session",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: - Book Selector

    private var bookSelectorSection: some View {
        let books = store.activeBooks
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Book")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                Spacer()
                if editingSession == nil {
                    Button {
                        showAddBook = true
                    } label: {
                        Label("Add book", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PunkRallyTheme.Accent.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if books.isEmpty {
                VStack(spacing: 10) {
                    Text("Add a physical book to start logging")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(chrome.text)
                    Text("Search Open Library or Hardcover, or enter a title manually.")
                        .font(.caption)
                        .foregroundStyle(chrome.textMuted)
                        .multilineTextAlignment(.center)
                    Button {
                        showAddBook = true
                    } label: {
                        Label("Add Physical Book", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(PunkRallyTheme.Accent.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .background(chrome.surface)
                .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                        .stroke(chrome.border, lineWidth: 1)
                )
            } else if let book = selectedBook {
                let card = HStack(spacing: 12) {
                    PhysicalBookCoverView(coverURL: book.coverURL, width: 44, height: 66)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(chrome.text)
                            .lineLimit(2)
                        if let author = book.authorLine {
                            Text(author)
                                .font(.caption)
                                .foregroundStyle(chrome.textMuted)
                                .lineLimit(1)
                        }
                        if let caption = book.progressCaption {
                            Text(caption)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(PunkRallyTheme.Accent.primary)
                        }
                    }
                    Spacer(minLength: 0)
                    if editingSession == nil && books.count > 1 {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(chrome.textFaint)
                    }
                }
                .padding(12)
                .background(chrome.surface)
                .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                        .stroke(chrome.border, lineWidth: 1)
                )

                if editingSession == nil && books.count > 1 {
                    Menu {
                        ForEach(books) { candidate in
                            Button {
                                selectedBookID = candidate.id
                                if timerStore.isActive {
                                    timerStore.switchBook(to: candidate.id)
                                }
                            } label: {
                                if candidate.id == book.id {
                                    Label(candidate.title, systemImage: "checkmark")
                                } else {
                                    Text(candidate.title)
                                }
                            }
                        }
                    } label: {
                        card
                    }
                    .buttonStyle(.plain)
                } else {
                    card
                }
            }
        }
    }

    // MARK: - Timer Mode

    private var timerCard: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = timerStore.elapsedSeconds(at: context.date)
            let isRunning = timerStore.isRunning
            let isActive = timerStore.isActive
            let canLog = elapsed >= 30

            VStack(spacing: 18) {
                Text(PhysicalTimerStore.formatStopwatch(elapsed))
                    .font(.system(size: 54, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(chrome.text)

                Text(
                    isRunning
                        ? "Timer keeps running if you close this sheet or lock your phone."
                        : (isActive ? "Paused · tap Resume or Finish & Log" : "Tap Start when you open your book.")
                )
                .font(.caption)
                .foregroundStyle(chrome.textMuted)
                .multilineTextAlignment(.center)

                if !isActive {
                    Button {
                        if let bookID = selectedBookID {
                            timerStore.start(bookID: bookID)
                        }
                    } label: {
                        Label("Start Reading Timer", systemImage: "play.fill")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(PunkRallyTheme.Accent.primary)
                            .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 12) {
                        Button {
                            timerStore.togglePause()
                        } label: {
                            Label(
                                isRunning ? "Pause" : "Resume",
                                systemImage: isRunning ? "pause.fill" : "play.fill"
                            )
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(chrome.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(chrome.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)

                        Button {
                            let finalElapsed = timerStore.elapsedSeconds()
                            timerStore.pause()
                            pendingTimedDuration = finalElapsed
                        } label: {
                            Label("Finish & Log", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    canLog
                                        ? PunkRallyTheme.Accent.primary
                                        : Color.secondary.opacity(0.4)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canLog)
                    }

                    if !canLog {
                        Text("Read at least 30 seconds to record a session.")
                            .font(.caption2)
                            .foregroundStyle(chrome.textFaint)
                    }

                    Button(role: .destructive) {
                        showDiscardConfirm = true
                    } label: {
                        Text("Discard timer")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(PunkRallyTheme.Accent.danger)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(20)
            .background(chrome.surface)
            .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                    .stroke(chrome.border, lineWidth: 1)
            )
        }
    }

    // MARK: - Timed Confirmation

    private var timedConfirmationCard: some View {
        let elapsed = pendingTimedDuration ?? 0
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Timed session")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PunkRallyTheme.Accent.primary)
                Text(elapsed.hoursMinutes + (elapsed < 60 ? " (\(Int(elapsed))s)" : ""))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(chrome.text)
                    .monospacedDigit()
            }
            Spacer()
            Image(systemName: "timer")
                .font(.title2)
                .foregroundStyle(PunkRallyTheme.Accent.primary)
        }
        .padding(14)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    // MARK: - Day Picker (1-Day Backdate Rule)

    private var dayPickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("When")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(chrome.text)

            Picker("Day", selection: $logDay) {
                ForEach(PhysicalBookLogDay.allCases) { day in
                    Text(day.label).tag(day)
                }
            }
            .pickerStyle(.segmented)

            Text("You can log or edit today and yesterday. Earlier days lock at midnight.")
                .font(.caption2)
                .foregroundStyle(chrome.textFaint)
        }
        .padding(14)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    // MARK: - Manual Duration

    private var durationCard: some View {
        let presets: [(String, Int, Int)] = [
            ("15m", 0, 15),
            ("30m", 0, 30),
            ("45m", 0, 45),
            ("1h", 1, 0),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Reading time")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                Spacer()
                Text(totalManualSeconds.hoursMinutes)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PunkRallyTheme.Accent.primary)
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                ForEach(presets, id: \.0) { label, h, m in
                    let isSelected = durationHours == h && durationMinutes == m
                    Button {
                        durationHours = h
                        durationMinutes = m
                    } label: {
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSelected ? .white : chrome.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                isSelected ? PunkRallyTheme.Accent.primary : chrome.surface2
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hours")
                        .font(.caption2)
                        .foregroundStyle(chrome.textMuted)
                    Stepper(value: $durationHours, in: 0...12) {
                        Text("\(durationHours) hr")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Minutes")
                        .font(.caption2)
                        .foregroundStyle(chrome.textMuted)
                    Stepper(value: $durationMinutes, in: 0...59) {
                        Text("\(durationMinutes) min")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(14)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    // MARK: - Pages Entry

    private var pagesCard: some View {
        let book = selectedBook
        let baseline = editingSession?.startPage ?? book?.currentPage ?? 0
        let resolved = PhysicalBookLogic.resolvePages(
            mode: pageMode,
            enteredValue: parsedPageValue,
            previousPage: baseline,
            totalPages: book?.totalPages
        )
        let deltaPages: Int? = {
            if let s = resolved.startPage, let e = resolved.endPage, e > s {
                return e - s
            }
            return nil
        }()
        let previewPace: Double? = {
            guard let pages = deltaPages, pages > 0, effectiveDurationSeconds >= 60 else { return nil }
            return Double(pages) / (effectiveDurationSeconds / 3600.0)
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pages")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chrome.text)
                Text("Optional")
                    .font(.caption2)
                    .foregroundStyle(chrome.textFaint)
                Spacer()
                if let book, book.currentPage > 0 {
                    Text("Currently p. \(book.currentPage)")
                        .font(.caption)
                        .foregroundStyle(chrome.textMuted)
                        .monospacedDigit()
                }
            }

            Picker("Page entry mode", selection: $pageMode) {
                ForEach(PhysicalPageEntryMode.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            .pickerStyle(.segmented)

            HStack {
                TextField(
                    pageMode == .pageReached
                        ? "Ended on page… (e.g. \(baseline + 25))"
                        : "Pages read… (e.g. 25)",
                    text: $pageInputText
                )
                .keyboardType(.numberPad)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(chrome.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                if !pageInputText.isEmpty {
                    Button("Clear") {
                        pageInputText = ""
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(chrome.textMuted)
                }
            }

            if let start = resolved.startPage, let end = resolved.endPage {
                HStack(spacing: 6) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.caption)
                        .foregroundStyle(PunkRallyTheme.Accent.success)
                    Text(
                        previewCaption(
                            start: start,
                            end: end,
                            delta: deltaPages,
                            pph: previewPace,
                            totalPages: book?.totalPages
                        )
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(chrome.textMuted)
                }
            }
        }
        .padding(14)
        .background(chrome.surface)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius)
                .stroke(chrome.border, lineWidth: 1)
        )
    }

    private func previewCaption(
        start: Int,
        end: Int,
        delta: Int?,
        pph: Double?,
        totalPages: Int?
    ) -> String {
        var parts: [String] = ["p. \(start) → \(end)"]
        if let delta, delta > 0 {
            parts.append("+\(delta) pp")
        }
        if let pph {
            parts.append("\(Int(pph.rounded())) p/hr")
        }
        if let totalPages, totalPages > 0, end >= totalPages {
            parts.append("Finishes book")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Save Button

    private var saveActionButton: some View {
        let canSave = selectedBookID != nil && effectiveDurationSeconds >= 30
        return Button {
            saveSession()
        } label: {
            Text(editingSession != nil ? "Save Changes" : "Save Reading Log")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(canSave ? PunkRallyTheme.Accent.primary : Color.secondary.opacity(0.4))
                .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.buttonCornerRadius))
        }
        .buttonStyle(.plain)
        .disabled(!canSave)
    }

    // MARK: - Lifecycle & Save

    private func bootstrapInitialState() {
        mode = initialMode

        if let editingSession {
            selectedBookID = editingSession.bookID
            logDay = PhysicalBookLogic.editableLogDay(for: editingSession.endedAt) ?? .today
            let totalMins = max(1, Int((editingSession.durationSeconds / 60).rounded()))
            durationHours = totalMins / 60
            durationMinutes = totalMins % 60
            pageMode = .pageReached
            if let endPage = editingSession.endPage {
                pageInputText = String(endPage)
            }
            return
        }

        if let activeTimer = timerStore.activeTimer {
            selectedBookID = initialBookID ?? activeTimer.bookID
            if initialMode == .timer {
                mode = .timer
            }
        } else if let initialBookID, store.book(id: initialBookID) != nil {
            selectedBookID = initialBookID
        } else {
            selectedBookID = store.readingBooks.first?.id ?? store.activeBooks.first?.id
        }
    }

    private func saveSession() {
        guard let bookID = selectedBookID else { return }
        do {
            if let editingSession {
                try store.editSession(
                    id: editingSession.id,
                    day: logDay,
                    durationSeconds: totalManualSeconds,
                    pageMode: pageMode,
                    pageValue: parsedPageValue
                )
            } else if let timedDuration = pendingTimedDuration {
                try store.logTimedSession(
                    bookID: bookID,
                    endedAt: Date(),
                    durationSeconds: timedDuration,
                    pageMode: pageMode,
                    pageValue: parsedPageValue
                )
                timerStore.discard()
            } else {
                try store.logManualSession(
                    bookID: bookID,
                    day: logDay,
                    durationSeconds: totalManualSeconds,
                    pageMode: pageMode,
                    pageValue: parsedPageValue
                )
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
#endif
