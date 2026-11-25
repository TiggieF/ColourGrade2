import Darwin
import Foundation

struct FCPXMLLocalInput {
    struct MediaRoot {
        let selectedPath: [String]
        let canonicalURL: URL

        init(_ url: URL) throws {
            guard url.isFileURL, url.host == nil || url.host == "" || url.host?.lowercased() == "localhost" else {
                throw diagnostic(.input, "An authorized media root must be a local directory.")
            }
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL
            guard (try? canonical.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                throw diagnostic(.input, "An authorized media root must be an accessible local directory.")
            }
            selectedPath = url.standardizedFileURL.pathComponents
            canonicalURL = canonical
        }

        func relativeComponents(for absoluteComponents: [String]) -> ArraySlice<String>? {
            for root in [selectedPath, canonicalURL.pathComponents] where absoluteComponents.starts(with: root) {
                return absoluteComponents.dropFirst(root.count)
            }
            return nil
        }

        // Check each component below the selected root before walking through it.
        // A missing leaf still needs a relink rather than following a parent
        // symlink through an unauthorized location.
        func confirmedMedia(_ relativePath: ArraySlice<String>, from element: XMLElement) throws -> URL? {
            var pending = relativePath
            var directory = canonicalURL
            var depth = 0
            var links = 0
            while let component = pending.popFirst() {
                if component == "." { continue }
                if component == ".." {
                    guard depth > 0 else { throw Self.escapingMedia(at: element) }
                    directory.deleteLastPathComponent()
                    depth -= 1
                    continue
                }
                let candidate = directory.appendingPathComponent(component)
                var status = stat()
                guard lstat(candidate.path, &status) == 0 else { return nil }
                let type = status.st_mode & mode_t(S_IFMT)
                if type == mode_t(S_IFLNK) {
                    links += 1
                    guard links <= 40 else { throw Self.escapingMedia(at: element) }
                    guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: candidate.path)
                    else { return nil }
                    let components = target.split(separator: "/").map(String.init)
                    if target.hasPrefix("/") {
                        guard let inside = relativeComponents(for: ["/"] + components) else {
                            throw Self.escapingMedia(at: element)
                        }
                        directory = canonicalURL
                        depth = 0
                        pending = (Array(inside) + Array(pending))[...]
                    } else {
                        pending = (components + Array(pending))[...]
                    }
                } else if pending.isEmpty {
                    return type == mode_t(S_IFREG) ? candidate : nil
                } else {
                    guard type == mode_t(S_IFDIR) else { return nil }
                    directory = candidate
                    depth += 1
                }
            }
            return nil
        }

        static func escapingMedia(at element: XMLElement) -> FCPXMLDiagnostic {
            diagnostic(.mediaLocation, "Original media escapes its authorized location or has a symbolic-link cycle\(element.ownerDescription).",
                       at: element, action: "Relink to an original media file within an explicitly authorized location.")
        }
    }

    let roots: [MediaRoot]
    let bundle: MediaRoot?

    init(authorizedRoots: [URL], bundle: MediaRoot? = nil) throws {
        roots = try authorizedRoots.map(MediaRoot.init)
        self.bundle = bundle
    }

    static func document(at url: URL) throws -> (data: Data, bundle: MediaRoot?) {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host?.lowercased() == "localhost" else {
            throw diagnostic(.input, "Select a local .fcpxml document or .fcpxmld bundle.")
        }
        let xml: URL
        let bundle: MediaRoot?
        switch url.pathExtension.lowercased() {
        case "fcpxml":
            xml = url.resolvingSymlinksInPath()
            bundle = nil
        case "fcpxmld":
            let selected = try MediaRoot(url)
            xml = selected.canonicalURL.appendingPathComponent("Info.fcpxml")
            bundle = selected
        default:
            throw diagnostic(.input, "Select a local .fcpxml document or .fcpxmld bundle.")
        }

        let descriptor = open(xml.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            throw diagnostic(.input, "The selected FCPXML document or bundle Info.fcpxml is missing or inaccessible.")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw diagnostic(.input, "The selected FCPXML input must be a regular file.")
        }
        guard status.st_size <= BoundedXML.byteLimit else {
            throw diagnostic(.limitExceeded, "FCPXML exceeds the 64 MiB input limit.")
        }
        var data = Data()
        while data.count <= BoundedXML.byteLimit {
            let remaining = BoundedXML.byteLimit - data.count + 1
            let chunk: Data
            do {
                guard let next = try handle.read(upToCount: min(64 * 1024, remaining)), !next.isEmpty else {
                    return (data, bundle)
                }
                chunk = next
            } catch {
                throw diagnostic(.input, "Could not read the selected FCPXML document.")
            }
            data.append(chunk)
        }
        throw diagnostic(.limitExceeded, "FCPXML exceeds the 64 MiB input limit.")
    }

    func media(_ raw: String, from element: XMLElement) throws -> FCPXMLMediaReference {
        guard let parts = URLComponents(string: raw), raw.removingPercentEncoding != nil,
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil,
              parts.host == nil || parts.host == "" || parts.host?.lowercased() == "localhost",
              parts.scheme == nil || parts.scheme?.lowercased() == "file",
              let path = parts.percentEncodedPath.removingPercentEncoding, !path.isEmpty,
              !path.contains("\\"), !path.contains("\0"), !path.split(separator: "/").contains(".."),
              (parts.scheme == nil ? !path.hasPrefix("/") && parts.host == nil : path.hasPrefix("/")) else {
            throw diagnostic(.mediaLocation, "Unsupported or escaping original-media location\(element.ownerDescription).",
                             at: element, action: "Relink to an explicitly authorized local file and re-export the XML.")
        }
        let components = path.split(separator: "/").map(String.init)
        if parts.scheme == nil {
            if let bundle, let url = try bundle.confirmedMedia(components[...], from: element) {
                return .authorizedLocal(original: raw, url: url)
            }
        } else {
            let locations = roots + (bundle.map { [$0] } ?? [])
            for root in locations {
                guard let relative = root.relativeComponents(for: ["/"] + components) else { continue }
                if let url = try root.confirmedMedia(relative, from: element) {
                    return .authorizedLocal(original: raw, url: url)
                }
            }
        }
        return .requiresRelink(original: raw)
    }
}
