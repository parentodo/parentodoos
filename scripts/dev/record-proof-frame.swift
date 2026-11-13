import AVFoundation
import AppKit

let args = CommandLine.arguments

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(2)
}

guard args.count >= 3 else { fail("usage: record-proof-frame.swift <video> probe|<seconds> [out.png]") }
let asset = AVURLAsset(url: URL(fileURLWithPath: args[1]))

if args[2] == "probe" {
    let duration = CMTimeGetSeconds(asset.duration)
    let tracks = asset.tracks(withMediaType: .video)
    let nominal = tracks.first?.nominalFrameRate ?? 0
    let size = (try? FileManager.default.attributesOfItem(atPath: args[1])[.size] as? Int) ?? 0
    print("duration=\(String(format: "%.3f", duration)) fps=\(String(format: "%.1f", nominal)) bytes=\(size ?? 0)")
    exit(duration > 0.5 ? 0 : 3)
}

guard args.count == 4, let seconds = Double(args[2]) else { fail("usage: record-proof-frame.swift <video> <seconds> <out.png>") }
let generator = AVAssetImageGenerator(asset: asset)
generator.appliesPreferredTrackTransform = true
generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
let image = try generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
try data.write(to: URL(fileURLWithPath: args[3]))
print("wrote \(args[3]) at \(seconds)s")
