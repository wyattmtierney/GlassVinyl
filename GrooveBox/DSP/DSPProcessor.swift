import Foundation
import Accelerate

/// All DSP operations are pure static functions on [Float] arrays.
/// They work on copies of the data — the original recording is never mutated.
enum DSPProcessor {

    // MARK: - Click & Pop Removal

    /// Median-filter–based click removal.
    /// Samples that deviate from their neighbourhood median by more than `threshold`
    /// are replaced with the local median.
    static func removeClicks(from samples: [Float], threshold: Float = 0.15, windowSize: Int = 11) -> [Float] {
        guard samples.count > windowSize else { return samples }
        var result = samples
        let half = windowSize / 2

        for i in half..<(samples.count - half) {
            let window = Array(samples[(i - half)...(i + half)])
            let median = medianOf(window)
            if abs(samples[i] - median) > threshold {
                result[i] = median
            }
        }
        return result
    }

    // MARK: - Noise Reduction (spectral subtraction)

    /// Build a noise profile from a representative quiet region.
    /// `noiseRegion` should be a few seconds of silence/noise captured before the music.
    static func buildNoiseProfile(from noiseRegion: [Float], fftSize: Int = 2048) -> [Float] {
        guard noiseRegion.count >= fftSize else {
            return [Float](repeating: 0, count: fftSize / 2)
        }
        let log2n = vDSP_Length(log2(Float(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(FFT_RADIX2)) else {
            return [Float](repeating: 0, count: fftSize / 2)
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var realParts = [Float](noiseRegion.prefix(fftSize))
        var imagParts = [Float](repeating: 0, count: fftSize)

        var magnitudes = [Float](repeating: 0, count: fftSize / 2)
        realParts.withUnsafeMutableBufferPointer { realBuf in
            imagParts.withUnsafeMutableBufferPointer { imagBuf in
                var split = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(fftSize / 2))
            }
        }
        // Normalise
        var scale = Float(fftSize)
        vDSP_vsdiv(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(fftSize / 2))
        return magnitudes
    }

    /// Spectral subtraction noise reduction.
    /// - Parameters:
    ///   - samples: Input audio as Float array
    ///   - noiseProfile: Profile from `buildNoiseProfile`
    ///   - strength: 0 = no reduction, 1 = full subtraction (typical: 0.8–1.2 to overdrive slightly)
    static func reduceNoise(in samples: [Float], noiseProfile: [Float], strength: Float = 1.0, fftSize: Int = 2048) -> [Float] {
        guard samples.count >= fftSize, noiseProfile.count == fftSize / 2 else { return samples }
        let log2n = vDSP_Length(log2(Float(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(FFT_RADIX2)) else { return samples }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        let hopSize = fftSize / 2
        var output = [Float](repeating: 0, count: samples.count)

        var pos = 0
        while pos + fftSize <= samples.count {
            var frame = Array(samples[pos..<pos + fftSize])

            // Apply Hann window
            var window = [Float](repeating: 0, count: fftSize)
            vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
            vDSP_vmul(frame, 1, window, 1, &frame, 1, vDSP_Length(fftSize))

            var realParts = frame
            var imagParts = [Float](repeating: 0, count: fftSize)

            realParts.withUnsafeMutableBufferPointer { realBuf in
                imagParts.withUnsafeMutableBufferPointer { imagBuf in
                    var split = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))

                    // Spectral subtraction
                    var mags = [Float](repeating: 0, count: fftSize / 2)
                    vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(fftSize / 2))

                    for k in 0..<(fftSize / 2) {
                        let suppressed = max(mags[k] - noiseProfile[k] * strength, 0)
                        let scale = mags[k] > 0 ? suppressed / mags[k] : 0
                        split.realp[k] *= scale
                        split.imagp[k] *= scale
                    }

                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_INVERSE))

                    // Overlap-add
                    var invScale = 1.0 / Float(fftSize)
                    vDSP_vsmul(split.realp, 1, &invScale, split.realp, 1, vDSP_Length(fftSize))

                    for i in 0..<fftSize {
                        if pos + i < output.count {
                            output[pos + i] += split.realp[i] * window[i]
                        }
                    }
                }
            }
            pos += hopSize
        }
        return output
    }

    // MARK: - Hum / Rumble Filter (high-pass, ~20 Hz)

    /// Single-pole IIR high-pass filter. Removes DC offset and sub-sonic rumble.
    static func applyHighPassFilter(to samples: [Float], cutoffHz: Float = 20, sampleRate: Float = 44_100) -> [Float] {
        let rc   = 1.0 / (2.0 * .pi * cutoffHz)
        let dt   = 1.0 / sampleRate
        let alpha = rc / (rc + dt)

        var result = [Float](repeating: 0, count: samples.count)
        var prev: Float = samples.first ?? 0

        for i in 0..<samples.count {
            let filtered = alpha * (prev + samples[i] - (i == 0 ? samples[i] : samples[i - 1]))
            result[i] = filtered
            prev = filtered
        }
        return result
    }

    // MARK: - Silence Detection

    /// Returns silence-region boundaries (start, end) in sample indices.
    /// Use to auto-detect track gaps.
    static func detectSilenceRegions(
        in samples: [Float],
        rmsWindowSize: Int = 2205,   // ~50 ms at 44.1kHz
        threshold: Float = 0.002,
        minimumDurationSamples: Int = 88_200  // ~2 s at 44.1kHz
    ) -> [(start: Int, end: Int)] {
        guard samples.count > rmsWindowSize else { return [] }

        var silenceStart: Int? = nil
        var regions: [(Int, Int)] = []

        var i = 0
        while i + rmsWindowSize <= samples.count {
            let window = Array(samples[i..<i + rmsWindowSize])
            var rms: Float = 0
            vDSP_rmsqv(window, 1, &rms, vDSP_Length(rmsWindowSize))

            if rms < threshold {
                if silenceStart == nil { silenceStart = i }
            } else {
                if let start = silenceStart {
                    let duration = i - start
                    if duration >= minimumDurationSamples {
                        regions.append((start, i))
                    }
                    silenceStart = nil
                }
            }
            i += rmsWindowSize
        }
        return regions
    }

    // MARK: - Private helpers

    private static func medianOf(_ values: [Float]) -> Float {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
