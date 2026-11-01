import Testing

struct CPUUsageTests {
	@Test func busyShareOfDelta() {
		let old = CPUTicks(user: 100, system: 50, idle: 800, nice: 50)
		let new = CPUTicks(user: 130, system: 60, idle: 850, nice: 60)
		// busy delta 30 + 10 + 10 = 50, idle delta 50
		#expect(Usage.cpu(from: old, to: new) == 0.5)
	}

	@Test func zeroDeltaIsUnavailable() {
		let ticks = CPUTicks(user: 1, system: 2, idle: 3, nice: 4)
		#expect(Usage.cpu(from: ticks, to: ticks) == nil)
	}

	@Test func fullyIdleAndFullyBusy() {
		let old = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
		#expect(Usage.cpu(from: old, to: CPUTicks(user: 0, system: 0, idle: 10, nice: 0)) == 0)
		#expect(Usage.cpu(from: old, to: CPUTicks(user: 5, system: 5, idle: 0, nice: 0)) == 1)
	}

	@Test func counterWrap() {
		let old = CPUTicks(user: .max - 9, system: 0, idle: .max - 9, nice: 0)
		let new = CPUTicks(user: 10, system: 0, idle: 10, nice: 0)
		// 20 busy ticks and 20 idle ticks across the wrap
		#expect(Usage.cpu(from: old, to: new) == 0.5)
	}
}

struct MemoryUsageTests {
	@Test func appWiredAndCompressedPages() {
		let pages = MemoryPages(internalPages: 600, purgeable: 100, wired: 200, compressor: 100)
		// (600 - 100 + 200 + 100) pages * 1024 bytes over 1600 pages of RAM
		#expect(Usage.memory(pages, pageSize: 1024, physicalMemory: 1600 * 1024) == 0.5)
	}

	@Test func purgeableExceedingInternalCountsAsZeroAppMemory() {
		let pages = MemoryPages(internalPages: 50, purgeable: 100, wired: 400, compressor: 0)
		#expect(Usage.memory(pages, pageSize: 1, physicalMemory: 1000) == 0.4)
	}

	@Test func zeroDenominators() {
		let pages = MemoryPages(internalPages: 1, purgeable: 0, wired: 1, compressor: 1)
		#expect(Usage.memory(pages, pageSize: 0, physicalMemory: 1000) == nil)
		#expect(Usage.memory(pages, pageSize: 4096, physicalMemory: 0) == nil)
	}

	@Test func clampedAndOverflowSafe() {
		let pages = MemoryPages(internalPages: 10, purgeable: 0, wired: 10, compressor: 10)
		#expect(Usage.memory(pages, pageSize: 1, physicalMemory: 10) == 1)
		let huge = MemoryPages(internalPages: .max, purgeable: 0, wired: 0, compressor: 0)
		#expect(Usage.memory(huge, pageSize: 16384, physicalMemory: 1000) == nil)
	}
}

struct DiskUsageTests {
	@Test func usedShare() {
		#expect(Usage.disk(total: 1000, available: 250) == 0.75)
		#expect(Usage.disk(total: 1000, available: 1000) == 0)
		#expect(Usage.disk(total: 1000, available: 0) == 1)
	}

	@Test func invalidTotals() {
		#expect(Usage.disk(total: nil, available: 10) == nil)
		#expect(Usage.disk(total: 100, available: nil) == nil)
		#expect(Usage.disk(total: 0, available: 0) == nil)
		#expect(Usage.disk(total: -5, available: 0) == nil)
		#expect(Usage.disk(total: 100, available: -1) == nil)
		#expect(Usage.disk(total: 100, available: 101) == nil)
	}
}

struct SamplerTests {
	@Test func firstSampleHasNoCPUAndSecondDoes() async throws {
		let sampler = SystemSampler()
		let first = await sampler.sample(includeDisk: true)
		#expect(first.cpu == nil)
		#expect(first.ram != nil)
		#expect(first.ssd != nil)
		try await Task.sleep(for: .milliseconds(300))
		let second = await sampler.sample(includeDisk: false)
		#expect(second.cpu != nil)
		#expect(second.ssd == first.ssd)
		await sampler.resetCPUBaseline()
		#expect(await sampler.sample(includeDisk: false).cpu == nil)
	}
}
