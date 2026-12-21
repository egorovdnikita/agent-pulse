import AgentPulseCore
import AppKit

extension ConsoleModel {
    func shelfTargets(from url: URL? = nil) -> [URL] {
        let cards = url.map { shelfSelection.dragged(from: $0, order: shelfOrder) } ?? shelfOrder.filter(shelfSelection.contains)
        return cards.flatMap(stackMembers)
    }

    func openShelfFiles(from url: URL? = nil) {
        if let target = url ?? shelfSelection.focused ?? shelfOrder.first(where: shelfSelection.contains),
           activeStack == nil, let id = shelf.items.first(where: { $0.url == target })?.stackID {
            showStack(id)
            return
        }
        for file in shelfTargets(from: url) where FileManager.default.isReadableFile(atPath: file.path) {
            NSWorkspace.shared.open(file)
        }
    }

    func previewShelfFiles(from url: URL? = nil) {
        let selected = url ?? shelfSelection.focused ?? shelfTargets().first
        let urls = shelfOrder.flatMap(stackMembers).filter { FileManager.default.isReadableFile(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        let index = selected.flatMap { urls.firstIndex(of: $0) } ?? 0
        onShelfPreview?(urls, index, url == nil)
    }

    func copyShelfPaths(from url: URL? = nil) {
        let urls = shelfTargets(from: url)
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    func copyShelfFiles() {
        let urls = shelfTargets().filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
    }

    func revealShelfFiles(from url: URL? = nil) {
        let urls = shelfTargets(from: url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}
