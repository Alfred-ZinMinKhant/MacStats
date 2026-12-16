import XCTest
@testable import MacStats

// MARK: - lsof parsing

final class PortParserTests: XCTestCase {
    func testParsesWildcardLoopbackAndIPv6() {
        let out = """
        p1301
        cpostgres
        f7
        n[::1]:5432
        f8
        n127.0.0.1:5432
        p2000
        cnode
        n*:3000
        """
        let ports = PortMonitor.parse(out)
        XCTAssertEqual(ports.map(\.port), [3000, 5432])
        XCTAssertEqual(ports.first { $0.port == 3000 }?.command, "node")
        XCTAssertEqual(ports.first { $0.port == 5432 }?.pid, 1301)
    }

    func testSamePidAndPortOnTwoAddressFamiliesIsOneRow() {
        let out = "p10\ncredis-server\nn127.0.0.1:6379\nn[::1]:6379\n"
        XCTAssertEqual(PortMonitor.parse(out).count, 1)
    }

    func testEphemeralAndSystemPortsAreFlaggedAsNoise() {
        let out = "p1\ncAirPlay Receiver\nn*:7000\np2\ncmyserver\nn*:50463\np3\ncmyserver\nn*:8080\n"
        let byPort = Dictionary(uniqueKeysWithValues: PortMonitor.parse(out).map { ($0.port, $0) })
        XCTAssertTrue(byPort[7000]!.isNoise)    // known system helper
        XCTAssertTrue(byPort[50463]!.isNoise)   // ephemeral range
        XCTAssertFalse(byPort[8080]!.isNoise)
    }

    func testCommandNamesWithSpacesSurvive() {
        let out = "p5\ncAntigravity IDE Helper (Plugin)\nn127.0.0.1:50533\n"
        XCTAssertEqual(PortMonitor.parse(out).first?.command, "Antigravity IDE Helper (Plugin)")
    }

    func testGarbageAndEmptyInputProduceNothing() {
        XCTAssertTrue(PortMonitor.parse("").isEmpty)
        XCTAssertTrue(PortMonitor.parse("nonsense\nn:\nnabc:def\n").isEmpty)
    }
}

// MARK: - process grouping

final class ProcessGroupTests: XCTestCase {
    func testHelperSuffixRollsUpIntoTheApp() {
        XCTAssertEqual(ProcessMonitor.groupName("Brave Browser Helper (Renderer)"), "Brave Browser")
        XCTAssertEqual(ProcessMonitor.groupName("Google Chrome Helper"), "Google Chrome")
        XCTAssertEqual(ProcessMonitor.groupName("Antigravity IDE Helper (Plugin)"), "Antigravity IDE")
    }

    func testPlainNamesAreUnchanged() {
        XCTAssertEqual(ProcessMonitor.groupName("postgres"), "postgres")
        XCTAssertEqual(ProcessMonitor.groupName("WindowServer"), "WindowServer")
    }
}

// MARK: - memory formula

final class MemoryComposeTests: XCTestCase {
    func testUsedIsAppPlusWiredPlusCompressed() {
        let m = MemoryMonitor.compose(internalPages: 1000, purgeablePages: 200, wiredPages: 300,
                                      compressorPages: 400, pageSize: 16384, total: 8 << 30, swapUsed: 5)
        XCTAssertEqual(m.used, (800 + 300 + 400) * 16384)
        XCTAssertEqual(m.wired, 300 * 16384)
        XCTAssertEqual(m.compressed, 400 * 16384)
        XCTAssertEqual(m.swapUsed, 5)
    }

    func testPurgeableLargerThanInternalDoesNotUnderflow() {
        let m = MemoryMonitor.compose(internalPages: 100, purgeablePages: 500, wiredPages: 0,
                                      compressorPages: 0, pageSize: 4096, total: 1 << 30, swapUsed: 0)
        XCTAssertEqual(m.used, 0)
    }

    func testFractionIsUsedOverTotal() {
        let m = MemoryStats(used: 2, total: 8)
        XCTAssertEqual(m.fraction, 0.25, accuracy: 1e-9)
        XCTAssertEqual(MemoryStats().fraction, 0)
    }
}

// MARK: - CPU maths

final class CPUComputeTests: XCTestCase {
    private func cores(_ n: Int, user: UInt32 = 0, system: UInt32 = 0, idle: UInt32 = 0) -> [[UInt32]] {
        Array(repeating: [user, system, idle, 0], count: n)
    }

    func testHalfBusyCore() {
        let r = CPUMonitor.compute(previous: cores(1), current: cores(1, user: 30, system: 20, idle: 50), eCores: 0, pCores: 0)
        XCTAssertEqual(r.total, 0.5, accuracy: 1e-9)
        XCTAssertEqual(r.user, 0.3, accuracy: 1e-9)
        XCTAssertEqual(r.system, 0.2, accuracy: 1e-9)
        XCTAssertEqual(r.idle, 0.5, accuracy: 1e-9)
    }

    func testCounterWrapAroundIsHandled() {
        let before: [[UInt32]] = [[UInt32.max - 9, 0, 0, 0]]
        let after: [[UInt32]] = [[10, 0, 90, 0]]   // user advanced by 20 (wrapped), idle by 90
        let r = CPUMonitor.compute(previous: before, current: after, eCores: 0, pCores: 0)
        XCTAssertEqual(r.user, 20.0 / 110.0, accuracy: 1e-9)
    }

    func testEfficiencyCoresAreTheFirstOnes() {
        // 4 efficiency cores fully busy, 4 performance cores idle.
        var current = cores(4, user: 100)
        current += cores(4, idle: 100)
        let r = CPUMonitor.compute(previous: cores(8), current: current, eCores: 4, pCores: 4)
        XCTAssertEqual(r.efficiency!, 1.0, accuracy: 1e-9)
        XCTAssertEqual(r.performance!, 0.0, accuracy: 1e-9)
    }

    func testMismatchedCoreCountsGiveZeros() {
        let r = CPUMonitor.compute(previous: cores(2), current: cores(4, user: 1), eCores: 2, pCores: 2)
        XCTAssertEqual(r.total, 0)
        XCTAssertEqual(r.cores.count, 4)
    }

    func testNoElapsedTicksDoesNotDivideByZero() {
        let r = CPUMonitor.compute(previous: cores(2), current: cores(2), eCores: 1, pCores: 1)
        XCTAssertEqual(r.total, 0)
        XCTAssertEqual(r.cores, [0, 0])
    }
}

// MARK: - sensor summary (the bug that showed 64 C instead of 43 C)

final class SensorSummaryTests: XCTestCase {
    func testCuratedCoreSensorsIgnoreHotterLooseOnes() {
        let r = SensorMonitor.summarize([
            ("Tp01", 42), ("Tp05", 44), ("Tp0b", 43),        // curated core die sensors
            ("Tp02", 88), ("Tp00", 90),                       // other Tp* keys that run much hotter
        ])
        XCTAssertEqual(r.cpu!, 43, accuracy: 1e-9)
        XCTAssertEqual(r.cpuMax!, 44, accuracy: 1e-9)
    }

    func testFallsBackToPrefixGroupWhenNoCuratedKeyExists() {
        let r = SensorMonitor.summarize([("Tp0A", 50), ("Tp0C", 60)])
        XCTAssertEqual(r.cpu!, 55, accuracy: 1e-9)
    }

    func testGPUUsesCuratedKeysAndFallsBack() {
        XCTAssertEqual(SensorMonitor.summarize([("Tg0f", 40), ("Tg0j", 50), ("Tg0e", 99)]).gpu!, 45, accuracy: 1e-9)
        XCTAssertEqual(SensorMonitor.summarize([("Tg0e", 40), ("Tg0m", 60)]).gpu!, 50, accuracy: 1e-9)
    }

    func testSSDIsHottestBatteryIsAverageWifiIsSingleKey() {
        let r = SensorMonitor.summarize([("TH0x", 30), ("TH0a", 35), ("TB0T", 30), ("TB1T", 32), ("TW0P", 38)])
        XCTAssertEqual(r.ssd!, 35, accuracy: 1e-9)
        XCTAssertEqual(r.battery!, 31, accuracy: 1e-9)
        XCTAssertEqual(r.wifi!, 38, accuracy: 1e-9)
    }

    func testEmptyInputGivesNoReadings() {
        let r = SensorMonitor.summarize([])
        XCTAssertNil(r.cpu); XCTAssertNil(r.gpu); XCTAssertNil(r.ssd); XCTAssertNil(r.battery); XCTAssertNil(r.wifi)
    }

    func testUnrelatedKeysAreKeptInTheRawListOnly() {
        let r = SensorMonitor.summarize([("TVD0", 83)])
        XCTAssertNil(r.cpu)
        XCTAssertEqual(r.all.count, 1)
    }
}

// MARK: - alerts fire once per episode

@MainActor
final class AlertTests: XCTestCase {
    private func make() -> (AlertManager, () -> [String]) {
        var ids: [String] = []
        let m = AlertManager(deliver: { id, _, _ in ids.append(id) })
        return (m, { ids })
    }

    func testCriticalPressureAlertsOnceThenRearmsAfterRecovery() {
        let (m, sent) = make()
        m.update(pressure: .normal, thermal: .nominal)
        XCTAssertEqual(sent(), [])
        m.update(pressure: .critical, thermal: .nominal)
        m.update(pressure: .critical, thermal: .nominal)
        XCTAssertEqual(sent(), ["pressure"])
        m.update(pressure: .warning, thermal: .nominal)      // recovered
        m.update(pressure: .critical, thermal: .nominal)     // new episode
        XCTAssertEqual(sent(), ["pressure", "pressure"])
    }

    func testThrottlingAlertsForSeriousAndCriticalButNotFair() {
        let (m, sent) = make()
        m.update(pressure: .normal, thermal: .fair)
        XCTAssertEqual(sent(), [])
        m.update(pressure: .normal, thermal: .serious)
        m.update(pressure: .normal, thermal: .critical)      // same episode
        XCTAssertEqual(sent(), ["thermal"])
    }

    func testWarningPressureDoesNotAlert() {
        let (m, sent) = make()
        m.update(pressure: .warning, thermal: .nominal)
        XCTAssertEqual(sent(), [])
    }
}

// MARK: - formatting

final class FormatTests: XCTestCase {
    func testDuration() {
        XCTAssertEqual(Fmt.duration(59 * 60), "0h 59m")
        XCTAssertEqual(Fmt.duration(20 * 3600 + 21 * 60), "20h 21m")
        XCTAssertEqual(Fmt.duration(2 * 86400 + 3 * 3600), "2d 3h")
    }

    func testPercentAndTemperature() {
        XCTAssertEqual(Fmt.pct(0.796), "80%")
        XCTAssertEqual(Fmt.temp(42.6), "43°C")
        XCTAssertEqual(Fmt.temp(nil), "—")
    }
}
