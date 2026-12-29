import AppKit
import SwiftUI

enum PreferencesPage: String, CaseIterable {
    case general, appearance, updates, appUpdates, sources

    var title: String {
        switch self {
        case .general: L("Allgemein", "General")
        case .appearance: L("Anzeige", "Appearance")
        case .updates: L("Überwachung", "Monitoring")
        case .appUpdates: L("Updates", "Updates")
        case .sources: L("Eigene Dienste", "Custom Services")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .updates: "waveform.path.ecg"
        case .appUpdates: "arrow.down.circle"
        case .sources: "folder.badge.gearshape"
        }
    }

    var identifier: NSToolbarItem.Identifier { .init(rawValue) }
}

@MainActor
final class PreferencesWindow: NSWindow, NSToolbarDelegate {
    private static let selectionKey = "preferencesPage"
    private let defaults: UserDefaults
    private(set) var page: PreferencesPage
    private(set) var desk: Desk
    private var measuredHeight: CGFloat = 0

    init(desk: Desk, defaults: UserDefaults = .standard) {
        self.desk = desk
        self.defaults = defaults
        page = defaults.string(forKey: Self.selectionKey).flatMap(PreferencesPage.init(rawValue:)) ?? .general
        super.init(contentRect: NSRect(x: 0, y: 0, width: 580, height: 440),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        tabbingMode = .disallowed
        collectionBehavior = [.fullScreenAuxiliary]
        toolbarStyle = .preference
        let bar = NSToolbar(identifier: "Stoker.Settings")
        bar.delegate = self
        bar.allowsUserCustomization = false
        if #available(macOS 15, *) { bar.allowsDisplayModeCustomization = false }
        bar.displayMode = .iconAndLabel
        toolbar = bar
        bar.isVisible = true
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged),
                                               name: AppLanguage.didChange, object: nil)
        showPage()
    }

    @objc private func languageChanged() {
        title = page.title
        for item in toolbar?.items ?? [] {
            if let pane = PreferencesPage(rawValue: item.itemIdentifier.rawValue) {
                item.label = pane.title
                item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            }
        }
    }

    func present(_ requested: PreferencesPage?) {
        if let requested { select(requested) }
        if !isVisible {
            layoutIfNeeded()
            contentView?.layoutSubtreeIfNeeded()
            fitPane()
            center()
        }
        makeKeyAndOrderFront(nil)
    }

    func follow(_ workspace: Desk) {
        guard desk !== workspace else { return }
        desk = workspace
        updatePanel()
    }

    func select(_ next: PreferencesPage) {
        guard next != page, makeFirstResponder(nil) else { return }
        page = next
        defaults.set(next.rawValue, forKey: Self.selectionKey)
        showPage()
    }

    private func showPage() {
        title = page.title
        toolbar?.selectedItemIdentifier = page.identifier
        updatePanel()
    }

    private func updatePanel() {
        let panel = PreferencesPanel(desk: desk, page: page, defaults: defaults) { [weak self, page] height in
            guard let self, self.page == page, height.isFinite, height > 0 else { return }
            self.measuredHeight = ceil(height)
            // AppKit can't resize the window during SwiftUI's layout pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.page == page else { return }
                self.fitPane()
            }
        }
        if let host = contentView as? NSHostingView<PreferencesPanel> {
            host.rootView = panel
        } else {
            let host = NSHostingView(rootView: panel)
            host.sizingOptions = []
            contentView = host
        }
    }

    func fitPane() {
        guard measuredHeight > 0 else { return }
        let visible = (screen ?? NSScreen.main)?.visibleFrame
        let chrome = frame.height - contentLayoutRect.height
        let height = min(measuredHeight + chrome, visible?.height ?? .greatestFiniteMagnitude)
        var target = frame
        target.origin.y = frame.maxY - height
        target.size.height = height
        if let visible {
            target.origin.y = min(max(target.minY, visible.minY), visible.maxY - height)
        }
        guard target != frame else { return }
        let animate = isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        setFrame(target, display: true, animate: animate)
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        PreferencesPage.allCases.map(\.identifier)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let pane = PreferencesPage(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = pane.title
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
        item.target = self
        item.action = #selector(selectPane(_:))
        return item
    }

    @objc private func selectPane(_ sender: NSToolbarItem) {
        if let next = PreferencesPage(rawValue: sender.itemIdentifier.rawValue) { select(next) }
    }
}
