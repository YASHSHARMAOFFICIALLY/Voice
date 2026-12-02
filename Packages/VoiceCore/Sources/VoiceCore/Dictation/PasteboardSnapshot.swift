import AppKit

/// A copy of everything on a pasteboard: every item with every type it carries.
public struct PasteboardSnapshot: Equatable, Sendable {
    public let items: [[String: Data]]

    public init(of pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            var contents: [String: Data] = [:]
            for type in item.types {
                contents[type.rawValue] = item.data(forType: type)
            }
            return contents
        }
    }

    /// Puts the snapshot back, replacing the current contents.
    public func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restored = items.map { contents -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in contents {
                item.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return item
        }
        if !restored.isEmpty {
            pasteboard.writeObjects(restored)
        }
    }
}
