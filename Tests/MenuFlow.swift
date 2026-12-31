import SwiftUI

// Отдельный тестовый процесс. События остаются внутри его меню и окон.
@main
struct MenuFlow {
    @MainActor static weak var workspace: Workspace?

    static func testSignals() {
        for signal in [SIGINT,SIGTERM] {
            let code = Automation.withSignals { job in
                var sockets = [Int32](repeating: -1,count: 2)
                precondition(socketpair(AF_UNIX,SOCK_STREAM,0,&sockets) == 0)
                let client = sockets[0], peer = sockets[1]
                try configureChannel(client)
                let session = ScanSession(name:"test",token:Data(count:32),connect:{ (client,Process()) })
                DispatchQueue.global().async {
                    defer { close(peer) }
                    guard (try? receive(peer,32)) != nil else { return }
                    kill(getpid(),signal)
                    _ = try? receive(peer,1)
                }
                _ = try job.process(Data(count:3),width:1,height:1,jobs:1,threshold:nil,median:false,session:session)
            }
            precondition(code == 130)
        }
        print("SIGINT and SIGTERM during socket authentication return 130 OK")
    }

    @MainActor static func testQuit() {
        guard let workspace, !workspace.pdfChanged else { fatalError("Missing clean workspace") }
        workspace.editionDirty = true
        let timer = Timer(timeInterval:0.3,repeats:false) { _ in
            MainActor.assumeIsolated {
                precondition(NSApp.modalWindow != nil)
                NSApp.stopModal(withCode:.alertFirstButtonReturn)
            }
        }
        RunLoop.main.add(timer,forMode:.modalPanel)
        NSApp.terminate(nil)
        precondition(!timer.isValid && workspace.editionDirty)
        workspace.editionDirty = false
        print("Quit cancelled with unsaved PDF copy OK")
    }

    @MainActor static func main() {
        precondition(CommandLine.arguments.contains("--offline") && CommandLine.arguments.contains("--private"))
        DispatchQueue.main.asyncAfter(deadline:.now()+2) {
            open("О Scanline и обновлениях",title:"О Scanline") {
                open("Справка Scanline",title:"Справка Scanline") {
                    print("About and help opened from the application menu OK")
                    testQuit()
                    NSApp.terminate(nil)
                }
            }
        }
        testSignals()
        Scanline.main()
    }

    @MainActor static func open(_ item: String, title: String, then: @escaping @MainActor () -> Void) {
        guard let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where:{ $0.indexOfItem(withTitle:item) >= 0 })
        else { print("Menu item missing",item); exit(1) }
        menu.update()
        menu.performActionForItem(at:menu.indexOfItem(withTitle:item))
        DispatchQueue.main.asyncAfter(deadline:.now()+0.7) {
            guard let window = NSApp.windows.first(where:{ $0.isVisible && $0.title == title }),
                  let view = window.contentView, view.bounds.width > 350, view.bounds.height > 180 else {
                print("Window missing",title)
                exit(1)
            }
            window.close()
            then()
        }
    }
}
