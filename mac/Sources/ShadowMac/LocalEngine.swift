import Foundation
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

    nonisolated static func isLocalhostURL(_ urlString: String) -> Bool {
        guard let u = URL(string: urlString), let h = u.host?.lowercased() else { return false }
        return h == "127.0.0.1" || h == "localhost"
    }

    /// 幂等启动（并发调用合并到同一个 Task）。
    func ensureStarted(proxyOverride: String? = nil) async -> String {
        if isReady, !baseURL.isEmpty, let p = process, p.isRunning {
            return baseURL
        }
        if let t = startTask {
            return await t.value
        }
        let proxy = proxyOverride ?? UserDefaults.standard.string(forKey: "shadow.localProxy") ?? ""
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
        UserDefaults.standard.set(proxy, forKey: "shadow.localProxy")
        stopSync()
        try? await Task.sleep(nanoseconds: 300_000_000)
        return await ensureStarted(proxyOverride: proxy)
    }

    private func performStart(proxySetting: String) async -> String {
        isReady = false
        errorMessage = ""
        statusText = "正在启动本机引擎…"
        intentionalStop = false

        let fm = FileManager.default
        guard let resURL = Bundle.main.resourceURL else {
            return fail("找不到 App 资源目录")
        }
        let cand = resURL.appendingPathComponent("local-engine", isDirectory: true)
        var engRoot = cand
        if !fm.fileExists(atPath: cand.appendingPathComponent("app.py").path) {
            // 兼容开发期 swift build / swift run 直接调用
            let devFallback = URL(fileURLWithPath: fm.currentDirectoryPath)
                .appendingPathComponent(".cache/local-engine/engine_out", isDirectory: true)
            if fm.fileExists(atPath: devFallback.appendingPathComponent("app.py").path) {
                engRoot = devFallback
            } else {
                return fail("安装包内缺少本机引擎组件（local-engine），请使用完整安装包")
            }
        }
        engineRootURL = engRoot

        // 去掉从 DMG/zip 带过来的 com.apple.quarantine，避免子进程 Mach-O/.so 被 Gatekeeper 拦截
        clearQuarantineRecursively(at: engRoot)
        cleanupStalePidFile()
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)

        let chosenPort = pickLoopbackPort(preferredStart: 18765, range: 40)
        guard chosenPort > 0 else { return fail("本机回环端口分配失败") }

        let pythonBin = engRoot.appendingPathComponent("python/bin/python3").path
        let scriptPath = engRoot.appendingPathComponent("app.py").path
        let pydepsPath = engRoot.appendingPathComponent("pydeps").path
        let binDir = engRoot.appendingPathComponent("bin").path

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonBin)
        proc.arguments = [
            scriptPath,
            "--host", "127.0.0.1",
            "--port", String(chosenPort),
            "--cache", dataDir.appendingPathComponent("cache").path,
            "--local-mac",
            "--local-data-dir", dataDir.path,
            "--no-discovery",
            "--parent-pid", String(ProcessInfo.processInfo.processIdentifier),
        ]

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(binDir):/usr/bin:/bin:/usr/sbin:/sbin"
        env["PYTHONPATH"] = pydepsPath
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env.removeValue(forKey: "PYTHONHOME")
        env.removeValue(forKey: "VIRTUAL_ENV")
        env["DENO_DIR"] = dataDir.appendingPathComponent("deno_cache").path
        env["DENO_NO_UPDATE_CHECK"] = "1"
        env["NO_PROXY"] = "127.0.0.1,localhost"
        env["no_proxy"] = "127.0.0.1,localhost"

        // 代理：优先用户在设置里填写的代理，其次自动读取 macOS 系统代理（Clash / Surge 等本地 HTTP 端口）
        let proxyURL = resolveProxy(setting: proxySetting)
        for k in ["HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "ALL_PROXY", "all_proxy"] {
            env.removeValue(forKey: k)
        }
        if !proxyURL.isEmpty {
            env["HTTPS_PROXY"] = proxyURL
            env["HTTP_PROXY"] = proxyURL
            env["https_proxy"] = proxyURL
            env["http_proxy"] = proxyURL
        }

        let llmBase = UserDefaults.standard.string(forKey: "shadow.llmBase") ?? ""
        let llmKey = UserDefaults.standard.string(forKey: "shadow.llmKey") ?? ""
        let llmModel = UserDefaults.standard.string(forKey: "shadow.llmModel") ?? ""
        if !llmBase.isEmpty {
            env["LLM_BASE_URL"] = llmBase
            env["LLM_API_KEY"] = llmKey.isEmpty ? "ollama-local-no-key" : llmKey
            env["LLM_MODEL"] = llmModel.isEmpty ? "qwen2.5:14b" : llmModel
        }
        proc.environment = env

        let logURL = dataDir.appendingPathComponent("engine.log")
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: nil)
        }
        if let fh = try? FileHandle(forWritingTo: logURL) {
            try? fh.truncate(atOffset: 0)
            fh.seekToEndOfFile()
            proc.standardOutput = fh
            proc.standardError = fh
        } else {
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
        }

        do {
            try proc.run()
        } catch {
            return fail("本机引擎子进程启动失败：\(error.localizedDescription)")
        }
        process = proc
        port = chosenPort
        let localBase = "http://127.0.0.1:\(chosenPort)"
        try? "\(proc.processIdentifier)\n".write(to: dataDir.appendingPathComponent("engine.pid"),
                                                  atomically: true, encoding: .utf8)

        let sessionCfg = URLSessionConfiguration.ephemeral
        sessionCfg.connectionProxyDictionary = [:]
        sessionCfg.timeoutIntervalForRequest = 4
        let session = URLSession(configuration: sessionCfg)

        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            if Task.isCancelled || intentionalStop { break }
            if !proc.isRunning {
                let tail = readLogTail(logURL, lines: 6).joined(separator: " | ")
                return fail("本机引擎进程提前退出。\(tail.isEmpty ? "" : "日志：" + String(tail.suffix(300)))")
            }
            if let (data, resp) = try? await session.data(from: URL(string: localBase + "/api/health")!),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               (obj["ready"] as? Bool) == true {
                baseURL = localBase
                isReady = true
                statusText = "运行中（仅本机 127.0.0.1:\(chosenPort)）"
                return localBase
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        if intentionalStop {
            return ""
        }
        return fail("本机引擎启动超时（45 秒内未就绪），请查看引擎日志 \(logURL.path)")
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
    nonisolated func systemProxyString() -> String {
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

    private nonisolated func resolveProxy(setting: String) -> String {
        let t = setting.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased() == "none" { return "" }
        if !t.isEmpty { return t.hasPrefix("http://") || t.hasPrefix("https://") ? t : "http://" + t }
        return systemProxyString()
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
