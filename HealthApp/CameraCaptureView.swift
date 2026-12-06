import SwiftUI
import UIKit

/// Wraps UIImagePickerController's camera source — SwiftUI has no native live-capture view
/// (PhotosPicker only covers the photo library).
struct CameraCaptureView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onCapture: (Data) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, dismiss: dismiss)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (Data) -> Void
        let dismiss: DismissAction

        init(onCapture: @escaping (Data) -> Void, dismiss: DismissAction) {
            self.onCapture = onCapture
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                onCapture(data)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}

/// Re-encodes a photo as JPEG, lowering quality until its base64 form stays
/// within Anthropic's 5 MB image limit.
func compressedJPEG(from data: Data) -> Data {
    guard let image = UIImage(data: data) else { return data }
    let maxBytes = 3_500_000
    var quality: CGFloat = 0.85
    while quality > 0.1 {
        if let jpeg = image.jpegData(compressionQuality: quality), jpeg.count <= maxBytes {
            return jpeg
        }
        quality -= 0.15
    }
    return image.jpegData(compressionQuality: 0.1) ?? data
}
