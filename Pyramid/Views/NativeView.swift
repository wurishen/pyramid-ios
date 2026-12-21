import SwiftUI
import Combine

// P10: Native IR → SwiftUI 原生视图渲染器（端到端闭环）。
// P10 收口：`AnimationIR.trigger`（onPathChange / onAction）经
// `AnimationTriggerCoordinator` 反向调度 —— 状态变化 / action 成功后 token bump，
// `TriggeredAnimModifier` 以 from→to 重放 SwiftUI 原生动画。

/// NativeIRNode → SwiftUI 视图渲染入口。
struct NativeView: View {
    let node: NativeIRNode
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var scale: CGFloat = 1.0

    var body: some View {
        if let store = variableStore, let sid = sessionId {
            NativeAnimationScope(node: node, store: store, sessionId: sid, scale: scale)
        } else {
            NodeRenderer(node: node,
                        variableStore: variableStore,
                        sessionId: sessionId,
                        scale: scale)
        }
    }
}

/// 有状态渲染作用域：创建协调器、订阅 VariableStore（Combine sink + 异步一拍，
/// 因为 objectWillChange 在 mutation **前**发出）、把 token 注入整棵渲染树。
private struct NativeAnimationScope: View {
    let node: NativeIRNode
    @ObservedObject var store: VariableStore
    let sessionId: UUID
    let scale: CGFloat

    @StateObject private var coordinator = AnimationTriggerCoordinator()
    @State private var subscription: AnyCancellable?

    var body: some View {
        NodeRenderer(node: node,
                    variableStore: store,
                    sessionId: sessionId,
                    coordinator: coordinator,
                    scale: scale)
            .onAppear {
                coordinator.watch(NativeIRAnimationPlanner.collect(in: node),
                                  initialTree: store.raw(forSession: sessionId))
                subscribeIfNeeded()
            }
            .onChange(of: node) { updatedNode in
                coordinator.watch(NativeIRAnimationPlanner.collect(in: updatedNode),
                                  initialTree: store.raw(forSession: sessionId))
            }
            .onChange(of: sessionId) { updatedSessionId in
                coordinator.watch(NativeIRAnimationPlanner.collect(in: node),
                                  initialTree: store.raw(forSession: updatedSessionId))
                subscription?.cancel()
                subscription = nil
                subscribeIfNeeded()
            }
    }

    private func subscribeIfNeeded() {
        guard subscription == nil else { return }
        subscription = store.didChange
            .filter { $0.sessionId == sessionId }
            .receive(on: DispatchQueue.main)
            .sink { change in
                coordinator.storeDidChange(tree: change.tree)
            }
    }
}

// MARK: - 递归节点渲染器
private struct NodeRenderer: View {
    let node: NativeIRNode
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var coordinator: AnimationTriggerCoordinator? = nil
    var scale: CGFloat = 1.0

    private var currentTree: JSONValue {
        guard let store = variableStore, let sid = sessionId else { return .object([:]) }
        return store.raw(forSession: sid)
    }

    var body: some View {
        StoreObserver(store: variableStore) { render(node) }
    }

    private func render(_ node: NativeIRNode) -> AnyView {
        switch node {
        case .text(let content):
            return AnyView(TextView(content: content, scale: scale))
        case .number(let value, let label):
            return AnyView(NumberView(value: value, label: label, scale: scale))
        case .progress(let label, let value, let max):
            return AnyView(NatProgressView(label: label, value: value, max: max, scale: scale))
        case .field(let label, let value):
            return AnyView(NatFieldView(label: label, value: value, scale: scale))
        case .list(let items):
            return AnyView(NatListView(items: items, variableStore: variableStore,
                                      sessionId: sessionId,
                                      coordinator: coordinator,
                                      scale: scale))
        case .container(let title, let children, let animation):
            return AnyView(NatContainerView(title: title, children: children,
                                            animation: animation,
                                            variableStore: variableStore,
                                            sessionId: sessionId,
                                            coordinator: coordinator,
                                            scale: scale))
        case .styledContainer(let tag, let classNames, let style, let children):
            // P12: CSS display:flex / direction / gap / alignment → 原生 HStack/VStack。
            let groups = NativeIRAnimationPlanner.group(children)
            let childViews = groups.map { group in
                AnyView(NatAnimGroupView(group: group,
                                         variableStore: variableStore,
                                         sessionId: sessionId,
                                         coordinator: coordinator,
                                         scale: scale))
            }
            return AnyView(StyledContainerView(tag: tag, classNames: classNames, style: style, scale: scale) {
                StyledChildrenLayoutView(children: childViews, style: style, scale: scale)
            })
        case .boundText(let segments):
            let text = MacroRenderer.render(segments: segments, tree: currentTree)
            return AnyView(TextView(content: text, scale: scale))
        case .branch(let condition, let whenTrue, let whenFalse):
            let isTrue = condition.evaluate(in: currentTree)
            let active = isTrue ? whenTrue : whenFalse
            return AnyView(NatBranchView(activeBranch: active, isTrue: isTrue,
                                        variableStore: variableStore,
                                        sessionId: sessionId,
                                        coordinator: coordinator,
                                        scale: scale))
        case .button(let label, let action):
            return AnyView(NatButtonView(label: label, action: action,
                                        variableStore: variableStore,
                                        sessionId: sessionId,
                                        coordinator: coordinator,
                                        scale: scale))
        case .textInput(let label, let path, let placeholder):
            return AnyView(NatInputView(label: label, path: path, placeholder: placeholder,
                                       variableStore: variableStore,
                                       sessionId: sessionId,
                                       coordinator: coordinator,
                                       scale: scale))
        case .selection(let label, let path, let options):
            return AnyView(NatSelectionView(label: label, path: path, options: options,
                                           variableStore: variableStore,
                                           sessionId: sessionId,
                                           coordinator: coordinator,
                                           scale: scale))
        case .image(let src, let alt):
            return AnyView(NatImageView(src: src, alt: alt, scale: scale))
        case .link(let label, let href):
            return AnyView(NatLinkView(label: label, href: href, scale: scale))
        case .externalResource(let resource):
            return AnyView(NatExternalResourceView(resource: resource, scale: scale))
        case .scriptPlaceholder(let raw, _):
            return AnyView(NatScriptPlaceholderView(hint: raw, scale: scale))
        case .animation(let anim):
            // P10 收口：sidecar 元数据节点本身不可视；动画意图已由
            // NativeIRAnimationPlanner.group 归附到同级下一个兄弟。
            // 与 MessageCard 的 htmlAnimation 处理同构 —— EmptyView + 保真标注。
            return AnyView(EmptyView().modifier(AnimationSidecarModifier(anim: anim)))
        }
    }
}

// MARK: - CSS flex layout
/// 用 SwiftUI 原生布局呈现常见 CSS flex 容器；不依赖 WebView 或浏览器布局。
private struct StyledChildrenLayoutView: View {
    let children: [AnyView]
    let style: CSSStyleDeclaration
    let scale: CGFloat

    private var display: CSSDisplay? {
        firstValue { if case .display(let value) = $0 { return value }; return nil }
    }

    private var direction: CSSFlexDirection {
        firstValue { if case .flexDirection(let value) = $0 { return value }; return nil } ?? .column
    }

    private var justify: CSSJustify {
        firstValue { if case .justifyContent(let value) = $0 { return value }; return nil } ?? .flexStart
    }

    private var align: CSSAlign {
        firstValue { if case .alignItems(let value) = $0 { return value }; return nil } ?? .stretch
    }

    private var gap: CGFloat {
        guard let pair: (Double, CSSLengthUnit) = firstValue({
            if case .gap(let value, let unit) = $0 { return (value, unit) }; return nil
        }) else { return 6 * scale }
        switch pair.1 {
        case .px, .none: return CGFloat(pair.0) * scale
        case .pt: return CGFloat(pair.0) * 1.25 * scale
        case .em, .rem: return CGFloat(pair.0) * 14 * scale
        case .percent: return 0
        }
    }

    /// CSS Grid 的基础列映射：支持 repeat(N, ...) 与明确列轨道列表。
    /// auto-fit/auto-fill 和 minmax 的完整尺寸算法暂不模拟，未知语法保留在 CSS IR。
    private var gridColumnCount: Int {
        guard let raw = style.declarations.last(where: {
            $0.property == "grid-template-columns"
        })?.value else { return 2 }

        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("repeat("), let close = value.firstIndex(of: ")") {
            let arguments = value[value.index(value.startIndex, offsetBy: 7)..<close]
            if let comma = arguments.firstIndex(of: ",") {
                let countText = arguments[..<comma].trimmingCharacters(in: .whitespaces)
                if let count = Int(countText), count > 0 {
                    return min(count, 12)
                }
            }
        }

        var depth = 0
        var tracks = 0
        var inTrack = false
        for character in value {
            if character == "(" { depth += 1 }
            if character == ")" { depth = max(0, depth - 1) }
            if character.isWhitespace && depth == 0 {
                if inTrack { tracks += 1; inTrack = false }
            } else {
                inTrack = true
            }
        }
        if inTrack { tracks += 1 }
        return min(max(tracks, 1), 12)
    }

    private var isRow: Bool {
        direction == .row || direction == .rowReverse
    }

    private var isReversed: Bool {
        direction == .rowReverse || direction == .columnReverse
    }

    private var orderedChildren: [AnyView] {
        isReversed ? Array(children.reversed()) : children
    }

    var body: some View {
        Group {
            if display == .grid {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: gap),
                        count: gridColumnCount
                    ),
                    alignment: .leading,
                    spacing: gap
                ) {
                    ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                        child
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if display == .flex {
                if isRow {
                    HStack(alignment: rowAlignment, spacing: distributed ? 0 : gap) {
                        axisContent
                    }
                    .frame(maxWidth: .infinity, alignment: rowFrameAlignment)
                } else {
                    VStack(alignment: columnAlignment, spacing: distributed ? 0 : gap) {
                        axisContent
                    }
                    .frame(maxWidth: .infinity, alignment: columnFrameAlignment)
                }
            } else {
                VStack(alignment: .leading, spacing: gap) {
                    ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                        child
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var axisContent: some View {
        if justify == .flexEnd || justify == .center || justify == .spaceAround || justify == .spaceEvenly {
            Spacer(minLength: 0)
        }

        ForEach(Array(orderedChildren.enumerated()), id: \.offset) { index, child in
            if isRow && align == .stretch {
                child.frame(maxHeight: .infinity)
            } else if !isRow && align == .stretch {
                child.frame(maxWidth: .infinity)
            } else {
                child
            }

            if justify == .spaceBetween || justify == .spaceAround || justify == .spaceEvenly,
               index < orderedChildren.count - 1 {
                Spacer(minLength: 0)
            }
        }

        if justify == .center || justify == .spaceAround || justify == .spaceEvenly {
            Spacer(minLength: 0)
        }
    }

    private var distributed: Bool {
        justify == .spaceBetween || justify == .spaceAround || justify == .spaceEvenly
    }

    private var rowAlignment: VerticalAlignment {
        switch align {
        case .flexStart: return .top
        case .flexEnd: return .bottom
        case .center, .stretch: return .center
        case .baseline: return .firstTextBaseline
        }
    }

    private var columnAlignment: HorizontalAlignment {
        switch align {
        case .flexStart: return .leading
        case .flexEnd: return .trailing
        case .center, .stretch, .baseline: return .center
        }
    }

    private var rowFrameAlignment: Alignment {
        switch justify {
        case .flexEnd: return .trailing
        case .center: return .center
        default: return .leading
        }
    }

    private var columnFrameAlignment: Alignment {
        switch align {
        case .flexEnd: return .trailing
        case .center: return .center
        default: return .leading
        }
    }

    private func firstValue<T>(_ resolve: (CSSResolvedValue) -> T?) -> T? {
        for declaration in style.declarations {
            if let resolved = declaration.resolved, let value = resolve(resolved) {
                return value
            }
        }
        return nil
    }
}

// MARK: - VariableStore 订阅
private struct StoreObserver<Content: View>: View {
    let store: VariableStore?
    let content: () -> Content

    var body: some View {
        if let store = store {
            ObservedPassthrough(store: store, content: content)
        } else {
            content()
        }
    }
}

private struct ObservedPassthrough<Content: View>: View {
    @ObservedObject var store: VariableStore
    let content: () -> Content
    var body: some View { content() }
}

// MARK: - Batch 1: 纯展示 view（无状态、无 action）
private struct TextView: View {
    let content: String
    let scale: CGFloat
    var body: some View {
        Text(content)
            .font(.system(size: 15 * scale))
            .textSelection(.enabled)
    }
}

private struct NumberView: View {
    let value: Double
    let label: String?
    let scale: CGFloat
    var body: some View {
        HStack(spacing: 6) {
            Text("\(Int(value))")
                .font(.system(size: 18 * scale, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.accentColor)
            if let label = label {
                Text(label)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct NatProgressView: View {
    let label: String
    let value: Double
    let max: Double?
    let scale: CGFloat
    var body: some View {
        let total = max ?? 100
        let fraction = total > 0 ? min(value / total, 1.0) : 0
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .font(.system(size: 13 * scale, weight: .medium))
                Spacer()
                Text("\(Int(value))/\(Int(total))")
                    .font(.system(size: 12 * scale).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: value, total: total)
                .progressViewStyle(.linear)
        }
    }
}

private struct NatFieldView: View {
    let label: String
    let value: String
    let scale: CGFloat
    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 13 * scale, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14 * scale))
                .textSelection(.enabled)
        }
    }
}

// MARK: - Batch 2: 占位 view（image / link / external / scriptPlaceholder）
private struct NatImageView: View {
    let src: String
    let alt: String?
    let scale: CGFloat
    var body: some View {
        Text(alt ?? src)
            .font(.system(size: 13 * scale))
            .foregroundStyle(.secondary)
    }
}

private struct NatLinkView: View {
    let label: String
    let href: String
    let scale: CGFloat
    var body: some View {
        Text(label)
            .font(.system(size: 14 * scale))
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel(href)
    }
}

private struct NatExternalResourceView: View {
    let resource: ExternalResourceIR
    let scale: CGFloat
    var body: some View {
        Text("[ext:\(resource.kind.rawValue)] \(resource.url)")
            .font(.system(size: 12 * scale))
            .foregroundStyle(.secondary)
    }
}

private struct NatScriptPlaceholderView: View {
    let hint: String
    let scale: CGFloat
    var body: some View {
        Text("[placeholder] \(hint)")
            .font(.system(size: 11 * scale))
            .foregroundStyle(.tertiary)
    }
}

// MARK: - Batch 3: 交互 view（button / input / select）
private struct NatButtonView: View {
    let label: String
    let action: NativeAction
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var coordinator: AnimationTriggerCoordinator? = nil
    let scale: CGFloat

    @State private var dispatchToken: Int = 0

    var body: some View {
        Button {
            guard let store = variableStore, let sid = sessionId else { return }
            let dispatcher = NativeActionDispatcher()
            guard let ops = dispatcher.patches(
                for: action,
                currentTree: store.raw(forSession: sid)
            ) else { return }
            do {
                try store.apply(ops, to: sid)
            } catch {
                return
            }
            // P10 收口：action 成功落库 → 通知协调器（path 变化另由 storeDidChange 捕获）。
            coordinator?.fire(action)
            dispatchToken = dispatchToken &+ 1
        } label: {
            Label(label, systemImage: "hand.tap")
                .font(.system(size: 14 * scale, weight: .medium))
        }
        .buttonStyle(.bordered)
        .tint(.accentColor)
        .padding(.vertical, 2)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: dispatchToken)
    }
}

private struct NatInputView: View {
    let label: String?
    let path: String
    let placeholder: String?
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var coordinator: AnimationTriggerCoordinator? = nil
    let scale: CGFloat

    @State private var draft: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            if let label = label {
                Text(label)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6 * scale) {
                TextField(placeholder ?? "",
                          text: Binding<String>(
                            get: { draft.isEmpty ? currentValueText : draft },
                            set: { draft = $0 }
                          ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15 * scale))
                Button("提交") {
                    let text = draft.isEmpty ? currentValueText : draft
                    applyValue(.string(text))
                    draft = ""
                }
                .buttonStyle(.bordered)
                .font(.system(size: 13 * scale, weight: .medium))
            }
        }
        .padding(.vertical, 2)
    }

    private var currentValueText: String {
        guard let store = variableStore, let sid = sessionId,
              let v = NativeActionDispatcher().value(at: path, in: store.raw(forSession: sid)),
              case let .string(s) = v else {
            return ""
        }
        return s
    }

    private func applyValue(_ v: JSONValue) {
        guard let store = variableStore, let sid = sessionId else { return }
        let dispatcher = NativeActionDispatcher()
        guard let ops = dispatcher.patches(
            for: .updateVariable(path: path, value: v),
            currentTree: store.raw(forSession: sid)
        ) else { return }
        do {
            try store.apply(ops, to: sid)
        } catch {
            return
        }
        coordinator?.fire(.updateVariable(path: path, value: v))
    }
}

private struct NatSelectionView: View {
    let label: String?
    let path: String
    let options: [NativeControlOption]
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var coordinator: AnimationTriggerCoordinator? = nil
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            if let label = label {
                Text(label)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary)
            }
            Menu {
                ForEach(options, id: \.value) { option in
                    Button(option.label ?? option.value) {
                        applyValue(.string(option.value))
                    }
                }
            } label: {
                Label(currentLabel, systemImage: "chevron.up.chevron.down")
                    .font(.system(size: 14 * scale, weight: .medium))
            }
        }
        .padding(.vertical, 2)
    }

    private var currentValueText: String {
        guard let store = variableStore, let sid = sessionId,
              let v = NativeActionDispatcher().value(at: path, in: store.raw(forSession: sid)),
              case let .string(s) = v else {
            return ""
        }
        return s
    }

    private var currentLabel: String {
        let current = currentValueText
        if !current.isEmpty {
            return options.first(where: { $0.value == current })?.label ?? current
        }
        return label ?? "选择"
    }

    private func applyValue(_ v: JSONValue) {
        guard let store = variableStore, let sid = sessionId else { return }
        let dispatcher = NativeActionDispatcher()
        guard let ops = dispatcher.patches(
            for: .updateVariable(path: path, value: v),
            currentTree: store.raw(forSession: sid)
        ) else { return }
        do {
            try store.apply(ops, to: sid)
        } catch {
            return
        }
        coordinator?.fire(.updateVariable(path: path, value: v))
    }
}

// MARK: - Batch 4: 容器 / 列表 / 分支（递归 + 动画 modifier）

/// 把一个同级分组（节点 + 归附动画）渲染出来：先递归渲染节点，再按顺序叠
/// `TriggeredAnimModifier`（token 来自协调器；onAppear/onDisappear 无 token → 跳过）。
private struct NatAnimGroupView: View {
    let group: NativeIRAnimationPlanner.SiblingGroup
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var coordinator: AnimationTriggerCoordinator? = nil
    let scale: CGFloat

    var body: some View {
        var view = AnyView(NodeRenderer(node: group.node,
                                        variableStore: variableStore,
                                        sessionId: sessionId,
                                        coordinator: coordinator,
                                        scale: scale))
        if let coord = coordinator {
            for anim in group.animations {
                view = AnyView(view.modifier(
                    TriggeredAnimModifier(anim: anim, token: coord.token(for: anim.trigger))
                ))
            }
        }
        return view
    }
}

private struct NatListView: View {
    let items: [NativeIRNode]
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var coordinator: AnimationTriggerCoordinator? = nil
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            ForEach(Array(NativeIRAnimationPlanner.group(items).enumerated()), id: \.offset) { _, group in
                NatAnimGroupView(group: group,
                                 variableStore: variableStore,
                                 sessionId: sessionId,
                                 coordinator: coordinator,
                                 scale: scale)
            }
        }
    }
}

private struct NatContainerView: View {
    let title: String
    let children: [NativeIRNode]
    let animation: NativeAnimation?
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var coordinator: AnimationTriggerCoordinator? = nil
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            if !title.isEmpty {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(NativeIRAnimationPlanner.group(children).enumerated()), id: \.offset) { _, group in
                NatAnimGroupView(group: group,
                                 variableStore: variableStore,
                                 sessionId: sessionId,
                                 coordinator: coordinator,
                                 scale: scale)
            }
        }
        .padding(.horizontal, 12 * scale)
        .padding(.vertical, 10 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemGray6),
                    in: RoundedRectangle(cornerRadius: 10 * scale))
        .overlay(
            RoundedRectangle(cornerRadius: 10 * scale)
                .stroke(Color(.systemGray4), lineWidth: 0.5)
        )
        .modifier(NatContainerAnimationModifier(animation: animation))
    }
}

/// 容器级 NativeAnimation → SwiftUI `.transition`。
private struct NatContainerAnimationModifier: ViewModifier {
    let animation: NativeAnimation?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let animation = animation {
            switch animation.kind {
            case .fade:
                content.transition(.opacity)
            case .slide:
                content.transition(.move(edge: .leading).combined(with: .opacity))
            case .scale:
                content.transition(.scale.combined(with: .opacity))
            case .transition:
                content.transition(.opacity)
            }
        } else {
            content
        }
    }
}

private struct NatBranchView: View {
    let activeBranch: [NativeIRNode]
    let isTrue: Bool
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var coordinator: AnimationTriggerCoordinator? = nil
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            ForEach(Array(NativeIRAnimationPlanner.group(activeBranch).enumerated()), id: \.offset) { _, group in
                NatAnimGroupView(group: group,
                                 variableStore: variableStore,
                                 sessionId: sessionId,
                                 coordinator: coordinator,
                                 scale: scale)
            }
        }
        .id(isTrue)
        .transition(.opacity.combined(with: .move(edge: .top)))
        .animation(.easeInOut(duration: 0.25), value: isTrue)
    }
}

// MARK: - P10 收口：trigger → SwiftUI 动画重放

/// 把一条 AnimationIR 挂到视图上：token 变化（watched path 值变化 / action key 命中）
/// 时以 from→to 重放。静态稳态值是 `to`（与 CSS transition 停在终态一致）；
/// `.onAppear` / `.onDisappear` 不经此 modifier（由 transition 语义承担）。
private struct TriggeredAnimModifier: ViewModifier {
    let anim: AnimationIR
    let token: AnyHashable?

    @State private var value: Double

    init(anim: AnimationIR, token: AnyHashable?) {
        self.anim = anim
        self.token = token
        let initialValue = anim.trigger == .onAppear ? anim.from : anim.to
        _value = State(initialValue: initialValue)
    }

    func body(content: Content) -> some View {
        Group {
            switch anim.property {
            case .opacity:
                content.opacity(CGFloat(value))
            case .scale:
                content.scaleEffect(CGFloat(value), anchor: .center)
            case .scaleX:
                content.scaleEffect(x: CGFloat(value), y: 1, anchor: .center)
            case .scaleY:
                content.scaleEffect(x: 1, y: CGFloat(value), anchor: .center)
            case .offsetX:
                content.offset(x: CGFloat(value))
            case .offsetY:
                content.offset(y: CGFloat(value))
            case .rotation:
                content.rotationEffect(.degrees(value))
            }
        }
        .onChange(of: token) { newToken in
            guard newToken != nil else { return }
            switch anim.trigger {
            case .onPathChange, .onAction:
                replay()
            case .onAppear, .onDisappear:
                break
            }
        }
        .onAppear {
            guard anim.trigger == .onAppear else { return }
            // 初始状态就是 from；在视图挂载后动画到终态。
            DispatchQueue.main.async {
                withAnimation(AnimationRenderer.swiftUIAnimation(anim)) {
                    value = anim.to
                }
            }
        }
    }

    private func replay() {
        // 先无动画归位 from，再按 IR 曲线动画到 to —— 形成 from→to 重放。
        // 两步分开 runloop：同一事务里连续赋值会被 SwiftUI 合并、看不到起点。
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) { value = anim.from }
        DispatchQueue.main.async {
            withAnimation(AnimationRenderer.swiftUIAnimation(anim)) {
                value = anim.to
            }
        }
    }
}