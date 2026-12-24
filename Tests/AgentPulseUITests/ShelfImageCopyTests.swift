import AppKit
import Testing
@testable import AgentPulse

@MainActor @Suite struct ShelfImageCopyTests {
    @Test func backgroundConversionWritesPrivatePNG() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 24, pixelsHigh: 16,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let tiff = try #require(bitmap.tiffRepresentation)
        let output = await Task.detached { ShelfImageCopy.storeImage(tiff, in: directory) }.value
        let url = try #require(output)
        let data = try Data(contentsOf: url)
        #expect(data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
        #expect(NSBitmapImageRep(data: data)?.pixelsWide == 24)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(ShelfImageCopy.storeImage(Data(), in: directory) == nil)
    }

    @Test func importsOnlyFreshShortcutImage() async throws {
        let board = NSPasteboard.withUniqueName()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let model = ConsoleModel(promo: true)
        let watcher = ShelfImageCopy()
        defer {
            watcher.stop()
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
        func send(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = [.command, .shift], key: UInt16 = 8) throws {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: "C", charactersIgnoringModifiers: "C",
                isARepeat: false, keyCode: key))
            watcher.receive(event, board: board, console: model, directory: directory)
        }
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        board.clearContents()
        board.setData(png, forType: .png)
        try send(.flagsChanged)
        try send(.keyDown)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.shelf.items.isEmpty)
        board.clearContents()
        board.setString("Пример", forType: .string)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.shelf.items.isEmpty)
        try send(.flagsChanged, [.command])
        try send(.keyDown, [.command])
        board.clearContents()
        board.setData(png, forType: .png)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.shelf.items.isEmpty)
        try send(.flagsChanged)
        try send(.keyDown)
        try send(.flagsChanged, [])
        board.clearContents()
        board.setData(png, forType: .png)
        let count = board.changeCount
        for _ in 0..<50 where model.shelf.items.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let url = try #require(model.shelf.items.first?.url)
        #expect(try Data(contentsOf: url) == png)
        #expect(board.changeCount == count)
        #expect(board.data(forType: .png) == png)

        // Приложение-источник заканчивает рендер независимо от раскладки окон Pulse.
        // Задержка на общем MainActor в CI могла превратить 150 мс в несколько секунд.
        for switchApp in [false, true] {
            let previous = model.shelf.items.count
            try send(.flagsChanged)
            try send(.keyDown)
            try send(.flagsChanged, [])
            if switchApp {
                try send(.keyDown, [.command], key: 48) // ⌘Tab
                try send(.keyDown, [.command], key: 9)  // ⌘V
            }
            board.clearContents()
            if !switchApp {
                board.setData(Data([1]), forType: .init("com.example.rendering"))
                let name = board.name
                let wrote = try await Task.detached(priority: .userInitiated) {
                    try await Task.sleep(for: .milliseconds(150))
                    let source = NSPasteboard(name: name)
                    source.clearContents()
                    return source.setData(png, forType: .png)
                }.value
                try #require(wrote)
            } else {
                board.setData(png, forType: .png)
            }
            for _ in 0..<20 where model.shelf.items.count == previous { try await Task.sleep(for: .milliseconds(50)) }
            #expect(model.shelf.items.count == previous + 1)
        }
        // Новая команда копирования отменяет ожидание предыдущей.
        let previous = model.shelf.items.count
        try send(.flagsChanged)
        try send(.keyDown)
        try send(.keyDown, [.command])
        board.clearContents()
        board.setData(png, forType: .png)
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.shelf.items.count == previous)
        // Копирование форматированного текста не даёт разрешения на следующий PNG.
        try send(.flagsChanged)
        try send(.keyDown)
        board.clearContents()
        board.setString("Первая запись", forType: .string)
        board.clearContents()
        board.setData(png, forType: .png)
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.shelf.items.count == previous)
        try send(.flagsChanged)
        try send(.keyDown)
        board.clearContents()
        board.setString("Пример", forType: .string)
        board.setString("<b>Пример</b>", forType: .html)
        try await Task.sleep(for: .milliseconds(180))
        board.clearContents()
        board.setData(png, forType: .png)
        try await Task.sleep(for: .milliseconds(180))
        #expect(model.shelf.items.count == previous)
        try send(.flagsChanged)
        try send(.keyDown)
        let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        watcher.receive(click, board: board, console: model, directory: directory)
        board.clearContents()
        board.setData(png, forType: .png)
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.shelf.items.count == previous)
        // macOS может забрать нажатие 3/4, оставив монитору только модификаторы.
        for key in [UInt16(20), 21, nil] {
            let before = model.shelf.items.count
            try send(.flagsChanged)
            try send(.keyDown)
            try send(.flagsChanged, [])
            let screenshot: NSEvent.ModifierFlags = [.command, .control, .shift]
            try send(.flagsChanged, screenshot)
            if let key { try send(.keyDown, screenshot, key: key) }
            try send(.flagsChanged, [])
            board.clearContents()
            board.setData(png, forType: .png)
            try await Task.sleep(for: .milliseconds(180))
            #expect(model.shelf.items.count == before)
        }
    }

    @Test func lateReplacementIsIgnoredButSameEntryMayFinishRendering() async throws {
        for replace in [true, false] {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let before = board.changeCount
            board.clearContents()
            board.setData(Data([1]), forType: .init("com.example.rendering"))
            let name = board.name
            let producer = Task.detached(priority: .userInitiated) {
                try await Task.sleep(for: .milliseconds(650))
                let source = NSPasteboard(name: name)
                if replace { source.clearContents() }
                else { source.addTypes([.png], owner: nil) }
                return source.setData(Data([1]), forType: .png)
            }
            let observed = await ShelfImageCopy.waitForImage(on: name, after: before, until: .now + .seconds(3))
            let wrote = try await producer.value
            #expect(wrote)
            #expect(board.changeCount == before + (replace ? 2 : 1))
            #expect(observed == (replace ? nil : before + 1))
        }
    }
}
