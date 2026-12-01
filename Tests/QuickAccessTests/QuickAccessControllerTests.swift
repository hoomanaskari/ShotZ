import AppKit
import Testing
import ShotzTestSupport
@testable import QuickAccess
import ShotzCore

@MainActor
struct QuickAccessControllerTests {
    @Test func conformsToPresenting() throws {
        let defaults = MemoryDefaults()
        let controller: QuickAccessPresenting = QuickAccessController(settings: SettingsStore(defaults: defaults), exporter: DefaultExportService())
        controller.dismissAll()
        #expect(controller.delegate == nil)
    }

    @Test func previewButtonsDistinguishClicksFromDrags() async {
        let capture = CaptureResult(fileURL: URL(filePath: "/example.png"), displayName: "Example", kind: .area,
                                    pixelSize: CGSize(width: 100, height: 100), scale: 1, displayID: 1)
        let card = CardView(source: CardSource(capture: capture, imageURL: nil), size: .medium)
        let window = PointerDriver.window(hosting: card, size: card.bounds.size)
        defer { window.close() }
        let probe = GestureProbe()
        card.delegate = probe
        card.setHovered(true)
        card.layoutSubtreeIfNeeded()
        for (action, button) in card.overlay.buttons {
            let center = PointerDriver.point(button, x: 0.5)
            await PointerDriver.press(button, at: center, dragging: [CGPoint(x: center.x + 1, y: center.y)])
            #expect(probe.actions == [action])
            probe.actions = []
            let before = probe.dragRequests
            await PointerDriver.press(button, at: center, dragging: [CGPoint(x: center.x + 5, y: center.y)])
            #expect(probe.dragRequests == before + 1)
            #expect(probe.actions.isEmpty)
        }
    }

    @Test func pausableTimer() async throws {
        var fired = 0
        let timer = AutoCloseTimer(seconds: 0.2) { fired += 1 }
        timer.start()
        timer.pause()
        #expect(!timer.isRunning)
        try await Task.sleep(for: .milliseconds(300))
        #expect(fired == 0)
        timer.cancel()
        #expect(fired == 0)
    }
}

@MainActor private final class GestureProbe: CardViewDelegate {
    var actions: [CardAction] = []
    var dragRequests = 0

    func card(_ card: CardView, perform action: CardAction) { actions.append(action) }
    func cardDragWriter(_ card: CardView) -> NSPasteboardWriting? {
        dragRequests += 1
        return nil
    }
    func card(_ card: CardView, hoverChanged inside: Bool) {}
    func cardPointerMoved(_ card: CardView, buttonsDown: Bool) {}
    func card(_ card: CardView, isAtSwipeEdge screenPoint: NSPoint) -> Bool { false }
    func card(_ card: CardView, dragEndedWith operation: NSDragOperation, swiped: Bool) {}
}
