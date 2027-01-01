import Foundation
import ShadowCore
import AppKit
import Darwin

/// Mac 本机独立引擎：在 App 内部拉起捆绑的 Python + yt-dlp + deno 服务端，仅监听 127.0.0.1。
/// 完全不依赖任何外部服务器；内置语料、B站音频源与自定义链接解析都在本机完成。
@MainActor
final class LocalEngine: ObservableObject {
    @Published private(set) var statusText: String = "未启动"
    @Published private(set) var isReady = false
    @Published private(set) var baseURL: String = ""
    @Published private(set) var port: Int = 0
    @Published private(set) var errorMessage: String = ""
    @Published private(set) var lastLogLines: [String] = []

    private var process: Process?
    private var intentionalStop = false
    private var startTask: Task<String, Never>?

    let dataDir: URL
    private(set) var engineRootURL: URL?

    init(dataDir customDir: URL? = nil) {
        if let customDir {
            dataDir = customDir
        } else if CommandLine.arguments.contains("--selfcheck") || CommandLine.arguments.contains("--ui-snapshot") || CommandLine.arguments.contains("--mode-audit") {
            dataDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("parrot_shadow_test_support", isDirectory: true)
                .appendingPathComponent("local_engine_\(ProcessInfo.processInfo.processIdentifier)_\(UUID().uuidString.prefix(8))", isDirectory: true)
        } else {
            dataDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ParrotShadowing/local_engine", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stopSync() }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    nonisolated static let nativeBaseURL = "native://local"

    nonisolated static func isLocalhostURL(_ urlString: String) -> Bool {
        if urlString == nativeBaseURL || urlString.hasPrefix("native://") { return true }
        guard let u = URL(string: urlString), let h = u.host?.lowercased() else { return false }
        return h == "127.0.0.1" || h == "localhost"
    }

    nonisolated static func isNativeMode(_ urlString: String) -> Bool {
        urlString == nativeBaseURL || urlString.hasPrefix("native://")
    }

    /// 幂等启动（原生 Swift 引擎零子进程秒启；仅在用户操作 YouTube 时按需调用 yt_bridge.py）。
    func ensureStarted(proxyOverride: String? = nil) async -> String {
        if isReady, !baseURL.isEmpty {
            return baseURL
        }
        if let t = startTask {
            return await t.value
        }
        let proxy = proxyOverride ?? AppSettings.string("shadow.localProxy")
        let task = Task<String, Never> { [weak self] in
            guard let self else { return "" }
            return await self.performStart(proxySetting: proxy)
        }
        startTask = task
        let res = await task.value
        startTask = nil
        return res
    }

    func restartWithProxy(_ proxy: String) async -> String {
        AppSettings.set(proxy, forKey: "shadow.localProxy")
        stopSync()
        return await ensureStarted(proxyOverride: proxy)
    }

    private func performStart(proxySetting: String) async -> String {
        _ = proxySetting
        isReady = false
        errorMessage = ""
        statusText = "正在加载原生本机语料与服务…"
        intentionalStop = false

        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL {
            let cand = resURL.appendingPathComponent("local-engine", isDirectory: true)
            if fm.fileExists(atPath: cand.path) {
                engineRootURL = cand
                clearQuarantineRecursively(at: cand)
            }
        }
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)

        // 零常驻 Python 进程：直接在进程内加载原生语料库并恢复未完成的本地视频后台补齐
        await NativeCorpusStore.shared.ensureLoaded()
        await NativeLLMService.shared.ensureConfigLoaded()
        await NativeCorpusStore.shared.saveKnownVideoDir(LocalVideoManager.currentDirectoryURL.path)
        Task.detached(priority: .utility) {
            await NativeLocalVideoService.shared.resumePendingOnStartup()
        }

        baseURL = Self.nativeBaseURL
        port = 0
        isReady = true
        statusText = "原生 Swift 本机引擎（零常驻 Python · 仅 YouTube 按需桥接）"
        return Self.nativeBaseURL
    }

    private func fail(_ msg: String) -> String {
        isReady = false
        errorMessage = msg
        statusText = "启动失败"
        if let p = process, p.isRunning { p.terminate() }
        process = nil
        return ""
    }

    func stopSync() {
        intentionalStop = true
        if let p = process {
            if p.isRunning { p.terminate() }
            process = nil
        }
        isReady = false
        baseURL = ""
        statusText = "已停止"
    }

    private func cleanupStalePidFile() {
        let pidFile = dataDir.appendingPathComponent("engine.pid")
        guard let s = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 100,
              pid != ProcessInfo.processInfo.processIdentifier else { return }
        if kill(pid, 0) == 0 {
            // 只结束属于本进程（--parent-pid）且数据目录一致的引擎子进程，避免多实例并存时误杀兄弟引擎
            let myPid = ProcessInfo.processInfo.processIdentifier
            if let pPath = executablePath(of: pid), pPath.contains("local-engine"), pPath.contains("python"),
               let cmd = fullCommandLine(of: pid),
               cmd.contains("--parent-pid \(myPid)"), cmd.contains("--local-data-dir \(dataDir.path)") {
                kill(pid, SIGTERM)
            }
        }
        try? FileManager.default.removeItem(at: pidFile)
    }

    private func executablePath(of pid: Int32) -> String? {
        // 用 sysctl KERN_PROCARGS2 取 argv[0] 判断，避免依赖外部命令
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
        // 前 4 字节是 argc，随后是 exec_path 字符串（NUL 结尾）
        return buf.withUnsafeBufferPointer { ptr -> String? in
            guard let base = ptr.baseAddress else { return nil }
            return String(cString: base.advanced(by: 4))
        }
    }

    private func fullCommandLine(of pid: Int32) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        let ok = buf.withUnsafeMutableBytes { raw -> Int32 in
            guard let base = raw.baseAddress else { return -1 }
            return sysctl(&mib, 3, base, &size, nil, 0)
        }
        guard ok == 0 else { return nil }
        let tokens = buf[4..<size].split(separator: 0).compactMap { slice -> String? in
            let t = slice.dropLast(slice.last == 0 ? 0 : 0)
            return String(bytes: t, encoding: .utf8)
        }.filter { !$0.isEmpty }
        return tokens.joined(separator: " ")
    }

    private func readLogTail(_ url: URL, lines: Int) -> [String] {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return [] }
        return Array(text.split(separator: "\n").suffix(lines).map(String.init))
    }

    private func pickLoopbackPort(preferredStart: Int, range: Int) -> Int {
        for p in preferredStart..<(preferredStart + range) {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            if fd < 0 { continue }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(p).bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            let ok = withUnsafePointer(to: &addr) { ptr -> Bool in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
            close(fd)
            if ok { return p }
        }
        // 兜底：让系统分配一个空闲端口
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd >= 0 {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            _ = withUnsafePointer(to: &addr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            var outLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            var got = sockaddr_in()
            var portNum = 0
            withUnsafeMutablePointer(to: &got) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    if getsockname(fd, sa, &outLen) == 0 {
                        portNum = Int(UInt16(bigEndian: ptr.pointee.sin_port))
                    }
                }
            }
            close(fd)
            return portNum
        }
        return 0
    }

    /// 从设置或 macOS 系统代理配置解析 HTTP/HTTPS 代理地址（仅取 http/https 代理，忽略 PAC 自动脚本）。
    nonisolated static func systemProxyURLString() -> String {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return "" }
        if let en = settings[kCFNetworkProxiesHTTPSEnable as String] as? NSNumber, en.intValue == 1,
           let host = settings[kCFNetworkProxiesHTTPSProxy as String] as? String {
            let portNum = (settings[kCFNetworkProxiesHTTPSPort as String] as? NSNumber)?.intValue ?? 7890
            return "http://\(host):\(portNum)"
        }
        if let en = settings[kCFNetworkProxiesHTTPEnable as String] as? NSNumber, en.intValue == 1,
           let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String {
            let portNum = (settings[kCFNetworkProxiesHTTPPort as String] as? NSNumber)?.intValue ?? 7890
            return "http://\(host):\(portNum)"
        }
        return ""
    }

    nonisolated static func resolveProxyURL(setting: String) -> String {
        let t = setting.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased() == "none" { return "" }
        if !t.isEmpty { return t.hasPrefix("http://") || t.hasPrefix("https://") ? t : "http://" + t }
        return systemProxyURLString()
    }

    nonisolated func systemProxyString() -> String {
        Self.systemProxyURLString()
    }

    private nonisolated func resolveProxy(setting: String) -> String {
        Self.resolveProxyURL(setting: setting)
    }

    private nonisolated func clearQuarantineRecursively(at url: URL) {
        let fm = FileManager.default
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let u as URL in enumerator {
                _ = u.path.withCString { cpath in
                    removexattr(cpath, "com.apple.quarantine", 0)
                }
            }
        }
        _ = url.path.withCString { cpath in
            removexattr(cpath, "com.apple.quarantine", 0)
        }
    }
}
