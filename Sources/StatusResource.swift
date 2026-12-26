import Foundation
import ImageIO

private let legacyStatusName = "Status_Bar_Icon@2x.png"
private let statusPaths = [
    ["gui", "icon", "tray_icon", "wechat_tray_icon_mac.png"],
    ["gui", "icon", legacyStatusName]
]
private let pngHeader = Data([137, 80, 78, 71, 13, 10, 26, 10])

extension Data {
    fileprivate func number(_ offset: Int, _ width: Int = 4) throws -> Int {
        guard offset >= 0, offset <= count - width else { throw Problem("微信资源表越界") }
        var value = 0
        for byte in self[offset ..< offset + width] {
            guard value <= Int.max >> 8 else { throw Problem("微信资源偏移无效") }
            value = (value << 8) | Int(byte)
        }
        return value
    }

    func statusPNG(strippingMetadata: Bool = false) throws -> Data {
        guard starts(with: pngHeader), try number(16) == 44, try number(20) == 36 else {
            throw Problem("菜单栏图标必须是 44 × 36 像素的 PNG")
        }
        var result = pngHeader
        var pos = 8
        while pos + 12 <= count {
            let length = try number(pos)
            let end = pos + 12 + length
            guard end <= count else { break }
            let kind = String(decoding: self[pos + 4 ..< pos + 8], as: UTF8.self)
            if !strippingMetadata || ["IHDR", "IDAT", "PLTE", "tRNS", "IEND"].contains(kind) {
                result.append(self[pos ..< end])
            }
            if kind == "IEND", let source = CGImageSourceCreateWithData(result as CFData, nil),
               CGImageSourceCreateImageAtIndex(source, 0, nil) != nil {
                return result
            }
            pos = end
        }
        throw Problem("菜单栏 PNG 数据无效")
    }

    private func qtName(_ position: Int, limit: Int) throws -> (String, Int) {
        let length = try number(position, 2)
        let end = position + 6 + length * 2
        guard (1..<512).contains(length), end <= limit,
              let text = String(data: self[position + 6 ..< end], encoding: .utf16BigEndian)
        else { throw Problem("Qt 资源名称无效") }
        var hash = 0
        for unit in text.utf16 {
            hash = (hash << 4) + Int(unit)
            hash ^= (hash & 0xf0000000) >> 23
            hash &= 0x0fffffff
        }
        guard try number(position + 2) == hash else { throw Problem("Qt 资源名称校验失败") }
        return (text, end)
    }

    private func slot(at size: Int, limit: Int) throws -> Range<Int> {
        let length = try number(size)
        let span = size + 4 ..< size + 4 + length
        guard (1...65536).contains(length), span.upperBound <= limit else { throw Problem("菜单栏资源长度越界") }
        _ = try subdata(in: span).statusPNG()
        return span
    }

    fileprivate func rccSlot(at path: [String]) throws -> Range<Int>? {
        let version = try number(4)
        let tree = try number(8), data = try number(12), names = try number(16)
        let stride = version == 1 ? 14 : 22
        guard (1...3).contains(version),
              data >= (version == 3 ? 24 : 20), data < names, names < tree, tree < count,
              (count - tree) % stride == 0 else { throw Problem("无法识别微信的 RCC 资源表") }
        var node = tree
        for part in path {
            let first = try number(node + 10), end = try first + number(node + 6)
            guard try number(node + 4, 2) == 2, end <= (count - tree) / stride else {
                throw Problem("微信图标的目录索引无效")
            }
            var matches = [Int]()
            for index in first ..< end {
                let child = tree + index * stride
                let offset = try names + number(child)
                if try qtName(offset, limit: tree).0 == part { matches.append(child) }
            }
            if matches.isEmpty { return nil }
            guard matches.count == 1 else { throw Problem("无法唯一定位微信资源 \(part)") }
            node = matches[0]
        }
        guard try number(node + 4, 6) == 1 else { throw Problem("不支持压缩或本地化的菜单栏图标") }
        return try slot(at: data + number(node + 10), limit: names)
    }

    private func slices() throws -> [Range<Int>] {
        let magic = try number(0)
        if magic == 0xcffaedfe { return [0 ..< count] }
        let entries = try number(4)
        guard [0xcafebabe, 0xcafebabf].contains(magic), (1...32).contains(entries) else {
            throw Problem("无法识别微信动态库架构")
        }
        let width = magic == 0xcafebabf ? 8 : 4
        return try (0 ..< entries).map { i in
            let entry = 16 + i * (width == 8 ? 32 : 20)
            let start = try number(entry, width), length = try number(entry + width, width)
            guard start < count, length <= count - start else { throw Problem("动态库架构范围无效") }
            return start ..< start + length
        }
    }

    // 部分版本按架构把名称表、文件节点和 PNG 嵌入动态库
    fileprivate func embeddedSlots() throws -> [Range<Int>] {
        let gui = Data([0, 3, 0, 0, 0x6e, 0xb9]) + Data("gui".utf16.flatMap { [0, UInt8($0)] })
        let filename = legacyStatusName.data(using: .utf16BigEndian)!
        return try slices().map { slice in
            var matches = Set<Range<Int>>()
            var from = slice.lowerBound
            while let target = range(of: filename, in: from ..< slice.upperBound) {
                from = target.upperBound
                let header = target.lowerBound - 6
                guard header > slice.lowerBound else { continue }
                var start = Swift.max(slice.lowerBound, header - 65536)
                while let entry = range(of: gui, in: start ..< header) {
                    start = entry.upperBound
                    let root = entry.lowerBound
                    var cursor = root
                    var found = false
                    while let (name, end) = try? qtName(cursor, limit: slice.upperBound) {
                        if cursor == header, name == legacyStatusName { found = true }
                        cursor = end
                    }
                    guard found else { continue }
                    let delta = header - root
                    let prefix = Data([0, UInt8(delta >> 16), UInt8(truncatingIfNeeded: delta >> 8), UInt8(truncatingIfNeeded: delta), 0, 0, 0, 0, 0, 1])
                    var pos = Swift.max(slice.lowerBound, root - 65536)
                    while let node = range(of: prefix, in: pos ..< root) {
                        pos = node.upperBound
                        let offset = try number(pos)
                        for pad in 0 ..< 16 {
                            if let hit = try? slot(at: cursor + offset + pad, limit: slice.upperBound) { matches.insert(hit) }
                        }
                    }
                }
            }
            guard matches.count == 1 else { throw Problem("无法唯一定位动态库中的菜单栏图标") }
            return matches.first!
        }
    }
}

struct StatusResource {
    let relativePath: String
    let original: Data
    let ranges: [Range<Int>]

    init(_ app: URL) throws {
        let rcc = "Contents/Resources/wechat.rcc"
        if let data = try? Data(contentsOf: app.appendingPathComponent(rcc), options: .mappedIfSafe),
           data.starts(with: "qres".utf8) {
            let slots = try statusPaths.compactMap { try data.rccSlot(at: $0) }
            if !slots.isEmpty {
                guard slots.count == 1 else { throw Problem("无法唯一定位微信资源表中的菜单栏图标") }
                relativePath = rcc
                original = data
                ranges = slots
                return
            }
        }
        for path in ["Contents/Resources/wechat.dylib", "Contents/Frameworks/wechat.dylib"] {
            let url = app.appendingPathComponent(path)
            guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe), bytes.count > 1048576 else { continue }
            relativePath = path
            original = bytes
            ranges = try bytes.embeddedSlots()
            return
        }
        throw Problem("当前微信没有可识别的菜单栏图标资源")
    }

    func image() throws -> Data { try original.subdata(in: ranges[0]).statusPNG() }

    func install(_ png: Data, in app: URL) throws {
        guard try png.statusPNG() == png else { throw Problem("菜单栏图片含有多余数据") }
        let url = app.appendingPathComponent(relativePath)
        guard url.resolvingSymlinksInPath().path == url.path else { throw Problem("资源路径不能是符号链接") }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        for range in ranges {
            guard png.count <= range.count else {
                throw Problem("菜单栏图标为 \(png.count) 字节，资源上限为 \(range.count) 字节。请换用更简单的图标。")
            }
            try handle.seek(toOffset: UInt64(range.lowerBound))
            try handle.write(contentsOf: png + Data(count: range.count - png.count))
        }
        try handle.synchronize()
    }
}
