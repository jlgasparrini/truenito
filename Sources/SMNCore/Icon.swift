import AppKit

extension AlertLevel {
    public var color: NSColor {
        switch self {
        case .yellow: .systemYellow
        case .orange: .systemOrange
        case .red: .systemRed
        }
    }
}

/// Menu bar image for the most severe alert: its SF Symbol in the menu bar's text colour plus a
/// coloured level dot (bottom-right). No alert: a plain template icon that macOS tints itself.
/// `dotVisible: false` keeps the same size so blinking doesn't shift neighbouring icons.
public func menuBarImage(for alert: CAPAlert?, dotVisible: Bool = true) -> NSImage {
    let base = symbol(alert?.symbolName ?? "cloud.sun") ?? symbol("cloud")!
    guard let alert else {
        base.isTemplate = true
        base.accessibilityDescription = "Sin alertas del SMN"
        return base
    }
    return composite(base.size, alert, dotVisible: dotVisible) { draw(base, in: $0) }
}

/// A gentle animation of the alert's glyph while it's in force, one frame every `menuBarFrameInterval`:
/// falling drops for rain, a bolt that flickers for storms, a turning snowflake, swaying wind.
/// Empty when the glyph stays still. Every frame has the size of `menuBarImage`, so nothing next to it moves.
public func menuBarFrames(for alert: CAPAlert) -> [NSImage] {
    guard let base = symbol(alert.symbolName) else { return [] }
    switch alert.symbolName {
    case "cloud.bolt.rain":
        guard let rain = symbol("cloud.rain") else { return [] }
        // Mostly rain, with a double flash of the bolt.
        return [rain, rain, rain, rain, base, rain, base, rain, rain, rain].map { glyph in
            composite(base.size, alert) { draw(glyph, in: $0) }
        }
    case "cloud.heavyrain":
        guard let cloud = symbol("cloud") else { return [] }
        return (0..<4).map { step in
            composite(base.size, alert) { rect in
                draw(cloud, in: NSRect(x: rect.minX, y: rect.maxY - cloud.size.height, width: cloud.size.width, height: cloud.size.height))
                drops(below: rect.height - cloud.size.height + 1.5, width: rect.width, step: step)
            }
        }
    case "snowflake":
        // Six-fold: turning 60° looks like a full turn.
        return (0..<6).map { step in
            composite(base.size, alert) { rect in
                let t = NSAffineTransform()
                t.translateX(by: rect.midX, yBy: rect.midY)
                t.rotate(byDegrees: Double(step) * 10)
                t.translateX(by: -rect.midX, yBy: -rect.midY)
                t.concat()
                draw(base, in: rect)
            }
        }
    case "wind":
        return [0, 0.75, 1.5, 0.75].map { dx in
            composite(base.size, alert) { draw(base, in: $0.offsetBy(dx: dx - 0.75, dy: 0)) }
        }
    default:
        return []
    }
}

public let menuBarFrameInterval: Duration = .milliseconds(200)

private func symbol(_ name: String) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular))
}

/// Centred horizontally, top-aligned: variants of a cloud keep the cloud in place.
private func draw(_ glyph: NSImage, in rect: NSRect) {
    glyph.draw(in: NSRect(x: rect.midX - glyph.size.width / 2, y: rect.maxY - glyph.size.height,
                          width: glyph.size.width, height: glyph.size.height))
}

/// Three slanted drops under the cloud, falling a little with each step and wrapping around.
private func drops(below top: CGFloat, width: CGFloat, step: Int) {
    let path = NSBezierPath()
    path.lineWidth = 1.1
    path.lineCapStyle = .round
    let length: CGFloat = 2.6, fall = top
    for column in 0..<3 {
        let x = width * (0.32 + 0.2 * CGFloat(column))
        let y = top - 0.5 - ((CGFloat(step) + CGFloat(column) * 1.3) * fall / 4).truncatingRemainder(dividingBy: fall)
        path.move(to: NSPoint(x: x, y: y))
        path.line(to: NSPoint(x: x - 0.9, y: y - length))
    }
    NSColor.black.setStroke()
    path.stroke()
}

/// Glyph tinted with labelColor, resolved against the menu bar's appearance at draw time, plus the level dot.
private func composite(_ glyphSize: NSSize, _ alert: CAPAlert, dotVisible: Bool = true, drawGlyph: @escaping (NSRect) -> Void) -> NSImage {
    let dot: CGFloat = 7
    let size = NSSize(width: glyphSize.width + 3, height: max(glyphSize.height, 16))
    let color = alert.level.color
    let image = NSImage(size: size, flipped: false) { rect in
        let glyphRect = NSRect(x: 0, y: (rect.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: glyphRect.insetBy(dx: -2, dy: 0)).addClip()       // drops and turns stay inside the glyph's box
        drawGlyph(glyphRect)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.labelColor.set()
        rect.fill(using: .sourceAtop)
        guard dotVisible else { return true }
        let dotRect = NSRect(x: rect.maxX - dot, y: 0, width: dot, height: dot)
        NSGraphicsContext.current?.compositingOperation = .clear      // transparent ring around the dot
        NSBezierPath(ovalIn: dotRect.insetBy(dx: -1.5, dy: -1.5)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        color.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
        return true
    }
    image.isTemplate = false
    image.accessibilityDescription = "\(alert.levelLabel) del SMN: \(alert.event)"
    return image
}
