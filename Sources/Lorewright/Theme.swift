import SwiftUI
import AppKit

/// Atlas Teal (accepted 8.12.2026). 60 % paper and teal canvas, 30 % deep teal, 10 % brass.
/// Brass ("lamp") means one thing only: world time and author decisions.
extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    static func lw(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
    }
}

enum LW {
    static let canvasNS = NSColor.lw(0xC8D8D9, 0x071F23)
    static let sideNS = NSColor.lw(0xF3F0E8, 0x0C2A30)
    static let cardNS = NSColor.lw(0xFAF8F3, 0x11343B)
    static let lineNS = NSColor.lw(0xE2DDD0, 0x1E4A52)
    static let textNS = NSColor.lw(0x0E3B43, 0xF3F0E8)
    static let text2NS = NSColor.lw(0x4A5E61, 0xB7C8C9)
    static let accentNS = NSColor.lw(0x1F6470, 0x8CC4CB)
    static let mentionBgNS = NSColor.lw(0xDDEBEC, 0x174248)
    static let mentionLineNS = NSColor.lw(0x7FA9AE, 0x4F8D95)
    static let draftBgNS = NSColor.lw(0xE7EBEC, 0x22383D)
    static let draftNS = NSColor.lw(0x4E5B63, 0xBAC6CB)
    static let lampNS = NSColor.lw(0xD9A84E, 0xE0B05A)

    static let canvas = Color(nsColor: canvasNS)
    static let side = Color(nsColor: sideNS)
    static let card = Color(nsColor: cardNS)
    static let line = Color(nsColor: lineNS)
    static let text = Color(nsColor: textNS)
    static let text2 = Color(nsColor: text2NS)
    static let text3 = Color(nsColor: .lw(0x4A5B5E, 0xA3B6B8))
    static let accent = Color(nsColor: accentNS)
    static let accentBg = Color(nsColor: .lw(0xD6E6E8, 0x1B4A52))
    static let hero = Color(nsColor: .lw(0x0E3B43, 0xF3F0E8))
    static let onHero = Color(nsColor: .lw(0xF3F0E8, 0x0E3B43))
    static let onHero2 = Color(nsColor: .lw(0xB3CACC, 0x4A5E61))
    static let lamp = Color(nsColor: lampNS)
    static let onLamp = Color(nsColor: .lw(0x0E3B43, 0x0E3B43))
    static let draft = Color(nsColor: draftNS)
    static let draftBg = Color(nsColor: draftBgNS)
    static let danger = Color(nsColor: .lw(0x9A3B2E, 0xF0A08F))
    /// The section bar: deep teal in both modes, with its own text colours.
    static let nav = Color(nsColor: .lw(0x0E3B43, 0x0B2B31))
    static let navSel = Color(nsColor: .lw(0x2A555E, 0x1E4A52))
    static let onNav = Color(nsColor: .lw(0xF3F0E8, 0xF3F0E8))
    static let onNav2 = Color(nsColor: .lw(0xB3CACC, 0xB7C8C9))

    static func serif(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

/// Paper card with no border, as in the Study Desk style.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(LW.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// The one dark card of a screen.
struct HeroCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(LW.onHero)
            .background(LW.hero, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct StatusPill: View {
    let status: String
    var body: some View {
        let (label, fg, bg): (String, Color, Color) = {
            switch status {
            case "draft": return ("Draft", LW.draft, LW.draftBg)
            case "decide": return ("To Decide", LW.onLamp, LW.lamp.opacity(0.35))
            default: return ("Canon", LW.accent, LW.accentBg)
            }
        }()
        Text(label).font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(fg)
            .background(bg, in: Capsule())
            .overlay {
                if status == "draft" {
                    Capsule().strokeBorder(LW.draft.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
            }
    }
}

extension String {
    var kindTitle: String {
        switch self {
        case "person": return "Person"
        case "place": return "Place"
        case "family": return "Family"
        case "group": return "Group"
        case "event": return "Event"
        case "item": return "Item"
        case "concept": return "Concept"
        case "note": return "Note"
        case "continent": return "Continent"
        case "sea": return "Sea"
        case "state": return "State"
        default: return capitalized
        }
    }
    var kindSymbol: String {
        switch self {
        case "person": return "person"
        case "place": return "mappin.and.ellipse"
        case "family": return "person.3"
        case "group": return "flag"
        case "event": return "sparkles"
        case "item": return "shippingbox"
        case "concept": return "lightbulb"
        case "continent": return "globe.europe.africa"
        case "sea": return "water.waves"
        case "state": return "building.columns"
        default: return "note.text"
        }
    }
}

import LorewrightCore
/// The app means manuscript scenes; SwiftUI scenes are written SwiftUI.Scene.
typealias Scene = LorewrightCore.Scene
