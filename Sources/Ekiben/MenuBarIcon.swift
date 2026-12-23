import AppKit
import EkibenCore
import QuartzCore
import SwiftUI

/// What the menu bar icon says, the most pressing first: a failure, something to look at, a new report, a running job.
enum IconState: Equatable {
    case failed, needsYou, report, busy, calm

    nonisolated static func of(_ summary: Summary, broken: Int, unread: Int) -> IconState {
        if summary.worst == .error { return .failed }
        if summary.worst != nil || broken > 0 { return .needsYou }
        if unread > 0 { return .report }
        return summary.running > 0 ? .busy : .calm
    }

    /// The one coloured tile; nil draws all three in the menu bar's own ink.
    var color: NSColor? {
        switch self {
        case .failed: NSColor(Status.error.color)
        case .needsYou: NSColor(Status.warn.color)
        case .report, .busy, .calm: nil
        }
    }
}

/// The menu bar icon's state, and what it says to a pointer or VoiceOver.
struct Glance: Equatable {
    var icon = IconState.calm
    var words: String?
}

/// Ekiben's menu bar mark: the app icon's three tiles, one over two, packed another way while something runs. Drawn, not a
/// file. The still image and the moving layers share these tiles, so one can replace the other without a jump.
enum TileGlyph {
    static let size = NSSize(width: 20, height: 20)

    /// In points from the top left, turned about its own centre.
    struct Tile: Equatable {
        var rect: CGRect
        var radius: CGFloat = 2.1
        var angle: CGFloat = 0
    }

    // Edges sit on half points, whole pixels on a Retina display.
    private static func tile(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 7, _ height: CGFloat = 6) -> Tile {
        Tile(rect: CGRect(x: x, y: y, width: width, height: height))
    }
    private static let topLeft = tile(2.5, 3), topRight = tile(11, 3), bottomLeft = tile(2.5, 10.5), bottomRight = tile(11, 10.5)

    /// One turn of the box, as a sliding puzzle: the long tile shrinks to a corner, the small ones slide round one at a
    /// time into the free place, and the long tile stretches along the next side. Nothing ever overlaps. Four turns
    /// come back to the start; every fourth step is a packed box.
    static let turns: [[Tile]] = {
        let corners = [topLeft, bottomLeft, bottomRight, topRight]
        let sides = [tile(2.5, 3, 7, 13.5), tile(2.5, 10.5, 15.5), tile(11, 3, 7, 13.5), tile(2.5, 3, 15.5)]
        var tiles = [sides[3], bottomLeft, bottomRight]
        var steps = [tiles]
        for turn in 0..<4 {
            tiles[0] = corners[turn]; steps.append(tiles)
            tiles[2] = corners[(turn + 3) % 4]; steps.append(tiles)
            tiles[1] = corners[(turn + 2) % 4]; steps.append(tiles)
            tiles[0] = sides[turn]; steps.append(tiles)
        }
        return steps
    }()

    /// Every arrangement on the way between two states, both included. A job goes `round` the box, or takes one turn.
    static func path(from old: IconState, to new: IconState, round: Bool = true) -> [[Tile]] {
        let once = Array(turns[1...4])
        // A finished job takes the last turn back.
        if new == .busy { return [tiles(old)] + (round ? Array(turns.dropFirst()) : []) + once }
        if old == .busy { return once.reversed() + (new == .calm ? [turns[0]] : [turns[0], tiles(new)]) }
        return [tiles(old), tiles(new)]
    }

    /// Each state has its own shape, so it never depends on colour alone. The last tile is the one that speaks.
    static func tiles(_ state: IconState) -> [Tile] {
        var tiles = turns[0]
        switch state {
        case .calm: break
        case .busy: tiles = turns[4]
        case .report: tiles[2] = Tile(rect: CGRect(x: 12, y: 11, width: 5, height: 5), radius: 2.5)
        case .needsYou: tiles[2] = Tile(rect: CGRect(x: 11, y: 10.5, width: 7, height: 7), radius: 3.5)
        case .failed: tiles[2] = Tile(rect: tiles[2].rect.offsetBy(dx: 1, dy: 1.3), angle: 20 * .pi / 180)
        }
        return tiles
    }

    /// The ink the menu bar gives a template image and its text (measured: 85 % black, 90 % white). The label colour comes
    /// out lighter there, and the icon would flicker when the layers take over.
    static let ink = NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.9) : NSColor.black.withAlphaComponent(0.85)
    }

    /// The still picture, which carries the state on its own: on other displays and with animation off, it is all there is.
    static func image(_ state: IconState) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // macOS inks a template itself; a coloured image can't be one, so it brings the same ink.
            let ink = (state.color == nil ? NSColor.black : ink).cgColor
            for (index, tile) in tiles(state).enumerated() {
                context.saveGState()
                context.translateBy(x: tile.rect.midX, y: tile.rect.midY)
                context.rotate(by: tile.angle)
                context.setFillColor(index == 2 ? state.color?.cgColor ?? ink : ink)
                let centred = CGRect(x: -tile.rect.width / 2, y: -tile.rect.height / 2, width: tile.rect.width, height: tile.rect.height)
                context.addPath(CGPath(roundedRect: centred, cornerWidth: tile.radius, cornerHeight: tile.radius, transform: nil))
                context.fillPath()
                context.restoreGState()
            }
            return true
        }
        image.isTemplate = state.color == nil
        // Drawn again each time, so a coloured icon follows the menu bar between light and dark.
        if state.color != nil { image.cacheMode = .never }
        return image
    }
}

/// Plays one short movement over the menu bar button when the icon's state changes, then leaves the still image alone.
/// Core Animation runs it, so nothing in Ekiben ticks, and between changes no layer exists.
@MainActor
final class IconAnimator {
    private var stage: Stage?
    /// The still image that takes over when the movement ends.
    private var resting: NSImage?
    var isPlaying: Bool { stage != nil }
    private(set) var lastRound: ContinuousClock.Instant?
    private weak var button: NSButton?

    /// The long movement plays once in five minutes at most: a widget that goes busy at every refresh must not nag.
    static func goesRound(since last: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Bool {
        last.map { now - $0 >= .seconds(300) } ?? true
    }

    /// The icon's one way in: a new state, or new words for the same one (`new == old`). Those change nothing to see,
    /// so they never cut a movement short, unless movement stopped being welcome meanwhile.
    func update(to new: IconState, from old: IconState, image: NSImage, on button: NSButton, allowed: Bool) {
        if new == old, isPlaying, allowed { resting = image } else { show(new, from: old, image: image, on: button, animated: allowed) }
    }

    /// Ends a movement now, on its still image.
    func settle() {
        guard isPlaying else { return }
        button?.image = resting
        stop()
    }

    /// Clicks go through to the button.
    private final class Stage: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// Whether movement is welcome and could be seen at all.
    static func allowed(setting: Bool, reduceMotion: Bool, lowPower: Bool, visible: Bool) -> Bool {
        setting && !reduceMotion && !lowPower && visible
    }

    /// Shows `new` with its still image, moving there from `old` when `animated`.
    private func show(_ new: IconState, from old: IconState, image: NSImage, on button: NSButton, animated: Bool) {
        stop()
        self.button = button
        button.image = image
        guard animated, new != old, let cell = button.cell as? NSButtonCell else { return }
        let stage = Stage(frame: cell.imageRect(forBounds: button.bounds))
        stage.wantsLayer = true
        button.addSubview(stage)
        self.stage = stage
        resting = image
        // Same size, nothing drawn: the layers stand in for the image until they stop.
        let blank = NSImage(size: image.size, flipped: false) { _ in true }
        blank.isTemplate = true
        blank.accessibilityDescription = image.accessibilityDescription
        button.image = blank
        let now = ContinuousClock.now
        let round = new == .busy && Self.goesRound(since: lastRound, now: now)
        if round { lastRound = now }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.stage === stage else { return }
                self.settle()
            }
        }
        button.effectiveAppearance.performAsCurrentDrawingAppearance { Self.play(new, from: old, round: round, in: stage) }
        CATransaction.commit()
    }

    private func stop() {
        stage?.removeFromSuperview()
        stage = nil
    }

    private static func play(_ new: IconState, from old: IconState, round: Bool, in stage: Stage) {
        guard let root = stage.layer else { return }
        let ink = TileGlyph.ink.cgColor
        let path = TileGlyph.path(from: old, to: new, round: round)
        let duration = path.count == 2 ? 0.5 : 0.15 * Double(path.count - 1)
        for index in 0..<3 {
            var steps = path.map { $0[index] }
            let layer = CALayer()
            let rest = steps[steps.count - 1]
            // The layer rests on its last value, which is what a display that doesn't animate shows.
            layer.bounds.size = rest.rect.size
            layer.position = CGPoint(x: rest.rect.midX, y: rest.rect.midY)
            layer.cornerRadius = rest.radius
            layer.transform = CATransform3DMakeRotation(rest.angle, 0, 0, 1)
            let speaks = index == 2
            layer.backgroundColor = speaks ? new.color?.cgColor ?? ink : ink
            root.addSublayer(layer)
            let arrives = speaks && new == .report && path.count == 2
            if arrives {
                // A report comes in from above.
                steps[0] = rest
                steps[0].rect.origin.y -= 13
                layer.add(moves("opacity", [Float(0), Float(1)], duration), forKey: "appear")
            }
            layer.add(moves("position", steps.map { NSValue(point: NSPoint(x: $0.rect.midX, y: $0.rect.midY)) }, duration), forKey: "move")
            layer.add(moves("bounds.size", steps.map { NSValue(size: $0.rect.size) }, duration), forKey: "size")
            layer.add(moves("cornerRadius", steps.map(\.radius), duration), forKey: "round")
            layer.add(moves("transform.rotation.z", steps.map(\.angle), duration), forKey: "turn")
            if speaks, !arrives {
                let colors = [old.color?.cgColor ?? ink] + Array(repeating: ink, count: steps.count - 2) + [new.color?.cgColor ?? ink]
                layer.add(moves("backgroundColor", colors, duration), forKey: "colour")
            }
        }
    }

    /// Through every value in turn, easing into each one.
    private static func moves(_ key: String, _ values: [Any], _ duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        let ease = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.15, 1)
        animation.timingFunctions = Array(repeating: ease, count: values.count - 1)
        animation.duration = duration
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        return animation
    }
}
