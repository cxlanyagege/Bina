import SwiftUI

struct AutomationTimeFields: View {
    static let defaultHours = AutomationSchedule.Hours(startMinute: 9 * 60, endMinute: 18 * 60)

    @Binding var schedule: AutomationSchedule
    @State private var previousHours = Self.defaultHours

    var body: some View {
        LabeledContent("星期") {
            HStack(spacing: 4) {
                ForEach(AutomationWeekday.allCases) { day in
                    Toggle(
                        day.shortTitle,
                        isOn: Binding(
                            get: { schedule.weekdays.contains(day) },
                            set: { selected in
                                if selected {
                                    schedule.weekdays.insert(day)
                                } else {
                                    schedule.weekdays.remove(day)
                                }
                            }
                        )
                    )
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .accessibilityLabel("周\(day.shortTitle)")
                }
            }
        }
        Toggle("全天", isOn: allDay)
        if let hours = schedule.hours {
            DatePicker("开始时间", selection: clockBinding(\.startMinute), displayedComponents: .hourAndMinute)
                .environment(\.timeZone, .gmt)
            DatePicker(
                hours.spansMidnight ? "次日结束时间" : "结束时间",
                selection: clockBinding(\.endMinute), displayedComponents: .hourAndMinute
            )
            .environment(\.timeZone, .gmt)
        }
        if schedule.weekdays.isEmpty {
            Text("请选择至少一天。").foregroundStyle(.secondary).font(.footnote)
        } else if schedule.hours?.isValid == false {
            Text("请选择不同的起止时间，或选用「全天」。").foregroundStyle(.secondary).font(.footnote)
        }
    }

    private var allDay: Binding<Bool> {
        Binding(
            get: { schedule.hours == nil },
            set: { isAllDay in
                if isAllDay, let hours = schedule.hours {
                    previousHours = hours
                    schedule.hours = nil
                } else if !isAllDay, schedule.hours == nil {
                    schedule.hours = previousHours
                }
            }
        )
    }

    private func clockBinding(_ minute: WritableKeyPath<AutomationSchedule.Hours, Int>) -> Binding<Date> {
        // Use a fixed UTC day so the control can represent every wall-clock minute.
        Binding(
            get: {
                let time = (schedule.hours ?? previousHours)[keyPath: minute]
                return Date(timeIntervalSinceReferenceDate: TimeInterval(time * 60))
            },
            set: { date in
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = .gmt
                let time = calendar.dateComponents([.hour, .minute], from: date)
                if let hour = time.hour, let timeMinute = time.minute {
                    schedule.hours?[keyPath: minute] = hour * 60 + timeMinute
                }
            }
        )
    }
}
