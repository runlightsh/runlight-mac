import Foundation

/// The parts of an address Runlight reads, parsed the way browsers and Runlight do (the WHATWG URL standard)
/// rather than as Foundation's URL does, which differs on exactly the odd cases: spaces around it, `https:host`
/// with no slashes, a user and password, an IPv6 host, an international name, and `+` or a broken escape in a query.
struct WebURL: Equatable, Sendable {
    var scheme: String
    var host: String
    var path: String
    var query: String
    var fragment: String

    private static let special: Set<String> = ["http", "https", "ftp", "ws", "wss", "file"]

    static func parse(_ input: String) -> WebURL? {
        // Leading and trailing C0 controls and spaces go, and so do tabs and newlines anywhere.
        var scalars = Array(input.unicodeScalars)
        while let first = scalars.first, first.value <= 0x20 { scalars.removeFirst() }
        while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
        scalars.removeAll { $0 == "\t" || $0 == "\n" || $0 == "\r" }
        let text = String(String.UnicodeScalarView(scalars))
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let scheme = text[..<colon]
        guard let head = scheme.unicodeScalars.first, head.isASCII, CharacterSet.letters.contains(head),
              scheme.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "+-.".unicodeScalars.contains($0)) })
        else { return nil }
        var url = WebURL(scheme: scheme.lowercased(), host: "", path: "", query: "", fragment: "")
        var rest = Substring(text[text.index(after: colon)...])
        let isSpecial = special.contains(url.scheme)
        var authority: Substring?
        if isSpecial {
            while let c = rest.first, c == "/" || c == "\\" { rest.removeFirst() }
            let end = rest.firstIndex { "/\\?#".contains($0) } ?? rest.endIndex
            authority = rest[..<end]
            rest = rest[end...]
            if authority!.isEmpty && url.scheme != "file" { return nil }
        } else if rest.hasPrefix("//") {
            rest = rest.dropFirst(2)
            let end = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
            authority = rest[..<end]
            rest = rest[end...]
        }
        if var authority {
            if let at = authority.lastIndex(of: "@") { authority = authority[authority.index(after: at)...] }
            var host: Substring
            if authority.hasPrefix("[") {
                guard let close = authority.firstIndex(of: "]") else { return nil }
                host = authority[...close]
            } else if let portColon = authority.lastIndex(of: ":") {
                host = authority[..<portColon]
            } else {
                host = authority
            }
            if isSpecial {
                if host.hasPrefix("[") {
                    url.host = host.lowercased()
                } else {
                    guard let ascii = domainToASCII(String(host)) else { return nil }
                    url.host = ascii
                }
                if url.host.isEmpty && url.scheme != "file" { return nil }
            } else {
                url.host = String(host)
            }
        }
        if let hash = rest.firstIndex(of: "#") {
            url.fragment = String(rest[rest.index(after: hash)...])
            rest = rest[..<hash]
        }
        if let question = rest.firstIndex(of: "?") {
            url.query = String(rest[rest.index(after: question)...])
            rest = rest[..<question]
        }
        url.path = isSpecial && rest.isEmpty ? "/" : String(rest).replacingOccurrences(of: "\\", with: isSpecial ? "/" : "\\")
        return url
    }

    /// A host as a browser keeps it: escapes decoded, lower case, and each label with letters outside ASCII written
    /// as Punycode. Nil for a host no browser would take.
    static func domainToASCII(_ host: String) -> String? {
        let decoded = percentDecoded(host).precomposedStringWithCanonicalMapping.lowercased()
        if decoded.unicodeScalars.contains(where: { $0.value < 0x21 || " #%/:<>?@[\\]^|".unicodeScalars.contains($0) }) { return nil }
        var labels: [String] = []
        for label in decoded.replacingOccurrences(of: "\u{3002}", with: ".").split(separator: ".", omittingEmptySubsequences: false) {
            if label.unicodeScalars.allSatisfy(\.isASCII) {
                labels.append(String(label))
            } else {
                guard let encoded = punycode(String(label)) else { return nil }
                labels.append("xn--" + encoded)
            }
        }
        return labels.joined(separator: ".")
    }

    /// RFC 3492's encoder, for one label. Nil for a label too long to encode, where the count would overflow, as
    /// the RFC says to fail and a browser turns the address away.
    static func punycode(_ label: String) -> String? {
        let input = label.unicodeScalars.map(\.value)
        let base: UInt32 = 36, tMin: UInt32 = 1, tMax: UInt32 = 26, skew: UInt32 = 38, damp: UInt32 = 700
        var n: UInt32 = 128, delta: UInt32 = 0, bias: UInt32 = 72
        var output = input.filter { $0 < 128 }.map { Character(Unicode.Scalar($0)!) }
        let basicCount = UInt32(output.count)
        var handled = basicCount
        if basicCount > 0 { output.append("-") }
        func digit(_ d: UInt32) -> Character { Character(Unicode.Scalar(d < 26 ? d + 97 : d + 22)!) }
        func adapt(_ delta: UInt32, _ points: UInt32, _ first: Bool) -> UInt32 {
            var delta = first ? delta / damp : delta / 2
            delta += delta / points
            var k: UInt32 = 0
            while delta > ((base - tMin) * tMax) / 2 {
                delta /= base - tMin
                k += base
            }
            return k + (base - tMin + 1) * delta / (delta + skew)
        }
        func adding(_ a: UInt32, _ b: UInt32) -> UInt32? {
            let (sum, overflow) = a.addingReportingOverflow(b)
            return overflow ? nil : sum
        }
        while handled < UInt32(input.count) {
            guard let m = input.filter({ $0 >= n }).min() else { return nil }
            let (step, overflow) = (m - n).multipliedReportingOverflow(by: handled + 1)
            guard !overflow, let moved = adding(delta, step) else { return nil }
            delta = moved
            n = m
            for c in input {
                if c < n {
                    guard let counted = adding(delta, 1) else { return nil }
                    delta = counted
                }
                if c == n {
                    var q = delta
                    var k = base
                    while true {
                        let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                        if q < t { break }
                        output.append(digit(t + (q - t) % (base - t)))
                        q = (q - t) / (base - t)
                        k += base
                    }
                    output.append(digit(q))
                    bias = adapt(delta, handled + 1, handled == basicCount)
                    delta = 0
                    handled += 1
                }
            }
            guard let next = adding(delta, 1) else { return nil }
            delta = next
            n += 1
        }
        return String(output)
    }

    /// Escapes decoded byte by byte, and bytes that aren't UTF-8 read as U+FFFD, as browsers do.
    static func percentDecoded(_ text: String, plusIsSpace: Bool = false) -> String {
        var bytes: [UInt8] = []
        let utf8 = Array(text.utf8)
        var index = 0
        while index < utf8.count {
            let byte = utf8[index]
            // Exactly two hex digits: UInt8(_:radix:) alone would also take a sign, as in %+f.
            if byte == UInt8(ascii: "%"), index + 2 < utf8.count,
               utf8[(index + 1)...(index + 2)].allSatisfy({ Character(Unicode.Scalar($0)).isHexDigit }),
               let value = UInt8(String(decoding: utf8[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                bytes.append(value)
                index += 3
            } else {
                bytes.append(plusIsSpace && byte == UInt8(ascii: "+") ? UInt8(ascii: " ") : byte)
                index += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The query's parameters as URLSearchParams reads them: `+` is a space and escapes are decoded.
    var parameters: [(name: String, value: String)] {
        query.split(separator: "&", omittingEmptySubsequences: true).map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return (Self.percentDecoded(String(parts[0]), plusIsSpace: true), parts.count > 1 ? Self.percentDecoded(String(parts[1]), plusIsSpace: true) : "")
        }
    }
}
