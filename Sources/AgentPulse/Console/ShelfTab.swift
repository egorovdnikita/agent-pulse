import AgentPulseCore
import AppKit
import SwiftUI

// MARK: - Полка

/// Файл копируется наружу, ссылка остаётся на полке для повторного использования.
/// Вид лежит поверх плитки и сам ловит нажатие: снизу до него мышь не доходит.
final class ShelfDragView: NSView, NSDraggingSource {
    var url: URL?
    /// Что уносит перетаскивание: выбранное или один файл.
    var payload: (() -> [URL])?
    var onClick: ((NSEvent.ModifierFlags) -> Void)?
    var onOpen: (() -> Void)?
    var onFiles: (([URL]) -> Void)?
    var onTarget: ((Bool) -> Void)?
    enum Destination { case before, stack, after }
    weak var model: ConsoleModel?
    var indicate: ((Destination?) -> Void)?

    func destination(for files: [URL], x: CGFloat) -> Destination? {
        let moving = Set(files)
        guard let model, let url, !moving.isEmpty, !moving.contains(url),
              let target = model.shelf.items.first(where: { $0.url == url }),
              model.shelf.items.filter({ moving.contains($0.url) && $0.isPinned == target.isPinned }).count == files.count
        else { return nil }
        if model.activeStack == nil, abs(x - bounds.midX) < bounds.width * 0.25,
           model.shelf.canStack(files, on: url) { return .stack }
        return x > bounds.midX ? .before : .after
    }

    @discardableResult
    func receive(_ files: [URL], x: CGFloat) -> Bool {
        guard let model, let url, let action = destination(for: files, x: x) else { return false }
        switch action {
        case .stack: model.stackShelf(files, on: url)
        case .before, .after: model.moveShelf(files, before: url, after: action == .after)
        }
        return true
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource is ShelfDragView { return draggingUpdated(sender) }
        guard model?.acceptsShelfFiles == true, !DroppedFiles.urls(sender).isEmpty else { return [] }
        onTarget?(true)
        return .copy
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let source = sender.draggingSource as? ShelfDragView else { return model?.acceptsShelfFiles == true ? .copy : [] }
        let action = destination(for: source.carried, x: convert(sender.draggingLocation, from: nil).x)
        indicate?(action)
        return action == nil ? [] : .move
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { indicate?(nil); onTarget?(false) }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onTarget?(false)
        indicate?(nil)
        if let source = sender.draggingSource as? ShelfDragView {
            return receive(source.carried, x: convert(sender.draggingLocation, from: nil).x)
        }
        let files = DroppedFiles.urls(sender)
        guard model?.acceptsShelfFiles == true, !files.isEmpty else { return false }
        onFiles?(files)
        return true
    }
    // Состав фиксируется на весь сеанс, даже если появился новый скриншот.
    private var carried: [URL] = []
    private var pressedAt: NSPoint?
    private var pressedURL: URL?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressedURL = url
        pressedAt = event.locationInWindow
        carried = payload?() ?? []
    }

    override func mouseDragged(with event: NSEvent) {
        let items = prepareDrag(with: event)
        guard !items.isEmpty else { return }
        beginDraggingSession(with: items, event: event, source: self).draggingFormation = .pile
    }

    /// Смещение считаем в окне. Новая миниатюра может сдвинуть карточку под мышью.
    func prepareDrag(with event: NSEvent) -> [NSDraggingItem] {
        guard let start = pressedAt, pressedURL == url else { return [] }
        let point = event.locationInWindow
        guard hypot(point.x - start.x, point.y - start.y) > 3 else { return [] }
        pressedAt = nil
        return draggingItems(at: convert(point, from: nil), files: carried)
    }

    func draggingItems(at point: NSPoint, files: [URL]) -> [NSDraggingItem] {
        let files = model?.verifiedShelfFiles(files) ?? files
        let side = 48.0
        let generic = NSWorkspace.shared.icon(for: .data)
        return files.enumerated().map { index, file in
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            // Стопка: несколько файлов видно сразу, но за курсором она не разъезжается.
            let shift = Double(min(index, 4)) * 4
            item.setDraggingFrame(
                NSRect(x: point.x - side / 2 + shift, y: point.y - side / 2 - shift, width: side, height: side),
                contents: model?.shelfPreviews[file] ?? (file.hasDirectoryPath ? NSWorkspace.shared.icon(for: .folder) : generic)
            )
            return item
        }
    }

    override func mouseUp(with event: NSEvent) {
        if pressedAt != nil, pressedURL == url {
            onClick?(event.modifierFlags)
            if event.clickCount == 2 { onOpen?() }
        }
        pressedAt = nil
        carried = []
    }

    private weak var dragPanel: ConsolePanel?
    private var modifierTimer: Timer?
    private var throughCards = false

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        dragPanel = window as? ConsolePanel
        routeDrag()
        // При неподвижном курсоре изменение ⌥ не вызывает movedTo.
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                if self.throughCards != NSEvent.modifierFlags.contains(.option) { self.routeDrag() }
            }
        }
        modifierTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        routeDrag()
    }

    private func routeDrag() {
        throughCards = NSEvent.modifierFlags.contains(.option)
        dragPanel?.routeShelfDrag(at: NSEvent.mouseLocation, files: carried, throughCards: throughCards)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        modifierTimer?.invalidate()
        modifierTimer = nil
        dragPanel?.endShelfDrag()
        dragPanel = nil
        carried = []
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : .move
    }
}

private struct ShelfDragArea: NSViewRepresentable {
    let url: URL
    let payload: () -> [URL]
    let onClick: (NSEvent.ModifierFlags) -> Void
    let onOpen: () -> Void
    let model: ConsoleModel
    let indicate: (ShelfDragView.Destination?) -> Void

    func makeNSView(context: Context) -> ShelfDragView { ShelfDragView() }

    func updateNSView(_ view: ShelfDragView, context: Context) {
        view.url = url
        view.payload = payload
        view.onClick = onClick
        view.onOpen = onOpen
        view.onFiles = { model.dropOnShelf($0) }
        view.onTarget = { model.dropTargeted = $0 }
        view.model = model
        view.indicate = indicate
    }
}

/// Наведение на плитку. SwiftUI `onHover` в неактивирующей панели получает выход не всегда:
/// приложение без меню обычно не активно, и «×» оставался на плитке, с которой курсор давно ушёл.
/// Своя область слежения работает всегда, а клики пропускает к виду под собой.
private final class ShelfHoverView: NSView {
    var onHover: ((Bool) -> Void)?
    private var inside = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        // Плитки переставились или прокрутились под неподвижным курсором — сверяемся сразу.
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let value = bounds.contains(point) && !isHiddenOrHasHiddenAncestor
        // Здесь идёт раскладка SwiftUI: состояние меняем после неё.
        DispatchQueue.main.async { [weak self] in self?.set(value) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { set(false) }
    }

    override func mouseEntered(with event: NSEvent) { set(true) }
    override func mouseExited(with event: NSEvent) { set(false) }

    private func set(_ value: Bool) {
        guard value != inside else { return }
        inside = value
        onHover?(value)
    }
}

private struct ShelfHoverArea: NSViewRepresentable {
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> ShelfHoverView { ShelfHoverView() }
    func updateNSView(_ view: ShelfHoverView, context: Context) { view.onHover = onHover }
    static func dismantleNSView(_ view: ShelfHoverView, coordinator: ()) {
        let onHover = view.onHover
        DispatchQueue.main.async { onHover?(false) }
    }
}

/// Где стоят плитки: рамка выделения проверяет по ним, что задела.
private struct ShelfFrames: PreferenceKey {
    static let defaultValue: [URL: CGRect] = [:]

    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Лист с загнутым углом: один для всех форматов, различает их цветная метка.
private struct PageGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.width / 30, y = rect.height / 38
        let point = { (px: Double, py: Double) in CGPoint(x: rect.minX + px * x, y: rect.minY + py * y) }
        var path = Path()
        path.move(to: point(4, 1))
        path.addLine(to: point(19, 1))
        path.addLine(to: point(29, 11))
        path.addLine(to: point(29, 33))
        path.addQuadCurve(to: point(25, 37), control: point(29, 37))
        path.addLine(to: point(4, 37))
        path.addQuadCurve(to: point(0, 33), control: point(0, 37))
        path.addLine(to: point(0, 5))
        path.addQuadCurve(to: point(4, 1), control: point(0, 1))
        path.closeSubpath()
        return path
    }
}

private extension ShelfFileKind {
    var color: Color {
        switch self {
        case .pdf: ConsoleStyle.red
        case .presentation: ConsoleStyle.orange
        case .document: ConsoleStyle.blue
        case .spreadsheet: ConsoleStyle.green
        case .archive, .image, .other: BoxTokens.Palette.neutral800
        }
    }
}

/// Плитка файла: превью картинки или лист с меткой формата, имя в одну строку.
private struct ShelfTile: View {
    let model: ConsoleModel
    let item: ShelfItem
    private var scale: CGFloat { model.fanScale }
    private let indication = State<ShelfDragView.Destination?>(initialValue: nil)
    private var destination: ShelfDragView.Destination? { indication.wrappedValue }
    private var members: [URL] { model.stackMembers(item.url) }
    private var title: String { members.count > 1 ? "Стопка · \(members.count)" : item.name }
    @Environment(\.promoCapture) private var capture

    init(model: ConsoleModel, item: ShelfItem) {
        self.model = model
        self.item = item
    }

    private var tile: some View {
        preview
            .frame(width: ShelfFan.tile.width, height: ShelfFan.tile.height)
            .shadow(color: .black.opacity(0.26), radius: 7, y: 4)
            .overlay {
                if model.shelfSelection.contains(item.url) {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 5)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .systemBlue), lineWidth: 3))
                        .overlay(alignment: members.count > 1 ? .bottomTrailing : .topTrailing) {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white).frame(width: 25, height: 25)
                                .background(Color(nsColor: .systemBlue), in: Circle())
                                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        }
                }
            }
            .scaleEffect(scale)
            .frame(width: ShelfFan.tile.width * scale, height: ShelfFan.tile.height * scale)
        // Содержимое картинки может выходить за обрезку и забрать клик у соседа.
        // На всю карточку, включая подпись, ровно один приёмник событий.
        .allowsHitTesting(false)
        .overlay {
            ShelfDragArea(
                url: item.url,
                payload: { model.shelfTargets(from: item.url) },
                onClick: { model.clickShelf(item.url, flags: $0) },
                onOpen: { model.openShelfFiles(from: item.url) },
                model: model,
                indicate: { if destination != $0 { indication.wrappedValue = $0 } }
            )
        }
        .overlay(alignment: destination == .after ? .leading : .trailing) {
            if destination == .stack {
                RoundedRectangle(cornerRadius: 12).strokeBorder(ConsoleStyle.accent, lineWidth: 2)
                    .overlay(Text("В стопку").font(ConsoleStyle.noteFont).padding(4).background(.black, in: Capsule()).foregroundStyle(.white))
                    .allowsHitTesting(false)
            } else if destination != nil {
                Capsule().fill(ConsoleStyle.accent).frame(width: 3).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if model.shelfHovered == item.url || capture?.hoverShelfFiles == true {
                Button { model.removeFromShelf(members) } label: {
                    ConsoleStyle.symbol("close-circle", 18).background(.black.opacity(0.6), in: Circle())
                }
                .buttonStyle(ConsolePressStyle())
                .padding(BoxTokens.Spacing.v4)
                .accessibilityLabel("Убрать")
                .promoTarget("remove-file-\(item.name)")
            }
        }
    }

    var body: some View {
        tile
        .promoTarget("file-\(item.name)")
        .background {
            GeometryReader { Color.clear.preference(key: ShelfFrames.self, value: [item.url: $0.frame(in: .named(ShelfTab.space))]) }
        }
        .background {
            ShelfHoverArea { [url = item.url] inside in
                if inside { model.shelfHovered = url } else if model.shelfHovered == url { model.shelfHovered = nil }
            }
        }
        .contextMenu {
            if model.activeStack == nil, model.shelfTargets(from: item.url).count > 1 {
                let targets = model.shelfTargets(from: item.url).filter { $0 != item.url }
                if model.shelf.canStack(targets, on: item.url), !targets.allSatisfy(members.contains) {
                    Button("Собрать в стопку") { model.stackShelf(targets, on: item.url) }
                }
            }
            Button("Быстрый просмотр") { model.previewShelfFiles(from: item.url) }
            Button(members.count > 1 ? "Открыть стопку" : "Открыть") { model.openShelfFiles(from: item.url) }
            Button("Показать в Finder") { model.revealShelfFiles(from: item.url) }
            Button("Скопировать путь") { model.copyShelfPaths(from: item.url) }
            Button("В начало группы") { model.bringShelfToFront(from: item.url) }
            Button(model.shelfPinActionTitle(from: item.url)) { model.pinShelfFiles(from: item.url) }
            if members.count > 1 {
                Button("Разгруппировать") { model.unstackShelf(members) }
            } else {
                if model.activeStack != nil {
                    Button("Вынести из стопки") { model.unstackShelf(model.shelfTargets(from: item.url)) }
                }
                Button("Найти файл…") { model.findShelfFile(item.url) }
            }
            Divider()
            Button("Убрать из Библиотеки") { model.removeFromShelf(model.shelfTargets(from: item.url)) }
            Divider()
            Button("Добавить файлы или папки…") { model.chooseFiles() }.disabled(!model.acceptsShelfFiles)
            Menu("Библиотека") { ShelfCommands(model: model) }
        }
        .opacity(model.shelfFileStates[item.url]?.available == false ? 0.45 : 1)
        .help(model.shelfFileStates[item.url]?.available == false ? "Файл недоступен. Подключи диск или выбери «Найти файл» в контекстном меню" : item.url.path)
        .accessibilityAction(named: "В начало группы") { model.bringShelfToFront(from: item.url) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title + (item.isPinned ? ", закреплён" : "") + (model.shelfFileStates[item.url]?.available == false ? ", файл недоступен" : ""))
    }

    @ViewBuilder private var preview: some View {
        if members.count > 1 {
            let layers = Array(members.prefix(3))
            ZStack {
                ForEach(layers.indices.reversed(), id: \.self) { i in
                    thumbnail(layers[i], stacked: true)
                        .rotationEffect(.degrees(Double(i) * 6 - 4))
                        .offset(x: CGFloat(i) * 5 - 5, y: 9 - CGFloat(i) * 8)
                        .zIndex(Double(3 - i))
                }
            }
            .frame(width: 120, height: 104)
            .overlay(alignment: .topTrailing) {
                Text("\(members.count)")
                    .font(ConsoleStyle.font(16, .bold)).monospacedDigit()
                    .foregroundStyle(.white).padding(.horizontal, 8)
                    .frame(minWidth: 28, minHeight: 28)
                    .background(Color(nsColor: .systemBlue), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
            }
        } else if item.isDirectory {
            Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                .resizable().scaledToFit().frame(width: 126, height: 126)
                .overlay(alignment: .bottomLeading) {
                    filename.foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                        .padding(.horizontal, 13).padding(.bottom, 23)
                }
        } else if item.isImage {
            thumbnail(item.url, stacked: false)
        } else {
            PageGlyph().fill(Color(white: 0.985))
                .frame(width: 84, height: 102)
                .overlay(alignment: .topLeading) {
                    Text(ShelfFileKind.badge(name: item.name) ?? "ФАЙЛ")
                        .font(ConsoleStyle.font(11, .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).frame(height: 19)
                        .background(ShelfFileKind(name: item.name).color, in: RoundedRectangle(cornerRadius: 4))
                        .offset(x: -4, y: 15)
                }
                .overlay(alignment: .bottomLeading) {
                    filename.foregroundStyle(.black).padding(.horizontal, 7).padding(.bottom, 12)
                }
        }
    }

    private var filename: some View {
        Text(item.name).font(ConsoleStyle.font(13, .semibold))
            .lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func thumbnail(_ url: URL, stacked: Bool) -> some View {
        Group {
            if let image = model.shelfPreviews[url] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(nsImage: NSWorkspace.shared.icon(for: .image)).resizable().scaledToFit()
            }
        }
        .padding(2)
        .frame(width: stacked ? 112 : nil, height: stacked ? 74 : nil)
        .background(Color(white: 0.16))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.94), lineWidth: 2))
        .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
    }
}

private struct FanArea: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.maxY),
                      control1: CGPoint(x: rect.maxX - 0.5523 * rect.width, y: rect.minY),
                      control2: CGPoint(x: rect.minX, y: rect.maxY - 0.5523 * rect.height))
        path.closeSubpath()
        return path
    }
}

struct ShelfTab: View {
    let model: ConsoleModel
    fileprivate static let space = "shelf"

    private var foldedState: Bool { model.presentsShelf && !model.contentShown }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func reveal(_ index: Int, count: Int) -> Animation? {
        if model.closingShelf {
            if reduceMotion { return .easeIn(duration: ShelfFold.fade) }
            return .easeInOut(duration: ShelfFold.duration).delay(ShelfFold.delay(index, count: count))
        }
        guard model.expanded else { return nil }
        if reduceMotion { return .easeOut(duration: 0.22) }
        // Раскрытие с небольшим сдвигом между соседями, без анимации при листании.
        return .spring(duration: 0.54, bounce: 0.13).delay(Double(index) * 0.032)
    }

    var body: some View {
        let cards = model.visibleShelfCards
        let layout = ShelfFan.layout(for: cards.count)
        ZStack(alignment: .bottomTrailing) {
            if model.shelfEnabled && !cards.isEmpty {
                ZStack(alignment: .topLeading) {
                    backdrop
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, item in
                        let folded = foldedState && !reduceMotion
                        let center = folded ? layout.origin : layout.centers[index]
                        ShelfTile(model: model, item: item)
                            .scaleEffect(folded ? 0.22 : 1)
                            .rotationEffect(.degrees(folded ? 18 : 0))
                            .opacity(foldedState ? 0 : 1)
                            .position(x: center.x * model.fanScale, y: center.y * model.fanScale)
                            .animation(reveal(index, count: cards.count), value: foldedState)
                    }
                    if let rubber = model.shelfRubber {
                        Rectangle().fill(ConsoleStyle.blue.opacity(0.12))
                            .overlay(Rectangle().strokeBorder(ConsoleStyle.blue, lineWidth: 1))
                            .frame(width: rubber.width, height: rubber.height)
                            .offset(x: rubber.minX, y: rubber.minY).allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: Self.space)
                .onPreferenceChange(ShelfFrames.self) { frames in
                    MainActor.assumeIsolated { model.shelfFrames = frames }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .overlay(alignment: .bottomTrailing) {
            if model.dropTargeted && !cards.isEmpty {
                Text("Добавить в Библиотеку").padding(12)
                    .background(.regularMaterial, in: Capsule()).allowsHitTesting(false)
            }
        }
    }

    private var backdrop: some View {
        // У полностью прозрачного NSPanel macOS пропускает события между значками.
        // Минимальная альфа сохраняет выделение рамкой и прокрутку внутри четверти круга.
        FanArea().fill(Color.black.opacity(1.0 / 255)).contentShape(FanArea())
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                .onChanged { drag in
                    model.dragRubber(CGRect(
                        x: min(drag.startLocation.x, drag.location.x), y: min(drag.startLocation.y, drag.location.y),
                        width: abs(drag.location.x - drag.startLocation.x), height: abs(drag.location.y - drag.startLocation.y)
                    ))
                }
                .onEnded { _ in model.dragRubber(nil) }
                .exclusively(before: TapGesture().onEnded {
                    model.clearShelfSelection()
                    model.setExpanded(false)
                }))
            .contextMenu {
                Button("Добавить файлы или папки…") { model.chooseFiles() }.disabled(!model.acceptsShelfFiles)
                ShelfCommands(model: model)
            }
    }
}

private struct ShelfCommands: View {
    let model: ConsoleModel

    var body: some View {
        if model.shelf.items.count >= ShelfModule.capacity {
            Text("Лимит — \(ShelfModule.capacity) файлов")
        }
        if model.shelfPages > 1 {
            Button("Новее") { model.turnShelf(to: model.shelfPage - 1) }.disabled(model.shelfPage == 0)
            Button("Раньше") { model.turnShelf(to: model.shelfPage + 1) }.disabled(model.shelfPage + 1 == model.shelfPages)
        }
        if model.activeStack != nil {
            Text("Выбрано \(model.shelfSelection.count) из \(model.shelfOrder.count)")
            Button("Вернуться в Библиотеку") { model.showStack(nil) }
            Button("Разгруппировать") { model.unstackShelf(model.shelfOrder) }
        } else {
            Menu("Сортировка") {
                ForEach(ShelfSort.allCases, id: \.self) { sort in Button(sort.title) { model.sortShelf(sort) } }
            }
        }
        Button("Отменить изменение") { model.undoShelf() }.disabled(!model.shelfHistory.canUndo)
        Button("Повторить изменение") { model.redoShelf() }.disabled(!model.shelfHistory.canRedo)
        if !model.shelfSelection.isEmpty {
            Button("Убрать выбранное") { model.removeSelectedFiles() }
        }
        if model.activeStack == nil {
            Button("Очистить Библиотеку", role: .destructive) { model.clearShelf() }
        }
    }
}
