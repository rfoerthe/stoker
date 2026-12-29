import SwiftUI
import AppKit

extension Color {
    static let brand = Color(red:0.18,green:0.38,blue:0.93)
    static let mintGreen = Color(red:0.04,green:0.65,blue:0.42)
    static func panel(_ light:UInt32,_ dark:UInt32) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            let hex = appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:1)
        })
    }
    static let paper = panel(0xffffff,0x22242a)
    static let rail = panel(0xf0f3f9,0x1b1d22)
    static let canvas = panel(0xf5f6f9,0x181a1f)
    static let ink = panel(0x192139,0xe9ebf5)
    static let muted = panel(0x657188,0xa7afbd)
    static let rule = panel(0xe0e4eb,0x353942)
    static let focus = panel(0xe8efff,0x273b63)
    static let active = panel(0x2858df,0x8db5ff)
}
struct GlyphButton:View {
    var icon:String
    var help:String
    var color:Color = .muted
    var size:CGFloat = 15
    var perform:()->Void
    @State private var hovered = false
    init(_ icon:String,_ help:String,_ color:Color = .muted, size:CGFloat = 15, perform:@escaping ()->Void){
        self.icon = icon;self.help = help;self.perform = perform;self.size = size;self.color = color
    }
    var body: some View {
        Button(action:perform) {
            Image(systemName:icon).font(.system(size:size,weight:.medium))
                .frame(width:28,height:28).foregroundStyle(color)
                .background(hovered ? Color.secondary.opacity(0.13) : Color.clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hovered = $0}.help(help).accessibilityLabel(help)
    }
}
struct CapsuleButton:ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.medium)).labelStyle(.titleAndIcon)
            .foregroundStyle(primary ? Color.white:Color.ink)
            .padding(.horizontal,13).frame(height:32)
            .background(primary ? Color.brand : Color.paper,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(primary ? Color.clear : Color.rule,lineWidth:1))
            .opacity(enabled ? (configuration.isPressed ? 0.68:1):0.45)
    }
}
/// The flame of the app icon. Artwork/CreateIcon.swift draws the same curves, there
/// on a 1024-point canvas whose tile starts at 100 and with y pointing up.
struct FlameCurves: Shape {
    let start: (CGFloat, CGFloat)
    let parts: [[CGFloat]]

    static let flame = FlameCurves(start: (556, 822), parts: [
        [574, 690, 752, 610, 752, 446], [752, 304, 650, 206, 512, 206], [374, 206, 272, 304, 272, 440],
        [272, 530, 322, 588, 366, 652], [374, 600, 402, 562, 446, 556], [530, 610, 560, 716, 556, 822]
    ])
    static let core = FlameCurves(start: (528, 520), parts: [
        [540, 456, 626, 426, 626, 352], [626, 288, 576, 246, 512, 246],
        [448, 246, 398, 288, 398, 350], [398, 424, 504, 446, 528, 520]
    ])

    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 100) / 824 * rect.width, y: rect.maxY - (y - 100) / 824 * rect.height)
        }
        var path = Path()
        path.move(to: point(start.0, start.1))
        for part in parts {
            path.addCurve(to: point(part[4], part[5]), control1: point(part[0], part[1]), control2: point(part[2], part[3]))
        }
        path.closeSubpath()
        return path
    }
}
struct BrandMark:View {
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:10,style:.continuous).fill(LinearGradient(colors:[Color(red:0.25,green:0.63,blue:1),.brand,.indigo],startPoint:.topLeading,endPoint:.bottomTrailing))
            FlameCurves.flame.fill(LinearGradient(colors: [Color(red: 1, green: 0.35, blue: 0.21), Color(red: 1, green: 0.60, blue: 0.18), Color(red: 1, green: 0.84, blue: 0.36)], startPoint: .top, endPoint: .bottom))
            FlameCurves.core.fill(LinearGradient(colors: [Color(red: 1, green: 0.90, blue: 0.56), Color(red: 1, green: 0.99, blue: 0.94)], startPoint: .top, endPoint: .bottom))
        }.frame(width:34,height:34).shadow(color:.brand.opacity(0.17),radius:3,y:2)
    }
}
struct ServiceIcon:View {
    var job:Service
    var big = false
    var body: some View {
        let color = job.tint
        Image(systemName:job.symbol).font(.system(size:big ? 25 : 16,weight:.medium))
            .foregroundStyle(big ? .white : color)
            .frame(width:big ? 52:35,height:big ? 52:35)
            .background {
                if big {RoundedRectangle(cornerRadius:14).fill(color.gradient).shadow(color:color.opacity(0.21),radius:5,y:2)}
                else {RoundedRectangle(cornerRadius:10).fill(color.opacity(0.115))}
            }
    }
}
private struct SidebarRow:View {
    let title:String
    let icon:String
    var count:Int?
    var selected:Bool = false
    var tint:Color = .muted
    var action:()->Void
    @State private var hovered = false
    var body:some View {
        Button(action:action){
            HStack(spacing:8){
                Image(systemName:icon).font(.system(size:14,weight:.medium)).frame(width:19).foregroundStyle(selected ? .white:tint)
                Text(title).font(.system(size:13,weight:selected ? .semibold:.regular)).lineLimit(1).minimumScaleFactor(0.88)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let count {Text("\(count)").monospacedDigit().font(.system(size:11,weight:.medium)).foregroundStyle(selected ? .white.opacity(0.9):Color.muted).fixedSize()}
            }
            .padding(.horizontal,8).frame(height:33)
            .foregroundStyle(selected ? .white:Color.ink)
            .background(selected ? Color.brand : hovered ? Color.secondary.opacity(0.10) : .clear,in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hovered = $0}
    }
}
private struct SideRail: View {
    @ObservedObject var desk:Desk
    func section(_ text:String) -> some View {
        Text(text.uppercased()).font(.system(size:10.5,weight:.semibold)).tracking(0.9)
            .foregroundStyle(Color.muted).padding(.leading,11).padding(.top,18).padding(.bottom,5)
    }
    var body:some View {
        let counts = Dictionary(grouping:desk.jobs,by:\.domain).mapValues(\.count)
        VStack(spacing:0){
            HStack{
                Spacer()
                GlyphButton("sidebar.leading",L("Seitenleiste ausblenden", "Hide Sidebar")){desk.sidebar = false}
            }.frame(height:37).padding(.trailing,11)
            HStack(spacing:10){
                BrandMark()
                Text("Stoker").font(.system(size:19,weight:.bold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.82).foregroundStyle(Color.ink)
                Spacer(minLength:0)
            }.padding(.horizontal,18).padding(.top,7).padding(.bottom,19)
            ScrollView {
                VStack(alignment:.leading,spacing:2) {
                    SidebarRow(title:Filters.title("Alle Dienste"),icon:"square.grid.2x2.fill",count:desk.jobs.count,selected:desk.domains.isEmpty && desk.collection == "Alle Dienste"){desk.activate()}
                    SidebarRow(title:Filters.title("Favoriten"),icon:"star.fill",count:desk.favorites.count,selected:desk.collection == "Favoriten",tint:.orange){desk.activate(section:"Favoriten")}
                    SidebarRow(title:Filters.title("Aktiv"),icon:"play.circle.fill",count:desk.jobs.filter{$0.pid != nil}.count,selected:desk.collection == "Aktiv",tint:.mintGreen){desk.activate(section:"Aktiv")}
                    SidebarRow(title:Filters.title("Probleme"),icon:"exclamationmark.triangle.fill",count:desk.jobs.filter{["Fehler","Signal"].contains($0.runtime) || ["Fehler","Ungültig"].contains(desk.reports[$0.id] ?? "")}.count,selected:desk.collection == "Probleme",tint:.orange){desk.activate(section:"Probleme")}
                    section(L("Bereiche", "Domains"))
                    ForEach(Domain.allCases.filter{$0 != .templates && ($0 != .server || counts[.server] != nil)}) { d in
                        SidebarRow(title:d.title,icon:d.symbol,count:counts[d] ?? 0,selected:desk.domains.contains(d)){
                            desk.activate(d,flags:NSApp.currentEvent?.modifierFlags ?? [])
                        }.help(L("⌘ für Mehrfachauswahl · ⇧ für alle · ⌥⇧ für denselben Typ", "⌘ for multiple selections · ⇧ for all · ⌥⇧ for the same type"))
                        .contextMenu {
                            if let folder = d.directory {Button(L("Im Finder öffnen", "Open in Finder")){NSWorkspace.shared.open(folder)}}
                            if !d.readOnly { Button(L("Neuer Dienst …", "New Service…")){desk.create();desk.defaultDomain = d} }
                        }
                    }
                    section(L("Werkzeuge", "Tools"))
                    SidebarRow(title:L("Vorlagen", "Templates"),icon:"square.stack",count:counts[.templates] ?? 0,selected:desk.domains.contains(.templates)){desk.activate(.templates)}
                    SidebarRow(title:"Crontab",icon:"calendar.badge.clock"){desk.tool = .cron}
                    SidebarRow(title: L("Anmeldeobjekte", "Login Items"), icon: "person.crop.circle.badge.checkmark") { desk.tool = .loginItems }
                    SidebarRow(title:L("Änderungen", "Changes"),icon:"clock.arrow.circlepath",count:desk.changes.count){desk.tool = .changes}
                }.padding(.horizontal,11).padding(.bottom,8)
            }.scrollIndicators(.hidden)
            Divider()
            HStack(spacing:9) {
                Button { desk.onOpenSettings?(nil) } label: {
                    Label(L("Einstellungen", "Settings"), systemImage: "gearshape")
                        .lineLimit(1).minimumScaleFactor(0.9)
                        .frame(minHeight: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.ink).help(L("Einstellungen (⌘,)", "Settings (⌘,)"))
                Spacer(minLength: 0)
                GlyphButton("questionmark.circle",L("Hilfe", "Help")){desk.tool = .help}
            }.padding(.horizontal,14).frame(height:53)
        }.background(Color.rail)
    }
}
struct ServiceProgressLabel: View {
    let text: String
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 5 : 7) {
            ProgressView().progressViewStyle(.circular)
                .controlSize(compact ? .mini : .small)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: compact ? 11 : 12, weight: .semibold))
        }
        .foregroundStyle(Color.active)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

private struct JobLine:View {
    @ObservedObject var desk:Desk
    var job:Service
    @State private var hovering = false
    @AppStorage("showExtension") var ext = false
    var body:some View {
        let on = desk.choice == job.id
        HStack(spacing:11){
            ServiceIcon(job:job)
            VStack(alignment:.leading,spacing:5){
                HStack(spacing:5) {
                    Text(job.shortName).lineLimit(1).truncationMode(.middle).font(.system(size:13.5,weight:.semibold))
                        .foregroundStyle(on ? Color.active : Color.ink)
                    if desk.favorites.contains(job.id) {Image(systemName:"star.fill").font(.system(size:10)).foregroundStyle(.orange)}
                    if desk.dirty && on {Circle().fill(.orange).frame(width:6,height:6)}
                    if ["Fehler","Ungültig"].contains(desk.reports[job.id] ?? "") {Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange).font(.system(size:11))}
                    Spacer(minLength:2)
                    if let progress = desk.progress(for: job) {
                        ServiceProgressLabel(text: progress, compact: true)
                    } else {
                        Circle().fill(job.statusColor).frame(width:7,height:7)
                        Text(job.statusText).font(.system(size:11,weight:.medium)).foregroundStyle(job.pid == nil ? Color.muted : Color.mintGreen).lineLimit(1).fixedSize()
                    }
                }
                HStack(spacing:5) {
                    Text(ext ? job.url.lastPathComponent : job.label).font(.system(size:11.5)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    if !job.enabled { Image(systemName:"power").font(.system(size:10)).foregroundStyle(.secondary).help(L("Deaktiviert", "Disabled")) }
                }
            }
        }
        .padding(.horizontal,11).frame(height:59)
        .background(on ? Color.focus : hovering ? Color.rail.opacity(0.65) : Color.clear,in:RoundedRectangle(cornerRadius:10))
        .overlay(RoundedRectangle(cornerRadius:10).stroke(on ? Color.brand.opacity(0.20) : .clear,lineWidth:1))
        .contentShape(Rectangle()).onHover{hovering = $0}
        .onTapGesture(count: 2) {
            if desk.canOpenRenameDialog(for: job) { desk.openRenameDialog(for: job) }
            else { desk.select(job) }
        }
        .onTapGesture{desk.select(job)}
        .accessibilityAddTraits(.isButton).accessibilityAction{desk.select(job)}
        .help(job.url.path)
        .contextMenu {
            Button(desk.favorites.contains(job.id) ? L("Aus Favoriten entfernen", "Remove from Favorites"):L("Zu Favoriten hinzufügen", "Add to Favorites")){desk.favorite(job)}
            Button(L("Im Finder zeigen", "Show in Finder")){NSWorkspace.shared.activateFileViewerSelecting([job.url])}
            Button(L("Dienst kopieren …", "Copy Service…")){desk.duplicate(job)}.disabled(!job.canDuplicate)
            Button(L("Dienst umbenennen …", "Rename Service…")) { desk.openRenameDialog(for: job) }
                .disabled(!desk.canOpenRenameDialog(for: job))
            Button(L("In neuem Fenster öffnen", "Open in New Window")){desk.onOpenWindow?(job)}
            if Services.canManage(job) {
                Divider()
                ForEach([job.loaded ? ServiceAction.unload:.load,job.hasRunningProcess ? .stop:.start],id:\.self) { action in
                    Button(action.title){desk.run(action,for:[job])}.disabled(!desk.canRun(action, on: job))
                }
            }
            RemoveDefinitionMenuItem(desk: desk, job: job)
        }
    }
}

private struct ServiceList:View {
    @ObservedObject var desk:Desk
    @FocusState var focused:Bool
    @State private var collapsed = Set<String>()
    private var title:String {
        if desk.domains.count == 1 {return desk.domains.first?.title ?? L("Dienste", "Services")}
        return desk.collection == "Alle Dienste" ? L("Dienste", "Services") : Filters.title(desk.collection)
    }
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:4) {
                if !desk.sidebar {GlyphButton("sidebar.leading",L("Seitenleiste einblenden", "Show Sidebar")){desk.sidebar = true}}
                Text(title).font(.system(size:21,weight:.bold)).foregroundStyle(Color.ink).lineLimit(1)
                Text("\(desk.count)").font(.system(size:11,weight:.semibold)).foregroundStyle(Color.muted)
                    .padding(.vertical,3).padding(.horizontal,7).background(Color.rail,in:Capsule()).padding(.leading,3)
                Spacer()
                if desk.showingTemplates {
                    GlyphButton("plus", L("Neue Vorlage anlegen", "New Template"), .active, size: 16) {
                        desk.create(template: true)
                    }
                    .background(Color.focus, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityIdentifier("newTemplate")
                }
                GlyphButton("arrow.clockwise",L("Aktualisieren", "Refresh")){desk.refresh()}.disabled(desk.scanning || desk.busy)
                GlyphButton(desk.filters.active ? "line.3.horizontal.decrease.circle.fill":"line.3.horizontal.decrease.circle",L("Filtern und sortieren", "Filter and Sort"),desk.filters.active ? .active:.muted,size:17){desk.filterOpen.toggle()}
                    .popover(isPresented:$desk.filterOpen){FilterPanel(desk:desk)}
            }.padding(.top,desk.sidebar ? 18:36).padding(.horizontal,17).padding(.bottom,14)
            HStack(spacing:7){
                Image(systemName:"magnifyingglass").foregroundStyle(Color.muted)
                TextField(desk.showingTemplates ? L("Vorlagen suchen", "Search templates") : L("Dienste suchen", "Search services"),text:$desk.query).textFieldStyle(.plain).focused($focused)
                    .onSubmit {if let first = desk.visible.first {desk.select(first)};focused = false}
                    .onExitCommand {desk.query = ""; focused = false}
                if !desk.query.isEmpty {GlyphButton("xmark.circle.fill",L("Suche leeren", "Clear Search"),size:12){desk.query = ""}}
                else {Text("⌘ F").foregroundStyle(Color.muted).font(.system(size:11,weight:.medium)).padding(.horizontal,5).padding(.vertical,2).background(Color.paper,in:RoundedRectangle(cornerRadius:4))}
            }.padding(.horizontal,11).frame(height:35)
                .background(Color.canvas,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(focused ? Color.brand : Color.rule,lineWidth:1))
                .padding(.horizontal,17).padding(.bottom,15)
                .onChange(of:desk.searchFocus){_,_ in focused = true}
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:3,pinnedViews:.sectionHeaders) {
                        ForEach(desk.groups) { group in
                            Section {
                                if !collapsed.contains(group.id) {
                                    ForEach(group.items) {job in
                                        JobLine(desk:desk,job:job).id(job.id)
                                    }
                                }
                            } header: {
                                Button{
                                    if collapsed.remove(group.id) == nil {collapsed.insert(group.id)}
                                } label:{
                                    HStack(spacing:7) {
                                        Image(systemName:collapsed.contains(group.id) ? "chevron.right" : "chevron.down").font(.system(size:10,weight:.semibold))
                                        Text(group.title.uppercased()).tracking(0.75)
                                        Text("\(group.items.count)").foregroundStyle(Color.muted.opacity(0.8))
                                        Spacer()
                                    }.font(.system(size:10.5,weight:.semibold)).foregroundStyle(Color.muted)
                                    .padding(.horizontal,8).frame(height:36).background(Color.paper).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.padding(.horizontal,10).padding(.bottom,12)
                }.overlay {
                    if desk.groups.isEmpty && desk.ready {
                        ContentUnavailableView {
                            Label(desk.showingTemplates ? L("Keine Vorlagen", "No Templates") : L("Keine Dienste", "No Services"), systemImage: "magnifyingglass")
                        } description: {
                            if desk.filters.active || !desk.query.isEmpty {
                                Text(L("Passe deine Filter oder die Suche an.", "Try a different search or change your filters."))
                            } else if desk.showingTemplates {
                                Text(L("Klicke oben auf das Plus, um eine Vorlage anzulegen.", "Click the plus button above to create a template."))
                            } else {
                                Text(L("In dieser Auswahl gibt es keine Dienste.", "There are no services in this selection."))
                            }
                        } actions: {Button(L("Alle anzeigen", "Show All")){desk.resetFilters();desk.activate()}}
                    } else if !desk.ready {ProgressView().controlSize(.small)}
                }
                .onChange(of:desk.choice){_,id in
                    if desk.temporary && desk.selected?.domain == .templates {
                        collapsed.remove(Domain.templates.rawValue)
                    }
                    if let id {DispatchQueue.main.async{reader.scrollTo(id)}}
                }.onChange(of:desk.domains){_,_ in
                    if let first = desk.groups.first?.items.first {reader.scrollTo(first.id,anchor:.top)}
                }
            }
            Divider()
            HStack(spacing:12) {
                Button{desk.create()}label:{Label(L("Neuer Dienst", "New Service"),systemImage:"plus").frame(maxWidth:.infinity)}.buttonStyle(CapsuleButton(primary:true))
                Menu {
                    Button(L("Dateien oder Ordner hinzufügen …", "Add Files or Folders…")){desk.open()}
                    Button(L("Aus Zwischenablage …", "From Clipboard…")){desk.fromClipboard()}
                    Menu(L("Aus Vorlage", "From Template")) {
                        ForEach(desk.jobs.filter{$0.domain == .templates}) {item in Button(item.label){desk.create(item.plist)}}
                    }
                    Button(L("Crontab …", "Crontab…")){desk.tool = .cron}
                } label:{Image(systemName:"square.and.arrow.down").font(.system(size:16)).frame(width:26)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L("Importieren", "Import"))
            }.padding(.horizontal,16).frame(height:53)
        }.background(Color.paper)
    }
}

struct Workspace: View {
    @ObservedObject var desk:Desk
    var body: some View {
        VStack(spacing: 0) {
            UpdateBanner(updates: .shared)
            workspace
        }.ignoresSafeArea()
    }

    private var workspace: some View {
        GeometryReader { geo in
            HStack(spacing:0) {
                if desk.sidebar {
                    SideRail(desk:desk).frame(width:geo.size.width < 1175 ? 195:212)
                    Color.rule.frame(width:1)
                }
                ServiceList(desk:desk).frame(width:min(400,max(305,geo.size.width * 0.269)))
                Color.rule.frame(width:1)
                if let job = desk.selected {
                    DetailView(desk:desk,job:job).frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    VStack(spacing:14) {
                        if desk.ready {
                            Image(systemName:"square.stack.3d.up").font(.system(size:38)).foregroundStyle(Color.active)
                            Text(desk.showingTemplates ? L("Keine Vorlage ausgewählt", "No Template Selected") : L("Kein Dienst ausgewählt", "No Service Selected")).font(.title2.bold())
                            Button(desk.showingTemplates ? L("Neue Vorlage anlegen", "New Template") : L("Neuen Dienst anlegen", "Create Service")) {
                                desk.create(template: desk.showingTemplates)
                            }.buttonStyle(CapsuleButton(primary:true))
                        } else {ProgressView(L("Dienste werden eingelesen …", "Reading services…"))}
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.canvas)
                }
            }
        }.background(Color.canvas).tint(.active).ignoresSafeArea()
            .disabled(desk.saveProgress != nil)
            .overlay(alignment:.bottom){
                if let progress = desk.progressMessage {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(progress).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.13), radius: 6, y: 2)
                    .padding(.bottom, 60)
                } else if !desk.banner.isEmpty {
                    Text(desk.banner).fontWeight(.medium).padding(.horizontal,16).padding(.vertical,9)
                        .background(.regularMaterial,in:Capsule()).shadow(color:.black.opacity(0.13),radius:6,y:2).padding(.bottom,60)
                }
            }
            .sheet(item:$desk.tool,onDismiss:{desk.onStatusUpdate?()}) {tool in
                ToolSheet(desk:desk,tool:tool).tint(.brand)
            }
            .alert(item: $desk.stopNotice) { notice in
                let title = Text(notice.title), detail = Text(notice.detail)
                guard let job = notice.job, job.loaded, Services.canManage(job) else {
                    return Alert(title: title, message: detail, dismissButton: .default(Text("OK")))
                }
                return Alert(title: title, message: detail, primaryButton: .cancel(Text(L("Schließen", "Close"))),
                             secondaryButton: .default(Text(L("Entladen …", "Unload…"))) {
                    DispatchQueue.main.async {
                        guard let current = desk.jobs.first(where: { $0.id == job.id && $0.label == job.label }),
                              current.loaded else { desk.refresh(); return }
                        desk.run(.unload, for: [current])
                    }
                })
            }
            .dropDestination(for:URL.self){urls,_ in desk.open(urls);return !urls.isEmpty}
            .environment(\.locale, AppLanguage.locale)
    }
}

