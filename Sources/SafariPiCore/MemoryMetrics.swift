import Darwin
import Foundation

public struct ProcessMemorySnapshot: Equatable, Sendable {
    /// Physical memory footprint reported by Mach (`phys_footprint`), matching macOS Activity Monitor.
    public let physicalFootprintBytes: UInt64
    /// Resident set size (`resident_size`) for reference only (includes shared pages).
    public let residentBytes: UInt64

    public init(physicalFootprintBytes: UInt64, residentBytes: UInt64) {
        self.physicalFootprintBytes = physicalFootprintBytes
        self.residentBytes = residentBytes
    }

    public var physicalFootprintMB: Double {
        Double(physicalFootprintBytes) / (1024.0 * 1024.0)
    }

    public var residentMB: Double {
        Double(residentBytes) / (1024.0 * 1024.0)
    }

    public var formattedPhysicalFootprint: String {
        String(format: "%.1f MB", physicalFootprintMB)
    }
}

public enum MemoryMetrics {
    public static func currentProcess() -> ProcessMemorySnapshot? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)

        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            return nil
        }

        return ProcessMemorySnapshot(
            physicalFootprintBytes: UInt64(info.phys_footprint),
            residentBytes: UInt64(info.resident_size)
        )
    }
}
