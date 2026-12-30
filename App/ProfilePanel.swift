import SwiftUI

struct ProfileMenu: View {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner
    @State private var draft: ScanProfile?
    @State private var buttons = false

    private func copy(_ source: ScanProfile, new: Bool = false) {
        var item = source
        item.id = UUID().uuidString
        item.name = new ? "" : String(source.name.prefix(27)) + " · копия"
        draft = item
    }

    private func choices(_ list: [ScanProfile]) -> some View {
        ForEach(list) { item in
            Button { model.useProfile(item, supported: scanner.dpi) } label: {
                Label("\(item.name) · \(item.dpi) dpi · \(item.output.rawValue)",
                      systemImage: model.profile?.id == item.id ? "checkmark" : "doc")
            }
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Menu {
                Button("Вручную · экспорт PNG") { model.profiles.selected = nil }
                Section("Встроенные") { choices(ScanProfile.builtins) }
                if !model.profiles.custom.isEmpty {
                    Section("Мои профили") { choices(model.profiles.custom) }
                    Menu("Править мои профили") {
                        ForEach(model.profiles.custom) { item in
                            Button(item.name) { draft = item }
                        }
                    }
                }
                Divider()
                Button("Создать из текущих настроек…") { copy(model.settingsProfile, new: true) }
                if let profile = model.profile {
                    Button("Дублировать…") { copy(profile) }
                    if model.profiles.custom.contains(profile), profile != model.settingsProfile {
                        Button("Обновить из текущих настроек…") { draft = model.settingsProfile }
                    }
                }
                Button("Назначить кнопки Epson…") { buttons = true }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(Graphite.cyan)
                    Text(model.profile?.name ?? "Профиль · вручную").lineLimit(1).truncationMode(.tail)
                    if let profile = model.profile, profile != model.settingsProfile {
                        Circle().fill(accent).frame(width: 6, height: 6)
                    }
                    Spacer(minLength: 0)
                }
            }.menuStyle(.borderlessButton).menuIndicator(.visible)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(model.profile == nil ? .white : accent)
            .help("Выбрать профиль. Жёлтая точка означает, что настройки изменены.")
            Divider().frame(height: 15)
            Button {
                if let profile = model.profile, model.profiles.custom.contains(profile) {
                    draft = model.settingsProfile
                } else { copy(model.settingsProfile, new: model.profile == nil) }
            } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 20, height: 24)
            }.buttonStyle(.plain).foregroundStyle(Graphite.label)
                .help("Изменить настройки или создать копию встроенного профиля")
        }.padding(.horizontal, 9).frame(height: 33)
        .background(Graphite.canvas, in: RoundedRectangle(cornerRadius: 7))
        .sheet(item: $draft) { item in
            ProfileEditor(model: model, scanner: scanner, item: item)
        }
        .sheet(isPresented: $buttons) { ButtonProfiles(model: model) }
    }
}

private struct ProfileEditor: View {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner
    @State var item: ScanProfile
    @Environment(\.dismiss) private var dismiss
    @State private var deleting = false
    @State private var message = ""

    var existing: Bool { model.profiles.custom.contains { $0.id == item.id } }

    private func save() {
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try item.validate()
            guard scanner.dpi.contains(item.dpi) else { throw Failure("Выбери доступное разрешение.") }
            var library = model.profiles
            try library.store(item)
            model.profiles = library
            if model.useProfile(item, supported: scanner.dpi) { dismiss() }
        } catch { message = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(existing ? "Изменить профиль" : "Новый профиль", systemImage: "slider.horizontal.3")
                .font(.headline).foregroundStyle(accent)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                GridRow {
                    Text("Название")
                    TextField("Например, Лекции", text: $item.name)
                }
                GridRow {
                    Text("Область")
                    Picker("Область", selection: $item.paper) {
                        ForEach(Paper.allCases.filter { $0 != .custom }, id: \.self) { Text($0.rawValue).tag($0) }
                        if item.paper == .custom { Text("Выбери размер").tag(Paper.custom).disabled(true) }
                    }.labelsHidden()
                }
                GridRow {
                    Text("Разрешение")
                    Picker("Разрешение", selection: $item.dpi) {
                        ForEach(scanner.dpi, id: \.self) { Text("\($0) dpi").tag($0) }
                        if !scanner.dpi.contains(item.dpi) {
                            Text("\(item.dpi) dpi · недоступно").tag(item.dpi).disabled(true)
                        }
                    }.labelsHidden()
                }
                GridRow {
                    Text("Обработка")
                    Picker("Обработка", selection: Binding<Filter?>(
                        get: { item.chain.isEmpty ? item.filter : nil },
                        set: { choice in
                            if let choice { item.filter = choice; item.chain = [] }
                            else { item.chain = model.chain }
                        }
                    )) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                        Divider()
                        let steps = item.chain.isEmpty ? model.chain : item.chain
                        Text(steps.map(\.shortName).joined(separator: " → ")).tag(nil as Filter?)
                    }.labelsHidden()
                }
                if item.chain.isEmpty ? item.filter == .binary : item.chain.contains(.binary) {
                    GridRow {
                        Text("Порог")
                        Stepper("\(item.threshold)", value: $item.threshold, in: 0...255)
                    }
                }
                GridRow {
                    Text("Процессы FASM")
                    Stepper("\(item.jobs)", value: $item.jobs, in: 1...8)
                }
                GridRow {
                    Text("Экспорт")
                    Picker("Экспорт", selection: $item.output) {
                        ForEach(ProfileOutput.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
            }.padding(16).graphitePanel()
            VStack(alignment: .leading, spacing: 7) {
                Text("Имя при экспорте").fontWeight(.medium)
                TextField("{profile}-{date}-{n}", text: $item.pattern)
                    .font(.system(.body, design: .monospaced))
                Text("{profile} — название  ·  {date} — дата  ·  {n} — номер").foregroundStyle(Graphite.label)
                Text(item.stem(number: 1, date: Date()) + "." + item.output.suffix)
                    .foregroundStyle(Graphite.cyan).lineLimit(1).truncationMode(.middle)
            }.font(.callout).padding(16).frame(maxWidth: .infinity, alignment: .leading).graphitePanel()
            if !message.isEmpty { Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if existing {
                    Button("Удалить") { deleting = true }.foregroundStyle(.red)
                }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить и выбрать", action: save).buttonStyle(PanelButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(scanner.active || scanner.switching || model.task != nil || model.batchActive)
            }.buttonStyle(PanelButton())
        }.padding(18).frame(width: 456).background(Graphite.base).tint(accent).preferredColorScheme(.dark)
        .alert("Удалить профиль и его назначения?", isPresented: $deleting) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) { model.profiles.remove(item.id); dismiss() }
        }
    }
}

private struct ButtonProfiles: View {
    @ObservedObject var model: Workspace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Кнопки Epson", systemImage: "scanner").font(.headline).foregroundStyle(accent)
            Text("При назначении профиль заменяет обычное действие кнопки. Перед сканированием появится запрос. Включи «Кнопки Epson» в боковой панели.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Graphite.label)
            Form {
                ForEach(EpsonButton.allCases) { key in
                    Picker(key.rawValue, selection: Binding(
                        get: { model.profiles.bound(to: key)?.id ?? "" },
                        set: { model.profiles.bind(key, to: $0) }
                    )) {
                        Text("Обычное действие").tag("")
                        ForEach(model.profiles.all) { Text($0.name).tag($0.id) }
                    }
                }
            }.padding(16).graphitePanel()
            HStack {
                Spacer()
                Button("Готово") { dismiss() }.buttonStyle(PanelButton(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 410).background(Graphite.base).tint(accent).preferredColorScheme(.dark)
    }
}
