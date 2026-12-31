import AppKit
@testable import EspalierCore
import Testing

/// Quitting while series are added waits for the end, and for what you answer there.
@MainActor struct WorkEndTests {
    /// Stands in for the window: it keeps the work that's going on, and writes down what happens.
    @MainActor private final class Window {
        var steps: [String] = []
        var work: Task<WorkEnd, Never>?
        var saysYes = true
        var answer = LibraryProblem.Answer.ok

        /// Adds series, and each try ends like this.
        func add(_ failures: (any Error)?...) {
            var left = failures
            let window = WorkEnd.Steps(started: { self.work = $0; self.steps.append("started") }, ask: { _ in self.saysYes },
                                       show: { _ in self.steps.append("shown"); return self.answer }, help: { self.steps.append("help") },
                                       say: { _ in self.steps.append("said") })
            WorkEnd.addingSeries(window) { _ in
                // As long as a real one, compared with everything else here.
                try? await Task.sleep(for: .milliseconds(50))
                self.steps.append("ended")
                self.work = nil
                return left.removeFirst()
            }
        }

        /// Quits, and returns whether the app is gone in the end. `whileAsked` runs while the question is open.
        func quit(whileAsked: () -> Void = {}) async -> Bool {
            await withCheckedContinuation { done in
                let reply = Quitting.reply(to: .quitting(unusedEdits: 0, canStop: false), ask: { _ in whileAsked(); return true },
                                           running: { self.work }, stop: { self.work }) { _, quits in done.resume(returning: quits) }
                if reply != .terminateLater { done.resume(returning: reply == .terminateNow) }
            }
        }
    }

    private let window = Window()
    private let untested = UntestedKobo(KoboVersions(software: nil, library: nil), tested: [], fixesNames: false)!

    @Test func aYesIsCarriedOutBeforeTheAppQuits() async {
        window.add(untested, nil)
        #expect(await window.quit())
        #expect(window.steps == ["started", "ended", "started", "ended"])
    }

    @Test func cancelQuits() async {
        window.saysYes = false
        window.add(untested)
        #expect(await window.quit())
        #expect(window.steps == ["started", "ended"])
    }

    @Test func helpKeepsTheAppOpen() async {
        window.answer = .goBack
        window.add(LibraryProblem.unpluggedBeforeWriting)
        #expect(await !window.quit())
        #expect(window.steps == ["started", "ended", "shown", "help"])
        window.add(untested, LibraryProblem.unpluggedBeforeWriting)
        #expect(await !window.quit(), "also after a yes")
    }

    @Test func aMessageThatWasReadQuits() async {
        for answer in [LibraryProblem.Answer.ok, .showBackups] {
            window.answer = answer
            window.add(LibraryProblem.unpluggedBeforeWriting)
            #expect(await window.quit())
        }
        window.add(nil)
        #expect(await window.quit())
    }

    /// The bar at the bottom goes with the app, so nobody would know that the series weren't added.
    @Test func theBarAtTheBottomKeepsTheAppOpen() async {
        window.add(untested, EspalierError.severalKobosForLibrary)
        #expect(await !window.quit())
        #expect(window.steps == ["started", "ended", "started", "ended", "said"], "without Help")
        window.add(EspalierError.severalKobosForLibrary)
        #expect(await !window.quit())
    }

    /// The work ends while the question about quitting is open, and its message comes on top.
    @Test func whatHappensWhileTheQuestionIsOpenCounts() async {
        for (failure, quits) in [(LibraryProblem.unpluggedBeforeWriting, false), (EspalierError.severalKobosForLibrary, false), (nil, true)] as [((any Error)?, Bool)] {
            window.answer = .goBack
            window.add(failure)
            let work = window.work!
            _ = await work.value
            // As it was when the question came up, and gone at the answer.
            window.work = work
            #expect(await window.quit { window.work = nil } == quits)
        }
    }

    @Test func asksOnlyIfThereIsSomethingToAsk() {
        func reply(_ question: Question?, _ yes: Bool) -> NSApplication.TerminateReply {
            Quitting.reply(to: question, ask: { _ in yes }, running: { nil }, stop: { nil }) { _, _ in Issue.record("there was no work") }
        }
        let question = Question.quitting(unusedEdits: 1, canStop: nil)
        #expect(reply(nil, false) == .terminateNow)
        #expect(reply(question, false) == .terminateCancel)
        #expect(reply(question, true) == .terminateNow)
    }
}
