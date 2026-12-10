// Cat Pets — cartoon cats that live on your Mac desktop.
//
// Everyone makes their own cats in the "My Cats" window (menu bar 🐈 → My Cats…):
// name, personality, the things they say, coat pattern, colours, size and build.
// Each cat is saved as a folder in ~/Library/Application Support/Cat Pets/Cats/:
//   <cat>/character.json   ← the character (written by the My Cats window)
//   <cat>/*.jpg            ← photos of the real cat (to copy colours from)
//
// character.json fields (all optional):
//   name, personality ("sweet" | "lazy" | "playful" | "curious" | "grumpy" | "cuddly" | "chatty")
//   sayings   ["things", "this cat says"]
//   fur, dark, ginger, light, eyes, nose, tail, frontLegs   colours as "#rrggbb"
//   pattern   "solid" | "tabby" | "torbie" | "calico" | "tuxedo"
//   fluffy, blaze, chest, paws, old   true/false     face "split"
//   fat (build, 1 = normal), size (1 = normal)
//
// Developer helpers:
//   CatPets --preview out.png      every cat in every pose
//   CatPets --icon AppIcon.iconset the app icon

import Cocoa
import SwiftUI
import ServiceManagement
import ImageIO
import UniformTypeIdentifiers
import Vision

// MARK: - Settings

let baseCatW: CGFloat = 150, baseCatH: CGFloat = 150   // room for cats up to size 1.2
let sizes: [(String, CGFloat)] = [("Tiny", 0.45), ("Small", 0.6), ("Medium", 0.8), ("Large", 1.0)]
var S: CGFloat = {
    let v = UserDefaults.standard.double(forKey: "catSize")
    return v > 0 ? CGFloat(v) : 0.6
}()
var winW: CGFloat { max(150, baseCatW * S + 30) }   // extra width so speech bubbles fit
var winH: CGFloat { baseCatH * S + 34 }
let gravity: CGFloat = -1800

// The simulator (--simulate) fakes the clock and the mouse so behaviour can be measured without a screen.
var fakeClock: TimeInterval?, fakeMouse: NSPoint?
func uptime() -> TimeInterval { fakeClock ?? ProcessInfo.processInfo.systemUptime }
func mousePoint() -> NSPoint { fakeMouse ?? NSEvent.mouseLocation }
func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
enum Pose { case walk, sit, sleep, air, held }

// MARK: - Where cats live

let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Cat Pets", isDirectory: true)
let catsDir = supportDir.appendingPathComponent("Cats", isDirectory: true)

/// Creates the cats folder, and once copies cats made with the first version
/// (which kept them in a "cats" folder next to the app).
func prepareCatsDir() {
    let fm = FileManager.default
    try? fm.createDirectory(at: catsDir, withIntermediateDirectories: true)
    guard !UserDefaults.standard.bool(forKey: "migratedLegacyCats") else { return }
    UserDefaults.standard.set(true, forKey: "migratedLegacyCats")
    let legacy = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("cats")
    for f in (try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil)) ?? []
    where fm.fileExists(atPath: f.appendingPathComponent("character.json").path) {
        let dest = catsDir.appendingPathComponent(f.lastPathComponent.trimmingCharacters(in: .whitespaces))
        if !fm.fileExists(atPath: dest.path) { try? fm.copyItem(at: f, to: dest) }
    }
}

// MARK: - Personality ("attitude")

struct Personality: Identifiable {
    let id, title, blurb: String
    var speed: CGFloat = 1        // walking speed
    var sit = 0.45, nap = 0.25    // chance to sit / nap when deciding what to do next
    var cursor = 0.3              // chance to walk toward your mouse pointer
    var avoid = false             // …or away from it
    var hop = 0.0                 // little jumps per second while walking
    var stay = 4.0...9.0          // seconds it sits once it reaches your pointer
    var chat = 900                // talks about once every `chat` frames (30 fps) while sitting
    let lines, poke: [String]
    let pickUp, drop, treat, gotTreat: String
}

let personalities: [Personality] = [
    Personality(id: "sweet", title: "Sweet", blurb: "Friendly and easy-going. Says hi, loves treats.",
                lines: ["meow!", "mrrp?", "mew", "purrr…", "nya~", "*slow blink*"],
                poke: ["meow!", "mrrp?", "purrr…"], pickUp: "mrrp?!", drop: "hmph.", treat: "treat?!", gotTreat: "♥"),
    Personality(id: "lazy", title: "Lazy", blurb: "Naps whenever possible and takes the scenic route.",
                speed: 0.7, sit: 0.35, nap: 0.5, cursor: 0.1, chat: 1500,
                lines: ["zzz…", "five more minutes", "*yawns*", "so comfy", "*stretches*"],
                poke: ["mrrf…", "*yawn*", "…what"], pickUp: "nooo, my nap", drop: "*flops*", treat: "…treat?", gotTreat: "worth it"),
    Personality(id: "playful", title: "Playful", blurb: "Zoomies! Fast, bouncy and always up for a game.",
                speed: 1.4, sit: 0.3, nap: 0.1, cursor: 0.45, hop: 0.35, chat: 700,
                lines: ["play with me!", "zoomies!!", "pounce!", "catch me!", "wheee"],
                poke: ["!!!", "again!", "boing!", "hehe"], pickUp: "wheee!", drop: "again again!", treat: "TREAT!!", gotTreat: "nom nom!"),
    Personality(id: "curious", title: "Curious", blurb: "Follows your mouse pointer to see what you're up to.",
                speed: 1.1, sit: 0.4, nap: 0.15, cursor: 0.7, stay: 1.5...4, chat: 800,
                lines: ["what's that?", "hmm?", "*sniff sniff*", "ooh", "what are you doing?"],
                poke: ["huh?!", "what was that?", "?!"], pickUp: "where are we going?", drop: "interesting…", treat: "what's that smell?", gotTreat: "ooh!"),
    Personality(id: "grumpy", title: "Grumpy", blurb: "Judges you silently. Walks away from your pointer.",
                speed: 0.9, sit: 0.55, nap: 0.25, cursor: 0.4, avoid: true, chat: 1400,
                lines: ["hmph.", "no.", "*judging you*", "go away", "whatever"],
                poke: ["HISS!", "don't.", "excuse me?!", "ugh"], pickUp: "put me DOWN", drop: "hmph.", treat: "…fine.", gotTreat: "acceptable."),
    Personality(id: "cuddly", title: "Cuddly", blurb: "Always comes to you for pets and purrs.",
                nap: 0.2, cursor: 0.75, stay: 10...20,
                lines: ["♥", "pet me", "purrr…", "love you", "*headbutt*"],
                poke: ["purrr ♥", "♥♥", "mrrrow ♥"], pickUp: "hug! ♥", drop: "more pets?", treat: "for me? ♥", gotTreat: "♥♥♥"),
    Personality(id: "chatty", title: "Chatty", blurb: "Has opinions about everything, and shares them.",
                speed: 1.1, nap: 0.15, cursor: 0.35, chat: 160,
                lines: ["MEOW", "feed me", "hello??", "mrrp mrrp", "meow meow meow", "did you know… meow"],
                poke: ["MEOW!", "what?? what??", "mrrow!"], pickUp: "MEOW?!", drop: "rude!!", treat: "FOOD?!", gotTreat: "more!!"),
]
func personality(_ id: String?) -> Personality { personalities.first { $0.id == id } ?? personalities[0] }

// MARK: - Character

struct CharacterFile: Codable, Equatable {
    var name, fur, dark, ginger, light, eyes, nose, outline, pattern: String?
    var fluffy, blaze, chest: Bool?
    var face, tail, frontLegs: String?
    var paws, old: Bool?
    var fat, size: Double?
    var personality: String?
    var sayings: [String]?
}

let defaultHex = ["fur": "#e89a4c", "dark": "#8a4a1c", "ginger": "#e08a3c",
                  "light": "#f4e6d4", "eyes": "#9cc94a", "nose": "#f29aa6"]

func hex(_ s: String?, _ fallback: String) -> NSColor {
    var v = (s ?? fallback).trimmingCharacters(in: .whitespaces)
    if v.hasPrefix("#") { v.removeFirst() }
    guard v.count == 6, let n = UInt32(v, radix: 16) else { return s == nil ? .gray : hex(nil, fallback) }
    return NSColor(srgbRed: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255,
                   blue: CGFloat(n & 255) / 255, alpha: 1)
}
func toHex(_ c: NSColor) -> String {
    let s = c.usingColorSpace(.sRGB) ?? c
    func b(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
    return String(format: "#%02x%02x%02x", b(s.redComponent), b(s.greenComponent), b(s.blueComponent))
}

struct Toon {
    var name: String
    var fur, dark, ginger, light, eyes, nose, line: NSColor
    var pattern: String
    var fluffy, blaze, chest: Bool
    var splitFace, paws, old: Bool
    var tail: NSColor
    var frontTop: NSColor?
    var fat, size: CGFloat
    var mood: Personality
    var sayings: [String]

    init(_ c: CharacterFile, defaultName: String) {
        name = (c.name?.isEmpty == false ? c.name : nil) ?? defaultName
        fur = hex(c.fur, defaultHex["fur"]!); dark = hex(c.dark, defaultHex["dark"]!)
        ginger = hex(c.ginger, defaultHex["ginger"]!); light = hex(c.light, defaultHex["light"]!)
        eyes = hex(c.eyes, defaultHex["eyes"]!); nose = hex(c.nose, defaultHex["nose"]!)
        line = hex(c.outline, "#2a1d17")
        pattern = (c.pattern ?? "solid").lowercased()
        fluffy = c.fluffy ?? false; blaze = c.blaze ?? false; chest = c.chest ?? false
        splitFace = c.face?.lowercased() == "split"; paws = c.paws ?? (pattern == "tuxedo")
        tail = c.tail == nil ? fur : hex(c.tail, "#888888")
        frontTop = c.frontLegs == nil ? nil : hex(c.frontLegs, "#888888")
        fat = CGFloat(c.fat ?? 1); size = CGFloat(c.size ?? 1); old = c.old ?? false
        mood = personality(c.personality)
        sayings = (c.sayings ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Something to say: mostly the owner's own sayings if there are any.
    func saying() -> String {
        if !sayings.isEmpty && Double.random(in: 0..<1) < 0.65 { return sayings.randomElement()! }
        return mood.lines.randomElement()!
    }
}

func niceName(_ s: String) -> String {
    let n = s.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        .trimmingCharacters(in: .whitespaces)
    return n.prefix(1).uppercased() + n.dropFirst()
}

struct CatEntry { let id: String?; let toon: Toon }   // id = folder name (nil for the sample cats)

func readCharacter(_ folder: URL) -> CharacterFile? {
    guard let data = try? Data(contentsOf: folder.appendingPathComponent("character.json")) else { return nil }
    return try? JSONDecoder().decode(CharacterFile.self, from: data)
}

/// Every folder in the cats folder that has a character.json becomes a cat.
func loadCats(from dir: URL) -> [CatEntry] {
    let folders = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
        .sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
    return folders.compactMap { f in
        guard let c = readCharacter(f) else { return nil }
        return CatEntry(id: f.lastPathComponent, toon: Toon(c, defaultName: niceName(f.lastPathComponent)))
    }
}

/// Shown until you make your own cats.
let sampleCats: [Toon] = [
    Toon(CharacterFile(name: "Mochi", pattern: "tabby", personality: "playful"), defaultName: ""),
    Toon(CharacterFile(name: "Oreo", fur: "#26221f", dark: "#111111", light: "#ffffff", eyes: "#e8c840",
                       pattern: "tuxedo", chest: true, personality: "grumpy"), defaultName: ""),
]

// MARK: - View (handles clicks & drags)

/// All cats live in one still, see-through window over the whole screen, each cat a layer inside it.
/// Moving a layer is nearly free; moving a window 30 times a second keeps WindowServer and
/// WindowManager busy. Clicks pass through the window except while the pointer is over a cat.
var stageFrame = NSRect.zero, stageScale: CGFloat = 2

final class StageView: NSView {
    var pets: () -> [Pet] = { [] }
    private var grabbed: Pet?, down = NSPoint.zero, offset = NSPoint.zero, dragging = false
    var busy: Bool {
        // never keep blocking clicks if a mouse-up went missing
        if grabbed != nil && NSEvent.pressedMouseButtons == 0 { grabbed?.drop(); grabbed = nil; dragging = false }
        return grabbed != nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
        let m = NSEvent.mouseLocation
        grabbed = pets().last { $0.hitRect.contains(m) }
        guard let p = grabbed else { return }
        down = m; offset = P(m.x - p.x, m.y - p.y); dragging = false
    }
    override func mouseDragged(with e: NSEvent) {
        guard let p = grabbed else { return }
        let m = NSEvent.mouseLocation
        if !dragging && hypot(m.x - down.x, m.y - down.y) > 4 { dragging = true; p.pickUp() }
        if dragging { p.hold(at: P(m.x - offset.x, m.y - offset.y)) }
    }
    override func mouseUp(with e: NSEvent) {
        guard let p = grabbed else { return }
        dragging ? p.drop() : p.poke()
        grabbed = nil; dragging = false
    }
}

/// A layer that never animates on its own (we move it every frame ourselves).
func stillLayer() -> CALayer {
    let l = CALayer()
    l.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "hidden": NSNull(), "frame": NSNull()]
    l.contentsScale = stageScale
    return l
}

// MARK: - A cat

final class Pet {
    var toon: Toon { didSet { frames.removeAll(); shown = "" } }
    let id: String?
    var name: String { toon.name }
    var mood: Personality { toon.mood }
    let layer: CALayer?        // nil for cats drawn only in previews
    let bubbleLayer: CALayer?
    var frames: [String: CGImage] = [:]   // walking frames, each drawn once
    var shown = "", shownBubble: String?
    var x: CGFloat, y: CGFloat, vx: CGFloat = 0, vy: CGFloat = 0
    var dir: CGFloat = Bool.random() ? 1 : -1
    var state: Pose = .air
    var until: TimeInterval = 0
    let baseSpeed = CGFloat.random(in: 40...65)
    var speed: CGFloat { baseSpeed * mood.speed * (toon.old ? 0.75 : 1) }
    var boost: CGFloat = 1
    var targetX: CGFloat?
    var hopping = false
    var seeking = false, seekOffset: CGFloat = 0   // walking over to your pointer
    var grumpUntil: TimeInterval = 0
    var phase: CGFloat = 0
    var t = CGFloat.random(in: 0...10)
    var bubble: String?, bubbleUntil: TimeInterval = 0
    var introduced = false
    var nextIdleDraw: TimeInterval = 0

    init(toon: Toon, id: String? = nil, x: CGFloat, y: CGFloat, desktop: Bool = true) {
        self.toon = toon; self.id = id; self.x = x; self.y = y
        guard desktop else { layer = nil; bubbleLayer = nil; return }
        layer = stillLayer(); bubbleLayer = stillLayer()
        bubbleLayer!.isHidden = true
    }

    /// Where the cat itself is on screen (for clicks).
    var hitRect: NSRect {
        let w = 120 * S * toon.size
        return NSRect(x: x + winW / 2 - w / 2, y: y, width: w, height: catHeight * S)
    }

    // MARK: behaviour

    var spoke = 0
    func say(_ s: String, for secs: TimeInterval = 2.2) { spoke += 1; bubble = s; bubbleUntil = uptime() + secs }

    func settle(_ s: Pose, _ secs: ClosedRange<Double>) { state = s; until = uptime() + .random(in: secs) }

    func startWalk() {
        state = .walk; boost = 1
        until = uptime() + .random(in: 3...9)
        if Double.random(in: 0..<1) < mood.cursor {
            if mood.avoid {                                       // grumpy: away from your pointer
                dir = mousePoint().x - winW / 2 > x ? -1 : 1
            } else {                                              // go and sit by your pointer (and follow it)
                seeking = true; seekOffset = .random(in: -45...45)
                targetX = mousePoint().x - winW / 2 + seekOffset
                until = uptime() + 25
            }
        } else if Double.random(in: 0..<1) < 0.4 {
            dir = -dir
        }
    }

    func decide() {
        let r = Double.random(in: 0..<1)
        let nap = mood.nap + (toon.old ? 0.1 : 0)                // older cats nap more
        if r < mood.sit { settle(.sit, 3...8) }
        else if r < mood.sit + nap { settle(.sleep, 10...25) }
        else { startWalk() }
    }

    func poke() {
        NSSound(named: "Purr")?.play()
        say(state == .sleep ? "!?" : mood.poke.randomElement()!)
        state = .air; hopping = false; vy = 420; vx = dir * 60
    }

    func pickUp() { state = .held; targetX = nil; seeking = false; hopping = false; say(mood.pickUp, for: 60) }
    func hold(at p: NSPoint) { x = p.x; y = p.y }
    func drop() { state = .air; vx = 0; vy = 0; say(mood.drop) }

    func treat(at mouseX: CGFloat) {
        guard state != .held else { return }
        targetX = mouseX - winW / 2 + .random(in: -50...50)
        seeking = false; boost = 2.3
        say(mood.treat)
        if state != .air { state = .walk }
    }

    func update(dt: CGFloat, area: NSRect, now: TimeInterval) {
        t += dt
        let floor = area.minY - 2
        let minX = area.minX - 20, maxX = area.maxX - winW + 20

        // grumpy cats get up and stomp off when your pointer comes close
        if mood.avoid && (state == .sit || state == .walk) && targetX == nil && now > grumpUntil {
            let m = mousePoint(), dx = m.x - (x + winW / 2)
            if abs(dx) < 150 && m.y - y < 260 {
                grumpUntil = now + 5
                state = .walk; boost = 1.6; dir = dx > 0 ? -1 : 1; until = now + .random(in: 2...4)
                if Double.random(in: 0..<1) < 0.6 { say(toon.saying()) }
            }
        }

        switch state {
        case .walk:
            if seeking {
                if now > until { seeking = false; targetX = nil }            // gave up
                else { targetX = mousePoint().x - winW / 2 + seekOffset }    // follow the pointer
            }
            if let tx = targetX {
                dir = tx > x ? 1 : -1
                if abs(tx - x) < 6 {
                    targetX = nil; boost = 1
                    if seeking {                                              // made it to you
                        seeking = false; settle(.sit, mood.stay)
                        if Double.random(in: 0..<1) < 0.3 { say(toon.saying()) }
                    } else { settle(.sit, 3...6); say(mood.gotTreat) }
                    break
                }
            }
            x += dir * speed * boost * dt
            phase += dt * speed * boost / 9
            if x < minX { x = minX; dir = 1; targetX = nil; seeking = false }
            if x > maxX { x = maxX; dir = -1; targetX = nil; seeking = false }
            if mood.hop > 0 && (targetX == nil || seeking) && Double.random(in: 0..<1) < mood.hop * Double(dt) {
                state = .air; hopping = true; vy = 330; vx = dir * speed * 1.6
            } else if targetX == nil && now > until { decide() }
            if state == .walk && Double.random(in: 0..<1) < Double(dt) * 30 / Double(mood.chat * 3) { say(toon.saying()) }
        case .sit, .sleep:
            if now > until { startWalk() }
            if state == .sit && Double.random(in: 0..<1) < Double(dt) * 30 / Double(mood.chat) { say(toon.saying()) }
        case .air:
            vy += gravity * dt
            x = min(max(x + vx * dt, minX), maxX)
            y += vy * dt
            if y <= floor && vy <= 0 {
                y = floor; vx = 0; vy = 0
                if targetX != nil || hopping { state = .walk; hopping = false } else { settle(.sit, 1...2.5) }
                if !introduced { introduced = true; say("I'm \(name)!", for: 3) }
            }
        case .held:
            break
        }
        if state != .air && state != .held { y = floor }

        present(now: now)
    }

    /// Puts the current picture of the cat on screen. Walking frames are drawn once and reused;
    /// resting cats are redrawn ~8 times a second, and only jumping or held cats every frame.
    func present(now: TimeInterval) {
        guard let layer, let bubbleLayer else { return }
        layer.frame = NSRect(x: (x - stageFrame.minX).rounded(), y: (y - stageFrame.minY).rounded(), width: winW, height: winH)

        let blink = t.truncatingRemainder(dividingBy: 4.3) < 0.13
        if state == .walk && !blink {
            let steps = 16, step = Int((phase / (2 * .pi) * CGFloat(steps)).rounded()) % steps
            let key = "\(dir > 0 ? "r" : "l")\(step)"
            if key != shown {
                if frames[key] == nil {
                    let saved = phase
                    phase = CGFloat(step) / CGFloat(steps) * 2 * .pi
                    frames[key] = render()
                    phase = saved
                }
                layer.contents = frames[key]; shown = key
            }
        } else if state == .air || state == .held || state == .walk || now >= nextIdleDraw || shown != "" {
            layer.contents = render(); shown = ""
            nextIdleDraw = now + 0.12
        }

        // speech bubble: its own little layer, drawn only when the words change
        let text = now < bubbleUntil ? bubble : nil
        if text != shownBubble {
            shownBubble = text
            bubbleLayer.isHidden = text == nil
            if let text { bubbleLayer.contents = bubbleImage(text); bubbleLayer.bounds.size = bubbleSize(text) }
        }
        if let text {
            let sz = bubbleSize(text)
            bubbleLayer.frame = NSRect(x: (layer.frame.midX - sz.width / 2).rounded(),
                                       y: (layer.frame.minY + min(catHeight * S + 4, winH - sz.height - 2)).rounded(),
                                       width: sz.width, height: sz.height)
        }
    }

    func render() -> CGImage? {
        let k = stageScale
        guard let ctx = CGContext(data: nil, width: Int(winW * k), height: Int(winH * k), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: k, y: k)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(in: NSRect(x: 0, y: 0, width: winW, height: winH), bubbles: false)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    static let bubbleFont: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.black]
    func bubbleSize(_ s: String) -> NSSize {
        let t = (s as NSString).size(withAttributes: Pet.bubbleFont)
        return NSSize(width: ceil(t.width) + 16, height: ceil(t.height) + 8)
    }
    func bubbleImage(_ s: String) -> CGImage? {
        let sz = bubbleSize(s), k = stageScale
        guard let ctx = CGContext(data: nil, width: Int(sz.width * k), height: Int(sz.height * k), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: k, y: k)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let r = NSRect(x: 1, y: 1, width: sz.width - 2, height: sz.height - 2)
        let path = NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9)
        NSColor.white.setFill(); path.fill()
        NSColor(white: 0, alpha: 0.25).setStroke(); path.lineWidth = 1; path.stroke()
        (s as NSString).draw(at: P(r.minX + 7, r.minY + 3), withAttributes: Pet.bubbleFont)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: drawing

    var catHeight: CGFloat {
        let h: CGFloat
        switch state { case .sit: h = 124; case .sleep: h = 66; default: h = 104 }
        return h * toon.size
    }

    func draw(in b: NSRect, bubbles: Bool = true) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let catH = catHeight

        ctx.saveGState()
        ctx.translateBy(x: b.midX, y: 0)
        ctx.scaleBy(x: S, y: S)
        if state != .air && state != .held {
            NSColor(white: 0, alpha: 0.15).setFill()
            NSBezierPath(ovalIn: NSRect(x: -50, y: 0, width: 100, height: 9)).fill()
        }
        drawToon(ctx)
        if state == .sleep {
            for i in 0..<3 {
                let p = (t * 0.5 + CGFloat(i) / 3).truncatingRemainder(dividingBy: 1)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12 + p * 10, weight: .bold),
                    .foregroundColor: NSColor(calibratedRed: 0.35, green: 0.45, blue: 0.85, alpha: 1 - p)]
                ("z" as NSString).draw(at: P(dir * (52 + p * 16) - 6, catH * 0.8 + p * 34), withAttributes: attrs)
            }
        }
        ctx.restoreGState()

        // speech bubble stays readable at any cat size
        if bubbles, let s = bubble, uptime() < bubbleUntil {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.black]
            let size = (s as NSString).size(withAttributes: attrs)
            let r = NSRect(x: b.midX - size.width / 2 - 7, y: min(catH * S + 4, b.height - size.height - 8),
                           width: size.width + 14, height: size.height + 6)
            let path = NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9)
            NSColor.white.setFill(); path.fill()
            NSColor(white: 0, alpha: 0.25).setStroke(); path.lineWidth = 1; path.stroke()
            (s as NSString).draw(at: P(r.minX + 7, r.minY + 3), withAttributes: attrs)
        }
    }

    // MARK: cartoon cat

    func drawToon(_ ctx: CGContext) {
        let c = toon
        let walking = state == .walk
        let shade = c.fur.blended(withFraction: 0.28, of: .black) ?? c.fur
        let pink = NSColor(srgbRed: 1, green: 0.7, blue: 0.74, alpha: 1)

        // body shapes get wider/deeper with "fat"; the head stays the same
        func chubby(_ r: NSRect) -> NSRect {
            let dw = r.width * (c.fat - 1) * 0.6, dh = r.height * (c.fat - 1)
            return NSRect(x: r.minX - dw / 2, y: max(0, r.minY - dh * 0.5), width: r.width + dw, height: r.height + dh)
        }
        func bodyShape(_ r: NSRect) -> NSBezierPath {
            let b = chubby(r), rad = min(b.width, b.height) / 2
            return NSBezierPath(roundedRect: b, xRadius: rad, yRadius: rad)
        }
        // fill, then markings clipped inside, then the outline on top
        func part(_ p: NSBezierPath, _ fill: NSColor, marks: ((NSRect) -> Void)? = nil, width: CGFloat = 2.4) {
            fill.setFill(); p.fill()
            if let marks = marks {
                NSGraphicsContext.saveGraphicsState(); p.addClip(); marks(p.bounds); NSGraphicsContext.restoreGraphicsState()
            }
            c.line.setStroke(); p.lineWidth = width; p.lineJoinStyle = .round; p.stroke()
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: x, y: y, width: w, height: h))
        }
        func poly(_ pts: [NSPoint]) -> NSBezierPath {
            let p = NSBezierPath(); p.move(to: pts[0]); pts.dropFirst().forEach { p.line(to: $0) }; p.close(); return p
        }
        // coat markings for a body-sized area
        func bodyMarks(_ r: NSRect) {
            func spot(_ fx: CGFloat, _ fy: CGFloat, _ fw: CGFloat, _ fh: CGFloat, _ col: NSColor) {
                col.setFill()
                oval(r.minX + fx * r.width, r.minY + fy * r.height, fw * r.width, fh * r.height).fill()
            }
            switch c.pattern {
            case "torbie":   // tortoiseshell-tabby: tabby stripes with ginger patches
                spot(0.2, 0.6, 0.2, 0.45, c.ginger); spot(0.62, 0.5, 0.18, 0.4, c.ginger)
                spot(0.4, -0.1, 0.18, 0.3, c.ginger)
                spot(-0.08, 0.5, 0.2, 0.5, c.dark); spot(0.8, 0.0, 0.22, 0.35, c.dark)
                c.dark.setStroke()
                for k in 0..<5 {
                    let x = r.minX + r.width * (0.16 + 0.16 * CGFloat(k))
                    let s = NSBezierPath(); s.lineWidth = 5; s.lineCapStyle = .round
                    s.move(to: P(x, r.maxY + 2)); s.curve(to: P(x - 4, r.maxY - r.height * 0.5),
                        controlPoint1: P(x + 3, r.maxY - r.height * 0.2), controlPoint2: P(x - 3, r.maxY - r.height * 0.3))
                    s.stroke()
                }
            case "calico":   // big ginger & black patches on the back, white underneath
                spot(-0.08, 0.3, 0.45, 0.8, c.ginger); spot(0.3, 0.42, 0.4, 0.75, c.dark)
                spot(0.6, 0.55, 0.25, 0.5, c.ginger); spot(0.8, 0.6, 0.25, 0.45, c.dark)
            case "tabby":
                c.dark.setStroke()
                for k in 0..<5 {
                    let x = r.minX + r.width * (0.18 + 0.15 * CGFloat(k))
                    let s = NSBezierPath(); s.lineWidth = 5; s.lineCapStyle = .round
                    s.move(to: P(x, r.maxY + 2)); s.line(to: P(x - 5, r.maxY - r.height * 0.42)); s.stroke()
                }
            case "tuxedo":
                c.light.setFill(); oval(r.midX - r.width * 0.15, r.minY - r.height * 0.3, r.width * 0.6, r.height * 0.6).fill()
            default: break
            }
        }
        func tail(_ p: NSBezierPath) {
            let ringed = c.pattern == "torbie" || c.pattern == "tabby" || c.pattern == "calico"
            func rings(_ w: CGFloat) {
                guard ringed else { return }
                let r = p.copy() as! NSBezierPath
                r.lineWidth = w; r.lineCapStyle = .butt
                if c.pattern == "calico" { r.setLineDash([12, 16], count: 2, phase: 6) }   // ginger bands
                else { r.setLineDash([5, 8], count: 2, phase: 0) }
                (c.pattern == "calico" ? c.ginger : c.dark).setStroke(); r.stroke()
            }
            let w: CGFloat = c.fluffy ? 20 : 10          // long hair: a big bushy tail
            p.lineCapStyle = .round
            c.line.setStroke(); p.lineWidth = w + 4.8; p.stroke()
            c.tail.setStroke(); p.lineWidth = w; p.stroke()
            rings(w)
        }
        /// A pointed tuft of long fur (drawn behind a body part so only the points show).
        func tuft(_ pts: [NSPoint], _ col: NSColor) {
            guard c.fluffy else { return }
            part(poly(pts), col, width: 2)
        }
        func leg(_ x: CGFloat, _ lift: CGFloat, _ h: CGFloat, _ col: NSColor, top: NSColor? = nil) {
            let r = NSRect(x: x - 6.5, y: lift, width: 13, height: h)
            part(NSBezierPath(roundedRect: r, xRadius: 6.5, yRadius: 6.5), col, marks: top == nil ? nil : { b in
                top!.setFill(); NSRect(x: b.minX, y: b.minY + b.height * 0.4, width: b.width, height: b.height).fill()
            })
            if c.paws {
                c.light.setFill(); NSBezierPath(roundedRect: NSRect(x: r.minX + 1.5, y: r.minY + 1.5, width: 10, height: 8), xRadius: 4, yRadius: 4).fill()
            }
        }
        func head(_ hc: NSPoint, eyesClosed: Bool) {
            let x = hc.x, y = hc.y
            // ears
            let ears = [[P(x - 25, y + 8), P(x - 21, y + 37), P(x - 4, y + 23)],
                        [P(x + 7, y + 24), P(x + 24, y + 38), P(x + 28, y + 10)]]
            let earCols = c.splitFace ? [c.ginger, c.dark] : [c.fur, c.fur]
            for (n, e) in ears.enumerated() {
                part(poly(e), earCols[n])
                let cx = (e[0].x + e[1].x + e[2].x) / 3, cy = (e[0].y + e[1].y + e[2].y) / 3
                pink.setFill(); poly(e.map { P(cx + ($0.x - cx) * 0.5, cy + ($0.y - cy) * 0.5) }).fill()
                if c.fluffy {   // wisps of fur inside the ear
                    let wisp = NSBezierPath(); wisp.lineWidth = 1.5; wisp.lineCapStyle = .round
                    for f: CGFloat in [0.3, 0.5, 0.7] {
                        let bx = e[0].x + (e[2].x - e[0].x) * f, by = e[0].y + (e[2].y - e[0].y) * f
                        wisp.move(to: P(bx + (e[1].x - bx) * 0.12, by + (e[1].y - by) * 0.12))
                        wisp.line(to: P(bx + (e[1].x - bx) * 0.62, by + (e[1].y - by) * 0.62))
                    }
                    c.light.setStroke(); wisp.stroke()
                }
            }
            // long hair: pointed tufts sticking out sideways from the cheeks
            tuft([P(x - 21, y + 4), P(x - 39, y - 2), P(x - 30, y - 8), P(x - 36, y - 17), P(x - 15, y - 21)],
                 c.splitFace ? c.ginger : c.fur)
            tuft([P(x + 21, y + 4), P(x + 39, y - 2), P(x + 30, y - 8), P(x + 36, y - 17), P(x + 15, y - 21)],
                 c.splitFace ? c.light : c.fur)
            // face
            let face = oval(x - 29, y - 24, 58, 50)
            part(face, c.fur, marks: { r in
                if c.splitFace {    // half ginger, half dark, light stripe down the middle
                    c.ginger.setFill(); NSRect(x: r.minX, y: r.minY, width: x + 4 - r.minX, height: r.height).fill()
                    c.dark.setFill(); NSRect(x: x + 4, y: r.minY, width: r.maxX - x - 4, height: r.height).fill()
                    c.light.setFill()
                    let stripe = NSBezierPath(); stripe.move(to: P(x + 2, y + 13)); stripe.line(to: P(x + 6, y + 13))
                    stripe.curve(to: P(x + 22, y - 26), controlPoint1: P(x + 8, y), controlPoint2: P(x + 20, y - 10))
                    stripe.line(to: P(x - 14, y - 26))
                    stripe.curve(to: P(x + 2, y + 13), controlPoint1: P(x - 12, y - 10), controlPoint2: P(x, y))
                    stripe.fill()
                    return
                }
                switch c.pattern {
                case "torbie":
                    c.dark.setFill(); oval(r.minX - 10, r.midY - 6, 22, 26).fill()
                    c.ginger.setFill(); oval(r.maxX - 16, r.midY + 8, 22, 22).fill()
                    c.dark.setStroke()       // forehead "M" stripes beside the blaze
                    for dx in [-12, -6, 17, 23] as [CGFloat] {
                        let s = NSBezierPath(); s.lineWidth = 2.6; s.lineCapStyle = .round
                        s.move(to: P(x + dx, y + 25)); s.line(to: P(x + dx * 0.85, y + 13)); s.stroke()
                    }
                case "calico":
                    c.dark.setFill(); oval(r.minX - 6, r.midY, 28, 30).fill()
                    c.ginger.setFill(); oval(r.maxX - 20, r.midY + 4, 26, 26).fill()
                case "tabby":
                    c.dark.setStroke()
                    for dx in [-7, 0, 7] as [CGFloat] {
                        let s = NSBezierPath(); s.lineWidth = 3; s.lineCapStyle = .round
                        s.move(to: P(x + 4 + dx, y + 25)); s.line(to: P(x + 4 + dx * 0.6, y + 14)); s.stroke()
                    }
                case "tuxedo":
                    c.light.setFill(); poly([P(x + 4, y + 8), P(x - 14, y - 26), P(x + 22, y - 26)]).fill()
                default: break
                }
                if c.blaze {
                    c.ginger.setFill(); poly([P(x - 1, y + 28), P(x + 9, y + 28), P(x + 6, y - 6), P(x + 2, y - 6)]).fill()
                }
            })
            let mx = x + 4, my = y - 11
            c.light.setFill(); oval(mx - 10, my - 6, 11, 10).fill(); oval(mx - 1, my - 6, 11, 10).fill()
            // eyes
            let blink = eyesClosed || t.truncatingRemainder(dividingBy: 4.3) < 0.13
            for ex in [x - 7, x + 15] {
                let ey = y + 3
                if blink {
                    let l = NSBezierPath(); l.lineWidth = 2.2; l.lineCapStyle = .round
                    l.move(to: P(ex - 5, ey)); l.curve(to: P(ex + 5, ey), controlPoint1: P(ex - 2, ey - 4), controlPoint2: P(ex + 2, ey - 4))
                    c.line.setStroke(); l.stroke()
                } else {
                    part(oval(ex - 5.5, ey - 6.5, 11, 13), c.eyes, width: 1.8)
                    c.line.setFill(); oval(ex - 2, ey - 5, 4, 10).fill()
                    NSColor.white.setFill(); oval(ex - 4, ey + 1.5, 3.2, 3.2).fill()
                    if c.old {   // relaxed, half-closed eyelids
                        let eye = oval(ex - 5.5, ey - 6.5, 11, 13)
                        NSGraphicsContext.saveGraphicsState(); eye.addClip()
                        c.fur.setFill(); NSRect(x: ex - 7, y: ey + 1, width: 14, height: 8).fill()
                        NSGraphicsContext.restoreGraphicsState()
                        c.line.setStroke(); eye.lineWidth = 1.8; eye.stroke()
                        let lid = NSBezierPath(); lid.lineWidth = 2.2; lid.lineCapStyle = .round
                        lid.move(to: P(ex - 5.5, ey + 1)); lid.curve(to: P(ex + 5.5, ey + 1), controlPoint1: P(ex - 2, ey + 2.5), controlPoint2: P(ex + 2, ey + 2.5))
                        lid.stroke()
                        NSColor.white.setFill(); oval(ex - 4, ey - 3, 2.6, 2.6).fill()
                    }
                }
            }
            // nose, mouth, whiskers
            part(poly([P(mx - 4, my + 6), P(mx + 4, my + 6), P(mx, my + 1)]), c.nose, width: 1.4)
            let mouth = NSBezierPath(); mouth.lineWidth = 1.5; mouth.lineCapStyle = .round
            mouth.move(to: P(mx, my + 1)); mouth.line(to: P(mx, my - 2))
            mouth.move(to: P(mx - 5, my - 3)); mouth.curve(to: P(mx, my - 2), controlPoint1: P(mx - 4, my - 5), controlPoint2: P(mx - 1, my - 5))
            mouth.move(to: P(mx, my - 2)); mouth.curve(to: P(mx + 5, my - 3), controlPoint1: P(mx + 1, my - 5), controlPoint2: P(mx + 4, my - 5))
            c.line.setStroke(); mouth.stroke()
            let wk = NSBezierPath(); wk.lineWidth = 1
            for (s, len) in [(CGFloat(1), CGFloat(24)), (-1, 22)] {
                let sx = mx + s * 9
                wk.move(to: P(sx, my)); wk.line(to: P(sx + s * len, my + 4))
                wk.move(to: P(sx, my - 2)); wk.line(to: P(sx + s * len, my - 5))
            }
            NSColor(white: 0.93, alpha: 0.95).setStroke(); wk.stroke()
        }

        ctx.saveGState()
        ctx.scaleBy(x: dir * c.size, y: c.size)   // drawn facing right, flipped when walking left

        switch state {
        case .sit:
            let breathe = 1 + sin(t * 2.2) * 0.012
            ctx.scaleBy(x: 1, y: breathe)
            let sway = sin(t * 1.6) * 3
            let tl = NSBezierPath(); tl.move(to: P(-34, 14))
            tl.curve(to: P(30 + sway, 7), controlPoint1: P(-56, 0), controlPoint2: P(-6, -2))
            tail(tl)
            part(bodyShape(NSRect(x: -24, y: 10, width: 48, height: 64)), c.fur, marks: bodyMarks)
            if c.chest || c.pattern == "tuxedo" {
                c.light.setFill(); oval(-4, 32, 24, 34).fill()
            }
            let hr = chubby(NSRect(x: -40, y: 2, width: 50, height: 44))
            tuft([P(hr.minX + 6, hr.midY + 10), P(hr.minX - 9, hr.midY + 6), P(hr.minX - 1, hr.midY),
                  P(hr.minX - 8, hr.midY - 8), P(hr.minX + 6, hr.midY - 12)], c.fur)          // fluffy britches
            part(NSBezierPath(ovalIn: hr), c.fur, marks: bodyMarks)                              // haunch
            leg(8, 2, 44, shade, top: c.frontTop)
            leg(20, 2, 44, c.fur, top: c.frontTop)
            head(P(8, 88), eyesClosed: false)
        case .sleep:
            let breathe = 1 + sin(t * 1.4) * 0.025
            ctx.scaleBy(x: 1, y: breathe)
            let sr = chubby(NSRect(x: -50, y: 2, width: 96, height: 44))
            tuft([P(sr.minX + 8, sr.midY + 12), P(sr.minX - 8, sr.midY + 10), P(sr.minX, sr.midY + 3),
                  P(sr.minX - 7, sr.midY - 5), P(sr.minX + 8, sr.midY - 6)], c.fur)
            part(bodyShape(NSRect(x: -50, y: 2, width: 96, height: 44)), c.fur, marks: bodyMarks)
            let tl = NSBezierPath(); tl.move(to: P(-44, 12))
            tl.curve(to: P(28, 6), controlPoint1: P(-62, -4), controlPoint2: P(-10, -8))
            tail(tl)
            head(P(28, 30), eyesClosed: true)
        default:   // walk, air, held
            let bob = walking ? abs(sin(phase)) * 2.5 : 0
            ctx.translateBy(x: 0, y: 2 + bob)
            if state == .held { ctx.rotate(by: sin(t * 6) * 0.1) }
            let sway = (walking ? sin(phase + 1) : sin(t * 2.5)) * 7
            let tl = NSBezierPath(); tl.move(to: P(-44, 48))
            tl.curve(to: P(-60 + sway, 98), controlPoint1: P(-66, 46), controlPoint2: P(-70 + sway, 76))
            tail(tl)
            // legs: diagonal pairs move together
            func legAt(_ x: CGFloat, _ off: CGFloat, _ col: NSColor) {
                let top = x > 0 ? c.frontTop : nil
                var swing: CGFloat = 0, lift: CGFloat = 0, h: CGFloat = 30
                if walking { swing = sin(phase + off) * 5; lift = max(0, cos(phase + off)) * 4 }
                if state == .air { swing = x > 0 ? 6 : -6 }
                if state == .held { lift = -6; h = 34 }
                leg(x + swing, lift, h - max(0, lift), col, top: top)
            }
            legAt(-26, .pi, shade); legAt(22, 0, shade)          // far side
            let br = chubby(NSRect(x: -50, y: 20, width: 90, height: 44))
            tuft([P(br.minX + 8, br.midY + 12), P(br.minX - 9, br.midY + 9), P(br.minX, br.midY + 2),
                  P(br.minX - 8, br.midY - 6), P(br.minX + 8, br.midY - 8)], c.fur)          // fluffy britches
            part(bodyShape(NSRect(x: -50, y: 20, width: 90, height: 44)), c.fur, marks: bodyMarks)
            legAt(-36, 0, c.fur); legAt(30, .pi, c.fur)          // near side
            head(P(38, 68 + (walking ? sin(phase * 2) : 0)), eyesClosed: false)
        }
        ctx.restoreGState()
    }
}

// MARK: - Images of a cat (previews, sidebar, app icon)

/// Draws `pet` with the global scale temporarily set to `scale`.
func drawPet(_ pet: Pet, in r: NSRect, scale: CGFloat) {
    let saved = S; S = scale
    pet.draw(in: r)
    S = saved
}

/// A head-and-shoulders picture of a cat, for lists.
func catFace(_ toon: Toon, side: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
        let pet = Pet(toon: toon, x: 0, y: 0, desktop: false)
        pet.state = .sit; pet.t = 1; pet.dir = 1
        let k = side / 78, sz = toon.size
        NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: side / 2 - 95 * k)
        drawPet(pet, in: NSRect(x: 0, y: 0, width: 2 * (side / 2 - 8 * sz * k), height: side), scale: k / sz)
        return true
    }
}

func bitmap(_ w: Int, _ h: Int, _ draw: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func renderPreview(_ toons: [Toon], to path: String) {
    let poses: [(Pose, CGFloat, String)] = [(.walk, 0, "walk"), (.walk, 1.6, "walk"), (.sit, 0, "sit"),
                                              (.sleep, 0, "sleep"), (.held, 0, "picked up")]
    let cw: CGFloat = 190, ch: CGFloat = 175
    let w = cw * CGFloat(poses.count), h = ch * CGFloat(toons.count)
    let rep = bitmap(Int(w * 2), Int(h * 2)) {
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: 2, y: 2)
        NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        for (row, toon) in toons.enumerated() {
            let pet = Pet(toon: toon, x: 0, y: 0, desktop: false)
            pet.t = 1; pet.dir = 1
            for (col, (st, ph, label)) in poses.enumerated() {
                pet.state = st; pet.phase = ph
                let oy = CGFloat(toons.count - 1 - row) * ch
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(col) * cw, y: oy + 18)
                drawPet(pet, in: NSRect(x: 0, y: 0, width: cw, height: ch - 18), scale: 1)
                ctx.restoreGState()
                ("\(toon.name) – \(label)" as NSString).draw(at: P(CGFloat(col) * cw + 8, oy + 2),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.darkGray])
            }
        }
    }
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

/// The app icon: a ginger tabby sitting on a soft sky-to-cream tile.
func renderIcon(to dir: String) {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let toon = Toon(CharacterFile(fur: "#f0a04b", dark: "#b8621f", light: "#fff4e4", eyes: "#7cc24a",
                                  pattern: "tabby", fluffy: true, chest: true), defaultName: "")
    let pet = Pet(toon: toon, x: 0, y: 0, desktop: false)
    pet.state = .sit; pet.t = 1; pet.dir = 1
    let files = [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                 ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)]
    for (name, px) in files {
        let rep = bitmap(px, px) {
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
            let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
            NSGradient(starting: NSColor(srgbRed: 0.98, green: 0.92, blue: 0.84, alpha: 1),
                       ending: NSColor(srgbRed: 0.60, green: 0.82, blue: 0.98, alpha: 1))!.draw(in: tile, angle: 90)
            tile.addClip()
            NSColor(srgbRed: 0.55, green: 0.78, blue: 0.45, alpha: 1).setFill()   // grass
            NSRect(x: 0, y: 0, width: 1024, height: 235).fill()
            let k: CGFloat = 4.6
            ctx.translateBy(x: 0, y: 215)
            drawPet(pet, in: NSRect(x: 0, y: 0, width: 2 * (512 + 7 * k), height: 700), scale: k)
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/icon_\(name).png"))
    }
}

/// A cat walking, sitting, napping and being picked up, over and over: the live preview.
final class PreviewNSView: NSView {
    let pet: Pet
    private var timer: Timer?
    private var clock: CGFloat = 0
    private var pose = -1

    init(toon: Toon) {
        pet = Pet(toon: toon, x: 0, y: 0, desktop: false)
        pet.dir = 1
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        timer?.invalidate(); timer = nil
        guard window != nil else { return }
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func step() {
        let dt: CGFloat = 1 / 30
        clock += dt; pet.t += dt
        let c = clock.truncatingRemainder(dividingBy: 14)
        let p = c < 5 ? 0 : c < 8.5 ? 1 : c < 11.5 ? 2 : 3
        if p != pose {
            pose = p
            pet.state = [Pose.walk, .sit, .sleep, .held][p]
            switch p {
            case 0: pet.say("I'm \(pet.name)!", for: 2)
            case 1: pet.say(pet.toon.saying(), for: 2.5)
            case 3: pet.say(pet.mood.pickUp, for: 2)
            default: break
            }
        }
        if pet.state == .walk { pet.phase += dt * pet.speed / 9 }
        needsDisplay = true
    }

    override func draw(_ r: NSRect) {
        NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: 14)
        drawPet(pet, in: NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - 14), scale: 1)
    }
}

struct CatPreview: NSViewRepresentable {
    let toon: Toon
    func makeNSView(context: Context) -> PreviewNSView { PreviewNSView(toon: toon) }
    func updateNSView(_ v: PreviewNSView, context: Context) { v.pet.toon = toon }
}

// MARK: - My Cats window (make & edit your own cats)

struct EditableCat: Identifiable, Equatable {
    let id: String          // folder name
    var file: CharacterFile
}

final class CatStore: ObservableObject {
    @Published var cats: [EditableCat] = []
    @Published var selection: String?
    let changed: () -> Void
    private var pending: [String: DispatchWorkItem] = [:]

    init(changed: @escaping () -> Void) { self.changed = changed }

    func folder(_ id: String) -> URL { catsDir.appendingPathComponent(id, isDirectory: true) }

    func reloadFromDisk() {
        let folders = ((try? FileManager.default.contentsOfDirectory(at: catsDir, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
        cats = folders.compactMap { f in readCharacter(f).map { EditableCat(id: f.lastPathComponent, file: $0) } }
        if selection == nil || !cats.contains(where: { $0.id == selection }) { selection = cats.first?.id }
    }

    func binding(_ id: String) -> Binding<EditableCat> {
        Binding(get: { self.cats.first { $0.id == id } ?? EditableCat(id: id, file: CharacterFile()) },
                set: { new in
                    guard let i = self.cats.firstIndex(where: { $0.id == id }) else { return }
                    self.cats[i] = new
                    self.scheduleSave(new)
                })
    }

    /// Saves shortly after you stop changing things, then updates the cats on your desktop.
    func scheduleSave(_ cat: EditableCat) {
        pending[cat.id]?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.write(cat); self?.changed() }
        pending[cat.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func write(_ cat: EditableCat) {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: folder(cat.id), withIntermediateDirectories: true)
        try? enc.encode(cat.file).write(to: folder(cat.id).appendingPathComponent("character.json"))
    }

    func add() {
        var id = "new-cat", n = 2
        while FileManager.default.fileExists(atPath: folder(id).path) { id = "new-cat-\(n)"; n += 1 }
        let cat = EditableCat(id: id, file: CharacterFile(
            name: "New Cat", fur: "#e89a4c", dark: "#a5582a", ginger: "#e08a3c", light: "#f6ead8",
            eyes: "#9cc94a", nose: "#f29aa6", pattern: "tabby", chest: true, fat: 1, size: 1, personality: "sweet"))
        write(cat)
        cats.append(cat)
        selection = id
        changed()
    }

    func delete(_ id: String) {
        pending[id]?.cancel()
        try? FileManager.default.trashItem(at: folder(id), resultingItemURL: nil)
        cats.removeAll { $0.id == id }
        selection = cats.first?.id
        changed()
    }
}

let photoTypes = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tif", "tiff"]

func thumbnail(_ url: URL, maxPixels: Int) -> NSImage? {
    let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) else { return nil }
    return NSImage(cgImage: cg, size: .zero)
}

// MARK: - Reading a cat from photos (Vision, all on this Mac)

/// A colour in CIE Lab: L = lightness 0…100, a/b = colour (C = chroma, h = hue angle).
struct Lab {
    var L, a, b: Float
    var C: Float { (a * a + b * b).squareRoot() }
    var h: Float { let d = atan2(b, a) * 180 / .pi; return d < 0 ? d + 360 : d }

    init(L: Float, a: Float, b: Float) { self.L = L; self.a = a; self.b = b }
    init(r: UInt8, g: UInt8, b bb: UInt8) {
        func lin(_ v: UInt8) -> Float { let c = Float(v) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let R = lin(r), G = lin(g), B = lin(bb)
        let X = (0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.95047
        let Y = 0.2126 * R + 0.7152 * G + 0.0722 * B
        let Z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.08883
        func f(_ t: Float) -> Float { t > 0.008856 ? pow(t, 1 / 3) : 7.787 * t + 16 / 116 }
        L = 116 * f(Y) - 16; a = 500 * (f(X) - f(Y)); self.b = 200 * (f(Y) - f(Z))
    }
    var hex: String {
        let fy = (L + 16) / 116, fx = fy + a / 500, fz = fy - b / 200
        func finv(_ t: Float) -> Float { t * t * t > 0.008856 ? t * t * t : (t - 16 / 116) / 7.787 }
        let X = finv(fx) * 0.95047, Y = finv(fy), Z = finv(fz) * 1.08883
        let R = 3.2406 * X - 1.5372 * Y - 0.4986 * Z
        let G = -0.9689 * X + 1.8758 * Y + 0.0415 * Z
        let B = 0.0557 * X - 0.2040 * Y + 1.0570 * Z
        func gam(_ c: Float) -> Int {
            let v = max(0, min(1, c)); let s = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
            return Int((s * 255).rounded())
        }
        return String(format: "#%02x%02x%02x", gam(R), gam(G), gam(B))
    }
    /// Same hue, more colourful and at least `minL` light: cartoon eyes.
    func vivid(_ k: Float, minL: Float) -> Lab { Lab(L: max(L, minL), a: a * k, b: b * k) }
    /// Indoor photos come out darker and duller than the cat looks: lift it a little for the cartoon.
    var cartoon: Lab { Lab(L: L * 0.85 + 15, a: a * 1.1, b: b * 1.1) }
}

func median(_ px: [Lab]) -> Lab? {
    guard !px.isEmpty else { return nil }
    func m(_ v: [Float]) -> Float { let s = v.sorted(); return s[s.count / 2] }
    return Lab(L: m(px.map(\.L)), a: m(px.map(\.a)), b: m(px.map(\.b)))
}

struct Detection {
    var pattern = "tabby"
    var fur, dark, ginger, light, eyes, nose: String?
    var chest = false
    var fluffy: Bool?
    var used = 0, total = 0

    func apply(to f: inout CharacterFile) {
        f.pattern = pattern
        if let v = fur { f.fur = v }; if let v = dark { f.dark = v }; if let v = ginger { f.ginger = v }
        if let v = light { f.light = v }; if let v = eyes { f.eyes = v }; if let v = nose { f.nose = v }
        f.chest = chest
        if let v = fluffy { f.fluffy = v }
        if pattern != "calico" { f.face = nil }
    }

    var summary: String {
        let names = ["solid": "solid-colour", "tabby": "tabby", "torbie": "tortie", "calico": "calico", "tuxedo": "tuxedo"]
        let hair = fluffy == nil ? "" : fluffy! ? "long-haired " : "short-haired "
        return "Found a \(hair)\(names[pattern] ?? pattern) cat in \(used) of \(total) photo\(total == 1 ? "" : "s") and set the coat and colours."
    }
}

private struct PhotoReading { var fur: [Lab] = []; var eye: Lab?; var nose: Lab?; var fineness: Double? }

/// Finds the cat in one photo and collects its fur colours, eye colour and nose colour.
private func readPhoto(_ url: URL) -> PhotoReading? {
    let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024,
                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) else { return nil }
    let w = img.width, h = img.height

    // pixels, top row first
    var rgba = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    func lab(_ x: Int, _ y: Int) -> Lab { let i = (y * w + x) * 4; return Lab(r: rgba[i], g: rgba[i + 1], b: rgba[i + 2]) }

    let handler = VNImageRequestHandler(cgImage: img)
    let animals = VNRecognizeAnimalsRequest()
    let pose = VNDetectAnimalBodyPoseRequest()
    let cutout = VNGenerateForegroundInstanceMaskRequest()
    try? handler.perform([animals, pose, cutout])

    // the biggest cat in the picture (Vision boxes: 0…1, origin bottom-left)
    func area(_ r: CGRect) -> CGFloat { r.width * r.height }
    func joints(_ b: VNAnimalBodyPoseObservation) -> [CGPoint] {
        ((try? b.recognizedPoints(.all)) ?? [:]).values.filter { $0.confidence > 0.3 }.map(\.location)
    }
    func bounds(_ pts: [CGPoint]) -> CGRect {
        let xs = pts.map(\.x), ys = pts.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
    let bodies = pose.results ?? []
    let cats = (animals.results ?? []).filter { $0.labels.contains { $0.identifier == "Cat" } }
    var found = cats.map(\.boundingBox).max { area($0) < area($1) }
    if found == nil {
        // the cat finder missed it (odd angle, curled up…), but the skeleton finder often still sees
        // the cat: use the box around its joints, with a margin for the fur around them
        let skeletons = bodies.map(joints).filter { $0.count >= 4 }.map(bounds)
        if let r = skeletons.max(by: { area($0) < area($1) }) {
            found = r.insetBy(dx: -r.width * 0.2 - 0.03, dy: -r.height * 0.2 - 0.03)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }
    guard let box = found, area(box) > 0.003 else { return nil }
    let x0 = Int(box.minX * CGFloat(w)), x1 = Int(box.maxX * CGFloat(w))
    let y0 = Int((1 - box.maxY) * CGFloat(h)), y1 = Int((1 - box.minY) * CGFloat(h))
    let xs = max(0, x0)..<min(w, x1), ys = max(0, y0)..<min(h, y1)
    guard !xs.isEmpty, !ys.isEmpty else { return nil }

    // cut the cat out from the background: the foreground shape that covers most of the cat's box
    var mask: [Float]?
    if let obs = cutout.results?.first {
        var best = 0
        for inst in obs.allInstances {
            guard let buf = try? obs.generateScaledMaskForImage(forInstances: IndexSet(integer: inst), from: handler) else { continue }
            CVPixelBufferLockBaseAddress(buf, .readOnly)
            let bw = CVPixelBufferGetWidth(buf), bh = CVPixelBufferGetHeight(buf), row = CVPixelBufferGetBytesPerRow(buf) / 4
            let p = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: Float.self)
            var m = [Float](repeating: 0, count: w * h), inside = 0
            for y in 0..<min(h, bh) { for x in 0..<min(w, bw) { let v = p[y * row + x]; m[y * w + x] = v
                if v > 0.5 && xs.contains(x) && ys.contains(y) { inside += 1 } } }
            CVPixelBufferUnlockBaseAddress(buf, .readOnly)
            if inside > best { best = inside; mask = m }
        }
    }

    var r = PhotoReading()
    let step = max(1, Int((Double(xs.count * ys.count) / 6000).squareRoot()))
    for y in stride(from: ys.lowerBound, to: ys.upperBound, by: step) {
        for x in stride(from: xs.lowerBound, to: xs.upperBound, by: step) {
            if let m = mask { if m[y * w + x] < 0.9 { continue } }
            else {   // no cut-out: keep to the middle of the box
                let fx = Double(x - xs.lowerBound) / Double(xs.count), fy = Double(y - ys.lowerBound) / Double(ys.count)
                if abs(fx - 0.5) > 0.3 || abs(fy - 0.5) > 0.3 { continue }
            }
            r.fur.append(lab(x, y))
        }
    }
    guard r.fur.count > 200 else { return nil }

    // eyes & nose from the cat's pose
    // with two cats in the photo, use the skeleton inside the chosen cat's box
    if let body = bodies.max(by: { joints($0).filter(box.contains).count < joints($1).filter(box.contains).count }),
       joints(body).contains(where: box.contains) {
        func pt(_ j: VNAnimalBodyPoseObservation.JointName) -> CGPoint? {
            guard let p = try? body.recognizedPoint(j), p.confidence > 0.3 else { return nil }
            return CGPoint(x: p.location.x * CGFloat(w), y: (1 - p.location.y) * CGFloat(h))
        }
        func disc(_ c: CGPoint, _ rad: CGFloat) -> [Lab] {
            var out: [Lab] = []
            let rr = max(2, Int(rad))
            for dy in -rr...rr { for dx in -rr...rr where dx * dx + dy * dy <= rr * rr {
                let x = Int(c.x) + dx, y = Int(c.y) + dy
                if x >= 0 && y >= 0 && x < w && y < h { out.append(lab(x, y)) } } }
            return out
        }
        let le = pt(.leftEye), re = pt(.rightEye)
        let eyeGap = (le != nil && re != nil) ? hypot(le!.x - re!.x, le!.y - re!.y) : box.width * CGFloat(w) * 0.12
        var iris: [Lab] = []
        for e in [le, re].compactMap({ $0 }) {
            // drop the pupil and reflections, keep the most colourful half
            let px = disc(e, eyeGap * 0.16).filter { $0.L > 22 && $0.L < 93 }.sorted { $0.C > $1.C }
            iris += px.prefix(max(1, px.count / 2))
        }
        r.eye = median(iris)
        if let n = pt(.nose) { r.nose = median(disc(n, eyeGap * 0.1)) }

        // Long or short hair: short, dense fur is full of fine detail; long fur is smooth up close
        // and only shows texture at the scale of its strands. Compare the two, measured relative to
        // the size of the cat's face so near and far photos agree.
        if let m = mask, eyeGap > 20 {
            func texture(_ st: Int) -> Double {
                var g = 0.0, n = 0
                let pad = st * 2, by = st / 2 + 1
                for y in stride(from: pad, to: h - pad, by: by) {
                    for x in stride(from: pad, to: w - pad, by: by)
                    where m[y * w + x] > 0.98 && m[(y - pad) * w + x] > 0.98 && m[(y + pad) * w + x] > 0.98
                        && m[y * w + x - pad] > 0.98 && m[y * w + x + pad] > 0.98 {
                        let c = lab(x, y).L
                        g += Double(abs(lab(x + st, y).L - c) + abs(lab(x, y + st).L - c)); n += 1
                    }
                }
                return n > 300 ? g / Double(n) : 0
            }
            let fine = texture(max(1, Int(eyeGap / 40))), coarse = texture(max(3, Int(eyeGap / 10)))
            if coarse > 0 { r.fineness = fine / coarse }
        }
    }
    return r
}

/// Looks at up to 24 photos in `folder` (spread over all of them) and works out the cat's coat.
func detectCat(in folder: URL) -> Detection? {
    let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
        .filter { photoTypes.contains($0.pathExtension.lowercased()) }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let limit = 24
    let urls = all.count <= limit ? all : (0..<limit).map { all[$0 * all.count / limit] }
    var d = Detection(); d.total = urls.count
    var px: [Lab] = [], eyes: [Lab] = [], noses: [Lab] = [], fineness: [Double] = []
    // photos are independent, so read them on all cores at once
    var readings = [PhotoReading?](repeating: nil, count: urls.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: urls.count) { i in
        let r = readPhoto(urls[i])
        lock.lock(); readings[i] = r; lock.unlock()
    }
    for case let r? in readings {
        d.used += 1
        // the same number of samples from each photo, so one big close-up doesn't dominate
        px += stride(from: 0, to: r.fur.count, by: max(1, r.fur.count / 3000)).map { r.fur[$0] }
        if let e = r.eye, e.C > 8 { eyes.append(e) }   // closed eyes give grey fur colour
        if let n = r.nose { noses.append(n) }
        if let f = r.fineness { fineness.append(f) }
    }
    guard d.used > 0, px.count > 500 else { return nil }

    let n = Float(px.count)
    let isWhite = { (c: Lab) in c.L > 80 && c.C < 16 }
    let isBlack = { (c: Lab) in c.L < 25 }
    let isGinger = { (c: Lab) in c.C >= 24 && c.h > 35 && c.h < 85 && c.L > 35 && c.L < 85 }
    let white = Float(px.filter(isWhite).count) / n
    let black = Float(px.filter(isBlack).count) / n
    let ginger = Float(px.filter(isGinger).count) / n
    let mids = Float(px.filter { $0.L >= 35 && $0.L <= 75 }.count) / n
    let byL = px.sorted { $0.L < $1.L }
    func slice(_ a: Double, _ b: Double) -> [Lab] { Array(byL[Int(Double(byL.count) * a)..<Int(Double(byL.count) * b)]) }
    let spread = byL[byL.count * 8 / 10].L - byL[byL.count * 2 / 10].L

    // thresholds tuned on real photos (indoor light makes ~30% of any cat read as "black")
    if ginger >= 0.06 && white >= 0.12 && black >= 0.1 { d.pattern = "calico" }
    else if white >= 0.15 && black >= 0.45 && ginger < 0.04 && mids < 0.3 { d.pattern = "tuxedo" }
    else if ginger >= 0.06 && white < 0.12 { d.pattern = "torbie" }
    else if spread < 22 && ginger < 0.5 { d.pattern = "solid" }
    else { d.pattern = "tabby" }

    let darkest = median(slice(0.04, 0.2))?.cartoon, lightest = median(slice(0.92, 1))?.cartoon
    let gingerC = median(px.filter(isGinger))?.cartoon
    switch d.pattern {
    case "calico":
        d.fur = median(px.filter(isWhite))?.cartoon.hex; d.light = d.fur
        d.dark = median(px.filter(isBlack))?.cartoon.hex; d.ginger = gingerC?.hex; d.chest = true
    case "tuxedo":
        d.fur = median(px.filter { $0.L < 32 })?.cartoon.hex; d.dark = darkest?.hex
        d.light = median(px.filter(isWhite))?.cartoon.hex; d.chest = true
    default:
        let body = d.pattern == "torbie" ? slice(0.3, 0.85).filter { !isGinger($0) } : slice(0.4, 0.88)
        let fur = median(body.isEmpty ? slice(0.4, 0.88) : body)?.cartoon
        d.fur = fur?.hex; d.dark = darkest?.hex; d.light = lightest?.hex
        if let g = gingerC, ginger > 0.03 { d.ginger = g.hex }
        if let f = fur, let l = lightest { d.chest = l.L - f.L > 15 }
    }
    // the most colourful half of the photos shows the eyes best
    if let e = median(Array(eyes.sorted { $0.C > $1.C }.prefix(max(1, (eyes.count + 1) / 2)))) {
        d.eyes = e.vivid(1.7, minL: 58).hex
    }
    // tuned on real photos: long-haired cats measured 0.44–0.49, a short-haired one 0.67
    if !fineness.isEmpty { d.fluffy = fineness.sorted()[fineness.count / 2] < 0.56 }
    if let no = median(noses) { d.nose = Lab(L: no.L * 0.8 + 20, a: no.a * 1.3, b: no.b * 1.3).hex }
    return d
}

struct PhotoStrip: View {
    let folder: URL
    @Binding var count: Int
    var onAdded: () -> Void = {}
    @State private var photos: [(URL, NSImage)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Photos").font(.headline)
                Spacer()
                Button("Add Photos…", action: choose)
            }
            if photos.isEmpty {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                    .foregroundStyle(.secondary)
                    .overlay(Text("Drop photos of your cat here.\nCat Pets reads their coat and colours for you.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary).padding())
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(photos, id: \.0) { p in
                            Image(nsImage: p.1).resizable().scaledToFill()
                                .frame(width: 150, height: 170).clipShape(RoundedRectangle(cornerRadius: 10))
                                .onTapGesture(count: 2) { NSWorkspace.shared.open(p.0) }
                                .help("Double-click to open bigger")
                        }
                    }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in add(urls); return true }
        .onAppear(perform: load)
        .onChange(of: folder) { _, _ in load() }
    }

    func load() {
        let dir = folder
        DispatchQueue.global(qos: .userInitiated).async {
            let urls = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { photoTypes.contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            let loaded = urls.compactMap { u in thumbnail(u, maxPixels: 400).map { (u, $0) } }
            DispatchQueue.main.async { if dir == folder { photos = loaded; count = loaded.count } }
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.message = "Choose photos of your cat"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for u in urls where photoTypes.contains(u.pathExtension.lowercased()) {
            var dest = folder.appendingPathComponent(u.lastPathComponent), n = 2
            while fm.fileExists(atPath: dest.path) {
                dest = folder.appendingPathComponent("\(u.deletingPathExtension().lastPathComponent) \(n).\(u.pathExtension)"); n += 1
            }
            try? fm.copyItem(at: u, to: dest)
        }
        load()
        onAdded()
    }
}

struct CatEditor: View {
    @Binding var cat: EditableCat
    let folder: URL
    @State private var photoCount = 0
    @State private var reading = false
    @State private var status: String?
    @State private var before: CharacterFile?     // for Undo

    /// Looks at the photos and sets the coat pattern and colours (name, personality and body stay).
    func readPhotos() {
        reading = true; status = nil
        let dir = folder
        DispatchQueue.global(qos: .userInitiated).async {
            let d = detectCat(in: dir)
            DispatchQueue.main.async {
                reading = false
                guard let d else {
                    status = "Couldn't spot a cat in these photos. Try clear photos of the whole cat in good light."
                    return
                }
                before = cat.file
                var f = cat.file
                d.apply(to: &f)
                cat.file = f
                status = d.summary
            }
        }
    }

    // Bindings into the character file, filling in defaults for missing values.
    func text(_ k: WritableKeyPath<CharacterFile, String?>, _ def: String = "") -> Binding<String> {
        Binding(get: { cat.file[keyPath: k] ?? def }, set: { cat.file[keyPath: k] = $0.isEmpty ? nil : $0 })
    }
    func flag(_ k: WritableKeyPath<CharacterFile, Bool?>, _ def: Bool = false) -> Binding<Bool> {
        Binding(get: { cat.file[keyPath: k] ?? def }, set: { cat.file[keyPath: k] = $0 })
    }
    func number(_ k: WritableKeyPath<CharacterFile, Double?>) -> Binding<Double> {
        Binding(get: { cat.file[keyPath: k] ?? 1 }, set: { cat.file[keyPath: k] = ($0 * 100).rounded() / 100 })
    }
    func color(_ k: WritableKeyPath<CharacterFile, String?>, _ def: String) -> Binding<Color> {
        Binding(get: { Color(nsColor: hex(cat.file[keyPath: k], def)) }, set: { cat.file[keyPath: k] = toHex(NSColor($0)) })
    }
    /// An optional colour: a switch, plus a colour well when it's on.
    func optionalColor(_ k: WritableKeyPath<CharacterFile, String?>, from def: String) -> Binding<Bool> {
        Binding(get: { cat.file[keyPath: k] != nil }, set: { cat.file[keyPath: k] = $0 ? def : nil })
    }

    var toon: Toon { Toon(cat.file, defaultName: niceName(cat.id)) }
    var name: String { toon.name }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                CatPreview(toon: toon).frame(width: 230, height: 200)
                PhotoStrip(folder: folder, count: $photoCount, onAdded: readPhotos).frame(height: 200)
            }
            .padding([.horizontal, .top], 20)

            HStack(spacing: 10) {
                Button(action: readPhotos) { Label("Read Colours from Photos", systemImage: "wand.and.stars") }
                    .disabled(photoCount == 0 || reading)
                if reading {
                    ProgressView().controlSize(.small)
                    Text("Looking at your photos…").foregroundStyle(.secondary)
                } else if let message = status {
                    Text(message).foregroundStyle(.secondary).lineLimit(2)
                    if let b = before {
                        Button("Undo") { cat.file = b; before = nil; status = nil }
                    }
                }
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 20).padding(.top, 12)

            Form {
                Section("Who is this cat?") {
                    TextField("Name", text: text(\.name))
                    Picker("Personality", selection: text(\.personality, "sweet")) {
                        ForEach(personalities) { Text($0.title).tag($0.id) }
                    }
                    Text(personality(cat.file.personality).blurb).font(.callout).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Things \(name) says")
                        Text("One per line. Mixed in with what a \(personality(cat.file.personality).title.lowercased()) cat says.")
                            .font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: Binding(
                            get: { (cat.file.sayings ?? []).joined(separator: "\n") },
                            set: { v in
                                let lines = v.components(separatedBy: "\n")
                                cat.file.sayings = lines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } ? nil : lines
                            }))
                            .font(.body).frame(height: 64)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    }
                    Toggle("Senior cat: sleepy eyes, slower walk, more naps", isOn: flag(\.old))
                }

                Section("Coat") {
                    Picker("Pattern", selection: text(\.pattern, "solid")) {
                        Text("Solid").tag("solid"); Text("Tabby").tag("tabby"); Text("Tortie").tag("torbie")
                        Text("Calico").tag("calico"); Text("Tuxedo").tag("tuxedo")
                    }
                    .pickerStyle(.segmented)
                    Toggle("Long-haired: bushy tail, cheek tufts, fluffy ears", isOn: flag(\.fluffy))
                    Toggle("Two-tone face (half orange, half dark)", isOn: Binding(
                        get: { cat.file.face == "split" }, set: { cat.file.face = $0 ? "split" : nil }))
                    Toggle("Orange stripe down the forehead", isOn: flag(\.blaze))
                    Toggle("Light chest", isOn: flag(\.chest))
                    Toggle("White paws", isOn: flag(\.paws, cat.file.pattern == "tuxedo"))
                }

                Section {
                    ColorPicker("Fur", selection: color(\.fur, defaultHex["fur"]!), supportsOpacity: false)
                    ColorPicker("Stripes & dark patches", selection: color(\.dark, defaultHex["dark"]!), supportsOpacity: false)
                    ColorPicker("Orange patches", selection: color(\.ginger, defaultHex["ginger"]!), supportsOpacity: false)
                    ColorPicker("Muzzle, chest & paws", selection: color(\.light, defaultHex["light"]!), supportsOpacity: false)
                    ColorPicker("Eyes", selection: color(\.eyes, defaultHex["eyes"]!), supportsOpacity: false)
                    ColorPicker("Nose", selection: color(\.nose, defaultHex["nose"]!), supportsOpacity: false)
                    Toggle("Different colour tail", isOn: optionalColor(\.tail, from: cat.file.dark ?? defaultHex["dark"]!))
                    if cat.file.tail != nil {
                        ColorPicker("Tail", selection: color(\.tail, defaultHex["dark"]!), supportsOpacity: false)
                    }
                    Toggle("Different colour front legs", isOn: optionalColor(\.frontLegs, from: cat.file.dark ?? defaultHex["dark"]!))
                    if cat.file.frontLegs != nil {
                        ColorPicker("Front legs", selection: color(\.frontLegs, defaultHex["dark"]!), supportsOpacity: false)
                    }
                } header: {
                    Text("Colours")
                } footer: {
                    Text("Tip: click a colour, then use the eyedropper in the colour window to pick it straight from a photo above.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Body") {
                    Slider(value: number(\.size), in: 0.85...1.2) { Text("Height") }
                        minimumValueLabel: { Text("Small").font(.caption) } maximumValueLabel: { Text("Tall").font(.caption) }
                    Slider(value: number(\.fat), in: 0.9...1.3) { Text("Build") }
                        minimumValueLabel: { Text("Slim").font(.caption) } maximumValueLabel: { Text("Chubby").font(.caption) }
                }
            }
            .formStyle(.grouped)
        }
    }
}

struct CatsWindowView: View {
    @ObservedObject var store: CatStore
    @State private var confirmDelete = false

    var selectedName: String {
        store.cats.first { $0.id == store.selection }.map { Toon($0.file, defaultName: niceName($0.id)).name } ?? "this cat"
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $store.selection) {
                    Section("My Cats") {
                        ForEach(store.cats) { c in
                            let toon = Toon(c.file, defaultName: niceName(c.id))
                            HStack(spacing: 8) {
                                Image(nsImage: catFace(toon, side: 30))
                                Text(toon.name)
                            }
                            .tag(c.id)
                        }
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack(spacing: 12) {
                    Button { store.add() } label: { Image(systemName: "plus") }.help("Make a new cat")
                    Button { confirmDelete = true } label: { Image(systemName: "minus") }
                        .help("Remove this cat").disabled(store.selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless).padding(10)
            }
            .frame(width: 200)
            Divider()
            if let id = store.selection, store.cats.contains(where: { $0.id == id }) {
                CatEditor(cat: store.binding(id), folder: store.folder(id)).id(id)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "cat.fill").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("Make your first cat").font(.title2.bold())
                    Text("Give them a name, a personality and their real colours.\nThey'll show up on your desktop straight away.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button("New Cat") { store.add() }.controlSize(.large).keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 820, minHeight: 640)
        .alert("Remove \(selectedName)?", isPresented: $confirmDelete) {
            Button("Move to Trash", role: .destructive) { if let id = store.selection { store.delete(id) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their photos go too. You can get them back from the Trash.")
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    var pets: [Pet] = []
    var statusItem: NSStatusItem!
    var timer: Timer?
    var last = uptime()
    var hidden = UserDefaults.standard.bool(forKey: "catsHidden")
    let menu = NSMenu()
    var screensAsleep = false
    let hideItem = NSMenuItem(title: "Hide Cats", action: #selector(toggleHidden), keyEquivalent: "h")
    let loginItem = NSMenuItem(title: "Start at Login", action: #selector(toggleLogin), keyEquivalent: "")
    let sizeMenu = NSMenu()
    var catsWindow: NSWindow?
    let stageView = StageView()
    lazy var stage: NSWindow = {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        stageView.wantsLayer = true
        stageView.pets = { [unowned self] in self.pets }
        w.contentView = stageView
        return w
    }()
    lazy var store = CatStore { [weak self] in self?.syncCats() }

    func applicationDidFinishLaunching(_ n: Notification) {
        prepareCatsDir()
        buildMainMenu()

        // On MacBooks with a notch, icons that don't fit get hidden behind it.
        // Start the cat icon right next to the clock so it's always visible
        // (you can still ⌘-drag it elsewhere; macOS remembers where you put it).
        let posKey = "NSStatusItem Preferred Position CatPets"
        if UserDefaults.standard.object(forKey: posKey) == nil { UserDefaults.standard.set(120, forKey: posKey) }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "CatPets"
        statusItem.isVisible = true
        // Click the cat icon = cats on/off.  Right-click (or Control-click) = the full menu.
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateIcon()
        menu.delegate = self
        menu.addItem(withTitle: "My Cats…", action: #selector(openCats), keyEquivalent: ",")
        menu.addItem(withTitle: "Treat time! 🐟", action: #selector(treats), keyEquivalent: "t")
        menu.addItem(hideItem)
        let sizeItem = NSMenuItem(title: "Cat Size", action: nil, keyEquivalent: "")
        for (i, (label, _)) in sizes.enumerated() {
            let it = NSMenuItem(title: label, action: #selector(setSize(_:)), keyEquivalent: "")
            it.tag = i; it.target = self
            sizeMenu.addItem(it)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)
        menu.addItem(.separator())
        menu.addItem(loginItem)
        menu.addItem(withTitle: "Show Cats in Finder", action: #selector(openFolder), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Cat Pets", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }

        // Pause completely while the display sleeps or you switch user.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.screensAsleep = true; self?.updateTimer() }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.screensAsleep = false; self?.updateTimer() }
        }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.timer?.invalidate(); self?.timer = nil; self?.updateTimer()
        }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.placeStage()
        }
        placeStage()
        syncCats()
        updateTimer()
        // First time with no cats of your own: say hello and open the cat maker.
        if loadCats(from: catsDir).isEmpty && !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            openCats()
        }
    }

    /// Edit menu so copy & paste work in the My Cats window.
    func buildMainMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let it = NSMenuItem(); let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }
            it.submenu = m; main.addItem(it)
        }
        func item(_ t: String, _ a: Selector, _ k: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
        }
        sub("Cat Pets", [item("About Cat Pets", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
                         .separator(), item("Quit Cat Pets", #selector(quit), "q")])
        sub("File", [item("New Cat", #selector(newCat), "n"), item("Close", #selector(NSWindow.performClose(_:)), "w")])
        sub("Edit", [item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]),
                     .separator(), item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
                     item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")])
        NSApp.mainMenu = main
    }

    func menuWillOpen(_ menu: NSMenu) {
        hideItem.title = hidden ? "Show Cats" : "Hide Cats"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        for it in sizeMenu.items { it.state = abs(sizes[it.tag].1 - S) < 0.01 ? .on : .off }
    }

    /// 30 frames a second normally, 15 in Low Power Mode, 0 when hidden or the screen is off.
    func updateTimer() {
        let shouldRun = !hidden && !screensAsleep
        if !shouldRun { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        let fps: Double = ProcessInfo.processInfo.isLowPowerModeEnabled ? 15 : 30
        let t = Timer(timeInterval: 1 / fps, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2 / fps
        RunLoop.main.add(t, forMode: .common)
        timer = t
        last = uptime()
    }

    var screen: NSScreen { NSScreen.screens.first ?? NSScreen.main! }
    var screenArea: NSRect { screen.visibleFrame }

    /// The stage covers the whole main screen (and follows it when displays change).
    func placeStage() {
        let scale = screen.backingScaleFactor
        if scale != stageScale {
            stageScale = scale
            for p in pets { p.frames.removeAll(); p.shown = ""; p.layer?.contentsScale = scale; p.bubbleLayer?.contentsScale = scale; p.shownBubble = nil }
        }
        stageFrame = screen.frame
        stage.setFrame(stageFrame, display: false)
        if !hidden { stage.orderFrontRegardless() }
    }

    func tick() {
        let now = uptime()
        let dt = CGFloat(min(0.1, now - last)); last = now
        let area = screenArea
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pets.forEach { $0.update(dt: dt, area: area, now: now) }
        CATransaction.commit()
        // let clicks through, except on a cat
        let m = NSEvent.mouseLocation
        let overCat = stageView.busy || pets.contains { $0.hitRect.contains(m) }
        if stage.ignoresMouseEvents == overCat { stage.ignoresMouseEvents = !overCat }
    }

    /// Brings the desktop in line with the cats folder: edited cats change in place,
    /// new cats drop in from the top, removed cats leave.
    func syncCats() {
        var entries = loadCats(from: catsDir)
        if entries.isEmpty { entries = sampleCats.map { CatEntry(id: nil, toon: $0) } }
        let area = screenArea
        var next: [Pet] = []
        for (i, e) in entries.enumerated() {
            if let p = pets.first(where: { $0.id == e.id && ($0.id != nil || $0.name == e.toon.name) }) {
                p.toon = e.toon
                next.append(p)
            } else {
                let x = area.minX + CGFloat(i + 1) * area.width / CGFloat(entries.count + 1) - winW / 2
                let y = area.maxY - winH - CGFloat(i % 3) * 60
                let p = Pet(toon: e.toon, id: e.id, x: x, y: y)
                stageView.layer?.addSublayer(p.layer!); stageView.layer?.addSublayer(p.bubbleLayer!)
                next.append(p)
            }
        }
        for p in pets where !next.contains(where: { $0 === p }) { p.layer?.removeFromSuperlayer(); p.bubbleLayer?.removeFromSuperlayer() }
        pets = next
    }

    /// Starts over: every cat drops in again (used when the size changes).
    func respawn() {
        pets.forEach { $0.layer?.removeFromSuperlayer(); $0.bubbleLayer?.removeFromSuperlayer() }
        pets = []
        syncCats()
    }

    @objc func openCats() {
        store.reloadFromDisk()
        if catsWindow == nil {
            let host = NSHostingController(rootView: CatsWindowView(store: store))
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.title = "My Cats"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 900, height: 760))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("MyCatsWindow")
            catsWindow = w
        }
        NSApp.setActivationPolicy(.regular)        // show in the Dock while the window is open
        NSApp.activate()
        catsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func newCat() { openCats(); store.add() }

    func windowWillClose(_ n: Notification) {
        if (n.object as? NSWindow) === catsWindow { NSApp.setActivationPolicy(.accessory) }
    }

    /// Opening Cat Pets again while it's running opens My Cats.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openCats()
        return false
    }

    @objc func statusClicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true || e?.modifierFlags.contains(.option) == true {
            statusItem.menu = menu                 // show the menu just this once
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            toggleHidden()
        }
    }

    /// Filled cat = cats are out. Faded outline cat = cats are hidden (and using no power).
    func updateIcon() {
        guard let button = statusItem.button else { return }
        let img = NSImage(systemSymbolName: hidden ? "cat" : "cat.fill", accessibilityDescription: "Cat Pets")
        img?.isTemplate = true
        button.image = img
        button.title = img == nil ? "🐱" : ""
        button.appearsDisabled = hidden
        button.toolTip = hidden ? "Cats are hidden. Click to bring them back. Right-click for more."
                                : "Click to hide the cats. Right-click for more."
    }

    @objc func toggleHidden() {
        hidden.toggle()
        UserDefaults.standard.set(hidden, forKey: "catsHidden")
        hidden ? stage.orderOut(nil) : stage.orderFrontRegardless()
        updateIcon()
        updateTimer()
    }

    @objc func setSize(_ item: NSMenuItem) {
        S = sizes[item.tag].1
        UserDefaults.standard.set(Double(S), forKey: "catSize")
        respawn()
    }

    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
        } catch {
            SMAppService.openSystemSettingsLoginItems()
        }
        if svc.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc func treats() {
        if hidden { toggleHidden() }
        let mx = NSEvent.mouseLocation.x
        pets.forEach { $0.treat(at: mx) }
    }
    @objc func openFolder() { NSWorkspace.shared.open(catsDir) }
    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--preview"), i + 1 < args.count {
    prepareCatsDir()
    let cats = loadCats(from: catsDir).map(\.toon)
    renderPreview(cats.isEmpty ? sampleCats : cats, to: args[i + 1])
    exit(0)
}
if let i = args.firstIndex(of: "--icon"), i + 1 < args.count {
    renderIcon(to: args[i + 1])
    exit(0)
}
// --detect <folder>: what the photo reader sees
if let i = args.firstIndex(of: "--detect"), i + 1 < args.count {
    // --detect <folder>... --out preview.png : also draw what each folder's photos turn into
    let out = args.firstIndex(of: "--out").map { args[$0 + 1] }
    var toons: [Toon] = []
    for f in args[(i + 1)...].prefix(while: { $0 != "--out" }) {
        let url = URL(fileURLWithPath: f)
        guard let d = detectCat(in: url) else { print(f, "no cat found"); continue }
        print(d.summary); print(d)
        var c = CharacterFile(name: url.lastPathComponent + " (detected)")
        d.apply(to: &c)
        toons.append(Toon(c, defaultName: ""))
    }
    if let out { renderPreview(toons, to: out) }
    exit(0)
}
// --snapshot out.png [cat-folder]: the My Cats window as a picture (for docs & store screenshots)
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    prepareCatsDir()
    let store = CatStore {}
    store.reloadFromDisk()
    if i + 2 < args.count { store.selection = args[i + 2] }
    let host = NSHostingView(rootView: CatsWindowView(store: store))
    host.frame = NSRect(x: 0, y: 0, width: 900, height: 760)
    let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    w.contentView = host
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    host.layoutSubtreeIfNeeded()
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}
// --simulate: runs every personality for 10 minutes of fake time and prints what the cats did
if args.contains("--simulate") {
    let area = NSRect(x: 0, y: 0, width: 1512, height: 900), fps = 30.0, minutes = 10.0, cats = 40
    print("personality   walk  sit  nap | speed px/s | hops/min | talks/min | near pointer | dist to pointer")
    for m in personalities {
        var walk = 0.0, sit = 0.0, nap = 0.0, hops = 0, talks = 0, near = 0.0, dist = 0.0, moved = 0.0, frames = 0.0
        for _ in 0..<cats {
            var c = CharacterFile(name: "sim"); c.personality = m.id
            let pet = Pet(toon: Toon(c, defaultName: "sim"), x: .random(in: 0...1400), y: 0, desktop: false)
            var clock = 1000.0; fakeClock = clock
            for f in 0..<Int(minutes * 60 * fps) {
                if f % Int(20 * fps) == 0 { fakeMouse = P(.random(in: 100...1400), .random(in: 0...500)) }   // you move the mouse every 20 s
                clock += 1 / fps; fakeClock = clock
                let before = pet.state, bx = pet.x
                pet.update(dt: CGFloat(1 / fps), area: area, now: clock)
                if before == .walk && pet.state == .air { hops += 1 }
                if pet.state == .walk { walk += 1; moved += abs(pet.x - bx) }
                if pet.state == .sit { sit += 1 }
                if pet.state == .sleep { nap += 1 }
                let d = abs(pet.x + winW / 2 - fakeMouse!.x)
                dist += d; if d < 160 { near += 1 }
                frames += 1
            }
            talks += pet.spoke - 1     // not counting "I'm sim!"
        }
        let mins = minutes * Double(cats)
        print(String(format: "%@ %4.0f%% %3.0f%% %3.0f%% | %10.0f | %8.1f | %9.1f | %11.0f%% | %8.0f px",
                     m.id.padding(toLength: 12, withPad: " ", startingAt: 0) as NSString, walk / frames * 100, sit / frames * 100, nap / frames * 100,
                     moved / max(walk, 1) * fps, Double(hops) / mins, Double(talks) / mins, near / frames * 100, dist / frames))
    }
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // no Dock icon, just the 🐈 in the menu bar
app.run()
