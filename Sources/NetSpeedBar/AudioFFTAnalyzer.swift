import Foundation
import Accelerate
import QuartzCore

/// 音频频谱分析器：使用 Accelerate/vDSP 进行 Hann 加窗、FFT 计算、对数分频与物理时间自适应 Attack/Release 包络平滑
final class AudioFFTAnalyzer: @unchecked Sendable {

    static let fftSize = 2048
    private let log2n: vDSP_Length
    private let fft: vDSP.FFT<DSPSplitComplex>

    private var sampleRate: Double = 48000.0
    private var window: [Float]
    private var inputBuffer: [Float]
    private var windowedBuffer: [Float]
    private var realBuffer: [Float]
    private var imagBuffer: [Float]
    private var magnitudes: [Float]
    private var smoothedValues: [Float] = []
    private var currentBandCount: Int = 24

    // 自动增益状态与物理时间基准
    private var peakTracker: Float = 0.6
    private var lastProcessTime: Double = 0
    /// 当前输入是否低于静音门限且所有频段已归零（用于静音期降频探测）
    private(set) var isSilent: Bool = true
    private var allZero: Bool = true

    init() {
        let size = Self.fftSize
        self.log2n = vDSP_Length(log2(Double(size)))
        guard let fftInstance = vDSP.FFT(log2n: log2n, radix: .radix2, ofType: DSPSplitComplex.self) else {
            fatalError("Could not initialize vDSP.FFT")
        }
        self.fft = fftInstance

        // 初始化 Hann 窗
        var win = [Float](repeating: 0, count: size)
        vDSP_hann_window(&win, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        self.window = win

        self.inputBuffer = [Float](repeating: 0, count: size)
        self.windowedBuffer = [Float](repeating: 0, count: size)
        self.realBuffer = [Float](repeating: 0, count: size / 2)
        self.imagBuffer = [Float](repeating: 0, count: size / 2)
        self.magnitudes = [Float](repeating: 0, count: size / 2)
        self.smoothedValues = [Float](repeating: 0, count: 24)
    }

    func setSampleRate(_ rate: Double) {
        if rate > 8000.0 && rate < 384000.0 {
            self.sampleRate = rate
        }
    }

    /// 分析环形缓冲区中的最新数据，输出指定数量频段的 [0.0...1.0] 归一化能量值
    func process(
        ringBuffer: AudioRingBuffer,
        bandCount: Int,
        sensitivity: Double = 1.2,
        autoGain: Bool = true
    ) -> [Float] {
        if currentBandCount != bandCount {
            currentBandCount = bandCount
            smoothedValues = [Float](repeating: 0, count: bandCount)
            allZero = true
        }

        // 计算物理时间增量 dt，并以 30 FPS (0.0333s) 为基准时间常数进行物理自适应归一化
        let now = CACurrentMediaTime()
        let dt = lastProcessTime > 0 ? max(0.005, min(0.1, now - lastProcessTime)) : (1.0 / 30.0)
        lastProcessTime = now
        let timeRatio = Float(dt / (1.0 / 30.0))

        let size = Self.fftSize
        let halfSize = size / 2

        guard ringBuffer.readLatest(count: size, into: &inputBuffer) else {
            return decayValues(timeRatio: timeRatio)
        }

        // 计算 RMS 检查静音门限（数字微弱静音）
        var rms: Float = 0
        vDSP_rmsqv(inputBuffer, 1, &rms, vDSP_Length(size))
        if rms < 0.00003 {
            return decayValues(timeRatio: timeRatio)
        }
        isSilent = false
        allZero = false

        // 应用加窗: windowedBuffer = inputBuffer * window
        vDSP_vmul(inputBuffer, 1, window, 1, &windowedBuffer, 1, vDSP_Length(size))

        // 拆分为实部与虚部进行频域转换
        realBuffer.withUnsafeMutableBufferPointer { realBP in
            imagBuffer.withUnsafeMutableBufferPointer { imagBP in
                var split = DSPSplitComplex(realp: realBP.baseAddress!, imagp: imagBP.baseAddress!)

                windowedBuffer.withUnsafeBytes { rawBP in
                    let complexPtr = rawBP.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complexPtr.baseAddress!, 2, &split, 1, vDSP_Length(halfSize))
                }

                fft.forward(input: split, output: &split)
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(halfSize))
            }
        }

        // 计算幅度（开方）
        var count = Int32(halfSize)
        vvsqrtf(&magnitudes, magnitudes, &count)

        // 归一化缩放：FFT 幅度需除以一半点数
        var scale = 2.0 / Float(size)
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(halfSize))

        // 对数分频提取能量（含粉红噪声高频倾斜补偿与 Peak 混合）
        let rawBands = computeLogBands(bandCount: bandCount, halfSize: halfSize)

        // 自动增益与灵敏度缩放（时间常数与刷新率解耦）
        let currentPeak = rawBands.max() ?? 0.005
        if autoGain {
            if currentPeak > peakTracker {
                let attackWeight = 1.0 - pow(0.35, timeRatio)
                peakTracker = peakTracker * (1.0 - attackWeight) + currentPeak * attackWeight
            } else {
                let agcDecay = pow(0.992, timeRatio)
                peakTracker = max(0.015, peakTracker * agcDecay + currentPeak * (1.0 - agcDecay))
            }
        } else {
            peakTracker = 0.5
        }

        let gainFactor = autoGain ? (1.0 / max(0.02, peakTracker)) : 1.0
        let effectiveSensitivity = Float(sensitivity) * gainFactor

        // 应用工业标准分贝压缩、伽马对比度与物理时间自适应下落（PPM 弹跳动力学）
        let floorDB: Float = -38.0
        let releaseRetention = pow(0.74, timeRatio)
        let releaseAlpha = 1.0 - releaseRetention

        for i in 0..<bandCount {
            let boosted = rawBands[i] * effectiveSensitivity
            let db = 20.0 * log10(max(1e-4, boosted))
            let linNorm = min(1.0, max(0.0, (db - floorDB) / (-floorDB)))
            // 伽马对比度增强：压低背景延音/混响底噪，强力放大鼓点拍子的落差
            let norm = pow(linNorm, 1.6)

            let oldVal = smoothedValues[i]
            if norm > oldVal {
                // Attack: 零延迟瞬态直达（打击乐鼓点瞬间顶峰）
                smoothedValues[i] = norm
            } else {
                // Release: 物理时间自适应衰减下落（无论 30 还是 60 FPS 耗时均严格一致）
                smoothedValues[i] = oldVal * releaseRetention + norm * releaseAlpha
            }

            if smoothedValues[i] < 0.005 {
                smoothedValues[i] = 0.0
            }
        }

        return smoothedValues
    }

    /// 对各频段进行衰减（当没有音频或静音时，自适应物理时间）
    private func decayValues(timeRatio: Float) -> [Float] {
        isSilent = true
        if allZero { return smoothedValues }
        let silentRetention = pow(0.72, timeRatio)
        var anyNonZero = false
        for i in 0..<smoothedValues.count {
            let v = smoothedValues[i] * silentRetention
            if v < 0.005 {
                smoothedValues[i] = 0.0
            } else {
                smoothedValues[i] = v
                anyNonZero = true
            }
        }
        allZero = !anyNonZero
        return smoothedValues
    }

    /// 根据人耳听感对数分频（55 Hz - 16,000 Hz）
    /// 包含业界通用的：
    /// 1. 过滤 50Hz 以下次低频嗡鸣，使低频精准对齐底鼓（Kick Drum 60-120Hz）
    /// 2. 75% Peak + 25% Mean 混合检测（捕捉瞬时打击乐高频）
    /// 3. +3.8 dB / Octave 粉红噪声倾斜斜率补偿（Tilt EQ）
    private func computeLogBands(bandCount: Int, halfSize: Int) -> [Float] {
        var bands = [Float](repeating: 0, count: bandCount)
        let minFreq = 55.0
        let maxFreq = min(sampleRate * 0.48, 16000.0)
        let binWidth = sampleRate / Double(Self.fftSize)

        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)
        let logStep = (logMax - logMin) / Double(bandCount)

        for i in 0..<bandCount {
            let fStart = pow(10.0, logMin + Double(i) * logStep)
            let fEnd = pow(10.0, logMin + Double(i + 1) * logStep)

            let binStart = max(1, min(halfSize - 1, Int(floor(fStart / binWidth))))
            let binEnd = max(binStart + 1, min(halfSize, Int(ceil(fEnd / binWidth))))

            var peak: Float = 0
            var sum: Float = 0
            var count: Float = 0
            for b in binStart..<binEnd {
                let m = magnitudes[b]
                if m > peak { peak = m }
                sum += m
                count += 1
            }

            let avg = count > 0 ? (sum / count) : 0
            // 75% 峰值 + 25% 均值混合检测
            let rawVal = peak * 0.75 + avg * 0.25

            // 高频粉红噪声斜率补偿（+3.8 dB / Octave 从 100 Hz 顺滑平缓抬升）
            let centerFreq = sqrt(fStart * fEnd)
            let octaves = max(0.0, log2(centerFreq / 100.0))
            let tiltDB = octaves * 3.8
            let tiltGain = Float(pow(10.0, tiltDB / 20.0))

            bands[i] = rawVal * tiltGain
        }

        return bands
    }
}
