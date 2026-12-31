import Foundation

/// Every failure Espalier can report, worded for the person using it.
public enum EspalierError: Error, Equatable, Sendable {
    case notAnEPUB
    case damaged(String)
    case drm(String)
    case unsafe(String)
    case invalidEdit(String)
    /// `nil` if the book itself is the reason.
    case conversionFailed(String?)
    case originalFile
    case alreadyExists(String)
    case koboDisconnected
    /// A book wasn't copied because of a second Kobo.
    case severalKobos
    /// The same for the library.
    case severalKobosForLibrary
    case koboFull(needed: Int64, available: Int64)
    case koboReadOnly
    case accessDenied(String)
    case verificationFailed
    case ejectFailed(String)
    case koboLibrary(String)
    case koboLibraryDamaged
    case cancelled
    case unreadable
    case fileProblem(String)
}

extension EspalierError {
    static let macFull = fileProblem("This Mac’s disk is full.")

    /// For something this Mac couldn't do, as opposed to the Kobo.
    static func onThisMac(_ error: Error, otherwise: String) -> EspalierError {
        isDiskFull(error) ? macFull : fileProblem(otherwise)
    }

    /// For a book that is being added to the list. It's read only once, so trying again means adding it again.
    public static func whileAdding(_ error: Error) -> EspalierError {
        if let error = error as? EspalierError, error != .unreadable { return error }
        return onThisMac(error, otherwise: "This file can’t be read. Check that you can open it, then remove it from the list and add it again.")
    }

    static func isDiskFull(_ error: Error) -> Bool {
        let error = error as NSError
        return ([error] + error.underlyingErrors.map { $0 as NSError }).contains {
            $0.domain == NSCocoaErrorDomain && $0.code == CocoaError.fileWriteOutOfSpace.rawValue
                || $0.domain == NSPOSIXErrorDomain && [ENOSPC, EDQUOT].contains(Int32($0.code))
        }
    }
}

extension EspalierError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notAnEPUB:
            "This file isn’t an EPUB."
        case .damaged(let detail):
            "This EPUB is damaged: \(detail)"
        case .drm(let scheme):
            "This book is protected by DRM (\(scheme)). Espalier Books can’t edit, convert or copy it."
        case .unsafe(let detail):
            "Espalier Books refused this file because it looks unsafe: \(detail)"
        case .invalidEdit(let detail):
            detail
        case .conversionFailed(let detail?):
            "This book couldn’t be converted to KEPUB: \(detail)"
        case .conversionFailed(nil):
            "This book couldn’t be converted to KEPUB. You can still save a copy as EPUB."
        case .originalFile:
            "That’s the original file. Save a Copy never replaces an original, so choose another name or folder."
        case .alreadyExists(let name):
            "“\(name)” is already there."
        case .koboDisconnected:
            "The Kobo was unplugged before the copy finished. Connect it and copy the book again."
        case .severalKobos:
            "More than one Kobo is connected, so this book wasn’t copied. Eject all but the one you want to use, then copy it again."
        case .severalKobosForLibrary:
            "More than one Kobo is connected, so no library was changed. Eject all but the one you want to use, then try again."
        case .koboFull(let needed, let available):
            """
            There isn’t enough space on the Kobo. This book needs \(needed.formatted(.byteCount(style: .file))) \
            and \(available.formatted(.byteCount(style: .file))) is free.
            """
        case .koboReadOnly:
            "The Kobo is read-only at the moment. Eject it, reconnect it and try again."
        case .accessDenied(let what):
            "macOS didn’t let Espalier Books use “\(what)”."
        case .verificationFailed:
            "The copy on the Kobo didn’t match the book, so Espalier Books removed it. Try again."
        case .ejectFailed(let detail):
            "The Kobo couldn’t be ejected, so don’t unplug it yet. \(detail)"
        case .koboLibrary(let detail):
            detail
        case .koboLibraryDamaged:
            "The Kobo’s library looks damaged."
        case .cancelled:
            "Stopped."
        case .unreadable:
            "This file can’t be read. Try again."
        case .fileProblem(let detail):
            detail
        }
    }
}

extension Error {
    /// The plain reason to show for any error. What macOS says about its own errors is never shown.
    public var plainReason: String {
        if self is CancellationError { return EspalierError.cancelled.plainReason }
        if let error = self as? EspalierError { return error.errorDescription! }
        if let problem = self as? LibraryProblem { return problem.errorDescription! }
        if let error = self as? DriveError { return error.errorDescription! }
        return EspalierError.onThisMac(self, otherwise: "Something went wrong, and Espalier Books can’t say what. Try again.").errorDescription!
    }
}
