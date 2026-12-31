@testable import EspalierCore
import Testing

struct BookStatusTests {
    @Test func showsEditsOnlyIfNothingElseGoesOn() {
        #expect(BookStatus.ready.label(hasUnusedEdits: false) == .nothing)
        #expect(BookStatus.ready.label(hasUnusedEdits: true) == .edited)
        for status in [BookStatus.opening, .converting, .copying(0.5), .failed("x")] {
            for edited in [true, false] { #expect(status.label(hasUnusedEdits: edited) == .work(status)) }
        }
    }

    /// The same steps as in the app, where the edit that was copied is kept.
    @Test func showsEditsMadeAfterCopying() {
        var edit = MetadataEdit(), used = MetadataEdit()
        func label(_ status: BookStatus) -> BookStatus.Label { status.label(hasUnusedEdits: edit.isUnused(after: used)) }
        edit.title = "One"
        #expect(label(.ready) == .edited)
        used = edit
        #expect(label(.copied) == .work(.copied))
        #expect(label(.ready) == .nothing, "saved, or skipped later")
        edit.series = "S"
        #expect(label(.copied) == .edited && label(.ready) == .edited, "edited again")
        edit = used
        #expect(label(.copied) == .work(.copied), "and back to what was copied")
    }
}
