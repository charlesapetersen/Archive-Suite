import SwiftUI

struct FacingSpreadReviewView: View {
    let proposal: FacingSpreadProposal
    let choose: (FacingSpreadProposal.Choice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Split facing pages?").font(.headline)
            Text(proposal.name).foregroundStyle(.secondary)
            let crop = proposal.crop
            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height
                ZStack(alignment: .topLeading) {
                    Image(decorative: proposal.image, scale: 1).resizable()
                    Path { path in
                        path.move(to: CGPoint(x: w * CGFloat(crop.top) / CGFloat(crop.width), y: 0))
                        path.addLine(to: CGPoint(x: w * CGFloat(crop.bottom) / CGFloat(crop.width), y: h))
                    }
                    .stroke(.black, lineWidth: 4)
                    Path { path in
                        path.move(to: CGPoint(x: w * CGFloat(crop.top) / CGFloat(crop.width), y: 0))
                        path.addLine(to: CGPoint(x: w * CGFloat(crop.bottom) / CGFloat(crop.width), y: h))
                    }
                    .stroke(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
            }
            .aspectRatio(CGFloat(crop.width) / CGFloat(crop.height), contentMode: .fit)
            .accessibilityHidden(true)
            Text(crop.side == .left ? "Left page first, then right" : "Right page first, then left")
                .accessibilityIdentifier("ap.spread.order")
            Text(proposal.isPDFPage
                 ? "The untouched source PDF will be kept."
                 : "The untouched photograph will be kept with the reading PDF.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                if !proposal.isPDFPage {
                    Button("Turn 180°") { choose(.turn) }
                        .accessibilityIdentifier("ap.spread.turn")
                }
                Spacer()
                Button("Keep Whole") { choose(.keepWhole) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("ap.spread.keep")
                Button("Split Pages") { choose(.split) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("ap.spread.split")
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}
