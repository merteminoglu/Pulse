import XCTest
@testable import Pulse

final class AppGroupingTests: XCTestCase {
    private func bundle(_ path: String) -> String? { AppGrouping.bundlePath(forExecutable: path) }

    func testHelpersBelongToTheirApp() {
        XCTAssertEqual(bundle("/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"),
                       "/Applications/Google Chrome.app")
        XCTAssertEqual(bundle("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend"),
                       "/Applications/Xcode.app")
    }

    func testAppsInsideAnAppStandAlone() {
        XCTAssertEqual(bundle("/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator"),
                       "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app")
        XCTAssertEqual(bundle("/Applications/Xcode.app/Contents/Applications/Instruments.app/Contents/MacOS/Instruments"),
                       "/Applications/Xcode.app/Contents/Applications/Instruments.app")
    }

    func testPlainExecutables() {
        XCTAssertNil(bundle("/usr/libexec/trustd"))
        XCTAssertNil(bundle("/opt/homebrew/bin/node"))
        XCTAssertNil(bundle(""))
        // An executable that merely ends in .app is not a bundle.
        XCTAssertNil(bundle("/tmp/tool.app"))
        XCTAssertEqual(AppGrouping.displayName(forExecutable: "/usr/libexec/trustd"), "trustd")
    }
}

final class CodeIdentityTests: XCTestCase {
    private func classify(platform: Bool = false, adHoc: Bool = false, leaf: String? = nil) -> (CodeIdentity.Origin, String) {
        CodeIdentity.classify(isPlatform: platform, isAdHoc: adHoc, leaf: leaf)
    }

    func testOrigins() {
        XCTAssertTrue(classify(platform: true, leaf: "macOS Software Signing") == (.apple, "Apple, part of macOS"))
        XCTAssertTrue(classify(leaf: "Apple Mac OS Application Signing") == (.appStore, "Mac App Store"))
        XCTAssertTrue(classify(leaf: "Developer ID Application: Google LLC (EQHXZ8M8AV)") == (.developerID, "Google LLC (Developer ID)"))
        XCTAssertTrue(classify(leaf: "Developer ID Application: Foo (Bar) Ltd (ABCDE12345)") == (.developerID, "Foo (Bar) Ltd (Developer ID)"))
        XCTAssertTrue(classify(leaf: "My Certificate") == (.otherCertificate, "My Certificate"))
        XCTAssertTrue(classify(adHoc: true) == (.adHoc, "No developer identity"))
        XCTAssertTrue(classify() == (.unsigned, "Not signed"))
    }

    func testReadsARunningPlatformProcess() {
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        guard let finder else { return }
        let identity = CodeIdentity.read(pid: finder.processIdentifier)
        XCTAssertEqual(identity.origin, .apple)
        XCTAssertTrue(identity.isValid)
        XCTAssertEqual(identity.identifier, "com.apple.finder")
    }

    func testFactsAboutThisProcess() throws {
        let facts = try XCTUnwrap(ProcessFacts.read(pid: getpid()))
        XCTAssertTrue(facts.path.hasSuffix("/Pulse"))
        XCTAssertNotNil(facts.parent)
        XCTAssertLessThan(abs(try XCTUnwrap(facts.started).timeIntervalSinceNow), 3_600)
    }
}

final class CoreOrderTests: XCTestCase {
    func testPerformanceCoresComeFirst() {
        XCTAssertEqual(SystemInfo.order(total: 8, efficiency: [0, 1, 2, 3], expected: 4), [4, 5, 6, 7, 0, 1, 2, 3])
        XCTAssertEqual(SystemInfo.order(total: 4, efficiency: [2, 3], expected: 2), [0, 1, 2, 3])
    }

    func testUnexpectedDeviceTreeKeepsKernelOrder() {
        XCTAssertEqual(SystemInfo.order(total: 4, efficiency: [], expected: 2), [0, 1, 2, 3])
        XCTAssertEqual(SystemInfo.order(total: 4, efficiency: [3, 9], expected: 2), [0, 1, 2, 3])
    }

    func testThisMac() {
        XCTAssertEqual(SystemInfo.coreOrder.sorted(), Array(0..<SystemInfo.coreLayout.total))
    }

    func testSamplerReordersCores() throws {
        var busy: UInt32 = 0
        let sampler = CPUSampler(layout: CoreLayout(performance: 1, efficiency: 1), coreOrder: [1, 0]) {
            busy += 100
            return ([CPUTicks(user: busy, system: 0, idle: 0, nice: 0), CPUTicks(user: 0, system: 0, idle: busy, nice: 0)],
                    LoadAverage(one: 0, five: 0, fifteen: 0))
        }
        let start = ContinuousClock.now
        _ = sampler.sample(now: start)
        XCTAssertEqual(try XCTUnwrap(sampler.sample(now: start + .seconds(1))).perCore, [0, 100])
    }
}
