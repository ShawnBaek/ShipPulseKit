import Foundation
import ShipPulseKitCore
@_weakLinked import StateReporting
#if canImport(SwiftUI)
import SwiftUI
#endif
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// Reports the current screen through StateReporting, so MetricKit attributes every metric
/// (hitches, hangs, memory and so on) to it.
@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
final class ScreenReporter: Sendable {
    static let shared = ScreenReporter()

    /// `nil` when ``MetricKitSupport`` found the OS incomplete, which makes ``report(_:)``
    /// do nothing.
    private let reporter: StateReporter<Never, Never>?

    /// Whether reports reach StateReporting.
    var isReporting: Bool { reporter != nil }

    /// Creates a reporter.
    ///
    /// - Parameter isMetricKitAvailable: Whether StateReporting may be called.
    init(isMetricKitAvailable: Bool = MetricKitSupport.isAvailable) {
        reporter = isMetricKitAvailable ? StateReporter<Never, Never>.reporter(for: Schema.screenDomain) : nil
    }

    func report(_ screen: String?) {
        reporter?.reportTransition(to: screen)
    }

    /// Shortens a `#fileID` to its last two path components.
    ///
    /// `"NativeMobile/Feed/FeedView.swift"` becomes `"Feed/FeedView.swift"`: short, but
    /// still identifies the file.
    ///
    /// - Parameter fileID: A `#fileID` value.
    /// - Returns: The screen name.
    static func screenName(fromFileID fileID: String) -> String {
        let parts = fileID.split(separator: "/")
        return parts.count > 2 ? parts.suffix(2).joined(separator: "/") : parts.joined(separator: "/")
    }

    /// Shortens a generic type to its own name and the first of the app's types inside it.
    ///
    /// A generic container's full name spells out its whole SwiftUI content. It can pass 600
    /// characters and changes with every modifier, so one screen gets a new name in the next
    /// build. `App.Scroller<SwiftUI.ModifiedContent<App.SettingsView, …>>` becomes
    /// `Scroller<SettingsView>`, which still tells two screens in one container apart.
    ///
    /// - Parameter type: A type's module-qualified name, from `String(reflecting:)`.
    /// - Returns: The screen name.
    static func screenName(fromType type: String) -> String {
        // Private types print as "App.(Name in $1a2b)", local ones after "(unknown context at $1a2b)".
        // One declared in an extension of another module's type prints as "(extension in App):Kit.Name".
        let plain = type
            .replacing(/\(unknown context at \$[0-9a-f]+\)\./, with: "")
            .replacing(/\((\w+) in \$[0-9a-f]+\)/) { String($0.output.1) }
            .replacing(/\(extension in (\w+)\):\w+\./) { "\($0.output.1)." }
        let names = typeNames(in: plain)
        guard let name = names.first?.last else { return type }
        let content = names.dropFirst().first { $0.count > 1 && !isSystemModule($0[0]) }
        guard let content = content?.last else { return name }
        return "\(name)<\(content)>"
    }

    /// The types a name mentions, outermost first, each split into module and type names.
    ///
    /// A type nested in a generic one goes on after the closing bracket:
    /// `App.Box<Swift.Int>.Row` is `App.Box.Row`, followed by `Swift.Int`.
    private static func typeNames(in type: String) -> [[String]] {
        var names = [""]
        var current = 0
        var enclosing: [Int] = []
        var previous: Character = " "
        for character in type {
            switch character {
            case "<":
                enclosing.append(current)
                names.append("")
                current = names.count - 1
            case ">" where previous != "-": // "->" belongs to a function type.
                current = enclosing.popLast() ?? current
            case _ where character.isLetter || character.isNumber || character == "_" || character == ".":
                names[current].append(character)
            default:
                names.append("")
                current = names.count - 1
            }
            previous = character
        }
        return names.map { $0.split(separator: ".").map(String.init) }.filter { !$0.isEmpty }
    }

    /// Whether a module's types say nothing about the app's screen.
    ///
    /// `_MapKit_SwiftUI` and its like are Apple's cross-import modules. An underscore alone isn't
    /// enough: Xcode names the module of an app called "1Weather" `_Weather`.
    private static func isSystemModule(_ module: String) -> Bool {
        systemModules.contains(module) || (module.hasPrefix("_") && module.contains("_SwiftUI"))
    }

    private static let systemModules: Set<String> = [
        "Swift", "_Concurrency", "_StringProcessing", "SwiftUI", "SwiftUICore", "UIKit", "UIKitCore",
        "Foundation", "CoreFoundation",
        "CoreGraphics", "Combine", "Observation", "ObjectiveC", "Dispatch", "Symbols",
        "ShipPulseKit", "AVKit", "AuthenticationServices", "Charts", "CloudKit", "CoreData",
        "CoreLocation", "CoreTransferable", "MapKit", "MetalKit", "PDFKit", "PassKit", "Photos",
        "PhotosUI", "QuickLook", "RealityKit", "SceneKit", "SpriteKit", "StoreKit", "SwiftData",
        "TipKit", "Translation", "UniformTypeIdentifiers", "WebKit", "WidgetKit",
    ]
}

#if canImport(SwiftUI)
@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
private struct ShipPulseScreenModifier: ViewModifier {
    let name: String

    func body(content: Content) -> some View {
        content.onAppear { ShipPulseKit.reportScreen(name) }
    }
}

@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension View {
    /// Attributes MetricKit metrics to this screen while it is visible.
    ///
    /// With no argument, the screen is named after the source file that applies the
    /// modifier, so ShipPulse shows hitches per file, for example `Feed/FeedView.swift`:
    ///
    /// ```swift
    /// FeedView()
    ///     .shipPulseScreen()          // "Feed/FeedView.swift"
    /// SettingsView()
    ///     .shipPulseScreen("Settings")
    /// ```
    ///
    /// - Parameters:
    ///   - name: The screen's name, or `nil` to use the source file.
    ///   - fileID: The caller's file. Leave the default.
    /// - Returns: A view that reports itself as the current screen when it appears.
    @MainActor
    public func shipPulseScreen(_ name: String? = nil, fileID: String = #fileID) -> some View {
        modifier(ShipPulseScreenModifier(name: name ?? ScreenReporter.screenName(fromFileID: fileID)))
    }
}
#endif

#if canImport(UIKit) && !os(watchOS)
/// Automatic screen reporting for UIKit.
///
/// Every `viewDidAppear(_:)` of a content view controller reports its class name. Enabled
/// by ``Configuration/tracksScreensAutomatically``.
@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
enum AutomaticScreenTracking {
    @MainActor private static var installed = false

    @MainActor
    static func install() {
        guard !installed else { return }
        installed = true
        let original = #selector(UIViewController.viewDidAppear(_:))
        let replacement = #selector(UIViewController.shipPulse_viewDidAppear(_:))
        guard let a = class_getInstanceMethod(UIViewController.self, original),
              let b = class_getInstanceMethod(UIViewController.self, replacement) else { return }
        method_exchangeImplementations(a, b)
    }

    /// The screen name for a view controller, or `nil` when it isn't a screen.
    ///
    /// Containers and system controllers aren't screens. Hosting controllers are named after
    /// their root SwiftUI view, and generic types by ``ScreenReporter/screenName(fromType:)``.
    ///
    /// - Parameter controller: The view controller that appeared.
    /// - Returns: The screen name, or `nil`.
    static func screenName(for controller: UIViewController) -> String? {
        if controller is UINavigationController || controller is UITabBarController
            || controller is UISplitViewController || controller is UIPageViewController {
            return nil
        }
        let name = String(describing: type(of: controller))
        if name.hasPrefix("UI") && !name.hasPrefix("UIHostingController") { return nil }
        if name.hasPrefix("_") { return nil }
        if let open = name.firstIndex(of: "<"), name.hasPrefix("UIHostingController") {
            let inner = name[name.index(after: open)...].dropLast()
            if inner.hasPrefix("AnyView") || inner.hasPrefix("ModifiedContent") { return nil }
            guard inner.contains("<") else { return String(inner) }
            let type = String(reflecting: type(of: controller))
            guard let open = type.firstIndex(of: "<") else { return String(inner) }
            return ScreenReporter.screenName(fromType: String(type[type.index(after: open)...].dropLast()))
        }
        return name.contains("<") ? ScreenReporter.screenName(fromType: String(reflecting: type(of: controller))) : name
    }
}

@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension UIViewController {
    @objc fileprivate func shipPulse_viewDidAppear(_ animated: Bool) {
        shipPulse_viewDidAppear(animated) // Calls the original after the exchange.
        if let name = AutomaticScreenTracking.screenName(for: self) {
            ShipPulseKit.reportScreen(name)
        }
    }
}
#endif
