import Foundation

extension PowerReading {
    /// Report the physical port only for identifiers with a known connector.
    /// It says nothing about the adapter's own plug, PD support or identity.
    func transport(deviceIdentifier: String) -> String? {
        guard connection == "有线" else { return connection }
        let family = deviceIdentifier.split(separator: ",").first.map(String.init)
        switch family {
        case "iPhone16", "iPhone17", "iPhone18", "iPhone19":
            return "USB-C"
        case "iPhone15" where ["iPhone15,4", "iPhone15,5"].contains(deviceIdentifier):
            return "USB-C"
        case "iPhone11", "iPhone12", "iPhone13", "iPhone14":
            return "Lightning"
        case "iPhone15" where ["iPhone15,2", "iPhone15,3"].contains(deviceIdentifier):
            return "Lightning"
        default: return connection
        }
    }

    var contractLabel: String? {
        contract.map { profile in
            // Keep more precision when a rounded label would misstate the contract.
            let v = profile.millivolts % 100 == 0 ? "%.1f" : (profile.millivolts % 10 == 0 ? "%.2f" : "%.3f")
            let a = profile.milliamps % 10 == 0 ? "%.2f" : "%.3f"
            return String(format: v + " V × " + a + " A", profile.volts, profile.amps)
        }
    }
}
