import Foundation

/// One planned shift: the target, the rows it may touch, the anchors the replay needs, and the civil today.
struct ShiftPlanContext {
    let target: Todo
    let allTodos: [Todo]
    let anchorDates: [String: Date]
    let today: String
}

/// The shift feasibility the schedule sheet asks for. The Store supplies the anchor dates, calendar and today;
/// the planning and the past-window floor stay in Models.
/// U19: the one Guide-versus-Custom branch. A Guide Todo asks for the intent step and replays the
/// solo-relative planner; a Custom Todo moves straight to the chosen start.
enum ShiftPath {
    case chooseIntent
    case directCustomMove
}

extension Todo {
    var shiftPath: ShiftPath {
        guideId == nil ? .directCustomMove : .chooseIntent
    }
}

/// The shift feasibility the schedule sheet asks for. The Store supplies the anchor dates, calendar and today;
/// the planning and the past-window floor stay in Models.
extension ScheduleShiftService {
    /// The stepper's one question: does this offset keep every written row on or after today? A Custom Todo
    /// moves straight to the offset start; a Guide Todo replays the solo-relative planner.
    static func stepperFeasibility(
        _ context: ShiftPlanContext,
        offset: DateComponents,
        calendar: Calendar
    ) -> ShiftFeasibility {
        switch context.target.shiftPath {
        case .directCustomMove:
            guard let start = Date.fromISODateString(context.target.windowStart),
                  let targetStart = offset.applyingAsSingleTodoOffset(to: start, calendar: calendar) else {
                return .refusedPastWindow
            }
            return customFeasibility(
                target: context.target,
                newStartDate: targetStart.isoDateString,
                today: context.today
            )
        case .chooseIntent:
            return moveFeasibility(context, offset: offset, mode: .soloRelative)
        }
    }

    static func moveFeasibility(
        _ context: ShiftPlanContext,
        offset: DateComponents,
        mode: TodoShiftMode
    ) -> ShiftFeasibility {
        do {
            return .evaluate(try plannedMove(context, offset: offset, mode: mode), today: context.today)
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    static func customFeasibility(target: Todo, newStartDate: String, today: String) -> ShiftFeasibility {
        do {
            let row = try shiftCustomTodo(target: target, newStartDate: newStartDate)
            return .evaluate([row], today: today)
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    static func plannedMove(
        _ context: ShiftPlanContext,
        offset: DateComponents,
        mode: TodoShiftMode
    ) throws -> [Todo] {
        switch mode {
        case .chain:
            return try shiftWithChain(
                target: context.target,
                allTodos: context.allTodos,
                offset: offset,
                anchorDates: context.anchorDates,
                today: context.today
            )
        case .soloRelative, .soloPinned:
            return try shiftSolo(
                target: context.target,
                allTodos: context.allTodos,
                offset: offset,
                intent: mode == .soloPinned ? .pinned : .relative,
                anchorDates: context.anchorDates,
                today: context.today
            )
        }
    }
}
