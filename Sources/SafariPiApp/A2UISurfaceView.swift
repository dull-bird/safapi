import AppKit
import SafariPiCore
import SwiftUI

struct A2UISurfaceActionFeedback: Equatable {
    let text: String
    let isError: Bool
}

/// Renders active declarative A2UI surfaces for the displayed conversation scope.
struct A2UISurfaceDeckView: View {
    let surfaces: [A2UISurface]
    let lang: ResolvedAppLanguage
    let isSubmitting: Bool
    let onUpdateData: (_ surfaceId: String, _ path: String, _ value: A2UIValue) -> Void
    let onDismiss: (_ surfaceId: String) -> Void
    let onAction: (_ surface: A2UISurface, _ label: String, _ action: A2UIActionSpec) -> A2UISurfaceActionFeedback?

    @State private var collapsedSurfaceIDs: Set<String> = []
    @State private var feedbackBySurfaceID: [String: A2UISurfaceActionFeedback] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(surfaces) { surface in
                    A2UISurfaceCardView(
                        surface: surface,
                        lang: lang,
                        isSubmitting: isSubmitting,
                        isCollapsed: collapsedSurfaceIDs.contains(surface.id),
                        feedback: feedbackBySurfaceID[surface.id],
                        onToggleCollapse: {
                            if collapsedSurfaceIDs.contains(surface.id) {
                                collapsedSurfaceIDs.remove(surface.id)
                            } else {
                                collapsedSurfaceIDs.insert(surface.id)
                            }
                        },
                        onUpdateData: onUpdateData,
                        onDismiss: {
                            feedbackBySurfaceID.removeValue(forKey: surface.id)
                            onDismiss(surface.id)
                        },
                        onTriggerAction: { label, action in
                            if let feedback = onAction(surface, label, action) {
                                feedbackBySurfaceID[surface.id] = feedback
                                let surfaceID = surface.id
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(2.2))
                                    if feedbackBySurfaceID[surfaceID] == feedback {
                                        feedbackBySurfaceID.removeValue(forKey: surfaceID)
                                    }
                                }
                            }
                        }
                    )
                }
            }
        }
        .scrollIndicators(.automatic)
        .frame(maxHeight: 280)
    }
}

private struct A2UISurfaceCardView: View {
    let surface: A2UISurface
    let lang: ResolvedAppLanguage
    let isSubmitting: Bool
    let isCollapsed: Bool
    let feedback: A2UISurfaceActionFeedback?
    let onToggleCollapse: () -> Void
    let onUpdateData: (_ surfaceId: String, _ path: String, _ value: A2UIValue) -> Void
    let onDismiss: () -> Void
    let onTriggerAction: (_ label: String, _ action: A2UIActionSpec) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Label(L10n.t("互动", "Interactive", lang), systemImage: "rectangle.3.group")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(SafaPiTheme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(SafaPiTheme.accent.opacity(0.12)))

                Text(surface.title ?? L10n.t("交互卡片", "Interactive Card", lang))
                    .safapiFont(.body, weight: .semibold)
                    .foregroundStyle(SafaPiTheme.ink)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button(action: onToggleCollapse) {
                    Image(systemName: isCollapsed ? "chevron.down" : "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SafaPiTheme.muted)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(isCollapsed ? L10n.t("展开卡片", "Expand card", lang) : L10n.t("收起卡片", "Collapse card", lang))

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SafaPiTheme.muted)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L10n.t("关闭卡片", "Dismiss card", lang))
            }

            if !isCollapsed {
                if let subtitle = surface.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .safapiFont(.small)
                        .foregroundStyle(SafaPiTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if surface.components[surface.rootId] != nil {
                    A2UINodeView(
                        nodeId: surface.rootId,
                        surface: surface,
                        lang: lang,
                        isSubmitting: isSubmitting,
                        depth: 0,
                        visited: [],
                        onUpdateData: onUpdateData,
                        onTriggerAction: onTriggerAction
                    )
                } else {
                    Text(L10n.t("卡片结构正在等待组件定义。", "Waiting for surface components.", lang))
                        .safapiFont(.small)
                        .foregroundStyle(SafaPiTheme.muted)
                }

                if let feedback {
                    HStack(spacing: 5) {
                        Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 11))
                        Text(feedback.text)
                            .safapiFont(.small)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(feedback.isError ? SafaPiTheme.error : SafaPiTheme.accent)
                    .padding(.top, 2)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SafaPiTheme.assistantCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(SafaPiTheme.assistantBorder, lineWidth: 1)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isCollapsed)
    }
}

private struct A2UINodeView: View {
    let nodeId: String
    let surface: A2UISurface
    let lang: ResolvedAppLanguage
    let isSubmitting: Bool
    let depth: Int
    let visited: Set<String>
    let onUpdateData: (_ surfaceId: String, _ path: String, _ value: A2UIValue) -> Void
    let onTriggerAction: (_ label: String, _ action: A2UIActionSpec) -> Void

    var body: some View {
        if depth <= A2UILimits.maxTreeDepth,
           !visited.contains(nodeId),
           let node = surface.components[nodeId] {
            let nextVisited = visited.union([nodeId])
            renderNode(node, nextVisited: nextVisited)
        }
    }

    @ViewBuilder
    private func renderNode(_ node: A2UIComponentNode, nextVisited: Set<String>) -> some View {
        switch node.kind {
        case .column:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(childIDs(for: node), id: \.self) { childId in
                    childView(childId, nextVisited: nextVisited)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .row:
            HStack(alignment: .center, spacing: 8) {
                ForEach(childIDs(for: node), id: \.self) { childId in
                    childView(childId, nextVisited: nextVisited)
                }
            }

        case .card:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(childIDs(for: node), id: \.self) { childId in
                    childView(childId, nextVisited: nextVisited)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(SafaPiTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(SafaPiTheme.line, lineWidth: 1)
            )

        case .list:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(childIDs(for: node), id: \.self) { childId in
                    childView(childId, nextVisited: nextVisited)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .tabs:
            A2UITabsView(
                node: node,
                surface: surface,
                lang: lang,
                isSubmitting: isSubmitting,
                depth: depth,
                visited: nextVisited,
                onUpdateData: onUpdateData,
                onTriggerAction: onTriggerAction
            )

        case .divider:
            Divider()

        case .text:
            let content = node.text?.resolveString(in: surface.dataModel)
                ?? node.label?.resolveString(in: surface.dataModel)
                ?? ""
            textView(content: content, variant: node.variant)

        case .badge:
            let content = node.text?.resolveString(in: surface.dataModel)
                ?? node.label?.resolveString(in: surface.dataModel)
                ?? ""
            badgeView(content: content, tone: node.tone)

        case .button:
            buttonView(for: node)

        case .textField:
            A2UITextFieldView(node: node, surface: surface, lang: lang, onUpdateData: onUpdateData)

        case .checkBox:
            A2UICheckBoxView(node: node, surface: surface, onUpdateData: onUpdateData)

        case .choicePicker:
            A2UIChoicePickerView(node: node, surface: surface, onUpdateData: onUpdateData)

        case .slider:
            A2UISliderView(node: node, surface: surface, onUpdateData: onUpdateData)
        }
    }

    private func childIDs(for node: A2UIComponentNode) -> [String] {
        var ids = node.children
        if let single = node.child, !ids.contains(single) {
            ids.append(single)
        }
        return ids
    }

    private func childView(_ childId: String, nextVisited: Set<String>) -> some View {
        A2UINodeView(
            nodeId: childId,
            surface: surface,
            lang: lang,
            isSubmitting: isSubmitting,
            depth: depth + 1,
            visited: nextVisited,
            onUpdateData: onUpdateData,
            onTriggerAction: onTriggerAction
        )
    }

    @ViewBuilder
    private func textView(content: String, variant: String?) -> some View {
        switch variant {
        case "h1":
            Text(content)
                .font(.title3.weight(.semibold))
                .foregroundStyle(SafaPiTheme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case "h2":
            Text(content)
                .font(.headline.weight(.semibold))
                .foregroundStyle(SafaPiTheme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case "h3":
            Text(content)
                .safapiFont(.body, weight: .semibold)
                .foregroundStyle(SafaPiTheme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case "caption", "muted":
            Text(content)
                .safapiFont(.small)
                .foregroundStyle(SafaPiTheme.muted)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case "code":
            Text(content)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(SafaPiTheme.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(SafaPiTheme.tint))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        default:
            Text(content)
                .safapiFont(.body)
                .foregroundStyle(SafaPiTheme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func badgeView(content: String, tone: String?) -> some View {
        let fg: Color
        let bg: Color
        switch tone {
        case "accent":
            fg = SafaPiTheme.accent
            bg = SafaPiTheme.accent.opacity(0.14)
        case "success":
            fg = Color.green
            bg = Color.green.opacity(0.14)
        case "warning":
            fg = Color.orange
            bg = Color.orange.opacity(0.14)
        case "error":
            fg = SafaPiTheme.error
            bg = SafaPiTheme.error.opacity(0.14)
        default:
            fg = SafaPiTheme.ink
            bg = SafaPiTheme.tint
        }
        return Text(content)
            .safapiFont(.small, weight: .medium)
            .foregroundStyle(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(bg))
    }

    @ViewBuilder
    private func buttonView(for node: A2UIComponentNode) -> some View {
        let labelText = resolvedButtonLabel(for: node)
        let actionSpec = node.action ?? A2UIActionSpec(name: node.id)
        let requiresAgent = actionSpec.localKind == nil
        let disabled = requiresAgent && isSubmitting

        Button {
            onTriggerAction(labelText, actionSpec)
        } label: {
            Text(labelText)
                .safapiFont(.small, weight: .semibold)
                .lineLimit(1)
                .padding(.horizontal, node.style == "ghost" ? 6 : 10)
                .padding(.vertical, 5)
                .foregroundStyle(buttonForeground(style: node.style))
                .background(buttonBackground(style: node.style))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(buttonBorder(style: node.style), lineWidth: node.style == "ghost" ? 0 : 1)
                )
        }
        .buttonStyle(SafaPiInteractiveButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
    }

    private func resolvedButtonLabel(for node: A2UIComponentNode) -> String {
        if let direct = node.label?.resolveString(in: surface.dataModel), !direct.isEmpty {
            return direct
        }
        if let text = node.text?.resolveString(in: surface.dataModel), !text.isEmpty {
            return text
        }
        if let childId = node.child, let childNode = surface.components[childId],
           let childText = childNode.text?.resolveString(in: surface.dataModel) ?? childNode.label?.resolveString(in: surface.dataModel),
           !childText.isEmpty {
            return childText
        }
        return node.action?.name ?? node.id
    }

    private func buttonForeground(style: String?) -> Color {
        switch style {
        case "primary": return SafaPiTheme.onAccent
        case "destructive": return .white
        case "ghost": return SafaPiTheme.accent
        default: return SafaPiTheme.ink
        }
    }

    private func buttonBackground(style: String?) -> some View {
        let fill: Color
        switch style {
        case "primary": fill = SafaPiTheme.accent
        case "destructive": fill = SafaPiTheme.error
        case "ghost": fill = .clear
        default: fill = SafaPiTheme.surface
        }
        return RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill)
    }

    private func buttonBorder(style: String?) -> Color {
        switch style {
        case "primary", "destructive", "ghost": return .clear
        default: return SafaPiTheme.line
        }
    }
}

private struct A2UITabsView: View {
    let node: A2UIComponentNode
    let surface: A2UISurface
    let lang: ResolvedAppLanguage
    let isSubmitting: Bool
    let depth: Int
    let visited: Set<String>
    let onUpdateData: (_ surfaceId: String, _ path: String, _ value: A2UIValue) -> Void
    let onTriggerAction: (_ label: String, _ action: A2UIActionSpec) -> Void

    @State private var selectedIndex = 0

    var body: some View {
        if !node.tabs.isEmpty {
            let safeIdx = min(selectedIndex, node.tabs.count - 1)
            VStack(alignment: .leading, spacing: 8) {
                if node.tabs.count <= 4 {
                    Picker("", selection: $selectedIndex) {
                        ForEach(Array(node.tabs.enumerated()), id: \.offset) { idx, item in
                            Text(item.title.resolveString(in: surface.dataModel) ?? "\(idx + 1)")
                                .tag(idx)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(node.tabs.enumerated()), id: \.offset) { idx, item in
                                let title = item.title.resolveString(in: surface.dataModel) ?? "\(idx + 1)"
                                Button {
                                    selectedIndex = idx
                                } label: {
                                    Text(title)
                                        .safapiFont(.small, weight: .medium)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .foregroundStyle(safeIdx == idx ? SafaPiTheme.onAccent : SafaPiTheme.ink)
                                        .background(
                                            Capsule().fill(safeIdx == idx ? SafaPiTheme.accent : SafaPiTheme.surface)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                A2UINodeView(
                    nodeId: node.tabs[safeIdx].child,
                    surface: surface,
                    lang: lang,
                    isSubmitting: isSubmitting,
                    depth: depth + 1,
                    visited: visited,
                    onUpdateData: onUpdateData,
                    onTriggerAction: onTriggerAction
                )
            }
        }
    }
}

private struct A2UITextFieldView: View {
    let node: A2UIComponentNode
    let surface: A2UISurface
    let lang: ResolvedAppLanguage
    let onUpdateData: (_ surfaceId: String, _ path: String, _ value: A2UIValue) -> Void

    private var effectivePath: String {
        node.bindPath ?? "/_ui/\(node.id)"
    }

    private var textBinding: Binding<String> {
        Binding(
            get: {
                A2UIJSONPointer.get(effectivePath, in: surface.dataModel)?.stringValue
                    ?? node.defaultValue?.stringValue
                    ?? ""
            },
            set: { newValue in
                onUpdateData(surface.id, effectivePath, .string(newValue))
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let labelText = node.label?.resolveString(in: surface.dataModel), !labelText.isEmpty {
                Text(labelText)
                    .safapiFont(.small, weight: .medium)
                    .foregroundStyle(SafaPiTheme.muted)
            }
            if node.multiline {
                ZStack(alignment: .topLeading) {
                    if textBinding.wrappedValue.isEmpty, let placeholder = node.placeholder, !placeholder.isEmpty {
                        Text(placeholder)
                            .safapiFont(.small)
                            .foregroundStyle(SafaPiTheme.muted.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: textBinding)
                        .scrollContentBackground(.hidden)
                        .safapiFont(.body)
                        .padding(4)
                        .frame(minHeight: 62, maxHeight: 96)
                }
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(SafaPiTheme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(SafaPiTheme.line, lineWidth: 1)
                )
            } else {
                TextField(
                    node.placeholder ?? L10n.t("请输入…", "Enter value…", lang),
                    text: textBinding
                )
                .textFieldStyle(.roundedBorder)
                .safapiFont(.body)
            }
        }
    }
}

private struct A2UICheckBoxView: View {
    let node: A2UIComponentNode
    let surface: A2UISurface
    let onUpdateData: (_ surfaceId: String, _ path: String, _ value: A2UIValue) -> Void

    private var effectivePath: String {
        node.bindPath ?? "/_ui/\(node.id)"
    }

    private var boolBinding: Binding<Bool> {
        Binding(
            get: {
                A2UIJSONPointer.get(effectivePath, in: surface.dataModel)?.boolValue
                    ?? node.defaultValue?.boolValue
                    ?? false
            },
            set: { newValue in
                onUpdateData(surface.id, effectivePath, .bool(newValue))
            }
        )
    }

    var body: some View {
        let labelText = node.label?.resolveString(in: surface.dataModel)
            ?? node.text?.resolveString(in: surface.dataModel)
            ?? node.id
        Toggle(isOn: boolBinding) {
            Text(labelText)
                .safapiFont(.body)
                .foregroundStyle(SafaPiTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
    }
}

private struct A2UIChoicePickerView: View {
    let node: A2UIComponentNode
    let surface: A2UISurface
    let onUpdateData: (_ surfaceId: String, _ path: String, _ value: A2UIValue) -> Void

    private var effectivePath: String {
        node.bindPath ?? "/_ui/\(node.id)"
    }

    private var selectedValues: Set<String> {
        let val = A2UIJSONPointer.get(effectivePath, in: surface.dataModel) ?? node.defaultValue
        return Set(val?.stringArrayValue ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let labelText = node.label?.resolveString(in: surface.dataModel), !labelText.isEmpty {
                Text(labelText)
                    .safapiFont(.small, weight: .medium)
                    .foregroundStyle(SafaPiTheme.muted)
            }
            let current = selectedValues
            VStack(alignment: .leading, spacing: 4) {
                ForEach(node.options, id: \.value) { option in
                    let isSelected = current.contains(option.value)
                    let title = option.label.resolveString(in: surface.dataModel) ?? option.value
                    Button {
                        toggleSelection(option.value, current: current)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: iconName(isSelected: isSelected))
                                .font(.system(size: 12))
                                .foregroundStyle(isSelected ? SafaPiTheme.accent : SafaPiTheme.muted)
                            Text(title)
                                .safapiFont(.small, weight: isSelected ? .semibold : .regular)
                                .foregroundStyle(SafaPiTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? SafaPiTheme.accent.opacity(0.11) : SafaPiTheme.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(isSelected ? SafaPiTheme.accent.opacity(0.45) : SafaPiTheme.line, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func iconName(isSelected: Bool) -> String {
        if node.multiSelect {
            return isSelected ? "checkmark.square.fill" : "square"
        }
        return isSelected ? "checkmark.circle.fill" : "circle"
    }

    private func toggleSelection(_ optionValue: String, current: Set<String>) {
        if node.multiSelect {
            var next = current
            if next.contains(optionValue) {
                next.remove(optionValue)
            } else {
                next.insert(optionValue)
            }
            let ordered = node.options.map(\.value).filter { next.contains($0) }
            onUpdateData(surface.id, effectivePath, .array(ordered.map { .string($0) }))
        } else {
            onUpdateData(surface.id, effectivePath, .string(optionValue))
        }
    }
}

private struct A2UISliderView: View {
    let node: A2UIComponentNode
    let surface: A2UISurface
    let onUpdateData: (_ surfaceId: String, _ path: String, _ value: A2UIValue) -> Void

    private var effectivePath: String {
        node.bindPath ?? "/_ui/\(node.id)"
    }

    private var bounds: ClosedRange<Double> {
        let low = node.minValue ?? 0
        let high = max(low + 0.001, node.maxValue ?? 100)
        return low...high
    }

    private var numericBinding: Binding<Double> {
        Binding(
            get: {
                let raw = A2UIJSONPointer.get(effectivePath, in: surface.dataModel)?.doubleValue
                    ?? node.defaultValue?.doubleValue
                    ?? bounds.lowerBound
                return min(bounds.upperBound, max(bounds.lowerBound, raw))
            },
            set: { newValue in
                onUpdateData(surface.id, effectivePath, .number(newValue))
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                if let labelText = node.label?.resolveString(in: surface.dataModel), !labelText.isEmpty {
                    Text(labelText)
                        .safapiFont(.small, weight: .medium)
                        .foregroundStyle(SafaPiTheme.muted)
                }
                Spacer()
                Text(formattedValue(numericBinding.wrappedValue))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(SafaPiTheme.accent)
            }
            if let step = node.step, step > 0 {
                Slider(value: numericBinding, in: bounds, step: step)
            } else {
                Slider(value: numericBinding, in: bounds)
            }
        }
    }

    private func formattedValue(_ val: Double) -> String {
        if val.rounded() == val, abs(val) < 1e9 {
            return String(Int64(val))
        }
        return String(format: "%.2g", val)
    }
}
