import Foundation

/// Ties one camera result to the shutter request that owns it.
struct CaptureShutter {
    struct Request: Equatable {
        private let id = UUID()
        let type: GroupType
    }

    enum Result: Equatable {
        case stale
        case missed(String)
        case photo(Data)
    }

    private var pending: Request?
    var isCapturing: Bool { pending != nil }
    var isCapturingDocument: Bool { pending?.type == .document }

    mutating func begin(type: GroupType) -> Request? {
        guard pending == nil else { return nil }
        let request = Request(type: type)
        pending = request
        return request
    }

    mutating func complete(_ request: Request, data: Data?) -> Result {
        guard pending == request else { return .stale }
        pending = nil
        guard let data, !data.isEmpty else {
            return .missed("The camera didn't take a photo. Retake it before moving the document.")
        }
        return .photo(data)
    }

    mutating func clear() { pending = nil }
}
