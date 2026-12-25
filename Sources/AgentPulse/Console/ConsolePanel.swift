import AgentPulseCore
import AppKit
import Carbon.HIToolbox
import SwiftUI
import QuickLookUI

/// Вид Пульта: сообщает о курсоре и принимает первый клик, не активируя приложение.
private final class ConsoleHostingView<Content: View>: NSHostingView<Content> {
    var onDropTarget: ((Bool) -> Void)?
    var onDrop: (([URL]) -> Void)?
    var acceptsFiles: (() -> Bool)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !(sender.draggingSource is ShelfDragView), acceptsFiles?() == true, !DroppedFiles.urls(sender).isEmpty else { return [] }
        onDropTarget?(true)
        return .copy
    }

    // Без этого ответ на движение даёт сам NSHostingView и отказывает: файл нельзя бросить.
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        !(sender.draggingSource is ShelfDragView) && acceptsFiles?() == true && !DroppedFiles.urls(sender).isEmpty ? .copy : []
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onDropTarget?(false) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDropTarget?(false)
        guard acceptsFiles?() == true, !(sender.draggingSource is ShelfDragView) else { return false }
        let urls = DroppedFiles.urls(sender)
        onDrop?(urls)
        return !urls.isEmpty
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Панель Пульта. Как у маскота, но раскрытая становится key: иначе не работает Esc, а дальше и поле суфлёра.
/// Свёрнутая капсула фокус не забирает.
@MainActor
final class ConsolePanel: NSPanel {
    private let model: ConsoleModel
    private let shelfPreview = ShelfPreviewSource()
    private var shrinkTask: Task<Void, Never>?
    private var wheel = ShelfWheel()
    private var wheelColumn: ShelfFan.Column?
    private var localMonitor: Any?
    private var outsideMonitor: Any?
    private var outsidePress: CGPoint?
    private static let outsideEvents: NSEvent.EventTypeMask = [
        .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown
    ]
    private var menuObservers: [NSObjectProtocol] = []
    private var menuTracking = false
    private weak var placedScreen: NSScreen?
    private var placedVisible = NSRect.zero
    private var intendedFrame: NSRect?

    init(model: ConsoleModel) {
        self.model = model
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: ConsoleLayout.minWidth, height: ConsoleLayout.capsuleHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = OverlayPanel.spaceBehavior
        isOpaque = false
        backgroundColor = .clear
        hasShadow = !model.presentsShelf
        hidesOnDeactivate = false
        isMovable = false
        let host = ConsoleHostingView(rootView: ConsoleRootView(model: model))
        host.sizingOptions = []
        host.registerForDraggedTypes([.fileURL])
        host.acceptsFiles = { [weak model] in model?.acceptsShelfFiles == true }
        host.onDropTarget = { [weak self] on in
            if on { self?.outsidePress = nil }
            self?.model.dropTargeted = on
        }
        host.onDrop = { [weak model] urls in model?.dropOnShelf(urls) }
        contentView = host
        model.onShelfPreview = { [weak self] urls, index, toggle in self?.showShelfPreview(urls, index: index, toggle: toggle) }
        // Изменили размер Dock или скрыли его: система сдвинула видимую область, Пульт идёт за ней.
        model.placementChanged = { [weak self] in
            guard let self, let screen = self.placedScreen else { return false }
            return screen.visibleFrame != self.placedVisible || self.needsPlacement
        }
    }

    override var canBecomeKey: Bool { model.expanded }
    override var canBecomeMain: Bool { false }

    /// Правая четверть экрана. Бейдж принадлежит окну маскота, здесь только веер и диктовка.
    func place(on screen: NSScreen, anchor: PulseConfig.Display.Anchor, mascotTop: CGFloat? = nil, mascotX: CGFloat? = nil) {
        ignoresMouseEvents = model.closingShelf || passingShelfDrag
        // У карточек свои тени. Системная тень обводит их общий силуэт чёрным.
        hasShadow = !model.presentsShelf
        let dock = DockReader.read()
        let visible = screen.visibleFrame
        let count = model.visibleShelfCards.count
        let bottom = max(ShelfFan.bottom(screen: screen.frame, visible: visible, dock: dock, count: count),
                         (mascotTop ?? visible.minY) + ConsoleLayout.screenGap)
        model.fanScale = ShelfFan.scale(visible: visible, bottom: bottom, count: count)
        let size = model.panelSize
        model.placedSize = size
        placedScreen = screen
        placedVisible = visible
        var right = visible.maxX - ConsoleLayout.screenGap
        if model.presentsShelf, count == 1, let mascotX {
            // У одиночной карточки центр над маскотом, даже при нестандартном размере тела.
            right = min(visible.maxX - 4, max(visible.minX + size.width, mascotX + 66 * model.fanScale))
        }
        apply(NSRect(x: right - size.width, y: bottom, width: size.width, height: size.height))
    }

    /// macOS может передвинуть окно при смене мониторов/рабочих столов, не изменив NSScreen.
    /// Во время сжатия окно намеренно больше цели — ждём окончания анимации.
    var needsPlacement: Bool {
        guard shrinkTask == nil, let intendedFrame else { return false }
        return abs(frame.minX - intendedFrame.minX) > 1 || abs(frame.minY - intendedFrame.minY) > 1
            || abs(frame.width - intendedFrame.width) > 1 || abs(frame.height - intendedFrame.height) > 1
    }

    /// Пружина ширины идёт внутри панели, поэтому панель растёт сразу, а сжимается после анимации.
    private func apply(_ target: NSRect) {
        shrinkTask?.cancel()
        shrinkTask = nil
        intendedFrame = target
        let grows = target.width >= frame.width && target.height >= frame.height
        if grows || model.presentsShelf {
            setFrame(target, display: true)
            refreshShadow()
            return
        }
        let union = NSRect(
            x: min(frame.minX, target.minX), y: target.minY,
            width: max(frame.maxX, target.maxX) - min(frame.minX, target.minX), height: max(frame.height, target.height)
        )
        setFrame(union, display: true)
        shrinkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(ConsoleLook.closeMilliseconds))
            guard !Task.isCancelled else { return }
            self?.setFrame(target, display: true)
            self?.shrinkTask = nil
            self?.refreshShadow()
        }
    }

    /// Тень считается по содержимому окна, поэтому обновляется после анимации формы.
    private func refreshShadow() {
        guard hasShadow else { return }
        invalidateShadow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            MainActor.assumeIsolated { self?.invalidateShadow() }
        }
    }

    private var passingShelfDrag = false

    /// Отказ NSDraggingDestination не передаёт файл окну под панелью.
    /// На время выноса оставляем активными только подходящие карточки.
    func routeShelfDrag(at point: NSPoint, files: [URL], throughCards: Bool) {
        guard model.expanded, let host = contentView, let parent = host.superview else { return }
        outsidePress = nil
        let local = convertPoint(fromScreen: point)
        let target = host.hitTest(parent.convert(local, from: nil)) as? ShelfDragView
        let accepts = !throughCards && target.map {
            $0.destination(for: files, x: $0.convert(local, from: nil).x) != nil
        } == true
        passingShelfDrag = !accepts
        if ignoresMouseEvents != passingShelfDrag { ignoresMouseEvents = passingShelfDrag }
        let opacity: CGFloat = throughCards ? 0 : (accepts ? 1 : 0.35)
        if alphaValue != opacity { alphaValue = opacity }
    }

    func endShelfDrag() {
        passingShelfDrag = false
        ignoresMouseEvents = model.closingShelf
        alphaValue = 1
    }

    /// Finder получает нажатие ещё до начала перетаскивания. Закрываем только
    /// завершённый клик снаружи. Отпускание после drag из самой Библиотеки пропускаем.
    func trackOutsideClick(_ type: NSEvent.EventType, at point: CGPoint) {
        guard model.expanded, !menuTracking, NSApp.modalWindow == nil else {
            outsidePress = nil
            return
        }
        switch type {
        case .leftMouseDown:
            outsidePress = point
        case .leftMouseDragged, .leftMouseUp:
            guard let start = outsidePress else { return }
            if hypot(start.x - point.x, start.y - point.y) >= 4 {
                outsidePress = nil
            } else if type == .leftMouseUp {
                outsidePress = nil
                model.setExpanded(false)
            }
        case .rightMouseDown, .otherMouseDown:
            model.setExpanded(false)
        default: break
        }
    }

    /// Раскрыт: становится key, ловит Esc. Закрыт: отдаёт всё обратно.
    func expandedChanged(overFullScreen: Bool) {
        if model.expanded {
            let center = NotificationCenter.default
            for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
                menuObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.menuTracking = name == NSMenu.didBeginTrackingNotification
                    }
                })
            }
            if overFullScreen { collectionBehavior = OverlayPanel.spaceBehavior.union(.fullScreenAuxiliary) }
            orderFrontRegardless()
            makeKey()
            // Только события мыши и только на время раскрытия. Не перехватываем
            // первый клик в чужом окне и не следим за потерей фокуса.
            if !model.promoMode {
                outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: Self.outsideEvents) { [weak self] event in
                    MainActor.assumeIsolated { self?.trackOutsideClick(event.type, at: event.locationInWindow) }
                }
            }
            let mask = model.promoMode ? NSEvent.EventTypeMask.keyDown : Self.outsideEvents.union(.keyDown)
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                if event.window is QLPreviewPanel { return event }
                if MainActor.assumeIsolated({ self?.menuTracking == true }) { return event }
                guard event.window === self else {
                    // Левый клик по маскоту уже переключает веер своим жестом.
                    if event.type != .keyDown, !(event.window is OverlayPanel && event.buttonNumber == 0) {
                        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
                        self?.trackOutsideClick(event.type, at: point)
                    }
                    return event
                }
                guard event.type == .keyDown else { return event }
                if self?.handleShelfKey(event) == true { return nil }
                let escape = event.keyCode == 53
                if escape { self?.model.setExpanded(false) }
                return escape ? nil : event
            }
        } else {
            endShelfDrag()
            if QLPreviewPanel.sharedPreviewPanelExists(), let preview = QLPreviewPanel.shared(),
               (preview.currentController as AnyObject?) === self { preview.orderOut(nil) }
            menuObservers.forEach(NotificationCenter.default.removeObserver)
            menuObservers.removeAll()
            menuTracking = false
            collectionBehavior = OverlayPanel.spaceBehavior
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            localMonitor = nil
            if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
            outsideMonitor = nil
            outsidePress = nil
            resignKey()
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        model.expanded && model.tab == .shelf && !shelfPreview.urls.isEmpty
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = shelfPreview
        panel.reloadData()
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }

    private func showShelfPreview(_ urls: [URL], index: Int, toggle: Bool) {
        guard let preview = QLPreviewPanel.shared() else { return }
        if toggle, preview.isVisible, (preview.currentController as AnyObject?) === self {
            preview.orderOut(nil)
            return
        }
        shelfPreview.urls = urls
        makeKey()
        // Показ запускает поиск контроллера по цепочке responder; у скрытой панели его ещё нет.
        NSApp.activate()
        // Просмотр живёт там же, где Пульт, — на всех рабочих столах, иначе остаётся на столе, где открыт.
        preview.collectionBehavior.insert(.canJoinAllSpaces)
        preview.collectionBehavior.remove(.moveToActiveSpace)
        preview.makeKeyAndOrderFront(nil)
        preview.updateController()
        if (preview.currentController as AnyObject?) === self {
            preview.reloadData()
            preview.currentPreviewItemIndex = min(max(0, index), urls.count - 1)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, model.expanded, model.shelfEnabled, model.shelfPages > 1 {
            guard event.momentumPhase.isEmpty else { return }
            scrollShelf(at: event.locationInWindow, shift: event.modifierFlags.contains(.shift),
                        x: event.scrollingDeltaX, y: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice,
                        precise: event.hasPreciseScrollingDeltas, began: event.phase.contains(.began), time: event.timestamp)
            return
        }
        super.sendEvent(event)
    }

    func scrollShelf(at location: CGPoint, shift: Bool, x: CGFloat, y: CGFloat, inverted: Bool,
                     precise: Bool, began: Bool, time: TimeInterval) {
        var column: ShelfFan.Column?
        if shift {
            guard model.fanScale > 0 else { return }
            let point = CGPoint(x: (location.x - ConsoleLayout.overshoot) / model.fanScale,
                                y: (model.libraryHeight - location.y) / model.fanScale)
            column = model.fanLayout.column(at: point)
            guard column != nil else { return }
        }
        if wheelColumn != column { wheel = ShelfWheel(); wheelColumn = column }
        // AppKit может перенести вертикальное колесо с ⇧ на горизонтальную ось.
        let delta = shift && abs(x) > abs(y) ? x : y
        let step = wheel.step(delta: delta, inverted: inverted, precise: precise, began: began, time: time,
                              continuous: shift)
        guard step != 0 else { return }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduced ? nil : .smooth(duration: 0.22)) {
            if let column { model.scrollShelf(column, by: step) }
            else { model.turnShelf(to: model.shelfPage + step) }
        }
    }

    /// Клавиши Библиотеки.
    private func handleShelfKey(_ event: NSEvent) -> Bool {
        guard model.shelfEnabled else { return false }
        if event.keyCode == 53, model.activeStack != nil {
            model.showStack(nil)
            return true
        }
        guard !(firstResponder is NSTextView) else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        let navigationFlags = flags.subtracting([.function, .numericPad])
        if navigationFlags.isEmpty || navigationFlags == .shift,
           let step = [123: -1, 124: 1, 125: 1, 126: -1][Int(event.keyCode)] {
            model.moveShelfSelection(by: step, extending: navigationFlags == .shift)
            return true
        }
        if navigationFlags.isEmpty, event.keyCode == 49, !model.shelfSelection.isEmpty {
            model.previewShelfFiles()
            return true
        }
        if navigationFlags.isEmpty, [36, 76].contains(Int(event.keyCode)), !model.shelfSelection.isEmpty {
            model.openShelfFiles()
            return true
        }
        if flags == .command, Int(event.keyCode) == kVK_ANSI_C, !model.shelfSelection.isEmpty {
            model.copyShelfFiles()
            return true
        }
        if flags == [.command, .shift], Int(event.keyCode) == kVK_ANSI_Z, model.shelfHistory.canRedo {
            model.redoShelf()
            return true
        }
        if flags == .command, Int(event.keyCode) == kVK_ANSI_Z, model.shelfHistory.canUndo {
            model.undoShelf()
            return true
        }
        if flags == .command, Int(event.keyCode) == kVK_ANSI_O {
            if model.acceptsShelfFiles { model.chooseFiles() }
            return true
        }
        if flags == .command, Int(event.keyCode) == kVK_ANSI_A {
            model.selectAllShelf()
            return true
        }
        if navigationFlags.isEmpty, let input = event.characters,
           input.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 && $0.value != 127 }) {
            _ = model.searchShelf(input)
            return true
        }
        if event.keyCode == 51, !model.shelfSelection.isEmpty {
            model.removeSelectedFiles()
            return true
        }
        return false
    }

    func rejoinAllSpaces() {
        collectionBehavior = []
        collectionBehavior = OverlayPanel.spaceBehavior
    }
}

/// Брошенные файлы. Пути читаются только при броске: ты дал файл явно.
enum DroppedFiles {
    static func urls(_ info: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}

/// Настройки Dock: только размер иконок, их число и край. Названия не читаются, Accessibility не нужен.
@MainActor
enum DockReader {
    static func read() -> DockMetrics? {
        guard let dock = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") else { return nil }
        let tile = (dock["tilesize"] as? NSNumber)?.doubleValue ?? 48
        let count = { (key: String) in (dock[key] as? [Any])?.count ?? 0 }
        let recents = (dock["show-recents"] as? NSNumber)?.boolValue ?? true ? count("recent-apps") : 0
        // Запущенные, но не закреплённые приложения тоже в Dock: считаем по верхней оценке, без названий.
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.count
        let pinned = count("persistent-apps") + count("persistent-others") + recents
        let icons = max(pinned, running) + 2
        let edge = DockMetrics.Edge(rawValue: dock["orientation"] as? String ?? "bottom") ?? .bottom
        return DockMetrics(edge: edge, tileSize: tile, icons: icons, hidden: (dock["autohide"] as? NSNumber)?.boolValue ?? false)
    }
}
