// The 30 s Turvy promo video, drawn frame by frame from real window captures.
//
// Inputs: promo/build/frames/ (popover-*-dark.png, popover-classic-light.png,
// onboarding-{ask,done}-dark.png, icon.png) and promo/build/music.wav from
// promo/music.swift. Without music.wav the video gets a silent track and a warning.
//
//   swiftc -O promo/promo.swift -o promo/build/Promo
//   promo/build/Promo                  # promo/turvy-promo.mp4 (~6 Mbit/s)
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
let shutter: CGFloat = 0.5
let frameTotal = 900
let sampleRate = 48_000
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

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

/// The highlight colour: the teal end of the icon's gradient.
let accent = color(0x5eead4)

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
/// Pulls back a little, rushes, overshoots by about 2 % and settles with zero velocity.
func easeInOutBack(_ x: CGFloat) -> CGFloat {
    let c2: CGFloat = 0.7 * 1.525
    return x < 0.5
        ? pow(2 * x, 2) * ((c2 + 1) * 2 * x - c2) / 2
        : (pow(2 * x - 2, 2) * ((c2 + 1) * (2 * x - 2) + c2) + 2) / 2
}
func lerp(_ a: CGFloat, _ b: CGFloat, _ p: CGFloat) -> CGFloat { a + (b - a) * p }
func lerp(_ a: CGRect, _ b: CGRect, _ p: CGFloat) -> CGRect {
    CGRect(x: lerp(a.minX, b.minX, p), y: lerp(a.minY, b.minY, p), width: lerp(a.width, b.width, p),
           height: lerp(a.height, b.height, p))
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

func systemFont(_ size: CGFloat, _ weight: NSFont.Weight) -> CTFont {
    NSFont.systemFont(ofSize: size, weight: weight) as CTFont
}

struct TextLine {
    let line: CTLine
    let width, ascent, descent: CGFloat
    let size: CGFloat
    /// Where each word's slice starts: 0, then the middle of each space.
    let cuts: [CGFloat]
}

/// Lays out one line, shrinking the font until it fits `maxWidth`.
func layout(_ text: String, size: CGFloat, weight: NSFont.Weight, color c: CGColor, maxWidth: CGFloat)
    -> TextLine
{
    var size = size
    while true {
        let attr = NSAttributedString(
            string: text,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): systemFont(size, weight),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): c,
            ])
        let line = CTLineCreateWithAttributedString(attr)
        var a: CGFloat = 0, d: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, nil))
        if w <= maxWidth || size < 20 {
            let s = text as NSString
            let cuts = [0] + (0..<s.length).filter { s.character(at: $0) == 32 }.map {
                (CTLineGetOffsetForStringIndex(line, $0, nil) + CTLineGetOffsetForStringIndex(line, $0 + 1, nil)) / 2
            }
            return TextLine(line: line, width: w, ascent: a, descent: d, size: size, cuts: cuts)
        }
        size -= 1
    }
}

func drawLine(_ ctx: CGContext, _ l: TextLine, x: CGFloat, baseline: CGFloat) {
    ctx.saveGState()
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    ctx.textPosition = CGPoint(x: x, y: baseline)
    CTLineDraw(l.line, ctx)
    ctx.restoreGState()
}

/// Draws `l` rising into place from under a mask at its baseline, word by word
/// when `byWord`. Every word is in place 0.39 s after `start`.
func reveal(
    _ ctx: CGContext, _ l: TextLine, x: CGFloat, baseline: CGFloat, t: CGFloat, start: CGFloat, byWord: Bool,
    alpha: CGFloat = 1
) {
    guard alpha > 0 else { return }
    let cuts = byWord ? l.cuts : [0]
    let step = cuts.count > 1 ? min(0.05, 0.15 / CGFloat(cuts.count - 1)) : 0
    let rise = l.ascent + l.descent + 8
    for (j, cut) in cuts.enumerated() {
        let a = start + step * CGFloat(j)
        let p = progress(t, a, a + 0.24)
        guard p > 0 else { break }
        let x0 = j == 0 ? -80 : cut
        let x1 = j + 1 < cuts.count ? cuts[j + 1] : l.width + 80
        ctx.saveGState()
        ctx.clip(to: CGRect(x: x + x0, y: baseline - l.ascent - 40, width: x1 - x0, height: l.ascent + l.descent + 46))
        ctx.setAlpha(alpha * clamp01(p * 2.5))
        drawLine(ctx, l, x: x, baseline: baseline + (1 - easeOutBack(p, 1.0)) * rise)
        ctx.restoreGState()
    }
}

// MARK: - Layout

let margin: CGFloat = 96
let titleTop: CGFloat = 84
// Where the window card lives; the text band sits above it.
let stage = CGRect(x: 80, y: 292, width: 1760, height: 748)

struct Caption {
    let title: TextLine
    let subtitle: TextLine

    init(_ title: String, _ subtitle: String, maxWidth: CGFloat = W - 2 * margin) {
        self.title = layout(title, size: 72, weight: .bold, color: color(0xffffff), maxWidth: maxWidth)
        self.subtitle = layout(
            subtitle, size: 34, weight: .regular, color: color(0xffffff, 0.7), maxWidth: maxWidth)
        if self.title.size < 72 || self.subtitle.size < 34 {
            print("note: shrunk \"\(title)\" to \(self.title.size) pt / \(self.subtitle.size) pt")
        }
    }

    var bottom: CGFloat {
        titleTop + title.ascent + title.descent + 14 + subtitle.ascent + subtitle.descent
    }

    /// Words rise in from `enter`; from `leave` the lines slide up and fade, the subtitle a beat later.
    func draw(_ ctx: CGContext, t: CGFloat, enter: CGFloat, leave: CGFloat) {
        let titleBase = titleTop + title.ascent
        let subBase = titleBase + title.descent + 14 + subtitle.ascent
        let lt = Caption.leaving(t, leave), ls = Caption.leaving(t, leave + 0.07)
        reveal(ctx, title, x: margin, baseline: titleBase - 40 * lt, t: t, start: enter, byWord: true, alpha: 1 - lt)
        reveal(
            ctx, subtitle, x: margin, baseline: subBase - 40 * ls, t: t, start: enter + 0.08, byWord: false,
            alpha: 1 - ls)
    }

    static func leaving(_ t: CGFloat, _ leave: CGFloat) -> CGFloat { easeIn(progress(t, leave, leave + 0.25)) }
}

// MARK: - Camera

/// Shows source point `focus` (image pixels) at screen point `at`, scaled by `k`.
struct Cam {
    var focus: CGPoint
    var at: CGPoint
    var k: CGFloat

    func map(_ p: CGPoint) -> CGPoint {
        CGPoint(x: at.x + (p.x - focus.x) * k, y: at.y + (p.y - focus.y) * k)
    }
    func map(_ r: CGRect) -> CGRect {
        let o = map(r.origin)
        return CGRect(x: o.x, y: o.y, width: r.width * k, height: r.height * k)
    }
    /// Image pixels to screen, for drawing in the capture's own coordinates.
    var transform: CGAffineTransform {
        CGAffineTransform(translationX: at.x, y: at.y).scaledBy(x: k, y: k).translatedBy(x: -focus.x, y: -focus.y)
    }

    static func fit(_ size: CGSize) -> Cam {
        Cam(
            focus: CGPoint(x: size.width / 2, y: size.height / 2),
            at: CGPoint(x: stage.midX, y: stage.midY),
            k: min(stage.width / size.width, stage.height / size.height))
    }

    /// Centers `r` in the stage at up to `cap` zoom, then moves the card down if needed so its
    /// top edge stays below the caption band's fade and never slices the content.
    static func zoom(on r: CGRect, cap: CGFloat) -> Cam {
        let pad: CGFloat = 70
        let k = min(cap, stage.width / (r.width + 2 * pad), stage.height / (r.height + 2 * pad))
        var cam = Cam(focus: CGPoint(x: r.midX, y: r.midY), at: CGPoint(x: stage.midX, y: stage.midY), k: k)
        cam.at.y += max(0, stage.minY - cam.map(CGPoint.zero).y)
        return cam
    }

    static func mix(_ a: Cam, _ b: Cam, _ p: CGFloat) -> Cam {
        Cam(
            focus: CGPoint(x: lerp(a.focus.x, b.focus.x, p), y: lerp(a.focus.y, b.focus.y, p)),
            at: CGPoint(x: lerp(a.at.x, b.at.x, p), y: lerp(a.at.y, b.at.y, p)),
            k: exp(lerp(log(a.k), log(b.k), p)))
    }
}

/// Eased moves between camera keyframes: (start, end, target).
func camera(_ t: CGFloat, from: Cam, moves: [(CGFloat, CGFloat, Cam)]) -> Cam {
    var cam = from
    for (a, b, target) in moves where t > a {
        cam = Cam.mix(cam, target, easeInOut(progress(t, a, b)))
    }
    return cam
}

// MARK: - Card and highlight

/// The captures' own corner radius, in image pixels.
let windowRadius: CGFloat = 30

/// Draws `body` in the capture's pixel coordinates through `cam`, as one card with a soft
/// shadow. The shadow follows whatever `body` paints, so clips inside it never cut the shadow.
func drawCard(_ ctx: CGContext, cam: Cam, _ body: () -> Void) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -26), blur: 70, color: color(0x000000, 0.55))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.concatenate(cam.transform)
    body()
    ctx.endTransparencyLayer()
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

/// Reveals `body` inside a soft-edged circle of radius `r` around `o`, with a thin glowing rim.
/// Everything in image pixels; `k` is the camera scale, so the rim keeps its screen width.
func circleReveal(_ ctx: CGContext, o: CGPoint, r: CGFloat, rim: CGFloat, k: CGFloat, _ body: () -> Void) {
    guard r > 0 else { return }
    let soft = min(8 / k, 0.25 * r)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    body()
    ctx.setBlendMode(.destinationIn)
    let edge = CGGradient(
        colorsSpace: srgb, colors: [color(0, 1), color(0, 1), color(0, 0)] as CFArray,
        locations: [0, max(0, r - soft) / (r + soft), 1])!
    ctx.drawRadialGradient(
        edge, startCenter: o, startRadius: 0, endCenter: o, endRadius: r + soft, options: [.drawsAfterEndLocation])
    ctx.endTransparencyLayer()
    guard rim > 0 else { return }
    ctx.saveGState()
    ctx.setAlpha(rim)
    ctx.setShadow(offset: .zero, blur: 22, color: color(0x8ff0e4, 1))
    ctx.addEllipse(in: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r))
    ctx.setStrokeColor(color(0xd8fff9, 0.9))
    ctx.setLineWidth(2.5 / k)
    ctx.strokePath()
    ctx.restoreGState()
}

/// Where a scene's highlight outline goes, in the scene's screen space.
struct Mark {
    var rect: CGRect
    var radius: CGFloat

    static func mix(_ a: Mark, _ b: Mark, _ p: CGFloat) -> Mark {
        Mark(rect: lerp(a.rect, b.rect, p), radius: lerp(a.radius, b.radius, p))
    }
}

/// Dims the card around `element` (image pixels) and returns the outline for it. `radius` is
/// the element's corner radius in image pixels (nil: a plain rounded box). The caller strokes
/// the outline, so it can travel between scenes.
func highlight(
    _ ctx: CGContext, element: CGRect, radius: CGFloat? = nil, imageSize: CGSize, cam: Cam, dim: CGFloat
) -> Mark {
    let card = cam.map(CGRect(origin: .zero, size: imageSize))
    let r = cam.map(element).insetBy(dx: -7, dy: -7)
    let corner = radius.map { $0 * cam.k + 7 } ?? 16
    if dim > 0 {
        ctx.saveGState()
        let cardR = windowRadius * cam.k
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: cardR, cornerHeight: cardR, transform: nil))
        ctx.clip()
        ctx.addRect(card.insetBy(dx: -10, dy: -10))
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil))
        ctx.setFillColor(color(0x000000, 0.22 * dim))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }
    return Mark(rect: r, radius: corner)
}

/// The outline with a glow.
func strokeMark(_ ctx: CGContext, _ m: Mark, alpha: CGFloat) {
    guard alpha > 0 else { return }
    let corner = min(m.radius, m.rect.width / 2, m.rect.height / 2)
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.setShadow(offset: .zero, blur: 26, color: accent.copy(alpha: 0.95)!)
    ctx.addPath(CGPath(roundedRect: m.rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
    ctx.setStrokeColor(accent)
    ctx.setLineWidth(4)
    ctx.strokePath()
    ctx.restoreGState()
}

/// Draws a stage layer with its top faded out, so cards never run under the text.
func stageLayer(_ ctx: CGContext, _ body: () -> Void) {
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    body()
    ctx.saveGState()
    ctx.setBlendMode(.destinationOut)
    ctx.clip(to: CGRect(x: -W, y: -100, width: 3 * W, height: stage.minY + 100))
    let g = CGGradient(
        colorsSpace: srgb, colors: [color(0, 1), color(0, 1), color(0, 0)] as CFArray,
        locations: [0, (stage.minY - 30 + 100) / (stage.minY + 100), 1])!
    ctx.drawLinearGradient(
        g, start: CGPoint(x: 0, y: -100), end: CGPoint(x: 0, y: stage.minY), options: [])
    ctx.restoreGState()
    ctx.endTransparencyLayer()
}

// MARK: - Background

func drawBackground(_ ctx: CGContext, t: CGFloat) {
    let base = CGGradient(
        colorsSpace: srgb, colors: [color(0x14113a), color(0x0a2836)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(base, start: .zero, end: CGPoint(x: W * 0.7, y: H * 1.2), options: [.drawsAfterEndLocation])

    func glow(_ c: CGColor, center: CGPoint, radius: CGFloat) {
        let g = CGGradient(
            colorsSpace: srgb, colors: [c, c.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
    let a = t * 0.21
    glow(
        color(0x5b4bff, 0.30),
        center: CGPoint(x: W * 0.24 + cos(a) * 170, y: H * 0.30 + sin(a * 1.3) * 100), radius: 900)
    glow(
        color(0x1fb8c4, 0.22),
        center: CGPoint(x: W * 0.78 + sin(a * 0.8) * 160, y: H * 0.72 + cos(a) * 90), radius: 820)
}

// MARK: - Scenes

func size(_ img: CGImage) -> CGSize { CGSize(width: img.width, height: img.height) }
func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
    CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}

// Element bounds in the captures (image pixels, top-left origin), measured from the pixels.
enum Pop {
    static let size = CGSize(width: 640, height: 766)
    static let status = rect(108, 67, 380, 97)
    static let toggle = rect(496, 36, 612, 90)
    static let tiles = rect(32, 120, 608, 310)
    static let segment = rect(304, 350, 563, 398)
    static let trackpadRow = rect(32, 411, 608, 485)
    static let loginRow = rect(32, 485, 608, 556)
    static let appIcon = CGPoint(x: 62, y: 62)
    // The segmented control's blue pill: on Classic, and where it lands on Natural.
    static let classicPill = rect(436, 350, 564, 398)
    static let naturalPill = rect(305, 350, 434, 398)
    // The main switch: its track, and the knob when on (right) and off (left).
    static let track = rect(500, 38, 608, 86)
    static let knobOn = rect(540, 42, 604, 83)
    static let knobOff = rect(504, 42, 568, 83)
}

enum Onboarding {
    static let size = CGSize(width: 880, height: 800)
    static let doneHeight: CGFloat = 722
    static let allow = rect(322, 643, 558, 697)
    static let check = rect(308, 137, 572, 401)
    static let text = rect(100, 440, 780, 697)
    static let checkAndText = rect(100, 137, 780, 560)
}

struct Assets {
    let classic = loadImage("popover-classic-dark.png")
    let natural = loadImage("popover-natural-dark.png")
    let paused = loadImage("popover-paused-dark.png")
    let light = loadImage("popover-classic-light.png")
    let ask = loadImage("onboarding-ask-dark.png")
    let done = loadImage("onboarding-done-dark.png")
    let icon = loadImage("icon.png")

    // One-pixel-wide slices, stretched to paint the switch track and the pill without their
    // knob or label: they go through the same colour management as the captures.
    let pillFill, trackOn, trackOff, knobOn, knobOff, doneFill: CGImage

    init() {
        pillFill = classic.cropping(to: rect(550, 350, 551, 398))!
        trackOn = classic.cropping(to: rect(520, 38, 521, 86))!
        trackOff = paused.cropping(to: rect(590, 38, 591, 86))!
        knobOn = classic.cropping(to: Pop.knobOn)!
        knobOff = paused.cropping(to: Pop.knobOff)!
        doneFill = done.cropping(to: rect(100, 600, 101, 601))!
    }
}

final class Promo {
    let a = Assets()
    let captions = [
        Caption("Trackpad natural. Wheel classic.", "macOS has one scrolling checkbox for both. Turvy splits them."),
        Caption("Pick the wheel's direction", "Natural or Classic, right in the menu bar"),
        Caption("Already matches? Turvy steps aside", "Its event tap turns off, and scroll events skip it"),
        Caption("The trackpad stays with macOS", "Turvy never changes the system setting"),
        Caption("Off is one switch away", "Paused, the wheel scrolls the system's way at once"),
        Caption("Opens when you log in", "Turned on for you after setup, off in one click"),
        Caption("One permission, asked once", "Accessibility access lets Turvy flip wheel events"),
        Caption("Light or dark, it follows macOS", "A native SwiftUI menu bar app"),
    ]
    let outroTitle = layout("Turvy", size: 84, weight: .bold, color: color(0xffffff), maxWidth: W - 2 * margin)
    let outroSub = layout(
        "Menu bar app for macOS 15 and later", size: 36, weight: .regular, color: color(0xffffff, 0.7),
        maxWidth: W - 2 * margin)

    // Accent times in music.wav. Each transition lands exactly on one; the last one is the outro.
    let starts: [CGFloat] = [0, 4, 8, 11, 14, 17, 20, 24, 27]
    let push: CGFloat = 0.55
    // The last scene leaves for the outro by zooming through the camera.
    let zoomThrough: ClosedRange<CGFloat> = 26.5...27.0
    // In-scene switches: the segmented control flips on the 6.0 accent, the main switch just
    // after the 14.0 cut. (start, end) of the moving part.
    let pillMove: (CGFloat, CGFloat) = (5.95, 6.17)
    let knobMove: (CGFloat, CGFloat) = (14.45, 14.65)

    init() {
        for c in captions { precondition(c.bottom < stage.minY - 30, "caption runs into the stage") }
    }

    /// The highlight's dim fades in while the card arrives.
    func dim(_ t: CGFloat, _ start: CGFloat) -> CGFloat { easeOut(progress(t, start - 0.3, start + 0.2)) }

    /// A popover scene: the camera pushes in on `focus` from `start` to `settle`, `body`
    /// paints the capture(s) in image pixels, and the outline sits on `element`.
    func popover(
        _ ctx: CGContext, _ t: CGFloat, start: CGFloat, settle: CGFloat, focus: CGRect, element: CGRect?,
        cap: CGFloat = 1.5, _ body: (Cam) -> Void
    ) -> Mark? {
        let cam = camera(t, from: .fit(Pop.size), moves: [(start, settle, .zoom(on: focus, cap: cap))])
        drawCard(ctx, cam: cam) { body(cam) }
        return element.map { highlight(ctx, element: $0, imageSize: Pop.size, cam: cam, dim: dim(t, start)) }
    }

    /// Classic to Natural: the blue pill slides onto Natural, then the tile and status text follow.
    func segmentSwitch(_ ctx: CGContext, _ t: CGFloat) {
        let p = progress(t, pillMove.0, pillMove.1)
        let q = easeInOut(progress(t, 6.0, 6.2))
        guard p > 0 else { return paint(ctx, a.classic) }
        guard p < 1 || q < 1 else { return paint(ctx, a.natural) }
        let control = Pop.segment.insetBy(dx: -4, dy: -4)
        paint(ctx, a.classic)
        // Everything but the control cross-fades.
        ctx.saveGState()
        ctx.addRect(CGRect(origin: .zero, size: Pop.size))
        ctx.addRect(control)
        ctx.clip(using: .evenOdd)
        paint(ctx, a.natural, alpha: q)
        ctx.restoreGState()
        // Both segments unselected: Natural from the classic capture, Classic from the natural one.
        paint(ctx, a.natural, part: rect(435, control.minY, control.maxX, control.maxY))
        // The pill, with the white labels of both captures showing through it.
        let pill = lerp(Pop.classicPill, Pop.naturalPill, easeOutBack(p, 1.2))
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.clip()
        drawImage(ctx, a.pillFill, in: pill)
        ctx.clip(to: rect(pill.minX, 356, pill.maxX, 392))
        paint(ctx, a.natural, part: rect(0, 0, 431, Pop.size.height))
        paint(ctx, a.classic, part: rect(439, 0, Pop.size.width, Pop.size.height))
        ctx.restoreGState()
    }

    /// On to Paused: the knob slides left, the track greys, the tiles dim and the status changes.
    func pauseSwitch(_ ctx: CGContext, _ t: CGFloat) {
        let p = progress(t, knobMove.0, knobMove.1)
        let q = easeInOut(progress(t, 14.5, 14.75))
        guard p > 0 else { return paint(ctx, a.classic) }
        guard p < 1 || q < 1 else { return paint(ctx, a.paused) }
        paint(ctx, a.classic)
        ctx.saveGState()
        ctx.addRect(CGRect(origin: .zero, size: Pop.size))
        ctx.addRect(Pop.track)
        ctx.clip(using: .evenOdd)
        paint(ctx, a.paused, alpha: q)
        ctx.restoreGState()

        let e = easeInOut(p)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: Pop.track, cornerWidth: 24, cornerHeight: 24, transform: nil))
        ctx.clip()
        drawImage(ctx, a.trackOn, in: Pop.track)
        ctx.setAlpha(e)
        drawImage(ctx, a.trackOff, in: Pop.track)
        ctx.restoreGState()
        let knob = lerp(Pop.knobOn, Pop.knobOff, easeOutBack(p, 1.2))
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: knob, cornerWidth: 20, cornerHeight: 20, transform: nil))
        ctx.clip()
        drawImage(ctx, a.knobOn, in: knob)
        ctx.setAlpha(e)
        drawImage(ctx, a.knobOff, in: knob)
        ctx.restoreGState()
    }

    /// Allow Access, then the window shrinks to "You're all set", revealed in a circle from the button.
    func onboarding(_ ctx: CGContext, _ t: CGFloat) -> Mark {
        let s = Onboarding.size
        // The whole window stays in view, traffic lights included, with a small push-in;
        // after it shrinks the camera re-centres on the shorter window.
        let center = CGPoint(x: stage.midX, y: stage.midY)
        let cam = camera(
            t, from: Cam(focus: CGPoint(x: s.width / 2, y: s.height / 2), at: center, k: 0.82),
            moves: [
                (20.0, 21.8, Cam(focus: CGPoint(x: s.width / 2, y: s.height / 2), at: center, k: 0.86)),
                (22.1, 23.6, Cam(focus: CGPoint(x: s.width / 2, y: Onboarding.doneHeight / 2), at: center, k: 0.9)),
            ])
        // A fast reveal with a narrow edge, so the two layouts never sit on top of each other.
        let wipe = easeOut(progress(t, 22.0, 22.3))
        let shrink = easeInOut(progress(t, 22.0, 22.3))
        let h = lerp(s.height, Onboarding.doneHeight, shrink)
        drawCard(ctx, cam: cam) {
            guard wipe < 1 || shrink < 1 else { return paint(ctx, a.done) }
            ctx.addPath(
                CGPath(roundedRect: CGRect(x: 0, y: 0, width: s.width, height: h), cornerWidth: windowRadius,
                       cornerHeight: windowRadius, transform: nil))
            ctx.clip()
            paint(ctx, a.ask)
            let o = CGPoint(x: Onboarding.allow.midX, y: Onboarding.allow.midY)
            circleReveal(
                ctx, o: o, r: lerp(0, hypot(o.x, o.y) + 40, wipe), rim: min(1, 6 * wipe) * min(1, 5 * (1 - wipe)),
                k: cam.k
            ) {
                drawImage(ctx, a.doneFill, in: CGRect(origin: .zero, size: s))
                paint(ctx, a.done)
            }
        }
        let m = easeInOut(progress(t, 22.0, 22.35))
        return highlight(
            ctx, element: lerp(Onboarding.allow, Onboarding.check, m),
            radius: lerp(Onboarding.allow.height / 2, Onboarding.check.height / 2, m), imageSize: s, cam: cam,
            dim: dim(t, 20))
    }

    /// The dark popover turns light in a soft circle spreading from the app icon.
    func themes(_ ctx: CGContext, _ t: CGFloat) {
        let cam = camera(t, from: .fit(Pop.size), moves: [(24.0, 26.4, .zoom(on: rect(32, 36, 608, 556), cap: 1.2))])
        let wipe = easeInOut(progress(t, 25.5, 26.15))
        drawCard(ctx, cam: cam) {
            guard wipe < 1 else { return paint(ctx, a.light) }
            paint(ctx, a.classic)
            let o = Pop.appIcon
            circleReveal(
                ctx, o: o, r: lerp(0, hypot(Pop.size.width - o.x, Pop.size.height - o.y) + 40, wipe),
                rim: min(1, 6 * wipe) * min(1, 5 * (1 - wipe)), k: cam.k
            ) { paint(ctx, a.light) }
        }
    }

    /// Draws scene `i`'s stage at time `t` and returns its highlight outline.
    func card(_ i: Int, _ ctx: CGContext, _ t: CGFloat) -> Mark? {
        switch i {
        case 0:
            return popover(ctx, t, start: 0, settle: 3.2, focus: Pop.tiles, element: Pop.tiles, cap: 1.45) { _ in
                paint(ctx, a.classic)
            }
        case 1:
            return popover(
                ctx, t, start: 4, settle: 5.7, focus: Pop.tiles.union(Pop.segment), element: Pop.segment
            ) { _ in segmentSwitch(ctx, t) }
        case 2:
            return popover(ctx, t, start: 8, settle: 10.2, focus: rect(32, 36, 612, 110), element: Pop.status) { _ in
                paint(ctx, a.natural)
            }
        case 3:
            return popover(
                ctx, t, start: 11, settle: 13.2, focus: Pop.trackpadRow.insetBy(dx: 0, dy: -40),
                element: Pop.trackpadRow, cap: 1.4
            ) { _ in paint(ctx, a.classic) }
        case 4:
            return popover(
                ctx, t, start: 14, settle: 16.2, focus: Pop.toggle.union(Pop.tiles), element: Pop.toggle
            ) { _ in pauseSwitch(ctx, t) }
        case 5:
            return popover(
                ctx, t, start: 17, settle: 19.2, focus: Pop.loginRow.insetBy(dx: 0, dy: -40), element: Pop.loginRow, cap: 1.3
            ) { _ in paint(ctx, a.classic) }
        case 6:
            return onboarding(ctx, t)
        default:
            themes(ctx, t)
            return nil
        }
    }

    /// Scene `i`'s stage on its own layer, shifted by `dx`, scaled by `k` around
    /// its center and darkened by `shade`. Returns the outline in screen space.
    func stageCard(
        _ i: Int, _ ctx: CGContext, _ t: CGFloat, dx: CGFloat = 0, k: CGFloat = 1, shade: CGFloat = 0, alpha: CGFloat = 1
    ) -> Mark? {
        guard alpha > 0 else { return nil }
        let c = CGPoint(x: stage.midX, y: stage.midY)
        let tf = CGAffineTransform(translationX: c.x + dx, y: c.y).scaledBy(x: k, y: k)
            .translatedBy(x: -c.x, y: -c.y)
        var mark: Mark?
        ctx.saveGState()
        ctx.setAlpha(alpha)
        stageLayer(ctx) {
            ctx.saveGState()
            ctx.concatenate(tf)
            mark = self.card(i, ctx, t)
            if shade > 0 {
                ctx.setBlendMode(.sourceAtop)
                ctx.setFillColor(color(0x05050f, shade))
                ctx.fill(CGRect(x: -W, y: -H, width: 3 * W, height: 3 * H))
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()
        return mark.map { Mark(rect: $0.rect.applying(tf), radius: $0.radius * k) }
    }

    /// The scene on screen at `t`, or the shuffle into the next one when its accent is near:
    /// the old card backs off, shrinks and darkens, the new one slides over it and settles
    /// on the accent, and the highlight outline travels from the old element to the new one.
    func drawStage(_ ctx: CGContext, _ t: CGFloat) {
        let i = starts.lastIndex { $0 <= t }!
        let last = starts.count - 2  // the last card scene; after it comes the outro
        guard i <= last else { return }
        let next = starts[i + 1]
        guard i < last, t >= next - push else {
            let mark = stageCard(i, ctx, t)
            let alpha = i == 0 ? easeOut(progress(t, 0.2, 0.6)) : 1
            if let mark { stageLayer(ctx) { strokeMark(ctx, mark, alpha: alpha) } }
            return
        }
        let p = progress(t, next - push, next)
        let e = easeInOutBack(p)
        let old = stageCard(
            i, ctx, t, dx: -0.3 * W * e, k: 1 - 0.1 * e, shade: 0.55 * clamp01(e),
            alpha: 1 - easeInOut(progress(p, 0.4, 0.88)))
        let new = stageCard(i + 1, ctx, t, dx: W * (1 - e), k: 1 + 0.06 * (1 - e))
        let m = easeInOut(progress(p, 0.1, 1))
        stageLayer(ctx) {
            switch (old, new) {
            case let (o?, n?): strokeMark(ctx, .mix(o, n, m), alpha: 1)
            case let (nil, n?): strokeMark(ctx, n, alpha: m)
            case let (o?, nil): strokeMark(ctx, o, alpha: 1 - easeOut(progress(p, 0, 0.5)))
            default: break
            }
        }
    }

    func drawBands(_ ctx: CGContext, _ t: CGFloat) {
        for (i, c) in captions.enumerated() {
            // The hook's caption is fully in place on frame 0.
            let enter = i == 0 ? -0.6 : starts[i] - 0.04
            let leave = i == captions.count - 1 ? 1e6 : starts[i + 1] - 0.5
            guard t >= enter, t < leave + 0.35 else { continue }
            c.draw(ctx, t: t, enter: enter, leave: leave)
        }
    }

    func outro(_ ctx: CGContext, _ t: CGFloat) {
        let fadeOut = 1 - easeInOut(progress(t, 29.4, 30.0))
        let iconSide: CGFloat = 240
        let blockH = iconSide + 48 + outroTitle.ascent + outroTitle.descent + 18 + outroSub.ascent + outroSub.descent
        let top = (H - blockH) / 2
        let iconCenter = CGPoint(x: W / 2, y: top + iconSide / 2)

        // A bloom that peaks on the 27 s accent and dies away as the logo settles.
        let bloom = t < 27 ? easeIn(progress(t, 26.75, 27.0)) : exp(-(t - 27) / 0.22)
        if bloom > 0.003 {
            ctx.saveGState()
            ctx.setBlendMode(.screen)
            let g = CGGradient(
                colorsSpace: srgb, colors: [color(0xd2fff8, 0.65 * bloom), color(0x6f7cff, 0.18 * bloom),
                                            color(0x6f7cff, 0)] as CFArray,
                locations: [0, 0.35, 1])!
            ctx.drawRadialGradient(
                g, startCenter: iconCenter, startRadius: 0, endCenter: iconCenter, endRadius: 1150, options: [])
            ctx.setFillColor(color(0xffffff, 0.05 * bloom))
            ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
            ctx.restoreGState()
        }

        ctx.saveGState()
        ctx.setAlpha(easeOut(progress(t, 26.8, 27.02)) * fadeOut)
        let k = lerp(0.55, 1, easeOutBack(progress(t, 26.8, 27.4), 1.4))
        ctx.translateBy(x: iconCenter.x, y: iconCenter.y)
        ctx.scaleBy(x: k, y: k)
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 50, color: color(0x000000, 0.5))
        drawImage(ctx, a.icon, in: CGRect(x: -iconSide / 2, y: -iconSide / 2, width: iconSide, height: iconSide))
        ctx.restoreGState()

        let titleBase = top + iconSide + 48 + outroTitle.ascent
        reveal(
            ctx, outroTitle, x: (W - outroTitle.width) / 2, baseline: titleBase, t: t, start: 27.12, byWord: true,
            alpha: fadeOut)
        reveal(
            ctx, outroSub, x: (W - outroSub.width) / 2,
            baseline: titleBase + outroTitle.descent + 18 + outroSub.ascent, t: t, start: 27.24, byWord: false,
            alpha: fadeOut)
    }

    func render(_ ctx: CGContext, t: CGFloat) {
        drawBackground(ctx, t: t)
        if t < zoomThrough.upperBound {
            let z = easeIn(progress(t, zoomThrough.lowerBound, zoomThrough.upperBound))
            ctx.saveGState()
            ctx.translateBy(x: W / 2, y: H / 2)
            ctx.scaleBy(x: 1 + 0.45 * z, y: 1 + 0.45 * z)
            ctx.translateBy(x: -W / 2, y: -H / 2)
            ctx.setAlpha(1 - clamp01(z * 1.25))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            drawStage(ctx, t)
            drawBands(ctx, t)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        if t >= 26.75 { outro(ctx, t) }
    }

    /// How many sub-frame renders to average at `t` for motion blur: about one per
    /// 4 px the incoming card travels while the shutter is open, so the blur has no steps.
    func blurSamples(_ t: CGFloat) -> Int {
        let h = shutter / 2 / CGFloat(fps)
        if let next = starts[1..<(starts.count - 1)].first(where: { t > $0 - push - h && t < $0 + h }) {
            let x = { (t: CGFloat) in W * easeInOutBack(progress(t, next - self.push, next)) }
            let n = Int(abs(x(t + h) - x(t - h)) / 4)
            return n < 2 ? 1 : min(maxSamples, n)
        }
        for (a, b) in [pillMove, knobMove] where t > a - h && t < b + h { return 8 }
        return t > zoomThrough.lowerBound - h && t < 27.45 ? 16 : 1
    }
}

// MARK: - Encoding

/// music.wav as 16-bit interleaved stereo, exactly as long as the video. Silence when it is missing.
func loadMusic() throws -> [Int16] {
    let count = frameTotal / Int(fps) * sampleRate * 2
    let url = buildDir.appendingPathComponent("music.wav")
    guard FileManager.default.fileExists(atPath: url.path) else {
        print("warning: \(url.path) is missing; the audio track is silent")
        return [Int16](repeating: 0, count: count)
    }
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

let maxSamples = 48
let scratch = (0..<maxSamples).map { _ in bitmap(nil, bytesPerRow: Int(W) * 4) }

/// Renders frame time `t`. Where things move fast it averages sub-frame renders over
/// a half-frame shutter, so moving content gets directional blur and still content stays sharp.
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
    let url = promoDir.appendingPathComponent("turvy-promo.mp4")
    try renderVideo(to: url, videoBitrate: 6_000_000, audioBitrate: 192_000)
    info(url)
default:
    print("usage: Promo [--github | --grab <mp4> <t1,t2,...> <outdir> | --info <mp4>]")
    exit(2)
}
