import SwiftUI

/// A looping stick figure doing one Hyrox move (V4Moves board). Limbs are
/// drawn from joint angles at a few keyframes (design/v4/move-figures/
/// figure_poses.py), on a 100 x 100 canvas. The far side is light blue, the
/// near side brand blue. Stops on the first pose with Reduce Motion.
public struct MoveFigure: View {
    public enum Move: String, CaseIterable, Sendable {
        case run, skierg, sledPush, row, wallBall, squat, goblet, press, lunge, burpee, carry

        /// The figure for an exercise in the catalog, if there is a close one.
        public init?(exerciseID: String?) {
            switch exerciseID {
            case "run": self = .run
            case "skierg", "lat_pulldown": self = .skierg
            case "sled_push", "sled_pull", "leg_press": self = .sledPush
            case "row", "cable_row", "bent_over_row": self = .row
            case "wall_balls": self = .wallBall
            case "back_squat": self = .squat
            case "goblet_squat": self = .goblet
            case "db_thruster", "push_press", "db_press": self = .press
            case "sandbag_lunges", "walking_lunge", "split_squat", "bulgarian_split_squat", "step_up": self = .lunge
            case "burpee_broad_jump", "burpee", "box_jump": self = .burpee
            case "farmers_carry", "farmer_hold", "suitcase_hold", "plate_pinch": self = .carry
            default: return nil
            }
        }

        public var label: String {
            switch self {
            case .run: "Running"
            case .skierg: "SkiErg: arms pull down as you hinge"
            case .sledPush: "Sled push: lean in, drive with the legs"
            case .row: "Rowing: legs, then lean back, then arms"
            case .wallBall: "Wall balls: squat, then drive the ball up"
            case .squat: "Back squat: bar on your back, sit down, stand up"
            case .goblet: "Goblet squat: weight at your chest, sit down, stand up"
            case .press: "Press: bend your legs, then drive the weight overhead"
            case .lunge: "Lunges: step and lower the back knee"
            case .burpee: "Burpee broad jumps: drop, then jump forward"
            case .carry: "Farmers carry: tall chest, quick steps"
            }
        }
    }

    let move: Move
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ move: Move, size: CGFloat = 116) {
        self.move = move
        self.size = size
    }

    public var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let spec = Self.spec(move)
            let phase = reduceMotion ? 0 : (seconds.truncatingRemainder(dividingBy: spec.duration)) / spec.duration
            Canvas { ctx, canvasSize in
                ctx.scaleBy(x: canvasSize.width / 100, y: canvasSize.height / 100)
                Self.draw(move, pose: spec.pose(at: phase), phase: phase, in: &ctx)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(move.label)
    }

    // MARK: Poses

    struct Pose {
        var bx = 0.0, by = 0.0, t = 0.0
        var ua1 = 0.0, fa1 = 0.0, ua2 = 0.0, fa2 = 0.0
        var th1 = 0.0, sh1 = 0.0, th2 = 0.0, sh2 = 0.0

        func mixed(_ o: Pose, _ f: Double) -> Pose {
            func m(_ a: Double, _ b: Double) -> Double { a + (b - a) * f }
            return Pose(bx: m(bx, o.bx), by: m(by, o.by), t: m(t, o.t), ua1: m(ua1, o.ua1), fa1: m(fa1, o.fa1),
                        ua2: m(ua2, o.ua2), fa2: m(fa2, o.fa2), th1: m(th1, o.th1), sh1: m(sh1, o.sh1),
                        th2: m(th2, o.th2), sh2: m(sh2, o.sh2))
        }
    }

    struct Spec {
        var duration: Double
        var frames: [(Double, Pose)]

        /// Ease in and out between keyframes, like the CSS original.
        func pose(at phase: Double) -> Pose {
            let p = phase * 100
            for i in 0..<(frames.count - 1) {
                let (a, pa) = frames[i], (b, pb) = frames[i + 1]
                if p >= a && p <= b {
                    let f = b > a ? (p - a) / (b - a) : 0
                    let eased = f * f * (3 - 2 * f)
                    return pa.mixed(pb, eased)
                }
            }
            return frames.last?.1 ?? Pose()
        }
    }

    static func spec(_ move: Move) -> Spec {
        switch move {
        case .run:
            let a = Pose(t: -10, ua1: 35, fa1: -80, ua2: -40, fa2: -80, th1: -35, sh1: 15, th2: 30, sh2: 70)
            let b = Pose(t: -10, ua1: -40, fa1: -80, ua2: 35, fa2: -80, th1: 30, sh1: 70, th2: -35, sh2: 15)
            var a2 = a; a2.by = -2.5
            var b2 = b; b2.by = -2.5
            return Spec(duration: 0.7, frames: [(0, a), (25, a2), (50, b), (75, b2), (100, a)])
        case .skierg:
            let up = Pose(ua1: -165, fa1: -10, ua2: -165, fa2: -10)
            let pull = Pose(bx: -3, by: 4, t: -50, ua1: -15, fa1: -15, ua2: -15, fa2: -15, th1: -35, sh1: 55, th2: -35, sh2: 55)
            return Spec(duration: 1.4, frames: [(0, up), (45, pull), (60, pull), (100, up)])
        case .sledPush:
            let a = Pose(by: 4, t: -55, ua1: -35, ua2: -35, th1: -55, sh1: 55, th2: 15, sh2: 25)
            let b = Pose(by: 4, t: -55, ua1: -35, ua2: -35, th1: 15, sh1: 25, th2: -55, sh2: 55)
            return Spec(duration: 1.0, frames: [(0, a), (50, b), (100, a)])
        case .row:
            let c = Pose(bx: 4, by: 18, t: -25, ua1: -80, ua2: -80, th1: -125, sh1: 115, th2: -125, sh2: 115)
            let f = Pose(bx: -10, by: 18, t: 25, ua1: 25, fa1: -120, ua2: 25, fa2: -120, th1: -92, sh1: 4, th2: -92, sh2: 4)
            return Spec(duration: 1.6, frames: [(0, c), (40, f), (55, f), (100, c)])
        case .squat:
            let down = Pose(by: 13, t: -24, ua1: 25, fa1: -160, ua2: 25, fa2: -160, th1: -60, sh1: 120, th2: -60, sh2: 120)
            let up = Pose(ua1: 25, fa1: -160, ua2: 25, fa2: -160)
            return Spec(duration: 2.0, frames: [(0, up), (40, down), (55, down), (90, up), (100, up)])
        case .goblet:
            let down = Pose(by: 13, t: -12, ua1: -20, fa1: -115, ua2: -20, fa2: -115, th1: -60, sh1: 120, th2: -60, sh2: 120)
            let up = Pose(ua1: -20, fa1: -115, ua2: -20, fa2: -115)
            return Spec(duration: 2.0, frames: [(0, up), (40, down), (55, down), (90, up), (100, up)])
        case .wallBall, .press:
            let sq = Pose(by: 13, t: -20, ua1: -35, fa1: -110, ua2: -35, fa2: -110, th1: -60, sh1: 120, th2: -60, sh2: 120)
            let st = Pose(ua1: -170, fa1: -5, ua2: -170, fa2: -5)
            return Spec(duration: 1.4, frames: [(0, sq), (40, st), (55, st), (100, sq)])
        case .lunge:
            let s = Pose(ua1: -150, fa1: -70, ua2: -150, fa2: -70)
            let l = Pose(by: 9, ua1: -150, fa1: -70, ua2: -150, fa2: -70, th1: 20, sh1: 50, th2: -70, sh2: 70)
            return Spec(duration: 1.6, frames: [(0, s), (45, l), (60, l), (100, s)])
        case .burpee:
            let cr = Pose(by: 13, t: -65, ua1: -25, fa1: -5, ua2: -25, fa2: -5, th1: -60, sh1: 120, th2: -60, sh2: 120)
            let air = Pose(bx: 4, by: -12, t: -5, ua1: -160, ua2: -160, th1: -20, sh1: 30, th2: -20, sh2: 30)
            return Spec(duration: 1.4, frames: [(0, cr), (30, cr), (55, air), (80, cr), (100, cr)])
        case .carry:
            let a = Pose(ua1: 4, ua2: -4, th1: -20, sh1: 10, th2: 18, sh2: 30)
            let b = Pose(ua1: -4, ua2: 4, th1: 18, sh1: 30, th2: -20, sh2: 10)
            var a2 = a; a2.by = -1.5
            var b2 = b; b2.by = -1.5
            return Spec(duration: 1.1, frames: [(0, a), (25, a2), (50, b), (75, b2), (100, a)])
        }
    }

    // MARK: Drawing

    private static let near = Color(hex: 0x0A66D8)
    private static let far = Color(hex: 0x7FB2F0)
    private static let prop = Color(hex: 0xC9D3E0)
    private static let propDark = Color(hex: 0xB8C3D2)
    private static let teal = Color(hex: 0x0B8478)
    private static let ball = Color(hex: 0x0FAE9C)

    private static func rotated(_ ctx: GraphicsContext, _ degrees: Double, about x: Double, _ y: Double) -> GraphicsContext {
        var c = ctx
        c.translateBy(x: x, y: y)
        c.rotate(by: .degrees(degrees))
        c.translateBy(x: -x, y: -y)
        return c
    }

    private static func line(_ ctx: GraphicsContext, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double,
                             _ color: Color, _ width: Double) {
        var p = Path()
        p.move(to: CGPoint(x: x1, y: y1))
        p.addLine(to: CGPoint(x: x2, y: y2))
        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private static func rect(_ ctx: GraphicsContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double, r: Double, _ color: Color) {
        ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r), with: .color(color))
    }

    static func draw(_ move: Move, pose: Pose, phase: Double, in ctx: inout GraphicsContext) {
        line(ctx, 8, 89, 92, 89, Color(hex: 0xD5DCE6), 2)
        switch move {
        case .skierg:
            rect(ctx, 76, 12, 9, 77, r: 3, prop)
            rect(ctx, 70, 10, 21, 8, r: 4, propDark)
        case .sledPush:
            var sled = Path()
            sled.move(to: CGPoint(x: 76, y: 66)); sled.addLine(to: CGPoint(x: 90, y: 66))
            sled.addLine(to: CGPoint(x: 94, y: 88)); sled.addLine(to: CGPoint(x: 72, y: 88)); sled.closeSubpath()
            ctx.fill(sled, with: .color(prop))
            rect(ctx, 74, 62, 18, 6, r: 3, propDark)
            rect(ctx, 87, 46, 5, 18, r: 2, propDark)
        case .row:
            line(ctx, 22, 82, 88, 82, prop, 4)
            let fly = rotated(ctx, phase * 360, about: 88, 70)
            fly.stroke(Path(ellipseIn: CGRect(x: 78, y: 60, width: 20, height: 20)), with: .color(propDark), lineWidth: 4)
            line(fly, 88, 60, 88, 80, propDark, 3)
        case .wallBall:
            ctx.stroke(Path(ellipseIn: CGRect(x: 64, y: -18, width: 12, height: 12)), with: .color(ball), lineWidth: 3)
        default:
            break
        }

        var body = ctx
        body.translateBy(x: pose.bx, y: pose.by)
        leg(body, pose.th1, pose.sh1, far)
        let torso = rotated(body, pose.t, about: 50, 60)
        let holdsWeights = move == .carry || move == .goblet || move == .press
        arm(torso, pose.ua1, pose.fa1, far, weight: holdsWeights)
        line(torso, 50, 60, 50, 36, near, 8)
        torso.fill(Path(ellipseIn: CGRect(x: 43, y: 19, width: 14, height: 14)), with: .color(near))
        if move == .lunge { rect(torso, 38, 31, 24, 9, r: 4, teal) }
        arm(torso, pose.ua2, pose.fa2, near, weight: holdsWeights)
        if move == .squat {
            // The bar from its end: a plate behind the shoulders.
            torso.fill(Path(ellipseIn: CGRect(x: 33, y: 30, width: 17, height: 17)), with: .color(teal))
            torso.fill(Path(ellipseIn: CGRect(x: 39.5, y: 36.5, width: 4, height: 4)), with: .color(prop))
        }
        leg(body, pose.th2, pose.sh2, near)
        if move == .wallBall {
            // The ball rides up with the throw (CSS wb-ball keyframes).
            let keys: [(Double, Double, Double)] = [(0, 9, -2), (40, 2, -46), (55, 2, -60), (70, 2, -46), (100, 9, -2)]
            let p = phase * 100
            var dx = 9.0, dy = -2.0
            for i in 0..<(keys.count - 1) where p >= keys[i].0 && p <= keys[i + 1].0 {
                let f = (p - keys[i].0) / (keys[i + 1].0 - keys[i].0), e = f * f * (3 - 2 * f)
                dx = keys[i].1 + (keys[i + 1].1 - keys[i].1) * e
                dy = keys[i].2 + (keys[i + 1].2 - keys[i].2) * e
            }
            body.fill(Path(ellipseIn: CGRect(x: 44 + dx, y: 34 + dy, width: 12, height: 12)), with: .color(ball))
        }
    }

    private static func arm(_ ctx: GraphicsContext, _ upper: Double, _ fore: Double, _ color: Color, weight: Bool) {
        let u = rotated(ctx, upper, about: 50, 36)
        line(u, 50, 36, 50, 47, color, 5.5)
        let f = rotated(u, fore, about: 50, 47)
        line(f, 50, 47, 50, 57, color, 5)
        if weight { rect(f, 45, 56, 10, 9, r: 2, teal) }
    }

    private static func leg(_ ctx: GraphicsContext, _ thigh: Double, _ shin: Double, _ color: Color) {
        let t = rotated(ctx, thigh, about: 50, 60)
        line(t, 50, 60, 50, 73, color, 6.5)
        let s = rotated(t, shin, about: 50, 73)
        line(s, 50, 73, 50, 86, color, 6)
    }
}

#Preview {
    LazyVGrid(columns: [GridItem(), GridItem()]) {
        ForEach(MoveFigure.Move.allCases, id: \.self) { MoveFigure($0, size: 120) }
    }
}
