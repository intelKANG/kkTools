import Foundation
import AppKit
import Darwin
import IOKit
import Combine

// MARK: - Thermal & Fan Models

public enum ThermalSensorGroup: String, Codable, CaseIterable, Sendable {
    case cpu
    case gpu
    case ssd
    case externalDrive
    case soc
    case battery

    public var displayName: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ssd: return "内置硬盘"
        case .externalDrive: return "外置硬盘"
        case .soc: return "电源与主板"
        case .battery: return "电池"
        }
    }
}

public struct ThermalSensorReading: Identifiable, Codable, Equatable, Sendable {
    public var id: String { key }
    public let key: String
    public let label: String
    public let group: ThermalSensorGroup
    public let temperatureC: Double

    public init(key: String, label: String, group: ThermalSensorGroup, temperatureC: Double) {
        self.key = key
        self.label = label
        self.group = group
        self.temperatureC = temperatureC
    }

    public func toDictionary() -> [String: Any] {
        [
            "key": key,
            "label": label,
            "group": group.rawValue,
            "group_label": group.displayName,
            "temperature_c": (temperatureC * 10).rounded() / 10
        ]
    }
}

/// Low-level AppleSMC fan control mode (hardware register).
public enum FanMode: String, Codable, Sendable {
    case auto
    case manual

    public var displayName: String {
        switch self {
        case .auto: return "自动"
        case .manual: return "手动"
        }
    }
}

/// High-level fan control strategy (Smart Quiet 24/7 + iFanControl parity + scheduled rules).
public enum FanControlMode: String, Codable, CaseIterable, Sendable {
    case smartSilent
    case auto
    case constant
    case sensorCurve
    case scheduled

    public var displayName: String {
        switch self {
        case .smartSilent: return "省心托管"
        case .auto: return "系统自动"
        case .constant: return "恒定转速"
        case .sensorCurve: return "温控曲线"
        case .scheduled: return "定时调速"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw.lowercased() {
        case "smartsilent", "smart_silent", "smart":
            self = .smartSilent
        case "auto":
            self = .auto
        case "constant", "manual":
            self = .constant
        case "sensorcurve", "sensor_curve", "curve":
            self = .sensorCurve
        case "scheduled", "schedule":
            self = .scheduled
        default:
            self = FanControlMode(rawValue: raw) ?? .auto
        }
    }
}

public struct FanReading: Identifiable, Codable, Equatable, Sendable {
    public var id: Int { index }
    public let index: Int
    public let name: String
    public let actualRPM: Int
    public let minRPM: Int
    public let maxRPM: Int
    public let targetRPM: Int
    public let rawMode: Int
    public let mode: FanMode
    public let controlMode: FanControlMode
    /// Percentage of usable RPM span (`0...100`).
    public let percentage: Double

    public var rpmPercentage: Int {
        Int(round(percentage))
    }

    public init(
        index: Int,
        actualRPM: Int,
        minRPM: Int,
        maxRPM: Int,
        targetRPM: Int,
        rawMode: Int,
        controlMode: FanControlMode? = nil,
        name: String? = nil
    ) {
        self.index = index
        self.name = name ?? "风扇 #\(index + 1)"
        self.actualRPM = actualRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.targetRPM = targetRPM
        self.rawMode = rawMode
        // Apple Silicon M3/M4 uses mode 0 OR mode 3 for Automatic; mode 1 is Manual
        let hardwareMode: FanMode = (rawMode == 1) ? .manual : .auto
        self.mode = hardwareMode
        self.controlMode = controlMode ?? (hardwareMode == .manual ? .constant : .auto)

        let span = max(1, maxRPM - minRPM)
        let pct = (Double(actualRPM - minRPM) / Double(span)) * 100.0
        self.percentage = min(max(0.0, pct), 100.0)
    }

    public func withControlMode(_ newMode: FanControlMode, totalFanCount: Int) -> FanReading {
        let label: String
        if totalFanCount == 2 {
            label = (index == 0) ? "左侧风扇" : "右侧风扇"
        } else {
            label = "风扇 #\(index + 1)"
        }
        return FanReading(
            index: index,
            actualRPM: actualRPM,
            minRPM: minRPM,
            maxRPM: maxRPM,
            targetRPM: targetRPM,
            rawMode: rawMode,
            controlMode: newMode,
            name: label
        )
    }

    public func toDictionary() -> [String: Any] {
        [
            "index": index,
            "name": name,
            "actual_rpm": actualRPM,
            "min_rpm": minRPM,
            "max_rpm": maxRPM,
            "target_rpm": targetRPM,
            "percentage": (percentage * 10).rounded() / 10,
            "raw_mode": rawMode,
            "mode": mode.rawValue,
            "control_mode": controlMode.rawValue
        ]
    }
}

public enum FanPreset: String, Codable, CaseIterable, Sendable {
    case smartSilent
    case auto
    case quiet
    case balanced
    case cool
    case max
    case constant
    case sensorCurve

    /// Backward-compatible alias for `.constant`.
    public static var custom: FanPreset { .constant }

    public var displayName: String {
        switch self {
        case .smartSilent: return "省心"
        case .auto: return "系统自动"
        case .quiet: return "静音"
        case .balanced: return "均衡"
        case .cool: return "强冷"
        case .max: return "满速"
        case .constant: return "恒定转速"
        case .sensorCurve: return "温控曲线"
        }
    }

    /// Relative speed fraction (`0.0...1.0`) for fixed presets, or `nil` for smart/auto/constant/curve.
    public var speedFraction: Double? {
        switch self {
        case .quiet: return 0.25
        case .balanced: return 0.50
        case .cool: return 0.80
        case .max: return 1.00
        case .smartSilent, .auto, .constant, .sensorCurve: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        let lowered = raw.lowercased()
        if lowered == "custom" {
            self = .constant
        } else if lowered == "smart" || lowered == "smartsilent" || lowered == "smart_silent" {
            self = .smartSilent
        } else if let parsed = FanPreset(rawValue: raw) {
            self = parsed
        } else {
            self = .auto
        }
    }
}

// MARK: - Sensor-Based Dynamic Temperature Curve

public enum FanCurveSensor: String, Codable, CaseIterable, Hashable, Sendable {
    case compositePackage
    case cpuAvg
    case cpuMax
    case gpu
    case ssd
    case externalDriveMax
    case soc
    case hottest
    case customKey

    public var displayName: String {
        switch self {
        case .compositePackage: return "SoC 综合热负荷 (推荐)"
        case .cpuAvg: return "CPU 均温"
        case .cpuMax: return "CPU 最高温"
        case .gpu: return "GPU 温度"
        case .ssd: return "内置 SSD"
        case .externalDriveMax: return "外置硬盘最高温"
        case .soc: return "SoC / 电源主板"
        case .hottest: return "全局最高温"
        case .customKey: return "指定传感器"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw.lowercased() {
        case "compositepackage", "composite_package", "composite":
            self = .compositePackage
        default:
            self = FanCurveSensor(rawValue: raw) ?? .compositePackage
        }
    }
}

public struct FanCurvePoint: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var tempC: Double
    public var rpm: Int

    public init(id: UUID = UUID(), tempC: Double, rpm: Int) {
        self.id = id
        self.tempC = tempC
        self.rpm = rpm
    }

    public func toDictionary() -> [String: Any] {
        [
            "temp_c": (tempC * 10).rounded() / 10,
            "rpm": rpm
        ]
    }
}

public struct CurveEvaluationResult: Equatable, Sendable {
    public let shouldUpdate: Bool
    public let targetRPM: Int
    public let effectiveTempC: Double
    public let reason: String

    public init(shouldUpdate: Bool, targetRPM: Int, effectiveTempC: Double, reason: String) {
        self.shouldUpdate = shouldUpdate
        self.targetRPM = targetRPM
        self.effectiveTempC = effectiveTempC
        self.reason = reason
    }
}

public struct FanCurveConfig: Codable, Equatable, Sendable {
    public var sensor: FanCurveSensor
    public var customSensorKey: String?
    public var startTempC: Double
    public var maxTempC: Double
    public var minRPM: Int
    public var maxRPM: Int
    public var hysteresisC: Double
    public var customPoints: [FanCurvePoint]
    /// Optional iFanControl-style minimum safety floor RPM while curve mode is active.
    public var safetyFloorRPM: Int?
    /// When `true` and `>= 3` points exist, uses Fritsch-Butland Monotone Cubic Hermite (PCHIP) S-curve interpolation (exact match between visual curve & RPM math, zero overshoot).
    public var smoothCurve: Bool

    public init(
        sensor: FanCurveSensor = .cpuAvg,
        customSensorKey: String? = nil,
        startTempC: Double = 50.0,
        maxTempC: Double = 85.0,
        minRPM: Int = 1200,
        maxRPM: Int = 4900,
        hysteresisC: Double = 2.0,
        customPoints: [FanCurvePoint] = [],
        safetyFloorRPM: Int? = nil,
        smoothCurve: Bool = false
    ) {
        self.sensor = sensor
        self.customSensorKey = customSensorKey
        self.startTempC = min(max(20.0, startTempC), 100.0)
        self.maxTempC = min(max(self.startTempC + 5.0, maxTempC), 105.0)
        self.minRPM = max(0, minRPM)
        self.maxRPM = max(self.minRPM, maxRPM)
        self.hysteresisC = min(max(0.5, hysteresisC), 10.0)
        self.customPoints = customPoints.sorted { $0.tempC < $1.tempC }
        self.safetyFloorRPM = safetyFloorRPM.map { max(0, $0) }
        self.smoothCurve = smoothCurve
    }

    private enum CodingKeys: String, CodingKey {
        case sensor, customSensorKey, startTempC, maxTempC, minRPM, maxRPM, hysteresisC, customPoints, safetyFloorRPM, smoothCurve
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let sensor = (try? c.decode(FanCurveSensor.self, forKey: .sensor)) ?? .compositePackage
        let customSensorKey = try? c.decodeIfPresent(String.self, forKey: .customSensorKey)
        let startTempC = (try? c.decode(Double.self, forKey: .startTempC)) ?? 50.0
        let maxTempC = (try? c.decode(Double.self, forKey: .maxTempC)) ?? 85.0
        let minRPM = (try? c.decode(Int.self, forKey: .minRPM)) ?? 1200
        let maxRPM = (try? c.decode(Int.self, forKey: .maxRPM)) ?? 4900
        let hysteresisC = (try? c.decode(Double.self, forKey: .hysteresisC)) ?? 2.0
        let customPoints = (try? c.decode([FanCurvePoint].self, forKey: .customPoints)) ?? []
        let safetyFloorRPM = try? c.decodeIfPresent(Int.self, forKey: .safetyFloorRPM)
        let smoothCurve = (try? c.decode(Bool.self, forKey: .smoothCurve)) ?? false
        self.init(
            sensor: sensor,
            customSensorKey: customSensorKey,
            startTempC: startTempC,
            maxTempC: maxTempC,
            minRPM: minRPM,
            maxRPM: maxRPM,
            hysteresisC: hysteresisC,
            customPoints: customPoints,
            safetyFloorRPM: safetyFloorRPM,
            smoothCurve: smoothCurve
        )
    }

    // MARK: - 5-Point Built-in Curve Templates (Smart Quiet 24/7 + iFanControl Parity)

    /// Zero-config 24/7 Apple Silicon desktop profile: whisper-inaudible `1100 RPM` up to `64 °C` sustained composite temp, smooth S-curve glide `68–88 °C`, strong cooling near ceiling.
    public static let smartSilentPreset = FanCurveConfig(
        sensor: .compositePackage,
        startTempC: 25,
        maxTempC: 94,
        minRPM: 1100,
        maxRPM: 4500,
        hysteresisC: 2.5,
        customPoints: [
            FanCurvePoint(tempC: 25, rpm: 1100),
            FanCurvePoint(tempC: 64, rpm: 1100),
            FanCurvePoint(tempC: 72, rpm: 1450),
            FanCurvePoint(tempC: 82, rpm: 2550),
            FanCurvePoint(tempC: 94, rpm: 4500)
        ],
        smoothCurve: true
    )

    public static let balancedPreset = FanCurveConfig(
        sensor: .compositePackage,
        startTempC: 25,
        maxTempC: 92,
        minRPM: 1150,
        maxRPM: 4700,
        hysteresisC: 2.5,
        customPoints: [
            FanCurvePoint(tempC: 25, rpm: 1150),
            FanCurvePoint(tempC: 55, rpm: 1250),
            FanCurvePoint(tempC: 68, rpm: 1850),
            FanCurvePoint(tempC: 80, rpm: 3100),
            FanCurvePoint(tempC: 92, rpm: 4700)
        ],
        smoothCurve: true
    )

    public static let coolingPreset = FanCurveConfig(
        sensor: .compositePackage,
        startTempC: 25,
        maxTempC: 86,
        minRPM: 1500,
        maxRPM: 4900,
        hysteresisC: 2.0,
        customPoints: [
            FanCurvePoint(tempC: 25, rpm: 1500),
            FanCurvePoint(tempC: 48, rpm: 1700),
            FanCurvePoint(tempC: 62, rpm: 2500),
            FanCurvePoint(tempC: 74, rpm: 3700),
            FanCurvePoint(tempC: 86, rpm: 4900)
        ],
        smoothCurve: true
    )

    public static let externalDrivePreset = FanCurveConfig(
        sensor: .externalDriveMax,
        startTempC: 30,
        maxTempC: 64,
        minRPM: 1200,
        maxRPM: 4200,
        hysteresisC: 2.0,
        customPoints: [
            FanCurvePoint(tempC: 30, rpm: 1200),
            FanCurvePoint(tempC: 44, rpm: 1300),
            FanCurvePoint(tempC: 50, rpm: 1900),
            FanCurvePoint(tempC: 57, rpm: 2900),
            FanCurvePoint(tempC: 64, rpm: 4200)
        ],
        smoothCurve: true
    )

    /// Exact `PureMilkchun/iFanControl` `defaultFanCurve(maxRPM:)` 5-point curve scaled by hardware `maxRPM / 4900`.
    public static func iFanDefaultPreset(maxRPM: Int = 4900) -> FanCurveConfig {
        let refMax = 4900.0
        let clampedMax = max(1000, maxRPM)
        func scaled(_ refRPM: Double) -> Int {
            Int((refRPM / refMax * Double(clampedMax)).rounded())
        }
        return FanCurveConfig(
            sensor: .compositePackage,
            startTempC: 20,
            maxTempC: 100,
            minRPM: max(1000, scaled(602)),
            maxRPM: scaled(3504),
            hysteresisC: 2.5,
            customPoints: [
                FanCurvePoint(tempC: 20, rpm: scaled(602)),
                FanCurvePoint(tempC: 41.0, rpm: scaled(695)),
                FanCurvePoint(tempC: 62.6, rpm: scaled(1388)),
                FanCurvePoint(tempC: 84.8, rpm: scaled(2825)),
                FanCurvePoint(tempC: 100, rpm: scaled(3504))
            ],
            smoothCurve: false
        )
    }

    /// Returns normalized, sorted curve points clamped to hardware RPM limits (used for chart rendering & interpolation).
    public func effectivePoints(hardwareMinRPM: Int, hardwareMaxRPM: Int) -> [FanCurvePoint] {
        let hwMin = max(0, hardwareMinRPM)
        let hwMax = max(hwMin, hardwareMaxRPM)
        let floorMin = max(hwMin, safetyFloorRPM ?? hwMin)
        let clampedLow = min(max(minRPM, floorMin), hwMax)
        let clampedHigh = min(max(maxRPM, clampedLow), hwMax)

        if customPoints.count >= 2 {
            let sorted = customPoints.sorted { $0.tempC < $1.tempC }
            return sorted.map { pt in
                let clampedRPM = min(max(pt.rpm, floorMin), hwMax)
                return FanCurvePoint(id: pt.id, tempC: pt.tempC, rpm: clampedRPM)
            }
        }

        let t0 = startTempC
        let t1 = max(startTempC + 1.0, maxTempC)
        return [
            FanCurvePoint(tempC: t0, rpm: clampedLow),
            FanCurvePoint(tempC: t1, rpm: clampedHigh)
        ]
    }

    /// Continuous curve sampler used identically by `Canvas` rendering and `evaluateTargetRPM` (zero visual-vs-math mismatch).
    public func sampleCurveRPM(
        temperatureC: Double,
        hardwareMinRPM: Int,
        hardwareMaxRPM: Int
    ) -> Double {
        let hwMin = max(0, hardwareMinRPM)
        let hwMax = max(hwMin, hardwareMaxRPM)
        let floorMin = max(hwMin, safetyFloorRPM ?? hwMin)
        let pts = effectivePoints(hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        guard let first = pts.first, let last = pts.last else {
            return Double(floorMin)
        }

        if temperatureC <= first.tempC {
            return Double(min(max(first.rpm, floorMin), hwMax))
        }
        if temperatureC >= last.tempC {
            return Double(min(max(last.rpm, floorMin), hwMax))
        }

        // Fritsch-Butland Monotone Cubic Hermite (PCHIP) when smoothCurve == true and >= 3 points
        if smoothCurve && pts.count >= 3 {
            let n = pts.count
            var dx = [Double](repeating: 0, count: n - 1)
            var d = [Double](repeating: 0, count: n - 1)
            for k in 0..<(n - 1) {
                let span = pts[k + 1].tempC - pts[k].tempC
                dx[k] = span
                d[k] = span > 0.0001 ? Double(pts[k + 1].rpm - pts[k].rpm) / span : 0.0
            }

            var m = [Double](repeating: 0, count: n)
            m[0] = d[0]
            m[n - 1] = d[n - 2]
            for k in 1..<(n - 1) {
                if d[k - 1] * d[k] <= 0.0 {
                    m[k] = 0.0
                } else {
                    let w1 = 2.0 * dx[k] + dx[k - 1]
                    let w2 = dx[k] + 2.0 * dx[k - 1]
                    let denom = (w1 / d[k - 1]) + (w2 / d[k])
                    m[k] = abs(denom) > 1e-9 ? (w1 + w2) / denom : 0.0
                }
            }

            for i in 0..<(n - 1) {
                let x0 = pts[i].tempC
                let x1 = pts[i + 1].tempC
                if temperatureC >= x0 && temperatureC <= x1 {
                    let h = dx[i]
                    let y0 = Double(pts[i].rpm)
                    let y1 = Double(pts[i + 1].rpm)
                    guard h > 0.0001 else {
                        return min(max(y1, Double(floorMin)), Double(hwMax))
                    }
                    let s = (temperatureC - x0) / h
                    let s2 = s * s
                    let s3 = s2 * s
                    let h00 = 2.0 * s3 - 3.0 * s2 + 1.0
                    let h10 = s3 - 2.0 * s2 + s
                    let h01 = -2.0 * s3 + 3.0 * s2
                    let h11 = s3 - s2
                    let raw = h00 * y0 + h10 * h * m[i] + h01 * y1 + h11 * h * m[i + 1]
                    let segLow = min(y0, y1)
                    let segHigh = max(y0, y1)
                    let monoClamped = min(max(raw, segLow), segHigh)
                    return min(max(monoClamped, Double(floorMin)), Double(hwMax))
                }
            }
        }

        // Standard deterministic piecewise-linear interpolation
        for i in 0..<(pts.count - 1) {
            let p0 = pts[i]
            let p1 = pts[i + 1]
            if temperatureC >= p0.tempC && temperatureC <= p1.tempC {
                let dt = p1.tempC - p0.tempC
                guard dt > 0.0001 else {
                    return Double(min(max(p1.rpm, floorMin), hwMax))
                }
                let ratio = (temperatureC - p0.tempC) / dt
                let interpolated = Double(p0.rpm) + ratio * Double(p1.rpm - p0.rpm)
                return min(max(interpolated, Double(floorMin)), Double(hwMax))
            }
        }
        return Double(min(max(last.rpm, floorMin), hwMax))
    }

    /// Pure deterministic curve interpolation across curve points, clamped to hardware bounds & safety floor.
    public func evaluateTargetRPM(
        temperatureC: Double,
        hardwareMinRPM: Int,
        hardwareMaxRPM: Int
    ) -> Int {
        let hwMin = max(0, hardwareMinRPM)
        let hwMax = max(hwMin, hardwareMaxRPM)
        let floorMin = max(hwMin, safetyFloorRPM ?? hwMin)
        let sampled = sampleCurveRPM(
            temperatureC: temperatureC,
            hardwareMinRPM: hwMin,
            hardwareMaxRPM: hwMax
        )
        let rounded = Int(round(sampled / 10.0) * 10.0)
        return min(max(rounded, floorMin), hwMax)
    }

    /// Hysteresis + minimum-delta evaluator preventing fan speed hunting.
    /// - Rising temperatures respond immediately when RPM delta >= `minDeltaRPM`.
    /// - Falling temperatures require cooling by at least `hysteresisC` before stepping down.
    public func evaluateWithHysteresis(
        currentTempC: Double,
        lastAppliedTempC: Double?,
        lastAppliedRPM: Int?,
        hardwareMinRPM: Int,
        hardwareMaxRPM: Int,
        minDeltaRPM: Int = 100
    ) -> CurveEvaluationResult {
        let rawRPM = evaluateTargetRPM(
            temperatureC: currentTempC,
            hardwareMinRPM: hardwareMinRPM,
            hardwareMaxRPM: hardwareMaxRPM
        )

        guard let prevTemp = lastAppliedTempC, let prevRPM = lastAppliedRPM else {
            return CurveEvaluationResult(
                shouldUpdate: true,
                targetRPM: rawRPM,
                effectiveTempC: currentTempC,
                reason: "initial"
            )
        }

        let delta = abs(rawRPM - prevRPM)
        let effectiveHyst = max(0.5, hysteresisC)

        if currentTempC >= prevTemp {
            if delta >= minDeltaRPM {
                return CurveEvaluationResult(
                    shouldUpdate: true,
                    targetRPM: rawRPM,
                    effectiveTempC: currentTempC,
                    reason: "temp_rise"
                )
            }
            return CurveEvaluationResult(
                shouldUpdate: false,
                targetRPM: prevRPM,
                effectiveTempC: prevTemp,
                reason: "delta_below_threshold"
            )
        } else {
            let drop = prevTemp - currentTempC
            if drop < effectiveHyst {
                return CurveEvaluationResult(
                    shouldUpdate: false,
                    targetRPM: prevRPM,
                    effectiveTempC: prevTemp,
                    reason: "hysteresis_hold"
                )
            }
            if delta >= minDeltaRPM {
                return CurveEvaluationResult(
                    shouldUpdate: true,
                    targetRPM: rawRPM,
                    effectiveTempC: currentTempC,
                    reason: "temp_drop"
                )
            }
            return CurveEvaluationResult(
                shouldUpdate: false,
                targetRPM: prevRPM,
                effectiveTempC: prevTemp,
                reason: "delta_below_threshold"
            )
        }
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "sensor": sensor.rawValue,
            "sensor_label": sensor.displayName,
            "start_temp_c": (startTempC * 10).rounded() / 10,
            "max_temp_c": (maxTempC * 10).rounded() / 10,
            "min_rpm": minRPM,
            "max_rpm": maxRPM,
            "hysteresis_c": (hysteresisC * 10).rounded() / 10,
            "smooth_curve": smoothCurve,
            "custom_points": customPoints.map { $0.toDictionary() }
        ]
        if let key = customSensorKey, !key.isEmpty {
            dict["custom_sensor_key"] = key
        }
        if let floor = safetyFloorRPM {
            dict["safety_floor_rpm"] = floor
        }
        return dict
    }
}

/// User-savable & renamable curve preset slot (`iFanControl` Preset A / B / C parity).
public struct FanCurvePresetSlot: Identifiable, Codable, Equatable, Sendable {
    public var id: Int
    public var name: String
    public var config: FanCurveConfig

    public init(id: Int, name: String, config: FanCurveConfig) {
        self.id = id
        self.name = name
        self.config = config
    }

    public func toDictionary() -> [String: Any] {
        [
            "id": id,
            "name": name,
            "config": config.toDictionary()
        ]
    }

    public static func defaultSlots() -> [FanCurvePresetSlot] {
        [
            FanCurvePresetSlot(id: 0, name: "日常省心", config: .smartSilentPreset),
            FanCurvePresetSlot(id: 1, name: "均衡散热", config: .balancedPreset),
            FanCurvePresetSlot(id: 2, name: "外置盘联动", config: .externalDrivePreset)
        ]
    }
}

// MARK: - Anti-Hunting Stateful Thermal Control Physics Engine

public struct ThermalControlStepResult: Equatable, Sendable {
    public let shouldWrite: Bool
    public let targetRPM: Int
    public let rawTempC: Double
    public let filteredTempC: Double
    public let smoothedTempC: Double
    public let rawCurveRPM: Int
    public let safetyOverrideActive: Bool
    public let reason: String

    public init(
        shouldWrite: Bool,
        targetRPM: Int,
        rawTempC: Double,
        filteredTempC: Double,
        smoothedTempC: Double,
        rawCurveRPM: Int,
        safetyOverrideActive: Bool,
        reason: String
    ) {
        self.shouldWrite = shouldWrite
        self.targetRPM = targetRPM
        self.rawTempC = rawTempC
        self.filteredTempC = filteredTempC
        self.smoothedTempC = smoothedTempC
        self.rawCurveRPM = rawCurveRPM
        self.safetyOverrideActive = safetyOverrideActive
        self.reason = reason
    }

    public var statusDisplayText: String {
        switch reason {
        case "safety_override":
            return "高温保护满速强冷中"
        case "warmup_hold":
            return "过滤瞬时升温波动 · 维持静音"
        case "ramp_up":
            return "持续负载升温 · 平滑提速中"
        case "cooldown_dwell", "hysteresis_hold":
            return "降温滞回保持 · 防止转速反复"
        case "cool_down":
            return "负载回落 · 缓慢平滑降速中"
        case "user_retarget":
            return "已按新曲线更新目标转速"
        default:
            return "静音稳态巡航中"
        }
    }
}

/// Two-stage anti-hunting thermal controller designed specifically for Apple Silicon (M1–M4) die thermal dynamics:
/// 1. Sliding time-window lower-median pre-filter (`min(rawTempC, lowerMedian)`) + asymmetric EMA (`tauUp` / `tauDown`)
///    rejects 1–6s bursty P-core die spikes while dropping immediately when heat dissipates.
/// 2. Sustained warm-up confirmation (`warmUpConfirmSeconds`) + asymmetric ramp-up / slow cooldown slew-rate caps
///    (`maxRampUpRPMPerSec` / `maxCoolDownRPMPerSec`) + cooldown dwell (`cooldownHoldDuration`) + hysteresis deadband.
public struct ThermalCurveController: Equatable, Sendable {
    private struct TimedSample: Equatable, Sendable {
        let time: Double
        let tempC: Double
    }

    public var spikeWindowSeconds: Double
    public var tauUpSeconds: Double
    public var tauDownSeconds: Double
    public var warmUpConfirmSeconds: Double
    public var cooldownHoldDuration: Double
    public var maxRampUpRPMPerSec: Double
    public var maxCoolDownRPMPerSec: Double
    public var deadbandRPM: Int
    public var safetySustainedSeconds: Double
    public var safetyReleaseMarginC: Double

    private var window: [TimedSample] = []
    public private(set) var elapsedSeconds: Double = 0
    public private(set) var smoothedTempC: Double?
    public private(set) var lastRawTempC: Double?
    public private(set) var lastFilteredTempC: Double?
    public private(set) var appliedRPM: Int?
    public private(set) var anchorSmoothedTempC: Double?
    public private(set) var heatingConfirmSeconds: Double = 0
    public private(set) var cooldownHoldSeconds: Double = 0
    public private(set) var isCoolingDown: Bool = false
    public private(set) var sustainedOverheatSeconds: Double = 0
    public private(set) var safetyOverrideActive: Bool = false

    public static let standard = ThermalCurveController()

    public static let smartSilent = ThermalCurveController(
        spikeWindowSeconds: 4.0,
        tauUpSeconds: 18.0,
        tauDownSeconds: 20.0,
        warmUpConfirmSeconds: 8.0,
        cooldownHoldDuration: 9.0,
        maxRampUpRPMPerSec: 90.0,
        maxCoolDownRPMPerSec: 65.0,
        deadbandRPM: 90,
        safetySustainedSeconds: 6.0,
        safetyReleaseMarginC: ThermalFanModule.safetyReleaseMarginC
    )

    public init(
        spikeWindowSeconds: Double = 3.8,
        tauUpSeconds: Double = 15.0,
        tauDownSeconds: Double = 18.0,
        warmUpConfirmSeconds: Double = 7.5,
        cooldownHoldDuration: Double = 9.0,
        maxRampUpRPMPerSec: Double = 105.0,
        maxCoolDownRPMPerSec: Double = 70.0,
        deadbandRPM: Int = 90,
        safetySustainedSeconds: Double = 6.0,
        safetyReleaseMarginC: Double = ThermalFanModule.safetyReleaseMarginC
    ) {
        self.spikeWindowSeconds = max(1.0, spikeWindowSeconds)
        self.tauUpSeconds = max(2.0, tauUpSeconds)
        self.tauDownSeconds = max(2.0, tauDownSeconds)
        self.warmUpConfirmSeconds = max(0.0, warmUpConfirmSeconds)
        self.cooldownHoldDuration = max(0.0, cooldownHoldDuration)
        self.maxRampUpRPMPerSec = max(20.0, maxRampUpRPMPerSec)
        self.maxCoolDownRPMPerSec = max(20.0, maxCoolDownRPMPerSec)
        self.deadbandRPM = max(20, deadbandRPM)
        self.safetySustainedSeconds = max(1.0, safetySustainedSeconds)
        self.safetyReleaseMarginC = max(1.0, safetyReleaseMarginC)
    }

    public mutating func reset() {
        window.removeAll()
        elapsedSeconds = 0
        smoothedTempC = nil
        lastRawTempC = nil
        lastFilteredTempC = nil
        appliedRPM = nil
        anchorSmoothedTempC = nil
        heatingConfirmSeconds = 0
        cooldownHoldSeconds = 0
        isCoolingDown = false
        sustainedOverheatSeconds = 0
        safetyOverrideActive = false
    }

    /// Updates tuning profile (e.g. switching between `standard` and `smartSilent`) WITHOUT wiping `smoothedTempC` history.
    public mutating func adoptParameters(from template: ThermalCurveController) {
        spikeWindowSeconds = template.spikeWindowSeconds
        tauUpSeconds = template.tauUpSeconds
        tauDownSeconds = template.tauDownSeconds
        warmUpConfirmSeconds = template.warmUpConfirmSeconds
        cooldownHoldDuration = template.cooldownHoldDuration
        maxRampUpRPMPerSec = template.maxRampUpRPMPerSec
        maxCoolDownRPMPerSec = template.maxCoolDownRPMPerSec
        deadbandRPM = template.deadbandRPM
        safetySustainedSeconds = template.safetySustainedSeconds
        safetyReleaseMarginC = template.safetyReleaseMarginC
    }

    /// Called ONLY when the user explicitly edits curve points or switches presets, preserving `smoothedTempC`
    /// while immediately retargeting `appliedRPM` to match the user's new curve at the current smoothed temperature.
    public mutating func retargetForUserEdit(
        config: FanCurveConfig,
        fallbackTempC: Double,
        hardwareMinRPM: Int,
        hardwareMaxRPM: Int
    ) -> ThermalControlStepResult {
        let smooth = smoothedTempC ?? fallbackTempC
        let raw = lastRawTempC ?? fallbackTempC
        let filt = lastFilteredTempC ?? smooth
        if smoothedTempC == nil {
            window = [
                TimedSample(time: elapsedSeconds - 3.0, tempC: smooth),
                TimedSample(time: elapsedSeconds - 1.5, tempC: smooth),
                TimedSample(time: elapsedSeconds, tempC: smooth)
            ]
            smoothedTempC = smooth
        }
        let target = safetyOverrideActive
            ? max(hardwareMinRPM, hardwareMaxRPM)
            : config.evaluateTargetRPM(
                temperatureC: smooth,
                hardwareMinRPM: hardwareMinRPM,
                hardwareMaxRPM: hardwareMaxRPM
            )
        let prev = appliedRPM
        appliedRPM = target
        anchorSmoothedTempC = smooth
        heatingConfirmSeconds = 0
        cooldownHoldSeconds = 0
        isCoolingDown = false
        return ThermalControlStepResult(
            shouldWrite: prev != target,
            targetRPM: target,
            rawTempC: raw,
            filteredTempC: filt,
            smoothedTempC: smooth,
            rawCurveRPM: target,
            safetyOverrideActive: safetyOverrideActive,
            reason: safetyOverrideActive ? "safety_override" : "user_retarget"
        )
    }

    /// Advances the thermal control physics loop by `dt` seconds.
    public mutating func step(
        rawTempC: Double,
        cpuPeakTempC: Double? = nil,
        dt: Double = 3.0,
        config: FanCurveConfig,
        hardwareMinRPM: Int = 1000,
        hardwareMaxRPM: Int = 4900,
        safetyEnabled: Bool = true,
        safetyThresholdC: Double = 95.0
    ) -> ThermalControlStepResult {
        let clampedDT = min(max(dt, 0.2), 10.0)
        elapsedSeconds += clampedDT
        lastRawTempC = rawTempC

        let hwMin = max(0, hardwareMinRPM)
        let hwMax = max(hwMin, hardwareMaxRPM)
        let peakCheck = max(rawTempC, cpuPeakTempC ?? rawTempC)

        // 1. Sustained High-Temperature Emergency Safety Check
        if safetyEnabled && peakCheck >= safetyThresholdC {
            sustainedOverheatSeconds += clampedDT
        } else if safetyEnabled {
            sustainedOverheatSeconds = max(0.0, sustainedOverheatSeconds - clampedDT)
        } else {
            sustainedOverheatSeconds = 0.0
        }

        let preSmooth = smoothedTempC ?? rawTempC
        if !safetyEnabled {
            safetyOverrideActive = false
        } else if sustainedOverheatSeconds >= safetySustainedSeconds || preSmooth >= (safetyThresholdC - 1.5) {
            safetyOverrideActive = true
        } else if safetyOverrideActive {
            let releaseTemp = safetyThresholdC - safetyReleaseMarginC
            if peakCheck <= releaseTemp && preSmooth <= releaseTemp {
                safetyOverrideActive = false
            }
        }

        // 2. First-Tick Initialization
        guard let prevSmooth = smoothedTempC, let currentRPM = appliedRPM else {
            window = [
                TimedSample(time: elapsedSeconds - 3.0, tempC: rawTempC),
                TimedSample(time: elapsedSeconds - 1.5, tempC: rawTempC),
                TimedSample(time: elapsedSeconds, tempC: rawTempC)
            ]
            smoothedTempC = rawTempC
            lastFilteredTempC = rawTempC
            let curveRPM = config.evaluateTargetRPM(
                temperatureC: rawTempC,
                hardwareMinRPM: hwMin,
                hardwareMaxRPM: hwMax
            )
            let initialRPM = safetyOverrideActive ? hwMax : curveRPM
            appliedRPM = initialRPM
            anchorSmoothedTempC = rawTempC
            return ThermalControlStepResult(
                shouldWrite: true,
                targetRPM: initialRPM,
                rawTempC: rawTempC,
                filteredTempC: rawTempC,
                smoothedTempC: rawTempC,
                rawCurveRPM: curveRPM,
                safetyOverrideActive: safetyOverrideActive,
                reason: safetyOverrideActive ? "safety_override" : "initial"
            )
        }

        // 3. Stage 1 — Sliding Time-Window Spike Rejection + Asymmetric EMA
        window.append(TimedSample(time: elapsedSeconds, tempC: rawTempC))
        let cutoff = elapsedSeconds - spikeWindowSeconds - 0.01
        while window.count > 2, let oldest = window.first, oldest.time < cutoff {
            window.removeFirst()
        }

        let sortedWindowTemps = window.map(\.tempC).sorted()
        let lowerMedian = sortedWindowTemps[(sortedWindowTemps.count - 1) / 2]
        let filteredTemp = min(rawTempC, lowerMedian)
        lastFilteredTempC = filteredTemp

        let tau = (filteredTemp > prevSmooth) ? tauUpSeconds : tauDownSeconds
        let alpha = 1.0 - exp(-clampedDT / tau)
        let newSmooth = prevSmooth + alpha * (filteredTemp - prevSmooth)
        smoothedTempC = newSmooth

        // Re-check safety override after updating smoothed temperature
        if safetyEnabled && (sustainedOverheatSeconds >= safetySustainedSeconds || newSmooth >= (safetyThresholdC - 1.5)) {
            safetyOverrideActive = true
        }

        let rawCurveTarget = config.evaluateTargetRPM(
            temperatureC: newSmooth,
            hardwareMinRPM: hwMin,
            hardwareMaxRPM: hwMax
        )

        if safetyOverrideActive {
            let changed = (currentRPM != hwMax)
            appliedRPM = hwMax
            anchorSmoothedTempC = max(anchorSmoothedTempC ?? newSmooth, newSmooth)
            heatingConfirmSeconds = 0
            cooldownHoldSeconds = 0
            isCoolingDown = false
            return ThermalControlStepResult(
                shouldWrite: changed,
                targetRPM: hwMax,
                rawTempC: rawTempC,
                filteredTempC: filteredTemp,
                smoothedTempC: newSmooth,
                rawCurveRPM: rawCurveTarget,
                safetyOverrideActive: true,
                reason: "safety_override"
            )
        }

        // 4. Stage 2 — Sustained Warm-Up Confirmation + Asymmetric Slew-Rate Limiter + Cooldown Dwell
        let delta = rawCurveTarget - currentRPM

        if delta > 0 {
            cooldownHoldSeconds = 0
            isCoolingDown = false

            if filteredTemp > prevSmooth && delta >= deadbandRPM {
                heatingConfirmSeconds += clampedDT
            } else if filteredTemp <= prevSmooth {
                heatingConfirmSeconds = 0
            }

            if heatingConfirmSeconds >= warmUpConfirmSeconds && delta >= deadbandRPM {
                let maxStep = max(deadbandRPM, Int(round(maxRampUpRPMPerSec * clampedDT)))
                let nextRPM = min(rawCurveTarget, currentRPM + maxStep)
                let shouldWrite = (nextRPM != currentRPM)
                appliedRPM = nextRPM
                anchorSmoothedTempC = max(anchorSmoothedTempC ?? newSmooth, newSmooth)
                return ThermalControlStepResult(
                    shouldWrite: shouldWrite,
                    targetRPM: nextRPM,
                    rawTempC: rawTempC,
                    filteredTempC: filteredTemp,
                    smoothedTempC: newSmooth,
                    rawCurveRPM: rawCurveTarget,
                    safetyOverrideActive: false,
                    reason: shouldWrite ? "ramp_up" : "steady"
                )
            }

            return ThermalControlStepResult(
                shouldWrite: false,
                targetRPM: currentRPM,
                rawTempC: rawTempC,
                filteredTempC: filteredTemp,
                smoothedTempC: newSmooth,
                rawCurveRPM: rawCurveTarget,
                safetyOverrideActive: false,
                reason: delta >= deadbandRPM ? "warmup_hold" : "steady"
            )
        } else if delta < 0 {
            heatingConfirmSeconds = 0

            // Pause cooldown if temperature starts actively climbing again
            if filteredTemp > prevSmooth + 0.25 {
                cooldownHoldSeconds = 0
                isCoolingDown = false
                return ThermalControlStepResult(
                    shouldWrite: false,
                    targetRPM: currentRPM,
                    rawTempC: rawTempC,
                    filteredTempC: filteredTemp,
                    smoothedTempC: newSmooth,
                    rawCurveRPM: rawCurveTarget,
                    safetyOverrideActive: false,
                    reason: "hysteresis_hold"
                )
            }

            let effectiveHyst = max(0.5, config.hysteresisC)
            let tempDrop = (anchorSmoothedTempC ?? newSmooth) - newSmooth
            let minCurveFloor = config.evaluateTargetRPM(
                temperatureC: config.startTempC - 5.0,
                hardwareMinRPM: hwMin,
                hardwareMaxRPM: hwMax
            )
            let nearCurveFloor = (rawCurveTarget <= minCurveFloor + 30) && (abs(delta) >= 20)

            if (tempDrop >= effectiveHyst || isCoolingDown) && (abs(delta) >= deadbandRPM || (isCoolingDown && nearCurveFloor)) {
                cooldownHoldSeconds += clampedDT
                if cooldownHoldSeconds >= cooldownHoldDuration || isCoolingDown {
                    isCoolingDown = true
                    let maxStep = max(deadbandRPM, Int(round(maxCoolDownRPMPerSec * clampedDT)))
                    let nextRPM = max(rawCurveTarget, currentRPM - maxStep)
                    let shouldWrite = (nextRPM != currentRPM)
                    appliedRPM = nextRPM
                    if nextRPM == rawCurveTarget {
                        anchorSmoothedTempC = newSmooth
                    }
                    return ThermalControlStepResult(
                        shouldWrite: shouldWrite,
                        targetRPM: nextRPM,
                        rawTempC: rawTempC,
                        filteredTempC: filteredTemp,
                        smoothedTempC: newSmooth,
                        rawCurveRPM: rawCurveTarget,
                        safetyOverrideActive: false,
                        reason: shouldWrite ? "cool_down" : "steady"
                    )
                }

                return ThermalControlStepResult(
                    shouldWrite: false,
                    targetRPM: currentRPM,
                    rawTempC: rawTempC,
                    filteredTempC: filteredTemp,
                    smoothedTempC: newSmooth,
                    rawCurveRPM: rawCurveTarget,
                    safetyOverrideActive: false,
                    reason: "cooldown_dwell"
                )
            }

            return ThermalControlStepResult(
                shouldWrite: false,
                targetRPM: currentRPM,
                rawTempC: rawTempC,
                filteredTempC: filteredTemp,
                smoothedTempC: newSmooth,
                rawCurveRPM: rawCurveTarget,
                safetyOverrideActive: false,
                reason: "hysteresis_hold"
            )
        }

        return ThermalControlStepResult(
            shouldWrite: false,
            targetRPM: currentRPM,
            rawTempC: rawTempC,
            filteredTempC: filteredTemp,
            smoothedTempC: newSmooth,
            rawCurveRPM: rawCurveTarget,
            safetyOverrideActive: false,
            reason: "steady"
        )
    }
}

// MARK: - External Drive Thermal Model

public struct ExternalDriveThermal: Identifiable, Codable, Equatable, Sendable {
    public var id: String { bsdName }
    public let bsdName: String
    public let displayName: String
    public let busType: String
    public let temperatureC: Double?
    public let statusNote: String?
    public let availableSparePct: Int?
    public let percentageUsed: Int?
    public let smartSource: String?

    public init(
        bsdName: String,
        displayName: String,
        busType: String,
        temperatureC: Double?,
        statusNote: String?,
        availableSparePct: Int? = nil,
        percentageUsed: Int? = nil,
        smartSource: String? = nil
    ) {
        self.bsdName = bsdName
        self.displayName = displayName
        self.busType = busType
        self.temperatureC = temperatureC
        self.statusNote = statusNote
        self.availableSparePct = availableSparePct
        self.percentageUsed = percentageUsed
        self.smartSource = smartSource
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "bsd_name": bsdName,
            "display_name": displayName,
            "bus_type": busType
        ]
        if let temp = temperatureC {
            dict["temperature_c"] = (temp * 10).rounded() / 10
        } else {
            dict["temperature_c"] = NSNull()
        }
        if let note = statusNote {
            dict["status_note"] = note
        }
        if let spare = availableSparePct {
            dict["available_spare_pct"] = spare
        }
        if let used = percentageUsed {
            dict["percentage_used"] = used
        }
        if let src = smartSource {
            dict["smart_source"] = src
        }
        return dict
    }
}

// MARK: - Live History Ring Buffer Sample

public struct ThermalHistorySample: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: TimeInterval
    public let cpuAvg: Double?
    public let cpuMax: Double?
    public let gpuTemp: Double?
    public let ssdTemp: Double?
    public let extDriveTemp: Double?
    public let smoothedControlTemp: Double?
    public let fan0RPM: Int?

    public init(
        id: UUID = UUID(),
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        cpuAvg: Double?,
        cpuMax: Double? = nil,
        gpuTemp: Double?,
        ssdTemp: Double?,
        extDriveTemp: Double?,
        smoothedControlTemp: Double? = nil,
        fan0RPM: Int?
    ) {
        self.id = id
        self.timestamp = timestamp
        self.cpuAvg = cpuAvg
        self.cpuMax = cpuMax
        self.gpuTemp = gpuTemp
        self.ssdTemp = ssdTemp
        self.extDriveTemp = extDriveTemp
        self.smoothedControlTemp = smoothedControlTemp
        self.fan0RPM = fan0RPM
    }
}

// MARK: - Scheduled Time-Window Rule

public struct FanScheduleRule: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var enabled: Bool
    public var startHour: Int
    public var startMinute: Int
    public var endHour: Int
    public var endMinute: Int
    /// Supported modes: `"smart"`, `"auto"`, `"manual"`, `"preset"`, `"curve"` (`"sensorCurve"` normalized to `"curve"`).
    public var mode: String
    public var targetRPM: Int
    public var preset: FanPreset?
    public var curveConfig: FanCurveConfig?

    public init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        startHour: Int,
        startMinute: Int = 0,
        endHour: Int,
        endMinute: Int = 0,
        mode: String = "manual",
        targetRPM: Int = 2200,
        preset: FanPreset? = nil,
        curveConfig: FanCurveConfig? = nil
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.startHour = min(max(0, startHour), 23)
        self.startMinute = min(max(0, startMinute), 59)
        self.endHour = min(max(0, endHour), 23)
        self.endMinute = min(max(0, endMinute), 59)

        let lowered = mode.lowercased()
        switch lowered {
        case "smart", "smartsilent", "smart_silent":
            self.mode = "smart"
        case "auto":
            self.mode = "auto"
        case "preset":
            self.mode = "preset"
        case "curve", "sensorcurve", "sensor_curve":
            self.mode = "curve"
        default:
            self.mode = "manual"
        }
        self.targetRPM = max(0, targetRPM)
        self.preset = preset
        self.curveConfig = curveConfig
    }

    public var timeRangeString: String {
        String(format: "%02d:%02d – %02d:%02d", startHour, startMinute, endHour, endMinute)
    }

    public var modeDisplaySummary: String {
        switch mode {
        case "smart":
            return "省心托管"
        case "auto":
            return "系统自动"
        case "preset":
            return "预设 · \((preset ?? .balanced).displayName)"
        case "curve":
            if let cfg = curveConfig {
                return "温控曲线 (\(Int(cfg.startTempC))–\(Int(cfg.maxTempC))°C)"
            }
            return "温控曲线"
        default:
            return "恒定 \(targetRPM) RPM"
        }
    }

    /// Evaluates whether `(hour, minute)` falls inside `[start, end)`.
    /// Supports both same-day (`02:00–09:00`) and overnight wrap-around (`23:00–07:00`) windows.
    public func matches(hour: Int, minute: Int) -> Bool {
        guard enabled else { return false }
        let cur = hour * 60 + minute
        let start = startHour * 60 + startMinute
        let end = endHour * 60 + endMinute
        if start == end {
            return true
        } else if start < end {
            return cur >= start && cur < end
        } else {
            return cur >= start || cur < end
        }
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id.uuidString,
            "name": name,
            "enabled": enabled,
            "start_hour": startHour,
            "start_minute": startMinute,
            "end_hour": endHour,
            "end_minute": endMinute,
            "time_range": timeRangeString,
            "mode": mode,
            "target_rpm": targetRPM,
            "summary": modeDisplaySummary
        ]
        if let p = preset {
            dict["preset"] = p.rawValue
        }
        if let c = curveConfig {
            dict["curve_config"] = c.toDictionary()
        }
        return dict
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, enabled, startHour, startMinute, endHour, endMinute, mode, targetRPM, preset, curveConfig
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        let name = (try? c.decode(String.self, forKey: .name)) ?? "定时规则"
        let enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        let startHour = (try? c.decode(Int.self, forKey: .startHour)) ?? 2
        let startMinute = (try? c.decode(Int.self, forKey: .startMinute)) ?? 0
        let endHour = (try? c.decode(Int.self, forKey: .endHour)) ?? 9
        let endMinute = (try? c.decode(Int.self, forKey: .endMinute)) ?? 0
        let mode = (try? c.decode(String.self, forKey: .mode)) ?? "manual"
        let targetRPM = (try? c.decode(Int.self, forKey: .targetRPM)) ?? 2200
        let preset = try? c.decodeIfPresent(FanPreset.self, forKey: .preset)
        let curveConfig = try? c.decodeIfPresent(FanCurveConfig.self, forKey: .curveConfig)
        self.init(
            id: id,
            name: name,
            enabled: enabled,
            startHour: startHour,
            startMinute: startMinute,
            endHour: endHour,
            endMinute: endMinute,
            mode: mode,
            targetRPM: targetRPM,
            preset: preset,
            curveConfig: curveConfig
        )
    }
}

private struct LegacyFanScheduleConfig: Codable {
    var enabled: Bool
    var rules: [FanScheduleRule]
}

private struct PersistedFanConfig: Codable {
    var activeMode: FanControlMode
    var activePreset: FanPreset
    var manualTargetRPM: Int?
    var curveConfig: FanCurveConfig
    var fanCurveConfigs: [String: FanCurveConfig]
    var curvePresetSlots: [FanCurvePresetSlot]?
    var activeCurvePresetSlotIndex: Int?
    var safetyGuardEnabled: Bool
    var safetyTempC: Double
    var scheduleEnabled: Bool
    var scheduleRules: [FanScheduleRule]
    var scheduleFallbackMode: FanControlMode
}

// MARK: - Pure Swift AppleSMC IOKit Client (Verified 80-Byte ABI)

public final class AppleSMCClient: @unchecked Sendable {
    private struct SMCVersion {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct SMCPLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct SMCKeyInfoData {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var _pad0: UInt8 = 0
        var _pad1: UInt8 = 0
        var _pad2: UInt8 = 0
    }

    private struct SMCParamStruct {
        var key: UInt32 = 0
        var vers: SMCVersion = SMCVersion()
        var _versPad: UInt16 = 0
        var pLimitData: SMCPLimitData = SMCPLimitData()
        var keyInfo: SMCKeyInfoData = SMCKeyInfoData()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var _dataPad: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    private enum Selector: UInt32 {
        case handleYPCEvent = 2
    }

    private enum Command: UInt8 {
        case readKey = 5
        case writeKey = 6
        case getKeyFromIndex = 8
        case getKeyInfo = 9
    }

    public struct RawSMCValue: Sendable {
        public let key: String
        public let dataType: String
        public let dataSize: UInt32
        public let bytes: [UInt8]
    }

    public struct Snapshot: Sendable {
        public let sensors: [ThermalSensorReading]
        public let cpuAvg: Double?
        public let cpuMax: Double?
        public let gpuTemp: Double?
        public let ssdTemp: Double?
        public let batteryTemp: Double?
        public let socTemp: Double?
        public let compositeTemp: Double?
        public let dcInPowerWatts: Double?
        public let systemPowerWatts: Double?
        public let fans: [FanReading]
        public let hasFans: Bool
    }

    private let lock = NSLock()
    private var connection: io_connect_t = 0
    private var discoveredTempKeys: [(key: String, group: ThermalSensorGroup)] = []
    private var keyInfoCache: [String: (dataType: UInt32, dataSize: UInt32)] = [:]
    private var didDiscoverKeys = false

    public init() {
        _ = open()
    }

    deinit {
        close()
    }

    public func open() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if connection != 0 { return true }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == kIOReturnSuccess else { return false }
        connection = conn
        return true
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
    }

    // MARK: - Low-Level Read / Write

    private func callSMC(_ input: inout SMCParamStruct) -> (kern_return_t, SMCParamStruct) {
        var output = SMCParamStruct()
        var outSize = MemoryLayout<SMCParamStruct>.size
        let kr = IOConnectCallStructMethod(
            connection,
            Selector.handleYPCEvent.rawValue,
            &input,
            MemoryLayout<SMCParamStruct>.size,
            &output,
            &outSize
        )
        return (kr, output)
    }

    private func getKeyInfoLocked(_ key: String) -> (dataType: UInt32, dataSize: UInt32)? {
        if let cached = keyInfoCache[key] { return cached }
        var inp = SMCParamStruct()
        inp.key = Self.fourCC(key)
        inp.data8 = Command.getKeyInfo.rawValue
        let (kr, out) = callSMC(&inp)
        guard kr == kIOReturnSuccess, out.result == 0, out.keyInfo.dataSize > 0 else { return nil }
        let info = (out.keyInfo.dataType, out.keyInfo.dataSize)
        keyInfoCache[key] = info
        return info
    }

    public func readKey(_ key: String) -> RawSMCValue? {
        lock.lock()
        defer { lock.unlock() }
        guard connection != 0 else { return nil }
        return readKeyLocked(key)
    }

    private func readKeyLocked(_ key: String) -> RawSMCValue? {
        guard let info = getKeyInfoLocked(key) else { return nil }
        var inp = SMCParamStruct()
        inp.key = Self.fourCC(key)
        inp.keyInfo.dataSize = info.dataSize
        inp.data8 = Command.readKey.rawValue
        let (kr, out) = callSMC(&inp)
        guard kr == kIOReturnSuccess, out.result == 0 else { return nil }
        let arr = withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(info.dataSize))) }
        return RawSMCValue(
            key: key,
            dataType: Self.fromFourCC(info.dataType),
            dataSize: info.dataSize,
            bytes: arr
        )
    }

    public func writeKey(_ key: String, bytes: [UInt8]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard connection != 0 else { return false }
        guard let info = getKeyInfoLocked(key) else { return false }
        guard bytes.count >= Int(info.dataSize) else { return false }

        var inp = SMCParamStruct()
        inp.key = Self.fourCC(key)
        inp.keyInfo.dataSize = info.dataSize
        inp.keyInfo.dataType = info.dataType
        inp.data8 = Command.writeKey.rawValue
        withUnsafeMutableBytes(of: &inp.bytes) { rawBuf in
            for i in 0..<min(Int(info.dataSize), 32) {
                rawBuf[i] = bytes[i]
            }
        }
        let (kr, out) = callSMC(&inp)
        return kr == kIOReturnSuccess && out.result == 0
    }

    public func writeUInt8(_ key: String, value: UInt8) -> Bool {
        writeKey(key, bytes: [value])
    }

    public func writeFanRPM(_ key: String, rpm: Int) -> Bool {
        lock.lock()
        guard connection != 0, let info = getKeyInfoLocked(key) else {
            lock.unlock()
            return false
        }
        let typeStr = Self.fromFourCC(info.dataType)
        let size = Int(info.dataSize)
        lock.unlock()

        if typeStr == "flt " && size == 4 {
            let bits = Float(rpm).bitPattern
            let bytes: [UInt8] = [
                UInt8(bits & 0xFF),
                UInt8((bits >> 8) & 0xFF),
                UInt8((bits >> 16) & 0xFF),
                UInt8((bits >> 24) & 0xFF)
            ]
            return writeKey(key, bytes: bytes)
        } else if typeStr == "fpe2" && size == 2 {
            let encoded = UInt16(min(max(0, rpm), 16383)) << 2
            let bytes: [UInt8] = [UInt8((encoded >> 8) & 0xFF), UInt8(encoded & 0xFF)]
            return writeKey(key, bytes: bytes)
        } else if typeStr == "ui16" && size == 2 {
            let encoded = UInt16(min(max(0, rpm), 65535))
            let bytes: [UInt8] = [UInt8((encoded >> 8) & 0xFF), UInt8(encoded & 0xFF)]
            return writeKey(key, bytes: bytes)
        }
        return false
    }

    // MARK: - Key Discovery & Snapshot Reading

    private func discoverTemperatureKeysLocked() {
        guard !didDiscoverKeys else { return }
        didDiscoverKeys = true

        guard let countVal = readKeyLocked("#KEY"), countVal.bytes.count >= 4 else { return }
        let keyCount = (UInt32(countVal.bytes[0]) << 24)
            | (UInt32(countVal.bytes[1]) << 16)
            | (UInt32(countVal.bytes[2]) << 8)
            | UInt32(countVal.bytes[3])

        var found: [(String, ThermalSensorGroup)] = []
        for idx in 0..<min(keyCount, 4096) {
            var inp = SMCParamStruct()
            inp.data8 = Command.getKeyFromIndex.rawValue
            inp.data32 = idx
            let (kr, out) = callSMC(&inp)
            guard kr == kIOReturnSuccess, out.result == 0 else { continue }
            let key = Self.fromFourCC(out.key)
            guard let group = Self.classifyTempKey(key) else { continue }
            if let val = readKeyLocked(key),
               let temp = Self.decodeNumeric(val),
               temp >= 15.0 && temp <= 145.0 {
                found.append((key, group))
            }
        }
        discoveredTempKeys = found
    }

    private func readFansLocked() -> [FanReading] {
        guard connection != 0 else { return [] }
        let fanCount: Int
        if let fnumVal = readKeyLocked("FNum"), let n = Self.decodeNumeric(fnumVal) {
            fanCount = max(0, min(8, Int(round(n))))
        } else {
            fanCount = 0
        }

        var fans: [FanReading] = []
        for idx in 0..<fanCount {
            let actual = Int(round(readKeyLocked("F\(idx)Ac").flatMap(Self.decodeNumeric) ?? 0))
            let minRPM = Int(round(readKeyLocked("F\(idx)Mn").flatMap(Self.decodeNumeric) ?? 1000))
            let maxRPM = Int(round(readKeyLocked("F\(idx)Mx").flatMap(Self.decodeNumeric) ?? 5500))
            let target = Int(round(readKeyLocked("F\(idx)Tg").flatMap(Self.decodeNumeric) ?? Double(actual)))
            let rawMode = Int(round(readKeyLocked("F\(idx)Md").flatMap(Self.decodeNumeric) ?? 0))
            let fanName = (fanCount == 2) ? (idx == 0 ? "左侧风扇" : "右侧风扇") : "风扇 #\(idx + 1)"
            fans.append(FanReading(
                index: idx,
                actualRPM: actual,
                minRPM: minRPM,
                maxRPM: maxRPM,
                targetRPM: target,
                rawMode: rawMode,
                name: fanName
            ))
        }
        return fans
    }

    /// Fast fan-count-only SMC query (reads only `FNum`, ~0.5ms).
    /// Returns `nil` if the AppleSMC connection is unavailable or `FNum` cannot be read.
    public func readFanCount() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard connection != 0 else { return nil }
        guard let fnumVal = readKeyLocked("FNum"), let n = Self.decodeNumeric(fnumVal) else {
            return nil
        }
        return max(0, min(8, Int(round(n))))
    }

    /// Fast fan-only SMC query (~2ms, zero temperature key enumeration — used by `--smc-set`).
    public func readFansOnly() -> [FanReading] {
        lock.lock()
        defer { lock.unlock() }
        return readFansLocked()
    }

    /// Computes Apple Silicon SoC composite thermal load:
    /// drops single-core hotspot outlier (`TCMz` + single hottest P-core when `>= 6` cores), blends active CPU/GPU die with MLB heatsink proximity (`socTemp`).
    public static func computeCompositePackageTemp(
        cpuCoreTemps: [Double],
        cpuAvg: Double?,
        gpuTemp: Double?,
        socTemp: Double?
    ) -> Double? {
        let sortedCores = cpuCoreTemps.sorted()
        let cpuTrimmed: Double?
        if sortedCores.count >= 6 {
            let trimmed = sortedCores.dropLast()
            cpuTrimmed = trimmed.reduce(0.0, +) / Double(trimmed.count)
        } else {
            cpuTrimmed = cpuAvg
        }

        let activeDie = [cpuTrimmed, gpuTemp].compactMap { $0 }.max()
        guard let active = activeDie else { return socTemp }
        if let soc = socTemp {
            return 0.75 * active + 0.25 * min(active, soc + 12.0)
        }
        return active
    }

    public func readSnapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }

        guard connection != 0 else {
            return Snapshot(
                sensors: [],
                cpuAvg: nil,
                cpuMax: nil,
                gpuTemp: nil,
                ssdTemp: nil,
                batteryTemp: nil,
                socTemp: nil,
                compositeTemp: nil,
                dcInPowerWatts: nil,
                systemPowerWatts: nil,
                fans: [],
                hasFans: false
            )
        }

        discoverTemperatureKeysLocked()

        var readings: [ThermalSensorReading] = []
        readings.reserveCapacity(discoveredTempKeys.count)

        for (key, group) in discoveredTempKeys {
            guard let val = readKeyLocked(key),
                  let temp = Self.decodeNumeric(val),
                  temp >= 15.0 && temp <= 145.0 else {
                continue
            }
            readings.append(ThermalSensorReading(
                key: key,
                label: Self.sensorLabel(for: key, group: group),
                group: group,
                temperatureC: temp
            ))
        }

        let allCpuReadings = readings.filter { $0.group == .cpu }
        let cpuAllVals = allCpuReadings.map(\.temperatureC)
        // Exclude instantaneous die hotspot register `TCMz` from arithmetic mean on M3/M4 so `cpuAvg` reflects true core mean
        let cpuCoreOnlyVals = allCpuReadings.filter { $0.key != "TCMz" }.map(\.temperatureC)
        let effectiveCpuMeanVals = cpuCoreOnlyVals.isEmpty ? cpuAllVals : cpuCoreOnlyVals

        let gpuVals = readings.filter { $0.group == .gpu }.map(\.temperatureC)
        let ssdVals = readings.filter { $0.group == .ssd }.map(\.temperatureC)
        let batVals = readings.filter { $0.group == .battery }.map(\.temperatureC)
        let socVals = readings.filter { $0.group == .soc }.map(\.temperatureC)

        let cpuAvg = effectiveCpuMeanVals.isEmpty ? nil : effectiveCpuMeanVals.reduce(0, +) / Double(effectiveCpuMeanVals.count)
        let cpuMax = cpuAllVals.max()
        let gpuTemp = gpuVals.isEmpty ? nil : gpuVals.reduce(0, +) / Double(gpuVals.count)
        let ssdTemp = ssdVals.max()
        let batteryTemp = batVals.isEmpty ? nil : batVals.reduce(0, +) / Double(batVals.count)
        let socTemp = socVals.isEmpty ? nil : socVals.reduce(0, +) / Double(socVals.count)
        let compositeTemp = Self.computeCompositePackageTemp(
            cpuCoreTemps: effectiveCpuMeanVals,
            cpuAvg: cpuAvg,
            gpuTemp: gpuTemp,
            socTemp: socTemp
        )

        let dcInW = readKeyLocked("PDTR").flatMap(Self.decodeNumeric).flatMap { ($0 >= 0 && $0 <= 500) ? $0 : nil }
        let sysW = readKeyLocked("PSTR").flatMap(Self.decodeNumeric).flatMap { ($0 >= 0 && $0 <= 500) ? $0 : nil }

        let fans = readFansLocked()

        return Snapshot(
            sensors: readings,
            cpuAvg: cpuAvg,
            cpuMax: cpuMax,
            gpuTemp: gpuTemp,
            ssdTemp: ssdTemp,
            batteryTemp: batteryTemp,
            socTemp: socTemp,
            compositeTemp: compositeTemp,
            dcInPowerWatts: dcInW,
            systemPowerWatts: sysW,
            fans: fans,
            hasFans: !fans.isEmpty
        )
    }

    // MARK: - M3/M4 Privileged Fan Control Sequence (Ultra-Fast Fan-Only SMC Path)

    /// Executes SMC fan writes directly (requires root privileges — invoked by `--smc-set`).
    public func applyFanControl(mode: FanMode, targetRPM: Int?, fanIndex: Int?) -> (success: Bool, message: String) {
        let allFans = readFansOnly()
        guard !allFans.isEmpty else {
            return (false, "No controllable fans detected (fanless Mac)")
        }

        let targetFans: [FanReading]
        if let idx = fanIndex {
            guard let f = allFans.first(where: { $0.index == idx }) else {
                return (false, "Fan index \(idx) out of range (0..<\(allFans.count))")
            }
            targetFans = [f]
        } else {
            targetFans = allFans
        }

        let hasFtst = (readKey("Ftst") != nil)

        switch mode {
        case .auto:
            var allOK = true
            for fan in targetFans {
                let ok = writeUInt8("F\(fan.index)Md", value: 0)
                if !ok { allOK = false }
            }
            if hasFtst {
                if fanIndex == nil {
                    _ = writeUInt8("Ftst", value: 0)
                } else {
                    let allFansNowAuto = allFans.allSatisfy { f in
                        let md = Int(round(readKey("F\(f.index)Md").flatMap(Self.decodeNumeric) ?? 0))
                        return md != 1
                    }
                    if allFansNowAuto {
                        _ = writeUInt8("Ftst", value: 0)
                    }
                }
            }
            return (allOK, allOK ? "Fans restored to Automatic mode" : "Failed to write fan mode (root required)")

        case .manual:
            guard let reqRPM = targetRPM else {
                return (false, "target_rpm is required for manual mode")
            }

            // Fast-path: if fans are ALREADY unlocked in manual mode (rawMode == 1), write F{i}Tg directly (~5ms, zero sleep!)
            let alreadyUnlocked = targetFans.allSatisfy { $0.rawMode == 1 }
            if alreadyUnlocked {
                var fastOK = true
                for fan in targetFans {
                    let clamped = min(max(reqRPM, fan.minRPM), fan.maxRPM)
                    if !writeFanRPM("F\(fan.index)Tg", rpm: clamped) {
                        fastOK = false
                    }
                }
                if fastOK {
                    let verified = targetFans.allSatisfy { fan in
                        let clamped = min(max(reqRPM, fan.minRPM), fan.maxRPM)
                        let md = Int(round(readKey("F\(fan.index)Md").flatMap(Self.decodeNumeric) ?? 0))
                        let tg = Int(round(readKey("F\(fan.index)Tg").flatMap(Self.decodeNumeric) ?? 0))
                        return md == 1 && abs(tg - clamped) <= 60
                    }
                    if verified {
                        return (true, "Fan manual speed set to \(reqRPM) RPM")
                    }
                }
            }

            // Try direct F{i}Md = 1 write first before asserting Ftst = 1 (kentsmc parity)
            var directOK = true
            for fan in targetFans {
                let clamped = min(max(reqRPM, fan.minRPM), fan.maxRPM)
                if !(writeUInt8("F\(fan.index)Md", value: 1) && writeFanRPM("F\(fan.index)Tg", rpm: clamped)) {
                    directOK = false
                }
            }
            if directOK {
                let directVerified = targetFans.allSatisfy { fan in
                    let clamped = min(max(reqRPM, fan.minRPM), fan.maxRPM)
                    let md = Int(round(readKey("F\(fan.index)Md").flatMap(Self.decodeNumeric) ?? 0))
                    let tg = Int(round(readKey("F\(fan.index)Tg").flatMap(Self.decodeNumeric) ?? 0))
                    return md == 1 && abs(tg - clamped) <= 60
                }
                if directVerified {
                    return (true, "Fan manual speed set to \(reqRPM) RPM")
                }
            }

            if hasFtst {
                _ = writeUInt8("Ftst", value: 1)
            }

            // Verified M3/M4 unlock retry loop (up to 4s while thermalmonitord relinquishes control)
            var succeeded = false
            for attempt in 0..<16 {
                var iterOK = true
                for fan in targetFans {
                    let clamped = min(max(reqRPM, fan.minRPM), fan.maxRPM)
                    let mdOK = writeUInt8("F\(fan.index)Md", value: 1)
                    let tgOK = writeFanRPM("F\(fan.index)Tg", rpm: clamped)
                    if !(mdOK && tgOK) {
                        iterOK = false
                    }
                }
                if iterOK {
                    let verified = targetFans.allSatisfy { fan in
                        let clamped = min(max(reqRPM, fan.minRPM), fan.maxRPM)
                        let md = Int(round(readKey("F\(fan.index)Md").flatMap(Self.decodeNumeric) ?? 0))
                        let tg = Int(round(readKey("F\(fan.index)Tg").flatMap(Self.decodeNumeric) ?? 0))
                        return md == 1 && abs(tg - clamped) <= 60
                    }
                    if verified {
                        succeeded = true
                        break
                    }
                }
                if attempt < 15 {
                    Thread.sleep(forTimeInterval: 0.25)
                }
            }
            return (succeeded, succeeded ? "Fan manual speed set to \(reqRPM) RPM" : "Failed to apply manual RPM (check root privilege)")
        }
    }

    // MARK: - Decoders & Classification

    public static func decodeNumeric(_ val: RawSMCValue) -> Double? {
        let b = val.bytes
        switch val.dataType {
        case "flt ":
            guard b.count >= 4 else { return nil }
            let bits = UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)
            let f = Float(bitPattern: bits)
            return f.isFinite ? Double(f) : nil
        case "sp78":
            guard b.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(b[0]) << 8) | UInt16(b[1]))
            return Double(raw) / 256.0
        case "fpe2":
            guard b.count >= 2 else { return nil }
            let raw = (UInt16(b[0]) << 8) | UInt16(b[1])
            return Double(raw) / 4.0
        case "ui8 ", "flag":
            guard b.count >= 1 else { return nil }
            return Double(b[0])
        case "ui16":
            guard b.count >= 2 else { return nil }
            return Double((UInt16(b[0]) << 8) | UInt16(b[1]))
        case "ui32":
            guard b.count >= 4 else { return nil }
            let v = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
            return Double(v)
        default:
            return nil
        }
    }

    private static func classifyTempKey(_ key: String) -> ThermalSensorGroup? {
        guard key.hasPrefix("T") else { return nil }
        if key.hasPrefix("Tp") || key.hasPrefix("TC") || key.hasPrefix("Te") || key.hasPrefix("Tf") {
            return .cpu
        }
        if key.hasPrefix("Tg") || key.hasPrefix("TG") {
            return .gpu
        }
        if key.hasPrefix("TN") || key.hasPrefix("TH") {
            return .ssd
        }
        if key.hasPrefix("TB") {
            return .battery
        }
        if key.hasPrefix("Ts") || key.hasPrefix("TW") || key.hasPrefix("Ta")
            || key.hasPrefix("Tm") || key.hasPrefix("TP") || key.hasPrefix("TM")
            || key.hasPrefix("TR") || key.hasPrefix("TV") || key.hasPrefix("TU")
            || key.hasPrefix("TI") || key.hasPrefix("TS") || key.hasPrefix("TT") {
            return .soc
        }
        return nil
    }

    private static func sensorLabel(for key: String, group: ThermalSensorGroup) -> String {
        switch group {
        case .cpu:
            if key.hasPrefix("Te") { return "CPU 能效核 (\(key))" }
            if key.hasPrefix("Tp") { return "CPU 性能核 (\(key))" }
            if key.hasPrefix("Tf") { return "CPU 互连 (\(key))" }
            if key == "TCMz" { return "CPU 核心峰值 (\(key))" }
            if key == "TCMb" { return "CPU 芯片基准 (\(key))" }
            return "CPU 传感器 (\(key))"
        case .gpu:
            return "GPU 核心 (\(key))"
        case .ssd:
            if key.hasPrefix("TH0") { return "内置 SSD 主控 (\(key))" }
            return "内置 SSD / NAND (\(key))"
        case .externalDrive:
            return "外置硬盘 (\(key))"
        case .battery:
            return "电池 (\(key))"
        case .soc:
            if key.hasPrefix("TPD") || key.hasPrefix("TPS") { return "电源管理 PMU (\(key))" }
            if key.hasPrefix("TMV") || key.hasPrefix("TUV") { return "供电稳压 VRM (\(key))" }
            if key.hasPrefix("TRD") || key.hasPrefix("Tm") { return "内存 / 主板 (\(key))" }
            if key.hasPrefix("TW") { return "无线模块 Wi-Fi (\(key))" }
            if key.hasPrefix("Ta") { return "进风 / 机身 (\(key))" }
            if key.hasPrefix("TV") { return "供电轨 (\(key))" }
            return "SoC / 主板 (\(key))"
        }
    }

    private static func fourCC(_ s: String) -> UInt32 {
        var r: UInt32 = 0
        for b in s.utf8.prefix(4) {
            r = (r << 8) | UInt32(b)
        }
        return r
    }

    private static func fromFourCC(_ v: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((v >> 24) & 0xFF),
            UInt8((v >> 16) & 0xFF),
            UInt8((v >> 8) & 0xFF),
            UInt8(v & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }
}

// MARK: - Native IOKit NVMe SMART Interface Bridge (Pure Swift)

private struct NativeNVMeSMARTResult: Sendable {
    let temperatureC: Double
    let availableSparePct: Int
    let percentageUsed: Int
}

private struct IONVMeSMARTInterfaceVTable {
    var _reserved: UnsafeMutableRawPointer?
    var QueryInterface: (@convention(c) (UnsafeMutableRawPointer?, REFIID, UnsafeMutablePointer<LPVOID?>?) -> HRESULT)?
    var AddRef: (@convention(c) (UnsafeMutableRawPointer?) -> ULONG)?
    var Release: (@convention(c) (UnsafeMutableRawPointer?) -> ULONG)?
    var version: UInt16
    var revision: UInt16
    var SMARTReadData: (@convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> IOReturn)?
}

private enum NativeNVMeSMARTReader {
    /// `kIONVMeSMARTUserClientTypeID` (AA0FA6F9-C2D6-457F-B10B-59A13253292F)
    private static func userClientTypeUUID() -> CFUUID {
        CFUUIDGetConstantUUIDWithBytes(
            nil,
            0xAA, 0x0F, 0xA6, 0xF9, 0xC2, 0xD6, 0x45, 0x7F,
            0xB1, 0x0B, 0x59, 0xA1, 0x32, 0x53, 0x29, 0x2F
        )
    }

    /// `kIOCFPlugInInterfaceID` (C244E858-109C-11D4-91D4-0050E4C6426F)
    private static func cfPlugInInterfaceUUID() -> CFUUID {
        CFUUIDGetConstantUUIDWithBytes(
            nil,
            0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
            0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F
        )
    }

    /// `kIONVMeSMARTInterfaceID` (CCD1DB19-FD9A-4DAF-BF95-12454B230AB6)
    private static func nvmeSMARTInterfaceUUID() -> CFUUID {
        CFUUIDGetConstantUUIDWithBytes(
            nil,
            0xCC, 0xD1, 0xDB, 0x19, 0xFD, 0x9A, 0x4D, 0xAF,
            0xBF, 0x95, 0x12, 0x45, 0x4B, 0x23, 0x0A, 0xB6
        )
    }

    /// Reads 512-byte NVMe SMART Log Page natively via `IONVMeSMARTInterface` without root or `smartctl`.
    static func readSMART(bsdName: String) -> NativeNVMeSMARTResult? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var current: io_registry_entry_t = service
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }

        let clientUUID = userClientTypeUUID()
        let pluginUUID = cfPlugInInterfaceUUID()
        let smartUUIDBytes = CFUUIDGetUUIDBytes(nvmeSMARTInterfaceUUID())

        for _ in 0..<8 {
            var plugInPtr: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
            var score: Int32 = 0
            let kr = IOCreatePlugInInterfaceForService(current, clientUUID, pluginUUID, &plugInPtr, &score)
            if kr == kIOReturnSuccess, let plugIn = plugInPtr {
                defer { _ = IODestroyPlugInInterface(plugIn) }
                var smartRaw: LPVOID?
                let qres = plugIn.pointee?.pointee.QueryInterface(plugIn, smartUUIDBytes, &smartRaw)
                if qres == 0, let rawPtr = smartRaw {
                    let ifacePtr = rawPtr.assumingMemoryBound(to: UnsafeMutablePointer<IONVMeSMARTInterfaceVTable>?.self)
                    defer { _ = ifacePtr.pointee?.pointee.Release?(rawPtr) }
                    var buf = [UInt8](repeating: 0, count: 512)
                    let readKr = ifacePtr.pointee?.pointee.SMARTReadData?(rawPtr, &buf)
                    if readKr == kIOReturnSuccess {
                        // NVMeSMARTData packed layout:
                        // [0] CRITICAL_WARNING, [1..2] TEMPERATURE (Kelvin, LE), [3] AVAILABLE_SPARE, [5] PERCENTAGE_USED
                        let tempKelvin = UInt16(buf[1]) | (UInt16(buf[2]) << 8)
                        let tempC = Double(tempKelvin) - 273.15
                        if tempC >= 5.0 && tempC <= 105.0 {
                            return NativeNVMeSMARTResult(
                                temperatureC: tempC,
                                availableSparePct: min(100, Int(buf[3])),
                                percentageUsed: Int(buf[5])
                            )
                        }
                    }
                }
            }

            var parent: io_registry_entry_t = 0
            let pkr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            guard pkr == KERN_SUCCESS, parent != 0 else { return nil }
            IOObjectRelease(current)
            current = parent
        }
        return nil
    }
}

// MARK: - ThermalFanModule

@MainActor
public final class ThermalFanModule: ObservableObject, @preconcurrency KKModule {
    public let id: String = KKModuleID.thermal
    public let name: String = "温控与风扇"
    public let icon: String = "thermometer.medium"

    public nonisolated static let maxHistorySamples: Int = 60
    public nonisolated static let safetyReleaseMarginC: Double = 8.0
    private nonisolated static let showHUDNotification = Notification.Name("com.kang.kktool.ui.showHUD")

    // MARK: - Hardware Fan Detection (Fanless Mac Auto-Detection)

    private nonisolated static let knownFanlessMacModels: Set<String> = [
        "macbookair10,1", // MacBook Air (M1, 2020)
        "mac14,2",        // MacBook Air (M2, 13-inch, 2022)
        "mac14,15",       // MacBook Air (M2, 15-inch, 2023)
        "mac15,12",       // MacBook Air (M3, 13-inch, 2024)
        "mac15,13",       // MacBook Air (M3, 15-inch, 2024)
        "mac16,12",       // MacBook Air (M4, 13-inch, 2025)
        "mac16,13"        // MacBook Air (M4, 15-inch, 2025)
    ]

    /// Reads the current Mac hardware model identifier via `sysctlbyname("hw.model")` (e.g. `Mac14,2`, `MacBookPro18,1`).
    public nonisolated static func currentHardwareModel() -> String {
        var size: Int = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else {
            return ""
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else {
            return ""
        }
        buffer[buffer.count - 1] = 0
        return String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns `true` if `model` matches a known fanless Mac (Apple Silicon MacBook Air or 12-inch Retina MacBook).
    public nonisolated static func isKnownFanlessMacModel(_ model: String) -> Bool {
        let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }

        if knownFanlessMacModels.contains(normalized) {
            return true
        }

        // 12-inch fanless Retina MacBook (2015–2017): MacBook8,*, MacBook9,*, MacBook10,*
        if normalized.hasPrefix("macbook8,")
            || normalized.hasPrefix("macbook9,")
            || normalized.hasPrefix("macbook10,") {
            return true
        }

        // Apple Silicon MacBookAir identifiers start at major version 10 (MacBookAir10,1+);
        // earlier Intel MacBookAir1,*..9,* models have a physical cooling fan.
        if normalized.hasPrefix("macbookair") {
            let suffix = normalized.dropFirst("macbookair".count)
            let majorPart = suffix.split(separator: ",", maxSplits: 1).first ?? Substring()
            if let major = Int(majorPart), major >= 10 {
                return true
            }
        }

        return false
    }

    /// Detects whether the device has physical fans.
    /// - If `smcFanCount` is provided (or live AppleSMC `FNum` is readable when both parameters are omitted),
    ///   returns `fanCount > 0`.
    /// - Otherwise (e.g. restricted environment without SMC access, or explicit model fallback test),
    ///   falls back to `!isKnownFanlessMacModel(hardwareModel ?? currentHardwareModel())`.
    public nonisolated static func detectDeviceHasPhysicalFans(
        smcFanCount: Int? = nil,
        hardwareModel: String? = nil
    ) -> Bool {
        if let injectedCount = smcFanCount {
            return injectedCount > 0
        }
        if let injectedModel = hardwareModel {
            return !isKnownFanlessMacModel(injectedModel)
        }
        let smcClient = AppleSMCClient()
        if let liveFanCount = smcClient.readFanCount() {
            return liveFanCount > 0
        }
        return !isKnownFanlessMacModel(currentHardwareModel())
    }

    /// Test hook to deterministically override hardware fan detection on the main actor.
    @MainActor public static var hardwareFanSupportOverrideForTesting: Bool? = nil
    @MainActor private static var cachedDeviceSupportsFanControl: Bool? = nil

    /// Cached check of whether the current Mac has physical fans and supports thermal/fan control.
    /// Queries AppleSMC `FNum` at most once (~0.5ms) and caches the result for the process lifetime.
    @MainActor public static var deviceSupportsFanControl: Bool {
        if let override = hardwareFanSupportOverrideForTesting {
            return override
        }
        if let cached = cachedDeviceSupportsFanControl {
            return cached
        }
        let detected = detectDeviceHasPhysicalFans()
        cachedDeviceSupportsFanControl = detected
        return detected
    }

    /// Clears the cached hardware fan support detection result (used by unit tests).
    @MainActor public static func resetHardwareFanSupportCacheForTesting() {
        cachedDeviceSupportsFanControl = nil
    }

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var cpuAvgTemp: Double?
    @Published public private(set) var cpuMaxTemp: Double?
    @Published public private(set) var gpuTemp: Double?
    @Published public private(set) var ssdTemp: Double?
    @Published public private(set) var batteryTemp: Double?
    @Published public private(set) var socTemp: Double?
    @Published public private(set) var compositeTemp: Double?
    @Published public private(set) var maxExternalDriveTemp: Double?
    @Published public private(set) var dcInPowerWatts: Double?
    @Published public private(set) var systemPowerWatts: Double?
    @Published public private(set) var sensors: [ThermalSensorReading] = []
    @Published public private(set) var fans: [FanReading] = []
    @Published public private(set) var hasFans: Bool = false
    @Published public private(set) var activeMode: FanControlMode = .smartSilent
    @Published public private(set) var activePreset: FanPreset = .smartSilent
    @Published public private(set) var externalDrives: [ExternalDriveThermal] = []
    @Published public private(set) var historySamples: [ThermalHistorySample] = []

    // Dynamic Temperature Curve & Preset Slots (iFanControl parity + Smart Quiet 24/7)
    @Published public var curveConfig: FanCurveConfig = .smartSilentPreset {
        didSet {
            guard isLoaded else { return }
            if !suppressPresetSlotSync,
               let slotIdx = activeCurvePresetSlotIndex,
               curvePresetSlots.indices.contains(slotIdx) {
                curvePresetSlots[slotIdx].config = curveConfig
            }
            persistFanConfig()
            reconfigurePollingTimers()
            updateCurveLiveTelemetry()
            guard !suppressCurveDidSetEvaluation else { return }
            if activeMode == .sensorCurve || (scheduleEnabled && effectiveControlModeIsDynamic() && activeScheduleCurveConfig == nil && scheduleFallbackMode == .sensorCurve) {
                scheduleDebouncedCurveEvaluation()
            }
        }
    }
    @Published public var fanCurveConfigs: [Int: FanCurveConfig] = [:] {
        didSet {
            guard isLoaded else { return }
            persistFanConfig()
            reconfigurePollingTimers()
            updateCurveLiveTelemetry()
            guard !suppressCurveDidSetEvaluation else { return }
            if activeMode == .sensorCurve {
                scheduleDebouncedCurveEvaluation()
            }
        }
    }
    @Published public var curvePresetSlots: [FanCurvePresetSlot] = FanCurvePresetSlot.defaultSlots() {
        didSet {
            guard isLoaded, !suppressPresetSlotSync else { return }
            persistFanConfig()
        }
    }
    @Published public var activeCurvePresetSlotIndex: Int? = 0 {
        didSet {
            guard isLoaded, !suppressPresetSlotSync else { return }
            persistFanConfig()
        }
    }

    /// Smoothed control temperature (or raw fallback) driving the active curve.
    @Published public private(set) var curveCurrentSensorTempC: Double?
    /// Instantaneous raw sensor temperature before window/EMA filtering.
    @Published public private(set) var curveRawSensorTempC: Double?
    /// Filtered & asymmetric-EMA smoothed temperature used for anti-hunting RPM control.
    @Published public private(set) var curveSmoothedTempC: Double?
    @Published public private(set) var curveComputedTargetRPM: Int?
    @Published public private(set) var curveControlStatusText: String = "静音稳态巡航中"
    @Published public private(set) var curveSensorFallbackNote: String?

    // High-Temperature Safety Guard
    @Published public var safetyGuardEnabled: Bool = true {
        didSet {
            guard isLoaded else { return }
            if !safetyGuardEnabled && (safetyOverrideActive || safetyOverridePendingRetry) {
                safetyOverrideActive = false
                safetyOverridePendingRetry = false
                safetyOverrideReason = nil
                sustainedSafetySeconds = 0
            }
            persistFanConfig()
            reconfigurePollingTimers()
        }
    }
    @Published public var safetyTempC: Double = 95.0 {
        didSet {
            let clamped = min(max(75.0, safetyTempC), 105.0)
            if clamped != safetyTempC {
                safetyTempC = clamped
                return
            }
            guard isLoaded else { return }
            persistFanConfig()
        }
    }
    @Published public private(set) var safetyOverrideActive: Bool = false
    @Published public private(set) var safetyOverrideReason: String?

    // Scheduled Time-Window Fan Control
    @Published public var scheduleEnabled: Bool = false {
        didSet {
            guard isLoaded, !isSuppressingScheduleObserver else { return }
            if scheduleEnabled {
                if !unattendedControlReady && hasFans {
                    let prevMode = activeMode
                    let prevPreset = activePreset
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let authorized = await self.authorizeAndApplyScheduleInteractively()
                        if authorized {
                            self.activeMode = .scheduled
                            self.persistFanConfig()
                            self.reconfigureScheduleTimer()
                            self.reconfigurePollingTimers()
                        } else {
                            self.isSuppressingScheduleObserver = true
                            self.scheduleEnabled = false
                            self.activeMode = prevMode
                            self.activePreset = prevPreset
                            self.isSuppressingScheduleObserver = false
                            self.persistFanConfig()
                            self.reconfigureScheduleTimer()
                            self.reconfigurePollingTimers()
                        }
                    }
                    return
                }
                activeMode = .scheduled
            } else if activeMode == .scheduled {
                switch scheduleFallbackMode {
                case .smartSilent:
                    activeMode = .smartSilent
                    activePreset = .smartSilent
                case .sensorCurve:
                    activeMode = .sensorCurve
                    activePreset = .sensorCurve
                default:
                    activeMode = .auto
                    activePreset = .auto
                }
            }
            persistFanConfig()
            reconfigureScheduleTimer()
            reconfigurePollingTimers()
            if scheduleEnabled {
                evaluateAndApplyScheduleIfNeeded(force: true)
            }
        }
    }
    @Published public var scheduleRules: [FanScheduleRule] = [] {
        didSet {
            guard isLoaded else { return }
            persistFanConfig()
            if scheduleEnabled { evaluateAndApplyScheduleIfNeeded(force: true) }
        }
    }
    @Published public var scheduleFallbackMode: FanControlMode = .auto {
        didSet {
            let sanitized: FanControlMode
            switch scheduleFallbackMode {
            case .smartSilent:
                sanitized = .smartSilent
            case .sensorCurve:
                sanitized = .sensorCurve
            default:
                sanitized = .auto
            }
            if sanitized != scheduleFallbackMode {
                scheduleFallbackMode = sanitized
                return
            }
            guard isLoaded else { return }
            persistFanConfig()
            if scheduleEnabled { evaluateAndApplyScheduleIfNeeded(force: true) }
        }
    }
    @Published public private(set) var activeScheduleRuleID: UUID?
    @Published public private(set) var unattendedControlReady: Bool = false
    @Published public private(set) var sudoersFileInstalled: Bool = false
    @Published public private(set) var isApplyingFanChange: Bool = false
    @Published public private(set) var lastError: String?

    /// Grouped sensors in canonical display order (CPU, GPU, 内置硬盘, 外置硬盘, 电源与主板, 电池).
    public var groupedSensors: [(group: ThermalSensorGroup, sensors: [ThermalSensorReading])] {
        ThermalSensorGroup.allCases.compactMap { group in
            let list = sensors.filter { $0.group == group }
            return list.isEmpty ? nil : (group: group, sensors: list)
        }
    }

    private let smc = AppleSMCClient()
    private let fanConfigURL: URL
    private let legacyScheduleConfigURL: URL
    private var isLoaded = false
    private var isUIActive = false
    private var menuBarNeedsSMC = false
    private var menuBarNeedsExternalDrives = false
    private var suppressCurveDidSetEvaluation = false
    private var suppressPresetSlotSync = false
    private var isSuppressingScheduleObserver = false
    private var didWarnSensorFallback = false
    private var isSystemSleeping = false
    private var sleepGeneration: UInt64 = 0

    private var smcSensors: [ThermalSensorReading] = []
    private var manualTargetRPM: Int?
    // GCD DispatchSourceTimer avoids headless / display-asleep Mac mini RunLoop timer stalls
    private var smcTimer: DispatchSourceTimer?
    private var driveTimer: DispatchSourceTimer?
    private var scheduleTimer: DispatchSourceTimer?
    private var curveConfigDebounceWorkItem: DispatchWorkItem?
    private var lastAppliedScheduleKey: String?
    private var activeScheduleCurveConfig: FanCurveConfig?
    private var activeScheduleIsSmartSilent: Bool = false
    private var lastHistoryTimestamp: TimeInterval = 0

    // Per-fan stateful anti-hunting controllers & sustained safety state
    private var controllersByFan: [Int: ThermalCurveController] = [:]
    private var passiveTelemetryController = ThermalCurveController.smartSilent
    private var lastControllerStepTimestamp: TimeInterval = 0
    private var lastPassiveStepTimestamp: TimeInterval = 0
    private var lastCurveWriteTimestamp: TimeInterval = 0
    private var sustainedSafetySeconds: Double = 0
    private var sustainedExtremeHotspotSeconds: Double = 0
    private var lastSafetyCheckTimestamp: TimeInterval = 0
    private var safetyOverridePendingRetry: Bool = false
    private var isApplyingSafetyOverride: Bool = false
    private var isRefreshingDrives: Bool = false

    private var settingsCancellable: AnyCancellable?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    private nonisolated static let sudoersPath = "/etc/sudoers.d/kktool-smc"

    public init(configURL: URL? = nil, scheduleConfigURL: URL? = nil) {
        self.fanConfigURL = configURL ?? SettingsStore.kkToolDir.appendingPathComponent("fan_config.json")
        self.legacyScheduleConfigURL = scheduleConfigURL ?? SettingsStore.kkToolDir.appendingPathComponent("fan_schedules.json")
        self.sudoersFileInstalled = FileManager.default.fileExists(atPath: Self.sudoersPath)
        loadFanConfig()
        // Prime hardware fan presence synchronously (~3ms, zero temp key scan) so UI never sees a false->true layout jump
        if Self.deviceSupportsFanControl {
            let initialFans = smc.readFansOnly()
            if !initialFans.isEmpty {
                let effectiveMode: FanControlMode = scheduleEnabled ? .scheduled : activeMode
                self.fans = initialFans.map { $0.withControlMode(effectiveMode, totalFanCount: initialFans.count) }
                self.hasFans = true
            }
        }
        isLoaded = true
    }

    deinit {
        curveConfigDebounceWorkItem?.cancel()
        smcTimer?.cancel()
        driveTimer?.cancel()
        scheduleTimer?.cancel()
        settingsCancellable?.cancel()
        if let obs = sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let obs = terminateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    // MARK: - CLI Privileged Entry Point (Called by main.swift BEFORE NSApplication)

    /// Handles `--smc-set` invocations before launching GUI.
    /// Returns exit code if handled, or `nil` for normal GUI launch.
    public nonisolated static func handleCLICommand(arguments: [String]) -> Int32? {
        guard let idx = arguments.firstIndex(of: "--smc-set") else { return nil }
        let rest = Array(arguments.dropFirst(idx + 1))

        if rest.first == "--check" {
            return 0
        }

        guard let modeArg = rest.first?.lowercased() else {
            fputs("Usage: kkTools --smc-set <auto|manual> [rpm] [--fan <index|all>]\n", stderr)
            return 2
        }

        var fanIndex: Int?
        if let fIdx = rest.firstIndex(of: "--fan"), fIdx + 1 < rest.count {
            let val = rest[fIdx + 1].lowercased()
            if val != "all", let parsed = Int(val) {
                fanIndex = parsed
            }
        }

        let client = AppleSMCClient()
        guard client.open() else {
            fputs("Failed to open AppleSMC service\n", stderr)
            return 1
        }
        defer { client.close() }

        let result: (success: Bool, message: String)
        if modeArg == "auto" {
            result = client.applyFanControl(mode: .auto, targetRPM: nil, fanIndex: fanIndex)
        } else if modeArg == "manual" {
            guard rest.count >= 2, let rpm = Int(rest[1]), rpm >= 500, rpm <= 10000 else {
                fputs("Invalid RPM value for manual mode\n", stderr)
                return 2
            }
            result = client.applyFanControl(mode: .manual, targetRPM: rpm, fanIndex: fanIndex)
        } else {
            fputs("Unknown --smc-set mode: \(modeArg)\n", stderr)
            return 2
        }

        if result.success {
            print(result.message)
            return 0
        } else {
            fputs("\(result.message)\n", stderr)
            return 1
        }
    }

    // MARK: - Lifecycle

    public func start() {
        guard Self.deviceSupportsFanControl else {
            stop()
            return
        }
        guard !isRunning else { return }
        isRunning = true
        isSystemSleeping = false

        // Synchronously prime fan hardware bounds (~0.5ms, zero temp key scan) so MenuBarFloatingPanel measures exact height immediately
        if fans.isEmpty {
            let initialFans = smc.readFansOnly()
            if !initialFans.isEmpty {
                let effectiveMode: FanControlMode = scheduleEnabled ? .scheduled : activeMode
                self.fans = initialFans.map { $0.withControlMode(effectiveMode, totalFanCount: initialFans.count) }
                self.hasFans = true
            }
        }

        settingsCancellable = SettingsStore.shared.$menuBarWidgets
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reconfigurePollingTimers()
            }

        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isSystemSleeping = true
                self.sleepGeneration &+= 1
                self.curveConfigDebounceWorkItem?.cancel()
                self.restoreSMCAutoSynchronouslyIfControlling()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.sleepGeneration &+= 1
                let wakeGen = self.sleepGeneration
                self.resetCurveState()
                self.lastAppliedScheduleKey = nil
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard self.isRunning, self.sleepGeneration == wakeGen else { return }
                self.isSystemSleeping = false
                await self.refreshFullHardwareStateAndReapplyActiveControl()
            }
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreSMCAutoSynchronouslyIfControlling()
            }
        }

        // Initial probe + immediate schedule/smart/curve/preset application (no 30s startup wait)
        Task { @MainActor [weak self] in
            guard let self, self.isRunning else { return }
            await self.refreshFullHardwareStateAndReapplyActiveControl()
        }

        reconfigurePollingTimers()
        reconfigureScheduleTimer()
        if hasFans && scheduleEnabled {
            evaluateAndApplyScheduleIfNeeded(force: true)
        }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        curveConfigDebounceWorkItem?.cancel()
        curveConfigDebounceWorkItem = nil
        smcTimer?.cancel()
        smcTimer = nil
        driveTimer?.cancel()
        driveTimer = nil
        scheduleTimer?.cancel()
        scheduleTimer = nil
        settingsCancellable?.cancel()
        settingsCancellable = nil
        if let obs = sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            sleepObserver = nil
        }
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
        if let obs = terminateObserver {
            NotificationCenter.default.removeObserver(obs)
            terminateObserver = nil
        }

        // CRITICAL HARDWARE SAFETY: Synchronously restore AppleSMC to Auto before module disable or app quit!
        restoreSMCAutoSynchronouslyIfControlling()
    }

    private func restoreSMCAutoSynchronouslyIfControlling() {
        let wasControlling = hasFans && (
            activeMode != .auto
            || scheduleEnabled
            || safetyOverrideActive
            || !fans.allSatisfy { $0.mode == .auto }
        )
        guard wasControlling, unattendedControlReady else { return }
        let exePath = Self.currentExecutablePath()
        _ = Self.runProcess("/usr/bin/sudo", arguments: ["-n", exePath, "--smc-set", "auto"])
    }

    private func refreshFullHardwareStateAndReapplyActiveControl() async {
        let client = self.smc
        let exePath = Self.currentExecutablePath()

        async let smcSnapTask = Task.detached(priority: .userInitiated) { client.readSnapshot() }.value
        async let sudoCheckTask = Task.detached(priority: .utility) {
            Self.runProcess("/usr/bin/sudo", arguments: ["-n", exePath, "--smc-set", "--check"])
        }.value
        async let drivesTask = Self.probeExternalDrivesAsync()

        // Apply SMC temperatures & fan state immediately (~35ms) without waiting on diskutil external drive enumeration
        let (snap, sudoRes) = await (smcSnapTask, sudoCheckTask)
        guard isRunning, !isSystemSleeping else { return }

        self.unattendedControlReady = (sudoRes.exitCode == 0)
        self.sudoersFileInstalled = FileManager.default.fileExists(atPath: Self.sudoersPath)
        self.applySMCSnapshot(snap)

        let drives = await drivesTask
        guard isRunning, !isSystemSleeping else { return }
        self.externalDrives = drives
        self.maxExternalDriveTemp = drives.compactMap(\.temperatureC).max()
        self.rebuildCombinedSensors()
        self.updateCurveLiveTelemetry()

        reconfigurePollingTimers()
        reconfigureScheduleTimer()

        guard hasFans else { return }
        if scheduleEnabled {
            evaluateAndApplyScheduleIfNeeded(force: true)
        } else if (activeMode == .smartSilent || activeMode == .sensorCurve) && unattendedControlReady {
            resetCurveState()
            evaluateCurveIfNeeded(force: true)
        } else if activeMode == .constant && unattendedControlReady {
            let firstFan = fans.first
            let rpm = manualTargetRPM
                ?? Self.presetRPM(
                    for: activePreset,
                    minRPM: firstFan?.minRPM ?? 1000,
                    maxRPM: firstFan?.maxRPM ?? 4900
                )
            if let rpm {
                _ = await executeFanControl(mode: .manual, targetRPM: rpm, fanIndex: nil, silent: true)
            }
        }
    }

    /// UI calls `setUIActive(true)` in `ThermalView.onAppear` and `false` in `.onDisappear`.
    public func setUIActive(_ active: Bool) {
        guard Self.deviceSupportsFanControl else {
            isUIActive = false
            return
        }
        isUIActive = active
        if active {
            pollSMCSnapshot()
            refreshExternalDrives()
            refreshUnattendedStatus()
        }
        reconfigurePollingTimers()
    }

    /// MenuBarController can notify whether custom menu bar metrics need background SMC or external drive polling.
    public func setMenuBarNeedsThermal(smc: Bool, externalDrives: Bool) {
        menuBarNeedsSMC = smc
        menuBarNeedsExternalDrives = externalDrives
        if externalDrives && self.externalDrives.isEmpty && isRunning {
            refreshExternalDrives()
        }
        reconfigurePollingTimers()
    }

    public func refreshNow() {
        guard Self.deviceSupportsFanControl else { return }
        pollSMCSnapshot()
        refreshExternalDrives()
        refreshUnattendedStatus()
    }

    // MARK: - GCD Timers (Headless Mac mini Safe, Lazy & Low-Power)

    private func effectiveControlModeIsDynamic() -> Bool {
        if activeMode == .smartSilent || activeMode == .sensorCurve { return true }
        if scheduleEnabled {
            if let ruleID = activeScheduleRuleID,
               let rule = scheduleRules.first(where: { $0.id == ruleID }) {
                if rule.mode == "smart" || rule.mode == "curve" { return true }
                if rule.mode == "preset", let p = rule.preset, (p == .smartSilent || p == .sensorCurve) { return true }
                return false
            }
            return scheduleFallbackMode == .smartSilent || scheduleFallbackMode == .sensorCurve
        }
        return false
    }

    private func effectiveCurveProfile(for fanIndex: Int) -> (config: FanCurveConfig, isSmartSilent: Bool) {
        if scheduleEnabled {
            if activeScheduleIsSmartSilent {
                return (.smartSilentPreset, true)
            }
            if let schedCfg = activeScheduleCurveConfig {
                return (schedCfg, false)
            }
            if scheduleFallbackMode == .smartSilent {
                return (.smartSilentPreset, true)
            }
            return (fanCurveConfigs[fanIndex] ?? curveConfig, false)
        }
        if activeMode == .smartSilent {
            return (.smartSilentPreset, true)
        }
        return (fanCurveConfigs[fanIndex] ?? curveConfig, false)
    }

    private func isAnyCurveUsingExternalDrive() -> Bool {
        guard effectiveControlModeIsDynamic() else { return false }
        let checkConfig: (FanCurveConfig) -> Bool = { cfg in
            if cfg.sensor == .externalDriveMax || cfg.sensor == .hottest { return true }
            if cfg.sensor == .customKey, let key = cfg.customSensorKey, key.hasPrefix("EXT:") { return true }
            return false
        }
        let primary = effectiveCurveProfile(for: 0)
        if checkConfig(primary.config) { return true }
        if !primary.isSmartSilent {
            return fanCurveConfigs.values.contains(where: checkConfig)
        }
        return false
    }

    private func makeRepeatingGCDTimer(interval: TimeInterval, leewayMs: Int, handler: @escaping @MainActor () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + interval,
            repeating: interval,
            leeway: .milliseconds(leewayMs)
        )
        timer.setEventHandler {
            MainActor.assumeIsolated {
                handler()
            }
        }
        timer.resume()
        return timer
    }

    private func reconfigurePollingTimers() {
        guard isRunning else { return }
        let widgets = SettingsStore.shared.snapshot().menuBarWidgets
        let needsDynamicLoop = hasFans && effectiveControlModeIsDynamic()
        let needsSafetyWatch = hasFans && safetyGuardEnabled && (activeMode != .auto || scheduleEnabled)
        let needsSMCPoll = isUIActive
            || menuBarNeedsSMC
            || widgets.contains("cpuTemp")
            || widgets.contains("fanRPM")
            || needsDynamicLoop
            || needsSafetyWatch

        if needsSMCPoll && smcTimer == nil {
            smcTimer = makeRepeatingGCDTimer(interval: 3.0, leewayMs: 350) { [weak self] in
                self?.pollSMCSnapshot()
            }
        } else if !needsSMCPoll {
            smcTimer?.cancel()
            smcTimer = nil
        }

        let needsDrivePoll = isUIActive
            || menuBarNeedsExternalDrives
            || widgets.contains("extDriveTemp")
            || isAnyCurveUsingExternalDrive()

        if needsDrivePoll && driveTimer == nil {
            driveTimer = makeRepeatingGCDTimer(interval: 15.0, leewayMs: 1500) { [weak self] in
                self?.refreshExternalDrives()
            }
        } else if !needsDrivePoll {
            driveTimer?.cancel()
            driveTimer = nil
        }
    }

    private func reconfigureScheduleTimer() {
        guard isRunning, scheduleEnabled, hasFans else {
            scheduleTimer?.cancel()
            scheduleTimer = nil
            if !scheduleEnabled {
                activeScheduleRuleID = nil
                lastAppliedScheduleKey = nil
                activeScheduleCurveConfig = nil
                activeScheduleIsSmartSilent = false
            }
            return
        }
        if scheduleTimer == nil {
            scheduleTimer = makeRepeatingGCDTimer(interval: 30.0, leewayMs: 2500) { [weak self] in
                self?.evaluateAndApplyScheduleIfNeeded(force: false)
            }
        }
    }

    // MARK: - Snapshot Application, Ring Buffer, Sustained Safety Guard & Anti-Hunting Loop

    private func rebuildCombinedSensors() {
        let extSensors: [ThermalSensorReading] = externalDrives.compactMap { drive in
            guard let temp = drive.temperatureC else { return nil }
            return ThermalSensorReading(
                key: "EXT:\(drive.bsdName)",
                label: "\(drive.displayName) (\(drive.busType))",
                group: .externalDrive,
                temperatureC: temp
            )
        }
        self.sensors = smcSensors + extSensors
    }

    private func applySMCSnapshot(_ snap: AppleSMCClient.Snapshot) {
        guard !isSystemSleeping else { return }
        self.smcSensors = snap.sensors
        self.cpuAvgTemp = snap.cpuAvg
        self.cpuMaxTemp = snap.cpuMax
        self.gpuTemp = snap.gpuTemp
        self.ssdTemp = snap.ssdTemp
        self.batteryTemp = snap.batteryTemp
        self.socTemp = snap.socTemp
        self.compositeTemp = snap.compositeTemp
        self.dcInPowerWatts = snap.dcInPowerWatts
        self.systemPowerWatts = snap.systemPowerWatts
        rebuildCombinedSensors()

        let effectiveMode: FanControlMode = scheduleEnabled ? .scheduled : activeMode
        self.fans = snap.fans.map { $0.withControlMode(effectiveMode, totalFanCount: snap.fans.count) }
        let prevHasFans = self.hasFans
        self.hasFans = snap.hasFans
        syncActivePreset(from: self.fans)

        if !prevHasFans && snap.hasFans {
            self.reconfigureScheduleTimer()
            self.reconfigurePollingTimers()
        }

        evaluateSafetyGuardOnTick()

        if !safetyOverrideActive && !safetyOverridePendingRetry && hasFans && effectiveControlModeIsDynamic() {
            evaluateCurveIfNeeded(force: false)
        } else {
            stepPassiveSmoothingPreview()
            updateCurveLiveTelemetry()
        }

        appendHistorySampleIfNeeded()
    }

    private var packageSafetyTempC: Double? {
        [cpuAvgTemp, compositeTemp, gpuTemp].compactMap { $0 }.max()
    }

    private func stepPassiveSmoothingPreview() {
        let now = Date().timeIntervalSince1970
        if lastPassiveStepTimestamp > 0 && (now - lastPassiveStepTimestamp) < 1.0 {
            return
        }
        let dt = lastPassiveStepTimestamp > 0 ? min(max(now - lastPassiveStepTimestamp, 0.2), 8.0) : 0.5
        lastPassiveStepTimestamp = now

        let previewCfg = (activeMode == .smartSilent) ? FanCurveConfig.smartSilentPreset : curveConfig(for: 0)
        guard let raw = resolveCurveSensorTemperature(for: previewCfg)?.tempC ?? compositeTemp ?? cpuAvgTemp else { return }
        let firstFan = fans.first
        _ = passiveTelemetryController.step(
            rawTempC: raw,
            cpuPeakTempC: packageSafetyTempC,
            dt: dt,
            config: previewCfg,
            hardwareMinRPM: firstFan?.minRPM ?? 1000,
            hardwareMaxRPM: firstFan?.maxRPM ?? 4900,
            safetyEnabled: safetyGuardEnabled,
            safetyThresholdC: safetyTempC
        )
    }

    private func appendHistorySampleIfNeeded() {
        let now = Date().timeIntervalSince1970
        guard now - lastHistoryTimestamp >= 2.5 else { return }
        lastHistoryTimestamp = now

        let sample = ThermalHistorySample(
            timestamp: now,
            cpuAvg: cpuAvgTemp,
            cpuMax: cpuMaxTemp,
            gpuTemp: gpuTemp,
            ssdTemp: ssdTemp,
            extDriveTemp: maxExternalDriveTemp,
            smoothedControlTemp: curveSmoothedTempC ?? compositeTemp,
            fan0RPM: fans.first?.actualRPM
        )
        historySamples.append(sample)
        if historySamples.count > Self.maxHistorySamples {
            historySamples.removeFirst(historySamples.count - Self.maxHistorySamples)
        }
    }

    private func syncActivePreset(from fans: [FanReading]) {
        guard !isApplyingFanChange else { return }
        guard !safetyOverrideActive else { return }
        if activeMode == .smartSilent {
            if activePreset != .smartSilent { activePreset = .smartSilent }
            return
        }
        if activeMode == .sensorCurve {
            if activePreset != .sensorCurve { activePreset = .sensorCurve }
            return
        }
        if scheduleEnabled {
            return
        }
        guard !fans.isEmpty else {
            if activePreset != .auto { activePreset = .auto }
            if activeMode != .auto { activeMode = .auto }
            return
        }
        // Only treat hardware state as Auto when ALL fans are in automatic mode
        if fans.allSatisfy({ $0.mode == .auto }) {
            if activePreset != .auto { activePreset = .auto }
            if activeMode != .auto { activeMode = .auto }
        } else if activePreset == .auto, let manualFan = fans.first(where: { $0.mode == .manual }) ?? fans.first {
            activeMode = .constant
            let span = max(1, manualFan.maxRPM - manualFan.minRPM)
            let quietRPM = manualFan.minRPM + Int(Double(span) * 0.25)
            let balancedRPM = manualFan.minRPM + Int(Double(span) * 0.50)
            let coolRPM = manualFan.minRPM + Int(Double(span) * 0.80)
            if abs(manualFan.targetRPM - quietRPM) <= 100 {
                activePreset = .quiet
            } else if abs(manualFan.targetRPM - balancedRPM) <= 100 {
                activePreset = .balanced
            } else if abs(manualFan.targetRPM - coolRPM) <= 100 {
                activePreset = .cool
            } else if abs(manualFan.targetRPM - manualFan.maxRPM) <= 100 {
                activePreset = .max
            } else {
                activePreset = .constant
            }
        }
    }

    private func pollSMCSnapshot() {
        guard !isSystemSleeping else { return }
        let gen = self.sleepGeneration
        let client = self.smc
        Task.detached(priority: .utility) {
            let snap = client.readSnapshot()
            await MainActor.run { [weak self] in
                guard let self, self.sleepGeneration == gen, !self.isSystemSleeping else { return }
                self.applySMCSnapshot(snap)
            }
        }
    }

    // MARK: - High-Temperature Safety Protection (Sustained Confirmation Against 1-Sec Boost False Alarms)

    /// Pure deterministic safety guard evaluator (supports unit tests).
    /// Triggers when `cpuMaxTempC >= thresholdC`, and holds until cooled to `thresholdC - releaseMarginC`.
    public nonisolated static func evaluateSafetyGuard(
        enabled: Bool,
        cpuMaxTempC: Double?,
        thresholdC: Double,
        currentlyActive: Bool,
        releaseMarginC: Double = ThermalFanModule.safetyReleaseMarginC
    ) -> Bool {
        guard enabled, let temp = cpuMaxTempC else { return false }
        if temp >= thresholdC {
            return true
        }
        if currentlyActive {
            return temp > (thresholdC - max(1.0, releaseMarginC))
        }
        return false
    }

    private func evaluateSafetyGuardOnTick() {
        let isUnderCustomControl = (activeMode != .auto)
            || scheduleEnabled
            || fans.contains(where: { $0.mode == .manual })

        guard hasFans, (isUnderCustomControl || safetyOverrideActive || safetyOverridePendingRetry) else {
            sustainedSafetySeconds = 0
            sustainedExtremeHotspotSeconds = 0
            lastSafetyCheckTimestamp = 0
            safetyOverridePendingRetry = false
            if safetyOverrideActive {
                safetyOverrideActive = false
                safetyOverrideReason = nil
            }
            return
        }

        let now = Date().timeIntervalSince1970
        let dt: Double
        if lastSafetyCheckTimestamp > 0 {
            dt = min(max(now - lastSafetyCheckTimestamp, 0.0), 8.0)
        } else {
            dt = 0.0
        }
        lastSafetyCheckTimestamp = now

        // Evaluate `safetyTempC` (95°C) against true SoC package / CPU core mean (`cpuAvgTemp` / `compositeTemp` / `gpuTemp`)
        // so brief M4 single-core `TCMz` turbo boosts (`97–102°C` while cores average `77°C`) never false-blast to 4900 RPM!
        let pkgTemp = packageSafetyTempC
        let instantPackageTrigger = Self.evaluateSafetyGuard(
            enabled: safetyGuardEnabled,
            cpuMaxTempC: pkgTemp,
            thresholdC: safetyTempC,
            currentlyActive: safetyOverrideActive
        )

        if safetyGuardEnabled, let pkg = pkgTemp, pkg >= safetyTempC {
            sustainedSafetySeconds += dt
        } else {
            sustainedSafetySeconds = max(0, sustainedSafetySeconds - dt)
        }

        // Secondary hardware ceiling on raw `TCMz` (`>= 106°C` sustained >= 15s, matching iFanControl's 110°C critical ceiling)
        let extremeCeilingC = max(106.0, safetyTempC + 11.0)
        if safetyGuardEnabled, let rawPeak = cpuMaxTemp, rawPeak >= extremeCeilingC {
            sustainedExtremeHotspotSeconds += dt
        } else {
            sustainedExtremeHotspotSeconds = max(0, sustainedExtremeHotspotSeconds - dt)
        }
        let extremeTrigger = safetyGuardEnabled && (sustainedExtremeHotspotSeconds >= 15.0)

        let shouldOverride: Bool
        if safetyOverrideActive {
            let hotspotStillHot = safetyGuardEnabled && ((cpuMaxTemp ?? 0) > (extremeCeilingC - Self.safetyReleaseMarginC)) && sustainedExtremeHotspotSeconds > 0
            shouldOverride = instantPackageTrigger || hotspotStillHot
        } else {
            shouldOverride = (instantPackageTrigger && sustainedSafetySeconds >= 6.0) || extremeTrigger
        }

        if shouldOverride && (!safetyOverrideActive || safetyOverridePendingRetry) {
            guard !isApplyingSafetyOverride else { return }
            isApplyingSafetyOverride = true
            safetyOverridePendingRetry = true
            let displayTemp = pkgTemp ?? cpuMaxTemp
            let tempStr = displayTemp.map { String(format: "%.1f°C", $0) } ?? "--"
            let reason = "高温保护已触发（核心均温 \(tempStr) ≥ \(Int(safetyTempC))°C），风扇已接管强冷"
            let maxCoolingRPM = fans.map(\.maxRPM).max() ?? 4900
            if !safetyOverrideActive {
                curveControlStatusText = "高温保护触发中…"
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.isApplyingSafetyOverride = false }
                let res = await self.executeFanControl(mode: .manual, targetRPM: maxCoolingRPM, fanIndex: nil, silent: true)
                if res.success {
                    let wasActive = self.safetyOverrideActive
                    self.safetyOverrideActive = true
                    self.safetyOverridePendingRetry = false
                    self.curveControlStatusText = "高温保护满速强冷中"
                    self.safetyOverrideReason = reason
                    if !wasActive {
                        NotificationCenter.default.post(
                            name: Self.showHUDNotification,
                            object: nil,
                            userInfo: ["title": reason]
                        )
                    }
                    return
                }
                let autoRes = await self.executeFanControl(mode: .auto, targetRPM: nil, fanIndex: nil, silent: true)
                if autoRes.success {
                    let wasActive = self.safetyOverrideActive
                    self.safetyOverrideActive = true
                    self.safetyOverridePendingRetry = false
                    self.curveControlStatusText = "高温保护自动强冷中"
                    self.safetyOverrideReason = reason
                    if !wasActive {
                        NotificationCenter.default.post(
                            name: Self.showHUDNotification,
                            object: nil,
                            userInfo: ["title": reason]
                        )
                    }
                } else {
                    // Keep safetyOverrideActive = false and safetyOverridePendingRetry = true
                    // so the very next tick retries max-RPM override instead of stalling at low RPM.
                    self.safetyOverrideActive = false
                    self.safetyOverridePendingRetry = true
                }
            }
        } else if !shouldOverride && (safetyOverrideActive || safetyOverridePendingRetry) {
            let wasActive = safetyOverrideActive
            safetyOverrideActive = false
            safetyOverridePendingRetry = false
            safetyOverrideReason = nil
            sustainedSafetySeconds = 0
            sustainedExtremeHotspotSeconds = 0
            guard wasActive else { return }
            NotificationCenter.default.post(
                name: Self.showHUDNotification,
                object: nil,
                userInfo: ["title": "温度已回落，已退出高温强冷保护"]
            )
            // Restore configured control mode cleanly
            if scheduleEnabled {
                evaluateAndApplyScheduleIfNeeded(force: true)
            } else if activeMode == .smartSilent || activeMode == .sensorCurve {
                evaluateCurveIfNeeded(force: true)
            } else if activeMode == .constant, let rpm = manualTargetRPM {
                Task { _ = await self.executeFanControl(mode: .manual, targetRPM: rpm, fanIndex: nil, silent: true) }
            } else {
                Task { _ = await self.executeFanControl(mode: .auto, targetRPM: nil, fanIndex: nil, silent: true) }
            }
        }
    }

    // MARK: - Smart Quiet 24/7 ("省心托管") & Dynamic Curve Engine

    public func curveConfig(for fanIndex: Int) -> FanCurveConfig {
        effectiveCurveProfile(for: fanIndex).config
    }

    public func updateCurveConfig(_ config: FanCurveConfig, for fanIndex: Int? = nil) {
        if let idx = fanIndex {
            fanCurveConfigs[idx] = config
        } else {
            curveConfig = config
        }
    }

    // MARK: - Renamable Curve Preset Slots (iFanControl Preset A / B / C Parity)

    public func selectCurvePresetSlot(_ index: Int, fanIndex: Int? = nil) {
        guard curvePresetSlots.indices.contains(index) else { return }
        suppressPresetSlotSync = true
        activeCurvePresetSlotIndex = index
        let chosen = curvePresetSlots[index].config
        suppressPresetSlotSync = false
        updateCurveConfig(chosen, for: fanIndex)
        persistFanConfig()
    }

    public func renameCurvePresetSlot(_ index: Int, name: String) {
        guard curvePresetSlots.indices.contains(index) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        curvePresetSlots[index].name = trimmed
    }

    public func resetCurvePresetSlot(_ index: Int) {
        let defaults = FanCurvePresetSlot.defaultSlots()
        guard curvePresetSlots.indices.contains(index), defaults.indices.contains(index) else { return }
        curvePresetSlots[index].config = defaults[index].config
        if activeCurvePresetSlotIndex == index {
            updateCurveConfig(defaults[index].config, for: nil)
        }
    }

    private func scheduleDebouncedCurveEvaluation() {
        curveConfigDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, self.effectiveControlModeIsDynamic() else { return }
            self.curveConfigDebounceWorkItem = nil
            // Preserve smoothed temperature history across live user curve edits!
            self.reapplyEditedCurvePreservingSmoothing()
        }
        curveConfigDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func reapplyEditedCurvePreservingSmoothing() {
        guard hasFans, !isApplyingFanChange, !safetyOverrideActive, !isSystemSleeping else { return }
        var updates: [(fanIndex: Int, targetRPM: Int)] = []

        for fan in fans {
            let profile = effectiveCurveProfile(for: fan.index)
            let fallbackTemp = resolveCurveSensorTemperature(for: profile.config)?.tempC ?? profile.config.startTempC
            var ctrl = controllersByFan[fan.index] ?? (profile.isSmartSilent ? .smartSilent : .standard)
            ctrl.adoptParameters(from: profile.isSmartSilent ? .smartSilent : .standard)
            let stepRes = ctrl.retargetForUserEdit(
                config: profile.config,
                fallbackTempC: fallbackTemp,
                hardwareMinRPM: fan.minRPM,
                hardwareMaxRPM: fan.maxRPM
            )
            controllersByFan[fan.index] = ctrl
            if fan.index == 0 {
                curveRawSensorTempC = stepRes.rawTempC
                curveSmoothedTempC = stepRes.smoothedTempC
                curveCurrentSensorTempC = stepRes.smoothedTempC
                curveComputedTargetRPM = stepRes.targetRPM
                curveControlStatusText = stepRes.statusDisplayText
            }
            if stepRes.shouldWrite {
                updates.append((fan.index, stepRes.targetRPM))
            }
        }

        guard !updates.isEmpty else { return }
        lastCurveWriteTimestamp = Date().timeIntervalSince1970
        let allSame = updates.count == fans.count && Set(updates.map(\.targetRPM)).count == 1
        let batch: [(mode: FanMode, targetRPM: Int?, fanIndex: Int?)] = allSame
            ? [(mode: .manual, targetRPM: updates[0].targetRPM, fanIndex: nil)]
            : updates.map { (mode: .manual, targetRPM: $0.targetRPM, fanIndex: $0.fanIndex) }

        Task { [weak self] in
            _ = await self?.executeFanControlBatch(commands: batch, silent: true)
        }
    }

    /// One-click activation of 24/7 Smart Quiet ("省心托管") mode.
    public func activateSmartSilentMode(fanIndex: Int? = nil) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.activateSmartSilentModeAsync(fanIndex: fanIndex)
            if ok {
                NotificationCenter.default.post(
                    name: Self.showHUDNotification,
                    object: nil,
                    userInfo: ["title": "已开启省心托管 · 常驻无感静音"]
                )
            }
        }
    }

    @discardableResult
    public func activateSmartSilentModeAsync(fanIndex: Int? = nil) async -> Bool {
        await activateDynamicProfileAsync(
            mode: .smartSilent,
            preset: .smartSilent,
            explicitConfig: nil,
            fanIndex: fanIndex
        )
    }

    public func activateCurveMode(config: FanCurveConfig? = nil, fanIndex: Int? = nil) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.activateCurveModeAsync(config: config, fanIndex: fanIndex)
            if ok {
                NotificationCenter.default.post(
                    name: Self.showHUDNotification,
                    object: nil,
                    userInfo: ["title": "已启用温控曲线模式"]
                )
            }
        }
    }

    /// Activates dynamic temperature curve mode, bundling `/etc/sudoers.d/kktool-smc` installation
    /// and the initial `--smc-set` into ONE single admin prompt if `unattendedControlReady == false`,
    /// and leaving `activeMode` / `activePreset` untouched if the user cancels authorization.
    @discardableResult
    public func activateCurveModeAsync(config: FanCurveConfig? = nil, fanIndex: Int? = nil) async -> Bool {
        await activateDynamicProfileAsync(
            mode: .sensorCurve,
            preset: .sensorCurve,
            explicitConfig: config,
            fanIndex: fanIndex
        )
    }

    private func activateDynamicProfileAsync(
        mode: FanControlMode,
        preset: FanPreset,
        explicitConfig: FanCurveConfig?,
        fanIndex: Int?
    ) async -> Bool {
        // Ensure live SMC sensors & fan bounds are populated if called immediately on cold launch before background poll completes
        if smcSensors.isEmpty || (compositeTemp == nil && cpuAvgTemp == nil) || !hasFans {
            let client = self.smc
            let freshSnap = await Task.detached(priority: .userInitiated) { client.readSnapshot() }.value
            self.applySMCSnapshot(freshSnap)
        }

        guard hasFans else {
            lastError = "当前 Mac 无内置风扇"
            return false
        }

        curveConfigDebounceWorkItem?.cancel()
        curveConfigDebounceWorkItem = nil

        if mode == .sensorCurve, let cfg = explicitConfig {
            suppressCurveDidSetEvaluation = true
            updateCurveConfig(cfg, for: fanIndex)
            suppressCurveDidSetEvaluation = false
        }

        let isSmart = (mode == .smartSilent)
        let targetFanList: [FanReading] = {
            if let idx = fanIndex, let matched = fans.first(where: { $0.index == idx }) {
                return [matched]
            }
            return fans
        }()

        var updates: [(fanIndex: Int, targetRPM: Int, controller: ThermalCurveController, stepResult: ThermalControlStepResult)] = []
        for fan in targetFanList {
            let cfg: FanCurveConfig = isSmart
                ? .smartSilentPreset
                : (fanCurveConfigs[fan.index] ?? curveConfig)
            let rawTemp = resolveCurveSensorTemperature(for: cfg)?.tempC ?? compositeTemp ?? cpuAvgTemp ?? 45.0
            // Seed initial smoothed temp from passive preview only if realistic (> 28°C), else seed directly with real live `rawTemp`
            var ctrl: ThermalCurveController = isSmart ? .smartSilent : .standard
            if let previewSmooth = passiveTelemetryController.smoothedTempC, previewSmooth > 28.0 {
                _ = ctrl.step(
                    rawTempC: previewSmooth,
                    cpuPeakTempC: packageSafetyTempC,
                    dt: 0.5,
                    config: cfg,
                    hardwareMinRPM: fan.minRPM,
                    hardwareMaxRPM: fan.maxRPM,
                    safetyEnabled: safetyGuardEnabled,
                    safetyThresholdC: safetyTempC
                )
            }
            let stepRes = ctrl.step(
                rawTempC: rawTemp,
                cpuPeakTempC: packageSafetyTempC,
                dt: 0.2,
                config: cfg,
                hardwareMinRPM: fan.minRPM,
                hardwareMaxRPM: fan.maxRPM,
                safetyEnabled: safetyGuardEnabled,
                safetyThresholdC: safetyTempC
            )
            updates.append((fan.index, stepRes.targetRPM, ctrl, stepRes))
        }

        let batchCommands: [(mode: FanMode, targetRPM: Int?, fanIndex: Int?)]
        if updates.count == fans.count, let first = updates.first, Set(updates.map(\.targetRPM)).count == 1 {
            batchCommands = [(mode: .manual, targetRPM: first.targetRPM, fanIndex: nil)]
        } else {
            batchCommands = updates.map { (mode: .manual, targetRPM: $0.targetRPM, fanIndex: $0.fanIndex) }
        }

        let outcome = await executeFanControlBatch(commands: batchCommands, silent: false)
        guard outcome.success else {
            // Clean cancellation/failure: do NOT mutate activeMode / activePreset!
            persistFanConfig()
            return false
        }

        if scheduleEnabled {
            isSuppressingScheduleObserver = true
            scheduleEnabled = false
            isSuppressingScheduleObserver = false
            reconfigureScheduleTimer()
        }
        activeMode = mode
        activePreset = preset
        for u in updates {
            controllersByFan[u.fanIndex] = u.controller
        }
        if let firstUpdate = updates.first {
            curveRawSensorTempC = firstUpdate.stepResult.rawTempC
            curveSmoothedTempC = firstUpdate.stepResult.smoothedTempC
            curveCurrentSensorTempC = firstUpdate.stepResult.smoothedTempC
            curveComputedTargetRPM = firstUpdate.stepResult.targetRPM
            curveControlStatusText = firstUpdate.stepResult.statusDisplayText
            passiveTelemetryController = firstUpdate.controller
        }
        let now = Date().timeIntervalSince1970
        lastControllerStepTimestamp = now
        lastCurveWriteTimestamp = now
        persistFanConfig()
        reconfigurePollingTimers()
        return true
    }

    public func sensorTemperature(for sensor: FanCurveSensor, customKey: String? = nil) -> Double? {
        switch sensor {
        case .compositePackage:
            return compositeTemp ?? cpuAvgTemp
        case .cpuAvg:
            return cpuAvgTemp
        case .cpuMax:
            return cpuMaxTemp ?? cpuAvgTemp
        case .gpu:
            return gpuTemp
        case .ssd:
            return ssdTemp
        case .externalDriveMax:
            return maxExternalDriveTemp
        case .soc:
            return socTemp
        case .hottest:
            return [cpuMaxTemp, cpuAvgTemp, gpuTemp, ssdTemp, maxExternalDriveTemp, socTemp].compactMap { $0 }.max()
        case .customKey:
            guard let key = customKey, !key.isEmpty else { return compositeTemp ?? cpuAvgTemp }
            return sensors.first(where: { $0.key == key })?.temperatureC
        }
    }

    /// Resolves the live temperature for a curve sensor, automatically falling back to `compositeTemp` / `cpuAvgTemp`
    /// with a one-time warning if an external drive or custom sensor is unplugged/unavailable.
    private func resolveCurveSensorTemperature(for cfg: FanCurveConfig) -> (tempC: Double, usedFallback: Bool)? {
        if let direct = sensorTemperature(for: cfg.sensor, customKey: cfg.customSensorKey) {
            if didWarnSensorFallback {
                didWarnSensorFallback = false
                curveSensorFallbackNote = nil
            }
            return (direct, false)
        }

        if let fallbackCPU = compositeTemp ?? cpuAvgTemp ?? cpuMaxTemp ?? socTemp {
            if !didWarnSensorFallback && effectiveControlModeIsDynamic() {
                didWarnSensorFallback = true
                let note = "目标传感器（如外置硬盘）已断开，温控曲线已自动回退至 SoC 综合温度"
                curveSensorFallbackNote = note
                NotificationCenter.default.post(
                    name: Self.showHUDNotification,
                    object: nil,
                    userInfo: ["title": note]
                )
            }
            return (fallbackCPU, true)
        }
        return nil
    }

    private func resetCurveState() {
        controllersByFan.removeAll()
        lastControllerStepTimestamp = 0
        lastCurveWriteTimestamp = 0
    }

    private func updateCurveLiveTelemetry() {
        let primary = effectiveCurveProfile(for: 0)
        let resolved = resolveCurveSensorTemperature(for: primary.config)
        let rawTemp = resolved?.tempC
        curveRawSensorTempC = rawTemp

        let activeSmooth = controllersByFan[0]?.smoothedTempC ?? passiveTelemetryController.smoothedTempC ?? rawTemp
        curveSmoothedTempC = activeSmooth
        curveCurrentSensorTempC = activeSmooth ?? rawTemp

        if let first = fans.first {
            if let ctrlApplied = controllersByFan[0]?.appliedRPM, effectiveControlModeIsDynamic() {
                curveComputedTargetRPM = ctrlApplied
            } else if let temp = activeSmooth ?? rawTemp {
                curveComputedTargetRPM = primary.config.evaluateTargetRPM(
                    temperatureC: temp,
                    hardwareMinRPM: first.minRPM,
                    hardwareMaxRPM: first.maxRPM
                )
            } else {
                curveComputedTargetRPM = nil
            }
        } else {
            curveComputedTargetRPM = nil
        }
    }

    private func evaluateCurveIfNeeded(force: Bool, interactiveFallback: Bool = false) {
        guard hasFans, !isApplyingFanChange, !safetyOverrideActive, !isSystemSleeping else {
            updateCurveLiveTelemetry()
            return
        }

        let now = Date().timeIntervalSince1970
        if !force && lastControllerStepTimestamp > 0 && (now - lastControllerStepTimestamp) < 1.8 {
            updateCurveLiveTelemetry()
            return
        }

        let dt = lastControllerStepTimestamp > 0 ? min(max(now - lastControllerStepTimestamp, 0.2), 8.0) : 0.5
        lastControllerStepTimestamp = now

        var updates: [(fanIndex: Int, targetRPM: Int)] = []
        var fallbackAutoFans: [Int] = []

        for fan in fans {
            let profile = effectiveCurveProfile(for: fan.index)
            guard let resolved = resolveCurveSensorTemperature(for: profile.config) else {
                fallbackAutoFans.append(fan.index)
                continue
            }

            var ctrl = controllersByFan[fan.index] ?? (profile.isSmartSilent ? .smartSilent : .standard)
            ctrl.adoptParameters(from: profile.isSmartSilent ? .smartSilent : .standard)
            let stepRes = ctrl.step(
                rawTempC: resolved.tempC,
                cpuPeakTempC: packageSafetyTempC,
                dt: dt,
                config: profile.config,
                hardwareMinRPM: fan.minRPM,
                hardwareMaxRPM: fan.maxRPM,
                safetyEnabled: safetyGuardEnabled,
                safetyThresholdC: safetyTempC
            )
            controllersByFan[fan.index] = ctrl

            if fan.index == 0 {
                curveRawSensorTempC = stepRes.rawTempC
                curveSmoothedTempC = stepRes.smoothedTempC
                curveCurrentSensorTempC = stepRes.smoothedTempC
                curveComputedTargetRPM = stepRes.targetRPM
                curveControlStatusText = stepRes.statusDisplayText
                // Keep passive preview controller in sync with active smoothed state
                passiveTelemetryController = ctrl
                lastPassiveStepTimestamp = now
            }

            if stepRes.shouldWrite || force {
                updates.append((fan.index, stepRes.targetRPM))
            }
        }

        if !fallbackAutoFans.isEmpty && updates.isEmpty {
            lastCurveWriteTimestamp = now
            let cmds = fallbackAutoFans.map { (mode: FanMode.auto, targetRPM: nil as Int?, fanIndex: $0 as Int?) }
            Task { [weak self] in
                _ = await self?.executeFanControlBatch(commands: cmds, silent: true)
            }
            return
        }

        guard !updates.isEmpty else { return }
        lastCurveWriteTimestamp = now

        let allSameTarget = updates.count == fans.count && Set(updates.map(\.targetRPM)).count == 1
        let silent = !interactiveFallback
        let batchCommands: [(mode: FanMode, targetRPM: Int?, fanIndex: Int?)]
        if allSameTarget, let first = updates.first {
            batchCommands = [(mode: .manual, targetRPM: first.targetRPM, fanIndex: nil)]
        } else {
            batchCommands = updates.map { (mode: .manual, targetRPM: $0.targetRPM, fanIndex: $0.fanIndex) }
        }

        Task { [weak self] in
            guard let self else { return }
            _ = await self.executeFanControlBatch(commands: batchCommands, silent: silent)
        }
    }

    // MARK: - MCP Tools

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "thermal_status",
                description: "Get live AppleSMC CPU/GPU/SSD/battery/SoC/composite temperatures, raw vs smoothed control temperature, power watts, external NVMe/USB drive temperatures, multi-fan RPM/mode/percentage, curve config & preset slots, high-temp safety guard, and schedule status.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "include_all_sensors": ["type": "boolean", "description": "Include full list of all SMC + external drive temperature sensors (default false)"]
                    ]
                ],
                isWriteOperation: false,
                handler: { [weak self] args in
                    guard let self else { throw KKError("ThermalFanModule unavailable") }
                    let includeAll = (args["include_all_sensors"] as? Bool) ?? false
                    let smcSnap = await Task.detached(priority: .utility) { self.smc.readSnapshot() }.value
                    let drives = await Self.probeExternalDrivesAsync()

                    await MainActor.run {
                        self.externalDrives = drives
                        self.maxExternalDriveTemp = drives.compactMap(\.temperatureC).max()
                        self.applySMCSnapshot(smcSnap)
                    }

                    return await MainActor.run {
                        let activeRuleName = self.scheduleRules.first(where: { $0.id == self.activeScheduleRuleID })?.name
                        var result: [String: Any] = [
                            "has_fans": self.hasFans,
                            "active_mode": self.activeMode.rawValue,
                            "active_preset": self.activePreset.rawValue,
                            "fans": self.fans.map { $0.toDictionary() },
                            "external_drives": self.externalDrives.map { $0.toDictionary() },
                            "sensor_count": self.sensors.count,
                            "history_count": self.historySamples.count,
                            "curve_config": self.curveConfig.toDictionary(),
                            "curve_preset_slots": self.curvePresetSlots.map { $0.toDictionary() },
                            "curve_control_status": self.curveControlStatusText,
                            "safety_guard": [
                                "enabled": self.safetyGuardEnabled,
                                "threshold_c": self.safetyTempC,
                                "override_active": self.safetyOverrideActive,
                                "reason": (self.safetyOverrideReason as Any?) ?? NSNull()
                            ] as [String: Any],
                            "schedule_enabled": self.scheduleEnabled,
                            "schedule_fallback_mode": self.scheduleFallbackMode.rawValue,
                            "unattended_ready": self.unattendedControlReady
                        ]
                        if let v = self.cpuAvgTemp { result["cpu_avg_c"] = (v * 10).rounded() / 10 }
                        if let v = self.cpuMaxTemp { result["cpu_max_c"] = (v * 10).rounded() / 10 }
                        if let v = self.gpuTemp { result["gpu_c"] = (v * 10).rounded() / 10 }
                        if let v = self.ssdTemp { result["ssd_c"] = (v * 10).rounded() / 10 }
                        if let v = self.batteryTemp { result["battery_c"] = (v * 10).rounded() / 10 }
                        if let v = self.socTemp { result["soc_c"] = (v * 10).rounded() / 10 }
                        if let v = self.compositeTemp { result["composite_c"] = (v * 10).rounded() / 10 }
                        if let v = self.maxExternalDriveTemp { result["max_external_drive_c"] = (v * 10).rounded() / 10 }
                        if let v = self.dcInPowerWatts { result["dc_in_power_w"] = (v * 10).rounded() / 10 }
                        if let v = self.systemPowerWatts { result["system_power_w"] = (v * 10).rounded() / 10 }
                        if let v = self.curveCurrentSensorTempC { result["curve_sensor_temp_c"] = (v * 10).rounded() / 10 }
                        if let v = self.curveRawSensorTempC { result["curve_raw_temp_c"] = (v * 10).rounded() / 10 }
                        if let v = self.curveSmoothedTempC { result["curve_smoothed_temp_c"] = (v * 10).rounded() / 10 }
                        if let v = self.curveComputedTargetRPM { result["curve_target_rpm"] = v }
                        if let activeName = activeRuleName { result["active_schedule_rule"] = activeName }
                        if includeAll {
                            result["sensors"] = self.sensors.map { $0.toDictionary() }
                        }
                        return result
                    }
                }
            ),
            KKMCPTool(
                name: "fan_set",
                description: "Set fan control mode: smart/smartSilent (24/7 Smart Quiet mode), auto, manual/constant (with target_rpm), preset (smartSilent/auto/quiet/balanced/cool/max), or curve (activates sensor temperature curve). Requires root/unattended authorization.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "mode": ["type": "string", "enum": ["smart", "smartSilent", "auto", "manual", "constant", "preset", "curve"], "description": "Fan control mode"],
                        "target_rpm": ["type": "integer", "description": "Target RPM when mode is manual/constant"],
                        "preset": ["type": "string", "enum": ["smartSilent", "auto", "quiet", "balanced", "cool", "max"], "description": "Preset name when mode is preset"],
                        "fan_index": ["type": "integer", "description": "Optional fan index (default all fans)"]
                    ],
                    "required": ["mode"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("ThermalFanModule unavailable") }
                    guard let modeStr = (args["mode"] as? String)?.lowercased() else {
                        throw KKError("Missing 'mode' parameter", code: -32602)
                    }
                    let fanIndex = args["fan_index"] as? Int

                    switch modeStr {
                    case "smart", "smartsilent", "smart_silent":
                        let ok = await self.activateSmartSilentModeAsync(fanIndex: fanIndex)
                        if !ok {
                            let err = await MainActor.run { self.lastError ?? "Failed to activate Smart Quiet mode" }
                            throw KKError(err)
                        }
                        return await MainActor.run {
                            [
                                "success": true,
                                "mode": "smartSilent",
                                "curve_config": FanCurveConfig.smartSilentPreset.toDictionary(),
                                "target_rpm": (self.curveComputedTargetRPM as Any?) ?? NSNull()
                            ]
                        }

                    case "auto":
                        let outcome = await self.executeFanControl(mode: .auto, targetRPM: nil, fanIndex: fanIndex, silent: false)
                        if !outcome.success { throw KKError(outcome.message) }
                        await MainActor.run {
                            if self.scheduleEnabled {
                                self.isSuppressingScheduleObserver = true
                                self.scheduleEnabled = false
                                self.isSuppressingScheduleObserver = false
                                self.reconfigureScheduleTimer()
                            }
                            self.activeMode = .auto
                            self.activePreset = .auto
                            self.manualTargetRPM = nil
                            self.persistFanConfig()
                            self.reconfigurePollingTimers()
                        }
                        return ["success": true, "mode": "auto", "message": outcome.message]

                    case "manual", "constant":
                        guard let targetRPM = args["target_rpm"] as? Int else {
                            throw KKError("target_rpm is required when mode is '\(modeStr)'", code: -32602)
                        }
                        let outcome = await self.executeFanControl(mode: .manual, targetRPM: targetRPM, fanIndex: fanIndex, silent: false)
                        if !outcome.success { throw KKError(outcome.message) }
                        await MainActor.run {
                            if self.scheduleEnabled {
                                self.isSuppressingScheduleObserver = true
                                self.scheduleEnabled = false
                                self.isSuppressingScheduleObserver = false
                                self.reconfigureScheduleTimer()
                            }
                            self.activeMode = .constant
                            self.activePreset = .constant
                            self.manualTargetRPM = targetRPM
                            self.persistFanConfig()
                            self.reconfigurePollingTimers()
                        }
                        return ["success": true, "mode": "manual", "target_rpm": targetRPM, "message": outcome.message]

                    case "preset":
                        guard let rawPreset = (args["preset"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                            throw KKError("Invalid preset: expected smartSilent/auto/quiet/balanced/cool/max", code: -32602)
                        }
                        let loweredPreset = rawPreset.lowercased()
                        let parsedPreset: FanPreset? = {
                            if loweredPreset == "smart" || loweredPreset == "smartsilent" || loweredPreset == "smart_silent" {
                                return .smartSilent
                            }
                            return FanPreset(rawValue: rawPreset) ?? FanPreset(rawValue: loweredPreset)
                        }()
                        guard let preset = parsedPreset else {
                            throw KKError("Invalid preset: expected smartSilent/auto/quiet/balanced/cool/max", code: -32602)
                        }
                        if preset == .smartSilent {
                            let ok = await self.activateSmartSilentModeAsync(fanIndex: fanIndex)
                            if !ok {
                                let err = await MainActor.run { self.lastError ?? "Failed to activate Smart Quiet preset" }
                                throw KKError(err)
                            }
                            return await MainActor.run {
                                [
                                    "success": true,
                                    "mode": "preset",
                                    "preset": preset.rawValue,
                                    "target_rpm": (self.curveComputedTargetRPM as Any?) ?? NSNull()
                                ]
                            }
                        }
                        let computedRPM = await MainActor.run { () -> Int? in
                            let fan = fanIndex.flatMap { idx in self.fans.first(where: { $0.index == idx }) } ?? self.fans.first
                            guard let fan else { return nil }
                            return Self.presetRPM(for: preset, minRPM: fan.minRPM, maxRPM: fan.maxRPM)
                        }
                        if preset == .auto {
                            let outcome = await self.executeFanControl(mode: .auto, targetRPM: nil, fanIndex: fanIndex, silent: false)
                            if !outcome.success { throw KKError(outcome.message) }
                            await MainActor.run {
                                if self.scheduleEnabled {
                                    self.isSuppressingScheduleObserver = true
                                    self.scheduleEnabled = false
                                    self.isSuppressingScheduleObserver = false
                                    self.reconfigureScheduleTimer()
                                }
                                self.activeMode = .auto
                                self.activePreset = .auto
                                self.manualTargetRPM = nil
                                self.persistFanConfig()
                                self.reconfigurePollingTimers()
                            }
                            return ["success": true, "mode": "preset", "preset": preset.rawValue, "message": outcome.message]
                        }
                        guard let rpm = computedRPM else {
                            throw KKError("No controllable fans detected")
                        }
                        let outcome = await self.executeFanControl(mode: .manual, targetRPM: rpm, fanIndex: fanIndex, silent: false)
                        if !outcome.success { throw KKError(outcome.message) }
                        await MainActor.run {
                            if self.scheduleEnabled {
                                self.isSuppressingScheduleObserver = true
                                self.scheduleEnabled = false
                                self.isSuppressingScheduleObserver = false
                                self.reconfigureScheduleTimer()
                            }
                            self.activeMode = .constant
                            self.activePreset = preset
                            self.manualTargetRPM = rpm
                            self.persistFanConfig()
                            self.reconfigurePollingTimers()
                        }
                        return ["success": true, "mode": "preset", "preset": preset.rawValue, "target_rpm": rpm, "message": outcome.message]

                    case "curve", "sensorcurve":
                        let ok = await self.activateCurveModeAsync(config: nil, fanIndex: fanIndex)
                        if !ok {
                            let err = await MainActor.run { self.lastError ?? "Failed to activate sensor curve mode" }
                            throw KKError(err)
                        }
                        return await MainActor.run {
                            [
                                "success": true,
                                "mode": "sensorCurve",
                                "curve_config": self.curveConfig(for: fanIndex ?? 0).toDictionary(),
                                "target_rpm": (self.curveComputedTargetRPM as Any?) ?? NSNull()
                            ]
                        }

                    default:
                        throw KKError("Invalid mode: expected smart/auto/manual/constant/preset/curve", code: -32602)
                    }
                }
            ),
            KKMCPTool(
                name: "fan_curve_set",
                description: "Configure and optionally activate sensor-based dynamic fan temperature curve and high-temp safety protection.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "sensor": ["type": "string", "enum": ["compositePackage", "cpuAvg", "cpuMax", "gpu", "ssd", "externalDriveMax", "soc", "hottest", "customKey"]],
                        "custom_sensor_key": ["type": "string", "description": "Specific SMC sensor key or EXT:diskN when sensor is customKey"],
                        "start_temp_c": ["type": "number", "description": "Curve start temperature in Celsius (e.g. 50)"],
                        "max_temp_c": ["type": "number", "description": "Curve max temperature in Celsius (e.g. 85)"],
                        "min_rpm": ["type": "integer", "description": "Minimum curve RPM"],
                        "max_rpm": ["type": "integer", "description": "Maximum curve RPM"],
                        "hysteresis_c": ["type": "number", "description": "Cooldown hysteresis in Celsius (default 2.0)"],
                        "smooth_curve": ["type": "boolean", "description": "Use monotone S-curve interpolation across >=3 points"],
                        "safety_floor_rpm": ["type": "integer", "description": "Optional safety floor minimum RPM"],
                        "points": ["type": "array", "description": "Optional custom points [{temp_c, rpm}]", "items": ["type": "object"]],
                        "fan_index": ["type": "integer", "description": "Optional fan index for per-fan curve"],
                        "activate": ["type": "boolean", "description": "Activate sensorCurve mode immediately (default true)"],
                        "safety_guard_enabled": ["type": "boolean", "description": "Enable high-temperature safety override"],
                        "safety_temp_c": ["type": "number", "description": "High-temperature safety override threshold in Celsius (default 95)"]
                    ]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("ThermalFanModule unavailable") }
                    return await MainActor.run {
                        let fanIndex = args["fan_index"] as? Int
                        var cfg = (fanIndex != nil ? self.fanCurveConfigs[fanIndex!] : nil) ?? self.curveConfig
                        if let sStr = args["sensor"] as? String {
                            if sStr.lowercased() == "composite" || sStr.lowercased() == "compositepackage" {
                                cfg.sensor = .compositePackage
                            } else if let s = FanCurveSensor(rawValue: sStr) {
                                cfg.sensor = s
                            }
                        }
                        if let key = args["custom_sensor_key"] as? String {
                            cfg.customSensorKey = key.isEmpty ? nil : key
                        }
                        if let v = Self.doubleArg(args["start_temp_c"]) { cfg.startTempC = v }
                        if let v = Self.doubleArg(args["max_temp_c"]) { cfg.maxTempC = v }
                        if let v = args["min_rpm"] as? Int { cfg.minRPM = v }
                        if let v = args["max_rpm"] as? Int { cfg.maxRPM = v }
                        if let v = Self.doubleArg(args["hysteresis_c"]) { cfg.hysteresisC = v }
                        if let sm = args["smooth_curve"] as? Bool { cfg.smoothCurve = sm }
                        if let v = args["safety_floor_rpm"] as? Int { cfg.safetyFloorRPM = v > 0 ? v : nil }
                        if let rawPoints = args["points"] as? [[String: Any]] {
                            cfg.customPoints = rawPoints.compactMap { item in
                                guard let t = Self.doubleArg(item["temp_c"]),
                                      let r = item["rpm"] as? Int else { return nil }
                                return FanCurvePoint(tempC: t, rpm: r)
                            }.sorted { $0.tempC < $1.tempC }
                        }
                        // Normalize via init
                        cfg = FanCurveConfig(
                            sensor: cfg.sensor,
                            customSensorKey: cfg.customSensorKey,
                            startTempC: cfg.startTempC,
                            maxTempC: cfg.maxTempC,
                            minRPM: cfg.minRPM,
                            maxRPM: cfg.maxRPM,
                            hysteresisC: cfg.hysteresisC,
                            customPoints: cfg.customPoints,
                            safetyFloorRPM: cfg.safetyFloorRPM,
                            smoothCurve: cfg.smoothCurve
                        )
                        if let sg = args["safety_guard_enabled"] as? Bool {
                            self.safetyGuardEnabled = sg
                        }
                        if let st = Self.doubleArg(args["safety_temp_c"]) {
                            self.safetyTempC = st
                        }

                        let shouldActivate = (args["activate"] as? Bool) ?? true
                        if shouldActivate {
                            self.activateCurveMode(config: cfg, fanIndex: fanIndex)
                        } else {
                            self.updateCurveConfig(cfg, for: fanIndex)
                        }

                        return [
                            "active_mode": self.activeMode.rawValue,
                            "curve_config": cfg.toDictionary(),
                            "safety_guard_enabled": self.safetyGuardEnabled,
                            "safety_temp_c": self.safetyTempC
                        ]
                    }
                }
            ),
            KKMCPTool(
                name: "fan_schedule_list",
                description: "List scheduled time-window fan speed rules, fallback mode, safety guard, and unattended privilege status.",
                inputSchema: [
                    "type": "object",
                    "properties": [:]
                ],
                isWriteOperation: false,
                handler: { [weak self] _ in
                    guard let self else { throw KKError("ThermalFanModule unavailable") }
                    return await MainActor.run {
                        [
                            "enabled": self.scheduleEnabled,
                            "fallback_mode": self.scheduleFallbackMode.rawValue,
                            "has_fans": self.hasFans,
                            "unattended_ready": self.unattendedControlReady,
                            "safety_guard_enabled": self.safetyGuardEnabled,
                            "safety_temp_c": self.safetyTempC,
                            "safety_override_active": self.safetyOverrideActive,
                            "active_rule_id": (self.activeScheduleRuleID?.uuidString as Any?) ?? NSNull(),
                            "rules": self.scheduleRules.map { $0.toDictionary() }
                        ]
                    }
                }
            ),
            KKMCPTool(
                name: "fan_schedule_set",
                description: "Enable/disable scheduled fan control, set fallback mode (auto/smartSilent/sensorCurve), and optionally replace rules (supporting smart/auto/manual/preset/curve modes).",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "enabled": ["type": "boolean", "description": "Master switch for scheduled fan control"],
                        "fallback_mode": ["type": "string", "enum": ["auto", "smartSilent", "sensorCurve"], "description": "Fallback mode outside scheduled windows"],
                        "safety_guard_enabled": ["type": "boolean"],
                        "safety_temp_c": ["type": "number"],
                        "rules": [
                            "type": "array",
                            "description": "Optional array of rules ({name, enabled, start_hour, start_minute, end_hour, end_minute, mode: smart|auto|manual|preset|curve, target_rpm, preset})",
                            "items": ["type": "object"]
                        ]
                    ]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("ThermalFanModule unavailable") }
                    return await MainActor.run {
                        if let rawRules = args["rules"] as? [[String: Any]] {
                            let parsed: [FanScheduleRule] = rawRules.map { item in
                                let id = (item["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
                                let presetVal = (item["preset"] as? String).flatMap(FanPreset.init(rawValue:))
                                return FanScheduleRule(
                                    id: id,
                                    name: (item["name"] as? String) ?? "定时规则",
                                    enabled: (item["enabled"] as? Bool) ?? true,
                                    startHour: (item["start_hour"] as? Int) ?? 2,
                                    startMinute: (item["start_minute"] as? Int) ?? 0,
                                    endHour: (item["end_hour"] as? Int) ?? 9,
                                    endMinute: (item["end_minute"] as? Int) ?? 0,
                                    mode: (item["mode"] as? String) ?? "manual",
                                    targetRPM: (item["target_rpm"] as? Int) ?? 2200,
                                    preset: presetVal
                                )
                            }
                            self.scheduleRules = parsed
                        }
                        if let fbStr = args["fallback_mode"] as? String {
                            let lowered = fbStr.lowercased()
                            if lowered == "smart" || lowered == "smartsilent" || lowered == "smart_silent" {
                                self.scheduleFallbackMode = .smartSilent
                            } else if let fb = FanControlMode(rawValue: fbStr) {
                                self.scheduleFallbackMode = fb
                            }
                        }
                        if let sg = args["safety_guard_enabled"] as? Bool {
                            self.safetyGuardEnabled = sg
                        }
                        if let st = Self.doubleArg(args["safety_temp_c"]) {
                            self.safetyTempC = st
                        }
                        if let en = args["enabled"] as? Bool {
                            self.scheduleEnabled = en
                        }
                        return [
                            "enabled": self.scheduleEnabled,
                            "fallback_mode": self.scheduleFallbackMode.rawValue,
                            "rules": self.scheduleRules.map { $0.toDictionary() }
                        ]
                    }
                }
            )
        ]
    }

    private nonisolated static func doubleArg(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    // MARK: - Fan Control Actions (UI & Scheduler)

    public nonisolated static func presetRPM(for preset: FanPreset, minRPM: Int, maxRPM: Int) -> Int? {
        guard let frac = preset.speedFraction else { return nil }
        let span = max(0, maxRPM - minRPM)
        return minRPM + Int(round(Double(span) * frac))
    }

    public func applyPreset(_ preset: FanPreset, customRPM: Int? = nil, fanIndex: Int? = nil) {
        if preset == .smartSilent {
            activateSmartSilentMode(fanIndex: fanIndex)
            return
        }
        if preset == .sensorCurve {
            activateCurveMode(config: nil, fanIndex: fanIndex)
            return
        }

        guard let targetFan = fanIndex.flatMap({ idx in fans.first(where: { $0.index == idx }) }) ?? fans.first else {
            lastError = "当前设备无风扇"
            return
        }

        let desiredMode: FanMode
        let desiredControlMode: FanControlMode
        let desiredRPM: Int?

        switch preset {
        case .auto:
            desiredMode = .auto
            desiredControlMode = .auto
            desiredRPM = nil
        case .quiet, .balanced, .cool, .max:
            desiredMode = .manual
            desiredControlMode = .constant
            desiredRPM = Self.presetRPM(for: preset, minRPM: targetFan.minRPM, maxRPM: targetFan.maxRPM) ?? targetFan.minRPM
        case .constant:
            desiredMode = .manual
            desiredControlMode = .constant
            desiredRPM = customRPM ?? targetFan.targetRPM
        case .smartSilent, .sensorCurve:
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.executeFanControl(mode: desiredMode, targetRPM: desiredRPM, fanIndex: fanIndex, silent: false)
            guard outcome.success else {
                // User cancelled admin authorization or hardware write failed — do NOT mutate activeMode/activePreset!
                return
            }
            if self.scheduleEnabled {
                self.isSuppressingScheduleObserver = true
                self.scheduleEnabled = false
                self.isSuppressingScheduleObserver = false
                self.reconfigureScheduleTimer()
            }
            self.activeMode = desiredControlMode
            self.activePreset = preset
            self.manualTargetRPM = desiredRPM
            self.persistFanConfig()
            self.reconfigurePollingTimers()
        }
    }

    public func setFanManual(rpm: Int, fanIndex: Int? = nil) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.executeFanControl(mode: .manual, targetRPM: rpm, fanIndex: fanIndex, silent: false)
            guard outcome.success else { return }
            if self.scheduleEnabled {
                self.isSuppressingScheduleObserver = true
                self.scheduleEnabled = false
                self.isSuppressingScheduleObserver = false
                self.reconfigureScheduleTimer()
            }
            self.activeMode = .constant
            self.activePreset = .constant
            self.manualTargetRPM = rpm
            self.persistFanConfig()
            self.reconfigurePollingTimers()
        }
    }

    public func setFanAuto(fanIndex: Int? = nil) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.executeFanControl(mode: .auto, targetRPM: nil, fanIndex: fanIndex, silent: false)
            guard outcome.success else { return }
            if self.scheduleEnabled {
                self.isSuppressingScheduleObserver = true
                self.scheduleEnabled = false
                self.isSuppressingScheduleObserver = false
                self.reconfigureScheduleTimer()
            }
            if fanIndex == nil || self.fans.count <= 1 {
                self.activeMode = .auto
                self.activePreset = .auto
                self.manualTargetRPM = nil
            }
            self.persistFanConfig()
            self.reconfigurePollingTimers()
        }
    }

    public func executeFanControl(
        mode: FanMode,
        targetRPM: Int?,
        fanIndex: Int?,
        silent: Bool
    ) async -> (success: Bool, message: String) {
        await executeFanControlBatch(
            commands: [(mode: mode, targetRPM: targetRPM, fanIndex: fanIndex)],
            silent: silent
        )
    }

    /// Executes one or more `--smc-set` commands atomically.
    /// - Tries passwordless `sudo -n` first.
    /// - If `unattendedControlReady == false` and `silent == false`, bundles installing `/etc/sudoers.d/kktool-smc`
    ///   AND executing all `--smc-set` commands into **ONE single `osascript` admin prompt** so dynamic curves,
    ///   schedules, and the 95°C thermal safety guard can NEVER be stranded without root write access!
    public func executeFanControlBatch(
        commands: [(mode: FanMode, targetRPM: Int?, fanIndex: Int?)],
        silent: Bool
    ) async -> (success: Bool, message: String) {
        guard hasFans else {
            lastError = "当前 Mac 无内置风扇"
            return (false, "当前 Mac 无内置风扇")
        }
        guard !commands.isEmpty else {
            return (true, "No-op")
        }
        // Never fight system sleep handoff with manual fan commands
        if isSystemSleeping && commands.contains(where: { $0.mode == .manual }) {
            return (false, "System is entering sleep")
        }
        // Drop overlapping background silent ticks cleanly instead of queueing lag
        if silent && isApplyingFanChange {
            return (false, "Fan command already in flight")
        }

        isApplyingFanChange = true
        lastError = nil
        defer { isApplyingFanChange = false }

        let exePath = Self.currentExecutablePath()
        let cliArgLists: [[String]] = commands.map { cmd in
            var args = ["--smc-set", cmd.mode.rawValue]
            if cmd.mode == .manual, let rpm = cmd.targetRPM {
                args.append(String(rpm))
            }
            if let idx = cmd.fanIndex {
                args.append(contentsOf: ["--fan", String(idx)])
            }
            return args
        }

        // 1. Try passwordless sudo -n first (instant, zero dialog when unattended control is ready)
        let sudoAttempt = await Task.detached(priority: .userInitiated) { () -> (allOK: Bool, lastOut: String) in
            var lastOut = ""
            for args in cliArgLists {
                let res = Self.runProcess("/usr/bin/sudo", arguments: ["-n", exePath] + args)
                if res.exitCode != 0 {
                    return (false, "")
                }
                lastOut = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return (true, lastOut)
        }.value

        if sudoAttempt.allOK {
            unattendedControlReady = true
            sudoersFileInstalled = FileManager.default.fileExists(atPath: Self.sudoersPath)
            pollSMCSnapshot()
            return (true, sudoAttempt.lastOut)
        }

        // 2. If silent (background curve / overnight scheduler / safety), NEVER pop a password prompt
        if silent {
            let msg = "后台省心托管/温控曲线需要开启「免密定时授权」"
            lastError = msg
            return (false, msg)
        }

        // 3. Interactive admin authorization: bundle `/etc/sudoers.d/kktool-smc` install + initial `--smc-set`
        //    into ONE single `osascript` admin prompt so subsequent curve & 95°C safety writes always succeed!
        let tmpPath = Self.writeTemporarySudoersFile(exePath: exePath)
        let quotedExe = Self.shellSingleQuote(exePath)
        let smcShellChain = cliArgLists
            .map { args in "\(quotedExe) " + args.map(Self.shellSingleQuote).joined(separator: " ") }
            .joined(separator: " && ")

        let shellCmd: String
        if let tmpPath {
            let quotedTmp = Self.shellSingleQuote(tmpPath)
            shellCmd = "/usr/sbin/visudo -cf \(quotedTmp) && install -m 0440 -o root -g wheel \(quotedTmp) \(Self.sudoersPath) && rm -f \(quotedTmp) && \(smcShellChain)"
        } else {
            shellCmd = smcShellChain
        }
        let script = "do shell script \"\(Self.appleScriptEscape(shellCmd))\" with administrator privileges"

        let osaRes = await Task.detached(priority: .userInitiated) {
            let res = Self.runProcess("/usr/bin/osascript", arguments: ["-e", script], timeoutSeconds: nil)
            if let tmpPath {
                try? FileManager.default.removeItem(atPath: tmpPath)
            }
            return res
        }.value

        if osaRes.exitCode == 0 {
            sudoersFileInstalled = FileManager.default.fileExists(atPath: Self.sudoersPath)
            unattendedControlReady = sudoersFileInstalled || (Self.runProcess("/usr/bin/sudo", arguments: ["-n", exePath, "--smc-set", "--check"]).exitCode == 0)
            lastError = nil
            pollSMCSnapshot()
            return (true, osaRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            let errText = osaRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let isUserCancel = errText.contains("-128") || errText.lowercased().contains("canceled") || errText.lowercased().contains("cancelled")
            let msg = isUserCancel ? "已取消管理员授权" : (errText.isEmpty ? "管理员授权已取消或失败" : errText)
            if !isUserCancel {
                lastError = msg
            } else {
                lastError = nil
            }
            return (false, msg)
        }
    }

    // MARK: - Unattended Schedule Authorization (/etc/sudoers.d/kktool-smc)

    private nonisolated static func sanitizedSudoersCommandPath(_ rawPath: String) -> String? {
        guard !rawPath.isEmpty, rawPath.hasPrefix("/") else { return nil }
        let forbiddenChars: Set<Character> = [":", ",", "=", "\\", "\"", "'"]
        for scalar in rawPath.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) {
                return nil
            }
        }
        if rawPath.contains(where: { forbiddenChars.contains($0) }) {
            return nil
        }
        return rawPath.replacingOccurrences(of: " ", with: "\\ ")
    }

    private nonisolated static func writeTemporarySudoersFile(exePath: String) -> String? {
        let user = NSUserName()
        guard !user.isEmpty,
              user.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespaces.contains($0) }),
              !user.contains(":"),
              !user.contains(",") else {
            return nil
        }
        guard let escapedExe = sanitizedSudoersCommandPath(exePath) else {
            return nil
        }
        let appExe = "/Applications/kkTools.app/Contents/MacOS/kkTools"
        var lines: [String] = ["\(user) ALL=(root) NOPASSWD: \(escapedExe) --smc-set *"]
        if exePath != appExe, let escapedAppExe = sanitizedSudoersCommandPath(appExe) {
            lines.append("\(user) ALL=(root) NOPASSWD: \(escapedAppExe) --smc-set *")
        }
        let sudoersContent = lines.joined(separator: "\n") + "\n"
        let fm = FileManager.default
        let tmpDir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".kktool", isDirectory: true)
            .appendingPathComponent("tmp", isDirectory: true)
        do {
            try fm.createDirectory(
                at: tmpDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tmpDir.path)
            let tmpPath = tmpDir
                .appendingPathComponent("kktool_sudoers_\(ProcessInfo.processInfo.processIdentifier)_\(UUID().uuidString.prefix(8))")
                .path
            let data = Data(sudoersContent.utf8)
            guard fm.createFile(atPath: tmpPath, contents: data, attributes: [.posixPermissions: 0o600]) else {
                return nil
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpPath)
            return tmpPath
        } catch {
            return nil
        }
    }

    private func authorizeAndApplyScheduleInteractively() async -> Bool {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let matched = Self.evaluateSchedule(rules: scheduleRules, hour: comps.hour ?? 0, minute: comps.minute ?? 0)
        let firstFan = fans.first

        var initialCmd: (mode: FanMode, targetRPM: Int?, fanIndex: Int?) = (.auto, nil, nil)
        if let rule = matched {
            switch rule.mode {
            case "smart":
                let cfg = FanCurveConfig.smartSilentPreset
                let temp = resolveCurveSensorTemperature(for: cfg)?.tempC ?? cfg.startTempC
                let rpm = cfg.evaluateTargetRPM(
                    temperatureC: temp,
                    hardwareMinRPM: firstFan?.minRPM ?? 1000,
                    hardwareMaxRPM: firstFan?.maxRPM ?? 4900
                )
                initialCmd = (.manual, rpm, nil)
            case "curve":
                let cfg = rule.curveConfig ?? curveConfig
                let temp = resolveCurveSensorTemperature(for: cfg)?.tempC ?? cfg.startTempC
                let rpm = cfg.evaluateTargetRPM(
                    temperatureC: temp,
                    hardwareMinRPM: firstFan?.minRPM ?? 1000,
                    hardwareMaxRPM: firstFan?.maxRPM ?? 4900
                )
                initialCmd = (.manual, rpm, nil)
            case "preset":
                let preset = rule.preset ?? .balanced
                if preset == .auto {
                    initialCmd = (.auto, nil, nil)
                } else if preset == .smartSilent {
                    let cfg = FanCurveConfig.smartSilentPreset
                    let temp = resolveCurveSensorTemperature(for: cfg)?.tempC ?? cfg.startTempC
                    let rpm = cfg.evaluateTargetRPM(
                        temperatureC: temp,
                        hardwareMinRPM: firstFan?.minRPM ?? 1000,
                        hardwareMaxRPM: firstFan?.maxRPM ?? 4900
                    )
                    initialCmd = (.manual, rpm, nil)
                } else {
                    let rpm = Self.presetRPM(
                        for: preset,
                        minRPM: firstFan?.minRPM ?? 1000,
                        maxRPM: firstFan?.maxRPM ?? 4900
                    ) ?? rule.targetRPM
                    initialCmd = (.manual, rpm, nil)
                }
            case "manual":
                initialCmd = (.manual, rule.targetRPM, nil)
            default:
                initialCmd = (.auto, nil, nil)
            }
        } else if scheduleFallbackMode == .smartSilent {
            let cfg = FanCurveConfig.smartSilentPreset
            let temp = resolveCurveSensorTemperature(for: cfg)?.tempC ?? cfg.startTempC
            let rpm = cfg.evaluateTargetRPM(
                temperatureC: temp,
                hardwareMinRPM: firstFan?.minRPM ?? 1000,
                hardwareMaxRPM: firstFan?.maxRPM ?? 4900
            )
            initialCmd = (.manual, rpm, nil)
        } else if scheduleFallbackMode == .sensorCurve {
            let temp = resolveCurveSensorTemperature(for: curveConfig)?.tempC ?? curveConfig.startTempC
            let rpm = curveConfig.evaluateTargetRPM(
                temperatureC: temp,
                hardwareMinRPM: firstFan?.minRPM ?? 1000,
                hardwareMaxRPM: firstFan?.maxRPM ?? 4900
            )
            initialCmd = (.manual, rpm, nil)
        }

        let res = await executeFanControlBatch(commands: [initialCmd], silent: false)
        if res.success {
            evaluateAndApplyScheduleIfNeeded(force: true)
            return true
        }
        return false
    }

    public func refreshUnattendedStatus() {
        let exePath = Self.currentExecutablePath()
        let fileExists = FileManager.default.fileExists(atPath: Self.sudoersPath)
        self.sudoersFileInstalled = fileExists
        Task.detached(priority: .utility) {
            let res = Self.runProcess("/usr/bin/sudo", arguments: ["-n", exePath, "--smc-set", "--check"])
            let ready = (res.exitCode == 0)
            let installedNow = FileManager.default.fileExists(atPath: Self.sudoersPath)
            await MainActor.run { [weak self] in
                self?.unattendedControlReady = ready
                self?.sudoersFileInstalled = installedNow
            }
        }
    }

    public func installUnattendedFanControl() {
        let exePath = Self.currentExecutablePath()
        guard let tmpPath = Self.writeTemporarySudoersFile(exePath: exePath) else {
            lastError = "写入临时授权文件失败"
            return
        }

        let quotedTmp = Self.shellSingleQuote(tmpPath)
        let shellCmd = "/usr/sbin/visudo -cf \(quotedTmp) && install -m 0440 -o root -g wheel \(quotedTmp) \(Self.sudoersPath) && rm -f \(quotedTmp)"
        let script = "do shell script \"\(Self.appleScriptEscape(shellCmd))\" with administrator privileges"

        Task.detached(priority: .userInitiated) {
            let res = Self.runProcess("/usr/bin/osascript", arguments: ["-e", script], timeoutSeconds: nil)
            try? FileManager.default.removeItem(atPath: tmpPath)
            let installedNow = FileManager.default.fileExists(atPath: Self.sudoersPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if res.exitCode == 0 {
                    self.sudoersFileInstalled = installedNow
                    self.unattendedControlReady = true
                    self.lastError = nil
                    NotificationCenter.default.post(
                        name: Self.showHUDNotification,
                        object: nil,
                        userInfo: ["title": "已开启免密风扇控制授权"]
                    )
                    if self.scheduleEnabled {
                        self.evaluateAndApplyScheduleIfNeeded(force: true)
                    } else if self.activeMode == .smartSilent || self.activeMode == .sensorCurve {
                        self.evaluateCurveIfNeeded(force: true)
                    }
                } else {
                    let errText = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !errText.contains("-128") && !errText.lowercased().contains("canceled") {
                        self.lastError = errText
                    }
                }
            }
        }
    }

    public func uninstallUnattendedFanControl() {
        guard FileManager.default.fileExists(atPath: Self.sudoersPath) else {
            sudoersFileInstalled = false
            refreshUnattendedStatus()
            NotificationCenter.default.post(
                name: Self.showHUDNotification,
                object: nil,
                userInfo: ["title": "未检测到 kkTools 专属授权文件，无需撤销"]
            )
            return
        }

        let exePath = Self.currentExecutablePath()
        let quotedExe = Self.shellSingleQuote(exePath)
        let shellCmd = "\(quotedExe) --smc-set auto ; rm -f \(Self.sudoersPath)"
        let script = "do shell script \"\(Self.appleScriptEscape(shellCmd))\" with administrator privileges"

        Task.detached(priority: .userInitiated) {
            let res = Self.runProcess("/usr/bin/osascript", arguments: ["-e", script], timeoutSeconds: nil)
            let stillReady = (Self.runProcess("/usr/bin/sudo", arguments: ["-n", exePath, "--smc-set", "--check"]).exitCode == 0)
            let installedNow = FileManager.default.fileExists(atPath: Self.sudoersPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if res.exitCode == 0 {
                    self.sudoersFileInstalled = installedNow
                    self.unattendedControlReady = stillReady
                    self.lastError = nil
                    if !stillReady {
                        if self.scheduleEnabled {
                            self.isSuppressingScheduleObserver = true
                            self.scheduleEnabled = false
                            self.isSuppressingScheduleObserver = false
                            self.reconfigureScheduleTimer()
                        }
                        self.activeMode = .auto
                        self.activePreset = .auto
                        self.manualTargetRPM = nil
                        self.persistFanConfig()
                        self.reconfigurePollingTimers()
                    }
                    self.pollSMCSnapshot()
                    NotificationCenter.default.post(
                        name: Self.showHUDNotification,
                        object: nil,
                        userInfo: ["title": "已移除免密风扇控制授权"]
                    )
                } else {
                    let errText = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !errText.contains("-128") && !errText.lowercased().contains("canceled") {
                        self.lastError = errText
                    }
                }
            }
        }
    }

    // MARK: - Scheduled Time-Window Evaluation & Persistence

    /// Pure deterministic rule matcher for unit tests & runtime scheduler.
    public nonisolated static func evaluateSchedule(
        rules: [FanScheduleRule],
        hour: Int,
        minute: Int
    ) -> FanScheduleRule? {
        rules.first { $0.matches(hour: hour, minute: minute) }
    }

    public func evaluateAndApplyScheduleIfNeeded(force: Bool = false) {
        guard scheduleEnabled, hasFans, !safetyOverrideActive, !isSystemSleeping else { return }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0

        let matched = Self.evaluateSchedule(rules: scheduleRules, hour: hour, minute: minute)
        activeScheduleRuleID = matched?.id

        if let rule = matched {
            switch rule.mode {
            case "smart":
                activeScheduleCurveConfig = .smartSilentPreset
                activeScheduleIsSmartSilent = true
                let stateKey = "smart:\(rule.id.uuidString)"
                reconfigurePollingTimers()
                if force || lastAppliedScheduleKey != stateKey {
                    lastAppliedScheduleKey = stateKey
                    evaluateCurveIfNeeded(force: true)
                }
                return

            case "curve":
                activeScheduleCurveConfig = rule.curveConfig ?? curveConfig
                activeScheduleIsSmartSilent = false
                let stateKey = "curve:\(rule.id.uuidString)"
                reconfigurePollingTimers()
                if force || lastAppliedScheduleKey != stateKey {
                    lastAppliedScheduleKey = stateKey
                    evaluateCurveIfNeeded(force: true)
                }
                return

            case "preset":
                let preset = rule.preset ?? .balanced
                if preset == .smartSilent {
                    activeScheduleCurveConfig = .smartSilentPreset
                    activeScheduleIsSmartSilent = true
                    let stateKey = "preset:smartSilent:\(rule.id.uuidString)"
                    reconfigurePollingTimers()
                    if force || lastAppliedScheduleKey != stateKey {
                        lastAppliedScheduleKey = stateKey
                        evaluateCurveIfNeeded(force: true)
                    }
                    return
                }
                activeScheduleCurveConfig = nil
                activeScheduleIsSmartSilent = false
                let firstFan = fans.first
                let desiredMode: FanMode
                let desiredRPM: Int?
                if preset == .auto {
                    desiredMode = .auto
                    desiredRPM = nil
                } else {
                    desiredMode = .manual
                    desiredRPM = Self.presetRPM(
                        for: preset,
                        minRPM: firstFan?.minRPM ?? 1000,
                        maxRPM: firstFan?.maxRPM ?? 4900
                    ) ?? rule.targetRPM
                }
                let stateKey = "preset:\(preset.rawValue):\(desiredRPM ?? 0)"
                applyScheduledHardwareState(mode: desiredMode, rpm: desiredRPM, stateKey: stateKey, force: force)
                return

            case "manual":
                activeScheduleCurveConfig = nil
                activeScheduleIsSmartSilent = false
                let stateKey = "manual:\(rule.targetRPM)"
                applyScheduledHardwareState(mode: .manual, rpm: rule.targetRPM, stateKey: stateKey, force: force)
                return

            default:
                activeScheduleCurveConfig = nil
                activeScheduleIsSmartSilent = false
                applyScheduledHardwareState(mode: .auto, rpm: nil, stateKey: "auto", force: force)
                return
            }
        } else {
            // Outside all scheduled windows -> apply configurable fallback mode (SmartSilent / Curve / Auto)
            if scheduleFallbackMode == .smartSilent {
                activeScheduleCurveConfig = .smartSilentPreset
                activeScheduleIsSmartSilent = true
                reconfigurePollingTimers()
                if force || lastAppliedScheduleKey != "fallback:smart" {
                    lastAppliedScheduleKey = "fallback:smart"
                    evaluateCurveIfNeeded(force: true)
                }
            } else if scheduleFallbackMode == .sensorCurve {
                activeScheduleCurveConfig = curveConfig
                activeScheduleIsSmartSilent = false
                reconfigurePollingTimers()
                if force || lastAppliedScheduleKey != "fallback:curve" {
                    lastAppliedScheduleKey = "fallback:curve"
                    evaluateCurveIfNeeded(force: true)
                }
            } else {
                activeScheduleCurveConfig = nil
                activeScheduleIsSmartSilent = false
                applyScheduledHardwareState(mode: .auto, rpm: nil, stateKey: "fallback:auto", force: force)
            }
        }
    }

    private func applyScheduledHardwareState(mode: FanMode, rpm: Int?, stateKey: String, force: Bool) {
        if !force && lastAppliedScheduleKey == stateKey {
            return
        }
        lastAppliedScheduleKey = stateKey

        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.executeFanControl(
                mode: mode,
                targetRPM: rpm,
                fanIndex: nil,
                silent: true
            )
            if !outcome.success {
                self.lastAppliedScheduleKey = nil
            }
        }
    }

    public func addScheduleRule(_ rule: FanScheduleRule) {
        scheduleRules.append(rule)
    }

    public func updateScheduleRule(_ rule: FanScheduleRule) {
        if let idx = scheduleRules.firstIndex(where: { $0.id == rule.id }) {
            scheduleRules[idx] = rule
        }
    }

    public func deleteScheduleRule(id: UUID) {
        scheduleRules.removeAll { $0.id == id }
    }

    public func toggleScheduleRule(id: UUID) {
        if let idx = scheduleRules.firstIndex(where: { $0.id == id }) {
            scheduleRules[idx].enabled.toggle()
        }
    }

    private static func defaultScheduleRules() -> [FanScheduleRule] {
        [
            FanScheduleRule(
                name: "夜间静音 / 散热",
                enabled: true,
                startHour: 2,
                startMinute: 0,
                endHour: 9,
                endMinute: 0,
                mode: "smart",
                targetRPM: 1200
            )
        ]
    }

    private static func isLegacyUntouchedDefaultCurve(_ c: FanCurveConfig) -> Bool {
        c.customPoints.isEmpty
            && c.sensor == .cpuAvg
            && abs(c.startTempC - 50.0) < 0.5
            && abs(c.maxTempC - 85.0) < 0.5
            && c.minRPM == 1200
            && c.maxRPM == 4900
            && c.safetyFloorRPM == nil
    }

    private func loadFanConfig() {
        suppressPresetSlotSync = true
        defer { suppressPresetSlotSync = false }

        if let data = try? Data(contentsOf: fanConfigURL),
           let cfg = try? JSONDecoder().decode(PersistedFanConfig.self, from: data) {
            var needsMigrationPersist = false
            activeMode = cfg.activeMode
            activePreset = cfg.activePreset
            manualTargetRPM = cfg.manualTargetRPM

            if Self.isLegacyUntouchedDefaultCurve(cfg.curveConfig) {
                curveConfig = .smartSilentPreset
                needsMigrationPersist = true
            } else {
                curveConfig = cfg.curveConfig
            }

            var perFan: [Int: FanCurveConfig] = [:]
            for (k, v) in cfg.fanCurveConfigs {
                if let idx = Int(k) { perFan[idx] = v }
            }
            fanCurveConfigs = perFan

            if let slots = cfg.curvePresetSlots, slots.count == 3 {
                var healed = slots
                if healed[0].name == "日常省心" && Self.isLegacyUntouchedDefaultCurve(healed[0].config) {
                    healed[0].config = .smartSilentPreset
                    needsMigrationPersist = true
                }
                curvePresetSlots = healed
            } else {
                var slots = FanCurvePresetSlot.defaultSlots()
                if !Self.isLegacyUntouchedDefaultCurve(curveConfig) {
                    slots[0].config = curveConfig
                }
                curvePresetSlots = slots
                needsMigrationPersist = true
            }
            activeCurvePresetSlotIndex = cfg.activeCurvePresetSlotIndex ?? 0
            safetyGuardEnabled = cfg.safetyGuardEnabled
            safetyTempC = cfg.safetyTempC
            scheduleEnabled = cfg.scheduleEnabled
            scheduleRules = cfg.scheduleRules
            scheduleFallbackMode = cfg.scheduleFallbackMode
            if needsMigrationPersist {
                persistFanConfig()
            }
            return
        }

        // Backward-compatible import from legacy ~/.kktool/fan_schedules.json
        if let data = try? Data(contentsOf: legacyScheduleConfigURL),
           let legacy = try? JSONDecoder().decode(LegacyFanScheduleConfig.self, from: data) {
            scheduleEnabled = legacy.enabled
            scheduleRules = legacy.rules
            curvePresetSlots = FanCurvePresetSlot.defaultSlots()
            activeCurvePresetSlotIndex = 0
            activeMode = legacy.enabled ? .scheduled : .smartSilent
            activePreset = legacy.enabled ? .auto : .smartSilent
            return
        }

        scheduleEnabled = false
        scheduleRules = Self.defaultScheduleRules()
        curvePresetSlots = FanCurvePresetSlot.defaultSlots()
        activeCurvePresetSlotIndex = 0
        activeMode = .smartSilent
        activePreset = .smartSilent
        curveConfig = .smartSilentPreset
        safetyGuardEnabled = true
        safetyTempC = 95.0
        scheduleFallbackMode = .smartSilent
    }

    private func persistFanConfig() {
        var perFanStr: [String: FanCurveConfig] = [:]
        for (k, v) in fanCurveConfigs {
            perFanStr[String(k)] = v
        }
        let cfg = PersistedFanConfig(
            activeMode: activeMode,
            activePreset: activePreset,
            manualTargetRPM: manualTargetRPM,
            curveConfig: curveConfig,
            fanCurveConfigs: perFanStr,
            curvePresetSlots: curvePresetSlots,
            activeCurvePresetSlotIndex: activeCurvePresetSlotIndex,
            safetyGuardEnabled: safetyGuardEnabled,
            safetyTempC: safetyTempC,
            scheduleEnabled: scheduleEnabled,
            scheduleRules: scheduleRules,
            scheduleFallbackMode: scheduleFallbackMode
        )
        let dir = fanConfigURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(cfg) {
            try? data.write(to: fanConfigURL, options: .atomic)
        }
    }

    // MARK: - External Drive Temperature Probing (Native IOKit NVMe SMART + smartctl fallback)

    public func refreshExternalDrives() {
        guard !isRefreshingDrives else { return }
        isRefreshingDrives = true
        Task.detached(priority: .utility) {
            let drives = await Self.probeExternalDrivesAsync()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isRefreshingDrives = false
                self.externalDrives = drives
                self.maxExternalDriveTemp = drives.compactMap(\.temperatureC).max()
                self.rebuildCombinedSensors()
                if self.effectiveControlModeIsDynamic() && self.isAnyCurveUsingExternalDrive() {
                    self.evaluateCurveIfNeeded(force: false)
                }
            }
        }
    }

    private nonisolated static func probeExternalDrivesAsync() async -> [ExternalDriveThermal] {
        // 1. Enumerate external physical disks via diskutil (fast, zero USB spin-up)
        let listRes = runProcess("/usr/sbin/diskutil", arguments: ["list", "-plist", "external", "physical"])
        guard listRes.exitCode == 0,
              let plistData = listRes.stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let wholeDisks = plist["WholeDisks"] as? [String],
              !wholeDisks.isEmpty else {
            return []
        }

        let smartctlPath = findSmartctlPath()
        var results: [ExternalDriveThermal] = []

        for bsd in wholeDisks {
            let infoRes = runProcess("/usr/sbin/diskutil", arguments: ["info", "-plist", bsd])
            var displayName = bsd
            var busType = "External"

            if infoRes.exitCode == 0,
               let data = infoRes.stdout.data(using: .utf8),
               let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                if let virt = info["VirtualOrPhysical"] as? String, virt.lowercased() == "virtual" {
                    continue
                }
                if let mediaName = info["MediaName"] as? String, !mediaName.isEmpty {
                    displayName = mediaName
                } else if let ioRegName = info["IORegistryEntryName"] as? String, !ioRegName.isEmpty {
                    displayName = ioRegName
                }
                if let proto = info["BusProtocol"] as? String, !proto.isEmpty {
                    busType = proto
                }
            }

            var tempC: Double?
            var sparePct: Int?
            var usedPct: Int?
            var smartSource: String?
            var note: String?

            // 1. Native Apple IOKit IONVMeSMARTInterface (Thunderbolt / PCIe NVMe enclosures like ACASIS TBU405 + WD_BLACK SN7100)
            if let nvme = NativeNVMeSMARTReader.readSMART(bsdName: bsd) {
                tempC = nvme.temperatureC
                sparePct = nvme.availableSparePct
                usedPct = nvme.percentageUsed
                smartSource = "IOKit NVMe SMART"
                note = "健康度 \(max(0, 100 - nvme.percentageUsed))%"
            }

            // 2. Generic IORegistry Temperature / SMARTData properties
            if tempC == nil, let regTemp = probeIOKitDriveTemperature(bsdName: bsd) {
                tempC = regTemp
                smartSource = "IORegistry"
            }

            // 3. Fallback to smartctl with USB bridge drivers (-d sat / sntasmedia / sntrealtek / sntjmicron)
            if tempC == nil {
                if let smartctl = smartctlPath {
                    if let smartTemp = probeSmartctlTemperature(smartctlPath: smartctl, bsdName: bsd) {
                        tempC = smartTemp
                        smartSource = "smartctl"
                    } else {
                        note = "该外置硬盘盒不支持 SMART 温度透传"
                    }
                } else {
                    note = "USB 硬盘盒需安装 smartmontools（brew install smartmontools）"
                }
            }

            results.append(ExternalDriveThermal(
                bsdName: bsd,
                displayName: displayName,
                busType: busType,
                temperatureC: tempC,
                statusNote: note,
                availableSparePct: sparePct,
                percentageUsed: usedPct,
                smartSource: smartSource
            ))
        }

        return results
    }

    private nonisolated static func probeIOKitDriveTemperature(bsdName: String) -> Double? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var current: io_registry_entry_t = service
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }

        for _ in 0..<6 {
            if let prop = IORegistryEntryCreateCFProperty(current, "Temperature" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                if let num = prop as? NSNumber {
                    let raw = num.doubleValue
                    let celsius = raw > 200 ? (raw - 273.15) : raw
                    if celsius >= 5.0 && celsius <= 105.0 {
                        return celsius
                    }
                }
            }
            if let smart = IORegistryEntryCreateCFProperty(current, "SMARTData" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let raw = (smart["Temperature"] as? NSNumber)?.doubleValue {
                let celsius = raw > 200 ? (raw - 273.15) : raw
                if celsius >= 5.0 && celsius <= 105.0 {
                    return celsius
                }
            }
            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            guard kr == KERN_SUCCESS, parent != 0 else { return nil }
            IOObjectRelease(current)
            current = parent
        }
        return nil
    }

    private nonisolated static func findSmartctlPath() -> String? {
        let candidates = ["/opt/homebrew/bin/smartctl", "/usr/local/bin/smartctl"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private nonisolated static func probeSmartctlTemperature(smartctlPath: String, bsdName: String) -> Double? {
        let device = "/dev/\(bsdName)"
        let attempts: [[String]] = [
            ["-n", "standby", "-a", "-j", device],
            ["-n", "standby", "-d", "sat", "-a", "-j", device],
            ["-n", "standby", "-d", "sntasmedia", "-a", "-j", device],
            ["-n", "standby", "-d", "sntrealtek", "-a", "-j", device],
            ["-n", "standby", "-d", "sntjmicron", "-a", "-j", device]
        ]

        for args in attempts {
            let res = runProcess(smartctlPath, arguments: args)
            guard let data = res.stdout.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            if let tempObj = json["temperature"] as? [String: Any],
               let cur = (tempObj["current"] as? NSNumber)?.doubleValue,
               cur >= 5.0 && cur <= 105.0 {
                return cur
            }
            if let nvmeLog = json["nvme_smart_health_information_log"] as? [String: Any],
               let cur = (nvmeLog["temperature"] as? NSNumber)?.doubleValue,
               cur >= 5.0 && cur <= 105.0 {
                return cur
            }
            if let ataAttrs = json["ata_smart_attributes"] as? [String: Any],
               let table = ataAttrs["table"] as? [[String: Any]] {
                for row in table {
                    let attrID = (row["id"] as? Int) ?? 0
                    if attrID == 194 || attrID == 190,
                       let raw = row["raw"] as? [String: Any],
                       let val = (raw["value"] as? NSNumber)?.intValue {
                        let c = Double(val & 0xFF)
                        if c >= 5.0 && c <= 105.0 {
                            return c
                        }
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Process & Shell Helpers

    private nonisolated static func currentExecutablePath() -> String {
        Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments.first ?? "/Applications/kkTools.app/Contents/MacOS/kkTools"
    }

    private nonisolated static func shellSingleQuote(_ str: String) -> String {
        "'" + str.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private nonisolated static func appleScriptEscape(_ str: String) -> String {
        str
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private nonisolated static func runProcess(
        _ path: String,
        arguments: [String],
        timeoutSeconds: TimeInterval? = 5.0
    ) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        proc.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            var outData = Data()
            var errData = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }

            var timedOut = false
            if let timeout = timeoutSeconds, timeout > 0 {
                if group.wait(timeout: .now() + timeout) == .timedOut {
                    timedOut = true
                    if proc.isRunning {
                        proc.terminate()
                        let killDeadline = Date().addingTimeInterval(0.5)
                        while proc.isRunning && Date() < killDeadline {
                            Thread.sleep(forTimeInterval: 0.05)
                        }
                        if proc.isRunning {
                            kill(proc.processIdentifier, SIGKILL)
                        }
                    }
                    _ = group.wait(timeout: .now() + 1.0)
                }
            } else {
                group.wait()
            }

            if timedOut {
                return (-1, "", "Process timed out after \(Int(timeoutSeconds ?? 5))s")
            }
            proc.waitUntilExit()
            return (
                proc.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }
}
