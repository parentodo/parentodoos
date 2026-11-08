import Testing
import SwiftUI
import UIKit
@testable import Parentodo

/// Form-factor-neutral layout invariants. These are the rules that must hold on any display
/// Apple ships, so a new width, a foldable, or an asymmetric system bar cannot silently break
/// the basic margins of a primary action.
///
/// Every number is in points and measured against the *usable* area (window minus safe area),
/// because a wide screen can inset the left and right edges differently while the layout is
/// still correct. Symmetry is a property of the usable area, never of the raw window.
///
/// R1 symmetry  the action bar sits centred in the usable area: |left' - right'| <= 1pt
/// R2 minimum   each usable inset is at least 16pt, so a control never touches the edge
/// R3 column    the bar never grows wider than the screen's content column, so the action
///              buttons keep the same left and right edges as the content above them
@Suite("Layout margin invariant")
@MainActor
struct LayoutMarginInvariantTests {

    struct Case {
        let name: String
        let width: CGFloat
        let safeArea: UIEdgeInsets
    }

    /// Smallest iPhone, a current iPhone, a Pro Max, the Duo inner display in portrait and in
    /// landscape, plus the Duo landscape case whose system bar insets only one side.
    static let cases: [Case] = [
        Case(name: "320pt", width: 320, safeArea: .zero),
        Case(name: "393pt", width: 393, safeArea: .zero),
        Case(name: "430pt", width: 430, safeArea: .zero),
        Case(name: "744pt", width: 744, safeArea: .zero),
        Case(name: "951pt", width: 951, safeArea: .zero),
        Case(name: "951pt right-bar", width: 951, safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 85)),
        Case(name: "951pt left-bar", width: 951, safeArea: UIEdgeInsets(top: 0, left: 60, bottom: 0, right: 0))
    ]

    typealias Screen = (name: String, make: () -> AnyView)

    static var screens: [Screen] {
        [
            ("child count", {
                let state = OnboardingState()
                state.selectChildCount(1, isTwins: false)
                return AnyView(ChildCountView(state: state, parentName: .constant(""), onBack: {}))
            }),
            ("child profile", {
                let state = OnboardingState()
                state.selectChildCount(1, isTwins: false)
                return AnyView(ChildProfileView(state: state, onBack: {}))
            }),
            ("guide selection", {
                let state = OnboardingState()
                state.selectChildCount(1, isTwins: false)
                state.children = [
                    Child(name: "Avery", birthday: "2024/01/15", gender: .unknown, avatarStyle: .baby)
                ]
                state.selectedGuides = Set(GuideLoader.loadAll().prefix(1).map(\.id))
                return AnyView(GuideSelectionView(state: state, onBack: {}, onComplete: {}))
            }),
            ("guide selection, nothing chosen", {
                let state = OnboardingState()
                state.selectChildCount(1, isTwins: false)
                state.children = [
                    Child(name: "Avery", birthday: "2024/01/15", gender: .unknown, avatarStyle: .baby)
                ]
                return AnyView(GuideSelectionView(state: state, onBack: {}, onComplete: {}))
            })
        ]
    }

    @Test("the primary action bar keeps symmetric margins inside the content column")
    func primaryActionColumn() {
        for screen in Self.screens {
            for testCase in Self.cases {
                let render = LayoutRender.make(
                    screen.make(),
                    size: CGSize(width: testCase.width, height: 852),
                    safeArea: testCase.safeArea
                )
                let context = "\(screen.name) @ \(testCase.name)"
                guard let bar = PrimaryActionScanner.measure(render.image, safeArea: render.safeArea) else {
                    Issue.record("\(context): no primary action bar found (safe area \(render.safeArea))")
                    continue
                }
                let detail = "\(context) bar=\(bar) safe=\(render.safeArea)"
                #expect(abs(bar.usableLeft - bar.usableRight) <= 1, "R1 usable-area symmetry failed: \(detail)")
                #expect(bar.usableLeft >= 16 && bar.usableRight >= 16, "R2 minimum inset failed: \(detail)")
                #expect(bar.width <= OnboardingLayout.contentMaxWidth + 2, "R3 content column failed: \(detail)")
            }
        }
    }
}

// MARK: - Login card surface

@Suite("Login card surface")
@MainActor
struct LoginCardSurfaceTests {

    /// The card is a custom bottom surface on a Duo-like wide window with an 85pt system bar on the
    /// right. Its surface must reach both physical edges while its controls stay in the usable area.
    @Test("the surface reaches the display edge under the side column")
    func surfaceBleedsUnderSideColumn() {
        let auth = MockAuthRepository()
        let viewModel = LoginViewModel(
            authRepository: auth,
            userRepository: MockUserRepository(),
            geoRepository: MockGeoRepository()
        )
        let appState = RenderTestHelpers.makeAppState(flow: .login)
        let view = LoginView(viewModel: viewModel, authRepository: auth).environment(appState)
        let size = CGSize(width: 951, height: 669)
        let render = LayoutRender.make(
            view,
            size: size,
            safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 85)
        )
        guard let cgImage = render.image.cgImage else {
            Issue.record("no image")
            return
        }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(Color.onboardingCream).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let cream = (Int(red * 255), Int(green * 255), Int(blue * 255))
        let scale = Int(render.image.scale)
        let row = (cgImage.height - 30 * scale)
        let left = LayoutRender.pixel(cgImage, x: 1, y: row)
        let right = LayoutRender.pixel(cgImage, x: cgImage.width - 2, y: row)
        #expect(
            SurfaceScanner.isColor(left, cream),
            "left edge of the card row should be the card surface, got \(left)"
        )
        #expect(
            SurfaceScanner.isColor(right, cream),
            "right edge of the card row should be the card surface under the 85pt bar, got \(right)"
        )
    }
}

enum SurfaceScanner {
    static func isColor(_ pixel: (Int, Int, Int), _ target: (Int, Int, Int)) -> Bool {
        abs(pixel.0 - target.0) <= 6 && abs(pixel.1 - target.1) <= 6 && abs(pixel.2 - target.2) <= 6
    }
}

// MARK: - Rendering

enum LayoutRender {
    struct Result {
        let image: UIImage
        let safeArea: UIEdgeInsets
    }

    static func pixel(_ image: CGImage, x: Int, y: Int) -> (Int, Int, Int) {
        var buffer = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &buffer,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return (-1, -1, -1) }
        context.translateBy(x: CGFloat(-x), y: CGFloat(y - image.height + 1))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (Int(buffer[0]), Int(buffer[1]), Int(buffer[2]))
    }

    @MainActor
    static func make<V: View>(_ view: V, size: CGSize, safeArea: UIEdgeInsets) -> Result {
        let controller = UIHostingController(rootView: view)
        controller.view.bounds = CGRect(origin: .zero, size: size)
        controller.additionalSafeAreaInsets = safeArea
        let window = UIWindow(frame: controller.view.bounds)
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            controller.view.layer.render(in: context.cgContext)
        }
        window.isHidden = true
        return Result(image: image, safeArea: controller.view.safeAreaInsets)
    }
}

// MARK: - Measurement

/// Finds the horizontal extent of the primary action bar by scanning the rendered pixels for the
/// action colour token, so the assertion is tied to what the user sees, not to a view tree.
enum PrimaryActionScanner {
    struct Bar: CustomStringConvertible {
        let left: CGFloat
        let right: CGFloat
        let width: CGFloat
        let usableLeft: CGFloat
        let usableRight: CGFloat
        var description: String {
            String(
                format: "left=%.1f right=%.1f width=%.1f usableLeft=%.1f usableRight=%.1f",
                left, right, width, usableLeft, usableRight
            )
        }
    }

    /// The action bar lives in the bottom safe-area inset of these screens. Restricting the scan
    /// to that band gives the measurement an identity: a badge or a selected card higher up can
    /// share the action colour and would otherwise win the "widest row" test.
    static let actionRegionFraction: CGFloat = 0.25

    static func measure(_ image: UIImage, safeArea: UIEdgeInsets) -> Bar? {
        guard let cgImage = image.cgImage else { return nil }
        let pixelWidth = cgImage.width
        let pixelHeight = cgImage.height
        var pixels = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
        guard let context = CGContext(
            data: &pixels,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: pixelWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        let targets = actionColors()
        let firstRow = Int(Double(pixelHeight) * (1 - actionRegionFraction))
        var bestRow: (count: Int, minX: Int, maxX: Int)?
        for y in firstRow..<pixelHeight {
            var count = 0
            var minX = pixelWidth
            var maxX = -1
            for x in 0..<pixelWidth {
                let index = (y * pixelWidth + x) * 4
                if targets.contains(where: { matches(pixels[index], pixels[index + 1], pixels[index + 2], $0) }) {
                    count += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                }
            }
            if count > (bestRow?.count ?? 0) {
                bestRow = (count, minX, maxX)
            }
        }
        guard let row = bestRow, row.count > 40, row.maxX > row.minX else { return nil }

        let scale = Double(image.scale)
        let left = Double(row.minX) / scale
        let right = Double(pixelWidth - 1 - row.maxX) / scale
        return Bar(
            left: left,
            right: right,
            width: Double(row.maxX - row.minX + 1) / scale,
            usableLeft: left - safeArea.left,
            usableRight: right - safeArea.right
        )
    }

    private static func actionColors() -> [(Int, Int, Int)] {
        [
            Color.onboardingPrimaryActionBackground,
            Color.onboardingPrimaryActionDisabledBackground
        ].map { color in
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            var alpha: CGFloat = 0
            UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return (Int(red * 255), Int(green * 255), Int(blue * 255))
        }
    }

    private static func matches(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ target: (Int, Int, Int)) -> Bool {
        abs(Int(r) - target.0) <= 6 && abs(Int(g) - target.1) <= 8 && abs(Int(b) - target.2) <= 8
    }
}

// MARK: - Proof that the assertion can fail

@Suite("Layout margin invariant controls")
@MainActor
struct LayoutMarginInvariantControlTests {

    /// An uncapped bar must fail R3. Without this, a scanner that silently measured the wrong
    /// colour would report every screen as compliant and the invariant would prove nothing.
    @Test("the column rule rejects an uncapped action bar")
    func uncappedBarFailsColumnRule() {
        let uncapped = HStack(spacing: DSSpacing.sectionGap) {
            ForEach(0..<2, id: \.self) { _ in
                Text("Next")
                    .font(.zenMaru(16, relativeTo: .headline))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: OnboardingLayout.controlMinHeight)
                    .foregroundStyle(Color.onboardingPrimaryActionForeground)
                    .background(Color.onboardingPrimaryActionBackground)
                    .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.buttonCornerRadius))
            }
        }
        .padding(.horizontal, OnboardingLayout.screenMargin)
        .frame(maxHeight: .infinity, alignment: .bottom)

        let render = LayoutRender.make(uncapped, size: CGSize(width: 951, height: 852), safeArea: .zero)
        guard let bar = PrimaryActionScanner.measure(render.image, safeArea: render.safeArea) else {
            Issue.record("the scanner did not find the deliberately uncapped bar")
            return
        }
        #expect(
            bar.width > OnboardingLayout.contentMaxWidth + 2,
            "R3 must fail on an uncapped bar, measured \(bar)"
        )
    }
}
