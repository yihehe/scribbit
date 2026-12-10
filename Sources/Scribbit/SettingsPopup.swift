import AppKit
import SwiftUI
import ScribbitCore

/// View state only. AppSettings and Service Management remain controller-owned.
@MainActor
final class SettingsPopupState: ObservableObject {
    @Published var launchAtLogin = false
    @Published var loginRequiresApproval = false
}

struct AboutInfo: Equatable {
    let name: String
    let version: String?

    init(infoDictionary: [String: Any]?) {
        func text(_ key: String) -> String? {
            guard let value = infoDictionary?[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        name = text("CFBundleDisplayName") ?? text("CFBundleName") ?? "Scribbit"
        version = text("CFBundleShortVersionString")
    }
    var versionText: String { version.map { "Version \($0)" } ?? "" }
}

struct SettingsPopupView: View {
    @ObservedObject var model: NoteModel
    @ObservedObject var settings: SettingsPopupState
    var canChangeLogin = true
    let choose: () -> Void
    let create: () -> Void
    let loginChanged: () -> Void
    let speedChanged: (Double) -> Void
    let hoverDelayChanged: (Double) -> Void
    let dismissZoneChanged: (DismissZone) -> Void
    var noteHeightChanged: (Double) -> Void = { _ in }
    let about: () -> Void
    let quit: () -> Void
    var shortcuts: [ShortcutSection] = []
    /// The note's `.assets` folder name in image-enabled builds. Images need
    /// no folder permission, so settings says plainly where they are written.
    var imageFolderName: String? = nil
    /// The shortcut reference replaces the settings page inside the same
    /// popover rather than stacking a second popover on it.
    @State private var showsShortcuts = false

    var body: some View {
        Group {
            if showsShortcuts {
                ShortcutListView(sections: shortcuts) { showsShortcuts = false }
            } else {
                settingsPage
            }
        }
        .font(.callout)
        .padding(16)
        .frame(width: 320)
        .disabled(model.isBusy)
    }

    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(.headline).padding(.bottom, 8)
            Toggle(isOn: Binding(get: { settings.launchAtLogin }, set: { _ in loginChanged() })) {
                Text("Launch at Login").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small)
            .disabled(!canChangeLogin)
            .frame(minHeight: 26)
            if settings.loginRequiresApproval {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Allow Scribbit in macOS Login Settings to launch it at login.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Approve in Login Settings…", action: loginChanged)
                        .disabled(!canChangeLogin)
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(.quaternary).frame(width: 2) }
                .padding(.top, 4)
            }
            valueRow("Note height", NoteHeight.label(model.noteHeight)).padding(.top, 10)
            Slider(value: Binding(get: { model.noteHeight }, set: { value in
                noteHeightChanged(NoteHeight.normalized(value))
            }), in: NoteHeight.range, step: NoteHeight.step)
                .controlSize(.small)
                .accessibilityLabel("Note height")
                .accessibilityIdentifier("noteHeightSlider")
            valueRow("Hover to open", HoverDelay.label(model.hoverDelay)).padding(.top, 10)
            Slider(value: Binding(get: { model.hoverDelay }, set: { value in
                hoverDelayChanged(HoverDelay.normalized(value))
            }), in: HoverDelay.range, step: HoverDelay.step)
                .controlSize(.small)
                .accessibilityLabel("Hover delay before opening")
                .accessibilityIdentifier("hoverDelaySlider")
            Text("Close when pointer leaves").padding(.top, 10)
            DismissZoneSlider(zone: model.dismissZone, changed: dismissZoneChanged)
                .padding(.top, 4)
            valueRow("Animation speed", AnimationSpeed.label(model.animationSpeed)).padding(.top, 10)
            Slider(value: Binding(get: { model.animationSpeed }, set: speedChanged),
                   in: AnimationSpeed.range, step: 0.25)
                .controlSize(.small)
                .accessibilityLabel("Animation speed")
            Divider().padding(.vertical, 10)
            Text("Note file").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.bottom, 5)
            HStack(spacing: 6) {
                Button("Choose File…", action: choose)
                Button(model.isUntitled ? "Save As…" : "New File…", action: create)
            }
            if let imageFolderName {
                Text("Images are saved in “\(imageFolderName)” next to this note.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .accessibilityIdentifier("imageFolderCaption")
            }
            Divider().padding(.vertical, 10)
            // The menu bar is never shown (LSUIElement), so this reference is
            // the only place keyboard-only actions are discoverable.
            Button { showsShortcuts = true } label: {
                HStack {
                    Text("Keyboard Shortcuts")
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("keyboardShortcuts")
            HStack {
                Button("About", action: about)
                Spacer()
                Button("Quit Scribbit", action: quit)
            }
            .padding(.top, 12)
        }
        .accessibilityIdentifier("settingsPopup")
    }

    private func valueRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }
}

struct ShortcutListView: View {
    let sections: [ShortcutSection]
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: back) {
                Label("Settings", systemImage: "chevron.left")
            }
            .buttonStyle(.link)
            .accessibilityIdentifier("shortcutsBack")
            .padding(.bottom, 6)
            Text("Keyboard Shortcuts").font(.headline)
            ForEach(sections) { section in
                Divider().padding(.vertical, 8)
                Text(section.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.bottom, 4)
                ForEach(section.rows) { row in
                    HStack {
                        Text(row.title)
                        Spacer()
                        Text(row.keys.joined(separator: "  ")).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .accessibilityIdentifier("keyboardShortcutList")
    }
}

/// Native controls provide visible, stable popover anchors for both the gear
/// and Command-comma's collapsed-section fallback, without deferred layout.
struct NotchControlButton: NSViewRepresentable {
    let symbol: String
    let identifier: String
    let label: String
    let help: String
    var action: (NSButton) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol,
            accessibilityDescription: label)!, target: context.coordinator,
            action: #selector(Coordinator.open(_:)))
        button.isBordered = false
        configure(button)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.isEnabled = context.environment.isEnabled
        configure(button)
    }
    private func configure(_ button: NSButton) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.toolTip = help
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(label)
    }
    final class Coordinator: NSObject {
        var action: (NSButton) -> Void
        init(action: @escaping (NSButton) -> Void) { self.action = action }
        @objc func open(_ sender: NSButton) { action(sender) }
    }
}
