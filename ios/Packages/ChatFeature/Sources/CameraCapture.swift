import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
#endif

/// Spec R2 §4: Ask opens with the camera, the photo library and the text
/// field all visible. This is the camera half: the system camera
/// (`UIImagePickerController`, no new dependency), returning a JPEG to the
/// same `attachImage` pipeline a library pick uses, so photo limits, upload
/// and the server's 24-hour retention are unchanged. Nothing is saved to the
/// photo library.
enum CameraAvailability: Equatable {
    /// This device has no camera (the simulator, some iPads): the button
    /// isn't drawn.
    case unavailable
    /// The student turned camera access off: the button explains and
    /// points to Settings and the library.
    case denied
    /// Ready, or the system will ask on first use.
    case available

    /// The camera permission, as the system reports it.
    enum Permission: Equatable {
        case notDetermined, authorized, denied, restricted
    }

    /// Pure, for tests: what the composer shows for a device and a
    /// permission state.
    static func resolve(hasCamera: Bool, permission: Permission) -> CameraAvailability {
        guard hasCamera else { return .unavailable }
        switch permission {
        case .denied, .restricted: return .denied
        case .notDetermined, .authorized: return .available
        }
    }

    static let deniedTitle = "Camera access is off"
    static let deniedMessage =
        "To snap a problem, turn on Camera for Mercurius in Settings. You can also pick a photo from your library."
}

#if os(iOS)
extension CameraAvailability {
    @MainActor static var current: CameraAvailability {
        let permission: Permission
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permission = .authorized
        case .denied: permission = .denied
        case .restricted: permission = .restricted
        default: permission = .notDetermined
        }
        return resolve(hasCamera: UIImagePickerController.isSourceTypeAvailable(.camera), permission: permission)
    }
}


/// The system camera as a SwiftUI sheet. Hands back JPEG data, or nil when
/// the student cancels.
struct CameraCapture: UIViewControllerRepresentable {
    let onFinish: (Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (Data?) -> Void

        init(onFinish: @escaping (Data?) -> Void) {
            self.onFinish = onFinish
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = info[.originalImage] as? UIImage
            // Full quality here: `attachImage` downsamples and re-encodes
            // once, off the main actor, exactly as for a library pick.
            onFinish(image?.jpegData(compressionQuality: 0.9))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }
    }
}
#endif
