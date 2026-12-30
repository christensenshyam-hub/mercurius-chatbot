import CoreGraphics
import Foundation

/// How he came into the move he is making now: the figure last drawn, and the
/// way he takes. Kept by the view that draws him, so a newer event always
/// starts from the pose and size on the screen.
struct MercTake: Equatable, Sendable {
    /// `MercPlay.id`
    var id: Int
    var at: TimeInterval
    /// The figure on screen when the move began, and the place it belonged to.
    fileprivate(set) var last: MercFigure?
    fileprivate(set) var place: MercSpot = .home
    fileprivate(set) var anchor: MercStageMap.Stand?
    /// Decided once, when both ends are known: a list that scrolls under a
    /// flight can't change its mind half way.
    fileprivate(set) var route: MercRoute?
    /// His place changed under a move that doesn't travel, or he was caught
    /// between two: he goes out in the one and comes in at the other.
    fileprivate(set) var isMoved = false
    /// He came back to a pose he had already taken up: no second trip there.
    fileprivate(set) var isLate = false
    /// He was at the pill (`MercPeek`) and not on the stage: he rises here.
    fileprivate(set) var isRising = false
    /// What he rests as changed under the move: that, and when.
    fileprivate(set) var under: (from: MercFigure, at: TimeInterval)?

    static func == (a: MercTake, b: MercTake) -> Bool {
        a.id == b.id && a.at == b.at && a.last == b.last && a.place == b.place && a.route == b.route
            && a.isMoved == b.isMoved && a.isLate == b.isLate && a.isRising == b.isRising && a.under?.at == b.under?.at
    }

    /// Where that figure is now. It goes where its place goes.
    func leaving(on map: MercStageMap) -> MercFigure? {
        guard var figure = last else { return nil }
        if let anchor, let now = map.marked(place) {
            figure.x += now.x - anchor.x
            figure.feet += now.feet - anchor.feet
            // On a page of his own he is as big as his place.
            if now.isFilled, anchor.isFilled, anchor.room > 0 { figure.height *= now.room / anchor.room }
        }
        return figure
    }
}

/// The way from one place to another.
struct MercRoute: Equatable, Sendable {
    enum Way: Sendable {
        /// Through open space.
        case fly
        /// Text or controls are in the way: out at one end, in at the other.
        case local
        /// He is there already.
        case stay
    }

    var way: Way
    /// Where he sets off, as he stood.
    var from: MercFigure
    /// 1 flying toward the viewer's right, -1 left.
    var side = 1.0
    /// How much of the way is sideways: he hardly turns on the way up.
    var bank = 1.0
    /// How far the curve's middle control point is off the straight line.
    private var bend = CGSize.zero
    var laurel: LaurelRoute?
    /// His size in the air, for the laurel.
    var height = 0.0
    private var move = MercMove.hover

    /// When he is in the air, in the full version's seconds.
    static func window(_ move: MercMove) -> (start: Double, end: Double) {
        if move == .laurelFlight { return (0, 1.1) }
        let trip = MercSpec.trip(move)
        return (trip.push, trip.land)
    }

    /// 0 to 1: a short push, his top speed early on, then a smooth stop.
    func progress(_ t: Double) -> Double {
        let window = Self.window(move)
        let x = MercChoreography.clamp((t - window.start) / max(window.end - window.start, 0.001))
        return 1 - pow(1 - pow(x, 1.35), 2.1)
    }

    /// His soles on the way to `goal`, which may move while he flies.
    func point(_ p: Double, to goal: MercFigure) -> (x: Double, feet: Double) {
        let w = 1 - p
        let cx = (from.x + goal.x) / 2 + Double(bend.width), cy = (from.feet + goal.feet) / 2 + Double(bend.height)
        return (w * w * from.x + 2 * w * p * cx + p * p * goal.x, w * w * from.feet + 2 * w * p * cy + p * p * goal.feet)
    }

    // MARK: Planning

    static func plan(_ play: MercPlay, _ scene: MercChoreography.Scene) -> MercRoute {
        let map = scene.map, state = scene.state
        let spot = scene.state.current.id == play.id ? state.place : play.to
        guard let stand = map.stand(spot) else { return MercRoute(way: .stay, from: MercFigure(x: 0, feet: 0, height: 1)) }
        let role = MercChoreography.role(play.move, state, map)
        let goal = MercFigure(x: stand.x, feet: stand.feet, height: stand.height(play.move == .laurelFlight ? .asking : role))
        if play.move == .laurelFlight { return planLaurel(play, goal: goal, stand: stand, scene) }

        let from = scene.take?.leaving(on: map) ?? origin(play, goal: goal, scene)
        guard let from else { return MercRoute(way: .stay, from: goal) }
        let dx = goal.x - from.x, dy = goal.feet - from.feet, distance = hypot(dx, dy)
        guard distance > 3 || play.move == .dash || play.move == .flyIn else { return MercRoute(way: .stay, from: from) }

        var route = MercRoute(way: .fly, from: from)
        route.move = play.move
        route.side = dx >= 0 ? 1 : -1
        route.bank = min(1, abs(dx) / max(distance, 1) * 1.4)
        for bend in bends(play.move, dx: dx, dy: dy, distance: distance, height: goal.height) {
            route.bend = bend
            if route.isClear(to: goal, on: map) { return route }
        }
        // A send always comes up out of the composer: straight up his own
        // side of the page when the middle of it is taken.
        if play.move == .dash {
            route.from = MercFigure(x: goal.x, feet: min(from.feet, goal.feet + 150), height: from.height, rig: from.rig)
            route.bend = .zero
            route.bank = 0
            if route.isClear(to: goal, on: map) { return route }
        }
        route.way = .local
        return route
    }

    /// Where he sets off from when nothing was drawn before.
    private static func origin(_ play: MercPlay, goal: MercFigure, _ scene: MercChoreography.Scene) -> MercFigure? {
        let map = scene.map
        if play.move == .flyIn {
            // From just off the left edge, a little above.
            return MercFigure(x: Double(map.bounds.minX) - goal.visible * 0.1, feet: goal.feet - goal.visible * 0.3,
                              height: goal.height * 0.86, rig: MercSpec.Pose.flying(1))
        }
        let role: MercRole = play.move == .dash ? .writing : MercChoreography.restingRole(at: play.from, map)
        return map.left(play.from).map {
            MercFigure(x: $0.x, feet: $0.feet, height: $0.height(role), rig: MercSpec.Pose.listening)
        }
    }

    /// Curves worth trying, best first, as offsets of the middle control
    /// point.
    private static func bends(_ move: MercMove, dx: Double, dy: Double, distance: Double, height: Double) -> [CGSize] {
        let over = CGSize(width: 0, height: -min(distance * 0.5, height * 0.9))
        switch move {
        // Along the composer, then up his own side of the page.
        case .dash: return [CGSize(width: dx / 2 * 0.9, height: -dy / 2 * 0.8), .zero]
        // In low and round, up onto his mark.
        case .flyIn: return [CGSize(width: 0, height: height * 0.16)]
        default: return [over, CGSize(width: 0, height: over.height / 2), .zero]
        }
    }

    /// Whether all of him, wings out, misses every marked area on the way.
    private func isClear(to goal: MercFigure, on map: MercStageMap) -> Bool {
        guard !map.keepClear.isEmpty else { return true }
        let areas = map.keepClear.map { $0.insetBy(dx: 2, dy: 2) }
        return (0...24).allSatisfy { i in
            let p = Double(i) / 24
            let at = point(p, to: goal)
            let visible = (from.height + (goal.height - from.height) * p) * Double(MercSpec.visibleShare)
            // Outstretched in the middle, standing at the ends.
            let reach = 1 + 0.12 * MercChoreography.bump(p)
            let body = MercFigure.body(x: at.x, feet: at.feet, visible: visible * reach)
            return !areas.contains { $0.intersects(body) }
        }
    }

    private static func planLaurel(_ play: MercPlay, goal: MercFigure, stand: MercStageMap.Stand,
                                   _ scene: MercChoreography.Scene) -> MercRoute {
        let map = scene.map
        var route = MercRoute(way: .stay, from: scene.take?.leaving(on: map) ?? goal)
        route.move = .laurelFlight
        guard let name = map.rects[.skill] else { return route }
        route.side = name.midX >= goal.x ? 1 : -1
        // As big as a milestone where there is sky for it, else as he is.
        for height in [stand.height(.milestone), goal.height] {
            let half = height * (Double(MercSpec.solesShare) - 0.5)
            let path = LaurelRoute(x: goal.x, y: goal.feet - half, height: height, map: map)
            let areas = (map.keepClear + [name]).map { $0.insetBy(dx: 2, dy: 2) }
            let isClear = (0...60).allSatisfy { i in
                let p = path.point(Double(i) / 60)
                let body = CGRect(x: p.x - height * 0.4, y: p.y - height * 0.48, width: height * 0.8, height: height * 0.96)
                return map.bounds.insetBy(dx: -height * 0.3, dy: -2).contains(body) && !areas.contains { $0.intersects(body) }
            }
            if isClear {
                route.way = .fly
                route.laurel = path
                route.height = height
                return route
            }
        }
        return route
    }
}

/// Draws each frame, and remembers what the next move has to start from: the
/// figure on screen, and where his places were. The panel, a card or the
/// retry row often goes in the same update that sends him away, and without
/// this he would set off from somewhere else.
final class MercPerformer {
    private var stands: [MercSpot: MercStageMap.Stand] = [:]
    private var take: MercTake?
    private var last: (figure: MercFigure, place: MercSpot, stand: MercStageMap.Stand?, at: TimeInterval)?
    /// What he settled into, for when that changes in the middle of a move.
    private var stance: MercChoreography.Stance?
    private var rest: MercFigure?
    /// The room left for him under the top of the window, when that is less
    /// than he needs.
    private var cap: (spot: MercSpot, room: Double)?
    /// Since when his place has stood still.
    private var still: (feet: Double, since: TimeInterval)?
    /// The student has moved the page, and he hasn't been fitted since.
    private var isHandled = false
    /// The page's lower end: where it goes, and from where since when.
    private var bottom: (goal: CGFloat, from: CGFloat, since: TimeInterval)?
    /// The ways taken by moves whose trail or leaves are still in the air.
    private var routes: [Int: MercRoute] = [:]
    private var wasPeeking = false
    /// `MercFrame.cut`
    private var cuts = 0
    private let helpers = CastStage()

    /// A figure drawn longer ago than this is no longer on the screen: he was
    /// scrolled away, or covered.
    private static let memory: TimeInterval = 0.4

    func frame(_ state: MercMotionState, cast: CastTurn = CastTurn(), map: MercStageMap, now: TimeInterval,
               reduceMotion: Bool, lowPower: Bool, byHand: Bool = true, isStill: Bool = false) -> MercFrame {
        if byHand { isHandled = true }
        // A stage without a scroll view grows with what is on it.
        let end = bottom(map.open.maxY, now, isStill: isStill || map.window == nil)
        var known = recall(state, map)
        known.end = end
        var scene = MercChoreography.Scene(state: state, map: known, now: now,
                                           reduceMotion: reduceMotion, lowPower: lowPower)
        let play = state.current, stance = MercChoreography.Stance(state)
        let isRefitted = fit(&scene, for: cast.member, byHand: byHand)
        let wasLocal = take.map { $0.isMoved || $0.route?.way == .local } ?? false
        if take?.id != play.id || (last != nil && last?.place != state.place) {
            let isNew = take?.id != play.id
            var next = MercTake(id: play.id, at: now)
            next.isRising = wasPeeking && last == nil
            // The dash and the greeting start off the page.
            if let last, now - last.at < Self.memory, now >= last.at, !isNew || (play.move != .dash && play.move != .flyIn) {
                next.last = last.figure
                next.place = last.place
                next.anchor = last.stand
                next.isLate = isNew && play.move.travels && now - play.startedAt > 0.1
                if !isNew || !play.move.travels || next.isLate, last.place != state.place || wasLocal,
                   let from = next.leaving(on: scene.map), let to = scene.map.stand(state.place) {
                    next.isMoved = hypot(from.x - to.x, from.feet - to.feet) > 12
                }
            }
            take = next
        } else if let rest, stance != self.stance || isRefitted {
            take?.under = (rest, now)
        }
        self.stance = stance
        scene.take = take
        // Once both ends are on the page.
        if play.move.travels, take?.route == nil, take?.isLate == false, scene.map.marked(state.place) != nil {
            take?.route = MercRoute.plan(play, scene)
            scene.take = take
        }
        if let route = take?.route { routes[play.id] = route }
        let afoot = Set(state.companions.values.map(\.id)).union([play.id])
        routes = routes.filter { afoot.contains($0.key) }
        scene.routes = routes
        var frame = MercChoreography.frame(scene)
        let stand = scene.map.marked(state.place)
        if let last, last.place == state.place, let was = last.stand, let stand, stand.isFilled, abs(stand.x - was.x) > 1 { cuts += 1 }
        frame.cut = cuts
        frame.bottom = end
        rest = MercChoreography.settled(scene)
        wasPeeking = MercChoreography.fadesOut(scene)
        last = frame.figure.map { ($0, state.place, stand, now) }
        // After him: he goes on underneath, so he is where he belongs when it
        // is his turn again.
        helpers.apply(cast, to: &frame, scene, isPaused: isStill)
        return frame
    }

    /// Near the top of the window he is as tall as the space over his soles.
    /// During a move that holds all the way, and so it does while the app
    /// itself scrolls, so the list can go up after a celebration without
    /// cutting his head off. A scroll by hand takes him along as he is, and
    /// then he waits until the list has stopped. True: he has to get to
    /// another size from here.
    private func fit(_ scene: inout MercChoreography.Scene, for member: CastMember, byHand: Bool) -> Bool {
        let state = scene.state, place = state.place
        guard let stand = scene.map.marked(place), !stand.isFilled else {
            (cap, still) = (nil, nil)
            return false
        }
        if still.map({ abs($0.feet - stand.feet) > 0.5 }) ?? true { still = (stand.feet, scene.now) }
        let before = cap?.spot == place ? cap?.room : nil
        let over = stand.feet - Double(scene.map.open.minY) - 1
        let needs = Double(MercSpec.visibleHeight(art: CGFloat(stand.height(MercChoreography.role(state.current.move, state, scene.map), of: member))))
        var room = before
        if over >= needs {
            room = nil
        } else if over >= Double(MercSpec.size(.history).range.lowerBound) {
            // Under Reduce Motion no later frame comes to settle it.
            let isAtRest = scene.reduceMotion || scene.now - (still?.since ?? scene.now) > 0.12
            if state.reaction != nil || isAtRest || !isHandled || last == nil { room = over }
        }
        let wasHandled = isHandled
        if !byHand, room == nil || room == over { isHandled = false }
        cap = room.map { (place, $0) }
        if let room { scene.map.caps[place] = room }
        func height(_ room: Double?) -> Double { min(needs, room ?? needs) }
        return state.reaction == nil && wasHandled && abs(height(room) - height(before)) > 0.5
    }

    /// The list is laid out for the keyboard at once, and the screen follows
    /// over a quarter of a second. Cut at the new end straight away, he was
    /// gone while his card still stood there.
    private func bottom(_ goal: CGFloat, _ now: TimeInterval, isStill: Bool) -> CGFloat {
        func shown(_ b: (goal: CGFloat, from: CGFloat, since: TimeInterval)) -> CGFloat {
            b.goal + (b.from - b.goal) * (1 - MercChoreography.ease((now - b.since) / 0.25))
        }
        guard let was = bottom, !isStill else {
            bottom = (goal, goal, now)
            return goal
        }
        // Only on the way up. A page that grows has whatever was in front of
        // it still there, and eased, his edge would lag behind a window drawn
        // out by hand.
        let at = shown(was)
        if goal >= at { bottom = (goal, goal, now) } else if goal < was.goal - 8 { bottom = (goal, at, now) } else { bottom?.goal = goal }
        return shown(bottom ?? was)
    }

    /// `map` with `gone` filled in. Only the places the state still refers
    /// to, so an old one can't come back.
    private func recall(_ state: MercMotionState, _ map: MercStageMap) -> MercStageMap {
        var known: [MercSpot: MercStageMap.Stand] = [:]
        for spot in Set([state.place, state.current.from, take?.place ?? state.place]) {
            known[spot] = map.marked(spot) ?? stands[spot]
        }
        stands = known
        var map = map
        map.gone = known.filter { map.marked($0.key) == nil }
        return map
    }
}

/// Laurel flight's way, for his middle: up from his place, over the name, a
/// smooth bank round its far side, and home above the way he came.
struct LaurelRoute: Equatable, Sendable {
    /// Evenly spaced along the way.
    private let points: [CGPoint]
    private static let steps = 120

    /// `x` and `y`: where he starts and ends.
    init(x: Double, y: Double, height: Double, map: MercStageMap) {
        let b = map.bounds, h = CGFloat(height), home = CGPoint(x: x, y: y)
        let name = map.rects[.skill] ?? CGRect(x: b.midX, y: b.midY, width: 0, height: 0)
        let side: CGFloat = name.midX >= home.x ? 1 : -1
        // Just clear of the name, and the lane back above that.
        let low = min(name.minY - h * 0.52, home.y - h * 0.3)
        let r = min(h * 0.45, max((low - h * 0.5 - b.minY) / 2, h * 0.12))
        let far = side > 0 ? min(name.midX + r, b.maxX - h * 0.42 - r) : max(name.midX - r, b.minX + h * 0.42 + r)
        let over = CGPoint(x: far, y: low), turn = CGPoint(x: far + side * r, y: low - r), top = CGPoint(x: far, y: low - 2 * r)
        let reach = abs(far - home.x) * 0.55, k = r * 0.55
        func v(_ p: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: p.x + dx * side, y: p.y + dy) }
        let legs = [
            (home, v(home, 0, (low - home.y) * 0.8), v(over, -reach, 0), over),
            (over, v(over, k, 0), v(turn, 0, k), turn),
            (turn, v(turn, 0, -k), v(top, k, 0), top),
            (top, v(top, -reach, 0), v(home, 0, (top.y - home.y) * 0.6), home),
        ]
        var raw: [CGPoint] = [home], lengths: [CGFloat] = [0]
        for (p0, p1, p2, p3) in legs {
            for i in 1...40 {
                let t = CGFloat(i) / 40, w = 1 - t
                let a = w * w * w, b = 3 * w * w * t, c = 3 * w * t * t, d = t * t * t
                let p = CGPoint(x: a * p0.x + b * p1.x + c * p2.x + d * p3.x, y: a * p0.y + b * p1.y + c * p2.y + d * p3.y)
                lengths.append(lengths.last! + hypot(p.x - raw.last!.x, p.y - raw.last!.y))
                raw.append(p)
            }
        }
        var i = 0
        points = (0...Self.steps).map { step in
            let at = lengths.last! * CGFloat(step) / CGFloat(Self.steps)
            while i < raw.count - 2, lengths[i + 1] < at { i += 1 }
            let part = min(max((at - lengths[i]) / max(lengths[i + 1] - lengths[i], 0.001), 0), 1)
            return CGPoint(x: raw[i].x + (raw[i + 1].x - raw[i].x) * part, y: raw[i].y + (raw[i + 1].y - raw[i].y) * part)
        }
    }

    func point(_ u: Double) -> (x: Double, y: Double) {
        let at = MercChoreography.clamp(u) * Double(Self.steps), i = min(Int(at), Self.steps - 1), part = at - Double(i)
        let a = points[i], b = points[i + 1]
        return (Double(a.x) + Double(b.x - a.x) * part, Double(a.y) + Double(b.y - a.y) * part)
    }

    /// Which way he is heading: 1 all right, -1 all left.
    func heading(_ u: Double) -> Double {
        let a = point(u - 0.04), b = point(u + 0.04), dx = b.x - a.x, dy = b.y - a.y
        return dx / max(hypot(dx, dy), 0.001)
    }
}
