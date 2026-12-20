import AppKit

struct PasteboardSnapshot {
    struct SavedItem {
        let entries: [(NSPasteboard.PasteboardType, Data)]
    }

    let items: [SavedItem]

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let savedItems: [SavedItem] = (pasteboard.pasteboardItems ?? []).compactMap { item in
            var entries: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                if let data = item.data(forType: type) {
                    entries.append((type, data))
                }
            }
            return entries.isEmpty ? nil : SavedItem(entries: entries)
        }
        return PasteboardSnapshot(items: savedItems)
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }

        let restoredItems: [NSPasteboardItem] = items.map { saved in
            let item = NSPasteboardItem()
            for (type, data) in saved.entries {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restoredItems)
    }
}
