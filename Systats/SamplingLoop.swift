/// A missing reading clears its metric only when that metric was requested.
struct SamplingSchedule {
	private var deadlines: [Metric: ContinuousClock.Instant] = [:]
	private var previousCPU: CPUTicks?
	private(set) var snapshot = Snapshot.unavailable

	var nextRead: ContinuousClock.Instant? { deadlines.values.min() }

	mutating func update(visible: Set<Metric>, at now: ContinuousClock.Instant) {
		deadlines = deadlines.filter { visible.contains($0.key) }
		for metric in visible where deadlines[metric] == nil {
			deadlines[metric] = now
		}
		if !visible.contains(.cpu) {
			previousCPU = nil
			snapshot.cpu = nil
		}
		if !visible.contains(.ram) { snapshot.ram = nil }
		if !visible.contains(.ssd) { snapshot.ssd = nil }
	}

	func due(at now: ContinuousClock.Instant) -> Set<Metric> {
		Set(deadlines.compactMap { $0.value <= now ? $0.key : nil })
	}

	mutating func record(_ readings: Readings, for metrics: Set<Metric>, at now: ContinuousClock.Instant) {
		if metrics.contains(.cpu) {
			snapshot.cpu = nil
			if let previousCPU, let ticks = readings.ticks {
				snapshot.cpu = Usage.cpu(from: previousCPU, to: ticks)
			}
			previousCPU = readings.ticks
		}
		if metrics.contains(.ram) { snapshot.ram = readings.ram }
		if metrics.contains(.ssd) {
			snapshot.ssd = readings.ssd
			deadlines[.ssd] = now + .seconds(60)
		}

		// Keep CPU and RAM on one wakeup even when enabled at different times. A CPU read
		// always starts a full interval, so RAM moves to it rather than cutting it short.
		if metrics.contains(.cpu) || metrics.contains(.ram) {
			let pendingCPU = metrics.contains(.cpu) ? nil : deadlines[.cpu]
			let next = pendingCPU ?? now + .seconds(2)
			for metric in [Metric.cpu, .ram] where deadlines[metric] != nil {
				deadlines[metric] = next
			}
		}
	}
}

@MainActor
final class SamplingLoop {
	private let model: AppModel
	private let read: @MainActor (Set<Metric>) async -> Readings
	private var schedule = SamplingSchedule()
	private var loop: Task<Void, Never>?

	convenience init(model: AppModel) {
		let sampler = SystemSampler()
		self.init(model: model) { await sampler.read($0) }
	}

	init(model: AppModel, read: @escaping @MainActor (Set<Metric>) async -> Readings) {
		self.model = model
		self.read = read
	}

	func update(visible: Set<Metric>) {
		let previous = loop
		previous?.cancel()
		schedule.update(visible: visible, at: .now)
		model.snapshot = schedule.snapshot
		guard schedule.nextRead != nil else { return }

		loop = Task { [weak self] in
			// A cancelled read can still be in flight. Wait before starting another.
			await previous?.value
			guard !Task.isCancelled else { return }
			await self?.run()
		}
	}

	private func run() async {
		while !Task.isCancelled, let deadline = schedule.nextRead {
			let now = ContinuousClock.now
			if deadline > now {
				try? await Task.sleep(until: deadline, tolerance: .milliseconds(200), clock: .continuous)
				continue
			}
			let due = schedule.due(at: now)
			let readings = await read(due)
			guard !Task.isCancelled else { return }
			schedule.record(readings, for: due, at: now)
			model.snapshot = schedule.snapshot
		}
	}
}
