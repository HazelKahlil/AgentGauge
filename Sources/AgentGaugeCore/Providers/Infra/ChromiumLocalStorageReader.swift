import Foundation

/// Pure-Swift, read-only LevelDB reader for Chromium `Local Storage/leveldb` directories.
/// Reads `.ldb`/`.sst` tables (with Snappy decompression & index-block prefix pruning) and `.log` WAL files,
/// requiring zero Keychain access and never locking or mutating live browser files.
public enum ChromiumLocalStorageReader {
    /// Chromium Local Storage key prefix format: `_<origin>\0\x01<key>` (UTF-8) or `_<origin>\0\x00<utf16-le-key>`.
    public static func readEntries(
        forOrigin origin: String,
        matchingKeys wantedKeys: Set<String>? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        customDirectories: [URL]? = nil
    ) -> [String: String] {
        let dirs = customDirectories ?? discoverChromiumLocalStorageDirectories(homeDirectory: homeDirectory)
        var merged: [String: (seq: UInt64, value: String?)] = [:]
        for dir in dirs {
            let entries = readDirectory(dir, origin: origin, wantedKeys: wantedKeys)
            for (k, v) in entries {
                if let existing = merged[k], existing.seq >= v.seq { continue }
                merged[k] = v
            }
        }
        var out: [String: String] = [:]
        for (k, v) in merged {
            if let str = v.value {
                out[k] = str
            }
        }
        return out
    }

    /// Reads entries from a single LevelDB directory (also directly callable from unit tests).
    public static func readDirectory(
        _ directory: URL,
        origin: String,
        wantedKeys: Set<String>? = nil
    ) -> [String: (seq: UInt64, value: String?)] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [:]
        }

        let cleanOrigin = origin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let prefixBytes = Data("_\(cleanOrigin)".utf8) + Data([0x00])
        var results: [String: (seq: UInt64, value: String?)] = [:]

        // 1. Read SSTables (.ldb / .sst)
        for url in items {
            let ext = url.pathExtension.lowercased()
            guard ext == "ldb" || ext == "sst" else { continue }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count >= 48 else { continue }
            parseSSTable(data: data, originPrefix: prefixBytes, wantedKeys: wantedKeys, into: &results)
        }

        // 2. Read Write-Ahead Logs (.log) — newest updates live here before compaction
        for url in items where url.pathExtension.lowercased() == "log" {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { continue }
            parseWALLog(data: data, originPrefix: prefixBytes, wantedKeys: wantedKeys, into: &results)
        }

        return results
    }

    public static func discoverChromiumLocalStorageDirectories(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        let fm = FileManager.default
        var dirs: [URL] = []
        let chromiumRoots: [String] = BrowserCookieImporter.standardSources.compactMap { src in
            if case .chromium(_, _, let rel, _) = src { return rel }
            return nil
        }

        for rel in chromiumRoots {
            let root = homeDirectory.appendingPathComponent(rel, isDirectory: true)
            guard fm.fileExists(atPath: root.path) else { continue }

            // Prioritize active profile from `Local State` if present, then Default + Profile *
            var profileNames: [String] = []
            if let lsData = try? Data(contentsOf: root.appendingPathComponent("Local State")),
               let lsJSON = try? JSONSerialization.jsonObject(with: lsData) as? [String: Any],
               let profile = lsJSON["profile"] as? [String: Any],
               let lastUsed = profile["last_used"] as? String, !lastUsed.isEmpty {
                profileNames.append(lastUsed)
            }
            if !profileNames.contains("Default") {
                profileNames.append("Default")
            }
            if let children = try? fm.contentsOfDirectory(atPath: root.path) {
                for name in children.sorted() where name.hasPrefix("Profile ") && !profileNames.contains(name) {
                    profileNames.append(name)
                }
            }

            for profile in profileNames {
                let ldb = root
                    .appendingPathComponent(profile, isDirectory: true)
                    .appendingPathComponent("Local Storage", isDirectory: true)
                    .appendingPathComponent("leveldb", isDirectory: true)
                if fm.fileExists(atPath: ldb.path) {
                    dirs.append(ldb)
                }
            }
        }
        return dirs
    }

    // MARK: - LevelDB SSTable Parser (with index pruning & Snappy decompression)

    private static let tableMagic: UInt64 = 0xdb4775248b80fb57

    private static func parseSSTable(
        data: Data,
        originPrefix: Data,
        wantedKeys: Set<String>?,
        into results: inout [String: (seq: UInt64, value: String?)]
    ) {
        let count = data.count
        guard count >= 48 else { return }
        let footerStart = count - 48
        let magic = readUInt64LE(data, at: count - 8)
        guard magic == tableMagic else { return }

        var fPos = footerStart
        // Skip metaindex handle
        guard let _ = decodeVarint64(data, pos: &fPos),
              let _ = decodeVarint64(data, pos: &fPos),
              let indexOffset = decodeVarint64(data, pos: &fPos),
              let indexSize = decodeVarint64(data, pos: &fPos) else {
            return
        }

        guard let indexBlock = readBlock(data: data, offset: Int(indexOffset), size: Int(indexSize)) else {
            return
        }

        var dataHandles: [(offset: Int, size: Int)] = []
        iterateBlockEntries(indexBlock) { sepKey, handleBytes in
            // Index separator key is >= largest key in block. If separator < originPrefix (ignoring 8-byte internal trailer), skip!
            let userSep = sepKey.count >= 8 ? sepKey.dropLast(8) : sepKey
            if lexicographicallyLess(userSep, originPrefix) {
                return true
            }
            var hPos = 0
            if let off = decodeVarint64(handleBytes, pos: &hPos),
               let sz = decodeVarint64(handleBytes, pos: &hPos) {
                dataHandles.append((Int(off), Int(sz)))
            }
            return true
        }

        for handle in dataHandles {
            guard let block = readBlock(data: data, offset: handle.offset, size: handle.size) else { continue }
            iterateBlockEntries(block) { internalKey, valueBytes in
                guard internalKey.count >= 8 else { return true }
                let userKey = internalKey.prefix(internalKey.count - 8)
                guard userKey.starts(with: originPrefix) else { return true }

                let tag = readUInt64LE(internalKey, at: internalKey.count - 8)
                let kind = UInt8(tag & 0xFF) // 0 = deletion, 1 = value
                let seq = tag >> 8

                guard let keyName = decodeStorageKey(userKey.dropFirst(originPrefix.count)) else { return true }
                if let wantedKeys, !wantedKeys.contains(keyName) { return true }

                let decodedValue: String? = (kind == 1) ? decodeStorageValue(valueBytes) : nil
                if let existing = results[keyName], existing.seq >= seq { return true }
                results[keyName] = (seq, decodedValue)
                return true
            }
        }
    }

    private static func readBlock(data: Data, offset: Int, size: Int) -> Data? {
        guard offset >= 0, size >= 0, offset + size + 5 <= data.count else { return nil }
        let raw = data.subdata(in: offset..<(offset + size))
        let compressionType = data[offset + size]
        switch compressionType {
        case 0: // none
            return raw
        case 1: // snappy
            return snappyDecompress(raw)
        default:
            return nil
        }
    }

    private static func iterateBlockEntries(_ block: Data, body: (Data, Data) -> Bool) {
        guard block.count >= 4 else { return }
        let numRestarts = Int(readUInt32LE(block, at: block.count - 4))
        let dataEnd = block.count - 4 - numRestarts * 4
        guard numRestarts >= 0, dataEnd >= 0, dataEnd <= block.count else { return }

        var pos = 0
        var lastKey = Data()
        while pos < dataEnd {
            guard let shared = decodeVarint64(block, pos: &pos),
                  let nonShared = decodeVarint64(block, pos: &pos),
                  let valLen = decodeVarint64(block, pos: &pos) else {
                break
            }
            let s = Int(shared), ns = Int(nonShared), vl = Int(valLen)
            guard s <= lastKey.count, pos + ns + vl <= dataEnd else { break }

            var key = Data(lastKey.prefix(s))
            key.append(block.subdata(in: pos..<(pos + ns)))
            pos += ns
            let val = block.subdata(in: pos..<(pos + vl))
            pos += vl
            lastKey = key

            if !body(key, val) { break }
        }
    }

    // MARK: - LevelDB WAL `.log` Parser

    private static func parseWALLog(
        data: Data,
        originPrefix: Data,
        wantedKeys: Set<String>?,
        into results: inout [String: (seq: UInt64, value: String?)]
    ) {
        let blockSize = 32_768
        var offset = 0
        var fragmented = Data()
        var inFragment = false

        while offset < data.count {
            let blockOffset = offset % blockSize
            let remainingInBlock = blockSize - blockOffset
            if remainingInBlock < 7 {
                offset += remainingInBlock
                continue
            }
            guard offset + 7 <= data.count else { break }
            let length = Int(data[offset + 4]) | (Int(data[offset + 5]) << 8)
            let recType = data[offset + 6]
            offset += 7
            guard offset + length <= data.count else { break }
            let payload = data.subdata(in: offset..<(offset + length))
            offset += length

            switch recType {
            case 1: // kFullType
                inFragment = false
                fragmented.removeAll(keepingCapacity: true)
                parseWriteBatch(payload, originPrefix: originPrefix, wantedKeys: wantedKeys, into: &results)
            case 2: // kFirstType
                fragmented = payload
                inFragment = true
            case 3: // kMiddleType
                if inFragment { fragmented.append(payload) }
            case 4: // kLastType
                if inFragment {
                    fragmented.append(payload)
                    inFragment = false
                    parseWriteBatch(fragmented, originPrefix: originPrefix, wantedKeys: wantedKeys, into: &results)
                    fragmented.removeAll(keepingCapacity: true)
                }
            default:
                break
            }
        }
    }

    private static func parseWriteBatch(
        _ batch: Data,
        originPrefix: Data,
        wantedKeys: Set<String>?,
        into results: inout [String: (seq: UInt64, value: String?)]
    ) {
        guard batch.count >= 12 else { return }
        var seq = readUInt64LE(batch, at: 0)
        var pos = 12
        while pos < batch.count {
            let kind = batch[pos]
            pos += 1
            guard let kLen = decodeVarint64(batch, pos: &pos) else { break }
            let kl = Int(kLen)
            guard pos + kl <= batch.count else { break }
            let keyData = batch.subdata(in: pos..<(pos + kl))
            pos += kl

            var valData: Data?
            if kind == 1 {
                guard let vLen = decodeVarint64(batch, pos: &pos) else { break }
                let vl = Int(vLen)
                guard pos + vl <= batch.count else { break }
                valData = batch.subdata(in: pos..<(pos + vl))
                pos += vl
            }

            if keyData.starts(with: originPrefix),
               let keyName = decodeStorageKey(keyData.dropFirst(originPrefix.count)) {
                if wantedKeys == nil || wantedKeys!.contains(keyName) {
                    let decoded = valData.flatMap(decodeStorageValue)
                    if results[keyName] == nil || results[keyName]!.seq < seq {
                        results[keyName] = (seq, kind == 1 ? decoded : nil)
                    }
                }
            }
            seq &+= 1
        }
    }

    // MARK: - Chromium LocalStorage Key/Value Encoding

    private static func decodeStorageKey(_ slice: Data.SubSequence) -> String? {
        guard let first = slice.first else { return nil }
        let payload = Data(slice.dropFirst())
        switch first {
        case 0x01:
            return String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1)
        case 0x00:
            return String(data: payload, encoding: .utf16LittleEndian)
        default:
            return String(data: Data(slice), encoding: .utf8)
        }
    }

    private static func decodeStorageValue(_ data: Data) -> String? {
        guard let first = data.first else { return "" }
        let payload = data.dropFirst()
        switch first {
        case 0x01:
            return String(data: Data(payload), encoding: .utf8) ?? String(data: Data(payload), encoding: .isoLatin1)
        case 0x00:
            return String(data: Data(payload), encoding: .utf16LittleEndian)
        default:
            return String(data: data, encoding: .utf8)
        }
    }

    // MARK: - Pure-Swift Snappy Decompressor

    public static func snappyDecompress(_ input: Data) -> Data? {
        var pos = 0
        guard let expectedLen = decodeVarint64(input, pos: &pos), expectedLen <= 64 * 1024 * 1024 else {
            return nil
        }
        var out = Data()
        out.reserveCapacity(Int(expectedLen))

        while pos < input.count {
            let tag = input[pos]
            pos += 1
            let tagType = tag & 0x03

            if tagType == 0 {
                // Literal
                let lenCode = Int(tag >> 2)
                let literalLen: Int
                if lenCode < 60 {
                    literalLen = lenCode + 1
                } else {
                    let extraBytes = lenCode - 59
                    guard pos + extraBytes <= input.count else { return nil }
                    var n = 0
                    for i in 0..<extraBytes {
                        n |= Int(input[pos + i]) << (8 * i)
                    }
                    pos += extraBytes
                    literalLen = n + 1
                }
                guard pos + literalLen <= input.count else { return nil }
                out.append(input.subdata(in: pos..<(pos + literalLen)))
                pos += literalLen
            } else {
                let copyLen: Int
                let copyOffset: Int
                switch tagType {
                case 1:
                    guard pos < input.count else { return nil }
                    copyLen = Int((tag >> 2) & 0x07) + 4
                    copyOffset = (Int(tag & 0xE0) << 3) | Int(input[pos])
                    pos += 1
                case 2:
                    guard pos + 2 <= input.count else { return nil }
                    copyLen = Int(tag >> 2) + 1
                    copyOffset = Int(input[pos]) | (Int(input[pos + 1]) << 8)
                    pos += 2
                case 3:
                    guard pos + 4 <= input.count else { return nil }
                    copyLen = Int(tag >> 2) + 1
                    copyOffset = Int(input[pos])
                        | (Int(input[pos + 1]) << 8)
                        | (Int(input[pos + 2]) << 16)
                        | (Int(input[pos + 3]) << 24)
                    pos += 4
                default:
                    return nil
                }
                guard copyOffset > 0, copyOffset <= out.count else { return nil }
                for _ in 0..<copyLen {
                    out.append(out[out.count - copyOffset])
                }
            }
        }
        return out.count == Int(expectedLen) ? out : nil
    }

    // MARK: - Little-Endian & Varint Helpers

    private static func decodeVarint64(_ data: Data, pos: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while pos < data.count && shift < 64 {
            let b = data[pos]
            pos += 1
            result |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 { return result }
            shift += 7
        }
        return nil
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 {
            v |= UInt64(data[offset + i]) << (UInt64(i) * 8)
        }
        return v
    }

    private static func lexicographicallyLess(_ a: Data.SubSequence, _ b: Data) -> Bool {
        let minLen = min(a.count, b.count)
        var ia = a.startIndex
        var ib = b.startIndex
        for _ in 0..<minLen {
            if a[ia] != b[ib] { return a[ia] < b[ib] }
            ia = a.index(after: ia)
            ib = b.index(after: ib)
        }
        return a.count < b.count
    }
}
