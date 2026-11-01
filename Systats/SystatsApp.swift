import AppKit
import SwiftUI

@main
struct SystatsApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

	var body: some Scene {
		MenuBarExtra {
			MenuContent()
		} label: {
			StatusLabel(model: appDelegate.model)
		}

		Settings {
			SettingsView(model: appDelegate.model)
		}
	}
}

private struct MenuContent: View {
	@Environment(\.openSettings) private var openSettings

	var body: some View {
		Button("Settings…") {
			// An accessory app must activate itself or the window opens behind other apps.
			NSApp.activate()
			openSettings()
		}
		.keyboardShortcut(",")

		Divider()

		Button("Quit Systats") {
			NSApp.terminate(nil)
		}
		.keyboardShortcut("q")
	}
}

private struct StatusLabel: View {
	let model: AppModel

	var body: some View {
		if model.hasVisibleMetrics {
			Image(nsImage: StatusImage.render(model.statusItems))
				.accessibilityLabel(model.accessibilityLabel)
		} else {
			Image(systemName: "gauge.with.dots.needle.50percent")
				.accessibilityLabel("Systats")
		}
	}
}

/// Draws the readout as a template image: each metric is a fixed-width column with
/// the percentage on top and a small label underneath. A menu bar `Text` label
/// ignores font and frame modifiers, so it can't hold a stable width or stack lines.
private enum StatusImage {
	private static var valueFont: NSFont { NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium) }
	private static var titleFont: NSFont { NSFont.systemFont(ofSize: 8.5, weight: .semibold) }
	private static let columnGap: CGFloat = 7
	private static let lineGap: CGFloat = 2
	private static let height: CGFloat = 20

	static func render(_ items: [(title: String, value: String)]) -> NSImage {
		let columnWidth = ceil(max(
			width("100%", valueFont),
			width("--", valueFont),
			items.map { width($0.title, titleFont) }.max() ?? 0
		))
		let imageWidth = CGFloat(items.count) * columnWidth + CGFloat(max(items.count - 1, 0)) * columnGap

		// Lay out by cap height so the two lines sit tightly and centered vertically.
		let stackHeight = titleFont.capHeight + lineGap + valueFont.capHeight
		let titleBaseline = ((height - stackHeight) / 2).rounded()
		let valueBaseline = titleBaseline + titleFont.capHeight + lineGap

		let image = NSImage(size: NSSize(width: imageWidth, height: height), flipped: false) { _ in
			for (index, item) in items.enumerated() {
				let left = CGFloat(index) * (columnWidth + columnGap)
				draw(item.value, valueFont, centeredIn: left, width: columnWidth, baseline: valueBaseline)
				draw(item.title, titleFont, centeredIn: left, width: columnWidth, baseline: titleBaseline)
			}
			return true
		}
		image.isTemplate = true
		return image
	}

	private static func width(_ string: String, _ font: NSFont) -> CGFloat {
		(string as NSString).size(withAttributes: [.font: font]).width
	}

	private static func draw(_ string: String, _ font: NSFont, centeredIn left: CGFloat, width: CGFloat, baseline: CGFloat) {
		let x = left + (width - self.width(string, font)) / 2
		// draw(at:) takes the bottom of the line box; the descender is negative.
		(string as NSString).draw(
			at: NSPoint(x: x, y: baseline + font.descender),
			withAttributes: [.font: font, .foregroundColor: NSColor.black]
		)
	}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
	let model = AppModel()
	private let sampler = SystemSampler()
	private var loop: Task<Void, Never>?
	private var stoppedLoop: Task<Void, Never>?
	private var isAsleep = false

	private static let interval = Duration.seconds(2)
	private static let diskInterval = Duration.seconds(60)

	func applicationDidFinishLaunching(_ notification: Notification) {
		let center = NSWorkspace.shared.notificationCenter
		center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
		center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
		model.onVisibilityChange = { [weak self] in self?.updateSampling() }
		updateSampling()
	}

	@objc private func willSleep() {
		isAsleep = true
		updateSampling()
	}

	@objc private func didWake() {
		isAsleep = false
		updateSampling()
	}

	/// Runs one loop while awake with something to show, otherwise stops it.
	private func updateSampling() {
		let shouldRun = !isAsleep && model.hasVisibleMetrics
		if shouldRun, loop == nil {
			// Wait for a cancelled loop to finish so samples never interleave.
			let previous = stoppedLoop
			stoppedLoop = nil
			loop = Task { [weak self] in
				await previous?.value
				await self?.run()
			}
		} else if !shouldRun, let running = loop {
			running.cancel()
			stoppedLoop = running
			loop = nil
			model.snapshot = .unavailable
		}
	}

	private func run() async {
		await sampler.resetCPUBaseline()
		let clock = ContinuousClock()
		var nextDiskRead = clock.now
		while !Task.isCancelled {
			let includeDisk = clock.now >= nextDiskRead
			if includeDisk {
				nextDiskRead = clock.now + Self.diskInterval
			}
			let snapshot = await sampler.sample(includeDisk: includeDisk)
			guard !Task.isCancelled else { return }
			model.snapshot = snapshot
			try? await Task.sleep(for: Self.interval, tolerance: .milliseconds(200), clock: clock)
		}
	}
}
