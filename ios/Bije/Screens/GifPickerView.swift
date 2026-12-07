import BijeKit
import SwiftUI

/// The GIF picker (#13): « Rechercher sur KLIPY » with the « Powered by KLIPY » logo beside it, the trends
/// without text, a grid of 2 columns (3 on the Mac) that loads the next page near its end. A GIF touched is
/// handed to `onPick` and the sheet closes.
struct GifPickerView: View {
    let onPick: (GifItem) -> Void
    @State private var model: GifSearchModel
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.mediaBaseURL) private var baseURL
    @FocusState private var focused: Bool

    #if os(macOS)
    private static let columnCount = 3
    #else
    private static let columnCount = 2
    #endif

    init(load: @escaping GifLoader, onPick: @escaping (GifItem) -> Void) {
        self.onPick = onPick
        _model = State(initialValue: GifSearchModel(load: load))
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.s) {
                TextField(GifText.searchPlaceholder, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .accessibilityIdentifier("gif.search")
                Image("PoweredByKlipy")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 16)
                    .accessibilityLabel(GifText.attribution)
                    .accessibilityIdentifier("gif.attribution")
                    .accessibilityAddTraits(.isImage)
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fermer")
                    .accessibilityIdentifier("gif.close")
                    .keyboardShortcut(.cancelAction)
            }
            .padding([.horizontal, .top], Theme.Spacing.m)
            content
        }
        .onChange(of: text) { _, value in model.search(value) }
        .task { model.start() }
        #if os(macOS)
        .onAppear { focused = true }   // the Mac types at once; the iPhone's keyboard would hide the grid
        #endif
        .macSheet(width: 560, height: 620)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading where model.items.isEmpty:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable:
            message(GifText.unavailable)
        case .empty:
            message(GifText.noResults)
        default:
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: Self.columnCount), spacing: 4) {
                    ForEach(model.items) { item in
                        cell(item).onAppear { model.loadMore(after: item) }
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
            }
        }
    }

    private func cell(_ item: GifItem) -> some View {
        Button {
            onPick(item)
            dismiss()
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let baseURL {
                        AnimatedImageView(source: .url(MediaAuth.gifPreviewURL(baseURL: baseURL, id: item.id)),
                                          playing: true, contentMode: .fill, maxPixelSize: 360) {
                            Theme.Palette.placeholder
                        }
                    } else {
                        Theme.Palette.placeholder
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(GifText.cellLabel(item))
        .accessibilityIdentifier("gif.cell.\(item.id)")
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("gif.message")
    }
}
