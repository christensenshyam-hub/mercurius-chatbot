import Testing
import Foundation

/// Every button or menu drawn as an icon alone has a spoken name (R2 fixes
/// §6): this reads the packages' sources and finds the ones that don't.
@Suite("Icon buttons have a VoiceOver label")
struct IconButtonLabelTests {

    @Test("No icon-only Button, Menu or NavigationLink in any package is without one")
    func everySource() throws {
        let packages = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var files = 0
        var controls = 0
        var missing: [String] = []
        for package in try FileManager.default.contentsOfDirectory(at: packages, includingPropertiesForKeys: nil) {
            let sources = package.appendingPathComponent("Sources")
            guard let walk = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in walk where file.pathExtension == "swift" {
                files += 1
                let found = IconButtonScan.scan(try String(contentsOf: file, encoding: .utf8))
                controls += found.count
                missing += found.filter { !$0.hasLabel }.map { "\(file.lastPathComponent):\($0.line)" }
            }
        }
        #expect(files > 200, "found the sources")
        #expect(controls > 10, "found the icon buttons: \(controls)")
        #expect(missing.isEmpty, "\(missing.joined(separator: ", "))")
    }

    @Test("The scan sees an unlabelled icon, and accepts a label, a title or text")
    func scan() {
        let bare = """
        Button { go() } label: {
            Image(systemName: "gear").frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        Text("Next").accessibilityLabel("not the button's")
        """
        #expect(IconButtonScan.scan(bare).map(\.hasLabel) == [false])
        let labelled = """
        Menu { Button("One") {} } label: { Image(systemName: "ellipsis") }
            // why
            .disabled(isBusy)
            .accessibilityLabel("More")
        """
        #expect(IconButtonScan.scan(labelled).map(\.hasLabel) == [true])
        #expect(IconButtonScan.scan(#"Button(action: go) { Image(systemName: "gear") }"#).map(\.hasLabel) == [false])
        #expect(IconButtonScan.scan(#"Button { go() } label: { Label("Settings", systemImage: "gear") }"#).isEmpty)
        #expect(IconButtonScan.scan(#"Button("Settings", systemImage: "gear") { go() }"#).isEmpty)
    }
}

/// Finds `Button`, `Menu` and `NavigationLink` whose label is only an image,
/// and whether a modifier on it (or on the image) names it.
enum IconButtonScan {
    struct Control {
        let line: Int
        let hasLabel: Bool
    }

    static func scan(_ source: String) -> [Control] {
        let text = Array(source.utf8)
        var controls: [Control] = []
        for name in ["Button", "Menu", "NavigationLink"] {
            var at = 0
            while let start = find(name, in: text, from: at) {
                at = start + name.utf8.count
                if start > 0, isWord(text[start - 1]) || text[start - 1] == UInt8(ascii: ".") { continue }
                guard let control = control(in: text, after: at, line: line(of: start, in: text)) else { continue }
                controls.append(control)
            }
        }
        return controls
    }

    private static func control(in text: [UInt8], after name: Int, line: Int) -> Control? {
        var at = skipSpace(text, name)
        var arguments = ""
        if at < text.count, text[at] == UInt8(ascii: "(") {
            let end = close(text, at)
            arguments = string(text, at, end)
            at = end
        }
        // The closures: the one named `label:`, or the only one when the
        // action is an argument.
        var label: String?
        var last: String?
        while true {
            var next = skipSpace(text, at)
            var title = ""
            while next < text.count, isWord(text[next]) { title.append(Character(UnicodeScalar(text[next]))); next += 1 }
            if !title.isEmpty {
                guard next < text.count, text[next] == UInt8(ascii: ":") else { break }
                next = skipSpace(text, next + 1)
            }
            guard next < text.count, text[next] == UInt8(ascii: "{") else { break }
            let end = close(text, next)
            last = string(text, next, end)
            if title == "label" { label = last }
            at = end
        }
        if label == nil, arguments.contains("action:") { label = last }
        guard let label, label.contains("Image("), !label.contains("Text("), !label.contains("Label(") else { return nil }
        let modifiers = modifiers(in: text, from: at)
        return Control(line: line, hasLabel: (label + modifiers).contains("accessibilityLabel"))
    }

    /// The chain of `.modifier(...) { ... }` that follows.
    private static func modifiers(in text: [UInt8], from start: Int) -> String {
        var at = start
        while true {
            var next = skipSpace(text, at)
            guard next < text.count, text[next] == UInt8(ascii: ".") else { break }
            next += 1
            while next < text.count, isWord(text[next]) { next += 1 }
            if next < text.count, text[next] == UInt8(ascii: "(") { next = close(text, next) }
            let brace = skipSpace(text, next)
            if brace < text.count, text[brace] == UInt8(ascii: "{") { next = close(text, brace) }
            at = next
        }
        return string(text, start, at)
    }

    /// Past spaces, comments and `#if` lines.
    private static func skipSpace(_ text: [UInt8], _ start: Int) -> Int {
        var at = start
        while at < text.count {
            if text[at] == 32 || text[at] == 10 || text[at] == 9 {
                at += 1
            } else if text[at] == UInt8(ascii: "#") || starts(text, at, "//") {
                while at < text.count, text[at] != 10 { at += 1 }
            } else {
                break
            }
        }
        return at
    }

    /// Just past the bracket that closes the one at `start`; brackets in
    /// strings and comments don't count.
    private static func close(_ text: [UInt8], _ start: Int) -> Int {
        let open = text[start]
        let shut = open == UInt8(ascii: "(") ? UInt8(ascii: ")") : UInt8(ascii: "}")
        var depth = 0
        var at = start
        while at < text.count {
            if text[at] == UInt8(ascii: "\"") {
                at += 1
                while at < text.count, text[at] != UInt8(ascii: "\""), text[at] != 10 {
                    if text[at] == UInt8(ascii: "\\") { at += 1 }
                    at += 1
                }
            } else if starts(text, at, "//") {
                while at < text.count, text[at] != 10 { at += 1 }
            } else if text[at] == open {
                depth += 1
            } else if text[at] == shut {
                depth -= 1
                if depth == 0 { return at + 1 }
            }
            at += 1
        }
        return text.count
    }

    private static func find(_ name: String, in text: [UInt8], from start: Int) -> Int? {
        let name = Array(name.utf8)
        var at = start
        while at + name.count < text.count {
            if text[at] == name[0], Array(text[at..<(at + name.count)]) == name, !isWord(text[at + name.count]) { return at }
            at += 1
        }
        return nil
    }

    private static func starts(_ text: [UInt8], _ at: Int, _ prefix: String) -> Bool {
        text[at...].starts(with: prefix.utf8)
    }

    private static func isWord(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
    }

    private static func string(_ text: [UInt8], _ start: Int, _ end: Int) -> String {
        String(decoding: text[start..<min(end, text.count)], as: UTF8.self)
    }

    private static func line(of offset: Int, in text: [UInt8]) -> Int {
        text[..<offset].reduce(1) { $1 == 10 ? $0 + 1 : $0 }
    }
}
