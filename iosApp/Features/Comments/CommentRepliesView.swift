import SwiftUI

struct CommentRepliesView: View {
    @StateObject private var viewModel: CommentRepliesViewModel
    @ObservedObject private var commentViewModel: CommentViewModel
    @State private var reportTarget: CommentRow?
    @State private var replyTarget: CommentRow?
    @State private var pendingReplyMessage: String?

    init(comment: CommentRow, commentViewModel: CommentViewModel) {
        self.commentViewModel = commentViewModel
        _viewModel = StateObject(
            wrappedValue: CommentRepliesViewModel(
                comment: comment,
                commentViewModel: commentViewModel
            )
        )
    }

    var body: some View {
        CompatibleNavigationStack {
            content
                .navigationTitle("回复")
                .navigationBarTitleDisplayMode(.inline)
        }
        .task { await viewModel.load() }
        .alert("提示", isPresented: actionMessageBinding) {
            Button("好", role: .cancel) { commentViewModel.actionMessage = nil }
        } message: {
            Text(commentViewModel.actionMessage ?? "")
        }
        .sheet(item: $replyTarget, onDismiss: flushPendingReplyMessage) { comment in
            CommentComposerView(
                title: "回复 \(comment.username)",
                initialText: "@\(comment.username) ",
                placeholder: "输入回复",
                submitTitle: "回复",
                onCancel: { replyTarget = nil },
                onSubmit: { text in
                    await viewModel.submitReply(to: comment, text: text)
                },
                onSuccess: {
                    pendingReplyMessage = String(localized: "回复已发送")
                    replyTarget = nil
                }
            )
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog("举报原因", isPresented: reportDialogBinding, titleVisibility: .visible) {
            ForEach(viewModel.reportReasons) { reason in
                Button(reason.title) {
                    if let reportTarget {
                        viewModel.report(comment: reportTarget, reason: reason)
                    }
                    reportTarget = nil
                }
            }
            Button("取消", role: .cancel) { reportTarget = nil }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 12) {
                Text("回复加载失败").font(.headline)
                Text(message).foregroundStyle(.secondary)
                Button("重试") { Task { await viewModel.load() } }
                CloudflareVerifyButton(errorMessage: message)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let replies):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    commentRow(viewModel.displayedComment, showsRepliesButton: false)
                    ForEach(replies.comments) { reply in
                        commentRow(reply, showsRepliesButton: false)
                    }
                }
                .padding()
            }
        }
    }

    private func commentRow(_ comment: CommentRow, showsRepliesButton: Bool) -> some View {
        CommentRowView(
            comment: comment,
            isRunningLike: commentViewModel.runningActionIDs.contains("like-\(comment.id)"),
            showsRepliesButton: showsRepliesButton,
            onReply: { replyTarget = comment },
            onShowReplies: {},
            onLike: { Task { await viewModel.like(comment, isPositive: true) } },
            onDislike: { Task { await viewModel.like(comment, isPositive: false) } },
            onReport: { reportTarget = comment }
        )
    }

    private func flushPendingReplyMessage() {
        guard let message = pendingReplyMessage else { return }
        pendingReplyMessage = nil
        commentViewModel.actionMessage = message
    }

    private var actionMessageBinding: Binding<Bool> {
        Binding(
            get: { replyTarget == nil && commentViewModel.actionMessage != nil },
            set: { if !$0 { commentViewModel.actionMessage = nil } }
        )
    }

    private var reportDialogBinding: Binding<Bool> {
        Binding(
            get: { reportTarget != nil },
            set: { if !$0 { reportTarget = nil } }
        )
    }
}
