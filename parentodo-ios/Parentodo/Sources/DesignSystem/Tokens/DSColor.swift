// Auto-generated from DTCG tokens. Do not edit.
import SwiftUI
import UIKit

public enum DSColor {
  /// surface.background.default.color -> surface.page
  public static let surfaceBackgroundDefaultColor = surfacePage
  /// surface.elevated.default.color -> surface.page
  public static let surfaceElevatedDefaultColor = surfacePage
  /// surface.overlay.default.color -> surface.page
  public static let surfaceOverlayDefaultColor = surfacePage
  /// interactive.primary.default.color -> fill.primary
  public static let interactivePrimaryDefaultColor = fillPrimary
  /// interactive.primary.hover.color -> fill.primary.hover
  public static let interactivePrimaryHoverColor = fillPrimaryHover
  /// interactive.primary.pressed.color -> fill.primary.pressed
  public static let interactivePrimaryPressedColor = fillPrimaryPressed
  /// interactive.primary.disabled.color -> fill.primary.disabled
  public static let interactivePrimaryDisabledColor = fillPrimaryDisabled
  /// interactive.primary.focus-visible.color -> fill.primary
  public static let interactivePrimaryFocusVisibleColor = fillPrimary
  /// interactive.secondary.default.color -> fill.muted
  public static let interactiveSecondaryDefaultColor = fillMuted
  /// interactive.secondary.hover.color -> fill.mutedWarm.hover
  public static let interactiveSecondaryHoverColor = fillMutedWarmHover
  /// interactive.secondary.pressed.color -> fill.mutedWarm.pressed
  public static let interactiveSecondaryPressedColor = fillMutedWarmPressed
  /// interactive.secondary.disabled.color -> fill.muted
  public static let interactiveSecondaryDisabledColor = fillMuted
  /// interactive.secondary.focus-visible.color -> fill.muted
  public static let interactiveSecondaryFocusVisibleColor = fillMuted
  /// interactive.danger.default.color -> ink.accent
  public static let interactiveDangerDefaultColor = inkAccent
  /// interactive.danger.hover.color -> ink.accent
  public static let interactiveDangerHoverColor = inkAccent
  /// interactive.danger.pressed.color -> ink.accent
  public static let interactiveDangerPressedColor = inkAccent
  /// interactive.danger.disabled.color -> ink.accent
  public static let interactiveDangerDisabledColor = inkAccent
  /// interactive.danger.focus-visible.color -> ink.accent
  public static let interactiveDangerFocusVisibleColor = inkAccent
  /// interactive.ghost.default.color -> surface.page
  public static let interactiveGhostDefaultColor = surfacePage
  /// interactive.ghost.hover.color -> fill.mutedWarm.hover
  public static let interactiveGhostHoverColor = fillMutedWarmHover
  /// interactive.ghost.pressed.color -> fill.mutedWarm.pressed
  public static let interactiveGhostPressedColor = fillMutedWarmPressed
  /// interactive.ghost.disabled.color -> surface.page
  public static let interactiveGhostDisabledColor = surfacePage
  /// interactive.ghost.focus-visible.color -> surface.page
  public static let interactiveGhostFocusVisibleColor = surfacePage
}

extension DSColor {
  /// content.primary.default.color -> ink.body
  public static let contentPrimaryDefaultColor = inkBody
  /// content.secondary.default.color -> ink.secondary
  public static let contentSecondaryDefaultColor = inkSecondary
  /// content.tertiary.default.color -> ink.secondary
  public static let contentTertiaryDefaultColor = inkSecondary
  /// content.onPrimary.default.color -> ink.onPrimary
  public static let contentOnPrimaryDefaultColor = inkOnPrimary
  /// content.onPrimary.hover.color -> ink.onPrimary
  public static let contentOnPrimaryHoverColor = inkOnPrimary
  /// content.onPrimary.pressed.color -> ink.onPrimary
  public static let contentOnPrimaryPressedColor = inkOnPrimary
  /// content.onPrimary.disabled.color -> ink.secondary
  public static let contentOnPrimaryDisabledColor = inkSecondary
  /// content.onPrimary.focus-visible.color -> ink.onPrimary
  public static let contentOnPrimaryFocusVisibleColor = inkOnPrimary
  /// content.onSurface.default.color -> ink.body
  public static let contentOnSurfaceDefaultColor = inkBody
  /// content.onError.default.color -> surface.page
  public static let contentOnErrorDefaultColor = surfacePage
  /// content.onError.hover.color -> surface.page
  public static let contentOnErrorHoverColor = surfacePage
  /// content.onError.pressed.color -> surface.page
  public static let contentOnErrorPressedColor = surfacePage
  /// content.onError.disabled.color -> surface.page
  public static let contentOnErrorDisabledColor = surfacePage
  /// content.onError.focus-visible.color -> surface.page
  public static let contentOnErrorFocusVisibleColor = surfacePage
  /// border.default.default.color -> stroke.control
  public static let borderDefaultDefaultColor = strokeControl
  /// border.focused.default.color -> stroke.focus
  public static let borderFocusedDefaultColor = strokeFocus
  /// border.error.default.color -> ink.accent
  public static let borderErrorDefaultColor = inkAccent
  /// feedback.success.default.color -> fill.success
  public static let feedbackSuccessDefaultColor = fillSuccess
  /// feedback.warning.default.color
  public static let feedbackWarningDefaultColor = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.776, green: 0.463, blue: 0.000, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.671, green: 0.365, blue: 0.000, alpha: 1.000)
    } else {
      return UIColor(red: 0.671, green: 0.365, blue: 0.000, alpha: 1.000)
    }
  })
  /// feedback.error.default.color -> ink.accent
  public static let feedbackErrorDefaultColor = inkAccent
  /// feedback.info.default.color
  public static let feedbackInfoDefaultColor = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.757, green: 0.400, blue: 0.655, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.651, green: 0.306, blue: 0.557, alpha: 1.000)
    } else {
      return UIColor(red: 0.651, green: 0.306, blue: 0.557, alpha: 1.000)
    }
  })
}

extension DSColor {
  /// ink.heading
  public static let inkHeading = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.839, green: 0.816, blue: 0.800, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.141, green: 0.141, blue: 0.141, alpha: 1.000)
    } else {
      return UIColor(red: 0.380, green: 0.380, blue: 0.380, alpha: 1.000)
    }
  })
  /// ink.body
  public static let inkBody = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.788, green: 0.745, blue: 0.722, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.314, green: 0.247, blue: 0.212, alpha: 1.000)
    } else {
      return UIColor(red: 0.490, green: 0.431, blue: 0.416, alpha: 1.000)
    }
  })
  /// ink.secondary
  public static let inkSecondary = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.604, green: 0.573, blue: 0.557, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.251, green: 0.251, blue: 0.251, alpha: 1.000)
    } else {
      return UIColor(red: 0.400, green: 0.400, blue: 0.400, alpha: 1.000)
    }
  })
  /// ink.onPrimary
  public static let inkOnPrimary = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.122, green: 0.122, blue: 0.122, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.000, green: 0.000, blue: 0.000, alpha: 1.000)
    } else {
      return UIColor(red: 0.141, green: 0.141, blue: 0.141, alpha: 1.000)
    }
  })
  /// ink.onSuccess
  public static let inkOnSuccess = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.141, green: 0.141, blue: 0.141, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.141, green: 0.141, blue: 0.141, alpha: 1.000)
    } else {
      return UIColor(red: 0.141, green: 0.141, blue: 0.141, alpha: 1.000)
    }
  })
  /// ink.accent
  public static let inkAccent = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.604, blue: 0.604, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.573, green: 0.008, blue: 0.047, alpha: 1.000)
    } else {
      return UIColor(red: 0.773, green: 0.012, blue: 0.102, alpha: 1.000)
    }
  })
  /// ink.hero
  public static let inkHero = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.910, green: 0.863, blue: 0.835, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.133, green: 0.067, blue: 0.035, alpha: 1.000)
    } else {
      return UIColor(red: 0.314, green: 0.247, blue: 0.212, alpha: 1.000)
    }
  })
  /// ink.input
  public static let inkInput = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.200, green: 0.200, blue: 0.200, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.200, green: 0.200, blue: 0.200, alpha: 1.000)
    } else {
      return UIColor(red: 0.200, green: 0.200, blue: 0.200, alpha: 1.000)
    }
  })
  /// ink.onPhoto
  public static let inkOnPhoto = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.490, green: 0.431, blue: 0.416, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.490, green: 0.431, blue: 0.416, alpha: 1.000)
    } else {
      return UIColor(red: 0.490, green: 0.431, blue: 0.416, alpha: 1.000)
    }
  })
  /// icon.primary
  public static let iconPrimary = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.667, blue: 0.667, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.773, green: 0.012, blue: 0.102, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.667, blue: 0.667, alpha: 1.000)
    }
  })
  /// fill.primary
  public static let fillPrimary = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.561, blue: 0.561, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 0.612, blue: 0.612, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.667, blue: 0.667, alpha: 1.000)
    }
  })
  /// fill.primary.hover
  public static let fillPrimaryHover = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.545, blue: 0.545, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 0.545, blue: 0.545, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.545, blue: 0.545, alpha: 1.000)
    }
  })
  /// fill.primary.pressed
  public static let fillPrimaryPressed = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.953, green: 0.412, blue: 0.412, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.953, green: 0.412, blue: 0.412, alpha: 1.000)
    } else {
      return UIColor(red: 0.953, green: 0.412, blue: 0.412, alpha: 1.000)
    }
  })
  /// fill.primary.disabled
  public static let fillPrimaryDisabled = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.227, green: 0.204, blue: 0.192, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.890, green: 0.890, blue: 0.890, alpha: 1.000)
    } else {
      return UIColor(red: 0.890, green: 0.890, blue: 0.890, alpha: 1.000)
    }
  })
  /// fill.primarySoft
  public static let fillPrimarySoft = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.784, blue: 0.784, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 0.784, blue: 0.784, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.784, blue: 0.784, alpha: 1.000)
    }
  })
  /// fill.muted
  public static let fillMuted = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.165, green: 0.153, blue: 0.145, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.914, green: 0.914, blue: 0.914, alpha: 1.000)
    } else {
      return UIColor(red: 0.969, green: 0.969, blue: 0.969, alpha: 1.000)
    }
  })
  /// fill.mutedWarm
  public static let fillMutedWarm = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.961, green: 0.945, blue: 0.937, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.961, green: 0.945, blue: 0.937, alpha: 1.000)
    } else {
      return UIColor(red: 0.961, green: 0.945, blue: 0.937, alpha: 1.000)
    }
  })
  /// fill.mutedWarm.hover
  public static let fillMutedWarmHover = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.910, green: 0.894, blue: 0.886, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.910, green: 0.894, blue: 0.886, alpha: 1.000)
    } else {
      return UIColor(red: 0.910, green: 0.894, blue: 0.886, alpha: 1.000)
    }
  })
  /// fill.mutedWarm.pressed
  public static let fillMutedWarmPressed = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.863, green: 0.847, blue: 0.839, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.863, green: 0.847, blue: 0.839, alpha: 1.000)
    } else {
      return UIColor(red: 0.863, green: 0.847, blue: 0.839, alpha: 1.000)
    }
  })
  /// fill.success
  public static let fillSuccess = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.373, green: 0.722, blue: 0.271, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.310, green: 0.659, blue: 0.196, alpha: 1.000)
    } else {
      return UIColor(red: 0.502, green: 0.863, blue: 0.380, alpha: 1.000)
    }
  })
  /// fill.cream
  public static let fillCream = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.141, green: 0.122, blue: 0.110, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.973, green: 0.965, blue: 0.925, alpha: 1.000)
    } else {
      return UIColor(red: 0.973, green: 0.965, blue: 0.925, alpha: 1.000)
    }
  })
  /// fill.tag
  public static let fillTag = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.180, green: 0.137, blue: 0.125, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 0.902, blue: 0.890, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.941, blue: 0.933, alpha: 1.000)
    }
  })
  /// fill.avatarPlaceholder
  public static let fillAvatarPlaceholder = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.871, blue: 0.859, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 0.871, blue: 0.859, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.871, blue: 0.859, alpha: 1.000)
    }
  })
  /// fill.toggleOff
  public static let fillToggleOff = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.863, green: 0.863, blue: 0.863, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.863, green: 0.863, blue: 0.863, alpha: 1.000)
    } else {
      return UIColor(red: 0.863, green: 0.863, blue: 0.863, alpha: 1.000)
    }
  })
  /// fill.controlDisabled
  public static let fillControlDisabled = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.902, blue: 0.906, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 0.902, blue: 0.906, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.902, blue: 0.906, alpha: 1.000)
    }
  })
  /// surface.page
  public static let surfacePage = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.071, green: 0.071, blue: 0.071, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.000)
    }
  })
  /// surface.hero
  public static let surfaceHero = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.949, green: 0.929, blue: 0.910, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.949, green: 0.929, blue: 0.910, alpha: 1.000)
    } else {
      return UIColor(red: 0.949, green: 0.929, blue: 0.910, alpha: 1.000)
    }
  })
  /// stroke.divider
  public static let strokeDivider = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.961, green: 0.957, blue: 0.929, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.620, green: 0.620, blue: 0.620, alpha: 1.000)
    } else {
      return UIColor(red: 0.961, green: 0.957, blue: 0.929, alpha: 1.000)
    }
  })
  /// stroke.control
  public static let strokeControl = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.969, green: 0.969, blue: 0.969, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.620, green: 0.620, blue: 0.620, alpha: 1.000)
    } else {
      return UIColor(red: 0.969, green: 0.969, blue: 0.969, alpha: 1.000)
    }
  })
  /// stroke.focus
  public static let strokeFocus = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.667, blue: 0.667, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 0.667, blue: 0.667, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.667, blue: 0.667, alpha: 1.000)
    }
  })
  /// stroke.checkOff
  public static let strokeCheckOff = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 0.875, green: 0.855, blue: 0.855, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.620, green: 0.620, blue: 0.620, alpha: 1.000)
    } else {
      return UIColor(red: 0.875, green: 0.855, blue: 0.855, alpha: 1.000)
    }
  })
  /// stroke.photo
  public static let strokePhoto = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.000)
    }
  })
  /// stroke.selection
  public static let strokeSelection = Color(uiColor: UIColor { trait in
    if trait.userInterfaceStyle == .dark {
      return UIColor(red: 1.000, green: 0.561, blue: 0.561, alpha: 1.000)
    } else if trait.accessibilityContrast == .high {
      return UIColor(red: 0.773, green: 0.012, blue: 0.102, alpha: 1.000)
    } else {
      return UIColor(red: 1.000, green: 0.518, blue: 0.518, alpha: 1.000)
    }
  })
}

/// A Figma drop shadow. `blur` is the Figma value as-is; SwiftUI `shadow(radius:)` takes `blur / 2`.
public struct DSShadowStyle: Sendable {
  public let color: Color
  public let x: CGFloat
  public let y: CGFloat
  public let blur: CGFloat
  public let spread: CGFloat
  public init(color: Color, x: CGFloat, y: CGFloat, blur: CGFloat, spread: CGFloat) {
    self.color = color
    self.x = x
    self.y = y
    self.blur = blur
    self.spread = spread
  }
}

public enum DSShadow {
  public static let card = DSShadowStyle(
    color: Color(.sRGB, red: 0.294, green: 0.294, blue: 0.294, opacity: 0.16),
    x: 0,
    y: 4,
    blur: 20,
    spread: 0
  )
  public static let contentCard = DSShadowStyle(
    color: Color(.sRGB, red: 0.337, green: 0.098, blue: 0.098, opacity: 0.16),
    x: 0,
    y: 4,
    blur: 28.8,
    spread: 0
  )
  public static let dialog = DSShadowStyle(
    color: Color(.sRGB, red: 0.710, green: 0.200, blue: 0.200, opacity: 0.13),
    x: 0,
    y: 7,
    blur: 20.4,
    spread: -7
  )
  public static let tabBar = DSShadowStyle(
    color: Color(.sRGB, red: 0.000, green: 0.000, blue: 0.000, opacity: 0.06),
    x: 0,
    y: -4,
    blur: 20,
    spread: 0
  )
  public static let floatingButton = DSShadowStyle(
    color: Color(.sRGB, red: 0.000, green: 0.000, blue: 0.000, opacity: 0.15),
    x: 0,
    y: 4,
    blur: 8,
    spread: 0
  )
}
