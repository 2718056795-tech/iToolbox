extension BatteryLevel {
    /// iOS rounds a validated percentage to the nearest five with a floor of one.
    static func coarseBand(_ percent: Int) -> Int {
        max(1, (percent + 2) / 5 * 5)
    }

    /// Between sensor ticks an unplug notification only carries the device
    /// reading. Keep a recent finer measurement if it rounds to that same bin.
    static func onDisconnect(previous: Self?, age: Duration?, device: Float) -> Self? {
        let current = resolve(sources: [], registry: nil, device: device)
        guard let current, current.approximate,
              let previous, !previous.approximate, (0...100).contains(previous.percent),
              let age, age >= .zero, age <= .seconds(2),
              coarseBand(previous.percent) == current.percent
        else { return current }
        return previous
    }
}
