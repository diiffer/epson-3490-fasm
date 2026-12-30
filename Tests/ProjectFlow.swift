import AppKit

@main
struct ProjectFlow {
    @MainActor static func main() throws {
        setbuf(stdout,nil)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(suite)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        let offline = CommandLine.arguments.contains("--offline")
        let m = Workspace(defaults: defaults, offline: offline)
        let n = Workspace(defaults: defaults, offline: offline, privateMode: true)
        defer {
            m.shutdown()
            n.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: dir)
        }
        func wait(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(60)
            while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(done(), "Timeout")
        }
        m.folder = dir
        m.dpi = 600
        n.dpi = 150
        n.folder = dir.appendingPathComponent("resumed")
        let stored = defaults.url(forKey: "scanFolder")
        precondition(defaults.integer(forKey: "dpi") == 600)
        precondition(stored?.resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path)
        print("Private settings isolated OK")
        let data = Data((0..<240*120*3).map { UInt8(truncatingIfNeeded: $0*13) })
        let frame = try Frame.fromRGB(data, width: 240,height: 120,dpi: 300)
        let input = dir.appendingPathComponent("test.png")
        try frame.save(input)
        m.load([input])
        wait { m.task == nil }
        m.edit { $0.rotate(right: true) }
        wait { m.task == nil }
        m.edit { $0.color.brightness = 5 }
        wait { m.task == nil }
        m.undoEdit()
        wait { m.task == nil }
        m.filter = .dust
        m.process()
        wait { m.task == nil }
        precondition(m.output != nil && m.edits.turns == 1)
        m.addPage()
        wait { m.task == nil }
        m.editPages(turns: 1)
        wait { m.task == nil }
        let currentID = m.pages[0].id
        m.undoPDF()
        m.batchOptions.png = true
        m.batchOptions.skipBlank = false
        m.enqueue(files: [input,input],tabs: [m.active!])
        m.pauseBatch()
        precondition(m.request != nil && !m.canCloseProject)
        m.closeProject()
        precondition(m.batch.count == 3 && m.tabs.count == 1)
        wait { m.request == nil && m.batchPaused }
        precondition(m.batch[0].status == .done && m.batchPending == 2 && m.canSaveProject)
        let first = m.batch[0].destination!
        let original = try Data(contentsOf: first)
        let project = dir.appendingPathComponent("example.scanline")
        m.saveProject(project)
        precondition(!m.canCloseProject)
        wait { !m.projectBusy }
        precondition(m.error == nil, m.error ?? "Save")
        let index = project.appendingPathComponent("project.json")
        let json = try String(contentsOf: index, encoding: .utf8)
        precondition(!json.contains(dir.path) && !json.contains("file:"))
        precondition(m.canCloseProject)
        m.closeProject()
        precondition(!m.hasProject && !m.batchPaused && m.task == nil)
        print("Close paused queue only between pages and outside project save OK")
        try fm.removeItem(at: input)
        n.loadProject(project)
        wait { !n.projectBusy }
        precondition(n.error == nil && n.batchPaused && n.batchPending == 2, n.error ?? "Queue")
        let cached = n.active!.url
        precondition(n.canCloseProject)
        n.closeProject()
        precondition(!n.hasProject && n.task == nil && !n.batchPaused && !fm.fileExists(atPath:cached.path))
        n.loadProject(project)
        wait { !n.projectBusy }
        precondition(n.batchPaused && n.batchPending == 2)
        print("Close and reopen restored paused project OK")
        precondition(n.active?.title == "test.png" && n.active?.history.count == 1 && n.active?.future.count == 1)
        precondition(n.output?.w == 120 && n.output?.h == 240 && n.pages.count == 1)
        let tempTab = n.active!.url
        let tempPage = n.pages[0].file
        precondition(!tempPage.path.hasPrefix(PDFDraft.root.path))
        n.pauseBatch()
        wait { n.task == nil }
        precondition(n.batch.allSatisfy { $0.status == .done })
        precondition(!fm.fileExists(atPath:n.batch[0].destination!.path))
        precondition(fm.fileExists(atPath:n.batch[1].destination!.path))
        let final = try Frame.load(n.batch[2].destination!)
        let after = try Data(contentsOf: first)
        precondition(final.w == 120 && final.h == 240 && original == after)
        n.redoEdit()
        wait { n.task == nil }
        precondition(n.edits.color.brightness == 5)
        n.undoPDF(redo: true)
        precondition(n.pages.first?.id == currentID)
        n.closeProject()
        precondition(!n.hasProject && !fm.fileExists(atPath:tempPage.path) && !fm.fileExists(atPath:tempTab.path))
        precondition(fm.fileExists(atPath:index.path) && fm.fileExists(atPath:first.path))
        print("Pause after page 1, restore, skip completed PNG, resume files and tabs, both histories and privacy OK")
        let hidden = dir.appendingPathComponent(".scan.png")
        try frame.save(hidden)
        m.load([hidden])
        wait { m.task == nil }
        let hiddenProject = dir.appendingPathComponent("hidden.scanline")
        m.saveProject(hiddenProject)
        wait { !m.projectBusy }
        n.loadProject(hiddenProject)
        wait { !n.projectBusy }
        precondition(n.active?.title == ".scan.png" && n.source?.w == 240 && n.error == nil)
        n.closeProject()
        m.closeProject()
        let manifest = hiddenProject.appendingPathComponent("project.json")
        let bytes = try Data(contentsOf: manifest)
        var object = try JSONSerialization.jsonObject(with: bytes) as! [String:Any]
        var tabs = object["tabs"] as! [[String:Any]]
        for name in ["", ".", "..", "../x.png", "/x.png", "a/b.png", "a:b.png", "a\0b.png"] {
            tabs[0]["name"] = name
            object["tabs"] = tabs
            try JSONSerialization.data(withJSONObject: object).write(to: manifest)
            n.error = nil
            n.loadProject(hiddenProject)
            wait { !n.projectBusy }
            precondition(n.error != nil && !n.hasProject)
        }
        n.error = nil
        print("Hidden PNG round trip and invalid project names OK")
        let cancelled = ScanRequest()
        cancelled.cancel()
        let other = dir.appendingPathComponent("cancelled.scanline")
        do { try ProjectSnapshot(m).write(to: other, job: cancelled); fatalError() } catch is CancellationError {}
        precondition(!fm.fileExists(atPath: other.path))
        let tab = project.appendingPathComponent("tab-0.png")
        try fm.removeItem(at: tab)
        try fm.createSymbolicLink(at: tab, withDestinationURL: first)
        n.loadProject(project)
        wait { !n.projectBusy }
        precondition(n.error != nil && !n.hasProject)
        print("Symlink rejection, failed restore isolation and cancellation OK")
    }
}
