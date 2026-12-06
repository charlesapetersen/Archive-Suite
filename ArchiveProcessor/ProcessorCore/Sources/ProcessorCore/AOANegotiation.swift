import Foundation

public enum AOANegotiation {
    public enum Failure: Error { case unsupported, incomplete }

    /// The adapter reports the actual transferred count, including short controls.
    public static func switchMode(control: (UInt8, UInt8, UInt16, inout [UInt8]) throws -> Int) throws {
        var version: [UInt8] = [0, 0]
        guard try control(0xc0, 51, 0, &version) == 2 else { throw Failure.incomplete }
        guard version == [1, 0] || version == [2, 0] else { throw Failure.unsupported }
        let strings: [(UInt16, String)] = [
            (0, "Archive Suite"), (1, "Archive Capture"), (2, "Archive Processor Live Capture"),
            (3, "1"), (5, "archive-capture"),
        ]
        for (index, value) in strings {
            var bytes = Array(value.utf8) + [0]
            guard try control(0x40, 52, index, &bytes) == bytes.count else { throw Failure.incomplete }
        }
        var empty: [UInt8] = []
        guard try control(0x40, 53, 0, &empty) == 0 else { throw Failure.incomplete }
    }
}
