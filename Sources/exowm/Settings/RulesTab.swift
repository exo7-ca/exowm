// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation
import SwiftUI

struct RulesTab: View {
    let model: SettingsModel
    @State private var expanded: Int?

    private var rules: [ConfigDocument.Rule] { model.document.rules }

    var body: some View {
        SettingsForm(model: model) {
            Section {
                ForEach(rules.indices, id: \.self) { index in
                    DisclosureGroup(isExpanded: Binding(
                        get: { expanded == index },
                        set: { expanded = $0 ? index : nil }
                    )) {
                        RuleEditor(model: model, index: index, expanded: $expanded)
                    } label: {
                        let rule = rules[safe: index] ?? ConfigDocument.Rule()
                        HStack {
                            Text(Self.title(of: rule))
                            Spacer()
                            Text(effects(of: rule)).foregroundStyle(.secondary)
                        }
                    }
                }
                .onMove { from, to in
                    model.update { $0.rules.move(fromOffsets: from, toOffset: to) }
                    expanded = nil
                }
            } footer: {
                HStack {
                    Button("Add rule") {
                        model.update { $0.rules.append(ConfigDocument.Rule()) }
                        expanded = rules.count - 1
                    }
                    Menu("Add rule for a window") {
                        ForEach(model.openApps) { app in
                            Menu(app.name) {
                                Button("All its windows") { add(ConfigDocument.Rule(bundleID: app.bundleID)) }
                                if !app.titles.isEmpty { Divider() }
                                ForEach(app.titles, id: \.self) { title in
                                    Button("Only “\(title)”") {
                                        add(ConfigDocument.Rule(bundleID: app.bundleID, title: "^" + NSRegularExpression.escapedPattern(for: title) + "$"))
                                    }
                                }
                            }
                        }
                    }
                    .fixedSize()
                    Spacer()
                }
                .padding(.top, 6)
            }
        }
        .onAppear { model.refreshOpenApps() }
    }

    private func add(_ rule: ConfigDocument.Rule) {
        model.update { $0.rules.append(rule) }
        expanded = rules.count - 1
    }

    /// What it matches: the app, or else the title or role it looks for.
    static func title(of rule: ConfigDocument.Rule) -> String {
        let name = rule.app ?? rule.bundleID
        let parts = [
            name,
            rule.title.map { "title \($0)" },
            name == nil ? [rule.role, rule.subrole].compactMap(\.self).joined(separator: " ").nonEmpty : nil,
        ].compactMap(\.self)
        return parts.isEmpty ? "New rule" : parts.joined(separator: " · ")
    }

    /// What it does: "Float", "Workspace 1 · LG", "67 %".
    private func effects(of rule: ConfigDocument.Rule) -> String {
        var effects: [String] = []
        if let float = rule.float { effects.append(float ? "Float" : "Tile") }
        if let workspace = rule.workspace {
            let display = Int(workspace).flatMap { model.displayName(ofWorkspace: $0 - 1) }
            effects.append("Workspace \(workspace)" + (display.map { " · \($0)" } ?? ""))
        }
        if let width = rule.width { effects.append(Format.percent(width)) }
        return effects.joined(separator: " · ")
    }
}

/// One rule's matching and effects, edited in place.
private struct RuleEditor: View {
    let model: SettingsModel
    let index: Int
    @Binding var expanded: Int?

    /// Still asked for while a deleted rule's editor goes away.
    private var rule: ConfigDocument.Rule { model.document.rules[safe: index] ?? ConfigDocument.Rule() }

    var body: some View {
        Group {
            RuleField(title: "App", prompt: "Any app", value: binding(\.app))
            RuleField(title: "Bundle ID", prompt: "Any bundle ID", value: binding(\.bundleID))
            RuleField(title: "Title matches", prompt: "Any title", value: binding(\.title), isValid: { (try? Regex($0)) != nil })
            RuleField(title: "Role", prompt: "Any role", value: binding(\.role))
            RuleField(title: "Subrole", prompt: "Any subrole", value: binding(\.subrole))
            LabeledContent("Tiling") {
                Picker("Tiling", selection: binding(\.float)) {
                    Text("Automatic").tag(Bool?.none)
                    Text("Float").tag(Bool?.some(true))
                    Text("Tile").tag(Bool?.some(false))
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            LabeledContent("Workspace") {
                Picker("Workspace", selection: binding(\.workspace)) {
                    Text("Any").tag(String?.none)
                    ForEach(1 ... Workspaces.count, id: \.self) { number in
                        Text("\(number)" + (model.displayName(ofWorkspace: number - 1).map { " · \($0)" } ?? "")).tag(String?.some("\(number)"))
                    }
                    if let workspace = rule.workspace, !(1 ... Workspaces.count).map(String.init).contains(workspace) {
                        Text(workspace).tag(String?.some(workspace))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            LabeledContent("Width") {
                Picker("Width", selection: binding(\.width)) {
                    Text("Default").tag(Double?.none)
                    ForEach(widths, id: \.self) { width in
                        Text(Format.percent(width)).tag(Double?.some(width))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            HStack {
                Button("Move up") { move(by: -1) }.disabled(index == 0)
                Button("Move down") { move(by: 1) }.disabled(index >= model.document.rules.count - 1)
                Spacer()
                Button("Delete rule", role: .destructive) {
                    expanded = nil
                    model.update { if $0.rules.indices.contains(index) { $0.rules.remove(at: index) } }
                }
            }
        }
    }

    /// The width presets, and the rule's width if it isn't one of them.
    private var widths: [Double] {
        let presets = model.document.widthPresets ?? LayoutSettings().widthPresets
        guard let width = rule.width, !presets.contains(width) else { return presets }
        return (presets + [width]).sorted()
    }

    private func binding<Value>(_ field: WritableKeyPath<ConfigDocument.Rule, Value>) -> Binding<Value> {
        Binding(
            get: { rule[keyPath: field] },
            set: { value in model.update { if $0.rules.indices.contains(index) { $0.rules[index][keyPath: field] = value } } }
        )
    }

    private func move(by step: Int) {
        guard model.document.rules.indices.contains(index), model.document.rules.indices.contains(index + step) else { return }
        model.update { $0.rules.swapAt(index, index + step) }
        expanded = index + step
    }
}

/// A text setting of a rule, saved when you press return or leave the field: rules re-apply to every
/// window, so not on each keystroke. Empty means it isn't set.
private struct RuleField: View {
    let title: String
    let prompt: String
    @Binding var value: String?
    var isValid: (String) -> Bool = { _ in true }
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                if !draft.isEmpty, !isValid(draft) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help("Not a valid regular expression")
                }
                TextField(title, text: $draft, prompt: Text(prompt))
                    .labelsHidden()
                    .frame(width: 240)
                    .focused($focused)
                    .onSubmit(commit)
            }
        }
        .onAppear { draft = value ?? "" }
        .onChange(of: value) { if !focused { draft = value ?? "" } }
        .onChange(of: focused) { if !focused { commit() } }
    }

    private func commit() {
        let text = draft.trimmingCharacters(in: .whitespaces)
        if text != (value ?? "") { value = text.isEmpty ? nil : text }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
