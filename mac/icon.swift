// Draws the icon at every size a Mac wants, with the margin that Mac icons have.
import AppKit
let (svg, folder) = (CommandLine.arguments[1], CommandLine.arguments[2])
guard let image = NSImage(contentsOfFile: svg) else { fatalError("can't read \(svg)") }
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ [($0, 1), ($0, 2)] }) {
    let side = points * scale
    let map = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: map)
    let edge = (Double(side) * 100 / 1024).rounded()
    image.draw(in: NSRect(x: edge, y: edge, width: Double(side) - 2 * edge, height: Double(side) - 2 * edge))
    try map.representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(folder)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}
