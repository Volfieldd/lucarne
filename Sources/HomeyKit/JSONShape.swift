import Foundation

/// Structure d'une valeur JSON, sans les textes : pour le journal de diagnostic.
/// Les chaînes courtes qui ressemblent à des identifiants ou des codes sont gardées (« homey:device:… », « °C »),
/// les autres sont remplacées par leur longueur.
public enum JSONShape {
    public static func describe(_ value: JSONValue, depth: Int = 0, maxDepth: Int = 5) -> String {
        switch value {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .string(let text): return describe(string: text)
        case .array(let items):
            guard let first = items.first else { return "[]" }
            if depth >= maxDepth { return "[\(items.count)×…]" }
            return "[\(items.count)× \(describe(first, depth: depth + 1, maxDepth: maxDepth))]"
        case .object(let object):
            if depth >= maxDepth { return "{\(object.count) clés}" }
            // Objets indexés par identifiant (devices, moods…) : un seul exemple.
            if object.count > 3, object.keys.allSatisfy({ $0.count >= 20 }), let sample = object.values.first {
                return "{\(object.count)× id: \(describe(sample, depth: depth + 1, maxDepth: maxDepth))}"
            }
            let fields = object.keys.sorted().map { key in "\(key): \(describe(object[key]!, depth: depth + 1, maxDepth: maxDepth))" }
            return "{" + fields.joined(separator: ", ") + "}"
        }
    }

    static func describe(string text: String) -> String {
        let looksLikeCode = text.count <= 48 && !text.contains(" ") || text.count <= 6
        return looksLikeCode ? "\"\(text)\"" : "texte(\(text.count))"
    }
}
