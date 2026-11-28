import XCTest
@testable import ProxyItCore

private final class RunningAppFixture: RunningAppInstance {
    var isTerminated = false
    var terminationRequested = false
    var allowTermination = true

    func terminate() -> Bool {
        terminationRequested = true
        guard allowTermination else { return false }
        isTerminated = true
        return true
    }
    func activateForLaunch() {}
}

final class ProxyItCoreTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ProxyItTests-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testHTTPFallbackAndEnvironmentIsolation() throws {
        let settings = try LaunchSettings(profile: Profile(name: "  本地代理  "))
        XCTAssertEqual(settings.arguments[0], "--proxy-server=http=http://127.0.0.1:7890;https=http://127.0.0.1:7890")
        let inherited = ["http_proxy": "old", "HTTPS_PROXY": "old", "ALL_PROXY": "old",
                         "ELECTRON_RUN_AS_NODE": "1", "PATH": "/usr/bin"]
        let environment = settings.environment(inheriting: inherited)
        XCTAssertEqual(environment["https_proxy"], "http://127.0.0.1:7890")
        XCTAssertEqual(environment["ALL_PROXY"], "http://127.0.0.1:7890")
        XCTAssertEqual(environment["PROXYIT_PROFILE"], "本地代理")
        XCTAssertNil(environment["ELECTRON_RUN_AS_NODE"])
        XCTAssertEqual(environment["PATH"], "/usr/bin")
        XCTAssertEqual(inherited["ALL_PROXY"], "old")
    }

    func testSocksOnlyClearsInheritedHTTP() throws {
        let profile = Profile(http: "", socks: "socks5://[::1]:1080/")
        let settings = try LaunchSettings(profile: profile)
        XCTAssertEqual(settings.arguments[0], "--proxy-server=socks5://[::1]:1080")
        let environment = settings.environment(inheriting: ["HTTP_PROXY": "old", "https_proxy": "old"])
        XCTAssertNil(environment["HTTP_PROXY"])
        XCTAssertNil(environment["https_proxy"])
        XCTAssertEqual(environment["all_proxy"], "socks5://[::1]:1080")
    }

    func testHTTPSOverrideAndSocksFallback() throws {
        let settings = try LaunchSettings(profile: Profile(https: "https://proxy.example:443", socks: "socks5://localhost:1080"))
        XCTAssertEqual(settings.arguments[0], "--proxy-server=http=http://127.0.0.1:7890;https=https://proxy.example:443;socks=socks5://localhost:1080")
    }

    func testUnsupportedEndpointsFailWithoutLeakingCredentials() {
        for endpoint in ["http://user:secret@localhost:8080", "http://localhost", "http://localhost:0",
                         "http://localhost:65536", "http://localhost:80/path", "http://localhost:80?x=1",
                         "http://localhost:80;https=evil:80", "http://[1:::2]:80", "socks5h://localhost:1080",
                         "http://localhost:80/%3B", "http://localhost:80\n--flag", "http://$(touch bad):80",
                         "http://999.999.999.999:7890", "http://256.1.1.1:80"] {
            XCTAssertThrowsError(try LaunchSettings(profile: Profile(http: endpoint)), endpoint) { error in
                XCTAssertFalse(error.localizedDescription.contains("secret"))
                XCTAssertFalse(error.localizedDescription.contains(endpoint))
            }
        }
        XCTAssertThrowsError(try LaunchSettings(profile: Profile(http: "", socks: "http://localhost:80")))
        XCTAssertThrowsError(try LaunchSettings(profile: Profile(http: "")))
    }

    func testBypassDomainsAndIPRangesNormalized() throws {
        let profile = Profile(bypass: " localhost , .example.com ,\n*.internal.test ,, 127.0.0.1 , ::1 , [2001:db8::1] , 192.168.31.0/24 , 2001:db8::/32 ")
        let settings = try LaunchSettings(profile: profile)
        XCTAssertEqual(settings.arguments[1], "--proxy-bypass-list=localhost;*.localhost;example.com;*.example.com;internal.test;*.internal.test;127.0.0.1;[::1];[2001:db8::1];192.168.31.0/24;2001:db8::/32")
        XCTAssertEqual(settings.proxyEnvironment["no_proxy"], "localhost,.example.com,*.internal.test,127.0.0.1,::1,[2001:db8::1],192.168.31.0/24,2001:db8::/32")
        XCTAssertEqual(settings.proxyEnvironment["NO_PROXY"], settings.proxyEnvironment["no_proxy"])
        XCTAssertEqual(try LaunchSettings(profile: Profile(bypass: "*")).arguments[1], "--proxy-bypass-list=*")
        XCTAssertEqual(try LaunchSettings(profile: Profile(bypass: "")).arguments[1], "--proxy-bypass-list=")
    }

    func testInvalidBypassRulesFail() {
        for bypass in ["example.com:443", "https://example.com", "foo;bar", "192.168.0.1/33", "2001:db8::/129",
                       "192.168.999.0/24", "example.com/24", "1:::2", "*.bad*", "256.1.1.1", "[::1", "::1]"] {
            XCTAssertThrowsError(try LaunchSettings(profile: Profile(bypass: bypass)), bypass)
        }
    }

    func testConfigurationRoundTripAndInvalidSavePreservesFile() throws {
        let url = try temporaryDirectory().appendingPathComponent("nested/config.json")
        let store = ConfigurationStore(url: url)
        let config = try store.load()
        try store.save(config)
        XCTAssertEqual(try store.load(), config)
        let original = try Data(contentsOf: url)
        var invalid = config
        invalid.profiles = []
        XCTAssertThrowsError(try store.save(invalid))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testCorruptOrFutureConfigurationIsNotOverwrittenOnLoad() throws {
        let url = try temporaryDirectory().appendingPathComponent("config.json")
        let store = ConfigurationStore(url: url)
        let corrupt = Data("broken json".utf8)
        try corrupt.write(to: url)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
        var future = Configuration()
        future.version = 2
        let bytes = try JSONEncoder().encode(future)
        try bytes.write(to: url)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testDuplicateOrMissingProfileIdentityRejected() {
        let profile = Profile()
        XCTAssertThrowsError(try Configuration(profiles: [profile, profile]).validate())
        XCTAssertThrowsError(try Configuration(profiles: [profile], selectedProfileID: UUID()).validate())
        XCTAssertThrowsError(try Configuration(profiles: [Profile(name: " ")]).validate())
    }

    func testPerAppProfileOverrideAndBackwardCompatibleDecoding() throws {
        let first = Profile(name: "默认", http: "http://127.0.0.1:7890")
        let second = Profile(name: "专用", http: "http://127.0.0.1:8890")
        var config = Configuration(profiles: [first, second], selectedProfileID: first.id)
        XCTAssertEqual(config.effectiveProfile(for: .chatgpt), first)
        XCTAssertEqual(config.effectiveProfile(for: .antigravity), first)

        config.setProfileID(second.id, for: .chatgpt)
        XCTAssertNoThrow(try config.validate())
        XCTAssertEqual(config.effectiveProfile(for: .chatgpt), second)
        XCTAssertEqual(config.effectiveProfile(for: .antigravity), first)

        config.setProfileID(UUID(), for: .antigravity)
        XCTAssertThrowsError(try config.validate())

        let legacyJSON = """
        {
          "version": 1,
          "profiles": [
            {
              "id": "\(first.id.uuidString)",
              "name": "默认",
              "http": "http://127.0.0.1:7890",
              "https": "",
              "socks": "",
              "bypass": "localhost,127.0.0.1,::1"
            }
          ],
          "selectedProfileID": "\(first.id.uuidString)",
          "chatgptPath": "",
          "antigravityPath": ""
        }
        """
        let decoded = try JSONDecoder().decode(Configuration.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.chatgptProfileID)
        XCTAssertNil(decoded.antigravityProfileID)
        XCTAssertEqual(decoded.effectiveProfile(for: .chatgpt), first)
    }

    private func fixtureBundle(in directory: URL, script: String = "#!/bin/sh\nexit 1\n", runtime: Bool = true) throws -> URL {
        let app = directory.appendingPathComponent("Fixture App.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let info: [String: String] = ["CFBundleExecutable": "fixture", "CFBundleIdentifier": "test.proxyit.\(UUID().uuidString)"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let executable = app.appendingPathComponent("Contents/MacOS/fixture")
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        if runtime {
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"), withIntermediateDirectories: true)
        }
        return app
    }

    func testBundlePreflightAndExplicitMissingPath() throws {
        let app = try fixtureBundle(in: temporaryDirectory())
        var config = Configuration()
        config.chatgptPath = app.path
        let prepared = try PreparedLaunch(app: .chatgpt, configuration: config)
        XCTAssertEqual(prepared.executableURL.lastPathComponent, "fixture")
        config.chatgptPath = app.appendingPathComponent("missing.app").path
        XCTAssertThrowsError(try PreparedLaunch(app: .chatgpt, configuration: config))
        config.chatgptPath = "relative/ChatGPT.app"
        XCTAssertThrowsError(try PreparedLaunch(app: .chatgpt, configuration: config))
    }

    func testNativeBundleIsRejectedAndOwlChatGPTAccepted() throws {
        let app = try fixtureBundle(in: temporaryDirectory(), runtime: false)
        var config = Configuration()
        config.chatgptPath = app.path
        config.antigravityPath = app.path
        XCTAssertThrowsError(try PreparedLaunch(app: .chatgpt, configuration: config))
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: app.appendingPathComponent("Contents/Resources/owl-electron-app.json"))
        XCTAssertNoThrow(try PreparedLaunch(app: .chatgpt, configuration: config))
        XCTAssertThrowsError(try PreparedLaunch(app: .antigravity, configuration: config))
    }

    @MainActor
    func testRunningStateUsesConfiguredBundleWithoutValidatingProxy() throws {
        let app = try fixtureBundle(in: temporaryDirectory())
        var config = Configuration()
        config.chatgptPath = app.path
        config.profiles[0].http = "invalid-proxy"
        let identifier = try AppInstallation.bundleIdentifier(at: app)
        let instance = RunningAppFixture()
        let running = AppLauncher(runningApplications: { queriedID in
            XCTAssertEqual(queriedID, identifier)
            return [instance]
        })
        XCTAssertTrue(try running.isRunning(app: .chatgpt, configuration: config))
        let stopped = AppLauncher(runningApplications: { _ in [] })
        XCTAssertFalse(try stopped.isRunning(app: .chatgpt, configuration: config))
    }

    @MainActor
    func testAlreadyRunningRequiresConfirmationBeforeLaunching() async throws {
        let app = try fixtureBundle(in: temporaryDirectory(), script: "#!/bin/sh\ntouch \"${0%/*}/launched\"\nexit 1\n")
        var config = Configuration()
        config.chatgptPath = app.path
        let instance = RunningAppFixture()
        let launcher = AppLauncher(runningApplications: { _ in [instance] })
        do {
            try await launcher.launch(app: .chatgpt, configuration: config, restart: false)
            XCTFail("An existing instance must require user confirmation")
        } catch {
            XCTAssertEqual(error as? AppLaunchError, .alreadyRunning(.chatgpt))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/launched").path))
        XCTAssertFalse(instance.terminationRequested)
    }

    @MainActor
    func testAppStartingBetweenChecksAlsoRequiresConfirmation() async throws {
        let app = try fixtureBundle(in: temporaryDirectory(), script: "#!/bin/sh\ntouch \"${0%/*}/launched\"\nexit 1\n")
        var config = Configuration()
        config.chatgptPath = app.path
        var checks = 0
        let instance = RunningAppFixture()
        let launcher = AppLauncher(runningApplications: { _ in
            checks += 1
            return checks == 1 ? [] : [instance]
        })
        do {
            try await launcher.launch(app: .chatgpt, configuration: config, restart: false)
            XCTFail("A newly running instance must not be replaced without confirmation")
        } catch {
            XCTAssertEqual(error as? AppLaunchError, .alreadyRunning(.chatgpt))
        }
        XCTAssertEqual(checks, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/launched").path))
        XCTAssertFalse(instance.terminationRequested)
    }

    @MainActor
    func testConfirmedRestartQuitsBeforeStartingNewProcess() async throws {
        let app = try fixtureBundle(in: temporaryDirectory(), script: "#!/bin/sh\ntouch \"${0%/*}/launched\"\n/bin/sleep 2\n")
        var config = Configuration()
        config.chatgptPath = app.path
        let instance = RunningAppFixture()
        let launcher = AppLauncher(runningApplications: { _ in [instance] })
        try await launcher.launch(app: .chatgpt, configuration: config, restart: true)
        XCTAssertTrue(instance.terminationRequested)
        XCTAssertTrue(instance.isTerminated)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/launched").path))
    }

    @MainActor
    func testDeclinedTerminationAbortsRestartWithoutLaunching() async throws {
        let app = try fixtureBundle(in: temporaryDirectory(), script: "#!/bin/sh\ntouch \"${0%/*}/launched\"\n/bin/sleep 2\n")
        var config = Configuration()
        config.chatgptPath = app.path
        let instance = RunningAppFixture()
        instance.allowTermination = false
        let launcher = AppLauncher(runningApplications: { _ in [instance] })
        do {
            try await launcher.launch(app: .chatgpt, configuration: config, restart: true)
            XCTFail("Refused termination must abort restart")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("未接受退出请求"))
        }
        XCTAssertTrue(instance.terminationRequested)
        XCTAssertFalse(instance.isTerminated)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/launched").path))
    }

    @MainActor
    func testInvalidProfileDoesNotQuitAnExistingInstance() async throws {
        let app = try fixtureBundle(in: temporaryDirectory())
        var config = Configuration()
        config.chatgptPath = app.path
        config.profiles[0].http = "invalid-proxy"
        let instance = RunningAppFixture()
        let launcher = AppLauncher(runningApplications: { _ in [instance] })
        do {
            try await launcher.launch(app: .chatgpt, configuration: config, restart: true)
            XCTFail("An invalid configuration must be rejected before quitting")
        } catch {
            XCTAssertFalse(instance.terminationRequested)
        }
    }

    @MainActor
    func testLauncherPassesArgumentsAndEnvironmentToFixture() async throws {
        let directory = try temporaryDirectory()
        // The fixture locates its capture file without interpolating a path into shell code.
        let fixtureScript = "#!/bin/sh\n/usr/bin/printf '%s\\n' \"$@\" \"$http_proxy\" \"$PROXYIT_PROFILE\" > \"${0%/*}/capture.txt\"\n/bin/sleep 2\n"
        let app = try fixtureBundle(in: directory, script: fixtureScript)
        var config = Configuration()
        config.chatgptPath = app.path
        try await AppLauncher().launch(app: .chatgpt, configuration: config, restart: false)
        let result = try String(contentsOf: app.appendingPathComponent("Contents/MacOS/capture.txt"), encoding: .utf8)
        XCTAssertTrue(result.contains("--proxy-server=http=http://127.0.0.1:7890;https=http://127.0.0.1:7890"))
        XCTAssertTrue(result.contains("--proxy-bypass-list=localhost;*.localhost;127.0.0.1;[::1]"))
        XCTAssertTrue(result.contains(config.selectedProfile!.name))
    }

    @MainActor
    func testOneOffProfileOverridesConfiguredDefaultWithoutMutatingConfiguration() async throws {
        let directory = try temporaryDirectory()
        let fixtureScript = "#!/bin/sh\n/usr/bin/printf '%s\\n' \"$@\" \"$http_proxy\" \"$PROXYIT_PROFILE\" > \"${0%/*}/capture.txt\"\n/bin/sleep 2\n"
        let app = try fixtureBundle(in: directory, script: fixtureScript)
        let globalDefault = Profile(name: "全局默认", http: "http://127.0.0.1:7890")
        let appFixed = Profile(name: "应用默认", http: "http://127.0.0.1:8890")
        let oneOff = Profile(name: "临时切换", http: "http://127.0.0.1:9990")
        var config = Configuration(profiles: [globalDefault, appFixed], selectedProfileID: globalDefault.id)
        config.chatgptPath = app.path
        config.chatgptProfileID = appFixed.id

        let prepared = try PreparedLaunch(app: .chatgpt, configuration: config, profile: oneOff)
        XCTAssertEqual(prepared.settings.arguments[0], "--proxy-server=http=http://127.0.0.1:9990;https=http://127.0.0.1:9990")

        try await AppLauncher().launch(app: .chatgpt, configuration: config, profile: oneOff, restart: false)
        let result = try String(contentsOf: app.appendingPathComponent("Contents/MacOS/capture.txt"), encoding: .utf8)
        XCTAssertTrue(result.contains("http://127.0.0.1:9990"))
        XCTAssertTrue(result.contains("临时切换"))
        XCTAssertEqual(config.selectedProfileID, globalDefault.id)
        XCTAssertEqual(config.chatgptProfileID, appFixed.id)
    }

    @MainActor
    func testStartupFailureIsReported() async throws {
        let app = try fixtureBundle(in: temporaryDirectory())
        var config = Configuration()
        config.chatgptPath = app.path
        do {
            try await AppLauncher().launch(app: .chatgpt, configuration: config, restart: false)
            XCTFail("An immediately failing executable must not be reported as launched")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("启动时退出"))
        }
    }

    func testTerminalProfileOverrideAndBackwardCompatibleDecoding() throws {
        let first = Profile(name: "默认", http: "http://127.0.0.1:7890")
        let second = Profile(name: "终端专用", http: "http://127.0.0.1:8890")
        var config = Configuration(profiles: [first, second], selectedProfileID: first.id)
        XCTAssertEqual(config.effectiveTerminalProfile, first)

        config.terminalProfileID = second.id
        XCTAssertNoThrow(try config.validate())
        XCTAssertEqual(config.effectiveTerminalProfile, second)

        config.terminalProfileID = UUID()
        XCTAssertThrowsError(try config.validate())

        let legacyJSON = """
        {
          "version": 1,
          "profiles": [
            {
              "id": "\(first.id.uuidString)",
              "name": "默认",
              "http": "http://127.0.0.1:7890",
              "https": "",
              "socks": "",
              "bypass": "localhost,127.0.0.1,::1"
            }
          ],
          "selectedProfileID": "\(first.id.uuidString)",
          "chatgptPath": "",
          "antigravityPath": ""
        }
        """
        let decoded = try JSONDecoder().decode(Configuration.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.terminalProfileID)
        XCTAssertEqual(decoded.effectiveTerminalProfile, first)
    }

    func testTerminalLaunchScriptExportsEnvSafelyAndFormatsBanner() throws {
        let trickyProfile = Profile(
            name: "  work'$(touch /tmp/bad)\"  ",
            http: "http://127.0.0.1:7890",
            https: "https://proxy.example:443",
            socks: "socks5://127.0.0.1:1080",
            bypass: "localhost, 127.0.0.1"
        )
        let settings = try LaunchSettings(profile: trickyProfile)
        let script = TerminalLaunchScript.render(profile: trickyProfile, settings: settings)
        XCTAssertTrue(script.hasPrefix("#!/bin/sh\n"))
        XCTAssertTrue(script.contains("rm -f -- \"$0\"\n"))
        XCTAssertTrue(script.contains("unset http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY PROXYIT_PROFILE\n"))
        XCTAssertTrue(script.contains("export http_proxy='http://127.0.0.1:7890'\n"))
        XCTAssertTrue(script.contains("export https_proxy='https://proxy.example:443'\n"))
        XCTAssertTrue(script.contains("export all_proxy='socks5://127.0.0.1:1080'\n"))
        XCTAssertTrue(script.contains("export no_proxy='localhost,127.0.0.1'\n"))
        XCTAssertTrue(script.contains("export PROXYIT_PROFILE='work'\\''$(touch /tmp/bad)\"'\n"))
        XCTAssertTrue(script.contains("printf '[ProxyIt] %s · %s\\n' 'work'\\''$(touch /tmp/bad)\"' 'http://127.0.0.1:7890, https://proxy.example:443, socks5://127.0.0.1:1080'\n"))
        XCTAssertTrue(script.contains("exec \"$shell_bin\" -l\n"))

        let socksOnly = Profile(name: "socks", http: "", socks: "socks5://[::1]:1080", bypass: "")
        let socksScript = TerminalLaunchScript.render(profile: socksOnly, settings: try LaunchSettings(profile: socksOnly))
        XCTAssertFalse(socksScript.contains("export http_proxy="))
        XCTAssertFalse(socksScript.contains("export no_proxy="))
        XCTAssertTrue(socksScript.contains("export all_proxy='socks5://[::1]:1080'\n"))
        XCTAssertTrue(socksScript.contains("printf '[ProxyIt] %s · %s\\n' 'socks' 'socks5://[::1]:1080'\n"))
    }

    @MainActor
    func testTerminalLauncherWritesExecutableScriptAndCallsOpener() async throws {
        let directory = try temporaryDirectory()
        let fakeTerminal = directory.appendingPathComponent("Terminal.app")
        var openedScript: URL?
        var openedTerminal: URL?
        let launcher = TerminalLauncher(
            scriptDirectory: directory.appendingPathComponent("scripts"),
            terminalURLProvider: { fakeTerminal },
            openScript: { scriptURL, terminalURL in
                openedScript = scriptURL
                openedTerminal = terminalURL
            }
        )

        let config = Configuration()
        try await launcher.open(configuration: config)

        let scriptURL = try XCTUnwrap(openedScript)
        XCTAssertEqual(openedTerminal, fakeTerminal)
        XCTAssertEqual(scriptURL.pathExtension, "command")
        let attrs = try FileManager.default.attributesOfItem(atPath: scriptURL.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o700)
        let contents = try String(contentsOf: scriptURL, encoding: .utf8)
        XCTAssertTrue(contents.contains("export http_proxy='http://127.0.0.1:7890'"))

        let failingLauncher = TerminalLauncher(
            scriptDirectory: directory.appendingPathComponent("scripts-fail"),
            terminalURLProvider: { fakeTerminal },
            openScript: { _, _ in throw ProxyItError("open failed") }
        )
        do {
            try await failingLauncher.open(configuration: config)
            XCTFail("Opener error must be rethrown")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("open failed"))
            let remaining = (try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("scripts-fail").path)) ?? []
            XCTAssertTrue(remaining.isEmpty)
        }

        var invalidConfig = Configuration()
        invalidConfig.profiles[0].http = "invalid-proxy"
        do {
            try await failingLauncher.open(configuration: invalidConfig)
            XCTFail("Invalid profile must fail before creating script")
        } catch {
            let remaining = (try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("scripts-fail").path)) ?? []
            XCTAssertTrue(remaining.isEmpty)
        }
    }
}
