import Foundation

public enum VideoMotionClockSource: Codable, Equatable, Sendable {
    case coreMediaHost
    case machAbsolute(ticks: UInt64, numerator: UInt32, denominator: UInt32)
}

/// One observed source/runtime offset interval. Native adapters supply actual brackets and retain
/// the documented source-clock contract; this value does not prove a hardware clock or zero drift.
public struct VideoMotionClockBridge: Codable, Equatable, Sendable {
    public let id: UUID
    public let device: VideoMotionDevice
    public let sourceClockDomainID: UUID
    public let runtimeEpoch: UUID
    public let source: VideoMotionClockSource
    public let sourceBeforeSeconds: Double
    public let sourceAfterSeconds: Double
    public let runtimeBeforeSeconds: Double
    public let runtimeAfterSeconds: Double
    public let roundingUncertaintySeconds: Double

    public init(id: UUID = UUID(), device: VideoMotionDevice, sourceClockDomainID: UUID, runtimeEpoch: UUID,
                source: VideoMotionClockSource, sourceBeforeSeconds: Double, sourceAfterSeconds: Double,
                runtimeBeforeSeconds: Double, runtimeAfterSeconds: Double, roundingUncertaintySeconds: Double) throws {
        self.id = id; self.device = device; self.sourceClockDomainID = sourceClockDomainID; self.runtimeEpoch = runtimeEpoch
        self.source = source; self.sourceBeforeSeconds = sourceBeforeSeconds; self.sourceAfterSeconds = sourceAfterSeconds
        self.runtimeBeforeSeconds = runtimeBeforeSeconds; self.runtimeAfterSeconds = runtimeAfterSeconds
        self.roundingUncertaintySeconds = roundingUncertaintySeconds; try validate()
    }
    public var offsetRange: ClosedRange<Double> {
        // Round each operation outward before any later intersection. Adding the reported
        // uncertainty alone can disappear when large source times cancel small runtime times.
        let lower = ((runtimeBeforeSeconds - sourceAfterSeconds).nextDown - roundingUncertaintySeconds).nextDown
        let upper = ((runtimeAfterSeconds - sourceBeforeSeconds).nextUp + roundingUncertaintySeconds).nextUp
        return lower...upper
    }
    func validate() throws {
        guard [sourceBeforeSeconds, sourceAfterSeconds, runtimeBeforeSeconds, runtimeAfterSeconds].allSatisfy(VideoMotionTime.valid),
              sourceBeforeSeconds <= sourceAfterSeconds, runtimeBeforeSeconds <= runtimeAfterSeconds,
              roundingUncertaintySeconds.isFinite, roundingUncertaintySeconds > 0, roundingUncertaintySeconds <= 1 else {
            throw VideoMotionError.invalid("source clock bracket")
        }
        switch source {
        case .coreMediaHost:
            guard device == .phone else { throw VideoMotionError.invalid("source clock device") }
        case let .machAbsolute(ticks, numerator, denominator):
            guard device == .watch, numerator > 0, denominator > 0 else { throw VideoMotionError.invalid("Mach timebase") }
            let seconds = Double(ticks) * Double(numerator) / Double(denominator) / 1_000_000_000
            guard VideoMotionTime.valid(seconds), seconds >= sourceBeforeSeconds - roundingUncertaintySeconds,
                  seconds <= sourceAfterSeconds + roundingUncertaintySeconds,
                  roundingUncertaintySeconds >= seconds.ulp else { throw VideoMotionError.invalid("Mach conversion bracket") }
        }
    }
}

public enum VideoMotionTransitionKind: String, Codable, Sendable { case phase, countdown, go, stop, finalized }
public struct VideoMotionLocalTransition: Codable, Equatable, Sendable {
    public let id: UUID
    public let device: VideoMotionDevice
    public let phase: VideoMotionPhase
    public let kind: VideoMotionTransitionKind
    public let timestamp: Double
    public let reason: String?
    public init(id: UUID = UUID(), device: VideoMotionDevice, phase: VideoMotionPhase,
                kind: VideoMotionTransitionKind, timestamp: Double, reason: String? = nil) throws {
        self.id = id; self.device = device; self.phase = phase; self.kind = kind; self.timestamp = timestamp; self.reason = reason
        try validate()
    }
    func validate() throws {
        guard VideoMotionTime.valid(timestamp), reason.map({ VideoMotionValidation.text($0, maximum: 512) }) ?? true else {
            throw VideoMotionError.invalid("local transition")
        }
        switch kind {
        case .countdown, .go:
            guard phase == .capturing else { throw VideoMotionError.invalid("Go phase") }
        case .stop:
            guard phase == .stopping || phase == .terminal else { throw VideoMotionError.invalid("stop phase") }
        case .finalized:
            guard phase == .terminal else { throw VideoMotionError.invalid("final phase") }
        case .phase: break
        }
    }
}

public enum VideoMotionEvidenceFact: Codable, Equatable, Sendable {
    /// Observer identifies the device whose reducer produced this receipt, including local commands.
    case control(VideoMotionControlEnvelope, VideoMotionControlReceipt, observer: VideoMotionDevice)
    case clockExchange(VideoMotionClockExchange)
    case clockMapping(VideoMotionClockMapping)
    case clockBridge(VideoMotionClockBridge)
    case transition(VideoMotionLocalTransition)

    fileprivate var key: String {
        switch self {
        case let .control(value, _, observer): "control-\(observer.rawValue)-\(value.operationID)"
        case .clockExchange(let value): "exchange-\(value.id)"
        case .clockMapping(let value): "mapping-\(value.id)"
        case .clockBridge(let value): "bridge-\(value.id)"
        case .transition(let value): "transition-\(value.id)"
        }
    }
}

/// A bounded append-only account of one arm. Native acquisition, current owner permission and
/// playable media still require their independent production checks. Facts never grant Start.
public struct VideoMotionEvidence: Codable, Equatable, Sendable {
    public static let maximumFacts = 256
    public static let maximumBytes = 262_144
    private let schemaVersion: Int
    public let scope: VideoMotionTransportScope
    public let facts: [VideoMotionEvidenceFact]

    public init(scope: VideoMotionTransportScope) throws {
        schemaVersion = 1; self.scope = scope; facts = []; try validate()
    }
    private init(scope: VideoMotionTransportScope, facts: [VideoMotionEvidenceFact]) throws {
        schemaVersion = facts.contains(where: { if case .clockMapping = $0 { true } else { false } }) ? 2 : 1
        self.scope = scope; self.facts = facts; try validate()
    }

    // Local evidence only. The Watch retains the accepted mapping and its
    // original control/receipt. Both can refer to the same observations.
    // Session readers still see complete immutable facts in original order.
    private enum CodingKeys: String, CodingKey { case schemaVersion, scope, facts }
    private enum StoredFact: Codable {
        case original(VideoMotionEvidenceFact)
        case mapping(id: UUID, count: Int)
        case mappedControl(id: UUID, count: Int, operationID: UUID, sequence: Int,
                           receipt: VideoMotionControlReceipt, observer: VideoMotionDevice)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(scope, forKey: .scope)
        guard schemaVersion == 2 else {
            // Historical bytes also form the predecessor hash of later sessions.
            try container.encode(facts, forKey: .facts)
            return
        }
        var items = container.nestedUnkeyedContainer(forKey: .facts)
        var exchanges: [VideoMotionClockExchange] = []
        for fact in facts {
            let stored: StoredFact
            switch fact {
            case .clockExchange(let exchange):
                exchanges.append(exchange)
                stored = .original(fact)
            case .clockMapping(let mapping) where exchanges.starts(with: mapping.exchanges):
                stored = .mapping(id: mapping.id, count: mapping.exchanges.count)
            case let .control(control, receipt, observer):
                if case .clockMapping(let mapping) = control.message, exchanges.starts(with: mapping.exchanges) {
                    // validate() checks sender, scope, receipt ID and the exact
                    // original envelope digest before this compact encoding.
                    stored = .mappedControl(id: mapping.id, count: mapping.exchanges.count,
                        operationID: control.operationID, sequence: control.sequence, receipt: receipt, observer: observer)
                } else { stored = .original(fact) }
            default: stored = .original(fact)
            }
            try items.encode(stored)
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        scope = try container.decode(VideoMotionTransportScope.self, forKey: .scope)
        guard schemaVersion == 1 || schemaVersion == 2 else { throw VideoMotionError.integrity }
        var items = try container.nestedUnkeyedContainer(forKey: .facts)
        var expanded: [VideoMotionEvidenceFact] = [], exchanges: [VideoMotionClockExchange] = []
        func mapping(_ id: UUID, _ count: Int) throws -> VideoMotionClockMapping {
            guard count > 0, count <= VideoMotionClockMapping.maximumExchanges, count <= exchanges.count else {
                throw VideoMotionError.integrity
            }
            return try VideoMotionClockMapping(id: id, exchanges: Array(exchanges.prefix(count)))
        }
        while !items.isAtEnd {
            guard expanded.count < Self.maximumFacts else { throw VideoMotionError.capacity }
            if schemaVersion == 1 {
                expanded.append(try items.decode(VideoMotionEvidenceFact.self))
                continue
            }
            switch try items.decode(StoredFact.self) {
            case .original(let fact):
                if case .clockExchange(let exchange) = fact {
                    guard exchanges.count < VideoMotionClockMapping.maximumExchanges else { throw VideoMotionError.capacity }
                    exchanges.append(exchange)
                }
                expanded.append(fact)
            case .mapping(let id, let count):
                expanded.append(.clockMapping(try mapping(id, count)))
            case let .mappedControl(id, count, operationID, sequence, receipt, observer):
                let control = try VideoMotionControlEnvelope(operationID: operationID, binding: scope.binding,
                    armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                    sender: .phone, sequence: sequence, message: .clockMapping(mapping(id, count)))
                expanded.append(.control(control, receipt, observer: observer))
            }
        }
        facts = expanded
        // Revalidate reconstructed control digests, receipt identity, scope,
        // observations, phase transitions and ordering before exposing facts.
        try validate()
    }
    public func appending(_ fact: VideoMotionEvidenceFact) throws -> Self {
        try validate()
        if let previous = facts.first(where: { $0.key == fact.key }) {
            guard previous == fact else { throw VideoMotionError.conflict }
            return self
        }
        let value = try Self(scope: scope, facts: facts + [fact])
        _ = try value.encoded(); return value
    }
    public func phase(for device: VideoMotionDevice) -> VideoMotionPhase {
        for fact in facts.reversed() {
            switch fact {
            case let .control(_, receipt, observer) where observer == device: return receipt.phase
            case let .transition(value) where value.device == device: return value.phase
            default: continue
            }
        }
        return .armed
    }
    func requireSuccessor(of previous: Self) throws {
        try validate(); try previous.validate()
        guard scope == previous.scope, facts.starts(with: previous.facts) else { throw VideoMotionError.conflict }
    }
    func validate() throws {
        try scope.validate()
        guard schemaVersion == 1 || schemaVersion == 2, facts.count <= Self.maximumFacts else { throw VideoMotionError.capacity }
        if schemaVersion == 2 {
            guard facts.contains(where: { if case .clockMapping = $0 { true } else { false } }) else {
                throw VideoMotionError.integrity
            }
        }
        var keys = Set<String>(), phases: [VideoMotionDevice: VideoMotionPhase] = [:]
        var times: [VideoMotionDevice: Double] = [:], sequences: [String: Int] = [:]
        var exchanges: [VideoMotionClockExchange] = [], mapping: VideoMotionClockMapping?
        var mappingsByID: [UUID: VideoMotionClockMapping] = [:]
        func checkMappingIdentity(_ value: VideoMotionClockMapping) throws {
            // V2 independently reconstructs mapping and control references.
            // A valid but shorter prefix must not change the meaning of an
            // already observed ID, regardless of which reference came first.
            guard schemaVersion == 2 else { return }
            if let original = mappingsByID[value.id], original != value { throw VideoMotionError.integrity }
            mappingsByID[value.id] = value
        }
        var bridges: [VideoMotionClockBridge] = []
        var phoneStart: VideoMotionPhoneStart?, motionReady: VideoMotionMotionReady?
        var countdown = Set<VideoMotionDevice>(), went = Set<VideoMotionDevice>(), finalized = Set<VideoMotionDevice>()
        for (index, fact) in facts.enumerated() {
            guard keys.insert(fact.key).inserted else { throw VideoMotionError.conflict }
            switch fact {
            case let .control(control, receipt, observer):
                try control.validate()
                guard try VideoMotionTransportScope(control) == scope, receipt.operationID == control.operationID,
                      receipt.messageDigest == RecordingChunkCodec.digest(try control.encoded()),
                      VideoMotionTime.valid(receipt.acceptedAt) else { throw VideoMotionError.integrity }
                if case .start = control.message, phases[observer] == .terminal { throw VideoMotionError.retired }
                let sequenceKey = observer.rawValue + ":" + control.sender.rawValue
                guard control.sequence > (sequences[sequenceKey] ?? 0) else { throw VideoMotionError.conflict }
                let motionAfterLostStart = observer == .phone && receipt.phase == .capturing &&
                    (phases[.phone] ?? .armed) == .armed && phases[.watch] == .capturing &&
                    Self.matchesWatchCapture(control, receipt: receipt, phoneStart: phoneStart, earlier: facts[..<index])
                try Self.advance(observer, phase: receipt.phase, at: receipt.acceptedAt, phases: &phases,
                                 times: &times, motionAfterLostStart: motionAfterLostStart)
                sequences[sequenceKey] = control.sequence
                switch control.message {
                case .phoneStarted(let value):
                    guard phoneStart == nil || phoneStart == value else { throw VideoMotionError.conflict }; phoneStart = value
                    if let bridge = value.clockBridge { try retainBridge(bridge, in: &bridges) }
                case .motionReady(let value):
                    guard motionReady == nil || motionReady == value else { throw VideoMotionError.conflict }; motionReady = value
                    if let bridge = value.clockBridge { try retainBridge(bridge, in: &bridges) }
                case .clockMapping(let value): try checkMappingIdentity(value)
                case .finalized: finalized.insert(control.sender)
                default: break
                }
            case .clockExchange(let value):
                try value.validate()
                guard value.phoneEpoch == scope.phoneEpoch, value.watchEpoch == scope.watchEpoch,
                      exchanges.count < VideoMotionClockMapping.maximumExchanges else { throw VideoMotionError.integrity }
                if let previous = exchanges.last {
                    guard value.phoneSent > previous.phoneReceived, value.watchReceived > previous.watchSent else {
                        throw VideoMotionError.invalid("reordered clock evidence")
                    }
                }
                exchanges.append(value)
            case .clockMapping(let value):
                try value.validate()
                try checkMappingIdentity(value)
                guard value.phoneEpoch == scope.phoneEpoch, value.watchEpoch == scope.watchEpoch,
                      value.exchanges.allSatisfy({ exchanges.contains($0) }),
                      mapping.map({ value.exchanges.starts(with: $0.exchanges) }) ?? true else { throw VideoMotionError.integrity }
                mapping = value
            case .clockBridge(let value):
                try retainBridge(value, in: &bridges)
            case .transition(let value):
                try value.validate()
                if value.kind == .countdown || value.kind == .go {
                    guard phases[value.device] == .capturing, let phoneStart, let motionReady, let mapping,
                          mapping.driftPPMRange != nil,
                          Self.supports(phoneStart: phoneStart, motionReady: motionReady,
                                        mapping: mapping, bridges: bridges) else {
                        throw VideoMotionError.invalid("unsubstantiated Go evidence")
                    }
                    if value.kind == .countdown {
                        guard countdown.insert(value.device).inserted else { throw VideoMotionError.conflict }
                    } else {
                        guard countdown.contains(value.device), went.insert(value.device).inserted else { throw VideoMotionError.conflict }
                    }
                }
                if value.kind == .finalized, !finalized.contains(value.device) { throw VideoMotionError.invalid("missing finalization fact") }
                try Self.advance(value.device, phase: value.phase, at: value.timestamp, phases: &phases, times: &times)
            }
        }
    }
    private func retainBridge(_ value: VideoMotionClockBridge, in bridges: inout [VideoMotionClockBridge]) throws {
        try value.validate()
        guard value.runtimeEpoch == (value.device == .phone ? scope.phoneEpoch : scope.watchEpoch) else {
            throw VideoMotionError.integrity
        }
        if let previous = bridges.first(where: { $0.id == value.id }) {
            guard previous == value else { throw VideoMotionError.conflict }
            return
        }
        for previous in bridges where previous.device == value.device {
            guard previous.sourceClockDomainID == value.sourceClockDomainID,
                  previous.offsetRange.overlaps(value.offsetRange) else { throw VideoMotionError.invalid("discontinuous clock bridge") }
            if case let .machAbsolute(_, oldNumerator, oldDenominator) = previous.source,
               case let .machAbsolute(_, numerator, denominator) = value.source {
                guard oldNumerator == numerator, oldDenominator == denominator else { throw VideoMotionError.integrity }
            }
        }
        bridges.append(value)
    }
    /// Coverage must include every endpoint of the measured source/runtime offset interval.
    /// Neither source times nor interval midpoints can stand in for runtime observations.
    static func supports(phoneStart: VideoMotionPhoneStart, motionReady: VideoMotionMotionReady,
                         mapping: VideoMotionClockMapping, bridges: [VideoMotionClockBridge]) -> Bool {
        guard let phone = runtimeRange(atSource: phoneStart.firstHostTime, device: .phone,
                                       domain: phoneStart.clockDomainID, bridges: bridges),
              let firstMotion = runtimeRange(atSource: motionReady.firstTimestamp, device: .watch,
                                             domain: motionReady.clockDomainID, bridges: bridges),
              let lastMotion = runtimeRange(atSource: motionReady.lastTimestamp, device: .watch,
                                            domain: motionReady.clockDomainID, bridges: bridges) else { return false }
        return [phone.lowerBound, phone.upperBound].allSatisfy { (try? mapping.estimateWatch(atPhone: $0)) != nil }
            && [firstMotion.lowerBound, firstMotion.upperBound, lastMotion.lowerBound, lastMotion.upperBound]
                .allSatisfy { (try? mapping.estimatePhone(atWatch: $0)) != nil }
    }
    private static func runtimeRange(atSource timestamp: Double, device: VideoMotionDevice, domain: UUID,
                                     bridges: [VideoMotionClockBridge]) -> ClosedRange<Double>? {
        let matching = bridges.filter { $0.device == device && $0.sourceClockDomainID == domain }
        guard let first = matching.first else { return nil }
        // Repeated, same-run observations constrain the same offset; disjoint bridges are rejected
        // during validation. Outward rounding also covers the final floating-point addition.
        let offsetLower = matching.reduce(first.offsetRange.lowerBound) { max($0, $1.offsetRange.lowerBound) }
        let offsetUpper = matching.reduce(first.offsetRange.upperBound) { min($0, $1.offsetRange.upperBound) }
        let lower = (timestamp + offsetLower).nextDown, upper = (timestamp + offsetUpper).nextUp
        guard offsetLower <= offsetUpper, VideoMotionTime.valid(lower), VideoMotionTime.valid(upper) else { return nil }
        return lower...upper
    }
    // The phone may have received Start even if its reply never reached the Watch.
    // Check only the already-validated prefix. A later receipt can attest to its
    // own command, never to a missing receipt or to countdown eligibility.
    private static func matchesWatchCapture(_ control: VideoMotionControlEnvelope, receipt: VideoMotionControlReceipt,
                                            phoneStart: VideoMotionPhoneStart?, earlier: ArraySlice<VideoMotionEvidenceFact>) -> Bool {
        guard control.sender == .watch, case .motionReady(let ready) = control.message,
              ready.clockBridge != nil, let phoneStart, phoneStart.clockBridge != nil else { return false }
        var started = false, confirmed = false, matched = false
        for case let .control(command, accepted, observer) in earlier {
            switch command.message {
            case .start:
                guard !started, observer == .watch, accepted.phase == .starting else { return false }
                started = true
            case .phoneStarted(let proof):
                guard started, !confirmed, observer == .watch, accepted.phase == .starting,
                      proof == phoneStart else { return false }
                confirmed = true
            case .motionReady:
                guard confirmed, !matched, observer == .watch, accepted.phase == .capturing,
                      command == control, accepted.messageDigest == receipt.messageDigest else { return false }
                matched = true
            case .cancel, .stop, .finalized: return false
            case .heartbeat, .clockMapping: break
            }
        }
        return matched
    }
    private static func advance(_ device: VideoMotionDevice, phase: VideoMotionPhase, at time: Double,
                                phases: inout [VideoMotionDevice: VideoMotionPhase], times: inout [VideoMotionDevice: Double],
                                motionAfterLostStart: Bool = false) throws {
        guard time >= (times[device] ?? 0) else { throw VideoMotionError.invalid("reordered device observations") }
        let old = phases[device] ?? .armed
        let allowed: Bool
        switch old {
        case .armed:
            allowed = phase == .armed || phase == .starting || phase == .stopping || phase == .terminal ||
                (device == .phone && phase == .capturing && motionAfterLostStart)
        case .starting: allowed = phase != .armed
        case .capturing: allowed = phase == .capturing || phase == .stopping || phase == .terminal
        case .stopping: allowed = phase == .stopping || phase == .terminal
        case .terminal: allowed = phase == .terminal
        }
        guard allowed else { throw VideoMotionError.retired }
        phases[device] = phase; times[device] = time
    }
    public func encoded() throws -> Data {
        try validate()
        return try OwnerCanonical.encode(self, domain: "PSLVideoMotionEvidence1", limit: Self.maximumBytes)
    }
    public static func decode(_ bytes: Data) throws -> Self {
        let value: Self = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionEvidence1", limit: maximumBytes)
        try value.validate(); return value
    }
}
