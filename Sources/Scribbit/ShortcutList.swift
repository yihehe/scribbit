import AppKit

/// One row of the settings popup's Keyboard Shortcuts list.
struct ShortcutRow: Equatable, Identifiable {
    let title: String
    let keys: [String]
    var id: String { title }
}

/// One group of rows, from one top-level menu (Application, Note, Editing).
struct ShortcutSection: Equatable, Identifiable {
    let title: String
    let rows: [ShortcutRow]
    var id: String { title }
}

/// Builds the Keyboard Shortcuts list from the hidden NSApp.mainMenu, so the
/// list shows exactly the shortcuts that work. Each top-level menu becomes a
/// section; items with the same action share one row (Close Note: ⌘W and ⌘↩);
/// extraKeys adds shortcuts handled outside the menu, such as Escape.
enum ShortcutList {
    /// Display names for the hidden menus. The app menu has no title.
    static let sectionNames = ["": "Application", "File": "Note", "Edit": "Editing"]

    static func sections(from menu: NSMenu?, extraKeys: [Selector: [String]] = [:]) -> [ShortcutSection] {
        guard let menu else { return [] }
        return menu.items.compactMap { root -> ShortcutSection? in
            guard let submenu = root.submenu else { return nil }
            let rows = rows(in: submenu, extraKeys: extraKeys)
            guard !rows.isEmpty else { return nil }
            return ShortcutSection(title: sectionNames[submenu.title] ?? submenu.title, rows: rows)
        }
    }

    static func rows(in menu: NSMenu, extraKeys: [Selector: [String]] = [:]) -> [ShortcutRow] {
        var rows: [(action: Selector?, title: String, keys: [String])] = []
        func walk(_ menu: NSMenu) {
            for item in menu.items where !item.isHidden && !item.isSeparatorItem {
                if let submenu = item.submenu { walk(submenu); continue }
                guard !item.keyEquivalent.isEmpty else { continue }
                if let action = item.action, let index = rows.firstIndex(where: { $0.action == action }) {
                    rows[index].keys.append(keys(for: item))
                } else {
                    rows.append((item.action, item.title, [keys(for: item)]))
                }
            }
        }
        walk(menu)
        return rows.map { row in
            ShortcutRow(title: row.title, keys: row.keys + (row.action.flatMap { extraKeys[$0] } ?? []))
        }
    }

    /// Menu glyphs in the standard ⌃⌥⇧⌘ order. An uppercase letter key
    /// equivalent implies Shift, as AppKit treats it.
    static func keys(for item: NSMenuItem) -> String {
        var modifiers = item.keyEquivalentModifierMask
        let key = item.keyEquivalent
        if key.count == 1, key != key.lowercased() { modifiers.insert(.shift) }
        let named: [String: String] = ["\r": "↩", "\u{1b}": "⎋", "\t": "⇥", " ": "Space", "\u{7f}": "⌫"]
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + (named[key] ?? key.uppercased())
    }
}
