import SwiftUI

extension LinkageCapability {
    var color: Color {
        switch self {
        case .recording: return Brand.success
        case .annotations, .pairing: return Brand.info
        case .progress, .expressions, .reviewSync: return Brand.amber
        default: return Brand.muted
        }
    }
}

struct LinkageStatusView: View {
    let status: LinkageStatus
    var compact = true
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(status.isImplemented ? Brand.muted : Brand.amber).frame(width: 7, height: 7).padding(.top, 5)
            Text(status.headline)
                .font(compact ? .footnote : .subheadline)
                .foregroundStyle(compact ? Brand.muted : Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }
}
