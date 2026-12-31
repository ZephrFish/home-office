import AVFoundation
import SwiftUI
import Synchronization

/// Shows the camera and how loud the microphone is, to look at before a call.
/// Both are on only while its window is open, and nothing is recorded.
@MainActor @Observable
final class CallCheck {
    private(set) var cameras: [AVCaptureDevice] = []
    private(set) var cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
    private(set) var microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)
    /// 0...1
    private(set) var level: Double = 0

    var camera: String? {
        didSet { if camera != oldValue { update() } }
    }

    var microphone: String? {
        didSet { if microphone != oldValue { update() } }
    }

    @ObservationIgnored private let capture = Capture()
    @ObservationIgnored private var isOpen = false
    var preview: CALayer { capture.preview }

    func start(microphone: String?) async {
        isOpen = true
        self.microphone = microphone
        // One question at a time.
        if cameraAccess == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video) }
        if microphoneAccess == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
        microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)
        cameras = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
        if camera == nil { camera = (AVCaptureDevice.default(for: .video) ?? cameras.first)?.uniqueID }
        update()
        while isOpen, !Task.isCancelled {
            level = Self.level(decibels: capture.decibels)
            try? await Task.sleep(for: .milliseconds(66))
        }
    }

    func stop() {
        isOpen = false
        capture.stop()
    }

    private func update() {
        // The window may have closed while macOS was asking.
        guard isOpen else { return }
        capture.start(
            camera: cameraAccess == .authorized ? camera : nil,
            microphone: microphoneAccess == .authorized ? microphone : nil)
    }

    /// Speech is around −30 dB, and a quiet room below −50.
    nonisolated static func level(decibels: Float) -> Double {
        decibels.isFinite ? min(max(Double(decibels + 60) / 60, 0), 1) : 0
    }
}

/// Runs the session on its own queue, as starting takes a moment.
private final class Capture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Connected before there is a camera, so that the picture is never shown unmirrored.
    let preview = AVCaptureVideoPreviewLayer()
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "capture")
    private let sound = AVCaptureAudioDataOutput()
    private let latest = Atomic<UInt32>((-Float.infinity).bitPattern)

    var decibels: Float { Float(bitPattern: latest.load(ordering: .relaxed)) }

    override init() {
        super.init()
        preview.videoGravity = .resizeAspectFill
        preview.session = session
    }

    /// Changes what is captured. Either can be nil.
    func start(camera: String?, microphone: String?) {
        queue.async { [self] in
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            for device in [camera, microphone].compactMap({ $0 }).compactMap(AVCaptureDevice.init(uniqueID:)) {
                if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) { session.addInput(input) }
            }
            if session.outputs.isEmpty, session.canAddOutput(sound) {
                sound.setSampleBufferDelegate(self, queue: queue)
                session.addOutput(sound)
            }
            // Mirrored, as in most call apps.
            if let connection = preview.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
            session.commitConfiguration()
            latest.store((-Float.infinity).bitPattern, ordering: .relaxed)
            if session.inputs.isEmpty { session.stopRunning() } else if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [session] in
            session.stopRunning()
            session.inputs.forEach(session.removeInput)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let loudest = connection.audioChannels.map(\.averagePowerLevel).max() ?? -.infinity
        latest.store(loudest.bitPattern, ordering: .relaxed)
    }
}

struct CallCheckView: View {
    @Bindable var check: CallCheck
    let audio: AudioModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                Color.black
                if check.cameraAccess == .authorized, !check.cameras.isEmpty {
                    LayerView(layer: check.preview).accessibilityLabel("Camera picture")
                } else {
                    VStack(spacing: 10) {
                        Text(cameraMessage).foregroundStyle(.white.opacity(0.7))
                        if check.cameraAccess == .denied { settings("Privacy_Camera") }
                    }
                }
            }
            .frame(width: 480, height: 270)
            .clipShape(.rect(cornerRadius: 12))

            Grid(alignment: .leading, verticalSpacing: 10) {
                if !check.cameras.isEmpty {
                    GridRow {
                        Text("Camera").accessibilityHidden(true)
                        Picker("Camera", selection: $check.camera) {
                            ForEach(check.cameras, id: \.uniqueID) { Text($0.localizedName).tag(String?.some($0.uniqueID)) }
                        }
                        .labelsHidden()
                    }
                }
                GridRow {
                    Text("Microphone").accessibilityHidden(true)
                    Picker("Microphone", selection: Binding(
                        get: { audio.defaultInput }, set: { if let id = $0 { audio.select(input: id) } })) {
                        ForEach(audio.inputs) { Text($0.name).tag(AudioObjectID?.some($0.id)) }
                    }
                    .labelsHidden()
                }
                GridRow {
                    Text("Level")
                    if check.microphoneAccess == .denied {
                        settings("Privacy_Microphone")
                    } else {
                        ProgressView(value: check.level).tint(check.level > 0.95 ? .red : .green)
                            .accessibilityLabel("Microphone level")
                    }
                }
            }
            if audio.isMicrophoneMuted {
                Label("The microphone is muted. Press \(HotKeys.modifiers)M to turn it on.", systemImage: "mic.slash.fill")
                    .foregroundStyle(.red)
            }
            Text("Only you see this. Closing the window turns the camera and microphone off.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .task { await check.start(microphone: selected) }
        .onChange(of: audio.defaultInput) { check.microphone = selected }
    }

    private var selected: String? { audio.inputs.first { $0.id == audio.defaultInput }?.uid }

    private var cameraMessage: String {
        switch check.cameraAccess {
        case .authorized: "No camera connected"
        case .notDetermined: "Waiting for your permission…"
        default: "Camera access is off"
        }
    }

    private func settings(_ pane: String) -> some View {
        Button("Open System Settings") {
            openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)!)
        }
        .controlSize(.small)
    }
}

private struct LayerView: NSViewRepresentable {
    let layer: CALayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
