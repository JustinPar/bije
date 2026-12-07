import BijeKit
import SwiftUI

/// A Bijou's banner: its photo, or a gradient without one (the brand's, or one picked by `seed`, the Bijou's id, in a
/// list). With `showsPill`, the date pill sits astride the
/// bottom edge, on the leading side (the card and the detail page); the view is then taller by half the pill, so the
/// content below never runs under it. `cornerRadius` rounds the picture only (the Mac's detail page), never the pill.
struct BijouBanner: View {
    let banner: BannerDTO?
    let startsAt: Date
    let height: CGFloat
    var showsPill = false
    var seed: String? = nil
    var cornerRadius: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            picture
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            if showsPill {
                BijouDatePill(startsAt: startsAt, large: true)
                    .padding(.leading, Theme.Spacing.l)
                    .padding(.top, height - BijouDatePill.largeSize.height / 2)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var picture: some View {
        if let banner {
            // The thumbnail is enough for a small banner (the list's tile).
            MediaImage(mediaId: banner.id, thumbnail: height <= 120)
        } else {
            Rectangle().fill(seed.map(Theme.bijouGradient) ?? Theme.brandGradient)
        }
    }
}

/// The day of a Bijou: a calendar leaf, « SAM » over « 24 », on the card and the detail page; a small tag « SAM 24 »
/// on the corner of a list's tile.
struct BijouDatePill: View {
    let startsAt: Date
    /// The card's and the detail page's leaf; the list's tile has the small tag.
    var large = false

    static let largeSize = CGSize(width: 46, height: 50)

    var body: some View {
        let pill = BijouRules.pill(startsAt)
        Group {
            if large {
                VStack(spacing: 0) {
                    Text(pill.weekday)
                        .font(Theme.Typography.pillWeekdayLarge)
                        .foregroundStyle(Theme.Palette.invitePink)
                    Text(pill.day)
                        .font(Theme.Typography.pillDayLarge)
                        .foregroundStyle(Color.primary)
                        .monospacedDigit()
                }
                .frame(width: Self.largeSize.width, height: Self.largeSize.height)
                .background(Theme.Palette.pillSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                (Text(pill.weekday + " ").foregroundStyle(Theme.Palette.invitePink)
                    + Text(pill.day).foregroundStyle(Color.primary))
                    .font(Theme.Typography.pillSmall)
                    .monospacedDigit()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Theme.Palette.pillSurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(pill.weekday) \(pill.day)")
    }
}

#Preview("Bijou banner") {
    VStack(spacing: 24) {
        BijouBanner(banner: nil, startsAt: Date().addingTimeInterval(4 * 86400), height: 140, showsPill: true)
        HStack(spacing: 16) {
            ForEach(["a", "b", "c", "d"], id: \.self) { seed in
                BijouBanner(banner: nil, startsAt: Date(), height: 56, seed: seed)
                    .frame(width: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topLeading) { BijouDatePill(startsAt: Date()).offset(x: -4, y: -4) }
            }
        }
    }
    .padding()
}
