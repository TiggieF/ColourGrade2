import Foundation

enum BoundedXML {
    static let byteLimit = 64 * 1024 * 1024
    static let depthLimit = 64
    static let elementLimit = 100_000

    static func parse(_ data: Data) throws -> (root: XMLElement, count: Int) {
        guard data.count <= byteLimit else {
            throw diagnostic(.limitExceeded, "FCPXML exceeds the 64 MiB input limit.")
        }
        guard String(data: data, encoding: .utf8) != nil, !data.contains(0) else {
            throw diagnostic(.unsafeXML, "FCPXML must be UTF-8 XML 1.0.")
        }
        try screenDeclarations(in: data)

        let parser = XMLParser(data: data)
        let collector = XMLTreeCollector()
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = collector

        let parsed = parser.parse()
        if let failure = collector.failure { throw failure }
        guard parsed, let root = collector.root else {
            throw diagnostic(.schema, "Malformed XML.", line: parser.lineNumber)
        }
        return (root, collector.count)
    }

    // A Final Cut export can contain a bare DOCTYPE. Check it before the XML
    // parser sees the document so declarations cannot add an active subset.
    private static func screenDeclarations(in data: Data) throws {
        try data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            func matches(_ token: StaticString, at index: Int) -> Bool {
                token.withUTF8Buffer { pattern in
                    index + pattern.count <= bytes.count
                        && bytes[index..<(index + pattern.count)].elementsEqual(pattern)
                }
            }

            func closingIndex(_ token: StaticString, after index: Int) -> Int? {
                var cursor = index
                while cursor < bytes.count {
                    if matches(token, at: cursor) { return cursor }
                    cursor += 1
                }
                return nil
            }

            let beginning = matches("\u{FEFF}", at: 0) ? 3 : 0
            var cursor = beginning
            var sawDoctype = false
            var sawRoot = false
            while cursor < bytes.count {
                guard bytes[cursor] == 60 else { // <
                    cursor += 1
                    continue
                }
                if matches("<!--", at: cursor) {
                    guard let end = closingIndex("-->", after: cursor + 4) else {
                        throw diagnostic(.schema, "Unterminated XML comment.")
                    }
                    cursor = end + 3
                } else if matches("<?", at: cursor) {
                    guard cursor == beginning, let end = closingIndex("?>", after: cursor + 2) else {
                        throw diagnostic(.unsafeXML, "Only the leading XML declaration is permitted.")
                    }
                    let declaration = String(decoding: bytes[cursor..<end], as: UTF8.self)
                    let pattern = #"\A<\?xml[ \t\r\n]+version[ \t\r\n]*=[ \t\r\n]*(["'])1\.0\1(?:[ \t\r\n]+encoding[ \t\r\n]*=[ \t\r\n]*(["'])(?i:UTF-8)\2)?(?:[ \t\r\n]+standalone[ \t\r\n]*=[ \t\r\n]*(["'])(?:yes|no)\3)?[ \t\r\n]*\z"#
                    guard declaration.range(of: pattern, options: .regularExpression) != nil else {
                        throw diagnostic(.unsafeXML, "Only an XML 1.0 declaration with UTF-8 encoding is supported.")
                    }
                    cursor = end + 2
                } else if matches("<!", at: cursor) {
                    guard !sawDoctype, !sawRoot, matches("<!DOCTYPE", at: cursor) else {
                        throw diagnostic(.unsafeXML, "Only a bare FCPXML DOCTYPE is permitted.")
                    }
                    cursor += 9
                    let start = cursor
                    while cursor < bytes.count && xmlWhitespace(bytes[cursor]) { cursor += 1 }
                    guard cursor > start, matches("fcpxml", at: cursor) else {
                        throw diagnostic(.unsafeXML, "Only a bare FCPXML DOCTYPE is permitted.")
                    }
                    cursor += 6
                    while cursor < bytes.count && xmlWhitespace(bytes[cursor]) { cursor += 1 }
                    guard matches(">", at: cursor) else {
                        throw diagnostic(.unsafeXML, "DOCTYPE external and internal subsets are prohibited.")
                    }
                    sawDoctype = true
                    cursor += 1
                } else {
                    sawRoot = true
                    cursor += 1
                }
            }
        }
    }
}

private func xmlWhitespace(_ byte: UInt8) -> Bool {
    byte == 9 || byte == 10 || byte == 13 || byte == 32
}

func diagnostic(_ kind: FCPXMLDiagnostic.Kind, _ detail: String,
                at element: XMLElement? = nil, line: Int? = nil,
                action: String? = nil) -> FCPXMLDiagnostic {
    FCPXMLDiagnostic(kind: kind, elementPath: element?.path, line: element?.line ?? line,
                    detail: detail, action: action)
}

func displayXMLLabel(_ value: String) -> String {
    let prefix = value.unicodeScalars.prefix(121)
    let label = String(String.UnicodeScalarView(prefix.prefix(120)))
    return prefix.count > 120 ? label + "…" : label
}

final class XMLElement {
    let name: String
    let attributes: [String: String]
    let line: Int
    let siblingIndex: Int
    weak var parent: XMLElement?
    var children: [XMLElement] = []
    var hasText = false

    init(name: String, attributes: [String: String], line: Int, parent: XMLElement?) {
        self.name = name
        self.attributes = attributes
        self.line = line
        self.parent = parent
        self.siblingIndex = (parent?.children.count ?? 0) + 1
    }

    var path: String {
        if let parent { return "\(parent.path)/\(displayXMLLabel(name))[\(siblingIndex)]" }
        return "/\(displayXMLLabel(name))"
    }

    var ownerDescription: String {
        if let name = attributes["name"], !name.isEmpty { return " in “\(displayXMLLabel(name))”" }
        if let ref = attributes["ref"] ?? attributes["id"] { return " in resource “\(displayXMLLabel(ref))”" }
        return parent?.ownerDescription ?? ""
    }
}

private final class XMLTreeCollector: NSObject, XMLParserDelegate {
    private var parents: [XMLElement] = []
    var root: XMLElement?
    var count = 0
    var failure: FCPXMLDiagnostic?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard failure == nil else { return }
        guard parents.count < BoundedXML.depthLimit, count < BoundedXML.elementLimit else {
            let limit = parents.count >= BoundedXML.depthLimit ? "64 levels" : "100,000 elements"
            fail(.limitExceeded, "FCPXML exceeds the limit of \(limit) at <\(displayXMLLabel(name))>.", parser: parser)
            return
        }
        guard !name.contains(":"), !attributes.keys.contains(where: { $0 == "xmlns" || $0.contains(":") }) else {
            fail(.unsafeXML, "Namespaces and XInclude are prohibited at <\(displayXMLLabel(name))>.", parser: parser)
            return
        }
        let element = XMLElement(name: name, attributes: attributes, line: parser.lineNumber, parent: parents.last)
        if let parent = parents.last {
            parent.children.append(element)
        } else if root == nil {
            root = element
        } else {
            fail(.schema, "FCPXML must have one root element.", parser: parser)
            return
        }
        count += 1
        parents.append(element)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        _ = parents.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !string.utf8.allSatisfy(xmlWhitespace) { parents.last?.hasText = true }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
        if failure == nil {
            failure = diagnostic(.schema, "Malformed XML.", at: parents.last, line: parser.lineNumber)
        }
    }

    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
        fail(.unsafeXML, "External XML entities are prohibited.", parser: parser)
        return nil
    }

    private func fail(_ kind: FCPXMLDiagnostic.Kind, _ detail: String, parser: XMLParser) {
        failure = diagnostic(kind, detail, at: parents.last, line: parser.lineNumber)
        parser.abortParsing()
    }
}
