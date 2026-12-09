import AppKit
import Network

@MainActor
final class NetworkRecoveryMonitor: NSObject {
    static let preferenceKey = "autoRecoverNetwork"

    var onReload: (() -> Void)?
    private let defaults: UserDefaults
    private let pathMonitor = NWPathMonitor()
    private var isNetworkSatisfied = false
    private var needsRecovery = false
    private var reloadTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        defaults.register(defaults: [Self.preferenceKey: true])
    }

    func start() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in self?.pathChanged(satisfied: satisfied) }
        }
        pathMonitor.start(queue: DispatchQueue(label: AppIdentity.queueLabel("network-recovery")))
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        pathMonitor.cancel()
        cancelReload()
    }

    func markLoadFailed() { needsRecovery = true }

    func markLoadSucceeded() {
        needsRecovery = false
        cancelReload()
    }

    private func pathChanged(satisfied: Bool) {
        isNetworkSatisfied = satisfied
        if satisfied { scheduleReload() } else { cancelReload() }
    }

    @objc private func didWake(_ notification: Notification) {
        isNetworkSatisfied = pathMonitor.currentPath.status == .satisfied
        if isNetworkSatisfied { scheduleReload() }
    }

    private func scheduleReload() {
        guard needsRecovery, defaults.bool(forKey: Self.preferenceKey) else { return }
        cancelReload()
        reloadTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            guard let self else { return }
            self.reloadTask = nil
            guard self.needsRecovery, self.isNetworkSatisfied,
                  self.defaults.bool(forKey: Self.preferenceKey) else { return }
            self.onReload?()
        }
    }

    private func cancelReload() {
        reloadTask?.cancel()
        reloadTask = nil
    }
}
