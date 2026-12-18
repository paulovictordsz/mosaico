import AppKit
import Security

/// O que o servidor de atualizações informa (arquivo mosaico.json).
struct UpdateInfo: Decodable {
    let build: Int
    let version: String
    let url: String
    let notes: String?
}

struct UpdateError: Error {
    let message: String
}

/// Procura versões novas num endereço fixo e troca o app pela versão baixada.
final class Updater {
    private(set) var available: UpdateInfo?
    private(set) var installing = false
    /// Chamado (na thread principal) quando muda o que há para mostrar.
    var onChange: (() -> Void)?

    private let testFeed = ProcessInfo.processInfo.environment["MOSAICO_FEED"]

    private var feedURL: URL? {
        let s = testFeed ?? (Bundle.main.object(forInfoDictionaryKey: "MosaicoUpdateFeed") as? String) ?? ""
        guard let u = URL(string: s), allowed(u) else { return nil }
        return u
    }

    /// Só HTTPS. Arquivos locais valem apenas no teste.
    private func allowed(_ u: URL) -> Bool {
        u.scheme == "https" || (testFeed != nil && u.isFileURL)
    }

    var isConfigured: Bool { feedURL != nil }

    private var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    func start() {
        check()
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.check() }
    }

    func check(completion: ((Bool) -> Void)? = nil) {
        guard let feed = feedURL else { completion?(false); return }
        let request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            let info = data.flatMap { try? JSONDecoder().decode(UpdateInfo.self, from: $0) }
            DispatchQueue.main.async {
                guard let self else { return }
                if let info, info.build > self.currentBuild, let u = URL(string: info.url), self.allowed(u) {
                    self.available = info
                } else {
                    self.available = nil
                }
                self.onChange?()
                completion?(self.available != nil)
            }
        }.resume()
    }

    /// Baixa, confere e instala a versão disponível. Em caso de sucesso, `relaunch` reabre o app.
    func install(relaunch: Bool = true, completion: @escaping (Result<Void, UpdateError>) -> Void) {
        guard let info = available, let url = URL(string: info.url), allowed(url), !installing else { return }
        installing = true
        onChange?()
        let finish: (Result<Void, UpdateError>) -> Void = { [weak self] result in
            DispatchQueue.main.async {
                self?.installing = false
                self?.onChange?()
                completion(result)
            }
        }
        URLSession.shared.downloadTask(with: url) { [weak self] file, _, error in
            guard let self, let file else {
                return finish(.failure(UpdateError(message: "Não foi possível baixar a atualização. \(error?.localizedDescription ?? "")")))
            }
            do {
                try self.replaceApp(withZip: file, expectedBuild: info.build)
            } catch let e as UpdateError {
                return finish(.failure(e))
            } catch {
                return finish(.failure(UpdateError(message: error.localizedDescription)))
            }
            finish(.success(()))
            if relaunch {
                DispatchQueue.main.async { Updater.relaunch() }
            }
        }.resume()
    }

    private func replaceApp(withZip zip: URL, expectedBuild: Int) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("mosaico-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, work.path]
        try unzip.run()
        unzip.waitUntilExit()
        let newApp = work.appendingPathComponent("Mosaico.app")
        guard unzip.terminationStatus == 0, fm.fileExists(atPath: newApp.path) else {
            throw UpdateError(message: "O arquivo da atualização está corrompido.")
        }

        // Só aceita um app assinado pelo mesmo desenvolvedor da versão que está rodando.
        guard Updater.isSignedLikeRunningApp(newApp) else {
            throw UpdateError(message: "A atualização não foi assinada pelo desenvolvedor do Mosaico e foi recusada.")
        }
        let plist = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
        guard let build = Int(plist?["CFBundleVersion"] as? String ?? ""), build == expectedBuild, build > currentBuild else {
            throw UpdateError(message: "A versão baixada não é mais nova que a instalada.")
        }

        do {
            _ = try fm.replaceItemAt(Bundle.main.bundleURL, withItemAt: newApp)
        } catch {
            throw UpdateError(message: "Não foi possível substituir o app em \(Bundle.main.bundleURL.deletingLastPathComponent().path). \(error.localizedDescription)")
        }
    }

    /// Confere a assinatura do app em `url` contra o requisito de assinatura do app em execução.
    static func isSignedLikeRunningApp(_ url: URL) -> Bool {
        var selfCode: SecCode?
        var selfStatic: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode,
              SecCodeCopyStaticCode(selfCode, [], &selfStatic) == errSecSuccess, let selfStatic,
              SecCodeCopyDesignatedRequirement(selfStatic, [], &requirement) == errSecSuccess, let requirement
        else { return false }
        var newCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &newCode) == errSecSuccess, let newCode else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(newCode, flags, requirement) == errSecSuccess
    }

    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}
