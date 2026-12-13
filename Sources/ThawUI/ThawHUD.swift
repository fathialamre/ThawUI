//
//  ThawHUD.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import AppKit
import SwiftUI

/// A capsule under the menu bar confirming actions that otherwise succeed invisibly. Its single reused panel
/// never takes key from the app in front, appears at once, fades out briefly and never stacks under a held hotkey.
@MainActor
public enum ThawHUD {
    /// How tall the menu bar is on a screen. An app that can read it more exactly sets this.
    public static var menuBarHeight: (NSScreen) -> CGFloat = { screen in
        ThawHUDPlacement.menuBarHeight(screenFrame: screen.frame, visibleFrame: screen.visibleFrame, fallback: NSStatusBar.system.thickness)
    }

    /// Long enough to read two words after the eye moves to it, gone before it needs dismissing.
    public static let duration: Duration = .milliseconds(1200)

    /// Retained here: an NSPanel nobody owns is released out from under its own dismissal.
    private static var panel: NSPanel?

    /// Cancelled and replaced when a second HUD arrives before this one expires.
    private static var dismissal: Task<Void, Never>?

    /// Reads a capsule's text to VoiceOver, which can't reach the click-through panel. Tests replace it.
    public static var announce: (String) -> Void = { text in
        ThawAnnouncement.post(text, priority: .high)
    }

    /// The fade-out, kept under Reduce Motion since only opacity changes.
    public static let fadeDuration: TimeInterval = 0.15

    /// Clear space between the capsule and its panel's edges. Liquid Glass draws the capsule's rim just outside its
    /// shape, and SwiftUI can snap the capsule flush against an edge, where the panel would cut the rim off.
    static let rimMargin: CGFloat = 2

    /// Counts shows, so a fade that ends after a newer show leaves that one up.
    private static var showCount = 0

    /// Shows a confirmation capsule and dismisses it after displayDuration.
    ///
    /// The text says what just happened, best in one to four words; give a sentence a longer duration. The capsule truncates
    /// it at the screen's width. With no screen it follows the pointer; event-driven callers pass one, as the pointer may be
    /// elsewhere, and the user's placement choice, as a banner in the center covers the work.
    public static func show(
        symbol: String? = nil,
        text: LocalizedStringResource,
        tint: Color? = nil,
        on screen: NSScreen? = nil,
        placement: ThawHUDPlacement = .center,
        displayDuration: Duration = ThawHUD.duration
    ) {
        dismissal?.cancel()

        guard let screen = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else {
            return
        }

        let panel = panel ?? makePanel()
        Self.panel = panel
        showCount += 1
        // A fade still running from the previous capsule ends now, at full opacity.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }

        let host = NSHostingView(rootView: ThawHUDCard(symbol: symbol, text: text, tint: tint).padding(rimMargin))
        // Only this function sizes the panel. A hosting view that is the panel's content view also resizes the
        // panel after each layout pass, and for some text widths the two never agree: AppKit gives up the
        // constraint pass and raises an uncaught exception. So the view is measured, then hosted inside a plain
        // view that fills the panel, where it sizes nothing.
        let fitted = host.fittingSize
        let container = NSView(frame: CGRect(origin: .zero, size: fitted))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        // Placed by the capsule's size, with the margin outside it. Whole points, so the panel and its content agree on one size.
        let capsule = CGSize(width: fitted.width - 2 * rimMargin, height: fitted.height - 2 * rimMargin)
        let frame = placement.frame(fitting: capsule, screenFrame: screen.frame, menuBarHeight: menuBarHeight(screen))
            .insetBy(dx: -rimMargin, dy: -rimMargin)
            .integral
        panel.setFrame(frame, display: true)
        // A confirmation often arrives while another app is in front.
        panel.orderFrontRegardless()
        announce(String(localized: text))

        dismissal = Task {
            try? await Task.sleep(for: displayDuration)
            guard !Task.isCancelled else { return }
            fadeOut()
        }
    }

    private static func fadeOut() {
        guard let panel else { return }
        let shown = showCount
        NSAnimationContext.runAnimationGroup { context in
            context.duration = fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                guard shown == showCount else { return }
                dismiss()
            }
        }
    }

    /// Idempotent: a cancelled dismissal that raced a second show finds nothing to close.
    public static func dismiss() {
        panel?.orderOut(nil)
        panel?.alphaValue = 1
        panel = nil
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Above ordinary windows and full-screen apps, below menu bar overlays: a confirmation annotates the desktop.
        panel.level = .statusBar
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .canJoinAllSpaces, .stationary]
        panel.hidesOnDeactivate = false
        panel.canHide = false
        // A label, never a target: clicks fall through to whatever is behind.
        panel.ignoresMouseEvents = true
        return panel
    }
}

/// An optional symbol beside text, on panel glass so it doesn't read as an OS alert.
struct ThawHUDCard: View {
    let symbol: String?
    let text: LocalizedStringResource
    let tint: Color?

    var body: some View {
        HStack(spacing: ThawSpacing.base) {
            if let symbol {
                Image(systemName: symbol)
                    .font(ThawType.symbol.weight(.semibold))
                    .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
            }
            Text(text)
                .font(ThawType.heading)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, ThawSpacing.gutter)
        .padding(.vertical, 9)
        // The width stays free so text wider than the screen truncates inside the capsule.
        .fixedSize(horizontal: false, vertical: true)
        .thawGlass(.panel, in: Capsule(style: .continuous))
        // The panel is non-activating and ignores the mouse; show() announces the text instead.
        .accessibilityHidden(true)
    }
}
