import Foundation

/// Touch selection for the app wheel.
///
/// A finger lift keeps the highlighted item. The next touch, including the
/// touch that lands for a centre click, must not change that item until the
/// finger has travelled about 15° on the ring. A click commits the item that
/// was highlighted before that touch began, unless the finger deliberately circled.
public struct WheelSelection: Equatable {
    /// Normalized distance from the pad centre. The pad radius is 0.5, so this
    /// is 0.45 of that radius.
    public static let deadZone = 0.225
    public static let travelThreshold = 15.0 * Double.pi / 180.0

    public private(set) var highlighted: Int?
    public private(set) var contactActive = false
    public private(set) var movedEnough = false
    private var highlightAtContactStart: Int?
    private var startAngle: Double?
    private var travelled = 0.0
    private var lastAngle: Double?

    public init() {}

    public mutating func reset() {
        highlighted = nil
        contactActive = false
        movedEnough = false
        highlightAtContactStart = nil
        startAngle = nil
        travelled = 0
        lastAngle = nil
    }

    public mutating func lift() {
        contactActive = false
        movedEnough = false
        highlightAtContactStart = nil
        startAngle = nil
        travelled = 0
        lastAngle = nil
    }

    /// `position` is normalized pad space, origin at the lower-left, centre at 0.5.
    public mutating func touch(at position: CGPoint, itemCount: Int) {
        guard itemCount > 0 else { return }
        let offset = CGPoint(x: position.x - 0.5, y: position.y - 0.5)
        let radius = hypot(offset.x, offset.y)
        let angle = atan2(Double(offset.y), Double(offset.x))

        if !contactActive {
            contactActive = true
            movedEnough = highlighted == nil
            highlightAtContactStart = highlighted
            startAngle = angle
            lastAngle = angle
            travelled = 0
        } else if let lastAngle {
            travelled += abs(Self.shortestAngle(angle - lastAngle))
            self.lastAngle = angle
            if travelled >= Self.travelThreshold { movedEnough = true }
        }

        // Inside the dead zone a touch never selects, including the landing of a click.
        guard radius >= Self.deadZone else { return }
        guard movedEnough else { return }
        if let sector = Self.sector(atOffset: offset, itemCount: itemCount) {
            highlighted = sector
        }
    }

    /// The item a click should launch. A press that has not circled keeps the
    /// selection from before that touch began.
    public func indexToCommit() -> Int? {
        if contactActive && !movedEnough { return highlightAtContactStart }
        return highlighted
    }

    public static func sector(atOffset offset: CGPoint, itemCount: Int) -> Int? {
        guard itemCount > 0 else { return nil }
        let radius = hypot(offset.x, offset.y)
        guard radius >= deadZone else { return nil }
        let step = 2 * Double.pi / Double(itemCount)
        var angle = Double.pi / 2 - atan2(Double(offset.y), Double(offset.x))
        if angle < 0 { angle += 2 * Double.pi }
        return Int((angle + step / 2) / step) % itemCount
    }

    private static func shortestAngle(_ delta: Double) -> Double {
        var value = delta
        while value > .pi { value -= 2 * .pi }
        while value < -.pi { value += 2 * .pi }
        return value
    }
}
