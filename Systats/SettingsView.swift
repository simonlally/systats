import SwiftUI

struct SettingsView: View {
	let model: AppModel

	var body: some View {
		Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
			GridRow {
				Text("Show")
				Text("Metric")
				Text("Move")
			}
			.font(.subheadline)
			.foregroundStyle(.secondary)
			.accessibilityAddTraits(.isHeader)

			Divider()

			ForEach(model.preferences, id: \.metric) { preference in
				row(for: preference.metric)
			}
		}
		.padding(20)
		.fixedSize()
	}

	private func row(for metric: Metric) -> some View {
		GridRow {
			Toggle(isOn: Binding(
				get: { model.isEnabled(metric) },
				set: { model.setEnabled($0, for: metric) }
			)) {
				Text("Show \(metric.title)")
			}
			.toggleStyle(.checkbox)
			.labelsHidden()
			.gridColumnAlignment(.center)

			Text(metric.title)
				.monospaced()
				.accessibilityHidden(true)

			HStack(spacing: 4) {
				moveButton(metric, by: -1, symbol: "arrow.up", direction: "up")
				moveButton(metric, by: 1, symbol: "arrow.down", direction: "down")
			}
		}
	}

	private func moveButton(_ metric: Metric, by offset: Int, symbol: String, direction: String) -> some View {
		Button {
			model.move(metric, by: offset)
		} label: {
			Image(systemName: symbol)
				.frame(width: 14)
		}
		.disabled(!model.canMove(metric, by: offset))
		.help("Move \(metric.title) \(direction)")
		.accessibilityLabel("Move \(metric.title) \(direction)")
	}
}
