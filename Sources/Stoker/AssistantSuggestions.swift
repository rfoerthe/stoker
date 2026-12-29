import SwiftUI

/// Questions a model can answer from the data the assistant sends: file path,
/// service definition and validation messages. It never sees logs or the live status.
struct SuggestionGroup: Identifiable {
    struct Question: Identifiable {
        let icon: String
        let text: String
        var id: String { icon }
    }

    let id: String
    let title: String
    let questions: [Question]

    static func all(hasFindings: Bool, readOnly: Bool) -> [SuggestionGroup] {
        [understand, check(hasFindings: hasFindings), readOnly ? explore : change]
    }

    private static var understand: SuggestionGroup {
        SuggestionGroup(id: "understand", title: L("Verstehen", "Understand"), questions: [
            Question(icon: "questionmark.circle", text: L("Was macht dieser Dienst?", "What does this service do?")),
            Question(icon: "clock", text: L("Wann wird er gestartet?", "When does it start?")),
            Question(icon: "list.bullet.rectangle", text: L("Was bedeuten die einzelnen Schlüssel?", "What do the individual keys mean?")),
            Question(icon: "power", text: L("Kann ich ihn gefahrlos deaktivieren?", "Is it safe to disable it?"))
        ])
    }

    private static func check(hasFindings: Bool) -> SuggestionGroup {
        SuggestionGroup(id: "check", title: L("Prüfen", "Check"), questions: [
            hasFindings
                ? Question(icon: "checklist", text: L("Wie kann ich die Prüfhinweise beheben?", "How can I resolve these validation issues?"))
                : Question(icon: "checkmark.seal", text: L("Ist die Definition sinnvoll aufgebaut?", "Is the definition set up well?")),
            Question(icon: "exclamationmark.triangle", text: L("Warum könnte der Start fehlschlagen?", "Why might it fail to start?")),
            Question(icon: "lock.shield", text: L("Gibt es Sicherheitsrisiken?", "Are there any security risks?")),
            Question(icon: "person.badge.key", text: L("Mit welchen Rechten läuft er?", "What privileges does it run with?"))
        ])
    }

    private static var change: SuggestionGroup {
        SuggestionGroup(id: "change", title: L("Ändern", "Change"), questions: [
            Question(icon: "calendar", text: L("Wie starte ich ihn täglich um 9 Uhr?", "How can I run it every day at 9 AM?")),
            Question(icon: "arrow.clockwise", text: L("Wie startet er nach einem Absturz neu?", "How can it restart after a crash?")),
            Question(icon: "doc.text", text: L("Wie richte ich Protokolldateien ein?", "How do I set up log files?")),
            Question(icon: "wand.and.stars", text: L("Was kann ich an ihm verbessern?", "What could I improve?"))
        ])
    }

    /// Protected services can't be changed, so these questions only ask for background.
    private static var explore: SuggestionGroup {
        SuggestionGroup(id: "explore", title: L("Mehr erfahren", "Learn More"), questions: [
            Question(icon: "shippingbox", text: L("Zu welcher Software gehört er?", "Which software does it belong to?")),
            Question(icon: "bolt", text: L("Welche Ereignisse lösen ihn aus?", "Which events trigger it?")),
            Question(icon: "point.3.connected.trianglepath.dotted", text: L("Welche Schnittstellen bietet er an?", "What interfaces does it provide?")),
            Question(icon: "waveform.path.ecg", text: L("Wie beobachte ich seine Aktivität?", "How can I monitor its activity?"))
        ])
    }
}

/// One column for each group where they fit, otherwise the groups below each other.
struct SuggestionList: View {
    let groups: [SuggestionGroup]
    let width: CGFloat
    let choose: (String) -> Void

    var body: some View {
        if width >= 640 {
            HStack(alignment: .top, spacing: 16) {
                ForEach(groups) { group in
                    section(group) {
                        VStack(spacing: 8) { cards(group) }
                    }.frame(maxWidth: .infinity)
                }
            }
        } else {
            // Two columns at most, so that four questions never leave a single one over.
            let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: width >= 380 ? 2 : 1)
            VStack(spacing: 18) {
                ForEach(groups) { group in
                    section(group) {
                        LazyVGrid(columns: columns, spacing: 8) { cards(group) }
                    }
                }
            }
        }
    }

    private func section(_ group: SuggestionGroup, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.muted)
                .padding(.leading, 2).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func cards(_ group: SuggestionGroup) -> some View {
        ForEach(group.questions) { question in
            Button { choose(question.text) } label: {
                HStack(spacing: 10) {
                    Image(systemName: question.icon).foregroundStyle(Color.active).frame(width: 20)
                        .accessibilityHidden(true)
                    Text(question.text).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }.buttonStyle(SuggestionCard())
        }
    }
}

private struct SuggestionCard: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        configuration.label.font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(hovered ? Color.focus : Color.paper, in: shape)
            .overlay(shape.strokeBorder(hovered ? Color.active.opacity(0.5) : Color.rule))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}
