import AppKit
import CryptoKit
import UniformTypeIdentifiers

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension Data {
    var fingerprint: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

enum IconKind: String, CaseIterable {
    case dock, menu
    var label: String { self == .dock ? "Dock 图标" : "菜单栏图标" }
    var file: String { self == .dock ? "app.icns" : "status@2x.png" }
}

enum Theme: String, CaseIterable, Identifiable {
    case lime, tide, rose, nova, amber, jade
    var id: String { rawValue }
    var label: String {
        switch self {
        case .lime: return "青柠"
        case .tide: return "海盐"
        case .rose: return "蜜桃"
        case .nova: return "星芒"
        case .amber: return "橘猫"
        case .jade: return "松石"
        }
    }
    func file(_ kind: IconKind) -> URL {
        Bundle.main.resourceURL!.appendingPathComponent("icons/\(rawValue)/\(kind.file)")
    }
    func data(_ kind: IconKind) -> Data {
        (try? Data(contentsOf: file(kind))) ?? Data()
    }
}

struct IconPair: Equatable {
    var dock: Data
    var menu: Data

    init(_ theme: Theme) {
        dock = theme.data(.dock)
        menu = theme.data(.menu)
    }

    init(app: URL, manifest: [String: String]) throws {
        let resources = app.appendingPathComponent("Contents/Resources")
        dock = try Data(contentsOf: resources.appendingPathComponent("WeChatXIcon.icns"))
        let template = resources.appendingPathComponent("WXNestMenu.png")
        if FileManager.default.fileExists(atPath: template.path) {
            menu = try Data(contentsOf: template)
        } else {
            menu = try StatusResource(app).image()
        }
        guard dock.fingerprint == manifest["app_icon"], menu.fingerprint == manifest["status_icon"] else {
            throw Problem("分身的图标与清单不一致")
        }
    }

    subscript(_ kind: IconKind) -> Data {
        get { kind == .dock ? dock : menu }
        set { if kind == .dock { dock = newValue } else { menu = newValue } }
    }

    func theme(_ kind: IconKind) -> Theme? {
        Theme.allCases.first { $0.data(kind) == self[kind] }
    }

    func verify() throws {
        guard dock.starts(with: "icns".utf8), NSImage(data: dock)?.isValid == true else { throw Problem("Dock 图标无效") }
        guard try menu.statusPNG() == menu else { throw Problem("菜单栏图标无效") }
    }
}

enum IconImport {
    @MainActor
    static func choose(_ kind: IconKind) throws -> Data? {
        let panel = NSOpenPanel()
        panel.title = "选择\(kind.label)"
        panel.allowedContentTypes = [.png, .jpeg, .icns, .svg, .tiff]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let image = NSImage(contentsOf: url), image.isValid, image.size.width > 0, image.size.height > 0 else {
            throw Problem("无法读取这张图片")
        }
        if kind == .menu { return try menuIcon(image) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let iconset = folder.appendingPathComponent("Custom.iconset")
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = folder.appendingPathComponent("Custom.icns")
        for size in [16, 32, 128, 256, 512] {
            for scale in 1...2 {
                let file = "icon_\(size)x\(size)\(scale == 1 ? "" : "@2x").png"
                let side = size * scale
                let bitmap = try render(image, width: side, height: side, inset: 0)
                guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Problem("图片转换失败") }
                try png.write(to: iconset.appendingPathComponent(file))
            }
        }
        try run("/usr/bin/iconutil", ["-c", "icns", "-o", result.path, iconset.path])
        return try Data(contentsOf: result)
    }

    private static func render(_ image: NSImage, width: Int, height: Int, inset: CGFloat) throws -> NSBitmapImageRep {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: rep) else {
            throw Problem("无法创建图标画布")
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let scale = min((CGFloat(width) - 2 * inset) / image.size.width, (CGFloat(height) - 2 * inset) / image.size.height)
        let w = image.size.width * scale, h = image.size.height * scale
        let rect = NSRect(x: (CGFloat(width) - w)/2, y: (CGFloat(height) - h)/2, width: w, height: h)
        image.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
        return rep
    }

    private static func menuIcon(_ image: NSImage) throws -> Data {
        let input = try render(image, width: 44, height: 36, inset: 1)
        guard let output = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 44, pixelsHigh: 36,
            bitsPerSample: 8, samplesPerPixel: 2, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceWhite,
            bytesPerRow: 88, bitsPerPixel: 16), let bytes = output.bitmapData else { throw Problem("无法转换菜单栏图标") }
        let colors = (0..<(44 * 36)).map { input.colorAt(x: $0 % 44, y: $0 / 44)?.usingColorSpace(.deviceGray) ?? .clear }
        let opaque = colors.filter { $0.alphaComponent > 0.98 }.count
        let solid = colors.filter { $0.alphaComponent > 0.02 }.count
        guard solid > 0 else { throw Problem("图片完全透明") }
        let filled = CGFloat(opaque) / CGFloat(solid) > 0.96 && CGFloat(solid) > 0.9 * 34 * min(42, 34 * image.size.width / image.size.height)
        for i in colors.indices {
            let alpha = colors[i].alphaComponent * (filled ? (1 - colors[i].whiteComponent) : 1)
            bytes[i*2] = 0
            bytes[i*2 + 1] = UInt8(clamping: Int((alpha * 15).rounded()) * 17)
        }
        guard colors.indices.contains(where: { bytes[$0*2 + 1] > 0 }) else { throw Problem("转换后图标为空，请换用透明背景图片。") }
        guard let data = output.representation(using: .png, properties: [:]) else { throw Problem("菜单栏图片编码失败") }
        return try data.statusPNG(strippingMetadata: true)
    }
}
