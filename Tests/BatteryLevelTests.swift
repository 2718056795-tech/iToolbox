import Foundation
import XCTest
@testable import ToolboxCore

final class BatteryLevelTests: XCTestCase {
    private typealias Fields = [String: Any]

    private func check(_ label: String, _ sources: [Fields], _ registry: Fields?, _ device: Float,
                       _ percent: Int?, _ source: BatteryLevel.Source?,
                       file: StaticString = #filePath, line: UInt = #line) {
        let result = BatteryLevel.resolve(sources: sources, registry: registry, device: device)
        XCTAssertEqual(result?.percent, percent, label, file: file, line: line)
        XCTAssertEqual(result?.source, source, label, file: file, line: line)
    }

    func testPowerdPrefersTheInternalBatteryRegardlessOfSourceOrder() {
        let battery: Fields = ["Type": "InternalBattery", "Current Capacity": NSNumber(value: 68),
                               "Max Capacity": 100, "Is Present": true]
        let transport: Fields = ["Transport Type": "Internal", "Current Capacity": 68]
        let accessory: Fields = ["Transport Type": "Bluetooth", "Current Capacity": 91]
        let ups: Fields = ["Type": "UPS", "Current Capacity": 99]
        let cases: [(String, [Fields], Int)] = [
            ("精确读数优先于设备的 70%", [battery], 68),
            ("内置电池排在最前", [battery, accessory, ups], 68),
            ("内置电池排在中间", [accessory, transport, ups], 68),
            ("内置电池排在最后", [ups, accessory, battery], 68),
            ("唯一电源缺少类型", [["Current Capacity": 68]], 68),
            ("零电量", [["Type": "InternalBattery", "Current Capacity": 0]], 0),
            ("数字 1 不是布尔值", [["Current Capacity": NSNumber(value: 1)]], 1),
            ("满电", [["Current Capacity": 100, "Max Capacity": 100]], 100)
        ]
        for (name, sources, expected) in cases {
            check(name, sources, ["CurrentCapacity": 64], 0.70, expected, .powerd)
        }
    }

    func testExternalAbsentOrAmbiguousSourcesFallBackToRegistry() {
        let cases: [(String, [Fields])] = [
            ("没有电源", []),
            ("没有读数", [["Type": "InternalBattery"]]),
            ("电池不在位", [["Type": "InternalBattery", "Is Present": false, "Current Capacity": 68]]),
            ("未标类型也须在位", [["Is Present": NSNumber(value: false), "Current Capacity": 68]]),
            ("单个外设", [["Type": "UPS", "Current Capacity": 88]]),
            ("仅标外部连接", [["Transport Type": "Bluetooth", "Current Capacity": 88]]),
            ("多个外设", [["Type": "UPS", "Current Capacity": 50], ["Type": "Accessory", "Current Capacity": 33]]),
            ("多源均无类型", [["Current Capacity": 80], ["Current Capacity": 75]]),
            ("内置读数冲突", [["Type": "InternalBattery", "Current Capacity": 20],
                           ["Transport Type": "Internal", "Current Capacity": 48]]),
            ("容量单位不是百分比", [["Current Capacity": 68, "Max Capacity": 4500]])
        ]
        for (name, sources) in cases {
            check(name, sources, ["CurrentCapacity": 68, "MaxCapacity": 100], 0.70, 68, .registry)
        }
    }

    func testRegistryUsesOnlyPercentageCapacity() {
        let cases: [(Fields, Int, BatteryLevel.Source)] = [
            (["CurrentCapacity": 68, "AppleRawCurrentCapacity": 2100, "DesignCapacity": 4000], 68, .registry),
            (["CurrentCapacity": 0, "MaxCapacity": 100], 0, .registry),
            (["CurrentCapacity": NSNumber(value: 100)], 100, .registry),
            (["AppleRawCurrentCapacity": 68, "AppleRawMaxCapacity": 100, "DesignCapacity": 100], 70, .device),
            (["CurrentCapacity": 68, "MaxCapacity": 4000, "DesignCapacity": 5000], 70, .device),
            (["CurrentCapacity": 3000, "MaxCapacity": 4000], 70, .device),
            ([:], 70, .device)
        ]
        for (index, row) in cases.enumerated() {
            check("注册表样本 \(index)", [], row.0, 0.70, row.1, row.2)
        }
    }

    func testInvalidValuesAreNeverCoercedIntoPercentages() {
        let invalid: [Any] = [true, false, NSNumber(value: true), "68", NSNull(), [68], -1, 101,
                              Double.nan, Double.infinity, -Double.infinity, Int.max]
        for value in invalid {
            let label = "\(type(of: value)) \(value)"
            check("电源当前容量 " + label, [["Current Capacity": value]], ["CurrentCapacity": 64], 0.70, 64, .registry)
            check("注册表当前容量 " + label, [], ["CurrentCapacity": value], 0.70, 70, .device)
        }
        let badMaxima: [Any] = [true, "100", NSNull(), 0, 99, 101, Double.nan]
        for value in badMaxima {
            check("电源上限 \(value)", [["Current Capacity": 68, "Max Capacity": value]], nil, 0.70, 70, .device)
            check("注册表上限 \(value)", [], ["CurrentCapacity": 68, "MaxCapacity": value], 0.70, 70, .device)
        }
    }

    func testFinerValueWithinSameBatteryBandAndApproximationLabel() {
        let coarse = [["Type": "InternalBattery", "Current Capacity": 70]] as [Fields]
        check("设备给出更细的读数", coarse, nil, 0.68, 68, .device)
        check("注册表给出更细的读数", coarse, ["CurrentCapacity": 68], 0.70, 68, .registry)
        check("不采纳偏离范围的旧读数", coarse, nil, 0.56, 70, .powerd)
        check("电池不在位", [], ["CurrentCapacity": 68, "BatteryInstalled": false], 0.70, 70, .device)
        check("内置类型与蓝牙传输矛盾", [
            ["Type": "InternalBattery", "Transport Type": "Bluetooth", "Current Capacity": 10]
        ], nil, 0.68, 68, .device)
        XCTAssertEqual(BatteryLevel.resolve(sources: coarse, registry: nil, device: 0.7)?.text, "约 70%")
        XCTAssertEqual(BatteryLevel.resolve(sources: [], registry: nil, device: 0.68)?.text, "68%")
        XCTAssertEqual(BatteryLevel.resolve(sources: [], registry: ["CurrentCapacity": 70], device: 0.7)?.text, "约 70%")
        check("两路近似仍采用更细的第三路", coarse, ["CurrentCapacity": 70], 0.68, 68, .device)
        check("只有较粗的注册表与精细设备接口", [], ["CurrentCapacity": 70], 0.68, 68, .device)
        check("低电量首档不应接受下一档的 3%", [["Current Capacity": 1]], nil, 0.03, 1, .powerd)
        check("不把 73% 放入 70% 一档", coarse, ["CurrentCapacity": 73], 0.73, 70, .powerd)
        let same = BatteryLevel.resolve(sources: coarse, registry: ["CurrentCapacity": 70], device: 0.7)
        XCTAssertEqual(same?.text, "约 70%")
        XCTAssertEqual(same?.matchingSources, [.powerd, .registry, .device])
        let fine = BatteryLevel.resolve(sources: coarse, registry: ["CurrentCapacity": 68], device: 0.68)
        XCTAssertEqual(fine?.matchingSources, [.registry, .device])
        XCTAssertEqual(fine?.text, "68%")
    }

    func testDeviceRoundsFractionsOnlyWithinItsValidRange() {
        let cases: [(Float, Int?)] = [
            (0, 0), (0.004, 0), (0.125, 13), (0.68, 68), (0.70, 70), (0.996, 100), (1, 100),
            (-1, nil), (-0.001, nil), (1.001, nil), (.nan, nil), (.infinity, nil), (-.infinity, nil)
        ]
        for (device, expected) in cases {
            check("设备电量 \(device)", [], nil, device, expected, expected == nil ? nil : .device)
        }
        check("设备电量未知时仍可读取内置电池", [["Current Capacity": 68]], nil, -1, 68, .powerd)
    }
}
