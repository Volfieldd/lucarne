import Foundation

/// Paquet Socket.IO v2 (protocole 4 du parser), transporté dans un message Engine.IO v3 (préfixe « 4 »).
/// Forme texte : `<type>[/namespace,][ackId][json]`, par exemple `42/ns,7["subscribe","homey:device:x"]`.
public struct SocketIOPacket: Equatable, Sendable {
    public enum Kind: Int, Sendable {
        case connect = 0, disconnect, event, ack, error
    }

    public var kind: Kind
    public var namespace: String
    public var ackId: Int?
    public var payload: JSONValue?

    public init(kind: Kind, namespace: String = "/", ackId: Int? = nil, payload: JSONValue? = nil) {
        self.kind = kind
        self.namespace = namespace
        self.ackId = ackId
        self.payload = payload
    }

    /// Décode le texte d'un paquet (sans le « 4 » d'Engine.IO). Renvoie nil si le texte est mal formé.
    public static func decode(_ text: String) -> SocketIOPacket? {
        var rest = Substring(text)
        guard let first = rest.first, let digit = first.wholeNumberValue, let kind = Kind(rawValue: digit) else { return nil }
        rest = rest.dropFirst()

        var namespace = "/"
        if rest.first == "/" {
            if let comma = rest.firstIndex(of: ",") {
                namespace = String(rest[..<comma])
                rest = rest[rest.index(after: comma)...]
            } else {
                namespace = String(rest)
                rest = ""
            }
        }

        let digits = rest.prefix(while: \.isNumber)
        let ackId = digits.isEmpty ? nil : Int(digits)
        rest = rest.dropFirst(digits.count)

        var payload: JSONValue?
        if !rest.isEmpty {
            guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(rest.utf8)) else { return nil }
            payload = value
        }
        return SocketIOPacket(kind: kind, namespace: namespace, ackId: ackId, payload: payload)
    }

    public func encoded() -> String {
        var text = String(kind.rawValue)
        let body = (ackId.map(String.init) ?? "") + (payload.flatMap(Self.json) ?? "")
        if namespace != "/" {
            text += namespace
            if !body.isEmpty { text += "," }
        }
        return text + body
    }

    private static func json(_ value: JSONValue) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }
}
