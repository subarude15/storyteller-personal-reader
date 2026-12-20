import Foundation
import SilveranKit
import Testing

@SilveranUIActor
private final class RecordingJSEvaluator: JSEvaluating {
    var scripts: [String] = []

    @discardableResult
    func evaluate(_ script: String) async throws -> String? {
        scripts.append(script)
        return nil
    }
}

@Suite("Reader blank-page & error recovery")
struct ReaderRecoveryTests {
    @Test
    @SilveranUIActor
    func routerDispatchesBookLoadErrorToBridge() {
        let bridge = ReaderCommsBridge()
        let router = ReaderMessageRouter(bridge: bridge)

        var receivedMessage: String?
        bridge.onBookLoadError = { msg in
            receivedMessage = msg.message
        }

        let handled = router.route(
            name: "BookLoadError",
            body: ["message": "Malformed OPF container"]
        )

        #expect(handled)
        #expect(receivedMessage == "Malformed OPF container")
    }

    @Test
    @SilveranUIActor
    func relocatedNotifiesPrimaryAndSecondaryObservers() {
        let bridge = ReaderCommsBridge()
        let router = ReaderMessageRouter(bridge: bridge)

        var primaryCfi: String?
        var observedCfi: String?
        bridge.onRelocated = { msg in primaryCfi = msg.cfi }
        bridge.onRelocatedObserved = { msg in observedCfi = msg.cfi }

        let handled = router.route(
            name: "Relocated",
            body: [
                "sectionIndex": 0,
                "pageIndex": 1,
                "totalPages": 10,
                "href": "OEBPS/Text/ch01.xhtml",
                "cfi": "epubcfi(/6/2!/4/2)",
                "fraction": 0.05,
                "chapterFraction": 0.1,
                "flow": "paginated",
                "reason": "relocate",
            ]
        )

        #expect(handled)
        #expect(primaryCfi == "epubcfi(/6/2!/4/2)")
        #expect(observedCfi == "epubcfi(/6/2!/4/2)")
    }

    @Test
    @SilveranUIActor
    func bridgeCommandsInvokeGoToStartAndClearNonTextSelection() async throws {
        let js = RecordingJSEvaluator()
        let bridge = ReaderCommsBridge(js: js)

        try await bridge.sendJsGoToStartCommand()
        try await bridge.sendJsClearNonTextSelection()
        try await bridge.sendJsGoToHrefCommand(href: "OEBPS/Text/it's\\ch1.xhtml")

        #expect(js.scripts.count == 3)
        #expect(js.scripts[0].contains("goToStart"))
        #expect(js.scripts[1].contains("clearNonTextSelection"))
        #expect(js.scripts[2] == "window.foliateManager.goTo('OEBPS/Text/it\\'s\\\\ch1.xhtml')")
    }
}
