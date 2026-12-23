import AgentPulseCore
import AppKit
import Testing
@testable import AgentPulse

@Suite @MainActor struct ConsolePlacementTests {
    private func waitForSize(_ panel: ConsolePanel, _ model: ConsoleModel) async throws {
        let deadline = Date().addingTimeInterval(5)
        while abs(panel.frame.width - model.panelSize.width) > 1 || abs(panel.frame.height - model.panelSize.height) > 1 {
            if Date() >= deadline { Issue.record("Панель не завершила изменение размера: \(panel.frame), цель \(model.panelSize)"); return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func detectsWindowMovedBelowDisplayWithoutScreenChange() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.last)
        let model = ConsoleModel(promo: true)
        let panel = ConsolePanel(model: model)
        panel.place(on: screen, anchor: .bottomRight)
        try await waitForSize(panel, model)
        let home = panel.frame
        panel.setFrameOrigin(NSPoint(x: home.minX, y: screen.frame.minY - 300))
        #expect(model.placementChanged())
        panel.place(on: screen, anchor: .bottomRight)
        #expect(abs(panel.frame.minY - home.minY) < 1)
        #expect(!model.placementChanged())
        panel.orderOut(nil)
    }
    @Test func collapseAnimationDoesNotTriggerPlacementRecovery() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.last)
        let model = ConsoleModel(promo: true)
        let panel = ConsolePanel(model: model)
        panel.place(on: screen, anchor: .bottomRight)
        model.addToShelf([URL(filePath: "/tmp/\(UUID()).txt")])
        model.setExpanded(true)
        panel.place(on: screen, anchor: .bottomRight)
        model.setExpanded(false)
        panel.place(on: screen, anchor: .bottomRight)
        #expect(!panel.needsPlacement)
        try await waitForSize(panel, model)
        #expect(!panel.needsPlacement)
        #expect(abs(panel.frame.height - model.panelSize.height) < 1)
        panel.orderOut(nil)
    }
}
