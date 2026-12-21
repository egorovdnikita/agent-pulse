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
    var onMove: (([URL], URL) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource is ShelfDragView { return .move }
        guard !DroppedFiles.urls(sender).isEmpty else { return [] }
        onTarget?(true)
        return .copy
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        sender.draggingSource is ShelfDragView ? .move : .copy
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onTarget?(false) }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onTarget?(false)
        if let source = sender.draggingSource as? ShelfDragView, let target = url {
            onMove?(source.payload?() ?? [], target)
            return true
        }
        let files = DroppedFiles.urls(sender)
        guard !files.isEmpty else { return false }
        onFiles?(files)
        return true
    }
    private var pressedAt: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressedAt = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressedAt else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
        pressedAt = nil
        let items = draggingItems(at: point)
        guard !items.isEmpty else { return }
        beginDraggingSession(with: items, event: event, source: self).draggingFormation = .pile
    }

    func draggingItems(at point: NSPoint) -> [NSDraggingItem] {
        let carried = payload?() ?? []
        let side = 48.0
        return carried.enumerated().map { index, file in
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            // Стопка: несколько файлов видно сразу, но за курсором она не разъезжается.
            let shift = Double(min(index, 4)) * 4
            item.setDraggingFrame(
                NSRect(x: point.x - side / 2 + shift, y: point.y - side / 2 - shift, width: side, height: side),
                contents: NSWorkspace.shared.icon(forFile: file.path)
            )
            return item
        }
    }

    override func mouseUp(with event: NSEvent) {
        if pressedAt != nil {
            onClick?(event.modifierFlags)
            if event.clickCount == 2 { onOpen?() }
        }
        pressedAt = nil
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
    let onMove: ([URL], URL) -> Void

    func makeNSView(context: Context) -> ShelfDragView { ShelfDragView() }

    func updateNSView(_ view: ShelfDragView, context: Context) {
        view.url = url
        view.payload = payload
        view.onClick = onClick
        view.onOpen = onOpen
        view.onFiles = { model.addToShelf($0) }
        view.onTarget = { model.dropTargeted = $0 }
        view.onMove = onMove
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
    static let size = (624.0 - 6 * ShelfTab.fileGap) / 7
    @Environment(\.promoCapture) private var capture

    init(model: ConsoleModel, item: ShelfItem) {
        self.model = model
        self.item = item
    }

    var body: some View {
        VStack(spacing: BoxTokens.Spacing.v4) {
            preview
                .overlay {
                    if model.shelfSelection.contains(item.url) {
                        RoundedRectangle(cornerRadius: BoxTokens.Radius.v12, style: .continuous).strokeBorder(ConsoleStyle.selection, lineWidth: 2)
                    }
                }
            Text(item.name)
                .font(ConsoleStyle.font(BoxTokens.FontSize.v12, .medium))
                .foregroundStyle(ConsoleStyle.text)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: Self.size, height: 20, alignment: .top)
        }
        .frame(width: Self.size)
        // Содержимое картинки может выходить за обрезку и забрать клик у соседа.
        // На всю карточку, включая подпись, ровно один приёмник событий.
        .allowsHitTesting(false)
        .overlay {
            ShelfDragArea(
                url: item.url,
                payload: { model.shelfSelection.dragged(from: item.url, order: model.shelfOrder) },
                onClick: { model.clickShelf(item.url, flags: $0) },
                onOpen: { model.openShelfFiles(from: item.url) },
                model: model,
                onMove: { model.moveShelf($0, before: $1) }
            )
        }
        .overlay(alignment: .topTrailing) {
            if model.shelfHovered == item.url || capture?.hoverShelfFiles == true {
                Button { model.removeFromShelf(item.url) } label: {
                    ConsoleStyle.symbol("close-circle", 18)
                }
                .buttonStyle(ConsolePressStyle())
                .padding(BoxTokens.Spacing.v4)
                .accessibilityLabel("Убрать")
                .promoTarget("remove-file-\(item.name)")
            }
        }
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
            Button("Быстрый просмотр") { model.previewShelfFiles(from: item.url) }
            Button("Открыть") { model.openShelfFiles(from: item.url) }
            Button("Показать в Finder") { model.revealShelfFiles(from: item.url) }
            Button("Скопировать путь") { model.copyShelfPaths(from: item.url) }
            Button("В начало группы") { model.bringShelfToFront(from: item.url) }
            Button(model.shelfPinActionTitle(from: item.url)) { model.pinShelfFiles(from: item.url) }
            Button("Найти файл…") { model.findShelfFile(item.url) }
            Divider()
            Button("Убрать из Библиотеки") { model.removeFromShelf(model.shelfTargets(from: item.url)) }
        }
        .opacity(model.shelfFileStates[item.url]?.available == false ? 0.45 : 1)
        .help(model.shelfFileStates[item.url]?.available == false ? "Файл недоступен. Подключи диск или выбери «Найти файл» в контекстном меню" : item.url.path)
        .accessibilityAction(named: "В начало группы") { model.bringShelfToFront(from: item.url) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.name + (item.isPinned ? ", закреплён" : "") + (model.shelfFileStates[item.url]?.available == false ? ", файл недоступен" : ""))
    }

    private var preview: some View {
        let kind = ShelfFileKind(name: item.name)
        return ZStack {
            if item.url.hasDirectoryPath {
                Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                    .resizable().scaledToFit().frame(width: 76, height: 76)
            } else if kind == .image, let image = model.shelfPreviews[item.url] {
                Image(nsImage: image)
                    .resizable().scaledToFit()
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.35)))
                    .padding(5)
            } else {
                PageGlyph()
                    .fill(.white.opacity(0.92))
                    .frame(width: 30, height: 38)
                    .overlay(alignment: .bottomLeading) {
                        if let badge = ShelfFileKind.badge(name: item.name) {
                            Text(badge)
                                .font(ConsoleStyle.font(BoxTokens.FontSize.v10, .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, BoxTokens.Spacing.v2)
                                .frame(height: 12)
                                .background(kind.color, in: RoundedRectangle(cornerRadius: BoxTokens.Radius.v2))
                                .fixedSize()
                                .offset(x: -5, y: 7)
                        }
                    }
            }
        }
        .frame(width: Self.size, height: 80)
        .background(model.shelfSelection.contains(item.url) ? ConsoleStyle.selection.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ShelfTab: View {
    let model: ConsoleModel
    fileprivate static let space = "shelf"
    fileprivate static let fileGap = 4.0

    var body: some View {
        Group {
            if model.shelf.items.isEmpty {
                VStack(spacing: BoxTokens.Spacing.v24) {
                    LibraryCharacter(skin: model.librarySkin, paused: !model.expanded)
                        .promoTarget("library-character")
                    VStack(spacing: BoxTokens.Spacing.v8) {
                        Text("Перетащите сюда файлы, чтобы держать их под рукой")
                            .font(ConsoleStyle.font(BoxTokens.FontSize.v14, .medium)).foregroundStyle(ConsoleStyle.text)
                        Text("До \(ShelfModule.capacity) файлов. Новые снимки заменяют старые незакреплённые")
                            .font(ConsoleStyle.font(BoxTokens.FontSize.v12, .medium)).foregroundStyle(ConsoleStyle.caption)
                    }
                }
                .padding(ConsoleStyle.cardPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: BoxTokens.Radius.v20).strokeBorder(.white.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                .contentShape(Rectangle()).onTapGesture { model.chooseFiles() }
            } else {
                files
            }
        }
        .contextMenu {
            Menu("Сортировка") {
                ForEach(ShelfSort.allCases, id: \.self) { sort in Button(sort.title) { model.sortShelf(sort) } }
            }
            Button("Отменить изменение Библиотеки") { model.undoShelf() }.disabled(!model.shelfHistory.canUndo)
            Button("Повторить изменение Библиотеки") { model.redoShelf() }.disabled(!model.shelfHistory.canRedo)
        }
        .overlay {
            if model.dropTargeted {
                RoundedRectangle(cornerRadius: ConsoleStyle.cardRadius, style: .continuous)
                    .strokeBorder(ConsoleStyle.dropAccent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .allowsHitTesting(false)
            }
        }
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        ConsoleActionButton(title: title, color: title == "Добавить" ? ConsoleStyle.green : ConsoleStyle.red, action: action)
            .promoTarget("shelf-\(title)")
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: BoxTokens.Spacing.v4) {
            let items = model.shelf.displayItems
            VStack(alignment: .leading, spacing: BoxTokens.Spacing.v8) {
                ForEach(0..<((items.count + 6) / 7), id: \.self) { row in
                    HStack(spacing: Self.fileGap) {
                        ForEach(items.dropFirst(row * 7).prefix(7)) { ShelfTile(model: model, item: $0) }
                    }
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // Пустое место тоже страница: клик снимает выделение, тянешь — рамка.
                // Жесты на фоне под плитками: на самой сетке клик по плитке сначала сбрасывал бы выделение, и ⇧ / ⌘ не работали.
                .background {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { model.clearShelfSelection() }
                        .gesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                                .onChanged { drag in
                                    model.dragRubber(CGRect(
                                        x: min(drag.startLocation.x, drag.location.x), y: min(drag.startLocation.y, drag.location.y),
                                        width: abs(drag.location.x - drag.startLocation.x), height: abs(drag.location.y - drag.startLocation.y)
                                    ))
                                }
                                .onEnded { _ in model.dragRubber(nil) }
                        )
                }
                .overlay(alignment: .topLeading) {
                    if let rubber = model.shelfRubber {
                        RoundedRectangle(cornerRadius: BoxTokens.Radius.v4, style: .continuous)
                            .fill(.white.opacity(0.1))
                            .overlay(RoundedRectangle(cornerRadius: BoxTokens.Radius.v4, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 1))
                            .frame(width: rubber.width, height: rubber.height)
                            .offset(x: rubber.minX, y: rubber.minY)
                            .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: Self.space)
                .onPreferenceChange(ShelfFrames.self) { frames in
                    MainActor.assumeIsolated { model.shelfFrames = frames }
                }
            footer.frame(height: 26).padding(BoxTokens.Spacing.v8)
                .help("Начни печатать имя файла. Стрелки — выделение, пробел — просмотр, ⌘Z — отмена. Порядок и закрепление — в контекстном меню.")
        }
    }

    private var footer: some View {
        let selected = model.shelfSelection.count
        return HStack(alignment: .bottom, spacing: BoxTokens.Spacing.v4) {
            Text(selected > 0 ? "Выбрано \(selected). Потяни, чтобы забрать" : "Потяни файл, чтобы забрать")
                .font(ConsoleStyle.noteFont)
                .foregroundStyle(ConsoleStyle.caption)
                .lineLimit(1)
                .frame(height: 16)
            Spacer(minLength: 4)
            if selected > 0 {
                footerButton("Убрать") { model.removeSelectedFiles() }
            } else {
                footerButton("Добавить") { model.chooseFiles() }
                footerButton("Очистить") { model.clearShelf() }
            }
        }
    }
}
