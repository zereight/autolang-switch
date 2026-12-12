// Autolang 아이콘을 그려서 mac/Resources/AppIcon.icns와 assets/logo.png를 만듦.
//   swift mac/scripts/make_icon.swift [icns 경로] [logo.png 경로]
// 어두운 판 위의 형광 연두색 스위치: 왼쪽은 '가', 손잡이가 오른쪽 'A'로 넘어간 모양 (한/영 자동 전환).
// 다른 앱과 겹치지 않는 형광 연두색이라 Dock과 응용 프로그램 목록에서 바로 찾을 수 있음.
// 크기마다 벡터를 다시 그려서 작은 크기에서도 선이 뭉개지지 않게 함.
import AppKit
import CoreText

let canvas: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

// 색: 어두운 판, 형광 연두 스위치, 글자색
let plateTop = rgb(0x34343E), plateBottom = rgb(0x0C0C10)
let neonTop = rgb(0xC8FF5C), neon = rgb(0xB6FF2E), neonBottom = rgb(0x9CEB16)
let ink = rgb(0x101010)

/// macOS 아이콘처럼 모서리가 이어지는 둥근 사각형 (초타원, 지수 5)
func squircle(in rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    let cx = rect.midX, cy = rect.midY
    let steps = 360
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

/// 글자 윤곽 기준으로 center에 맞춰 그림 (폰트 여백 때문에 위아래가 어긋나는 것을 막음)
func drawGlyph(_ text: String, size: CGFloat, color: NSColor, at center: CGPoint, in ctx: CGContext) {
    let font = NSFont.systemFont(ofSize: size, weight: .black)
    let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    let line = CTLineCreateWithAttributedString(attr)
    let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.textPosition = CGPoint(x: center.x - b.midX, y: center.y - b.midY)
    CTLineDraw(line, ctx)
}

/// 현재 클리핑 영역을 rect의 위에서 아래로 칠함
func fillVertical(_ ctx: CGContext, top: NSColor, bottom: NSColor, rect: CGRect) {
    let g = CGGradient(colorsSpace: space, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
}

func draw(in ctx: CGContext) {
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let plate = squircle(in: body)

    // 어두운 판: 바깥 그림자 + 그라데이션 + 윗면 하이라이트
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(plate)
    ctx.setFillColor(plateBottom.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(plate)
    ctx.clip()
    fillVertical(ctx, top: plateTop, bottom: plateBottom, rect: body)
    let shine = CGGradient(colorsSpace: space, colors: [NSColor.white.withAlphaComponent(0.10).cgColor,
                                                        NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(shine, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY), options: [])
    ctx.restoreGState()

    // 스위치 알약: 형광 연두 + 아래로 번지는 빛
    let pill = CGRect(x: 512 - 345, y: 512 - 170, width: 690, height: 340)
    let pillPath = CGPath(roundedRect: pill, cornerWidth: 170, cornerHeight: 170, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: neon.withAlphaComponent(0.45).cgColor)
    ctx.addPath(pillPath)
    ctx.setFillColor(neon.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.clip()
    fillVertical(ctx, top: neonTop, bottom: neonBottom, rect: pill)
    ctx.restoreGState()

    // 왼쪽 '가' (한글)
    drawGlyph("가", size: 210, color: ink, at: CGPoint(x: pill.minX + 170, y: 512), in: ctx)

    // 손잡이: 오른쪽 끝으로 넘어가 있고 안에 'A' (영어)
    let knob = CGRect(x: pill.maxX - 320, y: 512 - 150, width: 300, height: 300)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: NSColor.black.withAlphaComponent(0.40).cgColor)
    ctx.setFillColor(ink.cgColor)
    ctx.fillEllipse(in: knob)
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: knob)
    ctx.clip()
    fillVertical(ctx, top: rgb(0x34343A), bottom: rgb(0x0E0E10), rect: knob)
    ctx.restoreGState()
    drawGlyph("A", size: 200, color: neon, at: CGPoint(x: knob.midX, y: 512), in: ctx)
}

func render(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    let gctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gctx
    let ctx = gctx.cgContext
    ctx.scaleBy(x: CGFloat(pixels) / canvas, y: CGFloat(pixels) / canvas)
    draw(in: ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

// 스크립트 위치(mac/scripts) 기준 기본 경로
let scriptDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let repo = scriptDir.deletingLastPathComponent().deletingLastPathComponent()
let args = CommandLine.arguments
let icnsURL = URL(fileURLWithPath: args.count > 1 ? args[1] : repo.appendingPathComponent("mac/Resources/AppIcon.icns").path)
let logoURL = URL(fileURLWithPath: args.count > 2 ? args[2] : repo.appendingPathComponent("assets/logo.png").path)

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AutolangIcon-\(getpid()).iconset")
try? FileManager.default.removeItem(at: iconset)
for base in [16, 32, 128, 256, 512] {
    try writePNG(render(pixels: base), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try writePNG(render(pixels: base * 2), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try writePNG(render(pixels: 1024), to: logoURL)

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", icnsURL.path]
try FileManager.default.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else {
    FileHandle.standardError.write(Data("iconutil failed\n".utf8))
    exit(1)
}
print("wrote \(icnsURL.path)\nwrote \(logoURL.path)")
