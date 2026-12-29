import SwiftUI

struct SignalDialog: View {
    static let symbol = "antenna.radiowaves.left.and.right"
    @ObservedObject var desk: Desk
    let target: Service?
    @State private var query = ""
    @State private var selection: Int32? = SIGTERM
    @FocusState private var searching: Bool

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: Self.symbol).font(.title2)
                .foregroundStyle(Color.active).frame(width: 38, height: 38)
                .background(Color.focus, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Signal senden", "Send Signal")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if let target {
                    Text(verbatim: target.label).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(target.label)
                }
            }
            Spacer()
            if let pid = target?.pid {
                Text(verbatim: "PID \(pid)").font(.system(.callout, design: .monospaced).weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.rail, in: Capsule()).fixedSize()
            }
        }.padding(.horizontal, 20).padding(.vertical, 16)
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("Name, Nummer oder Beschreibung", "Name, number, or description"), text: $query)
                .textFieldStyle(.plain).focused($searching).accessibilityLabel(L("Signale suchen", "Search Signals"))
            if !query.isEmpty {
                Button {
                    query = ""
                    searching = true
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).accessibilityLabel(L("Suche löschen", "Clear Search"))
            }
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(searching ? Color.accentColor : Color.rule,
                                                         lineWidth: searching ? 2 : 1))
        .onChange(of: query) { _, value in
            let matches = ProcessSignal.matching(value)
            if matches.count == 1 { selection = matches.first?.id }
            else if !matches.contains(where: { $0.id == selection }) { selection = nil }
        }
    }

    private func rows(_ signals: [ProcessSignal]) -> some View {
        ForEach(signals) { signal in
            HStack(spacing: 12) {
                Text(verbatim: String(signal.id)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 22, alignment: .trailing)
                Text(verbatim: signal.title).font(.system(.body, design: .monospaced).weight(.medium))
                    .frame(width: 96, alignment: .leading)
                Text(signal.summary)
                Spacer(minLength: 0)
                if signal.id == SIGKILL {
                    Image(systemName: "exclamationmark.triangle").help(signal.explanation)
                }
            }
            .frame(minHeight: 28).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .tag(signal.id)
        }
    }

    private func send(_ signal: ProcessSignal) {
        guard let target, desk.canSendSignal(to: target) else { return }
        desk.tool = nil
        DispatchQueue.main.async { desk.run(.stop, for: [target], signal: signal) }
    }

    var body: some View {
        let matches = ProcessSignal.matching(query)
        let selected = matches.first { $0.id == selection }
        let valid = target.map(desk.canSendSignal) == true
        VStack(spacing: 0) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                search
                List(selection: $selection) {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Section(L("Häufig verwendet", "Frequently Used")) { rows(ProcessSignal.common) }
                        Section(L("Weitere Signale", "Other Signals")) { rows(ProcessSignal.other) }
                    } else {
                        rows(matches)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .background(Color.paper)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(height: 264)
                .accessibilityLabel(L("Signale", "Signals"))
                .overlay {
                    if matches.isEmpty {
                        ContentUnavailableView(L("Kein passendes Signal", "No Matching Signal"), systemImage: "magnifyingglass",
                                               description: Text(L("Versuche einen anderen Namen oder eine Nummer von 1 bis 31.", "Try another name or a number from 1 to 31.")))
                    }
                }
                Label {
                    if !valid {
                        Text(L("Der Prozess ist nicht mehr verfügbar. Schließe den Dialog und prüfe den Dienststatus.", "This process is no longer available. Close the dialog and check the service status."))
                    } else if let selected {
                        Text(selected.explanation)
                    } else {
                        Text(L("Wähle ein Signal aus, um seine Wirkung zu sehen.", "Select a signal to see what it does."))
                    }
                } icon: {
                    if !valid || selected?.id == SIGKILL {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    } else {
                        Image(systemName: "info.circle").foregroundStyle(Color.active)
                    }
                }
                .font(.callout).foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 34, alignment: .topLeading)
            }
            .padding(.horizontal, 20).padding(.vertical, 16).background(Color.canvas)
            Divider()
            HStack(spacing: 10) {
                Text(matches.count == 1 ? "1 Signal" : L("\(matches.count) Signale", "\(matches.count) signals"))
                    .monospacedDigit().font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(L("Abbrechen", "Cancel"), role: .cancel) { desk.tool = nil }.keyboardShortcut(.cancelAction)
                Button(selected.map { L("\($0.title) senden …", "Send \($0.title)…") } ?? L("Signal senden …", "Send Signal…")) {
                    if let selected { send(selected) }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled(selected == nil || !valid)
            }.padding(.horizontal, 20).padding(.vertical, 15)
        }
        .frame(width: 548)
        .background(Color.paper)
    }
}
