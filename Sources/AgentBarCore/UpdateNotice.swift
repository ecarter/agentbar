/// The update the menu still has to mention. It stays through "Remind Me Later" and a failed
/// install; skipping that version, or a check that finds nothing, clears it.
public struct UpdateNotice: Equatable, Sendable {
    public enum Choice: Sendable { case install, remindLater, skip }
    public private(set) var version: String?

    public init() {}

    public mutating func found(_ version: String) { self.version = version }
    public mutating func foundNothing() { version = nil }
    public mutating func chose(_ choice: Choice) { if choice == .skip { version = nil } }
}
