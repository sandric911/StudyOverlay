import SwiftUI
import ServiceManagement

private let accent = Color(red: 0.02, green: 0.47, blue: 0.60)

private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct SectionBox<Content: View>: View {
    private let title: String?
    private let content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Text(title).font(.headline) }
            VStack(alignment: .leading, spacing: 11) { content }
                .padding(.horizontal, 15).padding(.vertical, 13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.86),
                            in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.085), lineWidth: 1))
        }
    }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct MenuRow: View {
    var title: String
    var image: String
    var selected = false
    var warning = false
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: image).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? .white : accent).frame(width: 20)
                Text(title).font(.system(size: 13, weight: selected ? .medium : .regular))
                Spacer(minLength: 0)
                if warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
            .padding(.horizontal, 10).frame(height: 34)
            .foregroundStyle(selected ? Color.white : .primary)
            .background(selected ? accent : Color.primary.opacity(hovered ? 0.06 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SettingsView: View {
    @ObservedObject var model: StudyModel
    @State private var confirmRemoval = false
    @State private var confirmReset = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(model.pane.rawValue).font(.system(size: 22, weight: .bold))
                    Spacer()
                    if model.isLocal {
                        Button("Завершить тест") { model.isLocal = false }
                            .controlSize(.small)
                    }
                }.padding(.horizontal, 26).padding(.top, 27).padding(.bottom, 16)
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        switch model.pane {
                        case .connection: connection
                        case .quiz: quiz
                        case .overlay: appearance
                        case .shortcuts: keys
                        case .system: application
                        }
                    }.frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.horizontal, 26).padding(.vertical, 2).padding(.bottom, 16)
                }.id(model.pane).scrollBounceBehavior(.basedOnSize)
                Divider()
                HStack(spacing: 12) {
                    if let problem = model.mockIssue {
                        Text(problem).foregroundStyle(.red)
                    } else if model.isLocal {
                        Label("Локальный тест без OpenRouter", systemImage: "desktopcomputer")
                    } else if !model.shortcuts.isEmpty {
                        Button("Проверить сочетания") { model.pane = .shortcuts }.buttonStyle(.link)
                    } else {
                        Text("Запрос").foregroundStyle(.secondary)
                        Text(model.prefs.keys[.request]?.label ?? "").fontWeight(.medium)
                        Text("Настройки").foregroundStyle(.secondary).padding(.leading, 7)
                        Text(model.prefs.keys[.settings]?.label ?? "").fontWeight(.medium)
                    }
                    Spacer()
                    Button("Готово") { model.onClose() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }.font(.callout).padding(.horizontal, 26).frame(height: 54)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(accent)
        .frame(width: 746, height: 562)
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                Text("StudyOverlay").font(.system(size: 16, weight: .semibold))
            }.padding(.leading, 3).padding(.top, 42).padding(.bottom, 16)
            ForEach(Pane.allCases, id: \.self) { pane in
                MenuRow(title: pane.rawValue, image: pane.icon, selected: pane == model.pane,
                        warning: (pane == .shortcuts && !model.shortcuts.isEmpty) ||
                            (pane == .system && model.logFailed)) {
                    model.pane = pane
                }
            }
            Spacer()
            MenuRow(title: "Открыть тест", image: "rectangle.on.rectangle") { model.openSample() }
                .help("Открыть mock.html и включить локальные ответы до окончания теста или выхода из приложения.")
            MenuRow(title: "Выйти", image: "power") { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 11).padding(.bottom, 11)
        .frame(width: 194).background(SidebarMaterial())
    }

    @ViewBuilder private var connection: some View {
        SectionBox {
            HStack(spacing: 12) {
                Image(systemName: model.access ? "checkmark.circle.fill" : "macwindow.badge.plus")
                    .font(.system(size: 22)).foregroundStyle(model.access ? Color.green : accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Запись экрана").font(.headline)
                    Note(model.access ? "Доступ разрешён" : "Нужна для снимка окна браузера.")
                }
                Spacer()
                if model.access {
                    Button("Проверить") { model.checkPermission() }
                } else if model.requested {
                    Button("Открыть настройки") { model.openPrivacy() }
                } else {
                    Button("Разрешить…") { model.requestPermission() }
                }
            }
        }
        SectionBox("OpenRouter") {
            HStack {
                Text("API-ключ").frame(width: 74, alignment: .leading)
                SecureField(model.hasKey ? "Ключ сохранён в Связке ключей" : "sk-or-…", text: $model.draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { _ = model.saveKey() }
                if !model.draft.isEmpty {
                    Button("Сохранить") { _ = model.saveKey() }
                } else if model.hasKey {
                    Button { confirmRemoval = true } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Удалить ключ")
                } else {
                    Link("Получить", destination: URL(string: "https://openrouter.ai/keys")!)
                }
            }.confirmationDialog("Удалить API-ключ из Связки ключей?", isPresented: $confirmRemoval) {
                Button("Удалить", role: .destructive) { _ = model.saveKey(remove: true) }
                Button("Отмена", role: .cancel) {}
            }
            if let issue = model.keyIssue { Text(issue).font(.callout).foregroundStyle(.red) }
            HStack {
                Text("Модель").frame(width: 74, alignment: .leading)
                TextField("provider/model", text: Binding(get: { model.prefs.model }, set: model.setModel))
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                Menu {
                    ForEach([RouterConfig.defaultModel, "google/gemini-2.5-flash-lite",
                             "google/gemini-3.8-flash"], id: \.self) { slug in
                        Button(slug) { model.setModel(slug) }
                    }
                } label: { Image(systemName: "chevron.down") }
                    .menuIndicator(.hidden).fixedSize().help("Выбрать модель")
            }
            if model.prefs.model.trimmingCharacters(in: .whitespacesAndNewlines) == RouterConfig.unavailable {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("2.5 Flash недоступна с 01.12.2026.").font(.callout)
                    Spacer()
                    Button("Выбрать 3.1 Flash Lite") { model.setModel(RouterConfig.defaultModel) }
                        .controlSize(.small)
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Веб-поиск")
                    Note("Суффикс :online может увеличить стоимость запроса.")
                }
                Spacer()
                Toggle("Веб-поиск", isOn: $model.prefs.web).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }.disabled(model.testing)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Group {
                    Button("Проверить запрос") { model.test() }
                    Button("Проверить снимок…") { model.chooseTestImage() }
                }.disabled(model.testing || model.isLocal || (!model.hasKey && model.draft.isEmpty))
                if model.testing { ProgressView().controlSize(.small); Note("Ожидание ответа…") }
            }
            if let result = model.testResult {
                Text(result.message).font(.callout)
                    .foregroundStyle(result.code == "OK" ? Color.green : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Note("Для проверки в OpenRouter отправится учебная картинка или выбранный файл. При запросе из браузера модель получит снимок активного окна, включая видимые вкладки и адресную строку.")
        }
    }

    @ViewBuilder private var quiz: some View {
        SectionBox {
            HStack(alignment: .firstTextBaseline) {
                Text("Целевая доля правильных ответов").font(.headline)
                Spacer()
                Text("\(model.prefs.percent) %").monospacedDigit().font(.title2.weight(.semibold))
            }
            HStack {
                Slider(value: intBinding($model.prefs.percent), in: 0...100, step: 1)
                    .accessibilityLabel("Целевая доля правильных ответов")
                Stepper("Доля", value: $model.prefs.percent, in: 0...100).labelsHidden()
            }
            Divider()
            HStack {
                Text("Количество вопросов")
                Spacer()
                numberField($model.prefs.count, range: 1...1000)
            }
        }
        SectionBox("Расписание") {
            HStack(alignment: .center, spacing: 6) {
                Text("Без подмены").foregroundStyle(.secondary)
                Text("\(model.prefs.count - model.markCount)").monospacedDigit().bold()
                Spacer()
                Text("С подменой").foregroundStyle(.secondary)
                Text("\(model.markCount)").monospacedDigit().bold()
            }
            Note("Для подчёркнутых строк приложение изменит форму слова. Расписание распределяет пометки случайно. Итоговый балл зависит от ответов модели и проверки задания.")
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Следующий номер без заголовка")
                    Note("Если номер виден, он имеет приоритет.")
                }
                Spacer()
                Text("\(model.nextIndex)").monospacedDigit().font(.title3.bold())
            }
        }
        HStack(spacing: 14) {
            Button("Новый квиз…") { confirmReset = true }
                .confirmationDialog("Сбросить нумерацию и перемешать пометки?", isPresented: $confirmReset) {
                    Button("Начать новый квиз") { model.resetQuiz() }
                    Button("Отмена", role: .cancel) {}
                }
            Note("Изменение доли или количества вопросов тоже создаёт новое расписание.")
        }
    }

    @ViewBuilder private var appearance: some View {
        SectionBox {
            HStack {
                Text("Размер текста")
                Spacer()
                Slider(value: $model.prefs.size, in: 8...42, step: 1).frame(width: 175)
                    .accessibilityLabel("Размер текста")
                Text("\(Int(model.prefs.size)) pt").monospacedDigit().frame(width: 45, alignment: .trailing)
                Stepper("Размер", value: $model.prefs.size, in: 8...42).labelsHidden()
            }
            Divider()
            HStack {
                Text("Цвет")
                Spacer()
                Text(model.prefs.hex.uppercased()).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                ColorPicker("Цвет", selection: color, supportsOpacity: false).labelsHidden()
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("1 → tengo")
                    Text("2 → estás").underline()
                }.font(.system(size: model.prefs.size)).foregroundStyle(color.wrappedValue)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Spacer()
                Button("Показать на экране") { model.preview() }.buttonStyle(.borderedProminent).tint(accent)
            }.padding(12).frame(minHeight: 65).background(Color.white, in: RoundedRectangle(cornerRadius: 7))
        }
        SectionBox {
            HStack {
                Text("Угол экрана")
                Spacer()
                Picker("Угол", selection: $model.prefs.corner) {
                    Text("Слева внизу").tag("bottomLeft")
                    Text("Справа внизу").tag("bottomRight")
                    Text("Слева вверху").tag("topLeft")
                    Text("Справа вверху").tag("topRight")
                }.labelsHidden().fixedSize()
            }
            HStack {
                Text("Отступы, pt")
                Spacer()
                Text("X").foregroundStyle(.secondary)
                numberField($model.prefs.insetX, range: 0...1500)
                Text("Y").foregroundStyle(.secondary).padding(.leading, 9)
                numberField($model.prefs.insetY, range: 0...1200)
            }
            Divider()
            HStack {
                Toggle("Автоскрытие", isOn: $model.prefs.autoHide)
                Spacer()
                Group {
                    Text("Через")
                    numberField($model.prefs.seconds, range: 1...600)
                    Text("сек.")
                }.disabled(!model.prefs.autoHide)
            }
        }
        Button("Вернуть исходный вид") {
            var prefs = model.prefs
            let original = Preferences()
            prefs.size = original.size
            prefs.hex = original.hex
            prefs.corner = original.corner
            prefs.insetX = original.insetX
            prefs.insetY = original.insetY
            model.prefs = prefs
        }
    }

    @ViewBuilder private var keys: some View {
        SectionBox {
            ForEach(HotAction.allCases, id: \.self) { action in
                if action != .request { Divider() }
                HStack {
                    Text(action == .request ? "Запросить или обновить" :
                            (action == .toggle ? "Скрыть или вернуть подсказку" : "Открыть настройки"))
                    Spacer()
                    ShortcutRecorder(shortcut: Binding(get: { model.prefs.keys[action] ?? .standard(action) },
                                                       set: { model.prefs.keys[action] = $0 }),
                                     onRecording: model.recordingChanged)
                        .frame(width: 142)
                }
                if let error = model.shortcuts[action] { Text(error).font(.callout).foregroundStyle(.red) }
            }
        }
        Note("Нажмите на сочетание и введите новое. Esc отменяет запись. На некоторых клавиатурах для F6 нужно удерживать Fn.")
        SectionBox("Управление наведением") {
            HStack(alignment: .top, spacing: 13) {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                    Circle().trim(from: 0, to: 0.70).stroke(accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Circle().fill(Color(white: 0.93)).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.gray.opacity(0.45), lineWidth: 0.75))
                }.frame(width: 17, height: 17).padding(.top, 1).accessibilityHidden(true)
                Note("Задержите курсор на точке на 1 секунду. Кольцо заполнится и появится подсказка. Чтобы перелистнуть длинный ответ, скрыть последний экран или отменить запрос, отведите курсор и наведите снова. Клики проходят на страницу.")
            }
        }
        Button("Восстановить сочетания") { model.prefs.keys = Preferences().keys; model.registerShortcuts() }
    }

    @ViewBuilder private var application: some View {
        SectionBox {
            HStack {
                Text("Запускать при входе в macOS")
                Spacer()
                Toggle("Автозапуск", isOn: Binding(get: { model.login }, set: model.changeLogin))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if let message = model.loginHelp {
                Note(message)
                Button("Объекты входа") { SMAppService.openSystemSettingsLoginItems() }
            }
            Divider()
            HStack {
                Text("Запись экрана")
                Spacer()
                Button("Настройки macOS") { model.openPrivacy() }
            }
        }
        SectionBox("Журнал") {
            Note("Запросы, ответы модели и пометки хранятся открытым текстом в ~/Documents/StudyOverlay/log.jsonl. Ключ и изображения в журнал не записываются.")
            if model.logFailed { Text("Проверьте доступ к папке «Документы».").foregroundStyle(.red) }
            if let lastError = model.lastError { Text("Последняя ошибка — \(lastError)").font(.callout) }
            Button("Показать в Finder") { model.openLog() }
        }
        SectionBox("Локальный тест") {
            Note("Откройте mock.html и запросите подсказку. Приложение прочитает номер с экрана и покажет ответ из учебного набора. Завершите тест в настройках перед возвратом к своему квизу.")
            Button(model.isLocal ? "Завершить тест" : "Открыть тест") {
                if model.isLocal { model.isLocal = false } else { model.openSample() }
            }
        }
    }

    private var color: Binding<Color> {
        Binding(get: {
            let code = UInt32(model.prefs.hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xc4c4c4
            return Color(.sRGB, red: Double(code >> 16) / 255, green: Double((code >> 8) & 255) / 255,
                         blue: Double(code & 255) / 255)
        }, set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            func value(_ component: CGFloat) -> Int { min(255, max(0, Int((component * 255).rounded()))) }
            model.prefs.hex = String(format: "#%02x%02x%02x", value(c.redComponent), value(c.greenComponent), value(c.blueComponent))
        })
    }

    private func intBinding(_ value: Binding<Int>) -> Binding<Double> {
        Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) })
    }

    private func numberField<V: BinaryInteger>(_ value: Binding<V>, range: ClosedRange<V>) -> some View {
        let proxy = Binding<Int>(get: { Int(value.wrappedValue) },
                                 set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, V($0))) })
        return HStack(spacing: 4) {
            TextField("", value: proxy, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing).frame(width: 55)
            Stepper("", value: proxy, in: Int(range.lowerBound)...Int(range.upperBound)).labelsHidden()
        }
    }

    private func numberField(_ value: Binding<Double>, range: ClosedRange<Int>) -> some View {
        numberField(Binding(get: { Int(value.wrappedValue) }, set: { value.wrappedValue = Double($0) }), range: range)
    }
}
