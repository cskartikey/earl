import Testing
@testable import GAIA

@Suite struct GAIAFrameTests {
    @Test func encodesBatteryRequest() {
        let frame = GAIAFrame(command: SennheiserCommand.batteryGet)
        #expect(frame.encoded == [0xFF, 0x03, 0x00, 0x00, 0x04, 0x95, 0x06, 0x03])
    }

    @Test func encodesANCOn() {
        let frame = GAIAFrame(command: SennheiserCommand.ancSet, payload: [0x01])
        #expect(frame.encoded == [UInt8](hex: "FF 03 00 01 04 95 1A 04 01"))
    }

    @Test func parsesBatteryResponse() {
        var parser = GAIAParser()
        let frames = parser.feed([UInt8](hex: "FF 03 00 01 04 95 07 03 2A")!)
        #expect(frames.count == 1)
        #expect(frames[0].kind == .response)
        #expect(frames[0].baseCommand == SennheiserCommand.batteryGet)
        #expect(frames[0].payload == [42])
    }

    @Test func parsesSplitAndMergedFrames() {
        var parser = GAIAParser()
        let a = [UInt8](hex: "FF 03 00 01 04 95 07 03 2A")!
        let b = [UInt8](hex: "FF 03 00 01 04 95 1A 85 01")!
        let stream = a + b
        #expect(parser.feed(Array(stream[0..<5])).isEmpty)
        let frames = parser.feed(Array(stream[5...]))
        #expect(frames.count == 2)
        #expect(frames[1].kind == .notification)
        // Notification IDs are their own namespace: 1A85 is not 1A04's notification.
        #expect(frames[1].baseCommand == 0x1A05)
    }

    @Test func skipsLeadingGarbage() {
        var parser = GAIAParser()
        let frames = parser.feed([0x00, 0x12] + [UInt8](hex: "FF 03 00 00 04 95 06 03")!)
        #expect(frames.count == 1)
    }

    @Test func parsesHexVariants() {
        #expect([UInt8](hex: "0x1A04") == [0x1A, 0x04])
        #expect([UInt8](hex: "1a:04") == [0x1A, 0x04])
        #expect([UInt8](hex: "1A0") == nil)
        #expect(parseHex16("001D") == 0x001D)
    }
}
