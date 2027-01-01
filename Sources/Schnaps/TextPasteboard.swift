import AppKit

@MainActor
protocol TextPasteboard {
    func replaceText(_ text: String) -> Bool
}

extension NSPasteboard: TextPasteboard {
    func replaceText(_ text: String) -> Bool {
        clearContents()
        return setString(text, forType: .string)
    }
}
