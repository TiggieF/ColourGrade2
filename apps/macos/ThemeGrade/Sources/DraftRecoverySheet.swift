import AppKit
import SwiftUI

extension View {
    /// Starts the draft journal, offers drafts left by an earlier session and shows journal notes.
    func draftRecovery(studio: Studio, video: VideoStudio) -> some View {
        modifier(DraftRecoveryHook(studio: studio, video: video))
    }
}

private struct DraftRecoveryHook: ViewModifier {
    let studio: Studio
    let video: VideoStudio
    @State private var recovery: DraftRecovery?

    func body(content: Content) -> some View {
        content
            // A strip along the bottom edge rather than a floating note, so it never covers the colour strip.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let recovery { DraftRecoveryBanner(recovery: recovery, studio: studio) }
            }
            .sheet(isPresented: Binding(get: { recovery?.presentingOffers == true },
                                        set: { if !$0 { recovery?.decideLater() } })) {
                if let recovery { DraftRecoverySheet(recovery: recovery) }
            }
            .task { recovery = DraftRecovery.start(studio: studio, video: video) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                recovery?.close()
            }
    }
}

struct DraftRecoverySheet: View {
    let recovery: DraftRecovery
    /// Keyboard focus starts on Restore, never on Discard, so Space or Return cannot throw work away.
    @FocusState private var focused: DraftRecovery.Offer.ID?

    private var firstRestorable: DraftRecovery.Offer.ID? { recovery.offers.first { $0.outdated == nil }?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskHeader("Restore unsaved changes?", "clock.arrow.circlepath")
            Text("ThemeGrade closed before these changes were saved. Restored changes stay unsaved until you save them.")
                .font(.callout).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(recovery.offers) { offer in row(offer) }
                }
            }.frame(maxHeight: 380)
            if let notice = recovery.notice {
                Text(notice).font(.caption).foregroundStyle(Desk.spectrum[3])
            }
            HStack {
                Spacer()
                Button("Decide Later") { recovery.decideLater() }.buttonStyle(DeskButton())
                    .keyboardShortcut(.cancelAction)
                    .help("Keep these changes and ask again next time ThemeGrade opens")
            }
        }
        .padding(20)
        .defaultFocus($focused, firstRestorable)
        // A sheet starts its key loop at the first button, Discard; move focus once the sheet is up.
        .onAppear { DispatchQueue.main.async { focused = firstRestorable } }
        .frame(width: 520)
        .background(Desk.panel)
        .preferredColorScheme(.dark)
        .tint(Desk.accent)
    }

    private func row(_ offer: DraftRecovery.Offer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(offer.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Spacer()
                if offer.outdated != nil { DeskCaption("Out of date") }
            }
            Text(offer.detail).font(.caption).foregroundStyle(Desk.muted)
            ForEach(Array(offer.changes.enumerated()), id: \.offset) { _, change in
                Text(change).font(Desk.mono).foregroundStyle(offer.outdated == nil ? Desk.accent : Desk.muted)
            }
            if let reason = offer.outdated {
                Text("\(reason) You can see what it held, but it cannot be applied.")
                    .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Discard") { recovery.discard(offer) }.buttonStyle(DeskButton())
                    .accessibilityLabel("Discard unsaved changes to \(offer.title)")
                if offer.outdated == nil {
                    Button("Restore") { recovery.restore(offer) }.buttonStyle(DeskButton(primary: true))
                        .accessibilityLabel("Restore unsaved changes to \(offer.title)")
                        .focused($focused, equals: offer.id)
                        .keyboardShortcut(offer.id == firstRestorable ? .defaultAction : nil)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Desk.raised, in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
    }
}

/// A short note when the journal cannot be written, and Save or Discard for a restored photo draft.
private struct DraftRecoveryBanner: View {
    let recovery: DraftRecovery
    let studio: Studio

    var body: some View {
        if let issue = recovery.writeIssue {
            note(issue, symbol: "exclamationmark.triangle")
        } else if let notice = recovery.notice, !recovery.presentingOffers {
            note(notice, symbol: "info.circle") {
                Button("Dismiss") { recovery.dismissNotice() }.buttonStyle(DeskButton())
            }
        } else if recovery.showsRestoredStillActions {
            note("Restored changes are not saved yet.", symbol: "clock.arrow.circlepath") {
                Button("Discard") {
                    studio.cancelDraft()
                    studio.status = "Discarded the restored changes."
                }.buttonStyle(DeskButton())
                Button("Save") { studio.commitDraft(label: "Restored adjustment") }.buttonStyle(DeskButton(primary: true))
            }
        }
    }

    private func note(_ text: String, symbol: String,
                      @ViewBuilder actions: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Label { Text(text).font(.callout).lineLimit(2) } icon: {
                    Image(systemName: symbol).foregroundStyle(Desk.accent)
                }
                Spacer(minLength: 12)
                actions()
            }
            .padding(.horizontal, 16).padding(.vertical, 9)
        }
        .background(Desk.panel)
        .preferredColorScheme(.dark)
    }
}
