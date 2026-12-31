import SwiftUI

@main
struct MemoryFlow {
    @MainActor static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let urls = (0..<6).map { dir.appendingPathComponent("page-\($0).png") }
        try autoreleasepool {
            let ctx = CGContext(data: nil, width: 1400, height: 1000, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            for (i,url) in urls.enumerated() {
                ctx.setFillColor(gray: CGFloat(i)/6, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: 1400, height: 1000))
                try Frame(image: ctx.makeImage()!, dpi: 300).save(url)
            }
        }
        weak var owner: Workspace?
        do {
            let m = Workspace(offline: true, privateMode: true)
            owner = m
            defer { m.shutdown() }
            m.folder = dir
            func wait(_ failed: Bool = false) {
                let deadline = Date().addingTimeInterval(30)
                while (m.task != nil || m.projectBusy) && Date() < deadline {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                }
                precondition(m.task == nil && !m.projectBusy && (m.error != nil) == failed, m.error ?? "Timeout")
                m.error = nil
            }

            m.load(urls)
            wait()
            precondition(m.tabs.count == 6 && m.tabs.filter { $0.original != nil }.count == 1)
            let ids = m.tabs.map(\.id)
            // Core Graphics может отложить выделение пикселей до первой отрисовки.
            let preview = CGContext(data: nil, width: 140, height: 100, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            preview.draw(m.source!.image, in: CGRect(x: 0, y: 0, width: 140, height: 100))
            m.select(ids[1])
            wait()
            m.select(ids[2])
            wait()
            m.trimCache(to: m.tabs[1].cacheBytes)
            precondition(m.tabs[5].source == nil && m.tabs[1].source != nil && m.activeID == ids[2])
            autoreleasepool {
                preview.draw(m.tabs[1].source!.image, in: CGRect(x: 0, y: 0, width: 140, height: 100))
            }
            weak var old: CGImage?
            old = m.tabs[1].source?.image
            m.releaseMemory()
            precondition(old == nil && m.source != nil)
            m.edit { $0.rotate(right: true) }
            wait()
            m.select(ids[0])
            wait()
            m.releaseMemory()
            precondition(m.tabs[2].source?.w == 1000 && m.tabs[2].dirty)

            let project = dir.appendingPathComponent("test.scanline")
            m.saveProject(project)
            wait()
            m.closeProject()
            m.loadProject(project)
            wait()
            precondition(m.tabs[1].source == nil && m.tabs[2].source?.w == 1000)
            m.batchOptions.skipBlank = false
            m.batchOptions.png = true
            m.filter = .invert
            m.enqueue(tabs: [m.tabs[1]])
            wait()
            precondition(m.batch.first?.status == .done && m.tabs[1].source == nil)
            m.closeProject()

            for _ in 0..<12 {
                m.load([urls[0]])
                wait()
                weak var image: CGImage?
                image = m.source?.image
                precondition(image != nil)
                m.closeFile(m.tabs[0].id)
                precondition(image == nil)
            }
            m.load(urls)
            wait()
            let moved = dir.appendingPathComponent("moved.png")
            try fm.moveItem(at: urls[5], to: moved)
            m.select(m.tabs[4].id)
            wait()
            try fm.removeItem(at: urls[4])
            try fm.copyItem(at: urls[1], to: urls[4])
            m.select(m.tabs[3].id)
            wait()
            m.releaseMemory()
            precondition(m.tabs[5].original != nil && m.tabs[4].original != nil)
            for i in [4,5] {
                m.select(m.tabs[i].id)
                wait()
                let source = try m.tabs[i].readOriginal()
                precondition(source.image === m.source?.image)
            }
            print("Moved and replaced sources preserved during eviction OK")
            let chosen = m.activeID
            try fm.removeItem(at: urls[0])
            try fm.copyItem(at: urls[1], to: urls[0])
            m.select(m.tabs[0].id)
            wait(true)
            precondition(m.activeID == chosen && m.tabs[0].source == nil)
            var tab = m.active!
            for _ in 0..<100 { tab.apply(Edits(), frame: m.source!, step: .change) }
            precondition(tab.history.count == ScanTab.historyLimit)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(owner == nil)
        print("Lazy tabs, cache eviction, pressure, edited tabs, project, queue and release OK")
    }
}
