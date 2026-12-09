import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
@preconcurrency import PhotosUI
#endif

/// Photos drawer that opens directly below the composer card.
///
/// Uses the out-of-process inline `PhotosPicker`, so the app never asks for Photo Library access:
/// only the photos the person selects are shared. When `samples` are supplied (Simulator and
/// Harness demos), it shows them in a grid instead.
public struct InlinePhotosDrawer: View {
    public var samples: [PreviewPhotoSample]
    public var height: CGFloat
    public var maxSelection: Int
    public var onAttach: ([ChatAttachment]) -> Void
    public var onClose: () -> Void

    @Environment(\.chatTheme) private var theme
    @State private var selectedSampleIDs: [String]
    @State private var isLoading = false
    #if os(iOS)
    @State private var pickerItems: [PhotosPickerItem] = []
    #endif

    public init(
        samples: [PreviewPhotoSample] = [],
        height: CGFloat = 330,
        maxSelection: Int = 10,
        initialSelectedSampleIDs: [String] = [],
        onAttach: @escaping ([ChatAttachment]) -> Void,
        onClose: @escaping () -> Void
    ) {
        let sampleIDs = Set(samples.map(\.id))
        var seen: Set<String> = []
        let initial = initialSelectedSampleIDs.filter { sampleIDs.contains($0) && seen.insert($0).inserted }
        _selectedSampleIDs = State(initialValue: Array(initial.prefix(max(maxSelection, 0))))
        self.samples = samples
        self.height = height
        self.maxSelection = maxSelection
        self.onAttach = onAttach
        self.onClose = onClose
    }

    private var selectionCount: Int {
        #if os(iOS)
        return samples.isEmpty ? pickerItems.count : selectedSampleIDs.count
        #else
        return selectedSampleIDs.count
        #endif
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: height)
        .background(theme.surfaceColor, ignoresSafeAreaEdges: .bottom)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if selectionCount > 0 {
                attachPill
                    .padding(16)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: selectionCount)
        .ignoresSafeArea(edges: .bottom)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 12, weight: .semibold))
            Text("Photos aren't shared until you select them.")
                .font(theme.captionFont)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.primaryTextColor)
                    .frame(width: 28, height: 28)
                    .background(theme.hairlineColor, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close photos")
        }
        .foregroundStyle(theme.secondaryTextColor)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if !samples.isEmpty {
            sampleGrid
        } else {
            #if os(iOS)
            PhotosPicker(
                selection: $pickerItems,
                maxSelectionCount: maxSelection,
                selectionBehavior: .ordered,
                matching: .images
            ) {
                Text("Choose photos")
            }
            .photosPickerStyle(.inline)
            .photosPickerAccessoryVisibility(.hidden, edges: .all)
            .photosPickerDisabledCapabilities(.search)
            #else
            Text("Photos aren't available on this device.")
                .font(theme.captionFont)
                .foregroundStyle(theme.mutedTextColor)
            #endif
        }
    }

    private var sampleGrid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                ForEach(samples) { sample in
                    Button {
                        toggle(sample)
                    } label: {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay { AttachmentImage(data: sample.data) }
                            .clipped()
                            .overlay(alignment: .topTrailing) { badge(for: sample) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(sample.title)
                    .accessibilityAddTraits(selectedSampleIDs.contains(sample.id) ? .isSelected : [])
                }
            }
            .padding(.bottom, 72)
        }
    }

    @ViewBuilder
    private func badge(for sample: PreviewPhotoSample) -> some View {
        if let index = selectedSampleIDs.firstIndex(of: sample.id) {
            Text("\(index + 1)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(theme.onAccentColor)
                .frame(width: 24, height: 24)
                .background(theme.selectionBadgeColor, in: Circle())
                .overlay(Circle().strokeBorder(theme.onAccentColor, lineWidth: 1.5))
                .padding(6)
        } else {
            Circle()
                .strokeBorder(theme.onAccentColor.opacity(0.9), lineWidth: 1.5)
                .frame(width: 24, height: 24)
                .padding(6)
        }
    }

    private var attachPill: some View {
        Button {
            attach()
        } label: {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(selectionCount == 1 ? "Attach 1 item" : "Attach \(selectionCount) items")
                    .font(theme.bodyFont.weight(.semibold))
            }
            .foregroundStyle(theme.primaryTextColor)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .disabled(isLoading)
    }

    private func toggle(_ sample: PreviewPhotoSample) {
        if let index = selectedSampleIDs.firstIndex(of: sample.id) {
            selectedSampleIDs.remove(at: index)
        } else if selectedSampleIDs.count < maxSelection {
            selectedSampleIDs.append(sample.id)
        }
    }

    private func attach() {
        if !samples.isEmpty {
            let attachments = selectedSampleIDs.compactMap { id in samples.first { $0.id == id }?.attachment }
            selectedSampleIDs = []
            onAttach(attachments)
            return
        }
        #if os(iOS)
        let items = pickerItems
        isLoading = true
        Task {
            var attachments: [ChatAttachment] = []
            for (offset, item) in items.enumerated() {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                let ext = type.preferredFilenameExtension ?? "jpg"
                attachments.append(ChatAttachment(
                    kind: .image,
                    filename: "Photo \(offset + 1).\(ext)",
                    mimeType: type.preferredMIMEType ?? "image/jpeg",
                    data: data
                ))
            }
            isLoading = false
            pickerItems = []
            onAttach(attachments)
        }
        #endif
    }
}
