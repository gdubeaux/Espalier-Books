import Foundation

/// Folders that Espalier made for itself and couldn't remove, because it crashed or was cut off.
enum Leftovers {
    /// Removes the folders whose run is gone. `process` reads the process number from a name, or gives `nil` if the name isn't
    /// exactly one of ours. Only real folders of this user are removed, and nothing is reached through a link.
    static func remove(in parent: URL, process: (String) -> pid_t?, isRunning: (pid_t) -> Bool) {
        guard ItemKind(at: parent) == .folder else { return }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [] {
            guard let process = process(name), !isRunning(process) else { continue }
            let folder = parent.appending(path: name, directoryHint: .notDirectory)
            var info = stat()
            guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    static func number(_ text: Substring) -> pid_t? {
        guard text.first != "0", let number = pid_t(text), number > 0 else { return nil }
        return number
    }
}

public enum RunningProcess {
    /// Only the one answer that means "no such process" counts as gone. Any other can be a process of someone else.
    public static func exists(_ process: pid_t) -> Bool { kill(process, 0) == 0 || errno != ESRCH }
}
