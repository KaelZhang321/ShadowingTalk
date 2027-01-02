import SwiftUI

extension LinkageCapability {
    var color: Color {
        switch self {
        case .recording, .progress, .expressions: return Brand.success
        case .annotations, .pairing: return Brand.info
        case .reviewSync: return Brand.amber
        default: return Brand.muted
        }
    }
}

struct LinkageStatusView: View {
    let status: LinkageStatus
    var compact = true

    private var dotColor: Color {
        switch status {
        case .synced: return Brand.success
        case .syncing: return Brand.cyan
        case .localOnly: return Brand.muted
        default: return Brand.amber
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(dotColor).frame(width: 7, height: 7).padding(.top, 5)
            Text(status.headline)
                .font(compact ? .footnote : .subheadline)
                .foregroundStyle(compact ? Brand.muted : Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }
}
