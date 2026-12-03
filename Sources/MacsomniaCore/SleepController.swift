import Combine
import Foundation

@MainActor
public final class SleepController: ObservableObject {
    @Published public private(set) var sleepDisabled: Bool?
    @Published public private(set) var isChanging = false
    @Published public private(set) var message: String?
    private var isRefreshing = false
    private var changeRevision = 0
    private let service: any PowerControlling

    public init(service: any PowerControlling = SystemPowerService()) {
        self.service = service
    }

    public var statusText: String {
        if isChanging { return "Waiting for macOS…" }
        switch sleepDisabled {
        case true: return "Keeping your Mac awake"
        case false: return "Keep awake is off"
        default: return "Sleep setting unavailable"
        }
    }

    public var symbol: String {
        switch sleepDisabled {
        case true: "sun.max.fill"
        case false: "moon.zzz"
        default: "questionmark.circle"
        }
    }

    public func refresh() async {
        guard !isChanging, !isRefreshing else { return }
        isRefreshing = true
        let revision = changeRevision
        defer { isRefreshing = false }
        do {
            let state = try await service.readSleepDisabled()
            // A toggle may have begun while this read was in flight.
            guard !isChanging, revision == changeRevision else { return }
            sleepDisabled = state
        } catch {
            guard !isChanging, revision == changeRevision else { return }
            sleepDisabled = nil
        }
    }

    @discardableResult
    public func setKeepAwake(_ enabled: Bool) async -> Bool {
        guard !isChanging, sleepDisabled != nil else { return false }
        isChanging = true
        changeRevision += 1
        message = nil
        defer { isChanging = false }
        do {
            try await service.setSleepDisabled(enabled)
            sleepDisabled = try await service.readSleepDisabled()
            guard sleepDisabled == enabled else { throw PowerError.verificationFailed }
            return true
        } catch {
            // An unsuccessful request is never presented as a successful state change.
            sleepDisabled = try? await service.readSleepDisabled()
            message = error.localizedDescription
            return false
        }
    }
}
