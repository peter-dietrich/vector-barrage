import AppKit
import SwiftUI
import AVFoundation
import Security
import CoreText
import UniformTypeIdentifiers

@main
struct VectorBarrageApp: App {
    @NSApplicationDelegateAdaptor(ArcadeIconAppDelegate.self) private var iconDelegate
    var body: some Scene {
        WindowGroup("Vector Barrage") {
            BarrageWindow().frame(minWidth: 920, minHeight: 650).preferredColorScheme(.dark)
        }
        .defaultSize(width: 1200, height: 790)
        .commands {
            CommandGroup(replacing: .newItem) {}
            GameHelpCommands()
        }
    }
}

private struct Point2: Codable {
    var x: Double
    var y: Double
    func distance(_ other: Point2) -> Double { hypot(x-other.x, y-other.y) }
    func moved(to target: Point2, amount: Double) -> Point2 {
        let d = distance(target)
        if d <= amount { return target }
        return Point2(x: x+(target.x-x)*amount/d, y: y+(target.y-y)*amount/d)
    }
}
private struct Hostile: Identifiable, Codable {
    var id = UUID()
    var origin: Point2
    var point: Point2
    var target: Point2
    var speed: Double
    var splits: Bool
    var hasSplit = false
    // Optional for compatibility with pre-meteor saved battles.
    var meteorFragment: Bool? = nil
    var ignoredInitialBursts: [UUID]? = nil
}
private struct Meteor: Identifiable, Codable {
    var id = UUID()
    var point: Point2
    var target: Point2
    var speed: Double
    var health = 3
    // Each blast may damage this rock only once, even over many frames.
    var hitBursts: [UUID] = []
    var rotation = 0.0
}
private struct MeteorBreakup: Identifiable {
    var id = UUID()
    var point: Point2
    var age = 0.0
}
private struct Defense: Identifiable, Codable {
    var id = UUID()
    var origin: Point2
    var point: Point2
    var target: Point2
}
private struct Burst: Identifiable, Codable {
    var id = UUID()
    var point: Point2
    var age = 0.0
    var maxRadius: Double
    var hostile: Bool
    // Optional to preserve decoding of save slots created before v0.6.
    var interceptionCount: Int? = nil
    // One successful hit per interceptor, regardless of targets destroyed.
    var hitConfirmed: Bool? = nil
    var radius: Double { maxRadius * max(0, sin(min(1, age/1.05) * .pi)) }
}
private struct SupplyTruck: Codable {
    var progress = 0.0
    var duration = 3.0
}
private struct AtomicInterceptor: Identifiable, Codable {
    var id = UUID()
    var battery: Int
    var point: Point2
    var destination: Point2
    var age = 0.0
}
private struct AtomicDetonation: Identifiable {
    var id = UUID()
    var point: Point2
    var age = 0.0
    var intercepted: Int
}
private struct StealthBomber: Identifiable, Codable {
    var id = UUID()
    var point: Point2
    var direction: Double
    var speed: Double
    var health = 1
    var dropCooldown = 2.5
    // Optional so earlier saved bombers remain decodable.
    var releasedCities: [Int]? = nil
}
private struct FallingBomb: Identifiable, Codable {
    var id = UUID()
    var point: Point2
    var origin: Point2
    var velocityX: Double
    var velocityY: Double
    var targetCity: Int
    var elapsed = 0.0
}
private struct BomberExplosion: Identifiable {
    var id = UUID()
    var point: Point2
    var age = 0.0
}
private struct TripleBonusFX: Identifiable {
    var id = UUID()
    var count: Int
    var points: Int
    var age = 0.0
}
private struct LaunchFX: Identifiable, Codable {
    var id = UUID()
    var point: Point2
    var age = 0.0
}
private struct ImpactFX: Identifiable, Codable {
    var id = UUID()
    var point: Point2
    var age = 0.0
    var danger: Bool
    var points: Int
}
private struct NuclearFX: Identifiable, Codable {
    var id = UUID()
    var point: Point2
    var age = 0.0
}
private enum PlayProfile: String, Codable, CaseIterable, Identifiable {
    case arcade = "Arcade", adaptive = "Adaptive", therapy = "Therapy", senior = "Senior"
    var id: String { rawValue }
}

private enum InputDevice: String, Codable, CaseIterable, Identifiable {
    case unspecified = "Not specified", mouse = "Mouse", trackpad = "Trackpad"
    case trackball = "Trackball", keyboard = "Keyboard", joystick = "Joystick"
    case gamepad = "Gamepad", switchAccess = "Adaptive switch"
    case gaze = "Eye-gaze pointer", head = "Head-controlled pointer", other = "Other"
    var id: String { rawValue }
    var guidance: String {
        switch self {
        case .unspecified: return "Choose the actual input device, not a device inferred from the player's condition."
        case .mouse, .trackpad, .trackball: return "Uses the existing macOS pointer. Try single-click firing and automatic battery selection."
        case .keyboard: return "Arrow keys move the targeting cursor; Space fires. Adjust the cursor step as needed."
        case .joystick, .gamepad, .switchAccess: return "Requires a device that already emulates a supported pointer or keyboard input. Native controller and switch scanning support are not yet implemented."
        case .gaze, .head: return "Requires a configured macOS-compatible pointer and selection method. No native gaze or head tracking is implemented."
        case .other: return "Verify the device supplies a supported pointer or keyboard action before play."
        }
    }
}

private enum TargetZone: String, Codable, CaseIterable, Identifiable {
    case all = "Entire field", left = "Left", center = "Center", right = "Right", alternating = "Alternate left/right"
    var id: String { rawValue }
    func range(for index: Int) -> ClosedRange<Double> {
        switch self {
        case .all: return 0.04...0.96
        case .left: return 0.04...0.32
        case .center: return 0.34...0.66
        case .right: return 0.68...0.96
        case .alternating: return index.isMultiple(of: 2) ? 0.04...0.32 : 0.68...0.96
        }
    }
}

private struct GameRules: Codable, Equatable {
    var protectedCities = false
    var unlimitedAmmo = false
    var singleTarget = false
    var targetSize = 100
    var aimAssist = 0
    var targetZone: TargetZone = .all
    var steadyEffects = false
    var predictableTargets = false
    var adapted: Bool { playProfile != .arcade }
    var safeCities: Bool { adapted && protectedCities }
    var freeAmmo: Bool { adapted && unlimitedAmmo }
    var oneTarget: Bool { adapted && singleTarget }
    var quietEffects: Bool { adapted && steadyEffects }

    var playProfile: PlayProfile = .arcade
    var inputDevice: InputDevice = .unspecified
    var automaticBattery = false
    var singleClickFire = false
    var keyboardCursorStep = 4

    static func startingRules(for profile: PlayProfile) -> GameRules {
        var r = GameRules()
        r.playProfile = profile
        guard profile != .arcade else { return r }
        r.automaticBattery = true
        r.protectedCities = true
        r.unlimitedAmmo = true
        r.singleTarget = profile == .therapy
        r.targetSize = profile == .therapy ? 175 : 150
        r.steadyEffects = true
        r.predictableTargets = profile == .therapy
        r.singleClickFire = true
        r.missileSpeed = profile == .therapy ? 40 : (profile == .adaptive ? 50 : 60)
        r.waveSize = profile == .therapy ? 25 : 50
        r.missileSpawnRate = 50
        r.explosionRadius = 150
        r.mirvEnabled = false
        r.meteorEnabled = false
        r.bomberEnabled = false
        r.nuclearEnabled = false
        r.soundEnabled = false
        r.reducedFlash = true
        r.sceneryEnabled = false
        r.randomStartHour = false
        return r
    }
    // Defaults are the standard arcade balance. Changes apply on New Game.
    var startingWave = 1
    var batteryAmmo = 12
    var ammoGrowth = 1
    var waveSize = 100
    var missileSpeed = 100
    var missileSpawnRate = 100
    var interceptorSpeed = 100
    var fireRate = 5
    var explosionRadius = 100
    var mirvEnabled = true
    var meteorEnabled = true
    var meteorFirstWave = 3
    var meteorHealth = 3
    var meteorFragments = 4
    var meteorSpeed = 100
    var meteorFrequency = 100
    var bomberEnabled = true
    var bomberFirstWave = 2
    var bomberFrequency = 100
    var bomberSpeed = 100
    var nuclearEnabled = true
    var supplyTruckSeconds = 3
    var lowAmmoPercent = 20
    var proximityPercent = 25
    var multiKillBonus = 300
    var soundEnabled = true
    var reducedFlash = false
    var sceneryEnabled = true
    var starsEnabled = true
    var cloudsEnabled = true
    var randomStartHour = true
    var startHour = 12
    var hoursPerWave = 2.75
    // Decode every field independently so existing save files are compatible.
    init() {}
    init(from decoder: Decoder) throws {
        let d=try decoder.container(keyedBy:CodingKeys.self)
        let defaults=GameRules()
        protectedCities=try d.decodeIfPresent(Bool.self,forKey:.protectedCities) ?? false
        unlimitedAmmo=try d.decodeIfPresent(Bool.self,forKey:.unlimitedAmmo) ?? false
        singleTarget=try d.decodeIfPresent(Bool.self,forKey:.singleTarget) ?? false
        targetSize=max(100,min(250,try d.decodeIfPresent(Int.self,forKey:.targetSize) ?? 100))
        aimAssist=max(0,min(20,try d.decodeIfPresent(Int.self,forKey:.aimAssist) ?? 0))
        targetZone=try d.decodeIfPresent(TargetZone.self,forKey:.targetZone) ?? .all
        steadyEffects=try d.decodeIfPresent(Bool.self,forKey:.steadyEffects) ?? false
        predictableTargets=try d.decodeIfPresent(Bool.self,forKey:.predictableTargets) ?? false
        playProfile=try d.decodeIfPresent(PlayProfile.self,forKey:.playProfile) ?? .arcade
        inputDevice=try d.decodeIfPresent(InputDevice.self,forKey:.inputDevice) ?? .unspecified
        automaticBattery=try d.decodeIfPresent(Bool.self,forKey:.automaticBattery) ?? false
        singleClickFire=try d.decodeIfPresent(Bool.self,forKey:.singleClickFire) ?? false
        keyboardCursorStep=max(1,min(10,try d.decodeIfPresent(Int.self,forKey:.keyboardCursorStep) ?? 4))
        startingWave=try d.decodeIfPresent(Int.self,forKey:.startingWave) ?? defaults.startingWave
        batteryAmmo=try d.decodeIfPresent(Int.self,forKey:.batteryAmmo) ?? defaults.batteryAmmo
        ammoGrowth=try d.decodeIfPresent(Int.self,forKey:.ammoGrowth) ?? defaults.ammoGrowth
        waveSize=try d.decodeIfPresent(Int.self,forKey:.waveSize) ?? defaults.waveSize
        missileSpeed=try d.decodeIfPresent(Int.self,forKey:.missileSpeed) ?? defaults.missileSpeed
        missileSpawnRate=try d.decodeIfPresent(Int.self,forKey:.missileSpawnRate) ?? defaults.missileSpawnRate
        interceptorSpeed=try d.decodeIfPresent(Int.self,forKey:.interceptorSpeed) ?? defaults.interceptorSpeed
        fireRate=try d.decodeIfPresent(Int.self,forKey:.fireRate) ?? defaults.fireRate
        explosionRadius=try d.decodeIfPresent(Int.self,forKey:.explosionRadius) ?? defaults.explosionRadius
        mirvEnabled=try d.decodeIfPresent(Bool.self,forKey:.mirvEnabled) ?? defaults.mirvEnabled
        meteorEnabled=try d.decodeIfPresent(Bool.self,forKey:.meteorEnabled) ?? defaults.meteorEnabled
        meteorFirstWave=try d.decodeIfPresent(Int.self,forKey:.meteorFirstWave) ?? defaults.meteorFirstWave
        meteorHealth=try d.decodeIfPresent(Int.self,forKey:.meteorHealth) ?? defaults.meteorHealth
        meteorFragments=try d.decodeIfPresent(Int.self,forKey:.meteorFragments) ?? defaults.meteorFragments
        meteorSpeed=try d.decodeIfPresent(Int.self,forKey:.meteorSpeed) ?? defaults.meteorSpeed
        meteorFrequency=try d.decodeIfPresent(Int.self,forKey:.meteorFrequency) ?? defaults.meteorFrequency
        bomberEnabled=try d.decodeIfPresent(Bool.self,forKey:.bomberEnabled) ?? defaults.bomberEnabled
        bomberFirstWave=try d.decodeIfPresent(Int.self,forKey:.bomberFirstWave) ?? defaults.bomberFirstWave
        bomberFrequency=try d.decodeIfPresent(Int.self,forKey:.bomberFrequency) ?? defaults.bomberFrequency
        bomberSpeed=try d.decodeIfPresent(Int.self,forKey:.bomberSpeed) ?? defaults.bomberSpeed
        nuclearEnabled=try d.decodeIfPresent(Bool.self,forKey:.nuclearEnabled) ?? defaults.nuclearEnabled
        supplyTruckSeconds=try d.decodeIfPresent(Int.self,forKey:.supplyTruckSeconds) ?? defaults.supplyTruckSeconds
        lowAmmoPercent=try d.decodeIfPresent(Int.self,forKey:.lowAmmoPercent) ?? defaults.lowAmmoPercent
        proximityPercent=try d.decodeIfPresent(Int.self,forKey:.proximityPercent) ?? defaults.proximityPercent
        multiKillBonus=try d.decodeIfPresent(Int.self,forKey:.multiKillBonus) ?? defaults.multiKillBonus
        soundEnabled=try d.decodeIfPresent(Bool.self,forKey:.soundEnabled) ?? defaults.soundEnabled
        reducedFlash=try d.decodeIfPresent(Bool.self,forKey:.reducedFlash) ?? defaults.reducedFlash
        sceneryEnabled=try d.decodeIfPresent(Bool.self,forKey:.sceneryEnabled) ?? defaults.sceneryEnabled
        starsEnabled=try d.decodeIfPresent(Bool.self,forKey:.starsEnabled) ?? defaults.starsEnabled
        cloudsEnabled=try d.decodeIfPresent(Bool.self,forKey:.cloudsEnabled) ?? defaults.cloudsEnabled
        randomStartHour=try d.decodeIfPresent(Bool.self,forKey:.randomStartHour) ?? defaults.randomStartHour
        startHour=try d.decodeIfPresent(Int.self,forKey:.startHour) ?? defaults.startHour
        hoursPerWave=try d.decodeIfPresent(Double.self,forKey:.hoursPerWave) ?? defaults.hoursPerWave
    }
}
private struct SavedBattle: Codable, Identifiable {
    var id = UUID()
    var savedAt = Date()
    var name: String
    var rules: GameRules
    var mode: VisualMode
    var difficulty: Difficulty
    var hostiles: [Hostile]
    var defenses: [Defense]
    var bursts: [Burst]
    var cities: [Bool]
    var ammo: [Int]
    // Optional to preserve older saved battles.
    var waveOpeningAmmo: [Int]? = nil
    var selected: Int
    var score: Int
    var wave: Int
    var running: Bool
    var waiting: Bool
    var gameOver: Bool
    var combo: Int
    var bestCombo: Int
    var totalIntercepts: Int
    var spawned: Int
    var spawnTimer: Double
    var quota: Int
    var pattern: AttackPattern
    var lastWaveBatch: Int
    var recovery: Double
    var gameSeconds: Double
    var lastIntercept: Double
    // Optional additions keep v0.5/v0.6 save slots decodable.
    var nuclearAvailable: [Bool]? = nil
    var atomicShots: [AtomicInterceptor]? = nil
    var supplyTruck: SupplyTruck? = nil
    var bomber: StealthBomber? = nil
    var nextBomberTime: Double? = nil
    var fallingBombs: [FallingBomb]? = nil
    var timeOfDay: Double? = nil
    var scenerySeed: Int? = nil
    var meteors: [Meteor]? = nil
    var meteorQuota: Int? = nil
    var meteorSpawned: Int? = nil
    var nextMeteorTime: Double? = nil
    var shotsFired: Int? = nil
    var shotsHit: Int? = nil
    var shotsMissed: Int? = nil
}
@MainActor
private enum BattleStore {
    static let key = "VectorBarrage.savedBattles.v1"
    static func list() -> [SavedBattle] {
        guard let data=UserDefaults.standard.data(forKey:key),
              let battles=try? JSONDecoder().decode([SavedBattle].self,from:data) else { return [] }
        return battles.sorted { $0.savedAt > $1.savedAt }
    }
    static func insert(_ battle: SavedBattle) {
        var battles=list()
        battles.insert(battle,at:0)
        if battles.count > 5 { battles=Array(battles.prefix(5)) }
        if let data=try? JSONEncoder().encode(battles) { UserDefaults.standard.set(data,forKey:key) }
    }
    static func delete(_ id: UUID) {
        let battles=list().filter { $0.id != id }
        if let data=try? JSONEncoder().encode(battles) { UserDefaults.standard.set(data,forKey:key) }
    }
}
@MainActor
private final class ArcadeAudio {
    private var active: [NSSound] = []
    private var lastEvent: [String:Date] = [:]
    func play(_ event: String, enabled: Bool) {
        guard enabled else { return }
        let now=Date()
        if let last=lastEvent[event], now.timeIntervalSince(last) < 0.07 { return }
        lastEvent[event]=now
        active=active.filter { $0.isPlaying }
        let duration: Double
        let freq: Double
        let volume: Double
        switch event {
        case "launch": duration=0.17;freq=690;volume=0.22
        case "empty": duration=0.14;freq=115;volume=0.24
        case "hit": duration=0.28;freq=390;volume=0.32
        case "chain": duration=0.46;freq=550;volume=0.43
        case "triple": duration=0.72;freq=850;volume=0.51
        case "alert": duration=0.24;freq=290;volume=0.30
        case "truck": duration=0.29;freq=165;volume=0.24
        case "nuke": duration=0.62;freq=110;volume=0.46
        case "bomber": duration=0.34;freq=240;volume=0.26
        case "airburst": duration=1.05;freq=95;volume=0.52
        case "meteor": duration=0.52;freq=115;volume=0.43
        case "crack": duration=0.29;freq=290;volume=0.37
        case "city": duration=1.5;freq=75;volume=0.70
        case "wave": duration=0.65;freq=620;volume=0.30
        default: duration=0.12;freq=250;volume=0.20
        }
        let rate=22050
        let count=Int(duration*Double(rate))
        var samples=[Int16](repeating:0,count:count)
        for i in 0..<count {
            let t=Double(i)/Double(rate)
            let envelope=pow(max(0,1-t/duration),event == "city" ? 1.4 : 2.2)
            let glide=event == "launch" ? 1.8-t/duration : event == "city" ? 1.1-0.7*t/duration : 1.0-0.25*t/duration
            let sine=sin(2*Double.pi*freq*glide*t)
            let noise=sin(t*15981)*sin(t*4133)
            let mixed=event == "city" ? 0.55*sine+0.45*noise : 0.85*sine+0.15*noise
            samples[i]=Int16(max(-32767,min(32767,mixed*volume*envelope*32767)))
        }
        var data=Data()
        func put16(_ n: UInt16) { var x=n.littleEndian;withUnsafeBytes(of:&x){data.append(contentsOf:$0)} }
        func put32(_ n: UInt32) { var x=n.littleEndian;withUnsafeBytes(of:&x){data.append(contentsOf:$0)} }
        data.append(contentsOf:"RIFF".utf8);put32(UInt32(36+count*2))
        data.append(contentsOf:"WAVEfmt ".utf8);put32(16);put16(1);put16(1)
        put32(UInt32(rate));put32(UInt32(rate*2));put16(2);put16(16)
        data.append(contentsOf:"data".utf8);put32(UInt32(count*2))
        samples.withUnsafeBytes { data.append(contentsOf:$0) }
        if let sound=NSSound(data:data) {
            sound.volume=1.0
            sound.play()
            active.append(sound)
        }
    }
}
private enum AttackPattern: String, Codable {
    case wide = "WIDE FRONT", flank = "FLANK ATTACK", cluster = "CLUSTER RAID", mirv = "MIRV ALERT"
}
private enum Difficulty: String, CaseIterable, Identifiable, Codable {
    case cadet = "Cadet", veteran = "Veteran", ace = "Ace"
    var id: String { rawValue }
    var multiplier: Double { self == .cadet ? 0.8 : self == .ace ? 1.3 : 1 }
    var interval: Double { self == .cadet ? 1.6 : self == .ace ? 0.85 : 1.2 }
}
private enum VisualMode: String, CaseIterable, Identifiable, Codable {
    case classic = "Classic", modern = "Modern"
    var id: String { rawValue }
}

private enum SessionPurpose: String, Codable, CaseIterable, Identifiable {
    case free = "Free Play", guided = "Guided Practice", device = "Device Evaluation (exploratory)"
    case measurement = "Fixed Measurement"
    var id: String { rawValue }
    var fixedProtocol: Bool { self == .measurement || self == .device }
    var displayName: String { self == .device ? "Input Device Evaluation" : rawValue }
}
private enum MeasurementProtocol {
    static let identifier = "Barrage-Balanced12-v1"
    // Two targets per city, four presentations per region, identical order on every run.
    static let cities = [0, 2, 4, 1, 3, 5, 4, 0, 2, 5, 1, 3]
    static func rules(profile: PlayProfile, device: InputDevice) -> GameRules {
        var r = GameRules.startingRules(for:profile)
        r.inputDevice = device
        r.startingWave = 1
        r.protectedCities = true; r.unlimitedAmmo = true; r.singleTarget = true
        r.singleClickFire = true; r.automaticBattery = true
        r.predictableTargets = true; r.targetZone = .all
        r.missileSpeed = 70; r.missileSpawnRate = 100
        r.interceptorSpeed = 100; r.explosionRadius = 125; r.targetSize = 175
        r.aimAssist = 0; r.keyboardCursorStep = 4
        r.mirvEnabled = false; r.meteorEnabled = false; r.bomberEnabled = false
        r.nuclearEnabled = false; r.steadyEffects = true; r.soundEnabled = false
        r.sceneryEnabled = false; r.randomStartHour = false
        return r
    }
}
private struct RegionResult: Codable {
    var presented = 0
    var intercepted = 0
    var missed = 0
}
private struct PlayerSession: Codable, Identifiable {
    var id = UUID()
    var started = Date()
    var ended: Date? = nil
    var endReason = ""
    var purpose: SessionPurpose
    var rules: GameRules
    var difficulty: Difficulty
    var graphics: VisualMode
    var deviceModel: String
    var inputHand: String
    var build = "2026.12.15m"
    var protocolID: String? = nil
    var protocolCompleted: Bool? = nil
    var viewportWidth: Int? = nil
    var viewportHeight: Int? = nil
    var viewportChanged: Bool? = nil
    var pauseCount: Int? = nil
    var seconds = 0.0
    var lastWave = 1
    var shots = 0
    var correctedShots = 0
    var correctedHits = 0
    var uncorrectedHits = 0
    var correctedMisses = 0
    var uncorrectedMisses = 0
    var rawDistanceSum = 0.0
    var rawDistanceCount = 0
    var responseSum = 0.0
    var responseCount = 0
    var regions = Array(repeating: RegionResult(), count: 3)
    var nuclearInterceptions = 0
    var changedSettings = false
    var pointerShots = 0
    var keyboardShots = 0
    var notes = ""
    var resolved: Int { correctedHits + uncorrectedHits + correctedMisses + uncorrectedMisses }
    var hitCount: Int { correctedHits + uncorrectedHits }
    var unresolved: Int { max(0, shots - resolved) }
    var accuracyText: String { resolved == 0 ? "—" : String(format:"%.0f%%",Double(hitCount)*100/Double(resolved)) }
    var targetsPresented: Int { regions.reduce(0) { $0 + $1.presented } }
    var targetsHit: Int { regions.reduce(0) { $0 + $1.intercepted } }
    var targetsResolved: Int { regions.reduce(0) { $0 + $1.intercepted + $1.missed } }
    var comparable: Bool {
        protocolID == MeasurementProtocol.identifier && protocolCompleted == true &&
        !changedSettings && viewportChanged != true && (viewportWidth ?? 0) > 0 && (viewportHeight ?? 0) > 0 &&
        targetsResolved == MeasurementProtocol.cities.count && rules.inputDevice != .unspecified
    }
    var measurementRevision: String {
        // These releases share the same Balanced12 gameplay and event measurement code.
        // Unknown future builds remain separate until their measurement equivalence is reviewed.
        ["2026.12.15f","2026.12.15g","2026.12.15h","2026.12.15i","2026.12.15j","2026.12.15k","2026.12.15l","2026.12.15m"].contains(build) ? "Balanced12-r1" : build
    }
    var comparisonKey: String { [protocolID ?? "", measurementRevision, rules.playProfile.rawValue, rules.inputDevice.rawValue, deviceModel.trimmingCharacters(in:.whitespacesAndNewlines), inputHand, viewportLabel].map { "\($0.count):\($0)" }.joined() }
    var targetRate: Double? { targetsResolved > 0 ? Double(targetsHit)/Double(targetsResolved)*100 : nil }
    var meanDelay: Double? { responseCount > 0 ? responseSum/Double(responseCount) : nil }
    var viewportLabel: String { "\(viewportWidth ?? 0) × \(viewportHeight ?? 0) pt" }
    var deviceLabel: String {
        let model = deviceModel.trimmingCharacters(in:.whitespacesAndNewlines)
        return rules.inputDevice.rawValue + (model.isEmpty ? "" : " / " + model) + " / " + inputHand
    }
}
private struct TargetObservation {
    var presentedAt: Double
    var region: Int
    var responded = false
}
@MainActor
private final class BarrageGame: ObservableObject {
    var selectedPlayer: UUID?
    var sessionPurpose: SessionPurpose = .free
    var sessionDeviceModel = ""
    var sessionInputHand = "Not specified"
    @Published private(set) var recordingPlayer: UUID?
    @Published private(set) var recording = false
    private var session: PlayerSession?
    private var viewport = CGSize.zero
    var fixedSessionActive: Bool { recording && session?.protocolID != nil && session?.ended == nil }
    func updateViewport(_ size: CGSize) {
        viewport = size
        if fixedSessionActive, let current = session {
            if Int(size.width.rounded()) != current.viewportWidth || Int(size.height.rounded()) != current.viewportHeight {
                session?.viewportChanged = true
            }
        }
    }
    private var shotCorrections: [UUID: Bool] = [:]
    private var targetObservations: [UUID: TargetObservation] = [:]
    private func inspectSessionSettings() {
        guard let current = session, current.ended == nil else { return }
        if current.rules != rules || current.difficulty != difficulty || current.graphics != mode {
            session?.changedSettings = true
        }
    }
    private func registerTarget(_ missile: Hostile) {
        guard recording, session?.ended == nil else { return }
        let region = min(2,max(0,Int(missile.origin.x*3)))
        targetObservations[missile.id] = TargetObservation(presentedAt:gameSeconds,region:region)
        session?.regions[region].presented += 1
    }
    private func resolveTarget(_ id: UUID, intercepted: Bool, nuclear: Bool = false) {
        guard session?.ended == nil, let observation = targetObservations.removeValue(forKey:id) else { return }
        if intercepted { session?.regions[observation.region].intercepted += 1 }
        else { session?.regions[observation.region].missed += 1 }
        if nuclear { session?.nuclearInterceptions += 1 }
    }
    private func resolveShot(_ id: UUID, hit: Bool) {
        guard session?.ended == nil, let corrected = shotCorrections.removeValue(forKey:id) else { return }
        if corrected {
            if hit { session?.correctedHits += 1 } else { session?.correctedMisses += 1 }
        } else {
            if hit { session?.uncorrectedHits += 1 } else { session?.uncorrectedMisses += 1 }
        }
    }
    @discardableResult
    func finishSession(_ reason: String) -> Bool {
        guard var current = session, let player = recordingPlayer else { return true }
        if current.ended == nil {
            inspectSessionSettings()
            current = session ?? current
            current.seconds = gameSeconds
            current.lastWave = wave
            current.ended = Date()
            current.endReason = reason
            session = current
        }
        do {
            var players = try LocalPlayerStore.load()
            guard let index = players.firstIndex(where: { $0.id == player }) else {
                message = "SESSION NOT SAVED — PLAYER RECORD NOT FOUND"
                return false
            }
            var history = players[index].sessions ?? []
            if !history.contains(where: { $0.id == current.id }) { history.append(current) }
            players[index].sessions = history
            try LocalPlayerStore.save(players)
            session = nil; recordingPlayer = nil; recording = false
            shotCorrections = [:]; targetObservations = [:]
            message = "SESSION SAVED LOCALLY"
            return true
        } catch {
            message = "SESSION SAVE FAILED — RETRY END SESSION"
            return false
        }
    }
    func endRecordedPlay() {
        guard recording else { return }
        stopFiring()
        running = false; paused = false; waiting = false
        _ = finishSession("Ended by player or facilitator")
    }

    @Published var hostiles: [Hostile] = []
    @Published var meteors: [Meteor] = []
    @Published var meteorBreakups: [MeteorBreakup] = []
    @Published var meteorFlash = 0.0
    private var meteorQuota = 0
    private var meteorSpawned = 0
    private var nextMeteorTime = 0.0
    @Published var defenses: [Defense] = []
    @Published var bursts: [Burst] = []
    @Published var impacts: [ImpactFX] = []
    @Published var launches: [LaunchFX] = []
    @Published var nuclear: [NuclearFX] = []
    @Published var tripleBonus: TripleBonusFX?
    @Published var nuclearAvailable = [true,true,true]
    @Published var atomicShots: [AtomicInterceptor] = []
    @Published var atomicBursts: [AtomicDetonation] = []
    @Published var supplyTruck: SupplyTruck?
    @Published var bomber: StealthBomber?
    @Published var fallingBombs: [FallingBomb] = []
    @Published var bomberExplosions: [BomberExplosion] = []
    @Published var screenShake = 0.0
    private var nextBomberTime = 12.0
    var nuclearRemaining: Int { nuclearAvailable.filter { $0 }.count }
    private var lastAlertTone = -100.0
    @Published var rules = GameRules()
    private let audio = ArcadeAudio()
    @Published var battlePulse = 0.0
    @Published var hitStreak = 0
    @Published var combo = 0
    @Published var bestCombo = 0
    @Published var totalIntercepts = 0
    @Published var shotsFired = 0
    @Published var shotsHit = 0
    @Published var shotsMissed = 0
    var resolvedShots: Int { shotsHit + shotsMissed }
    var hitRate: Double {
        resolvedShots > 0 ? Double(shotsHit)*100/Double(resolvedShots) : 0
    }
    // Ignore repeat hits from the same blast. One interceptor = one shot.
    private func confirmHit(for burstID: UUID) {
        guard let index = bursts.firstIndex(where: { $0.id == burstID }),
              bursts[index].hostile == false, bursts[index].hitConfirmed != true else { return }
        bursts[index].hitConfirmed = true
        shotsHit += 1
        resolveShot(burstID,hit:true)
    }
    @Published var assault = "WIDE FRONT"
    @Published var cities = Array(repeating: true, count: 6)
    @Published var ammo = [12,12,12]
    @Published var waveOpeningAmmo = [12,12,12]
    @Published var selected = 1
    @Published var highScore = UserDefaults.standard.integer(forKey:"VectorBarrage.highScore.v1")
    @Published var highScoreInitials = UserDefaults.standard.string(forKey:"VectorBarrage.highScoreInitials.v1") ?? "---"
    private(set) var recordToBeat = UserDefaults.standard.integer(forKey:"VectorBarrage.highScore.v1")
    var hasUnclaimedHighScore: Bool { highScore > 0 && (highScoreInitials == "---" || highScoreInitials.isEmpty) }
    func registerHighScoreInitials(_ raw: String) {
        guard rules.playProfile == .arcade else { return }
        let initials=String(raw.uppercased().filter { $0.isLetter }.prefix(3))
        let newRunRecord = gameOver && score >= highScore && score > recordToBeat
        guard !initials.isEmpty && (hasUnclaimedHighScore || newRunRecord) else { return }
        highScoreInitials=initials
        UserDefaults.standard.set(initials,forKey:"VectorBarrage.highScoreInitials.v1")
        recordToBeat=highScore
    }
    @Published var score = 0 {
        didSet {
            if rules.playProfile == .arcade && score > highScore {
                highScore = score
                UserDefaults.standard.set(score,forKey:"VectorBarrage.highScore.v1")
            }
        }
    }
    @Published var wave = 1
    @Published var running = false
    @Published var paused = false
    @Published var waiting = false
    @Published var gameOver = false
    @Published var mode: VisualMode = .modern
    @Published var difficulty: Difficulty = .veteran
    @Published var aim = Point2(x: 0.5, y: 0.4)
    @Published var message = "PRESS RETURN TO DEFEND"
    @Published var timeOfDay = 21.0
    @Published var scenerySeed = 1307
    var dayPeriod: String {
        switch timeOfDay {
        case 5..<8: return "DAWN"
        case 8..<17: return "DAY"
        case 17..<20: return "DUSK"
        default: return "NIGHT"
        }
    }
    var timeLabel: String { String(format:"%02d:%02d",Int(timeOfDay),Int(timeOfDay.truncatingRemainder(dividingBy:1)*60)) }
    let cityLocations: [Double] = [0.13,0.27,0.41,0.59,0.73,0.87]
    let batteries: [Double] = [0.07,0.50,0.93]
    let ground = 0.88
    private var spawnTimer = 0.0
    private var spawned = 0
    private var quota = 0
    private var pattern: AttackPattern = .wide
    private var lastWaveBatch = -1
    private var recovery = 0.0
    private(set) var gameSeconds = 0.0
    private var lastIntercept = -100.0
    private var lastTick: Date?
    @Published var isFiringStream = false
    private var repeatFireTime = 0.0
    private var lastEmptySound = Date.distantPast
    private var streamInterval: Double { 1.0 / Double(max(1,rules.fireRate)) }
    var alive: Int { cities.filter { $0 }.count }
    // Custom starts at a later wave receive the rounds they would have
    // earned up to that wave, without assuming any saved unused ammunition.
    var initialAmmoPerBattery: Int {
        max(4,min(30,rules.batteryAmmo)) + max(0,wave-1)*max(0,rules.ammoGrowth)
    }
    func isLowAmmo(_ bank: Int) -> Bool {
        guard !rules.freeAmmo, ammo.indices.contains(bank) else { return false }
        let opening = waveOpeningAmmo.indices.contains(bank) ?
            waveOpeningAmmo[bank] : initialAmmoPerBattery
        let threshold = Int(floor(Double(opening)*Double(rules.lowAmmoPercent)/100))
        return ammo[bank] <= threshold
    }
    // A city inherits the same 25% flight-path threshold as telemetry.
    var threatenedCityIndices: Set<Int> {
        var threatened = Set<Int>()
        for missile in hostiles {
            let distance = missile.origin.distance(missile.target)
            guard distance > 0 && missile.point.distance(missile.target) / distance <= Double(rules.proximityPercent)/100 else { continue }
            if let index=cityLocations.indices.min(by: {
                abs(cityLocations[$0]-missile.target.x) < abs(cityLocations[$1]-missile.target.x)
            }), cities[index], abs(cityLocations[index]-missile.target.x) < 0.09 {
                threatened.insert(index)
            }
        }
        return threatened
    }
    // A warning applies only to an active city target and the LAST 25% of
    // that missile's own trajectory, including split child missiles.
    var criticalThreatCount: Int {
        hostiles.filter { missile in
            let targetActive = cityLocations.indices.contains { index in
                cities[index] && abs(cityLocations[index]-missile.target.x) < 0.09
            }
            let full = missile.origin.distance(missile.target)
            return targetActive && full > 0 &&
                missile.point.distance(missile.target) / full <= Double(rules.proximityPercent)/100
        }.count
    }
    var proximityPulseOn: Bool { rules.quietEffects || Int(gameSeconds*3).isMultiple(of:2) }

    func start() {
        guard finishSession("New game started") else { return }
        if rules.adapted && selectedPlayer != nil && sessionPurpose.fixedProtocol {
            rules = MeasurementProtocol.rules(profile:rules.playProfile,device:rules.inputDevice)
            difficulty = .veteran; mode = .classic
        }
        recordToBeat=highScore
        hostiles = []; defenses = []; bursts = []; launches = []
        hitStreak = 0; battlePulse = 0; tripleBonus = nil; lastAlertTone = -100
        isFiringStream=false; repeatFireTime=0
        nuclearAvailable = Array(repeating:rules.nuclearEnabled,count:3);atomicShots=[];atomicBursts=[]
        supplyTruck=nil;bomber=nil;fallingBombs=[];bomberExplosions=[];screenShake=0
        nextBomberTime=12
        cities = Array(repeating: true, count: 6)
        meteors=[];meteorBreakups=[];meteorFlash=0
        meteorQuota=0;meteorSpawned=0
        // Fresh games begin at random hours, then progress 2.75 hours per wave.
        timeOfDay = rules.randomStartHour ? Double.random(in:0..<24) : Double(rules.startHour)
        scenerySeed = Int.random(in:1...100_000)
        score = 0; wave = max(1,min(20,rules.startingWave)); selected = 1
        ammo = Array(repeating:initialAmmoPerBattery,count:3)
        waveOpeningAmmo = ammo
        combo = 0; bestCombo = 0; totalIntercepts = 0; gameSeconds = 0
        shotsFired = 0; shotsHit = 0; shotsMissed = 0
        running = true; paused = false; gameOver = false; waiting = false
        if rules.adapted, let player = selectedPlayer {
            session = PlayerSession(purpose:sessionPurpose,rules:rules,difficulty:difficulty,graphics:mode,
                                    deviceModel:sessionDeviceModel,inputHand:sessionInputHand)
            if sessionPurpose.fixedProtocol {
                session?.protocolID = MeasurementProtocol.identifier
                session?.protocolCompleted = false
                session?.viewportWidth = Int(viewport.width.rounded())
                session?.viewportHeight = Int(viewport.height.rounded())
                session?.viewportChanged = false
                session?.pauseCount = 0
                aim = Point2(x:0.5,y:0.4)
            }
            recordingPlayer = player; recording = true
        }
        nextWave()
    }
    private func nextWave() {
        let isFirstWave = wave == max(1,min(20,rules.startingWave))
        if !isFirstWave {
            timeOfDay = (timeOfDay + rules.hoursPerWave).truncatingRemainder(dividingBy:24)
        }
        shotCorrections = [:]; targetObservations = [:]
        hostiles = []; defenses = []; bursts = []; impacts = []; launches = []
        meteors=[];meteorBreakups=[];meteorFlash=0
        meteorQuota = (!rules.meteorEnabled || wave < rules.meteorFirstWave) ? 0 :
            wave <= rules.meteorFirstWave+2 ? 1 :
            1 + (Int.random(in:0..<100) < min(95,
                (12+(wave-rules.meteorFirstWave-3)*6)*rules.meteorFrequency/100) ? 1 : 0)
        if rules.meteorEnabled && wave >= rules.meteorFirstWave+9 &&
           Int.random(in:0..<100) < min(80,(wave-rules.meteorFirstWave-8)*5*rules.meteorFrequency/100) {
            meteorQuota += 1
        }
        if rules.oneTarget { meteorQuota = 0 }
        meteorSpawned=0
        nextMeteorTime=gameSeconds+4.0*100/Double(max(25,rules.meteorFrequency))
        hitStreak = 0; battlePulse = 0; tripleBonus = nil; lastAlertTone = -100
        isFiringStream=false; repeatFireTime=0
        atomicShots=[];atomicBursts=[];supplyTruck=nil;bomber=nil;fallingBombs=[];bomberExplosions=[]
        screenShake=0;nextBomberTime=gameSeconds + Double.random(in:13...18)*100/Double(max(25,rules.bomberFrequency))
        // Each subsequent wave grants its FULL level allocation to each
        // battery on top of that battery's remaining ammunition.
        // Example, standard game: wave 2 grants 13 rounds per battery;
        // 5 unused from wave 1 becomes 18 at the start of wave 2.
        if !isFirstWave {
            let allocation = initialAmmoPerBattery
            ammo = ammo.map { $0 + allocation }
        }
        waveOpeningAmmo = ammo
        spawned = 0; spawnTimer = 0; recovery = 1.4; lastWaveBatch = -1
        pattern = wave < 2 ? .wide : [.wide,.flank,.cluster,.mirv][(wave-1)%4]
        assault = pattern.rawValue
        combo = 0; lastIntercept = -100
        quota = fixedSessionActive ? MeasurementProtocol.cities.count : max(3,min(55,Int(Double(min(30,6+wave*3))*Double(rules.waveSize)/100)))
        waiting = false
        message = fixedSessionActive ? "MEASUREMENT — 12 TARGETS" : "WAVE \(wave) — \(assault)"
    }
    func select(_ n: Int) { if (0..<3).contains(n) { selected = n } }
    func cycleBattery() { if !fixedSessionActive { selected = (selected + 1) % batteries.count } }
    func redistributeAmmo() {
        guard running && !paused && !waiting && supplyTruck == nil else { return }
        if rules.freeAmmo { message="UNLIMITED AMMUNITION"; return }
        let total=ammo.reduce(0,+)
        guard total > 0 && ammo.max() != ammo.min() else {
            message="AMMUNITION ALREADY BALANCED"
            return
        }
        supplyTruck=SupplyTruck(progress:0,duration:Double(rules.supplyTruckSeconds))
        message="SUPPLY TRUCK DEPLOYED — 3 SECONDS"
        audio.play("truck",enabled:rules.soundEnabled)
    }
    func launchNuclear() {
        let bank=selected
        guard !rules.oneTarget && rules.nuclearEnabled && running && !paused && !waiting &&
            nuclearAvailable.indices.contains(bank) && nuclearAvailable[bank] else { return }
        guard !hostiles.isEmpty else { message="NO INBOUND TARGETS FOR NUCLEAR INTERCEPT";return }
        nuclearAvailable[bank]=false
        let centerward=tan(Double.pi/9) * (ground-0.44)
        let destination=Point2(x:batteries[bank]+(bank == 0 ? centerward : bank == 2 ? -centerward : 0),y:0.44)
        atomicShots.append(AtomicInterceptor(battery:bank,
            point:Point2(x:batteries[bank],y:ground),destination:destination))
        launches.append(LaunchFX(point:Point2(x:batteries[bank],y:ground)))
        message="NUCLEAR INTERCEPTOR — \(bank+1) OF 3"
        audio.play("nuke",enabled:rules.soundEnabled)
    }
    func startFiring(at location: Point2) {
        aim=location
        guard running && !paused && !waiting else { return }
        if !isFiringStream {
            isFiringStream=true
            repeatFireTime=0
            fire(location)  // Zero-delay first shot on mouse down.
        }
    }
    func trackFiring(at location: Point2) { aim=location }
    func stopFiring() { isFiringStream=false;repeatFireTime=0 }
    func fire(_ location: Point2, keyboard: Bool = false) {
        guard running && !paused && !waiting else { return }
        if fixedSessionActive {
            guard hostiles.count == 1, let missile = hostiles.first,
                  let observation = targetObservations[missile.id], !observation.responded else { return }
            // One intentional firing opportunity per target, regardless of input device.
        }
        if rules.playProfile != .arcade && rules.automaticBattery {
            let available = batteries.indices.filter { rules.freeAmmo || ammo[$0] > 0 }
            if let closest = available.min(by: { abs(batteries[$0]-location.x) < abs(batteries[$1]-location.x) }) {
                selected = closest
            }
        }
        guard rules.freeAmmo || ammo[selected] > 0 else {
            // Throttle the dry-fire click during held mouse input.
            if Date().timeIntervalSince(lastEmptySound) >= 0.4 {
                audio.play("empty",enabled:rules.soundEnabled)
                lastEmptySound=Date()
            }
            message="BATTERY \(selected+1) EMPTY — SELECT ANOTHER OR PRESS T"
            return
        }
        var target = Point2(x: max(0.02,min(0.98,location.x)), y: max(0.03,min(0.81,location.y)))
        let launch = Point2(x: batteries[selected],y:ground)
        var corrected = false
        if rules.adapted && rules.aimAssist > 0,
           let nearby = hostiles.min(by: { $0.point.distance(location) < $1.point.distance(location) }),
           nearby.point.distance(location) <= Double(rules.aimAssist)/100 {
            // Approximate lead for the interceptor's travel time, bounded to the normal playing field.
            let flight = launch.distance(nearby.point)/(1.23*Double(max(1,rules.interceptorSpeed))/100)
            let lead = nearby.point.moved(to:nearby.target,amount:nearby.speed*flight)
            target = Point2(x:max(0.02,min(0.98,lead.x)),y:max(0.03,min(0.81,lead.y)))
            corrected = true
        }
        if !rules.freeAmmo { ammo[selected] -= 1 }
        shotsFired += 1
        let shot = Defense(origin:launch,point:launch,target:target)
        defenses.append(shot)
        if recording, session?.ended == nil {
            inspectSessionSettings()
            shotCorrections[shot.id] = corrected
            session?.shots += 1
            if corrected { session?.correctedShots += 1 }
            if keyboard { session?.keyboardShots += 1 } else { session?.pointerShots += 1 }
            if let nearest = hostiles.min(by: { $0.point.distance(location) < $1.point.distance(location) }) {
                session?.rawDistanceSum += nearest.point.distance(location)
                session?.rawDistanceCount += 1
                // First fired shot in isolated single-target practice, not a measure of cognitive reaction time.
                if rules.oneTarget, hostiles.count == 1, var observation = targetObservations[nearest.id], !observation.responded {
                    session?.responseSum += max(0,gameSeconds-observation.presentedAt)
                    session?.responseCount += 1
                    observation.responded = true
                    targetObservations[nearest.id] = observation
                }
            }
        }
        launches.append(LaunchFX(point:launch))
        battlePulse = max(battlePulse,0.13)
        message = "INTERCEPTOR AWAY"
        audio.play("launch",enabled:rules.soundEnabled)
    }
    func togglePause() {
        guard running && !waiting else { return }
        paused.toggle()
        if paused { stopFiring(); if fixedSessionActive { let count = (session?.pauseCount ?? 0) + 1; session?.pauseCount = count } }
        message = paused ? "PAUSED" : "DEFEND THE CITIES"
    }
    func key(_ input: String) {
        if rules.playProfile != .arcade && rules.inputDevice == .keyboard {
            let step = Double(rules.keyboardCursorStep) / 100
            switch input {
            case "\u{F700}": aim.y = max(0.03, aim.y-step); return
            case "\u{F701}": aim.y = min(0.81, aim.y+step); return
            case "\u{F702}": aim.x = max(0.02, aim.x-step); return
            case "\u{F703}": aim.x = min(0.98, aim.x+step); return
            default: break
            }
        }
        switch input.lowercased() {
        case "\r", "\n":
            if !running || gameOver { start() }
            else if waiting { wave += 1; nextWave() }
        case "t": redistributeAmmo()
        case "n": launchNuclear()
        case "p": togglePause()
        case "r": start()
        case " ": fire(aim,keyboard:true)
        default: break
        }
    }
    func tick(_ now: Date) {
        defer { lastTick = now }
        guard let lastTick else { return }
        let dt = max(0,min(0.05,now.timeIntervalSince(lastTick)))
        if !paused {
            for i in nuclear.indices { nuclear[i].age += dt }
            nuclear.removeAll { $0.age >= 2.6 }
        }
        guard running && !paused && !waiting else { return }
        gameSeconds += dt
        inspectSessionSettings()
        meteorFlash=max(0,meteorFlash-dt*2.6)
        for i in meteorBreakups.indices { meteorBreakups[i].age += dt }
        meteorBreakups.removeAll { $0.age > 1.7 }
        if meteorSpawned < meteorQuota && gameSeconds >= nextMeteorTime {
            spawnMeteor()
            meteorSpawned += 1
            nextMeteorTime=gameSeconds+Double.random(in:7.5...11.5)*100/Double(max(25,rules.meteorFrequency))
        }
        if isFiringStream && (rules.playProfile == .arcade || !rules.singleClickFire) {
            repeatFireTime += dt
            while repeatFireTime >= streamInterval {
                repeatFireTime -= streamInterval
                if rules.freeAmmo || ammo[selected] > 0 || (rules.playProfile != .arcade && rules.automaticBattery && ammo.contains(where: { $0 > 0 })) { fire(aim) }
                else { fire(aim); stopFiring(); break }
            }
        }
        screenShake = max(0,screenShake-dt*1.25)
        for i in bomberExplosions.indices { bomberExplosions[i].age += dt }
        bomberExplosions.removeAll { $0.age > 1.4 }
        for i in atomicBursts.indices { atomicBursts[i].age += dt }
        atomicBursts.removeAll { $0.age > 1.45 }
        if supplyTruck != nil {
            supplyTruck!.progress = min(1,supplyTruck!.progress + dt/supplyTruck!.duration)
            if supplyTruck!.progress >= 1 {
                // Redistribute exactly the rounds that REMAIN at arrival.
                let rounds=ammo.reduce(0,+)
                let each=rounds/3
                let extra=rounds%3
                for bank in 0..<3 { ammo[bank]=each+(bank<extra ? 1 : 0) }
                supplyTruck=nil
                message="AMMUNITION REDISTRIBUTED — \(rounds) ROUNDS"
                audio.play("truck",enabled:rules.soundEnabled)
            }
        }
        var detonated: [AtomicInterceptor] = []
        for i in atomicShots.indices {
            atomicShots[i].age += dt
            atomicShots[i].point=atomicShots[i].point.moved(to:atomicShots[i].destination,amount:0.80*dt)
            if atomicShots[i].point.distance(atomicShots[i].destination) < 0.00001 {
                detonated.append(atomicShots[i])
            }
        }
        atomicShots.removeAll { shot in detonated.contains { $0.id == shot.id } }
        for shot in detonated {
            // Destructively select nearest third of current inbound missiles;
            // no invulnerability and no new rounds manufactured.
            let quota=(hostiles.count+2)/3
            let targets=hostiles.sorted {
                $0.point.distance(shot.destination) < $1.point.distance(shot.destination)
            }.prefix(quota)
            let ids=Set(targets.map(\.id))
            for id in ids { resolveTarget(id,intercepted:true,nuclear:true) }
            hostiles.removeAll { ids.contains($0.id) }
            score += quota*45
            totalIntercepts += quota
            atomicBursts.append(AtomicDetonation(point:shot.destination,intercepted:quota))
            battlePulse=max(battlePulse,0.45)
            screenShake=max(screenShake,0.55)
            message="NUCLEAR INTERCEPT — \(quota) THREATS NEUTRALIZED"
            audio.play("airburst",enabled:rules.soundEnabled)
        }
        if !rules.oneTarget && rules.bomberEnabled && wave >= rules.bomberFirstWave && gameSeconds >= nextBomberTime && bomber == nil {
            let direction=Bool.random() ? 1.0 : -1.0
            bomber=StealthBomber(point:Point2(x:direction > 0 ? -0.07 : 1.07,
                y:Double.random(in:0.20...0.37)),direction:direction,
                speed:min(0.32,(0.115+Double(wave)*0.008)*Double(rules.bomberSpeed)/100))
            nextBomberTime=gameSeconds+Double.random(in:14...22)*100/Double(max(25,rules.bomberFrequency))
            message="STEALTH BOMBER INBOUND"
            audio.play("bomber",enabled:rules.soundEnabled)
        }
        if bomber != nil {
            bomber!.point.x += bomber!.direction*bomber!.speed*dt
            bomber!.dropCooldown = max(0,bomber!.dropCooldown-dt)
            // Arcade-scale ballistic release: carry the aircraft's forward
            // velocity, then accelerate downward under constant gravity.
            // The bomber drops BEFORE reaching the city, at the point that
            // predicts the bomb's future horizontal impact at ground level.
            let gravity=0.30
            let initialVerticalVelocity = -0.038
            let altitude=max(0,ground-bomber!.point.y)
            let flightTime=(-initialVerticalVelocity +
                sqrt(initialVerticalVelocity*initialVerticalVelocity+2*gravity*altitude))/gravity
            let forwardVelocity=bomber!.direction*bomber!.speed*0.92
            let expectedImpactX=bomber!.point.x+forwardVelocity*flightTime
            let launched=bomber!.releasedCities ?? []
            let candidates=cityLocations.indices.filter { cities[$0] && !launched.contains($0) }
            if bomber!.dropCooldown <= 0,
               let city=candidates.min(by: {
                   abs(cityLocations[$0]-expectedImpactX) < abs(cityLocations[$1]-expectedImpactX)
               }),
               abs(cityLocations[city]-expectedImpactX) <= 0.025 {
                let release=Point2(x:bomber!.point.x,y:bomber!.point.y+0.025)
                fallingBombs.append(FallingBomb(point:release,origin:release,
                    velocityX:forwardVelocity,velocityY:initialVerticalVelocity,targetCity:city))
                bomber!.releasedCities=(bomber!.releasedCities ?? [])+[city]
                bomber!.dropCooldown=0.78
                message="BOMBS AWAY — CITY \(city+1)"
                audio.play("bomber",enabled:rules.soundEnabled)
            }
            if bomber!.point.x < -0.14 || bomber!.point.x > 1.14 { bomber=nil }
        }
        // Integrate independent bomb trajectories continuously. Normal
        // interceptor explosions destroy bombs before they hit the ground.
        var survivingBombs: [FallingBomb] = []
        for var bomb in fallingBombs {
            bomb.elapsed += dt
            bomb.point.x += bomb.velocityX*dt
            bomb.velocityY += 0.30*dt
            bomb.point.y += bomb.velocityY*dt
            if bomb.point.y >= ground {
                if cities.indices.contains(bomb.targetCity) && cities[bomb.targetCity] {
                    if rules.safeCities {
                        message="TARGET MISSED — CITY PROTECTED"
                    } else {
                        cities[bomb.targetCity]=false
                        nuclear.append(NuclearFX(point:Point2(x:cityLocations[bomb.targetCity],y:ground)))
                        audio.play("city",enabled:rules.soundEnabled)
                        combo=0
                        battlePulse=max(battlePulse,0.75)
                        message="BOMBER STRIKE — CITY \(bomb.targetCity+1) LOST"
                    }
                }
                impacts.append(ImpactFX(point:bomb.point,danger:true,points:0))
            } else if let hitBlast=bursts.first(where: {
                !$0.hostile && $0.radius > 0 && $0.point.distance(bomb.point) <= $0.radius
            }) {
                confirmHit(for:hitBlast.id)
                score += 50
                totalIntercepts += 1
                impacts.append(ImpactFX(point:bomb.point,danger:false,points:50))
                audio.play("hit",enabled:rules.soundEnabled)
            } else {
                survivingBombs.append(bomb)
            }
        }
        fallingBombs=survivingBombs
        if tripleBonus != nil {
            tripleBonus!.age += dt
            if tripleBonus!.age >= 1.65 { tripleBonus = nil }
        }
        if criticalThreatCount > 0 && gameSeconds-lastAlertTone >= 1.25 {
            lastAlertTone=gameSeconds
            audio.play("alert",enabled:rules.soundEnabled)
        }
        battlePulse = max(0,battlePulse-dt*2.3)
        for i in launches.indices { launches[i].age += dt }
        launches.removeAll { $0.age >= 0.28 }
        for i in impacts.indices { impacts[i].age += dt }
        impacts.removeAll { $0.age >= 0.85 }
        if gameSeconds-lastIntercept > 2.4 { combo = 0 }
        // Recovery pauses new arrivals, not the combat simulation.
        if recovery > 0 { recovery = max(0,recovery-dt) }
        if recovery == 0 && spawned > 0 && spawned.isMultiple(of:6) && lastWaveBatch != spawned {
            lastWaveBatch = spawned
            recovery = 1.2
            message = "NEXT FORMATION INBOUND"
        }
        if recovery == 0 { if !fixedSessionActive || (hostiles.isEmpty && defenses.isEmpty && !bursts.contains(where: { !$0.hostile })) { spawnTimer += dt } }
        let interval = max(0.24,difficulty.interval * pow(0.94,Double(wave-1)) * 100/Double(max(25,rules.missileSpawnRate)))
        if recovery == 0 && spawned < quota && spawnTimer >= interval && hostiles.count < (rules.oneTarget ? 1 : (difficulty == .ace ? 10 : 8)) && (!rules.oneTarget || (defenses.isEmpty && !bursts.contains(where: { !$0.hostile }))) {
            spawnTimer -= interval
            spawnEnemy()
            spawned += 1
            if fixedSessionActive { spawnTimer = 0; aim = Point2(x:0.5,y:0.4) }
        }
        var children: [Hostile] = []
        for i in hostiles.indices {
            hostiles[i].point = hostiles[i].point.moved(to:hostiles[i].target,amount:hostiles[i].speed*dt)
            if !rules.oneTarget && hostiles[i].splits && !hostiles[i].hasSplit && hostiles[i].point.y > 0.38 {
                hostiles[i].hasSplit = true
                let origin = hostiles[i].point
                for offset in [-0.11,0.11] {
                    children.append(Hostile(origin:origin,point:origin,
                        target:Point2(x:max(0.05,min(0.95,hostiles[i].target.x+offset)),y:ground),
                        speed:hostiles[i].speed*1.12,splits:false))
                }
            }
        }
        hostiles.append(contentsOf:children)
        for i in defenses.indices {
            defenses[i].point = defenses[i].point.moved(to:defenses[i].target,amount:1.23*dt*Double(rules.interceptorSpeed)/100)
        }
        let arriving = defenses.filter { $0.point.distance($0.target) < 0.00001 }
        for shot in arriving {
            if let corrected = shotCorrections.removeValue(forKey:shot.id) {
                let burst = Burst(point:shot.target,maxRadius:0.108*Double(rules.explosionRadius)/100,hostile:false)
                shotCorrections[burst.id] = corrected
                bursts.append(burst)
            } else {
                bursts.append(Burst(point:shot.target,maxRadius:0.108*Double(rules.explosionRadius)/100,hostile:false))
            }
        }
        defenses.removeAll { $0.point.distance($0.target) < 0.00001 }
        for i in bursts.indices { bursts[i].age += dt }
        for burst in bursts where !burst.hostile && burst.age >= 1.05 {
            if burst.hitConfirmed != true { shotsMissed += 1; resolveShot(burst.id,hit:false) }
        }
        bursts.removeAll { $0.age >= 1.05 }
        // Meteor armor: three DISTINCT interceptor blasts must connect.
        // A single expanding ring cannot consume all three hit points.
        var activeMeteors: [Meteor] = []
        for var meteor in meteors {
            meteor.point=meteor.point.moved(to:meteor.target,amount:meteor.speed*dt)
            meteor.rotation += dt*0.65
            let touching=bursts.filter { !$0.hostile && $0.radius > 0 &&
                meteor.point.distance($0.point) <= $0.radius+0.021 }
            let newHits=touching.filter { !meteor.hitBursts.contains($0.id) }
            if !newHits.isEmpty {
                // Cap each frame at remaining hit points, counting unique blasts.
                for blast in newHits.prefix(meteor.health) {
                    confirmHit(for: blast.id)
                    meteor.hitBursts.append(blast.id)
                    meteor.health -= 1
                    score += 70
                    impacts.append(ImpactFX(point:meteor.point,danger:false,points:70))
                }
                audio.play(meteor.health == 0 ? "meteor" : "crack",enabled:rules.soundEnabled)
                if meteor.health > 0 {
                    message="METEOR ARMOR  \(meteor.health)/\(rules.meteorHealth)"
                }
            }
            if meteor.health <= 0 {
                breakMeteor(meteor)
            } else if meteor.point.y >= ground {
                // Intact meteor hitting the ground takes one surviving city.
                if let city=cityLocations.indices.min(by: {
                    abs(cityLocations[$0]-meteor.target.x) < abs(cityLocations[$1]-meteor.target.x)
                }), cities[city] {
                    if !rules.safeCities {
                        cities[city]=false
                        nuclear.append(NuclearFX(point:Point2(x:cityLocations[city],y:ground)))
                        audio.play("city",enabled:rules.soundEnabled)
                    }
                }
                screenShake=max(screenShake,0.8)
                meteorFlash=max(meteorFlash,0.50)
                message="METEOR IMPACT"
            } else {
                activeMeteors.append(meteor)
            }
        }
        meteors=activeMeteors
        if let aircraft=bomber, let hitBlast=bursts.first(where: {
            !$0.hostile && $0.radius > 0 && $0.point.distance(aircraft.point) < $0.radius+0.045
        }) {
            confirmHit(for:hitBlast.id)
            bomber=nil
            bomberExplosions.append(BomberExplosion(point:aircraft.point))
            screenShake=max(screenShake,0.95)
            battlePulse=max(battlePulse,0.55)
            score += 450
            message="BOMBER DESTROYED  +450"
            audio.play("airburst",enabled:rules.soundEnabled)
        }
        var removed = Set<UUID>()
        // A defensive explosion may destroy any number of missiles: chain reaction scoring.
        var kills: [Hostile] = []
        var blastBonuses: [(count:Int, points:Int)] = []
        // Credit each missile to precisely ONE active interceptor blast, not
        // to other simultaneous kills or a shockwave from a destroyed missile.
        for missile in hostiles {
            if let index = bursts.firstIndex(where: {
                !$0.hostile && $0.radius > 0 &&
                !(missile.ignoredInitialBursts ?? []).contains($0.id) &&
                missile.point.distance($0.point) <= $0.radius
            }) {
                removed.insert(missile.id)
                kills.append(missile)
                resolveTarget(missile.id,intercepted:true)
                confirmHit(for:bursts[index].id)
                bursts[index].interceptionCount = (bursts[index].interceptionCount ?? 0) + 1
                let count = bursts[index].interceptionCount ?? 0
                if count == 3 {
                    // Once per interceptor blast upon the third incoming missile.
                    blastBonuses.append((count,rules.multiKillBonus))
                } else if count > 3 {
                    // Modest extra reward for each additional intercept.
                    blastBonuses.append((count,100))
                }
                bursts.append(Burst(point:missile.point,maxRadius:0.032,hostile:true))
            } else if missile.point.y >= ground-0.00001 {
                removed.insert(missile.id)
                resolveTarget(missile.id,intercepted:false)
                if let hit = cityLocations.indices.min(by: {
                    abs(cityLocations[$0]-missile.target.x) < abs(cityLocations[$1]-missile.target.x)
                }), abs(cityLocations[hit]-missile.target.x) < 0.09, cities[hit] {
                    if rules.safeCities {
                        message = "TARGET MISSED — CITY PROTECTED"
                    } else {
                        cities[hit] = false
                        nuclear.append(NuclearFX(point:Point2(x:cityLocations[hit],y:ground)))
                        audio.play("city",enabled:rules.soundEnabled)
                        combo = 0
                        message = "CITY LOST — \(alive) REMAINING"
                    }
                }
                impacts.append(ImpactFX(point:missile.point,danger:true,points:0))
                battlePulse = max(battlePulse,0.63)
                hitStreak = 0
                bursts.append(Burst(point:missile.point,maxRadius:0.045,hostile:true))
            }
        }
        if !kills.isEmpty {
            combo = gameSeconds-lastIntercept < 2.4 ? combo+kills.count : kills.count
            bestCombo = max(combo,bestCombo)
            totalIntercepts += kills.count
            hitStreak += kills.count
            battlePulse = max(battlePulse,min(0.40,0.12 + Double(kills.count)*0.08))
            lastIntercept = gameSeconds
            for (i,missile) in kills.enumerated() {
                let points = (missile.splits ? 50 : 25)*min(4,1+(combo-kills.count+i)/3)
                score += points
                impacts.append(ImpactFX(point:missile.point,danger:false,points:points))
            }
            audio.play(kills.count >= 2 ? "chain" : "hit",enabled:rules.soundEnabled)
            message = kills.count >= 3 ? "CHAIN REACTION ×\(kills.count) — COMBO \(combo)" :
                kills.count == 2 ? "DOUBLE INTERCEPT — COMBO \(combo)" : "INTERCEPT CONFIRMED"
        }
        if !blastBonuses.isEmpty {
            let bonus = blastBonuses.reduce(0) { $0 + $1.points }
            let count = blastBonuses.map(\.count).max() ?? 3
            score += bonus
            tripleBonus = TripleBonusFX(count:count,points:bonus)
            battlePulse = max(battlePulse,0.35)
            audio.play("triple",enabled:rules.soundEnabled)
            message = "MULTI-INTERCEPT ×\(count)  +\(bonus) BONUS"
        }
        hostiles.removeAll { removed.contains($0.id) }
        if alive == 0 {
            running = false; gameOver = true
            message = "GAME OVER — SCORE \(score)"
            if recording { _ = finishSession("Game over") }
        } else if spawned >= quota && meteorSpawned >= meteorQuota && meteors.isEmpty && hostiles.isEmpty && fallingBombs.isEmpty && defenses.isEmpty && bomber == nil && atomicShots.isEmpty && (!fixedSessionActive || !bursts.contains(where: { !$0.hostile })) {
            if fixedSessionActive {
                let completed = session?.targetsResolved == MeasurementProtocol.cities.count
                session?.protocolCompleted = completed
                running = false; waiting = false; stopFiring()
                _ = finishSession("Fixed measurement completed")
                return
            }
            waiting = true
            let bonus = alive*100 + ammo.reduce(0,+)*5 + bestCombo*20
            score += bonus
            audio.play("wave",enabled:rules.soundEnabled)
            message = "WAVE \(wave) CLEARED +\(bonus) — RETURN FOR NEXT WAVE"
        }
    }
    func saveBattle() -> Bool {
        guard !fixedSessionActive, running || waiting else { return false }
        let battle=SavedBattle(name:"Wave \(wave) • Score \(score)",rules:rules,mode:mode,difficulty:difficulty,
            hostiles:hostiles,defenses:defenses,bursts:bursts,cities:cities,ammo:ammo,
            waveOpeningAmmo:waveOpeningAmmo,selected:selected,
            score:score,wave:wave,running:running,waiting:waiting,gameOver:gameOver,
            combo:combo,bestCombo:bestCombo,totalIntercepts:totalIntercepts,spawned:spawned,
            spawnTimer:spawnTimer,quota:quota,pattern:pattern,lastWaveBatch:lastWaveBatch,
            recovery:recovery,gameSeconds:gameSeconds,lastIntercept:lastIntercept,
            nuclearAvailable:nuclearAvailable,atomicShots:atomicShots,
            supplyTruck:supplyTruck,bomber:bomber,nextBomberTime:nextBomberTime,
            fallingBombs:fallingBombs,timeOfDay:timeOfDay,scenerySeed:scenerySeed,
            meteors:meteors,meteorQuota:meteorQuota,meteorSpawned:meteorSpawned,
            nextMeteorTime:nextMeteorTime,
            shotsFired:shotsFired,shotsHit:shotsHit,shotsMissed:shotsMissed)
        BattleStore.insert(battle)
        message="GAME SAVED — WAVE \(wave)"
        return true
    }
    func restore(_ b: SavedBattle) {
        guard finishSession("Saved battle loaded") else { return }
        selectedPlayer = nil
        rules=b.rules;mode=b.mode;difficulty=b.difficulty
        recordToBeat=highScore
        hostiles=b.hostiles;defenses=b.defenses;bursts=b.bursts
        cities=b.cities;ammo=b.ammo;waveOpeningAmmo=b.waveOpeningAmmo ?? b.ammo
        selected=b.selected;score=b.score;wave=b.wave
        shotsFired=b.shotsFired ?? 0
        shotsHit=b.shotsHit ?? 0
        shotsMissed=b.shotsMissed ?? 0
        running=b.running;waiting=b.waiting;gameOver=b.gameOver
        combo=b.combo;bestCombo=b.bestCombo;totalIntercepts=b.totalIntercepts
        spawned=b.spawned;spawnTimer=b.spawnTimer;quota=b.quota
        pattern=b.pattern;assault=b.pattern.rawValue
        lastWaveBatch=b.lastWaveBatch;recovery=b.recovery
        gameSeconds=b.gameSeconds;lastIntercept=b.lastIntercept
        timeOfDay=b.timeOfDay ?? 21
        scenerySeed=b.scenerySeed ?? 1307
        meteors=b.meteors ?? []
        meteorQuota=b.meteorQuota ?? 0
        meteorSpawned=b.meteorSpawned ?? meteorQuota
        nextMeteorTime=b.nextMeteorTime ?? (gameSeconds+7)
        meteorBreakups=[];meteorFlash=0
        nuclearAvailable=b.nuclearAvailable ?? [true,true,true]
        atomicShots=b.atomicShots ?? []
        supplyTruck=b.supplyTruck
        bomber=b.bomber
        fallingBombs=b.fallingBombs ?? []
        nextBomberTime=b.nextBomberTime ?? (gameSeconds+15)
        bomberExplosions=[];atomicBursts=[];screenShake=0
        impacts=[];launches=[];nuclear=[];tripleBonus=nil;lastAlertTone = -100
        battlePulse=0;hitStreak=0
        lastTick=nil;paused=true;stopFiring()
        message="RESTORED — PRESS P TO CONTINUE"
    }
    private func spawnMeteor() {
        let city=cityLocations.indices.filter { cities[$0] }.randomElement()
        guard let city else { return }
        let start=Point2(x:Double.random(in:0.16...0.84),y:-0.04)
        let speed=min(0.071,0.040+Double(max(0,wave-3))*0.0012)
        meteors.append(Meteor(point:start,target:Point2(x:cityLocations[city],y:ground),
                              speed:speed*Double(rules.meteorSpeed)/100,health:rules.meteorHealth))
        message="METEOR INBOUND — THREE HITS REQUIRED"
    }
    private func breakMeteor(_ meteor: Meteor) {
        meteorBreakups.append(MeteorBreakup(point:meteor.point))
        screenShake=max(screenShake,1.0)
        meteorFlash=rules.reducedFlash ? 0.17 : 0.87
        battlePulse=max(battlePulse,0.65)
        score += 200
        message="METEOR SHATTERED  +200 — FRAGMENTS INBOUND"
        audio.play("airburst",enabled:rules.soundEnabled)
        // Four distinct, interceptable fragments diverge toward surviving cities.
        let fragments=max(1,rules.meteorFragments)
        for i in 0..<fragments {
            let offset=(Double(i)-Double(fragments-1)/2)*0.105
            let aim=Point2(x:max(0.04,min(0.96,meteor.target.x+offset)),y:ground)
            hostiles.append(Hostile(origin:meteor.point,point:meteor.point,
                target:aim,speed:min(0.19,meteor.speed*2.4),
                splits:false,hasSplit:false,meteorFragment:true,
                ignoredInitialBursts:bursts.filter { !$0.hostile }.map(\.id)))
        }
    }
    private func spawnEnemy() {
        if fixedSessionActive {
            let city = MeasurementProtocol.cities[spawned % MeasurementProtocol.cities.count]
            let origin = Point2(x:cityLocations[city],y:0.02)
            let missile = Hostile(origin:origin,point:origin,target:Point2(x:origin.x,y:ground),
                                  speed:0.084*0.70,splits:false)
            hostiles.append(missile); registerTarget(missile)
            message = "MEASUREMENT TARGET \(spawned+1) / \(MeasurementProtocol.cities.count)"
            return
        }
        let targets = cityLocations.indices.filter { cities[$0] }
        let zone = rules.adapted ? rules.targetZone.range(for: spawned) : TargetZone.all.range(for: spawned)
        let zoned = rules.adapted && rules.targetZone != .all
        let candidates = zoned ? targets.filter { zone.contains(cityLocations[$0]) } : targets
        // Keep zoned practice in its region even if all cities there have been destroyed.
        let eligible = candidates.isEmpty && zoned ? cityLocations.indices.filter { zone.contains(cityLocations[$0]) } : candidates
        guard !eligible.isEmpty else { return }
        let predictable = rules.adapted && rules.predictableTargets
        let i = predictable ? eligible[spawned % eligible.count] : eligible.randomElement()!
        let originX: Double
        if zoned || predictable {
            let bounds = zoned ? zone : 0.04...0.96
            originX = predictable ? cityLocations[i] : Double.random(in:bounds)
        } else { switch pattern {
        case .wide: originX = Double.random(in:0.04...0.96)
        case .flank: originX = Double.random(in:0.03...0.19) + (spawned.isMultiple(of:2) ? 0 : 0.78)
        case .cluster: originX = Double.random(in:0.35...0.65)
        case .mirv: originX = Double.random(in:0.12...0.88)
        } }
        let origin = Point2(x:originX,y:0.02)
        // Higher waves increase BOTH speed and variability per spawned missile;
        // the upper bound limits impossible late-wave reaction times.
        let variance=min(0.43,0.10+Double(max(0,wave-1))*0.025)
        let progression=min(1.90,1.0+Double(max(0,wave-1))*0.045)
        let randomSpeed=predictable ? 1.0 : Double.random(in:(1.0-variance)...(1.0+variance))
        let missile = Hostile(origin:origin,point:origin,
            target:Point2(x:cityLocations[i],y:ground),
            speed:min(0.32,0.084*progression*difficulty.multiplier*Double(rules.missileSpeed)/100*randomSpeed),
            splits:!rules.oneTarget && !predictable && !zoned && rules.mirvEnabled && wave >= 3 && (pattern == .mirv ? spawned.isMultiple(of:3) :
                Int.random(in:0..<100) < min(28,6+wave*2)))
        hostiles.append(missile)
        registerTarget(missile)
    }
}

// Custom configurations are independent of in-progress battle snapshots.
// Stored locally with Codable so every editable GameRules field is retained.
private struct BarragePreset: Codable, Identifiable {
    var id = UUID()
    var name: String
    var savedAt = Date()
    var rules: GameRules
    var mode: VisualMode
    var difficulty: Difficulty
}
@MainActor
private enum BarragePresetStore {
    private static let key = "VectorBarrage.customPresets.v1"
    static func all() -> [BarragePreset] {
        guard let data=UserDefaults.standard.data(forKey:key),
              let result=try? JSONDecoder().decode([BarragePreset].self,from:data) else { return [] }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func save(_ preset: BarragePreset) {
        var list=all()
        if let existing=list.firstIndex(where: {
            $0.name.compare(preset.name,options:[.caseInsensitive,.diacriticInsensitive]) == .orderedSame
        }) {
            list[existing]=BarragePreset(id:list[existing].id,name:preset.name,
                                        savedAt:Date(),rules:preset.rules,
                                        mode:preset.mode,difficulty:preset.difficulty)
        } else {
            list.append(preset)
        }
        if let bytes=try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(bytes,forKey:key)
        }
    }
    static func delete(_ id: UUID) {
        let updated=all().filter { $0.id != id }
        if let bytes=try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(bytes,forKey:key)
        }
    }
}

// Identifying information is deliberately separate from GameRules and saved battles.
// The login Keychain is local to the macOS user; no sync or cloud service is used.
private enum PlayerAgeBand: String, Codable, CaseIterable, Identifiable {
    case unspecified = "Not specified", preschool = "3–5", child = "6–8", olderChild = "9–12"
    case teen = "13–17", adult = "18–64", olderAdult = "65–79", oldestAdult = "80+"
    var id: String { rawValue }
    var guidance: String {
        switch self {
        case .preschool: return "Consider short, demonstrated activities and large, simple controls."
        case .child, .olderChild: return "Offer age-appropriate instructions and choices; adjust motor demands independently."
        case .teen, .adult, .olderAdult, .oldestAdult: return "Preserve authentic arcade presentation unless the player prefers otherwise."
        case .unspecified: return "Choose presentation and difficulty based on preference and actual abilities."
        }
    }
}

private enum PlayerNeed: String, Codable, CaseIterable, Identifiable {
    case autism = "Autism spectrum", aac = "Nonspeaking / AAC", attention = "ADHD / attention"
    case cerebralPalsy = "Cerebral palsy", down = "Down syndrome", developmental = "Developmental delay"
    case coordination = "Motor coordination / dyspraxia", stroke = "Stroke rehabilitation"
    case brainInjury = "Brain injury", tremor = "Parkinson’s / tremor", ms = "Multiple sclerosis"
    case cognition = "Cognitive accessibility", vision = "Low vision", hearing = "Hearing accessibility"
    case arthritis = "Arthritis / reduced grip", sensory = "Sensory accessibility"
    case limitedMovement = "Limited movement / one-handed access"
    var id: String { rawValue }
    var guidance: String {
        switch self {
        case .autism, .sensory: return "Try a predictable, quiet battlefield and reduced effects if preferred."
        case .aac: return "Use the player’s established access method; speech is not required."
        case .attention, .brainInjury, .cognition: return "Consider fewer simultaneous targets and short practice blocks."
        case .down, .developmental: return "Offer demonstrations and adjustable pacing, without assuming ability."
        case .cerebralPalsy, .coordination, .stroke, .tremor, .ms, .arthritis, .limitedMovement: return "Evaluate pointer or keyboard access, automatic battery selection and larger interception areas."
        case .vision: return "Try high-contrast Classic graphics and a suitable accessible pointer or keyboard."
        case .hearing: return "Use visual feedback; sound is optional."
        }
    }
    var devices: [InputDevice] {
        switch self {
        case .aac, .limitedMovement, .cerebralPalsy: return [.switchAccess, .trackball, .joystick, .gaze, .head]
        case .stroke, .coordination, .tremor, .ms, .arthritis: return [.trackball, .mouse, .keyboard, .joystick]
        case .vision: return [.keyboard, .joystick, .gamepad]
        default: return [.mouse, .trackpad, .keyboard]
        }
    }
}

private struct LocalPlayerProfile: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var age: PlayerAgeBand = .unspecified
    var needs: Set<PlayerNeed> = []
    var preferredDevice: InputDevice = .unspecified
    var savedRules: GameRules? = nil
    var sessions: [PlayerSession]? = nil
    var baselineIDs: [UUID]? = nil
    var goals: [PlayerGoal]? = nil
}

private enum GoalMetric: String, Codable, CaseIterable, Identifiable {
    case interception = "Target interception"
    case left = "Left-region interception"
    case center = "Center-region interception"
    case right = "Right-region interception"
    case firstShot = "Mean first-shot delay"
    var id: String { rawValue }
    var unit: String { self == .firstShot ? "s" : "%" }
    var lowerIsBetter: Bool { self == .firstShot }
    func value(_ session: PlayerSession) -> Double? {
        guard session.comparable else { return nil }
        if self == .interception { return session.targetRate }
        if self == .firstShot {
            // A mean based on only the quickest responded-to targets is not comparable.
            return session.responseCount == session.targetsPresented && session.targetsPresented == 12 ? session.meanDelay : nil
        }
        let index = self == .left ? 0 : self == .center ? 1 : 2
        guard session.regions.indices.contains(index) else { return nil }
        let region = session.regions[index], total = region.intercepted + region.missed
        guard total == 4 else { return nil }
        return Double(region.intercepted)*100/Double(total)
    }
    func formatted(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format:lowerIsBetter ? "%.2f" : "%.0f",value) + " " + unit
    }
}
private struct PlayerGoal: Codable, Identifiable {
    var id = UUID()
    var title: String
    var metric: GoalMetric
    var baselineID: UUID?
    var target: Double
    var consecutive: Int
    var created = Date()
    var reviewDate: Date?
    var notes: String
    var archived = false
    func baseline(in records: [PlayerSession]) -> PlayerSession? {
        guard let baselineID else { return nil }
        return records.first { $0.id == baselineID && metric.value($0) != nil }
    }
    func followups(in records: [PlayerSession]) -> [PlayerSession] {
        guard let base = baseline(in:records) else { return [] }
        return records.filter { $0.id != base.id && $0.started >= created && $0.started > base.started && $0.comparable && $0.comparisonKey == base.comparisonKey }
            .sorted { $0.started < $1.started }
    }
    func meets(_ value: Double) -> Bool { metric.lowerIsBetter ? value <= target : value >= target }
    func streak(in records: [PlayerSession]) -> Int {
        var count = 0
        for session in followups(in:records).reversed() {
            guard let value = metric.value(session),meets(value) else { break }
            count += 1
        }
        return count
    }
}

private enum LocalPlayerStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.vectorbarrage.game.local-players",
         kSecAttrAccount as String: "profiles-v1",
         kSecAttrSynchronizable as String: false]
    }
    struct StoreError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            "Local Keychain access failed (\(status)). Existing profiles have not been overwritten."
        }
    }
    static func load() throws -> [LocalPlayerProfile] {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else {
            throw StoreError(status: status)
        }
        return try JSONDecoder().decode([LocalPlayerProfile].self, from: data)
    }
    static func save(_ profiles: [LocalPlayerProfile]) throws {
        let data = try JSONEncoder().encode(profiles)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            let inserted = SecItemAdd(q as CFDictionary, nil)
            guard inserted == errSecSuccess else { throw StoreError(status: inserted) }
        } else if status != errSecSuccess {
            throw StoreError(status: status)
        }
    }
}

private struct PlayerProfilePanel: View {
    @Binding var rules: GameRules
    @Binding var mode: VisualMode
    @State private var profiles: [LocalPlayerProfile] = []
    @Binding var selection: UUID?
    var activePlayer: UUID?
    var showHistory: Bool
    var showGoals: Bool
    var showReports: Bool
    @Binding var saveRequest: Int
    @Binding var saveEnabled: Bool
    @Binding var playerStatus: String
    @Binding var playerName: String
    @State private var draft = LocalPlayerProfile()
    @State private var status = ""
    @State private var canWrite = false
    @State private var needsExpanded = false
    @State private var hasLoaded = false
    private var canSave: Bool { canWrite && !cleanName.isEmpty }
    private func publishPlayerState() {
        saveEnabled = canSave
        playerStatus = status
        playerName = cleanName
    }
    @State private var confirmDelete = false

    private var cleanName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var suggestedDevices: String {
        let candidates = Set(draft.needs.flatMap { $0.devices })
        return InputDevice.allCases.filter { candidates.contains($0) }.map { $0.rawValue }.joined(separator: ", ")
    }
    private func reload() {
        do {
            profiles = try LocalPlayerStore.load().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            canWrite = true
            if let id = selection {
                draft = profiles.first(where: { $0.id == id }) ?? LocalPlayerProfile()
                if draft.id != id { selection = nil }
                else if rules.inputDevice == .unspecified { rules.inputDevice = draft.preferredDevice }
            }
            status = ""
        } catch {
            canWrite = false
            status = "Profiles unavailable: \(error.localizedDescription)"
        }
    }
    private func persist() {
        guard canWrite, !cleanName.isEmpty else { return }
        var p = draft
        p.name = String(cleanName.prefix(80))
        p.savedRules = rules
        do {
            // Re-read the current records so a failed read or another open window cannot erase other players.
            var updated = try LocalPlayerStore.load()
            if let index = updated.firstIndex(where: { $0.id == p.id }) { p.sessions = updated[index].sessions; p.baselineIDs = updated[index].baselineIDs; p.goals = updated[index].goals; updated[index] = p }
            else { updated.append(p) }
            try LocalPlayerStore.save(updated)
            profiles = updated.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            draft = p
            selection = p.id
            status = "Player and current game settings saved locally."
        } catch {
            status = error.localizedDescription
        }
    }
    private func remove() {
        guard canWrite, let id = selection, id != activePlayer else { return }
        do {
            let updated = try LocalPlayerStore.load().filter { $0.id != id }
            try LocalPlayerStore.save(updated)
            profiles = updated
            selection = nil
            draft = LocalPlayerProfile()
            status = "Player profile deleted."
        } catch { status = error.localizedDescription }
    }
    private func applySuggestions() {
        rules.inputDevice = draft.preferredDevice
        // Only apply explicit suggestions on request, without changing identity or age into a difficulty score.
        let needs = draft.needs
        if !needs.isDisjoint(with: [.autism, .sensory, .brainInjury]) {
            rules.soundEnabled = false; rules.reducedFlash = true
            rules.sceneryEnabled = false; rules.randomStartHour = false
            rules.steadyEffects = true; rules.predictableTargets = true
        }
        if !needs.isDisjoint(with: [.attention, .brainInjury, .cognition, .developmental, .down]) {
            rules.waveSize = min(rules.waveSize, 50)
            rules.missileSpeed = min(rules.missileSpeed, 60)
            rules.missileSpawnRate = min(rules.missileSpawnRate, 50)
        }
        if !needs.isDisjoint(with: [.cerebralPalsy, .coordination, .stroke, .tremor, .ms, .arthritis, .limitedMovement]) {
            rules.automaticBattery = true; rules.singleClickFire = true
            rules.explosionRadius = max(rules.explosionRadius, 150)
            rules.targetSize = max(rules.targetSize, 150)
        }
        if needs.contains(.vision) { mode = .classic }
        status = "Suggested settings applied. Review and adjust before starting."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Picker("Local player", selection: $selection) {
                    Text("New / unnamed player").tag(Optional<UUID>.none)
                    ForEach(profiles) { p in Text(p.name).tag(Optional(p.id)) }
                }
                Button("New") {
                    selection = nil; draft = LocalPlayerProfile(); status = ""
                }
                Button("Reload", action: reload)
            }
            .onChange(of: selection) { id in
                if let p = profiles.first(where: { $0.id == id }) {
                    if draft.id != p.id {
                        draft = p
                        rules.inputDevice = p.preferredDevice
                    }
                } else if id == nil { draft = LocalPlayerProfile() }
            }
            if !showHistory && !showGoals && !showReports {
            TextField("Name, nickname or patient identifier", text: $draft.name)
                .textFieldStyle(.roundedBorder)
            Picker("Age group (optional)", selection: $draft.age) {
                ForEach(PlayerAgeBand.allCases) { Text($0.rawValue).tag($0) }
            }
            Text(draft.age.guidance).font(.caption).foregroundStyle(.secondary)
            Picker("Preferred input device", selection: $draft.preferredDevice) {
                ForEach(InputDevice.allCases) { Text($0.rawValue).tag($0) }
            }
            .onChange(of:draft.preferredDevice) { device in
                if rules.inputDevice == .unspecified { rules.inputDevice = device }
            }
            DisclosureGroup("Optional conditions and access needs (\(draft.needs.count) selected)",isExpanded:$needsExpanded) {
                LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],alignment:.leading,spacing:9) {
                    ForEach(PlayerNeed.allCases) { need in
                        Toggle(need.rawValue, isOn: Binding(get: { draft.needs.contains(need) },
                            set: { enabled in
                                if enabled { draft.needs.insert(need) } else { draft.needs.remove(need) }
                            })).toggleStyle(.checkbox)
                    }
                }.padding(.vertical,6)
            }
            ForEach(PlayerNeed.allCases.filter { draft.needs.contains($0) }) { need in
                Text(need.guidance).font(.caption).foregroundStyle(.secondary)
            }
            if !suggestedDevices.isEmpty {
                Text("Devices to evaluate: " + suggestedDevices).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Apply Suggestions", action: applySuggestions)
                Button("Load Saved Settings") {
                    if var saved = draft.savedRules {
                        saved.playProfile = rules.playProfile
                        rules = saved
                        status = "Saved player settings loaded. Review before starting."
                    }
                }.disabled(draft.savedRules == nil)
            }
            HStack {
                Button("Delete Player", role: .destructive) { confirmDelete = true }
                    .disabled(!canWrite || selection == nil || selection == activePlayer)
            }
            Text("Use Save Player in the footer to save your profile and the current game settings without starting a game.").font(.caption).foregroundStyle(.secondary)
            } else if showReports {
                if let id = selection, let saved = profiles.first(where: { $0.id == id }) {
                    PlayerReportsPanel(player:saved).id(saved.id)
                } else {
                    Text("Select or save a named player before creating a report.").foregroundStyle(.secondary)
                }
            } else if showGoals {
                if let id = selection, let saved = profiles.first(where: { $0.id == id }) {
                    PlayerGoalsPanel(player:saved,canEdit:canWrite,onSave:{ goal in
                        do {
                            var updated = try LocalPlayerStore.load()
                            guard let index = updated.firstIndex(where: { $0.id == id }) else { return false }
                            var goals = updated[index].goals ?? []
                            if let i = goals.firstIndex(where: { $0.id == goal.id }) { goals[i] = goal }
                            else { goals.append(goal) }
                            updated[index].goals = goals
                            try LocalPlayerStore.save(updated)
                            profiles = updated.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                            // Preserve unsaved profile edits when updating goals.
                            draft.goals = goals
                            status = "Goal saved locally."
                            return true
                        } catch { status = error.localizedDescription; return false }
                    }).id(saved.id)
                } else { Text("Select or save a named player before creating a goal.").foregroundStyle(.secondary) }
            } else {
            if let id = selection, let saved = profiles.first(where: { $0.id == id }) {
                PlayerDashboard(player:saved).id(saved.id)
                PlayerObservationsPanel(player:saved).id(saved.id)
            }
            if let id = selection, let saved = profiles.first(where: { $0.id == id }) {
                DisclosureGroup("Session history (\(saved.sessions?.count ?? 0))") {
                    ForEach((saved.sessions ?? []).sorted { $0.started > $1.started }) { record in
                        VStack(alignment:.leading,spacing:4) {
                            Text(record.started.formatted() + " • " + record.purpose.displayName).font(.headline)
                            if let protocolID = record.protocolID { Text("\(protocolID) • \(record.targetsResolved)/12 resolved • \(record.protocolCompleted == true ? "Completed" : "Incomplete") • \(record.viewportLabel)") }
                            Text("\(record.rules.inputDevice.rawValue) • \(record.deviceModel) • \(record.inputHand) • \(record.rules.playProfile.rawValue)")
                            Text("Active play \(Int(record.seconds)) s • wave \(record.lastWave) • \(record.endReason)")
                            Text("Shots: \(record.hitCount)/\(record.resolved) resolved hit (\(record.accuracyText)); \(record.unresolved) unresolved")
                            Text("Aim corrected: \(record.correctedHits)/\(record.correctedHits+record.correctedMisses) resolved hit; no correction: \(record.uncorrectedHits)/\(record.uncorrectedHits+record.uncorrectedMisses)")
                            Text("Pointer-triggered: \(record.pointerShots); keyboard-triggered: \(record.keyboardShots)")
                            Text("Primary missiles by origin: " + zip(["Left","Center","Right"],record.regions).map { "\($0.0) \($0.1.intercepted)/\($0.1.intercepted+$0.1.missed) resolved (\($0.1.presented) shown)" }.joined(separator:" • "))
                            if record.responseCount > 0 { Text(String(format:"Mean first-shot delay (single-target): %.2f s (n=%d)",record.responseSum/Double(record.responseCount),record.responseCount)) }
                            if record.rawDistanceCount > 0 { Text(String(format:"Mean raw aim distance to nearest missile: %.1f%% normalized units (n=%d)",record.rawDistanceSum*100/Double(record.rawDistanceCount),record.rawDistanceCount)) }
                            if record.nuclearInterceptions > 0 { Text("Nuclear interceptions included in regional outcomes: \(record.nuclearInterceptions)") }
                            if record.changedSettings { Text("Settings changed during play — not directly comparable.").foregroundStyle(.orange) }
                            Text("Start settings: speed \(record.rules.missileSpeed)%, density \(record.rules.waveSize)%, aim assist \(record.rules.aimAssist)%, auto battery \(record.rules.automaticBattery ? "on" : "off") • \(record.build)")
                        }.font(.caption).padding(.vertical,5)
                        Divider()
                    }
                    Text("Descriptive game observations only. Fixed tasks are repeatable game protocols, not validated clinical tests.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let id = selection, let saved = profiles.first(where: { $0.id == id }) {
                DeviceComparisonPanel(records:saved.sessions ?? [])
                PlayerProgressPanel(player:saved, canEdit:canWrite, onBaseline:{ id in
                    do {
                        var updated = try LocalPlayerStore.load()
                        guard let index = updated.firstIndex(where: { $0.id == saved.id }),
                              let record = updated[index].sessions?.first(where: { $0.id == id && $0.comparable }) else { return }
                        let history = updated[index].sessions ?? []
                        var ids = updated[index].baselineIDs ?? []
                        ids.removeAll { existing in history.first(where: { $0.id == existing })?.comparisonKey == record.comparisonKey }
                        ids.append(id)
                        updated[index].baselineIDs = ids
                        try LocalPlayerStore.save(updated)
                        reload()
                        status = "Personal baseline saved."
                    } catch { status = error.localizedDescription }
                })
            }
            if selection == nil { Text("Select a saved player to see session history and progress.").foregroundStyle(.secondary) }
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            Text("Optional local records are stored in the macOS Keychain, separately from saved battles and custom setups. Use a nickname or identifier if preferred. Session history is local and opt-in; clinical reports are not yet implemented. Suggestions are not clinical prescriptions; specialized input devices may require macOS pointer or keyboard emulation.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { if !hasLoaded { reload(); hasLoaded = true }; publishPlayerState() }
        .onChange(of:saveRequest) { _ in if rules.adapted { persist(); publishPlayerState() } }
        .onChange(of:canSave) { _ in publishPlayerState() }
        .onChange(of:cleanName) { _ in publishPlayerState() }
        .onChange(of:status) { _ in publishPlayerState() }
        .confirmationDialog("Delete this local player profile?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct PlayerGoalsPanel: View {
    let player: LocalPlayerProfile
    let canEdit: Bool
    let onSave: (PlayerGoal) -> Bool
    @State private var adding = false
    @State private var title = ""
    @State private var metric: GoalMetric = .interception
    @State private var baselineID: UUID?
    @State private var target = 75.0
    @State private var consecutive = 3
    @State private var hasReviewDate = false
    @State private var reviewDate = Date()
    @State private var notes = ""
    @State private var showArchived = false
    @State private var saveError = ""
    private var records: [PlayerSession] { player.sessions ?? [] }
    private var baselines: [PlayerSession] {
        records.filter { metric.value($0) != nil }.sorted { $0.started > $1.started }
    }
    private var selectedBaseline: PlayerSession? { baselines.first { $0.id == baselineID } }
    private var canSave: Bool {
        canEdit && !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        target.isFinite && (metric.lowerIsBetter ? target > 0 : target >= 0 && target <= 100)
    }
    private func reset() {
        title = ""; metric = .interception; baselineID = nil; target = 75
        consecutive = 3; hasReviewDate = false; reviewDate = Date(); notes = ""; saveError = ""
    }
    private func baselineLabel(_ record: PlayerSession, metric: GoalMetric) -> String {
        let date = record.started.formatted(date:.abbreviated,time:.shortened)
        return date + " • " + record.deviceLabel + " • " + metric.formatted(metric.value(record))
    }
    private func goalHeader(_ goal: PlayerGoal, met: Bool, hasFollowup: Bool) -> some View {
        let status: String
        let color: Color
        if goal.archived { status = "Archived"; color = .secondary }
        else if goal.baseline(in:records) == nil { status = "Awaiting baseline"; color = .orange }
        else if met { status = "Criterion met"; color = .green }
        else if !hasFollowup { status = "Awaiting follow-up"; color = .cyan }
        else { status = "In progress"; color = .cyan }
        return HStack {
            Text(goal.title).font(.headline)
            Spacer()
            Text(status).font(.caption.bold()).foregroundStyle(color)
        }
    }
    @ViewBuilder
    private func goalBaseline(_ goal: PlayerGoal) -> some View {
        if let base = goal.baseline(in:records) {
            let setup = "Setup: " + base.deviceLabel + " • " + base.viewportLabel + " • " + (base.protocolID ?? "No protocol")
            let baselineValue = goal.metric.formatted(goal.metric.value(base))
            let baselineDate = base.started.formatted(date:.abbreviated,time:.omitted)
            Text(setup).font(.caption)
            Text("Baseline: " + baselineValue + " · " + baselineDate).font(.caption)
        } else {
            Text("Baseline pending. Complete an eligible fixed measurement, then select it below.").font(.caption).foregroundStyle(Color.orange)
            Menu("Set Baseline") {
                ForEach(records.filter { goal.metric.value($0) != nil }.sorted { $0.started > $1.started }) { row in
                    Button(baselineLabel(row, metric:goal.metric)) {
                        var updated = goal
                        updated.baselineID = row.id
                        saveError = onSave(updated) ? "" : "Could not save baseline. See local storage status."
                    }
                }
            }.disabled(!canEdit || !records.contains(where: { goal.metric.value($0) != nil }))
        }
    }
    @ViewBuilder
    private func goalDetails(_ goal: PlayerGoal) -> some View {
        if let date = goal.reviewDate {
            Text("Review: " + date.formatted(date:.abbreviated,time:.omitted)).font(.caption)
        }
        if !goal.notes.isEmpty { Text(goal.notes).font(.caption) }
        Button(goal.archived ? "Restore Goal" : "Archive Goal") {
            var changed = goal
            changed.archived.toggle()
            _ = onSave(changed)
        }.disabled(!canEdit)
    }
    private func goalCard(_ goal: PlayerGoal) -> some View {
        let sessions: [PlayerSession] = goal.followups(in:records)
        let value: Double? = sessions.last.flatMap { goal.metric.value($0) }
        let streak: Int = goal.streak(in:records)
        let targetLabel: String = goal.metric.rawValue + " • " + (goal.metric.lowerIsBetter ? "At most " : "At least ") + goal.metric.formatted(goal.target)
        let latestLabel: String = "Latest matched follow-up: " + goal.metric.formatted(value) + " • \(sessions.count) follow-up sessions"
        let progress: Double = Double(Swift.min(streak,goal.consecutive))
        let required: Double = Double(Swift.max(1,goal.consecutive))
        return VStack(alignment:.leading,spacing:7) {
            goalHeader(goal,met:streak >= goal.consecutive,hasFollowup:!sessions.isEmpty)
            Text(targetLabel)
            goalBaseline(goal)
            Text(latestLabel).font(.caption)
            ProgressView(value:progress,total:required)
            Text("\(streak) consecutive qualifying sessions; \(goal.consecutive) required.").font(.caption)
            goalDetails(goal)
        }
        .padding(12)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Individual goals").font(.title2.bold())
                Spacer()
                Button("New Goal") { reset(); adding = true }.disabled(!canEdit)
            }
            Text("Create a goal now, then establish a baseline from a completed fixed measurement when ready. These are game-performance objectives, not clinical outcome measures.").font(.caption).foregroundStyle(.secondary)
            if adding {
                VStack(alignment:.leading,spacing:10) {
                    TextField("Goal name",text:$title)
                    Picker("Measure",selection:$metric) {
                        ForEach(GoalMetric.allCases) { Text($0.rawValue).tag($0) }
                    }.onChange(of:metric) { m in baselineID = nil; target = m.lowerIsBetter ? 3 : 75 }
                    Picker("Baseline session",selection:$baselineID) {
                        Text("Set baseline later").tag(Optional<UUID>.none)
                        ForEach(baselines) { row in
                            Text(baselineLabel(row,metric:metric)).tag(Optional(row.id))
                        }
                    }
                    if baselines.isEmpty {
                        Text("No eligible baseline yet. You can still save this goal. For a delay baseline, respond to all 12 targets in a completed fixed measurement.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let base = selectedBaseline {
                        Text("Baseline: " + metric.formatted(metric.value(base)) + " • " + base.viewportLabel).font(.caption)
                    }
                    if metric.lowerIsBetter {
                        Stepper("Target: " + metric.formatted(target),value:$target,in:0.25...20,step:0.25)
                    } else {
                        Stepper("Target: " + metric.formatted(target),value:$target,in:0...100,step:5)
                    }
                    Stepper("Consecutive matched sessions required: \(consecutive)",value:$consecutive,in:1...10)
                    Toggle("Set review date",isOn:$hasReviewDate)
                    if hasReviewDate { DatePicker("Review date",selection:$reviewDate,displayedComponents:.date) }
                    TextField("Optional facilitator notes / real-world objective",text:$notes)
                    HStack {
                        Button("Cancel") { adding = false }
                        Spacer()
                        Button("Save Goal") {
                            guard canSave else { return }
                            let goal = PlayerGoal(title:String(title.trimmingCharacters(in:.whitespacesAndNewlines).prefix(120)),metric:metric,baselineID:selectedBaseline?.id,target:target,consecutive:consecutive,reviewDate:hasReviewDate ? reviewDate : nil,notes:String(notes.prefix(1000)))
                            if onSave(goal) { adding = false; reset() }
                            else { saveError = "Goal could not be saved. Check local storage status and try again." }
                        }.buttonStyle(.borderedProminent).disabled(!canSave)
                    }
                    if !canEdit { Text("Local player storage is unavailable.").font(.caption).foregroundStyle(.orange) }
                    else if title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { Text("Enter a goal name to enable Save Goal.").font(.caption).foregroundStyle(.secondary) }
                }.padding(12).background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
            }
            if !saveError.isEmpty { Text(saveError).font(.caption).foregroundStyle(.orange) }
            Toggle("Show archived goals",isOn:$showArchived)
            let goals = (player.goals ?? []).filter { showArchived || !$0.archived }
            if goals.isEmpty { Text("No goals yet.").foregroundStyle(.secondary) }
            ForEach(goals) { goal in goalCard(goal) }
            Text("Only later completed sessions with the same measurement revision, profile, declared device/model, hand and playing-area dimensions count. Missing measurements break a qualifying streak. Review actual comfort, assistance and functional transfer separately.").font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical,8)
    }
}

// Descriptive, deterministic observations shared with future local report exports.
// Thresholds are reporting heuristics, not clinical cutoffs or age norms.
private struct PerformanceObservation: Identifiable {
    let id: String
    let category: String
    let title: String
    let evidence: String
    let suggestion: String
}
private enum PerformanceObservations {
    static func percent(_ value: Double) -> String { String(format:"%.0f%%",value) }
    static func delta(_ value: Double) -> String { String(format:"%+.1f pp",value) }
    static func analyze(_ player: LocalPlayerProfile, anchor: PlayerSession) -> [PerformanceObservation] {
        guard anchor.comparable else {
            return [PerformanceObservation(id:"not-matched",category:"Measurement limits",title:"Descriptive session only",evidence:"This session does not meet the fixed measurement comparison criteria.",suggestion:"Complete an eligible fixed measurement before drawing longitudinal conclusions.")]
        }
        let history = (player.sessions ?? []).filter { $0.comparable && $0.comparisonKey == anchor.comparisonKey && $0.started <= anchor.started }.sorted { $0.started < $1.started }
        let recent = Array(history.suffix(3))
        guard !recent.isEmpty else { return [] }
        var out: [PerformanceObservation] = []
        let total = recent.reduce(0){$0+$1.targetsResolved}
        let hits = recent.reduce(0){$0+$1.targetsHit}
        let rate = Double(hits)*100/Double(max(1,total))
        let overall = "\(hits)/\(total) targets intercepted (" + percent(rate) + ") across \(recent.count) matched session(s)."
        out.append(PerformanceObservation(id:"overall",category:"Recorded performance",title:"Target interception",evidence:overall,suggestion:"Review alongside player comfort and input setup."))
        if recent.count >= 3 {
            var regional: [(name:String, hits:Int, total:Int, rate:Double)] = []
            for i in 0..<3 {
                let rows = recent.compactMap { $0.regions.indices.contains(i) ? $0.regions[i] : nil }
                let n = rows.reduce(0){$0+$1.intercepted+$1.missed}
                let h = rows.reduce(0){$0+$1.intercepted}
                if n >= 12 && rows.count == recent.count {
                    regional.append((["Left","Center","Right"][i],h,n,Double(h)*100/Double(n)))
                }
            }
            if let best = regional.max(by:{$0.rate<$1.rate}), let worst = regional.min(by:{$0.rate<$1.rate}), regional.count == 3, best.rate-worst.rate >= 25 {
                let evidence = "\(best.name): \(best.hits)/\(best.total) (" + percent(best.rate) + "); \(worst.name): \(worst.hits)/\(worst.total) (" + percent(worst.rate) + ")."
                out.append(PerformanceObservation(id:"region-high",category:"Relative strength",title:best.name+" region performed better",evidence:evidence,suggestion:"Consider using this region for familiarization or successful practice."))
                out.append(PerformanceObservation(id:"region-low",category:"Area to explore",title:worst.name+" region performed less consistently",evidence:evidence,suggestion:"Repeat balanced tasks and review device placement, display, posture and accessibility. This is not evidence of a visual field deficit."))
            } else {
                out.append(PerformanceObservation(id:"region-even",category:"Recorded performance",title:"No large regional contrast flagged",evidence:"Three recent matched sessions reviewed; the reporting rule flags regional gaps of at least 25 percentage points when all regions have sufficient samples.",suggestion:"Review exact regional counts rather than assuming equal ability."))
            }
        } else {
            out.append(PerformanceObservation(id:"sample",category:"Measurement limits",title:"More sessions needed",evidence:"\(recent.count) of 3 matched sessions available for regional and consistency observations.",suggestion:"Repeat under the same setup before interpreting patterns."))
        }
        let base = history.first(where:{(player.baselineIDs ?? []).contains($0.id)}) ?? history.first
        if let base, let baselineRate = base.targetRate, let latestRate = anchor.targetRate, base.id != anchor.id {
            let change = latestRate-baselineRate
            let description = change >= 8.333333 ? "Higher interception than baseline" : change <= -8.333333 ? "Lower interception than baseline" : "Similar interception to baseline"
            let evidence = "\(base.targetsHit)/\(base.targetsResolved) → \(anchor.targetsHit)/\(anchor.targetsResolved) targets; " + delta(change) + "."
            out.append(PerformanceObservation(id:"baseline",category:"Personal progress",title:description,evidence:evidence,suggestion:"Confirm across repeated sessions; one target represents about 8.3 percentage points."))
            if let a = GoalMetric.firstShot.value(base), let b = GoalMetric.firstShot.value(anchor) {
                let evidence = String(format:"Mean first-shot delay %.2f s → %.2f s (%+.2f s); 12 responses in each session.",a,b,b-a)
                out.append(PerformanceObservation(id:"delay",category:"Personal progress",title:"First-shot timing",evidence:evidence,suggestion:"Interpret timing together with accuracy, not as a standalone cognitive reaction-time test."))
            }
        }
        if recent.count >= 3 {
            let values = recent.compactMap{$0.targetRate}
            if let low = values.min(), let high = values.max() {
                out.append(PerformanceObservation(id:"spread",category:"Consistency",title:"Recent session range",evidence:percent(low)+"–"+percent(high)+" across three matched sessions.",suggestion:"Review rest, familiarity and comfort if performance varies."))
            }
        }
        let peers = (player.sessions ?? []).filter {
            $0.comparable && $0.started <= anchor.started && $0.measurementRevision == anchor.measurementRevision &&
            $0.protocolID == anchor.protocolID && $0.rules.playProfile == anchor.rules.playProfile &&
            $0.viewportLabel == anchor.viewportLabel && $0.inputHand == anchor.inputHand && $0.deviceLabel != anchor.deviceLabel
        }
        let groups = Dictionary(grouping:peers,by:{$0.comparisonKey})
        if recent.count >= 3 {
            for key in groups.keys.sorted() {
                guard let group = groups[key], group.count >= 3 else { continue }
                let rows = Array(group.sorted{$0.started<$1.started}.suffix(3))
                guard let other = rows.last else { continue }
                let n = rows.reduce(0){$0+$1.targetsResolved}, h = rows.reduce(0){$0+$1.targetsHit}
                let otherRate = Double(h)*100/Double(max(1,n))
                let evidence = anchor.deviceLabel+": \(hits)/\(total) ("+percent(rate)+"); "+other.deviceLabel+": \(h)/\(n) ("+percent(otherRate)+")."
                out.append(PerformanceObservation(id:"device-"+key,category:"Device comparison",title:"Observed difference: "+delta(otherRate-rate),evidence:evidence,suggestion:"Repeat in alternating order with equivalent physical setup. Device effects are not established by these observations."))
            }
        }
        let goals = (player.goals ?? []).filter{!$0.archived}
        for goal in goals {
            guard let baseline = goal.baseline(in:history), baseline.comparisonKey == anchor.comparisonKey else { continue }
            let streak = goal.streak(in:history)
            out.append(PerformanceObservation(id:"goal-"+goal.id.uuidString,category:"Goal review",title:goal.title,evidence:"\(streak) consecutive qualifying follow-ups; \(goal.consecutive) required.",suggestion:"Review the goal with the player or facilitator; game performance does not establish real-world transfer."))
        }
        return out
    }
}
private struct PlayerObservationsPanel: View {
    let player: LocalPlayerProfile
    @State private var chosen: UUID?
    @State private var expanded = false
    private var sessions: [PlayerSession] { (player.sessions ?? []).sorted{$0.started>$1.started} }
    private var selected: PlayerSession? { sessions.first{$0.id == chosen} ?? sessions.first(where:{$0.comparable}) ?? sessions.first }
    private func observationRow(_ item: PerformanceObservation) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(item.category.uppercased()).font(.caption2.bold()).foregroundStyle(Color.cyan)
            Text(item.title).font(.headline)
            Text(item.evidence).font(.caption)
            Text(item.suggestion).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
         .background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
    }
    var body: some View {
        DisclosureGroup("Performance observations",isExpanded:$expanded) {
            if let anchor = selected {
                Picker("Review through session",selection:Binding(get:{selected?.id},set:{chosen=$0})) {
                    ForEach(sessions) { row in
                        Text(row.started.formatted(date:.abbreviated,time:.shortened)+" • "+row.deviceLabel).tag(Optional(row.id))
                    }
                }
                Text("Rule-based observations for "+anchor.deviceLabel+". Uses up to three recent matched sessions for regional and consistency summaries.").font(.caption).foregroundStyle(.secondary)
                ForEach(PerformanceObservations.analyze(player,anchor:anchor)) { item in observationRow(item) }
                Text("Reporting heuristics only, not validated clinical cutoffs. No diagnosis, age norm, or treatment recommendation is inferred.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Record a session to begin.").foregroundStyle(.secondary)
            }
        }
    }
}

private enum PlayerReportKind: String, CaseIterable, Identifiable {
    case session = "Individual session", progress = "Progress & baselines"
    case devices = "Input device evaluation", goals = "Goal review", comprehensive = "Comprehensive summary"
    var id: String { rawValue }
}
private struct PlayerReportSection: Codable {
    let heading: String
    let lines: [String]
}
private struct PlayerReportDocument: Codable {
    let schema = "VectorBarrage-report-1"
    let title: String
    let generated: Date
    let period: String
    let playerName: String?
    let ageGroup: String?
    let conditions: [String]?
    let reportNotes: String?
    let sections: [PlayerReportSection]
    let sessions: [PlayerSession]
    let goals: [PlayerGoal]
    let limitations: String
}
private enum PlayerReportBuilder {
    static let limitations = "Descriptive game-performance observations, not a diagnosis, validated clinical assessment or evidence of real-world functional improvement. Compare only equivalent measurement conditions. Device familiarity, fatigue, OS settings and physical assistance may affect results. Exports may contain sensitive information even when names are omitted."
    static func date(_ d: Date) -> String { d.formatted(date:.abbreviated,time:.shortened) }
    static func pct(_ n: Int,_ d: Int) -> String {
        d > 0 ? String(format:"%.0f%%",Double(n)*100/Double(d)) : "Not measured"
    }
    static func sessionLines(_ row: PlayerSession) -> [String] {
        var lines: [String] = []
        lines.append(date(row.started) + " | " + row.purpose.displayName + " | " + row.deviceLabel)
        lines.append("Profile: " + row.rules.playProfile.rawValue + " | Build: " + row.build + " | Active play: " + String(format:"%.1f min",row.seconds/60))
        lines.append("Targets intercepted: \(row.targetsHit)/\(row.targetsResolved) resolved (\(pct(row.targetsHit,row.targetsResolved))); \(row.targetsPresented) presented.")
        lines.append("Shots hit: \(row.hitCount)/\(row.resolved) resolved; \(row.unresolved) unresolved; \(row.correctedShots) aim-corrected shots.")
        if let delay = row.meanDelay {
            lines.append(String(format:"Mean first-shot delay: %.2f s (%d response samples).",delay,row.responseCount))
        } else { lines.append("Mean first-shot delay: not measured.") }
        lines.append("Without aim correction: \(row.uncorrectedHits)/\(row.uncorrectedHits+row.uncorrectedMisses) resolved hits. With correction: \(row.correctedHits)/\(row.correctedHits+row.correctedMisses). Other assistance may be active.")
        for i in 0..<min(3,row.regions.count) {
            let region = row.regions[i]
            lines.append(["Left","Center","Right"][i] + ": \(region.intercepted)/\(region.intercepted+region.missed) resolved targets; \(region.presented) presented.")
        }
        lines.append("Protocol: " + (row.protocolID ?? "Unstandardized") + " | Viewport: " + row.viewportLabel + " | Eligible for matched comparison: " + (row.comparable ? "Yes" : "No"))
        lines.append("Aim correction setting: \(row.rules.aimAssist)% | Target size: \(row.rules.targetSize)% | Missile speed: \(row.rules.missileSpeed)% | Auto battery: " + (row.rules.automaticBattery ? "On" : "Off"))
        if row.changedSettings || row.viewportChanged == true { lines.append("Settings or viewport changed during the session.") }
        if !row.notes.isEmpty { lines.append("Session notes: " + row.notes) }
        return lines
    }
    static func build(player: LocalPlayerProfile, rows: [PlayerSession], kind: PlayerReportKind,
                      period: String, includeName: Bool, includeConditions: Bool,
                      includeText: Bool, notes: String) -> PlayerReportDocument {
        // Preserve distinct device groups while removing user-entered device names by default.
        var aliases: [String:String] = [:]
        var sanitized: [PlayerSession] = []
        for var row in rows.sorted(by:{$0.started<$1.started}) {
            if !includeText {
                let model = row.deviceModel.trimmingCharacters(in:.whitespacesAndNewlines)
                if !model.isEmpty {
                    if aliases[model] == nil { aliases[model] = "Model \(aliases.count+1)" }
                    row.deviceModel = aliases[model] ?? ""
                }
                row.notes = ""
            }
            sanitized.append(row)
        }
        let includesGoals = kind == .goals || kind == .comprehensive
        let ids = Set(sanitized.map{$0.id})
        var goals: [PlayerGoal] = []
        if includesGoals {
            for (i,var goal) in (player.goals ?? []).enumerated() {
                if !includeText { goal.title = "Goal \(i+1)"; goal.notes = "" }
                if let base = goal.baselineID, !ids.contains(base) { goal.baselineID = nil }
                goals.append(goal)
            }
        }
        var scoped = player
        scoped.sessions = sanitized
        scoped.goals = goals
        var sections: [PlayerReportSection] = []
        let eligible = sanitized.filter{$0.comparable}
        sections.append(PlayerReportSection(heading:"Report scope",lines:[
            "\(sanitized.count) recorded session(s); \(eligible.count) eligible for fixed-protocol comparisons.",
            "Sessions are filtered by start date. Goal definitions are current; goal progress is evaluated only from selected sessions.",
            includeText ? "User-entered device models, goal names and saved notes included." : "User-entered device models replaced by report-local aliases; goal names and saved notes withheld."
        ]))
        if kind == .progress || kind == .devices || kind == .comprehensive {
            let groups = Dictionary(grouping:eligible,by:{$0.comparisonKey})
            var lines: [String] = []
            for key in groups.keys.sorted() {
                guard let group = groups[key], let first = group.first, let last = group.last else { continue }
                let base = group.first(where:{(player.baselineIDs ?? []).contains($0.id)}) ?? first
                let n = group.reduce(0){$0+$1.targetsResolved}
                let h = group.reduce(0){$0+$1.targetsHit}
                lines.append(last.deviceLabel + " | " + last.rules.playProfile.rawValue + " | " + last.viewportLabel + " | " + last.measurementRevision)
                lines.append("\(group.count) matched session(s), \(h)/\(n) intercepted (\(pct(h,n))).")
                if kind != .devices, let a = base.targetRate, let b = last.targetRate {
                    lines.append("Baseline " + date(base.started) + " to " + date(last.started) + ": " + String(format:"%.0f%% to %.0f%% (%+.1f pp).",a,b,b-a))
                }
            }
            if lines.isEmpty { lines.append("No comparable measurement sessions in this selection.") }
            if kind == .devices { lines.append("Device groups are descriptive, not causal comparisons. Match hand, profile, protocol, viewport, and physical setup before interpreting differences.") }
            sections.append(PlayerReportSection(heading:kind == .devices ? "Device performance groups" : "Matched performance & baselines",lines:lines))
        }
        if kind == .progress || kind == .devices || kind == .comprehensive {
            if let anchor = eligible.last {
                let observations = PerformanceObservations.analyze(scoped,anchor:anchor)
                var lines: [String] = ["Review through " + date(anchor.started) + " • " + anchor.deviceLabel]
                for item in observations {
                    lines.append(item.category + ": " + item.title)
                    lines.append(item.evidence)
                    lines.append(item.suggestion)
                }
                sections.append(PlayerReportSection(heading:"Rule-based observations",lines:lines))
            }
        }
        if includesGoals {
            var lines: [String] = []
            for goal in goals {
                let base = goal.baseline(in:sanitized)
                let followups = goal.followups(in:sanitized)
                let latest = followups.last.flatMap{goal.metric.value($0)}
                let streak = goal.streak(in:sanitized)
                lines.append(goal.title + (goal.archived ? " (archived)" : ""))
                lines.append(goal.metric.rawValue + " | Target: " + (goal.metric.lowerIsBetter ? "at most " : "at least ") + goal.metric.formatted(goal.target))
                lines.append("Baseline: " + goal.metric.formatted(base.flatMap{goal.metric.value($0)}) + " | Latest follow-up: " + goal.metric.formatted(latest))
                lines.append(base == nil ? "Baseline unavailable in selected sessions; no achievement assessment." : "\(streak) consecutive qualifying follow-ups; \(goal.consecutive) required.")
                if let review = goal.reviewDate { lines.append("Review date: " + review.formatted(date:.abbreviated,time:.omitted)) }
                if !goal.notes.isEmpty { lines.append("Saved goal notes: " + goal.notes) }
            }
            if lines.isEmpty { lines.append("No individual goals recorded.") }
            sections.append(PlayerReportSection(heading:"Individual goals",lines:lines))
        }
        if kind == .session || kind == .comprehensive {
            for row in sanitized {
                sections.append(PlayerReportSection(heading:"Session detail",lines:sessionLines(row)))
            }
        } else if !sanitized.isEmpty {
            let lines = sanitized.map { row in
                date(row.started) + " | " + row.deviceLabel + " | \(row.targetsHit)/\(row.targetsResolved) intercepted | " + (row.comparable ? "Matched protocol" : "Descriptive only")
            }
            sections.append(PlayerReportSection(heading:"Session register",lines:lines))
        }
        return PlayerReportDocument(title:kind.rawValue,generated:Date(),period:period,
            playerName:includeName ? player.name : nil,
            ageGroup:includeConditions ? player.age.rawValue : nil,
            conditions:includeConditions ? player.needs.map{$0.rawValue}.sorted() : nil,
            reportNotes:notes.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil : notes,
            sections:sections,sessions:sanitized,goals:goals,limitations:limitations)
    }
}
private enum PlayerReportExport {
    static func csvCell(_ raw: String) -> String {
        let stripped = raw.trimmingCharacters(in:.whitespacesAndNewlines.union(.controlCharacters))
        let risky = stripped.first.map{"=+-@".contains($0)} ?? false
        let value = (risky ? "'" : "") + raw
        return "\"" + value.replacingOccurrences(of:"\"",with:"\"\"") + "\""
    }
    static func csv(_ doc: PlayerReportDocument) -> Data {
        let headers = ["Session start","Purpose","Profile","Device","Model","Hand","Build","Protocol","Comparable","Viewport","Active seconds","Targets presented","Targets resolved","Targets hit","Shots fired","Shots resolved","Shots hit","Aim corrected shots","Corrected hits","Corrected misses","Uncorrected hits","Uncorrected misses","Response samples","Mean first-shot seconds","Left presented","Left resolved","Left hit","Center presented","Center resolved","Center hit","Right presented","Right resolved","Right hit","Settings changed","Viewport changed","Player name","Age group","Conditions","Session notes"]
        var lines = [headers.map(csvCell).joined(separator:",")]
        let iso = ISO8601DateFormatter()
        for row in doc.sessions {
            var cells: [String] = [iso.string(from:row.started),row.purpose.displayName,row.rules.playProfile.rawValue,row.rules.inputDevice.rawValue,row.deviceModel,row.inputHand,row.build,row.protocolID ?? "",String(row.comparable),row.viewportLabel,String(row.seconds)]
            cells += [String(row.targetsPresented),String(row.targetsResolved),String(row.targetsHit),String(row.shots),String(row.resolved),String(row.hitCount),String(row.correctedShots),String(row.correctedHits),String(row.correctedMisses),String(row.uncorrectedHits),String(row.uncorrectedMisses),String(row.responseCount)]
            cells.append(row.meanDelay.map{String($0)} ?? "")
            for i in 0..<3 {
                if row.regions.indices.contains(i) {
                    let region = row.regions[i]
                    cells += [String(region.presented),String(region.intercepted+region.missed),String(region.intercepted)]
                } else { cells += ["","",""] }
            }
            cells += [String(row.changedSettings),row.viewportChanged.map{String($0)} ?? "",doc.playerName ?? "",doc.ageGroup ?? "",doc.conditions?.joined(separator:"; ") ?? "",row.notes]
            lines.append(cells.map(csvCell).joined(separator:","))
        }
        return Data((lines.joined(separator:"\r\n")+"\r\n").utf8)
    }
    static func json(_ doc: PlayerReportDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return try encoder.encode(doc)
    }
    static func pdf(_ doc: PlayerReportDocument) throws -> Data {
        let body = NSMutableAttributedString(string:"")
        func append(_ value: String, size: CGFloat = 11, bold: Bool = false, color: NSColor = .black, after: CGFloat = 5) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacing = after
            let font = bold ? NSFont.boldSystemFont(ofSize:size) : NSFont.systemFont(ofSize:size)
            body.append(NSAttributedString(string:value+"\n",attributes:[.font:font,.foregroundColor:color,.paragraphStyle:style]))
        }
        append("VECTOR BARRAGE",size:11,bold:true,color:NSColor(calibratedRed:0.08,green:0.35,blue:0.42,alpha:1))
        append(doc.title,size:25,bold:true,after:10)
        append("Reporting period: "+doc.period)
        append("Generated: "+PlayerReportBuilder.date(doc.generated))
        append("Player: "+(doc.playerName ?? "Name withheld"))
        if let age = doc.ageGroup { append("Age group: "+age) }
        if let conditions = doc.conditions { append("Reported conditions / access needs: "+conditions.joined(separator:", ")) }
        for section in doc.sections {
            append(section.heading,size:15,bold:true,color:NSColor(calibratedRed:0.08,green:0.35,blue:0.42,alpha:1),after:7)
            for line in section.lines { append(line) }
        }
        if let notes = doc.reportNotes { append("Facilitator report notes",size:15,bold:true); append(notes) }
        append("Interpretation and privacy limits",size:14,bold:true)
        append(doc.limitations,size:10)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data:data as CFMutableData) else { throw CocoaError(.fileWriteUnknown) }
        var media = CGRect(x:0,y:0,width:612,height:792)
        guard let context = CGContext(consumer:consumer,mediaBox:&media,nil) else { throw CocoaError(.fileWriteUnknown) }
        let setter = CTFramesetterCreateWithAttributedString(body as CFAttributedString)
        let area = CGPath(rect:CGRect(x:50,y:56,width:512,height:686),transform:nil)
        var offset = 0
        var page = 1
        while offset < body.length {
            context.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(setter,CFRange(location:offset,length:0),area,nil)
            let count = CTFrameGetVisibleStringRange(frame).length
            guard count > 0 else {
                context.endPDFPage(); context.closePDF()
                throw CocoaError(.fileWriteUnknown)
            }
            context.textMatrix = .identity
            CTFrameDraw(frame,context)
            let footer = NSAttributedString(string:"Vector Barrage • Gameplay observations • Page \(page)",attributes:[.font:NSFont.systemFont(ofSize:9),.foregroundColor:NSColor.darkGray])
            let line = CTLineCreateWithAttributedString(footer as CFAttributedString)
            context.textPosition = CGPoint(x:50,y:30)
            CTLineDraw(line,context)
            context.endPDFPage()
            offset += count
            page += 1
        }
        context.closePDF()
        return data as Data
    }
}
private struct PlayerReportsPanel: View {
    let player: LocalPlayerProfile
    @State private var kind: PlayerReportKind = .comprehensive
    @State private var filterDates = false
    @State private var startDate = Calendar.current.date(byAdding:.day,value:-30,to:Date()) ?? Date()
    @State private var endDate = Date()
    @State private var sessionID: UUID?
    @State private var includeName = false
    @State private var includeConditions = false
    @State private var includeText = false
    @State private var notes = ""
    @State private var result = ""
    private var validDates: Bool { !filterDates || Calendar.current.startOfDay(for:startDate) <= Calendar.current.startOfDay(for:endDate) }
    private var filtered: [PlayerSession] {
        let rows = (player.sessions ?? []).sorted{$0.started>$1.started}
        guard filterDates else { return rows }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for:startDate)
        let end = calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:endDate)) ?? endDate
        return rows.filter{$0.started >= start && $0.started < end}
    }
    private var selected: PlayerSession? { filtered.first{$0.id == sessionID} ?? filtered.first }
    private var rows: [PlayerSession] {
        if kind == .session { return selected.map{[$0]} ?? [] }
        return filtered
    }
    private var period: String {
        if !filterDates { return "All recorded dates" }
        return startDate.formatted(date:.abbreviated,time:.omitted) + " through " + endDate.formatted(date:.abbreviated,time:.omitted)
    }
    private var canExport: Bool {
        validDates && (!rows.isEmpty || ((kind == .goals || kind == .comprehensive) && !(player.goals ?? []).isEmpty))
    }
    @MainActor private func export(_ format: String) {
        guard canExport else { return }
        let doc = PlayerReportBuilder.build(player:player,rows:rows,kind:kind,period:period,includeName:includeName,includeConditions:includeConditions,includeText:includeText,notes:notes)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Vector-Barrage-Report."+format
        panel.allowedContentTypes = [format == "pdf" ? .pdf : format == "csv" ? .commaSeparatedText : .json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data: Data
            if format == "pdf" { data = try PlayerReportExport.pdf(doc) }
            else if format == "csv" { data = PlayerReportExport.csv(doc) }
            else { data = try PlayerReportExport.json(doc) }
            try data.write(to:url,options:.atomic)
            result = "Export saved: "+url.lastPathComponent
        } catch { result = "Export failed: "+error.localizedDescription }
    }
    private var scopeControls: some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("Report type",selection:$kind) {
                ForEach(PlayerReportKind.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Limit session dates",isOn:$filterDates)
            if filterDates {
                DatePicker("From",selection:$startDate,displayedComponents:.date)
                DatePicker("Through",selection:$endDate,displayedComponents:.date)
            }
            if kind == .session {
                Picker("Session",selection:Binding(get:{selected?.id},set:{sessionID=$0})) {
                    if filtered.isEmpty { Text("No sessions").tag(Optional<UUID>.none) }
                    ForEach(filtered) { row in Text(PlayerReportBuilder.date(row.started)+" • "+row.deviceLabel).tag(Optional(row.id)) }
                }
            }
            Text("\(rows.count) session(s) selected • \(rows.filter{$0.comparable}.count) comparable measurements").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var privacyControls: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Privacy and facilitator notes").font(.headline)
            Toggle("Include player name / identifier",isOn:$includeName)
            Toggle("Include age group and reported conditions",isOn:$includeConditions)
            Toggle("Include saved notes, goal names and device models",isOn:$includeText)
            TextField("Optional notes included in PDF and JSON",text:$notes,axis:.vertical)
                .textFieldStyle(.roundedBorder).lineLimit(3...6)
            Text("Exports are local, ordinary files, not encrypted backups. Dates, settings and session identifiers may still be sensitive. Review before sharing. CSV contains session rows only; PDF and JSON include report narrative and selected goals.").font(.caption).foregroundStyle(.secondary)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Professional reports").font(.title2.bold())
            Text("Export descriptive performance records for a facilitator or occupational therapist.").font(.caption).foregroundStyle(.secondary)
            scopeControls
            Divider()
            privacyControls
            Divider()
            if !validDates { Text("Choose an end date on or after the start date.").foregroundStyle(.orange) }
            else if !canExport { Text("No records in the selected reporting scope.").foregroundStyle(.secondary) }
            HStack {
                Button("Export PDF") { export("pdf") }.buttonStyle(.borderedProminent).disabled(!canExport)
                Button("Export CSV") { export("csv") }.disabled(!canExport || rows.isEmpty)
                Button("Export JSON") { export("json") }.disabled(!canExport)
            }
            if !result.isEmpty { Text(result).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            Text(PlayerReportBuilder.limitations).font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical,8)
    }
}

// The dashboard reads existing local observations; it never invents missing samples.
private struct PlayerDashboard: View {
    let player: LocalPlayerProfile
    @State private var chosen: UUID? = nil
    @State private var aggregate = false
    private var history: [PlayerSession] {
        (player.sessions ?? []).sorted { $0.started > $1.started }
    }
    private var selected: PlayerSession? {
        history.first(where: { $0.id == chosen }) ?? history.first
    }
    private var records: [PlayerSession] {
        guard let current = selected else { return [] }
        if aggregate && current.comparable {
            return history.filter { $0.comparable && $0.comparisonKey == current.comparisonKey }
        }
        return [current]
    }
    private var targetHits: Int { records.reduce(0) { $0 + $1.targetsHit } }
    private var targetResolved: Int { records.reduce(0) { $0 + $1.targetsResolved } }
    private var targetShown: Int { records.reduce(0) { $0 + $1.targetsPresented } }
    private var hits: Int { records.reduce(0) { $0 + $1.hitCount } }
    private var resolved: Int { records.reduce(0) { $0 + $1.resolved } }
    private var shots: Int { records.reduce(0) { $0 + $1.shots } }
    private var seconds: Double { records.reduce(0) { $0 + $1.seconds } }
    private var responseCount: Int { records.reduce(0) { $0 + $1.responseCount } }
    private var responseSum: Double { records.reduce(0) { $0 + $1.responseSum } }
    private var corrected: Int { records.reduce(0) { $0 + $1.correctedShots } }
    private var rawCount: Int { records.reduce(0) { $0 + $1.rawDistanceCount } }
    private var rawSum: Double { records.reduce(0) { $0 + $1.rawDistanceSum } }
    private func rate(_ count: Int,_ total: Int) -> String {
        total > 0 ? String(format:"%.0f%%",Double(count)*100/Double(total)) : "—"
    }
    private func region(_ index: Int) -> RegionResult {
        var result = RegionResult()
        for record in records where record.regions.indices.contains(index) {
            result.presented += record.regions[index].presented
            result.intercepted += record.regions[index].intercepted
            result.missed += record.regions[index].missed
        }
        return result
    }
    private func metric(_ label: String,_ value: String,_ detail: String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.title2,design:.rounded).weight(.semibold)).monospacedDigit()
            Text(detail).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
         .background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
    }
    private func regionTile(_ index: Int) -> some View {
        let data = region(index)
        let total = data.intercepted + data.missed
        let fraction = total > 0 ? Double(data.intercepted)/Double(total) : 0
        let label = ["Left","Center","Right"][index]
        return VStack(spacing:6) {
            Text(label).font(.subheadline.weight(.medium))
            Text(rate(data.intercepted,total)).font(.title2.monospacedDigit().bold())
            Text("\(data.intercepted)/\(total) resolved").font(.caption)
            Text("\(data.presented) shown").font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity).padding(.vertical,13)
         .background(total == 0 ? Color.gray.opacity(0.12) : Color.cyan.opacity(0.12+0.55*fraction),in:RoundedRectangle(cornerRadius:8))
         .accessibilityElement(children:.combine)
    }
    private func shotRow(_ title: String,_ good: Int,_ bad: Int) -> some View {
        let total = good + bad
        return VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text("\(good)/\(total) • " + rate(good,total)).font(.caption.monospacedDigit())
            }
            GeometryReader { geo in
                ZStack(alignment:.leading) {
                    RoundedRectangle(cornerRadius:3).fill(Color.gray.opacity(0.2))
                    RoundedRectangle(cornerRadius:3).fill(Color.cyan.opacity(0.75))
                        .frame(width:total == 0 ? 0 : geo.size.width*CGFloat(Double(good)/Double(total)))
                }
            }.frame(height:8).accessibilityHidden(true)
        }
    }
    private var comparisonRows: [PlayerSession] {
        guard let current = selected,current.comparable else { return [] }
        return history.filter { $0.comparable && $0.comparisonKey == current.comparisonKey }.reversed()
    }
    private var baseline: PlayerSession? {
        comparisonRows.first(where: { (player.baselineIDs ?? []).contains($0.id) }) ?? comparisonRows.first
    }
    private var trend: some View {
        VStack(alignment:.leading,spacing:6) {
            Text("Matched-session target interception").font(.headline)
            if let base = baseline, let last = comparisonRows.last, let a = base.targetRate, let b = last.targetRate {
                Text(String(format:"Baseline %.0f%% → latest %.0f%% (%+.1f percentage points)",a,b,b-a)).font(.caption)
            }
            if comparisonRows.count >= 2 {
                GeometryReader { geo in
                    ZStack {
                        Path { p in
                            for fraction in [0.0,0.5,1.0] {
                                let y = 8 + (geo.size.height-16)*CGFloat(fraction)
                                p.move(to:CGPoint(x:0,y:y)); p.addLine(to:CGPoint(x:geo.size.width,y:y))
                            }
                        }.stroke(Color.secondary.opacity(0.25),lineWidth:1)
                        Path { p in
                            for (i,row) in comparisonRows.enumerated() {
                                let x = 6+(geo.size.width-12)*CGFloat(i)/CGFloat(max(1,comparisonRows.count-1))
                                let y = 8+(geo.size.height-16)*CGFloat(1-(row.targetRate ?? 0)/100)
                                if i == 0 { p.move(to:CGPoint(x:x,y:y)) } else { p.addLine(to:CGPoint(x:x,y:y)) }
                            }
                        }.stroke(Color.cyan,lineWidth:2.5)
                    }
                }.frame(height:84).accessibilityLabel("Interception rate over matched sessions, oldest to newest")
                HStack { Text("Oldest"); Spacer(); Text("Newest") }.font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("Complete another matched session to establish a trend.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Performance dashboard").font(.title2.bold())
            Text(player.name + " • " + player.age.rawValue).font(.subheadline).foregroundStyle(.secondary)
            if let current = selected {
                Picker("Session",selection:Binding(get:{ selected?.id },set:{ value in chosen=value; aggregate=false })) {
                    ForEach(history) { record in
                        Text(record.started.formatted(date:.abbreviated,time:.shortened) + " · " + record.purpose.displayName).tag(Optional(record.id))
                    }
                }
                Toggle("Combine comparable sessions for this setup",isOn:$aggregate).disabled(!current.comparable)
                Text(current.deviceLabel + " • " + current.rules.playProfile.rawValue + " • build " + current.build).font(.caption)
                if let protocolID = current.protocolID {
                    Text(protocolID + " • " + current.viewportLabel + (current.comparable ? " • eligible for matched comparison" : " • not eligible for matched comparison")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Unstandardized gameplay; inspect this session separately.").font(.caption).foregroundStyle(.secondary)
                }
                if current.changedSettings || current.viewportChanged == true {
                    Text("Settings or playing area changed during this session.").font(.caption).foregroundStyle(.orange)
                }
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible()),GridItem(.flexible())],spacing:8) {
                    metric("Targets intercepted",rate(targetHits,targetResolved),"\(targetHits)/\(targetResolved) resolved")
                    metric("Shot accuracy",rate(hits,resolved),"\(hits)/\(resolved) resolved")
                    metric("First-shot delay",responseCount > 0 ? String(format:"%.2f s",responseSum/Double(responseCount)) : "—","\(responseCount) single-target samples")
                    metric("Active play",String(format:"%.1f min",seconds/60),"\(records.count) session(s)")
                    metric("Aim correction",rate(corrected,shots),"\(corrected)/\(shots) shots corrected")
                    metric("Raw aim distance",rawCount > 0 ? String(format:"%.1f%%",rawSum*100/Double(rawCount)) : "—","\(rawCount) normalized distance samples")
                }
                Text("Target presentation regions").font(.headline)
                HStack(spacing:8) { ForEach(0..<3,id:\.self) { index in regionTile(index) } }
                Text("Shading represents interception rate by initial missile region, not gaze, cursor location or a visual field assessment. \(max(0,targetShown-targetResolved)) targets unresolved.").font(.caption).foregroundStyle(.secondary)
                Text("Aim assistance breakdown").font(.headline)
                shotRow("No aim correction",records.reduce(0){$0+$1.uncorrectedHits},records.reduce(0){$0+$1.uncorrectedMisses})
                shotRow("Aim corrected",records.reduce(0){$0+$1.correctedHits},records.reduce(0){$0+$1.correctedMisses})
                Text("No aim correction does not mean no other assistance. Automatic battery selection and other accommodations may be active.").font(.caption).foregroundStyle(.secondary)
                if current.comparable { trend }
                Text("Descriptive gameplay measures only. Compare equivalent setups and review results with the player or clinician; no diagnosis or clinical outcome is inferred.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No recorded sessions yet. Start a recorded session from the Session tab to populate this dashboard.").foregroundStyle(.secondary)
            }
        }.padding(.vertical,6)
    }
}

private struct PlayerProgressPanel: View {
    let player: LocalPlayerProfile
    let canEdit: Bool
    let onBaseline: (UUID) -> Void
    private var records: [PlayerSession] { (player.sessions ?? []).filter { $0.comparable }.sorted { $0.started < $1.started } }
    private var groups: [String:[PlayerSession]] { Dictionary(grouping:records,by:{ $0.comparisonKey }) }
    private var orderedKeys: [String] { groups.keys.sorted { (groups[$0]?.last?.started ?? .distantPast) > (groups[$1]?.last?.started ?? .distantPast) } }
    private func baseline(_ rows: [PlayerSession]) -> PlayerSession? {
        rows.first(where: { (player.baselineIDs ?? []).contains($0.id) }) ?? rows.first
    }
    private func delta(_ latest: Double?, _ initial: Double?, unit: String) -> String {
        guard let latest, let initial else { return "—" }
        return String(format:"%+.1f",latest-initial) + unit
    }
    var body: some View {
        DisclosureGroup("Personal baselines & progress") {
            if records.isEmpty {
                Text("Complete a fixed measurement with an identified device and stable playing area to establish a baseline.").font(.caption)
            }
            ForEach(orderedKeys,id:\.self) { key in
                if let rows = groups[key], let first = baseline(rows), let last = rows.last {
                    VStack(alignment:.leading,spacing:6) {
                        Text(last.deviceLabel).font(.headline)
                        Text("\(last.viewportLabel) • \(last.rules.playProfile.rawValue) • build \(last.build) • \(rows.count) sessions").font(.caption).foregroundStyle(.secondary)
                        Text("Baseline: " + first.started.formatted(date:.abbreviated,time:.shortened) + ((player.baselineIDs ?? []).contains(first.id) ? " (selected)" : " (first eligible session)")).font(.caption)
                        Text("Baseline \(first.targetsHit)/\(first.targetsResolved) → latest \(last.targetsHit)/\(last.targetsResolved) targets • " + delta(last.targetRate,first.targetRate,unit:" pp"))
                        Text("First-shot delay change: " + delta(last.meanDelay,first.meanDelay,unit:" s") + " • response samples \(first.responseCount) → \(last.responseCount)").font(.caption)
                        if rows.count > 1 {
                            GeometryReader { geo in
                                Path { path in
                                    for (index,row) in rows.enumerated() {
                                        let x = 5 + (geo.size.width-10)*CGFloat(index)/CGFloat(max(1,rows.count-1))
                                        let y = 5 + (geo.size.height-10)*CGFloat(1-(row.targetRate ?? 0)/100)
                                        if index == 0 { path.move(to:CGPoint(x:x,y:y)) }
                                        else { path.addLine(to:CGPoint(x:x,y:y)) }
                                    }
                                }.stroke(Color.cyan,lineWidth:2)
                            }.frame(height:55).accessibilityLabel("Target interception trend; exact values listed below")
                        }
                        ForEach(rows) { record in
                            HStack {
                                Text(record.started.formatted(date:.abbreviated,time:.shortened))
                                Spacer()
                                Text("\(record.targetsHit)/\(record.targetsResolved)")
                                if record.id == first.id { Text("Baseline").foregroundStyle(.cyan) }
                                else { Button("Set Baseline") { onBaseline(record.id) }.disabled(!canEdit) }
                            }.font(.caption)
                        }
                    }.padding(.vertical,6)
                    Divider()
                }
            }
            if records.count > 1 {
                Text("Recorded device transitions").font(.headline)
                ForEach(Array(records.indices.dropFirst()),id:\.self) { i in
                    if records[i-1].deviceLabel != records[i].deviceLabel {
                        VStack(alignment:.leading,spacing:3) {
                            Text(records[i].started.formatted(date:.abbreviated,time:.shortened))
                            Text(records[i-1].deviceLabel + " → " + records[i].deviceLabel)
                            Text("Observed target-rate change: " + delta(records[i].targetRate,records[i-1].targetRate,unit:" pp") + " (not attributable to device alone)")
                            if records[i-1].viewportLabel != records[i].viewportLabel || records[i-1].build != records[i].build || records[i-1].rules.playProfile != records[i].rules.playProfile {
                                Text("Playing area, profile or build also changed.").foregroundStyle(.orange)
                            }
                        }.font(.caption).padding(.vertical,3)
                    }
                }
            }
            Text("Baselines are personal, not age norms. Trends are grouped by protocol, build, profile, device, model, hand and playing area. Changes in performance do not establish clinical improvement. OS settings, physical setup and fatigue may still differ.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct DeviceComparisonPanel: View {
    let records: [PlayerSession]
    private var eligible: [PlayerSession] { records.filter { $0.comparable } }
    private var viewports: [String] { Array(Set(eligible.map { $0.viewportLabel })).sorted() }
    private func summary(_ group: [PlayerSession]) -> String {
        let hit = group.reduce(0) { $0 + $1.targetsHit }
        let total = group.reduce(0) { $0 + $1.targetsResolved }
        let n = group.reduce(0) { $0 + $1.responseCount }
        let sum = group.reduce(0.0) { $0 + $1.responseSum }
        let rate = total > 0 ? String(format:"%.0f%%",Double(hit)*100/Double(total)) : "—"
        let delay = n > 0 ? String(format:"%.2f s (n=%d)",sum/Double(n),n) : "—"
        return "\(group.count) sessions • \(hit)/\(total) targets (\(rate)) • first-shot delay \(delay)"
    }
    var body: some View {
        DisclosureGroup("Fixed measurement / device comparison") {
            if eligible.isEmpty {
                Text("Complete a fixed measurement or input device evaluation with a declared device to begin comparing.").font(.caption)
            }
            ForEach(viewports,id:\.self) { viewport in
                let same = eligible.filter { $0.viewportLabel == viewport }
                let groups = Dictionary(grouping:same,by:{ $0.deviceLabel })
                Text("Playing area: " + viewport).font(.headline)
                ForEach(groups.keys.sorted(),id:\.self) { key in
                    VStack(alignment:.leading,spacing:3) {
                        Text(key).font(.subheadline.bold())
                        Text(summary(groups[key] ?? [])).font(.caption)
                    }.padding(.vertical,3)
                }
            }
            Text("Only completed v1 protocol sessions with stable recorded settings and playing area are included. Device is user-declared; hand, familiarity, rest, OS sensitivity and order can affect results. No causal or clinical conclusion. Repeat in counterbalanced order and keep physical setup consistent.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private enum CustomGameTab: String, CaseIterable, Identifiable {
    case player = "Player", session = "Session", gameplay = "Gameplay", history = "History", goals = "Goals", reports = "Reports", setups = "Saved Setups"
    var id: String { rawValue }
}

private struct CustomGameSettings: View {
    @Binding var rules: GameRules
    @Binding var mode: VisualMode
    @Binding var difficulty: Difficulty
    @Binding var player: UUID?
    var activePlayer: UUID?
    @Binding var trackSession: Bool
    @Binding var purpose: SessionPurpose
    @Binding var deviceModel: String
    @Binding var inputHand: String
    @State private var presetName = ""
    @State private var presets: [BarragePreset] = []
    @State private var presetMessage = ""
    @State private var tab: CustomGameTab = .gameplay
    @State private var saveRequest = 0
    @State private var saveEnabled = false
    @State private var playerStatus = ""
    @State private var playerName = ""
    private var availableTabs: [CustomGameTab] { rules.adapted ? CustomGameTab.allCases : [.gameplay,.setups] }
    // Always derive a visible panel from the current experience, even during SwiftUI
    // binding updates or loading a saved setup with a different profile.
    private var visibleTab: CustomGameTab { availableTabs.contains(tab) ? tab : .gameplay }
    private func selectProfile(_ profile: PlayProfile) {
        guard profile != rules.playProfile else { return }
        var next = GameRules.startingRules(for:profile)
        if profile != .arcade { next.inputDevice = rules.inputDevice }
        tab = profile == .arcade ? .gameplay : .player
        presetName = ""
        presetMessage = ""
        if profile == .arcade { trackSession = false }
        rules = next
    }
    private func restoreGameDefaults() {
        let profile = rules.playProfile
        var next = GameRules.startingRules(for:profile)
        if profile != .arcade { next.inputDevice = rules.inputDevice }
        rules = next
        mode = .modern
        difficulty = .veteran
        presetName = ""
        presetMessage = "Game defaults restored."
    }
    private var profileSelector: some View {
        HStack(spacing:6) {
            Text("Experience").font(.subheadline.weight(.medium))
            ForEach(PlayProfile.allCases) { profile in
                Button { selectProfile(profile) } label: {
                    Text(profile.rawValue)
                        .font(.system(size:13,weight:rules.playProfile == profile ? .semibold : .regular))
                        .frame(maxWidth:.infinity)
                        .padding(.vertical,8)
                        .background(rules.playProfile == profile ? Color.cyan.opacity(0.24) : Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityAddTraits(rules.playProfile == profile ? .isSelected : [])
            }
        }
    }
    private var tabSelector: some View {
        HStack(spacing:6) {
            ForEach(availableTabs) { item in
                Button { tab = item } label: {
                    VStack(spacing:4) {
                        Text(item.rawValue)
                            .font(.system(size:13,weight:visibleTab == item ? .semibold : .regular))
                            .lineLimit(1)
                        Capsule().fill(visibleTab == item ? Color.cyan : Color.clear).frame(height:2)
                    }
                    .frame(maxWidth:.infinity)
                    .padding(.vertical,7)
                    .background(visibleTab == item ? Color.cyan.opacity(0.16) : Color.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:6))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityAddTraits(visibleTab == item ? .isSelected : [])
            }
        }
    }
    private var missingDevice: Bool { rules.adapted && trackSession && player != nil && purpose.fixedProtocol && rules.inputDevice == .unspecified }
    private var missingPlayer: Bool { rules.adapted && trackSession && player == nil }
    var onCancel: () -> Void
    var onApply: () -> Void
    private func counter(_ title:String,_ value:Binding<Int>,range:ClosedRange<Int>,step:Int=1) -> some View {
        Stepper("\(title): \(value.wrappedValue)",value:value,in:range,step:step)
    }
    private func percentage(_ title:String,_ value:Binding<Int>,range:ClosedRange<Int>,step:Int=5) -> some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.wrappedValue)%").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value:Binding(get:{Double(value.wrappedValue)},
                                  set:{value.wrappedValue=Int($0)}),
                   in:Double(range.lowerBound)...Double(range.upperBound),step:Double(step))
        }
    }
    private var setupsPanel: some View {
        VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:8) {
                HStack(spacing:10) {
                    Text("SAVED CUSTOM SETUPS")
                        .font(.system(size:10,weight:.bold,design:.monospaced))
                        .foregroundStyle(.cyan)
                    Spacer()
                    Text("\(presets.count) SAVED")
                        .font(.system(size:10,design:.monospaced))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing:8) {
                    TextField("Name this setup",text:$presetName)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth:.infinity)
                    Button("Save Setup") {
                        let title=presetName.trimmingCharacters(in:.whitespacesAndNewlines)
                        guard !title.isEmpty else {
                            presetMessage="Enter a setup name first"
                            return
                        }
                        BarragePresetStore.save(BarragePreset(name:title,rules:rules,
                                                              mode:mode,difficulty:difficulty))
                        presets=BarragePresetStore.all()
                        presetMessage="Saved “\(title)”"
                    }
                    .disabled(presetName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                if presets.isEmpty {
                    Text("No custom setups saved yet. Adjust the rules and choose Save Setup.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack(spacing:8) {
                        Menu("Load Saved Setup") {
                            ForEach(presets) { preset in
                                Button(preset.name) {
                                    tab = .setups
                                    rules=preset.rules;mode=preset.mode;difficulty=preset.difficulty
                                    if !preset.rules.adapted { trackSession = false }
                                    presetName=preset.name
                                    presetMessage="Loaded “\(preset.name)” — choose Apply & Start to play"
                                }
                            }
                        }
                        Menu("Delete Setup") {
                            ForEach(presets) { preset in
                                Button(preset.name,role:.destructive) {
                                    BarragePresetStore.delete(preset.id)
                                    presets=BarragePresetStore.all()
                                    if presetName == preset.name { presetName="" }
                                    presetMessage="Deleted “\(preset.name)”"
                                }
                            }
                        }
                        Spacer()
                    }
                }
                if !presetMessage.isEmpty {
                    Text(presetMessage).font(.caption).foregroundStyle(.cyan)
                }
            }
            .padding(.horizontal,20).padding(.vertical,12)


            Spacer()
        }
    }
    private var playerPanel: some View {
        ScrollView {
            Form {
                Section(visibleTab == .reports ? "Player reports & exports" : visibleTab == .goals ? "Individual goals" : visibleTab == .history ? "Player history & progress" : "Player profile") {
                    PlayerProfilePanel(rules:$rules,mode:$mode,selection:$player,activePlayer:activePlayer,
                                       showHistory:visibleTab == .history,showGoals:visibleTab == .goals,showReports:visibleTab == .reports,saveRequest:$saveRequest,saveEnabled:$saveEnabled,
                                       playerStatus:$playerStatus,playerName:$playerName)
                }
            }.formStyle(.grouped).padding(.horizontal,8)
        }
    }
    private var sessionPanel: some View {
        ScrollView {
            Form {
                Section("Recording & purpose") {
                    Text(player == nil ? "No saved player selected. Save a player first to record sessions." : "Selected player: " + playerName)
                        .font(.caption).foregroundStyle(.secondary)
                    if player == nil {
                        Button("Go to Player") { tab = .player }
                    }
                            Toggle("Record this player's session locally",isOn:$trackSession).disabled(player == nil)
                            if trackSession && player != nil {
                                Picker("Session purpose",selection:$purpose) {
                                    ForEach(SessionPurpose.allCases) { Text($0.displayName).tag($0) }
                                }
                                if purpose.fixedProtocol {
                                    Text("Fixed protocol: 12 targets, four per region, one shot per target, fixed paths/speed, Classic graphics, protected cities, no aiming correction. These rules replace custom gameplay settings at launch; input device selection is retained. Complete all 12 targets for comparison.").font(.caption).foregroundStyle(.secondary)
                                }
                                TextField("Actual device model (optional)",text:$deviceModel)
                                Picker("Input hand",selection:$inputHand) {
                                    ForEach(["Not specified","Left","Right","Both","Alternative access"],id:\.self) { Text($0).tag($0) }
                                }
                                Text("Select the actual input device below. Confirm recording, then Apply & Start. End Session saves the record; resumed battles are not tracked.").font(.caption).foregroundStyle(.secondary)
                            }

                }
                        Section("Input Device & Assistance") {
                            Picker("Actual input device",selection:$rules.inputDevice) {
                                ForEach(InputDevice.allCases) { Text($0.rawValue).tag($0) }
                            }
                            Text(rules.inputDevice.guidance).font(.caption).foregroundStyle(.secondary)
                            Toggle("Automatic battery selection",isOn:$rules.automaticBattery)
                            Toggle("Single-click firing (disable held repeat)",isOn:$rules.singleClickFire)
                            if rules.inputDevice == .keyboard {
                                counter("Keyboard cursor step (%)",$rules.keyboardCursorStep,range:1...10)
                            }
                            Text("Device selection is saved with the setup and battle. Selecting a device does not automatically connect hardware.")
                                .font(.caption).foregroundStyle(.secondary)
                        }

            }.formStyle(.grouped).padding(.horizontal,8)
        }
    }
    private var gameplayPanel: some View {
        ScrollView {
            Form {
                if rules.adapted {
                        Section("Adaptive Gameplay") {
                            Toggle("Protect cities from destruction",isOn:$rules.protectedCities)
                            Toggle("Unlimited regular interceptors",isOn:$rules.unlimitedAmmo)
                            Toggle("Single incoming target at a time",isOn:$rules.singleTarget)
                            if rules.singleTarget {
                                Text("Single-target practice suppresses bombers, meteors, splitting missiles and nuclear interceptors; waits for prior defensive blasts to clear.").font(.caption).foregroundStyle(.secondary)
                            }
                            percentage("Target marker size",$rules.targetSize,range:100...250,step:25)
                            percentage("Aim assistance (distance tolerance)",$rules.aimAssist,range:0...20,step:5)
                            Text("Assistance leads nearby targets when you fire. Zero means off. Marker size is visual; blast radius is separately adjustable.").font(.caption).foregroundStyle(.secondary)
                            Picker("Missile placement",selection:$rules.targetZone) {
                                ForEach(TargetZone.allCases) { Text($0.rawValue).tag($0) }
                            }
                            Toggle("Predictable missile paths and speed",isOn:$rules.predictableTargets)
                            Toggle("Suppress screen flashes, shake and alert blinking",isOn:$rules.steadyEffects)
                            Text("Moving targets and local animated effects remain visible. This setting is not a guarantee of photosensitivity safety.").font(.caption).foregroundStyle(.secondary)
                        }

                }
                    Section("Starting Conditions") {
                        Picker("Difficulty",selection:$difficulty) {
                            ForEach(Difficulty.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Picker("Display",selection:$mode) {
                            ForEach(VisualMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        counter("Starting wave",$rules.startingWave,range:1...20)
                        Text("Six cities and three batteries are fixed to maintain battlefield geometry.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Missile Batteries & Defensive Weapons") {
                        counter("Starting ammunition per battery",$rules.batteryAmmo,range:4...30)
                        counter("Increase in each level's allocation",$rules.ammoGrowth,range:0...10)
                        Text("Each new wave adds its full level allocation to the unused rounds in each battery.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Default: wave 1 = 12, wave 2 = 13, wave 3 = 14 new rounds per battery, plus carryover.")
                            .font(.caption).foregroundStyle(.secondary)
                        counter("Continuous-fire shots per second",$rules.fireRate,range:1...12)
                        percentage("Interceptor travel speed",$rules.interceptorSpeed,range:50...200,step:10)
                        percentage("Interceptor blast radius",$rules.explosionRadius,range:50...180,step:10)
                        Toggle("Enable nuclear interceptors (three per game)",isOn:$rules.nuclearEnabled)
                        counter("Supply-truck transit seconds",$rules.supplyTruckSeconds,range:1...10)
                        counter("Three-kill blast bonus points",$rules.multiKillBonus,range:0...1000,step:50)
                    }
                    Section("Incoming Missile Threats") {
                        percentage("Missiles per wave",$rules.waveSize,range:rules.playProfile == .arcade ? 50...175 : 25...175,step:25)
                        percentage("Incoming missile speed",$rules.missileSpeed,range:rules.playProfile == .arcade ? 60...200 : 20...200,step:10)
                        percentage("Incoming spawn frequency",$rules.missileSpawnRate,range:50...200,step:10)
                        Toggle("Enable MIRV splitting missiles",isOn:$rules.mirvEnabled)
                    }
                    Section("Meteor Encounters") {
                        Toggle("Enable meteors",isOn:$rules.meteorEnabled)
                        if rules.meteorEnabled {
                            counter("First meteor wave",$rules.meteorFirstWave,range:1...20)
                            counter("Separate hits per meteor",$rules.meteorHealth,range:1...8)
                            counter("Fragments after breakup",$rules.meteorFragments,range:1...8)
                            percentage("Meteor descent speed",$rules.meteorSpeed,range:40...200,step:10)
                            percentage("Meteor frequency",$rules.meteorFrequency,range:25...200,step:25)
                        }
                    }
                    Section("Stealth Bomber Attacks") {
                        Toggle("Enable bomber encounters",isOn:$rules.bomberEnabled)
                        if rules.bomberEnabled {
                            counter("First bomber wave",$rules.bomberFirstWave,range:1...20)
                            percentage("Bomber flight speed",$rules.bomberSpeed,range:50...175,step:5)
                            percentage("Bomber appearance frequency",$rules.bomberFrequency,range:25...200,step:25)
                        }
                    }
                    Section("Alerts & Rewards") {
                        percentage("Low-ammunition warning threshold",$rules.lowAmmoPercent,range:5...50,step:5)
                        percentage("City proximity warning threshold",$rules.proximityPercent,range:5...50,step:5)
                        Text("Alerts track remaining ammo and each incoming missile's flight path.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Atmosphere & Day/Night Cycle") {
                        Toggle("Dynamic background scenery",isOn:$rules.sceneryEnabled)
                        if rules.sceneryEnabled {
                            Toggle("Procedural stars at night",isOn:$rules.starsEnabled)
                            Toggle("Drifting clouds",isOn:$rules.cloudsEnabled)
                            Toggle("Random starting time of day",isOn:$rules.randomStartHour)
                            if !rules.randomStartHour {
                                counter("Starting hour (24-hour clock)",$rules.startHour,range:0...23)
                            }
                            HStack {
                                Text("Hours advanced each wave")
                                Spacer()
                                Picker("Hours advanced each wave",selection:$rules.hoursPerWave) {
                                    ForEach([0.0,0.5,1.0,1.5,2.0,2.75,3.0,4.0,6.0,12.0],id:\.self) { hour in
                                        Text(String(format:"%.2g",hour)).tag(hour)
                                    }
                                }.labelsHidden().frame(width:115)
                            }
                        }
                        Text("Mountains, atmosphere, and the day/night sky adapt automatically.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Sound & Visual Effects") {
                        Toggle("Arcade sound effects",isOn:$rules.soundEnabled)
                        Toggle("Reduce bright flashes and screen shake",isOn:$rules.reducedFlash)
                    }

            }.formStyle(.grouped).padding(.horizontal,8)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    VStack(alignment:.leading,spacing:3) {
                        Text("CUSTOM GAME").font(.system(.title2,design:.monospaced).bold())
                        Text("Choose an experience, configure play, and save independently of starting a game.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Restore Game Defaults",action:restoreGameDefaults)
                }
                profileSelector
                Text(rules.adapted ? "Player records are optional. Suggestions are adjustable, not clinical prescriptions." : "Original Arcade rules and scoring. No player tracking.")
                    .font(.caption).foregroundStyle(.secondary)
                tabSelector
            }.padding(18)
            Divider()
            ZStack {
                // Keep the player editor mounted across adaptive tabs so unsaved edits
                // and the footer's save action continue to work.
                if rules.adapted {
                    let showingPlayer = visibleTab == .player || visibleTab == .history || visibleTab == .goals || visibleTab == .reports
                    playerPanel
                        .opacity(showingPlayer ? 1 : 0)
                        .allowsHitTesting(showingPlayer)
                        .accessibilityHidden(!showingPlayer)
                }
                switch visibleTab {
                case .gameplay: gameplayPanel
                case .setups: setupsPanel
                case .session: sessionPanel
                case .player,.history,.goals,.reports: EmptyView()
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            Divider()
            VStack(alignment:.leading,spacing:8) {
                if missingDevice {
                    HStack {
                        Text("Choose an actual input device before starting a fixed measurement.").foregroundStyle(.orange)
                        Button("Go to Session") { tab = .session }
                    }.font(.caption)
                } else if missingPlayer {
                    Text("Save or select a player, or turn off session recording.").font(.caption).foregroundStyle(.orange)
                } else if rules.adapted {
                    Text(playerStatus.isEmpty ? (player == nil ? "Save a named player to record progress, or play without tracking." : "Player: " + playerName + " • Actual device: " + rules.inputDevice.rawValue) : playerStatus)
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Existing saved games remain independent.").font(.caption).foregroundStyle(.secondary)
                }
                if !presetMessage.isEmpty { Text(presetMessage).font(.caption).foregroundStyle(.cyan) }
                HStack {
                    if rules.adapted {
                        Button("Save Player") { saveRequest += 1 }
                            .disabled(!saveEnabled)
                            .help(saveEnabled ? "Save the player and current game configuration without starting play." : "Enter a player name and ensure local Keychain access is available.")
                    }
                    Button("Save Game Setup…") { tab = .setups }
                    Spacer()
                    Button("Close",action:onCancel)
                    Button("Apply & Start",action:onApply).buttonStyle(.borderedProminent)
                        .disabled(missingDevice || missingPlayer)
                }
            }.padding(16)
        }
        .frame(width:820,height:740)
        .onAppear { presets=BarragePresetStore.all(); tab = rules.adapted ? .player : .gameplay }
        .onChange(of:rules.playProfile) { profile in
            if !availableTabs.contains(tab) { tab = .gameplay }
            if profile == .arcade { trackSession = false }
        }
        .onChange(of:player) { id in if id == nil { trackSession = false } }
    }
}

private struct BarrageWindow: View {
    @StateObject private var game = BarrageGame()
    private let clock = Timer.publish(every:1.0/60.0,on:.main,in:.common).autoconnect()
    @State private var showCustom = false
    @State private var showSaved = false
    @State private var savedBattles: [SavedBattle] = []
    @State private var saveNotice = ""
    @State private var showInitialsEntry = false
    @State private var initialsEntry = ""
    @State private var editRules = GameRules()
    @State private var editMode: VisualMode = .modern
    @State private var editDifficulty: Difficulty = .veteran
    @State private var editPlayer: UUID?
    @State private var editTracking = false
    @State private var editPurpose: SessionPurpose = .free
    @State private var editDeviceModel = ""
    @State private var editInputHand = "Not specified"
    var body: some View {
        VStack(spacing:0) {
            VStack(spacing:10) {
                HStack(alignment:.center,spacing:12) {
                    VStack(alignment:.leading,spacing:3) {
                        HStack(alignment:.firstTextBaseline,spacing:9) {
                            Text("VECTOR BARRAGE")
                                .font(.system(size:19,weight:.black,design:.monospaced))
                                .foregroundStyle(.white)
                            Text("v2026.12.15m")
                                .help("Source build identifier: v2026.12.15m")
                                .font(.system(size:10,weight:.medium,design:.monospaced))
                                .foregroundStyle(.gray)
                        }
                        Text("ARCADE  /  MACOS")
                            .font(.system(size:9,weight:.semibold,design:.monospaced))
                            .foregroundStyle(.cyan.opacity(0.70))
                    }
                    Spacer(minLength:14)
                    Button("Custom Game") {
                        editRules=game.rules;editMode=game.mode;editDifficulty=game.difficulty
                        editPlayer=game.selectedPlayer;editTracking=false
                        editPurpose=game.sessionPurpose;editDeviceModel=game.sessionDeviceModel;editInputHand=game.sessionInputHand
                        if game.recording && !game.paused && game.running && !game.waiting { game.togglePause() }
                        showCustom=true
                    }
                    if game.recording {
                        Button("End Session") { game.endRecordedPlay() }
                            .help("Stop play and save local session observations")
                    }
                    Button("Save Game") {
                        if game.saveBattle() { saveNotice="Battle saved." }
                        else { saveNotice="Start a battle before saving." }
                    }.disabled(game.fixedSessionActive)
                    Button("Resume") { savedBattles=BattleStore.list();showSaved=true }
                    if game.rules.playProfile == .arcade && game.hasUnclaimedHighScore {
                        Button("Claim High Score") {
                            initialsEntry=""
                            showInitialsEntry=true
                        }.help("Enter initials for an existing high score")
                    }
                    Toggle("Sound",isOn:$game.rules.soundEnabled)
                        .toggleStyle(.checkbox).disabled(game.fixedSessionActive)
                    Button("New Game") { game.start() }
                        .buttonStyle(.borderedProminent)
                        .tint(.cyan)
                        .keyboardShortcut("r",modifiers:[.command])
                }
                HStack(spacing:12) {
                    Text("DIFFICULTY")
                        .font(.system(size:10,weight:.bold,design:.monospaced))
                        .foregroundStyle(.gray)
                    HStack(spacing:3) {
                        ForEach(Difficulty.allCases) { level in
                            Button(level.rawValue) { game.difficulty=level }.disabled(game.fixedSessionActive)
                                .buttonStyle(.plain)
                                .font(.system(size:12,weight:.semibold))
                                .foregroundStyle(game.difficulty == level ? Color.black : Color.white)
                                .frame(width:78,height:28)
                                .background(game.difficulty == level ? Color.cyan : Color(white:0.28))
                                .clipShape(RoundedRectangle(cornerRadius:6))
                                .overlay(RoundedRectangle(cornerRadius:6)
                                    .strokeBorder(Color.white.opacity(0.30),lineWidth:1))
                        }
                    }
                    Spacer(minLength:8)
                    HStack(spacing:7) {
                        Button(game.paused ? "Resume Play" : "Pause") { game.togglePause() }
                            .help("P: pause or resume")
                        Button("Supply Truck") { game.redistributeAmmo() }
                            .help("T: redistribute ammunition")
                        Button("Nuclear") { game.launchNuclear() }
                            .help("N: fire selected battery's nuclear interceptor")
                    }
                    Spacer(minLength:8)
                    Text("GRAPHICS")
                        .font(.system(size:10,weight:.bold,design:.monospaced))
                        .foregroundStyle(.gray)
                    HStack(spacing:3) {
                        ForEach(VisualMode.allCases) { visual in
                            Button(visual.rawValue) { game.mode=visual }.disabled(game.fixedSessionActive)
                                .buttonStyle(.plain)
                                .font(.system(size:12,weight:.semibold))
                                .foregroundStyle(game.mode == visual ? Color.black : Color.white)
                                .frame(width:88,height:28)
                                .background(game.mode == visual ? Color.cyan : Color(white:0.28))
                                .clipShape(RoundedRectangle(cornerRadius:6))
                                .overlay(RoundedRectangle(cornerRadius:6)
                                    .strokeBorder(Color.white.opacity(0.30),lineWidth:1))
                        }
                    }
                }
            }
            .controlSize(.small)
            .padding(.horizontal,20).padding(.vertical,10)
            .background(Color(white:0.09))
            HStack(spacing: 0) {
                GeometryReader { geometry in
                    Canvas { context,size in
                        draw(context:context,size:size)
                    }
                    .background(Color(red:0.015,green:0.024,blue:0.052))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged { value in
                        let location=Point2(
                            x:max(0,min(1,Double(value.location.x/max(1,geometry.size.width)))),
                            y:max(0,min(1,Double(value.location.y/max(1,geometry.size.height)))))
                        game.trackFiring(at:location)
                        game.startFiring(at:location)
                    }.onEnded { _ in
                        game.stopFiring()
                    })
                    .overlay(KeyboardCapture(onKey:game.key, onTabPress:game.cycleBattery).allowsHitTesting(false))
                    .onAppear { game.updateViewport(geometry.size) }
                    .onChange(of:geometry.size) { size in game.updateViewport(size) }
                }
                BarrageTelemetry(game: game)
                    .frame(width: 205)
            }
            HStack(spacing:12) {
                Text(game.rules.playProfile != .arcade && game.rules.inputDevice == .keyboard
                    ? "ARROW KEYS AIM  •  SPACE FIRE  •  TAB CHANGE BATTERY  •  P PAUSE  •  RETURN NEXT WAVE"
                    : "DRAG TO FIRE  •  TAB CHANGE BATTERY  •  T TRUCK  •  N NUCLEAR  •  P PAUSE  •  RETURN NEXT WAVE")
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength:6)
                Text(game.message)
                    .foregroundStyle(.orange)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(.system(size:10,weight:.medium,design:.monospaced))
            .padding(.horizontal,16).frame(height:31)
            .background(Color(white:0.075))
        }
        .onReceive(clock) { game.tick($0) }
        .onDisappear { if game.recording { _ = game.finishSession("Window closed") } }
        .onAppear {
            // Legacy scores were saved before initials existed.
            if game.hasUnclaimedHighScore {
                initialsEntry=""
                DispatchQueue.main.async { showInitialsEntry=true }
            }
        }
        .onChange(of:game.gameOver) { ended in
            if ended && game.rules.playProfile == .arcade && game.score > game.recordToBeat && game.score > 0 {
                initialsEntry=""
                showInitialsEntry=true
            }
        }
        .sheet(isPresented:$showInitialsEntry) {
            VStack(alignment:.leading,spacing:14) {
                Text("NEW HIGH SCORE")
                    .font(.system(size:23,weight:.black,design:.monospaced))
                    .foregroundStyle(.cyan)
                Text(String(format:"%06d",game.hasUnclaimedHighScore && !game.gameOver ? game.highScore : game.score))
                    .font(.system(size:36,weight:.heavy,design:.monospaced))
                Text(game.hasUnclaimedHighScore && !game.gameOver ?
                    "Claim your existing record — enter up to three initials" :
                    "Enter your initials (up to 3 letters)")
                    .foregroundStyle(.secondary)
                TextField("ABC",text:$initialsEntry)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size:25,weight:.heavy,design:.monospaced))
                    .onChange(of:initialsEntry) { value in
                        initialsEntry=String(value.uppercased().filter { $0.isLetter }.prefix(3))
                    }
                HStack {
                    Spacer()
                    Button("Save High Score") {
                        game.registerHighScoreInitials(initialsEntry)
                        showInitialsEntry=false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(initialsEntry.isEmpty)
                }
            }
            .padding(26).frame(width:375)
            .interactiveDismissDisabled()
        }
        .sheet(isPresented:$showCustom) {
            CustomGameSettings(rules:$editRules,mode:$editMode,difficulty:$editDifficulty,
                               player:$editPlayer,activePlayer:game.recordingPlayer,trackSession:$editTracking,
                               purpose:$editPurpose,deviceModel:$editDeviceModel,inputHand:$editInputHand,
                               onCancel:{showCustom=false},
                               onApply:{
                                   guard game.finishSession("Custom game applied") else { showCustom=false;return }
                                   game.selectedPlayer = editRules.adapted && editTracking ? editPlayer : nil
                                   game.sessionPurpose = editPurpose
                                   game.sessionDeviceModel = String(editDeviceModel.prefix(120))
                                   game.sessionInputHand = editInputHand
                                   game.rules=editRules
                                   game.mode=editMode
                                   game.difficulty=editDifficulty
                                   game.start()
                                   showCustom=false
                               })
        }
        .sheet(isPresented:$showSaved) {
            VStack(alignment:.leading,spacing:12) {
                Text("SAVED BATTLES").font(.system(.title2,design:.monospaced).bold())
                Text("Restore your defenses, missile positions, scores and wave progress.")
                    .foregroundStyle(.secondary)
                if savedBattles.isEmpty { Text("No saved battles yet.").foregroundStyle(.secondary) }
                ScrollView {
                    VStack(spacing:8) {
                        ForEach(savedBattles) { battle in
                            HStack {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(battle.name).font(.headline)
                                    Text(battle.savedAt.formatted()).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Load") { game.restore(battle);showSaved=false }
                                    .buttonStyle(.borderedProminent)
                                Button("Delete",role:.destructive) {
                                    BattleStore.delete(battle.id)
                                    savedBattles=BattleStore.list()
                                }
                            }.padding(7)
                            Divider()
                        }
                    }
                }
                Button("Close") { showSaved=false }
            }.padding(22).frame(width:530,height:430)
        }
        .alert("VECTOR BARRAGE",isPresented:Binding(
            get:{!saveNotice.isEmpty},set:{if !$0 {saveNotice=""}})) {
                Button("OK") {saveNotice=""}
            } message: {Text(saveNotice)}
    }
    // Scenery is entirely procedural: no external images, and deliberately
    // behind the missile and aircraft layers. Daylight evolves per wave.
    private func drawScenery(context: GraphicsContext,size: CGSize,ground: CGFloat) {
        let w=size.width,h=size.height
        let hour=game.timeOfDay
        // Smooth daylight strength: full brightness around midday, stars at night.
        let sunHeight=sin((hour-6)*Double.pi/12)
        let daylight=max(0,min(1,(sunHeight+0.13)/0.85))
        let twilight=max(0,1-abs(sunHeight)/0.35)
        let night=1-daylight
        let evening=hour >= 12
        let warmth=twilight*(evening ? 1.0 : 0.83)
        let skyTop=Color(red:0.018+daylight*0.20+warmth*0.08,
                         green:0.028+daylight*0.40+warmth*0.07,
                         blue:0.080+daylight*0.57+warmth*0.06)
        let skyBottom=Color(red:0.065+daylight*0.39+warmth*0.27,
                            green:0.12+daylight*0.55+warmth*0.09,
                            blue:0.22+daylight*0.56-warmth*0.05)
        let sky=Path(CGRect(x:0,y:0,width:w,height:ground))
        context.fill(sky,with:.linearGradient(
            Gradient(colors:[skyTop,skyTop.opacity(0.95),skyBottom]),
            startPoint:CGPoint(x:w/2,y:0),endPoint:CGPoint(x:w/2,y:ground)))
        // Vector Drift-style dimensional starfield: fixed stars are seeded from
        // the saved scenery seed, with subtle color, size and independent twinkle.
        let starBrightness=pow(night,1.55)
        if game.rules.starsEnabled && starBrightness > 0.015 {
            for i in 0..<155 {
                let seed=game.scenerySeed
                let u=Double((i*71_827 + seed*31) % 100_003)/100_003
                let v=Double((i*47_123 + seed*17) % 100_019)/100_019
                let px=w*CGFloat(u),py=h*CGFloat(v*0.70)
                let radius=CGFloat(i.isMultiple(of:13) ? 1.5 : i.isMultiple(of:5) ? 1.05 : 0.60)
                let twinkle=0.84+0.16*sin(game.gameSeconds*0.8+Double(i)*1.71)
                let alpha=starBrightness*(0.24+Double(i%7)*0.075)*twinkle
                let tint:Color=i.isMultiple(of:9) ? Color(red:0.73,green:0.82,blue:1) :
                               (i.isMultiple(of:11) ? Color(red:1,green:0.88,blue:0.70) : .white)
                context.fill(Path(ellipseIn:CGRect(x:px-radius,y:py-radius,
                                 width:radius*2,height:radius*2)),
                             with:.color(tint.opacity(alpha)))
            }
        }
        // Sun or moon adds an identifiable time-of-day cue, but remains dim
        // enough not to be mistaken for a bright incoming missile.
        let sunX=w*CGFloat(0.12+0.76*max(0,min(1,(hour-6)/12)))
        let sunY=h*CGFloat(0.72-max(0,sunHeight)*0.54)
        if daylight > 0.035 {
            let disc=Path(ellipseIn:CGRect(x:sunX-15,y:sunY-15,width:30,height:30))
            context.fill(disc,with:.color(Color(red:1,green:0.84,blue:0.58).opacity(daylight*0.54)))
        } else {
            let moon=Path(ellipseIn:CGRect(x:w*0.76-8,y:h*0.20-8,width:16,height:16))
            context.fill(moon,with:.color(Color(red:0.78,green:0.87,blue:1).opacity(0.35)))
        }
        // Slow clouds cross the playfield independent of missiles and waves.
        let cloudAlpha=0.13+daylight*0.23
        if game.rules.cloudsEnabled {
        for layer in 0..<7 {
            let speed=0.0018+Double(layer%3)*0.0008
            let base=Double(layer)*0.19-0.18
            let x=w*CGFloat((base+game.gameSeconds*speed).truncatingRemainder(dividingBy:1.5))
            let y=h*CGFloat(0.13+Double((layer*13)%17)*0.025)
            let cw=w*CGFloat(0.10+Double(layer%3)*0.029)
            var cloud=Path()
            cloud.addEllipse(in:CGRect(x:x,y:y+14,width:cw,height:18))
            cloud.addEllipse(in:CGRect(x:x+cw*0.12,y:y+4,width:cw*0.49,height:27))
            cloud.addEllipse(in:CGRect(x:x+cw*0.43,y:y,width:cw*0.41,height:29))
            cloud.addEllipse(in:CGRect(x:x+cw*0.68,y:y+9,width:cw*0.31,height:21))
            context.fill(cloud,with:.color(Color(red:0.78,green:0.85,blue:0.92).opacity(cloudAlpha)))
        }
        }
        // More natural, irregular ridges: sampled at 90 points per layer and
        // interpolated smoothly. Back ridge is lighter for aerial perspective.
        for layer in 0..<3 {
            let base=layer == 0 ? 0.707 : layer == 1 ? 0.780 : 0.834
            let amplitude=layer == 0 ? 0.078 : layer == 1 ? 0.052 : 0.027
            let tint:Color
            if layer == 0 {
                tint=Color(red:0.11+daylight*0.34,green:0.20+daylight*0.35,
                           blue:0.31+daylight*0.30)
            } else if layer == 1 {
                tint=Color(red:0.055+daylight*0.23,green:0.13+daylight*0.27,
                           blue:0.22+daylight*0.26)
            } else {
                tint=Color(red:0.025+daylight*0.12,green:0.07+daylight*0.17,
                           blue:0.13+daylight*0.17)
            }
            var ridge=Path()
            ridge.move(to:CGPoint(x:0,y:ground))
            let samples=100
            for i in 0...samples {
                let x=Double(i)/Double(samples)
                let phase=Double(game.scenerySeed%997)*0.001+Double(layer)*1.7
                // Broad ridges, intermediate peaks and very small uneven edges.
                let broad=0.52*sin(x*12.7+phase)+0.31*sin(x*27.3-phase*1.4)
                let peaks=0.19*abs(sin(x*49+phase*2.3)) + 0.10*sin(x*85-phase*0.7)
                let altitude=base-amplitude*(broad+peaks)
                ridge.addLine(to:CGPoint(x:w*CGFloat(x),y:h*CGFloat(altitude)))
            }
            ridge.addLine(to:CGPoint(x:w,y:ground))
            ridge.closeSubpath()
            context.fill(ridge,with:.color(tint))
        }
        // Dark foreground and spaced ridgeline markers convey depth.
        for i in 0..<26 {
            let x=w*CGFloat(i)/25
            let height=CGFloat(8+(i*19)%25)
            context.fill(Path(CGRect(x:x-3,y:ground-height-5,width:7,height:height)),
                with:.color(Color(red:0.025+daylight*0.13,green:0.065+daylight*0.16,
                                  blue:0.11+daylight*0.19).opacity(0.61)))
            if night > 0.25 && i.isMultiple(of:4) {
                context.fill(Path(CGRect(x:x,y:ground-height+1,width:2,height:2)),
                             with:.color(Color.orange.opacity(night*0.40)))
            }
        }
    }

    private func draw(context: GraphicsContext, size: CGSize) {
        var ctx = context
        let w=size.width, h=size.height
        if game.screenShake > 0 && game.mode == .modern && !game.rules.reducedFlash && !game.rules.quietEffects {
            let amplitude=CGFloat(game.screenShake*9)
            let clock=Date().timeIntervalSinceReferenceDate
            ctx.translateBy(x:sin(clock*83)*amplitude,y:cos(clock*67)*amplitude*0.55)
        }
        let cyan=Color(red:0.26,green:0.85,blue:1.0)
        let orange=Color(red:1,green:0.5,blue:0.24)
        let modern=game.mode == .modern
        func point(_ v:Point2) -> CGPoint { CGPoint(x:v.x*w,y:v.y*h) }
        func line(_ a:CGPoint,_ b:CGPoint,_ color:Color,_ width:CGFloat=1.5) {
            var path=Path()
            path.move(to:a);path.addLine(to:b)
            ctx.stroke(path,with:.color(color),lineWidth:width)
        }
        let ground=h*0.88
        if modern {
            if game.rules.sceneryEnabled { drawScenery(context:ctx,size:size,ground:ground) }
            for i in 1..<12 {
                let y=h*CGFloat(i)/12
                line(CGPoint(x:0,y:y),CGPoint(x:w,y:y),cyan.opacity(0.045),0.65)
            }
            for i in 1..<18 {
                let x=w*CGFloat(i)/18
                line(CGPoint(x:x,y:0),CGPoint(x:x,y:h),cyan.opacity(0.040),0.65)
            }
        }
        line(CGPoint(x:0,y:ground),CGPoint(x:w,y:ground),cyan,2)
        let threatened=game.threatenedCityIndices
        for i in 0..<6 {
            let x=w*game.cityLocations[i]
            // Uniform 10% increase in city footprint and height around ground.
            let cityScale:CGFloat=1.10
            var cityCtx=ctx
            cityCtx.translateBy(x:x,y:ground)
            cityCtx.scaleBy(x:cityScale,y:cityScale)
            cityCtx.translateBy(x:-x,y:-ground)
            let cityInDanger=threatened.contains(i)
            let ink:Color=cityInDanger ? (game.proximityPulseOn ? .red : .orange) :
                                (modern ? cyan : .green)
            if game.cities[i] {
                if cityInDanger {
                    let warning=CGRect(x:x-31,y:ground-66,width:62,height:66)
                    cityCtx.stroke(Path(roundedRect:warning,cornerRadius:4),
                        with:.color(.red.opacity(game.proximityPulseOn ? 0.84 : 0.42)),
                        lineWidth:game.proximityPulseOn ? 2.4 : 1.2)
                }
                let pedestal=CGRect(x:x-24,y:ground-6,width:48,height:6)
                cityCtx.fill(Path(pedestal),with:.color(Color(red:0.06,green:0.23,blue:0.30)))
                cityCtx.stroke(Path(pedestal),with:.color(ink.opacity(0.72)),lineWidth:1)
                // Each city has its own skyscraper heights and architectural detail.
                let heights:[CGFloat]=[18,30,23,41,25,19]
                for j in 0..<6 {
                    let buildingHeight=heights[(j+i*2)%heights.count]
                    let rect=CGRect(x:x-22+CGFloat(j)*7.4,y:ground-6-buildingHeight,
                                    width:6.5,height:buildingHeight)
                    cityCtx.fill(Path(rect),with:.color(Color(red:0.035,green:0.12,blue:0.20).opacity(modern ? 0.95 : 0.6)))
                    cityCtx.stroke(Path(rect),with:.color(ink.opacity(modern ? 0.86 : 1)),lineWidth:1)
                    if modern {
                        for k in 0..<Int(buildingHeight/9) {
                            let window=CGRect(x:rect.minX+2,y:rect.maxY-6-CGFloat(k)*8,width:2,height:2)
                            cityCtx.fill(Path(window),with:.color(Color(red:0.99,green:0.76,blue:0.37).opacity(0.65)))
                        }
                    }
                }
                // Command antenna on the tallest local tower.
                line(CGPoint(x:x+0.5,y:ground-47),CGPoint(x:x+0.5,y:ground-54),ink,1.1)
                cityCtx.fill(Path(ellipseIn:CGRect(x:x-1.2,y:ground-56,width:3,height:3)),
                         with:.color(.orange))
            } else {
                cityCtx.fill(Path(CGRect(x:x-22,y:ground-5,width:44,height:5)),
                         with:.color(.red.opacity(0.22)))
                for j in 0..<5 {
                    let left=x-19+CGFloat(j)*9
                    line(CGPoint(x:left,y:ground-4),
                         CGPoint(x:left+CGFloat((j%3)-1)*4,y:ground-10-CGFloat((j*7)%13)),
                         orange.opacity(0.85),1.5)
                }
            }
        }
        // Compact Patriot-style surface-to-air defense units: four angled
        // canister tubes, stabilizers, articulated pedestal and control cab.
        // Vehicle is 20% smaller than the preceding v1.2.6 model (72% of the
        // original drawing scale); firing origin and hit logic stay unchanged.
        for i in 0..<3 {
            let x=w*game.batteries[i]
            let armed=i == game.selected
            let lowAmmo=game.isLowAmmo(i)
            let isEmpty=game.ammo[i] == 0
            let baseInk:Color=lowAmmo ? (isEmpty ? .red : .orange) :
                                  (armed ? .white : cyan.opacity(0.80))
            var vehicle=ctx
            vehicle.translateBy(x:x,y:ground)
            vehicle.scaleBy(x:0.72,y:0.72)
            let chassis=Path(roundedRect:CGRect(x:-34,y:-14,width:68,height:14),cornerRadius:2)
            vehicle.fill(chassis,with:.color(Color(red:0.035,green:0.13,blue:0.19)))
            vehicle.stroke(chassis,with:.color(baseInk),lineWidth:1.4)
            // Six-wheel platform and mechanical suspension.
            for wheelX in [-26.0,-16.0,16.0,26.0] {
                let wheel=Path(ellipseIn:CGRect(x:wheelX-4,y:-7,width:8,height:8))
                vehicle.fill(wheel,with:.color(Color(red:0.018,green:0.05,blue:0.07)))
                vehicle.stroke(wheel,with:.color(baseInk.opacity(0.78)),lineWidth:1)
            }
            // Electronics/control unit with narrow side window.
            let cab=Path(roundedRect:CGRect(x:-32,y:-27,width:17,height:13),cornerRadius:2)
            vehicle.fill(cab,with:.color(Color(red:0.07,green:0.20,blue:0.25)))
            vehicle.stroke(cab,with:.color(baseInk),lineWidth:1.1)
            vehicle.fill(Path(CGRect(x:-28,y:-24,width:9,height:4)),
                         with:.color(cyan.opacity(0.50)))
            // Stabilizer legs and turntable.
            var stabilizers=Path()
            stabilizers.move(to:CGPoint(x:-25,y:-12))
            stabilizers.addLine(to:CGPoint(x:-40,y:-3))
            stabilizers.move(to:CGPoint(x:25,y:-12))
            stabilizers.addLine(to:CGPoint(x:40,y:-3))
            vehicle.stroke(stabilizers,with:.color(baseInk.opacity(0.65)),lineWidth:1.5)
            vehicle.fill(Path(CGRect(x:-13,y:-21,width:26,height:5)),
                         with:.color(Color(red:0.09,green:0.24,blue:0.30)))
            var strut=Path()
            strut.move(to:CGPoint(x:-5,y:-21))
            strut.addLine(to:CGPoint(x:4,y:-37))
            strut.addLine(to:CGPoint(x:17,y:-34))
            vehicle.stroke(strut,with:.color(baseInk),lineWidth:2.2)
            // Four stacked sealed launch canisters rise at a modest angle.
            // Drawn in side profile rather than as a generic upright bunker.
            for tube in 0..<4 {
                let vertical=CGFloat(tube)*5.9
                var canister=Path()
                canister.move(to:CGPoint(x:-5,y:-34-vertical))
                canister.addLine(to:CGPoint(x:8,y:-59-vertical))
                canister.addLine(to:CGPoint(x:17,y:-55-vertical))
                canister.addLine(to:CGPoint(x:4,y:-30-vertical))
                canister.closeSubpath()
                vehicle.fill(canister,with:.color(Color(red:0.075,green:0.18,blue:0.23)))
                vehicle.stroke(canister,with:.color(baseInk),lineWidth:1.25)
                // Metallic end cap and latch detail on each tube.
                var cap=Path()
                cap.move(to:CGPoint(x:8,y:-59-vertical))
                cap.addLine(to:CGPoint(x:17,y:-55-vertical))
                vehicle.stroke(cap,with:.color(armed ? .white : cyan.opacity(0.56)),lineWidth:2)
            }
            // Radar/communications mast and ready-status lamp.
            var aerial=Path()
            aerial.move(to:CGPoint(x:-25,y:-27))
            aerial.addLine(to:CGPoint(x:-25,y:-41))
            aerial.move(to:CGPoint(x:-30,y:-38))
            aerial.addLine(to:CGPoint(x:-20,y:-38))
            vehicle.stroke(aerial,with:.color(baseInk.opacity(0.70)),lineWidth:1)
            vehicle.fill(Path(ellipseIn:CGRect(x:-27,y:-44,width:4,height:4)),
                         with:.color(lowAmmo ? .red : .green))
            if armed {
                vehicle.stroke(Path(ellipseIn:CGRect(x:-45,y:-76,width:90,height:83)),
                               with:.color(lowAmmo ? .orange.opacity(0.72) : cyan.opacity(0.34)),
                               lineWidth:1.4)
            }
            if lowAmmo {
                ctx.draw(Text(isEmpty ? "EMPTY" : "LOW AMMO")
                    .font(.system(size:10,weight:.heavy,design:.monospaced))
                    .foregroundColor(isEmpty ? .red : .orange),
                    at:CGPoint(x:x,y:ground-68))
            }
        }
        // City destruction: ignition flash, expanding pressure ring,
        // towering mushroom cloud and numerous deterministic debris fragments.
        for detonation in game.nuclear {
            let p=point(detonation.point)
            let t=detonation.age
            let life=max(0.0,1.0-t/2.6)
            let rise=CGFloat(min(1.0,t/1.5))*h*0.39
            let blastRadius=CGFloat(14+t*160)
            let fire=Color(red:1,green:0.52,blue:0.10)
            let outer=Path(ellipseIn:CGRect(x:p.x-blastRadius,y:p.y-blastRadius,
                                             width:2*blastRadius,height:2*blastRadius))
            ctx.stroke(outer,with:.color(.white.opacity(life*0.92)),lineWidth:4)
            ctx.stroke(Path(ellipseIn:CGRect(x:p.x-blastRadius*0.80,y:p.y-blastRadius*0.80,
                             width:blastRadius*1.6,height:blastRadius*1.6)),
                       with:.color(fire.opacity(life*0.75)),lineWidth:6)
            let stem=CGRect(x:p.x-18-CGFloat(t)*11,y:p.y-rise*0.85,
                            width:36+CGFloat(t)*22,height:rise*0.85)
            ctx.fill(Path(roundedRect:stem,cornerRadius:15),
                     with:.color(fire.opacity(life*0.5)))
            let cloudWidth=CGFloat(42+t*58)
            let cloud=CGRect(x:p.x-cloudWidth,y:p.y-rise-cloudWidth*0.38,
                             width:cloudWidth*2,height:cloudWidth*0.8)
            ctx.fill(Path(ellipseIn:cloud),
                     with:.radialGradient(Gradient(colors:[
                        .white.opacity(life*0.88),Color.yellow.opacity(life*0.78),
                        fire.opacity(life*0.55),.clear]),
                        center:CGPoint(x:p.x,y:p.y-rise),startRadius:0,endRadius:cloudWidth))
            for n in 0..<32 {
                let angle=Double(n)*2*Double.pi/32
                let spread=CGFloat(28+t*Double(50+(n*19)%125))
                let px=p.x+CGFloat(cos(angle))*spread
                let py=p.y+CGFloat(sin(angle))*spread*0.78-CGFloat(t)*20
                let part=Path(ellipseIn:CGRect(x:px-2.4,y:py-2.4,width:4.8,height:4.8))
                ctx.fill(part,with:.color((n.isMultiple(of:3) ? Color.white : fire).opacity(life)))
            }
            if t < 0.55 && !game.rules.quietEffects {
                let flashEnvelope=pow(max(0,1-t/0.55),1.7)
                let maxAlpha=game.rules.reducedFlash ? 0.16 : 0.80
                ctx.fill(Path(CGRect(x:0,y:0,width:w,height:h)),
                         with:.color(.white.opacity(maxAlpha*flashEnvelope)))
            }
        }
        if let transport=game.supplyTruck {
            // Three-second vehicle transfer left to center to right.
            let t=transport.progress
            let x=w*(t < 0.5 ? 0.07+(0.50-0.07)*t*2 :
                                0.50+(0.93-0.50)*(t-0.5)*2)
            let y=ground-8
            let body=CGRect(x:x-20,y:y-13,width:40,height:13)
            ctx.fill(Path(roundedRect:body,cornerRadius:2),
                     with:.color(Color(red:0.34,green:0.46,blue:0.44)))
            ctx.stroke(Path(body),with:.color(.white.opacity(0.72)),lineWidth:1)
            ctx.fill(Path(CGRect(x:x+8,y:y-22,width:10,height:9)),
                     with:.color(Color(red:0.20,green:0.34,blue:0.38)))
            for dx in [-12.0,13.0] {
                ctx.fill(Path(ellipseIn:CGRect(x:x+dx-5,y:y-2,width:10,height:10)),
                         with:.color(.black))
                ctx.stroke(Path(ellipseIn:CGRect(x:x+dx-5,y:y-2,width:10,height:10)),
                           with:.color(.cyan.opacity(0.7)),lineWidth:1.5)
            }
            ctx.draw(Text("AMMO TRANSFER \(Int((1-t)*3+0.99))s")
                     .font(.system(size:10,weight:.bold,design:.monospaced))
                     .foregroundColor(.white),
                     at:CGPoint(x:x,y:y-35))
        }
        for shot in game.atomicShots {
            let p=point(shot.point),origin=CGPoint(x:w*game.batteries[shot.battery],y:ground)
            var trail=Path()
            trail.move(to:origin);trail.addLine(to:p)
            ctx.stroke(trail,with:.color(.orange.opacity(0.8)),lineWidth:3)
            ctx.fill(Path(ellipseIn:CGRect(x:p.x-7,y:p.y-13,width:14,height:26)),
                     with:.color(.white))
            ctx.stroke(Path(ellipseIn:CGRect(x:p.x-12,y:p.y-12,width:24,height:24)),
                       with:.color(.orange),lineWidth:2)
        }
        for fx in game.atomicBursts {
            let p=point(fx.point)
            let remain=max(0,1-fx.age/1.45)
            let radius=CGFloat(24+fx.age*150)
            let ring=Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,
                                            width:radius*2,height:radius*2))
            ctx.fill(ring,with:.color(.orange.opacity(remain*0.15)))
            ctx.stroke(ring,with:.color(.white.opacity(remain)),lineWidth:5)
            ctx.draw(Text("ATOMIC INTERCEPT  ×\(fx.intercepted)")
                        .font(.system(size:16,weight:.heavy,design:.monospaced))
                        .foregroundColor(.yellow.opacity(remain)),
                     at:CGPoint(x:p.x,y:p.y-radius-17))
        }
        if let aircraft=game.bomber {
            let p=point(aircraft.point)
            // A clear side-on flying-wing profile, drawn procedurally and
            // mirrored with the actual flight direction.
            var profileContext=ctx
            profileContext.translateBy(x:p.x,y:p.y)
            profileContext.scaleBy(x:aircraft.direction >= 0 ? 1 : -1,y:1)
            var fuselage=Path()
            fuselage.move(to:CGPoint(x:53,y:0))
            fuselage.addQuadCurve(to:CGPoint(x:25,y:-9),control:CGPoint(x:47,y:-6))
            fuselage.addLine(to:CGPoint(x:6,y:-14))
            fuselage.addLine(to:CGPoint(x:-30,y:-14))
            fuselage.addLine(to:CGPoint(x:-48,y:-10))
            fuselage.addLine(to:CGPoint(x:-57,y:-4))
            fuselage.addLine(to:CGPoint(x:-46,y:0))
            fuselage.addLine(to:CGPoint(x:-22,y:4))
            fuselage.addLine(to:CGPoint(x:10,y:4))
            fuselage.addLine(to:CGPoint(x:36,y:3))
            fuselage.closeSubpath()
            profileContext.fill(fuselage,with:.color(Color(red:0.13,green:0.20,blue:0.29)))
            profileContext.stroke(fuselage,with:.color(.white.opacity(0.91)),lineWidth:1.8)
            // Wing is swept away from the camera; nose/cockpit and two engine
            // outlets establish a side profile rather than an overhead triangle.
            var wing=Path()
            wing.move(to:CGPoint(x:11,y:-6))
            wing.addLine(to:CGPoint(x:-18,y:-24))
            wing.addLine(to:CGPoint(x:-46,y:-25))
            wing.addLine(to:CGPoint(x:-24,y:-10))
            wing.closeSubpath()
            profileContext.fill(wing,with:.color(Color(red:0.22,green:0.29,blue:0.39)))
            profileContext.stroke(wing,with:.color(.cyan.opacity(0.70)),lineWidth:1.4)
            profileContext.fill(Path(roundedRect:CGRect(x:26,y:-3,width:16,height:5),cornerRadius:2),
                with:.color(Color(red:0.42,green:0.66,blue:0.75).opacity(0.87)))
            for y in [-10.0,-5.0] {
                profileContext.fill(Path(CGRect(x:-49,y:y,width:9,height:3)),
                    with:.color(Color(red:0.34,green:0.55,blue:0.61)))
            }
            profileContext.stroke(Path(CGRect(x:-20,y:-15,width:18,height:3)),
                with:.color(.orange.opacity(0.7)),lineWidth:0.7)
            ctx.draw(Text("STEALTH BOMBER")
                    .font(.system(size:10,weight:.bold,design:.monospaced))
                    .foregroundColor(.orange),
                    at:CGPoint(x:p.x,y:p.y-43))
        }
        // Bombs retain aircraft momentum before accelerating downward,
        // creating a visibly curved path rather than an aimed missile line.
        for bomb in game.fallingBombs {
            let p=point(bomb.point)
            let tail=CGPoint(x:p.x-bomb.velocityX*w*0.13,
                             y:p.y-bomb.velocityY*h*0.13)
            line(tail,p,.orange.opacity(0.75),1.7)
            let angle=atan2(bomb.velocityY*h,bomb.velocityX*w)
            var bodyContext=ctx
            bodyContext.translateBy(x:p.x,y:p.y)
            bodyContext.rotate(by:.radians(angle))
            let casing=Path(roundedRect:CGRect(x:-9,y:-3.5,width:18,height:7),cornerRadius:3)
            bodyContext.fill(casing,with:.color(Color(red:0.78,green:0.80,blue:0.85)))
            bodyContext.stroke(casing,with:.color(.white),lineWidth:1)
            var fins=Path()
            fins.move(to:CGPoint(x:-6,y:-3))
            fins.addLine(to:CGPoint(x:-11,y:-7))
            fins.move(to:CGPoint(x:-6,y:3))
            fins.addLine(to:CGPoint(x:-11,y:7))
            bodyContext.stroke(fins,with:.color(.orange),lineWidth:1.5)
        }
        for fx in game.bomberExplosions {
            let p=point(fx.point)
            let fade=max(0,1-fx.age/1.4)
            let radius=CGFloat(20+fx.age*120)
            ctx.fill(Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,
                     width:radius*2,height:radius*2)),
                     with:.radialGradient(Gradient(colors:[
                         .white.opacity(fade),.yellow.opacity(fade*0.85),
                         .orange.opacity(fade*0.55),.clear]),
                         center:p,startRadius:0,endRadius:radius))
            ctx.stroke(Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,
                       width:radius*2,height:radius*2)),
                       with:.color(.white.opacity(fade)),lineWidth:4)
            for i in 0..<20 {
                let angle=Double(i)*Double.pi/10
                let distance=CGFloat(14+fx.age*Double(35+(i*13)%82))
                let dot=CGPoint(x:p.x+cos(angle)*distance,y:p.y+sin(angle)*distance)
                ctx.fill(Path(ellipseIn:CGRect(x:dot.x-2,y:dot.y-2,width:4,height:4)),
                         with:.color(.orange.opacity(fade)))
            }
        }
        // Larger, short-lived impact signatures give immediate kill confirmation.
        for fx in game.impacts {
            let p = point(fx.point)
            let life = max(0.0, 1.0-fx.age/0.85)
            let radius = CGFloat(12 + fx.age * (fx.danger ? 65 : 48))
            let ink: Color = fx.danger ? .red : .orange
            ctx.stroke(Path(ellipseIn: CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)),
                       with:.color(ink.opacity(life*0.8)),lineWidth:modern ? 2.8 : 1.6)
            if modern {
                for n in 0..<8 {
                    let angle = Double(n)*Double.pi/4.0
                    let reach = radius*(0.75+CGFloat(n%3)*0.15)
                    let dot = CGPoint(x:p.x + CGFloat(cos(angle))*reach,
                                      y:p.y + CGFloat(sin(angle))*reach)
                    ctx.fill(Path(ellipseIn:CGRect(x:dot.x-1.6,y:dot.y-1.6,width:3.2,height:3.2)),
                             with:.color((fx.danger ? Color.red : Color.yellow).opacity(life)))
                }
            }
            if fx.points > 0 && fx.age < 0.65 {
                ctx.draw(Text("+\(fx.points)").font(.system(size:13,weight:.bold,design:.monospaced))
                    .foregroundColor(.white.opacity(life)),
                    at:CGPoint(x:p.x,y:p.y-24-CGFloat(fx.age)*28))
            }
        }
        // A three-stage armored meteor with irregular, rotating, cratered rock
        // geometry, orange heat wake and clear 3/2/1 damage ticks.
        for meteor in game.meteors {
            let p=point(meteor.point)
            let direction=meteor.target
            let delta=CGVector(dx:direction.x-meteor.point.x,dy:direction.y-meteor.point.y)
            let mag=max(0.00001,hypot(delta.dx,delta.dy))
            let heatTail=CGPoint(x:p.x-CGFloat(delta.dx/mag)*43,
                                 y:p.y-CGFloat(delta.dy/mag)*43)
            line(heatTail,p,Color.orange.opacity(0.64),4.5)
            var rockCtx=ctx
            rockCtx.translateBy(x:p.x,y:p.y)
            rockCtx.rotate(by:.radians(meteor.rotation))
            var rock=Path()
            let sides=11
            for i in 0..<sides {
                let angle=Double(i)*2*Double.pi/Double(sides)
                let radius=CGFloat(23+(i*17%11)-5)
                let v=CGPoint(x:cos(angle)*radius,y:sin(angle)*radius)
                if i == 0 { rock.move(to:v) } else { rock.addLine(to:v) }
            }
            rock.closeSubpath()
            rockCtx.fill(rock,with:.color(Color(red:0.30,green:0.29,blue:0.34)))
            rockCtx.stroke(rock,with:.color(meteor.health == 1 ? .orange : .white.opacity(0.85)),
                          lineWidth:meteor.health == 1 ? 3 : 1.8)
            for i in 0..<6 {
                let a=Double(i)*Double.pi/3
                let center=CGPoint(x:CGFloat(cos(a))*11,y:CGFloat(sin(a))*11)
                let r=CGFloat(3+i%3)
                rockCtx.stroke(Path(ellipseIn:CGRect(x:center.x-r,y:center.y-r,
                              width:r*2,height:r*2)),
                              with:.color(Color.black.opacity(0.58)),lineWidth:1.8)
            }
            // Cracks grow as armor is stripped.
            if meteor.health < 3 {
                var crack=Path()
                crack.move(to:CGPoint(x:-17,y:-10))
                crack.addLine(to:CGPoint(x:-5,y:-3))
                crack.addLine(to:CGPoint(x:1,y:7))
                crack.addLine(to:CGPoint(x:18,y:13))
                rockCtx.stroke(crack,with:.color(.orange),lineWidth:meteor.health == 1 ? 3 : 1.7)
            }
            for i in 0..<3 {
                let x=p.x+CGFloat(i-1)*13
                let dot=CGRect(x:x-4,y:p.y-40,width:8,height:8)
                ctx.fill(Path(ellipseIn:dot),
                    with:.color(i < meteor.health ? .orange : Color.white.opacity(0.2)))
                ctx.stroke(Path(ellipseIn:dot),with:.color(.white.opacity(0.55)),lineWidth:0.8)
            }
            ctx.draw(Text("METEOR")
                .font(.system(size:10,weight:.heavy,design:.monospaced))
                .foregroundColor(.orange),
                at:CGPoint(x:p.x,y:p.y-57))
        }
        for breakup in game.meteorBreakups {
            let p=point(breakup.point)
            let fade=max(0,1-breakup.age/1.7)
            let radius=CGFloat(18+breakup.age*124)
            let ring=Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,
                                           width:radius*2,height:radius*2))
            ctx.stroke(ring,with:.color(.white.opacity(fade)),lineWidth:4)
            ctx.fill(ring,with:.color(Color.orange.opacity(fade*0.11)))
            for i in 0..<27 {
                let a=Double(i)*Double.pi*2/27
                let spread=CGFloat(10+breakup.age*Double(40+(i*19)%91))
                let fragment=CGPoint(x:p.x+cos(a)*spread,y:p.y+sin(a)*spread)
                let piece=Path(ellipseIn:CGRect(x:fragment.x-3,y:fragment.y-3,
                                                 width:6,height:6))
                ctx.fill(piece,with:.color((i.isMultiple(of:3) ? Color.white : .orange).opacity(fade)))
            }
        }
        for missile in game.hostiles {
            let p=point(missile.point)
            let source=point(missile.origin)
            if game.rules.adapted && game.rules.targetSize > 100 {
                let radius = CGFloat(9 * Double(game.rules.targetSize)/100)
                ctx.stroke(Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)),
                           with:.color(.white.opacity(0.88)),lineWidth:2.0)
            }
            let delta=CGVector(dx:p.x-source.x,dy:p.y-source.y)
            let length=max(1,hypot(delta.dx,delta.dy))
            let ux=delta.dx/length, uy=delta.dy/length
            let ink:Color=missile.meteorFragment == true ? .yellow :
                            (missile.splits ? .orange : .red)
            line(source,p,ink.opacity(0.55),modern ? 1.5 : 1.2)
            let tail=CGPoint(x:p.x-ux*26,y:p.y-uy*26)
            line(tail,p,ink,modern ? 3 : 1.6)
            if modern {
                line(CGPoint(x:p.x-ux*13,y:p.y-uy*13),p,.white.opacity(0.82),1.3)
                if missile.meteorFragment == true {
                    var shard=Path()
                    shard.move(to:CGPoint(x:p.x+ux*9,y:p.y+uy*9))
                    shard.addLine(to:CGPoint(x:p.x-uy*7-ux*5,y:p.y+ux*7-uy*5))
                    shard.addLine(to:CGPoint(x:p.x+uy*5-ux*8,y:p.y-ux*5-uy*8))
                    shard.closeSubpath()
                    ctx.fill(shard,with:.color(Color(red:0.78,green:0.44,blue:0.17)))
                    ctx.stroke(shard,with:.color(.yellow),lineWidth:1.1)
                    continue
                }
                // Sharp arrowhead / fins, clearly distinguish MIRVs.
                var body=Path()
                body.move(to:CGPoint(x:p.x+ux*7,y:p.y+uy*7))
                body.addLine(to:CGPoint(x:p.x-ux*6-uy*4,y:p.y-uy*6+ux*4))
                body.addLine(to:CGPoint(x:p.x-ux*2,y:p.y-uy*2))
                body.addLine(to:CGPoint(x:p.x-ux*6+uy*4,y:p.y-uy*6-ux*4))
                body.closeSubpath()
                ctx.fill(body,with:.color(missile.splits ? .yellow : Color(red:1,green:0.77,blue:0.53)))
                if missile.splits {
                    ctx.stroke(Path(ellipseIn:CGRect(x:p.x-8,y:p.y-8,width:16,height:16)),
                               with:.color(orange.opacity(0.65)),lineWidth:1)
                }
            } else {
                ctx.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(.white))
            }
        }
        for shot in game.defenses {
            let p=point(shot.point)
            let start=point(shot.origin)
            let delta=CGVector(dx:p.x-start.x,dy:p.y-start.y)
            let length=max(1,hypot(delta.dx,delta.dy))
            let ux=delta.dx/length, uy=delta.dy/length
            line(start,p,cyan.opacity(0.40),1.2)
            line(CGPoint(x:p.x-ux*23,y:p.y-uy*23),p,cyan,modern ? 3.4 : 2)
            ctx.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.white))
            if modern {
                ctx.stroke(Path(ellipseIn:CGRect(x:p.x-7,y:p.y-7,width:14,height:14)),
                           with:.color(cyan.opacity(0.56)),lineWidth:1)
            }
        }
        // Immediate launch flare makes the click feel connected to the shot.
        for flare in game.launches {
            let p=point(flare.point)
            let fade=max(0,1-flare.age/0.28)
            let r=CGFloat(6+flare.age*48)
            ctx.stroke(Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2)),
                       with:.color(.white.opacity(fade*0.9)),lineWidth:2)
            ctx.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),
                     with:.color(.orange.opacity(fade)))
        }
        for blast in game.bursts {
            let p=point(blast.point),r=CGFloat(blast.radius)*min(w,h)
            let ring=Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r))
            ctx.fill(ring,with:.color((blast.hostile ? orange : cyan).opacity(modern ? 0.16 : 0.09)))
            ctx.stroke(ring,with:.color(blast.hostile ? orange : .white),lineWidth:modern ? 2.8 : 1.7)
        }
        if game.meteorFlash > 0 && !game.rules.quietEffects {
            let flashOpacity = game.meteorFlash * (game.rules.reducedFlash ? 0.20 : 0.62)
            ctx.fill(Path(CGRect(x:0,y:0,width:w,height:h)),
                     with:.color(Color.white.opacity(flashOpacity)))
        }
        if modern && game.battlePulse > 0 && !game.rules.quietEffects {
            let danger=game.impacts.contains(where: { $0.danger && $0.age < 0.24 })
            ctx.fill(Path(CGRect(x:0,y:0,width:w,height:h)),
                     with:.color((danger ? Color.red : Color.white).opacity(game.battlePulse*0.14)))
        }
        if let bonus = game.tripleBonus {
            let remaining = max(0,1-bonus.age/1.65)
            let emphasis = CGFloat(1 + 0.13*max(0,1-bonus.age/0.25))
            let center=CGPoint(x:w*0.50,y:h*0.22)
            let banner=CGRect(x:center.x-180,y:center.y-46,width:360,height:94)
            ctx.fill(Path(roundedRect:banner,cornerRadius:10),
                     with:.color(Color.black.opacity(remaining*0.72)))
            ctx.stroke(Path(roundedRect:banner,cornerRadius:10),
                       with:.color(Color.orange.opacity(remaining*0.9)),lineWidth:2.5)
            ctx.draw(Text("×\(bonus.count) MULTI-INTERCEPT")
                     .font(.system(size:CGFloat(25)*emphasis,weight:.black,design:.monospaced))
                     .foregroundColor(.white.opacity(remaining)),
                     at:CGPoint(x:center.x,y:center.y-14))
            ctx.draw(Text("+\(bonus.points) BONUS")
                     .font(.system(size:20,weight:.heavy,design:.monospaced))
                     .foregroundColor(.yellow.opacity(remaining)),
                     at:CGPoint(x:center.x,y:center.y+22))
        }
        let cursor=point(game.aim)
        line(CGPoint(x:cursor.x-12,y:cursor.y),CGPoint(x:cursor.x-4,y:cursor.y),cyan)
        line(CGPoint(x:cursor.x+4,y:cursor.y),CGPoint(x:cursor.x+12,y:cursor.y),cyan)
        line(CGPoint(x:cursor.x,y:cursor.y-12),CGPoint(x:cursor.x,y:cursor.y-4),cyan)
        line(CGPoint(x:cursor.x,y:cursor.y+4),CGPoint(x:cursor.x,y:cursor.y+12),cyan)
        if modern {
            ctx.stroke(Path(ellipseIn:CGRect(x:cursor.x-16,y:cursor.y-16,width:32,height:32)),
                       with:.color(cyan.opacity(0.34)),lineWidth:0.9)
        }
        if !game.running || game.paused || game.waiting {
            let heading=game.gameOver ? "GAME OVER" : game.paused ? "PAUSED" :
                game.waiting ? "WAVE CLEARED" : "VECTOR BARRAGE"
            let sub=game.gameOver ? "RETURN TO RESTART" : game.paused ? "P TO RESUME" : "PRESS RETURN"
            ctx.draw(Text(heading).font(.system(size:38,weight:.black,design:.monospaced)).foregroundColor(.white),
                at:CGPoint(x:w/2,y:h*0.35))
            ctx.draw(Text(sub).font(.system(size:15,weight:.bold,design:.monospaced)).foregroundColor(cyan),
                at:CGPoint(x:w/2,y:h*0.43))
        }
    }
}

private struct BarrageTelemetry: View {
    @ObservedObject var game: BarrageGame
    private let amber = Color(red: 1, green: 0.72, blue: 0.40)
    private let ice = Color(red: 0.72, green: 0.91, blue: 1)
    private let muted = Color.white.opacity(0.60)

    var body: some View {
        GeometryReader { geo in
            // Vector Drift's compact hierarchy: amber micro-labels, large
            // right-aligned numbers, thin rules and understated glass.
            VStack(alignment: .trailing, spacing: 0) {
                Text("VECTOR BARRAGE  //  TELEMETRY")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(amber)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer().frame(height: 15)
                label("CURRENT SCORE")
                big(String(format: "%06d",game.score),size:28)
                HStack(spacing:6) {
                    Text("HIGH SCORE")
                        .font(.system(size:9,weight:.medium,design:.monospaced))
                        .foregroundStyle(muted)
                    Spacer(minLength:0)
                    Text(String(format:"%06d",game.highScore) + " " + game.highScoreInitials)
                        .font(.system(size:14,weight:.bold,design:.monospaced))
                        .monospacedDigit()
                        .foregroundStyle(amber)
                }.padding(.top,5)
                rule
                label("CURRENT WAVE")
                big(String(format: "%02d",game.wave),size:28)
                HStack(spacing:4) {
                    Text(game.dayPeriod)
                        .foregroundStyle(amber)
                    Spacer(minLength:1)
                    Text(game.timeLabel)
                        .foregroundStyle(ice)
                }
                .font(.system(size:10,weight:.bold,design:.monospaced))
                .padding(.top,4)
                rule
                label("DEFENSE STATUS")
                big(String(format: "%02d / 06",game.alive),size:21)
                Text("CITIES OPERATIONAL")
                    .font(.system(size: 9,design: .monospaced))
                    .foregroundStyle(muted)
                Spacer().frame(height: 12)
                label("ATTACK PATTERN")
                Text(game.assault).font(.system(size:10,weight:.bold,design:.monospaced))
                    .foregroundStyle(amber).lineLimit(1).padding(.bottom,7)
                if !game.meteors.isEmpty {
                    HStack(spacing:4) {
                        Image(systemName:"bolt.fill")
                        Text("METEOR THREAT  ×\(game.meteors.count)")
                    }
                    .font(.system(size:10,weight:.heavy,design:.monospaced))
                    .foregroundStyle(.orange)
                    Text("ARMORED METEOR • FRAGMENTS")
                        .font(.system(size:9,design:.monospaced))
                        .foregroundStyle(muted)
                        .padding(.bottom,5)
                }
                label("INCOMING THREATS")
                big(String(format: "%02d",game.hostiles.count),size:21)
                rule
                label("HIT / MISS RATIO")
                HStack(alignment:.firstTextBaseline,spacing:5) {
                    Text("\(game.shotsHit) H / \(game.shotsMissed) M")
                        .font(.system(size:13,weight:.bold,design:.monospaced))
                        .foregroundStyle(ice)
                    Spacer(minLength:0)
                    Text(String(format:"%.0f%%",game.hitRate))
                        .font(.system(size:16,weight:.heavy,design:.monospaced))
                        .foregroundStyle(amber)
                }.padding(.top,4)
                Text("\(game.resolvedShots) RESOLVED • \(game.shotsFired) FIRED")
                    .font(.system(size:9,design:.monospaced))
                    .foregroundStyle(muted)
                rule
                label("BEST CHAIN / INTERCEPTS")
                Text("\(game.bestCombo)  /  \(game.totalIntercepts)")
                    .font(.system(size:12,weight:.semibold,design:.monospaced))
                    .foregroundStyle(ice)
                rule
                label("NUCLEAR INTERCEPTORS")
                HStack(spacing:6) {
                    ForEach(0..<3,id: \.self) { i in
                        Text(game.nuclearAvailable[i] ? "●" : "○")
                            .foregroundStyle(game.nuclearAvailable[i] ? amber : muted)
                    }
                    Spacer(minLength:0)
                    Text("\(game.nuclearRemaining)/3")
                        .font(.system(size:12,weight:.bold,design:.monospaced))
                        .foregroundStyle(ice)
                }.padding(.bottom,6)
                if game.supplyTruck != nil {
                    Text("SUPPLY TRUCK  //  EN ROUTE")
                        .font(.system(size:9,weight:.bold,design:.monospaced))
                        .foregroundStyle(amber)
                        .padding(.bottom,4)
                }
                if game.bomber != nil {
                    Text("AIRBORNE THREAT DETECTED")
                        .font(.system(size:9,weight:.bold,design:.monospaced))
                        .foregroundStyle(.red)
                        .padding(.bottom,4)
                }
                label("INTERCEPTOR BATTERIES")
                ForEach(0..<3,id: \.self) { i in
                    HStack(spacing: 5) {
                        Text(["LEFT", "CENTER", "RIGHT"][i])
                            .font(.system(size:13,weight:game.selected == i ? .bold : .medium,
                                          design:.monospaced))
                            .foregroundStyle(game.isLowAmmo(i) ? Color.orange :
                                (game.selected == i ? amber : muted))
                        Spacer(minLength: 1)
                        Text(game.rules.freeAmmo ? "∞" : String(format:"%02d",game.ammo[i]))
                            .font(.system(size:18,weight:.bold,design:.monospaced))
                            .monospacedDigit()
                            .foregroundStyle(game.isLowAmmo(i) ?
                                (game.ammo[i] == 0 ? Color.red : Color.orange) :
                                (game.selected == i ? ice : .white))
                    }
                    .padding(.top,7)
                    if game.isLowAmmo(i) {
                        Text(game.ammo[i] == 0 ? "EMPTY CHAMBER" :
                            "LOW AMMO  ≤20%")
                            .font(.system(size:9,weight:.bold,design:.monospaced))
                            .foregroundStyle(game.ammo[i] == 0 ? Color.red : Color.orange)
                    }
                }
                if game.criticalThreatCount > 0 {
                    VStack(alignment:.trailing,spacing:3) {
                        HStack(spacing:4) {
                            Image(systemName:"exclamationmark.triangle.fill")
                            Text("PROXIMITY ALERT")
                        }
                        .font(.system(size:12,weight:.black,design:.monospaced))
                        Text("\(game.criticalThreatCount) MISSILE(S) / FINAL \(game.rules.proximityPercent)%")
                            .font(.system(size:10,weight:.bold,design:.monospaced))
                    }
                    .foregroundStyle(game.proximityPulseOn ? Color.white : Color.red)
                    .frame(maxWidth:.infinity,alignment:.trailing)
                    .padding(.vertical,8).padding(.horizontal,7)
                    .background(Color.red.opacity(game.proximityPulseOn ? 0.65 : 0.28),
                                in:RoundedRectangle(cornerRadius:5))
                    .overlay(RoundedRectangle(cornerRadius:5).stroke(Color.red,lineWidth:1))
                    .padding(.top,13)
                    .accessibilityLabel("Proximity alert: \(game.criticalThreatCount) missiles in final \(game.rules.proximityPercent) percent")
                }
                Spacer(minLength: 9)
                Text(game.difficulty.rawValue.uppercased() + "  /  " + game.mode.rawValue.uppercased())
                    .font(.system(size:9,design:.monospaced)).foregroundStyle(muted)
                Text(game.paused ? "SYSTEM PAUSED" : game.waiting ? "WAVE COMPLETE" : game.running ? "DEFENSE ONLINE" : "STANDBY")
                    .font(.system(size:9,weight:.semibold,design:.monospaced))
                    .foregroundStyle(amber)
                    .padding(.top,5)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing)
            .padding(.horizontal,14)
            .padding(.vertical,16)
            .background(Color(red:0.035,green:0.085,blue:0.13).opacity(0.64))
            .overlay(alignment:.leading) { Rectangle().fill(amber.opacity(0.40)).frame(width:2).padding(.vertical,12) }
            .overlay(Rectangle().strokeBorder(ice.opacity(0.13),lineWidth:0.7))
            .scaleEffect(min(1, max(0.78, geo.size.height/490)),anchor:.topTrailing)
        }
    }
    private func label(_ value:String) -> some View {
        Text(value)
            .font(.system(size:9,weight:.medium,design:.monospaced))
            .foregroundStyle(muted)
            .padding(.bottom,3)
    }
    private func big(_ value:String,size:CGFloat) -> some View {
        Text(value).font(.system(size:size,weight:.bold,design:.monospaced))
            .monospacedDigit().foregroundStyle(ice)
    }
    private var rule: some View {
        Rectangle().fill(ice.opacity(0.18)).frame(height:0.7)
            .padding(.vertical,13)
    }
}

private struct KeyboardCapture: NSViewRepresentable {
    let onKey: (String) -> Void
    let onTabPress: () -> Void
    func makeNSView(context:Context) -> KeyView {
        let view=KeyView()
        view.onKey=onKey
        view.onTabPress=onTabPress
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }
    func updateNSView(_ nsView:KeyView,context:Context) {
        nsView.onKey=onKey
        nsView.onTabPress=onTabPress
    }
    final class KeyView: NSView {
        var onKey: ((String)->Void)?
        var onTabPress: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
            }
        }
        override func keyDown(with event:NSEvent) {
            if event.keyCode == 48 {
                onTabPress?()
                return
            }
            if let text=event.charactersIgnoringModifiers { onKey?(text) }
        }
        override func performKeyEquivalent(with event:NSEvent) -> Bool {
            if event.keyCode == 48 && !event.modifierFlags.contains(.command) {
                onTabPress?()
                return true
            }
            return super.performKeyEquivalent(with:event)
        }
    }
}
