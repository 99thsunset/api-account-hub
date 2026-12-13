import AppKit
import SwiftUI

struct CommunitySiteDirectoryView: View {
    let sites: [CommunitySite]
    let onAdd: () -> Void
    let onEdit: (CommunitySite) -> Void
    let onCreateProvider: (CommunitySite) -> Void
    let onDelete: (CommunitySite) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("公益站目录")
                            .modifier(HubTheme.scaledFont(size: 27, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                        Text("只记录邀请链接和 API 调用地址，可直接创建中转站。")
                            .modifier(HubTheme.scaledFont(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Button(action: onAdd) {
                        Label("添加公益站", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(HubTheme.accent)
                }

                if sites.isEmpty {
                    ContentUnavailableView {
                        Label("目录还是空的", systemImage: "heart.text.square")
                    } description: {
                        Text("添加公益站邀请链接和 API 调用地址后，可以一键创建中转站。")
                    } actions: {
                        Button("添加公益站", action: onAdd)
                            .buttonStyle(.borderedProminent)
                            .tint(HubTheme.accent)
                    }
                    .frame(maxWidth: .infinity, minHeight: 340)
                    .background(HubTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    LazyVStack(spacing: 13) {
                        ForEach(sites) { site in
                            siteCard(site)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 34)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(HubTheme.canvas)
    }

    private func siteCard(_ site: CommunitySite) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(HubTheme.accent)
                    .frame(width: 42, height: 42)
                    .background(HubTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))

                VStack(alignment: .leading, spacing: 3) {
                    Text(site.suggestedProviderName)
                        .modifier(HubTheme.scaledFont(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("公益站")
                        .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 5)

                Menu {
                    Button("编辑目录项", systemImage: "pencil") { onEdit(site) }
                    Button("删除目录项", systemImage: "trash", role: .destructive) { onDelete(site) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }
                .menuStyle(.borderlessButton)
                .help("公益站目录操作")
            }

            addressRow(title: "邀请链接", value: site.invitationURL, canOpen: true)
            addressRow(title: "API 调用地址", value: site.apiBaseURL, canOpen: false)

            HStack {
                Spacer()
                Button {
                    onCreateProvider(site)
                } label: {
                    Label("创建中转站", systemImage: "plus.app")
                }
                .buttonStyle(.borderedProminent)
                .tint(HubTheme.accent)
            }
        }
        .padding(18)
        .background(HubTheme.surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(HubTheme.separator.opacity(0.7), lineWidth: 1)
        }
    }

    private func addressRow(title: String, value: String, canOpen: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            Text(value)
                .modifier(HubTheme.scaledFont(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if canOpen, let url = URL(string: value) {
                Link(destination: url) {
                    Image(systemName: "arrow.up.right.square")
                }
                .help("打开邀请链接")
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.plain)
            .foregroundStyle(HubTheme.accent)
            .help("复制\(title)")
        }
    }
}

struct CommunitySiteEditorSheet: View {
    let existingSite: CommunitySite?
    let onSave: (UUID?, String, String) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var invitationURL: String
    @State private var apiBaseURL: String
    @State private var errorMessage: String?

    init(
        existingSite: CommunitySite?,
        onSave: @escaping (UUID?, String, String) throws -> Void
    ) {
        self.existingSite = existingSite
        self.onSave = onSave
        _invitationURL = State(initialValue: existingSite?.invitationURL ?? "")
        _apiBaseURL = State(initialValue: existingSite?.apiBaseURL ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("公益站信息") {
                    TextField("邀请链接", text: $invitationURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))

                    TextField("API 调用地址", text: $apiBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))

                    Text("目录只保存这两个地址。创建中转站时，名称从邀请链接域名生成，官网使用该链接的根域名。")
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
                Button(existingSite == nil ? "添加目录项" : "保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(18)
        }
        .frame(minWidth: 500, idealWidth: 560, maxWidth: 680, minHeight: 300)
        .onChange(of: invitationURL) { _, _ in errorMessage = nil }
        .onChange(of: apiBaseURL) { _, _ in errorMessage = nil }
    }

    private var canSave: Bool {
        !invitationURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        do {
            try onSave(existingSite?.id, invitationURL, apiBaseURL)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
