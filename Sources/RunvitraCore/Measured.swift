import Foundation

/// 一个指标的取值状态。
///
/// 任务管理器里最容易误导人的，是把「读不到」显示成 0。Runvitra 的每个指标都带着
/// 来源状态：真实测得的值（可以是 0）、等待首次采样、权限不足、平台不支持、读取失败。
public enum Measured<Value> {
    /// 实际测得的值。0 就是真实的 0。
    case value(Value)
    /// 速率类指标需要两次采样才能算出差值；第一次采样之前处于这个状态。
    case pending
    /// 系统拒绝了读取（例如读取其他用户进程的资源用量）。
    case denied
    /// macOS 没有可靠的公开来源（例如逐进程网络流量）。
    case unsupported
    /// 读取失败，但不是权限问题（例如进程在采样过程中退出）。
    case unavailable

    public var value: Value? {
        if case .value(let v) = self { return v }
        return nil
    }

    public var status: MeasurementStatus {
        switch self {
        case .value: return .measured
        case .pending: return .pending
        case .denied: return .denied
        case .unsupported: return .unsupported
        case .unavailable: return .unavailable
        }
    }

    public var isMeasured: Bool { status == .measured }

    public func map<T>(_ transform: (Value) -> T) -> Measured<T> {
        switch self {
        case .value(let v): return .value(transform(v))
        case .pending: return .pending
        case .denied: return .denied
        case .unsupported: return .unsupported
        case .unavailable: return .unavailable
        }
    }

    public func flatMap<T>(_ transform: (Value) -> Measured<T>) -> Measured<T> {
        switch self {
        case .value(let v): return transform(v)
        case .pending: return .pending
        case .denied: return .denied
        case .unsupported: return .unsupported
        case .unavailable: return .unavailable
        }
    }

    /// 用状态构造一个没有值的 Measured。传入 `.measured` 是编程错误，按 `.unavailable` 处理。
    public static func withoutValue(_ status: MeasurementStatus) -> Measured<Value> {
        switch status {
        case .measured, .unavailable: return .unavailable
        case .pending: return .pending
        case .denied: return .denied
        case .unsupported: return .unsupported
        }
    }
}

extension Measured: Equatable where Value: Equatable {}
extension Measured: Hashable where Value: Hashable {}
extension Measured: Sendable where Value: Sendable {}
extension MeasuredSum: Sendable where Value: Sendable {}

/// 不带值的指标状态，用于排序、汇总和界面文字。
public enum MeasurementStatus: Int, Sendable, CaseIterable, Comparable {
    case measured = 0
    case pending = 1
    case unavailable = 2
    case denied = 3
    case unsupported = 4

    public static func < (lhs: MeasurementStatus, rhs: MeasurementStatus) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// 表格里使用的短文字。
    public var shortLabel: String {
        switch self {
        case .measured: return ""
        case .pending: return L("等待采样")
        case .unavailable: return L("读取失败")
        case .denied: return L("无权限")
        case .unsupported: return L("不支持")
        }
    }

    /// 提示和辅助功能使用的完整说明。
    public var explanation: String {
        switch self {
        case .measured: return L("实际测得的值")
        case .pending: return L("等待首次采样：速率需要两次采样之间的差值")
        case .unavailable: return L("读取失败：进程可能已退出或系统暂时没有返回数据")
        case .denied: return L("权限不足：macOS 不允许普通用户读取该进程的这项数据")
        case .unsupported: return L("不支持：macOS 没有提供可靠的公开数据来源")
        }
    }
}

/// 对一组同类指标求和（例如一个应用及其辅助进程的 CPU）。
///
/// 只要有一个成员测得了值，结果就是这些值的和，同时记下有多少成员没能读到；
/// 全部没读到时，结果取成员里「最接近有值」的状态。
public struct MeasuredSum<Value: AdditiveArithmetic>: Equatable where Value: Equatable {
    public var total: Measured<Value>
    /// 没能读到值、因此没有计入总和的成员数。
    public var missingCount: Int

    public init(total: Measured<Value>, missingCount: Int) {
        self.total = total
        self.missingCount = missingCount
    }

    public var isPartial: Bool { total.isMeasured && missingCount > 0 }

    public static func sum<S: Sequence>(_ items: S) -> MeasuredSum<Value> where S.Element == Measured<Value> {
        var total = Value.zero
        var anyValue = false
        var missing = 0
        var bestStatus: MeasurementStatus?
        for item in items {
            if let v = item.value {
                total += v
                anyValue = true
            } else {
                missing += 1
                let s = item.status
                if bestStatus == nil || s < bestStatus! { bestStatus = s }
            }
        }
        if anyValue {
            return MeasuredSum(total: .value(total), missingCount: missing)
        }
        return MeasuredSum(total: .withoutValue(bestStatus ?? .unavailable), missingCount: missing)
    }
}

/// 排序时：有值的永远排在没有值的前面（不论升序降序），没有值的按状态排列。
public enum MeasuredOrdering {
    public static func compare<V: Comparable>(_ a: Measured<V>, _ b: Measured<V>, ascending: Bool) -> ComparisonResult {
        switch (a.value, b.value) {
        case let (x?, y?):
            if x == y { return .orderedSame }
            let less = x < y
            return (less == ascending) ? .orderedAscending : .orderedDescending
        case (.some, .none):
            return .orderedAscending
        case (.none, .some):
            return .orderedDescending
        case (.none, .none):
            if a.status == b.status { return .orderedSame }
            return a.status < b.status ? .orderedAscending : .orderedDescending
        }
    }
}
