import SwiftUI

struct CommentComposerView: View {
    let title: LocalizedStringKey
    let placeholder: LocalizedStringKey
    let submitTitle: LocalizedStringKey
    @Binding var errorMessage: String?
    let onCancel: () -> Void
    let onSubmit: (String) async -> Bool

    @State private var text: String
    @State private var isSubmitting = false
    @State private var submitTask: Task<Void, Never>?

    init(
        title: LocalizedStringKey,
        initialText: String = "",
        placeholder: LocalizedStringKey,
        submitTitle: LocalizedStringKey,
        errorMessage: Binding<String?>,
        onCancel: @escaping () -> Void,
        onSubmit: @escaping (String) async -> Bool
    ) {
        self.title = title
        self.placeholder = placeholder
        self.submitTitle = submitTitle
        self._errorMessage = errorMessage
        self.onCancel = onCancel
        self.onSubmit = onSubmit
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
                            isSubmitting = true
                            submitTask = Task {
                                let succeeded = await onSubmit(draft)
                                guard !Task.isCancelled else { return }
                                isSubmitting = false
                                if succeeded {
                                    onCancel()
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
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }
}
