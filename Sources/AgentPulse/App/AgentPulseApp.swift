import AgentPulseCore
import SwiftUI

/// Menu bar приложение без иконки в Dock (LSUIElement в Info.plist; без бандла — `.accessory` в делегате).
@main
struct AgentPulseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    private let exportingConsole = CommandLine.arguments.firstIndex(of: "--console-sheet")
        .map { $0 + 1 < CommandLine.arguments.count } ?? false

    var body: some Scene {
        MenuBarExtra(isInserted: .constant(!exportingConsole)) {
            if !exportingConsole { PulseMenuItems(app: app) }
        } label: {
            // SwiftUI строит label до запуска делегата — экспорт не должен создавать рабочую модель.
            if !exportingConsole { Image(nsImage: SolarIcons.menuBarImage(app.model.menuSymbol)) }
        }
        .menuBarExtraStyle(.menu)
    }
}
