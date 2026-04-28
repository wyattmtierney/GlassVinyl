import XCTest
@testable import GrooveBox

final class DSPProcessorTests: XCTestCase {

    // MARK: - High-pass filter

    func testHighPassFilterRemovesDC() {
        // A constant (DC) signal should be zeroed by the high-pass filter
        let dc = [Float](repeating: 1.0, count: 4096)
        let filtered = DSPProcessor.applyHighPassFilter(to: dc, cutoffHz: 20, sampleRate: 44_100)
        // Allow settling time — check the tail
        let tail = Array(filtered.suffix(1024))
        let maxAbs = tail.map(abs).max() ?? 0
        XCTAssertLessThan(maxAbs, 0.05, "DC should be suppressed after filter settling")
    }

    func testHighPassFilterPreservesAmplitude() {
        // A 1 kHz sine should pass through with minimal attenuation
        let sr: Float = 44_100
        let freq: Float = 1000
        let samples = (0..<4096).map { i in sin(2 * .pi * freq * Float(i) / sr) }
        let filtered = DSPProcessor.applyHighPassFilter(to: samples, cutoffHz: 20, sampleRate: sr)
        let tail = Array(filtered.suffix(2048))
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        // RMS of a 0 dBFS sine ≈ 0.707; allow down to −3 dB
        XCTAssertGreaterThan(rms, 0.5, "1 kHz signal should pass through the high-pass filter")
    }

    // MARK: - Click removal

    func testClickRemovalReducesSpikes() {
        var samples = [Float](repeating: 0.1, count: 1024)
        // Insert clicks
        samples[100] = 0.95
        samples[500] = -0.9
        let cleaned = DSPProcessor.removeClicks(from: samples, threshold: 0.2)
        XCTAssertLessThan(abs(cleaned[100]), 0.3, "Click at 100 should be reduced")
        XCTAssertLessThan(abs(cleaned[500]), 0.3, "Click at 500 should be reduced")
    }

    func testClickRemovalPreservesNormalAudio() {
        let samples = (0..<1024).map { Float($0 % 2 == 0 ? 0.1 : -0.1) }
        let cleaned = DSPProcessor.removeClicks(from: samples, threshold: 0.5)
        let changed = zip(samples, cleaned).filter { abs($0.0 - $0.1) > 0.001 }.count
        XCTAssertLessThan(changed, 10, "Normal audio below threshold should be largely unchanged")
    }

    // MARK: - Silence detection

    func testSilenceDetection() {
        var samples = [Float](repeating: 0.5, count: 44_100 * 10)   // 10 s of signal
        // Insert 3-second silence gap starting at t=4s
        let gapStart = 44_100 * 4
        let gapEnd   = 44_100 * 7
        for i in gapStart..<gapEnd { samples[i] = 0 }

        let regions = DSPProcessor.detectSilenceRegions(
            in: samples,
            threshold: 0.002,
            minimumDurationSamples: 44_100   // 1-second minimum
        )
        XCTAssertEqual(regions.count, 1, "Should detect exactly one silence region")
        XCTAssertLessThan(abs(regions[0].start - gapStart), 4410, "Silence start within ±100 ms")
        XCTAssertLessThan(abs(regions[0].end   - gapEnd),   4410, "Silence end within ±100 ms")
    }

    func testNoFalseSilenceInLoudSignal() {
        let samples = (0..<88_200).map { i in sin(Float(i) * 0.1) * 0.5 }
        let regions = DSPProcessor.detectSilenceRegions(in: samples, threshold: 0.002)
        XCTAssertEqual(regions.count, 0, "Loud signal should produce no silence regions")
    }

    // MARK: - Noise profile

    func testNoiseProfileHasCorrectLength() {
        let noise = [Float](repeating: 0.001, count: 4096)
        let profile = DSPProcessor.buildNoiseProfile(from: noise, fftSize: 2048)
        XCTAssertEqual(profile.count, 1024)   // fftSize / 2
    }
}
