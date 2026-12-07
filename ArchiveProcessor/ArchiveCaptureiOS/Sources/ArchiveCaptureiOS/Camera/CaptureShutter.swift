import Combine
import Foundation

/// Owns the shutter's busy state from a tap until its camera callback.
@MainActor
final class CaptureShutter: ObservableObject {
    @Published private(set) var isCapturing = false

    func capture(
        using takePhoto: (@escaping (Data?) -> Void) -> Void,
        onMiss: @escaping (String) -> Void,
        onPhoto: @escaping (Data) -> Void
    ) {
        guard !isCapturing else { return }
        isCapturing = true
        takePhoto { data in
            self.isCapturing = false
            guard let data, !data.isEmpty else {
                onMiss("The camera didn't take a photo. Retake it before moving the document.")
                return
            }
            onPhoto(data)
        }
    }
}
