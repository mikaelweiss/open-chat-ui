import Foundation
import SwiftUI
#if os(iOS)
@preconcurrency import AVFoundation
import UIKit
#endif

/// Camera drawer that opens directly below the composer card, about keyboard height.
///
/// On a device with a camera it shows a live `AVCaptureSession` preview (the host app needs
/// `NSCameraUsageDescription`). Without one, as in Simulator, it shows a framed viewfinder and the
/// shutter attaches a sample photo, and the drawer says so.
public struct InlineCameraDrawer: View {
    public var samplePhoto: PreviewPhotoSample?
    public var height: CGFloat
    public var onCapture: (ChatAttachment) -> Void
    public var onClose: () -> Void

    @Environment(\.chatTheme) private var theme
    @State private var camera = CameraCaptureModel()
    @State private var isFullScreen = false
    @State private var dragOffset: CGFloat = 0

    public init(
        samplePhoto: PreviewPhotoSample? = nil,
        height: CGFloat = 320,
        onCapture: @escaping (ChatAttachment) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.samplePhoto = samplePhoto
        self.height = height
        self.onCapture = onCapture
        self.onClose = onClose
    }

    public var body: some View {
        CameraSurface(camera: camera, samplePhoto: samplePhoto, isFullScreen: false, onCapture: onCapture, onClose: onClose) {
            isFullScreen = true
        }
        .frame(height: height)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous))
        .offset(y: max(dragOffset, 0))
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in dragOffset = value.translation.height }
                .onEnded { value in
                    if value.translation.height > 80 {
                        onClose()
                    }
                    withAnimation(.snappy) { dragOffset = 0 }
                }
        )
        .ignoresSafeArea(edges: .bottom)
        .task { await camera.start() }
        .onDisappear { camera.stop() }
        .openChatFullScreenCover(isPresented: $isFullScreen) {
            CameraSurface(camera: camera, samplePhoto: samplePhoto, isFullScreen: true, onCapture: { attachment in
                onCapture(attachment)
                isFullScreen = false
            }, onClose: {
                isFullScreen = false
            }, onFullScreen: nil)
            .ignoresSafeArea()
            .environment(\.chatTheme, theme)
        }
    }
}

/// Viewfinder plus floating controls, shared by the drawer and its full-screen mode.
private struct CameraSurface: View {
    let camera: CameraCaptureModel
    let samplePhoto: PreviewPhotoSample?
    let isFullScreen: Bool
    let onCapture: (ChatAttachment) -> Void
    let onClose: () -> Void
    let onFullScreen: (() -> Void)?

    @Environment(\.chatTheme) private var theme

    var body: some View {
        ZStack {
            viewfinder

            VStack(spacing: 0) {
                if !isFullScreen {
                    Capsule()
                        .fill(theme.primaryTextColor.opacity(0.35))
                        .frame(width: 36, height: 4)
                        .padding(.top, 8)
                        .accessibilityHidden(true)
                }
                GlassEffectContainer(spacing: 12) {
                    HStack {
                        GlassCircleButton(systemImage: "xmark", size: 36, accessibilityLabel: isFullScreen ? "Exit full screen" : "Close camera") {
                            onClose()
                        }
                        Spacer()
                        Menu {
                            Button {
                                Task { await camera.flip() }
                            } label: {
                                Label("Flip camera", systemImage: "arrow.triangle.2.circlepath.camera")
                            }
                            .disabled(!camera.isLive)
                            Toggle(isOn: Binding(get: { camera.isFlashOn }, set: { camera.isFlashOn = $0 })) {
                                Label("Flash", systemImage: "bolt")
                            }
                            .disabled(!camera.isLive)
                            if let onFullScreen {
                                Button {
                                    onFullScreen()
                                } label: {
                                    Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(theme.primaryTextColor)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .menuOrder(.fixed)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .accessibilityLabel("Camera options")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, isFullScreen ? 56 : 6)

                Spacer()

                ShutterButton(isBusy: camera.isCapturing) {
                    Task {
                        if let attachment = await camera.capture(sample: samplePhoto) {
                            onCapture(attachment)
                        }
                    }
                }
                .disabled(!camera.canCapture)
                .padding(.bottom, isFullScreen ? 48 : 22)
            }
        }
    }

    @ViewBuilder
    private var viewfinder: some View {
        switch camera.status {
        case .live:
            #if os(iOS)
            CameraPreviewView(session: camera.captureSession)
            #else
            SimulatedViewfinder(caption: nil)
            #endif
        case .starting:
            SimulatedViewfinder(caption: nil)
        case .simulated:
            SimulatedViewfinder(caption: camera.canCapture ? "Sample camera" : "No camera on this device")
        case .denied:
            SimulatedViewfinder(caption: "Camera access is off in Settings")
        }
    }
}

private struct ShutterButton: View {
    let isBusy: Bool
    let action: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(theme.primaryTextColor, lineWidth: 3)
                    .frame(width: 64, height: 64)
                Circle()
                    .fill(theme.primaryTextColor)
                    .frame(width: 52, height: 52)
                    .scaleEffect(isBusy ? 0.85 : 1)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: isBusy)
        .accessibilityLabel("Take photo")
    }
}

/// Dark studio viewfinder with corner framing marks and, when there's no live preview,
/// one short caption at the top that says why.
private struct SimulatedViewfinder: View {
    let caption: String?

    @Environment(\.chatTheme) private var theme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [theme.elevatedSurfaceColor, theme.codeBackgroundColor],
                startPoint: .top,
                endPoint: .bottom
            )
            FramingMarks()
                .stroke(theme.primaryTextColor.opacity(0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .padding(.horizontal, 56)
                .padding(.vertical, 64)
        }
        .overlay(alignment: .top) {
            if let caption {
                Text(caption)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .lineLimit(1)
                    .padding(.top, 20)
            }
        }
    }
}

private struct FramingMarks: Shape {
    func path(in rect: CGRect) -> Path {
        let length = min(rect.width, rect.height) * 0.14
        var path = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1),
            (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.minX, y: rect.maxY), 1, -1),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1)
        ]
        for (corner, dx, dy) in corners {
            path.move(to: CGPoint(x: corner.x, y: corner.y + dy * length))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x + dx * length, y: corner.y))
        }
        return path
    }
}

/// Sample scene rendered into a photo when no camera is available.
private struct SampleCaptureScene: View {
    let theme: ChatTheme

    var body: some View {
        ZStack {
            LinearGradient(colors: [theme.userBubbleColor, theme.canvasColor], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(theme.accentColor.opacity(0.85))
                .frame(width: 220, height: 220)
                .offset(x: 90, y: -70)
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .fill(theme.surfaceColor)
                .frame(width: 260, height: 160)
                .offset(x: -60, y: 110)
        }
        .frame(width: 600, height: 800)
    }
}

// MARK: - Capture model

@MainActor
@Observable
final class CameraCaptureModel {
    enum Status: Equatable {
        case starting
        case live
        case simulated
        case denied
    }

    private(set) var status: Status = .starting
    private(set) var isCapturing = false
    var isFlashOn = false

    @ObservationIgnored private let log = OpenChatLog(category: "UI.Camera")
    #if os(iOS)
    @ObservationIgnored private let engine = CameraCaptureEngine()
    @ObservationIgnored private var position: AVCaptureDevice.Position = .back

    var captureSession: AVCaptureSession { engine.session }
    #endif

    var isLive: Bool { status == .live }

    var canCapture: Bool {
        switch status {
        case .live: return !isCapturing
        case .simulated:
            #if os(iOS)
            return !isCapturing
            #else
            return false
            #endif
        case .starting, .denied: return false
        }
    }

    func start() async {
        #if os(iOS)
        guard CameraCaptureEngine.hasCamera else {
            status = .simulated
            return
        }
        var authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization == .notDetermined {
            authorization = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        }
        guard authorization == .authorized else {
            status = .denied
            return
        }
        if await engine.configure(position: position) {
            engine.start()
            status = .live
        } else {
            log.error("Camera configuration failed")
            status = .simulated
        }
        #else
        status = .simulated
        #endif
    }

    func stop() {
        #if os(iOS)
        engine.stop()
        #endif
    }

    func flip() async {
        #if os(iOS)
        guard status == .live else { return }
        let next: AVCaptureDevice.Position = position == .back ? .front : .back
        if await engine.configure(position: next) {
            position = next
        }
        #endif
    }

    /// Takes a photo, or in simulated mode returns the sample photo (or a rendered sample scene).
    func capture(sample: PreviewPhotoSample?) async -> ChatAttachment? {
        guard canCapture else { return nil }
        isCapturing = true
        defer { isCapturing = false }
        let stamp = Self.timestamp()
        #if os(iOS)
        if status == .live {
            guard let data = await engine.capture(flash: isFlashOn) else {
                log.error("Photo capture returned no data")
                return nil
            }
            return ChatAttachment(kind: .image, filename: "Photo \(stamp).jpg", mimeType: "image/jpeg", data: data)
        }
        if let sample {
            return ChatAttachment(kind: .image, filename: "Photo \(stamp).\(sample.mimeType == "image/png" ? "png" : "jpg")", mimeType: sample.mimeType, data: sample.data)
        }
        let renderer = ImageRenderer(content: SampleCaptureScene(theme: .defaultDark))
        renderer.scale = 1
        guard let data = renderer.uiImage?.jpegData(compressionQuality: 0.85) else { return nil }
        return ChatAttachment(kind: .image, filename: "Photo \(stamp).jpg", mimeType: "image/jpeg", data: data)
        #else
        return nil
        #endif
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter.string(from: Date())
    }
}

#if os(iOS)
/// Owns the capture session. All session work runs on one serial queue.
final class CameraCaptureEngine: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "OpenChatUI.CameraCapture")
    private let photoOutput = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    /// Delegates stay alive until their capture finishes. Touched only on `queue`.
    private var inFlight: [Int64: PhotoCaptureDelegate] = [:]

    static var hasCamera: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified) != nil
    }

    func configure(position: AVCaptureDevice.Position) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.configureOnQueue(position: position))
            }
        }
    }

    private func configureOnQueue(position: AVCaptureDevice.Position) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let newInput = try? AVCaptureDeviceInput(device: device) else { return false }
        if let input { session.removeInput(input) }
        guard session.canAddInput(newInput) else {
            if let input, session.canAddInput(input) { session.addInput(input) }
            return false
        }
        session.addInput(newInput)
        input = newInput
        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        // Without an attached photo output the shutter would raise an exception, so report failure.
        return session.outputs.contains(photoOutput)
    }

    func start() {
        queue.async {
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func capture(flash: Bool) async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async {
                let settings = AVCapturePhotoSettings()
                if flash, self.photoOutput.supportedFlashModes.contains(.on) {
                    settings.flashMode = .on
                }
                let id = settings.uniqueID
                // The delegate's entry is removed on completion, which breaks the reference cycle.
                let delegate = PhotoCaptureDelegate { data in
                    self.queue.async { self.inFlight[id] = nil }
                    continuation.resume(returning: data)
                }
                self.inFlight[id] = delegate
                self.photoOutput.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }
}

/// Collects the photo data and reports once, when the capture finishes.
private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let completion: @Sendable (Data?) -> Void
    private var data: Data?

    init(completion: @escaping @Sendable (Data?) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if error == nil { data = photo.fileDataRepresentation() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        completion(error == nil ? data : nil)
    }
}

/// Live camera preview layer.
private struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // `layerClass` guarantees the layer type.
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}
#endif
