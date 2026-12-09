import AppKit

enum NotchGeometry {
    static func rect(screen: CGRect, topInset: CGFloat, left: CGRect?, right: CGRect?) -> CGRect? {
        guard topInset > 0, topInset < screen.height,
              let left, let right, left.width > 0, right.width > 0,
              left.maxX < right.minX, left.maxX > screen.minX, right.minX < screen.maxX else { return nil }
        return CGRect(x: left.maxX, y: screen.maxY - topInset,
                      width: right.minX - left.maxX, height: topInset)
    }

    static func visible(state: MicState, enabled: Bool, paused: Bool,
                        unavailable: Bool) -> Bool {
        enabled && !paused && !unavailable && (state == .unmuted || state == .muted)
    }
}

/// Small, click-through panels; never covers an entire screen or takes keyboard focus.
final class NotchGlow {
    static let sizeRange = 0.1...1.5

    private(set) var panels: [NSPanel] = []
    private var state: MicState?
    private var size: Double?

    static var hasNotchedDisplay: Bool {
        NSScreen.screens.contains {
            NotchGeometry.rect(screen: $0.frame, topInset: $0.safeAreaInsets.top,
                               left: $0.auxiliaryTopLeftArea, right: $0.auxiliaryTopRightArea) != nil
        }
    }

    func update(state: MicState, visible: Bool, time: TimeInterval, size: Double = 1) {
        guard visible else { hide(); return }
        let size = size.isFinite ? min(Self.sizeRange.upperBound, max(Self.sizeRange.lowerBound, size)) : 1
        if self.state != state || self.size != size {
            hide()
            self.state = state
            self.size = size
            for screen in NSScreen.screens {
                guard let notch = NotchGeometry.rect(screen: screen.frame, topInset: screen.safeAreaInsets.top,
                    left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea) else { continue }
                let margin = 48 * size
                let sideMargin = max(48 * size, 4.5 * Self.wingLength(size: size))
                let frame = CGRect(x: notch.minX - sideMargin, y: notch.minY - margin,
                                   width: notch.width + sideMargin * 2, height: notch.height + margin)
                let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.ignoresMouseEvents = true
                panel.hidesOnDeactivate = false
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                panel.sharingType = .none
                let view = NSImageView(frame: CGRect(origin: .zero, size: frame.size))
                view.image = Self.image(size: frame.size, notchWidth: notch.width,
                                        notchHeight: notch.height, scale: screen.backingScaleFactor,
                                        live: state == .unmuted, glowSize: size)
                view.setAccessibilityElement(false)
                panel.contentView = view
                panels.append(panel)
                panel.orderFrontRegardless()
            }
        }
        let intensity = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 :
            Double(Effects.menuBarColor(state: state, paused: false, time: time).r) / 255
        panels.forEach { $0.alphaValue = state == .unmuted ? intensity : 1 }
    }

    func hide() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        state = nil
        size = nil
    }

    private static func wingLength(size: Double) -> Double {
        32 * pow(max(0, 2 * size - 1), 2)
    }

    private struct Segment {
        let start: CGPoint
        let end: CGPoint
        let center: CGPoint?
        let radius: CGFloat
        let startAngle: CGFloat
        let endAngle: CGFloat

        init(from start: CGPoint, to end: CGPoint) {
            self.start = start
            self.end = end
            center = nil
            radius = 0
            startAngle = 0
            endAngle = 0
        }

        init(center: CGPoint, radius: CGFloat, from: CGFloat, to: CGFloat) {
            self.center = center
            self.radius = radius
            startAngle = from
            endAngle = to
            start = CGPoint(x: center.x + radius * cos(from), y: center.y + radius * sin(from))
            end = CGPoint(x: center.x + radius * cos(to), y: center.y + radius * sin(to))
        }

        var length: CGFloat {
            center == nil ? hypot(end.x - start.x, end.y - start.y) : radius * abs(endAngle - startAngle)
        }

        func prefix(_ length: CGFloat) -> Segment {
            let fraction = min(1, length / self.length)
            if let center {
                return Segment(center: center, radius: radius, from: startAngle,
                               to: startAngle + (endAngle - startAngle) * fraction)
            }
            return Segment(from: start, to: CGPoint(x: start.x + (end.x - start.x) * fraction,
                                                    y: start.y + (end.y - start.y) * fraction))
        }

        func distance(to point: CGPoint) -> CGFloat {
            if let center {
                var angle = atan2(point.y - center.y, point.x - center.x)
                if angle < 0 { angle += 2 * .pi }
                if angle >= min(startAngle, endAngle) && angle <= max(startAngle, endAngle) {
                    return abs(hypot(point.x - center.x, point.y - center.y) - radius)
                }
                return min(hypot(point.x - start.x, point.y - start.y),
                           hypot(point.x - end.x, point.y - end.y))
            }
            let dx = end.x - start.x, dy = end.y - start.y
            let t = min(1, max(0, ((point.x - start.x) * dx + (point.y - start.y) * dy) /
                (dx * dx + dy * dy)))
            return hypot(point.x - start.x - t * dx, point.y - start.y - t * dy)
        }
    }

    static func image(size: CGSize, notchWidth: CGFloat, notchHeight: CGFloat,
                      scale: CGFloat, live: Bool, glowSize: Double = 1) -> NSImage? {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: .alphaNonpremultiplied,
            bytesPerRow: width * 4, bitsPerPixel: 32), let pixels = bitmap.bitmapData else {
            Log.info("Could not allocate notch glow image")
            return nil
        }
        let radius = min(9, notchHeight / 3)
        let halfWidth = notchWidth / 2
        let contour: [Segment] = [
            Segment(from: CGPoint(x: 0, y: notchHeight), to: CGPoint(x: halfWidth - radius, y: notchHeight)),
            Segment(center: CGPoint(x: halfWidth - radius, y: notchHeight - radius),
                    radius: radius, from: .pi / 2, to: 0),
            Segment(from: CGPoint(x: halfWidth, y: notchHeight - radius), to: CGPoint(x: halfWidth, y: radius)),
            Segment(center: CGPoint(x: halfWidth + radius, y: radius),
                    radius: radius, from: .pi, to: 1.5 * .pi)
        ]
        let reach = min(1, max(0, 2 * glowSize - 1))
        let minimumLength = halfWidth * min(glowSize, 0.5)
        var remaining = minimumLength + (contour.reduce(0) { $0 + $1.length } - minimumLength) * reach
        remaining += Self.wingLength(size: glowSize)
        let fullPath = contour + [
            Segment(from: CGPoint(x: halfWidth + radius, y: 0),
                    to: CGPoint(x: halfWidth + radius + max(1, Self.wingLength(size: glowSize)), y: 0))
        ]
        var path: [Segment] = []
        for segment in fullPath where remaining > 0 {
            path.append(segment.prefix(remaining))
            remaining -= segment.length
        }
        let pathLength = path.reduce(0) { $0 + $1.length }
        let featherLength = min(pathLength / 2, Self.wingLength(size: glowSize) + 32)
        let endpointX = path.last?.end.x ?? 0
        let transition = min(1, max(0, (glowSize - 0.85) / 0.15))
        let featherStrength = transition * transition * (3 - 2 * transition)
        for y in 0..<height {
            for x in 0..<width {
                let px = (CGFloat(x) + 0.5) / scale
                let py = (CGFloat(y) + 0.5) / scale
                // Mirror a growing half-contour; distance gives both edges and endpoints a soft falloff.
                let point = CGPoint(x: abs(px - size.width / 2), y: py)
                let distance = path.reduce(CGFloat.infinity) { min($0, $1.distance(to: point)) }
                // Use a continuous horizontal fade so contour corners cannot create seams.
                // Leave 50-85% untouched.
                let progress = max(0, (point.x - (endpointX - featherLength)) / featherLength)
                let taper = 1 - featherStrength * (1 - exp(-4.5 * progress * progress))
                let alpha = min(0.98, 0.82 * exp(-0.5 * pow(distance / (6 * glowSize), 2)) +
                    0.25 * exp(-0.5 * pow(distance / (16 * glowSize), 2))) * taper
                let offset = y * bitmap.bytesPerRow + x * 4
                pixels[offset] = live ? 235 : 0
                pixels[offset + 1] = live ? 4 : 255
                pixels[offset + 2] = live ? 16 : 24
                pixels[offset + 3] = UInt8((alpha * 255).rounded())
            }
        }
        bitmap.size = size
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }
}
