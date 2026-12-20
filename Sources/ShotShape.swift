// 截图上画的一笔认成什么：直线 → 箭头（松手处是箭头尖），拐了弯的线 → 跟着线走的弯箭头，
// 圈（差一截没接上、只绕过半圈也算）：四个直角 → 圆角矩形，画得很圆 → 圆 / 椭圆，别的（腰果那样）→ 照画的样子顺滑地圈起来，
// 来回搓、快速左右划的波浪 → 马赛克。单点拖的「框」也在这里认。只管几何，不碰界面
import Foundation
import CoreGraphics

enum ShotShape: Equatable {
    case none                                          // 太短，当没画
    case arrow(CGPoint, CGPoint)                       // 直箭头：尾、尖
    case curvedArrow([CGPoint])                        // 弯箭头：顺过的点，最后一个是尖
    case ellipse(CGPoint, CGFloat, CGFloat, CGFloat)   // 中心、两个半径、转角（弧度）
    case rect(CGPoint, CGFloat, CGFloat, CGFloat)      // 圆角矩形：中心、宽、高、转角
    case freehand([CGPoint], Bool)                     // 顺过的点、是不是首尾相接
    case scribble                                      // 来回搓：打马赛克

    var name: String {
        switch self {
        case .none: return "none"
        case .arrow: return "arrow"
        case .curvedArrow: return "curvedArrow"
        case .ellipse(_, let a, let b, _): return abs(a - b) < 0.5 ? "circle" : "ellipse"
        case .rect: return "rect"
        case .freehand(_, let c): return c ? "loop" : "freehand"
        case .scribble: return "scribble"
        }
    }

    // MARK: - 单点拖：框

    /// 单点按下拖（鼠标、触控板按下去拖、触摸屏单指）：从左上往右下那条对角线 = 框，两个角是起点和指针现在的位置。
    /// 沿着对角线推出去、推回来都还是框，来回多少次、多快都一样，推到哪就是多大（2026-12-20 我定的）。
    /// 拉出去的路线、或者指针现在的位置偏离对角线 10%，就不是框：返回 nil，交给 recognize 认箭头、弯箭头、圈，isScribble 认打码。
    /// 推拉时手晃出去一点（没到 20%）又回到对角线上的，框还回来。往别的方向拖（往左、往上）、拖成一条扁线也不是框。坐标往上为正（和屏幕一样）。
    /// left = 刚才离开过：回到 8% 以内才算回来，正好在 10% 线上时不来回闪
    static func box(_ raw: [CGPoint], left: Bool = false) -> CGRect? {
        guard let a = raw.first, let b = raw.last else { return nil }
        let pts = steady(raw)
        // 对角线 = 起点到去过的最远处
        var far = a, farAt = 0, size: CGFloat = 0
        for (i, p) in pts.enumerated() { let d = dist(p, a); if d > size { size = d; far = p; farAt = i } }
        guard far.x - a.x >= 10, a.y - far.y >= 10 else { return nil }   // 往右、往下都拖开了
        let u = unit(sub(far, a))
        func side(_ p: CGPoint) -> CGFloat { (p.x - a.x) * u.y - (p.y - a.y) * u.x }
        let near = max(10, size * 0.1), loose = max(14, size * 0.2)
        guard abs(side(b)) <= near * (left ? 0.8 : 1) else { return nil }
        // 拉出去的那一段：第一次到（差不多）最远处为止，后面的都是推拉
        let out = pts.firstIndex { dist($0, a) >= size * 0.9 } ?? farAt
        var lo: CGFloat = 0, hi: CGFloat = 0
        for (i, p) in pts.enumerated() {
            let v = side(p), along = (p.x - a.x) * u.x + (p.y - a.y) * u.y
            guard abs(v) <= (i <= out ? near : loose), along >= -loose else { return nil }
            lo = min(lo, v); hi = max(hi, v)
        }
        guard hi - lo <= max(16, size * 0.22) else { return nil }   // 去的时候偏一边、回来偏另一边：是细长的圈
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    /// 推拉了几下框、又拐弯去画别的：前面来回的那几道不要，从起点直着连到离开对角线的地方（cut），接着后面画的。没来回过的原样返回
    static func unfold(_ pts: [CGPoint], cut: Int) -> [CGPoint] {
        guard cut > 1, cut < pts.count, let a = pts.first else { return pts }
        let before = steady(Array(pts[0...cut]))
        guard length(before) > dist(a, pts[cut]) * 1.7 + 10 || scribbly(steady(pts)) else { return pts }
        return [a] + pts[cut...]
    }

    /// 还在对角线上时怎么算打码：斜着来回是在推拉框，永远不算；只有横着、竖着细细一条的（搓一行字），又快、每一趟又够长才算搓。
    /// 还有一路往前的波浪。离开了对角线就照 isScribble 认，只看离开以后的那一段
    struct Scrub {
        static let flat: CGFloat = 0.2         // 窄边不到长边的这么多 = 细细一条
        static let quick: TimeInterval = 0.9   // 这么多秒里掉头 3 次才算搓；慢的是在调大小
        static let swing: CGFloat = 0.2        // 每一趟至少有对角线的这么多（到头手抖、来回微调都很短，不算）
        static let wave: TimeInterval = 1.5    // 波浪看久一点：调大小不会这么走
        private var start: CGPoint?, far = CGPoint.zero
        private var recent: [(p: CGPoint, t: TimeInterval)] = []

        mutating func add(_ p: CGPoint, _ t: TimeInterval) {
            if start == nil { start = p; far = p }
            if let s = start, dist(p, s) > dist(far, s) { far = p }
            recent.append((p, t))
            if let i = recent.firstIndex(where: { $0.t >= t - Self.wave }), i > 0 { recent.removeFirst(i) }
        }

        /// 这一笔是横着、竖着细细一条
        var strip: Bool {
            guard let s = start else { return false }
            let w = abs(far.x - s.x), h = abs(far.y - s.y)
            return min(w, h) < max(w, h) * Self.flat
        }

        var on: Bool {
            guard let t = recent.last?.t, let s = start else { return false }
            if waves(steady(recent.map(\.p))) >= 3 { return true }
            guard strip else { return false }
            let u = unit(sub(far, s)), need = max(14, dist(far, s) * Self.swing)
            // 沿着这一条来回了几趟：每次往回走够 need 才算一次掉头
            var turns = 0, dir = 0, lo = CGFloat.infinity, hi = -CGFloat.infinity
            for q in recent where q.t >= t - Self.quick {
                let d = sub(q.p, s), v = d.x * u.x + d.y * u.y
                lo = min(lo, v); hi = max(hi, v)
                if dir >= 0, hi - v >= need { if dir > 0 { turns += 1 }; dir = -1; lo = v }
                else if dir <= 0, v - lo >= need { if dir < 0 { turns += 1 }; dir = 1; hi = v }
            }
            return turns >= 3
        }
    }

    // MARK: - 认

    static func recognize(_ raw: [CGPoint]) -> ShotShape {
        let pts = steady(raw)
        let len = length(pts)
        guard pts.count >= 2, len >= 8 else { return .none }
        if scribbly(pts) { return .scribble }
        let rs = resample(pts, spacing: max(1.5, len / 120))
        guard rs.count >= 4 else { return .none }
        let first = rs[0], last = rs[rs.count - 1]
        let chord = dist(first, last)

        // 直线：箭头，尖在松手的地方
        if chord >= 12, chord / len > 0.92, maxDeviation(rs, first, last) <= max(5, chord * 0.09) {
            return .arrow(first, last)
        }
        // 先画直线、到头再拐回来勾一下（手画箭头的样子）：勾之前那一段当箭头
        if let c = corners(rs, minAngle: 100).first {
            let pre = Array(rs[0...c]), lp = length(pre), cp = dist(rs[0], rs[c])
            let tail = rs[c...]
            if lp >= len * 0.6, cp >= 16, cp / lp > 0.94, maxDeviation(pre, rs[0], rs[c]) <= max(5, cp * 0.08),
               tail.allSatisfy({ dist($0, rs[c]) <= cp * 0.45 }) {
                return .arrow(rs[0], rs[c])
            }
        }

        let box = bounds(rs)
        let span = max(box.width, box.height)
        guard span >= 14 else { return .freehand(smooth(rs), false) }
        if let loop = closedLoop(rs, span: span) { return closedShape(loop) }
        // 没接上的：跟着线走的弯箭头（拐角也照着拐，稍微顺一顺）
        guard len >= 24 else { return .freehand(smooth(rs), false) }
        var c = resample(rs, spacing: 3)
        for _ in 0..<2 { c = smooth(c) }
        return .curvedArrow(c)
    }

    /// 首尾接上了吗：差一点没接上、画过头一点都算；差一大截但已经绕过了半圈（画圈收笔早了）也算，绕过半圈的不当箭头。
    /// 画过头的那一截剪掉：后半段里离起点最近的地方算接上的地方
    private static func closedLoop(_ rs: [CGPoint], span: CGFloat) -> [CGPoint]? {
        let first = rs[0], chord = dist(first, rs[rs.count - 1])
        var best = -1, bestD = CGFloat.infinity
        for i in (rs.count / 2)..<rs.count where dist(rs[i], first) < bestD { bestD = dist(rs[i], first); best = i }
        if chord <= max(12, span * 0.22) { return best > 0 && bestD < chord * 0.7 ? Array(rs[0...best]) : rs }
        if best > 0, bestD <= max(10, span * 0.15) { return Array(rs[0...best]) }
        let turn = abs(signedTurning(resample(rs, spacing: max(4, length(rs) / 14))))   // 步子大一点：两头手抖不会多算转角
        if turn >= 0.88 * .pi {
            return best > 0 && bestD < chord * 0.8 ? Array(rs[0...best]) : rs
        }
        return nil
    }

    /// 一圈认成什么（2026-12-12 我定的：只要圆角矩形、圆 / 椭圆、随手画的圈；三角形、五六边形这些不要）：
    /// 四条直边、四个直角 → 圆角矩形；画得很圆（误差很小）→ 圆 / 椭圆；别的（腰果那样）一律照画的样子顺滑地圈起来，不硬掰成圆
    private static func closedShape(_ loop: [CGPoint]) -> ShotShape {
        // 只画了半圈多（缺口很大），而且那段弧很圆：按它算出整个圆
        let gap = dist(loop[0], loop[loop.count - 1]), span = max(bounds(loop).width, bounds(loop).height)
        if gap > span * 0.25, let c = fitCircle(resample(loop, spacing: max(1, length(loop) / 64))), c.err < 0.03 {
            return ellipseShape(EllipseFit(center: c.center, a: c.r, b: c.r, angle: 0, err: c.err, scale: c.r))
        }
        let ring = bridge(loop)
        let q = resampleClosed(ring, count: 64)
        let el = fitEllipse(resample(loop, spacing: max(1, length(loop) / 64)))
        let turning = abs(totalTurning(q))
        var poly: (pts: [CGPoint], err: CGFloat)?
        if turning < 1.6 * .pi * 2 {
            // 窄长的框（框住一行字）：短边上也要取够点，不然两个角挤在一起认不出来
            let short = 2 * min(el.a, el.b), per = length(ring + [ring[0]])
            let qp = per / 64 > short / 9 ? resampleClosed(ring, count: min(360, Int(per / (short / 9)))) : q
            poly = fitPolygon(qp, scale: el.scale, short: short)
            if let p = poly, !straightEdges(qp, p.pts) { poly = nil }   // 边是弯的：不是多边形
        }
        let convex = abs(signedArea(q)) / max(1, abs(signedArea(convexHull(q))))
        if let p = poly, p.err < el.err * 0.72, p.err < 0.085, let r = rect(p.pts) { return r }
        if el.err < 0.05, convex > 0.96 { return ellipseShape(el) }
        if let p = poly, p.err < 0.1, let r = rect(p.pts) { return r }
        return .freehand(smoothRing(ring), true)
    }

    /// 没接上的那一截用顺滑的弧补上（顺着收笔、起笔的方向）
    private static func bridge(_ p: [CGPoint]) -> [CGPoint] {
        guard p.count >= 8, let a = p.last, let b = p.first else { return p }
        let gap = dist(a, b)
        guard gap > 4 else { return p }
        let k = min(p.count / 4, 6)
        let ta = unit(sub(a, p[p.count - 1 - k])), tb = unit(sub(p[k], b))
        let n = max(2, Int(gap / 3))
        var out = p
        for i in 1..<n {
            let t = CGFloat(i) / CGFloat(n), t2 = t * t, t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1, h10 = t3 - 2 * t2 + t, h01 = -2 * t3 + 3 * t2, h11 = t3 - t2
            out.append(CGPoint(x: h00 * a.x + h10 * gap * ta.x + h01 * b.x + h11 * gap * tb.x,
                               y: h00 * a.y + h10 * gap * ta.y + h01 * b.y + h11 * gap * tb.y))
        }
        return out
    }

    /// 多边形的每条边上，画的点离这条边都不远（边是直的）
    private static func straightEdges(_ q: [CGPoint], _ v: [CGPoint]) -> Bool {
        let k = v.count
        var worst = [CGFloat](repeating: 0, count: k)
        for p in q {
            var bi = 0, bd = CGFloat.infinity
            for i in 0..<k { let d = distToSegment(p, v[i], v[(i + 1) % k]); if d < bd { bd = d; bi = i } }
            worst[bi] = max(worst[bi], bd)
        }
        for i in 0..<k {
            let e = dist(v[i], v[(i + 1) % k])
            if e >= 16, worst[i] > max(4, e * 0.14) { return false }
        }
        return true
    }

    // MARK: 来回搓

    /// 来回搓了几下：路线掉头（短短一段里方向转过 minAngle 以上）的次数。画圈不算掉头（转弯是匀着的）
    private static func reversals(_ rs: [CGPoint], minAngle: CGFloat) -> Int {
        guard length(rs) >= 30 else { return 0 }
        let step: CGFloat = 1.5
        // 前后各看 8、14、24 点的路程，哪种看法掉头次数多算哪种（搓得窄、搓得宽都认得出）
        var most = 0
        for span: CGFloat in [8, 14, 24] {
            let w = Int((span / step).rounded())
            guard rs.count > w * 2 + 1 else { continue }
            var n = 0, inside = false
            for i in w..<(rs.count - w) {
                let a = angle(sub(rs[i], rs[i - w]), sub(rs[i + w], rs[i]))
                if !inside, a > minAngle * .pi / 180 { n += 1; inside = true }
                else if inside, a < 90 * .pi / 180 { inside = false }
            }
            most = max(most, n)
        }
        return most
    }

    /// 一路往前、一路上下摆的波浪线（快速左右划、上下划那种）：摆了几次（波峰、波谷各算一次）。
    /// 圈、往回走的不算；摆的幅度太小（手抖）不算
    private static func waves(_ pts: [CGPoint]) -> Int {
        let rs = resample(pts, spacing: 2)
        guard rs.count >= 10, let a = rs.first, let b = rs.last else { return 0 }
        let chord = dist(a, b)
        guard chord >= 30 else { return 0 }
        let u = CGPoint(x: (b.x - a.x) / chord, y: (b.y - a.y) / chord), n = CGPoint(x: -u.y, y: u.x)
        var fwd: CGFloat = 0, back: CGFloat = 0, prev: CGFloat = 0
        var side: [CGFloat] = []
        for (i, p) in rs.enumerated() {
            let d = sub(p, a)
            let along = d.x * u.x + d.y * u.y
            if i > 0 { if along > prev { fwd += along - prev } else { back += prev - along } }
            prev = along
            side.append(d.x * n.x + d.y * n.y)
        }
        guard back <= fwd * 0.3 else { return 0 }
        let range = (side.max() ?? 0) - (side.min() ?? 0)
        guard range >= max(10, chord * 0.05) else { return 0 }
        let h = max(6, range * 0.35)
        var count = 0, dir = 0, ext: CGFloat = 0, lo = side[0], hi = side[0]
        for s in side {
            switch dir {
            case 0:
                lo = min(lo, s); hi = max(hi, s)
                if s - lo >= h { dir = 1; ext = s } else if hi - s >= h { dir = -1; ext = s }
            case 1:
                if s > ext { ext = s } else if ext - s >= h { count += 1; dir = -1; ext = s }
            default:
                if s < ext { ext = s } else if s - ext >= h { count += 1; dir = 1; ext = s }
            }
        }
        return count
    }

    /// 打马赛克的一笔：来回搓（掉头 3 次；掉头掉得很干脆、又搓在一小块里 2 次就算），
    /// 快速左右划、上下划出来的波浪（摆 3 次以上），或者一直绕着圈搓（同一个方向绕了两圈半以上；绕一两圈是强调地圈出来，不算）
    static func isScribble(_ raw: [CGPoint]) -> Bool { scribbly(steady(raw)) }

    private static func scribbly(_ pts: [CGPoint]) -> Bool {
        let len = length(pts)
        guard len >= 30 else { return false }
        if reversals(pts, minAngle: 135) >= 3 { return true }
        let box = bounds(pts), span = max(box.width, box.height, 1)
        if len / span >= 2.4, reversals(pts, minAngle: 150) >= 2 { return true }
        if waves(pts) >= 3 { return true }
        guard len >= 60 else { return false }
        let rs = resample(pts, spacing: max(2, len / 300))
        guard rs.count > 4 else { return false }
        return abs(signedTurning(rs)) > 2.5 * 2 * .pi
    }

    /// 马赛克盖哪些格子：搓过的范围（所有点的凸包）往外扩一圈 radius，碰到的格子都算。
    /// 格子按整张图均分（cols × rows），返回这些格子拼成的路径（同一行连着的并成一条）
    static func mosaicCells(_ pts: [CGPoint], size: CGSize, cols: Int, rows: Int, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard !pts.isEmpty, cols > 0, rows > 0 else { return path }
        let cw = size.width / CGFloat(cols), ch = size.height / CGFloat(rows)
        let hull = convexHull(pts)
        let box = bounds(pts).insetBy(dx: -radius - cw, dy: -radius - ch)
        let c0 = max(0, Int(box.minX / cw)), c1 = min(cols - 1, Int(box.maxX / cw))
        let r0 = max(0, Int(box.minY / ch)), r1 = min(rows - 1, Int(box.maxY / ch))
        guard c0 <= c1, r0 <= r1 else { return path }
        for r in r0...r1 {
            var run: Int?
            for c in c0...(c1 + 1) {
                var hit = false
                if c <= c1 {
                    let p = CGPoint(x: (CGFloat(c) + 0.5) * cw, y: (CGFloat(r) + 0.5) * ch)
                    hit = inside(p, hull) || distToPolygon(p, hull, closed: hull.count > 2) <= radius
                }
                if hit, run == nil { run = c }
                if !hit, let s = run {
                    path.addRect(CGRect(x: CGFloat(s) * cw, y: CGFloat(r) * ch, width: CGFloat(c - s) * cw, height: ch))
                    run = nil
                }
            }
        }
        return path
    }

    // MARK: - 画

    /// 圆角矩形的圆角多大（跟着线的粗细）
    static func corner(_ w: CGFloat, _ rw: CGFloat, _ rh: CGFloat) -> CGFloat { min(max(w * 2, 5), min(rw, rh) / 2) }

    /// 画出来的路径：箭头是一整块填色（filled），别的是描边
    func path(lineWidth w: CGFloat) -> (path: CGPath, filled: Bool)? {
        switch self {
        case .none, .scribble:
            return nil
        case .arrow(let p0, let p1):
            let len = ShotShape.dist(p0, p1)
            guard len > 1 else { return nil }
            let u = CGPoint(x: (p1.x - p0.x) / len, y: (p1.y - p0.y) / len), n = CGPoint(x: -u.y, y: u.x)
            let h = min(max(w * 4.4, 14), len * 0.5), hw = h * 0.5
            let base = CGPoint(x: p1.x - u.x * h, y: p1.y - u.y * h)
            func at(_ p: CGPoint, _ along: CGFloat, _ side: CGFloat) -> CGPoint {
                CGPoint(x: p.x + u.x * along + n.x * side, y: p.y + u.y * along + n.y * side)
            }
            let shaft = w * 0.5, tail = w * 0.2
            let p = CGMutablePath()
            p.move(to: at(p0, 0, tail))
            p.addLine(to: at(base, h * 0.12, shaft))
            p.addLine(to: at(base, -h * 0.1, hw))
            p.addLine(to: p1)
            p.addLine(to: at(base, -h * 0.1, -hw))
            p.addLine(to: at(base, h * 0.12, -shaft))
            p.addLine(to: at(p0, 0, -tail))
            p.closeSubpath()
            return (p, true)
        case .curvedArrow(let v):
            let len = ShotShape.length(v)
            guard v.count >= 2, len > 4 else { return nil }
            let h = min(max(w * 4.4, 14), len * 0.4), hw = h * 0.5
            let tip = v[v.count - 1], base = ShotShape.point(v, at: len - h)
            let d = ShotShape.dist(tip, base)
            guard d > 0.5 else { return nil }
            let u = CGPoint(x: (tip.x - base.x) / d, y: (tip.y - base.y) / d), n = CGPoint(x: -u.y, y: u.x)
            func at(_ p: CGPoint, _ along: CGFloat, _ side: CGFloat) -> CGPoint {
                CGPoint(x: p.x + u.x * along + n.x * side, y: p.y + u.y * along + n.y * side)
            }
            // 杆子跟着线走，一直伸进箭头里面一点；箭头尖朝着最后那一段的方向。
            // 填色的形状外面还会描 1 点的边，杆子先少 1 点，描完和圈、框、画的线一样粗，松手时不会突然变粗
            let shaft = ShotShape.inkPath(ShotShape.prefix(v, upTo: len - h * 0.8))
                .copy(strokingWithWidth: max(1, w - 1), lineCap: .round, lineJoin: .round, miterLimit: 10)
            let head = CGMutablePath()
            head.move(to: tip)
            head.addLine(to: at(base, -h * 0.1, hw))
            head.addLine(to: at(base, h * 0.12, 0))
            head.addLine(to: at(base, -h * 0.1, -hw))
            head.closeSubpath()
            return (shaft.union(head), true)
        case .ellipse(let c, let a, let b, let t):
            var tr = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: t)
            return (CGPath(ellipseIn: CGRect(x: -a, y: -b, width: a * 2, height: b * 2), transform: &tr), false)
        case .rect(let c, let rw, let rh, let t):
            let r = ShotShape.corner(w, rw, rh)
            var tr = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: t)
            return (CGPath(roundedRect: CGRect(x: -rw / 2, y: -rh / 2, width: rw, height: rh), cornerWidth: r, cornerHeight: r, transform: &tr), false)
        case .freehand(let v, let closed):
            guard v.count > 1 else { return nil }
            let p = CGMutablePath()
            if closed, v.count > 3 {
                // 首尾接得看不出接缝：每段都从两点中间过
                let n = v.count
                p.move(to: ShotShape.mid(v[n - 1], v[0]))
                for i in 0..<n { p.addQuadCurve(to: ShotShape.mid(v[i], v[(i + 1) % n]), control: v[i]) }
                p.closeSubpath()
                return (p, false)
            }
            return (ShotShape.inkPath(v), false)
        }
    }

    /// 画着还没松手时的那一笔：点连成顺滑的线
    static func inkPath(_ pts: [CGPoint]) -> CGPath {
        let p = CGMutablePath()
        guard let f = pts.first else { return p }
        p.move(to: f)
        if pts.count < 3 { pts.dropFirst().forEach { p.addLine(to: $0) }; return p }
        for i in 1..<(pts.count - 1) { p.addQuadCurve(to: mid(pts[i], pts[i + 1]), control: pts[i]) }
        p.addLine(to: pts[pts.count - 1])
        return p
    }

    // MARK: - 拟合

    struct EllipseFit { var center: CGPoint; var a: CGFloat; var b: CGFloat; var angle: CGFloat; var err: CGFloat; var scale: CGFloat }

    /// 用一段弧算圆（最小二乘）：圆心、半径、各点离圆的平均偏差 / 半径。弧只有半圈也算得准
    static func fitCircle(_ q: [CGPoint]) -> (center: CGPoint, r: CGFloat, err: CGFloat)? {
        guard q.count >= 5 else { return nil }
        let n = CGFloat(q.count)
        let mx = q.reduce(0) { $0 + $1.x } / n, my = q.reduce(0) { $0 + $1.y } / n
        var suu: CGFloat = 0, svv: CGFloat = 0, suv: CGFloat = 0, suuu: CGFloat = 0, svvv: CGFloat = 0, suvv: CGFloat = 0, svuu: CGFloat = 0
        for p in q {
            let u = p.x - mx, v = p.y - my
            suu += u * u; svv += v * v; suv += u * v
            suuu += u * u * u; svvv += v * v * v; suvv += u * v * v; svuu += v * u * u
        }
        let det = suu * svv - suv * suv
        guard abs(det) > 1e-6 else { return nil }
        let b1 = (suuu + suvv) / 2, b2 = (svvv + svuu) / 2
        let uc = (b1 * svv - b2 * suv) / det, vc = (b2 * suu - b1 * suv) / det
        let r = sqrt(uc * uc + vc * vc + (suu + svv) / n)
        guard r > 1 else { return nil }
        let c = CGPoint(x: mx + uc, y: my + vc)
        let e = q.reduce(0) { $0 + abs(dist($1, c) - r) } / n / r
        return (c, r, e)
    }

    /// 主方向（协方差）定转角，转过去以后量左右上下的边界当两个半径；误差 = 各点离椭圆的平均距离 / 平均半径
    static func fitEllipse(_ q: [CGPoint]) -> EllipseFit {
        let n = CGFloat(max(1, q.count))
        let c = CGPoint(x: q.reduce(0) { $0 + $1.x } / n, y: q.reduce(0) { $0 + $1.y } / n)
        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        for p in q { let x = p.x - c.x, y = p.y - c.y; sxx += x * x; syy += y * y; sxy += x * y }
        let t = 0.5 * atan2(2 * sxy, sxx - syy)
        let ct = cos(t), st = sin(t)
        let uv = q.map { CGPoint(x: ($0.x - c.x) * ct + ($0.y - c.y) * st, y: -($0.x - c.x) * st + ($0.y - c.y) * ct) }
        let umin = uv.map(\.x).min() ?? 0, umax = uv.map(\.x).max() ?? 0, vmin = uv.map(\.y).min() ?? 0, vmax = uv.map(\.y).max() ?? 0
        let cu = (umin + umax) / 2, cv = (vmin + vmax) / 2
        let a = max(1, (umax - umin) / 2), b = max(1, (vmax - vmin) / 2)
        let center = CGPoint(x: c.x + cu * ct - cv * st, y: c.y + cu * st + cv * ct)
        var e: CGFloat = 0
        for p in uv {
            let x = p.x - cu, y = p.y - cv
            let rho = sqrt((x / a) * (x / a) + (y / b) * (y / b)), r = hypot(x, y)
            if rho > 1e-6 { e += abs(r - r / rho) }
        }
        let s = sqrt(a * b)
        return EllipseFit(center: center, a: a, b: b, angle: t, err: e / n / s, scale: s)
    }

    /// 找角：每个点前后各 3 个点的距离（「吸管」）特别短的地方是拐角（ShortStraw 的办法）。
    /// 试 3～6 个角，各连成多边形算误差，角多的要好出一截才选它
    static func fitPolygon(_ q: [CGPoint], scale: CGFloat, short: CGFloat) -> (pts: [CGPoint], err: CGFloat)? {
        let n = q.count, w = 3
        guard n > w * 2 + 2 else { return nil }
        let spacing = length(q + [q[0]]) / CGFloat(n)
        var straw = [CGFloat](repeating: 0, count: n)
        for i in 0..<n { straw[i] = dist(q[(i - w + n) % n], q[(i + w) % n]) }
        let median = straw.sorted()[n / 2]
        var cand: [Int] = []
        for i in 0..<n where straw[i] < median * 0.965 {
            let isMin = (-w...w).allSatisfy { d in d == 0 || straw[i] <= straw[(i + d + n) % n] }
            if isMin { cand.append(i) }
        }
        cand.sort { straw[$0] < straw[$1] }
        var best: (pts: [CGPoint], err: CGFloat, score: CGFloat)?
        for k in 3...6 {
            var pick: [Int] = []
            let gap = max(3, min(n / (k * 2 + 2), Int(short / max(0.1, spacing) * 0.6)))
            for c in cand where pick.allSatisfy({ ringGap($0, c, n) >= gap }) {
                pick.append(c)
                if pick.count == k { break }
            }
            guard pick.count == k else { continue }
            pick.sort()
            let v = mergeClose(refine(pick.map { q[$0] }, q), max(6, short * 0.3))
            guard v.count >= 3 else { continue }
            let e = q.reduce(0) { $0 + distToPolygon($1, v, closed: true) } / CGFloat(n) / scale
            let score = e * (1 + 0.3 * CGFloat(k - 3))
            if best == nil || score < best!.score { best = (v, e, score) }
        }
        guard var b = best else { return nil }
        // 几乎是直的「角」去掉（四边形里多认出来的那个点）
        var v = b.pts
        while v.count > 3, let i = v.indices.min(by: { turn(v, $0) < turn(v, $1) }), turn(v, i) < 28 * .pi / 180 { v.remove(at: i) }
        if v.count != b.pts.count {
            b.pts = v
            b.err = q.reduce(0) { $0 + distToPolygon($1, v, closed: true) } / CGFloat(n) / scale
        }
        return (b.pts, b.err)
    }

    /// 每条边用它那一段的点拟合成直线，相邻两条线的交点当角（手画的角常常是圆的，直接取拐点会往里缩）
    private static func refine(_ v: [CGPoint], _ q: [CGPoint]) -> [CGPoint] {
        let k = v.count
        var groups = [[CGPoint]](repeating: [], count: k)
        for p in q {
            var bi = 0, bd = CGFloat.infinity
            for i in 0..<k { let d = distToSegment(p, v[i], v[(i + 1) % k]); if d < bd { bd = d; bi = i } }
            groups[bi].append(p)
        }
        var lines: [(CGPoint, CGPoint)] = []   // 点、方向
        for i in 0..<k {
            let g = groups[i]
            let a = v[i], b = v[(i + 1) % k]
            guard g.count >= 4 else { lines.append((a, sub(b, a))); continue }
            let n = CGFloat(g.count)
            let c = CGPoint(x: g.reduce(0) { $0 + $1.x } / n, y: g.reduce(0) { $0 + $1.y } / n)
            var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
            // 两头靠近角的点不算（圆角）
            let inner = g.filter { min(dist($0, a), dist($0, b)) > dist(a, b) * 0.15 }
            for p in (inner.count >= 3 ? inner : g) { let x = p.x - c.x, y = p.y - c.y; sxx += x * x; syy += y * y; sxy += x * y }
            let t = 0.5 * atan2(2 * sxy, sxx - syy)
            var d = CGPoint(x: cos(t), y: sin(t))
            if d.x * (b.x - a.x) + d.y * (b.y - a.y) < 0 { d = CGPoint(x: -d.x, y: -d.y) }
            lines.append((c, d))
        }
        var out: [CGPoint] = []
        for i in 0..<k {
            let l1 = lines[(i - 1 + k) % k], l2 = lines[i]
            if let p = intersect(l1.0, l1.1, l2.0, l2.1), dist(p, v[i]) < 40 + dist(v[i], v[(i + 1) % k]) * 0.3 { out.append(p) } else { out.append(v[i]) }
        }
        return out
    }

    /// 挨得太近的两个角并成一个（起笔、收笔在同一个角上时会认出两个）
    private static func mergeClose(_ v: [CGPoint], _ d: CGFloat) -> [CGPoint] {
        var out = v
        var i = 0
        while out.count > 3, i < out.count {
            let j = (i + 1) % out.count
            if dist(out[i], out[j]) < d {
                out[i] = mid(out[i], out[j])
                out.remove(at: j)
                if j < i { i -= 1 }
            } else { i += 1 }
        }
        return out
    }

    // MARK: 摆正

    /// 椭圆：接近横平竖直（18° 以内）就摆正，两个半径差不多就是正圆
    static func ellipseShape(_ e: EllipseFit) -> ShotShape {
        var a = e.a, b = e.b, t = e.angle
        let k = (t / (.pi / 2)).rounded()
        if abs(t - k * .pi / 2) < 18 * .pi / 180 {
            if Int(k) % 2 != 0 { swap(&a, &b) }
            t = 0
        }
        if min(a, b) / max(a, b) > 0.86 { let r = (a + b) / 2; a = r; b = r; t = 0 }
        return .ellipse(e.center, a, b, t)
    }

    /// 四个角都差不多是直角 → 圆角矩形（接近横平竖直就摆正）；不是就 nil
    static func rect(_ v0: [CGPoint]) -> ShotShape? {
        var v = v0
        guard v.count == 4 else { return nil }
        if signedArea(v) < 0 { v.reverse() }   // 统一成逆时针
        guard (0..<4).allSatisfy({ abs(turn(v, $0) - .pi / 2) < 22 * .pi / 180 }) else { return nil }
        // 主方向：四条边的方向（按 90° 折叠）取平均；20° 以内摆正
        var sx: CGFloat = 0, sy: CGFloat = 0
        for i in 0..<4 { let d = sub(v[(i + 1) % 4], v[i]); let a = atan2(d.y, d.x) * 4; sx += cos(a); sy += sin(a) }
        var t = atan2(sy, sx) / 4
        if abs(t) < 20 * .pi / 180 { t = 0 }
        let ct = cos(t), st = sin(t)
        let r = v.map { CGPoint(x: $0.x * ct + $0.y * st, y: -$0.x * st + $0.y * ct) }
        let xs = r.map(\.x).sorted(), ys = r.map(\.y).sorted()
        let x0 = (xs[0] + xs[1]) / 2, x1 = (xs[2] + xs[3]) / 2, y0 = (ys[0] + ys[1]) / 2, y1 = (ys[2] + ys[3]) / 2
        let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2
        return .rect(CGPoint(x: cx * ct - cy * st, y: cx * st + cy * ct), x1 - x0, y1 - y0, t)
    }

    // MARK: - 小工具

    static func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    private static func sub(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    private static func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
    private static func unit(_ a: CGPoint) -> CGPoint { let l = hypot(a.x, a.y); return l > 1e-6 ? CGPoint(x: a.x / l, y: a.y / l) : .zero }
    /// 两个方向之间的夹角（0～π）
    private static func angle(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        guard hypot(a.x, a.y) > 1e-6, hypot(b.x, b.y) > 1e-6 else { return 0 }
        return abs(atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y))
    }
    /// 多边形第 i 个顶点处转过的角度（外角）
    private static func turn(_ v: [CGPoint], _ i: Int) -> CGFloat {
        let k = v.count
        return angle(sub(v[i], v[(i - 1 + k) % k]), sub(v[(i + 1) % k], v[i]))
    }
    private static func ringGap(_ a: Int, _ b: Int, _ n: Int) -> Int { let d = abs(a - b) % n; return min(d, n - d) }

    static func length(_ p: [CGPoint]) -> CGFloat {
        guard p.count > 1 else { return 0 }
        return (1..<p.count).reduce(0) { $0 + dist(p[$1 - 1], p[$1]) }
    }

    /// 沿着线走 s 那么远的点
    static func point(_ p: [CGPoint], at s: CGFloat) -> CGPoint {
        guard var prev = p.first else { return .zero }
        var acc: CGFloat = 0
        for q in p.dropFirst() {
            let d = dist(prev, q)
            if acc + d >= s, d > 0 { let t = (s - acc) / d; return CGPoint(x: prev.x + (q.x - prev.x) * t, y: prev.y + (q.y - prev.y) * t) }
            acc += d
            prev = q
        }
        return p[p.count - 1]
    }

    /// 线从头走到 s 为止的那一段
    static func prefix(_ p: [CGPoint], upTo s: CGFloat) -> [CGPoint] {
        guard var prev = p.first else { return [] }
        var out = [prev], acc: CGFloat = 0
        for q in p.dropFirst() {
            let d = dist(prev, q)
            if acc + d >= s { out.append(point([prev, q], at: max(0, s - acc))); return out }
            out.append(q)
            acc += d
            prev = q
        }
        return out
    }

    static func bounds(_ p: [CGPoint]) -> CGRect {
        guard let f = p.first else { return .zero }
        var x0 = f.x, x1 = f.x, y0 = f.y, y1 = f.y
        for q in p { x0 = min(x0, q.x); x1 = max(x1, q.x); y0 = min(y0, q.y); y1 = max(y1, q.y) }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// 去掉手抖：每隔 1.5 点取一个，再和前后各两个点平均（大约 3 点范围），头尾不动
    static func steady(_ raw: [CGPoint]) -> [CGPoint] {
        let p = resample(dedupe(raw), spacing: 1.5)
        guard p.count > 5 else { return p }
        var out = p
        for i in 2..<(p.count - 2) {
            out[i] = CGPoint(x: (p[i - 2].x + p[i - 1].x + p[i].x + p[i + 1].x + p[i + 2].x) / 5,
                             y: (p[i - 2].y + p[i - 1].y + p[i].y + p[i + 1].y + p[i + 2].y) / 5)
        }
        return out
    }

    private static func dedupe(_ p: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for q in p where out.last.map({ dist($0, q) >= 0.5 }) ?? true { out.append(q) }
        return out
    }

    /// 按路程每隔 spacing 取一个点
    static func resample(_ p: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard p.count > 1, spacing > 0 else { return p }
        var out = [p[0]], carry: CGFloat = 0
        for i in 1..<p.count {
            var a = p[i - 1]
            let b = p[i]
            var d = dist(a, b)
            while carry + d >= spacing {
                let t = (spacing - carry) / d
                a = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                out.append(a)
                d = dist(a, b)
                carry = 0
            }
            carry += d
        }
        if let l = p.last, dist(out.last!, l) > spacing * 0.3 { out.append(l) }
        return out
    }

    /// 首尾相接的一圈，按路程均匀取 count 个点
    private static func resampleClosed(_ p: [CGPoint], count: Int) -> [CGPoint] {
        let ring = p + [p[0]]
        let r = resample(ring, spacing: max(0.1, length(ring) / CGFloat(max(3, count))))
        return Array(r.prefix(count))
    }

    private static func smooth(_ p: [CGPoint]) -> [CGPoint] {
        guard p.count > 4 else { return p }
        var out = [p[0]]
        for i in 1..<(p.count - 1) {
            let a = p[max(0, i - 2)], b = p[i - 1], c = p[i], d = p[i + 1], e = p[min(p.count - 1, i + 2)]
            out.append(CGPoint(x: (a.x + 2 * b.x + 3 * c.x + 2 * d.x + e.x) / 9, y: (a.y + 2 * b.y + 3 * c.y + 2 * d.y + e.y) / 9))
        }
        out.append(p[p.count - 1])
        return out
    }

    /// 首尾相接的一圈顺一顺（不留接缝）：大约 3 点取一个，再前后平均两遍
    private static func smoothRing(_ p: [CGPoint]) -> [CGPoint] {
        var r = resampleClosed(p, count: max(24, min(240, Int(length(p + [p[0]]) / 3))))
        let n = r.count
        guard n > 6 else { return r }
        for _ in 0..<2 {
            let s = r
            for i in 0..<n {
                let a = s[(i - 2 + n) % n], b = s[(i - 1 + n) % n], c = s[i], d = s[(i + 1) % n], e = s[(i + 2) % n]
                r[i] = CGPoint(x: (a.x + 2 * b.x + 3 * c.x + 2 * d.x + e.x) / 9, y: (a.y + 2 * b.y + 3 * c.y + 2 * d.y + e.y) / 9)
            }
        }
        return r
    }

    private static func maxDeviation(_ p: [CGPoint], _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        p.reduce(0) { max($0, distToSegment($1, a, b)) }
    }

    /// 拐角：方向一下子转过 minAngle 度以上的地方（前后各看 6 点左右的路程）
    private static func corners(_ rs: [CGPoint], minAngle: CGFloat) -> [Int] {
        let step = rs.count > 1 ? max(0.5, length(rs) / CGFloat(rs.count - 1)) : 1
        let w = max(1, Int((6 / step).rounded()))
        guard rs.count > w * 2 + 1 else { return [] }
        var out: [Int] = [], best = -1, bestA: CGFloat = 0
        for i in w..<(rs.count - w) {
            let a = angle(sub(rs[i], rs[i - w]), sub(rs[i + w], rs[i]))
            if a > minAngle * .pi / 180 {
                if a > bestA { bestA = a; best = i }
            } else if best >= 0 {
                out.append(best); best = -1; bestA = 0
            }
        }
        if best >= 0 { out.append(best) }
        return out
    }

    /// 一条没闭合的线一路上一共转了多少（有正负：顺时针、逆时针抵消）
    private static func signedTurning(_ q: [CGPoint]) -> CGFloat {
        guard q.count > 2 else { return 0 }
        var s: CGFloat = 0
        for i in 1..<(q.count - 1) {
            let a = sub(q[i], q[i - 1]), b = sub(q[i + 1], q[i])
            s += atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y)
        }
        return s
    }

    private static func totalTurning(_ q: [CGPoint]) -> CGFloat {
        let n = q.count
        var s: CGFloat = 0
        for i in 0..<n {
            let a = sub(q[i], q[(i - 1 + n) % n]), b = sub(q[(i + 1) % n], q[i])
            s += atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y)
        }
        return s
    }

    private static func signedArea(_ v: [CGPoint]) -> CGFloat {
        var s: CGFloat = 0
        for i in 0..<v.count { let a = v[i], b = v[(i + 1) % v.count]; s += a.x * b.y - b.x * a.y }
        return s / 2
    }

    static func distToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy
        guard l2 > 1e-9 else { return dist(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2))
        return dist(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    private static func distToPolygon(_ p: CGPoint, _ v: [CGPoint], closed: Bool) -> CGFloat {
        guard v.count > 1 else { return v.first.map { dist(p, $0) } ?? .infinity }
        var d = CGFloat.infinity
        let m = closed ? v.count : v.count - 1
        for i in 0..<m { d = min(d, distToSegment(p, v[i], v[(i + 1) % v.count])) }
        return d
    }

    private static func inside(_ p: CGPoint, _ v: [CGPoint]) -> Bool {
        guard v.count > 2 else { return false }
        var c = false
        var j = v.count - 1
        for i in 0..<v.count {
            if (v[i].y > p.y) != (v[j].y > p.y), p.x < (v[j].x - v[i].x) * (p.y - v[i].y) / (v[j].y - v[i].y) + v[i].x { c.toggle() }
            j = i
        }
        return c
    }

    private static func intersect(_ p: CGPoint, _ d: CGPoint, _ q: CGPoint, _ e: CGPoint) -> CGPoint? {
        let den = d.x * e.y - d.y * e.x
        guard abs(den) > 1e-6 else { return nil }
        let t = ((q.x - p.x) * e.y - (q.y - p.y) * e.x) / den
        return CGPoint(x: p.x + d.x * t, y: p.y + d.y * t)
    }

    static func convexHull(_ pts: [CGPoint]) -> [CGPoint] {
        let p = pts.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard p.count > 2 else { return p }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for q in p {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }
            lower.append(q)
        }
        for q in p.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }
            upper.append(q)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }
}
