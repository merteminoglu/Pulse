import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

struct RawInterfaceCounters: Equatable {
    let name: String
    let flags: Int32
    let rxBytes: UInt64
    let txBytes: UInt64
    let baudrate: UInt64
    var index: Int32 = 0
}

final class NetworkSampler: Sampler {
    typealias CountersProvider = () -> [RawInterfaceCounters]
    typealias PrimaryInfoProvider = ([RawInterfaceCounters]) -> InterfaceInfo?

    /// Loopback, Apple's peer-to-peer links, and what runs over another
    /// interface (tunnels, virtual machines, captures) and would count twice.
    static let excludedPrefixes: [String] = [
        "lo", "awdl", "llw", "nan", "utun", "bridge", "gif", "stf", "anpi", "ap",
        "tun", "tap", "ipsec", "ppp", "feth", "vmenet", "vmnet", "vnic", "pktap"
    ]

    private let countersProvider: CountersProvider
    private let primaryProvider: PrimaryInfoProvider

    private var previousByInterface: [String: (rx: UInt64, tx: UInt64)] = [:]
    private var previousTime: ContinuousClock.Instant?
    private var previousPrimaryName: String?
    private var sessionRx: UInt64 = 0
    private var sessionTx: UInt64 = 0
    /// A longer gap since the last reading means sleep/wake: start over.
    var maxGap: Duration = .seconds(5)

    /// Interface details (Wi-Fi name, IP, link speed) only show in the network
    /// panel, and reading the SSID is an XPC round trip to the Wi-Fi daemon,
    /// so the store turns this on only while that panel is open.
    var includesInterfaceDetails = true

    init(
        countersProvider: @escaping CountersProvider = NetworkSampler.readInterfaceCounters,
        primaryProvider: @escaping PrimaryInfoProvider = NetworkSampler.resolvePrimaryInterface
    ) {
        self.countersProvider = countersProvider
        self.primaryProvider = primaryProvider
    }

    func reset() {
        previousByInterface.removeAll()
        previousTime = nil
    }

    static func shouldIncludeInterface(name: String, flags: Int32) -> Bool {
        let isUp = (flags & Int32(IFF_UP)) != 0
        let isLoopback = (flags & Int32(IFF_LOOPBACK)) != 0
        return isUp && !isLoopback && isCandidate(name)
    }

    private static func isCandidate(_ name: String) -> Bool {
        !excludedPrefixes.contains { name.hasPrefix($0) }
    }

    func sample(now: ContinuousClock.Instant) -> NetworkSample? {
        let rawList = countersProvider()
        let active = rawList.filter { Self.shouldIncludeInterface(name: $0.name, flags: $0.flags) }
        let primary = includesInterfaceDetails ? primaryProvider(rawList) : nil

        if let prevPrimary = previousPrimaryName,
           let currentPrimary = primary?.bsdName,
           prevPrimary != currentPrimary {
            reset()
        }
        previousPrimaryName = primary?.bsdName

        var currentMap: [String: (rx: UInt64, tx: UInt64)] = [:]
        for item in active {
            currentMap[item.name] = (rx: item.rxBytes, tx: item.txBytes)
        }

        guard let prevTime = previousTime else {
            previousByInterface = currentMap
            previousTime = now
            return nil
        }

        let elapsed = now - prevTime
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        if seconds <= 0 || elapsed > maxGap {
            previousByInterface = currentMap
            previousTime = now
            return nil
        }

        var deltaRx: UInt64 = 0
        var deltaTx: UInt64 = 0

        for (name, cur) in currentMap {
            if let prev = previousByInterface[name] {
                if cur.rx >= prev.rx {
                    deltaRx &+= (cur.rx - prev.rx)
                }
                if cur.tx >= prev.tx {
                    deltaTx &+= (cur.tx - prev.tx)
                }
            }
        }

        previousByInterface = currentMap
        previousTime = now

        sessionRx &+= deltaRx
        sessionTx &+= deltaTx

        let rxRate = Double(deltaRx) / seconds
        let txRate = Double(deltaTx) / seconds

        return NetworkSample(
            rxPerSec: rxRate,
            txPerSec: txRate,
            sessionRx: sessionRx,
            sessionTx: sessionTx,
            primary: primary
        )
    }

    /// Details for the primary interface right now, without touching rate baselines.
    func currentInterface() -> InterfaceInfo? {
        primaryProvider(countersProvider())
    }

    // MARK: - Counters

    /// The interfaces that count towards the totals, by kernel index. The
    /// full list (about 30 on a current Mac) is only read for their names: it
    /// costs far more, and macOS cuts its counters to 32 bits for ordinary
    /// apps, so they wrap every 4 GB. Only touched from the main thread.
    private static var watched: [(index: Int32, name: String)] = []
    private static var watchedCount: Int32 = -1     // of all interfaces, when `watched` was made
    private static var readsUntilRefresh = 0

    static func readInterfaceCounters() -> [RawInterfaceCounters] {
        let count = interfaceCount()
        readsUntilRefresh -= 1
        if count != watchedCount || readsUntilRefresh <= 0 {
            // Interfaces that are down stay on the list, so one coming up
            // counts from the next reading on.
            watched = readInterfaceList().filter { isCandidate($0.name) }.map { ($0.index, $0.name) }
            watchedCount = count
            readsUntilRefresh = 60
        }
        var result: [RawInterfaceCounters] = []
        for interface in watched {
            guard let counters = readInterface(index: interface.index, name: interface.name) else {
                readsUntilRefresh = 0
                continue
            }
            result.append(counters)
        }
        return result
    }

    private static func interfaceCount() -> Int32 {
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT]
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctl(&mib, 5, &count, &size, nil, 0) == 0 ? count : -1
    }

    private static func readInterface(index: Int32, name: String) -> RawInterfaceCounters? {
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL]
        var data = ifmibdata()
        var size = MemoryLayout<ifmibdata>.size
        guard sysctl(&mib, 6, &data, &size, nil, 0) == 0 else { return nil }
        return RawInterfaceCounters(name: name, flags: Int32(bitPattern: data.ifmd_flags),
                                    rxBytes: data.ifmd_data.ifi_ibytes, txBytes: data.ifmd_data.ifi_obytes,
                                    baudrate: data.ifmd_data.ifi_baudrate, index: index)
    }

    /// Reused across reads: the list is about 15 KB.
    private static var interfaceListBuffer = [UInt8](repeating: 0, count: 32 * 1024)

    static func readInterfaceList() -> [RawInterfaceCounters] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        // Borrow the buffer rather than copy it: a second reference would
        // make the array copy itself on the first write.
        var buffer: [UInt8] = []
        swap(&buffer, &interfaceListBuffer)
        defer { swap(&buffer, &interfaceListBuffer) }

        var len = buffer.count
        if sysctl(&mib, 6, &buffer, &len, nil, 0) != 0 {
            // More interfaces than fit: grow to the reported size and retry once.
            guard errno == ENOMEM else { return [] }
            var needed = 0
            guard sysctl(&mib, 6, nil, &needed, nil, 0) == 0, needed > 0 else { return [] }
            buffer = [UInt8](repeating: 0, count: needed + 4096)
            len = buffer.count
            guard sysctl(&mib, 6, &buffer, &len, nil, 0) == 0 else { return [] }
        }

        var results: [RawInterfaceCounters] = []
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= len {
            let hdrBounds = buffer.withUnsafeBytes { rawPtr -> (Int, Int32) in
                let hdr = rawPtr.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                return (Int(hdr.ifm_msglen), Int32(hdr.ifm_type))
            }
            let msgLen = hdrBounds.0
            let msgType = hdrBounds.1
            guard msgLen > 0, offset + msgLen <= len else { break }

            if msgType == RTM_IFINFO2 {
                buffer.withUnsafeBytes { rawPtr in
                    let hdr2 = rawPtr.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let sdlOffset = offset + MemoryLayout<if_msghdr2>.size
                    if sdlOffset + MemoryLayout<sockaddr_dl>.size <= offset + msgLen {
                        let sdl = rawPtr.loadUnaligned(fromByteOffset: sdlOffset, as: sockaddr_dl.self)
                        let nameLen = Int(sdl.sdl_nlen)
                        let dataOffset = sdlOffset + 8 // offset of sdl_data in sockaddr_dl
                        if nameLen > 0, dataOffset + nameLen <= offset + msgLen {
                            let slice = rawPtr[dataOffset..<(dataOffset + nameLen)]
                            if let name = String(bytes: slice, encoding: .utf8) {
                                results.append(
                                    RawInterfaceCounters(
                                        name: name,
                                        flags: hdr2.ifm_flags,
                                        rxBytes: hdr2.ifm_data.ifi_ibytes,
                                        txBytes: hdr2.ifm_data.ifi_obytes,
                                        baudrate: hdr2.ifm_data.ifi_baudrate,
                                        index: Int32(hdr2.ifm_index)
                                    )
                                )
                            }
                        }
                    }
                }
            }
            offset += msgLen
        }

        return results
    }

    static func resolvePrimaryInterface(from counters: [RawInterfaceCounters]) -> InterfaceInfo? {
        let primaryName = defaultRouteInterfaceName()
            ?? counters.first(where: { shouldIncludeInterface(name: $0.name, flags: $0.flags) })?.name
        guard let bsdName = primaryName else { return nil }

        let wifiClient = CWWiFiClient.shared()
        let wifiInterface = wifiClient.interface(withName: bsdName)
        let isWiFi = wifiInterface != nil || (wifiClient.interfaceNames()?.contains(bsdName) ?? false)

        let kind: InterfaceKind
        if isWiFi {
            kind = .wifi
        } else if bsdName.hasPrefix("en") {
            kind = .ethernet
        } else {
            kind = .other
        }

        let ssid = wifiInterface?.ssid()
        let ipv4 = ipv4Address(for: bsdName)

        let linkSpeed: Int?
        if let txRate = wifiInterface?.transmitRate(), txRate > 0 {
            linkSpeed = Int(txRate.rounded())
        } else if let counter = counters.first(where: { $0.name == bsdName }), counter.baudrate >= 1_000_000 {
            linkSpeed = Int(counter.baudrate / 1_000_000)
        } else {
            linkSpeed = nil
        }

        return InterfaceInfo(
            bsdName: bsdName,
            kind: kind,
            ssid: (ssid?.isEmpty == false) ? ssid : nil,
            localIPv4: ipv4,
            linkSpeedMbps: linkSpeed
        )
    }

    /// One session with configd for the app's lifetime instead of one per read.
    private static let dynamicStore = SCDynamicStoreCreate(nil, "Pulse" as CFString, nil, nil)

    private static func defaultRouteInterfaceName() -> String? {
        guard let store = dynamicStore,
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let primary = dict["PrimaryInterface"] as? String, !primary.isEmpty else {
            return nil
        }
        return primary
    }

    private static func ipv4Address(for interfaceName: String) -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(first) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let name = String(cString: current.pointee.ifa_name)
            guard name == interfaceName,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 {
                return String(cString: hostname)
            }
        }
        return nil
    }
}
