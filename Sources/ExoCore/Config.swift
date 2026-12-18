// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation
import TOML

/// What config.toml sets (DESIGN.md §6.8).
public struct Config: Equatable, Sendable {
    public var layout = LayoutSettings()
    public var animation = AnimationSettings()
    public var border = BorderSettings()
    public var keyBindings: [KeyBinding: Command]
    public var rules: [WindowRule] = []
    /// How many workspaces the keys and menu offer, from 1.
    public var workspaceCount = Workspaces.count
    /// Labels shown instead of workspace numbers, by zero-based index.
    public var workspaceLabels: [Int: String] = [:]
    /// The modifier of every default key: ⌥, or ⌃⌥ (DESIGN.md §4).
    public var keyModifier = KeyModifier.option
    /// Sending a window to another workspace (⌥⇧N) takes you there with it (DESIGN.md §3.10).
    public var followSentWindows = true
    /// A release build looks for a new release once a day (DESIGN.md §6.12).
    public var checkForUpdates = true

    public init() {
        var ignored: [String] = []
        keyBindings = CommandCatalog.bindings(overrides: [:], warnings: &ignored)
    }

    /// A file that isn't valid TOML, or has a value of the wrong type, throws: exowm then keeps its
    /// last good config. Anything else it can't use is skipped with a warning, and the rest applies.
    public static func parse(_ text: String) throws(ConfigError) -> (config: Config, warnings: [String]) {
        let file: ConfigFile
        do {
            file = try TOMLDecoder().decode(ConfigFile.self, from: text)
        } catch {
            throw ConfigError(error)
        }

        var warnings = file.unknownKeys.map { "unknown setting \"\($0)\"" }
        var config = Config()
        if let layout = file.layout {
            config.layout = layout.settings(warnings: &warnings)
        }
        var overrides = file.keys?.bindings ?? [:]
        if let modifier = overrides.removeValue(forKey: "modifier") {
            if let parsed = KeyModifier(rawValue: modifier) {
                config.keyModifier = parsed
            } else {
                warnings.append("keys.modifier must be \"opt\" or \"ctrl+opt\"")
            }
        }
        config.keyBindings = CommandCatalog.bindings(overrides: overrides, modifier: config.keyModifier, warnings: &warnings)
        config.rules = (file.rules ?? []).enumerated().compactMap { index, rule in
            rule.rule(number: index + 1, warnings: &warnings)
        }
        if let workspaces = file.workspaces {
            workspaces.apply(to: &config, warnings: &warnings)
        }
        if let animation = file.animation {
            animation.apply(to: &config.animation, warnings: &warnings)
        }
        if let border = file.border {
            border.apply(to: &config.border, warnings: &warnings)
        }
        if let check = file.updates?.check {
            config.checkForUpdates = check
        }
        return (config, warnings)
    }
}

extension ConfigDocument {
    /// config.toml as written. A file that isn't valid TOML, or has a value of the wrong type, throws;
    /// values exowm can't use are kept, and unknown settings dropped.
    public static func parse(_ text: String) throws(ConfigError) -> ConfigDocument {
        let file: ConfigFile
        do {
            file = try TOMLDecoder().decode(ConfigFile.self, from: text)
        } catch {
            throw ConfigError(error)
        }
        var document = ConfigDocument()
        if let layout = file.layout {
            document.gap = layout.gap
            document.outerGap = layout.outerGap
            document.widthPresets = layout.widthPresets
            document.defaultWidth = layout.defaultWidth
            document.maxWindowsPerColumn = layout.maxWindowsPerColumn
            document.reveal = layout.reveal
            document.wrapFocus = layout.wrapFocus
            document.circular = layout.circular
            document.comfortableWidth = layout.comfortableWidth
            document.singleWindow = layout.singleWindow
            document.presentationWidth = layout.presentationWidth
        }
        if let animation = file.animation {
            document.animationEnabled = animation.enabled
            document.stiffness = animation.stiffness
            document.dampingRatio = animation.dampingRatio
        }
        if let border = file.border {
            document.borderEnabled = border.enabled
            document.borderWidth = border.width
            document.borderColor = border.color
        }
        document.workspaceCount = file.workspaces?.count
        document.followSentWindows = file.workspaces?.follow
        document.checkForUpdates = file.updates?.check
        document.workspaceLabels = file.workspaces?.labels ?? [:]
        document.keys = file.keys?.bindings ?? [:]
        document.keyModifier = document.keys.removeValue(forKey: "modifier")
        document.rules = (file.rules ?? []).map { section in
            let rule = section.rule
            return Rule(
                bundleID: rule.bundleID, app: rule.appName, title: rule.titlePattern, role: rule.role, subrole: rule.subrole,
                float: rule.float, width: rule.width, workspace: section.workspace
            )
        }
        return document
    }
}

public struct ConfigError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public var line: Int?

    public init(message: String, line: Int? = nil) {
        self.message = message
        self.line = line
    }

    init(_ error: any Error) {
        switch error {
        case let TOMLDecodingError.invalidSyntax(line, _, message):
            self.init(message: message, line: line)
        case let DecodingError.typeMismatch(type, context):
            self.init(message: "\(Self.path(context.codingPath)): expected \(Self.describe(type))")
        case let DecodingError.valueNotFound(type, context):
            self.init(message: "\(Self.path(context.codingPath)): expected \(Self.describe(type))")
        case let DecodingError.dataCorrupted(context):
            self.init(message: "\(Self.path(context.codingPath)): \(context.debugDescription)")
        default:
            self.init(message: String(describing: error))
        }
    }

    public var description: String {
        line.map { "line \($0): \(message)" } ?? message
    }

    private static func path(_ codingPath: [any CodingKey]) -> String {
        codingPath.map { $0.intValue.map { "[\($0 + 1)]" } ?? ".\($0.stringValue)" }.joined().drop { $0 == "." }.description
    }

    private static func describe(_ type: Any.Type) -> String {
        switch type {
        case is Double.Type, is Int.Type: "a number"
        case is Bool.Type: "true or false"
        case is String.Type: "a string in quotes"
        default: "a \(type)"
        }
    }
}

// MARK: - The file as TOML

/// A coding key for whatever the file contains, so unknown keys can be reported instead of silently ignored.
private struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue _: Int) { nil }
}

extension KeyedDecodingContainer<AnyKey> {
    fileprivate func unknownKeys(known: Set<String>, prefix: String) -> [String] {
        allKeys.map(\.stringValue).filter { !known.contains($0) }.sorted().map { prefix + $0 }
    }

    fileprivate func value<T: Decodable>(_ key: String) throws -> T? {
        try decodeIfPresent(T.self, forKey: AnyKey(key))
    }
}

private struct ConfigFile: Decodable {
    static let known: Set = ["layout", "keys", "rules", "animation", "border", "workspaces", "updates"]

    var layout: LayoutSection?
    var keys: KeysSection?
    var rules: [RuleSection]?
    var workspaces: WorkspacesSection?
    var animation: AnimationSection?
    var border: BorderSection?
    var updates: UpdatesSection?
    var unknownKeys: [String]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        layout = try container.value("layout")
        keys = try container.value("keys")
        rules = try container.value("rules")
        workspaces = try container.value("workspaces")
        animation = try container.value("animation")
        border = try container.value("border")
        updates = try container.value("updates")
        unknownKeys = container.unknownKeys(known: Self.known, prefix: "")
            + (layout?.unknownKeys ?? [])
            + (workspaces?.unknownKeys ?? [])
            + (animation?.unknownKeys ?? [])
            + (border?.unknownKeys ?? [])
            + (updates?.unknownKeys ?? [])
            + (rules ?? []).flatMap(\.unknownKeys)
    }
}

private struct LayoutSection: Decodable {
    static let known: Set = [
        "gap", "outer_gap", "width_presets", "default_width", "max_windows_per_column", "reveal", "wrap_focus", "circular", "comfortable_width",
        "single_window", "presentation_width", "tab_bar_height",
    ]

    var gap: Double?
    var outerGap: Double?
    var widthPresets: [Double]?
    var defaultWidth: Double?
    var maxWindowsPerColumn: Int?
    var reveal: String?
    var wrapFocus: Bool?
    var circular: Bool?
    var comfortableWidth: Double?
    var singleWindow: String?
    var presentationWidth: Double?
    var unknownKeys: [String]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        gap = try container.value("gap")
        outerGap = try container.value("outer_gap")
        widthPresets = try container.value("width_presets")
        defaultWidth = try container.value("default_width")
        maxWindowsPerColumn = try container.value("max_windows_per_column")
        reveal = try container.value("reveal")
        wrapFocus = try container.value("wrap_focus")
        circular = try container.value("circular")
        comfortableWidth = try container.value("comfortable_width")
        singleWindow = try container.value("single_window")
        presentationWidth = try container.value("presentation_width")
        unknownKeys = container.unknownKeys(known: Self.known, prefix: "layout.")
    }

    func settings(warnings: inout [String]) -> LayoutSettings {
        var settings = LayoutSettings()
        func check(_ value: Double?, _ name: String, _ range: ClosedRange<Double>, _ apply: (Double) -> Void) {
            guard let value else { return }
            if range.contains(value) {
                apply(value)
            } else {
                warnings.append("layout.\(name) must be between \(range.lowerBound.formatted()) and \(range.upperBound.formatted())")
            }
        }
        check(gap, "gap", 0 ... 200) { settings.gap = $0 }
        check(outerGap, "outer_gap", 0 ... 500) { settings.outerGap = $0 }
        check(defaultWidth, "default_width", 0.05 ... 1) { settings.defaultWidth = $0 }
        check(presentationWidth, "presentation_width", 0.2 ... 1) { settings.presentationWidth = $0 }
        check(comfortableWidth, "comfortable_width", 100 ... 10000) { settings.comfortableWidth = $0 }
        if let widthPresets {
            if !widthPresets.isEmpty, widthPresets.allSatisfy({ (0.05 ... 1).contains($0) }) {
                settings.widthPresets = widthPresets
            } else {
                warnings.append("layout.width_presets must list proportions between 0.05 and 1")
            }
        }
        if let maxWindowsPerColumn {
            if (1 ... 10).contains(maxWindowsPerColumn) {
                settings.maxWindowsPerColumn = maxWindowsPerColumn
            } else {
                warnings.append("layout.max_windows_per_column must be between 1 and 10")
            }
        }
        if let reveal {
            if let mode = RevealMode(rawValue: reveal) {
                settings.reveal = mode
            } else {
                warnings.append("layout.reveal must be \"minimal\" or \"center\"")
            }
        }
        if let wrapFocus {
            settings.wrapFocus = wrapFocus
        }
        if let circular {
            settings.circular = circular
        }
        switch singleWindow {
        case nil: break
        case "fill": settings.singleWindowFill = true
        case "keep": settings.singleWindowFill = false
        default: warnings.append("layout.single_window must be \"fill\" or \"keep\"")
        }
        return settings
    }
}

/// Accepts `"focus.left" = "opt+left"` as well as the nested tables TOML makes of unquoted dotted keys.
private struct KeysSection: Decodable {
    var bindings: [String: String] = [:]

    init(from decoder: any Decoder) throws {
        try Self.collect(decoder.container(keyedBy: AnyKey.self), prefix: "", into: &bindings)
    }

    private static func collect(
        _ container: KeyedDecodingContainer<AnyKey>,
        prefix: String,
        into bindings: inout [String: String]
    ) throws {
        for key in container.allKeys {
            let name = prefix + key.stringValue
            if let binding = try? container.decode(String.self, forKey: key) {
                bindings[name] = binding
            } else {
                try collect(container.nestedContainer(keyedBy: AnyKey.self, forKey: key), prefix: name + ".", into: &bindings)
            }
        }
    }
}

private struct RuleSection: Decodable {
    static let known: Set = ["bundle_id", "app", "title", "role", "subrole", "float", "width", "workspace"]

    var rule: WindowRule
    /// As written: `workspace = 3` and `workspace = "3"` both work.
    var workspace: String?
    var unknownKeys: [String]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        if let name = try? container.decodeIfPresent(String.self, forKey: AnyKey("workspace")) {
            workspace = name
        } else if let number = try container.decodeIfPresent(Int.self, forKey: AnyKey("workspace")) {
            workspace = String(number)
        }
        rule = try WindowRule(
            bundleID: container.value("bundle_id"),
            appName: container.value("app"),
            titlePattern: container.value("title"),
            role: container.value("role"),
            subrole: container.value("subrole"),
            float: container.value("float"),
            width: container.value("width")
        )
        let index = container.codingPath.last?.intValue.map { $0 + 1 } ?? 0
        unknownKeys = container.unknownKeys(known: Self.known, prefix: "rules[\(index)].")
    }

    func rule(number: Int, warnings: inout [String]) -> WindowRule? {
        var rule = rule
        guard rule.hasCriteria else {
            warnings.append("rules[\(number)] has nothing to match (bundle_id, app, title, role or subrole); skipped")
            return nil
        }
        if let pattern = rule.titlePattern, (try? Regex(pattern)) == nil {
            warnings.append("rules[\(number)].title isn't a valid regular expression; skipped")
            return nil
        }
        if let width = rule.width, !(0.05 ... 1).contains(width) {
            warnings.append("rules[\(number)].width must be between 0.05 and 1; ignored")
            rule.width = nil
        }
        if let workspace {
            if let index = Int(workspace), (1 ... Workspaces.count).contains(index) {
                rule.workspace = index - 1
            } else {
                warnings.append("rules[\(number)].workspace must be 1 to \(Workspaces.count); ignored")
            }
        }
        return rule
    }
}

private struct BorderSection: Decodable {
    static let known: Set = ["enabled", "width", "color"]

    var enabled: Bool?
    var width: Double?
    var color: String?
    var unknownKeys: [String]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        enabled = try container.value("enabled")
        width = try container.value("width")
        color = try container.value("color")
        unknownKeys = container.unknownKeys(known: Self.known, prefix: "border.")
    }

    func apply(to settings: inout BorderSettings, warnings: inout [String]) {
        if let enabled {
            settings.enabled = enabled
        }
        if let width {
            if (1 ... 20).contains(width) {
                settings.width = width
            } else {
                warnings.append("border.width must be between 1 and 20")
            }
        }
        if let color {
            if let parsed = RGBAColor(hex: color) {
                settings.color = parsed
            } else {
                warnings.append("border.color must be \"#RRGGBB\" or \"#RRGGBBAA\"")
            }
        }
    }
}

private struct AnimationSection: Decodable {
    static let known: Set = ["enabled", "stiffness", "damping_ratio"]

    var enabled: Bool?
    var stiffness: Double?
    var dampingRatio: Double?
    var unknownKeys: [String]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        enabled = try container.value("enabled")
        stiffness = try container.value("stiffness")
        dampingRatio = try container.value("damping_ratio")
        unknownKeys = container.unknownKeys(known: Self.known, prefix: "animation.")
    }

    func apply(to settings: inout AnimationSettings, warnings: inout [String]) {
        if let enabled {
            settings.enabled = enabled
        }
        if let stiffness {
            if (50 ... 5000).contains(stiffness) {
                settings.stiffness = stiffness
            } else {
                warnings.append("animation.stiffness must be between 50 and 5000")
            }
        }
        if let dampingRatio {
            if (0.1 ... 2).contains(dampingRatio) {
                settings.dampingRatio = dampingRatio
            } else {
                warnings.append("animation.damping_ratio must be between 0.1 and 2")
            }
        }
    }
}

private struct UpdatesSection: Decodable {
    static let known: Set = ["check"]

    var check: Bool?
    var unknownKeys: [String]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        check = try container.value("check")
        unknownKeys = container.unknownKeys(known: Self.known, prefix: "updates.")
    }
}

private struct WorkspacesSection: Decodable {
    static let known: Set = ["count", "labels", "follow"]

    var count: Int?
    var follow: Bool?
    var labels: [String: String]?
    var unknownKeys: [String]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        count = try container.value("count")
        follow = try container.value("follow")
        labels = try container.value("labels")
        unknownKeys = container.unknownKeys(known: Self.known, prefix: "workspaces.")
    }

    func apply(to config: inout Config, warnings: inout [String]) {
        if let follow {
            config.followSentWindows = follow
        }
        if let count {
            if (1 ... Workspaces.count).contains(count) {
                config.workspaceCount = count
            } else {
                warnings.append("workspaces.count must be between 1 and \(Workspaces.count)")
            }
        }
        for (name, label) in (labels ?? [:]).sorted(by: { $0.key < $1.key }) {
            if let number = Int(name), (1 ... Workspaces.count).contains(number) {
                config.workspaceLabels[number - 1] = label
            } else {
                warnings.append("workspaces.labels: there's no workspace \"\(name)\"")
            }
        }
    }
}
