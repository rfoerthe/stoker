import SwiftUI
import AppKit

@MainActor
private final class MenuAction:NSObject, NSMenuItemValidation {
    var perform:()->Void
    var workspaceOnly = false
    var allowed: () -> Bool = { true }
    init(_ perform:@escaping ()->Void){self.perform = perform}
    private var enabled: Bool {
        guard allowed() else { return false }
        guard workspaceOnly, let key = NSApp.keyWindow else { return true }
        return !((key.sheetParent ?? key) is PreferencesWindow)
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { enabled }
    @objc func run(){ if enabled { perform() } }
}
@MainActor private extension NSMenu {
    @discardableResult
    func action(_ title:String,_ key:String = "",_ flags:NSEvent.ModifierFlags = .command,
                enabled: @escaping () -> Bool = { true }, _ callback:@escaping ()->Void) -> NSMenuItem {
        let proxy = MenuAction(callback)
        proxy.allowed = enabled
        let item = addItem(withTitle:title,action:#selector(MenuAction.run),keyEquivalent:key)
        item.target = proxy;item.representedObject = proxy;item.keyEquivalentModifierMask = flags
        return item
    }
    func sub(_ title:String) -> NSMenu {
        let menu = NSMenu(title:title)
        addItem(withTitle:title,action:nil,keyEquivalent:"").submenu = menu
        return menu
    }
    func system(_ title:String,_ key:String,_ selector:Selector,_ flags:NSEvent.ModifierFlags = .command) {
        addItem(withTitle:title,action:selector,keyEquivalent:key).keyEquivalentModifierMask = flags
    }
    func line(){addItem(.separator())}
}

@MainActor extension NSMenu {
    func addDetailCommands(for desk: Desk) {
        for (index, tab) in Tab.allCases.enumerated() {
            action(tab.title, String(index + 1), enabled: { desk.availableTabs.contains(tab) }) {
                desk.tab = tab
            }
        }
    }

    func addServiceCommands(for desk: Desk) {
        for action in ServiceAction.allCases where action != .enable && action != .disable {
            self.action(action.title, action == .start ? "t" : "", [.command, .shift],
                        enabled: { desk.canRun(action) }) { desk.run(action) }
        }
        addSignalCommand(for: desk)
    }

    @discardableResult
    func addSignalCommand(for desk: Desk) -> NSMenuItem {
        action(L("Signal senden …", "Send Signal…"), enabled: { desk.canOpenSignalDialog }) { desk.openSignalDialog() }
    }
}

@main
@MainActor
final class StokerApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var desk = Desk()
    private var workspaces = [NSWindow:Desk]()
    private var window:NSWindow!
    private var settingsWindow: PreferencesWindow?
    private var statusItem:NSStatusItem?
    private var refreshTimer:Timer?
    private var screenshotURL:URL?
    private var ticks = 0
    private var templates:NSMenu?
    private var ready = false
    private var toOpen:[URL] = []
    private var host:NSHostingView<Workspace>!
    private var keys:Any?
    static func main() {
        let app = NSApplication.shared
        NSWindow.allowsAutomaticWindowTabbing = false
        let controller = StokerApp()
        let args = CommandLine.arguments
        if let n = args.firstIndex(of:"--screenshot") {
            guard args.indices.contains(n+1) else {exit(64)}
            controller.screenshotURL = URL(fileURLWithPath:args[n+1])
        }
        app.setActivationPolicy(snapshotMode ? .accessory:.regular)
        app.delegate = controller
        withExtendedLifetime(controller){ app.run() }
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged),
                                               name: AppLanguage.didChange, object: nil)
        preferences.register(defaults:["syncName":true,"hideNonPlist":true,"polling":10,"theme":"System"])
        if !snapshotMode {menus()}
        let display = NSScreen.main?.visibleFrame.size ?? CGSize(width:1440,height:900)
        let rect = NSRect(x:0,y:0,width:min(1320,max(1040,display.width-46)),height:min(820,max(620,display.height-36)))
        let style:NSWindow.StyleMask = [.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView]
        if snapshotMode {
            let panel = NSPanel(contentRect:rect,styleMask:style.union(.nonactivatingPanel),backing:.buffered,defer:false)
            panel.hidesOnDeactivate = false;panel.isFloatingPanel = false;panel.becomesKeyOnlyIfNeeded = true
            window = panel
        } else {
            window = NSWindow(contentRect:rect,styleMask:style,backing:.buffered,defer:false)
        }
        window.title = "Stoker"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.minSize = NSSize(width:1040,height:610)
        host = NSHostingView(rootView:Workspace(desk:desk))
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(rect,display:false);window.center()
        register(window,desk)
        updateStatus()
        if let file = screenshotURL {
            window.orderFrontRegardless()
            let timer = Timer(timeInterval:1.0/60,repeats:true){ [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else {timer.invalidate();return}
                    self.ticks += 1
                    self.host.needsDisplay = true
                    self.window.displayIfNeeded()
                    if self.ticks >= 120 && (self.desk.ready || self.ticks > 840) {
                        timer.invalidate()
                        self.saveSnapshot(file)
                    }
                }
            }
            RunLoop.main.add(timer,forMode:.common)
        } else {
            _ = window.setFrameAutosaveName("Stoker.main")
            show()
            listen()
            refreshTimer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else {return}
                    self.ticks += 1
                    let interval = max(2,preferences.integer(forKey:"polling"))
                    if self.ticks >= interval {
                        self.ticks = 0
                        if !self.desk.scanning && !self.desk.busy {self.desk.refresh()}
                    }
                }
            }
        }
        ready = true
        desk.refresh()
        AppUpdates.shared.start()
        if !toOpen.isEmpty {desk.open(toOpen);toOpen = []}
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        AppLanguage.apply(.preference())
        let xcode = XcodeApplication.installed()
        for model in workspaces.values where model.xcode?.url != xcode?.url {
            model.xcode = xcode
        }
    }

    @objc private func languageChanged() {
        for model in workspaces.values { model.applyFilter() }
        if !snapshotMode { menus(); updateStatus() }
    }

    private func register(_ target:NSWindow,_ model:Desk) {
        target.tabbingMode = .disallowed
        workspaces[target] = model
        model.onOpenWindow = { [weak self] job in self?.openWorkspace(job) }
        model.onOpenSettings = { [weak self] page in self?.openSettings(page) }
        model.onStatusUpdate = {[weak self,weak model,weak target] in
            guard let self,let model,let target else {return}
            target.title = model.selected?.label ?? "Stoker"
            target.isDocumentEdited = model.dirty
            if self.desk === model {self.updateStatus()}
        }
    }

    private func openSettings(_ page: PreferencesPage? = nil) {
        guard !snapshotMode else { return }
        if settingsWindow == nil {
            settingsWindow = PreferencesWindow(desk: desk)
            settingsWindow?.delegate = self
        }
        settingsWindow?.present(page)
    }

    private func openWorkspace(_ service: Service? = nil) {
        guard !snapshotMode,let parent = window else {return}
        let model = Desk()
        model.monitor = false
        model.tab = desk.tab
        model.showsXML = desk.showsXML
        model.afterRefresh = service?.id ?? (desk.temporary ? nil : desk.choice)
        model.changes = desk.changes
        let other = NSWindow(contentRect:parent.frame,styleMask:parent.styleMask.subtracting(.fullScreen),backing:.buffered,defer:false)
        other.titlebarAppearsTransparent = true
        other.titleVisibility = .hidden
        other.titlebarSeparatorStyle = .none
        other.isMovableByWindowBackground = true
        other.isReleasedWhenClosed = false
        other.isRestorable = false
        other.delegate = self
        other.minSize = parent.minSize
        let content = NSHostingView(rootView:Workspace(desk:model))
        content.sizingOptions = []
        other.contentView = content
        register(other,model)
        other.setFrame(parent.frame,display:false)
        other.cascadeTopLeft(from:NSPoint(x:parent.frame.minX+22,y:parent.frame.maxY-22))
        other.makeKeyAndOrderFront(nil)
        if !model.scanning {model.refresh()}
    }

    func windowDidBecomeKey(_ notification:Notification) {
        guard !snapshotMode, let w = notification.object as? NSWindow, let model = workspaces[w], model !== desk else {return}
        desk.monitor = false
        model.changes = desk.changes
        desk = model; window = w
        settingsWindow?.follow(model)
        model.monitor = true
        model.syncShared()
        menus();updateStatus()
        if !model.scanning {model.refresh()}
    }

    func windowShouldClose(_ sender:NSWindow) -> Bool {
        guard workspaces.count > 1,let model = workspaces[sender] else {return true}
        if model.busy {model.alert(L("Bitte warte, bis die laufende Aktion abgeschlossen ist.", "Please wait for the current action to finish."));return false}
        return model.discardOK()
    }

    func windowDidChangeScreen(_ notification: Notification) {
        (notification.object as? PreferencesWindow)?.fitPane()
    }

    func windowWillClose(_ notification:Notification) {
        if let closing = notification.object as? PreferencesWindow, closing === settingsWindow {
            settingsWindow = nil
            updateStatus()
            desk.refresh()
            return
        }
        guard workspaces.count > 1, let w = notification.object as? NSWindow else {return}
        workspaces.removeValue(forKey:w)
        if window === w,let next = workspaces.keys.first {
            windowDidBecomeKey(Notification(name:NSWindow.didBecomeKeyNotification,object:next))
        }
    }

    private func saveSnapshot(_ file:URL) {
        do {
            host.layoutSubtreeIfNeeded()
            host.display()
            let bounds = host.bounds
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:bounds) else {throw Problem(L("Keine Fensterfläche", "No window content"))}
            host.cacheDisplay(in:bounds,to:bitmap)
            guard let data = bitmap.representation(using:.png,properties:[:]) else { throw Problem(L("PNG fehlgeschlagen", "Could not create the PNG.")) }
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try data.write(to:file,options:.atomic)
            print("PNG \(bitmap.pixelsWide) × \(bitmap.pixelsHigh) · \(desk.jobs.count) \(L("Dienste", "services"))")
            exit(0)
        } catch {FileHandle.standardError.write(Data(error.localizedDescription.utf8));exit(1)}
    }
    func show(){
        guard !snapshotMode else {return}
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { false }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if AppUpdates.shared.preparing || workspaces.values.contains(where:{$0.busy}) {desk.alert(L("Bitte warte, bis die laufende Aktion abgeschlossen ist.", "Please wait for the current action to finish."));return .terminateCancel}
        for (window,model) in workspaces where model.dirty {
            window.makeKeyAndOrderFront(nil)
            guard model.discardOK() else { return .terminateCancel }
        }
        return AppUpdates.shared.finishInstallation() ? .terminateNow : .terminateCancel
    }
    func application(_ application:NSApplication, open urls:[URL]) {
        guard !snapshotMode else {return}
        if ready {show();desk.open(urls)}else{toOpen += urls}
    }
    private func listen(){
        keys = NSEvent.addLocalMonitorForEvents(matching:.keyDown){ [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, NSApp.keyWindow == self.window, self.desk.tool == nil,
                      !(self.window.firstResponder is NSTextView), event.modifierFlags.intersection([.command,.control,.option]).isEmpty else {return false}
                switch event.keyCode {
                case 125:self.desk.step(1)
                case 126:self.desk.step(-1)
                case 36: self.desk.openRenameDialog()
                default:return false
                }
                return true
            }
            return consumed ? nil : event
        }
    }
    // AppKit inserts these commands into the View menu when the key window
    // supports tabs. Match their actions even when the titles or language change.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let tabItems = menu.items.filter {
            $0.action == #selector(NSWindow.toggleTabBar(_:)) ||
            $0.action == #selector(NSWindow.toggleTabOverview(_:))
        }
        guard !tabItems.isEmpty else { return }
        for item in tabItems { menu.removeItem(item) }
        if menu.items.first?.isSeparatorItem == true { menu.removeItem(at: 0) }
    }

    func menus(){
        let bar = NSMenu()
        let app = bar.sub("Stoker")
        let d = desk
        // An empty build number hides the parentheses after the version.
        app.action(L("Über Stoker", "About Stoker")) { NSApp.orderFrontStandardAboutPanel(options: [.version: ""]) }
        app.line()
        app.action(L("Einstellungen …", "Settings…"),","){[weak self] in self?.openSettings()}
        app.line()
        app.system(L("Stoker ausblenden", "Hide Stoker"),"h",#selector(NSApplication.hide(_:)))
        app.system(L("Andere ausblenden", "Hide Others"),"h",#selector(NSApplication.hideOtherApplications(_:)),[.option,.command])
        app.system(L("Alle einblenden", "Show All"),"",#selector(NSApplication.unhideAllApplications(_:)))
        app.line();app.system(L("Stoker beenden", "Quit Stoker"),"q",#selector(NSApplication.terminate(_:)))
        let file = bar.sub(L("Ablage", "File"))
        file.action(L("Neuer Dienst …", "New Service…"),"n"){[weak self] in self?.show();d.create()}
        file.action(L("Aus Zwischenablage …", "From Clipboard…"),"n",[.shift,.command]){[weak self] in self?.show();d.fromClipboard()}
        templates = file.sub(L("Aus Vorlage", "From Template"))
        file.action(L("Dateien oder Ordner hinzufügen …", "Add Files or Folders…"),"o"){[weak self] in self?.show();d.open()}
        file.action(L("Crontab importieren oder exportieren …", "Import or Export Crontab…")){d.tool = .cron}
        file.action(L("Anmeldeobjekte …", "Login Items…")) { [weak self] in self?.show(); d.tool = .loginItems }
        file.line()
        file.action(L("Sichern", "Save"),"s"){d.save()}
        file.action(L("Kopie sichern …", "Save a Copy…"),"s",[.shift,.command]){d.export()}
        file.action(L("Als Vorlage sichern …", "Save as Template…")){d.create(d.draft,template:true)}
        file.action(L("Umbenennen …", "Rename…"), enabled: { d.canOpenRenameDialog() }) { d.openRenameDialog() }
        file.action(L("Änderungen verwerfen", "Discard Changes")){d.revert()}
        file.action(L("Jobdefinition löschen …", "Delete Job Definition…"),"\u{8}"){d.trash()}
        file.line();file.system(L("Fenster schließen", "Close Window"),"w",#selector(NSWindow.performClose(_:)))
        let edit = bar.sub(L("Bearbeiten", "Edit"))
        edit.system(L("Widerrufen", "Undo"),"z",Selector(("undo:")))
        edit.system(L("Wiederholen", "Redo"),"z",Selector(("redo:")),[.command,.shift])
        edit.line()
        edit.system(L("Ausschneiden", "Cut"),"x",#selector(NSText.cut(_:)))
        edit.system(L("Kopieren", "Copy"),"c",#selector(NSText.copy(_:)))
        edit.system(L("Einsetzen", "Paste"),"v",#selector(NSText.paste(_:)))
        edit.system(L("Alles auswählen", "Select All"),"a",#selector(NSText.selectAll(_:)))
        edit.line()
        edit.action(L("Dienst suchen", "Find Service"),"f"){[weak self] in self?.show();d.searchFocus.toggle()}
        edit.action(L("XML kopieren", "Copy XML"),"c",[.shift,.command]){copyText(d.xmlText)}
        let view = bar.sub(L("Darstellung", "View"))
        view.delegate = self
        view.action(L("Aktualisieren", "Refresh"),"r"){d.refresh()}
        view.action(L("Seitenleiste umschalten", "Toggle Sidebar"),"s",[.control,.command]){d.sidebar.toggle()}
        view.action("Filter","f",[.option,.command]){d.filterOpen.toggle()}
        view.line()
        view.addDetailCommands(for: d)
        let job = bar.sub(L("Dienst", "Service"))
        job.addServiceCommands(for: d)
        job.line()
        job.action(L("Notizen …", "Notes…"),"n",[.command,.option]){if d.selected != nil {d.tool = .notes}}
        job.action(L("Im Finder zeigen", "Show in Finder")){if let j = d.selected{NSWorkspace.shared.activateFileViewerSelecting([j.url])}}
        view.line()
        view.action(L("Vorheriger Hinweis", "Previous Issue"),"["){d.issueIndex = (d.issueIndex+max(d.findings.count,1)-1)%max(d.findings.count,1)}
        view.action(L("Nächster Hinweis", "Next Issue"),"]"){d.issueIndex = (d.issueIndex+1)%max(d.findings.count,1)}
        let windows = bar.sub(L("Fenster", "Window"))
        windows.action(L("Neues Fenster", "New Window"),"t",[.command,.option]){[weak self] in self?.openWorkspace()}
        windows.line()
        windows.action(L("Hauptfenster", "Main Window")){[weak self] in self?.show()}
        windows.system(L("Im Dock ablegen", "Minimize"),"m",#selector(NSWindow.performMiniaturize(_:)))
        windows.system(L("Zoomen", "Zoom"),"",#selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = windows
        let help = bar.sub(L("Hilfe", "Help"))
        help.action(L("Stoker-Hilfe", "Stoker Help"),"?",.command){[weak self] in self?.show();d.tool = .help}
        // A shortcut typed in Settings must never change a background service.
        for menu in [file, edit, view, job] {
            for item in menu.items {
                (item.target as? MenuAction)?.workspaceOnly = true
            }
        }
        NSApp.mainMenu = bar
        menuNeedsUpdate(view)
    }
    func windowWillReturnUndoManager(_ window:NSWindow)->UndoManager? {workspaces[window]?.history}
    private func updateStatus(){
        let theme = preferences.string(forKey:"theme")
        let name:NSAppearance.Name? = theme == "Dunkel" ? .darkAqua : theme == "Hell" ? .aqua:nil
        if NSApp.appearance?.name != name {NSApp.appearance = name.flatMap{NSAppearance(named:$0)}}
        guard !snapshotMode else {return}
        templates?.removeAllItems()
        for job in desk.jobs where job.domain == .templates {
            templates?.action(job.label){[weak self] in self?.show();self?.desk.create(job.plist)}
        }
        if !preferences.bool(forKey:"menuExtra") {
            if let item = statusItem {NSStatusBar.system.removeStatusItem(item);statusItem = nil}
            return
        }
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            statusItem = item
        }
        let icon = NSImage(systemSymbolName: desk.transition == nil ? "flame.fill" : "hourglass",
                           accessibilityDescription: desk.transition?.summary ?? "Stoker")
        icon?.isTemplate = true
        statusItem?.button?.image = icon
        statusItem?.button?.toolTip = desk.transition?.summary ?? "Stoker"
        let menu = NSMenu()
        menu.action(L("Stoker öffnen", "Open Stoker")){[weak self] in self?.show()}
        menu.line()
        let favorites = desk.jobs.filter{desk.favorites.contains($0.id) && $0.domain != .templates}
        if favorites.isEmpty {menu.addItem(withTitle:L("Noch keine Favoriten", "No Favorites Yet"),action:nil,keyEquivalent:"")}
        var folders = ["":menu]
        for j in favorites {
            var base = "", parent = menu
            for part in (desk.folders[j.id] ?? "").split(separator:"/") {
                base += "/" + part
                if folders[base] == nil {folders[base] = parent.sub(String(part))}
                parent = folders[base]!
            }
            let sub = parent.sub(j.shortName + "   ·   " + (desk.progress(for: j) ?? j.runtimeTitle))
            sub.action(L("Anzeigen", "Show")){ [weak self] in self?.show();self?.desk.resetFilters();self?.desk.select(j)}
            if Services.canManage(j) {
                for action in [j.loaded ? ServiceAction.unload:.load,j.pid == nil ? .start:.stop] {
                    sub.action(action.title, enabled: { [weak self] in
                        guard let desk = self?.desk, let current = desk.currentService(j) else { return false }
                        return desk.canRun(action, on: current)
                    }) { [weak self] in self?.desk.run(action, for: [j]) }
                }
            }
        }
        for (path,folder) in folders where !path.isEmpty {
            let nested = favorites.filter{ ("/"+(desk.folders[$0.id] ?? "")+"/").hasPrefix(path+"/") && Services.canManage($0) }
            if !nested.isEmpty {
                folder.line()
                for action in [ServiceAction.load,.unload,.start,.stop] {
                    let targets: () -> [Service] = { [weak self] in
                        guard let self else {return []}
                        let recursive = NSEvent.modifierFlags.contains(.option)
                        let list = nested.filter{recursive || "/"+(self.desk.folders[$0.id] ?? "") == path}
                        return self.desk.groupTargets(action, in: list)
                    }
                    folder.action(L("Gruppe · ", "Group · ") + action.title, enabled: { !targets().isEmpty }) { [weak self] in
                        let list = targets()
                        if !list.isEmpty {self?.desk.run(action,for:list)}
                    }
                }
            }
        }
        menu.line();menu.action(L("Beenden", "Quit")){NSApp.terminate(nil)}
        statusItem?.menu = menu
    }
}

