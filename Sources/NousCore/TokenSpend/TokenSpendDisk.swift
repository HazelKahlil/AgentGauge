import Darwin
import Foundation

/// Write in the destination directory. Neither the temporary inode nor the
/// installed file is ever readable by other users, even with a permissive umask.
enum TokenSpendDisk {
    @discardableResult
    static func write(_ data: Data, to url: URL) -> Bool {
        let parent = url.deletingLastPathComponent()
        let temporary = parent.appendingPathComponent(".nous-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let fd = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return false }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { Darwin.unlink(temporary.path) }
            guard Darwin.fchmod(fd, 0o600) == 0 else { return false }
            try file.write(contentsOf: data)
            try file.close()
            return Darwin.rename(temporary.path, url.path) == 0
        } catch {
            return false
        }
    }
}
