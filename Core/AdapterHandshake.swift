import Foundation

extension PowerReading {
    // As in MiniWatts PowerSnapshot, prefer Source, then display the transport.
    // Keep the raw field separate: a phone connector is not an adapter identity.
    func handshakeSource(deviceIdentifier: String) -> String? {
        guard externalConnected != false else { return nil }
        if let adapterSource { return adapterSource }
        guard externalConnected == true else { return nil }
        return transport(deviceIdentifier: deviceIdentifier)
    }

    /// Report the physical port only for identifiers with a known connector.
    /// It says nothing about the adapter's own plug, PD support or identity.
    func transport(deviceIdentifier: String) -> String? {
        // A valid USB PD menu can be available even if HID is unavailable.
        // Never let it override wireless input or conflicting sensor signals.
        let menuOnly = externalConnected == true && connection == nil &&
            usbVolts == nil && wirelessVolts == nil && !profiles.isEmpty
        guard connection == "有线" || menuOnly else { return connection }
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
        default: return "有线"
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
