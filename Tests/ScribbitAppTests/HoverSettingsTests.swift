import Foundation
import Testing
@testable import Scribbit
import ScribbitCore

private final class HoverSettingsStore: NoteStore {
    func read(_ url: URL) throws -> Data { Data("note".utf8) }
    func save(_ data: Data, to url: URL, replacing baseline: Data) throws {}
}

struct HoverSettingsTests {
    @Test @MainActor func isolatedSettingUsesShorterDefaultAndNormalizesWrites() {
        let settings = AppSettings(isolated: true)
        #expect(settings.hoverDelay == HoverDelay.defaultValue)
        settings.hoverDelay = 0.35
        #expect(abs(settings.hoverDelay - 0.35) < 0.000_001)
        settings.hoverDelay = 0
        #expect(settings.hoverDelay == 0)
        #expect(HoverDelay.label(settings.hoverDelay) == "0 ms")
        settings.hoverDelay = 100
        #expect(settings.hoverDelay == HoverDelay.range.upperBound)
        settings.hoverDelay = .nan
        #expect(settings.hoverDelay == HoverDelay.defaultValue)
        settings.hoverDelay = .infinity
        #expect(settings.hoverDelay == HoverDelay.defaultValue)
        settings.hoverDelay = 0.124
        #expect(settings.hoverDelay == 0.1)
        #expect(AppSettings(isolated: true).hoverDelay == HoverDelay.defaultValue)
    }

    @Test @MainActor func noteHeightIsStoredNormalizedAndIndependent() {
        let settings = AppSettings(isolated: true)
        #expect(settings.noteHeight == NoteHeight.defaultValue)
        settings.noteHeight = 613
        #expect(settings.noteHeight == 620)
        settings.noteHeight = -5
        #expect(settings.noteHeight == NoteHeight.range.lowerBound)
        #expect(settings.hoverDelay == HoverDelay.defaultValue && settings.animationSpeed == 1)
        settings.reset()
        #expect(settings.noteHeight == NoteHeight.defaultValue)
    }

    @Test @MainActor func dismissZoneIsStoredNormalizedAndReset() {
        let settings = AppSettings(isolated: true)
        #expect(settings.dismissZone == .standard)
        settings.dismissZone = DismissZone(margin: 77, fullSpeed: 121)
        #expect(settings.dismissZone.margin == 80 && settings.dismissZone.fullSpeed == 120)
        settings.dismissZone = DismissZone(margin: 400, fullSpeed: 0)
        #expect(!settings.dismissZone.closesOnExit)
        #expect(settings.hoverDelay == HoverDelay.defaultValue && settings.animationSpeed == 1
                && settings.noteHeight == NoteHeight.defaultValue)
        settings.reset()
        #expect(settings.dismissZone == .standard)
        #expect(AppSettings(isolated: true).dismissZone == .standard)
    }

    @Test @MainActor func hoverPreferenceDoesNotChangeOtherSettings() {
        let settings = AppSettings(isolated: true)
        settings.animationSpeed = 1.75
        settings.hoverDelay = 0.5
        #expect(settings.animationSpeed == 1.75)
        settings.animationSpeed = 2
        #expect(settings.hoverDelay == 0.5)
        #expect(!settings.didOfferLogin)
        #expect(settings.bookmark == nil)
    }

    @Test @MainActor func fileLifecycleDoesNotResetConfiguredHoverDelay() async {
        let model = NoteModel(session: NoteSession(store: HoverSettingsStore()))
        #expect(model.hoverDelay == HoverDelay.defaultValue)
        model.hoverDelay = 0.5
        let url = URL(fileURLWithPath: "/example/hover-settings.md")
        _ = await model.open(url)
        #expect(model.hoverDelay == 0.5)
        await model.reload()
        #expect(model.hoverDelay == 0.5)
        _ = await model.close()
        #expect(model.hoverDelay == 0.5)
        _ = await model.open(url)
        #expect(model.hoverDelay == 0.5)
    }
}
