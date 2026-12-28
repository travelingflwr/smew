// The icon for iOS, which rounds the corners itself, so here they're filled in.
import AppKit
let (svg, folder) = (CommandLine.arguments[1], CommandLine.arguments[2])
var text = try String(contentsOfFile: svg, encoding: .utf8)
for (round, square) in [(#" rx="14""#, ""), ("A14 14 0 0 1 50 64", "V64"), ("H14 A14 14 0 0 1 0 50Z", "H0Z"),
                        ("H14 A14 14 0 0 1 10.667 63.597Z", "H10.667Z"), ("A14 14 0 0 1 53.333 63.597Z", "V64 H53.333Z")] {
    precondition(text.contains(round), "the icon has changed: \(round)")
    text = text.replacingOccurrences(of: round, with: square)
}
let image = NSImage(data: Data(text.utf8))!
let map = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: map, flipped: false)
image.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
let png = NSBitmapImageRep(cgImage: map.makeImage()!).representation(using: .png, properties: [:])!
func write(_ path: String, _ data: Data) throws {
    let file = URL(filePath: folder).appending(path: path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file)
}
let info = #""info":{"author":"xcode","version":1}"#
try write("Contents.json", Data("{\(info)}".utf8))
try write("AppIcon.appiconset/icon.png", png)
try write("AppIcon.appiconset/Contents.json", Data(#"{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],\#(info)}"#.utf8))
try write("Background.colorset/Contents.json", Data(#"{"colors":[{"idiom":"universal","color":{"color-space":"srgb","components":{"red":"0x1C","green":"0x20","blue":"0x26","alpha":"1"}}}],\#(info)}"#.utf8))
