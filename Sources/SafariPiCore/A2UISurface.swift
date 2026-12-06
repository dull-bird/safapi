import CoreFoundation
import Foundation

/// Bounded JSON-compatible value stored in an A2UI surface data model.
public enum A2UIValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([A2UIValue])
    case object([String: A2UIValue])

    public init?(any raw: Any, depth: Int = 0, maxStringLength: Int = A2UILimits.maxStringLength) {
        guard depth <= A2UILimits.maxDataDepth else { return nil }
        if raw is NSNull {
            self = .null
            return
        }
        if let string = raw as? String {
            guard string.count <= maxStringLength else { return nil }
            self = .string(string)
            return
        }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                let d = number.doubleValue
                guard d.isFinite else { return nil }
                self = .number(d)
            }
            return
        }
        if let bool = raw as? Bool {
            self = .bool(bool)
            return
        }
        if let dict = raw as? [String: Any] {
            guard dict.count <= A2UILimits.maxDataKeys else { return nil }
            var out: [String: A2UIValue] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                guard !k.isEmpty, k.count <= 128,
                      let converted = A2UIValue(any: v, depth: depth + 1, maxStringLength: maxStringLength) else {
                    return nil
                }
                out[k] = converted
            }
            self = .object(out)
            return
        }
        if let list = raw as? [Any] {
            guard list.count <= A2UILimits.maxArrayItems else { return nil }
            var out: [A2UIValue] = []
            out.reserveCapacity(list.count)
            for item in list {
                guard let converted = A2UIValue(any: item, depth: depth + 1, maxStringLength: maxStringLength) else {
                    return nil
                }
                out.append(converted)
            }
            self = .array(out)
            return
        }
        return nil
    }

    public func toJSONObject() -> Any {
        switch self {
        case .null: return NSNull()
        case .bool(let v): return v
        case .number(let v): return v
        case .string(let v): return v
        case .array(let items): return items.map { $0.toJSONObject() }
        case .object(let dict): return dict.mapValues { $0.toJSONObject() }
        }
    }

    public var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e15 {
                return String(Int64(n))
            }
            return String(n)
        case .bool(let b): return b ? "true" : "false"
        case .null, .array, .object: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s):
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    public var stringArrayValue: [String] {
        switch self {
        case .array(let items):
            return items.compactMap(\.stringValue)
        case .string(let s) where !s.isEmpty:
            return [s]
        default:
            return []
        }
    }
}

/// Hard resource and tree bounds enforced across all A2UI payloads.
public enum A2UILimits {
    public static let maxSurfacesPerScope = 4
    public static let maxComponentsPerSurface = 48
    public static let maxTreeDepth = 8
    public static let maxDataKeys = 128
    public static let maxDataDepth = 6
    public static let maxPointerSegments = 6
    public static let maxArrayItems = 64
    public static let maxStringLength = 4000
    public static let maxMessagesPerCall = 12
    public static let maxOptionsCount = 24
    public static let maxTabsCount = 8
}

/// Validation or structural errors returned cleanly to the agent runtime.
public enum A2UIError: Error, LocalizedError, Equatable, Sendable {
    case emptyPayload
    case tooManyMessages
    case invalidSurfaceID
    case surfaceNotFound(String)
    case tooManyComponents
    case invalidComponent(String)
    case unsupportedComponentType(String)
    case treeCycleDetected(String)
    case treeDepthExceeded
    case invalidPointer(String)
    case dataBudgetExceeded
    case unsafeActionURL(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return "A2UI payload is empty or unrecognized."
        case .tooManyMessages:
            return "A2UI call exceeded max \(A2UILimits.maxMessagesPerCall) messages."
        case .invalidSurfaceID:
            return "A2UI surfaceId must be 1-64 non-empty characters."
        case .surfaceNotFound(let id):
            return "A2UI surface not found: \(id)"
        case .tooManyComponents:
            return "A2UI surface exceeded max \(A2UILimits.maxComponentsPerSurface) components."
        case .invalidComponent(let detail):
            return "Invalid A2UI component: \(detail)"
        case .unsupportedComponentType(let kind):
            return "Unsupported A2UI component type: \(kind). Only declarative native catalog widgets are allowed."
        case .treeCycleDetected(let id):
            return "Cycle detected in A2UI component graph at '\(id)'."
        case .treeDepthExceeded:
            return "A2UI component nesting exceeded max depth \(A2UILimits.maxTreeDepth)."
        case .invalidPointer(let path):
            return "Invalid A2UI data pointer: \(path)"
        case .dataBudgetExceeded:
            return "A2UI data model exceeded max \(A2UILimits.maxDataKeys) keys or value limits."
        case .unsafeActionURL(let url):
            return "A2UI open_url rejected non-public URL: \(url)"
        }
    }
}

/// Client-owned declarative component catalog rendered strictly with native SwiftUI widgets.
public enum A2UIComponentKind: String, CaseIterable, Equatable, Sendable {
    case column = "Column"
    case row = "Row"
    case card = "Card"
    case tabs = "Tabs"
    case list = "List"
    case divider = "Divider"
    case text = "Text"
    case badge = "Badge"
    case button = "Button"
    case textField = "TextField"
    case checkBox = "CheckBox"
    case choicePicker = "ChoicePicker"
    case slider = "Slider"

    public static func parse(_ raw: String) -> A2UIComponentKind? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "column": return .column
        case "row": return .row
        case "card": return .card
        case "tabs": return .tabs
        case "list": return .list
        case "divider": return .divider
        case "text": return .text
        case "badge": return .badge
        case "button": return .button
        case "textfield": return .textField
        case "checkbox": return .checkBox
        case "choicepicker": return .choicePicker
        case "slider": return .slider
        default: return nil
        }
    }
}

/// Declarative value either embedded inline or bound via JSON Pointer to the surface data model.
public enum A2UIBoundValue: Equatable, Sendable {
    case literal(A2UIValue)
    case path(String)

    public static func parse(_ raw: Any) -> A2UIBoundValue? {
        if let string = raw as? String {
            if string.hasPrefix("@/") {
                let ptr = String(string.dropFirst())
                if let normalized = A2UIJSONPointer.normalize(ptr) {
                    return .path(normalized)
                }
            }
            if let value = A2UIValue(any: string) {
                return .literal(value)
            }
            return nil
        }
        if let dict = raw as? [String: Any] {
            if let path = dict["path"] as? String, let normalized = A2UIJSONPointer.normalize(path) {
                return .path(normalized)
            }
            if let v = dict["literalString"] {
                return A2UIValue(any: v).map { .literal($0) }
            }
            if let v = dict["literalBoolean"] {
                return A2UIValue(any: v).map { .literal($0) }
            }
            if let v = dict["literalNumber"] {
                return A2UIValue(any: v).map { .literal($0) }
            }
            if let v = dict["literalArray"] {
                return A2UIValue(any: v).map { .literal($0) }
            }
            if let v = dict["literal"] {
                return A2UIValue(any: v).map { .literal($0) }
            }
            return nil
        }
        return A2UIValue(any: raw).map { .literal($0) }
    }

    public func resolve(in dataModel: [String: A2UIValue]) -> A2UIValue? {
        switch self {
        case .literal(let value):
            return value
        case .path(let path):
            return A2UIJSONPointer.get(path, in: dataModel)
        }
    }

    public func resolveString(in dataModel: [String: A2UIValue]) -> String? {
        resolve(in: dataModel)?.stringValue
    }

    public var boundPath: String? {
        if case .path(let path) = self { return path }
        return nil
    }
}

/// Safe RFC 6901 JSON Pointer helper bounded by A2UILimits.
public enum A2UIJSONPointer {
    public static func normalize(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@/") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty, trimmed.count <= 256 else { return nil }
        let normalized = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        guard let parts = segments(normalized), !parts.isEmpty else { return nil }
        return "/" + parts.map { $0.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1") }.joined(separator: "/")
    }

    public static func segments(_ pointer: String) -> [String]? {
        let trimmed = pointer.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "/" || trimmed.isEmpty { return [] }
        let body = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        let rawParts = body.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard rawParts.count <= A2UILimits.maxPointerSegments else { return nil }
        var out: [String] = []
        out.reserveCapacity(rawParts.count)
        for part in rawParts {
            guard !part.isEmpty, part.count <= 96 else { return nil }
            let unescaped = part
                .replacingOccurrences(of: "~1", with: "/")
                .replacingOccurrences(of: "~0", with: "~")
            out.append(unescaped)
        }
        return out
    }

    public static func get(_ pointer: String, in root: [String: A2UIValue]) -> A2UIValue? {
        guard let parts = segments(pointer) else { return nil }
        if parts.isEmpty { return .object(root) }
        var current: A2UIValue = .object(root)
        for segment in parts {
            switch current {
            case .object(let dict):
                guard let next = dict[segment] else { return nil }
                current = next
            case .array(let list):
                guard let idx = Int(segment), idx >= 0, idx < list.count else { return nil }
                current = list[idx]
            default:
                return nil
            }
        }
        return current
    }

    public static func set(_ pointer: String, value: A2UIValue?, in root: inout [String: A2UIValue]) throws {
        let trimmed = pointer.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "/" || trimmed.isEmpty {
            guard case .object(let replacement)? = value else {
                throw A2UIError.invalidPointer(pointer)
            }
            guard replacement.count <= A2UILimits.maxDataKeys else {
                throw A2UIError.dataBudgetExceeded
            }
            root = replacement
            return
        }
        guard let parts = segments(trimmed), !parts.isEmpty else {
            throw A2UIError.invalidPointer(pointer)
        }
        let updated = try setRecursive(parts: parts, index: 0, value: value, current: .object(root))
        if case .object(let dict) = updated {
            guard countKeys(in: dict) <= A2UILimits.maxDataKeys else {
                throw A2UIError.dataBudgetExceeded
            }
            root = dict
        } else {
            throw A2UIError.invalidPointer(pointer)
        }
    }

    private static func setRecursive(parts: [String], index: Int, value: A2UIValue?, current: A2UIValue?) throws -> A2UIValue {
        let key = parts[index]
        var dict: [String: A2UIValue]
        if case .object(let existing)? = current {
            dict = existing
        } else {
            dict = [:]
        }
        if index == parts.count - 1 {
            if let value {
                dict[key] = value
            } else {
                dict.removeValue(forKey: key)
            }
            return .object(dict)
        }
        let next = try setRecursive(parts: parts, index: index + 1, value: value, current: dict[key])
        dict[key] = next
        return .object(dict)
    }

    static func countKeys(in dict: [String: A2UIValue]) -> Int {
        var total = 0
        for (_, val) in dict {
            total += 1
            if case .object(let nested) = val {
                total += countKeys(in: nested)
            }
        }
        return total
    }
}

public struct A2UIChoiceOption: Equatable, Sendable {
    public let value: String
    public let label: A2UIBoundValue

    public init(value: String, label: A2UIBoundValue) {
        self.value = value
        self.label = label
    }
}

public struct A2UITabItem: Equatable, Sendable {
    public let title: A2UIBoundValue
    public let child: String

    public init(title: A2UIBoundValue, child: String) {
        self.title = title
        self.child = child
    }
}

public enum A2UILocalActionKind: String, Equatable, Sendable {
    case dismiss = "dismiss"
    case copyText = "copy_text"
    case openURL = "open_url"
}

public struct A2UIActionSpec: Equatable, Sendable {
    public let name: String
    public let localKind: A2UILocalActionKind?
    public let context: [String: A2UIBoundValue]
    public let dismissOnSubmit: Bool

    public init(
        name: String,
        localKind: A2UILocalActionKind? = nil,
        context: [String: A2UIBoundValue] = [:],
        dismissOnSubmit: Bool = false
    ) {
        self.name = name
        self.localKind = localKind
        self.context = context
        self.dismissOnSubmit = dismissOnSubmit
    }

    public static func parse(_ raw: Any) throws -> A2UIActionSpec? {
        if let rawName = raw as? String {
            let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 96 else { return nil }
            let local = inferredLocalKind(rawName: trimmed, explicitKind: nil)
            return A2UIActionSpec(name: trimmed, localKind: local)
        }
        guard let dict = raw as? [String: Any] else { return nil }
        let rawName = (dict["name"] as? String ?? dict["event"] as? String ?? dict["kind"] as? String ?? "submit")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawName.isEmpty, rawName.count <= 96 else { return nil }
        let explicitKind = dict["kind"] as? String
        let local = inferredLocalKind(rawName: rawName, explicitKind: explicitKind)

        var ctx: [String: A2UIBoundValue] = [:]
        if let contextDict = dict["context"] as? [String: Any] {
            for (k, v) in contextDict.prefix(24) {
                guard !k.isEmpty, k.count <= 64, let bound = A2UIBoundValue.parse(v) else { continue }
                ctx[k] = bound
            }
        } else if let contextArr = dict["context"] as? [[String: Any]] {
            // Supports A2UI v0.8 context array: [{ "key": "...", "value": ... }]
            for item in contextArr.prefix(24) {
                guard let key = item["key"] as? String, !key.isEmpty, key.count <= 64,
                      let rawVal = item["value"], let bound = A2UIBoundValue.parse(rawVal) else { continue }
                ctx[key] = bound
            }
        }
        if let directURL = dict["url"], ctx["url"] == nil, let bound = A2UIBoundValue.parse(directURL) {
            ctx["url"] = bound
        }
        if let directText = dict["text"], ctx["text"] == nil, let bound = A2UIBoundValue.parse(directText) {
            ctx["text"] = bound
        }
        if local == .openURL, case .literal(let val) = ctx["url"], let literalURL = val.stringValue {
            guard SafariBrowserPolicy.publicWebURL(literalURL) != nil else {
                throw A2UIError.unsafeActionURL(literalURL)
            }
        }
        let dismissOnSubmit = (dict["dismissOnSubmit"] as? Bool) ?? false
        return A2UIActionSpec(name: rawName, localKind: local, context: ctx, dismissOnSubmit: dismissOnSubmit)
    }

    private static func inferredLocalKind(rawName: String, explicitKind: String?) -> A2UILocalActionKind? {
        let candidate = (explicitKind ?? rawName).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch candidate {
        case "dismiss", "close", "dismiss_surface":
            return .dismiss
        case "copy", "copy_text":
            return .copyText
        case "open_url":
            return .openURL
        default:
            return nil
        }
    }

    public func resolvedContext(in dataModel: [String: A2UIValue]) -> [String: A2UIValue] {
        var resolved: [String: A2UIValue] = [:]
        for (k, bound) in context {
            if let val = bound.resolve(in: dataModel) {
                resolved[k] = val
            }
        }
        return resolved
    }

    public func validatedPublicURL(in dataModel: [String: A2UIValue]) throws -> URL {
        guard let rawURL = context["url"]?.resolveString(in: dataModel)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty else {
            throw A2UIError.unsafeActionURL("(empty)")
        }
        guard let validated = SafariBrowserPolicy.publicWebURL(rawURL) else {
            throw A2UIError.unsafeActionURL(rawURL)
        }
        return validated
    }
}

/// Declarative widget node inside an A2UI surface component graph.
public struct A2UIComponentNode: Equatable, Sendable {
    public let id: String
    public let kind: A2UIComponentKind
    public let children: [String]
    public let child: String?
    public let text: A2UIBoundValue?
    public let label: A2UIBoundValue?
    public let placeholder: String?
    public let variant: String?
    public let tone: String?
    public let style: String?
    public let bindPath: String?
    public let defaultValue: A2UIValue?
    public let multiline: Bool
    public let options: [A2UIChoiceOption]
    public let multiSelect: Bool
    public let minValue: Double?
    public let maxValue: Double?
    public let step: Double?
    public let tabs: [A2UITabItem]
    public let action: A2UIActionSpec?

    public static func parse(_ raw: [String: Any]) throws -> A2UIComponentNode {
        guard let id = (raw["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty, id.count <= 64 else {
            throw A2UIError.invalidComponent("Missing or invalid component id")
        }

        let rawKind: String
        var props: [String: Any] = [:]
        if let nested = raw["props"] as? [String: Any] {
            for (k, v) in nested { props[k] = v }
        }
        if let componentDict = raw["component"] as? [String: Any], componentDict.count == 1,
           let (wrappedKind, wrappedBody) = componentDict.first {
            // Supports A2UI v0.8 wrapped format: { "id": "c1", "component": { "Text": { ... } } }
            rawKind = wrappedKind
            if let bodyDict = wrappedBody as? [String: Any] {
                for (k, v) in bodyDict { props[k] = v }
            }
        } else if let flatKind = (raw["component"] as? String) ?? (raw["type"] as? String) {
            rawKind = flatKind
        } else {
            throw A2UIError.invalidComponent("Missing component type on '\(id)'")
        }

        for (k, v) in raw where k != "id" && k != "component" && k != "type" && k != "props" {
            props[k] = v
        }

        guard let kind = A2UIComponentKind.parse(rawKind) else {
            throw A2UIError.unsupportedComponentType(rawKind)
        }

        var children: [String] = []
        if let list = props["children"] as? [String] {
            children = Array(list.prefix(A2UILimits.maxComponentsPerSurface))
        } else if let wrappedChildren = props["children"] as? [String: Any],
                  let explicit = wrappedChildren["explicitList"] as? [String] {
            children = Array(explicit.prefix(A2UILimits.maxComponentsPerSurface))
        }
        let child = (props["child"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let text = props["text"].flatMap { A2UIBoundValue.parse($0) }
        let label = (props["label"] ?? props["title"]).flatMap { A2UIBoundValue.parse($0) }
        let placeholder = (props["placeholder"] as? String).map { String($0.prefix(200)) }
        let variant = ((props["variant"] as? String) ?? (props["usageHint"] as? String))?.lowercased()
        let tone = (props["tone"] as? String)?.lowercased()
        let style = (props["style"] as? String)?.lowercased()

        // Interactive two-way data binding discovery across v0.8 / v1.0 properties.
        let valueBound = props["value"].flatMap { A2UIBoundValue.parse($0) }
        let selectionsBound = props["selections"].flatMap { A2UIBoundValue.parse($0) }
        let explicitBind = ((props["bindPath"] as? String) ?? (props["path"] as? String))
            .flatMap { A2UIJSONPointer.normalize($0) }
        let inferredPath: String? = explicitBind
            ?? valueBound?.boundPath
            ?? selectionsBound?.boundPath
            ?? (kind == .textField ? text?.boundPath : nil)

        var defaultVal: A2UIValue?
        if case .literal(let v) = valueBound {
            defaultVal = v
        } else if case .literal(let v) = selectionsBound {
            defaultVal = v
        } else if kind == .textField, case .literal(let v) = text {
            defaultVal = v
        }

        let multiline = (props["multiline"] as? Bool == true)
            || variant == "longtext"
            || (props["textFieldType"] as? String)?.lowercased() == "longtext"

        var parsedOptions: [A2UIChoiceOption] = []
        if let rawOptions = props["options"] as? [Any] {
            for item in rawOptions.prefix(A2UILimits.maxOptionsCount) {
                if let str = item as? String, !str.isEmpty {
                    parsedOptions.append(A2UIChoiceOption(value: String(str.prefix(200)), label: .literal(.string(String(str.prefix(200))))))
                } else if let obj = item as? [String: Any],
                          let val = (obj["value"] as? String) ?? (obj["id"] as? String),
                          !val.isEmpty {
                    let lbl = obj["label"].flatMap { A2UIBoundValue.parse($0) } ?? .literal(.string(val))
                    parsedOptions.append(A2UIChoiceOption(value: String(val.prefix(200)), label: lbl))
                }
            }
        }

        let maxAllowed = (props["maxAllowedSelections"] as? NSNumber)?.intValue
        let multiSelect = (props["multiSelect"] as? Bool == true)
            || variant == "multiple"
            || (maxAllowed != nil && (maxAllowed ?? 1) > 1)

        let minValue = (props["minValue"] as? NSNumber)?.doubleValue ?? (props["min"] as? NSNumber)?.doubleValue
        let maxValue = (props["maxValue"] as? NSNumber)?.doubleValue ?? (props["max"] as? NSNumber)?.doubleValue
        let step = (props["step"] as? NSNumber)?.doubleValue

        var parsedTabs: [A2UITabItem] = []
        if let rawTabs = (props["tabs"] as? [[String: Any]]) ?? (props["tabItems"] as? [[String: Any]]) {
            for item in rawTabs.prefix(A2UILimits.maxTabsCount) {
                guard let tabChild = (item["child"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !tabChild.isEmpty else { continue }
                let tabTitle = (item["title"] ?? item["label"]).flatMap { A2UIBoundValue.parse($0) }
                    ?? .literal(.string(tabChild))
                parsedTabs.append(A2UITabItem(title: tabTitle, child: tabChild))
            }
        }

        let action = try (props["action"] ?? props["onClick"]).flatMap { try A2UIActionSpec.parse($0) }

        return A2UIComponentNode(
            id: id,
            kind: kind,
            children: children,
            child: child?.isEmpty == true ? nil : child,
            text: text,
            label: label,
            placeholder: placeholder,
            variant: variant,
            tone: tone,
            style: style,
            bindPath: inferredPath,
            defaultValue: defaultVal,
            multiline: multiline,
            options: parsedOptions,
            multiSelect: multiSelect,
            minValue: minValue,
            maxValue: maxValue,
            step: step,
            tabs: parsedTabs,
            action: action
        )
    }

    public var childReferences: [String] {
        var refs = children
        if let child { refs.append(child) }
        for tab in tabs { refs.append(tab.child) }
        return refs
    }
}

/// Complete declarative surface bound to one SafaPi conversation scope.
public struct A2UISurface: Equatable, Sendable, Identifiable {
    public let id: String
    public var scope: String
    public var title: String?
    public var subtitle: String?
    public var rootId: String
    public var components: [String: A2UIComponentNode]
    public var dataModel: [String: A2UIValue]
    public var updatedAt: Date

    public init(
        id: String,
        scope: String,
        title: String? = nil,
        subtitle: String? = nil,
        rootId: String = "root",
        components: [String: A2UIComponentNode] = [:],
        dataModel: [String: A2UIValue] = [:],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.scope = scope
        self.title = title
        self.subtitle = subtitle
        self.rootId = rootId
        self.components = components
        self.dataModel = dataModel
        self.updatedAt = updatedAt
    }

    public func validateGraph() throws {
        guard components.count <= A2UILimits.maxComponentsPerSurface else {
            throw A2UIError.tooManyComponents
        }
        enum VisitState { case visiting, visited }
        var state: [String: VisitState] = [:]

        func dfs(_ nodeId: String, depth: Int) throws {
            if depth > A2UILimits.maxTreeDepth {
                throw A2UIError.treeDepthExceeded
            }
            if state[nodeId] == .visiting {
                throw A2UIError.treeCycleDetected(nodeId)
            }
            if state[nodeId] == .visited {
                return
            }
            guard let node = components[nodeId] else { return }
            state[nodeId] = .visiting
            for ref in node.childReferences {
                try dfs(ref, depth: depth + 1)
            }
            state[nodeId] = .visited
        }

        if components[rootId] != nil {
            try dfs(rootId, depth: 1)
        }
        for id in components.keys where state[id] == nil {
            try dfs(id, depth: 1)
        }
    }
}

public struct A2UIOperationSummary: Equatable, Sendable {
    public let appliedMessages: Int
    public let touchedSurfaceIDs: [String]
    public let deletedSurfaceIDs: [String]
    public let activeSurfaceCount: Int

    public func toBridgeDictionary() -> [String: Any] {
        [
            "protocol": "a2ui/1.0",
            "appliedMessages": appliedMessages,
            "touchedSurfaceIds": touchedSurfaceIDs,
            "deletedSurfaceIds": deletedSurfaceIDs,
            "activeSurfaceCount": activeSurfaceCount
        ]
    }
}

public struct A2UIDispatchedAction: Equatable, Sendable {
    public let surfaceId: String
    public let actionName: String
    public let displayText: String
    public let agentPrompt: String
}

/// Scope-isolated state store managing active A2UI surfaces per conversation scope.
public struct A2UISurfaceStore: Equatable, Sendable {
    private var surfacesByScope: [String: [A2UISurface]] = [:]

    public init() {}

    public func surfaces(forScope scope: String) -> [A2UISurface] {
        surfacesByScope[scope] ?? []
    }

    public mutating func clear(scope: String) {
        surfacesByScope.removeValue(forKey: scope)
    }

    public mutating func clearAll() {
        surfacesByScope.removeAll()
    }

    public mutating func dismiss(scope: String, surfaceId: String) {
        guard var list = surfacesByScope[scope] else { return }
        list.removeAll { $0.id == surfaceId }
        if list.isEmpty {
            surfacesByScope.removeValue(forKey: scope)
        } else {
            surfacesByScope[scope] = list
        }
    }

    public mutating func updateDataValue(scope: String, surfaceId: String, path: String, value: A2UIValue) {
        guard var list = surfacesByScope[scope],
              let idx = list.firstIndex(where: { $0.id == surfaceId }) else { return }
        var surface = list[idx]
        guard (try? A2UIJSONPointer.set(path, value: value, in: &surface.dataModel)) != nil else { return }
        surface.updatedAt = Date()
        list[idx] = surface
        surfacesByScope[scope] = list
    }

    @discardableResult
    public mutating func apply(rawPayload: [String: Any], scope: String) throws -> A2UIOperationSummary {
        let envelopes = try normalizeEnvelopes(from: rawPayload)
        guard !envelopes.isEmpty else { throw A2UIError.emptyPayload }
        guard envelopes.count <= A2UILimits.maxMessagesPerCall else { throw A2UIError.tooManyMessages }

        // Apply all messages in an atomic working copy so failed payloads never leave partial UI.
        var staged = surfacesByScope[scope] ?? []
        var touched: [String] = []
        var deleted: [String] = []

        for envelope in envelopes {
            if let create = (envelope["createSurface"] as? [String: Any]) ?? (envelope["beginRendering"] as? [String: Any]) {
                let sid = try validSurfaceID(create["surfaceId"])
                let title = (create["title"] as? String).map { String($0.prefix(120)) }
                let subtitle = (create["subtitle"] as? String).map { String($0.prefix(240)) }
                let rootId = (create["root"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedRoot = (rootId?.isEmpty == false) ? rootId! : "root"

                if let existingIdx = staged.firstIndex(where: { $0.id == sid }) {
                    var updated = staged[existingIdx]
                    if let title { updated.title = title }
                    if let subtitle { updated.subtitle = subtitle }
                    updated.rootId = resolvedRoot
                    updated.updatedAt = Date()
                    if let rawModel = create["dataModel"] as? [String: Any] {
                        try applyInitialDataModel(rawModel, into: &updated)
                    }
                    staged[existingIdx] = updated
                } else {
                    var surface = A2UISurface(
                        id: sid,
                        scope: scope,
                        title: title,
                        subtitle: subtitle,
                        rootId: resolvedRoot
                    )
                    if let rawModel = create["dataModel"] as? [String: Any] {
                        try applyInitialDataModel(rawModel, into: &surface)
                    }
                    if staged.count >= A2UILimits.maxSurfacesPerScope {
                        staged.removeFirst()
                    }
                    staged.append(surface)
                }
                if !touched.contains(sid) { touched.append(sid) }
                continue
            }

            if let update = (envelope["updateComponents"] as? [String: Any]) ?? (envelope["surfaceUpdate"] as? [String: Any]) {
                let sid = try validSurfaceID(update["surfaceId"] ?? rawPayload["surfaceId"])
                guard let idx = staged.firstIndex(where: { $0.id == sid }) else {
                    throw A2UIError.surfaceNotFound(sid)
                }
                var surface = staged[idx]
                if let root = (update["root"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !root.isEmpty {
                    surface.rootId = root
                }
                guard let rawComponents = update["components"] as? [[String: Any]], !rawComponents.isEmpty else {
                    throw A2UIError.invalidComponent("updateComponents requires a non-empty components array")
                }
                guard rawComponents.count <= A2UILimits.maxComponentsPerSurface else {
                    throw A2UIError.tooManyComponents
                }
                if (update["replace"] as? Bool) == true {
                    surface.components.removeAll()
                }
                for item in rawComponents {
                    let node = try A2UIComponentNode.parse(item)
                    surface.components[node.id] = node
                }
                try surface.validateGraph()
                surface.updatedAt = Date()
                staged[idx] = surface
                if !touched.contains(sid) { touched.append(sid) }
                continue
            }

            if let dataUpdate = (envelope["updateDataModel"] as? [String: Any]) ?? (envelope["dataModelUpdate"] as? [String: Any]) {
                let sid = try validSurfaceID(dataUpdate["surfaceId"] ?? rawPayload["surfaceId"])
                guard let idx = staged.firstIndex(where: { $0.id == sid }) else {
                    throw A2UIError.surfaceNotFound(sid)
                }
                var surface = staged[idx]
                try applyDataModelUpdate(dataUpdate, into: &surface)
                surface.updatedAt = Date()
                staged[idx] = surface
                if !touched.contains(sid) { touched.append(sid) }
                continue
            }

            if let del = envelope["deleteSurface"] as? [String: Any] {
                let sid = try validSurfaceID(del["surfaceId"] ?? rawPayload["surfaceId"])
                staged.removeAll { $0.id == sid }
                touched.removeAll { $0 == sid }
                if !deleted.contains(sid) { deleted.append(sid) }
                continue
            }

            throw A2UIError.emptyPayload
        }

        if staged.isEmpty {
            surfacesByScope.removeValue(forKey: scope)
        } else {
            surfacesByScope[scope] = staged
        }

        return A2UIOperationSummary(
            appliedMessages: envelopes.count,
            touchedSurfaceIDs: touched,
            deletedSurfaceIDs: deleted,
            activeSurfaceCount: staged.count
        )
    }

    public func formatUserAction(
        scope: String,
        surfaceId: String,
        buttonLabel: String,
        action: A2UIActionSpec,
        language: ResolvedAppLanguage
    ) -> A2UIDispatchedAction? {
        guard let surface = surfaces(forScope: scope).first(where: { $0.id == surfaceId }) else {
            return nil
        }
        let resolvedContext = action.resolvedContext(in: surface.dataModel)
        var payloadObj: [String: Any] = [
            "surfaceId": surfaceId,
            "action": action.name,
            "buttonLabel": buttonLabel,
            "context": resolvedContext.mapValues { $0.toJSONObject() }
        ]
        if !surface.dataModel.isEmpty {
            payloadObj["dataModel"] = surface.dataModel.mapValues { $0.toJSONObject() }
        }
        let jsonString: String
        if let data = try? JSONSerialization.data(withJSONObject: payloadObj, options: [.sortedKeys]),
           let encoded = String(data: data, encoding: .utf8) {
            jsonString = encoded
        } else {
            jsonString = "{\"surfaceId\":\"\(surfaceId)\",\"action\":\"\(action.name)\"}"
        }
        let display = language == .en
            ? "Action \"\(buttonLabel)\" (\(surface.title ?? surfaceId))"
            : "已触发「\(buttonLabel)」（\(surface.title ?? surfaceId)）"
        let prompt = "[A2UI Action]\n" + jsonString
        return A2UIDispatchedAction(
            surfaceId: surfaceId,
            actionName: action.name,
            displayText: display,
            agentPrompt: prompt
        )
    }

    // MARK: - Envelope normalization

    private func normalizeEnvelopes(from rawPayload: [String: Any]) throws -> [[String: Any]] {
        if let list = rawPayload["messages"] as? [[String: Any]] {
            return list
        }
        let standardKeys = ["createSurface", "updateComponents", "updateDataModel", "deleteSurface", "beginRendering", "surfaceUpdate", "dataModelUpdate"]
        let presentStandard = standardKeys.compactMap { key -> [String: Any]? in
            guard let body = rawPayload[key] else { return nil }
            return [key: body]
        }
        if !presentStandard.isEmpty {
            return presentStandard
        }

        // Ergonomic one-shot shorthand: action=render|update_data|delete (or implicit render when components/dataModel given).
        let action = (rawPayload["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if action == "delete" {
            return [["deleteSurface": ["surfaceId": rawPayload["surfaceId"] as Any]]]
        }
        if action == "update_data" || (action == nil && rawPayload["components"] == nil && (rawPayload["dataModel"] != nil || rawPayload["path"] != nil)) {
            var update: [String: Any] = ["surfaceId": rawPayload["surfaceId"] as Any]
            if let p = rawPayload["path"] { update["path"] = p }
            if let v = rawPayload["value"] { update["value"] = v }
            if let dm = rawPayload["dataModel"] { update["dataModel"] = dm }
            return [["updateDataModel": update]]
        }

        if action == "render" || rawPayload["components"] != nil {
            let sid = (rawPayload["surfaceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedSid = (sid?.isEmpty == false) ? sid! : "main"
            var createBody: [String: Any] = ["surfaceId": resolvedSid]
            if let title = rawPayload["title"] { createBody["title"] = title }
            if let subtitle = rawPayload["subtitle"] { createBody["subtitle"] = subtitle }
            if let root = rawPayload["root"] { createBody["root"] = root }

            var out: [[String: Any]] = [["createSurface": createBody]]
            if let components = rawPayload["components"] {
                out.append(["updateComponents": [
                    "surfaceId": resolvedSid,
                    "root": rawPayload["root"] as? String ?? "root",
                    "replace": true,
                    "components": components
                ]])
            }
            if let dm = rawPayload["dataModel"] {
                out.append(["updateDataModel": [
                    "surfaceId": resolvedSid,
                    "path": "/",
                    "value": dm
                ]])
            }
            return out
        }

        return []
    }

    private func validSurfaceID(_ raw: Any?) throws -> String {
        guard let str = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !str.isEmpty, str.count <= 64 else {
            throw A2UIError.invalidSurfaceID
        }
        return str
    }

    private func applyInitialDataModel(_ rawModel: [String: Any], into surface: inout A2UISurface) throws {
        guard let converted = A2UIValue(any: rawModel), case .object(let dict) = converted else {
            throw A2UIError.dataBudgetExceeded
        }
        guard A2UIJSONPointer.countKeys(in: dict) <= A2UILimits.maxDataKeys else {
            throw A2UIError.dataBudgetExceeded
        }
        surface.dataModel = dict
    }

    private func applyDataModelUpdate(_ payload: [String: Any], into surface: inout A2UISurface) throws {
        if let rawModel = payload["dataModel"] as? [String: Any] {
            for (k, v) in rawModel {
                guard let path = A2UIJSONPointer.normalize(k),
                      let val = A2UIValue(any: v) else {
                    throw A2UIError.dataBudgetExceeded
                }
                try A2UIJSONPointer.set(path, value: val, in: &surface.dataModel)
            }
            return
        }
        if let contents = payload["contents"] as? [[String: Any]] {
            // Supports A2UI v0.8 dataModelUpdate contents array.
            let prefix = (payload["path"] as? String) ?? "/"
            var merged: [String: A2UIValue] = [:]
            for item in contents.prefix(A2UILimits.maxDataKeys) {
                guard let key = item["key"] as? String, !key.isEmpty else { continue }
                if let val = item["valueString"].flatMap({ A2UIValue(any: $0) })
                    ?? item["valueNumber"].flatMap({ A2UIValue(any: $0) })
                    ?? item["valueBoolean"].flatMap({ A2UIValue(any: $0) }) {
                    merged[key] = val
                } else if let rawVal = item["value"], let val = A2UIValue(any: rawVal) {
                    merged[key] = val
                }
            }
            try A2UIJSONPointer.set(prefix, value: .object(merged), in: &surface.dataModel)
            return
        }
        let path = (payload["path"] as? String) ?? "/"
        if let rawValue = payload["value"] {
            guard let converted = A2UIValue(any: rawValue) else {
                throw A2UIError.dataBudgetExceeded
            }
            try A2UIJSONPointer.set(path, value: converted, in: &surface.dataModel)
        } else if payload.keys.contains("value") {
            try A2UIJSONPointer.set(path, value: nil, in: &surface.dataModel)
        } else {
            throw A2UIError.emptyPayload
        }
    }
}
