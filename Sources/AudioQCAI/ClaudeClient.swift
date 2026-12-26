import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ClaudeError: Error, CustomStringConvertible {
    case missingKey
    case http(Int, String)
    case refusal(String)
    case empty
    case cli(String)

    public var description: String {
        switch self {
        case .missingKey: return "Chave da API ausente (defina ANTHROPIC_API_KEY ou salve nas Preferências)."
        case .http(let code, let body): return "HTTP \(code): \(body.prefix(400))"
        case .refusal(let why): return "O modelo recusou a solicitação: \(why)"
        case .empty: return "Resposta vazia."
        case .cli(let s): return "Falha no CLI claude: \(s)"
        }
    }
}

/// Configuração da camada de IA.
public struct ClaudeConfig: Codable, Sendable {
    public enum Backend: String, Codable, CaseIterable, Sendable { case api = "API Anthropic", cli = "CLI local (claude -p)" }
    public var backend: Backend = .api
    public var model: String = "claude-opus-5-5"
    /// low | medium | high | xhigh | max
    public var effort: String = "medium"
    public var maxTokens: Int = 16000
    public var cliPath: String = ""
    public init() {}
}

/// Cliente mínimo da Messages API via HTTP (não há SDK oficial para Swift),
/// com alternativa pelo CLI do Claude Code (`claude -p`).
public final class ClaudeClient: @unchecked Sendable {
    public var config: ClaudeConfig
    public var apiKeyProvider: () -> String?

    public init(config: ClaudeConfig = ClaudeConfig(),
                apiKeyProvider: @escaping () -> String? = { ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] }) {
        self.config = config
        self.apiKeyProvider = apiKeyProvider
    }

    public func analyze(_ report: AnalysisReport) async throws -> String {
        switch config.backend {
        case .api: return try await callAPI(system: PromptBuilder.system(for: report.audience), user: PromptBuilder.user(report))
        case .cli: return try await callCLI(prompt: PromptBuilder.clipboard(report))
        }
    }

    // MARK: - API

    public func callAPI(system: String, user: String) async throws -> String {
        guard let key = apiKeyProvider(), !key.isEmpty else { throw ClaudeError.missingKey }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        // Reencaminha automaticamente para um modelo alternativo em caso de recusa por classificador.
        req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        let body: [String: Any] = [
            "model": config.model,
            "max_tokens": config.maxTokens,
            "system": system,
            "output_config": ["effort": config.effort],
            "fallbacks": "default",
            "messages": [["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw ClaudeError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeError.empty }
        if obj["stop_reason"] as? String == "refusal" {
            let details = obj["stop_details"] as? [String: Any]
            throw ClaudeError.refusal((details?["explanation"] as? String) ?? (details?["category"] as? String) ?? "sem detalhes")
        }
        let blocks = obj["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw ClaudeError.empty }
        if obj["stop_reason"] as? String == "max_tokens" { return text + "\n\n_(resposta truncada)_" }
        return text
    }

    // MARK: - CLI (Claude Code)

    public static func findCLI(custom: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [custom, "\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "/usr/bin/claude"]
        return candidates.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }
    }

    public func callCLI(prompt: String) async throws -> String {
        guard let path = Self.findCLI(custom: config.cliPath) else {
            throw ClaudeError.cli("executável 'claude' não encontrado; informe o caminho nas Preferências")
        }
        let cliPath = path
        // Roda fora do executor cooperativo: lê stdout/stderr até EOF antes de esperar
        // o término (evita travar com pipe cheio).
        return try await Task.detached(priority: .userInitiated) { () throws -> String in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: cliPath)
            p.arguments = ["-p", "--output-format", "text"]
            let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
            p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = errPipe
            do { try p.run() } catch { throw ClaudeError.cli(error.localizedDescription) }
            let errBox = DataBox()
            let errReader = Thread { errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile() }
            errReader.start()
            inPipe.fileHandleForWriting.write(prompt.data(using: .utf8)!)
            try? inPipe.fileHandleForWriting.close()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            while !errReader.isFinished { Thread.sleep(forTimeInterval: 0.001) }
            let out = String(data: outData, encoding: .utf8) ?? ""
            let err = String(data: errBox.data, encoding: .utf8) ?? ""
            guard p.terminationStatus == 0, !out.isEmpty else {
                throw ClaudeError.cli(err.isEmpty ? "status \(p.terminationStatus)" : err)
            }
            return out
        }.value
    }
}

private final class DataBox: @unchecked Sendable { var data = Data() }
