import AppKit

/// Ekiben's mark: the app icon's bento in outline, one wide compartment over two, as the panel packs your widgets.
/// Drawn, not a file, so it is crisp at any scale; a template image, so it follows the menu bar.
enum BentoGlyph {
    static func image(height: CGFloat) -> NSImage {
        let size = NSSize(width: (height * 8 / 7).rounded(), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            let line = max(1.25, height / 11)
            let box = rect.insetBy(dx: line / 2, dy: line / 2)
            NSColor.black.setStroke()
            let outline = NSBezierPath(roundedRect: box, xRadius: height / 4.5, yRadius: height / 4.5)
            outline.lineWidth = line
            outline.stroke()
            let shelf = box.minY + box.height * 0.55
            let dividers = NSBezierPath()
            dividers.move(to: NSPoint(x: box.minX, y: shelf))
            dividers.line(to: NSPoint(x: box.maxX, y: shelf))
            dividers.move(to: NSPoint(x: box.midX, y: box.minY))
            dividers.line(to: NSPoint(x: box.midX, y: shelf))
            dividers.lineWidth = line
            dividers.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
