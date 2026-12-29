import SwiftUI

private extension UpdateOffer {
    var title: String {
        if beta { return L("Beta-Update verfügbar · Stoker \(release.name)", "Beta Update Available · Stoker \(release.name)") }
        return L("Update verfügbar · Stoker \(release.name)", "Update Available · Stoker \(release.name)")
    }

    var tint: Color { beta ? .orange : .active }
}

struct UpdateBanner: View {
    let updates: AppUpdates

    var body: some View {
        if updates.showBanner, let offer = updates.offer {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(offer.tint)
                Text(offer.title).fontWeight(.semibold).foregroundStyle(Color.ink).lineLimit(1)
                Spacer()
                if updates.installing {
                    ProgressView().controlSize(.small)
                    Text(L("Update wird vorbereitet …", "Preparing update…"))
                } else {
                    Button(updates.canInstall ? L("Aktualisieren", "Update") : L("Auf GitHub ansehen", "View on GitHub")) {
                        updates.install()
                    }
                    .buttonStyle(CapsuleButton(primary: true))
                    .disabled(updates.busy)
                    GlyphButton("xmark", L("Bis zum nächsten Start ausblenden", "Hide until next launch")) {
                        updates.dismiss()
                    }
                }
            }
            .padding(.leading, 94).padding(.trailing, 16).frame(height: 50)
            .background(offer.tint.opacity(0.10)).background(Color.paper)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}

struct UpdateSettings: View {
    @Bindable var updates: AppUpdates

    var body: some View {
        Form {
            Section {
                LabeledContent(L("Installiert", "Installed"), value: "Stoker " + updates.current)
                HStack {
                    if updates.busy {
                        ProgressView().controlSize(.small)
                        Text(updates.installing ? L("Update wird vorbereitet …", "Preparing update…") : L("Suche nach Updates …", "Checking for updates…"))
                    } else if let offer = updates.offer {
                        Text(offer.title).fontWeight(.medium).foregroundStyle(offer.tint)
                    } else if !updates.failed && updates.checkedThisSession {
                        Label(L("Stoker ist aktuell.", "Stoker is up to date."), systemImage: "checkmark.circle")
                    }
                    Spacer()
                    Button(L("Jetzt suchen", "Check Now")) { updates.check() }.disabled(updates.busy)
                }
                if updates.offer != nil && !updates.installing {
                    HStack {
                        Text(updates.canInstall
                             ? L("Stoker startet nach der Installation neu.", "Stoker restarts after installation.")
                             : L("Für die Installation in der App brauchst du eine mit Developer ID signierte Kopie in einem beschreibbaren Ordner.",
                                 "In-app installation requires a Developer ID–signed copy in a writable folder."))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(updates.canInstall ? L("Laden und installieren", "Download and Install") : L("Auf GitHub ansehen", "View on GitHub")) {
                            updates.install()
                        }.buttonStyle(.borderedProminent).disabled(updates.busy)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if updates.failed && !updates.checking {
                        Text(L("Die Suche auf GitHub ist fehlgeschlagen. Versuche es später erneut.",
                               "Couldn’t check GitHub for updates. Try again later.")).foregroundStyle(.red)
                    }
                    if let date = updates.lastCheck {
                        Text(L("Zuletzt erfolgreich gesucht am ", "Last successful check on ") +
                             date.formatted(.dateTime.day().month().year().hour().minute().locale(AppLanguage.locale)))
                    }
                }
            }
            Section {
                Toggle(L("Automatisch nach Updates suchen", "Automatically check for updates"), isOn: $updates.automatic)
                Toggle(L("Beta-Updates erhalten", "Include beta updates"), isOn: $updates.betas)
            } header: {
                Text(L("Suche", "Update Checks"))
            } footer: {
                Text(L("Stoker sucht beim Start und danach stündlich auf GitHub. Die Installation startest du selbst.",
                       "Stoker checks GitHub at launch and every hour afterward. You choose when to install."))
            }.disabled(updates.installing)
            Section {
                Toggle(L("Vor dem Update anzeigen", "Show before updating"), isOn: $updates.notesBefore)
                Toggle(L("Nach dem Update anzeigen", "Show after updating"), isOn: $updates.notesAfter)
            } header: {
                Text(L("Neuigkeiten", "Release Notes"))
            } footer: {
                Text(L("Nach dem Update siehst du die Neuigkeiten nur, wenn sie vorher nicht angezeigt wurden.",
                       "After the update, you’ll only see release notes if they weren’t shown before."))
            }.disabled(updates.installing)
        }
    }
}
