import Foundation
import SwiftUI
import OpenChatUI

/// One product pick, a side-by-side comparison, or a horizontal carousel.
public struct ProductCardView: View {
    public let payload: ProductCardPayload
    public let context: any CapabilityViewContext

    @State private var openLink: IdentifiedURL?

    @Environment(\.chatTheme) private var theme

    public init(payload: ProductCardPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
    }

    public var body: some View {
        CapabilityCard(padding: 0) {
            VStack(alignment: .leading, spacing: 12) {
                if let title = payload.title, !title.isEmpty, payload.layout != .single {
                    CapabilityCardHeader(systemImage: "bag", title: title, subtitle: CardText.count(payload.products.count, "product", "products"))
                        .padding(.horizontal, 16)
                        .padding(.top, 16)
                }
                switch payload.layout {
                case .single:
                    if let product = payload.products.first {
                        ProductTile(product: product, imageHeight: 180, onView: { openProduct($0) })
                            .padding(16)
                    }
                case .comparison:
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(payload.products.prefix(3).enumerated()), id: \.element.id) { index, product in
                            if index > 0 {
                                Rectangle().fill(theme.hairlineColor).frame(width: 1)
                            }
                            ProductTile(product: product, imageHeight: 110, onView: { openProduct($0) })
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                    .padding(.bottom, 4)
                case .carousel:
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(payload.products) { product in
                                ProductTile(product: product, imageHeight: 120, onView: { openProduct($0) })
                                    .padding(12)
                                    .frame(width: 220, alignment: .topLeading)
                                    .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, (payload.title ?? "").isEmpty ? 16 : 0)
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .cardOpensWebLinks($openLink)
    }

    private func openProduct(_ url: URL) {
        openLink = IdentifiedURL(url: url)
    }
}

/// Image, brand, name, price, rating, highlights, and a View button.
struct ProductTile: View {
    let product: ProductCardPayload.Product
    let imageHeight: CGFloat
    let onView: (URL) -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if product.imageURL != nil {
                CapabilityRemoteImage(url: product.imageURL, contentMode: .fit, placeholderSymbol: "bag")
                    .frame(maxWidth: .infinity)
                    .frame(height: imageHeight)
                    .background(theme.cardInsetColor)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let brand = product.brand, !brand.isEmpty {
                    Text(brand)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .lineLimit(1)
                }
                Text(product.name)
                    .font(theme.bodyFont(size: 16, weight: .semibold))
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(2)
            }
            if let price = product.price, !price.isEmpty {
                Text(price)
                    .font(theme.bodyFont(size: 16, weight: .semibold))
                    .foregroundStyle(theme.primaryTextColor)
            }
            if let rating = product.rating {
                ratingRow(rating)
            }
            if !product.highlights.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(product.highlights, id: \.self) { highlight in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(theme.successColor)
                            Text(highlight)
                                .font(theme.captionFont)
                                .foregroundStyle(theme.secondaryTextColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if let url = product.url, CardText.isWebURL(url) {
                CapabilityPillButton("View", systemImage: "arrow.up.right", style: .subtle) {
                    onView(url)
                }
                .padding(.top, 2)
                .accessibilityLabel("View \(product.name)")
            }
        }
    }

    private func ratingRow(_ rating: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(RatingStars.symbols(for: rating).enumerated()), id: \.offset) { _, symbol in
                Image(systemName: symbol)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.accentColor)
            }
            Text(String(format: "%.1f", rating))
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.primaryTextColor)
                .padding(.leading, 3)
            if let count = product.reviewCount {
                Text("(\(count.formatted()))")
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RatingStars.accessibilityText(rating: rating, reviewCount: product.reviewCount))
    }
}
