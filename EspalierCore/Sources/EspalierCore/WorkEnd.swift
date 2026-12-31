import AppKit

/// How a piece of work ended, once you answered what it asked.
public enum WorkEnd: Sendable {
    case done
    /// A yes to a question started more work.
    case goesOn(Task<WorkEnd, Never>)
    /// You asked how to go back to a backup, and Help says it.
    case asksForHelp
    /// The bar at the bottom says what went wrong, and nothing else does.
    case needsReading

    /// Whether to quit, if you chose to quit while this was going on. Help and the bar at the bottom need the app.
    var quits: Bool {
        switch self {
        case .done, .goesOn: true
        case .asksForHelp, .needsReading: false
        }
    }

    /// Waits for a piece of work and for everything that followed from it, because a yes would otherwise be lost.
    static func last(after work: Task<WorkEnd, Never>) async -> WorkEnd {
        var end = await work.value
        while case .goesOn(let next) = end { end = await next.value }
        return end
    }

    /// What the window does while series are added, and what it asks at the end.
    @MainActor public struct Steps {
        /// Called at once for each piece of work, so that quitting knows of it.
        let started: (Task<WorkEnd, Never>) -> Void
        let ask: (Question) -> Bool
        let show: (LibraryProblem) -> LibraryProblem.Answer
        let help: () -> Void
        /// For the bar at the bottom.
        let say: (any Error) -> Void

        public init(started: @escaping (Task<WorkEnd, Never>) -> Void, ask: @escaping (Question) -> Bool,
                    show: @escaping (LibraryProblem) -> LibraryProblem.Answer, help: @escaping () -> Void, say: @escaping (any Error) -> Void) {
            (self.started, self.ask, self.show, self.help, self.say) = (started, ask, show, help, say)
        }
    }

    /// Adds series with `add`, which returns why it failed. If it asks about an untested Kobo, a yes starts it again with that yes.
    @discardableResult @MainActor public static func addingSeries(_ steps: Steps, accepting accepted: UntestedKobo? = nil,
                                                                  _ add: @escaping (UntestedKobo?) async -> (any Error)?) -> Task<WorkEnd, Never> {
        let work = Task { () -> WorkEnd in
            switch await add(accepted) {
            case nil: return .done
            case let untested as UntestedKobo:
                return steps.ask(untested.question) ? .goesOn(addingSeries(steps, accepting: untested, add)) : .done
            // Too much to read, and too important, for the bar at the bottom.
            case let problem as LibraryProblem:
                guard steps.show(problem) == .goBack else { return .done }
                steps.help()
                return .asksForHelp
            case let failure?:
                steps.say(failure)
                return .needsReading
            }
        }
        steps.started(work)
        return work
    }
}

/// What to tell macOS when you quit.
public enum Quitting {
    /// Asks, if there is something to ask. If work is going on, `ended` says later how it ended and whether to quit.
    ///
    /// `running` is the work that goes on now, and `stop` ends it early if it can be stopped.
    @MainActor public static func reply(to question: Question?, ask: (Question) -> Bool, running: () -> Task<WorkEnd, Never>?,
                                        stop: () -> Task<WorkEnd, Never>?,
                                        ended: @escaping (WorkEnd, _ quits: Bool) -> Void) -> NSApplication.TerminateReply {
        guard let question else { return .terminateNow }
        // It can end while the question is open, and what you answered then counts too.
        let before = running()
        guard ask(question) else { return .terminateCancel }
        let all = [before, stop()].compactMap(\.self)
        guard !all.isEmpty else { return .terminateNow }
        Task {
            var end = WorkEnd.done
            for work in all where end.quits { end = await WorkEnd.last(after: work) }
            ended(end, end.quits)
        }
        return .terminateLater
    }
}
