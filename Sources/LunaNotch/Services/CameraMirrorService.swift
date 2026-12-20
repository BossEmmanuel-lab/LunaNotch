import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// Opt-in live Camera Mirror for the notch.
/// Zero recording, zero frame capture, and immediately tears down `AVCaptureSession`
/// the instant the Mirror tab is hidden or the notch collapses (0% idle battery usage).
final class CameraMirrorService: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var permissionDenied: Bool = false

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lunanotch.camera", qos: .userInitiated)
    private var isConfigured = false

    func startPreview() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionDenied = false
            startSessionAsync()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.permissionDenied = !granted
                    if granted { self?.startSessionAsync() }
                }
            }
        default:
            permissionDenied = true
        }
    }

    func stopPreview() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    private func startSessionAsync() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .medium // Low resolution = minimal thermal & battery draw
                if let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.isConfigured = true
                }
                self.session.commitConfiguration()
            }
            guard self.isConfigured, !self.session.isRunning else { return }
            self.session.startRunning()
            DispatchQueue.main.async { self.isRunning = true }
        }
    }
}

struct CameraPreviewRepresentable: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        if let conn = previewLayer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }
        view.layer = previewLayer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.layer?.frame = nsView.bounds
    }
}
