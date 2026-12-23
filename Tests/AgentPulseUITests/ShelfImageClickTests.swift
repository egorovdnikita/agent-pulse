import AgentPulseCore
import AppKit
import SwiftUI
import Testing
@testable import AgentPulse

/// Клик по самой картинке превью выделяет файл, а не только по краям плитки.
@Suite @MainActor struct ShelfImageClickTests {
    @Test func clickOnImagePreviewSelectsFile() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appending(path: "pulse-image-click-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = NSImage(size: NSSize(width: 120, height: 80), flipped: false) { rect in
            NSColor.systemBlue.setFill(); rect.fill(); return true
        }
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let urls = (1...3).map { folder.appending(path: "shot-\($0).png") }
        for url in urls { try png.write(to: url) }

        let model = ConsoleModel(promo: true)
        model.addToShelf(urls)
        let height = ShelfFan.height
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ShelfTab(model: model).frame(width: 640, height: height))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        for _ in 0..<30 where model.shelfPreviews.count < urls.count { try await Task.sleep(for: .milliseconds(100)) }
        #expect(model.shelfPreviews.count == urls.count)
        try await Task.sleep(for: .seconds(0.3))
        try await Task.sleep(for: .milliseconds(100))
        try await Task.sleep(for: .seconds(0.3))

        let order = model.shelfOrder
        let frame = model.shelfFrames[order[1]]!
        // Кликаем в саму картинку, пока на карточке видна кнопка удаления.
        let point = NSPoint(x: frame.midX, y: height - frame.midY)
        model.shelfHovered = order[1]
        try await Task.sleep(for: .seconds(0.3))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        try await Task.sleep(for: .seconds(0.2))
        #expect(model.shelfSelection.urls == [order[1]])
    }
}
