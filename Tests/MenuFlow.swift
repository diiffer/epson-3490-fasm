import SwiftUI

// Отдельный тестовый процесс. События остаются внутри его меню и окон.
@main
struct MenuFlow {
    @MainActor static func main() {
        precondition(CommandLine.arguments.contains("--offline") && CommandLine.arguments.contains("--private"))
        DispatchQueue.main.asyncAfter(deadline:.now()+2) {
            open("О Scanline и обновлениях",title:"О Scanline") {
                open("Справка Scanline",title:"Справка Scanline") {
                    print("About and help opened from the application menu OK")
                    NSApp.terminate(nil)
                }
            }
        }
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
