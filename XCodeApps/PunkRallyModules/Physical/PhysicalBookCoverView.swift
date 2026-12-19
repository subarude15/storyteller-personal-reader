//
//  PhysicalBookCoverView.swift
//  ink+amp
//
//  Reusable cover thumbnail for physical books with dark book fallback.
//
//  SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import SwiftUI

struct PhysicalBookCoverView: View {
    let coverURL: String?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.coverCornerRadius, style: .continuous)
                .fill(Color(white: 0.14))

            if let coverURL, let url = URL(string: coverURL) {
                AsyncImage(url: url) { phase in
                    switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: width, height: height)
                                .clipped()
                        default:
                            placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: PunkRallyTheme.Metric.coverCornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            Color(white: 0.16)
            Image(systemName: "book.closed.fill")
                .font(.system(size: min(width, height) * 0.34))
                .foregroundStyle(Color.white.opacity(0.65))
        }
        .frame(width: width, height: height)
    }
}
#endif
