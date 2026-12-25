import Foundation

/// Checks around the web tools. The model picks the addresses, and a web page can
/// influence the model, so neither is trusted.
enum SafetyGuard {
    static func checkQuery(_ query: String) -> String? {
        let text = query.lowercased()
        let blocked = [
            "child porn", "how to make bomb", "how to build bomb", "meth recipe",
            "suicide method", "self harm",
        ]
        if blocked.contains(where: text.contains) {
            return "Blocked: query contains disallowed content."
        }
        if text.count > 300 { return "Blocked: query too long." }
        return nil
    }

    static func checkURL(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            return "Blocked: only http/https allowed."
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return "Invalid URL." }
        if url.absoluteString.count > 2000 { return "Blocked: URL too long." }
        if url.user != nil || url.password != nil { return "Blocked: URL contains a sign-in." }
        let blocked = ["pornhub.com", "xvideos.com", "xnxx.com", "4chan.org", "8kun.top"]
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        if blocked.contains(where: { name == $0 || name.hasSuffix("." + $0) }) {
            return "Blocked: domain is on blocklist."
        }
        return nil
    }

    /// Looks a host up and refuses it if any of its addresses is not on the public
    /// internet. This also catches names that point at the local network and other
    /// spellings of an address, such as `http://2130706433`.
    static func checkHost(_ host: String) async -> String? {
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let addresses = resolve(name)
                if addresses.isEmpty {
                    continuation.resume(returning: "Could not find \(name).")
                } else if addresses.allSatisfy(isPublicAddress) {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(
                        returning: "Blocked: private/local network URLs are not allowed."
                    )
                }
            }
        }
    }

    /// The raw IPv4 (4 bytes) and IPv6 (16 bytes) addresses of a host.
    static func resolve(_ host: String) -> [[UInt8]] {
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, nil, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var addresses: [[UInt8]] = []
        var next = list
        while let entry = next {
            next = entry.pointee.ai_next
            guard let address = entry.pointee.ai_addr else { continue }
            if entry.pointee.ai_family == AF_INET {
                address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    addresses.append(withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) })
                }
            } else if entry.pointee.ai_family == AF_INET6 {
                address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    addresses.append(withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) })
                }
            }
        }
        return addresses
    }

    static func isPublicAddress(_ a: [UInt8]) -> Bool {
        if a.count == 4 {
            switch (a[0], a[1]) {
            case (0, _), (10, _), (127, _), (224..., _): return false
            case (100, 64..<128): return false // Carrier-grade NAT, also used by VPNs
            case (169, 254): return false // Link-local, cloud metadata
            case (172, 16..<32), (192, 168), (198, 18..<20): return false
            case (192, 0): return a[2] != 0 && a[2] != 2
            default: return true
            }
        }
        guard a.count == 16 else { return false }
        if a[0..<10].allSatisfy({ $0 == 0 }), a[10] == 0xFF, a[11] == 0xFF {
            return isPublicAddress(Array(a[12...])) // IPv4 inside IPv6
        }
        if a[0..<12].elementsEqual([0, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0]) {
            return isPublicAddress(Array(a[12...])) // NAT64
        }
        if a[0] == 0x20, a[1] == 0x02 { return isPublicAddress(Array(a[2..<6])) } // 6to4
        if a[0] == 0x20, a[1] == 0x01, a[2] == 0, a[3] == 0 { return false } // Teredo
        return a[0] & 0xE0 == 0x20 // Only 2000::/3 is given out for public use
    }

    /// Whether text is not overwhelmingly adult or illegal content.
    static func isAllowed(_ text: String) -> Bool {
        let text = text.lowercased()
        return ["porn", "xxx", "escort", "child sex"].filter(text.contains).count < 2
    }

    /// The last part of a file name the model suggests, so it cannot name a folder.
    static func filename(_ name: String) -> String {
        let last = name.split(whereSeparator: { "/\\:".contains($0) }).last.map(String.init) ?? ""
        let clean = last.filter { !$0.isNewline }
            .trimmingCharacters(in: .whitespaces)
            .drop { $0 == "." }
        return clean.isEmpty ? "output.md" : String(clean.prefix(120))
    }
}
