// The 30 s Turvy promo, "one camera, callouts" variant: one continuous shot over a dot grid,
// the camera gliding between the popover's controls, each one labelled by a leader-line callout.
//
// Inputs: promo/build/frames/ (popover-*-{dark,light}.png, onboarding-{ask,done}-dark.png,
// icon.png) and promo/build/music.wav from promo/music.swift, used as is.
//
//   swiftc -O promo/promo.swift -o promo/build/Promo
//   promo/build/Promo                  # promo/build/turvy-promo.mp4 (~6 Mbit/s)
//   promo/build/Promo --github         # promo/build/turvy-promo-github.mp4 (< 10 MB)
//   promo/build/Promo --grab <mp4> <t1,t2,...> <outdir>   # full-size PNGs at those times
//   promo/build/Promo --info <mp4>     # duration, frames, size, codecs, bitrates
//
// Input and output paths come from #filePath, so it runs from anywhere.
import AVFoundation
import AppKit
import CoreText

let promoDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let buildDir = promoDir.appendingPathComponent("build")
let framesDir = buildDir.appendingPathComponent("frames")

let W: CGFloat = 1920, H: CGFloat = 1080
let fps: Int32 = 30
/// Motion-blur exposure, in frames.
let shutter: CGFloat = 0.25
let frameTotal = 900
let sampleRate = 48_000
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let margin: CGFloat = 96

// MARK: - Assets

func loadImage(_ name: String) -> CGImage {
    let url = framesDir.appendingPathComponent(name)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
        let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
    else { fatalError("cannot read \(url.path)") }
    return img
}

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

enum Theme {
    case dark, light

    var base: CGColor { self == .dark ? color(0x141519) : color(0xf1eee7) }
    var glow: CGColor { self == .dark ? color(0x23262e) : color(0xfbfaf6) }
    var dot: CGColor { self == .dark ? color(0xffffff, 0.11) : color(0x3b3428, 0.17) }
    var rule: CGColor { self == .dark ? color(0xffffff, 0.035) : color(0x3b3428, 0.055) }
    var vignette: CGColor { self == .dark ? color(0x000000, 0.45) : color(0x6b5d45, 0.10) }
    var ink: CGColor { self == .dark ? color(0xffffff) : color(0x1b1c20) }
    var inkSoft: CGColor { self == .dark ? color(0xffffff, 0.66) : color(0x1b1c20, 0.62) }
    var accent: CGColor { self == .dark ? color(0xffa94d) : color(0xe8590c) }
    var shadow: CGColor { self == .dark ? color(0x000000, 0.6) : color(0x3b3428, 0.25) }
}

// MARK: - Easing

func clamp01(_ x: CGFloat) -> CGFloat { min(max(x, 0), 1) }
func progress(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { clamp01((t - a) / (b - a)) }
func easeInOut(_ x: CGFloat) -> CGFloat {
    x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
}
func easeIn(_ x: CGFloat) -> CGFloat { x * x * x }
func easeOut(_ x: CGFloat) -> CGFloat { 1 - pow(1 - x, 3) }
func easeOutBack(_ x: CGFloat, _ c1: CGFloat = 1.9) -> CGFloat {
    let c3 = c1 + 1
    return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
}
func lerp(_ a: CGFloat, _ b: CGFloat, _ p: CGFloat) -> CGFloat { a + (b - a) * p }
func lerp(_ a: CGPoint, _ b: CGPoint, _ p: CGFloat) -> CGPoint { CGPoint(x: lerp(a.x, b.x, p), y: lerp(a.y, b.y, p)) }
func lerp(_ a: CGRect, _ b: CGRect, _ p: CGFloat) -> CGRect {
    CGRect(x: lerp(a.minX, b.minX, p), y: lerp(a.minY, b.minY, p), width: lerp(a.width, b.width, p),
           height: lerp(a.height, b.height, p))
}
func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
    CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}

// MARK: - Drawing helpers (the context is flipped: origin top-left, y down)

func drawImage(_ ctx: CGContext, _ img: CGImage, in r: CGRect) {
    ctx.saveGState()
    ctx.translateBy(x: r.minX, y: r.maxY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
    ctx.restoreGState()
}

/// `img` (or the part of it inside `part`) at its own pixel coordinates.
func paint(_ ctx: CGContext, _ img: CGImage, part: CGRect? = nil, alpha: CGFloat = 1) {
    guard alpha > 0 else { return }
    ctx.saveGState()
    if let part { ctx.clip(to: part) }
    ctx.setAlpha(alpha)
    drawImage(ctx, img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    ctx.restoreGState()
}

struct TextLine {
    let line: CTLine
    let width, ascent, descent: CGFloat
    /// Where each word's slice starts: 0, then the middle of each space.
    let cuts: [CGFloat]
}

/// One line in the context's fill colour, so a single layout serves both themes.
func layout(_ text: String, font: CTFont) -> TextLine {
    let attr = NSAttributedString(
        string: text,
        attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
    let line = CTLineCreateWithAttributedString(attr)
    var a: CGFloat = 0, d: CGFloat = 0
    let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, nil))
    let s = text as NSString
    let cuts = [0] + (0..<s.length).filter { s.character(at: $0) == 32 }.map {
        (CTLineGetOffsetForStringIndex(line, $0, nil) + CTLineGetOffsetForStringIndex(line, $0 + 1, nil)) / 2
    }
    return TextLine(line: line, width: w, ascent: a, descent: d, cuts: cuts)
}

/// Greedy word wrap into at most `maxLines` lines of `maxWidth`, shrinking the font until it fits.
func wrap(_ text: String, size: CGFloat, weight: NSFont.Weight, maxWidth: CGFloat, maxLines: Int) -> [TextLine] {
    let words = text.split(separator: " ").map(String.init)
    var size = size
    while true {
        let font = NSFont.systemFont(ofSize: size, weight: weight) as CTFont
        var lines: [String] = []
        var cur = ""
        for w in words {
            let cand = cur.isEmpty ? w : cur + " " + w
            if cur.isEmpty || layout(cand, font: font).width <= maxWidth { cur = cand } else {
                lines.append(cur)
                cur = w
            }
        }
        lines.append(cur)
        var laid = lines.map { layout($0, font: font) }
        if laid.count == 2 {
            // Balance two lines: the split with the narrowest longer line.
            laid = (1..<words.count).map { i in
                [words[..<i].joined(separator: " "), words[i...].joined(separator: " ")].map { layout($0, font: font) }
            }.min { max($0[0].width, $0[1].width) < max($1[0].width, $1[1].width) }!
        }
        if laid.count <= maxLines && laid.allSatisfy({ $0.width <= maxWidth }) { return laid }
        precondition(size > 20, "\"\(text)\" does not fit \(maxWidth) px")
        size -= 1
        print("note: shrinking \"\(text)\" to \(size) pt")
    }
}

func drawLine(_ ctx: CGContext, _ l: TextLine, x: CGFloat, baseline: CGFloat) {
    ctx.saveGState()
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    ctx.textPosition = CGPoint(x: x, y: baseline)
    CTLineDraw(l.line, ctx)
    ctx.restoreGState()
}

/// Draws `l` rising into place from under a mask at its baseline, word by word when `byWord`.
func reveal(
    _ ctx: CGContext, _ l: TextLine, x: CGFloat, baseline: CGFloat, t: CGFloat, start: CGFloat, byWord: Bool,
    alpha: CGFloat
) {
    guard alpha > 0 else { return }
    let cuts = byWord ? l.cuts : [0]
    let step = cuts.count > 1 ? min(0.05, 0.15 / CGFloat(cuts.count - 1)) : 0
    let rise = l.ascent + l.descent + 6
    for (j, cut) in cuts.enumerated() {
        let a = start + step * CGFloat(j)
        let p = progress(t, a, a + 0.24)
        guard p > 0 else { break }
        let x0 = j == 0 ? -40 : cut
        let x1 = j + 1 < cuts.count ? cuts[j + 1] : l.width + 40
        ctx.saveGState()
        ctx.clip(to: CGRect(x: x + x0, y: baseline - l.ascent - 30, width: x1 - x0, height: l.ascent + l.descent + 34))
        ctx.setAlpha(alpha * clamp01(p * 2.5))
        drawLine(ctx, l, x: x, baseline: baseline + (1 - easeOutBack(p, 1.0)) * rise)
        ctx.restoreGState()
    }
}

// MARK: - Camera

/// One camera for the whole film: world point `focus` shows at screen point `at`, scaled by `k`
/// and rolled by `roll` degrees around `at`. The popover capture sits at the world origin.
struct Cam {
    var focus: CGPoint
    var at: CGPoint
    var k: CGFloat
    var roll: CGFloat

    var transform: CGAffineTransform {
        CGAffineTransform(translationX: at.x, y: at.y).rotated(by: roll * .pi / 180).scaledBy(x: k, y: k)
            .translatedBy(x: -focus.x, y: -focus.y)
    }
    func map(_ p: CGPoint) -> CGPoint { p.applying(transform) }
    /// Screen bounding box of a world rect.
    func bounds(_ r: CGRect) -> CGRect { r.applying(transform) }

    func drift(_ dk: CGFloat, roll r: CGFloat) -> Cam { Cam(focus: focus, at: at, k: k * dk, roll: r) }

    static func mix(_ a: Cam, _ b: Cam, _ p: CGFloat) -> Cam {
        Cam(focus: lerp(a.focus, b.focus, p), at: lerp(a.at, b.at, p), k: exp(lerp(log(a.k), log(b.k), p)),
            roll: lerp(a.roll, b.roll, p))
    }
}

// MARK: - World

/// The captures' own corner radius, in image pixels.
let windowRadius: CGFloat = 30

// Element bounds in the popover capture (image pixels, top-left origin).
enum Pop {
    static let size = CGSize(width: 640, height: 766)
    static let frame = CGRect(origin: .zero, size: size)
    static let status = rect(108, 67, 380, 97)
    static let toggle = rect(496, 36, 612, 92)
    static let tiles = rect(32, 122, 608, 312)
    static let segment = rect(300, 350, 568, 400)
    static let trackpadRow = rect(32, 411, 608, 485)
    static let loginRow = rect(32, 485, 608, 559)
    static let appIcon = rect(32, 32, 92, 92)
    // The segmented control's blue pill: on Classic, and where it lands on Natural.
    static let classicPill = rect(436, 350, 564, 398)
    static let naturalPill = rect(305, 350, 434, 398)
    // The main switch: its track, and the knob when on (right) and off (left).
    static let track = rect(500, 38, 608, 86)
    static let knobOn = rect(540, 42, 604, 83)
    static let knobOff = rect(504, 42, 568, 83)
}

enum Onb {
    static let size = CGSize(width: 880, height: 800)
    static let doneHeight: CGFloat = 722
    static let allow = rect(322, 643, 558, 697)
    static let check = rect(308, 137, 572, 401)
    /// Where the window settles in the world: right of the popover, vertically centred on it.
    static let home = CGPoint(x: 720, y: -17)
}

struct Assets {
    let classic = loadImage("popover-classic-dark.png")
    let natural = loadImage("popover-natural-dark.png")
    let paused = loadImage("popover-paused-dark.png")
    let light = loadImage("popover-classic-light.png")
    let ask = loadImage("onboarding-ask-dark.png")
    let done = loadImage("onboarding-done-dark.png")
    let icon = loadImage("icon.png")

    // One-pixel-wide slices, stretched to paint the switch track, the pill and the window
    // background without their content: they go through the same colour management as the captures.
    let pillFill, trackOn, trackOff, knobOn, knobOff, windowFill: CGImage

    init() {
        pillFill = classic.cropping(to: rect(550, 350, 551, 398))!
        trackOn = classic.cropping(to: rect(520, 38, 521, 86))!
        trackOff = paused.cropping(to: rect(590, 38, 591, 86))!
        knobOn = classic.cropping(to: Pop.knobOn)!
        knobOff = paused.cropping(to: Pop.knobOff)!
        windowFill = done.cropping(to: rect(100, 600, 101, 601))!
    }
}

/// What a callout points at, in world pixels: the outlined rect and the dot on its edge.
struct Target {
    var rect: CGRect
    var radius: CGFloat
    var dot: CGPoint
    /// How much of the outline shows (it hides while its element is being replaced).
    var shown: CGFloat = 1
}

enum Side { case left, right }

/// The outline sits 6 px outside `r`; the dot sits on the outline's edge facing the label.
func target(_ r: CGRect, radius: CGFloat, side: Side, offset: CGPoint = .zero) -> Target {
    let o = r.insetBy(dx: -6, dy: -6).offsetBy(dx: offset.x, dy: offset.y)
    return Target(rect: o, radius: radius + 6, dot: CGPoint(x: side == .right ? o.maxX : o.minX, y: o.midY))
}

// MARK: - Callouts

struct Callout {
    let tag: TextLine
    let title: [TextLine]
    let sub: [TextLine]
    let side: Side
    /// Screen x where the leader line ends; the text starts 22 px beyond it.
    let lineEnd: CGFloat
    /// The dot pops in at `enter`; from `leave` the text goes, then the line retracts into the dot.
    let enter, leave: CGFloat
    /// The camera time whose framing places the label vertically (the label ignores slow drift).
    let ref: CGFloat
    let target: (CGFloat) -> Target

    static let gapTag: CGFloat = 10, gapTitle: CGFloat = 2, gapSub: CGFloat = 14, gapSubLine: CGFloat = 4

    init(
        _ index: Int, _ title: String, _ subtitle: String, side: Side, lineEnd: CGFloat, enter: CGFloat,
        leave: CGFloat, ref: CGFloat, target: @escaping (CGFloat) -> Target
    ) {
        let maxW = side == .right ? W - margin - (lineEnd + 22) : lineEnd - 22 - margin
        tag = layout(String(format: "%02d", index), font: NSFont.monospacedSystemFont(ofSize: 22, weight: .semibold))
        self.title = wrap(title, size: 54, weight: .bold, maxWidth: maxW, maxLines: 2)
        sub = wrap(subtitle, size: 28, weight: .regular, maxWidth: maxW, maxLines: 2)
        self.side = side
        self.lineEnd = lineEnd
        self.enter = enter
        self.leave = leave
        self.ref = ref
        self.target = target
    }

    var height: CGFloat {
        tag.ascent + tag.descent + Callout.gapTag
            + title.reduce(0) { $0 + $1.ascent + $1.descent } + Callout.gapTitle * CGFloat(title.count - 1)
            + Callout.gapSub
            + sub.reduce(0) { $0 + $1.ascent + $1.descent } + Callout.gapSubLine * CGFloat(sub.count - 1)
    }
    var width: CGFloat { ([tag.width] + title.map(\.width) + sub.map(\.width)).max()! }

    /// The label's screen rect when the line ends at height `y`.
    func labelRect(y: CGFloat) -> CGRect {
        let top = min(max(y - height / 2, margin), H - margin - height)
        let x = side == .right ? lineEnd + 22 : lineEnd - 22 - width
        return CGRect(x: x, y: top, width: width, height: height)
    }

    func anchorY(_ t: CGFloat, _ cam: (CGFloat) -> Cam) -> CGFloat { cam(ref).map(target(t).dot).y }

    func draw(_ ctx: CGContext, t: CGFloat, cam: Cam, refCam: (CGFloat) -> Cam, theme: Theme) {
        guard t >= enter, t < leave + 0.45 else { return }
        let tg = target(t)
        let gone = easeIn(progress(t, leave + 0.25, leave + 0.42))
        let mark = easeOut(progress(t, enter, enter + 0.18)) * (1 - gone)

        // The outline around the element, in world pixels through the same camera.
        ctx.saveGState()
        ctx.concatenate(cam.transform)
        ctx.setAlpha(0.95 * mark * tg.shown)
        let grow = 1 + 0.08 * (1 - easeOut(progress(t, enter, enter + 0.3)))
        let r = tg.rect.insetBy(dx: -(grow - 1) * 40, dy: -(grow - 1) * 40)
        let corner = min(tg.radius, r.width / 2, r.height / 2)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil))
        ctx.setStrokeColor(theme.accent)
        ctx.setLineWidth(2.5 / cam.k)
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.strokePath()
        ctx.restoreGState()

        // The leader: dot -> along the dot's row -> 45 degrees to the label's row.
        let d = cam.map(tg.dot)
        let y = anchorY(t, refCam)
        let s: CGFloat = side == .right ? 1 : -1
        let e = CGPoint(x: lineEnd, y: y)
        var kx = lineEnd - s * max(36, abs(y - d.y))
        if (kx - d.x) * s < 12 { kx = d.x + s * 12 }
        let pts = [d, CGPoint(x: kx, y: d.y), e]
        let drawn = easeInOut(progress(t, enter + 0.04, enter + 0.32)) * (1 - easeInOut(progress(t, leave + 0.06, leave + 0.3)))
        if drawn > 0 {
            ctx.saveGState()
            ctx.setStrokeColor(theme.accent)
            ctx.setLineWidth(2.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addLines(between: partial(pts, drawn))
            ctx.strokePath()
            ctx.restoreGState()
        }
        // The dot and its ring, with a ping when it lands.
        if mark > 0 {
            ctx.saveGState()
            ctx.setFillColor(theme.accent)
            let rd = 7 * easeOutBack(progress(t, enter, enter + 0.2), 2.2) * (1 - gone)
            ctx.fillEllipse(in: CGRect(x: d.x - rd, y: d.y - rd, width: 2 * rd, height: 2 * rd))
            ctx.setStrokeColor(theme.accent)
            ctx.setAlpha(0.45 * mark)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: CGRect(x: d.x - 14, y: d.y - 14, width: 28, height: 28))
            let ping = progress(t, enter + 0.02, enter + 0.6)
            if ping > 0 && ping < 1 {
                let rp = 14 + 40 * easeOut(ping)
                ctx.setAlpha(0.6 * (1 - ping))
                ctx.strokeEllipse(in: CGRect(x: d.x - rp, y: d.y - rp, width: 2 * rp, height: 2 * rp))
            }
            ctx.restoreGState()
        }

        // The label: number, title rising word by word, then the subtitle.
        let out = easeIn(progress(t, leave, leave + 0.22))
        let alpha = 1 - out
        guard alpha > 0 else { return }
        let box = labelRect(y: y)
        let dx = -s * 26 * out
        func x(_ l: TextLine) -> CGFloat { (side == .right ? box.minX : box.maxX - l.width) + dx }
        var base = box.minY + tag.ascent
        ctx.saveGState()
        ctx.setFillColor(theme.accent)
        ctx.setAlpha(alpha * easeOut(progress(t, enter + 0.12, enter + 0.3)))
        drawLine(ctx, tag, x: x(tag), baseline: base)
        ctx.restoreGState()
        base += tag.descent + Callout.gapTag
        ctx.setFillColor(theme.ink)
        for (j, l) in title.enumerated() {
            base += (j > 0 ? Callout.gapTitle : 0) + l.ascent
            reveal(ctx, l, x: x(l), baseline: base, t: t, start: enter + 0.16 + 0.08 * CGFloat(j), byWord: true, alpha: alpha)
            base += l.descent
        }
        base += Callout.gapSub
        ctx.setFillColor(theme.inkSoft)
        for (j, l) in sub.enumerated() {
            base += (j > 0 ? Callout.gapSubLine : 0) + l.ascent
            reveal(ctx, l, x: x(l), baseline: base, t: t, start: enter + 0.3 + 0.06 * CGFloat(j), byWord: false, alpha: alpha)
            base += l.descent
        }
    }
}

/// The first `f` (0...1) of a polyline's length.
func partial(_ pts: [CGPoint], _ f: CGFloat) -> [CGPoint] {
    let segs = zip(pts, pts.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
    var left = segs.reduce(0, +) * f
    var out = [pts[0]]
    for (i, len) in segs.enumerated() {
        if left >= len {
            out.append(pts[i + 1])
            left -= len
        } else {
            out.append(lerp(pts[i], pts[i + 1], len > 0 ? left / len : 0))
            break
        }
    }
    return out
}

// MARK: - Background

/// Flat ground with a dot grid and faint rules on a plane behind the windows: it rolls and
/// pans with the camera but at about half the speed, and zooms much less.
func drawBackground(_ ctx: CGContext, _ th: Theme, _ cam: Cam) {
    ctx.setFillColor(th.base)
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let c = CGPoint(x: W * 0.55, y: H * 0.45)
    let g = CGGradient(colorsSpace: srgb, colors: [th.glow, th.glow.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: 1150, options: [])

    ctx.saveGState()
    ctx.translateBy(x: cam.at.x, y: cam.at.y)
    ctx.rotate(by: cam.roll * .pi / 180)
    let step = 58 * 0.62 * pow(cam.k, 0.5)
    let ox = -cam.focus.x * cam.k * 0.45, oy = -cam.focus.y * cam.k * 0.45
    let pad: CGFloat = 80
    let i0 = Int(floor((-cam.at.x - pad - ox) / step)), i1 = Int(ceil((W - cam.at.x + pad - ox) / step))
    let j0 = Int(floor((-cam.at.y - pad - oy) / step)), j1 = Int(ceil((H - cam.at.y + pad - oy) / step))
    ctx.setStrokeColor(th.rule)
    ctx.setLineWidth(1.5)
    for i in i0...i1 where i % 6 == 0 {
        let x = ox + CGFloat(i) * step
        ctx.move(to: CGPoint(x: x, y: oy + CGFloat(j0) * step))
        ctx.addLine(to: CGPoint(x: x, y: oy + CGFloat(j1) * step))
    }
    for j in j0...j1 where j % 6 == 0 {
        let y = oy + CGFloat(j) * step
        ctx.move(to: CGPoint(x: ox + CGFloat(i0) * step, y: y))
        ctx.addLine(to: CGPoint(x: ox + CGFloat(i1) * step, y: y))
    }
    ctx.strokePath()
    ctx.setFillColor(th.dot)
    for i in i0...i1 {
        for j in j0...j1 {
            let r: CGFloat = i % 6 == 0 && j % 6 == 0 ? 2.6 : 1.6
            ctx.addEllipse(in: CGRect(x: ox + CGFloat(i) * step - r, y: oy + CGFloat(j) * step - r, width: 2 * r, height: 2 * r))
        }
    }
    ctx.fillPath()
    ctx.restoreGState()

    let v = CGGradient(colorsSpace: srgb, colors: [th.vignette.copy(alpha: 0)!, th.vignette] as CFArray, locations: [0.45, 1])!
    ctx.drawRadialGradient(
        v, startCenter: CGPoint(x: W / 2, y: H / 2), startRadius: 0, endCenter: CGPoint(x: W / 2, y: H / 2),
        endRadius: 1150, options: [.drawsAfterEndLocation])
}

// MARK: - The film

final class Promo {
    let a = Assets()
    // Accent times in music.wav: every camera move lands on one.
    let accents: [CGFloat] = [0, 4, 8, 11, 14, 17, 20, 24, 27]
    /// Camera moves between elements take this long and end on the accent.
    let move: CGFloat = 0.9
    let start: Cam
    let moves: [(CGFloat, CGFloat, Cam)]
    var callouts: [Callout] = []

    let outroTitle = layout("Turvy", font: NSFont.systemFont(ofSize: 84, weight: .bold) as CTFont)
    let outroSub = layout("Menu bar app for macOS 15 and later", font: NSFont.systemFont(ofSize: 36, weight: .regular) as CTFont)
    let iconSide: CGFloat = 220
    let iconCenter: CGPoint

    // In-place state changes: (start, end) of the moving part.
    let pillOn: (CGFloat, CGFloat) = (5.95, 6.17)
    /// Natural and Paused go back to Classic as a cross-fade in the middle of the next camera move
    /// (and again 6 s later for the switch), blurred and away from the accents.
    let revert: (CGFloat, CGFloat) = (10.25, 10.8)
    let knobOff: (CGFloat, CGFloat) = (14.45, 14.65)
    let themeWipe: (CGFloat, CGFloat) = (25.5, 26.15)

    init() {
        let blockH = iconSide + 44 + outroTitle.ascent + outroTitle.descent + 16 + outroSub.ascent + outroSub.descent
        iconCenter = CGPoint(x: W / 2, y: (H - blockH) / 2 + iconSide / 2)

        let onbCenter = CGPoint(x: Onb.home.x + Onb.size.width / 2, y: Onb.home.y + Onb.size.height / 2)
        let doneCenter = CGPoint(x: onbCenter.x, y: Onb.home.y + Onb.doneHeight / 2)
        // Where the camera lands on each accent; the label goes on the side the popover leaves free.
        let shots = [
            Cam(focus: CGPoint(x: 320, y: 300), at: CGPoint(x: 1340, y: 520), k: 1.05, roll: -1.2),  // tiles
            Cam(focus: CGPoint(x: 434, y: 375), at: CGPoint(x: 712, y: 550), k: 1.35, roll: 0.9),  // segment
            Cam(focus: CGPoint(x: 244, y: 82), at: CGPoint(x: 1266, y: 420), k: 1.5, roll: -0.8),  // status
            Cam(focus: CGPoint(x: 320, y: 448), at: CGPoint(x: 584, y: 610), k: 1.25, roll: 1.0),  // trackpad row
            Cam(focus: CGPoint(x: 554, y: 64), at: CGPoint(x: 894, y: 300), k: 1.35, roll: -0.9),  // toggle
            Cam(focus: CGPoint(x: 320, y: 522), at: CGPoint(x: 1376, y: 660), k: 1.15, roll: 0.8),  // login row
            Cam(focus: onbCenter, at: CGPoint(x: 922, y: 540), k: 0.7, roll: 0),  // onboarding
            Cam(focus: CGPoint(x: 320, y: 383), at: CGPoint(x: 600, y: 540), k: 1.0, roll: -0.6),  // whole popover
            Cam(focus: CGPoint(x: Pop.appIcon.midX, y: Pop.appIcon.midY), at: iconCenter, k: 0.32, roll: 0),  // outro
        ]
        start = shots[0]
        var m: [(CGFloat, CGFloat, Cam)] = [
            (0, 4 - move, Cam(focus: CGPoint(x: 320, y: 260), at: CGPoint(x: 1360, y: 500), k: 1.18, roll: -0.5))
        ]
        for i in 1..<8 {
            m.append((accents[i] - move, accents[i], shots[i]))
            if i == 6 {
                m.append((20, 21.9, shots[6].drift(1.03, roll: 0)))
                m.append((22.0, 24 - move, Cam(focus: doneCenter, at: shots[6].at, k: 0.75, roll: 0)))
            } else {
                m.append((accents[i], accents[i + 1] - move, shots[i].drift(1.045, roll: shots[i].roll * 0.5)))
            }
        }
        m.append((27 - move, 27, shots[8]))
        m.append((27, 30, shots[8].drift(0.94, roll: 0)))
        moves = m

        func onPop(_ r: CGRect, _ radius: CGFloat, _ side: Side) -> (CGFloat) -> Target {
            { _ in target(r, radius: radius, side: side) }
        }
        let texts = [
            ("Trackpad natural. Wheel classic.", "macOS has one scrolling checkbox for both. Turvy splits them."),
            ("Pick the wheel's direction", "Natural or Classic, right in the menu bar"),
            ("Already matches? Turvy steps aside", "Its event tap turns off, and scroll events skip it"),
            ("The trackpad stays with macOS", "Turvy never changes the system setting"),
            ("Off is one switch away", "Paused, the wheel scrolls the system's way at once"),
            ("Opens when you log in", "Turned on for you after setup, off in one click"),
            ("One permission, asked once", "Accessibility access lets Turvy flip wheel events"),
            ("Light or dark, it follows macOS", "A native SwiftUI menu bar app"),
        ]
        // Tighter than the others so it clears the "Turvy" title above; the dot sits under the
        // icon so the line runs along the gap above the tiles.
        let statusTarget = Target(rect: rect(102, 70, 386, 101), radius: 10, dot: CGPoint(x: 130, y: 101))
        let targets: [(Side, CGFloat, (CGFloat) -> Target)] = [
            (.left, 900, onPop(Pop.tiles, 24, .left)),
            (.right, 1090, onPop(Pop.segment, 12, .right)),
            (.left, 820, { _ in statusTarget }),
            (.right, 1060, onPop(Pop.trackpadRow, 10, .right)),
            (.right, 1090, onPop(Pop.toggle, 28, .right)),
            (.left, 860, onPop(Pop.loginRow, 10, .left)),
            (.right, 1310, { [unowned self] t in
                let p = easeInOut(progress(t, 21.98, 22.2))
                let o = self.onboardingOrigin(t)
                let ask = target(Onb.allow, radius: Onb.allow.height / 2, side: .right, offset: o)
                let done = target(Onb.check, radius: Onb.check.height / 2, side: .right, offset: o)
                let r = lerp(ask.rect, done.rect, p)
                return Target(
                    rect: r, radius: lerp(ask.radius, done.radius, p), dot: CGPoint(x: r.maxX, y: r.midY),
                    shown: 1 - easeInOut(progress(t, 21.88, 21.98)) + easeOut(progress(t, 22.2, 22.36)))
            }),
            (.right, 1040, onPop(Pop.frame, windowRadius, .right)),
        ]
        for (i, (side, end, tgt)) in targets.enumerated() {
            let enter = i == 0 ? -1 : accents[i] - 0.02
            callouts.append(
                Callout(
                    i + 1, texts[i].0, texts[i].1, side: side, lineEnd: end, enter: enter, leave: accents[i + 1] - move,
                    ref: max(0, accents[i]), target: tgt))
        }
    }

    func cam(_ t: CGFloat) -> Cam {
        var c = start
        for (a, b, target) in moves where t > a {
            c = Cam.mix(c, target, easeInOut(progress(t, a, b)))
        }
        return c
    }

    /// The onboarding window's world origin: it slides in from the right before 20 s and out before 24 s.
    func onboardingOrigin(_ t: CGFloat) -> CGPoint {
        let off = 760 * (1 - easeOut(progress(t, 20 - move, 20.0))) + 760 * easeIn(progress(t, 24 - move, 24.0))
        return CGPoint(x: Onb.home.x + off, y: Onb.home.y)
    }
    var onboardingSpan: ClosedRange<CGFloat> { (20 - move)...24.0 }

    // MARK: Popover states

    /// The pill between Classic (0) and Natural (1): `pill` is its eased position, `q` how far
    /// everything outside the control has cross-faded to the Natural capture.
    func segment(_ ctx: CGContext, pill: CGFloat, q: CGFloat) {
        if pill == 0 && q == 0 { return paint(ctx, a.classic) }
        if pill == 1 && q == 1 { return paint(ctx, a.natural) }
        let control = Pop.segment.insetBy(dx: -4, dy: -4)
        paint(ctx, a.classic)
        ctx.saveGState()
        ctx.addRect(Pop.frame)
        ctx.addRect(control)
        ctx.clip(using: .evenOdd)
        paint(ctx, a.natural, alpha: q)
        ctx.restoreGState()
        // Both segments unselected: Natural from the classic capture, Classic from the natural one.
        paint(ctx, a.natural, part: rect(435, control.minY, control.maxX, control.maxY))
        // The pill, with the white labels of both captures showing through it.
        let r = lerp(Pop.classicPill, Pop.naturalPill, pill)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.clip()
        drawImage(ctx, a.pillFill, in: r)
        ctx.clip(to: rect(r.minX, 356, r.maxX, 392))
        paint(ctx, a.natural, part: rect(0, 0, 431, Pop.size.height))
        paint(ctx, a.classic, part: rect(439, 0, Pop.size.width, Pop.size.height))
        ctx.restoreGState()
    }

    /// The main switch between on (0) and off (1): `knob` is the knob's eased position, `e` the
    /// track and knob colour, `q` how far the rest has cross-faded to the Paused capture.
    func power(_ ctx: CGContext, knob: CGFloat, e: CGFloat, q: CGFloat) {
        if knob == 0 && q == 0 { return paint(ctx, a.classic) }
        if knob == 1 && q == 1 { return paint(ctx, a.paused) }
        paint(ctx, a.classic)
        ctx.saveGState()
        ctx.addRect(Pop.frame)
        ctx.addRect(Pop.track)
        ctx.clip(using: .evenOdd)
        paint(ctx, a.paused, alpha: q)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: Pop.track, cornerWidth: 24, cornerHeight: 24, transform: nil))
        ctx.clip()
        drawImage(ctx, a.trackOn, in: Pop.track)
        ctx.setAlpha(e)
        drawImage(ctx, a.trackOff, in: Pop.track)
        ctx.restoreGState()
        let r = lerp(Pop.knobOn, Pop.knobOff, knob)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 20, cornerHeight: 20, transform: nil))
        ctx.clip()
        drawImage(ctx, a.knobOn, in: r)
        ctx.setAlpha(e)
        drawImage(ctx, a.knobOff, in: r)
        ctx.restoreGState()
    }

    /// The dark popover at `t`: Classic, Natural from 6.0 (back during the move before 11),
    /// Paused from 14.5 (back on during the move before 17).
    func popoverBody(_ ctx: CGContext, _ t: CGFloat) {
        if t < 12.5 {
            let on = progress(t, pillOn.0, pillOn.1)
            segment(ctx, pill: on > 0 ? easeOutBack(on, 1.2) : 0, q: easeInOut(progress(t, 6.0, 6.2)))
            paint(ctx, a.classic, alpha: easeInOut(progress(t, revert.0, revert.1)))
        } else {
            let off = progress(t, knobOff.0, knobOff.1)
            power(ctx, knob: off > 0 ? easeOutBack(off, 1.2) : 0, e: easeInOut(off), q: easeInOut(progress(t, 14.5, 14.75)))
            paint(ctx, a.classic, alpha: easeInOut(progress(t, revert.0 + 6, revert.1 + 6)))
        }
    }

    /// Draws `body` in world pixels through `cam` with a soft shadow; the shadow follows
    /// whatever `body` paints. `shade` darkens just the painted pixels.
    func card(_ ctx: CGContext, cam: Cam, theme: Theme, alpha: CGFloat = 1, shade: CGFloat = 0, _ body: () -> Void) {
        guard alpha > 0 else { return }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setShadow(offset: CGSize(width: 0, height: -24 * cam.k), blur: 60 * cam.k, color: theme.shadow)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.concatenate(cam.transform)
        body()
        if shade > 0 {
            ctx.setBlendMode(.sourceAtop)
            ctx.setFillColor(theme.base.copy(alpha: shade)!)
            ctx.fill(CGRect(x: -4000, y: -4000, width: 8000, height: 8000))
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// Allow Access, then "You're all set": the ask content fades out to the bare window, the
    /// window shortens from the bottom (it is top-aligned), and the done content fades in. The
    /// title bar and side edges stay put, so the window never blinks.
    func onboardingBody(_ ctx: CGContext, _ t: CGFloat) {
        let askAlpha = 1 - easeIn(progress(t, 21.94, 22.02))
        let doneAlpha = easeOut(progress(t, 22.05, 22.2))
        if askAlpha >= 1 { return paint(ctx, a.ask) }
        if doneAlpha >= 1 { return paint(ctx, a.done) }
        let h = lerp(Onb.size.height, Onb.doneHeight, easeInOut(progress(t, 21.98, 22.16)))
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: Onb.size.width, height: h), cornerWidth: windowRadius,
                           cornerHeight: windowRadius, transform: nil))
        ctx.clip()
        drawImage(ctx, a.windowFill, in: CGRect(origin: .zero, size: Onb.size))
        paint(ctx, a.ask, part: rect(0, 0, Onb.size.width, 64))
        paint(ctx, a.ask, part: rect(0, 0, 4, Onb.size.height))
        paint(ctx, a.ask, part: rect(Onb.size.width - 4, 0, Onb.size.width, Onb.size.height))
        paint(ctx, a.ask, part: rect(0, 64, Onb.size.width, Onb.size.height), alpha: askAlpha)
        paint(ctx, a.done, part: rect(0, 64, Onb.size.width, Onb.doneHeight), alpha: doneAlpha)
        ctx.restoreGState()
    }

    // MARK: Frame

    func scene(_ ctx: CGContext, _ t: CGFloat, _ theme: Theme) {
        let c = cam(t)
        drawBackground(ctx, theme, c)

        // The popover; in the outro it shrinks into its own app icon and fades.
        let into = easeIn(progress(t, 26.85, 27.12))
        if into < 1 {
            let shade = 0.5 * (easeInOut(progress(t, 20 - move, 20.0)) - easeInOut(progress(t, 24 - move, 23.9)))
            card(ctx, cam: c, theme: theme, alpha: 1 - easeIn(progress(t, 26.92, 27.12)), shade: shade) {
                let s = lerp(1, 0.3, into)
                ctx.translateBy(x: Pop.appIcon.midX, y: Pop.appIcon.midY)
                ctx.scaleBy(x: s, y: s)
                ctx.translateBy(x: -Pop.appIcon.midX, y: -Pop.appIcon.midY)
                if theme == .light { paint(ctx, a.light) } else { popoverBody(ctx, t) }
            }
        }
        if onboardingSpan.contains(t) {
            let o = onboardingOrigin(t)
            let alpha = easeOut(progress(t, 20 - move, 19.7)) * (1 - easeIn(progress(t, 23.55, 24.0)))
            card(ctx, cam: c, theme: theme, alpha: alpha) {
                ctx.translateBy(x: o.x, y: o.y)
                onboardingBody(ctx, t)
            }
        }
        for co in callouts { co.draw(ctx, t: t, cam: c, refCam: cam, theme: theme) }
        if t >= 26.9 { outro(ctx, t, theme) }
    }

    func outro(_ ctx: CGContext, _ t: CGFloat, _ theme: Theme) {
        let fade = 1 - easeInOut(progress(t, 29.5, 30.0))
        // A ring pings out of the icon on the 27 s hit.
        let ping = progress(t, 27.0, 27.9)
        if ping > 0 && ping < 1 {
            let r = iconSide / 2 + 260 * easeOut(ping)
            ctx.saveGState()
            ctx.setStrokeColor(theme.accent)
            ctx.setAlpha(0.7 * (1 - ping))
            ctx.setLineWidth(2.5)
            ctx.strokeEllipse(in: CGRect(x: iconCenter.x - r, y: iconCenter.y - r, width: 2 * r, height: 2 * r))
            ctx.restoreGState()
        }
        let grow = easeOutBack(progress(t, 26.95, 27.45), 1.3)
        let side = lerp(Pop.appIcon.width * 0.32, iconSide, grow)
        ctx.saveGState()
        ctx.setAlpha(easeOut(progress(t, 26.9, 27.0)) * fade)
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: theme.shadow)
        drawImage(ctx, a.icon, in: CGRect(x: iconCenter.x - side / 2, y: iconCenter.y - side / 2, width: side, height: side))
        ctx.restoreGState()

        let titleBase = iconCenter.y + iconSide / 2 + 44 + outroTitle.ascent
        ctx.setFillColor(theme.ink)
        reveal(ctx, outroTitle, x: (W - outroTitle.width) / 2, baseline: titleBase, t: t, start: 27.12, byWord: false, alpha: fade)
        ctx.setFillColor(theme.inkSoft)
        reveal(
            ctx, outroSub, x: (W - outroSub.width) / 2, baseline: titleBase + outroTitle.descent + 16 + outroSub.ascent, t: t,
            start: 27.24, byWord: true, alpha: fade)
    }

    /// Dark until 25.5, then light spreading in a circle from the main switch, with a thin rim.
    func render(_ ctx: CGContext, t: CGFloat) {
        let w = easeInOut(progress(t, themeWipe.0, themeWipe.1))
        if w <= 0 { return scene(ctx, t, .dark) }
        if w >= 1 { return scene(ctx, t, .light) }
        scene(ctx, t, .dark)
        let o = cam(t).map(CGPoint(x: Pop.toggle.midX, y: Pop.toggle.midY))
        let far = [CGPoint(x: 0, y: 0), CGPoint(x: W, y: 0), CGPoint(x: 0, y: H), CGPoint(x: W, y: H)]
            .map { hypot($0.x - o.x, $0.y - o.y) }.max()!
        let r = lerp(0, far + 30, w)
        let soft: CGFloat = 10
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        scene(ctx, t, .light)
        ctx.setBlendMode(.destinationIn)
        let edge = CGGradient(
            colorsSpace: srgb, colors: [color(0, 1), color(0, 1), color(0, 0)] as CFArray,
            locations: [0, max(0, r - soft) / (r + soft), 1])!
        ctx.drawRadialGradient(edge, startCenter: o, startRadius: 0, endCenter: o, endRadius: r + soft, options: [.drawsAfterEndLocation])
        ctx.endTransparencyLayer()
        ctx.saveGState()
        ctx.setAlpha(0.8 * min(1, 6 * w) * min(1, 5 * (1 - w)))
        ctx.setShadow(offset: .zero, blur: 14, color: color(0xffffff, 0.9))
        ctx.setStrokeColor(color(0xfffdf8))
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r))
        ctx.restoreGState()
    }

    /// Sub-frame renders to average at `t`: about one per 1.5 px the fastest window point travels
    /// while the shutter is open. Slow drift and still frames get none.
    func blurSamples(_ t: CGFloat) -> Int {
        let h = shutter / 2 / CGFloat(fps)
        let c0 = cam(t - h), c1 = cam(t + h)
        var pts = [CGPoint(x: 0, y: 0), CGPoint(x: 640, y: 0), CGPoint(x: 0, y: 766), CGPoint(x: 640, y: 766)]
            .map { (c0.map($0), c1.map($0)) }
        if onboardingSpan.contains(t) {
            let p = CGPoint(x: Onb.size.width / 2, y: Onb.size.height / 2)
            let o0 = onboardingOrigin(t - h), o1 = onboardingOrigin(t + h)
            pts.append((c0.map(CGPoint(x: o0.x + p.x, y: o0.y + p.y)), c1.map(CGPoint(x: o1.x + p.x, y: o1.y + p.y))))
        }
        var d = pts.map { hypot($1.x - $0.x, $1.y - $0.y) }.max()!
        if t > 26.85 - h && t < 27.45 + h { d = max(d, 64) }
        var n = Int(d / 1.5)
        for (a, b) in [pillOn, knobOff] where t > a - h && t < b + h { n = max(n, 8) }
        return n < 2 ? 1 : min(maxSamples, n)
    }

    /// Labels must stay inside the safe margins and off the windows they sit beside.
    func checkLayout() {
        for (i, c) in callouts.enumerated() {
            for t in [max(0, c.enter + 0.4), c.leave] {
                let cm = cam(t)
                let box = c.labelRect(y: c.anchorY(t, cam))
                let screen = CGRect(x: 0, y: 0, width: W, height: H)
                var windows = [cm.bounds(Pop.frame)]
                if onboardingSpan.contains(t) {
                    let o = onboardingOrigin(t)
                    windows.append(cm.bounds(CGRect(origin: o, size: Onb.size)))
                }
                for wnd in windows where wnd.intersection(screen).insetBy(dx: -24, dy: 0).intersects(box) {
                    print(String(format: "warning: callout %d at %.2f s overlaps a window (%@ vs %@)", i + 1, t,
                                 NSStringFromRect(box), NSStringFromRect(wnd)))
                }
                if box.minX < margin - 0.5 || box.maxX > W - margin + 0.5 {
                    print("warning: callout \(i + 1) leaves the safe area: \(NSStringFromRect(box))")
                }
            }
        }
    }
}

// MARK: - Encoding

/// music.wav as 16-bit interleaved stereo, exactly as long as the video.
func loadMusic() throws -> [Int16] {
    let count = frameTotal / Int(fps) * sampleRate * 2
    let url = buildDir.appendingPathComponent("music.wav")
    guard FileManager.default.fileExists(atPath: url.path) else { fatalError("\(url.path) is missing; run promo/music.swift") }
    let asset = AVURLAsset(url: url)
    let reader = try AVAssetReader(asset: asset)
    guard let track = asset.tracks(withMediaType: .audio).first else { fatalError("no audio in \(url.path)") }
    let out = AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
        ])
    reader.add(out)
    reader.startReading()
    var pcm = [Int16]()
    while let sample = out.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
        let n = CMBlockBufferGetDataLength(block)
        var chunk = [Int16](repeating: 0, count: n / 2)
        chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }
        pcm += chunk
    }
    if pcm.count != count {
        print(String(format: "note: music.wav is %.3f s; fitted to %.1f s", Double(pcm.count) / Double(2 * sampleRate),
                     Double(count) / Double(2 * sampleRate)))
    }
    pcm = Array(pcm.prefix(count))
    return pcm + [Int16](repeating: 0, count: count - pcm.count)
}

/// `pcm[from..<from+frames*2]` as a sample buffer starting at sample frame `from / 2`.
func audioBuffer(_ pcm: [Int16], from: Int, frames: Int, format: CMAudioFormatDescription) -> CMSampleBuffer {
    let bytes = frames * 4
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(
        allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
        offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
    pcm[from..<from + frames * 2].withUnsafeBytes {
        _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes)
    }
    var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
        presentationTimeStamp: CMTime(value: CMTimeValue(from / 2), timescale: CMTimeScale(sampleRate)),
        decodeTimeStamp: .invalid)
    var size = 4
    var sample: CMSampleBuffer?
    CMSampleBufferCreate(
        allocator: nil, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
        formatDescription: format, sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
    return sample!
}

func bitmap(_ data: UnsafeMutableRawPointer?, bytesPerRow: Int) -> CGContext {
    let ctx = CGContext(
        data: data, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: srgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.translateBy(x: 0, y: H)
    ctx.scaleBy(x: 1, y: -1)
    return ctx
}

let maxSamples = 40
let scratch = (0..<maxSamples).map { _ in bitmap(nil, bytesPerRow: Int(W) * 4) }

/// Renders frame time `t`, averaging sub-frame renders over a quarter-frame shutter where things move fast.
func renderFrame(_ promo: Promo, t: CGFloat, into base: UnsafeMutableRawPointer, bytesPerRow: Int) {
    let n = promo.blurSamples(t)
    guard n > 1 else {
        promo.render(bitmap(base, bytesPerRow: bytesPerRow), t: t)
        return
    }
    DispatchQueue.concurrentPerform(iterations: n) { j in
        let ctx = scratch[j]
        ctx.saveGState()
        ctx.clear(CGRect(x: 0, y: 0, width: W, height: H))
        promo.render(ctx, t: t + ((CGFloat(j) + 0.5) / CGFloat(n) - 0.5) * shutter / CGFloat(fps))
        ctx.restoreGState()
    }
    let rowBytes = Int(W) * 4
    let samples = scratch[0..<n].map { $0.data!.assumingMemoryBound(to: UInt8.self) }
    DispatchQueue.concurrentPerform(iterations: Int(H)) { y in
        var sum = [UInt32](repeating: UInt32(n / 2), count: rowBytes)
        for s in samples {
            let row = s + y * rowBytes
            for x in 0..<rowBytes { sum[x] += UInt32(row[x]) }
        }
        let out = (base + y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
        for x in 0..<rowBytes { out[x] = UInt8(sum[x] / UInt32(n)) }
    }
}

func renderVideo(to url: URL, videoBitrate: Int, audioBitrate: Int) throws {
    try? FileManager.default.removeItem(at: url)
    let promo = Promo()
    promo.checkLayout()
    let pcm = try loadMusic()
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let video = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(W), AVVideoHeightKey: Int(H),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: videoBitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: Int(fps),
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoAllowFrameReorderingKey: true,
                AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
            ],
        ])
    video.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: video,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(W), kCVPixelBufferHeightKey as String: Int(H),
        ])
    let audio = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: audioBitrate,
        ])
    audio.expectsMediaDataInRealTime = false
    writer.add(video)
    writer.add(audio)

    var asbd = AudioStreamBasicDescription(
        mSampleRate: Float64(sampleRate), mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 4,
        mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(
        allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
        extensions: nil, formatDescriptionOut: &format)

    guard writer.startWriting() else { throw writer.error! }
    writer.startSession(atSourceTime: .zero)

    let group = DispatchGroup()
    group.enter()
    var frame = 0
    video.requestMediaDataWhenReady(on: DispatchQueue(label: "video")) {
        while video.isReadyForMoreMediaData {
            if frame == frameTotal {
                video.markAsFinished()
                group.leave()
                return
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pb = buffer!
            CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
            CVPixelBufferLockBaseAddress(pb, [])
            renderFrame(
                promo, t: CGFloat(frame) / CGFloat(fps), into: CVPixelBufferGetBaseAddress(pb)!,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb))
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
            frame += 1
            if frame % 150 == 0 { print("frame \(frame)/\(frameTotal)") }
        }
    }
    group.enter()
    var at = 0
    let chunk = 4800
    audio.requestMediaDataWhenReady(on: DispatchQueue(label: "audio")) {
        while audio.isReadyForMoreMediaData {
            guard at < pcm.count else {
                audio.markAsFinished()
                group.leave()
                return
            }
            let frames = min(chunk, (pcm.count - at) / 2)
            audio.append(audioBuffer(pcm, from: at, frames: frames, format: format!))
            at += frames * 2
        }
    }
    group.wait()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    if writer.status != .completed { throw writer.error ?? NSError(domain: "promo", code: 1) }
    print("wrote \(url.path)")
}

// MARK: - Checks

func grab(_ url: URL, times: [Double], into dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    gen.requestedTimeToleranceBefore = .zero
    gen.requestedTimeToleranceAfter = .zero
    gen.appliesPreferredTrackTransform = true
    for t in times {
        var actual = CMTime.zero
        let img = try gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: &actual)
        let out = dir.appendingPathComponent(String(format: "t%05.2f.png", t))
        let dest = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
        print(String(format: "%@  (asked %.3f s, got %.3f s, %dx%d)", out.path, t, actual.seconds, img.width, img.height))
    }
}

func info(_ url: URL) {
    let asset = AVURLAsset(url: url)
    let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    print("file: \(url.path)")
    print(String(format: "size: %d bytes (%.2f MB)", bytes, Double(bytes) / 1_000_000))
    print(String(format: "duration: %.3f s", asset.duration.seconds))
    for track in asset.tracks {
        let desc = track.formatDescriptions.first.map { $0 as! CMFormatDescription }
        let sub = desc.map { CMFormatDescriptionGetMediaSubType($0) } ?? 0
        let fourcc = String(bytes: withUnsafeBytes(of: sub.bigEndian) { Array($0) }, encoding: .ascii) ?? "?"
        var line = String(
            format: "%@ track: codec %@, %.3f s, %.0f kbit/s", track.mediaType.rawValue, fourcc,
            track.timeRange.duration.seconds, track.estimatedDataRate / 1000)
        if track.mediaType == .video {
            let reader = try! AVAssetReader(asset: asset)
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(out)
            reader.startReading()
            var frames = 0
            while let s = out.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(s) }
            line += String(
                format: ", %.0fx%.0f, %.3f fps nominal, %d frames", track.naturalSize.width, track.naturalSize.height,
                track.nominalFrameRate, frames)
            if let d = desc, let ext = CMFormatDescriptionGetExtensions(d) as? [String: Any] {
                line += ", primaries \(ext[kCVImageBufferColorPrimariesKey as String] ?? "-")"
                line += ", matrix \(ext[kCVImageBufferYCbCrMatrixKey as String] ?? "-")"
                if let atoms = ext["SampleDescriptionExtensionAtoms"] as? [String: Any], let avcC = atoms["avcC"] as? Data,
                    avcC.count > 3
                {
                    line += ", profile_idc \(avcC[1]) level \(avcC[3])"
                }
            }
        } else if let d = desc, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee {
            line += String(format: ", %.0f Hz, %d ch", asbd.mSampleRate, asbd.mChannelsPerFrame)
        }
        print(line)
    }
}

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "--grab" where args.count == 4:
    let times = args[2].split(separator: ",").compactMap { Double($0) }
    try grab(URL(fileURLWithPath: args[1]), times: times, into: URL(fileURLWithPath: args[3]))
case "--info" where args.count == 2:
    info(URL(fileURLWithPath: args[1]))
case "--github":
    // GitHub's free-plan limit for video attachments is 10 MB.
    let url = buildDir.appendingPathComponent("turvy-promo-github.mp4")
    try renderVideo(to: url, videoBitrate: 2_300_000, audioBitrate: 128_000)
    info(url)
case nil:
    let url = buildDir.appendingPathComponent("turvy-promo.mp4")
    try renderVideo(to: url, videoBitrate: 6_000_000, audioBitrate: 192_000)
    info(url)
default:
    print("usage: Promo [--github | --grab <mp4> <t1,t2,...> <outdir> | --info <mp4>]")
    exit(2)
}
