// Message model derived from OpenPetsKit (MIT, Copyright 2026 OpenPets contributors).
// Layout and rendering reimplemented against the Codex reference listed in docs/codex-reference.md.
import AppKit
import SwiftUI

struct PermissionNotification {
    let agentId: String
    let requestId: String
    let title: String
    let description: String?
    let kind: String
    let actions: [(id: String, label: String, behavior: String, variant: String?)]
}

enum SessionStatus: Int, Comparable {
    case waiting = 0, failed = 1, running = 2, review = 3, idle = 4
    static func < (lhs: SessionStatus, rhs: SessionStatus) -> Bool { lhs.rawValue < rhs.rawValue }
    var indicator: PetBubbleIndicator {
        switch self {
        case .waiting: .waiting
        case .failed: .attention
        case .review: .success
        case .running: .working
        case .idle: .none
        }
    }
}

struct SessionNotification: Identifiable {
    let id: String
    let agentId: String
    var title: String
    var subtitle: String?
    var status: SessionStatus
    var turnKey: String = ""
    var updatedAt: Date? = nil
    var sortAt: Date? = nil
}

struct PetBubbleAction: Identifiable {
    enum Tone { case normal, primary, danger }
    let id: String
    let label: String
    var tone: Tone = .normal
    let handler: () -> Void
}

struct PetBubble {
    var title: String
    var detail: String?
    var indicator: PetBubbleIndicator
    var actions: [PetBubbleAction] = []
    var actionsRequireHover = true
    var detailLineLimit: Int? = 2
    var onActivate: (() -> Void)?
    var onReply: (@MainActor (String) async throws -> Void)? = nil
    var turnKey: String = ""
    var errorMessage: String? = nil
    var isPerformingAction: Bool = false

    var hasRequestActions: Bool { !actionsRequireHover && !actions.isEmpty }
}

enum PetBubbleIndicator: Equatable {
    case none, working, waiting, review, success, attention
    var priority: Int {
        switch self {
        case .waiting: 0
        case .attention: 1
        case .working: 2
        case .review, .success: 3
        case .none: 4
        }
    }
}

enum MessageStackMode: Int {
    case collapsed = 1, stacked = 2, expanded = 3
    var afterInteractionButton: Self { self == .stacked ? .collapsed : .stacked }
}

struct PetMessage: Identifiable {
    var id: String { threadId }
    let threadId: String
    var bubble: PetBubble
    var replyTarget: PetReplyTarget { .init(threadId: threadId, turnKey: bubble.turnKey) }
}

struct PetMessageStack {
    private(set) var orderedThreadIds: [String] = []
    private var bubblesByThreadId: [String: PetBubble] = [:]
    var activeMessages: [PetMessage] {
        orderedThreadIds.compactMap { id in
            bubblesByThreadId[id].map { PetMessage(threadId: id, bubble: $0) }
        }
    }
    var activeCount: Int { bubblesByThreadId.count }
    mutating func setBubble(_ bubble: PetBubble, threadId: String) {
        if bubblesByThreadId[threadId] == nil { orderedThreadIds.append(threadId) }
        bubblesByThreadId[threadId] = bubble
    }
    mutating func clearBubble(threadId: String) {
        bubblesByThreadId[threadId] = nil
        orderedThreadIds.removeAll { $0 == threadId }
    }
    func visibleMessages(limit: Int = .max) -> [PetMessage] {
        Array(activeMessages.enumerated().sorted {
            let lhs = $0.element.bubble.indicator.priority
            let rhs = $1.element.bubble.indicator.priority
            return lhs == rhs ? $0.offset < $1.offset : lhs < rhs
        }.prefix(max(0, limit)).map(\.element))
    }
}

// Codex 26.1120: DBCl/hhTi stack geometry and Quid activity-pill typography.
enum CodexPetStyle {
    static let cardWidth: CGFloat = 330
    static let cornerRadius: CGFloat = 32
    static let cardGap: CGFloat = 8
    static let petGap: CGFloat = 12
    static let shadowOutset: CGFloat = 20
    static let defaultPetWidth: CGFloat = 112
    static let stackScales: [CGFloat] = [1, 0.94, 0.86]
    static let stackOffsets: [CGFloat] = [0, 8, 16]
    static let spring = Animation.interpolatingSpring(mass: 1, stiffness: 720, damping: 37.7)

    static func mascotSize(width: CGFloat?) -> CGSize {
        guard let width else { return CGSize(width: 112, height: 121) }
        let roundedWidth = width.isFinite ? floor(min(224, max(80, width)) + 0.5) : 112
        return CGSize(width: roundedWidth, height: ceil(roundedWidth * 208 / 192))
    }

    static func cardHeight(_ bubble: PetBubble) -> CGFloat {
        // Permission content keeps its own action row instead of covering the subtitle.
        bubble.actionsRequireHover || bubble.actions.isEmpty ? 56 : 92
    }

    static func backplate(front: CGRect, depth: Int) -> CGRect {
        let depth = min(max(depth, 0), 2)
        let scale = stackScales[depth]
        let size = CGSize(width: front.width * scale, height: front.height * scale)
        return CGRect(x: front.midX - size.width / 2,
                      y: front.maxY + stackOffsets[depth] - size.height,
                      width: size.width, height: size.height)
    }
}

// A single wheel gesture changes the stack once; later events in the gesture are ignored.
struct StackScrollGesture {
    private var timestamp: TimeInterval = -.infinity
    private var travel: CGFloat = 0
    private var consumed = false
    private var action: MessageStackMode?
    mutating func update(delta: CGFloat, at time: TimeInterval, expandsUpward: Bool, mode: MessageStackMode, maxScrollOffset: CGFloat = 0) -> MessageStackMode? {
        let directed = expandsUpward ? -delta : delta
        if time - timestamp > 0.180 {
            travel = 0; consumed = false
            action = mode == .expanded ? (directed < 0 && maxScrollOffset == 0 ? .stacked : nil) : (directed > 0 ? .expanded : nil)
        }
        timestamp = time
        if mode == .expanded && maxScrollOffset > 0 { action = nil }
        guard !consumed, mode != .collapsed, let action else { return nil }
        travel = max(0, travel + (action == .expanded ? directed : -directed))
        guard travel >= 32 else { return nil }
        consumed = true
        return action
    }
}

@MainActor
final class PetMessagePanelView: NSView {
    var onDismissMessage: ((String) -> Void)?
    var onLayoutChanged: (() -> Void)?
    var onReplyEditorChanged: ((Bool) -> Void)?
    var onReplyCaretPointChange: ((CGPoint?) -> Void)?
    private let replyState = PetReplyState()
    private var lastEditor: PetReplyState.Editor?
    private var messageStack = PetMessageStack()
    private(set) var mode: MessageStackMode = .stacked
    private var isBelowPet = false
    private var availableHeight: CGFloat = 235
    private var availableWidth: CGFloat = CodexPetStyle.cardWidth
    private var wheelGesture = StackScrollGesture()
    private var interactiveCardFrames: [CGRect] = []
    private var nestedScrollFrames: [CGRect] = []
    private var measuredCardHeights: [String: CGFloat] = [:]
    private lazy var hostingView = NSHostingView(rootView: makeRootView())

    var hasMessages: Bool { messageStack.activeCount > 0 }
    var showsMessageCards: Bool { hasMessages && mode != .collapsed }
    var activeMessageCount: Int { messageStack.activeCount }
    var highestIndicator: PetBubbleIndicator { messageStack.visibleMessages(limit: 1).first?.bubble.indicator ?? .none }
    var isReplyVisible: Bool { replyState.editor != nil }
    var contentHeight: CGFloat { showsMessageCards ? min(availableHeight, stackHeight) : 0 }

    private var stackHeight: CGFloat {
        let messages = messageStack.visibleMessages()
        let heights = messages.map(cardHeight)
        guard let first = heights.first else { return 0 }
        if mode == .stacked { return first + CodexPetStyle.stackOffsets[min(heights.count - 1, 2)] }
        return CodexStackGeometry.contentHeight(heights)
    }

    private func cardHeight(_ message: PetMessage) -> CGFloat {
        let isReplying = replyState.editor?.target == message.replyTarget
        let minimum = CodexPetStyle.cardHeight(message.bubble) + (isReplying ? 50 : 0)
        guard isReplying || message.bubble.hasRequestActions || message.bubble.errorMessage != nil else { return minimum }
        return max(minimum, measuredCardHeights[message.id] ?? 0)
    }

    init(petSize: CGSize) {
        availableHeight = max(0, 400 - petSize.height - 44)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(hostingView)
        replyState.onChange = { [weak self] in self?.replyStateChanged() }
    }
    required init?(coder: NSCoder) { nil }

    func closeReply() { replyState.close() }

    func toggleReply(for target: PetReplyTarget) {
        if replyState.editor?.target == target {
            closeReply()
        } else if mode == .expanded || (mode == .stacked && activeMessageCount == 1),
                  messageStack.activeMessages.contains(where: { $0.replyTarget == target && $0.bubble.onReply != nil }) {
            replyState.toggle(target)
        }
    }

    private func replyStateChanged() {
        let editor = replyState.editor
        let changedEditor = lastEditor?.id != editor?.id
        if changedEditor {
            // Remeasure the previous card without its editor.
            if let oldTarget = lastEditor?.target { measuredCardHeights[oldTarget.threadId] = nil }
            lastEditor = editor
            onReplyCaretPointChange?(nil)
        }
        relayout()
        if changedEditor { onReplyEditorChanged?(editor != nil) }
    }

    private func validateReply() {
        guard let editor = replyState.editor else { return }
        let visible = messageStack.visibleMessages(limit: mode == .expanded ? .max : mode == .stacked ? 1 : 0)
        if !visible.contains(where: { $0.replyTarget == editor.target && $0.bubble.onReply != nil }) { closeReply() }
    }
    override var isOpaque: Bool { false }
    override func layout() { super.layout(); hostingView.frame = bounds }

    func setAvailableSize(_ size: CGSize) {
        let height = max(0, size.height), width = max(0, size.width)
        guard height != availableHeight || width != availableWidth else { return }
        availableHeight = height
        availableWidth = width
        relayout(notify: false)
    }
    func setIsBelowPet(_ value: Bool) {
        guard isBelowPet != value else { return }
        isBelowPet = value
        relayout(notify: false)
    }
    func setBubble(_ bubble: PetBubble, threadId: String) {
        messageStack.setBubble(bubble, threadId: threadId)
        validateReply()
        relayout()
    }
    func clearBubble(threadId: String) {
        messageStack.clearBubble(threadId: threadId)
        measuredCardHeights[threadId] = nil
        if activeMessageCount == 0 || (activeMessageCount == 1 && mode == .expanded) { mode = .stacked }
        validateReply()
        relayout()
    }
    func advanceStackModeFromInteractionButton() {
        guard hasMessages else { return }
        mode = mode.afterInteractionButton
        validateReply()
        relayout()
    }
    func expandStack() {
        guard mode == .stacked, activeMessageCount > 1 else { return }
        mode = .expanded
        relayout()
    }
    func handleScroll(_ event: NSEvent) -> Bool {
        guard activeMessageCount > 1, !event.modifierFlags.contains(.control),
              abs(event.scrollingDeltaX) < abs(event.scrollingDeltaY) else { return false }
        let local = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: local.x, y: bounds.height - local.y)
        guard !nestedScrollFrames.contains(where: { $0.contains(point) }),
              !(mode == .stacked && stackHeight > availableHeight) else { return false }
        // AppKit is y-up; non-precise deltas are lines (the source's line-mode scale is 16).
        let delta = -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 16)
        if let next = wheelGesture.update(delta: delta, at: event.timestamp, expandsUpward: !isBelowPet, mode: mode,
                                          maxScrollOffset: max(0, stackHeight - availableHeight)) {
            mode = next
            validateReply()
            relayout()
            return true
        }
        return mode == .stacked
    }
    func containsInteractivePoint(_ point: NSPoint) -> Bool {
        guard showsMessageCards, bounds.contains(point) else { return false }
        for rect in interactiveCardFrames {
            let frame = CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
            if Self.cardContains(point, frame: frame) { return true }
            if mode == .stacked {
                for depth in 1..<min(activeMessageCount, 3) {
                    let plate = CodexPetStyle.backplate(front: rect, depth: depth)
                    let plateFrame = CGRect(x: plate.minX, y: bounds.height - plate.maxY, width: plate.width, height: plate.height)
                    if NSBezierPath(roundedRect: plateFrame, xRadius: 32, yRadius: 32).contains(point) { return true }
                }
            }
        }
        return false
    }
    static func cardContains(_ point: NSPoint, frame: CGRect) -> Bool {
        let closeCenter = NSPoint(x: frame.minX + 10, y: frame.maxY - 6)
        return hypot(point.x - closeCenter.x, point.y - closeCenter.y) <= 10
            || NSBezierPath(roundedRect: frame, xRadius: 32, yRadius: 32).contains(point)
    }
    private func relayout(notify: Bool = true) {
        frame.size = showsMessageCards
            ? CGSize(width: availableWidth + 2 * CodexPetStyle.shadowOutset,
                     height: contentHeight + 2 * CodexPetStyle.shadowOutset) : .zero
        hostingView.rootView = makeRootView()
        hostingView.frame = bounds
        if notify { onLayoutChanged?() }
    }
    private func makeRootView() -> CodexMessageView {
        let messages = messageStack.visibleMessages()
        let reply = replyState.editor
        return CodexMessageView(messages: messages, heights: messages.map(cardHeight), mode: mode,
                         width: availableWidth, height: contentHeight, stackHeight: stackHeight,
                         reply: reply, replyState: replyState,
                         onToggleReply: { [weak self] in self?.toggleReply(for: $0) },
                         onReplyCaret: { [weak self] in self?.onReplyCaretPointChange?($0) },
                         onDismiss: { [weak self] in self?.onDismissMessage?($0) },
                         onExpand: { [weak self] in self?.expandStack() },
                         onFramesChanged: { [weak self] in self?.interactiveCardFrames = $0 },
                         onNestedScrollFramesChanged: { [weak self] in self?.nestedScrollFrames = $0 },
                         onHeightsChanged: { [weak self] heights in
                            DispatchQueue.main.async { [weak self] in
                                guard let self, replyState.editor?.id == reply?.id else { return }
                                let current = messageStack.visibleMessages()
                                let previous = current.map(cardHeight)
                                for message in current where messages.contains(where: { $0.replyTarget == message.replyTarget }) {
                                    if let height = heights[message.id] { measuredCardHeights[message.id] = height }
                                }
                                if previous != current.map(cardHeight) { relayout() }
                            }
                         })
    }
}

private struct CardFramesKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

private struct NestedScrollFramesKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

private struct CardHeightsKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct CodexMessageView: View {
    let messages: [PetMessage]
    let heights: [CGFloat]
    let mode: MessageStackMode
    let width: CGFloat
    let height: CGFloat
    let stackHeight: CGFloat
    let reply: PetReplyState.Editor?
    let replyState: PetReplyState
    let onToggleReply: (PetReplyTarget) -> Void
    let onReplyCaret: (CGPoint?) -> Void
    let onDismiss: (String) -> Void
    let onExpand: () -> Void
    let onFramesChanged: ([CGRect]) -> Void
    let onNestedScrollFramesChanged: ([CGRect]) -> Void
    let onHeightsChanged: ([String: CGFloat]) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let frames = CodexStackGeometry.frames(heights: heights, width: width,
                                               expanded: mode == .expanded, viewportHeight: height)
        let isStacked = mode == .stacked && messages.count > 1
        ScrollView(.vertical, showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    let rect = frames[index]
                    let foreground = mode == .expanded || index == 0
                    CodexActivityCard(message: message, onDismiss: { onDismiss(message.threadId) },
                        onActivate: isStacked ? onExpand : message.bubble.onActivate,
                        presentationSize: rect.size, showsForeground: foreground,
                        allowsHoverControls: !isStacked, reply: reply?.target == message.replyTarget ? reply : nil,
                        replyState: replyState, onToggleReply: { onToggleReply(message.replyTarget) }, onReplyCaret: onReplyCaret)
                        .id(message.bubble.turnKey)
                        .background(GeometryReader { geometry in
                            Color.clear.preference(key: CardFramesKey.self,
                                value: foreground ? [geometry.frame(in: .named("message-panel"))] : [])
                        })
                        .overlay {
                            if !foreground {
                                Color.clear.contentShape(RoundedRectangle(cornerRadius: 32))
                                    .onTapGesture(perform: onExpand)
                            }
                        }
                        .position(x: rect.midX, y: rect.midY)
                        .opacity(mode == .expanded || index < 3 ? 1 : 0)
                        .allowsHitTesting(mode == .expanded || index < 3)
                        .accessibilityHidden(!foreground)
                        .zIndex(Double(messages.count - index))
                }
            }
            .frame(width: width, height: stackHeight, alignment: .topLeading)
            .padding(CodexPetStyle.shadowOutset)
        }
        .frame(width: width + 2 * CodexPetStyle.shadowOutset, height: height + 2 * CodexPetStyle.shadowOutset)
        .coordinateSpace(name: "message-panel")
        .onPreferenceChange(CardFramesKey.self, perform: onFramesChanged)
        .onPreferenceChange(NestedScrollFramesKey.self, perform: onNestedScrollFramesChanged)
        .onPreferenceChange(CardHeightsKey.self, perform: onHeightsChanged)
        .animation(reduceMotion ? nil : CodexPetStyle.spring, value: mode)
    }
}

private struct CodexActivityCard: View {
    private enum Focus: Hashable { case body, reply, dismiss, expansion, action(String) }
    let message: PetMessage
    let onDismiss: () -> Void
    let onActivate: (() -> Void)?
    let presentationSize: CGSize
    let showsForeground: Bool
    let allowsHoverControls: Bool
    let reply: PetReplyState.Editor?
    let replyState: PetReplyState
    let onToggleReply: () -> Void
    let onReplyCaret: (CGPoint?) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var requestExpanded = false
    @State private var requestDetailHeight: CGFloat = 16
    @State private var replyEditorHeight: CGFloat = 20
    @FocusState private var focus: Focus?
    private var palette: CodexPalette { CodexPalette(isDark: colorScheme == .dark) }
    private var bubble: PetBubble { message.bubble }
    private var controlsEngaged: Bool { isHovered || focus != nil || reply != nil }
    private var showsReplyControl: Bool { bubble.onReply != nil && (reply != nil || allowsHoverControls && controlsEngaged) }
    private var hoverActions: [PetBubbleAction] {
        allowsHoverControls && controlsEngaged && bubble.actionsRequireHover ? Array(bubble.actions.prefix(2)) : []
    }
    private var showsRequestToggle: Bool {
        bubble.hasRequestActions && bubble.detail?.isEmpty == false && (requestExpanded || requestDetailHeight > 62)
    }
    private var controlCount: Int { (showsReplyControl ? 1 : 0) + hoverActions.count }

    var body: some View {
        Group {
            if showsForeground {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if bubble.hasRequestActions { requestBody }
                    if let errorMessage = bubble.errorMessage {
                        errorText(errorMessage).padding(.horizontal, 16).padding(.bottom, 12)
                    }
                    if let reply {
                        replyComposer(reply).id(reply.id)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: CardHeightsKey.self, value: [message.id: ceil(geometry.size.height)])
                })
            }
        }
        .foregroundStyle(palette.foreground)
        .frame(width: presentationSize.width, height: presentationSize.height, alignment: .top)
        .codexGlass(in: RoundedRectangle(cornerRadius: CodexPetStyle.cornerRadius, style: .circular), isDark: colorScheme == .dark)
        .overlay(alignment: .topTrailing) {
            if showsForeground {
                HStack(spacing: 8) {
                    if showsRequestToggle {
                        Button {
                            requestExpanded.toggle()
                        } label: {
                            CodexIcon(glyph: .chevron, size: 20)
                                .rotationEffect(.degrees(requestExpanded ? 0 : -90))
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focused($focus, equals: .expansion)
                        .accessibilityLabel(requestExpanded ? "Collapse request" : "Expand request")
                        .help(requestExpanded ? "Collapse request" : "Expand request")
                    }
                    if showsReplyControl {
                        CodexHoverButton(glyph: .reply, label: "Reply to \(bubble.title)", action: onToggleReply)
                            .focused($focus, equals: .reply)
                        .accessibilityAddTraits(reply == nil ? [] : .isSelected)
                    }
                    ForEach(hoverActions) { action in
                        CodexHoverButton(glyph: .stop, label: action.label) {
                            replyState.close()
                            action.handler()
                        }
                        .focused($focus, equals: .action(action.id))
                        .disabled(bubble.isPerformingAction)
                    }
                }.padding(.top, 12).padding(.trailing, 16)
            }
        }
        .overlay(alignment: .topLeading) {
            if showsForeground && controlsEngaged {
                CodexHoverButton(glyph: .dismiss, label: "Dismiss \(bubble.title)", size: 20, action: onDismiss)
                    .focused($focus, equals: .dismiss)
                    .offset(x: 0, y: -4)
            }
        }
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovered)
    }

    @ViewBuilder private var header: some View {
        if let onActivate {
            Button(action: onActivate) { headerContent }
                .buttonStyle(.plain)
                .focused($focus, equals: .body)
                .accessibilityLabel([bubble.title, bubble.detail].compactMap { $0 }.joined(separator: ", "))
        } else {
            headerContent
        }
    }

    private var headerContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let detail = bubble.detail, !bubble.hasRequestActions, bubble.actionsRequireHover,
               bubble.title.utf16.count <= 20, detail.utf16.count > 40 {
                (Text(bubble.title).bold() + Text(" • ").foregroundColor(palette.secondary) + Text(detail).foregroundColor(palette.secondary))
                    .font(.system(size: 13)).lineLimit(2)
                    .modifier(ActivityShimmer(isLoading: bubble.indicator == .working))
            } else {
                HStack(spacing: 4) {
                    statusIcon
                    Text(bubble.title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                }.frame(height: 16, alignment: .leading)
                if let detail = bubble.detail, !detail.isEmpty, !bubble.hasRequestActions {
                    Text(detail).font(.system(size: 13)).foregroundStyle(palette.secondary)
                        .lineLimit(1).frame(height: 16, alignment: .leading)
                        .modifier(ActivityShimmer(isLoading: bubble.indicator == .working))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: bubble.hasRequestActions ? 16 : 32, alignment: .leading)
        .padding(.trailing, showsRequestToggle ? 38 : 0)
        .mask(alignment: .leading) {
            if controlCount > 0 {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 64)
                    Color.clear.frame(width: CGFloat(controlCount) * 40 - 4)
                }
            } else { Rectangle() }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, bubble.hasRequestActions ? 0 : 12)
        .contentShape(Rectangle())
    }

    private var requestBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let detail = bubble.detail, !detail.isEmpty {
                ScrollView(.vertical, showsIndicators: requestExpanded) {
                    Text(detail)
                        .font(.system(size: 13)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(GeometryReader { geometry in
                            Color.clear.preference(key: RequestDetailHeightKey.self, value: ceil(geometry.size.height))
                        })
                        .contentShape(Rectangle())
                        .onTapGesture { onActivate?() }
                }
                .scrollDisabled(!requestExpanded)
                .frame(height: min(requestExpanded ? 180 : 62, requestDetailHeight))
                .padding(.trailing, showsRequestToggle ? 38 : 0)
                .background { NestedScrollRegion() }
                .onPreferenceChange(RequestDetailHeightKey.self) { height in
                    if height > 0 { requestDetailHeight = height }
                }
            }
            RequestActionsLayout {
                ForEach(bubble.actions.filter { $0.tone != .primary } + bubble.actions.filter { $0.tone == .primary }) { action in
                    Button(action.label, action: action.handler)
                        .font(.system(size: 12, weight: .medium))
                        .buttonStyle(.bordered)
                        .tint(action.tone == .danger ? palette.danger : action.tone == .primary ? .accentColor : .gray)
                        .focused($focus, equals: .action(action.id))
                        .disabled(bubble.isPerformingAction)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func replyComposer(_ editor: PetReplyState.Editor) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PetReplyEditor(title: bubble.title, draft: editor.draft,
                isCurrent: { replyState.editor?.id == editor.id },
                onDraft: { replyState.updateDraft($0, id: editor.id) },
                onHeight: { replyEditorHeight = $0 },
                onCaret: { if replyState.editor?.id == editor.id { onReplyCaret($0) } },
                onSubmit: {
                    if let send = bubble.onReply { replyState.submit(id: editor.id, send: send) }
                },
                onClose: { replyState.close(id: editor.id) })
                .frame(height: replyEditorHeight)
                .background { NestedScrollRegion() }
            if editor.status == .error {
                errorText("Unable to send reply. Press Return to retry.")
            } else if editor.status == .submitting {
                Text("Sending…").font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.hover, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .onDisappear { replyEditorHeight = 20 }
    }

    private func errorText(_ message: String) -> some View {
        Text(message).font(.system(size: 11)).foregroundStyle(palette.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var statusIcon: some View {
        switch bubble.indicator {
        case .none, .working: EmptyView()
        case .waiting, .attention:
            CodexIcon(glyph: .warning).foregroundStyle(palette.danger)
                .accessibilityLabel(bubble.indicator == .waiting ? "Needs input" : "Blocked")
        case .review, .success:
            CodexIcon(glyph: .check).foregroundStyle(palette.green).accessibilityLabel("Ready")
        }
    }
}

private struct RequestDetailHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct NestedScrollRegion: View {
    var body: some View {
        GeometryReader { geometry in
            Color.clear.preference(key: NestedScrollFramesKey.self, value: [geometry.frame(in: .named("message-panel"))])
        }
    }
}

private struct RequestActionsLayout: Layout {
    private let gap: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + gap }
        let rows = arrange(subviews, width: width)
        return CGSize(width: width, height: rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        var index = 0
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.maxX - row.width
            for size in row.sizes {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), anchor: .topLeading,
                                      proposal: ProposedViewSize(size))
                x += size.width + gap
                index += 1
            }
            y += row.height + gap
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(width: CGFloat, height: CGFloat, sizes: [CGSize])] {
        var rows: [(width: CGFloat, height: CGFloat, sizes: [CGSize])] = []
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal : view.sizeThatFits(.init(width: width, height: nil))
            if let last = rows.indices.last, rows[last].width + gap + size.width <= width {
                rows[last].width += gap + size.width
                rows[last].height = max(rows[last].height, size.height)
                rows[last].sizes.append(size)
            } else {
                rows.append((size.width, size.height, [size]))
            }
        }
        return rows
    }
}

private struct ActivityShimmer: ViewModifier {
    let isLoading: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var startedAt = Date()
    func body(content: Content) -> some View {
        content.overlay {
            if isLoading && !reduceMotion {
                GeometryReader { geometry in
                    TimelineView(.animation(minimumInterval: 2.0 / 48)) { context in
                        let phase = max(0, context.date.timeIntervalSince(startedAt)).truncatingRemainder(dividingBy: 5)
                        let progress = min(floor(phase / 2 * 48) / 48, 1)
                        let contrast = (colorScheme == .dark ? Color.black : .white).opacity((colorScheme == .dark ? 71.0 : 92.0) / 255)
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: contrast, location: 0.4),
                                               .init(color: contrast, location: 0.6), .init(color: .clear, location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: geometry.size.width * 0.5)
                            .offset(x: geometry.size.width * (-0.5 + progress * 1.75))
                    }
                }.mask(content).allowsHitTesting(false)
            }
        }
        .onAppear { startedAt = Date() }
        .onChange(of: isLoading) { if $0 { startedAt = Date() } }
    }
}

struct CodexHoverButton: View {
    let glyph: CodexGlyph
    let label: String
    var size: CGFloat = 32
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private var palette: CodexPalette { CodexPalette(isDark: colorScheme == .dark) }
    private var fill: Color {
        if glyph == .dismiss { return hovered ? palette.hover : (colorScheme == .dark ? Color(white: 32.0 / 255) : .white).opacity(0.9) }
        if hovered { return CodexPalette.rgb(glyph == .stop ? (colorScheme == .dark ? 0x5d5d5d : 0x8f8f8f) : (colorScheme == .dark ? 0x767676 : 0xafafaf)) }
        return CodexPalette.rgb(colorScheme == .dark ? 0x303030 : 0xe8e8e8)
    }
    var body: some View {
        Button(action: action) {
            CodexIcon(glyph: glyph)
                .foregroundStyle(glyph == .dismiss ? palette.foreground : hovered ? .white : CodexPalette.rgb(colorScheme == .dark ? 0xafafaf : 0x9f9f9f))
                .frame(width: size, height: size).contentShape(Circle())
                .background(fill, in: Circle())
        }
        .buttonStyle(CodexPressStyle(scalesOnPress: glyph == .dismiss && !reduceMotion))
        .shadow(color: .black.opacity(glyph == .dismiss ? 0.05 : 0), radius: 1, x: 0, y: 1)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct CodexPressStyle: ButtonStyle {
    let scalesOnPress: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(scalesOnPress && configuration.isPressed ? 0.95 : 1)
    }
}

extension View {
    func codexGlass<S: Shape>(in shape: S, isDark: Bool, fill: Color? = nil) -> some View {
        // Match Codex's CSS material. Public AppKit glass adapts to the wallpaper, while
        // Codex requests non-adaptive glass through its internal native bridge.
        background {
            shape.fill(fill ?? (isDark ? Color(white: 32.0 / 255) : .white).opacity(230.0 / 255))
                .overlay(shape.stroke(.white.opacity((isDark ? 31.0 : 38.0) / 255), lineWidth: 1))
                .overlay {
                    shape.stroke(.white.opacity(isDark ? 0.2 : 0.6), lineWidth: 1)
                        .mask(LinearGradient(colors: [.black, .clear, .clear, .black.opacity(0.3)], startPoint: .top, endPoint: .bottom))
                }
                .shadow(color: .black.opacity(isDark ? 0.35 : 0.2), radius: 8, x: 0, y: 3)
        }
    }
}
