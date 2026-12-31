import Foundation

/// How wide the fields beside the list are. They can be dragged wider and narrower, but the list keeps its place first.
public struct InspectorWidth: Equatable, Sendable {
    /// The list is never narrower than this.
    public static let list: CGFloat = 500
    /// The window is never narrower than this: wide enough for the toolbar with a Kobo in it, and for the list beside the fields.
    public static let window: CGFloat = 810

    /// The line between the two.
    private static let line: CGFloat = 1
    private static let limits: ClosedRange<CGFloat> = 270...420
    private var wanted: CGFloat = 310

    public init() {}

    /// In a window this wide. If the window gets wider again, so do the fields.
    public func shown(in window: CGFloat) -> CGFloat { min(wanted, Self.most(in: window)) }

    public mutating func set(_ width: CGFloat, in window: CGFloat) {
        wanted = min(max(width, Self.limits.lowerBound), Self.most(in: window))
    }

    /// For someone who can't drag.
    public mutating func step(wider: Bool, in window: CGFloat) { set(shown(in: window) + (wider ? 20 : -20), in: window) }

    private static func most(in window: CGFloat) -> CGFloat { min(max(window - list - line, limits.lowerBound), limits.upperBound) }
}
