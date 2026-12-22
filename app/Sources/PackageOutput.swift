import Foundation
import UIKit

/// Share-only output. It is not a signed app, so never put it in the install library.
final class PackageExport: Identifiable {
    let url: URL
    fileprivate init(url: URL) { self.url = url }
    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

extension PackageDraft {
    func prepareCopy(_ app: URL, icon: URL?, metadata: Metadata? = nil) throws {
        guard repairIcon || icon != nil else {
            try apply(to: app, metadata: metadata)
            return
        }
        // Custom artwork takes precedence over the original bundle's icon.
        let image: UIImage?
        if let icon { image = UIImage(contentsOfFile: icon.path) }
        else {
            _ = try Self.item("Info.plist", in: app)
            image = IconCache.find(app)
        }
        guard let image, image.size.width > 0, image.size.height > 0 else {
            throw SayoError(L("No usable icon found. Choose an image on the app card."))
        }
        try apply(to: app, metadata: metadata) { info in
            let base = "SayoIcon-" + UUID().uuidString
            let phone = base + "60x60", pad = base + "76x76", pro = base + "83.5x83.5"
            let files = [(phone + "@2x", 120), (phone + "@3x", 180), (pad + "~ipad", 76),
                         (pad + "@2x~ipad", 152), (pro + "@2x~ipad", 167)]
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            for (file, pixels) in files {
                let size = CGSize(width: CGFloat(pixels), height: CGFloat(pixels))
                let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                    let rect = CGRect(origin: .zero, size: size)
                    context.cgContext.setFillColor(UIColor.white.cgColor)
                    context.cgContext.fill(rect)
                    image.draw(in: rect)
                }
                try png.write(to: app.appendingPathComponent(file + ".png"), options: .withoutOverwriting)
            }
            for (key, names) in [("CFBundleIcons", [phone]), ("CFBundleIcons~ipad", [pad, pro, phone])] {
                var icons = info[key] as? [String: Any] ?? [:]
                icons["CFBundlePrimaryIcon"] = ["CFBundleIconFiles": names]
                info[key] = icons
            }
            for key in ["CFBundleIconName", "CFBundleIconFile", "CFBundleIconFiles"] { info[key] = nil }
        }
    }
}

extension PackageExport {
    /// The library keeps the unpacked tree, not the imported archive. Preserve
    /// the entire tree (including files beside Payload) without editing it.
    static func repack(root: URL, name: String, version: String, level: Int,
                       progress: @escaping @MainActor (Double) -> Void) async throws -> PackageExport {
        guard (0...9).contains(level) else { throw SayoError(L("Invalid compression level")) }
        let filename = try SigningConfiguration().outputName(app: name, version: version, id: "")
        let destination = Paths.work.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            let output = PackageExport(url: destination.appendingPathComponent(filename))
            try SayoCore.zip(root, to: output.url, level: Int32(level)) { fraction in
                Task { @MainActor in progress(fraction) }
            }
            return output
        }.value
    }

    /// No identity, profile request, signing operation, installation or signed history.
    static func create(source src: URL, draft: PackageDraft, metadata: PackageDraft.Metadata,
                       icon: URL?, configuration: SigningConfiguration, globalLevel: Int,
                       progress: @escaping @MainActor (Double) -> Void) async throws -> PackageExport {
        let level = configuration.compression ?? globalLevel
        let smart = configuration.smartCompression == true
        guard smart || (0...9).contains(level) else { throw SayoError(L("Invalid compression level")) }
        let work = Paths.work.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destination = Paths.work.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let payload = work.appendingPathComponent("Payload", isDirectory: true)
            let copy = payload.appendingPathComponent(src.lastPathComponent, isDirectory: true)
            defer { try? fm.removeItem(at: work) }
            try fm.createDirectory(at: payload, withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: copy)
            try draft.prepareCopy(copy, icon: icon, metadata: metadata)
            let info = try PackageDraft.info(in: copy)
            let filename = try configuration.outputName(app: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? src.deletingPathExtension().lastPathComponent,
                                                        version: info["CFBundleShortVersionString"] as? String ?? "1.0",
                                                        id: info["CFBundleIdentifier"] as? String ?? "")
            let actualLevel = smart ? (PackingAnalysis.inspect(work)?.recommendedLevel ?? 6) : level
            try fm.createDirectory(at: destination, withIntermediateDirectories: false)
            let output = PackageExport(url: destination.appendingPathComponent(filename))
            try SayoCore.zip(work, to: output.url, level: Int32(actualLevel)) { fraction in
                Task { @MainActor in progress(fraction) }
            }
            return output
        }.value
    }
}
