import AppKit
import UniformTypeIdentifiers

@MainActor
enum DataExportPanel {
    static func save(name: String, message: String, makeData: () throws -> Data) throws {
        let panel = NSSavePanel()
        panel.title = name
        panel.prompt = "导出"
        panel.message = message
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "\(name)-\(date.string(from: .now)).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try AccountDataExport.write(makeData(), to: url)
    }
}
