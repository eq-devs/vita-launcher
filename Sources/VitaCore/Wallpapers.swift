import Foundation

/// The built-in wallpapers. All are original and drawn by the app itself (a GPU shader or a
/// Core Graphics drawing); none uses an image file. `shaderStyle` picks the shader branch.
public struct Wallpaper: Equatable, Identifiable {
    public enum Kind: Equatable {
        case shader(style: Int)      // drawn by the wallpaper shader
        case vitaSky                 // the Core Graphics sky (docs/design/measurements.md)
        case custom                  // the user's own image(s)
    }

    /// Picker groups.
    public enum Group: String, CaseIterable {
        case waves = "Waves", sky = "Sky & Light", gradients = "Gradients", other = "Other", own = "Your Own"
        public var zh: String {
            switch self {
            case .waves: return "波浪"
            case .sky: return "天空与光"
            case .gradients: return "渐变"
            case .other: return "其他"
            case .own: return "自选图片"
            }
        }
    }

    public let id: String
    public let name: String
    public let nameZh: String
    public let group: Group
    public let kind: Kind
    /// Moves on its own (redrawn every frame while shown; still with Reduce Motion).
    public let animated: Bool
    /// Takes the page's colour when "Colour follows page" is on.
    public let followsPage: Bool
    /// Uses this month's colour (the colour changes every month).
    public let monthly: Bool
    /// Its colour when it does not follow the page.
    public let ownColor: WavePalette.RGB

    init(id: String, name: String, nameZh: String, group: Group, kind: Kind, animated: Bool,
         followsPage: Bool, monthly: Bool = false, ownColor: WavePalette.RGB) {
        self.id = id; self.name = name; self.nameZh = nameZh; self.group = group; self.kind = kind
        self.animated = animated; self.followsPage = followsPage; self.monthly = monthly; self.ownColor = ownColor
    }

    public static let months = ["January", "February", "March", "April", "May", "June", "July",
                                "August", "September", "October", "November", "December"]

    public static let all: [Wallpaper] = {
        var list: [Wallpaper] = [
            Wallpaper(id: "wave", name: "Wave · Page Colours", nameZh: "波浪 · 每页一色", group: .waves, kind: .shader(style: 0),
                      animated: true, followsPage: true, ownColor: WavePalette.tone(page: 0)),
            Wallpaper(id: "waveMonthly", name: "Wave · Original (Monthly)", nameZh: "波浪 · 原版（每月变色）", group: .waves,
                      kind: .shader(style: 0), animated: true, followsPage: false, monthly: true, ownColor: WavePalette.tone(page: 0)),
        ]
        for (m, month) in months.enumerated() {
            list.append(Wallpaper(id: String(format: "wave%02d", m + 1), name: "Wave · \(month)", nameZh: "波浪 · \(m + 1) 月",
                                  group: .waves, kind: .shader(style: 0), animated: true, followsPage: false,
                                  ownColor: WavePalette.tone(page: m)))
        }
        list += [
            Wallpaper(id: "waveBlue", name: "Wave · Classic Blue", nameZh: "波浪 · 经典蓝", group: .waves, kind: .shader(style: 0),
                      animated: true, followsPage: false, ownColor: .init(0.10, 0.30, 0.78)),
            Wallpaper(id: "waveNight", name: "Wave · Night", nameZh: "波浪 · 夜", group: .waves, kind: .shader(style: 1),
                      animated: true, followsPage: false, ownColor: .init(0.10, 0.13, 0.26)),
        ]
        for (m, month) in months.enumerated() {
            list.append(Wallpaper(id: String(format: "solid%02d", m + 1), name: "Colour · \(month)", nameZh: "纯色 · \(m + 1) 月",
                                  group: .waves, kind: .shader(style: 7), animated: false, followsPage: false,
                                  ownColor: WavePalette.tone(page: m)))
        }
        list += [
            Wallpaper(id: "vitaSky", name: "Bubble Sky", nameZh: "泡泡天空", group: .sky, kind: .vitaSky, animated: false,
                      followsPage: false, ownColor: .init(0.10, 0.40, 0.75)),
            Wallpaper(id: "softLight", name: "Soft Light", nameZh: "柔光", group: .sky, kind: .shader(style: 2), animated: true,
                      followsPage: true, ownColor: .init(0.78, 0.66, 0.86)),
            Wallpaper(id: "liquid", name: "Liquid Gradient", nameZh: "液态渐变", group: .gradients, kind: .shader(style: 3), animated: true,
                      followsPage: true, ownColor: .init(0.20, 0.45, 0.90)),
            Wallpaper(id: "facets", name: "Facets", nameZh: "几何棱面", group: .gradients, kind: .shader(style: 4), animated: false,
                      followsPage: true, ownColor: .init(0.16, 0.52, 0.62)),
            Wallpaper(id: "aurora", name: "Aurora", nameZh: "极光", group: .other, kind: .shader(style: 5), animated: true,
                      followsPage: false, ownColor: .init(0.20, 0.80, 0.55)),
            Wallpaper(id: "plainDark", name: "Plain Dark", nameZh: "纯暗色", group: .other, kind: .shader(style: 6), animated: false,
                      followsPage: false, ownColor: .init(0.14, 0.15, 0.20)),
            Wallpaper(id: "custom", name: "Your Own", nameZh: "自选图片", group: .own, kind: .custom, animated: false,
                      followsPage: false, ownColor: .init(0, 0, 0)),
        ]
        return list
    }()

    public static let defaultID = "wave"

    /// A wallpaper by id; "image:<path>" is a photo the user picked for one page.
    public static func named(_ id: String?) -> Wallpaper {
        if let id, id.hasPrefix("image:") {
            return Wallpaper(id: id, name: (id.dropFirst(6) as Substring).split(separator: "/").last.map(String.init) ?? "Photo",
                             nameZh: "照片", group: .own, kind: .custom, animated: false, followsPage: false, ownColor: .init(0, 0, 0))
        }
        return all.first { $0.id == id } ?? all.first { $0.id == defaultID }!
    }

    /// The photo path for a one-page photo wallpaper.
    public var imagePath: String? { id.hasPrefix("image:") ? String(id.dropFirst(6)) : nil }

    /// The colour of a still picture of this wallpaper (thumbnails, the Settings preview) as page
    /// `page` would show it. The monthly one shows this month's colour.
    public func previewColor(page: Int, colorFollowsPage: Bool, month: Int? = nil) -> WavePalette.RGB {
        color(offset: Double(page), pageCount: max(page + 1, 12), colorFollowsPage: colorFollowsPage, month: month)
    }

    /// The colour to draw with at a scroll position.
    public func color(offset: Double, pageCount: Int, colorFollowsPage: Bool, month: Int? = nil) -> WavePalette.RGB {
        if monthly {
            let m = month ?? Calendar.current.component(.month, from: Date())
            return WavePalette.tone(page: m - 1)
        }
        return followsPage && colorFollowsPage ? WavePalette.color(offset: offset, pageCount: pageCount) : ownColor
    }
}
