import Foundation
import os

/// 单生产者单消费者 (SPSC) 环形音频缓冲区，专为低延迟音频输入设计。
/// 在 CoreAudio 实时回调线程中写入，在 DSP 队列线程中读取，确保无内存分配、无阻塞。
final class AudioRingBuffer: @unchecked Sendable {

    private let capacity: Int
    private let mask: Int
    private let buffer: UnsafeMutablePointer<Float>
    private var writeHead: Int = 0
    private var lock = os_unfair_lock()

    init(capacity: Int = 16384) {
        var cap = 1
        while cap < capacity { cap <<= 1 }
        self.capacity = cap
        self.mask = cap - 1
        self.buffer = .allocate(capacity: cap)
        self.buffer.initialize(repeating: 0, count: cap)
    }

    deinit {
        buffer.deinitialize(count: capacity)
        buffer.deallocate()
    }

    /// 在音频线程中调用：追加单声道 PCM 样本。内部不分配任何堆内存。
    func write(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        os_unfair_lock_lock(&lock)
        let w = writeHead
        for i in 0..<count {
            buffer[(w + i) & mask] = samples[i]
        }
        writeHead = (w + count) & 0x3FFF_FFFF
        os_unfair_lock_unlock(&lock)
    }

    /// 在 DSP 线程中调用：读取最近的 count 个样本到目标切片中。
    func readLatest(count: Int, into output: inout [Float]) -> Bool {
        guard count <= capacity, output.count >= count else { return false }
        os_unfair_lock_lock(&lock)
        let w = writeHead
        let start = w - count
        for i in 0..<count {
            let idx = (start + i) & mask
            output[i] = buffer[idx]
        }
        os_unfair_lock_unlock(&lock)
        return true
    }

    /// 清空缓冲区
    func reset() {
        os_unfair_lock_lock(&lock)
        buffer.initialize(repeating: 0, count: capacity)
        writeHead = 0
        os_unfair_lock_unlock(&lock)
    }
}
