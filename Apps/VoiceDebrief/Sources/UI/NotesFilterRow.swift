import SwiftUI

/// The one small row of filters in Notes: each is a menu until chosen, then a chip that takes it off.
struct NotesFilterRow: View {
    @Binding var filter: NoteFilter
    let people: [NotePerson]
    let hasReceived: Bool
    let chooseDates: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if hasReceived { received }
                project
                person
                date
            }
            .font(.subheadline)
            .buttonStyle(.bordered)
            .tint(.secondary)
        }
        .contentMargins(.bottom, 0, for: .scrollContent)
    }

    private func chip(_ title: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: "xmark.circle.fill")
            }
            .foregroundStyle(Color.primary)
        }
        .accessibilityLabel("Remove the filter \(title)")
    }

    @ViewBuilder private var received: some View {
        if filter.received {
            chip(String(localized: "Received")) { filter.received = false }
        } else {
            Menu("All") {
                Button("All", systemImage: "checkmark") { filter.received = false }
                Button("Received") { filter.received = true }
            }
        }
    }

    @ViewBuilder private var project: some View {
        if let id = filter.project, let found = ProjectStore.shared.project(id) {
            chip(found.name) { filter.project = nil }
        } else if !ProjectStore.shared.all.isEmpty {
            Menu("Project") {
                ForEach(ProjectStore.shared.all) { each in
                    Button(each.name, systemImage: each.symbol.image) { filter.project = each.id }
                }
            }
        }
    }

    @ViewBuilder private var person: some View {
        if let key = filter.person {
            chip(people.first { $0.id == key }?.name ?? key) { filter.person = nil }
        } else if !people.isEmpty {
            Menu("Person") {
                PersonMenuItems(people: people, filter: $filter)
            }
        }
    }

    @ViewBuilder private var date: some View {
        if let date = filter.date {
            chip(date.label) { filter.date = nil }
        } else {
            Menu("Date") {
                DateMenuItems(filter: $filter, chooseDates: chooseDates)
            }
        }
    }
}

struct PersonMenuItems: View {
    let people: [NotePerson]
    @Binding var filter: NoteFilter

    var body: some View {
        ForEach(people) { each in
            Button(each.name) { filter.person = each.id }
        }
    }
}

struct DateMenuItems: View {
    @Binding var filter: NoteFilter
    let chooseDates: () -> Void

    var body: some View {
        Button("Today") { filter.date = .today }
        Button("This week") { filter.date = .week }
        Button("This month") { filter.date = .month }
        Button("Choose dates…", action: chooseDates)
    }
}

/// Two days, both included.
struct DateRangeSheet: View {
    let chosen: (DateFilter) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var from = Date()
    @State private var to = Date()

    var body: some View {
        NavigationStack {
            Form {
                DatePicker(String(localized: "dates.from", defaultValue: "From"), selection: $from, displayedComponents: .date)
                DatePicker(String(localized: "dates.to", defaultValue: "To"), selection: $to, displayedComponents: .date)
            }
            .navigationTitle("Dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        chosen(.range(from, to))
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
