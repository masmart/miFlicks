import SwiftUI

struct RuleSettings: View {
    @Bindable var settings: AppSettings
    @State private var event = Rule.Event.load
    @State private var selection: UUID?
    @State private var editing: Rule?
    @State private var confirmRestore = false

    private var rules: [Rule] { settings.values.rules.filter { $0.event == event } }
    private var position: Int? { rules.firstIndex { $0.id == selection } }

    var body: some View {
        VStack(spacing: 14) {
            Picker("Event", selection: $event) {
                ForEach(Rule.Event.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 490)
            .onChange(of: event) { _, _ in selection = nil }
            VStack(spacing: 0) {
                Table(rules, selection: $selection) {
                    TableColumn("Active") { rule in
                        Toggle("Active", isOn: active(rule.id)).labelsHidden()
                    }
                    .width(46)
                    TableColumn("Description") { Text($0.name).lineLimit(1) }
                }
                .alternatingRowBackgrounds()
                .contextMenu(forSelectionType: UUID.self) { _ in EmptyView() } primaryAction: { edit($0.first) }
                ListBar(add: add, remove: remove, canRemove: position != nil) {
                    Menu {
                        Button("Duplicate") { duplicate() }.disabled(position == nil)
                        Button("Move Up") { move(-1) }.disabled((position ?? 0) == 0)
                        Button("Move Down") { move(1) }.disabled(position == nil || position == rules.count - 1)
                        Divider()
                        Button("Restore Default Rules…") { confirmRestore = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Rule actions")
                    Spacer()
                    Button("Edit") { edit(selection) }.buttonStyle(.bordered).controlSize(.small)
                        .disabled(position == nil)
                }
            }
            .modifier(ListFrame())
        }
        .padding(20)
        .frame(height: 400)
        .sheet(item: $editing) { rule in
            RuleEditor(rule: rule, settings: settings) { updated in
                if let index = settings.values.rules.firstIndex(where: { $0.id == updated.id }) {
                    settings.values.rules[index] = updated
                } else {
                    settings.values.rules.append(updated)
                }
                selection = updated.id
            }
        }
        .confirmationDialog("Restore the default rules?", isPresented: $confirmRestore) {
            Button("Restore", role: .destructive) {
                settings.values.rules = Rule.builtIn
                selection = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your own rules and changes will be removed.") }
    }

    private func active(_ id: UUID) -> Binding<Bool> {
        Binding(get: { settings.values.rules.first { $0.id == id }?.active ?? false }, set: { value in
            guard let index = settings.values.rules.firstIndex(where: { $0.id == id }) else { return }
            settings.values.rules[index].active = value
        })
    }

    private func add() {
        let kind = Rule.Action.Kind.available(for: event)[0]
        editing = Rule(event: event, conditions: [Rule.Condition()],
                       actions: [Rule.Action(kind: kind, value: kind.initialValue)])
    }

    private func edit(_ id: UUID?) { editing = rules.first { $0.id == id } }

    private func remove() {
        settings.values.rules.removeAll { $0.id == selection }
        selection = nil
    }

    private func duplicate() {
        guard let index = settings.values.rules.firstIndex(where: { $0.id == selection }) else { return }
        var copy = settings.values.rules[index]
        copy.id = UUID()
        copy.name += " Copy"
        settings.values.rules.insert(copy, at: index + 1)
        selection = copy.id
    }

    private func move(_ step: Int) {
        guard let position, rules.indices.contains(position + step) else { return }
        let all = settings.values.rules
        guard let from = all.firstIndex(where: { $0.id == rules[position].id }),
              let to = all.firstIndex(where: { $0.id == rules[position + step].id }) else { return }
        settings.values.rules.swapAt(from, to)
    }
}

struct RuleEditor: View {
    @State var rule: Rule
    let settings: AppSettings
    let save: (Rule) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabeledContent("Description:") { TextField("Description", text: $rule.name).labelsHidden() }
            HStack {
                Text("If")
                Picker("Match", selection: $rule.matchAll) {
                    Text("all").tag(true)
                    Text("any").tag(false)
                }
                .labelsHidden().fixedSize()
                Text(rule.conditions.isEmpty ? "conditions are met (none, so every video matches):" : "of these conditions are met:")
                Spacer()
                Button { rule.conditions.append(Rule.Condition()) } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add condition")
            }
            ScrollView {
                VStack(spacing: 8) { ForEach($rule.conditions) { $condition in row($condition) } }
            }
            .frame(height: 104)
            Divider()
            HStack {
                Text("Perform these actions:")
                Spacer()
                Button {
                    let kind = Rule.Action.Kind.available(for: rule.event)[0]
                    rule.actions.append(Rule.Action(kind: kind, value: kind.initialValue))
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add action")
            }
            ScrollView {
                VStack(spacing: 8) { ForEach($rule.actions) { $action in row($action) } }
            }
            .frame(height: 104)
            Text("Text can include " + RuleEngine.placeholders.joined(separator: " "))
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(rule)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(rule.name.nonempty == nil || rule.actions.isEmpty)
            }
        }
        .padding(20).frame(width: 580)
    }

    private func row(_ condition: Binding<Rule.Condition>) -> some View {
        HStack {
            Picker("Field", selection: condition.field) {
                ForEach(Rule.Condition.Field.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().frame(width: 165)
            Picker("Comparison", selection: condition.comparison) {
                ForEach(Rule.Condition.Comparison.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().frame(width: 145)
            TextField("Value", text: condition.value).labelsHidden()
            Button { rule.conditions.removeAll { $0.id == condition.wrappedValue.id } } label: { Image(systemName: "minus") }
                .accessibilityLabel("Remove condition")
        }
    }

    private func row(_ action: Binding<Rule.Action>) -> some View {
        HStack {
            Picker("Action", selection: Binding(get: { action.wrappedValue.kind }, set: { kind in
                action.wrappedValue = Rule.Action(id: action.wrappedValue.id, kind: kind, value: kind.initialValue)
            })) {
                ForEach(Rule.Action.Kind.available(for: rule.event)) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().frame(width: 225)
            value(action)
            Spacer(minLength: 0)
            Button { rule.actions.removeAll { $0.id == action.wrappedValue.id } } label: { Image(systemName: "minus") }
                .accessibilityLabel("Remove action")
        }
    }

    @ViewBuilder private func value(_ action: Binding<Rule.Action>) -> some View {
        switch action.wrappedValue.kind.input {
        case .none: EmptyView()
        case .text(let sample): TextField("Value", text: action.value, prompt: Text(sample)).labelsHidden()
        case .toggle: options(action, ["On", "Off"])
        case .choice(let values): options(action, values)
        case .preset:
            Picker("Preset", selection: action.value) {
                ForEach(VideoPreset.listed) { Text($0.rawValue).tag($0.rawValue) }
                ForEach(settings.customChoices) { Text($0.title).tag($0.id) }
            }
            .labelsHidden()
        }
    }

    private func options(_ action: Binding<Rule.Action>, _ values: [String]) -> some View {
        Picker("Value", selection: action.value) { ForEach(values, id: \.self) { Text($0).tag($0) } }
            .labelsHidden().fixedSize()
    }
}
