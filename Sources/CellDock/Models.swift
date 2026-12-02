import Foundation
#if canImport(CellDockNetworkIPC)
import CellDockNetworkIPC
#endif

enum ModemConnectionState: String, Codable, Equatable {
    case disconnected
    case connecting
    case connected
    case error
}

enum ModemLifecyclePhase: Equatable {
    case normal
    case restarting
    case reconnecting
}

enum ModemOperationalState: Equatable {
    case absent
    case enumerating
    case initializing
    case configurationRequired
    case ready
    case restarting
    case reconnecting
    case failed
}

enum SIMState: Equatable {
    case unavailable
    case initializing
    case absent
    case pinRequired
    case pukRequired
    case ready
    case queryFailed
}

enum CellularRegistrationState: Equatable {
    case unavailable
    case notRegistered
    case registered
    case searching
    case denied
    case unknown
    case roaming
    case queryFailed

    var hasService: Bool {
        self == .registered || self == .roaming
    }
}

enum VoiceServiceAvailability: Equatable {
    case unavailable
    case available
    case likelyDataOnly
    case unknown
}

enum CellularDataConnectionState: Equatable {
    case disabled
    case waitingForModem
    case starting
    /// The service is enabled but the ECM interface has no carrier at all.
    /// Nothing is "connecting" here, so this must not be reported as `starting`;
    /// `isRetrying` says whether automatic repair is still working on it.
    case linkDown(isRetrying: Bool)
    case interfaceReady
    case available
    case recovering
    case failed
}

struct ModemUSBConfiguration: Equatable, Codable {
    let vendorID: Int
    let productID: Int
    let diagnosticEnabled: Bool
    let nmeaEnabled: Bool
    let atPortEnabled: Bool
    let modemEnabled: Bool
    let networkEnabled: Bool
    let adbEnabled: Bool
    let audioEnabled: Bool

    static let maVoTarget = ModemUSBConfiguration(
        vendorID: 0x2C7C,
        productID: 0x0125,
        diagnosticEnabled: true,
        nmeaEnabled: true,
        atPortEnabled: true,
        modemEnabled: true,
        networkEnabled: true,
        adbEnabled: true,
        audioEnabled: true
    )

    static let maVoTargetWithoutADB = ModemUSBConfiguration(
        vendorID: 0x2C7C,
        productID: 0x0125,
        diagnosticEnabled: true,
        nmeaEnabled: true,
        atPortEnabled: true,
        modemEnabled: true,
        networkEnabled: true,
        adbEnabled: false,
        audioEnabled: true
    )

    /// iPhone/iPad data-only. Identical to `maVoTarget` except for the audio
    /// flag, so switching between the two rewrites a single field — the
    /// smallest possible change, and therefore the one least likely to be
    /// written wrong. Verified on hardware: the module still provides cellular
    /// data over Type-C while no longer enumerating as a UAC sound card, so
    /// iOS does not claim the system audio output.
    static let mobileDataOnly = ModemUSBConfiguration(
        vendorID: 0x2C7C,
        productID: 0x0125,
        diagnosticEnabled: true,
        nmeaEnabled: true,
        atPortEnabled: true,
        modemEnabled: true,
        networkEnabled: true,
        adbEnabled: true,
        audioEnabled: false
    )

    /// Factory DJI identity. DJOneHub only scans for 2CA3:4006, so restoring
    /// this identity is what makes the module visible to it again. ADB and USB
    /// audio are both off; CDC-ECM cellular data is retained.
    static let djiStock = ModemUSBConfiguration(
        vendorID: 0x2CA3,
        productID: 0x4006,
        diagnosticEnabled: true,
        nmeaEnabled: true,
        atPortEnabled: true,
        modemEnabled: true,
        networkEnabled: true,
        adbEnabled: false,
        audioEnabled: false
    )

    var isSafeDJISource: Bool {
        self == Self.djiStock
    }

    var isCellDockTarget: Bool {
        self == Self.maVoTarget
    }

    /// The switchable mode this configuration represents, or nil for a known
    /// transitional value or a configuration CellDock has never verified.
    ///
    /// Identification deliberately compares the whole configuration rather than
    /// VID/PID: the same physical module reports a different VID/PID in each
    /// mode, and two of the three modes share 2C7C:0125 while differing only in
    /// the audio flag.
    var mode: ModemMode? {
        ModemMode.allCases.first { $0.configuration == self }
    }

    /// Whether CellDock may offer to repair this configuration by switching to
    /// a real mode.
    ///
    /// This deliberately does not enumerate known configurations. A switch
    /// writes the complete target USBCFG — identity and all seven flags — in a
    /// single command, so nothing about the source's flags constrains the
    /// write. The only thing that matters is that this really is a QDC507 we
    /// can still reach.
    ///
    /// Enumerating exact values is what stranded 2CA3:4006 with audio=1: its
    /// flags matched a known transitional value but its identity did not, so it
    /// matched no entry and was refused — even though switching it is a single
    /// ordinary write, and refusing left no way to repair it from the app.
    ///
    /// This must not require `atPortEnabled` either. A USBCFG read reports NV,
    /// not the live configuration, so a module can answer AT right now while
    /// its stored config would drop the AT port at the next restart. That
    /// module is exactly the one that has to be allowed to write a good config
    /// while it still can.
    var isSafeIdentityConversionSource: Bool {
        isKnownQDC507Identity
    }

    /// The two identities a QDC507 enumerates as: the DJI factory identity, and
    /// the Quectel identity CellDock switches it to.
    var isKnownQDC507Identity: Bool {
        ModemMode.allCases.contains {
            $0.configuration.vendorID == vendorID
                && $0.configuration.productID == productID
        }
    }

    var identity: String {
        String(format: "%04X:%04X", vendorID, productID)
    }

    var compactDescription: String {
        "\(identity) · diag=\(diagnosticEnabled ? 1 : 0) · nmea=\(nmeaEnabled ? 1 : 0) · " +
            "at=\(atPortEnabled ? 1 : 0) · modem=\(modemEnabled ? 1 : 0) · " +
            "net=\(networkEnabled ? 1 : 0) · adb=\(adbEnabled ? 1 : 0) · audio=\(audioEnabled ? 1 : 0)"
    }

    var usbcfgValueDescription: String {
        "\(identity),\(usbcfgFlagValues)"
    }

    var usbcfgWriteCommand: String {
        let identifiers = String(format: "0x%04X,0x%04X", vendorID, productID)
        return "AT+QCFG=\"USBCFG\",\(identifiers),\(usbcfgFlagValues)"
    }

    private var usbcfgFlagValues: String {
        [
            diagnosticEnabled,
            nmeaEnabled,
            atPortEnabled,
            modemEnabled,
            networkEnabled,
            adbEnabled,
            audioEnabled
        ]
        .map { $0 ? "1" : "0" }
        .joined(separator: ",")
    }
}

/// The three USB configurations CellDock can put the module into.
///
/// This enum is the whitelist for mode switching. A target that is not one of
/// these is refused before any write is attempted, and a configuration is never
/// assembled at runtime out of individual flags — the whole tuple of VID, PID
/// and the seven USBCFG fields moves together, so a mode can never be written
/// with a mismatched identity.
enum ModemMode: String, CaseIterable, Equatable, Codable {
    /// Full communications terminal on the Mac: cellular data, SMS, calls and
    /// recording. Enumerates USB audio, which is exactly what makes it
    /// unsuitable for a phone or tablet.
    case macFull
    /// Quiet network device for iPhone/iPad: cellular data over Type-C with no
    /// USB audio, so the host keeps its own speakers and microphone.
    case mobileDataOnly
    /// Factory DJI identity, for DJOneHub compatibility.
    case djiStock

    var configuration: ModemUSBConfiguration {
        switch self {
        case .macFull:
            return .maVoTarget
        case .mobileDataOnly:
            return .mobileDataOnly
        case .djiStock:
            return .djiStock
        }
    }

    /// Every mode requires CDC-ECM. A read-back reporting anything else is a
    /// failed write, not a variant worth accepting.
    var requiredUSBNetMode: Int { 1 }

    /// Whether USB call audio exists in this mode. Callers must degrade only the
    /// call UI when this is false, never the whole app: SMS, eSIM, contacts,
    /// proxy and module status stay available in every mode.
    var providesCallAudio: Bool {
        configuration.audioEnabled
    }

    /// Whether the module is actually *running* this mode, as opposed to merely
    /// having it stored.
    ///
    /// `AT+QCFG="USBCFG"` reports what sits in NV, and a write only takes
    /// effect at the next restart — so a stored configuration matching the
    /// target proves nothing by itself. The enumerated VID/PID is what settles
    /// whether it is live.
    ///
    /// This distinction is load-bearing. Treating "stored" as "live" makes a
    /// switch whose restart never landed unrecoverable: every retry would
    /// short-circuit as already-done and report success, while the module stays
    /// on the old identity forever.
    func isLive(
        storedConfiguration: ModemUSBConfiguration,
        storedUSBNetMode: Int,
        enumeratedVendorID: Int,
        enumeratedProductID: Int
    ) -> Bool {
        storedConfiguration == configuration
            && storedUSBNetMode == requiredUSBNetMode
            && storedConfiguration.vendorID == enumeratedVendorID
            && storedConfiguration.productID == enumeratedProductID
    }

    /// Scenario-facing name. The UI presents a situation to choose, never a raw
    /// USBCFG tuple — the flags are dangerous to hand-edit and mean nothing to
    /// the person deciding where to plug the module in.
    var localizedTitle: String {
        switch self {
        case .macFull:
            return L10n.tr("Mac 完整功能")
        case .mobileDataOnly:
            return L10n.tr("iPhone/iPad 纯上网")
        case .djiStock:
            return L10n.tr("DJI/DJOneHub 原始兼容")
        }
    }

    var localizedSummary: String {
        switch self {
        case .macFull:
            return L10n.tr("上网、短信、电话、录音")
        case .mobileDataOnly:
            return L10n.tr("关闭 USB 音频，保留蜂窝网络")
        case .djiStock:
            return L10n.tr("恢复 2CA3:4006，关闭 ADB 与 USB 音频")
        }
    }

    /// What actually happens after the switch: which device to plug into next,
    /// and what stops working until the user switches back.
    var localizedConsequence: String {
        switch self {
        case .macFull:
            return L10n.tr("模块会重启并以 2C7C:0125 枚举。Mac 上可用蜂窝网络、短信、通话与录音；DJOneHub 将无法发现模块。")
        case .mobileDataOnly:
            return L10n.tr("模块会重启并保持 2C7C:0125，但不再枚举 USB 音频。接到 iPhone/iPad 后可蜂窝上网且不占用系统音频；Mac 通话在切回完整模式前不可用。")
        case .djiStock:
            return L10n.tr("模块会重启并恢复为 2CA3:4006，同时关闭 ADB 与 USB 音频。DJOneHub 可重新发现模块；CellDock 通话在切回完整模式前不可用。")
        }
    }

    var systemImageName: String {
        switch self {
        case .macFull:
            return "laptopcomputer"
        case .mobileDataOnly:
            return "iphone"
        case .djiStock:
            return "shippingbox"
        }
    }
}

struct ModemSnapshot: Equatable {
    var state: ModemConnectionState = .disconnected
    var lifecyclePhase: ModemLifecyclePhase = .normal
    var usbIdentity: String?
    var usbLocationID: UInt32?
    var usbRegistryID: UInt64?
    var operatorName: String?
    var accessTechnology: String?
    var signalDBm: Int?
    var signalDetail: String?
    var simState: SIMState = .unavailable
    var simLastError: String?
    /// EPS/packet-domain registration reported by AT+CEREG?.
    var registrationState: CellularRegistrationState = .unavailable
    /// Circuit-switched voice-domain registration reported by AT+CREG?.
    var voiceRegistrationState: CellularRegistrationState = .unavailable
    var simPhoneNumber: String?
    var simICCID: String?
    var simIMSI: String?
    var moduleIMEI: String?
    /// Firmware revision from `AT+QGMR`. Identifies the module across modes
    /// alongside the IMEI, and selects the verified media backend.
    var firmwareRevision: String?
    var usbNetMode: Int?
    var imsMode: Int?
    /// Quectel AT+QCFG="ims" VoLTE_cap. A value of 1 means a VoLTE
    /// session is available, not merely that IMS was enabled in settings.
    var volteSessionAvailable: Bool?
    var usbConfiguration: ModemUSBConfiguration?
    var endpointDescription: String?
    var lastError: String?

    var signalBars: Int {
        guard let signalDBm else { return 0 }
        switch signalDBm {
        case ...(-121): return 0
        case -120...(-111): return 1
        case -110...(-101): return 2
        case -100...(-91): return 3
        default: return 4
        }
    }

    var isConnected: Bool {
        state == .connected
    }

    var simReady: Bool {
        simState == .ready
    }

    var voiceServiceAvailability: VoiceServiceAvailability {
        guard simReady else { return .unavailable }
        if volteSessionAvailable == true {
            return .available
        }

        // CREG only reports network registration; it does not prove that the
        // subscription authorizes voice calls. Some LTE modules also report
        // CREG registered/roaming for data-only SIMs. Missing CNUM/MSISDN is
        // likewise only supporting information and is intentionally ignored.
        if registrationState.hasService,
           volteSessionAvailable == false {
            return .likelyDataOnly
        }
        return .unknown
    }

    var operationalState: ModemOperationalState {
        switch lifecyclePhase {
        case .restarting:
            return .restarting
        case .reconnecting:
            return .reconnecting
        case .normal:
            break
        }

        switch state {
        case .disconnected:
            return .absent
        case .connecting:
            return usbIdentity == nil ? .enumerating : .initializing
        case .error:
            return .failed
        case .connected:
            break
        }

        switch initialSetupState {
        case .ready:
            return .ready
        case .inspecting:
            return .initializing
        case .needsIdentityConversion, .needsECM, .unsupportedIdentity,
             .unsupportedUSBConfiguration, .unsupportedUSBNetMode:
            return .configurationRequired
        case .insertModule:
            return .absent
        case .failed:
            return .failed
        }
    }

    var initialSetupState: ModemInitialSetupState {
        switch state {
        case .disconnected:
            return .insertModule
        case .connecting:
            return .inspecting
        case .error:
            return .failed(lastError ?? L10n.tr("模块连接异常"))
        case .connected:
            break
        }

        guard let usbIdentity else { return .inspecting }
        let normalizedIdentity = usbIdentity.uppercased()
        guard normalizedIdentity == ModemUSBConfiguration.maVoTarget.identity
                || normalizedIdentity == ModemUSBConfiguration.djiStock.identity else {
            return .unsupportedIdentity(normalizedIdentity)
        }
        guard let usbConfiguration else { return .inspecting }

        // Every verified mode is a legitimate operating state, including the
        // DJI stock identity and the audio-less iPhone/iPad mode. Treating
        // those as configuration errors is what previously stranded the
        // module: the main UI refused to open, and the recovery entry point
        // disappeared along with it.
        if usbConfiguration.mode != nil {
            guard let usbNetMode else { return .inspecting }
            switch usbNetMode {
            case 0:
                return .needsECM
            case 1:
                return .ready
            default:
                return .unsupportedUSBNetMode(usbNetMode)
            }
        }

        // Not a mode, but a transitional value CellDock has verified before, so
        // switching to a real mode can repair it.
        if usbConfiguration.isSafeIdentityConversionSource {
            return .needsIdentityConversion
        }

        return .unsupportedUSBConfiguration(usbConfiguration.compactDescription)
    }
}

enum ModemInitialSetupState: Equatable {
    case insertModule
    case inspecting
    case needsIdentityConversion
    case needsECM
    case ready
    case unsupportedIdentity(String)
    case unsupportedUSBConfiguration(String)
    case unsupportedUSBNetMode(Int)
    case failed(String)
}

struct CellularNetworkStatus: Equatable {
    var serviceID: String?
    var serviceName: String?
    var higherPriorityServiceName: String?
    var bsdName: String?
    var isEnabled = false
    var isActive = false
    var isLinkActive = false
    var isPrioritized = false
    var isDemoted = false
    var isSystemPrimary = false
    var isHardwarePresent = false
    var ipv4Address: String?
    var ipv4Router: String?
    var ipv6Address: String?
    /// Resolver addresses currently published for this exact network service.
    /// For DHCP-backed ECM services these originate from the active lease.
    var dnsServers: [String] = []
    var lastError: String?
    var issue: CellularNetworkIssue?

    var isAvailable: Bool {
        serviceID != nil
    }
}

/// Something worth reporting about how a live cellular interface coexists with
/// the other connected modules. Only `.duplicateAddress` is an actual fault.
enum CellularNetworkIssue: Equatable {
    /// Two modules hold the identical IPv4 address. ARP ownership becomes
    /// ambiguous and either interface can stop working, so this needs attention.
    case duplicateAddress(String)
    /// Two modules sit behind the same gateway. QDC507 firmware always exposes
    /// 192.168.225.1/24 on its ECM side, so this is simply the normal shape of a
    /// multi-module setup, exactly like a Mac with Wi-Fi and Ethernet on one LAN.
    /// macOS scopes every service's default route to its own interface, so
    /// routing and internet access are unaffected. The only consequence is that
    /// an unbound connection to the gateway address cannot pick a module.
    case sharedSubnet(String)

    /// Whether the condition needs the user's attention. Informational entries
    /// must never light up the global "configuration problem" indicator, or the
    /// warning would be permanently on for every multi-module setup.
    var isWarning: Bool {
        switch self {
        case .duplicateAddress: return true
        case .sharedSubnet: return false
        }
    }

    var localizedTitle: String {
        switch self {
        case .duplicateAddress: return L10n.tr("地址冲突")
        case .sharedSubnet: return L10n.tr("共享网段")
        }
    }

    var localizedDetail: String {
        switch self {
        case let .duplicateAddress(address):
            return L10n.tr("其他模组使用了相同的 IP 地址 %@，两个接口都可能无法工作。", address)
        case let .sharedSubnet(router):
            return L10n.tr("与其他模组共用网关 %@。上网不受影响；仅当按 IP 直连时无法区分模组。", router)
        }
    }
}

/// Detects address collisions across simultaneously connected modules. Only
/// interfaces that are enabled, present, and already hold an IPv4 lease can
/// collide, so anything else is reported as conflict-free.
enum CellularNetworkConflictPolicy {
    static func issues(
        forStatusesByLocationID statuses: [UInt32: CellularNetworkStatus]
    ) -> [UInt32: CellularNetworkIssue] {
        let candidates = statuses.filter {
            $0.value.isEnabled && $0.value.isHardwarePresent && $0.value.ipv4Address != nil
        }
        guard candidates.count > 1 else { return [:] }

        var issues: [UInt32: CellularNetworkIssue] = [:]
        var locationsByAddress: [String: [UInt32]] = [:]
        for (locationID, status) in candidates {
            guard let address = status.ipv4Address else { continue }
            locationsByAddress[address, default: []].append(locationID)
        }
        for (address, locationIDs) in locationsByAddress where locationIDs.count > 1 {
            for locationID in locationIDs {
                issues[locationID] = .duplicateAddress(address)
            }
        }

        var locationsByRouter: [String: [UInt32]] = [:]
        for (locationID, status) in candidates where issues[locationID] == nil {
            guard let router = status.ipv4Router else { continue }
            locationsByRouter[router, default: []].append(locationID)
        }
        for (router, locationIDs) in locationsByRouter where locationIDs.count > 1 {
            for locationID in locationIDs {
                issues[locationID] = .sharedSubnet(router)
            }
        }
        return issues
    }
}

enum CellularNetworkPresentationPolicy {
    static func effectiveEnabled(
        actualEnabled: Bool,
        pendingEnabled: Bool?
    ) -> Bool {
        pendingEnabled ?? actualEnabled
    }
}

extension CellularNetworkMode {
    static let defaultConnectionMode: CellularNetworkMode = .standby

    var localizedTitle: String {
        switch self {
        case .off: return L10n.tr("完全关闭")
        case .standby: return L10n.tr("保持连接")
        case .preferred: return L10n.tr("蜂窝优先")
        }
    }

    var localizedDetail: String {
        switch self {
        case .off: return L10n.tr("停用蜂窝网络服务")
        case .standby: return L10n.tr("接口保持可用，其他网络优先")
        case .preferred: return L10n.tr("使用蜂窝网络作为主要网络")
        }
    }

    var systemImage: String {
        switch self {
        case .off: return "power"
        case .standby: return "rectangle.connected.to.line.below"
        case .preferred: return "antenna.radiowaves.left.and.right"
        }
    }
}

enum CellularDataConnectionPolicy {
    static func state(
        modem: ModemSnapshot,
        network: CellularNetworkStatus,
        isPresentedEnabled: Bool,
        isChangingNetwork: Bool,
        isRecovering: Bool,
        isRetryingLink: Bool = true
    ) -> CellularDataConnectionState {
        guard isPresentedEnabled else { return .disabled }
        if isRecovering { return .recovering }
        if isChangingNetwork { return .starting }

        switch modem.operationalState {
        case .ready:
            break
        case .failed:
            return .failed
        case .absent, .enumerating, .initializing, .configurationRequired,
             .restarting, .reconnecting:
            return .waitingForModem
        }

        if network.isActive {
            return modem.simState == .ready && modem.registrationState.hasService
                ? .available
                : .interfaceReady
        }
        if network.lastError != nil { return .failed }
        // An enabled service without carrier is a broken link, not a connection
        // in progress. Reporting it as `starting` left the UI claiming "正在连接"
        // forever, because nothing downstream ever populates `lastError`.
        if network.isEnabled, !network.isLinkActive {
            return .linkDown(isRetrying: isRetryingLink)
        }
        return .starting
    }
}

enum NetworkAddressClassifier {
    static func isUsableIPv4(_ address: String) -> Bool {
        let octets = address.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return false }
        let values = octets.compactMap { component -> Int? in
            guard !component.isEmpty,
                  component.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let value = Int(component),
                  (0 ... 255).contains(value) else {
                return nil
            }
            return value
        }
        guard values.count == 4 else { return false }
        if values[0] == 0 || values[0] == 127 || values[0] >= 224 { return false }
        if values[0] == 169 && values[1] == 254 { return false }
        return true
    }
}

enum CellularDNSStateParser {
    static func serverAddresses(from dictionary: [String: Any]?) -> [String] {
        guard let addresses = dictionary?["ServerAddresses"] as? [String] else { return [] }
        var seen: Set<String> = []
        return addresses.compactMap { address in
            let normalized = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { return nil }
            return normalized
        }
    }
}

enum CellularNetworkPriorityPolicy {
    static func shouldAutoPromote(
        network: CellularNetworkStatus,
        modem: ModemSnapshot,
        desiredMode: CellularNetworkMode = .preferred,
        isChangingNetwork: Bool,
        attemptedServiceID: String?
    ) -> Bool {
        guard let serviceID = network.serviceID else { return false }
        return desiredMode == .preferred &&
            network.isEnabled &&
            network.isHardwarePresent &&
            !network.isPrioritized &&
            modem.isConnected &&
            modem.usbNetMode == 1 &&
            !isChangingNetwork &&
            attemptedServiceID != serviceID
    }
}

enum CellularNetworkStartupPolicy {
    static func isApplied(
        _ mode: CellularNetworkMode,
        to network: CellularNetworkStatus
    ) -> Bool {
        switch mode {
        case .off:
            return !network.isEnabled
        case .standby:
            return network.isEnabled && network.isDemoted
        case .preferred:
            return network.isEnabled && network.isPrioritized
        }
    }

    static func shouldRestore(
        network: CellularNetworkStatus,
        modem: ModemSnapshot,
        isChangingNetwork: Bool,
        restorePending: Bool,
        restoreInFlight: Bool,
        desiredMode: CellularNetworkMode? = .preferred
    ) -> Bool {
        guard let desiredMode else { return false }
        let modeIsApplied = isApplied(desiredMode, to: network)
        return restorePending &&
            !restoreInFlight &&
            !isChangingNetwork &&
            !modeIsApplied &&
            network.isHardwarePresent &&
            modem.isConnected &&
            modem.usbNetMode == 1
    }
}

final class CellularNetworkingPreferenceStore {
    private let defaults: UserDefaults
    private let key: String
    private let legacyKey: String?

    init(
        defaults: UserDefaults = .standard,
        key: String = "CellularNetworkingModeByModule.v2",
        legacyKey: String? = "CellularNetworkingPreferencesByModule.v1"
    ) {
        self.defaults = defaults
        self.key = key
        self.legacyKey = legacyKey
    }

    func preferredMode(forModule identity: String) -> CellularNetworkMode? {
        if let rawValue = defaults.dictionary(forKey: key)?[identity] as? Int,
           let mode = CellularNetworkMode(rawValue: rawValue) {
            return mode
        }
        guard let legacyKey,
              let enabled = defaults.dictionary(forKey: legacyKey)?[identity] as? Bool else {
            return nil
        }
        // The v1 flag bundled two meanings that are now separate: "keep this
        // module connected" and "make it the default route". Only the first is
        // restored. Cellular priority is an exclusive, route-hijacking state, so
        // claiming it on the user's behalf during a migration would be a
        // surprise on a multi-module Mac; re-selecting it costs one click.
        return enabled ? .standby : .off
    }

    func setPreferredMode(_ mode: CellularNetworkMode, forModule identity: String) {
        var preferences = defaults.dictionary(forKey: key) ?? [:]
        preferences[identity] = mode.rawValue
        defaults.set(preferences, forKey: key)
    }
}

enum ModuleVoiceInitializationRetryPolicy {
    private static let delays: [TimeInterval] = [2, 5, 10, 30, 60]

    static func delay(forCompletedAttempts attempts: Int) -> TimeInterval? {
        guard delays.indices.contains(attempts) else { return nil }
        return delays[attempts]
    }
}

struct ConcatenationInfo: Hashable {
    let reference: Int
    let referenceBits: Int
    let total: Int
    let sequence: Int
}

struct DecodedPDU {
    let sender: String
    let body: String
    let timestamp: Date?
    let concatenation: ConcatenationInfo?
    let dataCodingScheme: UInt8
    let rawPDU: String
}

struct ModemStoredPDU {
    let index: Int
    let status: Int
    let declaredLength: Int?
    let rawPDU: String
    let storage: String?
}

struct ModemPDUReference: Codable, Hashable {
    let storage: String
    let index: Int
    let rawPDU: String

    init?(storedPDU: ModemStoredPDU) {
        guard let storage = storedPDU.storage?.uppercased(),
              ["SM", "ME", "MT"].contains(storage),
              storedPDU.index >= 0 else {
            return nil
        }
        self.storage = storage
        index = storedPDU.index
        rawPDU = storedPDU.rawPDU.uppercased()
    }
}

struct SMSStorageUsage: Equatable {
    let storage: String
    let used: Int
    let capacity: Int

    var isFull: Bool { capacity > 0 && used >= capacity }

    func subtracting(_ deletedSlots: Int) -> SMSStorageUsage {
        SMSStorageUsage(
            storage: storage,
            used: max(0, used - max(0, deletedSlots)),
            capacity: capacity
        )
    }
}

enum SMSDeletionPlanner {
    static func orderedTargets(from references: [ModemPDUReference]) -> [ModemPDUReference] {
        var seen: Set<ModemPDUReference> = []
        return references
            .filter { seen.insert($0).inserted }
            .sorted { lhs, rhs in
                if lhs.storage != rhs.storage { return lhs.storage < rhs.storage }
                if lhs.index != rhs.index { return lhs.index > rhs.index }
                return lhs.rawPDU < rhs.rawPDU
            }
    }

    static func isBareEmptyCMGR(_ lines: [String], index: Int) -> Bool {
        lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty && $0 != "AT+CMGR=\(index)" } == ["OK"]
    }
}

struct ModemMessageLocation: Hashable {
    let storage: String
    let index: Int
}

struct ModemURCBatch {
    var messageLocations: [ModemMessageLocation] = []
    var directPDUs: [String] = []
}

/// Frames modem URCs as a byte stream rather than assuming one USB read is one event.
/// A direct `+CMT` consists of a header line followed by one PDU line, so that header
/// must also survive across reads and across an intervening AT command response.
struct ModemURCStreamFramer {
    private var pendingLine = ""
    private var pendingDirectCMTHeader: String?
    private var pendingDirectCMTIgnoredLines = 0

    mutating func consume(_ text: String) -> ModemURCBatch {
        guard !text.isEmpty else { return ModemURCBatch() }

        pendingLine += text
        let normalized = pendingLine
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let endedAtLineBoundary = pendingLine.last == "\r" || pendingLine.last == "\n"
        var lines = normalized.components(separatedBy: "\n")
        if endedAtLineBoundary {
            pendingLine = ""
        } else {
            pendingLine = lines.popLast() ?? ""
            if pendingLine.utf8.count > 16 * 1_024 {
                pendingLine = String(pendingLine.suffix(4 * 1_024))
            }
        }

        var batch = ModemURCBatch()
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if let header = pendingDirectCMTHeader {
                if line.hasPrefix("+CMT:") {
                    // A new direct-message header supersedes an older malformed
                    // or incomplete one.
                    pendingDirectCMTHeader = line
                    pendingDirectCMTIgnoredLines = 0
                    continue
                }
                if let pdu = ATResponseParser.parseDirectCMT(
                    "\(header)\r\n\(line)\r\n"
                ).first,
                   (try? SMSPDUDecoder.decode(pdu)) != nil {
                    batch.directPDUs.append(pdu)
                    pendingDirectCMTHeader = nil
                    pendingDirectCMTIgnoredLines = 0
                    continue
                }
                // Command responses and other URCs can be interleaved between the
                // header and PDU. Keep the header for a bounded number of complete
                // lines, and only accept a PDU that fully decodes as SMS-DELIVER.
                pendingDirectCMTIgnoredLines += 1
                if pendingDirectCMTIgnoredLines >= 32 {
                    pendingDirectCMTHeader = nil
                    pendingDirectCMTIgnoredLines = 0
                }
            }

            if line.hasPrefix("+CMTI:") {
                batch.messageLocations += ATResponseParser.parseCMTI(line).map {
                    ModemMessageLocation(storage: $0.storage, index: $0.index)
                }
            } else if line.hasPrefix("+CMT:") {
                pendingDirectCMTHeader = line
                pendingDirectCMTIgnoredLines = 0
            }
        }
        return batch
    }

    mutating func reset() {
        pendingLine = ""
        pendingDirectCMTHeader = nil
        pendingDirectCMTIgnoredLines = 0
    }
}

struct MessageStorageSyncTracker {
    private var synchronizedStorages: Set<String> = []

    mutating func markSuccessfulPoll(of storage: String) -> Bool {
        synchronizedStorages.insert(storage.uppercased()).inserted
    }

    mutating func reset() {
        synchronizedStorages.removeAll()
    }
}

/// Keeps concatenated SMS parts that arrive in separate `+CMT`/`+CMTI` events.
/// Complete CMGL snapshots can use the same path; exact duplicate parts replace their
/// stored modem reference without creating duplicate messages.
struct BufferedSMSAssembler {
    private struct GroupKey: Hashable {
        let sender: String
        let reference: Int
        let referenceBits: Int
        let total: Int
        let dataCodingScheme: UInt8
    }

    private struct Fragment {
        var storedPDUs: [ModemStoredPDU]
        let decoded: DecodedPDU
        let receivedAt: Date

        mutating func addReference(_ stored: ModemStoredPDU) {
            guard !storedPDUs.contains(where: {
                $0.storage == stored.storage &&
                    $0.index == stored.index &&
                    $0.rawPDU.caseInsensitiveCompare(stored.rawPDU) == .orderedSame
            }) else {
                return
            }
            storedPDUs.append(stored)
        }
    }

    private struct FragmentIdentity: Hashable {
        let storage: String?
        let index: Int
        let rawPDU: String
    }

    private struct Cluster {
        var fragmentsBySequence: [Int: Fragment] = [:]

        var mostRecentReceipt: Date {
            fragmentsBySequence.values.map(\.receivedAt).max() ?? .distantPast
        }

        var mostRecentMessageDate: Date? {
            fragmentsBySequence.values.compactMap { $0.decoded.timestamp }.max()
        }
    }

    private var groups: [GroupKey: [Cluster]] = [:]
    private var firstSeenByFragment: [FragmentIdentity: Date] = [:]
    private let retentionInterval: TimeInterval = 24 * 60 * 60
    private let groupingWindow: TimeInterval = 12 * 60 * 60

    mutating func ingest(_ storedPDUs: [ModemStoredPDU], now: Date = Date()) -> [SMSMessage] {
        removeExpiredFragments(now: now)
        var singlePDUs: [ModemStoredPDU] = []
        var completedMessages: [SMSMessage] = []

        for stored in storedPDUs {
            guard let decoded = try? SMSPDUDecoder.decode(stored.rawPDU) else { continue }
            guard let concatenation = decoded.concatenation else {
                singlePDUs.append(stored)
                continue
            }

            let key = GroupKey(
                sender: decoded.sender,
                reference: concatenation.reference,
                referenceBits: concatenation.referenceBits,
                total: concatenation.total,
                dataCodingScheme: decoded.dataCodingScheme
            )
            var clusters = groups[key] ?? []
            let identity = FragmentIdentity(
                storage: stored.storage?.uppercased(),
                index: stored.index,
                rawPDU: decoded.rawPDU
            )
            if firstSeenByFragment[identity] == nil,
               firstSeenByFragment.count >= 4096,
               let oldest = firstSeenByFragment.min(by: { $0.value < $1.value })?.key {
                firstSeenByFragment.removeValue(forKey: oldest)
            }
            let firstSeen = firstSeenByFragment[identity] ?? now
            firstSeenByFragment[identity] = firstSeen
            guard now.timeIntervalSince(firstSeen) <= retentionInterval else {
                continue
            }
            let fragment = Fragment(storedPDUs: [stored], decoded: decoded, receivedAt: firstSeen)

            if let duplicateCluster = clusters.firstIndex(where: { cluster in
                cluster.fragmentsBySequence.values.contains {
                    $0.decoded.rawPDU.caseInsensitiveCompare(decoded.rawPDU) == .orderedSame
                }
            }) {
                clusters[duplicateCluster].fragmentsBySequence[concatenation.sequence]?
                    .addReference(stored)
            } else {
                let messageDate = decoded.timestamp ?? now
                let candidates = clusters.indices.filter { index in
                    let cluster = clusters[index]
                    guard cluster.fragmentsBySequence[concatenation.sequence] == nil else {
                        return false
                    }
                    let clusterDate = cluster.mostRecentMessageDate ?? cluster.mostRecentReceipt
                    return abs(messageDate.timeIntervalSince(clusterDate)) <= groupingWindow
                }
                if let best = candidates.min(by: { lhs, rhs in
                    let leftDate = clusters[lhs].mostRecentMessageDate ?? clusters[lhs].mostRecentReceipt
                    let rightDate = clusters[rhs].mostRecentMessageDate ?? clusters[rhs].mostRecentReceipt
                    return abs(messageDate.timeIntervalSince(leftDate)) <
                        abs(messageDate.timeIntervalSince(rightDate))
                }) {
                    clusters[best].fragmentsBySequence[concatenation.sequence] = fragment
                } else {
                    var cluster = Cluster()
                    cluster.fragmentsBySequence[concatenation.sequence] = fragment
                    clusters.append(cluster)
                }
            }

            var retainedClusters: [Cluster] = []
            for cluster in clusters {
                let requiredSequences = Set(1 ... concatenation.total)
                guard Set(cluster.fragmentsBySequence.keys) == requiredSequences else {
                    retainedClusters.append(cluster)
                    continue
                }
                let ordered = (1 ... concatenation.total).compactMap {
                    cluster.fragmentsBySequence[$0]?.storedPDUs.first
                }
                var assembled = SMSPDUDecoder.assemble(ordered, now: now)
                if assembled.isEmpty {
                    retainedClusters.append(cluster)
                } else {
                    let completedStoredPDUs = (1 ... concatenation.total)
                        .compactMap { cluster.fragmentsBySequence[$0] }
                        .flatMap(\.storedPDUs)
                    let references = completedStoredPDUs
                        .compactMap(ModemPDUReference.init(storedPDU:))
                    for index in assembled.indices {
                        assembled[index].replaceModemReferences(with: references)
                    }
                    for completed in completedStoredPDUs {
                        firstSeenByFragment.removeValue(forKey: FragmentIdentity(
                            storage: completed.storage?.uppercased(),
                            index: completed.index,
                            rawPDU: completed.rawPDU.uppercased()
                        ))
                    }
                    completedMessages += assembled
                }
            }
            if retainedClusters.isEmpty {
                groups.removeValue(forKey: key)
            } else {
                groups[key] = retainedClusters
            }
        }

        let singles = SMSPDUDecoder.assemble(singlePDUs, now: now)
        return (singles + completedMessages).sorted { $0.timestamp > $1.timestamp }
    }

    mutating func reset() {
        groups.removeAll()
        firstSeenByFragment.removeAll()
    }

    private mutating func removeExpiredFragments(now: Date) {
        for key in Array(groups.keys) {
            let retained = (groups[key] ?? []).compactMap { cluster -> Cluster? in
                var cluster = cluster
                cluster.fragmentsBySequence = cluster.fragmentsBySequence.filter {
                    now.timeIntervalSince($0.value.receivedAt) <= retentionInterval
                }
                return cluster.fragmentsBySequence.isEmpty ? nil : cluster
            }
            if retained.isEmpty {
                groups.removeValue(forKey: key)
            } else {
                groups[key] = retained
            }
        }
    }
}

enum SMSDirection: String, Codable, Equatable {
    case incoming
    case outgoing
}

enum SMSDeliveryState: String, Codable, Equatable {
    case sending
    case sent
    case failed
    case uncertain
}

struct SMSMessage: Identifiable, Codable, Equatable {
    static let interruptedDeliveryDetailCode = "CellDock.SMSDelivery.Interrupted"

    var id: String
    var moduleID: CellularModuleID? = nil
    var modemIndices: [Int]
    var modemStorage: String? = nil
    var modemReferences: [ModemPDUReference]? = nil
    let sender: String
    let body: String
    var timestamp: Date
    let rawPDUs: [String]
    var isRead: Bool
    var readAt: Date? = nil
    var firstSeenAt: Date
    var direction: SMSDirection? = nil
    var deliveryState: SMSDeliveryState? = nil
    var deliveryDetail: String? = nil

    var isOutgoing: Bool {
        direction == .outgoing
    }

    mutating func assignModule(_ moduleID: CellularModuleID) {
        guard self.moduleID != moduleID else { return }
        self.moduleID = moduleID
        let prefix = "\(moduleID.rawValue)|"
        if !id.hasPrefix(prefix) {
            id = prefix + id
        }
    }

    var peerAddress: String {
        sender
    }

    var preview: String {
        let collapsed = body
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? L10n.tr("（空短信）") : collapsed
    }

    var verificationCode: String? {
        SMSVerificationCodeExtractor.extract(from: body)
    }

    var localizedDeliveryDetail: String? {
        guard let deliveryDetail else { return nil }
        if deliveryDetail == Self.interruptedDeliveryDetailCode ||
            deliveryDetail == "App 上次退出前未能确认发送结果，请先核对后再决定是否重发。" {
            return L10n.tr("App 上次退出前未能确认发送结果，请先核对后再决定是否重发。")
        }
        return deliveryDetail
    }

    var effectiveModemReferences: [ModemPDUReference] {
        if let modemReferences {
            return modemReferences
        }
        guard let storage = modemStorage?.uppercased(),
              modemIndices.count == rawPDUs.count else {
            return []
        }
        return zip(modemIndices, rawPDUs).compactMap { index, rawPDU in
            ModemPDUReference(
                storedPDU: ModemStoredPDU(
                    index: index,
                    status: 0,
                    declaredLength: nil,
                    rawPDU: rawPDU,
                    storage: storage
                )
            )
        }
    }

    mutating func replaceModemReferences(with references: [ModemPDUReference]) {
        var seen: Set<ModemPDUReference> = []
        let unique = references.filter { seen.insert($0).inserted }
        modemReferences = unique
        modemIndices = unique.map(\.index)
        let storages = Set(unique.map(\.storage))
        modemStorage = storages.count == 1 ? storages.first : nil
    }

    mutating func clearModemReferences() {
        modemReferences = []
        modemIndices = []
        modemStorage = nil
    }
}

struct SMSDeletionConfirmationState {
    private(set) var pendingMessageID: SMSMessage.ID?

    var isPresented: Bool { pendingMessageID != nil }

    mutating func request(_ message: SMSMessage) {
        pendingMessageID = message.id
    }

    mutating func cancel() {
        pendingMessageID = nil
    }

    func resolve(in messages: [SMSMessage]) -> SMSMessage? {
        guard let pendingMessageID else { return nil }
        return messages.first { $0.id == pendingMessageID }
    }

    mutating func reconcile(with messages: [SMSMessage]) {
        guard pendingMessageID != nil, resolve(in: messages) == nil else { return }
        pendingMessageID = nil
    }

    mutating func takeConfirmedMessageID(id: SMSMessage.ID) -> SMSMessage.ID? {
        guard pendingMessageID == id else { return nil }
        pendingMessageID = nil
        return id
    }
}

struct SMSMessageMergeResult {
    let messages: [SMSMessage]
    let newlyDiscovered: [SMSMessage]
}

enum SMSMessageMerger {
    static func merge(
        existing: [SMSMessage],
        incoming: [SMSMessage],
        limit: Int = 500
    ) -> SMSMessageMergeResult {
        var byID: [SMSMessage.ID: SMSMessage] = [:]
        for message in existing where byID[message.id] == nil {
            byID[message.id] = message
        }
        var newlyDiscovered: [SMSMessage] = []

        for var candidate in incoming {
            if let previous = byID[candidate.id] {
                candidate.isRead = previous.isRead
                candidate.readAt = previous.readAt
                candidate.timestamp = previous.timestamp
                candidate.firstSeenAt = previous.firstSeenAt
                candidate.replaceModemReferences(
                    with: previous.effectiveModemReferences + candidate.effectiveModemReferences
                )
                byID[candidate.id] = candidate
            } else {
                byID[candidate.id] = candidate
                newlyDiscovered.append(candidate)
            }
        }

        let merged = byID.values
            .sorted { lhs, rhs in
                if lhs.timestamp == rhs.timestamp { return lhs.firstSeenAt > rhs.firstSeenAt }
                return lhs.timestamp > rhs.timestamp
            }
            .prefix(max(0, limit))
            .map { $0 }
        let retainedIDs = Set(merged.map(\.id))
        return SMSMessageMergeResult(
            messages: merged,
            newlyDiscovered: newlyDiscovered
                .filter { retainedIDs.contains($0.id) }
                .sorted { $0.timestamp < $1.timestamp }
        )
    }
}

enum ModemMessageStorageCapabilities {
    static func readableStorages(from response: String) -> [String] {
        guard let line = ATResponseParser.normalizedLines(response)
            .first(where: { $0.hasPrefix("+CPMS:") }),
              let opening = line.firstIndex(of: "("),
              let closing = line[opening...].firstIndex(of: ")") else {
            return []
        }

        let firstGroup = line[line.index(after: opening) ..< closing]
        var result: [String] = []
        var token = ""
        var insideQuotes = false
        for character in firstGroup {
            if character == "\"" {
                if insideQuotes {
                    let storage = token.uppercased()
                    if ["SM", "ME", "MT"].contains(storage), !result.contains(storage) {
                        result.append(storage)
                    }
                    token = ""
                }
                insideQuotes.toggle()
            } else if insideQuotes {
                token.append(character)
            }
        }
        return result
    }
}

enum ModemActionResult: Equatable {
    case success(String? = nil)
    case failure(String)
}

enum CellularNetworkFailureReason: Equatable {
    case linkInactive
    case dhcpTimeout
    case other

    /// The helper only reports these two reasons from the DHCP stage, which runs
    /// after the service order and enabled states have already been committed.
    /// The app must therefore persist the requested modes even though the link
    /// is not up yet; otherwise the UI keeps showing the previous modes and the
    /// committed configuration is silently lost on the next launch.
    var configurationWasApplied: Bool {
        switch self {
        case .linkInactive, .dhcpTimeout:
            return true
        case .other:
            return false
        }
    }
}

enum CellularNetworkActionResult: Equatable {
    case success(String? = nil)
    case failure(String, reason: CellularNetworkFailureReason)

    var displayResult: ModemActionResult {
        switch self {
        case let .success(message):
            return .success(message)
        case let .failure(message, _):
            return .failure(message)
        }
    }

    var failureReason: CellularNetworkFailureReason? {
        guard case let .failure(_, reason) = self else { return nil }
        return reason
    }
}
