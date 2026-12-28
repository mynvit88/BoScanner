// Draws the app icon and writes every size Android and iOS need.
// Run from the project root: swift tool/make_icons.swift
import AppKit

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
  CGColor(colorSpace: rgb, components: [
    CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, a,
  ])!
}

func write(_ path: String, _ px: Int, opaque: Bool = false, _ draw: (CGContext) -> Void) {
  let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
  let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                    space: rgb, bitmapInfo: alpha.rawValue)!
  // All drawing uses a 1024 unit canvas with the origin at the top left.
  c.translateBy(x: 0, y: CGFloat(px))
  c.scaleBy(x: CGFloat(px) / 1024, y: -CGFloat(px) / 1024)
  draw(c)
  let url = URL(fileURLWithPath: path)
  try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
}

func background(_ c: CGContext) {
  let g = CGGradient(colorsSpace: rgb, colors: [color(0x23808A), color(0x0E3B41)] as CFArray, locations: [0, 1])!
  c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 1024, y: 1024), options: [])
}

func line(_ c: CGContext, _ pts: [(CGFloat, CGFloat)], _ width: CGFloat, _ col: CGColor) {
  c.addLines(between: pts.map { CGPoint(x: $0.0, y: $0.1) })
  c.setLineWidth(width); c.setLineCap(.round); c.setLineJoin(.round)
  c.setStrokeColor(col); c.strokePath()
}

/// Sheet, corner brackets and scan line. `mono` keeps only the silhouette for
/// Android themed icons.
func mark(_ c: CGContext, mono: Bool = false) {
  let white = color(0xFFFFFF), mint = mono ? white : color(0x5FE3C8)
  // Sheet with its top right corner folded over.
  let sheet = CGMutablePath()
  sheet.move(to: CGPoint(x: 352, y: 300))
  sheet.addArc(tangent1End: CGPoint(x: 352, y: 268), tangent2End: CGPoint(x: 384, y: 268), radius: 32)
  sheet.addLine(to: CGPoint(x: 572, y: 268))
  sheet.addLine(to: CGPoint(x: 672, y: 368))
  sheet.addArc(tangent1End: CGPoint(x: 672, y: 756), tangent2End: CGPoint(x: 640, y: 756), radius: 32)
  sheet.addArc(tangent1End: CGPoint(x: 352, y: 756), tangent2End: CGPoint(x: 352, y: 724), radius: 32)
  sheet.closeSubpath()
  c.beginTransparencyLayer(auxiliaryInfo: nil)
  c.addPath(sheet); c.setFillColor(white); c.fillPath()
  if mono { c.setBlendMode(.clear) }
  // Clearing past the sheet's edge avoids a hairline along the fold.
  let e: CGFloat = mono ? 12 : 0
  c.addLines(between: [
    CGPoint(x: 572, y: 268 - e), CGPoint(x: 572, y: 368), CGPoint(x: 672 + e, y: 368),
    CGPoint(x: 672 + e, y: 368 - e), CGPoint(x: 572 + e, y: 268 - e),
  ])
  c.closePath(); c.setFillColor(color(0xA9CDD0)); c.fillPath()
  let ink = color(0x1D5C63)
  line(c, [(424, 412), (520, 412)], 30, ink)
  line(c, [(424, 608), (600, 608)], 30, ink)
  line(c, [(424, 682), (540, 682)], 30, ink)
  // Gap that separates the scan line from the sheet.
  if mono { line(c, [(300, 512), (724, 512)], 76, white) }
  c.endTransparencyLayer()
  line(c, [(268, 512), (756, 512)], 36, mint)

  let a: CGFloat = 212, b: CGFloat = 812, l: CGFloat = 118
  for (x, dx) in [(a, l), (b, -l)] {
    for (y, dy) in [(a, l), (b, -l)] {
      line(c, [(x + dx, y), (x, y), (x, y + dy)], 44, mint)
    }
  }
}

/// Scales the mark around the centre.
func scaled(_ c: CGContext, _ k: CGFloat, _ draw: () -> Void) {
  c.saveGState()
  c.translateBy(x: 512, y: 512); c.scaleBy(x: k, y: k); c.translateBy(x: -512, y: -512)
  draw()
  c.restoreGState()
}

// iOS: square and opaque, the system rounds the corners.
let set = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
let json = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "\(set)/Contents.json"))) as! [String: Any]
for i in json["images"] as! [[String: String]] {
  guard let name = i["filename"] else { continue }
  let points = Double(i["size"]!.split(separator: "x")[0])!
  let px = Int((points * Double(i["scale"]!.dropLast())!).rounded())
  write("\(set)/\(name)", px, opaque: true) { c in background(c); mark(c) }
}

// Android: adaptive layers are 108 dp with a 66 dp safe circle.
let res = "android/app/src/main/res"
for (density, k) in [("mdpi", 1.0), ("hdpi", 1.5), ("xhdpi", 2.0), ("xxhdpi", 3.0), ("xxxhdpi", 4.0)] {
  let dir = "\(res)/mipmap-\(density)"
  write("\(dir)/ic_launcher.png", Int(48 * k)) { c in
    c.addPath(CGPath(roundedRect: CGRect(x: 40, y: 40, width: 944, height: 944), cornerWidth: 210, cornerHeight: 210, transform: nil))
    c.clip()
    background(c)
    scaled(c, 0.92) { mark(c) }
  }
  write("\(dir)/ic_launcher_background.png", Int(108 * k), opaque: true, background)
  write("\(dir)/ic_launcher_foreground.png", Int(108 * k)) { c in scaled(c, 0.7) { mark(c) } }
  write("\(dir)/ic_launcher_monochrome.png", Int(108 * k)) { c in scaled(c, 0.7) { mark(c, mono: true) } }
}
// Play Store listing.
write("assets/store/icon_512.png", 512, opaque: true) { c in background(c); mark(c) }
