#if DEBUG
import SwiftUI

// Specimens of the control components: chip, tag, segmented control, toggle styles, text field.
// Every state each one can be in is drawn once. Focus and press cannot be forced offscreen, so
// those states draw the component's face.

// MARK: - Chip and tag

extension DSCatalog {
    static var chipSpecimens: [DSSpecimen] {
        let chip = DSNodeSize.height(DSControlHeight.chip)
        let option = DSNodeSize.height(DSControlHeight.field)
        return [
            specimen(.chip, "time", node: chip) {
                DSChip(.time(time: "9:00"), accessibilityIdentifier: "specimen-chip-time")
            },
            specimen(.chip, "time.dateWeekday", node: chip) {
                DSChip(
                    .time(time: "9:00", date: "11/15", weekday: "土"),
                    accessibilityIdentifier: "specimen-chip-time-date"
                )
            },
            specimen(.chip, "date", node: chip) {
                DSChip(.date("2026/11/15 (日)"), accessibilityIdentifier: "specimen-chip-date")
            },
            specimen(.chip, "header", node: chip) {
                DSChip(.header("全選択"), accessibilityIdentifier: "specimen-chip-header") {}
            },
            specimen(.chip, "header.disabled", node: chip) {
                DSChip(.header("全選択"), accessibilityIdentifier: "specimen-chip-header-disabled") {}.disabled(true)
            },
            specimen(.chip, "option.unselected", node: option) {
                DSChip(.option("男の子", isSelected: false), accessibilityIdentifier: "specimen-chip-option") {}
            },
            specimen(.chip, "option.selected", node: option) {
                DSChip(.option("男の子", isSelected: true), accessibilityIdentifier: "specimen-chip-option-selected") {}
            },
            specimen(.chip, "option.disabled", node: option) {
                DSChip(.option("男の子", isSelected: true), accessibilityIdentifier: "specimen-chip-option-disabled") {}
                    .disabled(true)
            }
        ]
    }

    static var tagSpecimens: [DSSpecimen] {
        let role = DSTextRole.captionTag.config
        let node = DSNodeSize.height(role.size * role.lineHeight + DSSpacing.space4 * 2)
        return ["毎週", "2週間ごと"].enumerated().map { index, title in
            specimen(.tag, "tag.\(index)", node: node) { DSTag(title) }
        }
    }
}

// MARK: - Segmented control

extension DSCatalog {
    private static func segmentSpecimen(
        _ name: String, titles: [String], selected: Int, enabled: Bool = true
    ) -> DSSpecimen {
        let node = DSNodeSize.size(width: DSComponentWidth.pageContent, height: DSControlHeight.field)
        return specimen(.segmentedControl, name, node: node) {
            DSSegmentedControl(
                selection: .constant(selected),
                segments: titles.enumerated().map {
                    DSSegment(
                        $0.offset, title: $0.element,
                        accessibilityIdentifier: "specimen-segment-\(name)-\($0.offset)"
                    )
                }
            )
            .disabled(!enabled)
            .frame(width: DSComponentWidth.pageContent)
        }
    }

    static var segmentedControlSpecimens: [DSSpecimen] {
        let three = ["週", "月", "年"]
        let four = ["日", "週", "月", "年"]
        return [
            segmentSpecimen("three.first", titles: three, selected: 0),
            segmentSpecimen("three.middle", titles: three, selected: 1),
            segmentSpecimen("three.last", titles: three, selected: 2),
            segmentSpecimen("four.first", titles: four, selected: 0),
            segmentSpecimen("four.last", titles: four, selected: 3),
            segmentSpecimen("three.disabled", titles: three, selected: 1, enabled: false)
        ]
    }
}

// MARK: - Toggle styles

extension DSCatalog {
    private enum ToggleState: CaseIterable {
        case on, off, disabled

        var isOn: Bool { self != .off }
        var isEnabled: Bool { self != .disabled }
    }

    static var toggleSpecimens: [DSSpecimen] {
        let track = DSNodeSize.size(width: DSComponentWidth.toggleTrack, height: DSControlHeight.toggle)
        let check = DSNodeSize.square(DSControlHeight.check)
        let switches = ToggleState.allCases.map { state in
            specimen(.toggle, "switch.\(state)", node: track) {
                Toggle("specimen", isOn: .constant(state.isOn)).toggleStyle(.dsSwitch).labelsHidden()
                    .accessibilityIdentifier("specimen-switch-\(state)").disabled(!state.isEnabled)
            }
        }
        let checks = ToggleState.allCases.map { state in
            specimen(.toggle, "check.\(state)", node: check) {
                Toggle("specimen", isOn: .constant(state.isOn)).toggleStyle(.dsCheck).labelsHidden()
                    .accessibilityIdentifier("specimen-check-\(state)").disabled(!state.isEnabled)
            }
        }
        let glyph = specimen(.toggle, "checkGlyph.on", node: check, rendering: .face) {
            DSCheckGlyph(isOn: true, isEnabled: true)
        }
        return switches + checks + [glyph]
    }
}

// MARK: - Text field

extension DSCatalog {
    private static var fieldRows: [DSTextField.Lines] { DSTextField.Lines.allCases }

    private static func fieldHeight(_ lines: DSTextField.Lines) -> CGFloat {
        lines == .single ? DSControlHeight.field : DSControlHeight.fieldMultiline
    }

    private static func titleHeight() -> CGFloat {
        let config = DSTextRole.titleSection.config
        return config.size * config.lineHeight + DSSpacing.space8
    }

    static var textFieldSpecimens: [DSSpecimen] {
        // The live field with the three states the environment and parameters can drive.
        let live = fieldRows.flatMap { lines -> [DSSpecimen] in
            let node = DSNodeSize.size(width: DSComponentWidth.pageContent, height: fieldHeight(lines))
            return [
                specimen(.textField, "\(lines).idle", node: node) {
                    DSTextField(
                        .placeholder("ハル"), text: .constant(""), lines: lines,
                        accessibilityIdentifier: "specimen-field-idle"
                    )
                    .frame(width: DSComponentWidth.pageContent)
                },
                specimen(.textField, "\(lines).invalid", node: node) {
                    DSTextField(
                        .placeholder("ハル"), text: .constant(""), lines: lines,
                        validation: .invalid(message: "お名前を入力してください"),
                        accessibilityIdentifier: "specimen-field-invalid"
                    )
                    .frame(width: DSComponentWidth.pageContent)
                },
                specimen(.textField, "\(lines).disabled", node: node) {
                    DSTextField(
                        .placeholder("ハル"), text: .constant(""), lines: lines,
                        accessibilityIdentifier: "specimen-field-disabled"
                    )
                    .disabled(true)
                    .frame(width: DSComponentWidth.pageContent)
                },
                specimen(.textField, "\(lines).titled", node: .size(
                    width: DSComponentWidth.pageContent, height: fieldHeight(lines) + titleHeight()
                )) {
                    DSTextField(
                        .titled("お名前", placeholder: "ハル"), text: .constant(""), lines: lines,
                        accessibilityIdentifier: "specimen-field-titled"
                    )
                    .frame(width: DSComponentWidth.pageContent)
                }
            ]
        }
        let focused = fieldRows.map { lines in
            specimen(
                .textField, "\(lines).focused",
                node: .size(width: DSComponentWidth.pageContent, height: fieldHeight(lines)), rendering: .face
            ) {
                DSFieldChrome(lines: lines, state: .focused) { Text("ハル").dsText(.body, ink: .input) }
                    .frame(width: DSComponentWidth.pageContent)
            }
        }
        return live + focused
    }
}
#endif
