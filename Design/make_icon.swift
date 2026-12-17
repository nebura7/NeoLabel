// Renders a macOS app icon master (1024x1024 PNG) from a square artwork:
// rounded-rect body of 824 pt at offset 100 (Apple's macOS icon grid),
// transparent margin and a soft drop shadow.
// Usage: swift make_icon.swift <input image> <output png>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let art = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    fatalError("usage: make_icon <input> <output.png>")
}

let canvas = 1024
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let radius: CGFloat = 185.4

let context = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.interpolationQuality = .high
let shape = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Shadow below the body (CG origin is bottom left, so negative y is down).
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.45))
context.addPath(shape)
context.setFillColor(CGColor(gray: 0.05, alpha: 1))
context.fillPath()
context.restoreGState()

// Artwork clipped to the rounded rect.
context.saveGState()
context.addPath(shape)
context.clip()
context.draw(art, in: body)
context.restoreGState()

let output = context.makeImage()!
let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL,
                                                  UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, output, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(args[2])") }
