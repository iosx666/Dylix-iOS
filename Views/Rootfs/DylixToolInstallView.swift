//
//  DylixToolInstallView.swift
//  DylixApp
//
//  Linux tool install page — SwiftUI port of Dylix's tools page
//  (`DXLinuxSettingsPage`, tools mode, in `TFAIISHHub.m`, Build255).
//
//  Three sections, mirroring the original:
//  1. 开发工具 · 单独安装 — the 22 fixed APK packages.
//  2. 离线完整套件 — developer-tools / extra-tools / reverse-tools archive tiers.
//  3. iOS 编译 SDK — 16.4 built-in; 26.0 is a pinned download owned
//     by the SDK lane (see below).
//
//  Installs run through `DylixToolBatch` (one serial queue per
//  session, 1900 s per item, survives leaving the page). The batch
//  status is polled once a second while running, the way the
//  original's 1 s `NSTimer` did.
//
//  Session: the standalone terminal's session, "local-terminal"
//  (Dylix's own fallback). The rootfs is shared by all sessions in
//  this tree, so tools installed here are visible to every session.
//
//  SDK 26.0: wired by `DylixSDK26Installer` (G-5, `iSH/DylixSDK26Installer.swift`):
//  "全部安装" now includes sdk26 when it is not installed, and the row below
//  reports its real state.
//

import SwiftUI

struct DylixToolInstallView: View {
    var sdkOnly = false
    @StateObject private var viewModel = DylixToolInstallViewModel()
    @State private var showInstallAll = false

    private var sdkSection: some View {
        Section("iOS 编译 SDK") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("iOS 16.4 SDK").font(.body)
                    Text("内置 · 基础编译可离线使用").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("已内置").font(.caption).foregroundStyle(.secondary)
            }
            sdkDownloadRow(version: "26.0", identifier: "sdk26",
                           installed: DylixSDK26Installer.isInstalled,
                           error: viewModel.sdk26Error, size: "约 43 MB")
            sdkDownloadRow(version: "27.2", identifier: "sdk27",
                           installed: DylixSDK27Installer.isInstalled,
                           error: viewModel.sdk27Error, size: "约 38 MB")
            sdkDownloadRow(version: "27.3", identifier: "sdk273",
                           installed: DylixSDK273Installer.isInstalled,
                           error: viewModel.sdk273Error, size: "约 38 MB")
        }
    }

    private func sdkDownloadRow(version: String, identifier: String, installed: Bool,
                                error: String?, size: String) -> some View {
        let installing = viewModel.startingItem == identifier || viewModel.batchStatus?.current == identifier
        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                Text(installed ? "已安装" : installing ? "下载与安装中…" : "未安装")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("terminalTools.\(identifier).status")
            } label: {
                Text("iOS \(version) SDK")
            }
            if !installed {
                if installing {
                    ProgressView()
                } else {
                    Button {
                        viewModel.installSingle(identifier)
                    } label: {
                        Label("下载 iOS \(version) SDK", systemImage: "arrow.down.circle")
                    }
                    .disabled(viewModel.isBusy)
                    .accessibilityIdentifier("terminalTools.\(identifier).download")
                }
                Text("\(size) · 下载后可离线编译")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
                    .accessibilityIdentifier("terminalTools.\(identifier).error")
            }
        }
    }

    private var individualToolsSection: some View {
        let installed = DylixToolTiers.packages.filter {
            let row = viewModel.inventory?[$0.id]
            return row?.installed == true && row?.managed != true
        }
        let optional = DylixToolTiers.packages.filter { package in
            !installed.contains { $0.id == package.id }
        }
        return Section {
            if !installed.isEmpty {
                DisclosureGroup("环境已有工具（\(installed.count)）") {
                    ForEach(installed, id: \.id) { package in
                        LabeledContent(package.title, value: "已可用")
                    }
                }
            }
            if viewModel.inventory == nil {
                Text(viewModel.isBooted ? "正在检查环境…" : "启动终端后检查已安装软件包")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(optional, id: \.id) { package in toolRow(package: package) }
            }
        } header: {
            Text("开发工具 · 单独安装")
        } footer: {
            Text("RootFS 自带 BusyBox 的 tar、wget 和 unzip。列表中的独立版本提供更多选项，按需安装。")
        }
    }

    var body: some View {
        Group {
            if sdkOnly {
                List { sdkSection }
                    .onAppear { viewModel.refresh() }
            } else {
                allTools
            }
        }
    }

    private var allTools: some View {
        List {
            if !viewModel.isBooted {
                Section {
                    NavigationLink {
                        ISHTerminalView()
                    } label: {
                        Label("打开终端", systemImage: "terminal")
                    }
                } footer: {
                    Text("首次打开终端会安装 RootFS 并启动 Linux。返回后即可管理软件包。")
                }
            }

            if let message = viewModel.resultMessage {
                Section {
                    Text(message).font(.callout)
                        .foregroundStyle(viewModel.lastSuccess ? Color.green : Color.red)
                        .accessibilityIdentifier("terminalTools.result")
                }
            }

            Section {
                if let status = viewModel.batchStatus, status.running {
                    HStack {
                        ProgressView()
                        Text("正在顺序安装 \(status.index + 1)/\(status.items.count) · \(status.current ?? "")")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Button("停止后续安装") { viewModel.cancelBatch() }
                } else {
                    Button { showInstallAll = true } label: {
                        Label("全部安装", systemImage: "arrow.down.circle")
                    }
                    .disabled(!viewModel.isBooted || viewModel.inventory == nil || viewModel.isBusy)
                }
            } footer: {
                Text("全部安装会先使用 App 内置开发套件，再检查并跳过已提供的单项工具，随后安装缺失的逆向套件；iOS SDK 单独处理。终端工具无需联网，套件失败时才回退到单项 APK。")
            }

            sdkSection

            individualToolsSection

            Section("离线完整套件") {
                ForEach(DylixToolTiers.archiveTiers, id: \.id) { tier in
                    tierRow(tier: tier)
                }
            }

            Section {
                Text("完整套件已随 App 内置，首次打开终端或工具环境时自动离线安装。单项缺失或卸载后重装时使用所选软件源并由 apk 校验签名；其他工具仍需要的依赖会保留。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("套件直接读取 App 内置归档并校验 SHA-256，无需下载或跳转终端。工具持久保存在 Linux 环境中；卸载作用于当前环境并关闭自动恢复，其他已有独立环境保留。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { viewModel.refresh() }
        .alert("安装全部工具", isPresented: $showInstallAll) {
            Button("取消", role: .cancel) {}
            Button("开始安装") { viewModel.installAll() }
        } message: {
            Text(viewModel.installAllDetail)
        }
        .alert("安装工具", isPresented: Binding(
            get: { viewModel.confirmInstall != nil },
            set: { if !$0 { viewModel.confirmInstall = nil } }),
               presenting: viewModel.confirmInstall) { id in
            Button("取消", role: .cancel) {}
            Button("安装") { viewModel.installSingle(id) }
        } message: { id in
            Text("工具保存在 Linux 环境中。安装选择将用于新会话；卸载仅移除本页管理的安装，仍被其他工具依赖时会保留。")
        }
    }

    private func stateLabel(for row: DylixToolTiers.InventoryRow?) -> String {
        guard let row else { return "检查中…" }
        switch row.state {
        case "installing": return "正在安装…"
        case "uninstalling": return "正在卸载…"
        case "failed": return "失败 · 点击查看或重试"
        default:
            return row.installed
                ? (row.managed ? "已安装 · 点击管理" : "已安装（套件或依赖） · 点击管理")
                : "未安装 · 点击安装"
        }
    }

    private func toolRow(package: DylixLinuxPackage) -> some View {
        let row = viewModel.inventory?[package.id]
        return Button {
            if row?.installed == true {
                viewModel.showManageSheet(package.id)
            } else {
                viewModel.confirmInstall = package.id
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(package.title).font(.body)
                    Text("\(package.detail) · \(package.package)\n\(stateLabel(for: row))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: row?.installed == true ? "checkmark.circle.fill" : "arrow.down.circle")
                    .foregroundStyle(row?.installed == true ? .green : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.isBooted || viewModel.inventory == nil || viewModel.isBusy)
        .accessibilityIdentifier("terminalTools.package.\(package.id)")
        .confirmationDialog("管理 \(package.title)", isPresented: Binding(
            get: { viewModel.manageSheet == package.id },
            set: { if !$0 { viewModel.manageSheet = nil } })) {
            Button("卸载", role: .destructive) { viewModel.uninstall(package.id) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("卸载仅移除本页管理的安装，仍被其他工具依赖时会保留。")
        }
    }

    private func tierRow(tier: DylixToolTiers.ArchiveTier) -> some View {
        let row = viewModel.inventory?[tier.id]
        let installed = row?.installed == true
        return Button {
            if installed {
                viewModel.showManageSheet(tier.id)
            } else {
                viewModel.confirmInstall = tier.id
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tier.title).font(.body)
                    Text("\(tier.detail)\n\(installed ? "已安装 · 点击管理" : "未安装 · 点击离线安装") · \(ByteCountFormatter.string(fromByteCount: Int64(tier.bytes), countStyle: .file))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: installed ? "checkmark.circle.fill" : "arrow.down.circle")
                    .foregroundStyle(installed ? .green : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.isBooted || viewModel.inventory == nil || viewModel.isBusy)
        .confirmationDialog("管理 \(tier.title)", isPresented: Binding(
            get: { viewModel.manageSheet == tier.id },
            set: { if !$0 { viewModel.manageSheet = nil } })) {
            Button("卸载", role: .destructive) { viewModel.uninstall(tier.id) }
            Button("删除下载缓存（保留已安装工具）") { viewModel.removeDownloadCache(tier.id) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("卸载当前 Linux 环境中的套件，并关闭新环境自动安装。其他已有独立环境不受影响。")
        }
    }
}

@MainActor
final class DylixToolInstallViewModel: ObservableObject {
    /// Standalone terminal session (Dylix fallback in TFAIISHHub).
    let sessionId = DylixToolTiers.standaloneSessionId

    @Published var inventory: [String: DylixToolTiers.InventoryRow]?
    @Published var startingItem: String?
    @Published var sdk26Error: String?
    @Published var sdk27Error: String?
    @Published var sdk273Error: String?
    var isBusy: Bool { startingItem != nil || batchStatus?.running == true }
    @Published var batchStatus: DylixToolBatch.JobStatus?
    @Published var resultMessage: String?
    @Published var lastSuccess = true
    @Published var confirmInstall: String?
    @Published var manageSheet: String?

    init() {
        DylixSDK26Installer.configure()
        DylixSDK27Installer.configure()
        DylixSDK273Installer.configure()
    }

    private var pollTask: Task<Void, Never>?

    var isBooted: Bool { ISHKernel.shared.isBooted }

    var installAllDetail: String {
        let pending = DylixToolBatch.pending(inventory: inventory ?? [:], sdkInstalled: DylixSDK26Installer.isInstalled, sdk27Installed: DylixSDK27Installer.isInstalled, sdk273Installed: DylixSDK273Installer.isInstalled)
        let size = ByteCountFormatter.string(fromByteCount: Int64(DylixToolTiers.developerTools.bytes), countStyle: .file)
        return "将顺序处理 \(pending.count) 项：先使用 App 内置的 \(size) 开发工具套件；成功后重新检查并跳过已提供的单项工具，只补缺失项。套件失败时才回退到单项 APK。另有内置逆向工具包与单独处理的 iOS SDK。"
    }

    func refresh() {
        Task {
            await refreshInventory()
            await pollBatchStatus()
            // Auto-install on page entry: the bundled kits and the missing
            // standalone packages install without tapping "全部安装". The
            // batch dedupes itself, so a terminal-triggered run is reused.
            if isBooted, inventory != nil, !isBusy {
                await DylixToolBatch.shared.autoInstallForSession(sessionId)
            }
        }
    }

    private func refreshInventory() async {
        guard isBooted else { return }
        do {
            inventory = try await DylixToolBatch.shared.toolInventory(sessionId: sessionId)
        } catch {
            resultMessage = "安装状态读取失败：\(error.localizedDescription)"
            lastSuccess = false
        }
    }

    private func pollBatchStatus() async {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let status = await DylixToolBatch.shared.status(sessionId: self.sessionId)
                self.batchStatus = status.running ? status : nil
                if !status.running {
                    if status.items.count > 0 {
                        if status.items.contains("sdk26"), !DylixSDK26Installer.isInstalled, !status.cancelled {
                            self.sdk26Error = status.error
                        }
                        if status.items.contains("sdk27"), !DylixSDK27Installer.isInstalled, !status.cancelled {
                            self.sdk27Error = status.error
                        }
                        if status.items.contains("sdk273"), !DylixSDK273Installer.isInstalled, !status.cancelled {
                            self.sdk273Error = status.error
                        }
                        self.lastSuccess = status.failed == 0
                        if status.failed > 0 {
                            let details = status.errors.isEmpty ? (status.error ?? "未返回错误详情") : status.errors.joined(separator: "\n\n")
                            self.resultMessage = "安装结束 · \(status.failed) 项失败\n\n\(details)"
                        } else {
                            self.resultMessage = status.cancelled ? "已停止后续安装" : "安装已完成"
                        }
                        await self.refreshInventory()
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func installAll() {
        // G-5: sdk26 is included when not installed; the batch runs it
        // through DylixSDK26Installer (pinned download + SHA-256 + extract).
        let pending = DylixToolBatch.pending(inventory: inventory ?? [:], sdkInstalled: DylixSDK26Installer.isInstalled, sdk27Installed: DylixSDK27Installer.isInstalled, sdk273Installed: DylixSDK273Installer.isInstalled)
        guard !pending.isEmpty else {
            resultMessage = "全部已安装，没有需要安装的工具或 SDK。"
            lastSuccess = true
            return
        }
        start(pending)
    }

    func installSingle(_ identifier: String) {
        start([identifier])
    }

    private func start(_ identifiers: [String]) {
        guard !isBusy else { return }
        if identifiers.contains("sdk26") { sdk26Error = nil }
        if identifiers.contains("sdk27") { sdk27Error = nil }
        if identifiers.contains("sdk273") { sdk273Error = nil }
        resultMessage = nil
        startingItem = identifiers.first
        Task {
            _ = await DylixToolBatch.shared.start(identifiers, sessionId: sessionId)
            let status = await DylixToolBatch.shared.status(sessionId: sessionId)
            batchStatus = status.running ? status : nil
            startingItem = nil
            await pollBatchStatus()
        }
    }

    func cancelBatch() {
        Task { await DylixToolBatch.shared.cancelPending(sessionId: sessionId) }
    }

    func uninstall(_ identifier: String) {
        Task {
            do {
                try await DylixToolBatch.shared.uninstall(identifier, sessionId: sessionId)
                lastSuccess = true
                resultMessage = "已卸载"
            } catch {
                lastSuccess = false
                resultMessage = "卸载未完成：\(error.localizedDescription)"
            }
            await refreshInventory()
        }
    }

    func showManageSheet(_ identifier: String) {
        manageSheet = identifier
    }

    func removeDownloadCache(_ identifier: String) {
        do {
            try DylixPinnedResourceStore.shared.remove(identifier)
            lastSuccess = true
            resultMessage = "已删除下载缓存（保留已安装工具）。"
        } catch {
            lastSuccess = false
            resultMessage = "缓存未删除：\(error.localizedDescription)"
        }
    }
}
