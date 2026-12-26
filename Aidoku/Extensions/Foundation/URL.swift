//
//  URL.swift
//  Aidoku
//
//  Created by Skitty on 6/17/22.
//

import Foundation

extension URL {
    var queryParameters: [String: String]? {
        get {
            guard
                let components = URLComponents(url: self, resolvingAgainstBaseURL: true),
                let queryItems = components.queryItems
            else { return nil }
            return queryItems.reduce(into: [String: String]()) { result, item in
                result[item.name] = item.value
            }
        }
        set {
            var components = URLComponents(url: self, resolvingAgainstBaseURL: true)
            components?.queryItems = newValue?.map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
            if let url = components?.url {
                self = url
            }
        }
    }
}

extension URL {
    func toAidokuFileUrl() -> URL? {
        guard scheme == "aidoku-image" else { return nil }
        let root = OfflinePaths.currentRoot
        // Covers and three-part Local paths resolve against the currently selected root so
        // custom security-scoped folders work the same way as the default Documents/Local.
        if let cover = OfflinePaths.cover(self, root: root) { return cover }
        let path = host.map { $0 + self.path } ?? self.path
        if let local = OfflinePaths.resolve(path, root: root) { return local }
        let documentsDirectory = FileManager.default.documentDirectory
        return documentsDirectory.appendingPathComponent(path)
    }

    func toAidokuImageUrl() -> URL? {
        guard isFileURL else { return nil }
        // remove documents directory from the path
        let documentsDirectory = FileManager.default.documentDirectory
        let root = documentsDirectory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let file = resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard file.starts(with: root), file.count > root.count else { return nil }
        let relativePath = "/" + file.dropFirst(root.count).joined(separator: "/")
        var components = URLComponents()
        components.scheme = "aidoku-image"
        components.host = ""
        components.path = relativePath
        return components.url
    }
}

extension URL {
    var domain: String? {
        let host = if #available(iOS 16.0, macOS 13.0, *) {
            host(percentEncoded: false)
        } else {
            host
        }
        if let host, host.hasPrefix("www.") {
            return String(host.dropFirst(4))
        } else {
            return host
        }
    }

    var percentEncodedPath: String {
        if #available(iOS 16.0, macOS 13.0, *) {
            path(percentEncoded: true)
        } else {
            path
        }
    }
}
