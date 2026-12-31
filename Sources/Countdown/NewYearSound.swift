import AppKit

/// The sounds of `newyear`, made in code so the app needs no sound files: a bright synth "paa" for each of the
/// last nine seconds, and a long chord at midnight.
final class NewYearSound {
    private var counts: [Int: NSSound] = [:]
    private var finale: NSSound?

    /// Makes the sounds in the background; they are ready well before the first one is needed.
    func prepare() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // C major; the last three seconds climb F, G, high G to lead into the finale.
            let usual = Self.wave(notes: [523.25, 659.25, 783.99], length: 0.8, decay: 4.5)
            let three = Self.wave(notes: [698.46, 880.00, 1046.50], length: 0.8, decay: 4.5)
            let two = Self.wave(notes: [783.99, 987.77, 1174.66], length: 0.8, decay: 4.5)
            let one = Self.wave(notes: [987.77, 1174.66, 1567.98], length: 0.9, decay: 3.5)
            let finale = Self.wave(notes: [130.81, 261.63, 523.25, 659.25, 783.99, 1046.50, 1318.51, 2093.00],
                                   length: 4.5, decay: 0.9, stagger: 0.07)
            DispatchQueue.main.async {
                guard let self else { return }
                for second in 1...9 { self.counts[second] = NSSound(data: [1: one, 2: two, 3: three][second] ?? usual) }
                self.finale = NSSound(data: finale)
            }
        }
    }

    func playCount(_ second: Int) { counts[second]?.play() }
    func playFinale() { finale?.play() }

    func stop() {
        for sound in counts.values { sound.stop() }
        finale?.stop()
    }

    /// A 16-bit mono WAV of the notes together. The overtones open just after the start and then fade,
    /// which makes the "pa-a" of a synth brass. `stagger` starts each note a little after the one before.
    static func wave(notes: [Double], length: Double, decay: Double, stagger: Double = 0) -> Data {
        let rate = 32000.0
        let count = Int(length * rate)
        var samples = [Double](repeating: 0, count: count)
        for (index, note) in notes.enumerated() {
            let offset = Int(Double(index) * stagger * rate)
            // Two slightly detuned voices sound wider than one.
            for frequency in [note * 0.997, note * 1.003] {
                for harmonic in 1...7 where frequency * Double(harmonic) < 12000 {
                    let step = 2 * Double.pi * frequency * Double(harmonic) / rate
                    let level = 1 / Double(harmonic)
                    for i in offset..<count {
                        let t = Double(i - offset) / rate
                        let open = min(1, t / 0.06) * exp(-decay * 0.5 * t)
                        let bright = harmonic == 1 ? 1 : pow(open, Double(harmonic - 1) * 0.35)
                        samples[i] += sin(step * Double(i - offset)) * level * bright * min(1, t / 0.012) * exp(-decay * t)
                    }
                }
            }
        }
        // Fade the very end to silence so it does not click.
        let fade = min(count, Int(0.05 * rate))
        for i in 0..<fade { samples[count - 1 - i] *= Double(i) / Double(fade) }
        let gain = 0.75 * 32767 / max(samples.reduce(0) { max($0, abs($1)) }, 0.001)

        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1)) // PCM, mono
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(count * 2))
        for sample in samples { append(Int16(sample * gain)) }
        return data
    }
}
