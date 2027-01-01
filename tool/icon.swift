// Run from the Flutter project root on macOS with swift tool/icon.swift.
import CoreGraphics
import Foundation
import ImageIO

let artwork = URL(fileURLWithPath: "tool/LeafLink-Glass.png")
guard let source = CGImageSourceCreateWithURL(artwork as CFURL, nil),
      let master = CGImageSourceCreateImageAtIndex(source, 0, nil),
      master.width == master.height, master.width >= 1024 else {
    fatalError("Expected a square PNG of at least 1024 px at \(artwork.path)")
}

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
enum Layer { case full, background, foreground }

func render(_ filename: String, _ size: Int, _ layer: Layer) throws {
    let alpha: CGImageAlphaInfo = layer == .foreground ? .premultipliedLast : .noneSkipLast
    guard let context = CGContext(data: nil, width: size, height: size,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: rgb, bitmapInfo: alpha.rawValue) else {
        fatalError("Cannot create bitmap for \(filename)")
    }
    let canvas = CGRect(x: 0, y: 0, width: size, height: size)
    if layer == .foreground {
        context.clear(canvas)
    } else {
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(canvas)
    }
    if layer != .background {
        // Center the full master on a 62 dp square within Android's 108 dp
        // adaptive layer. Both leaf tips fit inside the 66 dp safe circle.
        let margin = layer == .foreground ? CGFloat(size) * 23 / 108 : 0
        context.interpolationQuality = .high
        context.draw(master, in: canvas.insetBy(dx: margin, dy: margin))
    }

    let url = URL(fileURLWithPath: filename)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    guard let bitmap = context.makeImage(),
          let writer = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fatalError("Cannot create \(filename)")
    }
    CGImageDestinationAddImage(writer, bitmap, nil)
    precondition(CGImageDestinationFinalize(writer), "Cannot write \(filename)")
}

struct Contents: Decodable {
    struct Slot: Decodable { let size, scale, filename: String }
    let images: [Slot]
}
let ios = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
let data = try Data(contentsOf: URL(fileURLWithPath: "\(ios)/Contents.json"))
let contents = try JSONDecoder().decode(Contents.self, from: data)
var names = Set<String>()
for slot in contents.images where names.insert(slot.filename).inserted {
    let units = Double(slot.size.split(separator: "x")[0])!
    let scale = Double(slot.scale.dropLast())!
    try render("\(ios)/\(slot.filename)", Int(units * scale), .full)
}

let android = "android/app/src/main/res"
for (density, px) in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)] {
    let base = "\(android)/mipmap-\(density)/ic_launcher"
    try render("\(base).png", px, .full)
    try render("\(base)_background.png", px * 9 / 4, .background)
    try render("\(base)_foreground.png", px * 9 / 4, .foreground)
}

// Flutter's opening screen uses the same artwork as the launcher.
try render("assets/leaf.png", 256, .full)
for (name, px) in [("LaunchImage", 116), ("LaunchImage@2x", 232), ("LaunchImage@3x", 348)] {
    try render("ios/Runner/Assets.xcassets/LaunchImage.imageset/\(name).png", px, .full)
}
for (density, px) in [("mdpi", 116), ("hdpi", 174), ("xhdpi", 232), ("xxhdpi", 348), ("xxxhdpi", 464)] {
    try render("\(android)/drawable-\(density)/launch_leaf.png", px, .full)
}
