import AppKit
import SwiftUI

// MARK: - Console visual style (warm paper and ink)
// Warm plaster-paper canvas → raised white cards → soft warm-gray wells,
// with one muted teal accent (#2B5F54 / #5BB8A3) to replace the default bright blue.
enum ConsoleTheme {
	/// Warm paper page background: light #F4F2ED / dark #161513
	static let pageBackground = adaptive(light: 0xF4F2ED, dark: 0x161513)
	/// Card surface: light #FFFFFF / dark #22211E
	static let cardBackground = adaptive(light: 0xFFFFFF, dark: 0x22211E)
	/// Soft inset wells and quiet badge background: light #EFECE6 / dark #2B2925
	static let wellBackground = adaptive(light: 0xEFECE6, dark: 0x2B2925)
	/// Fine card border: warm ink at 8.5% in light mode / warm white at 9% in dark mode
	static let cardBorder = Color(nsColor: NSColor(name: nil) { appearance in
		appearance.isDark
		? NSColor(hex: 0xF5F0E6).withAlphaComponent(0.09)
		: NSColor(hex: 0x1C1917).withAlphaComponent(0.085)
	})
	/// Subtle teal outline on hover
	static let cardHoverBorder = Color(nsColor: NSColor(name: nil) { appearance in
		appearance.isDark
		? NSColor(hex: 0x5BB8A3).withAlphaComponent(0.30)
		: NSColor(hex: 0x2B5F54).withAlphaComponent(0.28)
	})
	/// Very subtle ambient shadow
	static let cardShadow = Color(nsColor: NSColor(name: nil) { appearance in
		appearance.isDark
		? NSColor.black.withAlphaComponent(0.34)
		: NSColor(hex: 0x1C1917).withAlphaComponent(0.06)
	})
	/// Single muted teal accent: light #2B5F54 / dark #5BB8A3
	static let accent = adaptive(light: 0x2B5F54, dark: 0x5BB8A3)
	/// Soft accent background for badges, labels, and subtle glows
	static let accentSoft = Color(nsColor: NSColor(name: nil) { appearance in
		appearance.isDark
		? NSColor(hex: 0x5BB8A3).withAlphaComponent(0.14)
		: NSColor(hex: 0x2B5F54).withAlphaComponent(0.10)
	})
	/// Status: healthy = accent color
	static let statusOk = accent
	/// Status: unmounted or off: light #CBC7BE / dark #4E4B45
	static let statusOff = adaptive(light: 0xCBC7BE, dark: 0x4E4B45)
	/// Status: differs from disk (soft amber): light #B45309 / dark #E5A038
	static let statusWarn = adaptive(light: 0xB45309, dark: 0xE5A038)
	static let statusWarnSoft = Color(nsColor: NSColor(name: nil) { appearance in
		appearance.isDark
		? NSColor(hex: 0xE5A038).withAlphaComponent(0.14)
		: NSColor(hex: 0xB45309).withAlphaComponent(0.10)
	})
	/// Warm antique gold for the star (instead of saturated yellow)
	static let starGold = adaptive(light: 0xA16207, dark: 0xEAB308)
	static let starGoldSoft = Color(nsColor: NSColor(name: nil) { appearance in
		appearance.isDark
		? NSColor(hex: 0xEAB308).withAlphaComponent(0.14)
		: NSColor(hex: 0xB47812).withAlphaComponent(0.11)
	})
	/// Soft cinnabar destructive color (instead of harsh red)
	static let destructive = adaptive(light: 0xB42318, dark: 0xE06C65)

	// MARK: Metrics
	static let cardPadding: CGFloat = 15
	static let cardRadius: CGFloat = 11
	static let mountRowHeight: CGFloat = 26
	static let gridSpacing: CGFloat = 16

	/// Adaptive color with one hex value for light and dark appearances.
	private static func adaptive(light: UInt32, dark: UInt32) -> Color {
		Color(nsColor: NSColor(name: nil) { appearance in
			NSColor(hex: appearance.isDark ? dark : light)
		})
	}
}

private extension NSAppearance {
	var isDark: Bool {
		bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
	}
}

private extension NSColor {
	convenience init(hex: UInt32) {
		self.init(
			srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
			green: CGFloat((hex >> 8) & 0xFF) / 255,
			blue: CGFloat(hex & 0xFF) / 255,
			alpha: 1
		)
	}
}

// MARK: - Warm paper canvas with subtle grain

struct PaperCanvasBackground: View {
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		ZStack {
			ConsoleTheme.pageBackground
			RadialGradient(
				colors: [
					ConsoleTheme.accent.opacity(colorScheme == .dark ? 0.07 : 0.055),
					.clear,
				],
				center: UnitPoint(x: 0.88, y: 0.04),
				startRadius: 20,
				endRadius: 520
			)
			// Faint deterministic paper fibers, rasterized once and cached without ongoing animation cost
			Canvas(opaque: false, rendersAsynchronously: true) { context, size in
				let step: CGFloat = 24
				let speckColor = colorScheme == .dark
				? Color.white.opacity(0.022)
				: Color.black.opacity(0.024)
				let cols = Int(size.width / step) + 1
				let rows = Int(size.height / step) + 1
				for row in 0..<rows {
					for col in 0..<cols {
						let hash = ((row &* 73856093) ^ (col &* 19349663)) & 0xFF
						if hash < 84 {
							let dx = CGFloat(hash % 17)
							let dy = CGFloat((hash / 7) % 19)
							let x = CGFloat(col) * step + dx
							let y = CGFloat(row) * step + dy
							let dot = CGRect(x: x, y: y, width: 1.1, height: 1.1)
							context.fill(Path(ellipseIn: dot), with: .color(speckColor))
						}
					}
				}
			}
			.allowsHitTesting(false)
		}
		.ignoresSafeArea()
	}
}

// MARK: - Paper card with subtle shadow depth and optional lift on hover

private struct PaperCardModifier: ViewModifier {
	let interactive: Bool
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var isHovered = false

	func body(content: Content) -> some View {
		let lifted = interactive && isHovered
		content
			.padding(ConsoleTheme.cardPadding)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(ConsoleTheme.cardBackground)
			.clipShape(RoundedRectangle(cornerRadius: ConsoleTheme.cardRadius, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: ConsoleTheme.cardRadius, style: .continuous)
					.stroke(lifted ? ConsoleTheme.cardHoverBorder : ConsoleTheme.cardBorder, lineWidth: 1)
			)
			.shadow(
				color: ConsoleTheme.cardShadow.opacity(lifted ? 1.45 : 1.0),
				radius: lifted ? 11 : 6,
				x: 0,
				y: lifted ? 5 : 2
			)
			.shadow(
				color: ConsoleTheme.cardShadow.opacity(0.6),
				radius: 1.5,
				x: 0,
				y: 1
			)
			.offset(y: (lifted && !reduceMotion) ? -1.5 : 0)
			.onHover { hovering in
				guard interactive else { return }
				if reduceMotion {
					isHovered = hovering
				} else {
					withAnimation(.easeOut(duration: 0.16)) {
						isHovered = hovering
					}
				}
			}
	}
}

extension View {
	/// Warm paper canvas background with soft teal light and faint paper grain.
	func paperCanvas() -> some View {
		background(PaperCanvasBackground())
	}

	/// Raised paper card: padding, surface, continuous corners, fine border, and subtle shadow; interactive cards can lift on hover.
	func paperCard(interactive: Bool = false) -> some View {
		modifier(PaperCardModifier(interactive: interactive))
	}
}

// MARK: - Mount status indicator (single spring ripple, no idle animation cost)

struct MountStatusDot: View {
	let status: MountStatus
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var pulseActive = false
	@State private var previousStatus: MountStatus?
	@State private var pulseTaskID = 0

	var body: some View {
		ZStack {
			if status == .mounted {
				Circle()
					.fill(ConsoleTheme.statusOk.opacity(0.18))
					.frame(width: 13, height: 13)
				if pulseActive && !reduceMotion {
					Circle()
						.stroke(ConsoleTheme.statusOk.opacity(0.65), lineWidth: 1.2)
						.frame(width: 10, height: 10)
						.scaleEffect(pulseActive ? 2.1 : 0.8)
						.opacity(pulseActive ? 0 : 0.8)
				}
			} else if status == .diverged {
				Circle()
					.stroke(ConsoleTheme.statusWarn.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
					.frame(width: 13, height: 13)
			}
			Circle()
				.fill(dotColor)
				.frame(width: 7.5, height: 7.5)
		}
		.frame(width: 14, height: 14)
		.task(id: status) {
			pulseTaskID += 1
			let currentPulseTaskID = pulseTaskID
			let oldStatus = previousStatus
			previousStatus = status

			guard let oldStatus,
				  status == .mounted,
				  oldStatus != .mounted,
				  !reduceMotion else {
				pulseActive = false
				return
			}

			withAnimation(.easeOut(duration: 0.5)) {
				pulseActive = true
			}
			do {
				try await Task.sleep(for: .milliseconds(540))
			} catch {
				// A status change cancels this task; the next task owns the pulse state.
			}
			guard pulseTaskID == currentPulseTaskID else { return }
			pulseActive = false
		}
	}

	private var dotColor: Color {
		switch status {
		case .mounted: ConsoleTheme.statusOk
		case .diverged: ConsoleTheme.statusWarn
		case .unmounted: ConsoleTheme.statusOff
		}
	}
}

// MARK: - Letterpress label badge (native configuration vs symlink)

struct RouteStampBadge: View {
	let isNative: Bool

	var body: some View {
		Text(verbatim: isNative ? "NATIVE" : "LINK")
			.font(.system(size: 9.5, weight: .semibold, design: .monospaced))
			.tracking(0.5)
			.foregroundStyle(isNative ? ConsoleTheme.accent : Color.secondary)
			.padding(.horizontal, 5)
			.padding(.vertical, 1.5)
			.background(
				RoundedRectangle(cornerRadius: 4, style: .continuous)
					.fill(isNative ? ConsoleTheme.accentSoft : ConsoleTheme.wellBackground)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 4, style: .continuous)
					.stroke(
						isNative ? ConsoleTheme.accent.opacity(0.28) : ConsoleTheme.cardBorder,
						lineWidth: 0.75
					)
			)
			.help(
				isNative
				? String(localized: "Loaded natively through this agent's config")
				: String(localized: "Mounted through symlinks in this agent's skills folder")
			)
	}
}

// MARK: - Bookplate top accent stripe

struct BookplateTopRule: View {
	var body: some View {
		LinearGradient(
			colors: [
				ConsoleTheme.accent,
				ConsoleTheme.accent.opacity(0.22),
				.clear,
			],
			startPoint: .leading,
			endPoint: .trailing
		)
		.frame(height: 2)
	}
}

// MARK: - Smooth copy button interaction (icon changes to a teal checkmark)

struct TactileCopyButton: View {
	let label: String
	let valueToCopy: String
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var copied = false

	var body: some View {
		Button {
			NSPasteboard.general.clearContents()
			NSPasteboard.general.setString(valueToCopy, forType: .string)
			if reduceMotion {
				copied = true
			} else {
				withAnimation(.spring(duration: 0.25)) {
					copied = true
				}
			}
			Task { @MainActor in
				try? await Task.sleep(for: .milliseconds(1250))
				if reduceMotion {
					copied = false
				} else {
					withAnimation(.easeOut(duration: 0.2)) {
						copied = false
					}
				}
			}
		} label: {
			Label(label, systemImage: copied ? "checkmark" : "doc.on.doc")
				.contentTransition(.symbolEffect(.replace))
				.foregroundStyle(copied ? ConsoleTheme.accent : Color.secondary)
		}
		.buttonStyle(.bordered)
		.controlSize(.small)
	}
}
