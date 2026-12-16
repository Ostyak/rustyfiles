import Foundation

// --- Порт на macOS 10.15 (Catalina) ---
//
// String(localized:) — API macOS 12+, в системе её нет. Шим ниже покрывает все
// 1545 вызовов с простым литералом (ключ = текст литерала, поиск в таблицах
// основного бандла — то же, что делает система). 51 вызов с интерполяцией получает
// уже отформатированную строку: ключ не найдётся, сработает fallback = сама строка,
// т.е. такой текст не переводится, но остаётся читабельным (точечные правки — позже).
extension String {
    init(localized: String) {
        self = Bundle.main.localizedString(forKey: localized, value: localized, table: nil)
    }
}

// .formatted() (FormatStyle) — API macOS 12+; на 10.15 даём группировку разрядов
// через NumberFormatter (локаль берётся из системы).
func groupedDigits(_ n: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.usesGroupingSeparator = true
    return f.string(from: NSNumber(value: n)) ?? String(n)
}

func groupedDigits(_ n: UInt64) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.usesGroupingSeparator = true
    return f.string(from: NSNumber(value: n)) ?? String(n)
}

// Сгенерированные привязки (Generated/RustCore.swift) содержат своё fileprivate
// `withLock` у NSLock; своё имя здесь — чтобы не было invalid redeclaration.
extension NSLock {
    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}