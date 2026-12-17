import Darwin
import Foundation
import NotchKit

/// The native host only sees this allowlist of display fields, never web
/// session data, raw provider responses, or error messages.
struct SharedUsageReport: Encodable {
    struct Scope: Encodable {
        let label: String
        let percent: Double
        let resetsAt: Date?
    }

    struct Pace: Encodable {
        let target: Double
        let text: String
        let validUntil: Date
        let deadline: Date?
        let goalPercent: Int?
    }

    struct Window: Encodable {
        let label: String
        let percent: Double
        let resetsAt: Date?
        let scoped: [Scope]
        let pace: Pace?
    }

    let plan: String
    let checkedAt: Date
    let windows: [Window]

    @MainActor
    init?(status: UsageStatus, provider: UsageProvider, goal: WeeklyUsageGoal, now: Date) {
        guard status.state == .ok, let report = status.report, let checked = status.checkedAt,
              checked <= now, now.timeIntervalSince(checked) < UsageRefreshPolicy.staleAfter,
              !report.windows.isEmpty, report.windows.allSatisfy({ ($0.resetsAt ?? .distantFuture) > now })
        else { return nil }
        checkedAt = checked
        plan = report.plan
        windows = report.windows.map { window in
            let pace = UsagePace(window: window, now: now, weeklyGoal: goal).map {
                Pace(target: $0.target, text: UsageFormat.paceHelp($0, language: .simplifiedChinese),
                     validUntil: $0.validUntil, deadline: $0.goal?.deadline, goalPercent: $0.goal?.percent)
            }
            return Window(
                label: UsageFormat.windowLabel(window.duration, language: .simplifiedChinese),
                percent: window.percent, resetsAt: window.resetsAt,
                scoped: window.scoped.map {
                    Scope(label: UsageFormat.scopeLabel($0, provider: provider, language: .simplifiedChinese),
                          percent: $0.percent, resetsAt: $0.resetsAt)
                }, pace: pace
            )
        }
    }
}

/// One read-only Unix socket per provider. Connecting requests a single JSON
/// reply; the client cannot supply commands, URLs, or arbitrary file paths.
@MainActor
final class UsageBridge {
    private var listeners: [DispatchSourceRead] = []
    private var pending = 0
    private var generation = 0

    func start(model: UsageModel) {
        guard listeners.isEmpty else { return }
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/io.github.hyperspaceft.notch.usage").path
        guard mkdir(directory, 0o700) == 0 || errno == EEXIST else { return }
        var info = stat()
        guard lstat(directory, &info) == 0, info.st_uid == getuid(),
              (info.st_mode & S_IFMT) == S_IFDIR, info.st_mode & 0o077 == 0 else { return }
        for provider in UsageProvider.allCases {
            let path = directory + "/" + provider.rawValue + ".sock"
            guard let fd = Self.listenAt(path) else { continue }
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            source.setEventHandler { [weak self, weak model] in
                MainActor.assumeIsolated {
                    guard let self, let model else { return }
                    self.respond(fd, provider: provider, model: model)
                }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            listeners.append(source)
        }
    }

    private static func listenAt(_ path: String) -> Int32? {
        var address = sockaddr_un()
        let size = MemoryLayout<sockaddr_un>.size
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var info = stat()
        if lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK { unlink(path) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(size)) }
        }
        guard bound == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, listen(fd, 8) == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    private func respond(_ fd: Int32, provider: UsageProvider, model: UsageModel) {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        var uid: uid_t = 0
        var gid: gid_t = 0
        var enabled: Int32 = 1
        guard pending < 24, getpeereid(client, &uid, &gid) == 0, uid == getuid(),
              fcntl(client, F_SETFD, FD_CLOEXEC) == 0, fcntl(client, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0
        else { close(client); return }
        pending += 1
        let current = generation
        Task {
            defer { close(client); pending -= 1 }
            guard current == generation else { return }
            let report = await model.sharedUsage(for: provider)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            guard current == generation, let data = try? encoder.encode(report), data.count <= 65536 else { return }
            // A short write is treated as unavailable by the host. Never block UI.
            data.withUnsafeBytes { bytes in
                _ = send(client, bytes.baseAddress, bytes.count, 0)
            }
        }
    }

    func stop() {
        generation += 1
        for listener in listeners { listener.cancel() }
        listeners.removeAll()
    }
}
