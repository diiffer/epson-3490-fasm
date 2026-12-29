import SwiftUI

struct GuideCommands: Commands {
    @Environment(\.openWindow) private var open

    var body: some Commands {
        CommandGroup(replacing:.appInfo) {
            Button("О Scanline и обновлениях") { open(id:"about") }
        }
        CommandGroup(replacing:.help) {
            Button("Справка Scanline") { open(id:"guide") }.keyboardShortcut("?")
        }
    }
}

struct AboutScanline: View {
    let offline: Bool
    @State private var checking = false
    @State private var message = ""
    private let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"
    private let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"

    var body: some View {
        VStack(spacing:8) {
            HStack(spacing:12) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:74,height:74)
                VStack(alignment:.leading,spacing:4) {
                    Text("Scanline").font(.title2.bold())
                    Text("Версия \(version)  ·  Сборка \(build)").foregroundStyle(accent)
                    Text("Epson Perfection 3490 Photo").foregroundStyle(Graphite.label)
                }
                Spacer()
            }.padding(12).graphitePanel()
            VStack(alignment:.leading,spacing:12) {
                Text("Обновления").font(.headline)
                if offline {
                    Text("Проверка отключена в автономном и приватном режимах.")
                } else {
                    Text("По кнопке Scanline запросит номер выпуска на GitHub. Установка выполняется вручную.")
                    HStack {
                        Button(checking ? "Проверяю…" : "Проверить обновления") { checking = true }
                            .disabled(checking)
                        Spacer()
                        Link("Все выпуски ↗",destination:ReleaseVersion.releases).foregroundStyle(Graphite.cyan)
                    }
                    if !message.isEmpty { Text(message).foregroundStyle(accent) }
                }
            }.buttonStyle(PanelButton()).padding(16).frame(maxWidth:.infinity,alignment:.leading).graphitePanel()
        }.fixedSize(horizontal:false,vertical:true)
            .padding(10).frame(width:410).background(Graphite.base).preferredColorScheme(.dark)
            .task(id:checking) {
                guard checking, !offline else { return }
                defer { checking = false }
                do {
                    guard let current = ReleaseVersion(version) else { throw URLError(.cannotParseResponse) }
                    message = try await current.check()
                } catch { message = "Не удалось проверить версию. Попробуй позже." }
            }
    }
}

struct Guide: View {
    private let topics = [
        ("Сканер","scanner","Проверь, что Epson виден в «Захвате изображений». Закрой другие сеансы сканирования. Выбери профиль, запусти обзор, выдели область и нажми «Сканировать». Исходный TIFF останется в папке из настроек."),
        ("Обработка","slider.horizontal.3","Открой снимок или перетащи его на полотно. Выбери фильтр и нажми Enter. Для автономной работы выбери обработку на Mac. Для FASM нужен Docker Desktop с локальным образом epson-fasm."),
        ("Фото и книги","book","Для фото оставь зазор между отпечатками и проверь рамки перед экспортом. Для разворота нажми «Книга», уточни линию сгиба и порядок страниц."),
        ("PDF и поиск","doc.text","Добавляй листы кнопкой «В PDF». Во вкладке PDF переставляй страницы, используй ⌘F для редактора. Для поиска по скану распознай текст. Удаление области создаёт растровую копию без текстового слоя. Проверь результат и храни исходник отдельно."),
        ("Проекты","folder","⌥⌘S сохраняет проект, ⇧⌘O открывает его в пустом окне. Папка .scanline содержит незашифрованные копии документов. После открытия проверь папку назначения и продолжи очередь."),
        ("Клавиши","command","⌃⌘K открывает палитру. ⌃⌘U показывает координаты и цвет под указателем. Измени сочетания в настройках. Двойной щелчок по разделителю сбрасывает размер панели.")
    ]
    @State private var search = ""
    var body: some View {
        let items = topics.filter { search.isEmpty || ($0.0+" "+$0.2).localizedCaseInsensitiveContains(search) }
        VStack(spacing:8) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(Graphite.cyan)
                TextField("Найти в справке",text:$search).textFieldStyle(.plain)
            }.padding(12).graphitePanel()
            ScrollView {
                VStack(spacing:6) {
                    if items.isEmpty { Text("Совпадений нет").padding() }
                    ForEach(items,id:\.0) { title,icon,body in
                        VStack(alignment:.leading,spacing:7) {
                            Label(title,systemImage:icon).foregroundStyle(accent).font(.headline)
                            Text(body).fixedSize(horizontal:false,vertical:true).lineSpacing(2).textSelection(.enabled)
                        }.padding(15).frame(maxWidth:.infinity,alignment:.leading).graphitePanel()
                    }
                }
            }
        }.padding(10).frame(minWidth:450,minHeight:380).background(Graphite.base).preferredColorScheme(.dark)
    }
}
