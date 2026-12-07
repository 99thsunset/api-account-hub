import SwiftUI

struct KeyEditorSheet: View {
    let existingKey: APIKeyEntry?
    let onSave: (String, String?, Bool) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var secret = ""
    @State private var isEnabled: Bool
    @State private var errorMessage: String?

    init(
        existingKey: APIKeyEntry?,
        onSave: @escaping (String, String?, Bool) throws -> Void
    ) {
        self.existingKey = existingKey
        self.onSave = onSave
        _name = State(initialValue: existingKey?.name ?? "")
        _isEnabled = State(initialValue: existingKey?.isEnabled ?? true)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("密钥信息") {
                    TextField("名称", text: $name)
                        .textFieldStyle(.roundedBorder)

                    SecureField(
                        existingKey == nil ? "API Key" : "留空以保留当前密钥",
                        text: $secret
                    )
                    .textFieldStyle(.roundedBorder)

                    if existingKey != nil {
                        Toggle("启用此密钥", isOn: $isEnabled)
                    }

                    Text("API Key 保存在本机凭据库，列表只显示掩码。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(18)
        }
        .frame(
            minWidth: 440,
            idealWidth: 500,
            maxWidth: 620,
            minHeight: existingKey == nil ? 310 : 350
        )
        .onChange(of: name) { _, _ in errorMessage = nil }
        .onChange(of: secret) { _, _ in errorMessage = nil }
    }

    private var canSave: Bool {
        let hasName = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasName && (existingKey != nil || !secret.isEmpty)
    }

    private func save() {
        do {
            let replacementSecret = secret.isEmpty ? nil : secret
            try onSave(name, replacementSecret, isEnabled)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
