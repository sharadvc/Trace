import AppKit
import Observation
import SwiftUI

/// Window appearance preference (System, Light, Dark).
enum TraceAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Curated, restrained native macOS accent & surface themes.
enum TraceColorTheme: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case cobalt = "cobalt"
    case graphite = "graphite"
    case amber = "amber"
    case forest = "forest"
    case nordic = "nordic"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "macOS System"
        case .cobalt: return "Cobalt"
        case .graphite: return "Graphite"
        case .amber: return "Amber Ink"
        case .forest: return "Forest"
        case .nordic: return "Nordic"
        }
    }

    var subtitle: String {
        switch self {
        case .system: return "Follows your macOS accent color"
        case .cobalt: return "Deep sapphire editorial accent"
        case .graphite: return "Quiet monochrome steel slate"
        case .amber: return "Warm archival copper tone"
        case .forest: return "Calm pine green utility palette"
        case .nordic: return "Cool polar cyan and slate"
        }
    }

    /// Accent color override (`nil` keeps native macOS accent color).
    var accentOverride: Color? {
        switch self {
        case .system: return nil
        case .cobalt: return Color(red: 0.23, green: 0.51, blue: 0.96)
        case .graphite: return Color(red: 0.54, green: 0.58, blue: 0.66)
        case .amber: return Color(red: 0.88, green: 0.57, blue: 0.18)
        case .forest: return Color(red: 0.22, green: 0.67, blue: 0.45)
        case .nordic: return Color(red: 0.24, green: 0.72, blue: 0.82)
        }
    }

    /// Preview swatch color for Settings and Command Center.
    var swatchColor: Color {
        accentOverride ?? .accentColor
    }
}

@MainActor
@Observable
final class ThemeManager {
    var appearance: TraceAppearanceMode {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "trace.appearanceMode")
            applyAppearance()
        }
    }

    var colorTheme: TraceColorTheme {
        didSet {
            UserDefaults.standard.set(colorTheme.rawValue, forKey: "trace.colorTheme")
        }
    }

    init() {
        let savedAppearance = UserDefaults.standard.string(forKey: "trace.appearanceMode")
            .flatMap(TraceAppearanceMode.init(rawValue:)) ?? .system
        let savedTheme = UserDefaults.standard.string(forKey: "trace.colorTheme")
            .flatMap(TraceColorTheme.init(rawValue:)) ?? .system
        self.appearance = savedAppearance
        self.colorTheme = savedTheme
    }

    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }
}
