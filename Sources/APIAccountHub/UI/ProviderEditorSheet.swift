import SwiftUI

struct ProviderEditorSheet: View {
    let existingProvider: RelayProvider?
    let onSave: (String, String, String) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var baseURL: String
    @State private var websiteURL: String
    @State private var errorMessage: String?

    init(
        existingProvider: RelayProvider?,
        onSave: @escaping (String, String, String) throws -> Void
    ) {
        self.existingProvider = existingProvider
        self.onSave = onSave
        _name = State(initialValue: existingProvider?.name ?? "")
        _baseURL = State(initialValue: existingProvider?.baseURL ?? "")
        _websiteURL = State(initialValue: existingProvider?.websiteURL ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("站点信息") {
                    TextField("中转站名称", text: $name)
                        .textFieldStyle(.roundedBorder)

                    TextField("服务商官网地址", text: $websiteURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))

                    TextField("API 请求地址", text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))

                    Text("官网用于快速打开服务商网站。API 连通测试会请求 API 地址下的 /models。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let transportWarning {
                    Section {
                        Label(
                            transportWarning,
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    }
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
        .frame(minWidth: 500, idealWidth: 560, maxWidth: 680, minHeight: 390)
        .onChange(of: baseURL) { _, _ in errorMessage = nil }
        .onChange(of: websiteURL) { _, _ in errorMessage = nil }
        .onChange(of: name) { _, _ in errorMessage = nil }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !websiteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var transportWarning: String? {
        let websiteUsesHTTP = websiteURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("http://")
        let apiUsesHTTP = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("http://")

        switch (websiteUsesHTTP, apiUsesHTTP) {
        case (true, true):
            return "官网登录账号和密码、API Key 都会通过未加密的 HTTP 传输。优先使用 HTTPS，仅在可信内网使用。"
        case (true, false):
            return "网页登录账号和密码会通过未加密的 HTTP 传输。优先使用 HTTPS，仅在可信内网使用。"
        case (false, true):
            return "API Key 会通过未加密的 HTTP 传输。优先使用 HTTPS，仅在可信内网使用。"
        case (false, false):
            return nil
        }
    }

    private func save() {
        do {
            try onSave(name, baseURL, websiteURL)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
