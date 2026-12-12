import Foundation
import Testing
@testable import CanonProtocol

@Suite struct CanonProtocolTests {
    @Test func uuids() {
        #expect(CanonUUID.primaryService == "00010000-0000-1000-0000-D8492FFFA821")
        #expect(CanonUUID.identity == "0001000A-0000-1000-0000-D8492FFFA821")
        #expect(CanonUUID.geoIndication == "00040003-0000-1000-0000-D8492FFFA821")
    }

    @Test func geoPacketNorthEast() {
        let fix = GeoFix(latitude: 38.7223, longitude: 9.1393, altitude: 120.5,
                         horizontalAccuracy: 10, timestamp: Date(timeIntervalSince1970: 1_000))
        let bytes = [UInt8](GeoPacket.encode(fix, sentAt: Date(timeIntervalSince1970: 1_760_000_000)))

        #expect(bytes.count == GeoPacket.length && bytes.count == 20)
        #expect(bytes[0] == 0x04)
        #expect(bytes[1] == UInt8(ascii: "N"))
        #expect(float(bytes, at: 2) == Float(38.7223))
        #expect(bytes[6] == UInt8(ascii: "E"))
        #expect(float(bytes, at: 7) == Float(9.1393))
        #expect(bytes[11] == UInt8(ascii: "+"))
        #expect(float(bytes, at: 12) == Float(120.5))
        #expect(uint32(bytes, at: 16) == 1_760_000_000)
        // The send time is used, not the fix's capture time. A Unix time has no
        // time zone, so the packet is the same wherever the phone is. Little-endian epoch: 1_760_000_000 = 0x68E7_7800
        #expect(Array(bytes[16...]) == [0x00, 0x78, 0xE7, 0x68])
    }

    /// The whole packet, with the floats encoded independently (Python's `struct.pack('<f')`).
    @Test func geoPacketBytes() {
        let fix = GeoFix(latitude: 38.7223, longitude: 9.1393, altitude: 120.5,
                         horizontalAccuracy: 10, timestamp: .now)
        #expect([UInt8](GeoPacket.encode(fix, sentAt: Date(timeIntervalSince1970: 1_760_000_000))) == [
            0x04, 0x4E, 0xA3, 0xE3, 0x1A, 0x42, 0x45, 0x93, 0x3A, 0x12,
            0x41, 0x2B, 0x00, 0x00, 0xF1, 0x42, 0x00, 0x78, 0xE7, 0x68,
        ])
    }

    @Test(arguments: [
        (0.0, 0.0, "N", "E"),
        (-0.0, -0.0, "N", "E"), // negative zero is not south or west
        (90.0, 180.0, "N", "E"),
        (-90.0, -180.0, "S", "W"),
    ])
    func geoPacketHemispheres(latitude: Double, longitude: Double, ns: String, ew: String) {
        let fix = GeoFix(latitude: latitude, longitude: longitude, altitude: 0, horizontalAccuracy: 5, timestamp: .now)
        let bytes = [UInt8](GeoPacket.encode(fix, sentAt: .now))
        #expect(bytes[1] == UInt8(ascii: Unicode.Scalar(ns)!))
        #expect(float(bytes, at: 2) == Float(abs(latitude)))
        #expect(bytes[6] == UInt8(ascii: Unicode.Scalar(ew)!))
        #expect(float(bytes, at: 7) == Float(abs(longitude)))
    }

    @Test(arguments: [
        (1_000.999, UInt32(1_000)), // rounds down
        (-5.0, 0), // before 1970
        (5_000_000_000.0, UInt32.max), // after 2106
        (.infinity, 0),
        (.nan, 0),
    ])
    func unixTimeIsClamped(seconds: Double, expected: UInt32) {
        #expect(GeoPacket.unixTime(Date(timeIntervalSince1970: seconds)) == expected)
    }

    @Test func fixValidity() {
        let valid = GeoFix(latitude: 90, longitude: -180, altitude: nil, horizontalAccuracy: 0, timestamp: .now)
        #expect(valid.isValid)
        var fix = valid
        fix.latitude = 90.1
        #expect(!fix.isValid)
        fix = valid
        fix.longitude = .nan
        #expect(!fix.isValid)
        fix = valid
        fix.horizontalAccuracy = -1
        #expect(!fix.isValid)
        fix = valid
        fix.altitude = .infinity
        #expect(!fix.isValid)
    }

    @Test func geoPacketSouthWestBelowSeaLevel() {
        let fix = GeoFix(latitude: -33.86, longitude: -151.2, altitude: -12,
                         horizontalAccuracy: 5, timestamp: Date(timeIntervalSince1970: 0))
        let bytes = [UInt8](GeoPacket.encode(fix, sentAt: .now))

        #expect(bytes[1] == UInt8(ascii: "S"))
        #expect(float(bytes, at: 2) == Float(33.86))
        #expect(bytes[6] == UInt8(ascii: "W"))
        #expect(float(bytes, at: 7) == Float(151.2))
        #expect(bytes[11] == UInt8(ascii: "-"))
        #expect(float(bytes, at: 12) == Float(12))
    }

    @Test func unknownAltitudeIsZero() {
        let fix = GeoFix(latitude: 1, longitude: 1, altitude: nil, horizontalAccuracy: 5, timestamp: .now)
        let bytes = [UInt8](GeoPacket.encode(fix, sentAt: .now))
        #expect(bytes[11] == UInt8(ascii: "+"))
        #expect(float(bytes, at: 12) == 0)
    }

    @Test func identifyHandshake() {
        let id = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
        let writes = Handshake.identify(deviceName: "Geo", appID: id)

        #expect(writes.map(\.characteristic) == [CanonUUID.pairing, CanonUUID.identity, CanonUUID.identity, CanonUUID.identity])
        #expect([UInt8](writes[0].value) == [0x01, 0x47, 0x65, 0x6F])
        #expect([UInt8](writes[1].value) == [0x03, 0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
                                             0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        #expect([UInt8](writes[2].value) == [0x04, 0x47, 0x65, 0x6F])
        #expect([UInt8](writes[3].value) == [0x05, 0x02])
    }

    @Test func identifyEncodesNameAsUTF8() {
        let id = UUID()
        #expect([UInt8](Handshake.identify(deviceName: "Câm", appID: id)[0].value) == [0x01, 0x43, 0xC3, 0xA2, 0x6D])
        let empty = Handshake.identify(deviceName: "", appID: id)
        #expect([UInt8](empty[0].value) == [0x01])
        #expect([UInt8](empty[2].value) == [0x04])
    }

    @Test func finishAndEnable() {
        #expect(Handshake.finish == [HandshakeWrite(CanonUUID.identity, [0x01])])
        #expect(Handshake.enableGeo == HandshakeWrite(CanonUUID.geoData, [0x01]))
    }

    @Test func indications() {
        #expect(PairResult(indication: Data([0x02])) == .accepted)
        #expect(PairResult(indication: Data([0x03])) == .rejected)
        #expect(PairResult(indication: Data()) == nil)
        #expect(GeoIndication(indication: Data([0x03])) == .request)
        #expect(GeoIndication(indication: Data([0x02])) == .enabled)
        #expect(GeoIndication(indication: Data([0x07])) == .other(0x07))
        #expect(GeoIndication(indication: Data()) == nil)
        // Only the first byte counts.
        #expect(PairResult(indication: Data([0x02, 0xFF])) == .accepted)
        #expect(PairResult(indication: Data([0x07])) == nil)
        #expect(GeoIndication(indication: Data([0x03, 0x01, 0x02])) == .request)
    }

    @Test func cameraStatus() {
        // Captured from an EOS R7 (switched off, then on).
        #expect(CameraStatus(manufacturerData: Data([0xA9, 0x01, 0x01, 0xF7, 0x32, 0x35, 0x26, 0x05])) == .off)
        #expect(CameraStatus(manufacturerData: Data([0xA9, 0x01, 0x01, 0xF7, 0x32, 0x35, 0x26, 0x02])) == .on)
        #expect(CameraStatus(manufacturerData: Data([0xA9, 0x01, 0x01, 0xF7, 0x32, 0x35, 0x26, 0x09])) == .other(0x09))
        #expect(CameraStatus(manufacturerData: Data([0x4C, 0x00, 0x01, 0xF7, 0x32, 0x35, 0x26, 0x02])) == nil)
        #expect(CameraStatus(manufacturerData: Data([0xA9, 0x01, 0x01])) == nil)
        #expect(CameraStatus(manufacturerData: Data([0xA9, 0x01])) == nil)
        #expect(CameraStatus(manufacturerData: Data([0xA9, 0x01, 0x01, 0xF7, 0x32, 0x35, 0x26])) == nil) // 7 bytes
        // Trailing bytes don't move the status byte.
        #expect(CameraStatus(manufacturerData: Data([0xA9, 0x01, 0x01, 0xF7, 0x32, 0x35, 0x26, 0x05, 0x02])) == .off)
        #expect(!CameraStatus.off.allowsConnecting)
        #expect(CameraStatus.on.allowsConnecting && CameraStatus.other(0x09).allowsConnecting)
    }

    private func float(_ bytes: [UInt8], at offset: Int) -> Float {
        Float(bitPattern: uint32(bytes, at: offset))
    }

    private func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
    }
}
