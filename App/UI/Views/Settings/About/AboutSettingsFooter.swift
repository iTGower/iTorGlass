// SPDX-FileCopyrightText: 2026 Mamontov & iTG
// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Combine
import Foundation
import SwiftUI
enum AboutLink: CaseIterable, Identifiable {
    case website, privacy, terms
    var id: Self { self }
    var titleKey: String {
        switch self {
        case .website: "settings.about.links.website"
        case .privacy: "settings.about.links.privacy"
        case .terms: "settings.about.links.terms"
        }
    }
    func url(localeOverride: LocaleOverride) -> URL {
        switch self {
        case .website: ExternalLinks.website
        case .privacy: ExternalLinks.privacy(localeOverride: localeOverride)
        case .terms: ExternalLinks.terms(localeOverride: localeOverride)
        }
    }
}
@MainActor
private final class GitHubAutoUpdater: NSObject, ObservableObject, URLSessionDownloadDelegate {
    enum State: Equatable {
        case idle, checking, upToDate
        case updateAvailable(version: String, dmgURL: URL, releasePageURL: URL)
        case downloading(progress: Double)
        case installing, failed
    }
    @Published private(set) var state: State = .idle
    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private var activeTask: URLSessionDownloadTask?
    func checkForUpdates() {
        switch state { case .checking, .downloading, .installing: return; default: break }
        state = .checking
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let apiURL = URL(string: "https://api.github.com/repos/iTGower/iTorGlass/releases/latest")!
        let latestWebURL = URL(string: "https://github.com/iTGower/iTorGlass/releases/latest")!
        let releasesPageURL = URL(string: "https://github.com/iTGower/iTorGlass/releases")!
        Task {
            do {
                var req = URLRequest(url: apiURL)
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("iTor-macOS", forHTTPHeaderField: "User-Agent")
                req.timeoutInterval = 12
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                   let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let tag = json["tag_name"] as? String {
                    let clean = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                    let pageURL = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPageURL
                    let assets = json["assets"] as? [[String: Any]] ?? []
                    let dmgURL = Self.pickBestDMGURL(from: assets, version: clean, baseReleasesURL: releasesPageURL)
                    self.state = Self.isNewer(clean, than: current) ? .updateAvailable(version: clean, dmgURL: dmgURL, releasePageURL: pageURL) : .upToDate
                    return
                }
                var webReq = URLRequest(url: latestWebURL)
                webReq.setValue("iTor-macOS", forHTTPHeaderField: "User-Agent")
                webReq.timeoutInterval = 12
                let (_, webResp) = try await URLSession.shared.data(for: webReq)
                if let finalURL = webResp.url, finalURL.path.contains("/releases/tag/") {
                    let tag = finalURL.lastPathComponent
                    let clean = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                    let dmgURL = URL(string: "https://" + "https://github.com\(tag)/iTor-v\(clean)-universal.dmg")!
                    self.state = Self.isNewer(clean, than: current) ? .updateAvailable(version: clean, dmgURL: dmgURL, releasePageURL: finalURL) : .upToDate
                } else { self.state = .failed }
            } catch { self.state = .failed }
        }
    }
    func downloadAndInstall(dmgURL: URL) {
        switch state { case .downloading, .installing: return; default: break }
        state = .downloading(progress: 0)
        Task {
            do {
                let downloadedFile = try await performDownload(from: dmgURL)
                self.state = .installing
                try await installAndRelaunch(fromDMG: downloadedFile)
            } catch { self.state = .failed }
        }
    }
    private func performDownload(from url: URL) async throws -> URL {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: .main)
        return try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            let task = session.downloadTask(with: url)
            self.activeTask = task
            task.resume()
        }
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        Task { @MainActor in if case .downloading = self.state { self.state = .downloading(progress: ratio) } }
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let tempDMG = FileManager.default.temporaryDirectory.appendingPathComponent("iTor-update-\(UUID().uuidString).dmg")
        do {
            try FileManager.default.moveItem(at: location, to: tempDMG)
            Task { @MainActor in self.downloadContinuation?.resume(returning: tempDMG); self.downloadContinuation = nil }
        } catch {
            Task { @MainActor in self.downloadContinuation?.resume(throwing: error); self.downloadContinuation = nil }
        }
    }
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        Task { @MainActor in self.downloadContinuation?.resume(throwing: error); self.downloadContinuation = nil }
    }
    private func installAndRelaunch(fromDMG dmgURL: URL) async throws {
        let mountPoint = FileManager.default.temporaryDirectory
            .appendingPathComponent("iTorMount-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)

        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmgURL.path, "-nobrowse", "-quiet", "-mountpoint", mountPoint.path]
        try attach.run()
        attach.waitUntilExit()
        guard attach.terminationStatus == 0 else {
            throw NSError(domain: "iTorUpdater", code: 1)
        }

        let contents = try FileManager.default.contentsOfDirectory(at: mountPoint, includingPropertiesForKeys: nil)
        guard let sourceApp = contents.first(where: { $0.pathExtension == "app" }) else {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", mountPoint.path, "-quiet"]
            try? detach.run()
            throw NSError(domain: "iTorUpdater", code: 2)
        }

        let targetApp = Bundle.main.bundleURL
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("itor_install_\(UUID().uuidString).sh")
        let scriptBody = "#!/bin/sh\nrm -rf \"\(targetApp.path)\"\nditto \"\(sourceApp.path)\" \"\(targetApp.path)\"\nxattr -dr com.apple.quarantine \"\(targetApp.path)\" 2>/dev/null || true\n"
        try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        defer { try? FileManager.default.removeItem(at: scriptURL) }
        let escapedCmd = "/bin/sh \(scriptURL.path)"

        let authStatus: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let osa = Process()
                osa.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                osa.arguments = ["-e", "do shell script \"\(escapedCmd)\" with administrator privileges"]
                do {
                    try osa.run()
                    osa.waitUntilExit()
                    continuation.resume(returning: osa.terminationStatus)
                } catch {
                    continuation.resume(returning: -1)
                }
            }
        }

        let detach = Process()
        detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        detach.arguments = ["detach", mountPoint.path, "-quiet"]
        try? detach.run()
        detach.waitUntilExit()
        try? FileManager.default.removeItem(at: dmgURL)

        guard authStatus == 0 else {
            // Пользователь отменил ввод пароля или произошла ошибка прав
            throw NSError(domain: "iTorUpdater", code: 3)
        }

        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        relaunch.arguments = ["-n", targetApp.path]
        try relaunch.run()

        exit(0)
    }
    private static func pickBestDMGURL(from assets: [[String: Any]], version: String, baseReleasesURL: URL) -> URL {
        let urls: [(String, URL)] = assets.compactMap {
            guard let name = $0["name"] as? String, name.hasSuffix(".dmg"),
                  let raw = $0["browser_download_url"] as? String, let u = URL(string: raw) else { return nil }
            return (name.lowercased(), u)
        }
        if let uni = urls.first(where: { $0.0.contains("universal") }) { return uni.1 }
        #if arch(arm64)
        if let arm = urls.first(where: { $0.0.contains("arm64") }) { return arm.1 }
        #else
        if let x86 = urls.first(where: { $0.0.contains("x86_64") }) { return x86.1 }
        #endif
        if let any = urls.first { return any.1 }
        return URL(string: "\(baseReleasesURL.absoluteString)/download/v\(version)/iTor-v\(version)-universal.dmg")!
    }
    private static func isNewer(_ r: String, than l: String) -> Bool {
        let rp = r.split(separator: ".").map { Int($0) ?? 0 }
        let lp = l.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(rp.count, lp.count) {
            let a = i < rp.count ? rp[i] : 0
            let b = i < lp.count ? lp[i] : 0
            if a != b { return a > b }
        }
        return false
    }
}
struct AboutSettingsFooter: View {
    static let linkSpacing: CGFloat = 6
    let localeOverride: LocaleOverride
    @StateObject private var checker = GitHubAutoUpdater()
    var body: some View {
        VStack(spacing: 14) {
            SettingsParameterDivider().padding(.horizontal, 4).padding(.top, 8)
            VStack(spacing: 10) {
                Button { checker.checkForUpdates() } label: {
                    HStack(spacing: 6) {
                        if checker.state == .checking { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 13, weight: .medium)) }
                        Text(L10n.string("settings.about.check_updates", localeOverride: localeOverride, defaultValue: "Проверить обновления")).shatlTypography(Typography.bodyMedium)
                    }.padding(.horizontal, 14).padding(.vertical, 6).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))
                }.buttonStyle(.plain).disabled(isBusy)
                banner
            }.frame(maxWidth: .infinity, alignment: .center)
            Text(L10n.string("settings.about.footer", localeOverride: localeOverride)).shatlTypography(Typography.captionRegular).foregroundStyle(Colors.typographySecondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .center)
        }
    }
    private var isBusy: Bool {
        switch checker.state { case .checking, .downloading, .installing: return true; default: return false }
    }
    @ViewBuilder private var banner: some View {
        switch checker.state {
        case .idle, .checking: EmptyView()
        case .upToDate: HStack(spacing: 6) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green); Text(L10n.string("settings.about.up_to_date", localeOverride: localeOverride, defaultValue: "Установлена последняя версия")).shatlTypography(Typography.captionRegular).foregroundStyle(Colors.typographySecondary) }
        case let .updateAvailable(v, dmgURL, _): HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
            Text(L10n.format("settings.about.update_available", localeOverride: localeOverride, defaultValue: "Доступна версия %@", v)).shatlTypography(Typography.captionRegular).foregroundStyle(Colors.typographyPrimary)
            Button(L10n.string("settings.about.install_relaunch", localeOverride: localeOverride, defaultValue: "Обновить и перезапустить")) { checker.downloadAndInstall(dmgURL: dmgURL) }.controlSize(.small).buttonStyle(.borderedProminent)
        }
        case let .downloading(progress): HStack(spacing: 8) {
            ProgressView(value: progress).frame(width: 120)
            Text(L10n.format("settings.about.downloading", localeOverride: localeOverride, defaultValue: "Скачивание %d%%…", Int(progress * 100))).shatlTypography(Typography.captionRegular).foregroundStyle(Colors.typographySecondary)
        }
        case .installing: HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(L10n.string("settings.about.installing", localeOverride: localeOverride, defaultValue: "Установка и перезапуск…")).shatlTypography(Typography.captionRegular).foregroundStyle(Colors.typographySecondary)
        }
        case .failed: HStack(spacing: 6) { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange); Text(L10n.string("settings.about.update_failed", localeOverride: localeOverride, defaultValue: "Не удалось проверить обновления")).shatlTypography(Typography.captionRegular).foregroundStyle(Colors.typographySecondary) }
        }
    }
}
