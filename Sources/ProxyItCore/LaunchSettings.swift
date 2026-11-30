import Foundation
import Darwin

/// Validated data only: profile values are never evaluated by a shell.
public struct LaunchSettings {
    public let arguments: [String]
    public let proxyEnvironment: [String: String]
    private static let proxyKeys = ["http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY",
                                    "all_proxy", "ALL_PROXY", "no_proxy", "NO_PROXY", "PROXYIT_PROFILE"]

    public init(profile: Profile) throws {
        let http = try Self.endpoint(profile.http, field: "HTTP", schemes: ["http", "https"])
        let https = try Self.endpoint(profile.https, field: "HTTPS", schemes: ["http", "https"]) ?? http
        let socks = try Self.endpoint(profile.socks, field: "SOCKS", schemes: ["socks5"])
        var rules: [String] = []
        if let http { rules.append("http=\(http)") }
        if let https { rules.append("https=\(https)") }
        if let socks { rules.append(rules.isEmpty ? socks : "socks=\(socks)") }
        guard !rules.isEmpty else { throw ProxyItError("Profile「\(profile.name)」需要至少一个代理地址。") }
        let bypass = try Self.bypassRules(profile.bypass)
        arguments = ["--proxy-server=\(rules.joined(separator: ";"))", "--proxy-bypass-list=\(bypass.chromium)"]
        let profileName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var env = ["no_proxy": bypass.noProxy, "NO_PROXY": bypass.noProxy, "PROXYIT_PROFILE": profileName]
        for (key, value) in [("http_proxy", http), ("https_proxy", https), ("all_proxy", socks ?? http)] {
            if let value { env[key] = value; env[key.uppercased()] = value }
        }
        proxyEnvironment = env
    }

    public func environment(inheriting original: [String: String]) -> [String: String] {
        var environment = original
        for key in Self.proxyKeys + ["ELECTRON_RUN_AS_NODE"] { environment.removeValue(forKey: key) }
        environment.merge(proxyEnvironment) { _, new in new }
        return environment
    }

    /// Environment overlay for `NSWorkspace.OpenConfiguration.environment`.
    /// LaunchServices merges this onto the caller's inherited environment, so any stale
    /// proxy or Electron override keys present in `original` are cleared to empty strings.
    public func openConfigurationEnvironment(inheriting original: [String: String]) -> [String: String] {
        var environment = proxyEnvironment
        for key in Self.proxyKeys + ["ELECTRON_RUN_AS_NODE"] where environment[key] == nil && original[key] != nil {
            environment[key] = ""
        }
        return environment
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    private static func validIP(_ value: String, family: Int32) -> Bool {
        var storage = in6_addr()
        return value.withCString { inet_pton(family, $0, &storage) == 1 }
    }

    private static func endpoint(_ input: String, field: String, schemes: Set<String>) throws -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        // Match the raw authority as well as URLComponents to reject normalized/escaped delimiters.
        let pattern = #"^([a-z0-9]+)://(\[[0-9a-fA-F:]+\]|[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*):([0-9]{1,5})/?$"#
        guard matches(value, pattern), let components = URLComponents(string: value),
              let scheme = components.scheme, schemes.contains(scheme),
              let port = components.port, (1...65535).contains(port), let host = components.host else {
            throw ProxyItError("\(field) 代理无效：请填写带端口且不含账号密码的 \(schemes.sorted().joined(separator: "/"))://host:port。")
        }
        if host.contains(":") {
            let address = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            guard validIP(address, family: AF_INET6) else { throw ProxyItError("\(field) 的 IPv6 地址无效。") }
        } else if matches(host, #"^[0-9]+(?:\.[0-9]+){3}$"#) {
            guard validIP(host, family: AF_INET) else { throw ProxyItError("\(field) 的 IPv4 地址无效。") }
        }
        return value.hasSuffix("/") ? String(value.dropLast()) : value
    }

    private static func bypassRules(_ input: String) throws -> (chromium: String, noProxy: String) {
        var rules: [String] = []
        var normalizedEntries: [String] = []
        for raw in input.split(separator: ",") {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if entry.isEmpty { continue }
            if entry == "*" {
                rules.append(entry)
                normalizedEntries.append(entry)
                continue
            }
            if entry.contains("/") {
                let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
                guard parts.count == 2, matches(String(parts[1]), #"^[0-9]{1,3}$"#), let prefix = Int(parts[1]) else {
                    throw ProxyItError("绕过列表中的 CIDR 格式无效。")
                }
                let address = String(parts[0])
                let ipv6 = address.contains(":")
                guard (0...(ipv6 ? 128 : 32)).contains(prefix), validIP(address, family: ipv6 ? AF_INET6 : AF_INET) else {
                    throw ProxyItError("绕过列表中的 CIDR 地址或前缀无效。")
                }
                rules.append("\(address)/\(prefix)")
                normalizedEntries.append(entry)
            } else if entry.contains(":") {
                let address = entry.hasPrefix("[") && entry.hasSuffix("]") ? String(entry.dropFirst().dropLast()) : entry
                guard validIP(address, family: AF_INET6) else { throw ProxyItError("绕过列表只支持域名、IP、CIDR 或 *，不支持端口及 URL。") }
                rules.append("[\(address)]")
                normalizedEntries.append(entry)
            } else {
                var domain = entry
                if domain.hasPrefix("*.") { domain = String(domain.dropFirst(2)) }
                else if domain.hasPrefix(".") { domain = String(domain.dropFirst()) }
                guard matches(domain, #"^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*$"#) else {
                    throw ProxyItError("绕过列表中的域名格式无效。")
                }
                if matches(domain, #"^[0-9]+(?:\.[0-9]+){3}$"#) {
                    guard validIP(domain, family: AF_INET) else { throw ProxyItError("绕过列表中的 IPv4 地址无效。") }
                    rules.append(domain)
                } else { rules.append(contentsOf: [domain, "*.\(domain)"]) }
                normalizedEntries.append(entry)
            }
        }
        return (rules.joined(separator: ";"), normalizedEntries.joined(separator: ","))
    }
}
