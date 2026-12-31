import Foundation

/// What stands at a path. A link is never followed.
enum ItemKind {
    case folder, file, other, missing
    /// Something may be there, but macOS doesn't say what.
    case unknown

    init(at url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            self = [ENOENT, ENOTDIR].contains(errno) ? .missing : .unknown
            return
        }
        switch info.st_mode & S_IFMT {
        case S_IFDIR: self = .folder
        case S_IFREG: self = .file
        default: self = .other
        }
    }
}
