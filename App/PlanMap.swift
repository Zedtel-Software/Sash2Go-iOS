import Sash2GoCore
import SwiftUI

/// What is measured, with the same scales and colours as in Sashinator.
enum Metric: String, CaseIterable, Identifiable {
    case download = "Download", latency = "Delay"
    var id: Self { self }
    private var bad: Double { self == .download ? 0 : 150 }
    private var good: Double { self == .download ? 300 : 5 }
    func value(_ point: Point) -> Double { self == .download ? point.downloadMbps : point.latencyMs }
    func isProblem(_ value: Double) -> Bool { self == .download ? value < 25 : value >= 60 }
    func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0))) + (self == .download ? " Mbit/s" : " ms") }

    private static let ramp: [UInt32] = [0x0e3d7e, 0x1757ac, 0x2370cd, 0x338ced, 0x6aabf1, 0x9dc8f7, 0xcce3fd]
    static let problem = Color(red: 0xdc / 255, green: 0x3c / 255, blue: 0x3d / 255)

    func colour(_ value: Double) -> Color {
        if isProblem(value) { return Self.problem }
        let at = min(max((value - bad) / (good - bad), 0), 1) * Double(Self.ramp.count - 1)
        let i = min(Int(at), Self.ramp.count - 2), t = at - Double(i)
        func part(_ shift: UInt32) -> Double {
            let a = Double(Self.ramp[i] >> shift & 0xff), b = Double(Self.ramp[i + 1] >> shift & 0xff)
            return (a + (b - a) * t) / 255
        }
        return Color(red: part(16), green: part(8), blue: part(0))
    }
}

struct PlanMap: View {
    let plan: Plan
    var points: [Point] = []
    var metric = Metric.download
    /// Pixels of the plan per metre.
    var scale: Double?
    var me: Spot?
    var tap: ((Spot) -> Void)?

    var body: some View {
        GeometryReader { space in
            let k = min(space.size.width / plan.size.width, space.size.height / plan.size.height)
            Canvas { context, size in
                context.translateBy(x: (size.width - plan.size.width * k) / 2, y: (size.height - plan.size.height * k) / 2)
                let page = CGRect(x: 0, y: 0, width: plan.size.width * k, height: plan.size.height * k)
                context.fill(Path(page), with: .color(.white))
                if let picture = plan.picture { context.draw(Image(uiImage: picture), in: page) }
                context.clip(to: Path(page))
                func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * k, y: y * k) }
                let radius = max((scale ?? plan.size.width / 20) * k, 8)
                for point in points {
                    let place = at(point.x, point.y), value = metric.value(point)
                    context.fill(Path(ellipseIn: CGRect(x: place.x - radius, y: place.y - radius, width: 2 * radius, height: 2 * radius)), with: .color(metric.colour(value).opacity(0.55)))
                }
                if plan.picture == nil { Self.draw(plan.walls, in: context, k) }
                for point in points where metric.isProblem(metric.value(point)) {
                    // A cross, so that it also shows without telling colours apart.
                    context.draw(Text("✕").font(.caption2.bold()).foregroundStyle(.black), at: at(point.x, point.y))
                }
                if let me {
                    let dot = Path(ellipseIn: CGRect(x: me.x * k - 8, y: me.y * k - 8, width: 16, height: 16))
                    context.fill(dot, with: .color(.orange))
                    context.stroke(dot, with: .color(.black), lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { place in
                let x = (place.x - (space.size.width - plan.size.width * k) / 2) / k, y = (place.y - (space.size.height - plan.size.height * k) / 2) / k
                if (0...plan.size.width).contains(x) && (0...plan.size.height).contains(y) { tap?(Spot(x, y)) }
            }
        }
        .accessibilityLabel("Floor plan with \(points.count) measurements")
    }

    static func draw(_ walls: [Wall], in context: GraphicsContext, _ k: Double) {
        for wall in walls {
            var line = Path()
            line.move(to: CGPoint(x: wall.x1 * k, y: wall.y1 * k))
            line.addLine(to: CGPoint(x: wall.x2 * k, y: wall.y2 * k))
            let thin = wall.material == "door" || wall.material == "window"
            context.stroke(line, with: .color(thin ? .gray : .black), style: StrokeStyle(lineWidth: thin ? 1.5 : 3, lineCap: .round))
        }
    }
}

extension Drawing {
    var plan: Plan { Plan(walls: walls, picture: nil, size: CGSize(width: width, height: height)) }

    /// The plan as a picture, exactly one pixel for each unit of the drawing.
    func png() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for wall in walls {
                let thin = wall.material == "door" || wall.material == "window"
                (thin ? UIColor.gray : UIColor.black).setStroke()
                let line = UIBezierPath()
                line.lineWidth = thin ? 3 : 7
                line.lineCapStyle = .round
                line.move(to: CGPoint(x: wall.x1, y: wall.y1))
                line.addLine(to: CGPoint(x: wall.x2, y: wall.y2))
                line.stroke()
            }
        }
    }
}
