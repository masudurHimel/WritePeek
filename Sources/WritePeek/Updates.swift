import AppKit
import Combine

/// The only network code in WritePeek: one request to the project's release page on GitHub.
/// It reads where the page redirects to and stops there, so nothing is downloaded.
enum UpdateChecker {
    enum Result: Equatable { case upToDate, available(String), failed(String) }

    static let releasesPage = URL(string: "https://github.com/masudurHimel/WritePeek/releases/latest")!
    static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    static func check() async -> Result {
        let configuration = URLSessionConfiguration.ephemeral // keeps no cookies or cache
        configuration.timeoutIntervalForResource = 15
        configuration.httpAdditionalHeaders = ["User-Agent": "WritePeek"]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: releasesPage)
        request.httpMethod = "HEAD"
        do {
            let (_, response) = try await session.data(for: request, delegate: StayPut())
            guard let answer = response as? HTTPURLResponse else { return .failed("GitHub did not answer.") }
            if let tag = tag(from: answer.value(forHTTPHeaderField: "Location")) { return result(tag: tag, current: currentVersion) }
            let hasNoRelease = answer.statusCode == 404 || (300..<400).contains(answer.statusCode)
            return .failed(hasNoRelease ? "No release has been published yet." : "GitHub gave an unexpected answer (status \(answer.statusCode)).")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// "v1.2.0" from ".../releases/tag/v1.2.0".
    static func tag(from redirect: String?) -> String? {
        guard let parts = redirect.flatMap(URL.init(string:))?.pathComponents, parts.suffix(3).dropLast() == ["releases", "tag"] else { return nil }
        return parts.last
    }

    static func result(tag: String, current: String) -> Result {
        guard var new = numbers(tag), var old = numbers(current) else { return .failed("The latest release has an unreadable version.") }
        let version = new.map(String.init).joined(separator: ".")
        while new.count < old.count { new.append(0) }
        while old.count < new.count { old.append(0) }
        return old.lexicographicallyPrecedes(new) ? .available(version) : .upToDate
    }

    /// Automatic checks run at most once a day.
    static func isDue(last: Date?, now: Date) -> Bool { last.map { now.timeIntervalSince($0) >= 86_400 } ?? true }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.drop { $0 == "v" }.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        let valid = parts.compactMap { $0 }
        return valid.count == parts.count ? valid : nil
    }

    /// Never follows the redirect: its address is the whole answer.
    private final class StayPut: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
}

/// Checks when the person presses Check now, or once a day if they switched that on.
@MainActor
final class UpdateModel: ObservableObject {
    @Published private(set) var isChecking = false
    @Published private(set) var result: UpdateChecker.Result?

    private let settings: AppSettings
    private let version: String
    private let check: () async -> UpdateChecker.Result
    private var timer: Timer?
    private var switched: AnyCancellable?

    init(settings: AppSettings, version: String = UpdateChecker.currentVersion, check: @escaping () async -> UpdateChecker.Result = UpdateChecker.check) {
        self.settings = settings
        self.version = version
        self.check = check
        switched = settings.$checksForUpdates.sink { [weak self] isOn in self?.setAutomatic(isOn) }
    }

    var availableVersion: String? {
        if case .available(let latest) = result { latest } else { nil }
    }

    var status: String {
        if isChecking { return "Checking…" }
        switch result {
        case .available(let latest): return "Version \(latest) is available. You have \(version)."
        case .upToDate: return "Version \(version) is the latest."
        case .failed(let problem): return "Couldn’t check: \(problem)"
        case nil: return "Version \(version)"
        }
    }

    func checkNow() async {
        guard !isChecking else { return }
        isChecking = true
        settings.lastUpdateCheck = Date()
        result = await check()
        isChecking = false
    }

    func openReleasePage() { NSWorkspace.shared.open(UpdateChecker.releasesPage) }

    private func setAutomatic(_ isOn: Bool) {
        timer?.invalidate()
        timer = nil
        guard isOn else { return }
        // Hourly, so that a day spent asleep doesn't put the check off by another day.
        let next = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkIfDue() } }
        next.tolerance = 600
        RunLoop.main.add(next, forMode: .common)
        timer = next
        checkIfDue()
    }

    private func checkIfDue() {
        guard UpdateChecker.isDue(last: settings.lastUpdateCheck, now: Date()) else { return }
        Task { await checkNow() }
    }
}
