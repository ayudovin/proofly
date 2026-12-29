import CoreGraphics
import Foundation

/// Size and position of the suggestion popup. Rectangles are in AppKit coordinates: y grows upwards.
public enum PopupLayout {
    /// Tried in order: long suggestions get a wider popup before they get a very tall one.
    public static let widths: [CGFloat] = [380, 500, 620]
    static let comfortableHeight: CGFloat = 420
    /// With less room than this beside the anchor, a long suggestion is hard to read, so the popup covers the anchor if it does not fit.
    static let minimumHeight: CGFloat = 240
    static let gap: CGFloat = 8

    /// Index of the screen the anchor is on, or of the nearest one. The anchor can be an empty rectangle.
    public static func screen(for anchor: CGRect, in screens: [CGRect]) -> Int? {
        func distance(_ screen: CGRect) -> CGFloat {
            hypot(max(screen.minX - anchor.midX, 0, anchor.midX - screen.maxX), max(screen.minY - anchor.midY, 0, anchor.midY - screen.maxY))
        }
        return screens.indices.min { distance(screens[$0]) < distance(screens[$1]) }
    }

    /// A width, the height the whole suggestion needs at that width, and the height the popup may take.
    public struct Fit: Equatable, Sendable {
        public let width, needed, maxHeight: CGFloat

        public init(width: CGFloat, needed: CGFloat, maxHeight: CGFloat) {
            self.width = width
            self.needed = needed
            self.maxHeight = maxHeight
        }
    }

    /// Uses the space below or above the anchor if the suggestion fits there at any width, or if there is enough room to scroll.
    /// Otherwise the popup may use the whole area and cover the anchor, which is then usually a large text field whose app
    /// does not report where the last character is.
    public static func fit(near anchor: CGRect, in area: CGRect, height: (CGFloat) -> CGFloat) -> Fit {
        let below = anchor.minY - gap - area.minY, above = area.maxY - anchor.maxY - gap
        let beside = fit(maxHeight: min(max(below, above), area.height), in: area, height: height)
        if beside.needed <= beside.maxHeight || beside.maxHeight >= minimumHeight { return beside }
        return fit(maxHeight: area.height, in: area, height: height)
    }

    /// The narrowest width with a comfortable height, or the widest one that fits in the area.
    private static func fit(maxHeight: CGFloat, in area: CGRect, height: (CGFloat) -> CGFloat) -> Fit {
        var result = Fit(width: 0, needed: .infinity, maxHeight: maxHeight)
        let possible = widths.filter { $0 <= area.width }
        for width in possible.isEmpty ? [area.width] : possible {
            result = Fit(width: width, needed: height(width), maxHeight: maxHeight)
            if result.needed <= min(maxHeight, comfortableHeight) { break }
        }
        return result
    }

    /// Divides the height between texts. A short text gets all it needs, and the long ones share the rest.
    public static func share(_ height: CGFloat, between needs: [CGFloat]) -> [CGFloat] {
        var result = needs
        var left = max(height, 0), waiting = needs.count
        for index in needs.indices.sorted(by: { needs[$0] < needs[$1] }) {
            result[index] = min(needs[index], left / CGFloat(waiting))
            left -= result[index]
            waiting -= 1
        }
        return result
    }

    /// Below the anchor if there is room, otherwise above it, and always inside the area.
    public static func frame(size: CGSize, near anchor: CGRect, in area: CGRect) -> CGRect {
        let size = CGSize(width: min(size.width, area.width), height: min(size.height, area.height))
        var origin = CGPoint(x: anchor.minX, y: anchor.minY - size.height - gap)
        if origin.y < area.minY { origin.y = anchor.maxY + gap }
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        return CGRect(origin: origin, size: size)
    }
}
