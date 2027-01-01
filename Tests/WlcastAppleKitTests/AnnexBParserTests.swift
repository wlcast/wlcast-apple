import XCTest
@testable import WlcastAppleKit
import WlcastFFI

final class AnnexBParserTests: XCTestCase {
    func testSplits3ByteAnd4ByteStartCodesAndExtractsSpsPps() {
        // SPS (0x67), PPS (0x68), SEI (0x06, skipped), IDR slice (0x65)
        let annexB = Data([
            0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0xE0, 0x1E,
            0x00, 0x00, 0x01, 0x68, 0xCE, 0x3C, 0x80,
            0x00, 0x00, 0x01, 0x06, 0x05, 0x04, 0xAA, 0xBB,
            0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21, 0xA0,
        ])

        let parsed = AnnexBParser.parseAccessUnit(annexB)
        XCTAssertEqual(parsed.sps, Data([0x67, 0x42, 0xE0, 0x1E]))
        XCTAssertEqual(parsed.pps, Data([0x68, 0xCE, 0x3C, 0x80]))
        XCTAssertTrue(parsed.isKeyframe)
        // AVCC: 4-byte big-endian length (5) + IDR NALU bytes
        XCTAssertEqual(
            parsed.avccPayload,
            Data([0x00, 0x00, 0x00, 0x05, 0x65, 0x88, 0x84, 0x21, 0xA0])
        )
    }

    func testNonKeyframePFrameDoesNotSetKeyframeFlag() {
        let annexB = Data([0x00, 0x00, 0x01, 0x41, 0x9A, 0x22])
        let parsed = AnnexBParser.parseAccessUnit(annexB)
        XCTAssertNil(parsed.sps)
        XCTAssertNil(parsed.pps)
        XCTAssertFalse(parsed.isKeyframe)
        XCTAssertEqual(parsed.avccPayload, Data([0x00, 0x00, 0x00, 0x03, 0x41, 0x9A, 0x22]))
    }

    func testEmptyOrShortInputReturnsEmpty() {
        let parsed = AnnexBParser.parseAccessUnit(Data([0x00, 0x00]))
        XCTAssertNil(parsed.sps)
        XCTAssertNil(parsed.pps)
        XCTAssertTrue(parsed.avccPayload.isEmpty)
        XCTAssertFalse(parsed.isKeyframe)
    }

    func testWlcastFfiTypesLinkCleanly() {
        let config = FfiConnectConfig(
            serverAddr: "wlcast-iroh:demo",
            localIp: nil,
            authToken: nil,
            tls: nil,
            videoOutput: .encodedAnnexB,
            audioOutput: .disabled
        )
        XCTAssertEqual(config.serverAddr, "wlcast-iroh:demo")
        _ = WlcastClient.self
    }
}
