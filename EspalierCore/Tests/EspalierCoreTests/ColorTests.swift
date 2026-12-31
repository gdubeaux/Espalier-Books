import AppKit
import Testing

/// The app's own colors, read from its asset catalog, and whether people can tell them apart.
struct ColorTests {
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Value: Decodable { let components: [String: String] }
            struct Appearance: Decodable { let value: String }
            let color: Value
            let appearances: [Appearance]?
        }
        let colors: [Entry]
    }

    private static let assets = URL(filePath: #filePath).appending(path: "../../../../App/Assets.xcassets").standardizedFileURL

    /// How bright each part of a color is, for an appearance such as "dark" and "high". Without an entry of its own, macOS takes
    /// the nearest one: the same without "high", then the plain one.
    private func color(_ name: String, _ appearance: Set<String>) throws -> [Double] {
        let data = try Data(contentsOf: Self.assets.appending(path: "\(name).colorset/Contents.json"))
        let entries = try JSONDecoder().decode(Catalog.self, from: data).colors
        let found = [appearance, appearance.subtracting(["high"]), []].compactMap { wanted in
            entries.first { Set(($0.appearances ?? []).map(\.value)) == wanted }
        }
        let parts = try #require(found.first).color.components
        return try ["red", "green", "blue"].map { name in
            let part = try #require(parts[name])
            return Double(try #require(UInt8(part.dropFirst(2), radix: 16))) / 255
        }
    }

    /// From the Web Content Accessibility Guidelines.
    private func contrast(_ a: [Double], _ b: [Double]) -> Double {
        func light(_ color: [Double]) -> Double {
            let parts = color.map { (part: Double) -> Double in part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let one = light(a), other = light(b)
        return (max(one, other) + 0.05) / (min(one, other) + 0.05)
    }

    @Test(arguments: [[], ["dark"], ["high"], ["dark", "high"]] as [Set<String>]) func canBeRead(_ appearance: Set<String>) throws {
        try canBeRead(on: "Paper", appearance)
        try canBeRead(on: "Sheet", appearance)
    }

    private func canBeRead(on ground: String, _ appearance: Set<String>) throws {
        let paper = try color(ground, appearance), fill = try color("CopyFill", appearance)
        #expect(try contrast(color("CopyInk", appearance), fill) >= 4.5, "the text of Copy to Kobo")
        #expect(try contrast(color("RedMark", appearance), paper) >= 3)
        // The text says where the button is. With more contrast, so does its shape.
        if appearance.contains("high") { #expect(contrast(fill, paper) >= 3) }

        // The system's text, which is partly transparent, on our ground.
        let isDark = appearance.contains("dark"), isHigh = appearance.contains("high")
        let look: NSAppearance.Name = isDark ? (isHigh ? .accessibilityHighContrastDarkAqua : .darkAqua) : (isHigh ? .accessibilityHighContrastAqua : .aqua)
        var text: [Double] = []
        NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
            let label = NSColor.labelColor.usingColorSpace(.sRGB)!, alpha = Double(label.alphaComponent)
            let parts = [label.redComponent, label.greenComponent, label.blueComponent].map { Double($0) }
            text = zip(parts, paper).map { part, ground in part * alpha + ground * (1 - alpha) }
        }
        #expect(contrast(text, paper) >= 4.5)
    }

    @Test func areTheOnesInTheDrawings() throws {
        func hex(_ name: String, _ appearance: Set<String>) throws -> String {
            try color(name, appearance).map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
        }
        #expect(try ["Paper", "Sheet", "CopyFill", "CopyInk", "RedMark"].map { try hex($0, []) } == ["FBF8F2", "FBF8F2", "FF8A2B", "1A0C04", "C6362C"])
        #expect(try ["Paper", "Sheet", "CopyFill", "CopyInk", "RedMark"].map { try hex($0, ["dark"]) } == ["181614", "2A2724", "FFA15C", "1A0C04", "FF6B5E"])
    }
}
