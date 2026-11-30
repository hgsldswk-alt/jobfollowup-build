import SwiftUI

struct AdvancedRemindersView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var time = Date()
    @State private var early = true
    @State private var repeats = true
    @State private var paywall = false
    @State private var issue: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                DatePicker(L.t("settings.time"), selection: $time, displayedComponents: .hourAndMinute).testID("settings.time")
                if model.hasPro {
                    Toggle(L.t("settings.early"), isOn: $early)
                    Toggle(L.t("settings.repeat"), isOn: $repeats)
                } else {
                    Text(L.t("settings.extraPreview")).foregroundStyle(.secondary)
                }
                if let issue { Text(issue).foregroundStyle(Paper.amberText) }
                if !model.hasPro && model.state?.settings.reminders != true {
                    Button(L.t("settings.enable")) { model.setReminders(true) }
                    if model.remindersDenied { Text(L.t("settings.denied")).foregroundStyle(.secondary) }
                }
                Button(L.t("action.save")) { save() }
                    .disabled(saving || (!model.hasPro && model.state?.settings.reminders != true))
                    .testID("reminders.save")
            }
            .navigationTitle(L.t("pay.reminders")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L.t("action.close")) { dismiss() } } }
            .onAppear {
                guard let settings = model.state?.settings else { return }
                time = Calendar.current.date(bySettingHour: settings.reminderHour, minute: settings.reminderMinute,
                                             second: 0, of: Date()) ?? Date()
                early = settings.earlyReminder == true
                repeats = settings.repeatReminders != false
            }
        }
        .sheet(isPresented: $paywall) { PaywallView(store: model.purchases) }
        .interactiveDismissDisabled(saving)
    }

    private func save() {
        saving = true
        issue = nil
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        let hour = parts.hour ?? 9
        let minute = parts.minute ?? 0
        let early = early
        let repeats = repeats
        Task {
            defer { saving = false }
            do {
                let saved = try await model.mutate { state in
                    let now = Date()
                    if state.entitlement.hasPro(at: now) {
                        state.settings.reminderHour = hour
                        state.settings.reminderMinute = minute
                        state.settings.earlyReminder = early
                        state.settings.repeatReminders = repeats
                    } else {
                        guard state.settings.reminders else { return false }
                        let next = state.jobs.compactMap { $0.due }
                            .compactMap { $0.adding(-1, calendar: calendar).date(in: calendar) }
                            .compactMap { calendar.date(bySettingHour: hour, minute: minute, second: 0, of: $0) }
                            .filter { $0 > now }
                            .min()
                        guard let next else { return false }
                        try state.usePreview(.advancedReminders, at: now)
                        state.settings.previewReminderAt = next
                    }
                    return true
                }
                if saved { dismiss() } else { issue = L.t("settings.noUpcoming") }
            } catch JobError.requiresPro { paywall = true }
            catch { issue = message(for: error) }
        }
    }
}

struct ThemePicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var temporary: AccentTheme?
    @State private var paywall = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let temporary {
                        Label(L.t("theme.sample"), systemImage: "tray.full.fill")
                            .font(.title2.bold()).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(24)
                            .background(temporary.color, in: RoundedRectangle(cornerRadius: 18))
                            .testID("theme.sample")
                    }
                    ForEach(AccentTheme.allCases) { theme in
                        Button { choose(theme) } label: {
                            Label(theme.title, systemImage: "circle.fill").foregroundStyle(theme.color)
                                .frame(maxWidth: .infinity, alignment: .leading).paperCard()
                        }
                        .buttonStyle(.plain)
                        .testID("theme." + theme.rawValue)
                        .disabled(saving || (!model.hasPro && theme == .olive))
                    }
                }.padding(16)
            }
            .background(Paper.background)
            .navigationTitle(L.t("theme.title")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L.t("action.close")) { dismiss() } } }
        }
        .sheet(isPresented: $paywall) { PaywallView(store: model.purchases) }
        .onDisappear { model.previewTheme = nil }
    }

    private func choose(_ theme: AccentTheme) {
        saving = true
        Task {
            defer { saving = false }
            do {
                let applied = try await model.mutate { state in
                    try state.usePreview(.theme)
                    guard state.entitlement.hasPro(at: Date()) else { return false }
                    state.settings.theme = theme
                    return true
                }
                if applied { dismiss() }
                else { temporary = theme; model.previewTheme = theme }
            } catch JobError.requiresPro { paywall = true }
            catch { model.error = message(for: error) }
        }
    }
}

struct WorkspaceManager: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var paywall = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L.t("workspace.name"), text: $name).testID("workspace.name")
                    Button(L.t("workspace.add")) { add() }
                        .disabled(name.trimmed.isEmpty || saving)
                        .testID("workspace.add")
                }
                Section {
                    Text(L.t("workspace.default"))
                    ForEach(model.state?.workspaces ?? []) { item in Text(item.name) }
                } footer: { Text(L.t("workspace.help")) }
            }
            .navigationTitle(L.t("workspace.title")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L.t("action.close")) { dismiss() } } }
        }
        .sheet(isPresented: $paywall) { PaywallView(store: model.purchases) }
    }

    private func add() {
        let value = String(name.trimmed.prefix(60))
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.mutate(effects: false) { state in
                    guard state.entitlement.hasPro(at: Date()) else { throw JobError.requiresPro }
                    var items = state.workspaces ?? []
                    if !items.contains(where: { $0.name.caseInsensitiveCompare(value) == .orderedSame }) {
                        items.append(JobWorkspace(name: value))
                    }
                    state.workspaces = items
                }
                name = ""
            } catch JobError.requiresPro { paywall = true }
            catch { model.error = message(for: error) }
        }
    }
}

struct WidgetGuide: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var offer: PremiumOffer?
    @State private var paywall = false
    @State private var homeOpen = false
    @State private var lockOpen = false
    @State private var saving = false
    @State private var handledJump = false
    var autoFeature: PremiumFeature?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(L.t("widget.home")).font(.title2.bold())
                    Text(L.t("widget.homeHelp")).paperCard()
                    TextAction(title: L.t("widget.moreHome"), id: "widget.moreHome") {
                        open(.homeWidgets) { homeOpen = true }
                    }.disabled(saving)
                    if homeOpen {
                        if model.hasPro {
                            Toggle(L.t("widget.names"), isOn: Binding(
                                get: { model.state?.settings.widgetNames ?? true },
                                set: { visible in model.perform { $0.settings.widgetNames = visible } }
                            )).testID("settings.widgetNames").paperCard()
                        } else { sample(.homeWidgets) }
                    }
                    Text(L.t("widget.lock")).font(.title2.bold())
                    TextAction(title: L.t("widget.lockHelpButton"), id: "widget.lockAccess") {
                        open(.lockWidgets) { lockOpen = true }
                    }.disabled(saving)
                    if lockOpen {
                        Text(L.t("widget.lockHelp")).paperCard()
                        if !model.hasPro { sample(.lockWidgets) }
                    }
                }.padding(16).accessibilityElement(children: .contain).testID("widget.guide")
            }
            .background(Paper.background).navigationTitle(L.t("widget.title")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                TextAction(title: L.t("action.close"), id: "widget.close") { dismiss() }
            } }
        }
        .premiumAccess($offer, paywall: $paywall)
        .task {
            guard !handledJump, let autoFeature else { return }
            handledJump = true
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, offer == nil, !homeOpen, !lockOpen else { return }
            if autoFeature == .homeWidgets { open(.homeWidgets) { homeOpen = true } }
            else { open(.lockWidgets) { lockOpen = true } }
        }
    }

    private func sample(_ feature: PremiumFeature) -> some View {
        let count = model.state?.widgetSamples?[feature.rawValue]?.count ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            Label(L.f("home.dueCount", count), systemImage: "clock").font(.headline)
            Text(L.t("widget.sampleHelp")).font(.footnote).foregroundStyle(Paper.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).paperCard()
    }

    private func open(_ feature: PremiumFeature, show: @escaping () -> Void) {
        model.requestPremium(feature, offer: $offer, paywall: $paywall, consumeOnConfirm: false) {
            if model.hasPro { show(); return }
            saving = true
            Task {
                defer { saving = false }
                do {
                    try await model.mutate { state in
                        try state.usePreview(feature)
                        var samples = state.widgetSamples ?? [:]
                        samples[feature.rawValue] = WidgetSample(count: state.due(on: Day(Date())).count)
                        state.widgetSamples = samples
                    }
                    show()
                } catch JobError.requiresPro { paywall = true }
                catch { model.error = message(for: error) }
            }
        }
    }
}
