#if os(macOS) && DEBUG
import CoreGraphics
import Foundation

/// The DEBUG screenshot harness's launch arguments, read in one place.
///
/// The harness itself (`MacSnapshot`, in the MercuriusMac app target) renders
/// the app's own window to a PNG and quits; this is what it was asked to do.
/// It lives here, beside the shell's other DEBUG launch flags, so `swift
/// test` covers the parsing, and so the screenshot scripts
/// (`ios/scripts/mac-snapshots.sh`, `mac-store-screenshots.sh`) can be
/// checked against `flags` (`MacSnapshotOptionsTests`).
///
/// `-MacSnapshot <dir>` turns the harness on. Every other flag is read the
/// way the app reads it — through the argument domain of `UserDefaults`, so
/// `-MacSnapshotDelay 9` arrives as the string "9" — via `value`.
public struct MacSnapshotOptions: Equatable, Sendable {

    public enum Appearance: String, Sendable, CaseIterable {
        case light, dark
    }

    /// Which window to photograph. `sheet`: the sheet attached to the
    /// main window (a sheet is a window of its own).
    public enum Target: String, Sendable, CaseIterable {
        case main, settings, help, sheet
    }

    /// Where the PNG goes (the sandbox may send it to the container's
    /// temporary folder instead; the harness says where).
    public var directory: URL
    /// `-MacSnapshotName`: the file name, without `.png`.
    public var name = "window"
    /// `-MacSnapshotDelay`: seconds to let the window settle first.
    public var delay: Double = 4
    /// `-MacSnapshotSize <w>x<h>`: the window's content size, in points.
    public var size = MacSnapshotOptions.defaultSize
    /// `-MacSnapshotAppearance light|dark`; nil follows the system.
    public var appearance: Appearance?
    /// `-MacSnapshotWindow main|settings|help|sheet`.
    public var target: Target = .main
    /// The window is moved almost entirely off screen unless
    /// `-MacSnapshotOnScreen YES`.
    public var offscreen = true
    /// `-MacSnapshotDumpControls YES`: list the window's AppKit controls.
    public var dumpsControls = false
    /// `-MacSnapshotType <text>`: typed into the composer with real key
    /// events; `|` is Shift-Return.
    public var typedText: String?
    /// `-MacSnapshotSubmit YES`: press Return after typing.
    public var submitsTypedText = false
    /// `-MacSnapshotOpaque YES`: fill the window's transparent rounded
    /// corners, so the PNG has no alpha (the App Store's screenshots).
    public var opaque = false
    /// The app is activated and the photographed window made key first, so
    /// it looks as it does in use (red traffic lights, full-contrast
    /// sidebar), and an inactive picture is a problem. `-MacSnapshotActivate
    /// NO` leaves the keyboard where it was and accepts an inactive window.
    public var activates = true
    /// `-MacSnapshotScript <file>`: run the file's steps (`MacSnapshotStep`)
    /// — keys, typing, several pictures — instead of the one picture after
    /// the delay, then quit. For device checks that drive a flow by keyboard.
    public var scriptPath: URL?

    /// What was asked for but couldn't be honoured, in words, for the
    /// harness to print (`MacSnapshot: problem …`) — a script can fail on it
    /// instead of shipping a picture of the wrong size.
    public var problems: [String] = []

    /// The main window's size when none is given.
    public static let defaultSize = CGSize(width: 1280, height: 800)
    /// The main window's minimum (`MercuriusMacApp`'s `.frame(minWidth:
    /// 700, minHeight: 600)`): the window can't be made smaller, so a
    /// smaller size isn't what the picture would show.
    public static let minimumWindowSize = CGSize(width: 700, height: 600)

    /// Every flag the harness reads. Each takes a value: AppKit opens a bare
    /// word after a value-less flag as a document, and SwiftUI then shows no
    /// window.
    public static let flags: Set<String> = [
        "-MacSnapshot", "-MacSnapshotName", "-MacSnapshotDelay", "-MacSnapshotSize",
        "-MacSnapshotAppearance", "-MacSnapshotWindow", "-MacSnapshotOnScreen",
        "-MacSnapshotDumpControls", "-MacSnapshotType", "-MacSnapshotSubmit",
        "-MacSnapshotOpaque", "-MacSnapshotActivate", "-MacSnapshotScript",
    ]

    public init(directory: URL) {
        self.directory = directory
    }

    /// The options in `arguments`, or nil when there is no `-MacSnapshot
    /// <dir>` (the harness stays off). `value(key)` is the argument-domain
    /// string for a key without its dash (`UserDefaults.standard.string`).
    public init?(arguments: [String], value: (String) -> String?) {
        guard let flag = arguments.firstIndex(of: "-MacSnapshot"), flag + 1 < arguments.count,
              !arguments[flag + 1].hasPrefix("-") else { return nil }
        self.init(directory: URL(fileURLWithPath: arguments[flag + 1], isDirectory: true))

        if let name = value("MacSnapshotName"), !name.isEmpty {
            if name.contains("/") {
                problems.append("MacSnapshotName '\(name)' has a '/'; using '\(self.name)'")
            } else {
                self.name = name
            }
        }

        if let raw = value("MacSnapshotDelay") {
            if let seconds = Double(raw), seconds > 0 {
                delay = seconds
            } else {
                problems.append("MacSnapshotDelay '\(raw)' isn't a positive number of seconds; waiting \(Self.format(delay))")
            }
        }

        if let raw = value("MacSnapshotSize") {
            if let parsed = Self.parseSize(raw) {
                size = parsed
            } else {
                problems.append("MacSnapshotSize '\(raw)' isn't <width>x<height> in points; using \(Self.format(size))")
            }
        }

        if let raw = value("MacSnapshotAppearance") {
            if let parsed = Appearance(rawValue: raw) {
                appearance = parsed
            } else {
                problems.append("MacSnapshotAppearance '\(raw)' isn't light or dark; following the system")
            }
        }

        if let raw = value("MacSnapshotWindow") {
            if let parsed = Target(rawValue: raw) {
                target = parsed
            } else {
                problems.append("MacSnapshotWindow '\(raw)' isn't main, settings, help or sheet; photographing the main window")
            }
        }

        // The main window can't go below its minimum, so a smaller size would
        // silently give a bigger picture. (Settings sizes itself; Help takes
        // the size as asked.)
        if target == .main,
           size.width < Self.minimumWindowSize.width || size.height < Self.minimumWindowSize.height {
            problems.append("MacSnapshotSize \(Self.format(size)) is below the main window's minimum \(Self.format(Self.minimumWindowSize)); the picture will be the minimum")
        }

        offscreen = !Self.isYes(value("MacSnapshotOnScreen"))
        dumpsControls = Self.isYes(value("MacSnapshotDumpControls"))
        if let text = value("MacSnapshotType"), !text.isEmpty { typedText = text }
        submitsTypedText = Self.isYes(value("MacSnapshotSubmit"))
        if submitsTypedText && typedText == nil {
            problems.append("MacSnapshotSubmit YES without MacSnapshotType: nothing to submit")
        }
        opaque = Self.isYes(value("MacSnapshotOpaque"))
        if let raw = value("MacSnapshotActivate") { activates = Self.isYes(raw) }
        if let path = value("MacSnapshotScript"), !path.isEmpty {
            scriptPath = URL(fileURLWithPath: path)
        }
    }

    /// The options in this process's own launch arguments.
    public static func fromProcess() -> MacSnapshotOptions? {
        MacSnapshotOptions(arguments: ProcessInfo.processInfo.arguments) {
            UserDefaults.standard.string(forKey: $0)
        }
    }

    /// The PNG's size in pixels for the main window at this backing scale
    /// (the capture is the window's frame at the display's resolution).
    public func pixelSize(scale: CGFloat) -> CGSize {
        let width = max(size.width, Self.minimumWindowSize.width)
        let height = max(size.height, Self.minimumWindowSize.height)
        return CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
    }

    /// "1440x900" → 1440 × 900 points. Positive whole or decimal numbers
    /// either side of a lowercase x.
    public static func parseSize(_ text: String) -> CGSize? {
        let parts = text.split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]),
              width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    /// `UserDefaults.bool(forKey:)`'s reading of a string: YES, true or a
    /// non-zero number.
    static func isYes(_ text: String?) -> Bool {
        guard let text = text?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        if text == "yes" || text == "true" { return true }
        if let number = Double(text) { return number != 0 }
        return false
    }

    private static func format(_ size: CGSize) -> String {
        "\(format(Double(size.width)))x\(format(Double(size.height)))"
    }

    private static func format(_ number: Double) -> String {
        number == number.rounded() ? String(Int(number)) : String(number)
    }
}

/// One step of a `-MacSnapshotScript` file. One step a line; blank lines
/// and lines starting with `#` are skipped:
///
/// - `wait <seconds>` — let the app work (a reply, a transition).
/// - `shot <name>` — photograph the main window as `<name>.png`.
/// - `key <combo>` — a real key event to the app (menus see it first, as a
///   key equivalent; then the key window's first responder):
///   `return`, `escape`, `tab`, `space`, `up`, `down`, `left`, `right`, or a
///   letter or digit, after any of `cmd+`, `option+`, `shift+`, `ctrl+`.
/// - `type <text>` — each character as a key event to the key window.
/// - `focus` — make the window's first editable text field or text view the
///   first responder (the composer).
/// - `say <text>` — print `SAY <text>` (a marker in the log).
/// - `field` — print the focused text's contents and the window's first
///   responder's class as `FIELD <text> responder <class>`.
/// - `click <x> <y>` — a left click at that point of the window's content,
///   in points from its top-left corner (for a control the keyboard doesn't
///   reach without Full Keyboard Access, such as Copy).
/// - `pasteboard` — print the pasteboard's text as `PASTEBOARD <text>`, only
///   once the app has changed it (never the Mac's own). Whatever was there
///   before the script is put back when it ends.
/// - `controls` — print the window's AppKit controls (`CONTROL …` lines).
/// - `menu <title>` — print that menu bar menu's items as `MENU <title>
///   <key> enabled|disabled` (is an item there, and on?).
public enum MacSnapshotStep: Equatable, Sendable {
    case wait(Double)
    case shot(String)
    case key(Key)
    case type(String)
    case focus
    case say(String)
    case field
    case controls
    case menu(String)
    case click(x: Double, y: Double)
    case pasteboard

    /// A key and its modifiers, as `NSEvent.keyEvent` takes them.
    public struct Key: Equatable, Sendable {
        public var characters: String
        public var keyCode: UInt16
        public var command = false
        public var option = false
        public var shift = false
        public var control = false
        /// Arrow keys carry the function and numeric-pad flags.
        public var isArrow = false
    }

    /// The steps in `text`, and a problem for each line that isn't one.
    public static func parse(_ text: String) -> (steps: [MacSnapshotStep], problems: [String]) {
        var steps: [MacSnapshotStep] = []
        var problems: [String] = []
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let word = line.prefix { !$0.isWhitespace }
            let rest = line.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
            switch String(word) {
            case "wait":
                if let seconds = Double(rest), seconds >= 0, seconds.isFinite { steps.append(.wait(seconds)); continue }
            case "shot":
                if !rest.isEmpty, !rest.contains("/") { steps.append(.shot(rest)); continue }
            case "key":
                if let key = parseKey(rest) { steps.append(.key(key)); continue }
            case "type":
                if !rest.isEmpty { steps.append(.type(rest)); continue }
            case "click":
                let numbers = rest.split(separator: " ").compactMap { Double($0) }
                if numbers.count == 2, numbers.allSatisfy({ $0 >= 0 && $0.isFinite }) {
                    steps.append(.click(x: numbers[0], y: numbers[1])); continue
                }
            case "pasteboard" where rest.isEmpty: steps.append(.pasteboard); continue
            case "menu":
                if !rest.isEmpty { steps.append(.menu(rest)); continue }
            case "say":
                steps.append(.say(rest)); continue
            case "focus" where rest.isEmpty: steps.append(.focus); continue
            case "field" where rest.isEmpty: steps.append(.field); continue
            case "controls" where rest.isEmpty: steps.append(.controls); continue
            default: break
            }
            problems.append("MacSnapshotScript line \(index + 1) isn't a step: '\(line)'")
        }
        return (steps, problems)
    }

    /// `cmd+5`, `option+return`, `down`, `a`.
    public static func parseKey(_ combo: String) -> Key? {
        var parts = combo.lowercased().split(separator: "+").map(String.init)
        guard let name = parts.popLast(), !name.isEmpty else { return nil }
        var key: Key
        switch name {
        case "return": key = Key(characters: "\r", keyCode: 36)
        case "escape": key = Key(characters: "\u{1b}", keyCode: 53)
        case "tab": key = Key(characters: "\t", keyCode: 48)
        case "space": key = Key(characters: " ", keyCode: 49)
        case "left": key = Key(characters: "\u{F702}", keyCode: 123, isArrow: true)
        case "right": key = Key(characters: "\u{F703}", keyCode: 124, isArrow: true)
        case "down": key = Key(characters: "\u{F701}", keyCode: 125, isArrow: true)
        case "up": key = Key(characters: "\u{F700}", keyCode: 126, isArrow: true)
        default:
            guard name.count == 1, let code = letterKeyCodes[name] else { return nil }
            key = Key(characters: name, keyCode: code)
        }
        for modifier in parts {
            switch modifier {
            case "cmd": key.command = true
            case "option": key.option = true
            case "shift": key.shift = true
            case "ctrl": key.control = true
            default: return nil
            }
        }
        return key
    }

    /// ANSI key codes for the letters and digits.
    private static let letterKeyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31,
        "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    ]
}

/// What the harness checks in its own picture before it writes it, so a
/// script (and CI's launch smoke test) can't count a picture that shows
/// nothing as a screenshot. Each problem comes back in words; the harness
/// prints them as `MacSnapshot: problem …`, which fails the run.
public enum MacSnapshotCheck {
    /// Problems with `image`, a capture of a window whose frame is
    /// `pointSize` at `scale`.
    ///
    /// - The size: a locked or sleeping screen gives a picture at a
    ///   fractional scale (2306 × 1442 px for a 1280 × 800 pt window at 2×).
    /// - One colour: the window server drew nothing (all black when locked).
    /// - `expectsKeyWindow`: the close button must be red. An inactive
    ///   window's traffic lights are grey and its sidebar text washed out,
    ///   which isn't how the app looks in use.
    public static func problems(in image: CGImage, pointSize: CGSize, scale: CGFloat,
                                expectsKeyWindow: Bool) -> [String] {
        var problems: [String] = []
        let expected = CGSize(width: (pointSize.width * scale).rounded(), height: (pointSize.height * scale).rounded())
        if abs(CGFloat(image.width) - expected.width) > 2 || abs(CGFloat(image.height) - expected.height) > 2 {
            problems.append("the picture is \(image.width)x\(image.height) px, not the window's "
                + "\(Int(pointSize.width))x\(Int(pointSize.height)) pt at \(scale)x "
                + "(\(Int(expected.width))x\(Int(expected.height)) px): the window server didn't draw it at the "
                + "display's scale (a locked or sleeping screen does this)")
        }
        guard let pixels = Pixels(image) else {
            problems.append("the picture couldn't be read back to check it")
            return problems
        }
        if pixels.isOneColour() {
            problems.append("the picture is a single colour: nothing was drawn (a locked or sleeping screen does this)")
        }
        if expectsKeyWindow, !pixels.hasRedCloseButton(scale: scale) {
            problems.append("the window wasn't the key window (its close button isn't red): an inactive window's "
                + "traffic lights are grey and its sidebar text washed out. Run on an unlocked Mac with nothing "
                + "else taking the keyboard, or pass -MacSnapshotActivate NO to accept it")
        }
        return problems
    }

    /// The image as 8-bit sRGB RGBA, top row first.
    struct Pixels {
        let width: Int
        let height: Int
        private let bytes: [UInt8]

        init?(_ image: CGImage) {
            let w = image.width, h = image.height
            guard w > 0, h > 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: w * h * 4)
            let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(data: raw.baseAddress, width: w, height: h,
                                              bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { return nil }
            width = w
            height = h
            bytes = buffer
        }

        /// (r, g, b, a) at x, y (y = 0 is the top row).
        func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            let offset = (y * width + x) * 4
            return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]), Int(bytes[offset + 3]))
        }

        /// Every sample on a grid over the middle of the picture (clear of
        /// the rounded corners) is within a few levels of the first.
        func isOneColour(tolerance: Int = 4) -> Bool {
            let columns = 48, rows = 32
            let x0 = width / 10, y0 = height / 10
            let spanX = max(width - 2 * x0 - 1, 0), spanY = max(height - 2 * y0 - 1, 0)
            let first = pixel(x0, y0)
            for row in 0...rows {
                for column in 0...columns {
                    let p = pixel(x0 + spanX * column / columns, y0 + spanY * row / rows)
                    if abs(p.r - first.r) > tolerance || abs(p.g - first.g) > tolerance
                        || abs(p.b - first.b) > tolerance || abs(p.a - first.a) > tolerance {
                        return false
                    }
                }
            }
            return true
        }

        /// A red pixel where a key window's close button sits: within the
        /// first 48 pt of the top-left corner. (#FF5F57 in light and dark;
        /// an inactive window's is grey.)
        func hasRedCloseButton(scale: CGFloat) -> Bool {
            let reach = min(Int((48 * max(scale, 1)).rounded()), width, height)
            for y in 0..<reach {
                for x in 0..<reach {
                    let p = pixel(x, y)
                    guard p.a > 200 else { continue }
                    if p.r >= 190, p.g <= 140, p.b <= 140, p.r - p.g >= 80 { return true }
                }
            }
            return false
        }
    }
}

/// The harness's picture as the Mac App Store wants it (`-MacSnapshotOpaque`).
public enum MacSnapshotImage {
    /// The image with its transparent corners filled and no alpha channel.
    /// Each corner takes the colour found a little inside it (the sidebar's
    /// at the left, the detail's at the right), so the window reads as a
    /// square-cornered picture of itself.
    public static func flattened(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let source = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        source.draw(image, in: full)
        guard let pixels = source.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let bytesPerRow = source.bytesPerRow
        // 24 px covers the corner radius at 2x with room to spare; the colour
        // is read from inside it.
        let corner = min(24, width / 4, height / 4)
        let probe = min(corner * 2, width / 2, height / 2)
        func color(x: Int, y: Int) -> CGColor {
            // Row 0 of the buffer is the top of the picture.
            let offset = y * bytesPerRow + x * 4
            let alpha = CGFloat(pixels[offset + 3]) / 255
            guard alpha > 0 else { return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) }
            return CGColor(srgbRed: CGFloat(pixels[offset]) / 255 / alpha,
                           green: CGFloat(pixels[offset + 1]) / 255 / alpha,
                           blue: CGFloat(pixels[offset + 2]) / 255 / alpha, alpha: 1)
        }
        guard let output = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // Corners in buffer terms (top-left origin) and their drawing rects
        // (bottom-left origin).
        let corners: [(probeX: Int, probeY: Int, rect: CGRect)] = [
            (probe, probe, CGRect(x: 0, y: height - corner, width: corner, height: corner)),
            (width - 1 - probe, probe, CGRect(x: width - corner, y: height - corner, width: corner, height: corner)),
            (probe, height - 1 - probe, CGRect(x: 0, y: 0, width: corner, height: corner)),
            (width - 1 - probe, height - 1 - probe, CGRect(x: width - corner, y: 0, width: corner, height: corner)),
        ]
        output.setFillColor(color(x: width / 2, y: height / 2))
        output.fill(full)
        for item in corners {
            output.setFillColor(color(x: item.probeX, y: item.probeY))
            output.fill(item.rect)
        }
        output.draw(image, in: full)
        return output.makeImage()
    }
}
#endif
