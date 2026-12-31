import Foundation
import Testing

@testable import WritePeek

@Test func theVersionIsReadFromWhereGitHubRedirects() {
    #expect(UpdateChecker.tag(from: "https://github.com/masudurHimel/WritePeek/releases/tag/v1.2.0") == "v1.2.0")
    #expect(UpdateChecker.tag(from: "https://github.com/masudurHimel/WritePeek/releases") == nil) // no release yet
    #expect(UpdateChecker.tag(from: "https://github.com/login") == nil)
    #expect(UpdateChecker.tag(from: nil) == nil)
}

@Test func onlyAHigherVersionIsAnUpdate() {
    #expect(UpdateChecker.result(tag: "v1.0.2", current: "1.0.1") == .available("1.0.2"))
    #expect(UpdateChecker.result(tag: "v1.10.0", current: "1.9.0") == .available("1.10.0")) // by number, not by letter
    #expect(UpdateChecker.result(tag: "v1.0.1", current: "1.0.1") == .upToDate)
    #expect(UpdateChecker.result(tag: "v1.0", current: "1.0.0") == .upToDate)
    #expect(UpdateChecker.result(tag: "v1.0.1", current: "1.1.0") == .upToDate)
    #expect(UpdateChecker.result(tag: "nightly", current: "1.0.1") == .failed("The latest release has an unreadable version."))
}

@Test func automaticChecksAreADayApart() {
    let now = Date()
    #expect(UpdateChecker.isDue(last: nil, now: now))
    #expect(!UpdateChecker.isDue(last: now.addingTimeInterval(-86_399), now: now))
    #expect(UpdateChecker.isDue(last: now.addingTimeInterval(-86_400), now: now))
}

/// Settings in a store of their own, emptied before and after.
@MainActor private func withStore(_ name: String, _ body: (UserDefaults) async throws -> Void) async throws {
    let store = try #require(UserDefaults(suiteName: name))
    store.removePersistentDomain(forName: name)
    defer { store.removePersistentDomain(forName: name) }
    try await body(store)
}

@MainActor @Test func automaticChecksAreOffUntilSwitchedOnAndRemembered() async throws {
    try await withStore("writepeek-tests-updates-setting") { store in
        let first = AppSettings(store: store)
        #expect(!first.checksForUpdates && first.lastUpdateCheck == nil)
        first.checksForUpdates = true
        first.lastUpdateCheck = Date(timeIntervalSince1970: 1000)
        let second = AppSettings(store: store)
        #expect(second.checksForUpdates && second.lastUpdateCheck == Date(timeIntervalSince1970: 1000))
    }
}

@MainActor @Test func nothingIsAskedWhileAutomaticChecksAreOff() async throws {
    try await withStore("writepeek-tests-updates-off") { store in
        var asked = 0
        let updates = UpdateModel(settings: AppSettings(store: store), version: "1.0.1") { asked += 1; return .upToDate }
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked == 0 && updates.result == nil && updates.status == "Version 1.0.1")
    }
}

@MainActor @Test func switchingOnChecksOnceADay() async throws {
    try await withStore("writepeek-tests-updates-on") { store in
        var asked = 0
        let settings = AppSettings(store: store)
        let updates = UpdateModel(settings: settings, version: "1.0.1") { asked += 1; return .upToDate }
        settings.checksForUpdates = true
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked == 1 && settings.lastUpdateCheck != nil)
        settings.checksForUpdates = false
        settings.checksForUpdates = true // already checked today
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked == 1)
        withExtendedLifetime(updates) {}
    }
}

@MainActor @Test func checkNowSaysWhatItFound() async throws {
    try await withStore("writepeek-tests-updates-now") { store in
        var answer = UpdateChecker.Result.available("1.1.0")
        let updates = UpdateModel(settings: AppSettings(store: store), version: "1.0.1") { answer }
        await updates.checkNow()
        #expect(updates.availableVersion == "1.1.0" && updates.status == "Version 1.1.0 is available. You have 1.0.1.")
        answer = .upToDate
        await updates.checkNow()
        #expect(updates.availableVersion == nil && updates.status == "Version 1.0.1 is the latest.")
        answer = .failed("No connection.")
        await updates.checkNow()
        #expect(updates.availableVersion == nil && updates.status == "Couldn’t check: No connection.")
        #expect(!updates.isChecking)
    }
}
