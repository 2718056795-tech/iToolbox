import Foundation

extension OpticsDocument.Surface {
    /// Departure from the base conic in lens units. The coefficient at index zero
    /// multiplies r². Evaluate in r² so the two halves of a meridional cut agree.
    func evenAsphereSag(at height: Double) -> Double {
        guard !evenAsphereCoefficients.isEmpty, height != 0 else { return 0 }
        let square = height * height
        var value = 0.0
        for coefficient in evenAsphereCoefficients.reversed() {
            value = (value + coefficient) * square
        }
        return value
    }
}
