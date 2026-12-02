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

    /// One test case per screen, so each screen gets its own time allowance and its own result.
    enum Screen: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case childCount = "child count"
        case childProfile = "child profile"
        case guideSelection = "guide selection"
        case guideSelectionNothingChosen = "guide selection, nothing chosen"

        var testDescription: String { rawValue }

        @MainActor
        func make() -> AnyView {
            let state = OnboardingState()
            state.selectChildCount(1, isTwins: false)
            switch self {
            case .childCount:
                return AnyView(ChildCountView(state: state, parentName: .constant(""), onBack: {}))
            case .childProfile:
                return AnyView(ChildProfileView(state: state, onBack: {}))
            case .guideSelection, .guideSelectionNothingChosen:
                state.children = [
                    Child(name: "Avery", birthday: "2024/01/15", gender: .unknown, avatarStyle: .baby)
                ]
                if self == .guideSelection {
                    state.selectedGuides = Set(GuideLoader.loadAll().prefix(1).map(\.id))
                }
                return AnyView(
                    GuideSelectionView(
                        state: state,
                        guides: FamilyDataStore().guides,
                        onBack: {},
                        onComplete: {}
                    )
                )
            }
        }
    }

    @Test("the primary action bar keeps symmetric margins inside the content column", .serialized, arguments: Screen.allCases)
    func primaryActionColumn(screen: Screen) {
        for testCase in Self.cases {
            // D-28 paints the felt edge outside the node, so the column is measured on the plain bar.
            // Only the action band is rasterised: it is the only region the scanner reads.
            let render = LayoutRender.makeActionBand(
                screen.make().dsFelt(.off),
                size: CGSize(width: testCase.width, height: 852),
                safeArea: testCase.safeArea
            )
            let context = "\(screen.rawValue) @ \(testCase.name)"
            guard let bar = PrimaryActionScanner.measureBand(render.image, safeArea: render.safeArea) else {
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

// MARK: - Login card surface

@Suite("Login card surface")
@MainActor
struct LoginCardSurfaceTests {

    /// The card is a custom bottom surface on a Duo-like wide window with an 85pt system bar on the
    /// right. Its surface must reach both physical edges while its controls stay in the usable area.
    @Test("the surface reaches the display edge under the side column")
    func surfaceBleedsUnderSideColumn() {
        let auth = MockAuthRepository()
        let viewModel = LoginViewModel(signIn: SignInService(authRepository: auth,
            userRepository: MockUserRepository(),
            session: MockSession(auth: auth)))
        let appState = RenderTestHelpers.makeAppState(flow: .login)
        let view = LoginView(viewModel: viewModel).environment(appState)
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
        UIColor(DSColor.fillCream).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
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
        render(view, size: size, safeArea: safeArea) { _ in CGRect(origin: .zero, size: size) }
    }

    /// Rasterises only the bottom band that `PrimaryActionScanner` reads, at the same scale and
    /// with the same pixel rows as `make`. Rasterising is most of the cost of a full render.
    @MainActor
    static func makeActionBand<V: View>(_ view: V, size: CGSize, safeArea: UIEdgeInsets) -> Result {
        render(view, size: size, safeArea: safeArea) { scale in
            let pixelHeight = Int((size.height * scale).rounded())
            let top = CGFloat(PrimaryActionScanner.firstActionRow(pixelHeight: pixelHeight)) / scale
            return CGRect(x: 0, y: top, width: size.width, height: size.height - top)
        }
    }

    @MainActor
    private static func render<V: View>(
        _ view: V,
        size: CGSize,
        safeArea: UIEdgeInsets,
        area: (CGFloat) -> CGRect
    ) -> Result {
        let controller = UIHostingController(rootView: view)
        controller.view.bounds = CGRect(origin: .zero, size: size)
        controller.additionalSafeAreaInsets = safeArea
        let window = UIWindow(frame: controller.view.bounds)
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat.preferred()
        let renderer = UIGraphicsImageRenderer(bounds: area(format.scale), format: format)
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

    static func firstActionRow(pixelHeight: Int) -> Int {
        Int(Double(pixelHeight) * (1 - actionRegionFraction))
    }

    /// Measures a full-screen render; only its bottom band is read.
    static func measure(_ image: UIImage, safeArea: UIEdgeInsets) -> Bar? {
        guard let cgImage = image.cgImage else { return nil }
        let top = firstActionRow(pixelHeight: cgImage.height)
        let bandRect = CGRect(x: 0, y: top, width: cgImage.width, height: cgImage.height - top)
        guard let band = cgImage.cropping(to: bandRect) else { return nil }
        return measure(band: band, scale: image.scale, safeArea: safeArea)
    }

    /// Measures a render from `LayoutRender.makeActionBand`, which is the band already.
    static func measureBand(_ image: UIImage, safeArea: UIEdgeInsets) -> Bar? {
        guard let cgImage = image.cgImage else { return nil }
        return measure(band: cgImage, scale: image.scale, safeArea: safeArea)
    }

    private static func measure(band cgImage: CGImage, scale imageScale: CGFloat, safeArea: UIEdgeInsets) -> Bar? {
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

        // A plain pointer loop with no per-pixel closure: the test target builds without
        // optimisation, where a closure call per pixel made this scan cost seconds per screen.
        let (primary, disabled) = actionColors()
        var bestRow: (count: Int, minX: Int, maxX: Int)?
        pixels.withUnsafeBufferPointer { buffer in
            for y in 0..<pixelHeight {
                var count = 0
                var minX = pixelWidth
                var maxX = -1
                var index = y * pixelWidth * 4
                for x in 0..<pixelWidth {
                    let red = Int(buffer[index]), green = Int(buffer[index + 1]), blue = Int(buffer[index + 2])
                    if matches(red, green, blue, primary) || matches(red, green, blue, disabled) {
                        count += 1
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                    }
                    index += 4
                }
                if count > (bestRow?.count ?? 0) {
                    bestRow = (count, minX, maxX)
                }
            }
        }
        guard let row = bestRow, row.count > 40, row.maxX > row.minX else { return nil }

        let scale = Double(imageScale)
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

    /// Exactly the two colours the action bar can have. A third colour needs a new name here and
    /// a new branch in the scan, so it cannot be dropped without a compile error.
    private static func actionColors() -> (primary: (Int, Int, Int), disabled: (Int, Int, Int)) {
        (rgb(DSColor.fillPrimary), rgb(DSColor.fillPrimaryDisabled))
    }

    private static func rgb(_ color: Color) -> (Int, Int, Int) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (Int(red * 255), Int(green * 255), Int(blue * 255))
    }

    private static func matches(_ red: Int, _ green: Int, _ blue: Int, _ target: (Int, Int, Int)) -> Bool {
        abs(red - target.0) <= 6 && abs(green - target.1) <= 8 && abs(blue - target.2) <= 8
    }
}

// MARK: - Proof that the assertion can fail

@Suite("Layout margin invariant controls")
@MainActor
struct LayoutMarginInvariantControlTests {

    /// An uncapped bar must fail R3. Without this, a scanner that silently measured the wrong
    /// colour would report every screen as compliant and the invariant would prove nothing.
    private static let size = CGSize(width: 951, height: 852)

    /// A two-button bar like the onboarding one, with no column cap and `leading` extra points of
    /// left padding (0 for a symmetric bar).
    private static func bar(leading: CGFloat) -> some View {
        HStack(spacing: DSSpacing.space20) {
            ForEach(0..<2, id: \.self) { _ in
                Text("Next")
                    .font(.zenMaru(DSFont.body, relativeTo: .headline))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: OnboardingLayout.controlMinHeight)
                    .foregroundStyle(DSColor.inkOnPrimary)
                    .background(DSColor.fillPrimary)
                    .clipShape(Capsule())
            }
        }
        .padding(.leading, leading)
        .padding(.horizontal, DSSpacing.space24)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    @Test("the column rule rejects an uncapped action bar")
    func uncappedBarFailsColumnRule() {
        let render = LayoutRender.make(Self.bar(leading: 0), size: Self.size, safeArea: .zero)
        guard let bar = PrimaryActionScanner.measure(render.image, safeArea: render.safeArea) else {
            Issue.record("the scanner did not find the deliberately uncapped bar")
            return
        }
        #expect(
            bar.width > OnboardingLayout.contentMaxWidth + 2,
            "R3 must fail on an uncapped bar, measured \(bar)"
        )
    }

    /// The invariant runs on the band path (`makeActionBand` + `measureBand`), so that path needs
    /// its own proof: an extra 40 pt on the left must read as an asymmetric margin (R1) and an
    /// uncapped bar must read as too wide (R3).
    @Test("the band path rejects an asymmetric margin and an uncapped bar")
    func bandPathFailsMarginRules() {
        let render = LayoutRender.makeActionBand(Self.bar(leading: 40), size: Self.size, safeArea: .zero)
        guard let bar = PrimaryActionScanner.measureBand(render.image, safeArea: render.safeArea) else {
            Issue.record("the band path did not find the deliberately skewed bar")
            return
        }
        #expect(
            abs(bar.usableLeft - bar.usableRight) > 1,
            "R1 must fail on a bar with 40 pt extra leading margin, measured \(bar)"
        )
        #expect(
            bar.width > OnboardingLayout.contentMaxWidth + 2,
            "R3 must fail on an uncapped bar, measured \(bar)"
        )
    }

    /// The band render and the full render must read the same bar, so the fast path cannot drift.
    @Test("the band path measures the same bar as the full render")
    func bandPathMatchesFullRender() {
        let view = Self.bar(leading: 40)
        let full = LayoutRender.make(view, size: Self.size, safeArea: .zero)
        let band = LayoutRender.makeActionBand(view, size: Self.size, safeArea: .zero)
        guard let fullBar = PrimaryActionScanner.measure(full.image, safeArea: full.safeArea),
              let bandBar = PrimaryActionScanner.measureBand(band.image, safeArea: band.safeArea) else {
            Issue.record("a path did not find the bar")
            return
        }
        #expect(fullBar.description == bandBar.description, "full \(fullBar) vs band \(bandBar)")
    }
}
