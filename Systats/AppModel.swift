import Foundation
import Observation

enum Metric: String, Codable, CaseIterable, Identifiable, Sendable {
	case cpu, ram, ssd

	var id: Self { self }

	var title: String { rawValue.uppercased() }

	var spokenName: String {
		switch self {
		case .cpu: "CPU usage"
		case .ram: "Memory used"
		case .ssd: "Startup disk space used"
		}
	}
}

struct MetricPreference: Codable, Equatable, Sendable {
	let metric: Metric
	var enabled: Bool
}

struct Snapshot: Equatable, Sendable {
	var cpu: Double?
	var ram: Double?
	var ssd: Double?

	static let unavailable = Snapshot(cpu: nil, ram: nil, ssd: nil)

	func value(for metric: Metric) -> Double? {
		switch metric {
		case .cpu: cpu
		case .ram: ram
		case .ssd: ssd
		}
	}
}

struct StatusItem: Equatable, Sendable {
	let metric: Metric
	let percent: Int?

	init(_ metric: Metric, fraction: Double?) {
		self.metric = metric
		if let fraction, fraction.isFinite {
			percent = Int((min(max(fraction, 0), 1) * 100).rounded())
		} else {
			percent = nil
		}
	}

	var title: String { metric.title }
	var value: String { percent.map { "\($0)%" } ?? "--" }
	var accessibilityLabel: String {
		let reading = percent.map { "\($0) percent" } ?? "unavailable"
		return "\(metric.spokenName) \(reading)"
	}
}

@MainActor
@Observable
final class AppModel {
	static let defaultsKey = "metricPreferences"
	nonisolated static let defaultPreferences = Metric.allCases.map { MetricPreference(metric: $0, enabled: true) }

	private(set) var preferences: [MetricPreference]
	private(set) var statusItems: [StatusItem] = []
	@ObservationIgnored var snapshot = Snapshot.unavailable {
		didSet { updateStatus() }
	}

	/// Called after visibility changes so the owner can pause or resume sampling.
	@ObservationIgnored var onVisibilityChange: (() -> Void)?
	@ObservationIgnored private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		preferences = Self.decodePreferences(defaults.data(forKey: Self.defaultsKey))
		updateStatus()
	}

	var visibleMetrics: [Metric] {
		preferences.filter(\.enabled).map(\.metric)
	}

	private func updateStatus() {
		let items = visibleMetrics.map { StatusItem($0, fraction: snapshot.value(for: $0)) }
		if items != statusItems { statusItems = items }
	}

	var accessibilityLabel: String {
		statusItems.isEmpty ? "Systats" : statusItems.map(\.accessibilityLabel).joined(separator: ", ")
	}

	func isEnabled(_ metric: Metric) -> Bool {
		preferences.first { $0.metric == metric }?.enabled ?? false
	}

	func setEnabled(_ enabled: Bool, for metric: Metric) {
		guard let index = preferences.firstIndex(where: { $0.metric == metric }),
		      preferences[index].enabled != enabled else { return }
		preferences[index].enabled = enabled
		updateStatus()
		save()
		onVisibilityChange?()
	}

	func canMove(_ metric: Metric, by offset: Int) -> Bool {
		guard let index = preferences.firstIndex(where: { $0.metric == metric }) else { return false }
		return offset != 0 && preferences.indices.contains(index + offset)
	}

	func move(_ metric: Metric, by offset: Int) {
		guard canMove(metric, by: offset),
		      let index = preferences.firstIndex(where: { $0.metric == metric }) else { return }
		let preference = preferences.remove(at: index)
		preferences.insert(preference, at: index + offset)
		updateStatus()
		save()
	}

	// MARK: Persistence

	private func save() {
		if let data = try? JSONEncoder().encode(preferences) {
			defaults.set(data, forKey: Self.defaultsKey)
		}
	}

	/// Accepts any saved data: drops unknown and duplicate entries, then appends missing metrics.
	nonisolated static func decodePreferences(_ data: Data?) -> [MetricPreference] {
		let entries = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [Any] ?? []
		var result: [MetricPreference] = []
		for case let entry as [String: Any] in entries {
			guard let raw = entry["metric"] as? String,
			      let metric = Metric(rawValue: raw),
			      !result.contains(where: { $0.metric == metric }) else { continue }
			result.append(MetricPreference(metric: metric, enabled: entry["enabled"] as? Bool ?? true))
		}
		for metric in Metric.allCases where !result.contains(where: { $0.metric == metric }) {
			result.append(MetricPreference(metric: metric, enabled: true))
		}
		return result
	}
}
