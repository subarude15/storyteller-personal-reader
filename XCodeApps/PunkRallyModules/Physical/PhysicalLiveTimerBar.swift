//
//  PhysicalLiveTimerBar.swift
//  ink+amp
//
//  Compact in-app bar shown above the tab bar whenever a physical reading
//  stopwatch is active (running or paused), allowing one-tap return to the
//  Timer sheet or Pause/Resume from any tab.
//
//  SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import SilveranAppleKit
import SilveranKit
import SwiftUI

struct PhysicalLiveTimerBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var timerStore = PhysicalTimerStore.shared
    @State private var bookStore = PhysicalBookStore.shared

    private var chrome: PunkRallyTheme.Chrome {
        PunkRallyTheme.Chrome(scheme: colorScheme)
    }

    var body: some View {
        let _ = bookStore.revision
        if let active = timerStore.activeTimer {
            let book = bookStore.book(id: active.bookID)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = active.elapsedSeconds(at: context.date)
                HStack(spacing: 10) {
                    Button {
                        NotificationCenter.default.post(
                            name: .punkRallyOpenPhysicalLog,
                            object: nil,
                            userInfo: ["bookID": active.bookID, "mode": "timer"]
                        )
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(
                                    active.isRunning
                                        ? PunkRallyTheme.Accent.success
                                        : PunkRallyTheme.Accent.gold
                                )
                                .frame(width: 8, height: 8)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(book?.title ?? "Physical book")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(chrome.text)
                                    .lineLimit(1)
                                Text(active.isRunning ? "Reading timer running" : "Reading timer paused")
                                    .font(.caption2)
                                    .foregroundStyle(chrome.textMuted)
                            }

                            Spacer(minLength: 4)

                            Text(PhysicalTimerStore.formatStopwatch(elapsed))
                                .font(.subheadline.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(PunkRallyTheme.Accent.primary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        timerStore.togglePause()
                    } label: {
                        Image(systemName: active.isRunning ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(chrome.text)
                            .frame(width: 34, height: 34)
                            .background(chrome.surface2)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(active.isRunning ? "Pause reading timer" : "Resume reading timer")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(chrome.miniBarBg)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(chrome.border)
                        .frame(height: 1)
                }
            }
        }
    }
}

extension View {
    /// Places the live physical reading timer bar (when active) cleanly above the
    /// mini-player / tab bar via safeAreaInset. Collapses to zero height when idle.
    func punkRallyPhysicalTimerInset() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            PhysicalLiveTimerBar()
        }
    }
}
#endif
