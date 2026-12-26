import Foundation

enum OpticalGlass {
    /// Returns the catalog index at the given wavelength in micrometres.
    /// CODE V names may include a manufacturer suffix such as `_SCHOTT`.
    static func index(named name: String, wavelength: Double) -> Double? {
        guard wavelength.isFinite, wavelength > 0 else { return nil }
        let requested = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pieces = requested.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let grade = pieces.first ?? ""
        let manufacturer = pieces.count == 2 ? pieces[1] : nil
        guard let entries = gradesByName[normalized(grade)] else { return nil }
        let candidates = entries.filter { manufacturer == nil || $0.manufacturer == manufacturer }
        if candidates.count == 1 { return candidates[0].index(at: wavelength) }

        // Prefer the original spelling only when it resolves a hyphen-normalized collision.
        let exact = candidates.filter { $0.name == grade }
        guard exact.count == 1 else { return nil }
        return exact[0].index(at: wavelength)
    }

    private enum Formula: Int {
        case sellmeier = 2
        case polynomial = 3
    }

    private struct Grade {
        let manufacturer: String
        let name: String
        let formula: Formula
        let wavelengthRange: ClosedRange<Double>
        let coefficients: [Double]

        init?(_ line: Substring) {
            let fields = line.split(separator: "\t")
            guard fields.count == 6, let rawFormula = Int(fields[2]), let formula = Formula(rawValue: rawFormula),
                  let lower = Double(fields[3]), let upper = Double(fields[4]),
                  lower.isFinite, upper.isFinite, lower > 0, upper > lower else { return nil }
            let terms = fields[5].split(separator: " ")
            let coefficients = terms.compactMap { Double($0) }
            guard coefficients.count >= 3, coefficients.count % 2 == 1, coefficients.count == terms.count,
                  coefficients.allSatisfy(\.isFinite) else { return nil }
            self.manufacturer = String(fields[0])
            self.name = String(fields[1])
            self.formula = formula
            self.wavelengthRange = lower...upper
            self.coefficients = coefficients
        }

        func index(at wavelength: Double) -> Double? {
            guard wavelengthRange.contains(wavelength) else { return nil }
            var indexSquared = coefficients[0]
            switch formula {
            case .sellmeier:
                indexSquared += 1
                let squaredWavelength = wavelength * wavelength
                for term in stride(from: 1, to: coefficients.count, by: 2) {
                    let denominator = squaredWavelength - coefficients[term + 1]
                    guard denominator != 0 else { return nil }
                    indexSquared += coefficients[term] * squaredWavelength / denominator
                }
            case .polynomial:
                for term in stride(from: 1, to: coefficients.count, by: 2) {
                    indexSquared += coefficients[term] * pow(wavelength, coefficients[term + 1])
                }
            }
            guard indexSquared.isFinite, indexSquared > 0 else { return nil }
            return sqrt(indexSquared)
        }
    }

    private static func normalized(_ name: String) -> String {
        name.replacingOccurrences(of: "-", with: "")
    }

    private static let gradesByName: [String: [Grade]] = {
        guard let url = catalogURL(), let catalog = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        let grades = catalog.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.compactMap(Grade.init)
        return Dictionary(grouping: grades) { normalized($0.name) }
    }()

    private static func catalogURL() -> URL? {
        #if SWIFT_PACKAGE
        if let url = Bundle.module.url(forResource: "OpticalGlass", withExtension: "txt") { return url }
        #else
        if let url = Bundle.main.url(forResource: "OpticalGlass", withExtension: "txt") { return url }
        #endif

        // Also support command-line use with the catalog next to the executable.
        return Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("OpticalGlass.txt")
    }
}
