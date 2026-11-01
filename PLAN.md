Systats is a small native macOS app that displays system usage in one menu bar item:

```text
CPU 12%   RAM 48%   SSD 63%
```

The initial version targets macOS 14 or later. SSD usage means space used on the startup disk. These are proposed defaults for implementation.

Clicking the readout opens a menu with Settings and Quit. Settings contains three rows in display order:

```text
Show    Metric    Move
[x]     CPU       ↑ ↓
[x]     RAM       ↑ ↓
[x]     SSD       ↑ ↓
```

All metrics start enabled, ordered CPU, RAM, SSD. Toggle changes and moves apply immediately and persist across launches. Disabled metrics keep their position. Disable move buttons at the first and last rows as appropriate. If every metric is hidden, display a small Systats icon so the menu remains accessible.

Use whole percentages, system styling, and monospaced digits. Reserve enough width for each percentage to avoid movement as values change. Give the readout and controls descriptive accessibility labels. The app has no Dock icon or main window.

The implementation uses Swift, SwiftUI, and Apple's system APIs, with no external dependencies. One SwiftUI `MenuBarExtra` owns the combined readout, and a Settings scene owns the controls. Set `LSUIElement` for menu bar operation. Apple's [MenuBarExtra documentation](https://developer.apple.com/documentation/swiftui/menubarextra) describes this app structure.

Metric definitions and refresh rates are explicit:

| Metric | Meaning | Refresh |
| --- | --- | --- |
| CPU | Busy share of total CPU capacity across all cores, from 0% to 100%. Compute differences between consecutive aggregate busy and total tick counters. | 2 seconds |
| RAM | Estimated physical memory used by apps, wired memory, and compressed memory, divided by installed RAM. Exclude reclaimable file cache and swap. | 2 seconds |
| SSD | Startup data volume used space divided by total capacity, using total minus available bytes. | 60 seconds |

Keep Mach counter handling inside the sampler. For RAM, validate an estimate based on non-purgeable internal pages, wired pages, and physical compressor pages against Activity Monitor. Do not count the uncompressed size of compressed pages. Apple's [VM statistics definitions](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/vm_statistics.h) describe those counters. Exact Activity Monitor parity is not an acceptance requirement, but unexplained large differences need investigation.

Use Foundation's [volume capacity keys](https://developer.apple.com/documentation/foundation/urlresourcekey/volumeavailablecapacitykey) for storage. Resolve the startup data volume explicitly. APFS shared capacity and purgeable space can produce differences from Finder's available-space display. Describe this as volume space used, without claiming to measure physical SSD writes or wear.

Use one sequential sampling loop owned by the app, independent of menu and settings visibility. Read system statistics off the main actor and publish display state on the main actor. Pause during system sleep and when all metrics are hidden. Resume with a new CPU baseline and fresh RAM/storage readings. Show `--` for an unavailable reading, including CPU before its second sample. Retain storage values between scheduled reads, but replace them with `--` if the next scheduled read fails.

Four source files are enough:

| Proposed file | Responsibility |
| --- | --- |
| `SystatsApp.swift` | App lifetime, menu bar label, Settings and Quit actions, sampling schedule. |
| `AppModel.swift` | Observable readings, ordered preferences, display formatting, persistence. |
| `SystemSampler.swift` | System API calls, CPU baseline, metric calculations. |
| `SettingsView.swift` | Visibility checkboxes and move buttons. |

The UI calls `model.setEnabled(false, for: .ram)` and `model.move(.ssd, by: -1)`. It reads `model.statusTitle` and the ordered preferences. The proposed types are:

```swift
enum Metric: String, Codable, CaseIterable { case cpu, ram, ssd }
struct MetricPreference: Codable {
	let metric: Metric
	var enabled: Bool
}
struct Snapshot {
	let cpu: Double?
	let ram: Double?
	let ssd: Double?
}
// @MainActor AppModel owns preferences, snapshot, and derived statusTitle.
// SystemSampler actor owns sample(includeDisk:) and resetCPUBaseline().
// sample retains the last disk result when a disk read is not due.
```

Store one ordered array of preferences in `UserDefaults`. Each metric appears exactly once. Validate saved data on load, removing duplicates and unknown entries and restoring missing metrics. The display filters this array by visibility, so hiding a metric never destroys its order.

Build in this order:

1. Create the macOS app target with a static menu bar readout, Settings, and Quit. Verify Settings opens reliably without a Dock icon.
2. Add visibility, ordering, persistence, and the all-hidden icon. Verify these behaviors before connecting live readings.
3. Add the sampler, percentage calculations, refresh schedule, and sleep/wake behavior.
4. Check the app on a real Mac. Compare CPU and RAM with Activity Monitor over matching sampling intervals. Check disk capacity against the same volume and capacity definition.
5. Build a Release `.app`. Include privacy manifest reasons for displaying disk space and storing app preferences, following Apple's [required-reason API documentation](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype). Signing and notarization belong to a later distribution step if sharing outside the development machine is wanted.

Completion requires all six metric orders and all eight visibility combinations to work, including after relaunch. Check sleep/wake, failed reads, light and dark appearance, keyboard access, and label width. Add small calculation checks for CPU deltas and zero denominators, RAM page accounting, and invalid storage totals. Measure the app's own resource use at idle and under load. It must not accumulate tasks, memory, or timers, or prevent sleep.

The SwiftUI design is the selected base because it hides menu and settings lifecycle behind the smallest native structure. The AppKit alternative contributes stable-width labels and stopping polling when all metrics are hidden. Direct `NSStatusItem` ownership would add controller and window code without a required benefit. Separate status items would make ordering depend on macOS rather than the app's preferences.

Keep the first version limited to these features. Charts, history, alerts, network statistics, additional drives, themes, and launch at login can wait for a specific need.
