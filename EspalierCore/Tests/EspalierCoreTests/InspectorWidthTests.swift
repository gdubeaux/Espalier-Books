@testable import EspalierCore
import Foundation
import Testing

struct InspectorWidthTests {
    @Test func staysBetweenItsLimits() {
        var width = InspectorWidth()
        #expect(width.shown(in: 2000) == 310)
        width.set(900, in: 2000)
        #expect(width.shown(in: 2000) == 420)
        width.set(-50, in: 2000)
        #expect(width.shown(in: 2000) == 270)
    }

    @Test func leavesTheListItsPlace() {
        var width = InspectorWidth()
        #expect(width.shown(in: InspectorWidth.window) == 309)
        width.set(400, in: 2000)
        for window in stride(from: InspectorWidth.window, through: 1000, by: 10) {
            #expect(window - width.shown(in: window) - 1 >= InspectorWidth.list)
        }
        #expect(width.shown(in: 850) == 349)
        #expect(width.shown(in: 2000) == 400, "as wide as before in a wide window")
        // Dragging starts from what is there now.
        width.set(width.shown(in: 850) - 10, in: 850)
        #expect(width.shown(in: 2000) == 339)
    }

    @Test func goesInSteps() {
        var width = InspectorWidth()
        width.step(wider: true, in: 2000)
        #expect(width.shown(in: 2000) == 330)
        for _ in 0..<10 { width.step(wider: true, in: 2000) }
        #expect(width.shown(in: 2000) == 420)
        width.step(wider: false, in: 2000)
        #expect(width.shown(in: 2000) == 400)
    }
}
