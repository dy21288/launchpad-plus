// 只生成编译时的模块和链接描述 (.tbd)，不编译或分发这些方法体。
// 保持类型非冻结，让系统 StocksKit 提供类型布局、枚举标记和实际实现。
import Foundation

public final class StockService {
    public static var shared: StockService { fatalError() }
    public enum CachePolicy {
        case cachedOnly, ignoreCache
    }
    public func fetchCurrencyConversions(cachePolicy: CachePolicy, timeout: Duration?) async throws -> CurrencyConversionsResult { fatalError() }
}

public struct CurrencyConversionsResult: Encodable {
    public var createdAt: Date { fatalError() }
    public var staleAt: Date { fatalError() }
    public func encode(to encoder: Encoder) throws { fatalError() }
}
