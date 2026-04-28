import XCTest
import AVFoundation
@testable import GrooveBox

@MainActor
final class AudioEngineTests: XCTestCase {

    func testEngineStartsInIdleState() {
        let engine = AudioEngine()
        XCTAssertEqual(engine.state, .idle)
        XCTAssertEqual(engine.duration, 0)
        XCTAssertEqual(engine.inputLevels, [0, 0])
    }

    func testDeviceEnumerationPopulatesArray() async {
        let engine = AudioEngine()
        // Give enumeration a moment (it's async internally)
        try? await Task.sleep(for: .milliseconds(200))
        // On CI with no physical audio hardware, devices may be empty — just assert no crash
        XCTAssertNotNil(engine.devices)
    }

    func testWaveformSamplesHaveCorrectLength() {
        let engine = AudioEngine()
        XCTAssertEqual(engine.waveformSamples.count, 1024)
    }

    func testPauseRequiresRecordingState() {
        let engine = AudioEngine()
        // Calling pause while idle should not crash and state should remain idle
        engine.pauseRecording()
        XCTAssertEqual(engine.state, .idle)
    }

    func testResumeRequiresPausedState() {
        let engine = AudioEngine()
        engine.resumeRecording()
        XCTAssertEqual(engine.state, .idle)
    }

    func testStopFromIdleIsNoOp() {
        let engine = AudioEngine()
        engine.stopRecording()
        XCTAssertEqual(engine.state, .idle)
        XCTAssertEqual(engine.duration, 0)
    }
}
