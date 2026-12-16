// Original 30 s promo track for Turvy, synthesized from scratch: playful broken-beat marimba pop in
// E-flat major with a Lydian raised 4th (A natural) at 120 BPM. Progression I – II – IV – I
// (E-flat add9, F major, A-flat maj7, E-flat maj7#11). FM marimba and kalimba plucks, a round sine bass
// with short slides, an airy pad, glockenspiel sparkles. The hook is the "flip": a short motif that rises,
// answered by its mirror inversion that falls.
//
// Run from the repo root:
//
//   swiftc -O promo/music.swift -o promo/build/Music && promo/build/Music   render promo/build/music.wav, then check it
//   promo/build/Music --analyze promo/build/music.wav                       check an existing file
//
// The checks exit with status 1 if any of them fails.

import AVFoundation
import Foundation

let sampleRate = 48_000.0
let length = 30.0
let frameCount = Int(sampleRate * length)
let bar = 2.0
let beat = 0.5
let finalHit = 27.0
let ceilingDB = -1.5
let targetBodyRMSDB = -15.0
let outputURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("build/music.wav")

func midiHz(_ m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }
func dB(_ x: Double) -> Double { 20 * log10(max(x, 1e-9)) }

// Seeded so every render is identical.
struct Noise {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(Int64(bitPattern: state) >> 11) / Double(1 << 52)
    }
}

var seedCounter: UInt64 = 0
func freshNoise() -> Noise {
    seedCounter += 1
    return Noise(state: seedCounter &* 0x9E37_79B9_7F4A_7C15)
}

/// Topology-preserving state-variable filter; stays stable while the cutoff moves every sample.
struct SVF {
    var ic1 = 0.0, ic2 = 0.0
    mutating func run(_ x: Double, cutoff: Double, q: Double) -> (low: Double, band: Double, high: Double) {
        let g = tan(.pi * min(cutoff, 0.45 * sampleRate) / sampleRate)
        let k = 1 / q
        let a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        return (v2, v1, x - k * v1 - v2)
    }
}

final class Bus {
    var l = [Float](repeating: 0, count: frameCount)
    var r = [Float](repeating: 0, count: frameCount)

    /// Adds `dur` seconds of the stereo `voice(timeSinceStart)` starting at `start`.
    func add(at start: Double, dur: Double, gain: Double, _ voice: (Double) -> (Double, Double)) {
        let first = Int((start * sampleRate).rounded())
        for i in 0..<Int((dur * sampleRate).rounded()) {
            let n = first + i
            guard n >= 0, n < frameCount else { continue }
            let (a, b) = voice(Double(i) / sampleRate)
            l[n] += Float(a * gain)
            r[n] += Float(b * gain)
        }
    }

    /// Mono voice, panned -1...1.
    func add(at start: Double, dur: Double, pan: Double, gain: Double, _ voice: (Double) -> Double) {
        let gl = cos((pan + 1) * .pi / 4), gr = sin((pan + 1) * .pi / 4)
        add(at: start, dur: dur, gain: gain) { x in
            let s = voice(x)
            return (s * gl, s * gr)
        }
    }
}

// One cycle of a soft, rounded wave (harmonics fall off steeply) for the pad.
let tableSize = 4096
let softTable: [Double] = (0..<tableSize).map { i in
    let x = Double(i) / Double(tableSize) * 2 * .pi
    var s = 0.0
    for k in 1...12 { s += sin(Double(k) * x) / pow(Double(k), 1.8) }
    return s * 0.7
}

func soft(_ phase: Double) -> Double {
    let p = (phase - floor(phase)) * Double(tableSize)
    let i = Int(p)
    let frac = p - Double(i)
    return softTable[i] * (1 - frac) + softTable[(i + 1) % tableSize] * frac
}

// MARK: - Drums

/// Short, tight kick: 180 Hz falling to 52 Hz.
func kick(_ bus: Bus, at t: Double, gain: Double) {
    bus.add(at: t, dur: 0.35, pan: 0, gain: gain) { x in
        let phase = 52 * x + 130 * 0.03 * (1 - exp(-x / 0.03))
        let body = tanh(1.6 * sin(2 * .pi * phase) * exp(-x / 0.13))
        let click = sin(2 * .pi * 1800 * x) * exp(-x / 0.002) * 0.3
        return (body + click) * min(1, x / 0.001) * min(1, (0.35 - x) / 0.02)
    }
}

/// Soft clap: three quick noise flams and a short band-passed tail, with a snap on top.
func clap(_ bus: Bus, at t: Double, gain: Double) {
    var nl = freshNoise(), nr = freshNoise()
    var fl = SVF(), fr = SVF(), snapF = SVF()
    bus.add(at: t, dur: 0.3, gain: gain) { x in
        var env = 0.5 * exp(-max(0, x - 0.018) / 0.06)
        for k in 0..<3 {
            let d = x - Double(k) * 0.009
            if d >= 0 { env = max(env, exp(-d / 0.005)) }
        }
        env *= min(1, x / 0.0005)
        let a = nl.next(), b = nr.next()
        let snap = snapF.run(a + b, cutoff: 2800, q: 2).band * exp(-x / 0.008) * 0.6
        return (fl.run(a, cutoff: 1500, q: 1.1).band * env + snap, fr.run(b, cutoff: 1650, q: 1.1).band * env + snap)
    }
}

func hat(_ bus: Bus, at t: Double, gain: Double, decay: Double, pan: Double) {
    var noise = freshNoise()
    var f = SVF()
    bus.add(at: t, dur: decay * 6, pan: pan, gain: gain) { x in
        f.run(noise.next(), cutoff: 8500, q: 0.8).high * min(1, x / 0.0006) * exp(-x / decay)
    }
}

func shaker(_ bus: Bus, at t: Double, gain: Double, pan: Double) {
    var noise = freshNoise()
    var f = SVF()
    bus.add(at: t, dur: 0.14, pan: pan, gain: gain) { x in
        f.run(noise.next(), cutoff: 7000, q: 1.2).band * min(1, x / 0.008) * exp(-x / 0.03)
    }
}

// MARK: - Accent sounds

/// Sub "boom" whose pitch drops from `fromHz` to 40 Hz.
func impact(_ bus: Bus, at t: Double, fromHz: Double, decay: Double, gain: Double) {
    bus.add(at: t, dur: decay * 5, pan: 0, gain: gain) { x in
        let phase = 40 * x + (fromHz - 40) * 0.08 * (1 - exp(-x / 0.08))
        return tanh(1.5 * sin(2 * .pi * phase)) * min(1, x / 0.0015) * exp(-x / decay)
    }
}

/// Cymbal-ish wash: high-passed noise with a fast and a slow decay.
func crash(_ bus: Bus, at t: Double, decay: Double, cutoff: Double, gain: Double) {
    var nl = freshNoise(), nr = freshNoise()
    var fl = SVF(), fr = SVF()
    bus.add(at: t, dur: decay * 5, gain: gain) { x in
        let env = min(1, x / 0.001) * (0.6 * exp(-x / 0.05) + 0.4 * exp(-x / decay))
        return (fl.run(nl.next(), cutoff: cutoff, q: 0.6).high * env, fr.run(nr.next(), cutoff: cutoff, q: 0.6).high * env)
    }
}

/// Short wide noise blast on the hit.
func burst(_ bus: Bus, at t: Double, gain: Double) {
    var nl = freshNoise(), nr = freshNoise()
    var fl = SVF(), fr = SVF()
    bus.add(at: t, dur: 0.4, gain: gain) { x in
        let env = min(1, x / 0.001) * exp(-x / 0.06)
        return (fl.run(nl.next(), cutoff: 9000, q: 0.7).low * env, fr.run(nr.next(), cutoff: 9000, q: 0.7).low * env)
    }
}

/// Reverse cymbal: noise whose level and brightness rise over `len` seconds and stop at `end`.
func swell(_ bus: Bus, endingAt end: Double, len: Double, gain: Double) {
    var nl = freshNoise(), nr = freshNoise()
    var fl = SVF(), fr = SVF()
    bus.add(at: end - len, dur: len, gain: gain) { x in
        let p = x / len
        let c = 1500 + 9000 * p * p
        let env = pow(p, 3) * min(1, (len - x) / 0.004)
        return (fl.run(nl.next(), cutoff: c, q: 0.9).band * env, fr.run(nr.next(), cutoff: c, q: 0.9).band * env)
    }
}

// MARK: - Tonal voices

/// FM marimba: a 4:1 modulator that dies in ~12 ms gives the mallet knock, plus the bar's ~3.9x overtone.
func marimba(_ bus: Bus, note: Double, at t: Double, gain: Double, pan: Double, decay: Double = 0.4) {
    let w = 2 * .pi * midiHz(note)
    bus.add(at: t, dur: decay * 5, pan: pan, gain: gain) { x in
        let index = 1.6 * exp(-x / 0.012)
        let tone = sin(w * x + index * sin(4 * w * x)) * exp(-x / decay)
        let overtone = 0.3 * sin(3.93 * w * x) * exp(-x / (decay * 0.15))
        return (tone + overtone) * min(1, x / 0.001)
    }
}

/// FM kalimba: a 2:1 modulator for the twang and a short inharmonic ping from the tine.
func kalimba(_ bus: Bus, note: Double, at t: Double, gain: Double, pan: Double) {
    let w = 2 * .pi * midiHz(note)
    bus.add(at: t, dur: 2.0, pan: pan, gain: gain) { x in
        let index = 1.1 * exp(-x / 0.03)
        let tine = sin(w * x + index * sin(2 * w * x)) * exp(-x / 0.45)
        let ping = 0.25 * sin(5.9 * w * x) * exp(-x / 0.012)
        return (tine + ping) * min(1, x / 0.0008)
    }
}

/// Glockenspiel: the bar's 1 : 2.76 : 5.40 partials.
func glock(_ bus: Bus, note: Double, at t: Double, gain: Double, pan: Double, decay: Double = 0.9) {
    let w = 2 * .pi * midiHz(note)
    bus.add(at: t, dur: decay * 5, pan: pan, gain: gain) { x in
        let s = sin(w * x) * exp(-x / decay) + 0.35 * sin(2.76 * w * x) * exp(-x / (decay * 0.4))
            + 0.15 * sin(5.40 * w * x) * exp(-x / (decay * 0.15))
        return s * min(1, x / 0.0005)
    }
}

/// Round sine bass with a touch of second harmonic; `slide` semitones glide to pitch in ~40 ms.
func bass(_ bus: Bus, note: Double, at t: Double, dur: Double, slide: Double, gain: Double) {
    let hz = midiHz(note)
    var phase = 0.0
    bus.add(at: t, dur: dur, pan: 0, gain: gain) { x in
        phase += hz * pow(2, slide * exp(-x / 0.04) / 12) / sampleRate
        let s = sin(2 * .pi * phase) + 0.2 * sin(4 * .pi * phase)
        let env = min(1, x / 0.004) * min(1, max(0, dur - x) / 0.02) * (0.75 + 0.25 * exp(-x / 0.15))
        return tanh(1.3 * s) * env
    }
}

/// Two detuned soft voices per note, low-passed, plus a breath of high noise for air.
func pad(_ bus: Bus, notes: [Double], at t: Double, dur: Double, release: Double, gain: Double,
         cutoff: @escaping (Double) -> Double) {
    let env = { (x: Double) in min(1, x / 0.08) * (x < dur ? 1 : max(0, 1 - (x - dur) / release)) }
    for (i, note) in notes.enumerated() {
        let hzL = midiHz(note - 0.08), hzR = midiHz(note + 0.08)
        var fl = SVF(), fr = SVF()
        let offset = Double(i) * 0.29
        bus.add(at: t, dur: dur + release, gain: gain) { x in
            let fc = cutoff(t + x), e = env(x)
            return (fl.run(soft(hzL * x + offset), cutoff: fc, q: 0.7).low * e,
                    fr.run(soft(hzR * x + offset + 0.5), cutoff: fc, q: 0.7).low * e)
        }
    }
    var nl = freshNoise(), nr = freshNoise()
    var al = SVF(), ar = SVF()
    bus.add(at: t, dur: dur + release, gain: gain * 0.5) { x in
        let e = env(x) * (0.8 + 0.2 * sin(2 * .pi * 0.5 * (t + x)))
        return (al.run(nl.next(), cutoff: 6500, q: 0.8).band * e, ar.run(nr.next(), cutoff: 7200, q: 0.8).band * e)
    }
}

/// The in-scene "flip": a quick up-and-down marimba gliss with a small switch tick.
func flip(_ bus: Bus, at t: Double, gain: Double) {
    for (k, note) in [75.0, 79, 82, 87, 82, 79].enumerated() {
        marimba(bus, note: note, at: t + Double(k) * 0.028, gain: gain * (k == 3 ? 1 : 0.7),
                pan: -0.4 + 0.16 * Double(k), decay: 0.25)
    }
    var noise = freshNoise()
    var f = SVF()
    bus.add(at: t, dur: 0.03, pan: 0, gain: gain * 0.8) { x in
        f.run(noise.next(), cutoff: 4000, q: 1.5).band * exp(-x / 0.004)
    }
}

// MARK: - Effects

/// Dotted-eighth ping-pong: the left tap feeds the right and back, darker on every repeat.
func pingPong(_ l: [Float], _ r: [Float], time: Double, feedback: Float) -> (l: [Float], r: [Float]) {
    let d = Int(time * sampleRate)
    var wl = [Float](repeating: 0, count: frameCount), wr = wl
    var dampL: Float = 0, dampR: Float = 0
    let coef = Float(1 - exp(-2 * .pi * 3500 / sampleRate))
    for n in d..<frameCount {
        dampL += coef * (wr[n - d] - dampL)
        dampR += coef * (wl[n - d] - dampR)
        wl[n] = 0.5 * (l[n - d] + r[n - d]) + feedback * dampL
        wr[n] = feedback * dampR
    }
    return (wl, wr)
}

/// A small Freeverb: eight damped combs into four allpasses, with a different spread per side.
func reverb(_ x: [Float], spread: Int) -> [Float] {
    let scale = sampleRate / 44_100
    var out = [Float](repeating: 0, count: frameCount)
    for len in [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617] {
        let size = Int(Double(len + spread) * scale)
        var buf = [Float](repeating: 0, count: size)
        var i = 0
        var store: Float = 0
        for n in 0..<frameCount {
            let y = buf[i]
            store = y * 0.7 + store * 0.3
            buf[i] = x[n] + store * 0.8
            out[n] += y
            i = i + 1 == size ? 0 : i + 1
        }
    }
    for len in [556, 441, 341, 225] {
        let size = Int(Double(len + spread) * scale)
        var buf = [Float](repeating: 0, count: size)
        var i = 0
        for n in 0..<frameCount {
            let b = buf[i]
            buf[i] = out[n] + b * 0.5
            out[n] = b - out[n]
            i = i + 1 == size ? 0 : i + 1
        }
    }
    return out.map { $0 * 0.02 }
}

// MARK: - Arrangement

/// The video's scenes; the layers change at every cut.
enum Scene: Int, CaseIterable {
    case hook, pick, stepAside, trackpad, pause, login, onboarding, light, outro

    static let starts: [Double] = [0, 4, 8, 11, 14, 17, 20, 24, finalHit]

    init(at t: Double) {
        self = Scene(rawValue: Scene.starts.lastIndex { $0 <= t + 1e-9 } ?? 0)!
    }
}

let sceneAccents = Array(Scene.starts.dropFirst())
let softAccents = [6.0, 22.0, 25.5]
// Everything but the hits pauses for this long before every scene cut so the hit lands in a gap.
let preHitGap = 0.1

func inGap(_ t: Double) -> Bool { sceneAccents.contains { t >= $0 - preHitGap && t < $0 } }

/// Shortens a held note so it stops where the gap before the next scene hit opens.
func untilGap(_ t: Double, _ len: Double) -> Double {
    min(len, (sceneAccents.first { $0 > t } ?? length) - preHitGap - t)
}

struct Chord {
    let pad: [Double]
    let root: Double
}

let eFlatAdd9 = Chord(pad: [55, 58, 63, 65], root: 39)
let fMajor = Chord(pad: [57, 60, 65, 67], root: 41)  // II major: its A natural is the Lydian raised 4th
let aFlatMaj7 = Chord(pad: [56, 60, 63, 67], root: 44)
let eFlatMaj7Sharp11 = Chord(pad: [55, 58, 62, 69], root: 39)
let cycle = [eFlatAdd9, fMajor, aFlatMaj7, eFlatMaj7Sharp11]

// The flip, as (beat in bar, note) per cycle bar: a rise, then its mirror inversion falling.
let motif: [[(Double, Double)]] = [
    [(0, 75), (0.75, 79), (1.5, 81), (2, 82), (3.5, 82)],  // Eb G A Bb: +4 +2 +1
    [(0, 81), (0.75, 77), (1.5, 75), (2, 74), (3, 77)],    // A F Eb D:  -4 -2 -1
    [(0, 72), (0.75, 75), (1.5, 77), (2, 79), (3.5, 79)],  // C Eb F G:  +3 +2 +2
    [(0, 82), (0.75, 79), (1.5, 77), (2, 75), (3, 70)],    // Bb G F Eb: -3 -2 -2
]

// Kalimba counter-line: syncopated sixteenth positions, walking up the chord.
let arpSteps = [2, 4, 7, 10, 12, 15]

struct Hit {
    let t: Double
    let swell: Double  // reverse-cymbal length before the hit, 0 for none
    let dropFromHz: Double
    let crashDecay: Double
    let crashCutoff: Double
    let burst: Bool
    let sparkle: Double?  // glockenspiel note on the hit
}

let hits = [
    Hit(t: 4, swell: 1.0, dropFromHz: 110, crashDecay: 0.8, crashCutoff: 5000, burst: false, sparkle: 94),
    Hit(t: 8, swell: 0, dropFromHz: 140, crashDecay: 0.6, crashCutoff: 3500, burst: true, sparkle: nil),
    Hit(t: 11, swell: 0.5, dropFromHz: 100, crashDecay: 0.7, crashCutoff: 4500, burst: true, sparkle: 91),
    Hit(t: 14, swell: 0, dropFromHz: 150, crashDecay: 0.5, crashCutoff: 6000, burst: true, sparkle: nil),
    Hit(t: 17, swell: 1.0, dropFromHz: 95, crashDecay: 0.9, crashCutoff: 4000, burst: true, sparkle: 99),
    Hit(t: 20, swell: 0.5, dropFromHz: 130, crashDecay: 0.7, crashCutoff: 5000, burst: true, sparkle: nil),
    Hit(t: 24, swell: 1.5, dropFromHz: 110, crashDecay: 1.1, crashCutoff: 3500, burst: true, sparkle: 94),
    Hit(t: finalHit, swell: 1.0, dropFromHz: 85, crashDecay: 2.0, crashCutoff: 3000, burst: true, sparkle: nil),
]

func padCutoff(_ t: Double) -> Double {
    let lfo = 1500 + 400 * sin(2 * .pi * t / 8)
    return t < 20 ? lfo : lfo + 2200 * min(1, (t - 20) / 7)
}

func render() -> (l: [Float], r: [Float]) {
    let drums = Bus(), bassBus = Bus(), pads = Bus(), plucks = Bus(), fx = Bus()

    for b in 0..<14 {
        let start = Double(b) * bar
        let c = cycle[b % 4]
        func play(_ offset: Double) -> Double? {
            let t = start + offset
            return t < finalHit && !inGap(t) ? t : nil
        }

        // Broken beat: kick on 1 and the "and" of 2, clap on 3, swung sixteenth shaker.
        // The pattern follows the scene at each event, since some cuts fall mid-bar.
        let barScenes = Set([Scene(at: start), Scene(at: start + 1)])
        func events<T>(_ pattern: (Scene) -> [(Double, T)]) -> [(Double, T)] {
            barScenes.flatMap { scene in
                pattern(scene).filter { offset, _ in Scene(at: start + offset) == scene }
            }.compactMap { offset, value in play(offset).map { ($0, value) } }
        }
        let kicks = events { scene -> [(Double, Double)] in
            switch scene {
            case .stepAside: [(0, 0.75)]
            case .pause: [(0, 0.75), (1.375, 0.5)]
            case .hook, .pick: [(0, 0.75), (0.75, 0.5)]
            default: [(0, 0.75), (0.75, 0.5), (1.875, 0.4)]
            }
        }
        for (t, gain) in kicks { kick(drums, at: t, gain: gain) }
        let clapGain = Scene(at: start + 1) == .stepAside ? 0.35 : 0.5
        if let t = play(1) { clap(drums, at: t, gain: clapGain) }
        if b == 13 {
            for (k, g) in [0.15, 0.22, 0.3].enumerated() { if let t = play(0.5 + Double(k) * 0.125) { clap(drums, at: t, gain: g) } }
        }
        for k in 0..<16 {
            // 55 % swing: every second sixteenth sits late in its pair.
            guard let t = play(Double(k / 2) * 0.25 + (k % 2 == 1 ? 0.55 * 0.25 : 0)) else { continue }
            let scene = Scene(at: t)
            switch scene {
            case .stepAside, .pause:
                if k % 2 == 0 { shaker(drums, at: t, gain: 0.22, pan: -0.35) }
            default:
                shaker(drums, at: t, gain: k % 4 == 0 ? 0.28 : k % 2 == 0 ? 0.2 : 0.14, pan: k % 2 == 0 ? -0.35 : -0.15)
            }
            if k % 4 == 2, [.pick, .login, .onboarding, .light].contains(scene) {
                hat(drums, at: t, gain: 0.16, decay: 0.05, pan: 0.35)
            }
        }

        // Bass: bouncing with the kick, octave jumps and short slides.
        let bassLine = events { scene -> [(Double, (length: Double, interval: Double, slide: Double))] in
            switch scene {
            case .stepAside: [(0, (1.3, 0, -2)), (1.5, (0.45, 7, -2))]
            case .pause: [(0, (0.3, 0, 0)), (1.375, (0.25, 0, -3)), (1.75, (0.2, 12, -5))]
            default: [(0, (0.42, 0, -2)), (0.75, (0.2, 0, 0)), (1.0, (0.22, 12, -12)), (1.5, (0.22, 7, 0)), (1.75, (0.2, 12, -5))]
            }
        }
        for (t, note) in bassLine {
            bass(bassBus, note: c.root + note.interval, at: t, dur: untilGap(t, note.length), slide: note.slide, gain: 0.42)
        }

        pad(pads, notes: c.pad, at: start, dur: min(bar, finalHit - start), release: 0.2,
            gain: Scene(at: start) == .stepAside ? 0.09 : 0.06, cutoff: padCutoff)

        // The flip motif, on a different voice or octave per scene.
        for (beatInBar, note) in motif[b % 4] {
            guard let t = play(beatInBar * beat) else { continue }
            let pan = note > 76 ? 0.2 : -0.2
            switch Scene(at: t) {
            case .stepAside:
                marimba(plucks, note: note - 12, at: t, gain: 0.3, pan: pan, decay: 0.7)
            case .trackpad:
                kalimba(plucks, note: note, at: t, gain: 0.22, pan: pan)
            case .login, .light:
                marimba(plucks, note: note, at: t, gain: 0.2, pan: pan)
                glock(plucks, note: note + 12, at: t, gain: 0.07, pan: -pan, decay: 0.5)
            default:
                marimba(plucks, note: note, at: t, gain: 0.22, pan: pan)
            }
        }

        // Counter-line under the motif.
        for (k, step) in arpSteps.enumerated() {
            guard let t = play(Double(step) * 0.125) else { continue }
            let note = c.pad[k % 4] + 12
            switch Scene(at: t) {
            case .pick, .onboarding, .light: kalimba(plucks, note: note, at: t, gain: 0.1, pan: 0.5)
            case .trackpad: marimba(plucks, note: note, at: t, gain: 0.1, pan: 0.5, decay: 0.25)
            case .pause where k % 2 == 1: kalimba(plucks, note: note, at: t, gain: 0.12, pan: 0.5)
            default: break
            }
        }

        // Glockenspiel sparkle on the downbeat of the breakdown bars.
        if Scene(at: start + 0.01) == .stepAside, let t = play(0.01) { glock(plucks, note: c.pad[3] + 24, at: t, gain: 0.08, pan: 0.4) }
    }

    for hit in hits {
        let isFinal = hit.t == finalHit
        impact(fx, at: hit.t, fromHz: hit.dropFromHz, decay: isFinal ? 0.8 : 0.3, gain: 0.45)
        crash(fx, at: hit.t, decay: hit.crashDecay, cutoff: hit.crashCutoff, gain: 0.18)
        if hit.burst { burst(fx, at: hit.t, gain: 0.2) }
        if hit.swell > 0 { swell(fx, endingAt: hit.t - preHitGap, len: hit.swell, gain: 0.25) }
        if let note = hit.sparkle { glock(fx, note: note, at: hit.t, gain: 0.1, pan: 0.3) }
    }
    for t in softAccents { flip(fx, at: t, gain: 0.07) }

    // Final logo chord at 27 s: E-flat maj9#11 rings out to the end.
    kick(fx, at: finalHit, gain: 0.9)
    pad(fx, notes: [51, 58, 62, 65, 67, 69, 70], at: finalHit, dur: 0.3, release: length - finalHit - 0.3, gain: 0.055) { t in
        4000 - 3000 * min(1, (t - finalHit) / 2.5)
    }
    bass(fx, note: 39, at: finalHit, dur: length - finalHit - 0.2, slide: -2, gain: 0.35)
    for (k, note) in [63.0, 70, 74, 77, 81].enumerated() {
        marimba(fx, note: note, at: finalHit + Double(k) * 0.035, gain: 0.16, pan: -0.4 + 0.2 * Double(k), decay: 0.8)
    }
    for (k, note) in [87.0, 91, 93, 94].enumerated() {  // the rise once more, high on the glock
        glock(fx, note: note, at: finalHit + 0.25 + Double(k) * 0.125, gain: 0.07, pan: k % 2 == 0 ? -0.35 : 0.35)
    }

    let echo = pingPong(plucks.l, plucks.r, time: 0.375, feedback: 0.35)
    let duck = padDuck()
    let gate = musicGate()
    var l = [Float](repeating: 0, count: frameCount), r = l
    var send = l
    for n in 0..<frameCount {
        let pl = plucks.l[n] + 0.4 * echo.l[n], pr = plucks.r[n] + 0.4 * echo.r[n]
        let g = gate[n], d = duck[n]
        l[n] = (bassBus.l[n] + pads.l[n] * d + pl + drums.l[n]) * g + fx.l[n]
        r[n] = (bassBus.r[n] + pads.r[n] * d + pr + drums.r[n]) * g + fx.r[n]
        send[n] = (0.6 * (pl + pr) + 0.3 * (pads.l[n] + pads.r[n]) + 0.1 * (drums.l[n] + drums.r[n])) * g
            + 0.3 * (fx.l[n] + fx.r[n])
    }
    let wetL = reverb(send, spread: 0), wetR = reverb(send, spread: 23)
    for n in 0..<frameCount {
        l[n] += wetL[n]
        r[n] += wetR[n]
    }
    return (l, r)
}

/// The pad bounces: it dips on every beat and swells back on the off-beat.
func padDuck() -> [Float] {
    (0..<frameCount).map { n in
        let x = (Double(n) / sampleRate).truncatingRemainder(dividingBy: beat)
        return Float(1 - 0.35 * min(1, x / 0.005) * exp(-x / 0.12))
    }
}

/// Dips the music just before each scene hit and cuts it under the final chord.
func musicGate() -> [Float] {
    var g = [Float](repeating: 1, count: frameCount)
    for a in sceneAccents {
        for n in Int((a - preHitGap) * sampleRate)..<Int(a * sampleRate) {
            let into = Double(n) / sampleRate - (a - preHitGap)
            g[n] = Float(1 - 0.8 * min(1, into / 0.01))
        }
    }
    for n in Int(finalHit * sampleRate)..<frameCount {
        g[n] = Float(0.3 * exp(-(Double(n) / sampleRate - finalHit) / 0.03))
    }
    return g
}

/// Look-ahead peak limiter: gain ramps down over 2 ms before a peak and recovers over 150 ms.
func limit(_ l: [Float], _ r: [Float], gain: Float) -> (l: [Float], r: [Float], reduced: Int, maxReductionDB: Double) {
    let ceiling = Float(pow(10, ceilingDB / 20))
    let attack = Float(1 / (0.002 * sampleRate)), release = Float(1 / (0.15 * sampleRate))
    var g = (0..<frameCount).map { n in min(1, ceiling / max(abs(l[n] * gain), abs(r[n] * gain), 1e-9)) }
    for n in stride(from: frameCount - 2, through: 0, by: -1) { g[n] = min(g[n], g[n + 1] + attack) }
    for n in 1..<frameCount { g[n] = min(g[n], g[n - 1] + release) }
    let out = { (x: [Float]) in (0..<frameCount).map { n in max(-ceiling, min(ceiling, x[n] * gain * g[n])) } }
    let reduced = g.filter { $0 < 0.999 }.count
    return (out(l), out(r), reduced, dB(Double(g.min()!)))
}

func rms(_ l: [Float], _ r: [Float], from a: Double, to b: Double) -> Double {
    let lo = max(0, Int((a * sampleRate).rounded())), hi = min(frameCount, Int((b * sampleRate).rounded()))
    guard hi > lo else { return 0 }
    var sum = 0.0
    for n in lo..<hi { sum += Double(l[n] * l[n] + r[n] * r[n]) }
    return sqrt(sum / Double(2 * (hi - lo)))
}

func master(_ mix: (l: [Float], r: [Float])) -> (l: [Float], r: [Float]) {
    let target = pow(10, targetBodyRMSDB / 20)
    var gain = Float(target / rms(mix.l, mix.r, from: 0, to: 26))
    var out = limit(mix.l, mix.r, gain: gain)
    // The limiter takes a little level off; correct once for it.
    gain *= Float(target / rms(out.l, out.r, from: 0, to: 26))
    out = limit(mix.l, mix.r, gain: gain)
    print(String(format: "Limiter: acted on %d of %d frames (%.2f %%), deepest gain reduction %.2f dB",
                 out.reduced, frameCount, 100 * Double(out.reduced) / Double(frameCount), out.maxReductionDB))

    let fadeIn = Int(0.010 * sampleRate), fadeOut = Int(0.8 * sampleRate)
    for n in 0..<frameCount {
        var f: Float = 1
        if n < fadeIn { f = Float(n) / Float(fadeIn) }
        let left = frameCount - 1 - n
        if left < fadeOut { f *= Float(left) / Float(fadeOut) }
        out.l[n] *= f
        out.r[n] *= f
    }
    return (out.l, out.r)
}

func writeWav(_ url: URL, _ l: [Float], _ r: [Float]) throws {
    var data = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    let bytes = UInt32(frameCount * 4)
    data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
    data.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16)
    u16(1); u16(2); u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 4); u16(4); u16(16)
    data.append(contentsOf: Array("data".utf8)); u32(bytes)
    data.reserveCapacity(data.count + Int(bytes))
    for n in 0..<frameCount {
        for s in [l[n], r[n]] { u16(UInt16(bitPattern: Int16((s * 32767).rounded()))) }
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

// MARK: - Level checks

func analyze(_ url: URL) throws -> Bool {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let frames = AVAudioFrameCount(file.length)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return false }
    try file.read(into: buffer)
    let bits = file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int ?? 0
    print("File: \(url.path)")
    print(String(format: "Format: %.0f Hz, %d ch, %d-bit PCM; %lld frames = %.4f s",
                 file.fileFormat.sampleRate, format.channelCount, bits, file.length,
                 Double(file.length) / file.fileFormat.sampleRate))
    var ok = true
    func check(_ pass: Bool, _ what: String) {
        print("\(pass ? "PASS" : "FAIL")  \(what)")
        ok = ok && pass
    }
    guard file.fileFormat.sampleRate == sampleRate, format.channelCount == 2, Int(file.length) == frameCount,
          let ch = buffer.floatChannelData else {
        check(false, "48 kHz stereo, exactly 1,440,000 frames (30.000 s)")
        return false
    }
    let l = Array(UnsafeBufferPointer(start: ch[0], count: frameCount))
    let r = Array(UnsafeBufferPointer(start: ch[1], count: frameCount))

    func peak(from a: Double, to b: Double) -> Double {
        let lo = Int(a * sampleRate), hi = min(frameCount, Int(b * sampleRate))
        var p: Float = 0
        for n in lo..<hi { p = max(p, abs(l[n]), abs(r[n])) }
        return Double(p)
    }

    let body = dB(rms(l, r, from: 0, to: 26))
    print("\nBar  Time          RMS dBFS  Peak dBFS  vs body")
    var worst = 0.0
    for i in 0..<15 {
        let a = Double(i) * bar
        let v = dB(rms(l, r, from: a, to: a + bar))
        let isBody = a + bar <= 26
        if isBody { worst = max(worst, abs(v - body)) }
        print(String(format: "%3d  %4.1f-%4.1f s  %8.2f  %9.2f  %@", i + 1, a, a + bar, v, dB(peak(from: a, to: a + bar)),
                     isBody ? String(format: "%+6.2f", v - body) : "  outro"))
    }
    let overallPeak = dB(peak(from: 0, to: length))
    let ceilingLevel = Float(pow(10, (ceilingDB - 0.1) / 20))
    let atCeiling = (0..<frameCount).filter { max(abs(l[$0]), abs(r[$0])) >= ceilingLevel }.count
    print(String(format: "\nBody RMS (0-26 s): %.2f dBFS; max bar deviation from body %.2f dB", body, worst))
    print(String(format: "Overall peak: %.2f dBFS; frames within 0.1 dB of the %.1f dBFS limiter ceiling: %d (%.3f %%)",
                 overallPeak, ceilingDB, atCeiling, 100 * Double(atCeiling) / Double(frameCount)))
    print(String(format: "First 10 ms RMS: %.1f dBFS; last 50 ms RMS: %.1f dBFS; last frame peak: %.1f dBFS",
                 dB(rms(l, r, from: 0, to: 0.01)), dB(rms(l, r, from: length - 0.05, to: length)),
                 dB(Double(max(abs(l[frameCount - 1]), abs(r[frameCount - 1]))))))

    print("\nAccent   Kind   Scene       RMS 100 ms before  RMS 100 ms after   Delta  Check")
    var accentsOK = true
    for (a, isScene) in (sceneAccents.map { ($0, true) } + softAccents.map { ($0, false) }).sorted(by: { $0.0 < $1.0 }) {
        let before = dB(rms(l, r, from: a - 0.1, to: a)), after = dB(rms(l, r, from: a, to: a + 0.1))
        let pass = after >= before + 3
        if isScene { accentsOK = accentsOK && pass }
        let scene = "\(Scene(at: a))".padding(toLength: 10, withPad: " ", startingAt: 0)
        print(String(format: "%5.1f s  %@  %@  %17.2f  %16.2f  %+6.2f  %@", a, isScene ? "scene" : "soft ", scene,
                     before, after, after - before, isScene ? (pass ? "pass" : "FAIL") : "(report)"))
    }
    print("")
    check(true, "48 kHz stereo 16-bit, exactly 1,440,000 frames (30.000 s)")
    check(overallPeak <= -1.0, String(format: "peak %.2f dBFS <= -1.0 dBFS", overallPeak))
    check(worst <= 3, String(format: "body bars (0-26 s) within +-3 dB of body RMS (worst %.2f dB)", worst))
    check(body >= -16 && body <= -14, String(format: "body RMS %.2f dBFS in -16...-14 dBFS", body))
    check(accentsOK, "every scene accent is >= 3 dB louder in the 100 ms after than the 100 ms before")
    return ok
}

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())
do {
    let url: URL
    switch args.count {
    case 0:
        url = outputURL
        let out = master(render())
        try writeWav(url, out.l, out.r)
    case 2 where args[0] == "--analyze":
        url = URL(fileURLWithPath: args[1])
    default:
        FileHandle.standardError.write("usage: Music | Music --analyze <in.wav>\n".data(using: .utf8)!)
        exit(2)
    }
    exit(try analyze(url) ? 0 : 1)
} catch {
    FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!)
    exit(1)
}
