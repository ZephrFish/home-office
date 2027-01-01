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
        #expect(UpdateModel.release(in: Data(#"{"tag_name":"v1.2.0","other":1}"#.utf8))?.version == Version("1.2"))
        #expect(UpdateModel.release(in: Data(#"{"message":"API rate limit exceeded"}"#.utf8)) == nil)
        #expect(UpdateModel.release(in: Data("<html>".utf8)) == nil)
    }

    @Test func findsTheZippedAppAmongTheFiles() {
        let answer = #"""
            {"tag_name":"v1.2.0","assets":[{"name":"notes.txt","browser_download_url":"https://example.com/notes.txt"},
            {"name":"Home-Office-1.2.0.zip","browser_download_url":"https://example.com/app.zip"}]}
            """#
        #expect(UpdateModel.release(in: Data(answer.utf8))?.archive?.lastPathComponent == "app.zip")
        #expect(UpdateModel.release(in: Data(#"{"tag_name":"v1.2.0","assets":[]}"#.utf8))?.archive == nil)
    }
}

struct ToneTests {
    /// Level of a sine after the renderer has settled, compared to before, for each channel.
    private func gain(_ tone: Tone, at frequency: Double, rate: Double = 48_000, gain: Float = 1, channels: Int = 2) -> [Double] {
        let frames = Int(rate)
        let input = (0..<frames).flatMap { frame in
            [Float](repeating: Float(0.1 * sin(2 * .pi * frequency * Double(frame) / rate)), count: 2)
        }
        var output = [Float](repeating: 0, count: frames * channels)
        let target = ToneRenderer.Target(gain: gain, tone: tone)
        var renderer = ToneRenderer(sampleRate: rate, target: target)
        defer { renderer.deallocate() }
        // In blocks, as the device asks for them.
        for start in stride(from: 0, to: frames - 512, by: 512) {
            input.withUnsafeBufferPointer { from in
                output.withUnsafeMutableBufferPointer { to in
                    renderer.render(
                        from.baseAddress! + start * 2, channels: 2, bytes: 512 * 2 * 4,
                        into: to.baseAddress! + start * channels, channels: channels, bytes: 512 * channels * 4, target: target)
                }
            }
        }
        return (0..<channels).map { channel in
            let half = (frames / 4..<frames * 3 / 4).map { Double(output[$0 * channels + channel]) }
            return (half.reduce(0) { $0 + $1 * $1 } / Double(half.count)).squareRoot() / (0.1 / 2.0.squareRoot())
        }
    }

    private func decibels(_ gains: [Double]) -> Double { 20 * log10(gains[0]) }

    @Test func eachBandChangesItsPartOnly() {
        #expect(abs(decibels(gain(Tone(bass: 12), at: 30)) - 12) < 0.5)
        #expect(abs(decibels(gain(Tone(bass: 12), at: 5000))) < 0.2)
        #expect(abs(decibels(gain(Tone(middle: -12), at: 1000)) + 12) < 0.2)
        #expect(abs(decibels(gain(Tone(treble: -12), at: 18_000)) + 12) < 0.5)
        #expect(abs(decibels(gain(Tone(treble: -12), at: 100))) < 0.2)
    }

    @Test func leavesFlatSoundAlone() {
        #expect(gain(Tone(), at: 440).allSatisfy { abs($0 - 1) < 0.001 })
        #expect(gain(Tone(), at: 440, gain: 0.25).allSatisfy { abs($0 - 0.25) < 0.001 })
    }

    @Test func balanceLowersOnlyTheOtherSide() {
        let right = gain(Tone(balance: 0.5), at: 440)
        #expect(abs(right[0] - 0.5) < 0.001 && abs(right[1] - 1) < 0.001)
        #expect(gain(Tone(balance: -1), at: 440)[1] < 0.001)
        // A single speaker keeps playing.
        #expect(abs(gain(Tone(balance: -1), at: 440, channels: 1)[0] - 1) < 0.001)
    }

    @Test func changesWithoutClicksAndReturnsToTheOriginal() {
        let block = 512
        var renderer = ToneRenderer(sampleRate: 48_000, target: .init(gain: 1, tone: Tone()))
        defer { renderer.deallocate() }
        var (last, largestStep, largestError): (Float, Float, Float) = (0, 0, 0)
        for index in 0..<300 {
            let input = (0..<block).map { Float(0.1 * sin(2 * .pi * 60 * Double(index * block + $0) / 48_000)) }
            var output = [Float](repeating: 0, count: block)
            let tone = (50..<150).contains(index) ? Tone(bass: 12) : Tone()
            renderer.render(
                input, channels: 1, bytes: block * 4, into: &output, channels: 1, bytes: block * 4,
                target: .init(gain: 1, tone: tone))
            for (sample, original) in zip(output, input) {
                largestStep = max(largestStep, abs(sample - last))
                last = sample
                if index >= 250 { largestError = max(largestError, abs(sample - original)) }
            }
        }
        // The boosted sine itself moves by 0.0031 at most.
        #expect(largestStep < 0.004)
        #expect(largestError < 0.0001)
    }

    /// Headsets in a call.
    @Test func staysStableAtLowRates() {
        #expect(gain(Tone(bass: 12, middle: 12, treble: 12), at: 300, rate: 8000).allSatisfy { $0.isFinite && $0 < 20 })
    }

    @Test func neverGetsLouderThanTheOriginal() {
        for tone in [Tone(bass: 12), Tone(bass: 12, middle: 12, treble: 12), Tone(bass: -12, treble: 6), Tone(middle: 3)] {
            for frequency in [25.0, 60, 120, 400, 1000, 2500, 6000, 15_000] {
                #expect(gain(tone, at: frequency, gain: tone.headroom)[0] < 1.02)
            }
        }
        #expect(Tone(bass: -12, treble: -3).headroom == 1)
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

    @Test func showsTheTimeAsTheRegionDoes() throws {
        func face(_ region: String, _ time: String, seconds: Bool = false) throws -> DesktopClock.Face {
            try DesktopClock.face(
                Date("2026-12-31T\(time)Z", strategy: .iso8601), seconds: seconds,
                uses24Hours: DesktopClock.uses24Hours(Locale(identifier: region)), zone: .gmt)
        }
        #expect(try face("en_GB", "09:05:07") == .init(digits: "09:05", isAfternoon: nil))
        #expect(try face("en_GB", "00:00:09", seconds: true) == .init(digits: "00:00:09", isAfternoon: nil))
        #expect(try face("en_US", "09:05:07") == .init(digits: " 9:05", isAfternoon: false))
        // Noon and midnight are both 12.
        #expect(try face("en_US", "12:30:00") == .init(digits: "12:30", isAfternoon: true))
        #expect(try face("en_US", "00:30:00") == .init(digits: "12:30", isAfternoon: false))
        #expect(try face("en_US", "23:59:59", seconds: true) == .init(digits: "11:59:59", isAfternoon: true))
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

    @Test func returnsTheToneUnlessItWasChangedSince() {
        func mode(_ tone: Tone?) -> DeskMode {
            DeskMode(name: "Test", output: .init(uid: "a", volume: 1, muted: false, tone: tone), brightness: [:], keepsAwake: false)
        }
        #expect(mode(Tone()).undoing(mode(Tone(bass: 6)), current: mode(Tone(bass: 6))).output?.tone == Tone())
        #expect(mode(Tone()).undoing(mode(Tone(bass: 6)), current: mode(Tone(bass: 3))).output == nil)
        // Modes from before there were tones.
        #expect(mode(Tone()).undoing(mode(nil), current: mode(Tone(bass: 3))).output?.uid == "a")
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
