import AppKit
import ImageIO
import PDFKit
import XCTest

final class FileAndAppTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func picture(_ name: String, _ width: Int, _ height: Int, _ format: FileTools.ImageFormat, clear: Bool = false, orientation: Int = 1) -> URL {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
        if !clear {
            for x in stride(from: 0, to: width, by: 8) {
                context.setFillColor(CGColor(srgbRed: Double(x * 37 % 255) / 255, green: 0.4, blue: 0.7, alpha: 1))
                context.fill(CGRect(x: x, y: 0, width: 8, height: height))
            }
        }
        let url = folder.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 1] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func info(_ url: URL?) -> (Int, Int, Int)? {
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        return (p[kCGImagePropertyPixelWidth] as? Int ?? 0, p[kCGImagePropertyPixelHeight] as? Int ?? 0, p[kCGImagePropertyOrientation] as? Int ?? 1)
    }

    func testShrink() throws {
        let big = picture("big.jpg", 4000, 2000, .jpg, orientation: 6)
        let small = FileTools.shrink(big, suffix: "small", to: folder)
        XCTAssertEqual(small?.lastPathComponent, "big small.jpg")
        let size = try XCTUnwrap(info(small))
        XCTAssertEqual([size.0, size.1, size.2], [960, 1920, 1])
        XCTAssertTrue(FileManager.default.fileExists(atPath: big.path))
        XCTAssertEqual(FileTools.shrink(picture("s.png", 3000, 100, .png, clear: true), suffix: "small", to: folder)?.pathExtension ?? "png", "png")
    }

    func testConvert() throws {
        let png = picture("clear.png", 40, 30, .png, clear: true)
        let jpg = try XCTUnwrap(FileTools.convert(png, to: .jpg, in: folder))
        let color = NSBitmapImageRep(data: try Data(contentsOf: jpg))?.colorAt(x: 5, y: 5)
        XCTAssertGreaterThan(color?.redComponent ?? 0, 0.98, "transparent areas turn white")
        XCTAssertEqual(FileTools.convert(png, to: .jpg, in: folder)?.lastPathComponent, "clear 2.jpg")
        let heic = try XCTUnwrap(FileTools.convert(jpg, to: .heic, in: folder))
        XCTAssertEqual(info(heic)?.0, 40)
        try "no".write(to: folder.appendingPathComponent("bad.jpg"), atomically: true, encoding: .utf8)
        XCTAssertNil(FileTools.convert(folder.appendingPathComponent("bad.jpg"), to: .png, in: folder))
    }

    func testPDF() throws {
        let one = try XCTUnwrap(FileTools.makePDF([picture("a.jpg", 60, 40, .jpg), picture("b.png", 40, 60, .png)], name: "ab", in: folder))
        let all = try XCTUnwrap(FileTools.makePDF([one, picture("c.jpg", 30, 30, .jpg), one], name: "all", in: folder))
        XCTAssertEqual(PDFDocument(url: all)?.pageCount, 5)
        try "no".write(to: folder.appendingPathComponent("bad.pdf"), atomically: true, encoding: .utf8)
        XCTAssertNil(FileTools.makePDF([one, folder.appendingPathComponent("bad.pdf")], name: "x", in: folder))
    }

    func testLeftovers() throws {
        let library = folder.appendingPathComponent("Library"), system = folder.appendingPathComponent("System")
        func put(_ path: String, in root: URL? = nil) throws {
            let url = (root ?? library).appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let uuid = UUID().uuidString
        let certain = ["Application Support/com.a.App", "Caches/com.a.App", "Caches/com.a.App.ShipIt", "Containers/com.a.App.Share",
                       "Preferences/com.a.App.plist", "Preferences/ByHost/com.a.App.\(uuid).plist", "Saved Application State/com.a.App.savedState"]
        let possible = ["Application Support/app", "Group Containers/T1.shared"]
        let others = ["Application Support/com.a.App.canary", "Caches/com.a.Apple", "Preferences/com.a.plist", "Preferences/com.a.App.canary.plist",
                      "Preferences/ByHost/com.a.App.canary.\(uuid).plist", "Application Support/App Two", "Group Containers/T1.other",
                      "Documents/com.a.App", "Containers/com.b.App"]
        for path in certain + possible + others { try put(path) }
        try FileManager.default.createDirectory(at: library.appendingPathComponent("LaunchAgents"), withIntermediateDirectories: true)
        for (name, program) in [("mine", "/Applications/App.app/Contents/MacOS/x"), ("not", "/Applications/App.app2/x")] {
            NSDictionary(dictionary: ["ProgramArguments": [program]]).write(to: library.appendingPathComponent("LaunchAgents/\(name).plist"), atomically: true)
        }
        try put("LaunchDaemons/com.a.App.plist", in: system)
        try put("PrivilegedHelperTools/com.a.tool", in: system)
        try put("PrivilegedHelperTools/com.b.tool", in: system)

        let app = RemovableApp(url: URL(fileURLWithPath: "/Applications/App.app"), name: "App", version: "1", bundleID: "com.a.App",
                               innerIDs: ["com.a.App.Share"], groups: ["T1.shared"], privilegedTools: ["com.a.tool"])
        let found = AppLeftovers.find(for: app, library: library, systemLibrary: system)
        func paths(_ confidence: Leftover.Confidence, _ root: URL) -> Set<String> {
            Set(found.filter { $0.confidence == confidence }.map { String($0.url.path.dropFirst(root.path.count + 1)) })
        }
        XCTAssertEqual(paths(.certain, library), Set(certain + ["LaunchAgents/mine.plist"]))
        XCTAssertEqual(paths(.possible, library), Set(possible))
        XCTAssertEqual(paths(.system, system), ["LaunchDaemons/com.a.App.plist", "PrivilegedHelperTools/com.a.tool"])

        let nameless = RemovableApp(url: URL(fileURLWithPath: "/Applications/Zed.app"), name: "Zed", version: "", bundleID: nil)
        XCTAssertTrue(AppLeftovers.find(for: nameless, library: library, systemLibrary: system).isEmpty)
    }

    func testRemovable() {
        func ok(_ path: String, _ id: String? = "x") -> Bool { AppLeftovers.isRemovable(path: path, bundleID: id, own: "own") }
        XCTAssertTrue(ok("/Applications/App.app"))
        XCTAssertTrue(ok("/Applications/App.app", nil))
        XCTAssertFalse(ok("/System/Applications/Mail.app"))
        XCTAssertFalse(ok("/Applications/Augment.app", "own"))
        XCTAssertFalse(ok("/Applications/App.app/Contents/Helpers/B.app"))
        XCTAssertFalse(ok("/Applications"))
    }
}
