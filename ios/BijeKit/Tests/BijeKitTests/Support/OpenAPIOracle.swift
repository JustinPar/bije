import Foundation

/// A request checked against the server's description, `contract/openapi.json` (generated from the server's code):
/// the route and its method exist, the query holds only declared parameters, of their type, a body goes only where
/// the route reads one, in a type it accepts, and fits its schema. Objects are read as closed: a field the server
/// does not know would be dropped without a word (serde ignores it), so it is a mistake here. Same rules as Android's
/// `OpenApiOracle`.
struct OpenAPIOracle {
    /// A JSON value, decoded the same way on every platform (`JSONSerialization` mixes up booleans and numbers).
    indirect enum JSON: Decodable, Equatable, CustomStringConvertible {
        case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() { self = .null }
            else if let value = try? container.decode(Bool.self) { self = .bool(value) }
            else if let value = try? container.decode(Double.self) { self = .number(value) }
            else if let value = try? container.decode(String.self) { self = .string(value) }
            else if let value = try? container.decode([JSON].self) { self = .array(value) }
            else { self = .object(try container.decode([String: JSON].self)) }
        }

        subscript(key: String) -> JSON? {
            if case .object(let fields) = self { return fields[key] }
            return nil
        }

        var string: String? { if case .string(let value) = self { return value }; return nil }
        var array: [JSON]? { if case .array(let value) = self { return value }; return nil }
        var object: [String: JSON]? { if case .object(let value) = self { return value }; return nil }

        var description: String {
            switch self {
            case .null: "null"
            case .bool(let value): "\(value)"
            case .number(let value): "\(value)"
            case .string(let value): "\"\(value)\""
            case .array(let values): "[\(values.map(\.description).joined(separator: ","))]"
            case .object(let fields): "{\(fields.keys.sorted().map { "\"\($0)\":\(fields[$0]!)" }.joined(separator: ","))}"
            }
        }
    }

    private static let methods: Set<String> = ["get", "put", "post", "delete", "patch"]

    private let spec: JSON
    private let paths: [String: JSON]
    private let schemas: [String: JSON]

    init(data: Data) throws {
        spec = try JSONDecoder().decode(JSON.self, from: data)
        paths = spec["paths"]?.object ?? [:]
        schemas = spec["components"]?["schemas"]?.object ?? [:]
    }

    /// `<repo>/contract/openapi.json`, next to the fixtures.
    static func load() throws -> OpenAPIOracle {
        try OpenAPIOracle(data: Data(contentsOf: Fixture.directory.deletingLastPathComponent().appendingPathComponent("openapi.json")))
    }

    /// Every operation, as `METHOD /template`.
    var operations: Set<String> {
        Set(paths.flatMap { path, item in
            (item.object ?? [:]).keys.filter { Self.methods.contains($0) }.map { "\($0.uppercased()) \(path)" }
        })
    }

    struct Verdict {
        /// `METHOD /template` when the route exists.
        var operation: String?
        var problems: [String]
    }

    func check(method: String, percentEncodedPath: String, query: [(String, String?)], contentType: String?, body: Data,
               authorized: Bool) -> Verdict {
        let segments = Self.split(percentEncodedPath).map { $0.removingPercentEncoding ?? $0 }
        // Like axum: a literal segment wins over a parameter.
        let candidates = paths.keys.filter { Self.matches($0, segments) }
        guard let template = candidates.max(by: { Self.literals($0) < Self.literals($1) || (Self.literals($0) == Self.literals($1) && $0 > $1) }) else {
            return Verdict(operation: nil, problems: ["\(method) \(percentEncodedPath): no such route"])
        }
        guard let op = paths[template]?[method.lowercased()] else {
            return Verdict(operation: nil, problems: ["\(method) \(template): the route has no \(method)"])
        }
        let name = "\(method) \(template)"
        var problems: [String] = []
        let parameters = op["parameters"]?.array ?? []

        // Path parameters: their values fit their schema.
        for (part, value) in zip(Self.split(template), segments) where part.hasPrefix("{") {
            let key = String(part.dropFirst().dropLast())
            if let declared = parameters.first(where: { $0["in"]?.string == "path" && $0["name"]?.string == key }),
               let schema = declared["schema"] {
                validate(schema, text(value, schema: schema), at: "\(name) path \(part)", &problems)
            } else {
                problems.append("\(name): path parameter \(part) is not described")
            }
        }

        // Query: only declared names, the required ones present, each of its type.
        let declaredQuery = parameters.filter { $0["in"]?.string == "query" }
        for (key, value) in query {
            guard let declared = declaredQuery.first(where: { $0["name"]?.string == key }), let schema = declared["schema"] else {
                problems.append("\(name): query parameter `\(key)` is not one the server reads")
                continue
            }
            if let value { validate(schema, text(value, schema: schema), at: "\(name) query \(key)", &problems) }
        }
        for declared in declaredQuery where declared["required"] == .bool(true) {
            if let key = declared["name"]?.string, !query.contains(where: { $0.0 == key }) {
                problems.append("\(name): required query parameter `\(key)` missing")
            }
        }

        // Body.
        let requestBody = op["requestBody"]
        let media = contentType?.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if body.isEmpty {
            if requestBody?["required"] == .bool(true) { problems.append("\(name): the body is required") }
        } else if let requestBody {
            let content = requestBody["content"]?.object ?? [:]
            if let media, let schema = content[media]?["schema"] {
                if media == "application/json" {
                    if let value = try? JSONDecoder().decode(JSON.self, from: body) {
                        validate(schema, value, at: "\(name) body", &problems)
                    } else {
                        problems.append("\(name): the body is not JSON")
                    }
                } else if media == "multipart/form-data" {
                    let fields = resolve(schema)
                    let names = Self.partNames(body)
                    let known = Set((fields["properties"]?.object ?? [:]).keys)
                    for part in names where !known.contains(part) {
                        problems.append("\(name): form part `\(part)` is not one the server reads (\(known.sorted()))")
                    }
                    for case .string(let required) in fields["required"]?.array ?? [] where !names.contains(required) {
                        problems.append("\(name): form part `\(required)` missing")
                    }
                }
            } else {
                problems.append("\(name): body of type \(media ?? "none"), the route reads \(content.keys.sorted())")
            }
        } else {
            problems.append("\(name): sends a body (\(body.count) bytes) to a route that reads none")
        }

        // Authentication: a route that needs a token gets one.
        let security = (op["security"] ?? spec["security"])?.array
        let isPublic = security == nil || security!.isEmpty || security!.contains { $0.object?.isEmpty == true }
        if !isPublic && !authorized { problems.append("\(name): needs a token, sent without one") }
        return Verdict(operation: name, problems: problems)
    }

    private static func split(_ path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    private static func literals(_ template: String) -> Int { split(template).filter { !$0.hasPrefix("{") }.count }

    private static func matches(_ template: String, _ segments: [String]) -> Bool {
        let parts = split(template)
        return parts.count == segments.count && zip(parts, segments).allSatisfy { $0.hasPrefix("{") || $0 == $1 }
    }

    private static func partNames(_ body: Data) -> [String] {
        let text = String(decoding: body, as: UTF8.self)
        let marker = "Content-Disposition: form-data; name=\""
        return text.components(separatedBy: marker).dropFirst().compactMap { $0.components(separatedBy: "\"").first }
    }

    /// A path or query value read as its schema's type would read it (`1` is a number for an integer parameter).
    private func text(_ value: String, schema: JSON) -> JSON {
        let allowed = types(resolve(schema)) ?? []
        if allowed.contains(where: { $0 == "integer" || $0 == "number" }), let number = Double(value) { return .number(number) }
        if allowed.contains("boolean"), value == "true" || value == "false" { return .bool(value == "true") }
        return .string(value)
    }

    private func resolve(_ schema: JSON) -> JSON {
        guard let ref = schema["$ref"]?.string else { return schema }
        guard let target = schemas[String(ref.dropFirst("#/components/schemas/".count))] else { return .object([:]) }
        return resolve(target)
    }

    private func types(_ schema: JSON) -> [String]? {
        switch schema["type"] {
        case .string(let type): [type]
        case .array(let types): types.compactMap(\.string)
        default: nil
        }
    }

    /// What is wrong with `value` for `schema` (JSON Schema 2020-12, the keywords the server's description uses).
    func validate(_ schema: JSON, _ value: JSON, at: String, _ problems: inout [String]) {
        let s = resolve(schema)
        for key in ["oneOf", "anyOf"] {
            guard let branches = s[key]?.array else { continue }
            let fits = branches.contains { branch in
                var found: [String] = []
                validate(branch, value, at: at, &found)
                return found.isEmpty
            }
            if !fits { problems.append("\(at): \(value) fits none of its \(key)") }
            return
        }
        for part in s["allOf"]?.array ?? [] { validate(part, value, at: at, &problems) }
        if let allowed = types(s), !allowed.contains(where: { Self.kind($0, value) }) {
            problems.append("\(at): \(value) is not \(allowed.joined(separator: " or "))")
            return
        }
        if let values = s["enum"]?.array, !values.contains(value) { problems.append("\(at): \(value) is not one of \(values)") }
        if case .number(let n) = value {
            if case .number(let minimum) = s["minimum"], n < minimum { problems.append("\(at): \(n) is below \(minimum)") }
            if case .number(let maximum) = s["maximum"], n > maximum { problems.append("\(at): \(n) is above \(maximum)") }
        }
        switch value {
        case .object(let fields):
            let properties = s["properties"]?.object
            let additional = s["additionalProperties"]
            for (key, field) in fields {
                if let property = properties?[key] {
                    validate(property, field, at: "\(at).\(key)", &problems)
                } else if case .object = additional {
                    validate(additional!, field, at: "\(at).\(key)", &problems)
                } else if additional == .bool(true) {
                    continue
                } else if properties != nil || additional != nil {
                    problems.append("\(at).\(key): not a field the server reads")
                }
            }
            for case .string(let required) in s["required"]?.array ?? [] where fields[required] == nil {
                problems.append("\(at).\(required): required, missing")
            }
        case .array(let items):
            if let schema = s["items"] {
                for (i, item) in items.enumerated() { validate(schema, item, at: "\(at)[\(i)]", &problems) }
            }
        default:
            break
        }
    }

    private static func kind(_ type: String, _ value: JSON) -> Bool {
        switch (type, value) {
        case ("null", .null), ("object", .object), ("array", .array), ("string", .string), ("boolean", .bool), ("number", .number): true
        case ("integer", .number(let n)): n.rounded() == n
        default: !["null", "object", "array", "string", "boolean", "number", "integer"].contains(type)
        }
    }
}
