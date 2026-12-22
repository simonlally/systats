import Foundation
import Testing

struct SamplingScheduleTests {
	let start = ContinuousClock.now
	let all = Set(Metric.allCases)
	let first = Readings(ticks: CPUTicks(user: 10, system: 0, idle: 90, nice: 0), ram: 0.4, ssd: 0.6)
	let second = Readings(ticks: CPUTicks(user: 30, system: 0, idle: 170, nice: 0), ram: 0.5)

	@Test(arguments: 0..<8)
	func onlyVisibleMetricsAreScheduled(mask: Int) {
		var schedule = SamplingSchedule()
		let visible = Set(Metric.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
		schedule.update(visible: visible, at: start)
		#expect(schedule.due(at: start) == visible)
		schedule.record(first, for: visible, at: start)
		let fast = visible.subtracting([.ssd])
		#expect(schedule.due(at: start + .seconds(2)) == fast)
		#expect(schedule.due(at: start + .seconds(59)) == fast)
		#expect(schedule.due(at: start + .seconds(60)) == visible)
		if visible.isEmpty {
			#expect(schedule.nextRead == nil)
		} else {
			#expect(schedule.nextRead == start + .seconds(fast.isEmpty ? 60 : 2))
		}
	}

	@Test func changingVisibilityKeepsOtherReadingsAndDeadlines() {
		var schedule = SamplingSchedule()
		schedule.update(visible: all, at: start)
		schedule.record(first, for: all, at: start)
		schedule.update(visible: [.cpu, .ssd], at: start + .seconds(1))
		#expect(schedule.nextRead == start + .seconds(2))
		schedule.record(second, for: [.cpu], at: start + .seconds(2))
		#expect(schedule.snapshot == Snapshot(cpu: 0.2, ram: nil, ssd: 0.6))
		schedule.update(visible: [.ssd], at: start + .seconds(3))
		#expect(schedule.nextRead == start + .seconds(60))
		let resume = start + .seconds(10)
		schedule.update(visible: all, at: resume)
		#expect(schedule.due(at: resume) == [.cpu, .ram])
		schedule.record(first, for: [.cpu, .ram], at: resume)
		#expect(schedule.snapshot == Snapshot(cpu: nil, ram: 0.4, ssd: 0.6))
	}

	@Test func enablingRAMKeepsTheNextCPUDeadline() {
		var schedule = SamplingSchedule()
		schedule.update(visible: [.cpu], at: start)
		schedule.record(first, for: [.cpu], at: start)
		let toggle = start + .seconds(1)
		schedule.update(visible: [.cpu, .ram], at: toggle)
		#expect(schedule.due(at: toggle) == [.ram])
		schedule.record(Readings(ram: 0.4), for: [.ram], at: toggle)
		let next = start + .seconds(2)
		#expect(schedule.nextRead == next)
		#expect(schedule.due(at: next) == [.cpu, .ram])
		schedule.record(second, for: [.cpu, .ram], at: next)
		#expect(schedule.snapshot == Snapshot(cpu: 0.2, ram: 0.5, ssd: nil))
	}

	@Test func enablingCPUStartsAFullInterval() {
		var schedule = SamplingSchedule()
		schedule.update(visible: [.ram], at: start)
		schedule.record(first, for: [.ram], at: start)
		let toggle = start + .milliseconds(1900)
		schedule.update(visible: [.cpu, .ram], at: toggle)
		#expect(schedule.due(at: toggle) == [.cpu])
		schedule.record(first, for: [.cpu], at: toggle)
		#expect(schedule.due(at: start + .seconds(2)).isEmpty)
		let next = toggle + .seconds(2)
		#expect(schedule.nextRead == next)
		#expect(schedule.due(at: next) == [.cpu, .ram])
		schedule.record(second, for: [.cpu, .ram], at: next)
		#expect(schedule.snapshot == Snapshot(cpu: 0.2, ram: 0.5, ssd: nil))
	}

	@Test func wakingStartsFresh() {
		var schedule = SamplingSchedule()
		schedule.update(visible: all, at: start)
		schedule.record(first, for: all, at: start)
		schedule.record(second, for: [.cpu, .ram], at: start + .seconds(2))
		schedule.update(visible: [], at: start + .seconds(3))
		#expect(schedule.nextRead == nil)
		#expect(schedule.snapshot == .unavailable)
		let wake = start + .seconds(5)
		schedule.update(visible: all, at: wake)
		#expect(schedule.due(at: wake) == all)
		schedule.record(first, for: all, at: wake)
		#expect(schedule.snapshot == Snapshot(cpu: nil, ram: 0.4, ssd: 0.6))
		schedule.record(second, for: [.cpu, .ram], at: wake + .seconds(2))
		#expect(schedule.snapshot.cpu == 0.2)
	}

	@Test func failedReadsClearValuesAndRecoverOnSchedule() {
		var schedule = SamplingSchedule()
		schedule.update(visible: all, at: start)
		schedule.record(first, for: all, at: start)
		schedule.record(second, for: [.cpu, .ram], at: start + .seconds(2))
		schedule.record(Readings(), for: all, at: start + .seconds(60))
		#expect(schedule.snapshot == .unavailable)
		schedule.record(first, for: [.cpu, .ram], at: start + .seconds(62))
		#expect(schedule.snapshot == Snapshot(cpu: nil, ram: 0.4, ssd: nil))
		schedule.record(second, for: [.cpu, .ram], at: start + .seconds(64))
		#expect(schedule.snapshot == Snapshot(cpu: 0.2, ram: 0.5, ssd: nil))
		#expect(!schedule.due(at: start + .seconds(119)).contains(.ssd))
		#expect(schedule.due(at: start + .seconds(120)).contains(.ssd))
		schedule.record(first, for: all, at: start + .seconds(120))
		#expect(schedule.snapshot.ssd == 0.6)
	}
}

@MainActor
struct SamplingLoopTests {
	@Test(.timeLimit(.minutes(1)))
	func rapidChangesDiscardCancelledReadAndSerializeRestarts() async throws {
		let model = AppModel(defaults: UserDefaults(suiteName: "SystatsTests.\(UUID())")!)
		let (requests, sender) = AsyncStream.makeStream(of: Set<Metric>.self)
		var iterator = requests.makeAsyncIterator()
		var pending: CheckedContinuation<Readings, Never>?
		var active = 0
		let loop = SamplingLoop(model: model) { metrics in
			active += 1
			defer { active -= 1 }
			#expect(active == 1)
			sender.yield(metrics)
			if metrics == [.ram] {
				return await withCheckedContinuation { pending = $0 }
			}
			#expect(model.snapshot == .unavailable)
			return Readings(ssd: 0.6)
		}
		defer {
			loop.update(visible: [])
			sender.finish()
		}
		loop.update(visible: [.ram])
		#expect(await iterator.next() == [.ram])
		let inFlight = try #require(pending)
		for _ in 0..<10 {
			loop.update(visible: [])
			loop.update(visible: [.cpu])
		}
		loop.update(visible: [.ssd])
		inFlight.resume(returning: Readings(ram: 0.9))
		#expect(await iterator.next() == [.ssd])
		#expect(model.snapshot == Snapshot(cpu: nil, ram: nil, ssd: 0.6))
		loop.update(visible: [])
		#expect(model.snapshot == .unavailable)
	}
}
