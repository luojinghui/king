import SwiftUI
import AppKit

// MARK: - Model

/// The sidebar-header mascot (spec 15): a small blob that wanders between 「King」 and the search button,
/// plays with the letters, and mirrors AI / idle state. Everything is a pure function of time, stepped from a
/// `TimelineView`, so this is a plain (non-observable) class: mutating it never invalidates SwiftUI.
@MainActor
final class MascotModel {
    enum Mode { case idle, busy, done, sleep }
    enum Action { case rest, walk, play }
    enum Play: CaseIterable { case bump, push, flip }
    enum Pose { case none, windup, lunge, tumble }
    enum Face { case normal, happy, focus, sleep, strain }
    enum ParticleKind { case heart, star, z, sweat, dust }

    struct Particle { var kind: ParticleKind; var born: Double; var dx: Double }
    struct Spring {
        var value = 0.0, velocity = 0.0, target = 0.0
        var isAtRest: Bool { abs(value) + abs(velocity) < 0.01 && target == 0 }
    }
    struct Letter {
        var x = Spring(), y = Spring(), r = Spring()
        /// Ballistic flight (顶飞): vertical motion under gravity, one full turn, then a couple of small bounces.
        var airborne = false
        var launched = 0.0
        var isAtRest: Bool { !airborne && x.isAtRest && y.isAtRest && r.isAtRest }
    }
    static let gravity = 700.0
    static let flipLaunch = 135.0

    /// Geometry, in points.
    static let size = CGSize(width: 26, height: 28)
    static let idleSleepAfter: Double = 300

    // Inputs from the view.
    var yardStart: CGFloat = 0
    var yardWidth: CGFloat = 0 { didSet { if x > maxX { x = maxX; target = min(target, maxX) } } }
    var headerFrame: CGRect = .zero
    var mouse: CGPoint?
    var reduceMotion = false

    // State.
    private(set) var mode: Mode = .idle
    private(set) var action: Action = .rest
    private(set) var x: Double = 0
    private(set) var facing: Double = 1
    private(set) var letters = Array(repeating: Letter(), count: 4)
    private(set) var particles: [Particle] = []
    private(set) var face: Face = .normal
    private(set) var pushing = false

    private var target: Double = 0
    private var speed: Double = 22
    private var until: Double = 0
    private var look: Double = 0
    private var hopStart: Double = -10
    private var pose: Pose = .none
    private var posePrev = Transform.identity
    private var poseChanged: Double = -10
    private var pushStart: Double = 0
    private var cooldown: Double = 0
    private var onArrive: (() -> Void)?
    private var schedule: [(at: Double, run: () -> Void)] = []
    private var zTimer: Double = 0
    private var lastStep: Double?
    private var lastIdleCheck: Double = 0
    private(set) var now: Double = 0

    private var maxX: Double { max(0, Double(yardWidth - Self.size.width)) }

    // MARK: Inputs

    func setAIBusy(_ busy: Bool, finishedOK: Bool) {
        if busy {
            enter(.busy)
        } else if mode == .busy {
            enter(finishedOK ? .done : .idle)
        }
    }

    /// Hovering 「King」: run over and play with it.
    func kingHovered() {
        guard now > cooldown else { return }
        play(nil)
    }

    /// Clicking the mascot: hop and a heart.
    func poke() {
        guard !reduceMotion else { return }
        if mode == .sleep { wake(); return }
        hop()
        spawn(.heart)
    }

    // MARK: Step

    /// Advances to `t` (seconds). Idempotent for repeated calls with the same time.
    func step(to t: Double) {
        guard let last = lastStep else { lastStep = t; now = t; until = t + 1.2; return }
        let dt = min(0.05, t - last)
        guard dt > 0 else { return }
        lastStep = t
        now = t
        if reduceMotion { settleForReduceMotion(); return }

        runSchedule()
        checkIdle()

        switch action {
        case .walk:
            let d = target - x, s = speed * dt
            if abs(d) <= s {
                x = target
                action = .rest
                until = now + (mode == .idle ? .random(in: 1.8...4.5) : .infinity)
                if let f = onArrive { onArrive = nil; f() }
            } else {
                x += (d > 0 ? 1 : -1) * s
            }
        case .rest where mode == .idle && now > until:
            let r = Double.random(in: 0..<1)
            if r < 0.15 && now > cooldown {
                play(nil)
            } else if r < 0.6 {
                var t = Double.random(in: 0...max(0.001, maxX))
                if abs(t - x) < 20 { t = x > maxX / 2 ? .random(in: 0...max(0.001, x - 20)) : .random(in: min(maxX, x + 20)...max(maxX, x + 20)) }
                walk(to: t, speed: 22)
            } else if r < 0.75 {
                hop(); until = now + .random(in: 1.5...3)
            } else {
                look = -1
                at(0.7) { $0.look = 1 }
                at(1.4) { $0.look = 0 }
                until = now + 2.2
            }
        default: break
        }

        if pushing { updatePush() }
        if mode == .sleep {
            zTimer -= dt
            if zTimer <= 0 { spawn(.z); zTimer = 1.4 }
        }
        stepLetters(dt)
        particles.removeAll { now - $0.born > Self.life($0.kind) }
    }

    // MARK: Modes

    private func enter(_ m: Mode) {
        stopPlay()
        mode = m
        face = .normal
        switch m {
        case .idle:
            action = .rest; until = now + 0.8
        case .busy:
            walk(to: 0, speed: 60)
        case .sleep:
            action = .rest; until = .infinity; zTimer = 0; face = .sleep
        case .done:
            action = .rest; until = .infinity
            hop()
            at(0.65) { $0.hop(); $0.spawn(.star) }
            at(2.2) { if $0.mode == .done { $0.enter(.idle) } }
        }
    }

    private func wake() {
        enter(.idle)
        hop()
    }

    private func checkIdle() {
        let interval: Double = mode == .sleep ? 1 : 30
        guard now - lastIdleCheck >= interval else { return }
        lastIdleCheck = now
        let anyInput = CGEventType(rawValue: ~0) ?? .null
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        if mode == .sleep, idle < 2 { wake() }
        else if mode == .idle, action != .play, idle >= Self.idleSleepAfter { enter(.sleep) }
    }

    // MARK: Actions

    private func walk(to t: Double, speed v: Double, allowOutside: Bool = false) {
        target = allowOutside ? t : min(max(0, t), maxX)
        speed = v
        action = .walk
        if abs(target - x) > 0.5 { facing = target > x ? 1 : -1 }
    }

    func hop() {
        guard !reduceMotion else { return }
        hopStart = now
    }

    private func setPose(_ p: Pose) {
        posePrev = poseTransform
        pose = p
        poseChanged = now
    }

    private func at(_ delay: Double, _ run: @escaping (MascotModel) -> Void) {
        schedule.append((now + delay, { [weak self] in if let self { run(self) } }))
    }

    private func runSchedule() {
        guard !schedule.isEmpty else { return }
        let due = schedule.filter { $0.at <= now }
        schedule.removeAll { $0.at <= now }
        due.forEach { $0.run() }
    }

    private func spawn(_ kind: ParticleKind) {
        guard !reduceMotion else { return }
        particles.append(Particle(kind: kind, born: now, dx: facing * .random(in: 2...6)))
    }

    // MARK: 找 King 玩 (spec 15 §3.1)

    private func play(_ kind: Play?) {
        guard mode == .idle, !reduceMotion, action != .play, yardWidth >= Self.size.width else { return }
        let kind = kind ?? Play.allCases.randomElement()!
        cooldown = now + 4
        onArrive = { [weak self] in self?.perform(kind) }
        walk(to: kind == .push ? -1 : 0, speed: 48, allowOutside: true)
        facing = -1
        if action == .rest, let f = onArrive { onArrive = nil; f() }
    }

    private func perform(_ kind: Play) {
        action = .play
        facing = -1
        switch kind {
        case .bump:
            setPose(.windup)
            at(0.2) { $0.setPose(.lunge) }
            at(0.27) { m in
                m.spawn(.dust)
                let hits: [(Int, Double, Double)] = [(3, -75, -460), (2, -48, -280), (1, -30, -180), (0, -18, -110)]
                for (k, h) in hits.enumerated() {
                    m.at(Double(k) * 0.055) { m in
                        m.letters[h.0].x.velocity += h.1
                        m.letters[h.0].r.velocity += h.2
                        m.letters[h.0].y.velocity -= k == 0 ? 40 : 15
                    }
                }
            }
            at(0.36) { $0.setPose(.none) }
            at(0.7) { $0.cheer() }
        case .push:
            pushing = true; pushStart = now; face = .strain
            at(1.55) { m in
                m.pushing = false
                m.face = .normal
                m.setPose(.tumble)
                for i in m.letters.indices {
                    m.letters[i].x.target = 0; m.letters[i].r.target = 0; m.letters[i].x.velocity += 12
                }
                m.x = 0
                m.spawn(.sweat)
            }
            at(1.86) { $0.setPose(.none) }
            at(2.1) { $0.cheer() }
        case .flip:
            hop()
            at(0.25) { m in
                m.letters[3] = Letter(y: Spring(velocity: -Self.flipLaunch), airborne: true, launched: m.now)
                m.letters[3].x.velocity -= 10
                m.spawn(.dust)
                for (k, i) in [2, 1, 0].enumerated() {
                    m.at(0.06 + Double(k) * 0.05) { m in
                        m.letters[i].y.velocity -= 40 - Double(k) * 10
                        m.letters[i].r.velocity += k % 2 == 1 ? -40 : 50
                    }
                }
            }
            at(0.9) { $0.cheer() }
        }
    }

    private func updatePush() {
        let p = min(1, (now - pushStart) / 1.3), e = p * p * (3 - 2 * p)
        let targets: [(Int, Double, Double)] = [(3, -3.6, -7), (2, -2.5, -4), (1, -1.5, -2.5), (0, -0.7, -1)]
        for (i, tx, tr) in targets { letters[i].x.target = tx * e; letters[i].r.target = tr * e }
        x = -1 - 2.5 * e
    }

    private func cheer() {
        face = .happy
        hop()
        at(1.1) { m in
            if m.face == .happy { m.face = .normal }
            m.action = .rest
            m.until = m.now + .random(in: 1.5...3)
        }
    }

    private func stopPlay() {
        schedule.removeAll()
        onArrive = nil
        pushing = false
        if pose != .none { setPose(.none) }
        for i in letters.indices { letters[i].x.target = 0; letters[i].y.target = 0; letters[i].r.target = 0 }
        if action == .play { action = .rest }
        if x < 0 { x = 0 }
    }

    private func settleForReduceMotion() {
        stopPlay()
        x = 0; action = .rest; particles.removeAll(); hopStart = -10
        letters = Array(repeating: Letter(), count: 4)
        if mode == .done { mode = .idle }
        face = .normal
    }

    // MARK: Letter springs

    var lettersAtRest: Bool { letters.allSatisfy(\.isAtRest) }

    private func stepLetters(_ dt: Double) {
        guard !lettersAtRest else { return }
        let k = 320.0, c = 12.0, h = dt / 3
        func s(_ v: inout Spring) {
            v.velocity += (k * (v.target - v.value) - c * v.velocity) * h
            v.value += v.velocity * h
        }
        for _ in 0..<3 {
            for i in letters.indices {
                s(&letters[i].x)
                if letters[i].airborne { fly(&letters[i], h) } else { s(&letters[i].y); s(&letters[i].r) }
            }
        }
        for i in letters.indices where letters[i].isAtRest { letters[i] = Letter() }
    }

    private func fly(_ l: inout Letter, _ h: Double) {
        l.y.velocity += Self.gravity * h
        l.y.value += l.y.velocity * h
        let flight = 2 * Self.flipLaunch / Self.gravity
        l.r.value = min(1, (now - l.launched) / flight) * 360
        guard l.y.value >= 0, l.y.velocity > 0 else { return }
        l.y.value = 0
        l.r.value = 0
        l.y.velocity = -l.y.velocity * 0.32
        if abs(l.y.velocity) < 30 {
            l.airborne = false
            l.y.velocity = 0
            l.r.velocity = 90
        } else {
            l.launched = now - 1e3   // later bounces don't spin
        }
    }

    // MARK: Frame output

    struct Transform {
        var dx = 0.0, dy = 0.0, sx = 1.0, sy = 1.0, rot = 0.0
        static let identity = Transform()
        func mix(_ o: Transform, _ t: Double) -> Transform {
            Transform(dx: dx + (o.dx - dx) * t, dy: dy + (o.dy - dy) * t, sx: sx + (o.sx - sx) * t,
                      sy: sy + (o.sy - sy) * t, rot: rot + (o.rot - rot) * t)
        }
    }

    private static func target(of p: Pose) -> Transform {
        switch p {
        case .none: .identity
        case .windup: Transform(dx: 2.5, sx: 1.12, sy: 0.86)
        case .lunge: Transform(dx: -4, sx: 0.92, sy: 1.08)
        case .tumble: Transform(dx: 3, sx: 1.06, sy: 0.92, rot: 12)
        }
    }

    private var poseTransform: Transform {
        let dur = pose == .lunge ? 0.08 : pose == .tumble ? 0.12 : 0.16
        let p = min(1, (now - poseChanged) / dur)
        let e = 1 - pow(1 - p, 3)
        return posePrev.mix(Self.target(of: pose), e)
    }

    /// Hop height (0…11) and squash, 0.62 s.
    private var hopTransform: Transform {
        let p = (now - hopStart) / 0.62
        guard p >= 0, p < 1 else { return .identity }
        let keys: [(Double, Transform)] = [
            (0, .identity), (0.18, Transform(sx: 1.16, sy: 0.8)), (0.48, Transform(dy: -11, sx: 0.9, sy: 1.1)),
            (0.78, Transform(sx: 1.12, sy: 0.88)), (0.9, Transform(dy: -1, sx: 0.97, sy: 1.03)), (1, .identity)
        ]
        for i in 1..<keys.count where p <= keys[i].0 {
            let (a, ta) = keys[i - 1], (b, tb) = keys[i]
            let t = (p - a) / (b - a)
            return ta.mix(tb, t * t * (3 - 2 * t))
        }
        return .identity
    }

    /// The outer "jump" layer: hop + play pose.
    var jumpTransform: Transform {
        let h = hopTransform, p = poseTransform
        return Transform(dx: h.dx + p.dx, dy: h.dy + p.dy, sx: h.sx * p.sx, sy: h.sy * p.sy, rot: h.rot + p.rot)
    }

    /// 0 on the ground, 1 at the top of a hop.
    var hopLift: Double { min(1, max(0, -hopTransform.dy / 11)) }

    private static func wave(_ t: Double, _ period: Double, offset: Double = 0) -> Double {
        (1 - cos(2 * .pi * (t / period + offset))) / 2
    }

    /// The inner "squash" layer: breathing, walking bob, busy wiggle, sleep, push lean.
    var squashTransform: Transform {
        if reduceMotion { return .identity }
        if pushing { return Transform(dy: 0.5, rot: -12) }
        switch mode {
        case .busy where action != .walk:
            let p = now / 0.44
            return Transform(dy: -1.5 * abs(sin(2 * .pi * p)), rot: -5 * cos(2 * .pi * p))
        case .sleep:
            let s = Self.wave(now, 4.6)
            return Transform(sx: 1.08 + 0.03 * s, sy: 0.86 - 0.03 * s)
        default:
            if action == .walk {
                let s = Self.wave(now, 0.34)
                return Transform(dy: -1.5 * s, sx: 1 - 0.02 * s, sy: 1 + 0.02 * s)
            }
            let s = Self.wave(now, 3.2)
            return Transform(sx: 1 + 0.045 * s, sy: 1 - 0.045 * s)
        }
    }

    func footLift(left: Bool) -> Double {
        if reduceMotion { return 0 }
        let period = pushing ? 0.2 : action == .walk ? 0.34 : 0
        guard period > 0 else { return 0 }
        return 1.8 * Self.wave(now, period, offset: left ? 0 : 0.5)
    }

    var sproutAngle: Double {
        if reduceMotion { return 0 }
        if mode == .sleep { return 55 }
        let period = pushing ? 0.2 : action == .walk ? 0.34 : 2.6
        return 10 * sin(2 * .pi * now / period)
    }

    var showSpark: Bool { mode == .busy && action != .walk }
    var sparkAngle: Double { reduceMotion ? 0 : (now / 1.1).truncatingRemainder(dividingBy: 1) * 360 }

    var eyeOpen: Double {
        guard !reduceMotion, face == .normal else { return 1 }
        let p = (now / 5.2).truncatingRemainder(dividingBy: 1)
        guard p > 0.93 else { return 1 }
        return p < 0.955 ? 1 - 0.88 * (p - 0.93) / 0.025 : 0.12 + 0.88 * (p - 0.955) / 0.045
    }

    var displayFace: Face {
        if mode == .busy && action != .walk { return .focus }
        return face
    }

    /// Pupil offset: toward the mouse while resting, the walking direction while moving.
    var eyeOffset: CGSize {
        if reduceMotion || mode == .sleep || mode == .busy { return .zero }
        if action == .walk || action == .play { return CGSize(width: facing * 1.4, height: 0) }
        if let m = mouse, headerFrame != .zero {
            let cx = headerFrame.minX + yardStart + CGFloat(x) + Self.size.width / 2
            let cy = headerFrame.maxY - 4 - 13
            let dx = Double(m.x - cx), dy = Double(m.y - cy), d = max(1, hypot(dx, dy))
            let k = min(1, d / 40)
            return CGSize(width: dx / d * 1.6 * k, height: dy / d * 1.1 * k)
        }
        return CGSize(width: look * 1.5, height: 0)
    }

    static func life(_ k: ParticleKind) -> Double {
        switch k { case .z: 2.2; case .dust: 0.5; default: 1.1 }
    }
}

// MARK: - Header

/// Sidebar header (spec 01 §3 + spec 15): 「King」 split into springy letters, the search button on the right,
/// and the mascot wandering in the yard between them.
struct BrandHeader: View {
    let model: MascotModel
    let enabled: Bool
    let search: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.colorScheme) private var scheme
    @Environment(\.kingColors) private var colors
    @State private var headerWidth: CGFloat = 0
    @State private var wordWidth: CGFloat = 0
    @State private var searchWidth: CGFloat = 0
    private var ai: AIAssistant { AIAssistant.shared }

    private static let leading: CGFloat = 8, trailing: CGFloat = 2

    var body: some View {
        let paused = !enabled || reduceMotion || !appearsActive
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { ctx in
            let _ = step(ctx.date)
            HStack(spacing: 4) {
                word
                Spacer(minLength: 8)
                ToolbarButton(symbol: "magnifyingglass", help: "搜索 ⌘K", action: search)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { searchWidth = $0; layout() }
            }
            .padding(.leading, Self.leading)
            .padding(.trailing, Self.trailing)
            .frame(height: 34)
            .overlay(alignment: .bottomLeading) {
                if enabled, model.yardWidth >= MascotModel.size.width {
                    MascotFigure(model: model, time: model.now, dark: scheme == .dark, accent: colors.accent)
                        .offset(x: model.yardStart + CGFloat(model.x), y: -4)
                        .accessibilityHidden(true)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerWidth = $0; layout() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BrandHeader.space)) } action: { model.headerFrame = $0 }
        .onAppear { sync() }
        .onChange(of: ai.isBusy) { sync() }
    }

    /// Coordinate space the sidebar reports mouse positions in.
    static let space = "kingSidebar"

    private var word: some View {
        HStack(spacing: 0) {
            ForEach(Array("King".enumerated()), id: \.offset) { i, ch in
                let l = model.letters[i]
                Text(String(ch))
                    .font(.ui(size: 20, weight: .semibold))
                    .kerning(-0.2)
                    .rotationEffect(.degrees(l.r.value), anchor: l.airborne ? .center : UnitPoint(x: 0.5, y: 0.88))
                    .offset(x: l.x.value, y: l.y.value)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("King")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { wordWidth = $0; layout() }
        .onHover { if $0, enabled { model.kingHovered() } }
    }

    /// Yard: 6 pt right of 「King」 to 4 pt left of the search button (spec 15 §1).
    private func layout() {
        let start = Self.leading + wordWidth + 6
        let end = headerWidth - Self.trailing - searchWidth - 4
        model.yardStart = start
        model.yardWidth = max(0, end - start)
    }

    private func step(_ date: Date) {
        model.reduceMotion = reduceMotion
        model.step(to: date.timeIntervalSinceReferenceDate)
    }

    private func sync() {
        model.reduceMotion = reduceMotion
        model.setAIBusy(ai.isBusy, finishedOK: !ai.lastFinishFailed)
    }
}

// MARK: - Drawing

private struct MascotPalette {
    let hi, blob, lo, foot, cheek, ink, leaf, leafLo, shadow: Color
    static func make(dark: Bool) -> MascotPalette {
        MascotPalette(hi: .hex(dark ? 0xffe9a0 : 0xfff1b8), blob: .hex(dark ? 0xffcf5a : 0xffd66b),
                      lo: .hex(dark ? 0xe8ab32 : 0xf5bd3f), foot: .hex(dark ? 0xd6982a : 0xeaa92f),
                      cheek: .hex(0xff94a6), ink: .hex(0x3a2c1c), leaf: .hex(0x5cc98a), leafLo: .hex(0x3fa86c),
                      shadow: dark ? Color.black.opacity(0.45) : Color(red: 60 / 255, green: 40 / 255, blue: 10 / 255).opacity(0.16))
    }
}

private extension Color {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

private extension View {
    func mascotTransform(_ t: MascotModel.Transform) -> some View {
        self.scaleEffect(x: t.sx, y: t.sy, anchor: .bottom)
            .rotationEffect(.degrees(t.rot), anchor: .bottom)
            .offset(x: t.dx, y: t.dy)
    }
}

/// 26 × 28 pt; body 24 × 20 (spec 15 §2). Drawn with shapes so it stays crisp at any scale.
private struct MascotFigure: View {
    let model: MascotModel
    /// Changes every frame so SwiftUI re-renders (the model itself is a stable reference).
    let time: Double
    let dark: Bool
    let accent: Color

    var body: some View {
        let p = MascotPalette.make(dark: dark)
        let w = MascotModel.size.width, h = MascotModel.size.height
        ZStack(alignment: .topLeading) {
            // Ground shadow shrinks while airborne.
            Ellipse().fill(p.shadow)
                .frame(width: 18, height: 3)
                .scaleEffect(x: 1 - 0.45 * model.hopLift, y: 1)
                .opacity(1 - 0.6 * model.hopLift)
                .offset(x: 4, y: h - 2)

            ZStack(alignment: .topLeading) {
                foot(p, left: true).offset(x: 5, y: h - 4 - model.footLift(left: true))
                foot(p, left: false).offset(x: w - 12, y: h - 4 - model.footLift(left: false))
                sprout(p)
                torso(p)
                    .frame(width: 24, height: 20)
                    .offset(x: 1, y: h - 22)
                spark
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .mascotTransform(model.squashTransform)
            .mascotTransform(model.jumpTransform)

            particles(p)
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { model.poke() }
    }

    private func foot(_ p: MascotPalette, left: Bool) -> some View {
        Ellipse().fill(p.foot).frame(width: 7, height: 4)
    }

    private func sprout(_ p: MascotPalette) -> some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 1).fill(p.leafLo).frame(width: 2, height: 5).offset(y: 3)
            Leaf().fill(p.leaf).frame(width: 6, height: 4).rotationEffect(.degrees(-12)).offset(x: -3.5)
            Leaf().fill(p.leaf.mix(with: .white, by: 0.15)).frame(width: 6, height: 4)
                .scaleEffect(x: -1).rotationEffect(.degrees(12)).offset(x: 3.5)
        }
        .frame(width: 14, height: 8)
        .rotationEffect(.degrees(model.sproutAngle), anchor: .bottom)
        .opacity(model.showSpark ? 0 : 1)
        .offset(x: 6, y: -1)
    }

    @ViewBuilder private var spark: some View {
        if model.showSpark {
            SparkShape().fill(accent)
                .frame(width: 10, height: 10)
                .rotationEffect(.degrees(model.sparkAngle))
                .offset(x: 8, y: -5)
        }
    }

    private func torso(_ p: MascotPalette) -> some View {
        let shape = BlobShape()
        return shape
            .fill(RadialGradient(stops: [.init(color: p.hi, location: 0), .init(color: p.hi, location: 0.18),
                                         .init(color: p.blob, location: 0.46), .init(color: p.lo, location: 1)],
                                 center: UnitPoint(x: 0.34, y: 0.26), startRadius: 0, endRadius: 22))
            .overlay(shape.fill(LinearGradient(stops: [.init(color: .clear, location: 0.88),
                                                       .init(color: Color(red: 0.7, green: 0.43, blue: 0.04).opacity(0.18), location: 1)],
                                               startPoint: .top, endPoint: .bottom)))
            .overlay(alignment: .topLeading) { features(p).offset(model.eyeOffset) }
    }

    private func features(_ p: MascotPalette) -> some View {
        let face = model.displayFace
        return ZStack(alignment: .topLeading) {
            eye(p, face, left: true)
            eye(p, face, left: false)
            Ellipse().fill(p.cheek).frame(width: 4.5, height: 2.6)
                .opacity(face == .sleep ? 0.45 : face == .strain ? 1 : 0.75).offset(x: 2.5, y: 11.5)
            Ellipse().fill(p.cheek).frame(width: 4.5, height: 2.6)
                .opacity(face == .sleep ? 0.45 : face == .strain ? 1 : 0.75).offset(x: 17, y: 11.5)
            mouth(p, face)
        }
        .frame(width: 24, height: 20, alignment: .topLeading)
    }

    @ViewBuilder private func eye(_ p: MascotPalette, _ face: MascotModel.Face, left: Bool) -> some View {
        switch face {
        case .normal:
            RoundedRectangle(cornerRadius: 1.5).fill(p.ink)
                .frame(width: 3, height: 4.5)
                .overlay(alignment: .topLeading) {
                    Circle().fill(.white.opacity(0.9)).frame(width: 1.1, height: 1.1).offset(x: 0.6, y: 0.7)
                }
                .scaleEffect(x: 1, y: model.eyeOpen)
                .offset(x: left ? 6 : 15, y: 7)
        case .happy:
            HappyEye().stroke(p.ink, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .frame(width: 4, height: 2.4)
                .offset(x: left ? 5.5 : 14.5, y: 8)
        case .focus:
            RoundedRectangle(cornerRadius: 1).fill(p.ink).frame(width: 3, height: 2).offset(x: left ? 6 : 15, y: 8.5)
        case .sleep:
            RoundedRectangle(cornerRadius: 1).fill(p.ink).frame(width: 3.5, height: 1.3).offset(x: left ? 5.75 : 14.75, y: 10)
        case .strain:
            RoundedRectangle(cornerRadius: 0.7).fill(p.ink).frame(width: 3.6, height: 1.4)
                .rotationEffect(.degrees(left ? 14 : -14))
                .offset(x: left ? 5.7 : 14.7, y: 8.5)
        }
    }

    @ViewBuilder private func mouth(_ p: MascotPalette, _ face: MascotModel.Face) -> some View {
        switch face {
        case .normal:
            Smile().stroke(p.ink, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                .frame(width: 4, height: 2.2).offset(x: 10, y: 11)
        case .happy:
            Smile(closed: true).fill(Color.hex(0xe8677f))
                .overlay(Smile(closed: true).stroke(p.ink, lineWidth: 1))
                .frame(width: 5, height: 3).offset(x: 9.5, y: 11)
        case .focus:
            Smile().stroke(p.ink, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                .frame(width: 3, height: 1.2).offset(x: 10.5, y: 11.5)
        case .sleep:
            Circle().stroke(p.ink, lineWidth: 1).frame(width: 2.4, height: 2.4).offset(x: 10.8, y: 12.5)
        case .strain:
            Capsule().fill(p.ink).frame(width: 4, height: 1.2).offset(x: 10, y: 12)
        }
    }

    private func particles(_ p: MascotPalette) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.particles.enumerated()), id: \.offset) { _, part in
                particle(part, p)
            }
        }
        .frame(width: MascotModel.size.width, height: MascotModel.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    @ViewBuilder private func particle(_ part: MascotModel.Particle, _ p: MascotPalette) -> some View {
        let t = min(1, (model.now - part.born) / MascotModel.life(part.kind))
        let base = CGPoint(x: 9, y: 0)
        switch part.kind {
        case .z:
            Text("z").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
                .scaleEffect(0.6 + 0.55 * t)
                .opacity(t < 0.25 ? t / 0.25 : 1 - (t - 0.25) / 0.75)
                .offset(x: base.x + 6 + 8 * t, y: base.y - 14 * t)
        case .dust:
            Circle().fill(Color.secondary).frame(width: 2.5, height: 2.5)
                .scaleEffect(0.6 + 0.6 * t).opacity(0.8 * (1 - t))
                .offset(x: -2 - 7 * t, y: 24 - 4 * t)
        default:
            let rise = t < 0.2 ? -6 * (t / 0.2) + 2 * (1 - t / 0.2) : -4 - 12 * (t - 0.2) / 0.8
            let scale = t < 0.2 ? 0.5 + 0.6 * (t / 0.2) : 1.1 - 0.2 * (t - 0.2) / 0.8
            let alpha = t < 0.2 ? t / 0.2 : 1 - (t - 0.2) / 0.8
            Group {
                switch part.kind {
                case .heart: Image(systemName: "heart.fill").font(.system(size: 8)).foregroundStyle(Color.hex(0xff6f91))
                case .star: SparkShape().fill(accent).frame(width: 9, height: 9)
                default: Image(systemName: "drop.fill").font(.system(size: 6.5)).foregroundStyle(Color.hex(0x5aa9ff))
                }
            }
            .scaleEffect(scale).opacity(alpha)
            .offset(x: base.x + part.dx * t, y: base.y + rise)
        }
    }
}

// MARK: - Shapes

/// Rounded blob: wider round top, flatter bottom (CSS 54%/66% top, 44%/34% bottom radii, normalised).
private struct BlobShape: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let trx = w * 0.5, try_ = h * 0.611, brx = w * 0.407, bry = h * 0.315
        let k = 0.5523
        var p = Path()
        p.move(to: CGPoint(x: r.minX + trx, y: r.minY))
        // top-right
        p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + try_),
                   control1: CGPoint(x: r.minX + trx + trx * k, y: r.minY),
                   control2: CGPoint(x: r.maxX, y: r.minY + try_ - try_ * k))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - bry))
        // bottom-right
        p.addCurve(to: CGPoint(x: r.maxX - brx, y: r.maxY),
                   control1: CGPoint(x: r.maxX, y: r.maxY - bry + bry * k),
                   control2: CGPoint(x: r.maxX - brx + brx * k, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + brx, y: r.maxY))
        // bottom-left
        p.addCurve(to: CGPoint(x: r.minX, y: r.maxY - bry),
                   control1: CGPoint(x: r.minX + brx - brx * k, y: r.maxY),
                   control2: CGPoint(x: r.minX, y: r.maxY - bry + bry * k))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + try_))
        // top-left
        p.addCurve(to: CGPoint(x: r.minX + trx, y: r.minY),
                   control1: CGPoint(x: r.minX, y: r.minY + try_ - try_ * k),
                   control2: CGPoint(x: r.minX + trx - trx * k, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// One leaf: two opposite rounded corners (CSS `border-radius: 100% 0 100% 0`).
private struct Leaf: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Four-point sparkle (same outline as the ✦ in the AI button).
private struct SparkShape: Shape {
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), w = r.width / 2, h = r.height / 2
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: c.y), control: CGPoint(x: c.x + w * 0.15, y: c.y - h * 0.15))
        p.addQuadCurve(to: CGPoint(x: c.x, y: r.maxY), control: CGPoint(x: c.x + w * 0.15, y: c.y + h * 0.15))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: c.y), control: CGPoint(x: c.x - w * 0.15, y: c.y + h * 0.15))
        p.addQuadCurve(to: CGPoint(x: c.x, y: r.minY), control: CGPoint(x: c.x - w * 0.15, y: c.y - h * 0.15))
        p.closeSubpath()
        return p
    }
}

/// Lower half-ellipse; `closed` fills it as an open mouth.
private struct Smile: Shape {
    var closed = false
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.minY),
                   control1: CGPoint(x: r.minX, y: r.maxY * 1.33), control2: CGPoint(x: r.maxX, y: r.maxY * 1.33))
        if closed { p.closeSubpath() }
        return p
    }
}

/// Upside-down U for the happy squint.
private struct HappyEye: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.maxY),
                   control1: CGPoint(x: r.minX, y: r.minY - r.height * 0.33), control2: CGPoint(x: r.maxX, y: r.minY - r.height * 0.33))
        return p
    }
}
