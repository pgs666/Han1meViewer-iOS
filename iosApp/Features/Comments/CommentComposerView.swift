import SwiftUI

struct CommentComposerView: View {
    let title: LocalizedStringKey
    let placeholder: LocalizedStringKey
    let submitTitle: LocalizedStringKey
    let onCancel: () -> Void
    let onSubmit: (String) async -> String?
    let onSuccess: () -> Void

    @State private var text: String
    @State private var isSubmitting = false
    @State private var submitTask: Task<Void, Never>?
    @State private var localErrorMessage: String?

    init(
        title: LocalizedStringKey,
        initialText: String = "",
        placeholder: LocalizedStringKey,
        submitTitle: LocalizedStringKey,
        onCancel: @escaping () -> Void,
        onSubmit: @escaping (String) async -> String?,
        onSuccess: @escaping () -> Void
    ) {
        self.title = title
        self.placeholder = placeholder
        self.submitTitle = submitTitle
        self.onCancel = onCancel
        self.onSubmit = onSubmit
        self.onSuccess = onSuccess
        self._text = State(initialValue: initialText)
    }

    var body: some View {
        CompatibleNavigationStack {
            VStack {
                TextEditor(text: $text)
                    .frame(minHeight: 180)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(placeholder)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding()
                Spacer()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        submitTask?.cancel()
                        submitTask = nil
                        onCancel()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Button(submitTitle) {
                            let draft = text
                            localErrorMessage = nil
                            isSubmitting = true
                            submitTask = Task {
                                let error = await onSubmit(draft)
                                guard !Task.isCancelled else { return }
                                isSubmitting = false
                                if let error {
                                    localErrorMessage = error
                                } else {
                                    onSuccess()
                                }
                            }
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).count < 2)
                    }
                }
            }
        }
        .onDisappear {
            submitTask?.cancel()
            submitTask = nil
        }
        .alert("提示", isPresented: errorBinding) {
            Button("好", role: .cancel) { localErrorMessage = nil }
        } message: {
            Text(localErrorMessage ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { localErrorMessage != nil },
            set: { if !$0 { localErrorMessage = nil } }
        )
    }
}
