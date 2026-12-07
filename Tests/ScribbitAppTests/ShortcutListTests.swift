import AppKit
import Testing
@testable import Scribbit

@MainActor
struct ShortcutListTests {
    private final class Target: NSObject {
        @objc func close() {}
        @objc func save() {}
        @objc func image() {}
        @objc func describe() {}
        @objc func redo() {}
        @objc func hidden() {}
        @objc func unreachable() {}
    }

    private func item(_ title: String, _ action: Selector, _ key: String,
                      _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    @Test func listsMenuShortcutsInOrderAndMergesSharedActions() {
        let main = NSMenu(), file = NSMenu(title: "File"), edit = NSMenu(title: "Edit")
        file.addItem(item("Save", #selector(Target.save), "s"))
        file.addItem(item("Close Note", #selector(Target.close), "w"))
        file.addItem(item("Done", #selector(Target.close), "\r"))
        file.addItem(.separator())
        file.addItem(item("Choose Image…", #selector(Target.image), "i", [.command, .shift]))
        file.addItem(item("Edit Image Description…", #selector(Target.describe), "i", [.command, .option]))
        file.addItem(item("No Shortcut", #selector(Target.unreachable), ""))
        let hidden = item("Hidden", #selector(Target.hidden), "h")
        hidden.isHidden = true
        file.addItem(hidden)
        edit.addItem(item("Redo", #selector(Target.redo), "Z"))
        for (title, submenu) in [("File", file), ("Edit", edit)] {
            let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            root.submenu = submenu
            main.addItem(root)
        }

        let sections = ShortcutList.sections(from: main, extraKeys: [#selector(Target.close): ["⎋"]])
        #expect(sections == [
            ShortcutSection(title: "Note", rows: [
                ShortcutRow(title: "Save", keys: ["⌘S"]),
                ShortcutRow(title: "Close Note", keys: ["⌘W", "⌘↩", "⎋"]),
                ShortcutRow(title: "Choose Image…", keys: ["⇧⌘I"]),
                ShortcutRow(title: "Edit Image Description…", keys: ["⌥⌘I"]),
            ]),
            ShortcutSection(title: "Editing", rows: [ShortcutRow(title: "Redo", keys: ["⇧⌘Z"])]),
        ])
    }

    @Test func untitledAppMenuIsTheApplicationSectionAndEmptyMenusAreSkipped() {
        let main = NSMenu()
        let app = NSMenu(), empty = NSMenu(title: "Empty")
        app.addItem(item("Quit Scribbit", #selector(Target.save), "q"))
        empty.addItem(item("No Shortcut", #selector(Target.unreachable), ""))
        for submenu in [app, empty] {
            let root = NSMenuItem()
            root.submenu = submenu
            main.addItem(root)
        }
        #expect(ShortcutList.sections(from: main) == [
            ShortcutSection(title: "Application", rows: [ShortcutRow(title: "Quit Scribbit", keys: ["⌘Q"])]),
        ])
    }

    @Test func emptyOrMissingMenuHasNoRows() {
        #expect(ShortcutList.sections(from: nil).isEmpty)
        #expect(ShortcutList.sections(from: NSMenu()).isEmpty)
    }
}
