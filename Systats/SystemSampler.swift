import Darwin
import Foundation

/// Aggregate CPU tick counters across all cores, as reported by `HOST_CPU_LOAD_INFO`.
struct CPUTicks: Equatable, Sendable {
	let user: UInt32
	let system: UInt32
	let idle: UInt32
	let nice: UInt32
}

/// Page counts from `HOST_VM_INFO64` that make up Activity Monitor's "Memory Used".
struct MemoryPages: Equatable, Sendable {
	let internalPages: UInt64
	let purgeable: UInt64
	let wired: UInt64
	let compressor: UInt64
}

enum Usage {
	/// Busy share of all CPU capacity between two samples. Counters are 32-bit and wrap,
	/// so each state's delta uses wrapping subtraction.
	static func cpu(from old: CPUTicks, to new: CPUTicks) -> Double? {
		let user = UInt64(new.user &- old.user)
		let system = UInt64(new.system &- old.system)
		let nice = UInt64(new.nice &- old.nice)
		let idle = UInt64(new.idle &- old.idle)
		let busy = user + system + nice
		let total = busy + idle
		guard total > 0 else { return nil }
		return Double(busy) / Double(total)
	}

	/// App memory (non-purgeable internal pages) + wired + compressor-occupied pages,
	/// divided by installed RAM. File cache and swap are excluded; compressed pages count
	/// at their compressed size.
	static func memory(_ pages: MemoryPages, pageSize: UInt64, physicalMemory: UInt64) -> Double? {
		guard pageSize > 0, physicalMemory > 0 else { return nil }
		let app = pages.internalPages > pages.purgeable ? pages.internalPages - pages.purgeable : 0
		let usedPages = app + pages.wired + pages.compressor
		let (usedBytes, overflow) = usedPages.multipliedReportingOverflow(by: pageSize)
		guard !overflow else { return nil }
		return min(Double(usedBytes) / Double(physicalMemory), 1)
	}

	/// Volume space used: total minus available bytes, divided by total.
	static func disk(total: Int?, available: Int?) -> Double? {
		guard let total, let available, total > 0, available >= 0, available <= total else { return nil }
		return Double(total - available) / Double(total)
	}
}

actor SystemSampler {
	private let host = mach_host_self()
	private let physicalMemory = ProcessInfo.processInfo.physicalMemory
	private var previousCPU: CPUTicks?
	private var lastDisk: Double?

	func resetCPUBaseline() {
		previousCPU = nil
	}

	/// Reads CPU and RAM every call. Disk is read only when `includeDisk` is true;
	/// otherwise the last disk result is returned, and a failed read replaces it with nil.
	func sample(includeDisk: Bool) -> Snapshot {
		let ticks = readCPUTicks()
		var cpu: Double?
		if let previousCPU, let ticks {
			cpu = Usage.cpu(from: previousCPU, to: ticks)
		}
		previousCPU = ticks

		if includeDisk {
			lastDisk = readDisk()
		}
		return Snapshot(cpu: cpu, ram: readMemory(), ssd: lastDisk)
	}

	private func readCPUTicks() -> CPUTicks? {
		var info = host_cpu_load_info()
		var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
		let result = withUnsafeMutablePointer(to: &info) {
			$0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
				host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
			}
		}
		guard result == KERN_SUCCESS else { return nil }
		// Tuple order follows CPU_STATE_USER, CPU_STATE_SYSTEM, CPU_STATE_IDLE, CPU_STATE_NICE.
		let ticks = info.cpu_ticks
		return CPUTicks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
	}

	private func readMemory() -> Double? {
		var stats = vm_statistics64()
		var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
		let result = withUnsafeMutablePointer(to: &stats) {
			$0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
				host_statistics64(host, HOST_VM_INFO64, $0, &count)
			}
		}
		var pageSize: vm_size_t = 0
		guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
		let pages = MemoryPages(
			internalPages: UInt64(stats.internal_page_count),
			purgeable: UInt64(stats.purgeable_count),
			wired: UInt64(stats.wire_count),
			compressor: UInt64(stats.compressor_page_count)
		)
		return Usage.memory(pages, pageSize: UInt64(pageSize), physicalMemory: physicalMemory)
	}

	private func readDisk() -> Double? {
		// A fresh URL each time, because URL caches resource values.
		let values = try? Self.startupDataVolume().resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
		return Usage.disk(total: values?.volumeTotalCapacity, available: values?.volumeAvailableCapacity)
	}

	/// The writable data volume of the startup disk. The sealed system volume at `/`
	/// shares its APFS container, but user data lives on the data volume.
	static func startupDataVolume() -> URL {
		let data = URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true)
		if (try? data.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true {
			return data
		}
		return URL(fileURLWithPath: "/", isDirectory: true)
	}
}
