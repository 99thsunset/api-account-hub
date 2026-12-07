import SwiftUI

struct PortalSyncSettingsSheet: View {
    let provider: RelayProvider
    let onSave: (PortalSyncSettings) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var settings: PortalSyncSettings
    @State private var errorMessage: String?

    init(
        provider: RelayProvider,
        onSave: @escaping (PortalSyncSettings) throws -> Void
    ) {
        self.provider = provider
        self.onSave = onSave
        _settings = State(initialValue: provider.syncSettings ?? PortalSyncSettings())
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("站点接口") {
                    endpointField("API Key 列表", text: $settings.keysEndpoint, placeholder: "/api/token/")
                    endpointField("账户余额", text: $settings.balanceEndpoint, placeholder: "/api/user/self")
                    endpointField("全站模型目录", text: $settings.modelsEndpoint, placeholder: "/api/models")

                    Text("通常无需填写。登录后点击“同步数据”会自动识别 New API / One API 与 Sub2API 的常见只读接口，并读取当前管理页面已加载的数据。仅在自动识别失败时填写官网同源的相对路径和字段映射。同步 GET 请求会随当前网页登录会话发送站点 Cookie。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section("API Key 响应字段") {
                    mappingField("列表路径", text: $settings.keysArrayPath, placeholder: "data")
                    mappingField("名称路径", text: $settings.keyNamePath, placeholder: "name")
                    mappingField("Key 值路径", text: $settings.keySecretPath, placeholder: "key")
                    Text("自动同步到的 Key 值会写入本机凭据库。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Section("余额响应字段") {
                    mappingField("余额路径", text: $settings.balancePath, placeholder: "data.balance")
                    mappingField("币种路径", text: $settings.balanceUnitPath, placeholder: "data.currency")
                }

                Section("模型响应字段") {
                    mappingField("列表路径", text: $settings.modelsArrayPath, placeholder: "data")
                    mappingField("模型名称路径", text: $settings.modelNamePath, placeholder: "id")
                }

                Section {
                    Text("字段路径支持 data.balance 或 /data/balance 格式。不同中转站接口结构不同，需按其官方接口文档填写。模型目录通常可见全站模型，/models 则只反映当前 API Key 有权限访问的模型。")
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
                Button("保存同步设置", action: save)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(18)
        }
        .frame(minWidth: 520, idealWidth: 600, minHeight: 590, idealHeight: 700)
        .onChange(of: settings) { _, _ in errorMessage = nil }
    }

    private func endpointField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        TextField(title, text: text, prompt: Text(placeholder))
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
    }

    private func mappingField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        TextField(title, text: text, prompt: Text(placeholder))
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
    }

    private func save() {
        do {
            var normalizedSettings = settings
            normalizedSettings.keysEndpoint = try EndpointAddress.normalizedPortalEndpoint(settings.keysEndpoint)
            normalizedSettings.balanceEndpoint = try EndpointAddress.normalizedPortalEndpoint(settings.balanceEndpoint)
            normalizedSettings.modelsEndpoint = try EndpointAddress.normalizedPortalEndpoint(settings.modelsEndpoint)
            try onSave(normalizedSettings)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
