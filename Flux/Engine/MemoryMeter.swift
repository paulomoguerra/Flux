import Darwin
import Foundation

/// Measures what the models really occupy. Ollama's own report leaves out most of a llama.cpp runner.
enum MemoryMeter {
    /// Resident memory of every Ollama model runner, in bytes.
    static func modelRunners() async -> Int64 {
        guard let result = try? await ProcessRunner.run("/bin/ps", ["-axo", "rss=,command="], timeout: 5) else { return 0 }
        var kilobytes: Int64 = 0
        for line in result.stdout.split(separator: "\n") where line.contains("llama-server") || line.contains("ollama runner") {
            if let rss = line.split(separator: " ", omittingEmptySubsequences: true).first.flatMap({ Int64($0) }) {
                kilobytes += rss
            }
        }
        return kilobytes * 1024
    }

    /// Memory charged to Flux itself, which is where the speech models live.
    static func ownFootprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }
}
