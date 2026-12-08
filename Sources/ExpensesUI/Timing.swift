import Darwin
import Foundation
import StoreKit

/// How long the app's work took on this device and how much memory it holds: Settings shows it
/// outside App Store installs, so a long history can be measured on a phone without Instruments.
public struct Timing: Equatable, Sendable {
  public var launch: Duration?
  public var read: Duration?
  public var overview: Duration?

  public init() {}

  /// "launch 0.07 s · read 7.0 s · overview 0.7 s · 1.2 GB in memory".
  public var text: String {
    let parts = [("launch", launch), ("read", read), ("overview", overview)].compactMap { label, duration in
      duration.map { "\(label) \(Self.seconds($0))" }
    }
    let memory = Self.footprint().map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .memory) + " in memory" }
    return (parts + [memory].compactMap { $0 }).joined(separator: " · ")
  }

  static func seconds(_ duration: Duration) -> String {
    let value = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    return String(format: value < 1 ? "%.2f s" : "%.1f s", value)
  }

  /// What the system counts against the app (Xcode's memory gauge, the jetsam limit).
  static func footprint() -> UInt64? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : nil
  }

  /// Not installed from the App Store (TestFlight, Ad Hoc, a direct Mac build): the developer
  /// extras show (20 years of sample data, these figures).
  static func isDeveloperBuild() async -> Bool {
    #if os(macOS) && !APPSTORE
    return true
    #else
    guard let result = try? await AppTransaction.shared, case .verified(let transaction) = result else { return true }
    return transaction.environment != .production
    #endif
  }
}
