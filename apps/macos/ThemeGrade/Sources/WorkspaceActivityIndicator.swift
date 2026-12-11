import SwiftUI

struct WorkspaceActivityIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let title: LocalizedStringKey?

    init(_ title: LocalizedStringKey? = nil) {
        self.title = title
    }

    var body: some View {
        if let title {
            if reduceMotion {
                Label(title, systemImage: "clock")
            } else {
                ProgressView(title)
            }
        } else if reduceMotion {
            Image(systemName: "clock").imageScale(.small)
                .accessibilityLabel("In progress")
        } else {
            ProgressView().controlSize(.small)
        }
    }
}
