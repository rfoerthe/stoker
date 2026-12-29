import SwiftUI
import AppKit

func copyText(_ text:String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType:.string)
}

private struct XcodeButton: View {
    @ObservedObject var desk: Desk
    @State private var hovered = false

    var body: some View {
        if let app = desk.xcodeForSelection {
            Button { desk.openInXcode() } label: {
                Image(nsImage: app.icon).resizable().scaledToFit().frame(width: 22, height: 22)
                    .frame(width: 28, height: 28)
                    .background(hovered ? Color.secondary.opacity(0.13) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help(desk.xcodeActionTitle)
            .accessibilityLabel(desk.xcodeActionTitle)
            .accessibilityIdentifier("openXMLInXcode")
        }
    }
}

private struct CodeView: View {
    var text:String
    var name:String
    var xmlEditor: Desk? = nil
    @State private var search = ""
    var body: some View {
        let output = search.isEmpty ? text : text.components(separatedBy:.newlines)
            .filter { $0.localizedCaseInsensitiveContains(search) }.joined(separator:"\n")
        VStack(spacing:0) {
            HStack(spacing: xmlEditor == nil ? 8 : 5) {
                Text(name).font(.headline).fixedSize()
                Spacer(minLength: 0)
                TextField(L("Suchen", "Search"),text:$search).textFieldStyle(.roundedBorder).frame(maxWidth:200)
                if let xmlEditor { XcodeButton(desk: xmlEditor) }
                GlyphButton("doc.on.doc",L("\(name) kopieren", "Copy \(name)")){copyText(text)}
            }.padding(.horizontal,xmlEditor == nil ? 18 : 12).frame(height:52)
            Divider()
            if xmlEditor != nil {
                XMLText(text: output.isEmpty ? L("Keine Treffer", "No Results") : output)
            } else {
                ScrollView([.vertical,.horizontal]) {
                    Text(verbatim:output.isEmpty ? L("Keine Treffer", "No Results") : output)
                        .font(.system(size:12.5,design:.monospaced)).lineSpacing(4).textSelection(.enabled).fixedSize()
                        .padding(18)
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
        }.background(Color.paper)
    }
}

// Keep the XML selectable and wrap long values inside the preview column.
private struct XMLText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 10, height: 14)
        view.textContainer?.widthTracksTextView = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        view.setAccessibilityLabel(L("XML-Vorschau", "XML Preview"))
        guard view.string != text,
              let storage = view.textStorage else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = []
        paragraph.defaultTabInterval = 15
        paragraph.lineSpacing = 4
        paragraph.lineBreakMode = .byWordWrapping
        let content = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        let full = NSRange(location: 0, length: content.length)
        Self.tags?.enumerateMatches(in: text, range: full) { match, _, _ in
            guard let match else { return }
            let key = match.range(at: 1)
            content.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: match.range)
            if key.location != NSNotFound {
                content.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: key)
            }
        }
        storage.setAttributedString(content)
    }

    private static let tags = try? NSRegularExpression(pattern: #"<key>([^<]*)</key>|<[^>]+>"#)
}

private struct RuntimeInspector:View {
    let job:Service
    var revision:Int
    @State private var response:String?
    var body:some View {
        VStack(spacing: 0) {
            if !job.loaded { CodeView(text: job.runtimeTitle, name: L("Laufzeitstatus", "Runtime Status")) }
            else if let response {CodeView(text:response,name:L("Laufzeitstatus", "Runtime Status"))}
            else {ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)}
        }.task(id:revision){
            guard job.loaded else { response = nil; return }
            let result = await Task.detached { () -> String in
                do {return try Services.inspect(job)}catch{return error.localizedDescription}
            }.value
            if !Task.isCancelled {response = result}
        }
    }
}

private struct TabBar:View {
    @ObservedObject var desk:Desk
    var body: some View {
        ViewThatFits(in:.horizontal) {
            tabs(true)
            tabs(false)
        }.frame(height:43)
    }
    private func tabs(_ labeled: Bool) -> some View {
        HStack(spacing:labeled ? 17:12) {
            ForEach(desk.availableTabs) { tab in
                let current = desk.tab == tab
                Button { desk.tab = tab } label: {
                    HStack(spacing:6){
                        Image(systemName:tab.symbol).font(.system(size:13,weight:.medium))
                        if labeled || current {Text(tab.title).font(.system(size:13,weight:current ? .semibold:.medium))}
                    }
                    .padding(.horizontal,labeled ? 1:5).frame(height:43)
                    .overlay(alignment:.bottom){
                        if current {RoundedRectangle(cornerRadius:1.5).fill(Color.brand).frame(height:2.5)}
                    }.foregroundStyle(current ? Color.active : Color.muted).fixedSize().contentShape(Rectangle())
                }.buttonStyle(.plain).help(tab.title)
            }
            Spacer(minLength:0)
            if desk.tab == .form {
                let hint = desk.showsXML ? L("XML-Vorschau ausblenden", "Hide XML Preview") : L("XML-Vorschau einblenden", "Show XML Preview")
                Button {
                    desk.showsXML.toggle()
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(desk.showsXML ? Color.active : Color.muted)
                        .frame(width: 34, height: 28)
                        .background(desk.showsXML ? Color.focus : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(hint).accessibilityLabel(hint)
                .accessibilityIdentifier("toggleXMLPreview")
                .accessibilityAddTraits(desk.showsXML ? .isSelected : [])
            }
        }.padding(.horizontal,21)
    }
}

struct RemoveDefinitionMenuItem: View {
    @ObservedObject var desk: Desk
    let job: Service

    var body: some View {
        if desk.canRemoveDefinition(job) {
            Divider()
            Button(role: .destructive) {
                desk.trash(job)
            } label: {
                Label(L("Jobdefinition löschen …", "Delete Job Definition…"), systemImage: "trash")
            }.disabled(desk.busy)
        }
    }
}

private struct DetailMenu:View {
    @ObservedObject var desk:Desk
    let job:Service

    private func action(_ command: ServiceAction) -> some View {
        Button(command.title) { desk.run(command) }
            .disabled(!desk.canRun(command, on: job))
    }

    var body:some View {
        Menu {
            Button(L("Notizen …", "Notes…")){desk.tool = .notes}
            Button(L("Im Finder zeigen", "Show in Finder")){NSWorkspace.shared.activateFileViewerSelecting([job.url])}.disabled(desk.temporary)
            if desk.xcodeForSelection != nil {
                Button(desk.xcodeActionTitle) { desk.openInXcode() }
            }
            Button(L("Pfad kopieren", "Copy Path")){copyText(job.url.path)}
            Button(L("XML kopieren", "Copy XML")){copyText(desk.xmlText)}
            Button(L("Als Datei exportieren …", "Export as File…")){desk.export()}
            Button(L("Duplizieren …", "Duplicate…")){desk.duplicate(job, fields: desk.draft)}.disabled(!job.canDuplicate)
            Button(L("Als Vorlage sichern …", "Save as Template…")){desk.create(desk.draft,template:true)}
            Divider()
            Button(L("Umbenennen …", "Rename…")) { desk.openRenameDialog(for: job) }
                .disabled(!desk.canOpenRenameDialog(for: job))
            Button(L("Änderungen verwerfen", "Discard Changes")){desk.revert()}.disabled(!desk.canRevert)
            if Services.canManage(job) {
                Divider()
                Group {
                    action(.reload)
                    action(.restart)
                    action(job.pauseAction)
                    Button(L("Signal senden …", "Send Signal…"), action: desk.openSignalDialog)
                        .disabled(!desk.canOpenSignalDialog)
                }.disabled(desk.busy)
            }
            if [.customAgent,.customDaemon].contains(job.domain) && (preferences.stringArray(forKey:job.domain.rawValue) ?? []).contains(job.id) {
                Button(L("Aus der Liste entfernen", "Remove from List")){
                    guard desk.discardOK() else { return }
                    desk.paths([job.url],add:false,domain:job.domain); desk.bind(nil); desk.refresh()
                }
            }
            RemoveDefinitionMenuItem(desk: desk, job: job)
        }label:{
            Image(systemName:"ellipsis.circle").font(.system(size:18)).foregroundStyle(Color.muted).frame(width:24,height:28)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L("Weitere Aktionen", "More Actions"))
    }
}

private struct Header:View {
    @ObservedObject var desk:Desk
    var job:Service
    private func actionButtons<Style: LabelStyle>(_ style: Style) -> some View {
        let load: ServiceAction = job.loaded ? .unload : .load
        let start: ServiceAction = job.hasRunningProcess ? .stop : .start
        let loadBlock = desk.restriction(for: load, on: job)
        let startBlock = desk.restriction(for: start, on: job)
        return HStack(spacing: 12) {
            Button { desk.run(load) } label: {
                Label(load.title, systemImage: job.loaded ? "eject" : "arrow.down.to.line").labelStyle(style)
            }.buttonStyle(CapsuleButton())
                .disabled(loadBlock != nil).help(loadBlock ?? load.title)
            Button { desk.run(start) } label: {
                Label(start.title, systemImage: job.hasRunningProcess ? "stop.fill" : "play.fill").labelStyle(style)
            }.buttonStyle(CapsuleButton(primary: true))
                .disabled(startBlock != nil).help(startBlock ?? start.title)
        }
        .fixedSize()
    }

    private func processButtons(pid: Int) -> some View {
        let action = job.pauseAction
        return HStack(spacing: 4) {
            GlyphButton(SignalDialog.symbol, L("Signal an PID \(pid) senden …", "Send Signal to PID \(pid)…"), .active, size: 14,
                        perform: desk.openSignalDialog)
                .background(Color.focus, in: RoundedRectangle(cornerRadius: 7))
                .disabled(!desk.canOpenSignalDialog)
                .accessibilityIdentifier("sendSignal")
            GlyphButton(action == .resume ? "play.fill" : "pause.fill",
                        "\(action.title) (PID \(pid))", .active, size: 13) {
                guard desk.canTogglePause(for: job) else { return }
                desk.run(action, for: [job])
            }
            .background(Color.focus, in: RoundedRectangle(cornerRadius: 7))
            .disabled(!desk.canTogglePause(for: job))
            .accessibilityIdentifier(action == .resume ? "resumeProcess" : "pauseProcess")
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:18){
            HStack(spacing:13) {
                ServiceIcon(job:job,big:true)
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:7){
                        Text(job.shortName).font(.system(size:21,weight:.bold)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                        if let protection = job.protection {
                            Image(systemName: "lock.fill").foregroundStyle(Color.muted)
                                .accessibilityLabel(protection.title).help(protection.reason)
                        }
                        if desk.dirty {Circle().fill(.orange).frame(width:7,height:7).help(L("Ungesicherte Änderungen", "Unsaved Changes"))}
                    }
                    Text(job.label).font(.system(size:12.5)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }.frame(maxWidth:.infinity,alignment:.leading).help(job.label)
                HStack(spacing:7) {
                    let starred = desk.favorites.contains(job.id)
                    GlyphButton(starred ? "star.fill":"star",L("Favorit umschalten", "Toggle Favorite"),starred ? .orange:.muted,size:16){desk.favorite(job)}
                    GlyphButton(desk.notes[job.id] == nil ? "note.text":"note.text.badge.plus",L("Notizen", "Notes"),desk.notes[job.id] == nil ? .muted:.active,size:16){desk.tool = .notes}
                    if desk.canRemoveDefinition(job) {
                        GlyphButton("trash", L("Jobdefinition löschen (⌘⌫)", "Delete Job Definition (⌘⌫)"), .red, size: 16) {
                            desk.trash(job)
                        }.disabled(desk.busy)
                    }
                    DetailMenu(desk:desk,job:job)
                    if desk.dirty {
                        HStack(spacing: 7) {
                            Button(L("Verwerfen", "Discard")) { desk.revert() }
                                .buttonStyle(CapsuleButton())
                                .help(desk.temporary ? L("Ungesicherten Entwurf verwerfen", "Discard unsaved draft") : L("Alle ungesicherten Änderungen verwerfen", "Discard all unsaved changes"))
                                .accessibilityIdentifier("discardServiceChanges")
                                .disabled(!desk.canRevert)
                            Button(L("Sichern", "Save")) { desk.save() }
                                .buttonStyle(CapsuleButton(primary: true))
                                .disabled(desk.busy)
                        }.fixedSize().padding(.leading, 4)
                    }
                }
            }
            HStack(spacing:12){
                VStack(alignment: .leading, spacing: 4) {
                    if job.domain != .templates {
                        Text(job.statusKnown && job.loaded ? L("Jetzt · Geladen", "Now · Loaded") : L("Jetzt", "Now"))
                            .font(.caption).foregroundStyle(Color.muted)
                    }
                    if let progress = desk.progress(for: job) {
                        ServiceProgressLabel(text: progress)
                            .padding(.horizontal, 10).frame(height: 25)
                            .background(Color.focus, in: Capsule())
                    } else {
                        HStack(spacing: 8) {
                            HStack(spacing:6){
                                Circle().fill(job.statusColor).frame(width:7,height:7)
                                Text(job.runtimeTitle).font(.system(size:12,weight:.semibold))
                            }.foregroundStyle(job.statusColor).padding(.horizontal,10).frame(height:25)
                                // Keep the PID controls in place when the status changes.
                                .frame(minWidth: job.hasRunningProcess ? 84 : nil)
                                .background(job.statusColor.opacity(0.10),in:Capsule()).fixedSize()
                            if job.hasRunningProcess, let pid = job.pid {
                                HStack(spacing: 4) {
                                    Text(verbatim: "PID \(pid)")
                                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Color.muted).textSelection(.enabled)
                                    if Services.canManage(job) && !desk.temporary {
                                        processButtons(pid: pid)
                                    }
                                }.fixedSize()
                            }
                        }
                    }
                }
                Spacer(minLength:0)
                if job.domain == .templates {
                    Button(L("Als Dienst anlegen", "Create Service")){desk.create(job.plist)}.buttonStyle(CapsuleButton(primary:true))
                } else if Services.canManage(job) && !desk.temporary {
                    if desk.executing && desk.transition == nil && desk.saveProgress == nil {ProgressView().controlSize(.small)}
                    ViewThatFits(in: .horizontal) {
                        actionButtons(.titleAndIcon)
                        actionButtons(.titleOnly)
                        actionButtons(.iconOnly)
                    }
                } else if job.readOnly && job.canDuplicate {
                    Button(L("Kopie anlegen", "Create Copy")) { desk.duplicate(job, fields: desk.draft) }
                        .buttonStyle(CapsuleButton())
                        .help(L("Eine bearbeitbare Kopie mit eigener Kennung erstellen", "Create an editable copy with its own label"))
                }
            }
        }.padding(.horizontal,23).padding(.top,21).padding(.bottom,15)
    }
}
private struct ResultsBar:View {
    @ObservedObject var desk:Desk
    var job:Service
    var index:Int {desk.issueIndex}
    var body:some View {
        let list = desk.findings
        HStack(spacing:8) {
            if desk.externalChange {
                Label(L("Datei wurde extern geändert", "File changed outside Stoker"),systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button(L("Neu einlesen", "Read Again")){desk.revert()}.disabled(!desk.canRevert)
            } else if list.isEmpty {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.mintGreen)
                Text(desk.dirty ? L("Entwurf geprüft", "Draft checked") : L("Definition geprüft", "Definition checked")).fontWeight(.medium)
            } else {
                let finding = list[min(index,list.count-1)]
                Image(systemName:finding.severe ? "exclamationmark.circle.fill":"exclamationmark.triangle.fill").foregroundStyle(finding.severe ? .red:.orange)
                Text(finding.message).lineLimit(2).help(finding.message)
                if list.count > 1 {
                    GlyphButton("chevron.left",L("Vorheriger Hinweis", "Previous Issue"),size:11){desk.issueIndex = (index+list.count-1)%list.count}
                    Text("\(min(index+1,list.count))/\(list.count)").monospacedDigit()
                    GlyphButton("chevron.right",L("Nächster Hinweis", "Next Issue"),size:11){desk.issueIndex = (index+1)%list.count}
                }
            }
            Spacer(minLength:0)
            if list.isEmpty {
                Button {NSWorkspace.shared.activateFileViewerSelecting([job.url])} label:{
                    Label(job.url.lastPathComponent,systemImage:"folder").lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.plain).help(job.url.path)
            }
        }.font(.system(size:12)).foregroundStyle(Color.muted).padding(.horizontal,20).frame(height:45).background(Color.paper)
    }
}
private struct EditorPane: View {
    @ObservedObject var desk: Desk
    let job: Service

    var body: some View {
        GeometryReader { area in
            let minimumForm = min(440, max(320, floor(area.size.width * 0.53)))
            let minimumXML = min(area.size.width - minimumForm - 1, max(212, floor(area.size.width * 0.36)))
            HSplitView {
                GeometryReader { pane in
                    StandardEditor(plist: desk.editable, onSchedule: { desk.tool = .schedule },
                                   daemon: job.domain.daemon, readOnly: job.readOnly, homebrew: job.homebrew != nil)
                        .id(desk.editorID)
                        .environment(\.narrowEditor, pane.size.width < 440)
                }
                .frame(minWidth: minimumForm, idealWidth: max(minimumForm, area.size.width * 0.55))
                if desk.showsXML {
                    CodeView(text: desk.xmlText, name: "XML", xmlEditor: desk)
                        .frame(minWidth: max(0, minimumXML), idealWidth: max(212, area.size.width * 0.45))
                }
            }
        }
    }
}

private struct ProtectionNotice: View {
    let protection: DefinitionProtection
    let canCopy: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield").font(.system(size: 17)).foregroundStyle(Color.active)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(protection.title).font(.headline).foregroundStyle(Color.ink)
                Text(protection.reason + " " + protection.guidance(canCopy: canCopy))
                    .font(.callout).lineSpacing(2).foregroundStyle(Color.ink)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 11)
        .background(Color.focus)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("definitionProtection")
    }
}

struct DetailView:View {
    @ObservedObject var desk:Desk
    var job:Service
    @ViewBuilder private var panel: some View {
        switch desk.tab {
        case .form:
            VStack(spacing: 0) {
                if let protection = job.protection {
                    ProtectionNotice(protection: protection, canCopy: job.canDuplicate)
                    Divider()
                } else if let brew = job.homebrew {
                    Label(job.url == brew.configuration
                          ? L("Beim Laden verwendet Stoker deine persönliche Homebrew-Konfiguration.", "Stoker uses your personal Homebrew configuration when loading this service.")
                          : L("Du bearbeitest eine persönliche Fassung. Die Homebrew-Paketdatei bleibt unverändert.", "You are editing a personal copy. The Homebrew package file stays unchanged."),
                          systemImage: "shippingbox")
                        .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.vertical, 9)
                        .background(Color.rail)
                    Divider()
                }
                ActivationPanel(desk: desk, job: job) { action in
                    desk.run(action, for: [job])
                }
                Divider()
                EditorPane(desk: desk, job: job)
            }
        case .status: RuntimeInspector(job:job,revision:desk.revision)
        case .logs: LogPanel(job:job,plist:desk.draft)
        case .chat: AssistantPanel(desk:desk)
        }
    }
    var body:some View {
        VStack(spacing:0) {
            Header(desk:desk,job:job)
            Color.rule.frame(height:1)
            TabBar(desk:desk)
            Color.rule.frame(height:1)
            panel.id(job.id).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.canvas)
            Divider()
            ResultsBar(desk:desk,job:job).id(job.id)
        }.background(Color.paper)
    }
}

