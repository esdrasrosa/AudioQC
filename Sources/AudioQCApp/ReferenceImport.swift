#if os(macOS)
import AVFoundation
import AppKit
import UniformTypeIdentifiers
import AudioQCCore

/// Lê qualquer áudio que o macOS abre (wav, aiff, mp3, m4a/aac, caf, flac) e analisa em blocos.
enum AudioFileAnalysis {
    struct Failure: LocalizedError { let errorDescription: String? }

    /// Analisa até `maxSeconds` do arquivo (uma live inteira não precisa ser lida toda).
    static func analyze(url: URL, maxSeconds: Double = 20 * 60,
                        progress: (@Sendable (Double) -> Void)? = nil) throws -> OfflineAnalyzer {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) }
        catch { throw Failure(errorDescription: "Não consegui abrir esse arquivo de áudio (\(url.lastPathComponent)).") }
        let fmt = file.processingFormat
        let chs = Int(fmt.channelCount)
        guard chs >= 1 else { throw Failure(errorDescription: "Arquivo sem canais de áudio.") }
        let total = min(Double(file.length), maxSeconds * fmt.sampleRate)
        let off = OfflineAnalyzer(sampleRate: fmt.sampleRate, channelCount: min(2, chs))
        let block: AVAudioFrameCount = 65_536
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: block) else {
            throw Failure(errorDescription: "Sem memória para ler o arquivo.")
        }
        var done = 0.0
        while done < total {
            let remaining = file.length - file.framePosition
            if remaining <= 0 { break }
            try file.read(into: buf, frameCount: AVAudioFrameCount(min(Int64(block), remaining)))
            let n = Int(buf.frameLength)
            if n == 0 { break }
            guard let ch = buf.floatChannelData else { break }
            let l = UnsafeBufferPointer(start: ch[0], count: n)
            let r = chs >= 2 ? UnsafeBufferPointer(start: ch[1], count: n) : nil
            off.feed(left: l, right: r)
            done += Double(n)
            progress?(min(1, done / max(1, total)))
        }
        return off
    }
}

/// Baixa só o áudio de um link (YouTube etc.) com o yt-dlp, se estiver instalado.
enum LinkAudioDownloader {
    static var ytDlpPath: String? {
        let candidates = ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp",
                          NSHomeDirectory() + "/.local/bin/yt-dlp", "/usr/bin/yt-dlp"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Retorna o arquivo baixado (m4a, que o macOS lê sem ffmpeg).
    static func download(_ link: String) async throws -> URL {
        guard let yt = ytDlpPath else {
            throw AudioFileAnalysis.Failure(errorDescription:
                "Para usar link, instale o yt-dlp uma vez no Terminal:  brew install yt-dlp\n" +
                "(ou toque o vídeo no navegador, escolha o Chrome como fonte e use 'Salvar som atual como referência').")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("audioqc-ref-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: yt)
        // formato m4a (AAC) direto do site: o AVFoundation abre sem precisar de ffmpeg
        p.arguments = ["-f", "bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]/best[ext=mp4]",
                       "--no-playlist", "--no-progress", "-o", dir.path + "/ref.%(ext)s", "--", link]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        p.environment = env
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { p.waitUntilExit(); c.resume() }
        }
        let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        guard p.terminationStatus == 0, let f = files.first(where: { !$0.lastPathComponent.hasSuffix(".part") }) else {
            let last = msg.split(separator: "\n").last.map(String.init) ?? "erro desconhecido"
            throw AudioFileAnalysis.Failure(errorDescription: "Não consegui baixar o áudio do link: \(last)")
        }
        return f
    }
}

extension AppModel {
    /// Abre um arquivo de áudio e o usa como referência.
    func chooseReferenceFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.message = "Escolha um áudio que soa do jeito que você quer (uma live boa, uma música de referência)."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importReference(from: url, name: url.deletingPathExtension().lastPathComponent)
    }

    func importReference(link: String) {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard link.hasPrefix("http") else { referenceStatus = "Cole um link começando com http."; return }
        referenceBusy = true
        referenceStatus = "Baixando o áudio do link…"
        Task {
            do {
                let url = try await LinkAudioDownloader.download(link)
                importReference(from: url, name: "Link: " + (URL(string: link)?.host ?? link), deleteAfter: true)
            } catch {
                referenceBusy = false
                referenceStatus = error.localizedDescription
            }
        }
    }

    func importReference(from url: URL, name: String, deleteAfter: Bool = false) {
        referenceBusy = true
        referenceStatus = "Analisando \(url.lastPathComponent)…"
        let kind = settings.kind
        Task.detached(priority: .userInitiated) {
            let result: Result<(MixReference, OfflineAnalyzer), Error>
            do {
                let off = try AudioFileAnalysis.analyze(url: url)
                if let ref = MixReference.fromFile(name: name, kind: kind, analysis: off) {
                    result = .success((ref, off))
                } else {
                    result = .failure(AudioFileAnalysis.Failure(errorDescription: "Áudio curto demais (precisa de pelo menos 15 s)."))
                }
            } catch { result = .failure(error) }
            if deleteAfter { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            await MainActor.run { self.finishImport(result) }
        }
    }

    private func finishImport(_ result: Result<(MixReference, OfflineAnalyzer), Error>) {
        referenceBusy = false
        switch result {
        case .failure(let e):
            referenceStatus = e.localizedDescription
        case .success(let (ref, off)):
            do {
                try ref.save(to: Self.referenceURL)
                reference = ref
                referenceReading = Self.reading(of: ref, analysis: off, kind: settings.kind, target: target)
                referenceStatus = String(format: "Referência '%@' carregada (%.0f s analisados).", ref.name, off.seconds)
            } catch {
                referenceStatus = "Erro ao salvar a referência: \(error.localizedDescription)"
            }
        }
    }

    /// "Leitura" do áudio de referência: o que ele tem de bom e o que não copiar dele.
    static func reading(of ref: MixReference, analysis: OfflineAnalyzer, kind: ContentKind, target: LoudnessTarget) -> [String] {
        let (m, s) = analysis.finish()
        var out: [String] = []
        out.append(String(format: "Volume médio %.1f LUFS, variação (LRA) %.1f LU, pico %.1f dBTP.",
                          m.integratedLUFS, m.loudnessRangeLU, m.maxTruePeakDBTP))
        let findings = Diagnostics.evaluate(meter: m, spectrum: s, target: target, kind: kind, live: false)
            .filter { $0.severity >= .warning }
        if findings.isEmpty {
            out.append("Nenhum problema técnico nessa referência: boa para comparar.")
        } else {
            out.append("Atenção, essa referência tem: " + findings.prefix(3).map { $0.operatorTitle ?? $0.title }.joined(separator: "; ")
                       + ". O app compara o EQUILÍBRIO (graves/voz/agudos); o volume continua sendo o alvo da live.")
        }
        return out
    }
}
#endif
