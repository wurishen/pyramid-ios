import SwiftUI

/// 酒馆式「回复视窗」：每条消息是一张完整卡片，不再使用 iMessage 左右气泡布局。
///
/// 卡片组成（自上而下）：
/// - 头部：头像 + 角色名 / 用户名 + 楼层号 + 时间戳（用户 / 助手视觉区分）
/// - 思维链（助手）：`<think>` 块剥离后以左上角小折叠块展示，默认收起
/// - 正文：渲染后的内容（MarkdownTextView），不自动折叠
///
/// 渲染管线仅作用于展示层：`RenderEngine.render(raw:context:)`（显示用正则 + 隐藏标签剥离 + RenderNode 解析）
/// → `MarkdownTextView(text:)` 块级 Markdown 排版。原始 `message.content` 始终保留，
/// 复制 / 编辑 / 重新生成 / 发送 API 一律使用原文（参见 `liveContent` 注释）。
struct MessageCard: View {
    let message: ChatMessage
    /// 流式期间外部传入的实时内容；非 nil 时用它渲染（覆盖 message.content）。
    /// 只有 id == viewModel.streamingMessageID 的那条卡片会拿到非 nil。
    var liveContent: String? = nil
    var floorNumber: Int = 0
    var isSending = false
    var compact = false
    var showTimestamp = false
    var showAvatar = false
    /// 当前会话绑定的角色（用于取头像 / 名字）；nil 时助手按系统角色渲染。
    var character: Character? = nil
    var userAvatarData: Data? = nil
    var preset: Preset? = nil
    var settings: AppSettings
    var displayRegexes: [DisplayRegex] = []
    /// P3 native transpile：会话级 MVU 变量存储 + sessionId，二者必须同时给出。
    /// nil 表示纯渲染（fixture / 单测场景）。
    var variableStore: VariableStore? = nil
    var sessionId: UUID? = nil
    var onCopy: () -> Void = {}
    var onEdit: () -> Void = {}
    var onRegenerate: () -> Void = {}
    var onDelete: () -> Void = {}
    var onToggleInclude: () -> Void = {}

    @State private var showRenderInspector = false

    var body: some View {
        let isUser = message.role == .user
        let displayName: String = {
            if isUser { return "我" }
            if let c = character, !c.name.isEmpty { return c.name }
            return "助手"
        }()
        let avatarData: Data? = isUser ? userAvatarData : character?.avatarData
        let raw = liveContent ?? message.content
        // 思维链提取：助手消息把 <think> 块剥成折叠块；流式中未闭合 → 「思考中…」。
        let thinking: ThinkingParser.Result? =
            isUser ? nil : ThinkingParser.parse(raw, tags: settings.hideTags)
        // 界面整体缩放档位（来自 AppSettings.uiScale.factor）。
        // 与「紧凑模式」叠加：先按 scale 调基准，再叠加紧凑模式的间距减项。
        let scale = settings.uiScale.factor
        // 通过 RenderEngine 加工：raw 永不被修改，每次都从 raw 重新计算。
        // 同一 (raw, context) → 相同 Result；context 改变 → SwiftUI 自动重绘。
        let context = RenderEngine.Context(
            isAssistant: message.role == .assistant,
            presetDisplayRegexIds: preset?.displayRegexIds ?? [],
            allDisplayRegexes: displayRegexes,
            hideTagStripEnabled: settings.hideTagStripEnabled,
            hideTags: settings.hideTags,
            markdownEnabled: preset?.enableMarkdown ?? settings.enableMarkdown,
            variableStore: variableStore,
            sessionId: sessionId
        )
        let result = RenderEngine.render(raw: thinking?.body ?? raw, context: context)

        VStack(alignment: .leading, spacing: 6 * scale) {
            headerRow(
                isUser: isUser,
                displayName: displayName,
                avatarData: avatarData,
                scale: scale
            )
            if let t = thinking, t.thinking != nil || t.isIncomplete {
                ThinkingBlockView(
                    text: t.thinking ?? "",
                    incomplete: t.isIncomplete,
                    streaming: liveContent != nil,
                    scale: scale
                )
            }
            contentCard(isUser: isUser, raw: raw, tree: result.tree, scale: scale)
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .padding(.horizontal, 12 * scale)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.5) {
            showRenderInspector = true
        }
        .sheet(isPresented: $showRenderInspector) {
            RenderInspectorView(raw: raw, result: result, context: context)
        }
    }

    // MARK: - 头部

    @ViewBuilder
    private func headerRow(isUser: Bool, displayName: String, avatarData: Data?, scale: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 8 * scale) {
            if isUser {
                // 用户：时间靠左、楼层靠左、name 靠右；头像在最右
                Spacer(minLength: 0)
                metaTrailing(isUser: isUser, scale: scale)
                Text(displayName)
                    .font(.system(size: 12 * scale, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                if showAvatar {
                    AvatarView(imageData: avatarData, name: displayName, size: 28 * scale)
                } else {
                    Spacer().frame(width: 28 * scale)
                }
            } else {
                // 助手：头像在最左、name 紧随其后，时间 / 楼层靠右
                if showAvatar {
                    AvatarView(imageData: avatarData, name: displayName, size: 28 * scale)
                } else {
                    Spacer().frame(width: 28 * scale)
                }
                Text(displayName)
                    .font(.system(size: 12 * scale, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                metaTrailing(isUser: isUser, scale: scale)
            }
        }
    }

    @ViewBuilder
    private func metaTrailing(isUser: Bool, scale: CGFloat) -> some View {
        HStack(spacing: 6 * scale) {
            if !message.isIncluded {
                Text("已排除")
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6 * scale)
                    .padding(.vertical, 2 * scale)
                    .background(Color(.systemGray5), in: Capsule())
                    .overlay(
                        Capsule().stroke(Color(.systemGray3), lineWidth: 0.5)
                    )
            }
            Text("#\(floorNumber)")
                .font(.system(size: 11 * scale, design: .monospaced))
                .foregroundStyle(.tertiary)
            if showTimestamp, let createdAt = message.createdAt {
                Text(createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 正文卡片

    @ViewBuilder
    private func contentCard(isUser: Bool, raw: String, tree: RenderTree, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            bodyContent(tree: tree, isUser: isUser, scale: scale)
            if let createdAt = message.createdAt, showTimestamp, isUser {
                Text(createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12 * scale)
        .padding(.vertical, (compact ? 6 : 10) * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isUser ? Color.accentColor.opacity(0.12) : Color(.systemGray6))
        .overlay(
            RoundedRectangle(cornerRadius: 12 * scale)
                .stroke(isUser ? Color.accentColor.opacity(0.35) : Color(.systemGray4), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12 * scale))
        .contextMenu { contextMenuButtons(isUser: isUser) }
    }

    @ViewBuilder
    private func bodyContent(tree: RenderTree, isUser: Bool, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            ForEach(Array(tree.nodes.enumerated()), id: \.offset) { _, node in
                renderNode(node, scale: scale)
            }
        }
    }

    @ViewBuilder
    private func renderNode(_ node: RenderNode, scale: CGFloat) -> some View {
        switch node {
        case let .text(text):
            textNodeView(text, scale: scale)
        case let .status(hp, affection):
            // .status 节点不受折叠影响；视觉上本身是一个紧凑面板。
            // 单独 .scaleEffect 而不是改内部字面量，让面板整体放大。
            StatusView(hp: hp, affection: affection)
                .scaleEffect(scale, anchor: .topLeading)
        case let .dynamicEvent(type, title, body, raw):
            if settings.aiDynamicPerformanceEnabled {
                DynamicPerformanceCard(type: type, title: title, eventBody: body, scale: scale)
            } else {
                textNodeView(raw, scale: scale)
            }
        case let .statusFields(fields):
            // 通用 `<status>` 面板：HP / 好感度 / 金币 / 饱腹 等任意字段。HP 沿用颜色梯度。
            StatusFieldsView(fields: fields, scale: scale)
        case let .statusPlaceholder(statData):
            // P3 native transpile：`<StatusPlaceHolderImpl/>` → 直接走
            // `NativeDisplayModelProjector.project(statData:)` 把整棵 `JSONValue` 树
            // 投影成 `NativeDisplayModel`，再交给 `StatusPlaceholderView` 渲染。
            //
            // 整树投影（不拍平）的原因：拍平路径会把嵌套 group 压扁，丢失 section / group 等
            // 原语。树里有什么键就 emit 什么 block，**不**预置任何"时间/位置/选项"等固定栏目。
            // 显示层只消费 `NativeDisplayModel`；映射规则全部在 Projector / 文档里。
            let model = NativeDisplayModelProjector.project(statData: statData)
            StatusPlaceholderView(model: model, scale: scale)
        case let .deferredResidual(residual):
            DeferredResidualView(residual: residual, scale: scale)
        case let .nativeAction(label, action):
            nativeActionButton(label: label, action: action, scale: scale)
        case let .nativeControl(control):
            nativeControlView(control, scale: scale)
        case let .macroText(segments):
            // 宏绑定文本：解析产物对**当前**变量树求值。store 是 @ObservedObject ——
            // 任意交互 / patch 写入触发刷新 → 重算片段（不重新解析）→ 文本同步更新。
            // store 缺失（fixture）→ 空树求值，缺失变量回退原文，内容不丢。
            macroTextView(segments, scale: scale)
        case let .condition(node):
            // 条件分支：对当前变量树求值选支，递归渲染该分支的预解析节点。
            // store 变化 → 重算 → 分支自动切换（无需重发消息）。
            conditionBranchView(node, scale: scale)
        case let .variableUpdate(summary):
            // P3 native transpile：`<UpdateVariable>…</UpdateVariable>` 块 → 可折叠摘要。
            VariableUpdateView(summary: summary, scale: scale)
        case let .htmlContainer(children):
            // P8 HTML 容器：递归渲染子节点；不引入业务视觉（无 PhoneContainer / StatusContainer）。
            // 与 conditionBranchView 同款 —— `renderNode` 与本函数互相递归，
            // 用 AnyView 而非泛型 closure 避免 Release archive 触发无穷类型展开崩溃。
            htmlContainerView(children: children, scale: scale)
        case let .htmlImage(src, alt):
            // P8 通用图像：URL 记录在 IR，**不**自动下载；alt 作为 fallback 文本。
            HTMLImageView(src: src, alt: alt, scale: scale)
        case let .htmlLink(label, href):
            // P8 通用链接：URL 记录在 IR，**不**自动跳转；纯客户端提示。
            HTMLLinkView(label: label, href: href, scale: scale)
        case let .htmlScript(residual):
            // P8 不可执行脚本：原文折叠保留，绝不调用 JS 引擎。
            HTMLScriptView(residual: residual, scale: scale)
        case let .htmlExternalResource(ir):
            // P8 外部资源：URL 折叠提示，绝不下载。
            HTMLExternalResourceView(ir: ir, scale: scale)
        case let .htmlAnimation(anim):
            // P9 动画意图：本身不承载可视内容，renderer 把它当作下一个 concrete 节点的修饰信息。
            // 为避免丢失数据，先吞下；上层动画 modifier 由 htmlContainerView 等统一接管。
            // 具体转换见 HTMLContainerView / nativeActionButton —— 在那边触发 AnimationIR 的应用。
            EmptyView().modifier(AnimationSidecarModifier(anim: anim))
        case let .htmlStyled(tag, classNames, style, children):
            // P11 CSS-aware 容器：StyledContainerView 把 CSS 声明翻译成 SwiftUI 原生 modifier 链。
            htmlStyledView(tag: tag, classNames: classNames, style: style,
                           children: children, scale: scale)
        }
    }

    /// 宏绑定文本：对当前会话变量树求值后复用普通文本渲染。
    private func macroTextView(_ segments: [MacroSegment], scale: CGFloat) -> some View {
        textNodeView(
            MacroRenderer.render(segments: segments, tree: currentVariableTree),
            scale: scale
        )
    }

    /// 条件分支：对当前变量树求值选支，递归渲染分支内的预解析节点（可含嵌套条件）。
    /// 返回 `AnyView` 而非 `some View` —— 本函数与 renderNode 互相递归，
    /// 不透明类型会让 Release 全模块优化展开无穷类型（Debug 可过、Archive 崩）。
    private func conditionBranchView(_ node: NativeConditionNode, scale: CGFloat) -> AnyView {
        let (branch, _) = node.activeBranch(in: currentVariableTree)
        return AnyView(
            ForEach(Array(branch.enumerated()), id: \.offset) { _, sub in
                renderNode(sub, scale: scale)
            }
        )
    }

    private var currentVariableTree: JSONValue {
        guard let store = variableStore, let sid = sessionId else { return .object([:]) }
        return store.raw(forSession: sid)
    }

    /// P8 HTML 容器递归入口 —— 用 AnyView 包装 renderNode 调用，避免泛型递归导致的
    /// Release archive 类型展开崩溃（参见 conditionBranchView 注释）。
    private func htmlContainerView(children: [RenderNode], scale: CGFloat) -> AnyView {
        AnyView(
            HTMLContainerView(
                children: children,
                scale: scale,
                renderChild: { child in AnyView(renderNode(child, scale: scale)) }
            )
        )
    }

    /// P11 styled 容器递归入口 —— 同 htmlContainerView，外层套 StyledContainerView
    /// 应用 CSS 声明（颜色 / 背景 / padding / 圆角 / 阴影 / 字体 / transform 等）。
    private func htmlStyledView(tag: String, classNames: [String], style: CSSStyleDeclaration,
                                children: [RenderNode], scale: CGFloat) -> AnyView {
        AnyView(
            StyledContainerView(tag: tag, classNames: classNames, style: style, scale: scale) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    renderNode(child, scale: scale)
                }
            }
        )
    }

    @ViewBuilder
    private func textNodeView(_ text: String, scale: CGFloat) -> some View {
        Group {
            // 三态：预设 nil → 用全局；预设 Bool → 用预设。
            if markdownEnabled(settings: settings, preset: preset) {
                MarkdownTextView(text: text, uiScale: scale)
            } else {
                Text(text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.system(size: 17 * scale))
            }
        }
        .foregroundStyle(.primary)
    }

    /// `<NativeAction/>` 按钮：点击 → `NativeActionDispatcher` 算等价 patch →
    /// `VariableStore.apply` 持久化（触发 @Published 刷新 → 重渲染 → 新 Native IR）。
    /// store / sessionId 缺失（fixture 场景）或 action 不可执行 → 无操作，不崩溃。
    private func nativeActionButton(label: String, action: NativeAction, scale: CGFloat) -> some View {
        Button {
            guard let store = variableStore, let sid = sessionId else { return }
            let dispatcher = NativeActionDispatcher()
            guard let ops = dispatcher.patches(for: action, currentTree: store.raw(forSession: sid)) else {
                return
            }
            try? store.apply(ops, to: sid)
        } label: {
            Label(label, systemImage: "hand.tap")
                .font(.system(size: 14 * scale, weight: .medium))
        }
        .buttonStyle(.bordered)
        .tint(.accentColor)
        .padding(.vertical, 2)
    }

    /// 交互控件草稿：path → 输入框当前文本（仅 UI 会话态，不进消息数据）。
    @State private var inputDrafts: [String: String] = [:]

    /// `<NativeInput/>` / `<NativeSelect/>`：通用输入控件。
    /// 提交 / 选中 → 字符串值写入 VariableStore 的 JSON Pointer 路径 →
    /// @Published 刷新 → 重渲染 → 新 Native IR。**零业务语义**：
    /// 不解释字段名，选项集合完全来自角色卡数据。store 缺失（fixture）→ 只展示不可写。
    private func nativeControlView(_ control: NativeControl, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            if let label = control.label {
                Text(label)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary)
            }
            switch control.kind {
            case .input:
                HStack(spacing: 6 * scale) {
                    TextField(
                        control.placeholder ?? "",
                        text: Binding(
                            get: { inputDrafts[control.path] ?? currentValueText(at: control.path) },
                            set: { inputDrafts[control.path] = $0 }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15 * scale))
                    Button("提交") {
                        let draft = inputDrafts[control.path] ?? currentValueText(at: control.path)
                        applyControlValue(control.path, .string(draft))
                        inputDrafts[control.path] = nil
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 13 * scale, weight: .medium))
                }
            case .select:
                Menu {
                    ForEach(control.options, id: \.value) { option in
                        Button(option.label ?? option.value) {
                            applyControlValue(control.path, .string(option.value))
                        }
                    }
                } label: {
                    Label(currentSelectionLabel(control), systemImage: "chevron.up.chevron.down")
                        .font(.system(size: 14 * scale, weight: .medium))
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// 把字符串值写到指定 path（经 dispatcher 的 patch 语义，保持单一事实源）。
    private func applyControlValue(_ path: String, _ value: JSONValue) {
        guard let store = variableStore, let sid = sessionId else { return }
        let dispatcher = NativeActionDispatcher()
        guard let ops = dispatcher.patches(
            for: .updateVariable(path: path, value: value),
            currentTree: store.raw(forSession: sid)
        ) else { return }
        try? store.apply(ops, to: sid)
    }

    private func currentValueText(at path: String) -> String {
        guard let store = variableStore, let sid = sessionId,
              let v = NativeActionDispatcher().value(at: path, in: store.raw(forSession: sid)),
              case let .string(s) = v else {
            return ""
        }
        return s
    }

    private func currentSelectionLabel(_ control: NativeControl) -> String {
        let current = currentValueText(at: control.path)
        if !current.isEmpty {
            return control.options.first(where: { $0.value == current })?.label ?? current
        }
        return control.label ?? "选择"
    }

    @ViewBuilder
    private func contextMenuButtons(isUser: Bool) -> some View {
        Button(action: onCopy) {
            Label("复制", systemImage: "doc.on.doc")
        }
        if !isSending {
            Button(action: onEdit) {
                Label("编辑", systemImage: "pencil")
            }
            Button(action: onToggleInclude) {
                Label(
                    message.isIncluded ? "不包含在上下文" : "包含在上下文",
                    systemImage: message.isIncluded ? "eye.slash" : "eye"
                )
            }
            if !isUser {
                Button(action: onRegenerate) {
                    Label("重新生成", systemImage: "arrow.clockwise")
                }
            }
            Button(role: .destructive, action: onDelete) {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func markdownEnabled(settings: AppSettings, preset: Preset?) -> Bool {
        if let preset = preset, let flag = preset.enableMarkdown {
            return flag
        }
        return settings.enableMarkdown
    }
}

// MARK: - 思维链折叠块

/// 思维链展示：贴卡片左上角的小折叠块（对齐酒馆 reasoning 折叠块形态）。
/// 默认收起只显示标签；点开显示思考原文。流式生成中（未闭合块）显示「思考中…」。
struct ThinkingBlockView: View {
    let text: String
    let incomplete: Bool
    let streaming: Bool
    var scale: CGFloat = 1.0
    @State private var expanded = false

    private var label: String {
        (streaming && incomplete) ? "思考中…" : "思考过程"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            Button {
                withAnimation { expanded.toggle() }
            } label: {
                HStack(spacing: 5 * scale) {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 11 * scale))
                    Text(label)
                        .font(.system(size: 11 * scale, weight: .medium))
                    if streaming && incomplete && !expanded {
                        ProgressView()
                            .scaleEffect(0.55)
                            .frame(height: 11 * scale)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9 * scale))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9 * scale)
                .padding(.vertical, 4 * scale)
                .background(Color(.systemGray5), in: Capsule())
            }
            .buttonStyle(.plain)
            if expanded {
                Text(text.isEmpty ? "（暂无思考内容）" : text)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8 * scale)
                    .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 8 * scale))
            }
        }
        .padding(.vertical, 1 * scale)
    }
}

// MARK: - SwiftUI Preview

#Preview("MessageCard - assistant with regex applied") {
    ScrollView {
        VStack(spacing: 12) {
            MessageCard(
                message: ChatMessage(
                    id: UUID(),
                    role: .assistant,
                    content: "Hello **World**",
                    createdAt: Date(),
                    isIncluded: true
                ),
                floorNumber: 1,
                isSending: false,
                compact: false,
                showTimestamp: true,
                showAvatar: true,
                character: Character(name: "助手", description: ""),
                userAvatarData: nil,
                preset: nil,
                settings: AppSettings(),
                displayRegexes: [
                    DisplayRegex(name: "World → Pyramid", pattern: "World", replacement: "Pyramid", enabled: true)
                ]
            )

            MessageCard(
                message: ChatMessage(
                    id: UUID(),
                    role: .user,
                    content: "Hello from user",
                    createdAt: Date(),
                    isIncluded: true
                ),
                floorNumber: 2,
                isSending: false,
                compact: false,
                showTimestamp: true,
                showAvatar: true,
                character: Character(name: "助手", description: ""),
                userAvatarData: nil,
                preset: nil,
                settings: AppSettings(),
                displayRegexes: []
            )

            MessageCard(
                message: ChatMessage(
                    id: UUID(),
                    role: .assistant,
                    content: """
                    # Markdown sample

                    Long content for collapse testing — this should trigger the
                    >800 char threshold and show the collapse toggle button at the end.
                    """ + String(repeating: "padding line for length ", count: 60),
                    createdAt: Date(),
                    isIncluded: true
                ),
                floorNumber: 3,
                isSending: false,
                compact: false,
                showTimestamp: false,
                showAvatar: false,
                character: nil,
                userAvatarData: nil,
                preset: nil,
                settings: AppSettings(),
                displayRegexes: []
            )
        }
        .padding()
    }
}

#Preview("MessageCard - markdown disabled (plain text)") {
    let plain = AppSettings()
    // 直接覆盖 @AppStorage 不方便；用 SwiftUI 上下文传入 enableMarkdown=false 的 preset。
    let preset = Preset(name: "preview", enableMarkdown: false)
    return MessageCard(
        message: ChatMessage(
            id: UUID(),
            role: .assistant,
            content: "Plain text rendering — no **markdown** here.",
            createdAt: nil,
            isIncluded: true
        ),
        floorNumber: 1,
        isSending: false,
        compact: false,
        showTimestamp: false,
        showAvatar: false,
        character: nil,
        userAvatarData: nil,
        preset: preset,
        settings: plain,
        displayRegexes: []
    )
}

#Preview("MessageCard - assistant with status block") {
    MessageCard(
        message: ChatMessage(
            id: UUID(),
            role: .assistant,
            content: "你推开酒馆的木门。\n\n<status>\nHP: 80\n好感度: 65\n</status>\n\n老板抬头看了你一眼。",
            createdAt: nil,
            isIncluded: true
        ),
        floorNumber: 2,
        isSending: false,
        compact: false,
        showTimestamp: false,
        showAvatar: true,
        character: nil,
        userAvatarData: nil,
        preset: nil,
        settings: AppSettings(),
        displayRegexes: []
    )
    .padding()
}

// MARK: - P3 native transpile 节点视图

/// P6 deferred 显示层：角色卡 Regex 替换结果里无法安全原生转换的部分（HTML / CSS /
/// 远程脚本标记等）。**原文完整保留**，默认折叠展示；内容不参与 Markdown 渲染，
/// 也不会再被任何 regex / parser 处理（同一内容只处理一次）。
struct DeferredResidualView: View {
    let residual: MessageRendererCore.DeferredResidual
    var scale: CGFloat = 1.0
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            Button {
                withAnimation { isExpanded.toggle() }
            } label: {
                HStack(spacing: 4 * scale) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 12 * scale))
                    Text("无法原生转换的显示脚本（原文已保留）")
                        .font(.system(size: 12 * scale))
                    Spacer(minLength: 0)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10 * scale))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if let name = residual.ruleName, !name.isEmpty {
                Text(name)
                    .font(.system(size: 10 * scale))
                    .foregroundStyle(.tertiary)
            }
            if isExpanded {
                Text(residual.replacement)
                    .font(.system(size: 12 * scale, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8 * scale)
                    .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 8 * scale))
            }
        }
        .padding(.vertical, 2 * scale)
    }
}

/// `<StatusPlaceHolderImpl/>` → 状态占位面板：把整棵 `JSONValue` 变量树经
/// `NativeDisplayModelProjector.project(statData:)` 投影成 `NativeDisplayModel` 后
/// 按 `DisplayBlock` 递归渲染（text / number / field / tag / bar / section / group + residual）。
///
/// 设计目标：只读显示 —— 不写回 `message.content`、不点击改值、不复刻酒馆 HTML 皮肤。
/// 形态信息（嵌套 / 数组 / 启发 bar）由 Projector 决定；本视图只把原语画出来。
///
/// 边界：
/// - 仅消费 `NativeDisplayModel`；不读 `message.content`，不改 `RenderNode` /
///   `VariableStore` / `RenderNodeParser` / `JSONPatch` 协议。
/// - `version != 1` 的 model 一律显示「投影版本不匹配」占位，避免意外数据。
/// - residual（无法映射）以「其它」折叠区呈现，原文不丢。
struct StatusPlaceholderView: View {
    let model: NativeDisplayModel
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            header
            if model.version != 1 {
                Text("状态（投影版本不匹配：\(model.version)）")
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4 * scale)
            } else if model.blocks.isEmpty && model.residual.isEmpty {
                Text("状态（等待变量）")
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4 * scale)
            } else {
                ForEach(Array(model.blocks.enumerated()), id: \.offset) { _, block in
                    renderBlock(block)
                }
                if !model.residual.isEmpty {
                    residualSection
                }
            }
        }
        .padding(10 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 10 * scale))
        .overlay(
            RoundedRectangle(cornerRadius: 10 * scale)
                .stroke(Color(.systemGray4), lineWidth: 0.5)
        )
    }

    private var header: some View {
        HStack(spacing: 6 * scale) {
            Image(systemName: "person.text.rectangle")
                .font(.system(size: 13 * scale))
            Text("状态")
                .font(.system(size: 13 * scale, weight: .semibold))
        }
        .foregroundStyle(.secondary)
    }

    // MARK: - 原语分派

    /// 用 `AnyView` 而非 `some View`，因为递归分派（group / section 内再调用
    /// `renderBlock`）会让 Swift 类型检查器把 opaque type 推成 `_ConditionalContent<...>` 自指，
    /// 报 "defines the opaque type in terms of itself" 编译错。
    /// 这是 SwiftUI 处理"按枚举值返回任意一种视图"的标准做法 —— 视觉无差别。
    private func renderBlock(_ block: DisplayBlock) -> AnyView {
        switch block {
        case let .text(s):
            return AnyView(
                Text(s)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            )
        case let .number(value, label):
            return AnyView(
                HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                    if let label {
                        Text(label)
                            .font(.system(size: 12 * scale, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8 * scale)
                    Text(format(value))
                        .font(.system(size: 14 * scale, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }
            )
        case let .bar(label, value, upper):
            return AnyView(barRow(label: label, value: value, upper: upper))
        case let .tag(label, value):
            return AnyView(
                HStack(spacing: 4 * scale) {
                    Text(label)
                        .font(.system(size: 12 * scale, weight: .medium))
                        .foregroundStyle(.primary)
                    if let value {
                        Text(value)
                            .font(.system(size: 11 * scale, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8 * scale)
                .padding(.vertical, 3 * scale)
                .background(Color(.systemGray5), in: Capsule())
                .overlay(Capsule().stroke(Color(.systemGray3), lineWidth: 0.5))
            )
        case let .field(label, value):
            return AnyView(
                HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                    Text(label)
                        .font(.system(size: 12 * scale, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8 * scale)
                    Text(value)
                        .font(.system(size: 13 * scale))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
            )
        case let .section(label, content):
            return AnyView(
                VStack(alignment: .leading, spacing: 4 * scale) {
                    Text(label)
                        .font(.system(size: 11 * scale, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 1 * scale)
                    HStack(alignment: .center, spacing: 6 * scale) {
                        ForEach(Array(content.enumerated()), id: \.offset) { _, child in
                            renderBlock(child)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            )
        case let .group(title, children):
            return AnyView(
                VStack(alignment: .leading, spacing: 4 * scale) {
                    Text(title)
                        .font(.system(size: 11 * scale, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 1 * scale)
                    VStack(alignment: .leading, spacing: 4 * scale) {
                        ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                            renderBlock(child)
                        }
                    }
                    .padding(.leading, 6 * scale)
                }
            )
        }
    }

    // MARK: - 进度条

    @ViewBuilder
    private func barRow(label: String, value: Double, upper: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2 * scale) {
            HStack(spacing: 6 * scale) {
                Text(label)
                    .font(.system(size: 12 * scale, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 6 * scale)
                if let upper {
                    Text("\(format(value))/\(format(upper))")
                        .font(.system(size: 11 * scale, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else {
                    Text(format(value))
                        .font(.system(size: 11 * scale, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            ProgressView(value: clamped(value: value, total: upper), total: clampedTotal(total: upper))
                .progressViewStyle(.linear)
                .tint(barTint())
        }
    }

    private func clamped(value: Double, total: Double?) -> Double {
        let upper = clampedTotal(total: total)
        return min(max(value, 0), upper)
    }

    private func clampedTotal(total: Double?) -> Double {
        if let m = total, m > 0 { return m }
        return 100
    }

    /// 进度条颜色 —— 现在所有 bar 走同一中性 accent 色，不区分 HP / 好感度 等
    /// Pyramid 固定语义。Capability 层（未来）可以在 .bar 里附带 tint hint 后再扩。
    private func barTint() -> Color {
        Color.accentColor
    }

    private func format(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    // MARK: - residual

    @ViewBuilder
    private var residualSection: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4 * scale) {
                ForEach(Array(model.residual.enumerated()), id: \.offset) { _, field in
                    VStack(alignment: .leading, spacing: 1 * scale) {
                        if let path = field.path {
                            Text(path)
                                .font(.system(size: 11 * scale, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        Text(field.rawText)
                            .font(.system(size: 11 * scale, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.top, 4 * scale)
        } label: {
            Text("其它（\(model.residual.count)）")
                .font(.system(size: 11 * scale, weight: .medium))
                .foregroundStyle(.tertiary)
        }
    }
}

/// `<UpdateVariable>…</UpdateVariable>` → 可折叠摘要节点：本次 apply 的 op 数 + 受影响的 path 列表。
struct VariableUpdateView: View {
    let summary: RenderNode.VariableUpdateSummary
    let scale: CGFloat
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if summary.affectedPaths.isEmpty {
                Text("无路径变更")
                    .font(.system(size: 12 * scale))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 2 * scale)
            } else {
                ForEach(Array(summary.affectedPaths.enumerated()), id: \.offset) { _, path in
                    Text(path)
                        .font(.system(size: 12 * scale, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            HStack(spacing: 6 * scale) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12 * scale))
                Text("变量更新（\(summary.appliedCount) 条）")
                    .font(.system(size: 12 * scale, weight: .medium))
            }
            .foregroundStyle(Color.accentColor)
        }
        .padding(8 * scale)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8 * scale))
    }
}

// MARK: - P8 HTML 容器 / 元素视图

/// P8 通用 HTML 容器：递归渲染子节点。**不**绑定任何业务组件名（无 PhoneContainer /
/// StatusContainer）；只负责视觉上的左缩进与子节点分隔。`children` 可能是任意
/// RenderNode（含嵌套 htmlContainer / 文本 / 控件）。
struct HTMLContainerView: View {
    let children: [RenderNode]
    let scale: CGFloat
    /// `renderChild` 必须返回 `AnyView` —— `renderNode` 与本视图互相递归，泛型 / 不透明
    /// 返回类型会在 Release 全模块优化里展开无穷类型（与 `conditionBranchView` 同款原因）。
    let renderChild: (RenderNode) -> AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                renderChild(child)
            }
        }
    }
}

/// P8 通用图像：URL 记录在 IR，**不**自动下载（避免远端追踪 / XSS / 数据外传）。
/// `alt` 缺失时显示「[image]」+ src 摘要；UI 不引入任何网络请求逻辑。
struct HTMLImageView: View {
    let src: String
    let alt: String?
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 6 * scale) {
            Image(systemName: "photo")
                .font(.system(size: 12 * scale))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2 * scale) {
                let altText: String = {
                    if let alt, !alt.isEmpty { return alt }
                    return "[image]"
                }()
                Text(altText)
                    .font(.system(size: 12 * scale))
                Text(src)
                    .font(.system(size: 10 * scale, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(6 * scale)
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 6 * scale))
    }
}

/// P8 通用链接：URL 记录在 IR，**不**自动跳转。renderer 仅展示 label + href 摘要。
struct HTMLLinkView: View {
    let label: String
    let href: String
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 6 * scale) {
            Image(systemName: "link")
                .font(.system(size: 12 * scale))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2 * scale) {
                Text(label.isEmpty ? href : label)
                    .font(.system(size: 12 * scale))
                    .foregroundStyle(Color.accentColor)
                Text(href)
                    .font(.system(size: 10 * scale, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(6 * scale)
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 6 * scale))
    }
}

/// P8 不可执行脚本占位：原文折叠展示，**绝不**调 JS 引擎。
/// 与 `DeferredResidualView` 同形：默认折叠、点击展开等宽字体原文、可复制。
struct HTMLScriptView: View {
    let residual: MessageRendererCore.DeferredResidual
    let scale: CGFloat
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            Button {
                withAnimation { expanded.toggle() }
            } label: {
                HStack(spacing: 6 * scale) {
                    Image(systemName: "exclamationmark.shield")
                        .font(.system(size: 12 * scale))
                    Text("脚本（未执行，原文已保留）")
                        .font(.system(size: 12 * scale))
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10 * scale))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if expanded {
                Text(residual.replacement)
                    .font(.system(size: 11 * scale, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8 * scale)
                    .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 6 * scale))
                    .textSelection(.enabled)
            }
        }
    }
}

/// P8 外部资源占位：URL 折叠提示，**绝不**下载。
struct HTMLExternalResourceView: View {
    let ir: ExternalResourceIR
    let scale: CGFloat
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            Button {
                withAnimation { expanded.toggle() }
            } label: {
                HStack(spacing: 6 * scale) {
                    Image(systemName: "network")
                        .font(.system(size: 12 * scale))
                    Text("外部资源（未加载）· \(ir.kind.rawValue)")
                        .font(.system(size: 12 * scale))
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10 * scale))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if expanded {
                Text(ir.url)
                    .font(.system(size: 11 * scale, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8 * scale)
                    .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 6 * scale))
                    .textSelection(.enabled)
            }
        }
    }
}

/// Pyramid 自己的剧情演出节点：纯 SwiftUI 呈现，不执行模型输出中的网页代码。
private struct DynamicPerformanceCard: View {
    let type: String
    let title: String
    let eventBody: String
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var shineProgress: CGFloat = -0.8

    private var accent: Color {
        switch type {
        case "reward": return .orange
        case "achievement": return .yellow
        case "quest": return .cyan
        case "warning": return .red
        default: return .purple
        }
    }

    private var symbol: String {
        switch type {
        case "reward": return "gift.fill"
        case "achievement": return "trophy.fill"
        case "quest": return "scroll.fill"
        case "warning": return "exclamationmark.triangle.fill"
        default: return "sparkles"
        }
    }

    private var typeLabel: String {
        switch type {
        case "reward": return "REWARD"
        case "achievement": return "ACHIEVEMENT"
        case "quest": return "QUEST UPDATE"
        case "warning": return "WARNING"
        default: return "SYSTEM MESSAGE"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12 * scale) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.10))
                    .frame(width: 48 * scale, height: 48 * scale)
                Circle()
                    .stroke(accent.opacity(0.24), lineWidth: 1)
                    .frame(width: 42 * scale, height: 42 * scale)
                Image(systemName: symbol)
                    .font(.system(size: 19 * scale, weight: .semibold))
                    .foregroundStyle(accent)
                    .scaleEffect(appeared ? 1 : 0.72)
            }
            VStack(alignment: .leading, spacing: 6 * scale) {
                HStack(spacing: 6 * scale) {
                    Text(typeLabel)
                        .font(.system(size: 9 * scale, weight: .heavy, design: .rounded))
                        .tracking(1.35)
                        .foregroundStyle(accent)
                    Spacer(minLength: 4)
                    Text("SYSTEM")
                        .font(.system(size: 8 * scale, weight: .bold, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(accent.opacity(0.85))
                        .padding(.horizontal, 7 * scale)
                        .padding(.vertical, 3 * scale)
                        .background(accent.opacity(0.10), in: Capsule())
                }
                Text(title)
                    .font(.system(size: 16 * scale, weight: .bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(eventBody)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2 * scale)
            }
            Spacer(minLength: 0)
        }
        .padding(14 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16 * scale)
                .fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(0.19),
                            Color(.secondarySystemGroupedBackground).opacity(0.98),
                            accent.opacity(0.055)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16 * scale)
                .stroke(
                    LinearGradient(
                        colors: [accent.opacity(appeared ? 0.72 : 0.22), accent.opacity(0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .overlay {
            GeometryReader { geometry in
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.22), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: geometry.size.width * 0.24, height: geometry.size.height * 1.4)
                    .rotationEffect(.degrees(18))
                    .offset(x: geometry.size.width * shineProgress)
                    .mask(RoundedRectangle(cornerRadius: 16 * scale))
            }
            .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16 * scale))
        .shadow(color: accent.opacity(appeared ? 0.18 : 0), radius: 14 * scale, y: 4 * scale)
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared ? 1 : 0.965)
        .offset(y: appeared ? 0 : 7 * scale)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) {
                appeared = true
            }
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.05).delay(0.16)) {
                shineProgress = 1.6
            }
        }
        .accessibilityElement(children: .combine)
    }
}
