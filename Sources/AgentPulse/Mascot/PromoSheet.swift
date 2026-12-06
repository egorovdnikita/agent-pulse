import AgentPulseCore
import AppKit
import SwiftUI

/// Отладка: `AgentPulse --translate-sheet папка` — нативные состояния Пульта без окон на экране.
@MainActor
enum PromoSheet {
    private static let promoSkin = PalSkin(bot: "Flower")
    /// Нативные состояния переводчика без сети, окон и сохранения пользовательских данных.
    static func renderTranslation(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = ConsoleModel(promo: true)
        model.librarySkin = promoSkin
        model.translatorEnabled = true
        model.showPanelNow()
        model.tab = .translate
        func page(_ name: String) {
            snapshot(PanelPreview(model: model).padding(BoxTokens.Spacing.v8), scale: 4,
                     to: folder.appending(path: name + ".png"))
        }
        page("empty")
        model.selectTranslationLanguage("ru", source: true)
        let source = "Привет, это проверка перевода"
        _ = model.pressTranslate(selection: source, clipboard: nil)
        model.showPanelNow()
        page("working")
        model.finishTranslate(source: source, result: .success("Hello, this is a translation check"))
        page("filled")
        model.translateCopied = true
        page("copied")
        model.translateCopied = false
        model.flipTranslation()
        page("reversed")
        model.clearTranslation()
        page("cleared")
        model.flipTranslation()
        page("empty-reversed")
        model.selectTranslationLanguage("de", source: true)
        model.selectTranslationLanguage("fr", source: false)
        page("languages-de-fr")
        model.selectTranslationLanguage(nil, source: true)
        page("languages-auto")
        model.selectTranslationLanguage("ru", source: true)
        model.selectTranslationLanguage("en", source: false)
        model.clearTranslation()
        let long = Array(repeating: source + ".", count: 12).joined(separator: " ")
        _ = model.pressTranslate(selection: long, clipboard: nil)
        model.finishTranslate(source: long, result: .success(Array(repeating: "A longer translation.", count: 24).joined(separator: " ")))
        model.showPanelNow()
        page("long")
        model.clearTranslation()
        _ = model.pressTranslate(selection: source, clipboard: nil)
        model.finishTranslate(source: source, result: .failure(TranslateProblem(text: ConsoleTranslator.needsLanguages)))
        model.showPanelNow()
        page("languages-needed")
        model.tab = .limits
        page("neighbor-limits")
        let now = Date()
        for (service, used, week) in [(LimitService.claude, 31, 84), (.codex, 100, 12)] {
            model.ingest(LimitSnapshot(service: service, windows: [
                LimitWindow(kind: .fiveHour, usedPercent: Double(used), resetsAt: now.addingTimeInterval(2 * 3600)),
                LimitWindow(kind: .week, usedPercent: Double(week), resetsAt: now.addingTimeInterval(3 * 86_400)),
            ], at: now))
        }
        page("neighbor-limits-filled")
        model.tab = .prompter
        page("neighbor-prompter")
        model.prompterDraft = "Здравствуйте! Сегодня покажу, что изменилось в Пульте."
        page("neighbor-prompter-filled")
        model.prompterDraft = long
        page("neighbor-prompter-long")
        model.preparePromoPrompter(long)
        model.seekPromoPrompter(elapsed: 0, paused: false)
        model.showPanelNow()
        model.tab = .prompter
        page("neighbor-prompter-running")
        model.stopPrompter()
        model.preparePromoResume(text: long, position: 12)
        page("neighbor-prompter-resume")
        model.tab = .shelf
        page("neighbor-shelf")
        model.addToShelf(["Доклад.pdf", "Заметки.md", "Бюджет.xlsx", "Презентация.key"].map { URL(filePath: "/tmp/pulse-layout16-fiction/\($0)") })
        page("neighbor-shelf-filled")
        model.selectAllShelf()
        page("neighbor-shelf-selected")
        model.clearShelfSelection()
        model.addToShelf(["План.docx", "Архив.zip", "Идеи.txt", "Пример.png"].map { URL(filePath: "/tmp/pulse-layout16-fiction/\($0)") })
        snapshot(PanelPreview(model: model).padding(BoxTokens.Spacing.v8), scale: 4,
                 to: folder.appending(path: "neighbor-shelf-hover.png"), hoverShelfFiles: true)
        model.preparePromoUnavailableFiles()
        page("neighbor-shelf-unavailable")
        if let first = model.shelf.items.first?.url {
            model.pinShelfFiles(from: first)
            model.sortShelf(.name)
            page("upgrade-shelf-pinned-sorted")
        }
        model.tab = .translate
        model.typeTranslation("Before Hello after")
        if let fragment = TextFragment(source: model.translateInput, range: NSRange(location: 7, length: 5)) {
            model.translateFragment(fragment)
            model.finishTranslate(source: fragment.text, result: .success("Привет"))
            page("upgrade-translation-fragment")
            model.comparingTranslation = true
            page("upgrade-translation-original")
            model.comparingTranslation = false
        }
        model.clearTranslation()
        model.recoverTranslation()
        page("upgrade-translation-recovered")
        model.tab = .prompter
        model.prompterDraft = "Полный текст доклада. Репетируем только эту фразу. Затем продолжаем доклад."
        let range = (model.prompterDraft as NSString).range(of: "Репетируем только эту фразу.")
        if let fragment = TextFragment(source: model.prompterDraft, range: range) {
            model.rehearsePrompter(fragment)
            model.showPanelNow(); model.tab = .prompter
            page("upgrade-prompter-rehearsal")
            model.stopPrompter()
        }
        model.prompterDraft = "Текст перед паузой.\n[пауза 2]\nПродолжение после паузы."
        model.prompterMarkup = true
        model.setPrompterSpeed(130)
        page("upgrade-prompter-markup")
    }

    /// Прозрачный фон.
    private static func snapshot(_ view: some View, scale: Double, to url: URL, hoverShelfFiles: Bool = false) {
        let capture = PromoCapture()
        capture.hoverShelfFiles = hoverShelfFiles
        let host = NSHostingView(rootView: view.environment(\.promoCapture, capture).fixedSize())
        host.appearance = NSAppearance(named: .darkAqua)
        let size = host.fittingSize
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let rectangles = capture.rectangles(in: host)
        if !rectangles.isEmpty, let data = try? JSONSerialization.data(withJSONObject: rectangles, options: [.sortedKeys]) {
            try? data.write(to: url.deletingPathExtension().appendingPathExtension("targets.json"))
        }
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        bitmap.bitmapData?.initialize(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}
