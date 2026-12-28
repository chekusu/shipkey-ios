import SwiftUI
import ShipkeyKit

// An agent, as the name of its environment says: our own naming puts the agent first (claude-…, codex-…). The shape
// is the agent's own, the colour ours, so who asks reads at a glance.
enum AgentKind {
    case claude, codex, gemini, other

    init(name: String) {
        let lower = name.lowercased()
        if lower.hasPrefix("claude") { self = .claude }
        else if lower.hasPrefix("codex") || lower.hasPrefix("openai") { self = .codex }
        else if lower.hasPrefix("gemini") { self = .gemini }
        else { self = .other }
    }

    var asset: String? {
        switch self {
        case .claude: "agent.claude"
        case .codex: "agent.codex"
        case .gemini: "agent.gemini"
        case .other: nil
        }
    }

    var title: String? {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini"
        case .other: nil
        }
    }
}

// An agent's face in the group chat.
struct AgentAvatar: View {
    let name: String
    var size: CGFloat = 34
    var deploy = false              // a deploy asks: a rule, not an agent

    var body: some View {
        let kind = AgentKind(name: name)
        Group {
            if deploy {
                BrandIcon(name: "shippingbox.fill", symbol: true, size: size * 0.5, color: Theme.muted)
            } else if let asset = kind.asset {
                BrandIcon(name: asset, size: size * 0.64)
            } else {
                BrandIcon(name: "terminal.fill", symbol: true, size: size * 0.5, color: Theme.muted)
            }
        }
        .frame(width: size, height: size)
        .background(Color(white: 0.08), in: Circle())
        .overlay(Circle().stroke(Theme.line))
    }
}

// Which session of an environment asks: many share one, and its name alone does not tell them apart.
struct SessionTag: View {
    let session: String

    var body: some View {
        Label { Text(verbatim: session).monospaced() } icon: { Image(systemName: "number") }
            .font(.caption).foregroundStyle(Theme.muted).labelStyle(TightLabel()).lineLimit(1)
            .accessibilityLabel(Text("Session \(session)"))
    }
}

// One thing a grant gives, as an icon and two or three words. Brands keep their shape; the rest share one set of
// symbols. A pen in the corner says it may write.
struct Permission: Codable, Hashable, Identifiable {
    var id: String { icon + label + (sub ?? "") }
    let icon: String
    var symbol = false
    let label: String
    var sub: String?                // a name that must be read exactly (a key), under the label
    var write = false
}

enum Permissions {
    static func of(_ manifest: Manifest) -> [(group: Manifest.Group, items: [Permission])] {
        manifest.groups.map { group in (group, group.items.map { item(group, $0) }) }
    }

    static func all(_ manifest: Manifest) -> [Permission] { of(manifest).flatMap(\.items) }

    static func of(_ policies: [CloudflarePolicy]) -> [Permission] {
        policies.flatMap { $0.permissions.map(cloudflare) }
    }

    static func item(_ group: Manifest.Group, _ item: String) -> Permission {
        switch group.kind {
        case .gateway: return provider(item)
        case .cloudflare: return cloudflare(item)
        case .tailscale: return Permission(icon: "brand.tailscale", label: item.replacingOccurrences(of: "tag:", with: ""))
        case .jwt:
            if item.contains("npm") { return Permission(icon: "brand.npm", label: String(localized: "npm packages"), sub: item) }
            return Permission(icon: "checkmark.seal", symbol: true, label: String(localized: "Signed token"), sub: item)
        case .seal:
            // "profile@3 +@2 · env": the name under the icon, the versions and scope in full under it.
            let name = String(item.split(separator: "@").first ?? Substring(item))
            return Permission(icon: "lock", symbol: true, label: name, sub: name == item ? nil : item)
        case .reads: return Permission(icon: "key", symbol: true, label: shortKey(item), sub: item)
        }
    }

    static func provider(_ id: String) -> Permission {
        let known: [String: (String, String)] = [
            "openai": ("provider.openai", "OpenAI"), "anthropic": ("provider.anthropic", "Anthropic"),
            "gemini": ("provider.gemini", "Gemini"), "deepseek": ("provider.deepseek", "DeepSeek"),
            "xai": ("provider.xai", "xAI"), "openrouter": ("provider.openrouter", "OpenRouter"),
            "ark": ("provider.ark", "Ark"), "elevenlabs": ("provider.elevenlabs", "ElevenLabs"),
            "fish": ("provider.fish", "Fish"), "fal": ("provider.fal", "fal"), "fal-queue": ("provider.fal", "fal"),
            "fal-rest": ("provider.fal", "fal"), "asc-read": ("brand.appstore", "App Store"),
        ]
        if let (icon, label) = known[id] { return Permission(icon: icon, label: label) }
        if id.hasPrefix("runpod") { return Permission(icon: "cpu", symbol: true, label: "RunPod") }
        if id.hasPrefix("browser") { return Permission(icon: "safari", symbol: true, label: "Browser") }
        return Permission(icon: "sparkles", symbol: true, label: id)
    }

    // "Workers Scripts Write", "D1 Write", "Zone DNS Edit": the product is the icon, the verb is the pen.
    static func cloudflare(_ permission: String) -> Permission {
        let lower = permission.lowercased()
        let write = lower.hasSuffix("write") || lower.hasSuffix("edit")
        let products: [(String, String, Bool, String)] = [
            ("workers r2", "cylinder.split.1x2", true, "R2"), ("r2", "cylinder.split.1x2", true, "R2"),
            ("kv", "tablecells", true, "KV"), ("d1", "cylinder", true, "D1"), ("pages", "cf.pages", false, "Pages"),
            ("dns", "globe", true, "DNS"), ("workers", "cf.workers", false, "Workers"),
        ]
        for (match, icon, symbol, label) in products where lower.contains(match) {
            return Permission(icon: icon, symbol: symbol, label: label, sub: nil, write: write)
        }
        return Permission(icon: "cf.cloudflare", label: permission.replacingOccurrences(of: " Read", with: "").replacingOccurrences(of: " Write", with: ""), write: write)
    }

    // STRIPE_KEY -> STRIPE, DATABASE_URL -> DATABASE: the word under the icon; the whole name goes under it.
    static func shortKey(_ name: String) -> String {
        let first = name.split(separator: "_").first.map(String.init) ?? name
        return first.count > 9 ? String(first.prefix(8)) + "…" : first
    }
}

// One permission: its icon on a dark tile, its word under it.
struct PermissionTile: View {
    let permission: Permission
    var size: CGFloat = 36
    var showSub = false

    var body: some View {
        VStack(spacing: 4) {
            BrandIcon(name: permission.icon, symbol: permission.symbol, size: size * 0.5)
                .frame(width: size, height: size)
                .background(Color(white: 0.05), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).stroke(Color.white.opacity(0.12)))
                .overlay(alignment: .bottomTrailing) {
                    if permission.write {
                        Image(systemName: "pencil")
                            .font(.system(size: size * 0.22, weight: .heavy))
                            .foregroundStyle(.black)
                            .frame(width: size * 0.42, height: size * 0.42)
                            .background(Theme.warn, in: Circle())
                            .offset(x: size * 0.12, y: size * 0.12)
                    }
                }
            // Where there is room (a whole request), a name that must be read exactly is shown in full in its place.
            if showSub, let sub = permission.sub {
                Text(sub).font(.system(size: 10.5, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text.opacity(0.85))
                    .lineLimit(1).minimumScaleFactor(0.75).truncationMode(.middle)
            } else {
                Text(permission.label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text.opacity(0.85)).lineLimit(1)
            }
        }
        .frame(width: showSub ? 84 : max(52, size + 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(permission.write ? "\(permission.sub ?? permission.label), \(String(localized: "may write"))" : (permission.sub ?? permission.label)))
    }
}

// Several permissions, wrapped like words.
struct PermissionTiles: View {
    let items: [Permission]
    var size: CGFloat = 34
    var showSub = false

    var body: some View {
        Flow(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { PermissionTile(permission: $0.element, size: size, showSub: showSub) }
        }
    }
}
