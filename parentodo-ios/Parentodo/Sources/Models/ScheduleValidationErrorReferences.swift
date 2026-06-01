import Foundation

extension ScheduleResolver {
    fileprivate static let shiftValidationErrorType =
        ScheduleShiftService.ShiftValidationError.self
    fileprivate static let intervalValidationErrorType =
        ScheduleIntervalValidator.ValidationError.self
}
