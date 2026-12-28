import Foundation

/// What the server said about a turn besides its reply (`safety_v1`): a
/// `safety` frame before the end of the stream, and `complete.safety`. No
/// notice means nothing special was found, or a server from before it.
public struct SafetyNotice: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        /// The student may be in danger: the reply names the hotlines.
        case crisis
        /// The student said they are under 13: the chat ends here.
        case under13 = "under_13"
        /// The model declined, or the reply was left out.
        case refused
    }

    public let kind: Kind
    /// Beside `crisis` only: the same message also said they are under 13.
    private let alsoUnder13: Bool

    public init(kind: Kind, under13: Bool = false) {
        self.kind = kind
        self.alsoUnder13 = kind == .crisis && under13
    }

    /// Help belongs on screen.
    public var needsSupport: Bool { kind == .crisis }
    /// The student said they are under 13.
    public var saysUnder13: Bool { kind == .under13 || alsoUnder13 }

    /// The frame, or nil when it can't be read or names a kind this build
    /// doesn't know. Never throws: a bad frame must not end the answer. The
    /// version isn't checked: a kind we know means the same in any of them.
    static func parse(_ data: Data) -> SafetyNotice? {
        struct Frame: Decodable {
            @LenientText var kind: String?
            @LenientFlag var under13: Bool
        }
        guard let frame = try? JSONDecoder().decode(Frame.self, from: data) else { return nil }
        return Kind(wire: frame.kind).map { SafetyNotice(kind: $0, under13: frame.under13) }
    }
}

extension SafetyNotice.Kind {
    init?(wire: String?) {
        guard let wire, let kind = Self(rawValue: wire) else { return nil }
        self = kind
    }
}

/// A string, or nil for anything else (missing, null, another type).
@propertyWrapper
struct LenientText: Decodable, Equatable {
    var wrappedValue: String?

    init(wrappedValue: String?) { self.wrappedValue = wrappedValue }

    init(from decoder: Decoder) throws {
        wrappedValue = try? decoder.singleValueContainer().decode(String.self)
    }
}

extension KeyedDecodingContainer {
    func decode(_ type: LenientText.Type, forKey key: Key) throws -> LenientText {
        (try? decodeIfPresent(type, forKey: key)) ?? LenientText(wrappedValue: nil)
    }
}
