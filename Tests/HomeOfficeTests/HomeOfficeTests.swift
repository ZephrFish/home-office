import Foundation
import Testing
@testable import HomeOffice

struct VersionTests {
    @Test func comparesNumbersRatherThanText() throws {
        #expect(try #require(Version("1.10.0")) > #require(Version("1.9.9")))
        #expect(Version("v1.1") == Version("1.1.0"))
        #expect(Version("1.2.0-beta") == nil)
        #expect(Version("1..2") == nil)
        #expect(Version("") == nil)
    }

    @Test func offersOnlyNewerVersionsThatWereNotSkipped() throws {
        let current = try #require(Version("1.1.0"))
        func offer(_ latest: String?, skipped: String? = nil) -> String? {
            UpdateModel.offer(latest.flatMap(Version.init), current: current, skipped: skipped.flatMap(Version.init))?.description
        }
        #expect(offer(nil) == nil)
        #expect(offer("1.0.0") == nil)
        #expect(offer("1.1.0") == nil)
        #expect(offer("1.2.0") == "1.2.0")
        #expect(offer("1.2.0", skipped: "1.2.0") == nil)
        #expect(offer("1.2.1", skipped: "1.2.0") == "1.2.1")
    }

    @Test func ignoresAnswersThatAreNoRelease() {
        #expect(UpdateModel.version(in: Data(#"{"tag_name":"v1.2.0","other":1}"#.utf8)) == Version("1.2"))
        #expect(UpdateModel.version(in: Data(#"{"message":"API rate limit exceeded"}"#.utf8)) == nil)
        #expect(UpdateModel.version(in: Data("<html>".utf8)) == nil)
    }
}

struct MonitorInputTests {
    private func codes(_ text: String) -> [UInt8] { MonitorInput.list(in: text).map(\.code) }

    @Test func readsOnlyTheInputControl() {
        #expect(codes("(prot(monitor)type(LCD)vcp(02 10 14(05 60 08) 60(0F 11 1B) 62)mccs_ver(2.1))") == [0x0F, 0x11, 0x1B])
        #expect(codes("(vcp(02 10 60 (0F 0F 11)))") == [0x0F, 0x11])
        #expect(codes("(vcp(021060(1112)62))").isEmpty)
    }

    @Test func copesWithMissingOrCutOffLists() {
        #expect(codes("").isEmpty)
        #expect(codes("(vcp(02 10 60 62))").isEmpty)
        #expect(codes("(prot(monitor))").isEmpty)
        #expect(codes("(vcp(02 60(0F 11") == [0x0F])
    }
}

struct WorldClockTests {
    private func difference(_ zone: String, from here: String, at time: String) throws -> String {
        try WorldClocks.difference(
            of: #require(TimeZone(identifier: zone)), from: #require(TimeZone(identifier: here)),
            at: Date(time, strategy: .iso8601))
    }

    @Test func tellsOffsetsAndOtherDays() throws {
        #expect(try difference("America/New_York", from: "Europe/London", at: "2026-12-31T12:00:00Z") == "−5 h")
        #expect(try difference("Asia/Kolkata", from: "Europe/London", at: "2026-12-31T12:00:00Z") == "+5:30 h")
        #expect(try difference("Europe/Lisbon", from: "Europe/London", at: "2026-12-31T12:00:00Z") == "Same time")
        #expect(try difference("Asia/Tokyo", from: "Europe/London", at: "2026-12-31T20:00:00Z") == "Tomorrow, +9 h")
        #expect(try difference("America/Los_Angeles", from: "Europe/London", at: "2027-01-01T03:00:00Z") == "Yesterday, −8 h")
        // Clocks change on different days: for two weeks in March the difference is smaller.
        #expect(try difference("America/New_York", from: "Europe/London", at: "2026-03-20T12:00:00Z") == "−4 h")
    }

    @Test func findsCitiesWithoutAccentsOrCase() {
        #expect(WorldClocks.search("são paulo").first == "America/Sao_Paulo")
        #expect(WorldClocks.search(" new y").first == "America/New_York")
        #expect(WorldClocks.search("  ").isEmpty)
        #expect(WorldClocks.search("nowhere at all").isEmpty)
    }
}

struct BluetoothTests {
    @Test func matchesAddressesOfReportsAndOutputs() {
        #expect(HeadphonesModel.address("a0:b1:c2:d3:e4:f5") == "A0B1C2D3E4F5")
        #expect(HeadphonesModel.address("A0-B1-C2-D3-E4-F5:output") == "A0B1C2D3E4F5")
        #expect(HeadphonesModel.address("BuiltInSpeakerDevice") == nil)
        #expect(HeadphonesModel.address("") == nil)
    }

    @Test func listsOnlyAudioDevicesThatAreNotConnected() {
        let report = Data("""
            {"SPBluetoothDataType":[{
              "device_connected":[{"Buds":{"device_minorType":"Headphones","device_address":"00:00:00:00:00:01"}}],
              "device_not_connected":[
                {"Pods":{"device_minorType":"Headphones","device_address":"00:00:00:00:00:02"}},
                {"Phone":{"device_address":"00:00:00:00:00:03"}},
                {"Keys":{"device_minorType":"Keyboard","device_address":"00:00:00:00:00:04"}}]}]}
            """.utf8)
        #expect(SystemModel.pairedAudio(report: report).map(\.name) == ["Pods"])
        #expect(SystemModel.pairedAudio(report: Data()).isEmpty)
    }
}

struct ModeTests {
    private func mode(_ output: String?, volume: Float = 1) -> DeskMode {
        DeskMode(
            name: "Test", apps: [.init(uid: "app", volume: volume, muted: false, output: output)], brightness: [:],
            keepsAwake: false)
    }

    @Test func returnsAnAppToItsOutputUnlessItWasMovedSince() {
        let back = mode("").undoing(mode("speaker"), current: mode("speaker"))
        #expect(back.apps?.first?.output == "")
        #expect(mode("").undoing(mode("speaker"), current: mode("headphones")).apps?.isEmpty == true)
    }

    /// Those don't say where apps play.
    @Test func readsModesOfVersion1() throws {
        let saved = #"{"name":"Old","apps":[{"uid":"app","volume":0.5,"muted":false}],"brightness":{},"keepsAwake":false}"#
        let old = try JSONDecoder().decode(DeskMode.self, from: Data(saved.utf8))
        #expect(old.apps?.first?.output == nil)
        #expect(mode("", volume: 1).undoing(old, current: mode("", volume: 0.5)).apps?.first?.volume == 1)
    }
}

struct MonitorReportTests {
    @Test func namesTheInputInTheLowerByte() {
        let monitor = MonitorDetails(
            id: "", name: "DELL", maker: "DEL", product: "436A", year: 2026, brightness: .silent, volume: .silent,
            input: .value(current: 0x1919, maximum: 14), inputs: [])
        #expect(MonitorReport.text(monitors: [monitor], outputs: [], version: "", system: "", mac: "").contains("Input: Thunderbolt"))
    }

    @Test func describesWhatMonitorsAnswer() {
        let monitor = MonitorDetails(
            id: "10ac994242383536", name: "DELL", maker: "DEL", product: "4299", year: 2024,
            brightness: .value(current: 75, maximum: 100), volume: .unsupported, input: .empty, inputs: [])
        let text = MonitorReport.text(
            monitors: [monitor], outputs: [], version: "1.1.0", system: "27.2", mac: "Mac16,12")
        #expect(text.contains("Brightness: 75 of 100"))
        #expect(text.contains("Volume: not supported"))
        #expect(text.contains("Input: answers without a value"))
        // The end of the identifier is the serial number.
        #expect(!text.contains("42383536"))
        #expect(MonitorReport.text(monitors: [], outputs: [], version: "", system: "", mac: "").contains("No external monitor"))
    }
}
