// Rasterizes SVG files to PNG on macOS 10.15, where NSImage/ImageIO cannot read SVG.
// Pipeline per file: read the SVG text, swap `currentColor` for black (QuickLook
// renders it white — invisible on the white padding it adds anyway), render with
// `qlmanage -t` (WebKit-backed, handles gradients), then key the QuickLook
// background out, crop to the artwork and rescale it to fill the canvas, so the
// result works as a template/tintable image whatever size QuickLook drew it at.
//
// Usage: swift svg2png.swift <size-px> <outDir> <file.svg> [more.svg ...]
// Output: <outDir>/<stem>.png for every input. Exit 0 on full success, 2 if some
// file failed, 1 if nothing rendered.
import AppKit
import CoreGraphics
import ImageIO
import Foundation

let args = CommandLine.arguments
guard args.count >= 4, let size = Int(args[1]), !args[2].isEmpty else {
    FileHandle.standardError.write("usage: svg2png.swift <size-px> <outDir> <file.svg> [...]\n".data(using: .utf8)!)
    exit(1)
}
let outDir = args[2]
let inputs = Array(args[3...])
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("svg2png-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }

// 1) preprocess: currentColor -> black; stage under their real stems
var staged: [(stem: String, svg: URL, png: URL)] = []
for path in inputs {
    let src = URL(fileURLWithPath: path)
    guard var svg = try? String(contentsOf: src, encoding: .utf8) else {
        FileHandle.standardError.write("svg2png: cannot read \(path)\n".data(using: .utf8)!)
        continue
    }
    svg = svg.replacingOccurrences(of: "currentColor", with: "black")
    // QuickLook on 10.15 draws an SVG with explicit width/height at a small fraction
    // of its size instead of scaling it to -s (a 24-unit icon arrives as 3-9 px of
    // art); without those attributes it scales the viewBox to fill, like it does for
    // the logo. Drop the two attributes from the root tag so the art arrives sharp.
    if let close = svg.firstIndex(of: ">") {
        let head = String(svg[svg.startIndex..<close])
        let body = String(svg[close...])
        let attrs = try! NSRegularExpression(pattern: "\\s(?:width|height)=\"[^\"]*\"", options: .caseInsensitive)
        svg = attrs.stringByReplacingMatches(in: head, range: NSRange(head.startIndex..., in: head), withTemplate: "") + body
    }
    let stem = src.deletingPathExtension().lastPathComponent
    let stagedURL = tmp.appendingPathComponent("\(stem).svg")
    try! svg.write(to: stagedURL, atomically: true, encoding: .utf8)
    staged.append((stem: stem, svg: stagedURL, png: tmp.appendingPathComponent("\(stem).svg.png")))
}
guard !staged.isEmpty else { exit(1) }

// 2) render with QuickLook (one batch call)
let ql = Process()
ql.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
ql.arguments = ["-t", "-s", String(size), "-o", tmp.path] + staged.map { $0.svg.path }
ql.standardError = FileHandle.nullDevice
try! ql.run()
ql.waitUntilExit()

// 3) key the QuickLook background out, crop to the artwork, rescale to the canvas,
//    write <outDir>/<stem>.png
func keyAndWrite(_ pngURL: URL, to outURL: URL, size: Int) -> Bool {
    guard let src = CGImageSourceCreateWithURL(pngURL as CFURL, nil),
          let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return false }
    let w = cg.width, h = cg.height
    guard w > 0, h > 0 else { return false }
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let space = CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: space, bitmapInfo: info) else { return false }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    // QuickLook's padding is not one flat white on 10.15: icon thumbnails carry a
    // light gradient (about 230 at the border to 255 inside), so a fixed white
    // threshold leaves a translucent veil over the whole canvas. The border ring
    // tells the two cases apart — flat padding (the logo's) keeps the old white
    // ramp, a gradient one keys against its darkest background luminance.
    // Coloured art (the logo's bolt) is kept as-is by saturation instead.
    var ring: [Int] = []
    var lums: [Int] = []
    lums.reserveCapacity(w * h)
    for y in 0..<h {
        for x in 0..<w {
            let i = (y * w + x) * 4
            let lum = (Int(buf[i]) + Int(buf[i + 1]) + Int(buf[i + 2])) / 3
            lums.append(lum)
            if x < 2 || y < 2 || x >= w - 2 || y >= h - 2 { ring.append(lum) }
        }
    }
    ring.sort()
    lums.sort()
    // the darkest background luminance: the 5th percentile of all pixels — the art
    // is a small share of an icon canvas, and a bgMin below the background only
    // makes the key harder, never a veil.
    let bgMed = ring[ring.count / 2], bgMin = lums[lums.count * 5 / 100]
    let flat = ring.last! - ring.first! <= 6
    var minX = w, minY = h, maxX = -1, maxY = -1
    for y in 0..<h {
        for x in 0..<w {
            let i = (y * w + x) * 4
            let r = Int(buf[i]), g = Int(buf[i + 1]), b = Int(buf[i + 2])
            let lum = (r + g + b) / 3
            let coloured = max(r, g, b) - min(r, g, b) > 60
            let a: Int
            if coloured {
                a = 255
            } else if flat {
                a = lum >= 250 ? 0 : (lum > 200 ? (250 - lum) * 5 : 255)
            } else {
                a = max(0, min(255, (bgMin - lum) * 255 / max(bgMin, 1)))
            }
            if a > 8 {
                minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
            }
            guard a > 8 else { buf[i] = 0; buf[i + 1] = 0; buf[i + 2] = 0; buf[i + 3] = 0; continue }
            if !coloured { buf[i] = 0; buf[i + 1] = 0; buf[i + 2] = 0 }
            buf[i + 3] = UInt8(a)
        }
    }
    guard maxX >= minX, maxY >= minY, maxX < w, maxY < h else { return false }
    // QuickLook draws fixed-size SVGs at their intrinsic size in the corner of the
    // canvas instead of scaling them to -s: crop to the art and rescale it to fill.
    let cw = maxX - minX + 1, ch = maxY - minY + 1
    guard let keyedCG = ctx.makeImage(),
          let cropped = keyedCG.cropping(to: CGRect(x: Double(minX), y: Double(minY), width: Double(cw), height: Double(ch)))
    else { return false }
    let scale = Double(size) / Double(max(cw, ch))
    let dw = Double(cw) * scale, dh = Double(ch) * scale
    var out = [UInt8](repeating: 0, count: size * size * 4)
    guard let outCtx = CGContext(data: &out, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                 space: space, bitmapInfo: info) else { return false }
    outCtx.interpolationQuality = .high
    outCtx.draw(cropped, in: CGRect(x: (Double(size) - dw) / 2, y: (Double(size) - dh) / 2, width: dw, height: dh))
    guard let outCG = outCtx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(outURL as CFURL, "public.png" as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(dest, outCG, nil)
    return CGImageDestinationFinalize(dest)
}

var rendered = 0
for item in staged {
    let outURL = URL(fileURLWithPath: outDir).appendingPathComponent("\(item.stem).png")
    if keyAndWrite(item.png, to: outURL, size: size) {
        rendered += 1
    } else {
        FileHandle.standardError.write("svg2png: qlmanage produced nothing usable for \(item.stem)\n".data(using: .utf8)!)
    }
}
if rendered == 0 { exit(1) }
if rendered < staged.count { exit(2) }