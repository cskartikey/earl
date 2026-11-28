import Testing
@testable import GAIA

@Suite struct M4StateTests {
    private func feed(_ hex: String...) -> M4State {
        var parser = GAIAParser()
        var state = M4State()
        for frame in parser.feed(hex.flatMap { [UInt8](hex: $0)! }) { state.apply(frame) }
        return state
    }

    @Test func initialStateDump() {
        let s = feed(
            "FF 03 00 01 04 95 05 02 03",          // wear: on head
            "FF 03 00 01 04 95 06 83 28",          // battery 40
            "FF 03 00 01 04 95 18 85 00",          // transparency switch off
            "FF 03 00 01 04 95 1A 85 01",          // ANC on
            "FF 03 00 06 04 95 1A 81 01 02 02 00 03 01", // anti-wind auto, adaptive on
            "FF 03 00 01 04 95 1A 83 00"           // level 0
        )
        #expect(s.battery == 40)
        #expect(s.onHead == true)
        #expect(s.ancOn == true)
        #expect(s.transparencySwitch == false)
        #expect(s.antiWind == 2)
        #expect(s.adaptive == true)
        #expect(s.mode == .anc)
    }

    @Test func doubleTapIsTransparency() {
        let s = feed("FF 03 00 01 04 95 1A 85 01", "FF 03 00 01 04 95 1A 83 64", "FF 03 00 01 04 95 18 85 01")
        #expect(s.mode == .transparency)
    }

    @Test func levelWithoutSwitchIsTransparency() {
        let s = feed("FF 03 00 01 04 95 1A 85 01", "FF 03 00 01 04 95 18 85 00", "FF 03 00 01 04 95 1A 83 64")
        #expect(s.mode == .transparency)
    }

    @Test func ancOffIsOff() {
        let s = feed("FF 03 00 01 04 95 1A 85 00", "FF 03 00 01 04 95 1A 83 00")
        #expect(s.mode == .off)
    }

    @Test func wearOff() {
        #expect(feed("FF 03 00 01 04 95 04 82 02").onHead == false)
    }

    @Test func getResponsesCount() {
        let s = feed("FF 03 00 06 04 95 1B 01 01 00 02 00 03 00", "FF 03 00 01 04 95 1B 05 00")
        #expect(s.antiWind == 0)
        #expect(s.adaptive == false)
        #expect(s.ancOn == false)
    }

    @Test func modeStepsNeverTouchTheSwitch() {
        for mode in NoiseMode.allCases {
            for adaptive in [true, false] {
                let frames = M4.steps(for: mode, transparencyLevel: 100, adaptive: adaptive).flatMap { $0 }
                #expect(!frames.contains { $0.command == 0x1804 })
            }
        }
    }

    @Test func transparencyTurnsAdaptiveOffFirst() {
        let steps = M4.steps(for: .transparency, transparencyLevel: 100, adaptive: true)
        #expect(steps.count == 2)
        #expect(steps[0].map(\.encoded) == [[UInt8](hex: "FF 03 00 02 04 95 1A 00 03 00")!])
        #expect(steps[1].map(\.encoded) == [
            [UInt8](hex: "FF 03 00 01 04 95 1A 04 01")!,
            [UInt8](hex: "FF 03 00 01 04 95 1A 02 64")!,
        ])
    }

    @Test func ancRestoresAdaptivePreference() {
        let on = M4.steps(for: .anc, transparencyLevel: 100, adaptive: true).flatMap { $0 }
        #expect(on.contains(M4.setAdaptive(true)))
        let off = M4.steps(for: .anc, transparencyLevel: 100, adaptive: false).flatMap { $0 }
        #expect(off.contains(M4.setAdaptive(false)))
    }

    @Test func ignoresRequestsAndOtherVendors() {
        var s = M4State()
        let request = s.apply(GAIAFrame(command: 0x1A04, payload: [1]))                 // a request, not a report
        let otherVendor = s.apply(GAIAFrame(vendor: 0x001D, command: 0x1A85, payload: [1]))
        #expect(!request)
        #expect(!otherVendor)
        #expect(s == M4State())
    }
}
