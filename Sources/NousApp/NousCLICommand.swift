import Foundation

enum NousCLICommand {
    static func json(bundleURL: URL = Bundle.main.bundleURL) -> String {
        let executablePath = bundleURL
            .appending(path: "Contents/MacOS/Nous", directoryHint: .notDirectory)
            .path(percentEncoded: false)
        return "\(shellEscape(executablePath)) --json"
    }

    private static func shellEscape(_ path: String) -> String {
        guard !path.isEmpty else { return "''" }
        let isBareSafe = path.utf8.first != UInt8(ascii: "-") && path.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "/"),
                 UInt8(ascii: "."),
                 UInt8(ascii: "_"),
                 UInt8(ascii: "-"):
                return true
            default:
                return false
            }
        }
        if isBareSafe {
            return path
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
