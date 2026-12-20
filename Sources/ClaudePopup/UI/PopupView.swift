import SwiftUI

enum PopupLayout {
    static let width: CGFloat = 460
    static let maxHeight: CGFloat = 520
    static let cornerRadius: CGFloat = 14
    static let screenMargin: CGFloat = 12
    static let cursorOffset: CGFloat = 14
}

struct PopupView: View {
    @ObservedObject var viewModel: PopupViewModel
    let maxHeight: CGFloat
    let onPreferredHeightChange: (CGFloat) -> Void

    @FocusState private var isPromptFocused: Bool

    @State private var headerHeight: CGFloat = 36
    @State private var selectionHeight: CGFloat = 48
    @State private var conversationContentHeight: CGFloat = 0
    @State private var errorHeight: CGFloat = 40
    @State private var chipsHeight: CGFloat = 38
    @State private var footerHeight: CGFloat = 40
    @State private var inputHeight: CGFloat = 48

    @State private var lastReportedHeight: CGFloat = 0

    private var showConversation: Bool {
        !viewModel.messages.isEmpty || viewModel.isStreaming
    }

    private var nonScrollHeight: CGFloat {
        headerHeight
            + (viewModel.hasSelection ? selectionHeight : 0)
            + (viewModel.errorMessage != nil ? errorHeight : 0)
            + (viewModel.showQuickActions ? chipsHeight : 0)
            + (viewModel.showFooterActions ? footerHeight : 0)
            + inputHeight
    }

    private var scrollAreaHeight: CGFloat {
        guard showConversation else { return 0 }
        let maxScroll = max(80, maxHeight - nonScrollHeight)
        let desired = max(conversationContentHeight, 44)
        return min(desired, maxScroll)
    }

    private var targetTotalHeight: CGFloat {
        let clamped = min(maxHeight, nonScrollHeight + scrollAreaHeight)
        return ceil(max(110, clamped))
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
                .reportHeight { headerHeight = $0 }

            if viewModel.hasSelection {
                selectionPreviewSection
                    .reportHeight { selectionHeight = $0 }
            }

            if showConversation {
                conversationSection
            }

            if let error = viewModel.errorMessage {
                errorSection(error)
                    .reportHeight { errorHeight = $0 }
            }

            if viewModel.showQuickActions {
                quickActionsSection
                    .reportHeight { chipsHeight = $0 }
            }

            if viewModel.showFooterActions {
                footerActionsSection
                    .reportHeight { footerHeight = $0 }
            }

            inputSection
                .reportHeight { inputHeight = $0 }
        }
        .frame(width: PopupLayout.width)
        .overlay(
            RoundedRectangle(cornerRadius: PopupLayout.cornerRadius, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .onAppear {
            isPromptFocused = true
            notifyHeightIfNeeded(targetTotalHeight)
        }
        .onChange(of: viewModel.sessionID) { _ in
            conversationContentHeight = 0
            lastReportedHeight = 0
            DispatchQueue.main.async {
                notifyHeightIfNeeded(targetTotalHeight)
            }
        }
        .onChange(of: viewModel.focusTrigger) { _ in
            DispatchQueue.main.async {
                isPromptFocused = true
            }
        }
        .onChange(of: showConversation) { isShowing in
            if !isShowing {
                conversationContentHeight = 0
            }
        }
        .onChange(of: targetTotalHeight) { newHeight in
            notifyHeightIfNeeded(newHeight)
        }
    }

    private func notifyHeightIfNeeded(_ height: CGFloat) {
        guard abs(height - lastReportedHeight) >= 0.5 else { return }
        lastReportedHeight = height
        onPreferredHeightChange(height)
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.accentColor)

                Text(Backend.current.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.primary.opacity(0.85))

                Spacer()

                CloseIconButton {
                    viewModel.requestClose()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(WindowDragArea())

            hairlineDivider
        }
    }

    // MARK: - Selection Preview

    private var selectionPreviewSection: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.accentColor.opacity(0.55))
                .frame(width: 2.5)
                .padding(.vertical, 2)

            Text(condensedSelectionText)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .lineLimit(3)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, showConversation ? 6 : 4)
    }

    private var condensedSelectionText: String {
        viewModel.selectionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Conversation

    private var conversationSection: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(viewModel.messages) { message in
                        messageRow(message)
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("conversation-bottom")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .reportHeight { measured in
                    if abs(measured - conversationContentHeight) >= 0.5 {
                        conversationContentHeight = measured
                    }
                }
            }
            .frame(height: scrollAreaHeight)
            .onChange(of: viewModel.scrollTrigger) { _ in
                proxy.scrollTo("conversation-bottom", anchor: .bottom)
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ message: PopupMessage) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.20), lineWidth: 0.5)
                    )
            }

        case .assistant:
            if message.text.isEmpty && viewModel.isStreaming && viewModel.isWaitingForFirstToken {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Thinking…")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.vertical, 4)
            } else if !message.text.isEmpty {
                MarkdownView(text: message.text)
            }
        }
    }

    // MARK: - Error

    private func errorSection(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundColor(.red)
                .padding(.top, 1)

            Text(message)
                .font(.system(size: 12))
                .foregroundColor(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.red.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.red.opacity(0.24), lineWidth: 0.5)
        )
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    // MARK: - Quick Actions

    private var quickActionsSection: some View {
        HStack(spacing: 6) {
            ForEach(PopupViewModel.quickActions, id: \.self) { action in
                QuickActionChip(title: action) {
                    viewModel.submit(prompt: action)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: - Footer Actions

    private var footerActionsSection: some View {
        VStack(spacing: 0) {
            hairlineDivider

            HStack(spacing: 8) {
                FooterActionButton(
                    title: viewModel.didCopyAnswer ? "Copied" : "Copy",
                    systemImage: viewModel.didCopyAnswer ? "checkmark" : "doc.on.doc",
                    isProminent: false
                ) {
                    viewModel.copyLatestAnswer()
                }

                FooterActionButton(
                    title: "Replace selection",
                    systemImage: "arrow.left.arrow.right",
                    isProminent: true
                ) {
                    viewModel.replaceSelectionWithLatestAnswer()
                }
                .disabled(!viewModel.canReplaceSelection)
                .opacity(viewModel.canReplaceSelection ? 1.0 : 0.45)

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Input Bar

    private var inputSection: some View {
        VStack(spacing: 0) {
            hairlineDivider

            HStack(spacing: 8) {
                TextField(viewModel.promptPlaceholder, text: $viewModel.promptText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .focused($isPromptFocused)
                    .disabled(viewModel.isStreaming)
                    .onSubmit {
                        viewModel.submitCurrentPrompt()
                    }

                if viewModel.isStreaming {
                    Button {
                        viewModel.stopStreaming()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 18))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Stop generating")
                } else {
                    let canSend = !viewModel.promptText
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .isEmpty
                    Button {
                        viewModel.submitCurrentPrompt()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 18))
                            .foregroundColor(canSend ? .accentColor : .secondary.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("Send (Enter)")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

// MARK: - Controls

private struct CloseIconButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(isHovered ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(isHovered ? 0.1 : 0))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Close (Esc)")
    }
}

private struct QuickActionChip: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(isHovered ? .primary : .primary.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 9.5)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.12 : 0.06))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.primary.opacity(isHovered ? 0.18 : 0.10), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct FooterActionButton: View {
    let title: String
    let systemImage: String
    let isProminent: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(isProminent ? .white : .primary.opacity(0.9))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var backgroundColor: Color {
        if isProminent {
            return Color.accentColor.opacity(isHovered ? 0.95 : 0.85)
        }
        return Color.primary.opacity(isHovered ? 0.12 : 0.07)
    }

    private var borderColor: Color {
        if isProminent {
            return Color.accentColor.opacity(0.3)
        }
        return Color.primary.opacity(0.11)
    }
}

// MARK: - Window Drag Handle

private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DragHandleView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragHandleView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Height Reporting

private struct HeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private extension View {
    func reportHeight(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        background(
            GeometryReader { geometry in
                Color.clear
                    .preference(key: HeightPreferenceKey.self, value: geometry.size.height)
            }
        )
        .onPreferenceChange(HeightPreferenceKey.self) { height in
            if height > 0 {
                onChange(height)
            }
        }
    }
}
