#!/usr/bin/env swift
// 指月（Zhiyue）白底柔光弯月图标生成脚本（参考海印白底圆角方块 + 柔光多彩渐变风格）
// 用法：
//   1. 生成 3 个 1024 候选与并排对比图：
//      swift scripts/generate_moon_icon.swift --candidates ~/Documents/海印/zhiyue/shots/T62
//   2. 仅替换 macOS AppIcon 全部尺寸：
//      swift scripts/generate_moon_icon.swift --apply b [仓库根目录]
//   3. 一次性替换全仓库全部图标（macOS AppIcon + docs/icon.png + Windows 应用图标）：
//      swift scripts/generate_moon_icon.swift --apply-all b [仓库根目录]

import AppKit
import CoreGraphics
import Foundation

enum MoonStyle: String, CaseIterable {
    case a = "a"
    case b = "b"
    case c = "c"

    var title: String {
        switch self {
        case .a: return "候选 A · 新月净明"
        case .b: return "候选 B · 抱月含光"
        case .c: return "候选 C · 仰月静舟"
        }
    }

    var subtitle: String {
        switch self {
        case .a: return "经典饱满弯月 · 温润极简"
        case .b: return "圆融弯月 + 暖光微星"
        case .c: return "轻舟仰月 · 如展书静读"
        }
    }

    var filename: String {
        "icon_candidate_\(rawValue).png"
    }
}

let canvasSize: CGFloat = 1024
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func srgb(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
    CGColor(
        colorSpace: sRGB,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255.0,
            CGFloat((hex >> 8) & 0xFF) / 255.0,
            CGFloat(hex & 0xFF) / 255.0,
            alpha
        ]
    )!
}

func makeBitmap(width: Int, height: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: width, height: height)
    return rep
}

func makeSquirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
    // 苹果连续曲率圆角近似（与 macOS Big Sur+ 图标规范一致）
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    let cgPath = CGMutablePath()
    var pts = [NSPoint](repeating: .zero, count: 3)
    for i in 0..<path.elementCount {
        switch path.element(at: i, associatedPoints: &pts) {
        case .moveTo: cgPath.move(to: pts[0])
        case .lineTo: cgPath.addLine(to: pts[0])
        case .curveTo, .cubicCurveTo: cgPath.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
        case .quadraticCurveTo: cgPath.addQuadCurve(to: pts[1], control: pts[0])
        case .closePath: cgPath.closeSubpath()
        @unknown default: break
        }
    }
    return cgPath
}

/// 生成带圆润尖角的弯月路径（坐标系为 CG 坐标：原点左下，y 向上）
/// 利用外圆与内圆的交点，在两处交点用切向圆弧平滑收圆，既几何精确又温润柔和
func makeRoundedCrescentPath(
    outerCenter: CGPoint,
    outerRadius: CGFloat,
    innerCenter: CGPoint,
    innerRadius: CGFloat,
    tipRadius: CGFloat
) -> CGPath {
    // 计算外圆与内圆两个交点
    let dx = innerCenter.x - outerCenter.x
    let dy = innerCenter.y - outerCenter.y
    let d = hypot(dx, dy)
    let baseAngle = atan2(dy, dx)

    // 为了在两尖角处填入半径为 tipRadius 的圆弧：
    // 圆角圆心到外圆心距离 = outerRadius - tipRadius（内切于外圆）
    // 圆角圆心到内圆心距离 = innerRadius + tipRadius（外切于内圆）
    let rOut = outerRadius - tipRadius
    let rIn = innerRadius + tipRadius

    let cosAlpha = max(-1.0, min(1.0, (rOut * rOut + d * d - rIn * rIn) / (2.0 * rOut * d)))
    let alpha = acos(cosAlpha)

    // 两个圆角圆心位置（相对于外圆心）
    let c1Angle = baseAngle + alpha
    let c2Angle = baseAngle - alpha
    let c1 = CGPoint(x: outerCenter.x + rOut * cos(c1Angle), y: outerCenter.y + rOut * sin(c1Angle))
    let c2 = CGPoint(x: outerCenter.x + rOut * cos(c2Angle), y: outerCenter.y + rOut * sin(c2Angle))

    // 从内圆心指向两个圆角圆心的角度
    let inToC1 = atan2(c1.y - innerCenter.y, c1.x - innerCenter.x)
    let inToC2 = atan2(c2.y - innerCenter.y, c2.x - innerCenter.x)

    let path = CGMutablePath()

    // 1. 外圆大弧：从 c1 外切点 逆时针（绕过弯月背部）走到 c2 外切点
    // 注意：baseAngle 是指向内圆（开口方向），所以 c1Angle 到 c2Angle 的大弧（clockwise = false）正好经过月亮饱满的背面！
    path.addArc(
        center: outerCenter,
        radius: outerRadius,
        startAngle: c1Angle,
        endAngle: c2Angle,
        clockwise: false
    )

    // 2. 下/右尖角圆弧（围绕 c2）：从外圆切点 (c2Angle) 逆时针绕到内圆切点 (inToC2 + pi)
    path.addArc(
        center: c2,
        radius: tipRadius,
        startAngle: c2Angle,
        endAngle: inToC2 + .pi,
        clockwise: false
    )

    // 3. 内圆凹弧：从 c2 内切点 (inToC2) 顺时针走回 c1 内切点 (inToC1)
    path.addArc(
        center: innerCenter,
        radius: innerRadius,
        startAngle: inToC2,
        endAngle: inToC1,
        clockwise: true
    )

    // 4. 上/左尖角圆弧（围绕 c1）：从内圆切点 (inToC1 + pi) 逆时针绕回外圆切点 (c1Angle)
    path.addArc(
        center: c1,
        radius: tipRadius,
        startAngle: inToC1 + .pi,
        endAngle: c1Angle,
        clockwise: false
    )

    path.closeSubpath()
    return path
}

/// 绘制海印同款柔光多彩渐变（蓝青 → 薄荷绿 → 暖金 → 珊瑚粉橙，中心透柔光）
func drawHaiyinSoftMesh(in ctx: CGContext, bounds: CGRect, variant: MoonStyle) {
    // 1. 柔和底色渐变（饱和度对齐海印四角星，Dock 缩小依然通透明亮）
    let baseGradient: CGGradient
    let startPt: CGPoint
    let endPt: CGPoint
    switch variant {
    case .a, .b:
        baseGradient = CGGradient(
            colorsSpace: sRGB,
            colors: [srgb(0x55A7F6), srgb(0x7FD4C0), srgb(0xFCCE74), srgb(0xF68077)] as CFArray,
            locations: [0.0, 0.35, 0.68, 1.0]
        )!
        startPt = CGPoint(x: bounds.minX, y: bounds.maxY)
        endPt = CGPoint(x: bounds.maxX, y: bounds.minY)
    case .c:
        baseGradient = CGGradient(
            colorsSpace: sRGB,
            colors: [srgb(0x58A8F6), srgb(0x82D6BC), srgb(0xFCD276), srgb(0xF68579)] as CFArray,
            locations: [0.0, 0.34, 0.68, 1.0]
        )!
        startPt = CGPoint(x: bounds.minX, y: bounds.midY + bounds.height * 0.2)
        endPt = CGPoint(x: bounds.maxX, y: bounds.midY - bounds.height * 0.1)
    }
    ctx.drawLinearGradient(
        baseGradient,
        start: startPt,
        end: endPt,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // 2. 多点径向柔光色团（还原海印图标的磨砂玉光质感）
    func paintBlob(relX: CGFloat, relY: CGFloat, relR: CGFloat, hex: UInt32, peakAlpha: CGFloat) {
        let center = CGPoint(
            x: bounds.minX + bounds.width * relX,
            y: bounds.minY + bounds.height * relY
        )
        let radius = max(bounds.width, bounds.height) * relR
        let g = CGGradient(
            colorsSpace: sRGB,
            colors: [srgb(hex, peakAlpha), srgb(hex, peakAlpha * 0.45), srgb(hex, 0.0)] as CFArray,
            locations: [0.0, 0.52, 1.0]
        )!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    switch variant {
    case .a, .b:
        // 左上清亮天蓝
        paintBlob(relX: 0.24, relY: 0.78, relR: 0.62, hex: 0x4E9FF6, peakAlpha: 0.94)
        // 顶部湖青绿
        paintBlob(relX: 0.44, relY: 0.94, relR: 0.48, hex: 0x76CEC6, peakAlpha: 0.80)
        // 左侧/左下薄荷柔绿
        paintBlob(relX: 0.14, relY: 0.30, relR: 0.58, hex: 0x85DBB3, peakAlpha: 0.90)
        // 中下部暖杏金黄
        paintBlob(relX: 0.56, relY: 0.16, relR: 0.56, hex: 0xFDCE73, peakAlpha: 0.90)
        // 右侧蜜桃暖橙
        paintBlob(relX: 0.88, relY: 0.42, relR: 0.56, hex: 0xF8A46E, peakAlpha: 0.90)
        // 右下珊瑚柔粉红
        paintBlob(relX: 0.78, relY: 0.16, relR: 0.54, hex: 0xF77E78, peakAlpha: 0.92)
        // 月腹柔白高光（像海印中心那一点温润透亮）
        paintBlob(relX: 0.42, relY: 0.46, relR: 0.34, hex: 0xFFFDF7, peakAlpha: 0.42)
    case .c:
        // 左上/左端晴空蓝
        paintBlob(relX: 0.14, relY: 0.74, relR: 0.58, hex: 0x52A2F6, peakAlpha: 0.94)
        // 左下薄荷绿
        paintBlob(relX: 0.30, relY: 0.20, relR: 0.54, hex: 0x84DBB5, peakAlpha: 0.90)
        // 中下暖金杏
        paintBlob(relX: 0.60, relY: 0.16, relR: 0.54, hex: 0xFDCE72, peakAlpha: 0.90)
        // 右侧珊瑚粉橙
        paintBlob(relX: 0.86, relY: 0.48, relR: 0.56, hex: 0xF78579, peakAlpha: 0.92)
        // 右上暖阳金橙
        paintBlob(relX: 0.84, relY: 0.84, relR: 0.48, hex: 0xFBB974, peakAlpha: 0.86)
        // 船腹中央微透柔白光
        paintBlob(relX: 0.48, relY: 0.34, relR: 0.32, hex: 0xFFFDF8, peakAlpha: 0.40)
    }
}

func renderIcon(style: MoonStyle) -> NSBitmapImageRep {
    let rep = makeBitmap(width: Int(canvasSize), height: Int(canvasSize))
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.clear(CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize))

    // 1. 白底圆角方块（与海印完全一致：824×824 居中、圆角 185、柔和投影）
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let radius: CGFloat = 185
    let tilePath = makeSquirclePath(in: tile, radius: radius)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: srgb(0x000000, 0.18))
    ctx.addPath(tilePath)
    ctx.setFillColor(srgb(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. 极浅灰白渐变底 + 细微高光边界
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    let tileBg = CGGradient(
        colorsSpace: sRGB,
        colors: [srgb(0xFFFFFF), srgb(0xF9FAFC)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        tileBg,
        start: CGPoint(x: tile.midX, y: tile.maxY),
        end: CGPoint(x: tile.midX, y: tile.minY),
        options: []
    )

    // 3. 按候选方案构建弯月几何
    let moonPath: CGPath
    var extraStarPath: CGPath? = nil

    switch style {
    case .a:
        // 候选 A · 新月净明：饱满稳重的弯月，开口朝右上 32°，视觉居中微调
        let outerCenter = CGPoint(x: 526, y: 500)
        let outerR: CGFloat = 258
        let offsetAngle: CGFloat = 32 * .pi / 180
        let offsetDist: CGFloat = 136
        let innerCenter = CGPoint(
            x: outerCenter.x + offsetDist * cos(offsetAngle),
            y: outerCenter.y + offsetDist * sin(offsetAngle)
        )
        let innerR: CGFloat = 216
        moonPath = makeRoundedCrescentPath(
            outerCenter: outerCenter,
            outerRadius: outerR,
            innerCenter: innerCenter,
            innerRadius: innerR,
            tipRadius: 20
        )

    case .b:
        // 候选 B · 抱月含光：圆融丰盈的弯月 + 怀抱处一颗小巧圆润的四角柔星（呼应指月与海印）
        let outerCenter = CGPoint(x: 508, y: 496)
        let outerR: CGFloat = 252
        let offsetAngle: CGFloat = 38 * .pi / 180
        let offsetDist: CGFloat = 132
        let innerCenter = CGPoint(
            x: outerCenter.x + offsetDist * cos(offsetAngle),
            y: outerCenter.y + offsetDist * sin(offsetAngle)
        )
        let innerR: CGFloat = 204
        moonPath = makeRoundedCrescentPath(
            outerCenter: outerCenter,
            outerRadius: outerR,
            innerCenter: innerCenter,
            innerRadius: innerR,
            tipRadius: 22
        )

        // 怀中微星：圆润柔和的迷你四角星（与海印星形呼应，但克制精巧）
        let sc = CGPoint(x: 616, y: 604)
        let rOuter: CGFloat = 62
        let rCtrl: CGFloat = 14
        let star = CGMutablePath()
        let tips = [
            CGPoint(x: sc.x, y: sc.y + rOuter),
            CGPoint(x: sc.x + rOuter, y: sc.y),
            CGPoint(x: sc.x, y: sc.y - rOuter),
            CGPoint(x: sc.x - rOuter, y: sc.y)
        ]
        let ctrl = [
            CGPoint(x: sc.x + rCtrl, y: sc.y + rCtrl),
            CGPoint(x: sc.x + rCtrl, y: sc.y - rCtrl),
            CGPoint(x: sc.x - rCtrl, y: sc.y - rCtrl),
            CGPoint(x: sc.x - rCtrl, y: sc.y + rCtrl)
        ]
        // 先画圆润四角星：用四个角圆过渡
        let tipR: CGFloat = 10
        star.move(to: CGPoint(x: tips[0].x + tipR * 0.55, y: tips[0].y - tipR))
        for i in 0..<4 {
            let next = (i + 1) % 4
            let pIn: CGPoint
            let pOut: CGPoint
            switch next {
            case 1:
                pIn = CGPoint(x: tips[1].x - tipR, y: tips[1].y + tipR * 0.55)
                pOut = CGPoint(x: tips[1].x - tipR, y: tips[1].y - tipR * 0.55)
            case 2:
                pIn = CGPoint(x: tips[2].x + tipR * 0.55, y: tips[2].y + tipR)
                pOut = CGPoint(x: tips[2].x - tipR * 0.55, y: tips[2].y + tipR)
            case 3:
                pIn = CGPoint(x: tips[3].x + tipR, y: tips[3].y - tipR * 0.55)
                pOut = CGPoint(x: tips[3].x + tipR, y: tips[3].y + tipR * 0.55)
            default:
                pIn = CGPoint(x: tips[0].x - tipR * 0.55, y: tips[0].y - tipR)
                pOut = CGPoint(x: tips[0].x + tipR * 0.55, y: tips[0].y - tipR)
            }
            star.addQuadCurve(to: pIn, control: ctrl[i])
            star.addQuadCurve(to: pOut, control: tips[next])
        }
        star.closeSubpath()
        extraStarPath = star

    case .c:
        // 候选 C · 仰月静舟：如一叶轻舟平卧微仰的一弯月（开口朝正上微偏右 76°），既像仰月又像展卷静读
        let outerCenter = CGPoint(x: 512, y: 556)
        let outerR: CGFloat = 270
        let offsetAngle: CGFloat = 76 * .pi / 180
        let offsetDist: CGFloat = 142
        let innerCenter = CGPoint(
            x: outerCenter.x + offsetDist * cos(offsetAngle),
            y: outerCenter.y + offsetDist * sin(offsetAngle)
        )
        let innerR: CGFloat = 228
        moonPath = makeRoundedCrescentPath(
            outerCenter: outerCenter,
            outerRadius: outerR,
            innerCenter: innerCenter,
            innerRadius: innerR,
            tipRadius: 21
        )
    }

    // 计算整体图形包围盒，用于精准居中到 1024×1024 画布
    let combined = CGMutablePath()
    combined.addPath(moonPath)
    if let star = extraStarPath {
        combined.addPath(star)
    }
    let rawBounds = combined.boundingBoxOfPath
    let shiftX = (canvasSize / 2.0) - rawBounds.midX
    let shiftY = (canvasSize / 2.0) - rawBounds.midY
    var centerTx = CGAffineTransform(translationX: shiftX, y: shiftY)
    let centeredMoon = moonPath.copy(using: &centerTx)!
    let centeredStar = extraStarPath?.copy(using: &centerTx)
    let centeredCombined = combined.copy(using: &centerTx)!
    let moonBounds = centeredMoon.boundingBoxOfPath

    // 4. 在月形下方铺一层极轻的彩色氛围晕（非常克制，增添呼吸感）
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 22, color: srgb(0x7DA8C4, 0.14))
    ctx.addPath(centeredCombined)
    ctx.setFillColor(srgb(0xFFFFFF, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 5. 裁切月形，填入海印同款柔光多彩渐变
    ctx.saveGState()
    ctx.addPath(centeredMoon)
    ctx.clip()
    drawHaiyinSoftMesh(in: ctx, bounds: moonBounds, variant: style)
    ctx.restoreGState()

    // 5b. 候选 B 的怀中微星：单独铺明亮清透的暖金→蜜桃柔光，避免落入冷暖交界发灰
    if let star = centeredStar {
        let sb = star.boundingBoxOfPath
        ctx.saveGState()
        ctx.addPath(star)
        ctx.clip()
        let starGrad = CGGradient(
            colorsSpace: sRGB,
            colors: [srgb(0xFFE07D), srgb(0xFBB06C), srgb(0xF7877A)] as CFArray,
            locations: [0.0, 0.55, 1.0]
        )!
        ctx.drawLinearGradient(
            starGrad,
            start: CGPoint(x: sb.minX, y: sb.maxY),
            end: CGPoint(x: sb.maxX, y: sb.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        let shineCenter = CGPoint(x: sb.midX, y: sb.midY)
        let shineGrad = CGGradient(
            colorsSpace: sRGB,
            colors: [srgb(0xFFFDF2, 0.55), srgb(0xFFFDF2, 0.0)] as CFArray,
            locations: [0.0, 1.0]
        )!
        ctx.drawRadialGradient(
            shineGrad,
            startCenter: shineCenter,
            startRadius: 0,
            endCenter: shineCenter,
            endRadius: sb.width * 0.45,
            options: []
        )
        ctx.restoreGState()
    }

    // 6. 极淡的白底外轮廓细线（白底背景也能看出圆角边界）
    ctx.saveGState()
    let rimRect = tile.insetBy(dx: 1, dy: 1)
    let rimPath = makeSquirclePath(in: rimRect, radius: radius - 1)
    ctx.addPath(rimPath)
    ctx.setLineWidth(2.0)
    ctx.setStrokeColor(srgb(0x000000, 0.06))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // end tile clip
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "MoonIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "PNG 编码失败"])
    }
    try data.write(to: url)
}

func resize(_ source: NSImage, pixels: Int) -> NSBitmapImageRep {
    let rep = makeBitmap(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    nsCtx.imageInterpolation = .high
    NSGraphicsContext.current = nsCtx
    source.draw(
        in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
        from: NSRect(origin: .zero, size: source.size),
        operation: .copy,
        fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func drawCenteredText(
    _ text: String,
    at center: CGPoint,
    font: NSFont,
    color: NSColor
) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let size = str.size()
    str.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
}

func renderCompareSheet(candidates: [(MoonStyle, NSImage)], outURL: URL) throws {
    let width = 1680
    let height = 980
    let rep = makeBitmap(width: width, height: height)

    let haiyinPath = NSString(string: "~/Code/agent-desk/app/icon_1024.png").expandingTildeInPath
    let haiyinImage = NSImage(contentsOfFile: haiyinPath)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    nsCtx.imageInterpolation = .high
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    // 整体柔和浅灰背景
    ctx.setFillColor(srgb(0xF3F4F6))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    // 顶部标题
    drawCenteredText(
        "指月（Zhiyue）白底弯月图标 · 3 个候选与海印对比",
        at: CGPoint(x: CGFloat(width) / 2, y: CGFloat(height) - 52),
        font: NSFont.systemFont(ofSize: 28, weight: .semibold),
        color: NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.16, alpha: 1.0)
    )
    drawCenteredText(
        "上排：大尺寸细节与家族风格对照　·　下排：浅色与暗夜 Dock（56pt）实寸效果",
        at: CGPoint(x: CGFloat(width) / 2, y: CGFloat(height) - 92),
        font: NSFont.systemFont(ofSize: 16, weight: .regular),
        color: NSColor(calibratedRed: 0.42, green: 0.45, blue: 0.50, alpha: 1.0)
    )

    // 4 列：海印参照 + A + B + C
    var items: [(title: String, sub: String, image: NSImage)] = []
    if let h = haiyinImage {
        items.append(("海印（风格参照）", "白底圆角 + 柔光四角星", h))
    }
    for (style, img) in candidates {
        items.append((style.title, style.subtitle, img))
    }

    let cardW: CGFloat = 360
    let cardH: CGFloat = 450
    let gap: CGFloat = 32
    let totalW = CGFloat(items.count) * cardW + CGFloat(items.count - 1) * gap
    let startX = (CGFloat(width) - totalW) / 2.0
    let cardY: CGFloat = 385

    for (idx, item) in items.enumerated() {
        let x = startX + CGFloat(idx) * (cardW + gap)
        let cardRect = CGRect(x: x, y: cardY, width: cardW, height: cardH)
        let cardPath = makeSquirclePath(in: cardRect, radius: 24)

        // 卡片底色：参照卡片用极淡米灰区分，候选卡片纯白
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 16, color: srgb(0x000000, 0.06))
        ctx.addPath(cardPath)
        ctx.setFillColor(idx == 0 ? srgb(0xEAECEF) : srgb(0xFFFFFF))
        ctx.fillPath()
        ctx.restoreGState()

        // 大图标 270×270
        let iconSize: CGFloat = 270
        let iconRect = NSRect(
            x: x + (cardW - iconSize) / 2,
            y: cardY + 145,
            width: iconSize,
            height: iconSize
        )
        item.image.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)

        // 标题与副标
        drawCenteredText(
            item.title,
            at: CGPoint(x: x + cardW / 2, y: cardY + 95),
            font: NSFont.systemFont(ofSize: 20, weight: .semibold),
            color: NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.16, alpha: 1.0)
        )
        drawCenteredText(
            item.sub,
            at: CGPoint(x: x + cardW / 2, y: cardY + 58),
            font: NSFont.systemFont(ofSize: 14, weight: .regular),
            color: NSColor(calibratedRed: 0.44, green: 0.47, blue: 0.52, alpha: 1.0)
        )
    }

    // 底部：左右两个模拟 Dock（浅色桌面 / 暗夜桌面），每个里并排放 海印 · A · B · C（实际小尺寸）
    func drawDockPreview(in rect: CGRect, isDark: Bool, label: String) {
        let bgPath = makeSquirclePath(in: rect, radius: 24)
        ctx.saveGState()
        ctx.addPath(bgPath)
        ctx.clip()

        let grad = CGGradient(
            colorsSpace: sRGB,
            colors: (isDark
                ? [srgb(0x1C2029), srgb(0x111318)]
                : [srgb(0xDCE8F7), srgb(0xEAF0F6)]) as CFArray,
            locations: [0.0, 1.0]
        )!
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
        ctx.restoreGState()

        // 标签
        drawCenteredText(
            label,
            at: CGPoint(x: rect.midX, y: rect.maxY - 36),
            font: NSFont.systemFont(ofSize: 15, weight: .medium),
            color: isDark
                ? NSColor(calibratedWhite: 0.82, alpha: 1.0)
                : NSColor(calibratedRed: 0.22, green: 0.27, blue: 0.34, alpha: 1.0)
        )

        // 模拟 Dock 玻璃胶囊条（56pt @2x = 112px 高清展示）
        let dockW: CGFloat = 560
        let dockH: CGFloat = 148
        let dockRect = CGRect(
            x: rect.midX - dockW / 2,
            y: rect.minY + 62,
            width: dockW,
            height: dockH
        )
        let dockPath = makeSquirclePath(in: dockRect, radius: 34)
        ctx.saveGState()
        ctx.addPath(dockPath)
        ctx.setFillColor(isDark ? srgb(0x2B303C, 0.78) : srgb(0xFFFFFF, 0.62))
        ctx.fillPath()
        ctx.addPath(dockPath)
        ctx.setLineWidth(1.5)
        ctx.setStrokeColor(isDark ? srgb(0xFFFFFF, 0.14) : srgb(0xFFFFFF, 0.80))
        ctx.strokePath()
        ctx.restoreGState()

        let dockIconSize: CGFloat = 104
        let dockGap: CGFloat = 24
        let iconsW = CGFloat(items.count) * dockIconSize + CGFloat(items.count - 1) * dockGap
        let iconStartX = dockRect.midX - iconsW / 2
        let shortLabels = ["海印", "候选 A", "候选 B", "候选 C"]
        for (i, item) in items.enumerated() {
            let ix = iconStartX + CGFloat(i) * (dockIconSize + dockGap)
            let iy = dockRect.midY - dockIconSize / 2
            item.image.draw(
                in: NSRect(x: ix, y: iy, width: dockIconSize, height: dockIconSize),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            let tag = i < shortLabels.count ? shortLabels[i] : item.title
            drawCenteredText(
                tag,
                at: CGPoint(x: ix + dockIconSize / 2, y: dockRect.minY - 22),
                font: NSFont.systemFont(ofSize: 13, weight: .medium),
                color: isDark
                    ? NSColor(calibratedWhite: 0.72, alpha: 1.0)
                    : NSColor(calibratedRed: 0.30, green: 0.34, blue: 0.40, alpha: 1.0)
            )
        }
    }

    let dockBoxW: CGFloat = 752
    let dockBoxH: CGFloat = 285
    let dockBoxGap: CGFloat = 32
    let dockStartX = (CGFloat(width) - (dockBoxW * 2 + dockBoxGap)) / 2
    drawDockPreview(
        in: CGRect(x: dockStartX, y: 54, width: dockBoxW, height: dockBoxH),
        isDark: false,
        label: "浅色桌面 Dock 效果"
    )
    drawDockPreview(
        in: CGRect(x: dockStartX + dockBoxW + dockBoxGap, y: 54, width: dockBoxW, height: dockBoxH),
        isDark: true,
        label: "暗夜桌面 Dock 效果"
    )

    NSGraphicsContext.restoreGraphicsState()
    try savePNG(rep, to: outURL)
}

func applyToMacOSAppIcon(style: MoonStyle, rootDir: URL) throws {
    let iconsetDir = rootDir.appendingPathComponent("Zhiyue/Assets.xcassets/AppIcon.appiconset")
    let masterRep = renderIcon(style: style)
    let masterImage = NSImage(size: NSSize(width: canvasSize, height: canvasSize))
    masterImage.addRepresentation(masterRep)

    let specs: [(filename: String, size: String, scale: String, pixels: Int)] = [
        ("icon_16x16.png", "16x16", "1x", 16),
        ("icon_16x16@2x.png", "16x16", "2x", 32),
        ("icon_32x32.png", "32x32", "1x", 32),
        ("icon_32x32@2x.png", "32x32", "2x", 64),
        ("icon_128x128.png", "128x128", "1x", 128),
        ("icon_128x128@2x.png", "128x128", "2x", 256),
        ("icon_256x256.png", "256x256", "1x", 256),
        ("icon_256x256@2x.png", "256x256", "2x", 512),
        ("icon_512x512.png", "512x512", "1x", 512),
        ("icon_512x512@2x.png", "512x512", "2x", 1024)
    ]

    try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    var imagesJSON: [[String: String]] = []
    for spec in specs {
        let rep = spec.pixels == 1024 ? masterRep : resize(masterImage, pixels: spec.pixels)
        try savePNG(rep, to: iconsetDir.appendingPathComponent(spec.filename))
        imagesJSON.append([
            "filename": spec.filename,
            "idiom": "mac",
            "scale": spec.scale,
            "size": spec.size
        ])
    }

    let contents: [String: Any] = [
        "images": imagesJSON,
        "info": ["author": "xcode", "version": 1]
    ]
    let jsonData = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    try jsonData.write(to: iconsetDir.appendingPathComponent("Contents.json"))
    print("已按方案 \(style.rawValue.uppercased()) 生成全部 10 个 macOS AppIcon 尺寸到 \(iconsetDir.path)")
}

/// 生成标准多分辨率 Windows ICO（内嵌 16/24/32/48/64/128/256 的 PNG 帧）
func buildWindowsICO(from masterImage: NSImage) -> Data {
    let icoSizes = [16, 24, 32, 48, 64, 128, 256]
    var pngFrames: [(size: Int, data: Data)] = []
    for px in icoSizes {
        let rep = resize(masterImage, pixels: px)
        if let data = rep.representation(using: .png, properties: [:]) {
            pngFrames.append((px, data))
        }
    }

    var icoData = Data()
    func appendUInt16LE(_ v: UInt16) {
        var le = v.littleEndian
        icoData.append(Data(bytes: &le, count: 2))
    }
    func appendUInt32LE(_ v: UInt32) {
        var le = v.littleEndian
        icoData.append(Data(bytes: &le, count: 4))
    }

    // ICONDIR 头（6 字节）
    appendUInt16LE(0) // reserved
    appendUInt16LE(1) // type = 1 (ICO)
    appendUInt16LE(UInt16(pngFrames.count))

    var offset = UInt32(6 + 16 * pngFrames.count)
    for frame in pngFrames {
        let dimByte: UInt8 = frame.size >= 256 ? 0 : UInt8(frame.size)
        icoData.append(dimByte)          // width
        icoData.append(dimByte)          // height
        icoData.append(0)                // color palette count
        icoData.append(0)                // reserved
        appendUInt16LE(1)                // color planes
        appendUInt16LE(32)               // bits per pixel
        appendUInt32LE(UInt32(frame.data.count))
        appendUInt32LE(offset)
        offset += UInt32(frame.data.count)
    }
    for frame in pngFrames {
        icoData.append(frame.data)
    }
    return icoData
}

/// 生成文档图标与 Windows 应用图标（多分辨率 ICO + 欢迎页 PNG）
func applyToDocsAndWindows(style: MoonStyle, rootDir: URL) throws {
    let masterRep = renderIcon(style: style)
    let masterImage = NSImage(size: NSSize(width: canvasSize, height: canvasSize))
    masterImage.addRepresentation(masterRep)

    // 1. docs/icon.png（512×512，五种语言 README 共用）
    let docsDir = rootDir.appendingPathComponent("docs")
    try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
    let docsIconURL = docsDir.appendingPathComponent("icon.png")
    try savePNG(resize(masterImage, pixels: 512), to: docsIconURL)
    print("已生成文档图标 \(docsIconURL.path) (512×512)")

    // 2. Windows 应用图标（多分辨率 ICO + 欢迎页与关于页用的 256×256 PNG）
    let winAssetsDir = rootDir.appendingPathComponent("windows/Assets")
    try FileManager.default.createDirectory(at: winAssetsDir, withIntermediateDirectories: true)
    try buildWindowsICO(from: masterImage).write(to: winAssetsDir.appendingPathComponent("icon.ico"))
    try savePNG(resize(masterImage, pixels: 256), to: winAssetsDir.appendingPathComponent("icon.png"))
    print("已生成 Windows 应用图标（ICO + PNG）到 \(winAssetsDir.path)")
}

// MARK: - CLI 入口

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--candidates" {
    let rawOut = args.count > 1 ? args[1] : "~/Documents/海印/zhiyue/shots/T62"
    let outDir = URL(fileURLWithPath: NSString(string: rawOut).expandingTildeInPath)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    var images: [(MoonStyle, NSImage)] = []
    for style in MoonStyle.allCases {
        let rep = renderIcon(style: style)
        let outFile = outDir.appendingPathComponent(style.filename)
        try savePNG(rep, to: outFile)
        print("已生成 \(outFile.path)")
        let img = NSImage(size: NSSize(width: canvasSize, height: canvasSize))
        img.addRepresentation(rep)
        images.append((style, img))
    }

    let compareURL = outDir.appendingPathComponent("icon_candidates_compare.png")
    try renderCompareSheet(candidates: images, outURL: compareURL)
    print("已生成并排对比图 \(compareURL.path)")
} else if args.first == "--apply", args.count >= 2, let style = MoonStyle(rawValue: args[1].lowercased()) {
    let rootPath = args.count >= 3 ? args[2] : FileManager.default.currentDirectoryPath
    try applyToMacOSAppIcon(style: style, rootDir: URL(fileURLWithPath: rootPath))
} else if args.first == "--apply-all", args.count >= 2, let style = MoonStyle(rawValue: args[1].lowercased()) {
    let rootPath = args.count >= 3 ? args[2] : FileManager.default.currentDirectoryPath
    let rootURL = URL(fileURLWithPath: rootPath)
    try applyToMacOSAppIcon(style: style, rootDir: rootURL)
    try applyToDocsAndWindows(style: style, rootDir: rootURL)
} else {
    fputs("用法：\n", stderr)
    fputs("  swift scripts/generate_moon_icon.swift --candidates <输出目录>\n", stderr)
    fputs("  swift scripts/generate_moon_icon.swift --apply <a|b|c> [仓库根目录]\n", stderr)
    fputs("  swift scripts/generate_moon_icon.swift --apply-all <a|b|c> [仓库根目录]\n", stderr)
    exit(1)
}
