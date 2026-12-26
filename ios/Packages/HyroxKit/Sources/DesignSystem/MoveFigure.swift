import SwiftUI

/// A person doing the move, in two tones of one colour: the near side solid,
/// the far side lighter, the kit in ink. One figure for each move (see
/// `FigureMotions.swift`), looping, and still with Reduce Motion on.
public struct MoveFigure: View {
    enum Mode {
        /// Between two moments and back.
        case swing
        /// Round through every moment at an even speed (arm circles, pedals).
        case loop
        /// Through every moment, easing into each one (a burpee).
        case keys
    }

    enum Prop {
        case none, wall, sideWall, backWall, backWallNear, post
        case weights, oneWeight, plates, plate, plateBack, weight, bell, bag, ball
        case skierg, sled, sledRope, rower, bike
        case bench, benchBack, benchLow, box, boxFront, bar, cable, cableBack, pulldown, press
    }

    struct Motion {
        let seconds: Double
        let mode: Mode
        let prop: Prop
        /// Twelve points each: see `Joint`.
        let frames: [[CGPoint]]

        init(_ seconds: Double, _ mode: Mode, _ prop: Prop, _ frames: String...) {
            self.seconds = seconds
            self.mode = mode
            self.prop = prop
            self.frames = frames.map { frame in
                frame.split(separator: " ").map { pair in
                    let xy = pair.split(separator: ",").compactMap { Double($0) }
                    return xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : .zero
                }
            }
        }

        /// The joints `phase` (0 to 1) of the way through one repeat.
        func pose(at phase: Double) -> Pose {
            switch mode {
            case .swing:
                let wave = (1 - cos(phase * 2 * .pi)) / 2
                return Pose(frames[0], frames[1], wave * wave * (3 - 2 * wave))
            case .loop, .keys:
                let place = phase * Double(frames.count)
                let i = min(Int(place), frames.count - 1)
                let t = place - Double(i)
                return Pose(frames[i], frames[(i + 1) % frames.count], mode == .loop ? t : t * t * (3 - 2 * t))
            }
        }
    }

    enum Joint: Int {
        case head, neck, hip, farElbow, farHand, elbow, hand, farKnee, farFoot, knee, foot, back
    }

    struct Pose {
        private let points: [CGPoint]

        init(_ a: [CGPoint], _ b: [CGPoint], _ t: Double) {
            points = zip(a, b).map { CGPoint(x: $0.x + ($1.x - $0.x) * t, y: $0.y + ($1.y - $0.y) * t) }
        }

        subscript(_ joint: Joint) -> CGPoint { points[joint.rawValue] }
        /// Where the arms join the back.
        var shoulder: CGPoint { CGPoint(x: self[.neck].x, y: self[.neck].y + 2) }
    }

    private let motion: Motion
    private let size: CGFloat
    private let color: Color
    /// Nil on a blend, where the gap round the near arm is cut out instead.
    private let ground: Color?
    private let isStill: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Nil when there is no figure for the move. `ground` is the colour behind it.
    public init?(_ moveID: String?, size: CGFloat, color: Color, ground: Color = Palette.card) {
        self.init(moveID, size: size, color: color, optionalGround: ground, isStill: false)
    }

    /// White, or ink on a light theme, on the live workout's blend.
    /// `isStill` is one telling moment, for the lock screen, where iOS plays
    /// no animation.
    public init?(onHero moveID: String?, size: CGFloat, color: Color = Palette.onHero, isStill: Bool = false) {
        self.init(moveID, size: size, color: color, optionalGround: nil, isStill: isStill)
    }

    private init?(_ moveID: String?, size: CGFloat, color: Color, optionalGround: Color?, isStill: Bool) {
        guard let motion = Self.motion(moveID) else { return nil }
        self.motion = motion
        self.size = size
        self.color = color
        ground = optionalGround
        self.isStill = isStill
    }

    /// The figure for an exercise in the catalog or a warm-up move.
    static func motion(_ moveID: String?) -> Motion? {
        guard let moveID else { return nil }
        return motions[moveID == "mobility" ? "cat_cow" : moveID]
    }

    public static func exists(for moveID: String?) -> Bool { motion(moveID) != nil }

    public var body: some View {
        Group {
            if isStill {
                drawing(at: motion.mode == .swing ? 0.4 : 0.1)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                    let seconds = context.date.timeIntervalSinceReferenceDate
                    drawing(at: reduceMotion ? 0 : seconds.truncatingRemainder(dividingBy: motion.seconds) / motion.seconds)
                }
            }
        }
        .frame(width: size, height: size)
        // The row beside it says the name and the steps.
        .accessibilityHidden(true)
    }

    private func drawing(at phase: Double) -> some View {
        Canvas { ctx, canvas in
            // A little smaller than the frame, so a ball overhead fits.
            ctx.scaleBy(x: canvas.width / 108, y: canvas.height / 108)
            ctx.translateBy(x: 4, y: 9)
            // A layer of its own, so what is cut out shows the blend behind.
            ctx.drawLayer { layer in
                FigureDrawing(ctx: layer, pose: motion.pose(at: phase), color: color, ground: ground).draw(motion.prop)
            }
        }
    }
}

/// Draws one moment: the kit behind, the far side, the body, the near side,
/// and the kit in hand.
private struct FigureDrawing {
    let ctx: GraphicsContext
    let pose: MoveFigure.Pose
    let color: Color
    let ground: Color?

    private var far: Color { color.opacity(ground == nil ? 0.5 : 0.42) }
    private var ink: Color { ground == nil ? Palette.figureKitOnHero : Palette.textPrimary }
    private var kit: Color { ground == nil ? Palette.figureKitOnHero.opacity(0.45) : Palette.figureKit }
    private var kitDark: Color { ground == nil ? Palette.figureKitOnHero : Palette.figureKitDark }

    func draw(_ prop: MoveFigure.Prop) {
        line([p(6, 95), p(94, 95)], 2, ground == nil ? color.opacity(0.35) : Palette.separator.opacity(0.6))
        behind(prop)
        line([pose[.hip], pose[.farKnee], pose[.farFoot]], 8.5, far)
        line([pose.shoulder, pose[.farElbow], pose[.farHand]], 6.5, far)
        if prop == .weights { handWeight(pose[.farHand]) }
        if prop == .plates { pinchedPlate(pose[.farHand]) }

        var back = Path()
        let a = pose.shoulder, b = pose[.hip], bend = pose[.back]
        back.move(to: a)
        back.addQuadCurve(to: b, control: p((a.x + b.x) / 2 + 2 * bend.x, (a.y + b.y) / 2 + 2 * bend.y))
        ctx.stroke(back, with: .color(color), style: StrokeStyle(lineWidth: 12.5, lineCap: .round))
        dot(pose[.head], 7.6, color)
        line([pose[.hip], pose[.knee], pose[.foot]], 9, color)

        let underArm: Set<MoveFigure.Prop> = [.bag, .plateBack, .weight, .bench]
        if underArm.contains(prop) { inHand(prop) }
        let arm = [pose.shoulder, pose[.elbow], pose[.hand]]
        line(ground == nil ? [belowShoulder] + arm.dropFirst() : arm, 9.5, ground)
        line(arm, 6.8, color)
        if !underArm.contains(prop) { inHand(prop) }
    }

    /// Where the gap round the near arm starts when it is cut out: just past
    /// the shoulder, so the arm grows out of the body in one piece.
    private var belowShoulder: CGPoint {
        let a = pose.shoulder, b = pose[.elbow]
        let t = min(1, 11 / max(hypot(b.x - a.x, b.y - a.y), 1))
        return p(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
    }

    private func behind(_ prop: MoveFigure.Prop) {
        let hand = pose[.hand]
        switch prop {
        case .wall: box(85, 6, 6, 89, 2, kit)
        // Standing sideways to it, so the wall is the surface behind the figure.
        case .sideWall:
            box(12, 3, 76, 92, 3, kit.opacity(0.38))
            // A few bricks, so it reads as a wall and not a background.
            for (row, y) in [18.0, 34, 50, 66, 82].enumerated() {
                line([p(12, y), p(88, y)], 1.4, ground)
                for x in row % 2 == 0 ? [31.0, 69] : [50] { line([p(x, y), p(x, y + (row == 4 ? 13 : 16))], 1.4, ground) }
            }
        case .backWall: box(36, 2, 6, 93, 2, kit)
        case .backWallNear: box(22, 14, 6, 81, 2, kit)
        case .post: box(33, 2, 6, 93, 2, kit)
        case .skierg:
            box(82, 8, 9, 87, 3, kit)
            line([p(84, 12), hand], 1.5, kitDark)
            box(76, 5, 18, 9, 4, kitDark)
        case .sled:
            box(74, 40, 4.5, 50, 2, kitDark)
            box(80, 62, 14, 10, 2, kit)
            box(80, 74, 14, 10, 2, kit)
            box(70, 87, 27, 7, 3, kitDark)
        case .sledRope:
            line([hand, p(80, 84)], 1.6, kitDark)
            box(80, 64, 13, 9, 2, kit)
            box(80, 75, 13, 9, 2, kit)
            box(76, 87, 21, 7, 3, kitDark)
        case .rower:
            line([p(12, 87), p(94, 87)], 4, kit)
            dot(p(88, 72), 10, kit)
            dot(p(88, 72), 4, ground)
            line([hand, p(84, 68)], 1.6, kitDark)
            box(pose[.hip].x - 8, 82, 16, 4, 2, kitDark)
        case .bike:
            for x in [24.0, 80] { ctx.stroke(circle(p(x, 80), 12), with: .color(kit), lineWidth: 4) }
            line([p(24, 80), p(38, 58), p(52, 78), p(71, 52)], 3, kitDark)
            line([p(38, 58), p(71, 56)], 3, kitDark)
            line([p(71, 47), p(80, 80)], 3, kitDark)
            line([p(33, 56), p(43, 56)], 4, kitDark)
        case .bench:
            box(8, 68, 26, 7, 3, kit)
            line([p(13, 75), p(13, 93)], 3, kit)
            line([p(29, 75), p(29, 93)], 3, kit)
        case .benchBack:
            box(8, 75, 24, 6, 3, kit)
            line([p(13, 80), p(13, 93)], 3, kit)
            line([p(27, 80), p(27, 93)], 3, kit)
        case .benchLow:
            box(2, 77, 20, 6, 3, kit)
            line([p(6, 82), p(6, 93)], 3, kit)
            line([p(18, 82), p(18, 93)], 3, kit)
        case .boxFront: box(56, 81, 30, 14, 3, kit)
        case .box: box(56, 80, 34, 15, 3, kit)
        case .bar: line([p(34, 14), p(80, 14)], 4, kitDark)
        case .cable:
            line([hand, p(92, 63)], 1.6, kitDark)
            box(90, 44, 6, 51, 2, kit)
            line([p(74, 74), p(74, 92)], 4, kit)
        case .cableBack:
            line([hand, p(14, 37)], 1.6, kitDark)
            box(8, 12, 6, 83, 2, kit)
        case .pulldown:
            line([hand, p(56, 2)], 1.6, kitDark)
            box(32, 78, 22, 5, 2.5, kit)
            line([p(43, 83), p(43, 93)], 4, kit)
        case .press:
            line([p(30, 86), p(8, 56)], 6, kit)
            let foot = pose[.foot]
            line([p(foot.x + 9, foot.y - 14), p(foot.x + 3, foot.y + 15)], 5, kitDark)
        case .none, .weights, .oneWeight, .plates, .plate, .plateBack, .weight, .bell, .bag, .ball: break
        }
    }

    private func inHand(_ prop: MoveFigure.Prop) {
        let hand = pose[.hand], neck = pose[.neck], hip = pose[.hip]
        switch prop {
        case .weights, .oneWeight: handWeight(hand)
        case .plates: pinchedPlate(hand)
        case .plate: plate(hand, 9)
        case .plateBack: plate(p(neck.x - 4, neck.y + 3), 9)
        case .bench: plate(p(hip.x + 1, hip.y - 9), 8)
        case .weight: dot(p(hand.x + 4, hand.y), 6.5, ink)
        case .bell: dot(p(hand.x + 3, hand.y + 6), 6.5, ink)
        case .ball: dot(p(hand.x + 3, hand.y - 3), 8, ink)
        case .bag: line([p(neck.x - 13, neck.y + 1), p(neck.x + 11, neck.y - 1)], 10, ink)
        default: break
        }
    }

    private func handWeight(_ hand: CGPoint) { box(hand.x - 6, hand.y - 1, 12, 8, 3, ink) }
    private func pinchedPlate(_ hand: CGPoint) { box(hand.x - 2.5, hand.y, 5, 14, 2, ink) }

    private func plate(_ center: CGPoint, _ radius: Double) {
        dot(center, radius, ink)
        dot(center, 2, ground)
    }

    private func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private func circle(_ c: CGPoint, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    /// Nil cuts the shape out of what is drawn so far.
    private func brush(_ color: Color?) -> (GraphicsContext, GraphicsContext.Shading) {
        guard color == nil else { return (ctx, .color(color ?? .clear)) }
        var eraser = ctx
        eraser.blendMode = .destinationOut
        return (eraser, .color(.black))
    }

    private func dot(_ c: CGPoint, _ r: Double, _ fill: Color?) {
        let (ctx, shading) = brush(fill)
        ctx.fill(circle(c, r), with: shading)
    }

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ fill: Color) {
        ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r), with: .color(fill))
    }

    private func line(_ points: [CGPoint], _ width: Double, _ stroke: Color?) {
        var path = Path()
        path.addLines(points)
        let (ctx, shading) = brush(stroke)
        ctx.stroke(path, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

#Preview {
    ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))]) {
            ForEach(MoveFigure.motions.keys.sorted(), id: \.self) { id in
                VStack {
                    MoveFigure(id, size: 90, color: Palette.textPrimary)
                    Text(id).font(Typo.caption)
                }
            }
        }
    }
}
