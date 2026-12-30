import SwiftUI

struct ProjectCommands: Commands {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner

    private var blocked: Bool { scanner.active || scanner.switching || model.projectBusy || model.cropping || model.pdfCropping }
    private var sheetOpen: Bool { NSApp.modalWindow != nil || NSApp.mainWindow?.attachedSheet != nil }

    var body: some Commands {
        CommandMenu("Проект") {
            Button("Открыть проект…") {
                guard !sheetOpen else { return }
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.message = "Выбери папку .scanline. Очередь откроется на паузе."
                if panel.runModal() == .OK, let url = panel.url { model.loadProject(url) }
            }.keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(blocked || model.hasProject || model.task != nil)
            Button("Сохранить проект как…") {
                guard !sheetOpen else { return }
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "Project.scanline"
                panel.message = "В папку попадут копии снимков, PDF, очередь и история правок."
                if panel.runModal() == .OK, let url = panel.url {
                    model.saveProject(url.pathExtension == "scanline" ? url : url.appendingPathExtension("scanline"))
                }
            }.keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(blocked || !model.canSaveProject)
            if model.projectBusy {
                Button("Остановить операцию") { model.request?.cancel() }
            }
            Button("Закрыть проект и очистить временные файлы…") {
                guard !sheetOpen else { return }
                let alert = NSAlert()
                alert.messageText = "Закрыть вкладки, черновик и очередь?"
                alert.informativeText = "Несохранённые изменения пропадут. Исходники и сохранённые проекты останутся."
                alert.addButton(withTitle: "Отмена")
                alert.addButton(withTitle: "Закрыть проект").hasDestructiveAction = true
                if alert.runModal() == .alertSecondButtonReturn { model.closeProject() }
            }.disabled(blocked || !model.canCloseProject)
            Divider()
            Button("Новое приватное окно…") {
                guard !sheetOpen else { return }
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                config.addsToRecentItems = false
                config.arguments = ["--private"] + (model.offline ? ["--offline"] : [])
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _,error in
                    if let error { DispatchQueue.main.async { model.report(error) } }
                }
            }.disabled(blocked)
        }
    }
}
