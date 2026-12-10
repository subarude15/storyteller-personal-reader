import Foundation
import SilveranAppleWidgets
import Testing

@Suite("CarPlayContinueWidget")
struct CarPlayContinueWidgetTests {
    @Test func continueSmallWidgetKindIsUniqueAndPreservesFourHomeKinds() {
        let smallKind = SilveranWidgetConstants.continueSmallWidgetKind
        #expect(!smallKind.isEmpty)
        #expect(!SilveranWidgetConstants.continueWidgetKinds.contains(smallKind))
        #expect(smallKind != SilveranWidgetConstants.streakWidgetKind)
        #expect(smallKind != SilveranWidgetConstants.readingWidgetKind)
        #expect(SilveranWidgetConstants.continueWidgetKinds.count == 4)
    }

    @Test func compactModelHandlesEmptySnapshot() {
        let model = InkAmpCompactContinueModel(snapshot: .empty)
        #expect(model.isEmpty)
        #expect(model.badgeLabel == "READY")
        #expect(!model.showsTransportControls)
        #expect(!model.isPlaying)
        #expect(model.progress == nil)
    }

    @Test func compactModelFormatsLivePlayingAudiobookWithControls() {
        let snapshot = ContinueWidgetSnapshot(
            title: "Project Hail Mary",
            subtitle: "Chapter 12",
            isPlaying: true,
            kind: .audiobook,
            progress: 0.42,
            elapsedSeconds: 5400,
            durationSeconds: 12_600,
            hasLiveSession: true,
            rate: 1.0,
        )
        let model = InkAmpCompactContinueModel(snapshot: snapshot)
        #expect(!model.isEmpty)
        #expect(model.title == "Project Hail Mary")
        #expect(model.badgeLabel == "LISTEN · LIVE")
        #expect(model.badgeSymbol == "waveform")
        #expect(model.showsTransportControls)
        #expect(model.isPlaying)
        #expect(model.progress == 0.42)
        #expect(!model.statusLine.hasPrefix("Paused"))
    }

    @Test func compactModelFormatsLivePlayingPodcastWithControls() {
        let snapshot = ContinueWidgetSnapshot(
            title: "Vergecast Episode 700",
            subtitle: "The Vergecast",
            isPlaying: true,
            kind: .podcast,
            progress: 0.65,
            elapsedSeconds: 2600,
            durationSeconds: 4000,
            hasLiveSession: true,
            rate: 1.25,
        )
        let model = InkAmpCompactContinueModel(snapshot: snapshot)
        #expect(model.badgeLabel == "POD · LIVE")
        #expect(model.badgeSymbol == "waveform")
        #expect(model.showsTransportControls)
        #expect(model.isPlaying)
    }

    @Test func compactModelFormatsPausedLiveSessionAndExcludesEbookControls() {
        let pausedPod = ContinueWidgetSnapshot(
            title: "ATP 612",
            subtitle: "Accidental Tech Podcast",
            isPlaying: false,
            kind: .podcast,
            progress: 0.5,
            elapsedSeconds: 1800,
            durationSeconds: 3600,
            hasLiveSession: true,
            rate: 1.0,
        )
        let pausedModel = InkAmpCompactContinueModel(snapshot: pausedPod)
        #expect(pausedModel.badgeLabel == "POD")
        #expect(pausedModel.showsTransportControls)
        #expect(pausedModel.statusLine.hasPrefix("Paused"))

        let ebook = ContinueWidgetSnapshot(
            title: "Piranesi",
            subtitle: "Susanna Clarke",
            isPlaying: false,
            kind: .ebook,
            progress: 0.30,
            hasLiveSession: false,
        )
        let ebookModel = InkAmpCompactContinueModel(snapshot: ebook)
        #expect(ebookModel.badgeLabel == "READ")
        #expect(!ebookModel.showsTransportControls)
    }
}
