// Auto-generated from DTCG tokens. Do not edit.
import SwiftUI

public struct DSFontConfig {
  public let family: String
  public let size: CGFloat
  public let weight: Int
  public let lineHeight: CGFloat
  public let letterSpacing: CGFloat
  public init(family: String, size: CGFloat, weight: Int, lineHeight: CGFloat, letterSpacing: CGFloat) {
    self.family = family
    self.size = size
    self.weight = weight
    self.lineHeight = lineHeight
    self.letterSpacing = letterSpacing
  }
}

public enum DSFont {
  /// heading.lg
  public static let headingLg = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 40,
    weight: 700,
    lineHeight: 1.2,
    letterSpacing: 0
  )
  /// heading.md
  public static let headingMd = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 32,
    weight: 700,
    lineHeight: 1.2,
    letterSpacing: 0
  )
  /// heading.sm
  public static let headingSm = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 25,
    weight: 600,
    lineHeight: 1.35,
    letterSpacing: 0
  )
  /// body.lg
  public static let bodyLg = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 20,
    weight: 400,
    lineHeight: 1.5,
    letterSpacing: 0
  )
  /// body.md
  public static let bodyMd = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 16,
    weight: 400,
    lineHeight: 1.5,
    letterSpacing: 0
  )
  /// body.sm
  public static let bodySm = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 13,
    weight: 400,
    lineHeight: 1.5,
    letterSpacing: 0
  )
  /// label.lg
  public static let labelLg = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 20,
    weight: 500,
    lineHeight: 1.2,
    letterSpacing: 0
  )
  /// label.md
  public static let labelMd = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 16,
    weight: 500,
    lineHeight: 1.2,
    letterSpacing: 0
  )
  /// label.sm
  public static let labelSm = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 13,
    weight: 500,
    lineHeight: 1.2,
    letterSpacing: 0
  )
  /// caption.default
  public static let captionDefault = DSFontConfig(
    family: "Nunito, Pretendard",
    size: 13,
    weight: 400,
    lineHeight: 1.35,
    letterSpacing: 0
  )
}
