import Foundation

struct TodoDocumentCreateValidationRequest {
    let todoId: String
    let title: String
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let guideId: String?
    let subscriptionId: String?
    let anchorRef: AnchorRef?
    let anchorOffset: DateComponents?
    let scheduleRule: ScheduleRule?
    let shiftIntent: ShiftIntent
    let status: TodoStatus
}
