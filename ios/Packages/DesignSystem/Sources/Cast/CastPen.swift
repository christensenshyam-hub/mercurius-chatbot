import SwiftUI

/// The way from one number of a drawing to another.
func along(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }

/// Draws the vector art of Mina, Mars, Sol and Luna. Coordinates are the design's
/// own: 280 units tall with the soles at the bottom, or 180 for Sol about his
/// middle.
struct CastPen {
    var context: GraphicsContext

    init(_ context: GraphicsContext) { self.context = context }

    // MARK: Moving the paper

    mutating func move(_ x: Double, _ y: Double) { context.translateBy(x: x, y: y) }
    mutating func turn(_ degrees: Double) { context.rotate(by: .degrees(degrees)) }
    mutating func turn(radians: Double) { context.rotate(by: .radians(radians)) }
    mutating func scale(_ x: Double, _ y: Double) { context.scaleBy(x: x, y: y) }

    /// What `draw` moves, clips or fades is over when it returns.
    func saved(_ draw: (inout CastPen) -> Void) {
        var pen = self
        draw(&pen)
    }

    // MARK: Paint

    static func color(_ hex: UInt, _ alpha: Double = 1) -> GraphicsContext.Shading {
        .color(Color(hex: hex).opacity(alpha))
    }

    static func linear(_ x: Double, _ y: Double, _ toX: Double, _ toY: Double, _ colors: UInt...) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors.map { Color(hex: $0) }),
                        startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: toX, y: toY))
    }

    static func radial(_ x: Double, _ y: Double, _ radius: Double, _ colors: UInt...) -> GraphicsContext.Shading {
        .radialGradient(Gradient(colors: colors.map { Color(hex: $0) }),
                        center: CGPoint(x: x, y: y), startRadius: 0, endRadius: radius)
    }

    // MARK: Marks

    func fill(_ path: Path, _ paint: GraphicsContext.Shading) { context.fill(path, with: paint) }

    func stroke(_ path: Path, _ paint: GraphicsContext.Shading, _ width: Double) {
        context.stroke(path, with: paint, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ paint: GraphicsContext.Shading, turned degrees: Double = 0) {
        guard rx > 0, ry > 0 else { return }
        let shape = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
        fill(shape.applying(CGAffineTransform(translationX: x, y: y).rotated(by: degrees * .pi / 180)), paint)
    }

    static func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius, style: .circular)
    }

    func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double, _ paint: GraphicsContext.Shading) {
        fill(Self.box(x, y, width, height, radius), paint)
    }

    func line(_ x: Double, _ y: Double, _ toX: Double, _ toY: Double, _ width: Double, _ paint: GraphicsContext.Shading) {
        stroke(Path { $0.move(to: CGPoint(x: x, y: y)); $0.addLine(to: CGPoint(x: toX, y: toY)) }, paint, width)
    }

    /// A bend: from, through the pull of a middle point, to.
    func curve(_ x: Double, _ y: Double, _ midX: Double, _ midY: Double, _ toX: Double, _ toY: Double,
               _ width: Double, _ paint: GraphicsContext.Shading) {
        stroke(Path {
            $0.move(to: CGPoint(x: x, y: y))
            $0.addQuadCurve(to: CGPoint(x: toX, y: toY), control: CGPoint(x: midX, y: midY))
        }, paint, width)
    }

    /// The four-pointed spark. `radius` is from its middle to a tip.
    func star(_ x: Double, _ y: Double, _ radius: Double, _ paint: UInt, _ alpha: Double = 1, turned: Double = 0) {
        guard radius > 0.01 else { return }
        saved {
            $0.move(x, y)
            $0.turn(radians: turned)
            $0.scale(radius, radius)
            $0.fill(Self.spark, Self.color(paint, alpha))
        }
    }

    private static let spark = Path(cast: "M 0 -1 C .14 -.23 .20 -.13 .9 0 C .19 .11 .12 .20 0 1 C -.14 .23 -.20 .13 -.9 0 C -.19 -.11 -.12 -.20 0 -1")

    /// Light that falls off to nothing, so it has no edge.
    func glow(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ hex: UInt, _ alpha: Double) {
        guard alpha > 0.002, width > 0, height > 0 else { return }
        saved {
            $0.move(x, y)
            $0.scale(1, height / width)
            let color = Color(hex: hex), a = min(alpha, 1)
            $0.fill(Path(ellipseIn: CGRect(x: -width, y: -width, width: width * 2, height: width * 2)), .radialGradient(
                Gradient(colors: [color.opacity(0.925 * a), color.opacity(0.416 * a), color.opacity(0)]),
                center: .zero, startRadius: 0, endRadius: width))
        }
    }
}

extension Path {
    /// The design's outlines are written as SVG path data. Only the absolute
    /// commands it uses: M, L, Q, C and Z. They are parsed once.
    init(cast data: String) {
        self.init()
        var numbers: [Double] = [], number = "", command: Character = "M"

        func endNumber() {
            if let value = Double(number) { numbers.append(value) }
            number = ""
        }
        func draw(_ path: inout Path) {
            endNumber()
            func point(_ i: Int) -> CGPoint { CGPoint(x: numbers[i], y: numbers[i + 1]) }
            let size = ["M": 2, "L": 2, "Q": 4, "C": 6][command] ?? 0
            if command == "Z" { path.closeSubpath() }
            while size > 0, numbers.count >= size {
                switch command {
                case "M": path.move(to: point(0))
                case "L": path.addLine(to: point(0))
                case "Q": path.addQuadCurve(to: point(2), control: point(0))
                default: path.addCurve(to: point(4), control1: point(0), control2: point(2))
                }
                numbers.removeFirst(size)
            }
            assert(numbers.isEmpty, "odd path data: \(data)")
            numbers = []
        }

        for character in data {
            switch character {
            case "M", "L", "Q", "C", "Z":
                draw(&self)
                command = character
            case "-":
                endNumber()
                number = "-"
            case " ", ",":
                endNumber()
            default:
                number.append(character)
            }
        }
        draw(&self)
    }
}
