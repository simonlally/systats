import Foundation
import Testing

@MainActor
struct AppModelTests {
	let suiteName = "SystatsTests.\(UUID().uuidString)"

	private func makeDefaults() -> UserDefaults {
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return defaults
	}

	private let sample = Snapshot(cpu: 0.12, ram: 0.48, ssd: 0.634)

	@Test func defaults() {
		let model = AppModel(defaults: makeDefaults())
		#expect(model.preferences == AppModel.defaultPreferences)
		model.snapshot = sample
		#expect(model.statusTitle == "CPU 12%   RAM 48%   SSD 63%")
	}

	@Test func unavailableReadings() {
		let model = AppModel(defaults: makeDefaults())
		#expect(model.statusTitle == "CPU --   RAM --   SSD --")
		#expect(model.accessibilityLabel.contains("CPU usage unavailable"))
	}

	@Test(arguments: 0..<8)
	func everyVisibilityCombinationSurvivesRelaunch(mask: Int) {
		let defaults = makeDefaults()
		let model = AppModel(defaults: defaults)
		let enabled = Metric.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
		for metric in Metric.allCases {
			model.setEnabled(enabled.contains(metric), for: metric)
		}

		let relaunched = AppModel(defaults: defaults)
		relaunched.snapshot = sample
		#expect(relaunched.visibleMetrics == enabled)
		#expect(relaunched.preferences.map(\.metric) == Metric.allCases)
		#expect(relaunched.hasVisibleMetrics == !enabled.isEmpty)
		let expected = enabled.map { "\($0.title) \(AppModel.format(sample.value(for: $0)))" }.joined(separator: "   ")
		#expect(relaunched.statusTitle == expected)
	}

	@Test(arguments: permutations(Metric.allCases))
	func everyOrderReachableByMovesSurvivesRelaunch(order: [Metric]) {
		let defaults = makeDefaults()
		let model = AppModel(defaults: defaults)
		// Selection sort using single-step moves, the way the Settings buttons do it.
		for (target, metric) in order.enumerated() {
			while let index = model.preferences.firstIndex(where: { $0.metric == metric }), index > target {
				model.move(metric, by: -1)
			}
		}
		#expect(model.preferences.map(\.metric) == order)

		let relaunched = AppModel(defaults: defaults)
		#expect(relaunched.preferences.map(\.metric) == order)
		#expect(relaunched.visibleMetrics == order)
	}

	@Test func hidingKeepsPosition() {
		let model = AppModel(defaults: makeDefaults())
		model.move(.ssd, by: -2)
		model.setEnabled(false, for: .ssd)
		model.setEnabled(true, for: .ssd)
		#expect(model.preferences.map(\.metric) == [.ssd, .cpu, .ram])
	}

	@Test func moveBounds() {
		let model = AppModel(defaults: makeDefaults())
		#expect(!model.canMove(.cpu, by: -1))
		#expect(model.canMove(.cpu, by: 1))
		#expect(!model.canMove(.ssd, by: 1))
		#expect(!model.canMove(.ram, by: 0))
		model.move(.cpu, by: -1)
		model.move(.ssd, by: 1)
		#expect(model.preferences.map(\.metric) == [.cpu, .ram, .ssd])
	}

	@Test func visibilityCallbackFiresOnlyOnChange() {
		let model = AppModel(defaults: makeDefaults())
		var calls = 0
		model.onVisibilityChange = { calls += 1 }
		model.setEnabled(true, for: .cpu)
		model.setEnabled(false, for: .cpu)
		model.move(.ram, by: 1)
		#expect(calls == 1)
	}

	@Test func formatting() {
		#expect(AppModel.format(nil) == "--")
		#expect(AppModel.format(.nan) == "--")
		#expect(AppModel.format(0) == "0%")
		#expect(AppModel.format(0.005) == "1%")
		#expect(AppModel.format(0.994) == "99%")
		#expect(AppModel.format(1) == "100%")
		#expect(AppModel.format(1.4) == "100%")
		#expect(AppModel.format(-0.2) == "0%")
	}
}

struct PreferenceValidationTests {
	private func decode(_ json: String) -> [MetricPreference] {
		AppModel.decodePreferences(Data(json.utf8))
	}

	@Test func missingOrCorruptDataGivesDefaults() {
		#expect(AppModel.decodePreferences(nil) == AppModel.defaultPreferences)
		#expect(decode("not json") == AppModel.defaultPreferences)
		#expect(decode(#"{"metric":"cpu"}"#) == AppModel.defaultPreferences)
		#expect(decode("[]") == AppModel.defaultPreferences)
	}

	@Test func removesDuplicatesAndUnknownsAndRestoresMissing() {
		let prefs = decode("""
		[{"metric":"ssd","enabled":false},{"metric":"gpu","enabled":true},
		 {"metric":"ssd","enabled":true},42,{"enabled":false},{"metric":"cpu","enabled":false}]
		""")
		#expect(prefs == [
			MetricPreference(metric: .ssd, enabled: false),
			MetricPreference(metric: .cpu, enabled: false),
			MetricPreference(metric: .ram, enabled: true),
		])
	}

	@Test func roundTripsEncodedPreferences() throws {
		let prefs = [
			MetricPreference(metric: .ram, enabled: false),
			MetricPreference(metric: .ssd, enabled: true),
			MetricPreference(metric: .cpu, enabled: true),
		]
		#expect(AppModel.decodePreferences(try JSONEncoder().encode(prefs)) == prefs)
	}
}

func permutations<T>(_ items: [T]) -> [[T]] {
	guard items.count > 1 else { return [items] }
	return items.indices.flatMap { index in
		var rest = items
		let first = rest.remove(at: index)
		return permutations(rest).map { [first] + $0 }
	}
}
