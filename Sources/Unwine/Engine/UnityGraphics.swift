import Foundation

/// The graphics APIs a Unity game was built with, in the order the engine tries them.
///
/// Unity copies D3D12Core.dll beside every game that has DirectX 12 anywhere in its list, so that file
/// does not say what the game starts on: R.E.P.O. ships it and starts on DirectX 11, PEAK ships it and
/// starts on DirectX 12. The list itself is in the game's globalgamemanagers file, as the last field of
/// Unity's BuildSettings object.
enum UnityGraphics {
    /// The game's list, first choice first. Nil when this is not a Unity game with a readable file:
    /// some games pack it in data.unity3d, and very old Unity versions use another format.
    static func apis(installDir: URL, mainExe: URL?) -> [GraphicsAPI]? {
        for folder in dataFolders(installDir: installDir, mainExe: mainExe) {
            guard let file = try? FileHandle(forReadingFrom: folder.appendingPathComponent("globalgamemanagers")) else { continue }
            defer { try? file.close() }
            // The list of objects and BuildSettings sit near the start; the whole file is a few MB.
            guard let data = try? file.read(upToCount: 32 << 20), let found = apis(in: data) else { continue }
            return found
        }
        return nil
    }

    /// Unity keeps a game's data in "<program>_Data" beside the program.
    private static func dataFolders(installDir: URL, mainExe: URL?) -> [URL] {
        if let mainExe {
            return [mainExe.deletingPathExtension().path + "_Data"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        let items = (try? FileManager.default.contentsOfDirectory(at: installDir, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.lastPathComponent.hasSuffix("_Data") }.sorted { $0.path < $1.path }
    }

    /// Unity's class number for BuildSettings, and for MonoBehaviour, whose type entry is longer.
    private static let buildSettings: Int32 = 141, monoBehaviour: Int32 = 114

    /// Reads the list from the bytes of a globalgamemanagers file. Every read is checked, so a file in
    /// another format gives nil, never a wrong answer or a crash.
    static func apis(in data: Data) -> [GraphicsAPI]? {
        var r = Reader(bytes: [UInt8](data))
        r.at = 8
        guard let version = r.int32(big: true), (17...30).contains(version), let offset32 = r.int32(big: true) else { return nil }
        guard let order = r.byte() else { return nil }
        r.at = 20
        var objects = Int(offset32)
        if version >= 22 {
            r.at = 32
            guard let offset = r.int64(big: true), let start = Int(exactly: offset) else { return nil }
            objects = start
            r.at = 48
        }
        r.big = order != 0
        // The Unity version text, the platform, then the kinds of object in the file.
        guard r.skipText(), r.int32() != nil, let hasTree = r.byte(), hasTree == 0,
              let kinds = r.count(max: 10_000) else { return nil }
        var classes: [Int32] = []
        for _ in 0..<kinds {
            guard let id = r.int32() else { return nil }
            classes.append(id)
            r.at += 3 + (id == monoBehaviour ? 16 : 0) + 16     // stripped, script number, hashes
        }
        guard let count = r.count(max: 1_000_000) else { return nil }
        for _ in 0..<count {
            r.at = (r.at + 3) & ~3
            r.at += 8                                           // the object's own number
            let start: Int64?
            if version >= 22 { start = r.int64() } else { start = r.int32().map { Int64(UInt32(bitPattern: $0)) } }
            guard let start, let size = r.int32(), let kind = r.int32(),
                  classes.indices.contains(Int(kind)) else { return nil }
            guard classes[Int(kind)] == buildSettings else { continue }
            guard let from = Int(exactly: start), size > 0, from >= 0, from < r.bytes.count, objects >= 0,
                  objects <= r.bytes.count - from, Int(size) <= r.bytes.count - from - objects else { return nil }
            return list(endingAt: objects + from + Int(size), size: Int(size), r)
        }
        return nil
    }

    /// The object ends with the list: how many, then one number each. The longest list that fits wins.
    private static func list(endingAt end: Int, size: Int, _ reader: Reader) -> [GraphicsAPI]? {
        var r = reader
        for n in stride(from: 6, through: 1, by: -1) where 4 + 4 * n <= size {
            r.at = end - 4 - 4 * n
            guard r.int32() == Int32(n) else { continue }
            let found = (0..<n).map { _ in r.int32().flatMap(api) }
            guard !found.contains(nil) else { continue }
            let known = found.compactMap { $0 }
            if Set(known).count == n { return known }
        }
        return nil
    }

    /// Unity's GraphicsDeviceType numbers, the ones a Windows game can have.
    private static func api(_ number: Int32) -> GraphicsAPI? {
        switch number {
        case 1: return .dx9
        case 2: return .dx11
        case 17: return .opengl
        case 18: return .dx12
        case 21: return .vulkan
        default: return nil
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0
        var big = false

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func byte() -> UInt8? {
            guard at >= 0, at < bytes.count else { return nil }
            defer { at += 1 }
            return bytes[at]
        }

        private mutating func number(_ size: Int, big: Bool) -> UInt64? {
            guard at >= 0, at <= bytes.count - size else { return nil }
            defer { at += size }
            let part = bytes[at..<at + size]
            return (big ? Array(part) : part.reversed()).reduce(0) { $0 << 8 | UInt64($1) }
        }

        mutating func int32(big: Bool? = nil) -> Int32? { number(4, big: big ?? self.big).map { Int32(bitPattern: UInt32($0)) } }
        mutating func int64(big: Bool? = nil) -> Int64? { number(8, big: big ?? self.big).map { Int64(bitPattern: $0) } }

        /// A count that is not negative and not absurd.
        mutating func count(max: Int32) -> Int? { int32().flatMap { $0 >= 0 && $0 <= max ? Int($0) : nil } }

        /// Skips a text that ends in NUL. False when there is no end in sight.
        mutating func skipText() -> Bool {
            for _ in 0..<64 { guard let c = byte() else { return false }; if c == 0 { return true } }
            return false
        }
    }
}
