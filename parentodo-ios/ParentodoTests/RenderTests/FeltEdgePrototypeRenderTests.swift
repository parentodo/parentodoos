import Foundation
import SwiftUI
import Testing
import UIKit

// D-28 prototype: three ways to draw the Figma "Oi!" scatter-brush edge.
// Test-only on purpose; the chosen variant moves into DesignSystem in a later lane.
// Renders land in $FELT_OUT (TEST_RUNNER_FELT_OUT) or the test temp dir;
// tools/ds-measure/felt-compare.sh stacks them next to the reference PNG crops.

struct FeltSurface: Equatable {
    var color: Color
    var cornerRadius: CGFloat
    var brushWidth: CGFloat
    var shadow: Bool = false

    // Measured on 03_onboarding01.png (w18 capsule): solid fill to ~w/6 past the node, grain thinning out to w/2.
    var outset: CGFloat { brushWidth / 2 }
    var solidOutset: CGFloat { brushWidth / 6 }
    var grainWidth: CGFloat { outset - solidOutset }
}

enum FeltVariant: String, CaseIterable {
    case scatter
    case blurredStroke
    case nineSlice
}

private struct SplitMix64 {
    var state: UInt64
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double(z ^ (z >> 31)) / Double(UInt64.max)
    }
}

private func perimeter(of rect: CGRect, radius: CGFloat, step: CGFloat) -> [(CGPoint, CGVector)] {
    let r = min(radius, rect.height / 2, rect.width / 2)
    var points: [(CGPoint, CGVector)] = []
    func line(_ from: CGPoint, _ to: CGPoint, _ normal: CGVector) {
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 0 else { return }
        for i in 0..<Int(length / step) {
            let t = CGFloat(i) * step / length
            points.append((CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), normal))
        }
    }
    func arc(_ center: CGPoint, _ start: CGFloat) {
        let count = max(Int(r * .pi / 2 / step), 1)
        for i in 0..<count {
            let a = start + CGFloat(i) / CGFloat(count) * .pi / 2
            let n = CGVector(dx: cos(a), dy: sin(a))
            points.append((CGPoint(x: center.x + n.dx * r, y: center.y + n.dy * r), n))
        }
    }
    line(CGPoint(x: rect.minX + r, y: rect.minY), CGPoint(x: rect.maxX - r, y: rect.minY), CGVector(dx: 0, dy: -1))
    arc(CGPoint(x: rect.maxX - r, y: rect.minY + r), -.pi / 2)
    line(CGPoint(x: rect.maxX, y: rect.minY + r), CGPoint(x: rect.maxX, y: rect.maxY - r), CGVector(dx: 1, dy: 0))
    arc(CGPoint(x: rect.maxX - r, y: rect.maxY - r), 0)
    line(CGPoint(x: rect.maxX - r, y: rect.maxY), CGPoint(x: rect.minX + r, y: rect.maxY), CGVector(dx: 0, dy: 1))
    arc(CGPoint(x: rect.minX + r, y: rect.maxY - r), .pi / 2)
    line(CGPoint(x: rect.minX, y: rect.maxY - r), CGPoint(x: rect.minX, y: rect.minY + r), CGVector(dx: -1, dy: 0))
    arc(CGPoint(x: rect.minX + r, y: rect.minY + r), .pi)
    return points
}

/// Variant A: solid core plus seeded dots scattered outward, density falling across the grain band.
struct FeltScatterBackground: View {
    let surface: FeltSurface

    var body: some View {
        Canvas { context, size in
            let node = CGRect(origin: .zero, size: size).insetBy(dx: surface.outset, dy: surface.outset)
            let core = node.insetBy(dx: -surface.solidOutset, dy: -surface.solidOutset)
            let coreRadius = min(surface.cornerRadius, node.height / 2) + surface.solidOutset
            context.fill(Path(roundedRect: core, cornerRadius: coreRadius), with: .color(surface.color))
            var rng = SplitMix64(state: UInt64(size.width * 1000 + size.height))
            for (point, normal) in perimeter(of: core, radius: coreRadius, step: 0.35) {
                for _ in 0..<4 {
                    let depth = pow(rng.next(), 2.2) * surface.grainWidth
                    guard rng.next() < pow(1 - depth / surface.grainWidth, 1.5) else { continue }
                    let along = (rng.next() - 0.5) * 0.7
                    let center = CGPoint(x: point.x + normal.dx * depth - normal.dy * along,
                                         y: point.y + normal.dy * depth + normal.dx * along)
                    let dot = 0.2 + rng.next() * 0.3
                    context.fill(Path(ellipseIn: CGRect(x: center.x - dot, y: center.y - dot,
                                                        width: dot * 2, height: dot * 2)),
                                 with: .color(surface.color))
                }
            }
        }
        .padding(-surface.outset)
    }
}

/// Variant B: solid core plus a blurred stroke across the grain band. Soft, not grainy.
struct FeltBlurredBackground: View {
    let surface: FeltSurface

    var body: some View {
        GeometryReader { proxy in
            let radius = min(surface.cornerRadius, proxy.size.height / 2)
            ZStack {
                RoundedRectangle(cornerRadius: radius + surface.solidOutset)
                    .fill(surface.color)
                    .padding(-surface.solidOutset)
                RoundedRectangle(cornerRadius: radius + surface.solidOutset + surface.grainWidth / 2)
                    .stroke(surface.color, lineWidth: surface.grainWidth)
                    .padding(-(surface.solidOutset + surface.grainWidth / 2))
                    .blur(radius: surface.grainWidth / 3)
            }
        }
    }
}

/// Variant C: variant A rendered once per surface style, then stretched as a 9-slice image.
@MainActor
enum FeltNineSliceCache {
    private static var images: [String: UIImage] = [:]

    static let tileMiddle: CGFloat = 48

    /// Short shapes (capsules, chips) keep their real height so only the middle stretches horizontally.
    static func sourceHeight(for surface: FeltSurface, height: CGFloat) -> CGFloat {
        let radius = min(surface.cornerRadius, height / 2)
        return min(height, radius * 2 + tileMiddle)
    }

    static func image(for surface: FeltSurface, height: CGFloat) -> UIImage {
        let radius = min(surface.cornerRadius, height / 2)
        let nodeHeight = sourceHeight(for: surface, height: height)
        let key = "\(surface.color.description)-\(radius)-\(surface.brushWidth)-\(nodeHeight)"
        if let cached = images[key] { return cached }
        let node = CGSize(width: radius * 2 + tileMiddle, height: nodeHeight)
        let renderer = ImageRenderer(content: FeltScatterBackground(surface: surface)
            .frame(width: node.width, height: node.height)
            .padding(surface.outset))
        renderer.scale = 3
        let image = renderer.uiImage ?? UIImage()
        images[key] = image
        return image
    }
}

struct FeltNineSliceBackground: View {
    let surface: FeltSurface

    var body: some View {
        GeometryReader { proxy in
            let radius = min(surface.cornerRadius, proxy.size.height / 2)
            let cap = radius + surface.outset
            let short = FeltNineSliceCache.sourceHeight(for: surface, height: proxy.size.height) == proxy.size.height
            Image(uiImage: FeltNineSliceCache.image(for: surface, height: proxy.size.height))
                .resizable(capInsets: EdgeInsets(top: short ? 0 : cap, leading: cap,
                                                 bottom: short ? 0 : cap, trailing: cap),
                           resizingMode: .tile)
                .padding(-surface.outset)
        }
    }
}

extension View {
    @ViewBuilder
    func feltBackground(_ surface: FeltSurface, variant: FeltVariant) -> some View {
        let shaped = Group {
            switch variant {
            case .scatter: FeltScatterBackground(surface: surface)
            case .blurredStroke: FeltBlurredBackground(surface: surface)
            case .nineSlice: FeltNineSliceBackground(surface: surface)
            }
        }
        background(
            shaped.shadow(color: surface.shadow ? Color(red: 0.294, green: 0.294, blue: 0.294).opacity(0.16) : .clear,
                          radius: 10, x: 0, y: 4)
        )
    }
}

// Scenes copied from Figma nodes 1:4069 (onboarding01 bottom bar) and 1:5213 (main "リスケ" card).
private let pink = Color(red: 1, green: 0xAA / 255, blue: 0xAA / 255)

@MainActor
private func bottomBar(_ variant: FeltVariant) -> some View {
    HStack(spacing: 20) {
        ForEach(["戻る", "次へ"], id: \.self) { label in
            Text(label)
                .font(.custom("ZenMaruGothic-Bold", size: 16))
                .foregroundStyle(Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x24 / 255))
                .frame(width: 153.5, height: 52)
                .feltBackground(FeltSurface(color: pink, cornerRadius: 30, brushWidth: 18), variant: variant)
        }
    }
    .padding(EdgeInsets(top: 20, leading: 24, bottom: 36, trailing: 24))
    .frame(width: 375, height: 108)
    .background(Color.white)
}

@MainActor
private func sectionCard(_ variant: FeltVariant) -> some View {
    HStack {
        Text("リスケ").font(.custom("ZenMaruGothic-Bold", size: 14))
        Text("9").font(.custom("ZenMaruGothic-Bold", size: 16))
            .foregroundStyle(Color(red: 0xC4 / 255, green: 0xC4 / 255, blue: 0xC4 / 255))
        Spacer()
    }
    .foregroundStyle(Color(red: 0x7D / 255, green: 0x6E / 255, blue: 0x6A / 255))
    .padding(EdgeInsets(top: 12, leading: 10, bottom: 12, trailing: 10))
    .frame(width: 341, height: 50)
    .feltBackground(FeltSurface(color: .white, cornerRadius: 16, brushWidth: 19, shadow: true), variant: variant)
    .frame(width: 375, height: 90)
    .background(Color.white)
}

@MainActor
private func busyScreen(_ variant: FeltVariant) -> some View {
    VStack(spacing: 20) {
        ForEach(0..<8, id: \.self) { _ in sectionCard(variant) }
        bottomBar(variant)
    }
    .frame(width: 375, height: 1_000)
}

@Suite("Felt edge prototypes (D-28)")
@MainActor
struct FeltEdgePrototypeRenderTests {
    private var outputDirectory: URL {
        let path = ProcessInfo.processInfo.environment["FELT_OUT"]
            ?? NSTemporaryDirectory() + "felt-prototypes"
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write<V: View>(_ view: V, name: String) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let data = try #require(renderer.uiImage?.pngData(), "\(name) rendered")
        try data.write(to: outputDirectory.appendingPathComponent("\(name).png"))
    }

    @Test("renders each variant beside the reference scenes")
    func rendersVariants() throws {
        for variant in FeltVariant.allCases {
            try write(bottomBar(variant), name: "bottombar-\(variant.rawValue)")
            try write(sectionCard(variant), name: "card-\(variant.rawValue)")
        }
        print("FELT_OUT=\(outputDirectory.path)")
    }

    @Test("times a ten-surface screen per variant")
    func timesVariants() throws {
        var lines: [String] = []
        for variant in FeltVariant.allCases {
            _ = ImageRenderer(content: busyScreen(variant)).uiImage
            var samples: [Double] = []
            for _ in 0..<15 {
                let start = ContinuousClock.now
                let renderer = ImageRenderer(content: busyScreen(variant))
                renderer.scale = 3
                #expect(renderer.uiImage != nil)
                let elapsed = (ContinuousClock.now - start).components
                samples.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
            }
            samples.sort()
            let median = String(format: "%.1f", samples[7])
            let fastest = String(format: "%.1f", samples[0])
            lines.append("\(variant.rawValue)\tmedian_ms=\(median)\tmin_ms=\(fastest)")
        }
        let report = lines.joined(separator: "\n")
        print("FELT_TIMING\n\(report)")
        try report.write(to: outputDirectory.appendingPathComponent("timing.tsv"), atomically: true, encoding: .utf8)
    }
}
